//! The viewer uses the same pinned, paired HTTPS client as file transfers.
//! Host operations are strictly in-process. There is no HTTP approval endpoint.

use std::time::Duration;

use anyhow::{bail, Context, Result};
use lanvault_server::web::desktop::{DesktopCommand, MAX_FRAME_BYTES};
use serde_json::{json, Value};

use crate::api;

pub(crate) async fn dispatch(name: &str, payload: &str) -> Result<Value> {
    if name.starts_with("desktop_host_") {
        #[cfg(windows)]
        return host::dispatch(name, payload).await;
        #[cfg(not(windows))]
        bail!("desktop hosting requires a visible Windows desktop app");
    }
    let action = name
        .strip_prefix("desktop_")
        .context("invalid desktop action")?;
    let mut raw: Value = serde_json::from_str(payload)?;
    let fields = raw
        .as_object_mut()
        .context("expected a desktop request object")?;
    let target = if action == "request" {
        fields
            .remove("device_id")
            .context("missing target device")?
            .as_str()
            .context("invalid target device")?
            .to_owned()
    } else {
        // The opaque id is prefixed with the server device ID so concurrent
        // viewers never fall back to a different active backup peer.
        fields
            .get("id")
            .and_then(Value::as_str)
            .and_then(|id| id.split_once(':'))
            .context("invalid desktop session id")?
            .0
            .to_owned()
    };
    fields.insert("action".to_owned(), json!(action));
    let command: DesktopCommand = serde_json::from_value(raw)?;
    let state = api::runtime_state()?;
    let mut peer = state
        .peer_sessions
        .read()
        .await
        .get(&target)
        .cloned()
        .context("pair with the target device before requesting its desktop")?;
    let trusted = state
        .client_db
        .get_trusted_peer(&target)?
        .context("device is no longer paired")?;
    let key = trusted
        .ed25519_pubkey
        .as_slice()
        .try_into()
        .context("invalid trusted identity")?;
    if lanvault_client::transport::PeerFingerprint::from_public_key(key) != peer.fingerprint {
        bail!("saved peer identity changed");
    }
    let mut renewed = false;
    let mut response = loop {
        let cookie = peer
            .session_cookie
            .as_deref()
            .context("missing paired session")?;
        let response = peer
            .http
            .post(format!("{}/api/desktop", peer.endpoint_base_url))
            .header("Cookie", format!("lv_session={cookie}"))
            .timeout(Duration::from_secs(5))
            .json(&command)
            .send()
            .await?;
        match response.status().as_u16() {
            200 => break response,
            401 if action == "request" && !renewed => {
                peer = api::renew_peer_session(&state, &peer).await?;
                renewed = true;
            }
            409 => bail!("the remote desktop is busy"),
            503 => bail!("the remote device is not accepting desktop requests"),
            404 => bail!("the remote device does not support desktop sharing"),
            code => bail!("desktop {action} rejected (HTTP {code})"),
        }
    };
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        if body.len() + chunk.len() > MAX_FRAME_BYTES.div_ceil(3) * 4 + 4096 {
            bail!("desktop frame exceeds size limit");
        }
        body.extend_from_slice(&chunk);
    }
    let result: Value = serde_json::from_slice(&body)?;
    if result["ok"] != true {
        bail!("invalid desktop response");
    }
    if action == "request"
        && result["id"]
            .as_str()
            .and_then(|s| s.split_once(':'))
            .is_none_or(|(id, _)| id != target)
    {
        bail!("desktop response did not match the paired device");
    }
    Ok(result)
}

#[cfg(windows)]
mod host {
    use super::*;
    use crate::desktop_windows::DesktopSession;
    use lanvault_server::web::{desktop::HostState, AppState};
    use std::sync::{Arc, Mutex, MutexGuard};

    struct Active {
        id: String,
        native: DesktopSession,
    }

    // All GUI calls serialize access to the single native input context.
    // Dropping a context releases any held keys and buttons.
    static ACTIVE: Mutex<Option<Active>> = Mutex::new(None);

    fn adapter() -> MutexGuard<'static, Option<Active>> {
        ACTIVE.lock().unwrap_or_else(|err| {
            let mut guard = err.into_inner();
            *guard = None;
            guard
        })
    }

    fn watch_disconnect(app: &Arc<AppState>, id: String) {
        let app = Arc::downgrade(app);
        tokio::spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_millis(150)).await;
                if !app.upgrade().is_some_and(|app| app.desktop.active(&id)) {
                    let mut active = adapter();
                    if active.as_ref().is_some_and(|a| a.id == id) {
                        *active = None;
                    }
                    break;
                }
            }
        });
    }

    fn drive(app: &AppState, active: &mut Option<Active>) -> Result<HostState> {
        if active.is_none() && !DesktopSession::host_visible() {
            bail!("请在普通权限下打开可见的 EveryoneNAS 主窗口");
        }
        let mut view = app.desktop.host_poll();
        let Some(session) = &view.session else {
            *active = None;
            return Ok(view);
        };
        let current = active
            .as_mut()
            .filter(|a| a.id == session.id)
            .context("desktop adapter unavailable")?;
        if app.db.get_trusted_peer(&session.device_id)?.is_none() {
            bail!("desktop peer has been removed");
        }
        if session.control {
            for event in view.events.drain(..) {
                if !app.desktop.active(&session.id) {
                    bail!("desktop session closed");
                }
                current.native.input(event)?;
            }
        }
        if !app.desktop.active(&session.id) {
            bail!("desktop session closed");
        }
        let frame = current.native.capture()?;
        if !app
            .desktop
            .publish(&session.id, frame.width, frame.height, &frame.jpeg)
        {
            bail!("desktop session closed or frame invalid");
        }
        Ok(view)
    }

    #[derive(serde::Deserialize)]
    struct Decision {
        id: String,
        accept: bool,
        control: bool,
    }

    pub(super) async fn dispatch(name: &str, payload: &str) -> Result<Value> {
        let app = api::runtime_state()?.desktop_host().await;
        if name == "desktop_host_stop" {
            if let Some(app) = app {
                app.desktop.stop();
            }
            *adapter() = None;
            return Ok(json!({"ok":true}));
        }
        let app = app.context("start the local server before sharing your desktop")?;
        let mut active = adapter();
        match name {
            "desktop_host_poll" => match drive(&app, &mut active) {
                Ok(view) => Ok(json!({"ok":true,"requests":view.requests,"session":view.session})),
                Err(error) => {
                    app.desktop.stop();
                    *active = None;
                    Err(error)
                }
            },
            "desktop_host_respond" => {
                let reply: Decision = serde_json::from_str(payload)?;
                if !app.desktop.respond(&reply.id, reply.accept, reply.control) {
                    bail!("desktop request expired or was already handled");
                }
                if reply.accept {
                    let native = DesktopSession::open().inspect_err(|_| app.desktop.stop())?;
                    if !app.desktop.active(&reply.id) {
                        bail!("desktop request closed while opening the screen");
                    }
                    watch_disconnect(&app, reply.id.clone());
                    *active = Some(Active {
                        id: reply.id,
                        native,
                    });
                }
                Ok(json!({"ok":true}))
            }
            _ => bail!("unsupported desktop host operation"),
        }
    }
}
