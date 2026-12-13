//! Reconcile two explicitly selected folders. The owner grants access to one
//! paired device; the initiating device retains the last agreed version vector.
use crate::api::{self, ActivePeerSession, FfiRuntimeState};
use anyhow::{anyhow, bail, Context, Result};
use lanvault_core::Database;
use lanvault_server::web::paired_folder::{self, Grant, Index, Listing, RequestPart, Root, PART};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{collections::BTreeSet, path::Path, sync::Arc, time::Duration};

pub(crate) fn key(id: &str) -> String {
    format!("paired-folders-v1:{id}")
}
#[derive(Serialize, Deserialize)]
struct Pair {
    local: Root,
    grant: String,
    base: Index,
    status: String,
}
fn load(db: &Database, id: &str) -> Result<Option<Pair>> {
    Ok(db
        .get_setting(&key(id))?
        .map(|raw| serde_json::from_str(&raw))
        .transpose()?)
}
fn save(db: &Database, id: &str, pair: &Pair) -> Result<()> {
    db.set_setting(&key(id), &serde_json::to_string(pair)?)?;
    Ok(())
}
fn overlaps(a: &Path, b: &Path) -> bool {
    a.starts_with(b) || b.starts_with(a)
}
fn check_path(db: &Database, path: &Path) -> Result<()> {
    if let Ok(private) = api::client_data_dir().canonicalize() {
        if overlaps(path, &private) {
            bail!("不能共享应用数据目录或它的上级目录")
        }
    }
    for v in db.list_all_volumes()? {
        if let Ok(vault) = Path::new(&v.mount_path).canonicalize() {
            if overlaps(path, &vault) {
                bail!("同步目录不能与存储池重叠")
            }
        }
    }
    Ok(())
}
async fn call(
    app: &Arc<FfiRuntimeState>,
    peer: &mut ActivePeerSession,
    cmd: &RequestPart,
    bytes: Vec<u8>,
) -> Result<reqwest::Response> {
    let req = |p: &ActivePeerSession| {
        p.http
            .post(format!("{}/api/paired-folder", p.endpoint_base_url))
            .timeout(Duration::from_secs(120))
            .query(cmd)
            .header(
                "Cookie",
                format!(
                    "lv_session={}",
                    p.session_cookie.as_deref().unwrap_or_default()
                ),
            )
    };
    let mut res = req(peer).body(bytes.clone()).send().await?;
    if res.status().as_u16() == 401 {
        *peer = api::renew_peer_session(app, peer).await?;
        res = req(peer).body(bytes).send().await?;
    }
    match res.status().as_u16() {
        403 => bail!("对端未授权或已收回此目录，请在对端设备详情中重新授权"),
        404 => bail!("对端版本不支持双向目录"),
        409 => bail!("对端文件已变化或目录不可用，未覆盖原件"),
        _ => Ok(res.error_for_status()?),
    }
}
async fn list(app: &Arc<FfiRuntimeState>, peer: &mut ActivePeerSession) -> Result<Listing> {
    let cmd = RequestPart {
        action: "list".into(),
        ..Default::default()
    };
    let mut response = call(app, peer, &cmd, Vec::new()).await?;
    let mut data = Vec::new();
    while let Some(part) = response.chunk().await? {
        if data.len() + part.len() > 32 * 1024 * 1024 {
            bail!("远端目录清单过大")
        }
        data.extend_from_slice(&part);
    }
    Ok(serde_json::from_slice(&data)?)
}

async fn reconcile(
    app: &Arc<FfiRuntimeState>,
    peer: &mut ActivePeerSession,
    pair: &mut Pair,
    remote: Listing,
) -> Result<String> {
    if remote.grant != pair.grant {
        bail!("对端已更换授权目录，请重新选择本机目录确认绑定")
    }
    let local = pair.local.clone();
    let files = tokio::task::spawn_blocking(move || local.index()).await??;
    let paths: BTreeSet<_> = files.keys().chain(remote.files.keys()).cloned().collect();
    let mut conflicts = vec![];
    let mut pushed = 0;
    let mut pulled = 0;
    for path in paths {
        let here = files.get(&path);
        let there = remote.files.get(&path);
        if here == there {
            if let Some(item) = here {
                pair.base.insert(path, item.clone());
            }
            continue;
        }
        let previous = pair.base.get(&path);
        let push = match (here, there) {
            (Some(_), None) => true,
            (None, Some(_)) => false,
            (Some(_), Some(_)) if here == previous => false,
            (Some(_), Some(_)) if there == previous => true,
            _ => {
                conflicts.push(path);
                continue;
            }
        };
        let (src, dst) = if push { (here, there) } else { (there, here) };
        let src = src.context("同步源已不可用")?;
        let mut cmd = RequestPart {
            action: if push { "write" } else { "read" }.into(),
            grant: pair.grant.clone(),
            path: path.clone(),
            size: src.size,
            hash: src.hash.clone(),
            previous: dst.map(|x| x.hash.clone()).unwrap_or_default(),
            offset: 0,
        };
        loop {
            if app.client_db.get_setting("sync_paused")?.as_deref() == Some("1")
                || !app.peer_sessions.read().await.contains_key(&peer.device_id)
            {
                bail!("同步已暂停或设备已解绑")
            }
            app.policy
                .read()
                .await
                .evaluate(&*app.environment.read().await)
                .map_err(|_| anyhow!("正在等待 Wi-Fi 或充电条件"))?;
            let size = (cmd.size - cmd.offset).min(PART as u64) as usize;
            app.rate_limiter.acquire(size).await;
            let root = pair.local.clone();
            let request = cmd.clone();
            if push {
                let bytes = tokio::task::spawn_blocking(move || root.read(&request)).await??;
                call(app, peer, &cmd, bytes).await?;
            } else {
                let mut response = call(app, peer, &cmd, Vec::new()).await?;
                let mut data = Vec::with_capacity(size);
                while let Some(chunk) = response.chunk().await? {
                    if data.len() + chunk.len() > size {
                        bail!("分段长度不匹配")
                    }
                    data.extend_from_slice(&chunk);
                }
                tokio::task::spawn_blocking(move || root.write(&request, &data)).await??;
            }
            cmd.offset += size as u64;
            if cmd.offset == cmd.size {
                break;
            }
        }
        if push {
            pushed += 1
        } else {
            pulled += 1
        }
        pair.base.insert(path, src.clone());
    }
    pair.base
        .retain(|k, _| files.contains_key(k) || remote.files.contains_key(k));
    let mut result = format!("已发送 {pushed} 项，取回 {pulled} 项");
    if !conflicts.is_empty() {
        result.push_str(&format!(
            "。{} 项冲突已保留两端原件，请核对 {}",
            conflicts.len(),
            conflicts
                .iter()
                .take(3)
                .cloned()
                .collect::<Vec<_>>()
                .join("、")
        ))
    }
    Ok(result)
}

async fn sync(app: &Arc<FfiRuntimeState>, id: &str, local: Option<Root>) -> Result<()> {
    if app.role_mode().await == lanvault_core::RoleMode::ServerOnly {
        bail!("仅服务端模式不可发起同步")
    }
    if api::get_sync_paused().await? {
        bail!("请先恢复自动备份")
    }
    let mut peer = app
        .peer_sessions
        .read()
        .await
        .get(id)
        .cloned()
        .context("请先从本机发起配对")?;
    let mut existing = load(&app.client_db, id)?;
    let listing = match list(app, &mut peer).await {
        Ok(value) => value,
        Err(e) => {
            if let Some(pair) = existing.as_mut() {
                pair.status = format!("等待对端 · {e}");
                save(&app.client_db, id, pair)?;
            }
            return Err(e);
        }
    };
    let mut pair = if let Some(root) = local {
        Pair {
            local: root,
            grant: listing.grant.clone(),
            base: Index::new(),
            status: "准备同步".into(),
        }
    } else {
        existing.context("尚未选择本机目录")?
    };
    let result = reconcile(app, &mut peer, &mut pair, listing).await;
    pair.status = match &result {
        Ok(note) => note.clone(),
        Err(e) => format!("等待重试 · {e}"),
    };
    if app.peer_sessions.read().await.contains_key(id) {
        save(&app.client_db, id, &pair)?
    }
    result.map(|_| ())
}

pub(crate) async fn dispatch(payload: &str) -> Result<Value> {
    let input: Value = serde_json::from_str(payload)?;
    let id = input["device_id"]
        .as_str()
        .filter(|s| !s.is_empty())
        .context("缺少设备")?;
    let op = input["action"].as_str().context("缺少操作")?;
    let state = api::runtime_state()?;
    let server = state.desktop_host().await;
    let path = || -> Result<Root> {
        let root = Root::open(Path::new(input["path"].as_str().context("请选择独立目录")?))?;
        check_path(&state.client_db, &root.path)?;
        if let Some(s) = &server {
            check_path(&s.db, &root.path)?
        }
        Ok(root)
    };
    match op {
        "grant" | "revoke" => {
            let server = server.as_ref().context("请先启动本机存储服务")?;
            let _lock = paired_folder::lock(server).await;
            if op == "revoke" {
                server.db.delete_setting(&paired_folder::key(id))?
            } else {
                let trusted = server
                    .db
                    .get_trusted_peer(id)?
                    .filter(|p| p.revoked_at.is_none())
                    .context("请从另一设备向本机发起配对")?;
                let grant = Grant {
                    id: format!("{:032x}", rand::random::<u128>()),
                    root: path()?,
                    paired_at: trusted.paired_at,
                    fingerprint: hex::encode(trusted.ed25519_pubkey),
                };
                server
                    .db
                    .set_setting(&paired_folder::key(id), &serde_json::to_string(&grant)?)?;
            }
        }
        "link" | "unlink" | "sync" => {
            let _running = state.begin_sync(&format!("paired:{id}"))?;
            if op == "unlink" {
                state.client_db.delete_setting(&key(id))?
            } else {
                sync(&state, id, if op == "link" { Some(path()?) } else { None }).await?
            }
        }
        "status" | "add_route" | "remove_route" => {}
        _ => bail!("未知设备操作"),
    }
    let mut result = api::routes::manage(&state, id, op, &input).await?;
    let remote = server
        .as_ref()
        .and_then(|s| s.db.get_trusted_peer(id).ok().flatten());
    if let Some(server) = server {
        if let Some(raw) = server.db.get_setting(&paired_folder::key(id))? {
            let grant: Grant = serde_json::from_str(&raw)?;
            result["grant"] = json!(grant.root.path);
        }
    }
    if let Some(pair) = load(&state.client_db, id)? {
        result["folder"] = json!(pair.local.path);
        result["status"] = json!(pair.status);
    }
    result["can_grant"] = json!(remote.is_some());
    result["ok"] = json!(true);
    Ok(result)
}

pub(crate) fn start(state: &Arc<FfiRuntimeState>) {
    let app = Arc::clone(state);
    state.runtime.spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(15)).await;
            if app.role_mode().await == lanvault_core::RoleMode::ServerOnly
                || api::get_sync_paused().await.unwrap_or(true)
            {
                continue;
            }
            if app
                .policy
                .read()
                .await
                .evaluate(&*app.environment.read().await)
                .is_err()
            {
                continue;
            }
            if let Err(err) = crate::api_v2::retry_pending_groups(&app).await {
                tracing::debug!("group retry unavailable: {err}")
            }
        }
    });
    let app = Arc::clone(state);
    state.runtime.spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(60)).await;
            if app.role_mode().await == lanvault_core::RoleMode::ServerOnly
                || api::get_sync_paused().await.unwrap_or(true)
            {
                continue;
            }
            if app
                .policy
                .read()
                .await
                .evaluate(&*app.environment.read().await)
                .is_err()
            {
                continue;
            }
            let ids: Vec<_> = app.peer_sessions.read().await.keys().cloned().collect();
            for id in ids {
                if let Ok(Some(_)) = load(&app.client_db, &id) {
                    let Ok(_running) = app.begin_sync(&format!("paired:{id}")) else {
                        continue;
                    };
                    if let Err(err) = sync(&app, &id, None).await {
                        tracing::debug!("paired folder retry unavailable: {err}")
                    }
                }
            }
        }
    });
}
