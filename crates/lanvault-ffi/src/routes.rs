//! Previously verified routes only. Probe connectivity concurrently, commit one session.
use super::*;
use serde_json::{json, Value};

#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Route {
    origin: String,
    relay: bool,
}

pub(crate) fn key(id: &str) -> String {
    format!("verified_routes_v1:{id}")
}

fn load(db: &Database, id: &str) -> Result<Vec<Route>> {
    Ok(serde_json::from_str(
        &db.get_setting(&key(id))?.unwrap_or_else(|| "[]".into()),
    )?)
}

pub(crate) fn remember(db: &Database, peer: &ActivePeerSession, relay: Option<bool>) -> Result<()> {
    let mut all = load(db, &peer.device_id)?;
    if let Some(item) = all
        .iter_mut()
        .find(|item| item.origin == peer.endpoint_base_url)
    {
        if let Some(relay) = relay {
            item.relay = relay;
        } else {
            return Ok(());
        }
    } else {
        all.insert(
            0,
            Route {
                origin: peer.endpoint_base_url.clone(),
                relay: relay.unwrap_or(false),
            },
        );
        all.truncate(8);
    }
    db.set_setting(&key(&peer.device_id), &serde_json::to_string(&all)?)?;
    Ok(())
}

pub(crate) async fn manage(
    state: &Arc<FfiRuntimeState>,
    id: &str,
    op: &str,
    input: &Value,
) -> Result<Value> {
    let current = state.peer_sessions.read().await.get(id).cloned();
    if let Some(peer) = current.as_ref() {
        remember(&state.client_db, peer, None)?;
    }
    if op == "add_route" || op == "remove_route" {
        let peer = current.as_ref().context("请先从本机发起配对")?;
        if op == "add_route" {
            let port = u16::try_from(input["port"].as_u64().context("无效端口")?)?;
            let mut candidate = peer.clone();
            candidate.endpoint_base_url =
                peer_origin(input["host"].as_str().context("请输入地址")?, port)?;
            candidate.http = peer_http_client(peer.fingerprint)?;
            let checked = request_peer_session(state, &candidate).await?;
            let live = state.peer_sessions.read().await;
            if !live
                .get(id)
                .is_some_and(|p| p.fingerprint == checked.fingerprint)
            {
                bail!("设备已解绑");
            }
            remember(
                &state.client_db,
                &checked,
                Some(input["relay"].as_bool().unwrap_or(false)),
            )?;
        } else {
            let origin = input["origin"].as_str().context("缺少端点")?;
            if origin == peer.endpoint_base_url {
                bail!("请先切换当前连接地址")
            }
            let mut all = load(&state.client_db, id)?;
            all.retain(|r| r.origin != origin);
            state
                .client_db
                .set_setting(&key(id), &serde_json::to_string(&all)?)?;
        }
    }
    Ok(json!({"current":current.map(|p|p.endpoint_base_url),"routes":load(&state.client_db,id)?}))
}

pub(crate) async fn reachable(peer: &ActivePeerSession, origin: &str) -> bool {
    peer.http
        .head(format!("{origin}/api/system/status"))
        .timeout(Duration::from_secs(3))
        .send()
        .await
        .is_ok_and(|r| matches!(r.status().as_u16(), 200 | 401 | 403))
}

/// Existing HTTP calls are never raced, only idempotent probes. Signed renewal
/// rechecks the device id, TLS pin and the prior endpoint under the lifecycle lock.
pub(crate) async fn recover(state: &Arc<FfiRuntimeState>, id: &str, periodic: bool) -> Result<()> {
    if !state.reconnect.is_enabled() {
        return Ok(());
    }
    let Some(old) = state.peer_sessions.read().await.get(id).cloned() else {
        return Ok(());
    };
    let mut all = load(&state.client_db, id)?;
    let current_relay = all
        .iter()
        .any(|r| r.origin == old.endpoint_base_url && r.relay);
    let healthy = periodic && reachable(&old, &old.endpoint_base_url).await;
    if healthy && !current_relay {
        return Ok(());
    }
    // If the stored LAN IP changed while we were on a relay, let a fresh
    // advertisement propose a replacement for that *existing* direct route.
    // A hint never changes the destination until pinned TLS and signed renewal.
    let mut discovered = None;
    if current_relay
        && all
            .iter()
            .any(|r| !r.relay && lan_literal(&r.origin).is_some())
    {
        if let Ok(seen) = poll_mdns_peers() {
            for route in all.iter().filter(|r| !r.relay) {
                let Some(ip) = lan_literal(&route.origin) else {
                    continue;
                };
                let Some(port) = route
                    .origin
                    .rsplit_once(':')
                    .and_then(|(_, s)| s.parse().ok())
                else {
                    continue;
                };
                let mut direct = old.clone();
                direct.addr = SocketAddr::new(ip, port);
                direct.endpoint_base_url = route.origin.clone();
                if let Some(origin) = seen.iter().find_map(|s| replacement_lan_origin(&direct, s)) {
                    if !all.iter().any(|r| r.origin == origin) {
                        discovered = Some(origin);
                        break;
                    }
                }
            }
        }
    }
    if let Some(origin) = discovered.as_ref() {
        all.push(Route {
            origin: origin.clone(),
            relay: false,
        });
    }
    let mut probes = tokio::task::JoinSet::new();
    for route in all
        .into_iter()
        .filter(|r| r.origin != old.endpoint_base_url && !(healthy && r.relay))
    {
        let peer = old.clone();
        probes.spawn(async move {
            let now = Instant::now();
            if reachable(&peer, &route.origin).await {
                Some((route.relay, now.elapsed(), route.origin))
            } else {
                None
            }
        });
    }
    let mut ready = Vec::new();
    while let Some(item) = probes.join_next().await {
        if let Ok(Some(v)) = item {
            ready.push(v)
        }
    }
    ready.sort();
    for (_, _, origin) in ready {
        let mut candidate = old.clone();
        candidate.endpoint_base_url = origin;
        candidate.http = peer_http_client(old.fingerprint)?;
        let Ok(verified) = request_peer_session(state, &candidate).await else {
            continue;
        };
        let mut life = state.lifecycle.lock().await;
        if !state.reconnect.is_enabled() || life.role_mode == RoleMode::ServerOnly {
            return Ok(());
        }
        if discovered.as_ref() != Some(&verified.endpoint_base_url)
            && !load(&state.client_db, id)?
                .iter()
                .any(|r| r.origin == verified.endpoint_base_url)
        {
            continue;
        }
        if commit_verified_session(state, &old, verified.clone(), false).await? {
            start_client_background_tasks(state, &mut life, Some(verified.clone()));
        }
        remember(&state.client_db, &verified, None)?;
        if let Ok(mut seen) = state.peer_last_heartbeat.lock() {
            seen.insert(id.into(), Instant::now());
        }
        wake_outbox_for_peer(state, id);
        return Ok(());
    }
    if !healthy && !current_relay {
        rediscover_lan_peer(state, id).await?
    }
    Ok(())
}

pub(crate) fn start(state: &Arc<FfiRuntimeState>) {
    let app = Arc::clone(state);
    state.runtime.spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(15)).await;
            if !app.reconnect.is_enabled() || app.role_mode().await == RoleMode::ServerOnly {
                continue;
            }
            let active = app
                .active_peer
                .read()
                .await
                .as_ref()
                .map(|p| p.device_id.clone());
            let ids: Vec<_> = app.peer_sessions.read().await.keys().cloned().collect();
            let mut checks = tokio::task::JoinSet::new();
            for id in ids {
                if active.as_ref() == Some(&id)
                    && !load(&app.client_db, &id).is_ok_and(|items| items.iter().any(|r| r.relay))
                {
                    continue;
                }
                let task = Arc::clone(&app);
                checks.spawn(async move {
                    if let Err(e) = recover(&task, &id, true).await {
                        debug!("route recheck: {e}")
                    }
                });
            }
            while checks.join_next().await.is_some() {}
        }
    });
}
