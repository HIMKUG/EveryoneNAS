//! 复用加密信道的局域网剪贴板双向同步与临时文件快传客户端。
//!
//! 对齐 `ARCHITECTURE_CONTRACTS.md` §3.1 路由 11 (`POST /api/clipboard`)：
//! `{ "target_device_id": string|null, "kind": "text|file", "content": string, "filename": string|null, "client_msg_id": string|null }`。

use std::path::Path;
use std::time::Duration;

use lanvault_core::{
    decrypt_aead, encrypt_aead, MessageSendResponseV2, SymmetricKey, CLIPBOARD_AAD,
};
use reqwest::Client;
use serde::{Deserialize, Serialize};
use tracing::info;

use crate::error::ClientError;

/// 单次剪贴板/快传 JSON 请求体上限（12 MiB，匹配服务端 16 MiB 帧与请求体限制）。
pub const MAX_CLIPBOARD_JSON_BYTES: usize = 12 * 1024 * 1024;

/// 临时文件快传原始字节上限（5 MiB，经十六进制编码与 AEAD 封装后严格不超过 12 MiB JSON 上限）。
pub const MAX_TEMP_FILE_BYTES: u64 = 5 * 1024 * 1024;

/// 对齐契约 `POST /api/clipboard` 请求载荷。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClipboardPushRequest {
    pub target_device_id: Option<String>,
    pub kind: String,
    pub content: String,
    pub filename: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub client_msg_id: Option<String>,
}

/// 对齐契约 `POST /api/clipboard` 响应载荷（v1）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClipboardPushResponse {
    pub delivered_to: usize,
    pub timestamp: i64,
}

/// 经 `lanvault_core::encrypt_aead` 封装的 XChaCha20-Poly1305 加密信封（不含明文哈希，杜绝明文指纹泄露）。
#[derive(Debug, Clone, Serialize, Deserialize)]
struct EncryptedEnvelope {
    /// `[24-byte XNonce || ciphertext || 16-byte Poly1305 tag]` 十六进制编码。
    wire_hex: String,
}

/// 解密后的剪贴板/快传载荷。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DecryptedClipboardItem {
    Text(String),
    File { filename: String, bytes: Vec<u8> },
}

/// 局域网加密剪贴板与临时快传客户端。
pub struct ClipboardClient {
    http: Client,
    endpoint_base_url: String,
    session_cookie: Option<String>,
    channel_key: SymmetricKey,
}

impl ClipboardClient {
    pub fn new(
        endpoint_base_url: String,
        session_cookie: Option<String>,
        channel_key: SymmetricKey,
        pin: crate::transport::PeerFingerprint,
    ) -> Result<Self, ClientError> {
        let http = crate::transport::peer_http_builder(pin)?
            .timeout(Duration::from_secs(20))
            .build()?;
        Ok(Self {
            http,
            endpoint_base_url: endpoint_base_url.trim_end_matches('/').to_string(),
            session_cookie,
            channel_key,
        })
    }

    /// 推送加密剪贴板文本至指定已配对设备（`None` 表示广播至所有在线设备）。
    pub async fn push_text(
        &self,
        target_device_id: Option<String>,
        text: &str,
    ) -> Result<ClipboardPushResponse, ClientError> {
        let envelope = seal_payload(text.as_bytes(), &self.channel_key)?;
        let content = serde_json::to_string(&envelope)?;
        self.send_request(ClipboardPushRequest {
            target_device_id,
            kind: "text".to_string(),
            content,
            filename: None,
            client_msg_id: None,
        })
        .await
    }

    /// v2 幂等文本推送：携带 `client_msg_id`，返回 `MessageSendResponseV2`
    /// （若对端为未回显 `client_msg_id` 的 v1 服务端，则平滑返回空 `client_msg_id` 供上层标记 `unknown_legacy`）。
    pub async fn push_text_with_id(
        &self,
        client_msg_id: &str,
        target_device_id: Option<String>,
        text: &str,
    ) -> Result<MessageSendResponseV2, ClientError> {
        let envelope = seal_payload(text.as_bytes(), &self.channel_key)?;
        let content = serde_json::to_string(&envelope)?;
        self.send_request_v2(ClipboardPushRequest {
            target_device_id,
            kind: "text".to_string(),
            content,
            filename: None,
            client_msg_id: Some(client_msg_id.to_string()),
        })
        .await
    }

    /// v2 幂等文件字节推送：携带 `client_msg_id` 与校验后内存字节，返回 `MessageSendResponseV2`。
    pub async fn push_file_bytes_with_id(
        &self,
        client_msg_id: &str,
        target_device_id: Option<String>,
        filename: &str,
        bytes: &[u8],
    ) -> Result<MessageSendResponseV2, ClientError> {
        if bytes.len() as u64 > MAX_TEMP_FILE_BYTES {
            return Err(ClientError::InvalidInput(format!(
                "temp file exceeds limit ({} > {} bytes)",
                bytes.len(),
                MAX_TEMP_FILE_BYTES
            )));
        }
        let safe_name = sanitize_received_filename(filename)?;
        let envelope = seal_payload(bytes, &self.channel_key)?;
        let content = serde_json::to_string(&envelope)?;
        info!(
            client_msg_id = %client_msg_id,
            filename = %safe_name,
            bytes = bytes.len(),
            "pushing encrypted v2 temp file"
        );
        self.send_request_v2(ClipboardPushRequest {
            target_device_id,
            kind: "file".to_string(),
            content,
            filename: Some(safe_name),
            client_msg_id: Some(client_msg_id.to_string()),
        })
        .await
    }

    /// 推送临时文件至指定已配对设备（校验大小边界后加密发送）。
    pub async fn push_temp_file(
        &self,
        target_device_id: Option<String>,
        file_path: &Path,
    ) -> Result<ClipboardPushResponse, ClientError> {
        let meta = tokio::fs::metadata(file_path).await?;
        if !meta.is_file() {
            return Err(ClientError::InvalidPath {
                path: file_path.to_path_buf(),
                reason: "temp transfer target must be a regular file".to_string(),
            });
        }
        if meta.len() > MAX_TEMP_FILE_BYTES {
            return Err(ClientError::InvalidInput(format!(
                "temp file exceeds limit ({} > {} bytes)",
                meta.len(),
                MAX_TEMP_FILE_BYTES
            )));
        }

        let filename = file_path
            .file_name()
            .ok_or_else(|| ClientError::InvalidPath {
                path: file_path.to_path_buf(),
                reason: "missing file name".to_string(),
            })?
            .to_string_lossy()
            .into_owned();

        let bytes = tokio::fs::read(file_path).await?;
        let envelope = seal_payload(&bytes, &self.channel_key)?;
        let content = serde_json::to_string(&envelope)?;

        info!(filename = %filename, bytes = bytes.len(), "pushing encrypted temp file");
        self.send_request(ClipboardPushRequest {
            target_device_id,
            kind: "file".to_string(),
            content,
            filename: Some(filename),
            client_msg_id: None,
        })
        .await
    }

    /// 解密并校验远端通过 WebSocket `clipboard_received` 推送的加密信封。
    pub fn receive_item(
        &self,
        kind: &str,
        content: &str,
        filename: Option<String>,
    ) -> Result<DecryptedClipboardItem, ClientError> {
        let envelope: EncryptedEnvelope = serde_json::from_str(content)?;
        let plaintext = open_payload(&envelope, &self.channel_key)?;

        match kind {
            "text" => {
                let text = String::from_utf8(plaintext)
                    .map_err(|e| ClientError::InvalidInput(format!("invalid UTF-8 text: {e}")))?;
                Ok(DecryptedClipboardItem::Text(text))
            }
            "file" => {
                let raw_name = filename.ok_or_else(|| {
                    ClientError::InvalidInput("file clipboard item missing filename".to_string())
                })?;
                let safe_name = sanitize_received_filename(&raw_name)?;
                Ok(DecryptedClipboardItem::File {
                    filename: safe_name,
                    bytes: plaintext,
                })
            }
            other => Err(ClientError::InvalidInput(format!(
                "unsupported clipboard kind: {other}"
            ))),
        }
    }

    async fn send_raw_post(
        &self,
        payload: &ClipboardPushRequest,
    ) -> Result<reqwest::Response, ClientError> {
        let body = serde_json::to_vec(payload)?;
        if body.len() > MAX_CLIPBOARD_JSON_BYTES {
            return Err(ClientError::InvalidInput(format!(
                "clipboard JSON payload exceeds limit ({} > {} bytes)",
                body.len(),
                MAX_CLIPBOARD_JSON_BYTES
            )));
        }

        let url = format!("{}/api/clipboard", self.endpoint_base_url);
        let mut req = self
            .http
            .post(&url)
            .header("Content-Type", "application/json")
            .body(body);
        if let Some(cookie) = &self.session_cookie {
            req = req.header("Cookie", format!("lv_session={cookie}"));
        }

        let resp = req.send().await?;
        if !resp.status().is_success() {
            return Err(ClientError::RemoteStatus {
                url,
                status: resp.status().as_u16(),
            });
        }
        Ok(resp)
    }

    async fn send_request(
        &self,
        payload: ClipboardPushRequest,
    ) -> Result<ClipboardPushResponse, ClientError> {
        let resp = self.send_raw_post(&payload).await?;
        let parsed = resp.json::<ClipboardPushResponse>().await?;
        Ok(parsed)
    }

    async fn send_request_v2(
        &self,
        payload: ClipboardPushRequest,
    ) -> Result<MessageSendResponseV2, ClientError> {
        let resp = self.send_raw_post(&payload).await?;
        let raw_json: serde_json::Value = resp.json().await?;
        if raw_json.get("client_msg_id").is_some() {
            Ok(serde_json::from_value::<MessageSendResponseV2>(raw_json)?)
        } else {
            let legacy: ClipboardPushResponse = serde_json::from_value(raw_json)?;
            Ok(MessageSendResponseV2 {
                client_msg_id: String::new(),
                delivered_to: legacy.delivered_to,
                accepted_to: legacy.delivered_to,
                server_ack_at: legacy.timestamp,
                targets: Vec::new(),
            })
        }
    }
}

fn seal_payload(plaintext: &[u8], key: &SymmetricKey) -> Result<EncryptedEnvelope, ClientError> {
    let wire = encrypt_aead(key, plaintext, CLIPBOARD_AAD)?;
    Ok(EncryptedEnvelope {
        wire_hex: hex::encode(wire),
    })
}

fn open_payload(envelope: &EncryptedEnvelope, key: &SymmetricKey) -> Result<Vec<u8>, ClientError> {
    let wire = hex::decode(&envelope.wire_hex)
        .map_err(|e| ClientError::Crypto(format!("invalid clipboard wire hex: {e}")))?;
    let plaintext = decrypt_aead(key, &wire, CLIPBOARD_AAD)?;
    Ok(plaintext)
}

fn sanitize_received_filename(raw: &str) -> Result<String, ClientError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err(ClientError::InvalidInput(
            "clipboard filename must not be empty or contain NUL".to_string(),
        ));
    }
    let basename = trimmed.rsplit(['/', '\\']).next().unwrap_or("").trim();
    if basename.is_empty()
        || basename == "."
        || basename == ".."
        || basename.chars().any(|c| c.is_control())
    {
        return Err(ClientError::InvalidInput(format!(
            "unsafe clipboard filename `{raw}`"
        )));
    }
    Ok(basename.to_string())
}

/// 工业级流式分片直传客户端（突破 5 MiB JSON 限制，支持任意大文件 + 断点续传 + 分片 BLAKE3 校验）。
const TRANSFER_PART_SIZE: u64 = 2 * 1024 * 1024;

struct PreparedTransfer {
    filename: String,
    size: u64,
    hash: String,
    part_hashes: Vec<[u8; 32]>,
}

impl PreparedTransfer {
    fn read(path: &Path) -> Result<Self, ClientError> {
        use std::io::Read;

        let mut file = std::fs::File::open(path)?;
        let before = file.metadata()?;
        if !before.is_file() || before.len() > lanvault_core::MAX_TRANSFER_FILE_BYTES {
            return Err(ClientError::InvalidInput(
                "quick transfer requires a regular file no larger than 16 GiB".into(),
            ));
        }

        let size = before.len();
        let part_size = TRANSFER_PART_SIZE as usize;
        let mut buffer = vec![0; part_size];
        let mut hasher = lanvault_core::Blake3Hasher::new();
        let mut part_hashes = Vec::new();
        for i in 0..size.div_ceil(TRANSFER_PART_SIZE).max(1) {
            let len = (size - i * TRANSFER_PART_SIZE).min(TRANSFER_PART_SIZE) as usize;
            let bytes = &mut buffer[..len];
            file.read_exact(bytes)?;
            hasher.update(bytes);
            part_hashes.push(lanvault_core::blake3_hash(bytes));
        }
        let after = file.metadata()?;
        if after.len() != size || before.modified().ok() != after.modified().ok() {
            return Err(ClientError::InvalidInput(
                "source file changed while preparing its transfer".into(),
            ));
        }
        Ok(Self {
            filename: path.file_name().and_then(|name| name.to_str()).unwrap_or("file").into(),
            size,
            hash: hasher.finalize().to_hex().to_string(),
            part_hashes,
        })
    }
}

pub struct ResumableFileTransferClient {
    http: Client,
    endpoint_base_url: String,
    session_cookie: Option<String>,
}

impl ResumableFileTransferClient {
    pub fn new(
        endpoint_base_url: String,
        session_cookie: Option<String>,
        pin: crate::transport::PeerFingerprint,
    ) -> Result<Self, ClientError> {
        let http = crate::transport::peer_http_builder(pin)?
            .pool_max_idle_per_host(8)
            .tcp_nodelay(true)
            .build()?;
        Ok(Self {
            http,
            endpoint_base_url: endpoint_base_url.trim_end_matches('/').to_string(),
            session_cookie,
        })
    }

    pub async fn send_file_resumable(&self, file_path: &Path) -> Result<(), ClientError> {
        let prepared = Self::prepare_file(file_path).await?;
        let transfer_id = Self::file_fingerprint(&prepared);
        self.send_with_reconciliation(file_path, &transfer_id, &prepared).await
    }

    /// A queued file has a durable id and a complete BLAKE3 computed while staging.
    /// Query the receiver before reading any data. Only missing parts are read and
    /// hashed. The receiver also checks the original full digest before committing.
    pub(crate) async fn send_staged(
        &self,
        file_path: &Path,
        message: &lanvault_core::MessageOutboxRecord,
    ) -> Result<(), ClientError> {
        let meta = tokio::fs::symlink_metadata(file_path).await?;
        if !meta.is_file() || meta.len() != message.size_bytes
            || message.size_bytes > lanvault_core::MAX_TRANSFER_FILE_BYTES
        {
            return Err(ClientError::InvalidInput("staged file size or type changed".into()));
        }
        let hash = message.file_hash_hex.clone().ok_or_else(|| {
            ClientError::InvalidInput("missing staged file digest".into())
        })?;
        let prepared = PreparedTransfer {
            filename: message.title.clone(),
            size: message.size_bytes,
            hash,
            part_hashes: Vec::new(),
        };
        // The receiver scopes this id to the sender. Replaying a lost commit
        // response or restarting the app must not allocate a second destination.
        self.send_with_reconciliation(file_path, &message.client_msg_id, &prepared).await
    }

    pub async fn send_file_resumable_with_state(
        &self,
        file_path: &Path,
        db: &std::sync::Arc<lanvault_core::Database>,
        peer_id: &str,
    ) -> Result<(), ClientError> {
        let prepared = Self::prepare_file(file_path).await?;
        let fingerprint = Self::file_fingerprint(&prepared);
        let slot_content = format!("{peer_id}\\0{}", file_path.to_string_lossy());
        let slot = format!("outgoing_transfer:{}", hex::encode(lanvault_core::blake3_hash(slot_content.as_bytes())));
        let begin_db = std::sync::Arc::clone(db);
        let begin_slot = slot.clone();
        let begin_fingerprint = fingerprint.clone();
        let id = tokio::task::spawn_blocking(move || begin_db.begin_outgoing_transfer(&begin_slot, &begin_fingerprint))
            .await
            .map_err(|err| ClientError::Io(std::io::Error::other(err)))??;

        self.send_with_reconciliation(file_path, &id, &prepared).await?;

        let finish_db = std::sync::Arc::clone(db);
        tokio::task::spawn_blocking(move || finish_db.finish_outgoing_transfer(&slot, &id, &fingerprint))
            .await
            .map_err(|err| ClientError::Io(std::io::Error::other(err)))??;
        Ok(())
    }

    async fn prepare_file(file_path: &Path) -> Result<PreparedTransfer, ClientError> {
        let source = file_path.to_path_buf();
        tokio::task::spawn_blocking(move || PreparedTransfer::read(&source))
            .await
            .map_err(|err| ClientError::Io(std::io::Error::other(err)))?
    }

    fn file_fingerprint(prepared: &PreparedTransfer) -> String {
        let seed = format!("{}:{}:{}", prepared.filename, prepared.size, prepared.hash);
        hex::encode(&lanvault_core::blake3_hash(seed.as_bytes())[..16])
    }

    async fn send_with_reconciliation(
        &self,
        file_path: &Path,
        transfer_id: &str,
        prepared: &PreparedTransfer,
    ) -> Result<(), ClientError> {
        let result = self.send_prepared(file_path, transfer_id, prepared).await;
        if let Err(ClientError::RemoteRejected { status: 409, body }) = &result {
            if serde_json::from_str::<serde_json::Value>(body)
                .ok()
                .and_then(|reply| reply["error"].as_str().map(str::to_owned))
                .as_deref()
                == Some(lanvault_core::TRANSFER_STAGING_RESET)
            {
                return self.send_prepared(file_path, transfer_id, prepared).await;
            }
        }
        result
    }

    async fn send_prepared(
        &self,
        file_path: &Path,
        transfer_id: &str,
        file: &PreparedTransfer,
    ) -> Result<(), ClientError> {
        const PARALLEL_PARTS: usize = 4;
        #[derive(Deserialize)]
        struct InitResponse {
            transfer_id: String,
            total_parts: u64,
            received_parts: Vec<u64>,
        }

        let init_url = format!("{}/api/transfers/init", self.endpoint_base_url);
        let init = self.http.post(init_url)
            .timeout(Duration::from_secs(60))
            .json(&serde_json::json!({
                "transfer_id": transfer_id,
                "filename": file.filename,
                "total_size": file.size,
                "chunk_size": TRANSFER_PART_SIZE,
                "file_blake3_hex": file.hash,
            }));
        let init_data: InitResponse =
            send_transfer_request(init, self.session_cookie.as_deref()).await?.json().await?;
        if init_data.transfer_id != transfer_id
            || init_data.total_parts != file.size.div_ceil(TRANSFER_PART_SIZE).max(1)
            || init_data.received_parts.iter().any(|&index| index >= init_data.total_parts)
        {
            return Err(ClientError::InvalidInput("invalid transfer progress from receiver".into()));
        }
        let received: std::collections::HashSet<_> = init_data.received_parts.into_iter().collect();

        let mut parts = tokio::task::JoinSet::new();
        for index in 0..init_data.total_parts {
            if received.contains(&index) {
                continue;
            }
            let expected_hash = file.part_hashes.get(index as usize).copied();
            if parts.len() == PARALLEL_PARTS {
                parts.join_next().await.expect("pending part")
                    .map_err(|err| ClientError::Io(std::io::Error::other(err)))??;
            }
            let offset = index * TRANSFER_PART_SIZE;
            let len = (file.size - offset).min(TRANSFER_PART_SIZE) as usize;
            let path = file_path.to_path_buf();
            let http = self.http.clone();
            let cookie = self.session_cookie.clone();
            let url = format!("{}/api/transfers/{transfer_id}/parts/{index}", self.endpoint_base_url);
            parts.spawn(async move {
                let (bytes, part_hash) = tokio::task::spawn_blocking(move || -> Result<_, ClientError> {
                    use std::io::{Read, Seek, SeekFrom};

                    let mut bytes = vec![0; len];
                    if len != 0 {
                        let mut source = std::fs::File::open(path)?;
                        source.seek(SeekFrom::Start(offset))?;
                        source.read_exact(&mut bytes)?;
                    }
                    let part_hash = lanvault_core::blake3_hash(&bytes);
                    if expected_hash.is_some_and(|expected| expected != part_hash) {
                        return Err(ClientError::InvalidInput(
                            "source file changed while uploading its parts".into(),
                        ));
                    }
                    Ok((bytes, part_hash))
                })
                .await
                .map_err(|err| ClientError::Io(std::io::Error::other(err)))??;
                let request = http.put(url)
                    .timeout(Duration::from_secs(300))
                    .header("Content-Type", "application/octet-stream")
                    .header("X-LanVault-Part-Blake3", hex::encode(part_hash))
                    .body(bytes);
                send_transfer_request(request, cookie.as_deref()).await?;
                Ok::<(), ClientError>(())
            });
        }
        while let Some(part) = parts.join_next().await {
            part.map_err(|err| ClientError::Io(std::io::Error::other(err)))??;
        }

        let url = format!("{}/api/transfers/{transfer_id}/commit", self.endpoint_base_url);
        let commit = self.http.post(url).timeout(Duration::from_secs(30 * 60));
        #[derive(Deserialize)]
        struct CommitResponse {
            ok: bool,
            size_bytes: u64,
        }
        let ack: CommitResponse =
            send_transfer_request(commit, self.session_cookie.as_deref()).await?.json().await?;
        if !ack.ok || ack.size_bytes != file.size {
            return Err(ClientError::InvalidInput("invalid transfer commit receipt".into()));
        }
        Ok(())
    }
}


async fn send_transfer_request(
    mut request: reqwest::RequestBuilder,
    session: Option<&str>,
) -> Result<reqwest::Response, ClientError> {
    if let Some(session) = session {
        request = request.header("Cookie", format!("lv_session={session}"));
    }
    let reply = crate::transport::send_with_retry(request).await?;
    if !reply.status().is_success() {
        return Err(ClientError::RemoteRejected {
            status: reply.status().as_u16(),
            body: reply.text().await.unwrap_or_default(),
        });
    }
    Ok(reply)
}
