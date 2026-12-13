//! 持久化非阻塞多目标消息发件箱引擎 (`message_outbox` / `message_outbox_targets`)。
//!
//! 职责：
//! - `enqueue_text_message` / `enqueue_file_message`：立即冻结目标集合并持久化至 SQLite
//!   （文件流式暂存，超出剪贴板限制时走分片传输），返回 `MessageOutboxRecord`；
//! - `retry_failed_outbox_message`：仅重置失败目标为待重试，已成功目标绝不重复发送；
//! - `dispatch_pending_outbox`：基于 `tokio::sync::Semaphore` 的有界并发后台投递，
//!   断网保留待发，遇到会话过期时由宿主续签，兼容 v1 服务端返回 `unknown_legacy`。

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::Path;
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use futures_util::stream::{FuturesUnordered, StreamExt};
use lanvault_core::{
    blake3_hash, Blake3Hasher, Database, MessageOutboxRecord, MessageOutboxTargetRecord,
    SymmetricKey, MAX_TRANSFER_FILE_BYTES,
};
use serde::{Deserialize, Serialize};
use tokio::sync::Semaphore;
use uuid::Uuid;

use crate::clipboard::{ClipboardClient, ResumableFileTransferClient, MAX_TEMP_FILE_BYTES};
use crate::error::ClientError;

/// Retry short interruptions promptly; a sleeping device should not cause busy polling.
pub const OUTBOX_BACKOFF_SECS: [i64; 6] = [2, 5, 15, 30, 60, 120];

/// 默认最大瞬态重试次数。
pub const OUTBOX_MAX_TRANSIENT_RETRIES: i64 = 36;

/// 入队时冻结的目标设备快照。
#[derive(Clone)]
pub struct FrozenOutboxTarget {
    pub device_id: String,
    pub device_name: String,
    pub endpoint_base_url: String,
    pub session_cookie: Option<String>,
    pub channel_key: SymmetricKey,
}

/// 发件箱调度配置。
#[derive(Debug, Clone)]
pub struct OutboxDispatchConfig {
    pub batch_limit: usize,
    pub max_transient_retries: i64,
    pub backoff_secs: Vec<i64>,
}

impl Default for OutboxDispatchConfig {
    fn default() -> Self {
        Self {
            batch_limit: 64,
            max_transient_retries: OUTBOX_MAX_TRANSIENT_RETRIES,
            backoff_secs: OUTBOX_BACKOFF_SECS.to_vec(),
        }
    }
}

/// 单轮发件箱调度汇总报告。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct OutboxDispatchReport {
    pub attempted: usize,
    pub sent: usize,
    pub scheduled_retry: usize,
    pub failed: usize,
    pub unknown_legacy: usize,
}

/// 将文本消息与冻结目标集合原子写入发件箱，不阻塞网络发送。
pub fn enqueue_text_message(
    db: &Database,
    conversation_key: &str,
    targets: &[FrozenOutboxTarget],
    text: &str,
) -> Result<MessageOutboxRecord, ClientError> {
    if conversation_key.trim().is_empty() {
        return Err(ClientError::InvalidInput(
            "conversation_key must not be empty".to_string(),
        ));
    }
    if text.is_empty() {
        return Err(ClientError::InvalidInput(
            "text message content must not be empty".to_string(),
        ));
    }
    if targets.is_empty() {
        return Err(ClientError::InvalidInput(
            "outbox message must have at least one target".to_string(),
        ));
    }

    let now = unix_now_secs();
    let client_msg_id = Uuid::new_v4().to_string();
    let title: String = text.chars().take(64).collect();
    let mut record = MessageOutboxRecord {
        client_msg_id: client_msg_id.clone(),
        local_seq: 0,
        session_key: conversation_key.to_string(),
        kind: "text".to_string(),
        title,
        content: Some(text.to_string()),
        file_path: None,
        file_hash_hex: None,
        size_bytes: text.len() as u64,
        overall_status: "sending".to_string(),
        created_at: now,
        updated_at: now,
    };

    let target_records = build_target_records(&client_msg_id, targets, now);
    let seq = db.enqueue_outbox_message(&record, &target_records)?;
    record.local_seq = seq;
    Ok(record)
}

/// Freeze bytes and digest together. The database never references an unfinished copy.
pub fn enqueue_file_message(
    db: &Database,
    staging_dir: &Path,
    conversation_key: &str,
    targets: &[FrozenOutboxTarget],
    file_path: &Path,
) -> Result<MessageOutboxRecord, ClientError> {
    if conversation_key.trim().is_empty() {
        return Err(ClientError::InvalidInput(
            "conversation_key must not be empty".to_string(),
        ));
    }
    if targets.is_empty() {
        return Err(ClientError::InvalidInput(
            "outbox file message must have at least one target".to_string(),
        ));
    }

    let meta = fs::symlink_metadata(file_path).map_err(|err| ClientError::InvalidPath {
        path: file_path.to_path_buf(),
        reason: format!("cannot stat outbox file: {err}"),
    })?;
    if !meta.file_type().is_file() {
        return Err(ClientError::InvalidPath {
            path: file_path.to_path_buf(),
            reason: "outbox file must be a regular file".to_string(),
        });
    }
    if meta.len() > MAX_TRANSFER_FILE_BYTES {
        return Err(ClientError::InvalidInput(format!(
            "outbox file exceeds limit ({} > {} bytes)",
            meta.len(),
            MAX_TRANSFER_FILE_BYTES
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

    let client_msg_id = Uuid::new_v4().to_string();
    fs::create_dir_all(staging_dir)?;
    let staged_path = staging_dir.join(format!("{client_msg_id}.payload"));
    let mut source = File::open(file_path)?;
    let mut staged = File::create_new(&staged_path)?;
    let result = (|| -> Result<_, ClientError> {
        let mut hash = Blake3Hasher::new();
        let mut buf = vec![0; 256 * 1024];
        let mut remaining = meta.len();
        while remaining != 0 {
            let len = remaining.min(buf.len() as u64) as usize;
            source.read_exact(&mut buf[..len])?;
            hash.update(&buf[..len]);
            staged.write_all(&buf[..len])?;
            remaining -= len as u64;
        }
        let after = source.metadata()?;
        if after.len() != meta.len() || after.modified().ok() != meta.modified().ok() {
            return Err(ClientError::InvalidInput("source file changed while staging".into()));
        }
        staged.sync_all()?;
        Ok(hash.finalize().to_hex().to_string())
    })();
    drop(staged);
    let hash_hex = match result {
        Ok(value) => value,
        Err(error) => {
            let _ = fs::remove_file(&staged_path);
            return Err(error);
        }
    };

    let now = unix_now_secs();
    let mut record = MessageOutboxRecord {
        client_msg_id: client_msg_id.clone(),
        local_seq: 0,
        session_key: conversation_key.to_string(),
        kind: "file".to_string(),
        title: filename,
        content: None,
        file_path: Some(staged_path.to_string_lossy().into_owned()),
        file_hash_hex: Some(hash_hex),
        size_bytes: meta.len(),
        overall_status: "sending".to_string(),
        created_at: now,
        updated_at: now,
    };

    let mut target_records = build_target_records(&client_msg_id, targets, now);
    if meta.len() > MAX_TEMP_FILE_BYTES {
        for target in &mut target_records {
            target.channel = "transfer".into();
        }
    }
    record.local_seq = db.enqueue_outbox_message(&record, &target_records).inspect_err(|_| {
        let _ = fs::remove_file(&staged_path);
    })?;
    Ok(record)
}

/// 仅将 `client_msg_id` 下状态为 `failed` 的目标重置为待发送（已成功目标保持不变）。
pub fn retry_failed_outbox_message(
    db: &Database,
    client_msg_id: &str,
) -> Result<usize, ClientError> {
    Ok(db.reset_failed_outbox_targets_for_retry(client_msg_id)?)
}

enum DispatchOutcome {
    Sent,
    UnknownLegacy,
    TransientError {
        error_code: String,
        error_message: String,
    },
    PermanentError {
        error_code: String,
        error_message: String,
    },
}

/// 调度执行所有到期的待发送发件箱目标（有界并发 + 指数退避 + 暂存文件 BLAKE3 校验）。
pub async fn dispatch_pending_outbox<F>(
    db: &Database,
    resolve_session: F,
    max_concurrency: usize,
) -> Result<OutboxDispatchReport, ClientError>
where
    F: Fn(
        &str,
    ) -> Option<(
        String,
        String,
        SymmetricKey,
        crate::transport::PeerFingerprint,
    )>,
{
    dispatch_pending_outbox_with_config(
        db,
        resolve_session,
        max_concurrency,
        &OutboxDispatchConfig::default(),
    )
    .await
}

/// 使用自定义退避与批量配置调度待发送发件箱目标。
pub async fn dispatch_pending_outbox_with_config<F>(
    db: &Database,
    resolve_session: F,
    max_concurrency: usize,
    config: &OutboxDispatchConfig,
) -> Result<OutboxDispatchReport, ClientError>
where
    F: Fn(
        &str,
    ) -> Option<(
        String,
        String,
        SymmetricKey,
        crate::transport::PeerFingerprint,
    )>,
{
    dispatch_outbox_channel(
        db,
        None,
        |id, expired| {
            std::future::ready(Ok(if expired.is_none() {
                resolve_session(&id)
            } else {
                None
            }))
        },
        max_concurrency,
        config,
    )
    .await
}

pub type OutboxSession = (
    String,
    String,
    SymmetricKey,
    crate::transport::PeerFingerprint,
);

/// The host can refresh a rejected session once. A rejected renewal leaves
/// authorization errors terminal; a network failure keeps the original target queued.
pub async fn dispatch_outbox_channel<F, Fut>(
    db: &Database,
    channel: Option<&str>,
    resolve_session: F,
    max_concurrency: usize,
    config: &OutboxDispatchConfig,
) -> Result<OutboxDispatchReport, ClientError>
where
    F: Fn(String, Option<String>) -> Fut,
    Fut: std::future::Future<Output = Result<Option<OutboxSession>, String>>,
{
    let pending_targets =
        db.list_due_outbox_channel(unix_now_secs(), config.batch_limit, channel)?;
    if pending_targets.is_empty() {
        return Ok(OutboxDispatchReport::default());
    }

    // Pending retries can be older than the visible history window. Fetch only
    // this batch's indexed message IDs and share payloads between recipients.
    let mut messages = HashMap::new();

    let sem = Arc::new(Semaphore::new(max_concurrency.max(1)));
    let mut inflight = FuturesUnordered::new();

    for target in pending_targets {
        let msg = match messages.entry(target.client_msg_id.clone()) {
            std::collections::hash_map::Entry::Occupied(entry) => Arc::clone(entry.get()),
            std::collections::hash_map::Entry::Vacant(entry) => {
                Arc::clone(entry.insert(Arc::new(db.get_outbox_message(&target.client_msg_id)?)))
            }
        };
        let resolve = &resolve_session;
        let sem_clone = Arc::clone(&sem);

        inflight.push(async move {
            let _permit = sem_clone
                .acquire_owned()
                .await
                .expect("outbox semaphore open");
            let mut expired = None;
            let outcome = loop {
                let session = match resolve(target.target_device_id.clone(), expired.clone()).await {
                    Ok(None) if expired.is_some() => break DispatchOutcome::PermanentError {
                        error_code: "http_401".into(),
                        error_message: "设备授权失效，请检查配对状态".into(),
                    },
                    Ok(session) => session,
                    Err(error_message) => break DispatchOutcome::TransientError {
                        error_code: "session_refresh".into(), error_message,
                    },
                };
                let cookie = session.as_ref().map(|s| s.1.clone());
                let outcome = deliver_single_target(&msg, &target, session).await;
                if expired.is_none()
                    && matches!(&outcome, DispatchOutcome::PermanentError { error_code, .. } if error_code == "http_401")
                    && cookie.is_some()
                {
                    expired = cookie;
                    continue;
                }
                break outcome;
            };
            (target, outcome)
        });
    }

    let mut report = OutboxDispatchReport::default();
    while let Some((target, outcome)) = inflight.next().await {
        report.attempted += 1;
        let next_attempt = target.attempt_count.saturating_add(1);
        match outcome {
            DispatchOutcome::Sent => {
                let overall = db.update_outbox_target_status(
                    &target.client_msg_id,
                    &target.target_device_id,
                    "sent",
                    None,
                    None,
                    next_attempt,
                    None,
                )?;
                // Keep the immutable payload while any recipient still needs it.
                if overall == "sent" {
                    if let Some(path) = messages[&target.client_msg_id].file_path.as_deref() {
                        let expected_name = format!("{}.payload", target.client_msg_id);
                        if Path::new(path).file_name() == Some(expected_name.as_ref()) {
                            if let Err(err) = tokio::fs::remove_file(path).await {
                                tracing::warn!(error = %err, "could not release sent outbox payload");
                            }
                        }
                    }
                }
                report.sent += 1;
            }
            DispatchOutcome::UnknownLegacy => {
                db.update_outbox_target_status(
                    &target.client_msg_id,
                    &target.target_device_id,
                    "unknown_legacy",
                    None,
                    Some("remote v1 server did not echo client_msg_id"),
                    next_attempt,
                    None,
                )?;
                report.unknown_legacy += 1;
            }
            DispatchOutcome::PermanentError {
                error_code,
                error_message,
            } => {
                db.update_outbox_target_status(
                    &target.client_msg_id,
                    &target.target_device_id,
                    "failed",
                    Some(&error_code),
                    Some(&error_message),
                    next_attempt,
                    None,
                )?;
                report.failed += 1;
            }
            DispatchOutcome::TransientError {
                error_code,
                error_message,
            } => {
                if next_attempt > config.max_transient_retries {
                    db.update_outbox_target_status(
                        &target.client_msg_id,
                        &target.target_device_id,
                        "failed",
                        Some(&error_code),
                        Some(&error_message),
                        next_attempt,
                        None,
                    )?;
                    report.failed += 1;
                } else {
                    let backoff_idx = usize::try_from(next_attempt - 1)
                        .unwrap_or(0)
                        .min(config.backoff_secs.len().saturating_sub(1));
                    let delay = config.backoff_secs.get(backoff_idx).copied().unwrap_or(30);
                    let retry_at = unix_now_secs() + delay;
                    db.update_outbox_target_status(
                        &target.client_msg_id,
                        &target.target_device_id,
                        "pending",
                        Some(&error_code),
                        Some(&error_message),
                        next_attempt,
                        Some(retry_at),
                    )?;
                    report.scheduled_retry += 1;
                }
            }
        }
    }

    Ok(report)
}

async fn deliver_single_target(
    msg: &MessageOutboxRecord,
    target: &MessageOutboxTargetRecord,
    resolved: Option<(
        String,
        String,
        SymmetricKey,
        crate::transport::PeerFingerprint,
    )>,
) -> DispatchOutcome {
    let Some((endpoint_base_url, session_cookie, channel_key, pin)) = resolved else {
        return DispatchOutcome::TransientError {
            error_code: "session_unavailable".to_string(),
            error_message: format!("no active session for target `{}`", target.target_device_id),
        };
    };

    let cookie_opt = if session_cookie.is_empty() {
        None
    } else {
        Some(session_cookie)
    };
    if msg.kind == "file" && msg.size_bytes > MAX_TEMP_FILE_BYTES {
        let Some(path) = msg.file_path.as_deref() else {
            return DispatchOutcome::PermanentError {
                error_code: "missing_staged_file".into(),
                error_message: "file outbox message has no staged file_path".into(),
            };
        };
        let result = match ResumableFileTransferClient::new(endpoint_base_url, cookie_opt, pin) {
            Ok(client) => client.send_staged(Path::new(path), msg).await,
            Err(err) => Err(err),
        };
        return match result {
            Ok(()) => DispatchOutcome::Sent,
            Err(err) => classify_send_error(err),
        };
    }
    let client = match ClipboardClient::new(endpoint_base_url, cookie_opt, channel_key, pin) {
        Ok(c) => c,
        Err(err) => {
            return DispatchOutcome::PermanentError {
                error_code: "client_init_failed".to_string(),
                error_message: err.to_string(),
            };
        }
    };

    let send_res = match msg.kind.as_str() {
        "text" => {
            let Some(text) = msg.content.as_deref() else {
                return DispatchOutcome::PermanentError {
                    error_code: "missing_content".to_string(),
                    error_message: "text outbox message has no content".to_string(),
                };
            };
            client
                .push_text_with_id(
                    &msg.client_msg_id,
                    Some(target.target_device_id.clone()),
                    text,
                )
                .await
        }
        "file" => {
            let Some(staged_path) = msg.file_path.as_deref() else {
                return DispatchOutcome::PermanentError {
                    error_code: "missing_staged_file".to_string(),
                    error_message: "file outbox message has no staged file_path".to_string(),
                };
            };
            let bytes = match tokio::fs::read(staged_path).await {
                Ok(b) => b,
                Err(err) => {
                    return DispatchOutcome::PermanentError {
                        error_code: "staged_file_unreadable".to_string(),
                        error_message: format!("cannot read staged file `{staged_path}`: {err}"),
                    };
                }
            };
            if let Some(expected_hex) = msg.file_hash_hex.as_deref() {
                let actual_hex = hex::encode(blake3_hash(&bytes));
                if actual_hex != expected_hex {
                    return DispatchOutcome::PermanentError {
                        error_code: "staged_file_corrupt".to_string(),
                        error_message: format!(
                            "staged file BLAKE3 mismatch (expected {expected_hex}, got {actual_hex})"
                        ),
                    };
                }
            }
            client
                .push_file_bytes_with_id(
                    &msg.client_msg_id,
                    Some(target.target_device_id.clone()),
                    &msg.title,
                    &bytes,
                )
                .await
        }
        other => {
            return DispatchOutcome::PermanentError {
                error_code: "unsupported_kind".to_string(),
                error_message: format!("unsupported outbox message kind `{other}`"),
            };
        }
    };

    match send_res {
        Ok(resp) => classify_receipt(&msg.client_msg_id, &target.target_device_id, resp),
        Err(err) => classify_send_error(err),
    }
}

fn classify_send_error(err: ClientError) -> DispatchOutcome {
    match err {
        ClientError::RemoteStatus { status, url } if is_permanent_http_status(status) => {
            DispatchOutcome::PermanentError {
                error_code: format!("http_{status}"),
                error_message: format!("remote `{url}` rejected message with HTTP {status}"),
            }
        }
        ClientError::RemoteRejected { status, body } if is_permanent_http_status(status) => {
            DispatchOutcome::PermanentError {
                error_code: format!("http_{status}"),
                error_message: body,
            }
        }
        ClientError::InvalidInput(_) | ClientError::Io(_) | ClientError::Crypto(_) => {
            DispatchOutcome::PermanentError {
                error_code: "local_payload".into(),
                error_message: err.to_string(),
            }
        }
        err => DispatchOutcome::TransientError {
            error_code: "transport_error".to_string(),
            error_message: err.to_string(),
        },
    }
}

fn classify_receipt(
    message_id: &str,
    device_id: &str,
    receipt: lanvault_core::MessageSendResponseV2,
) -> DispatchOutcome {
    if receipt.client_msg_id.is_empty() {
        return DispatchOutcome::UnknownLegacy;
    }
    let invalid = || DispatchOutcome::PermanentError {
        error_code: "invalid_receipt".into(),
        error_message: "receipt does not confirm this message and recipient".into(),
    };
    if receipt.client_msg_id != message_id {
        return invalid();
    }
    let Some(ack) = receipt
        .targets
        .into_iter()
        .find(|t| t.target_device_id == device_id)
    else {
        return invalid();
    };
    match ack.status.as_str() {
        "delivered" if receipt.delivered_to > 0 => DispatchOutcome::Sent,
        "offline" => DispatchOutcome::TransientError {
            error_code: ack.error_code.unwrap_or_else(|| "peer_offline".into()),
            error_message: ack.error_message.unwrap_or_else(|| "target offline".into()),
        },
        "failed" | "revoked" => DispatchOutcome::PermanentError {
            error_code: ack.error_code.unwrap_or_else(|| "delivery_failed".into()),
            error_message: ack.error_message.unwrap_or(ack.status),
        },
        _ => invalid(),
    }
}

fn is_permanent_http_status(status: u16) -> bool {
    matches!(status, 400 | 401 | 403 | 404 | 413 | 422 | 507)
}

fn build_target_records(
    client_msg_id: &str,
    targets: &[FrozenOutboxTarget],
    now: i64,
) -> Vec<MessageOutboxTargetRecord> {
    let mut seen = HashSet::with_capacity(targets.len());
    let mut records = Vec::with_capacity(targets.len());
    for t in targets {
        if !seen.insert(t.device_id.clone()) {
            continue;
        }
        records.push(MessageOutboxTargetRecord {
            client_msg_id: client_msg_id.to_string(),
            target_device_id: t.device_id.clone(),
            channel: "clipboard".to_string(),
            status: "pending".to_string(),
            error_code: None,
            error_message: None,
            attempt_count: 0,
            next_retry_at: None,
            updated_at: now,
        });
    }
    records
}

fn unix_now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn delivery_requires_matching_successful_target_ack() {
        let receipt = |id: &str, target: &str, status: &str| lanvault_core::MessageSendResponseV2 {
            client_msg_id: id.to_string(),
            delivered_to: usize::from(status == "delivered"),
            accepted_to: usize::from(status == "delivered"),
            server_ack_at: 1,
            targets: vec![lanvault_core::MessageTargetAck {
                target_device_id: target.to_string(),
                status: status.to_string(),
                error_code: None,
                error_message: None,
            }],
        };
        let check = |reply| classify_receipt("m", "peer", reply);
        assert!(matches!(
            check(receipt("m", "peer", "delivered")),
            DispatchOutcome::Sent
        ));
        assert!(matches!(
            check(receipt("m", "peer", "offline")),
            DispatchOutcome::TransientError { .. }
        ));
        assert!(matches!(
            check(receipt("", "peer", "delivered")),
            DispatchOutcome::UnknownLegacy
        ));
        for bad in [
            receipt("m", "peer", "revoked"),
            receipt("m", "peer", "failed"),
            receipt("m", "other", "delivered"),
            receipt("wrong", "peer", "delivered"),
        ] {
            assert!(matches!(check(bad), DispatchOutcome::PermanentError { .. }));
        }
    }
}
