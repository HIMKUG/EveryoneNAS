//! Attended desktop sharing. The network can request, read, send input or
//! disconnect. Only the local GUI can arm the host, grant consent and publish.

use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use axum::extract::{ConnectInfo, Extension, State};
use axum::http::{header::CACHE_CONTROL, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use base64::{engine::general_purpose::STANDARD, Engine};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use super::{AppState, LanConnectionInfo, SessionInfo};

const HOST_TTL: Duration = Duration::from_secs(3);
const VIEWER_TTL: Duration = Duration::from_secs(8);
const APPROVAL_TTL: Duration = Duration::from_secs(45);
const SESSION_TTL: Duration = Duration::from_secs(30 * 60);
const MAX_PENDING_INPUTS: usize = 256;
const MAX_BATCH: usize = 64;
pub const MAX_FRAME_BYTES: usize = 2 * 1024 * 1024;

#[derive(Debug, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum DesktopInput {
    Move {
        x: f64,
        y: f64,
    },
    Button {
        x: f64,
        y: f64,
        button: String,
        down: bool,
    },
    Wheel {
        x: f64,
        y: f64,
        delta: i32,
    },
    Key {
        key: String,
        down: bool,
    },
}

impl DesktopInput {
    fn valid(&self) -> bool {
        let point = |x: &f64, y: &f64| (0.0..=1.0).contains(x) && (0.0..=1.0).contains(y);
        match self {
            Self::Move { x, y } => point(x, y),
            Self::Button { x, y, button, .. } => {
                point(x, y) && matches!(button.as_str(), "left" | "middle" | "right")
            }
            Self::Wheel { x, y, delta } => point(x, y) && (-1200..=1200).contains(delta),
            Self::Key { key, .. } => {
                (1..=32).contains(&key.len()) && key.bytes().all(|b| b.is_ascii_alphanumeric())
            }
        }
    }
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub enum DesktopCommand {
    Request {
        control: bool,
    },
    Poll {
        id: String,
        after: u64,
    },
    Input {
        id: String,
        events: Vec<DesktopInput>,
    },
    Close {
        id: String,
    },
}

#[derive(Clone, Serialize)]
pub struct Peer {
    pub id: String,
    pub device_id: String,
    pub device_name: String,
    pub control: bool,
}

#[derive(Serialize)]
pub struct HostState {
    pub requests: Vec<Peer>,
    pub session: Option<Peer>,
    #[serde(skip)]
    pub events: Vec<DesktopInput>,
}

#[derive(Default)]
struct Frame {
    seq: u64,
    width: u32,
    height: u32,
    jpeg: String,
}

struct Share {
    peer: Peer,
    cookie_hash: [u8; 32],
    requested: Instant,
    approved: Option<Instant>,
    last_poll: Instant,
    frame: Frame,
    events: Vec<DesktopInput>,
}

#[derive(Default)]
struct Inner {
    host: Option<Instant>,
    share: Option<Share>,
}

impl Inner {
    fn expire(&mut self, now: Instant) {
        if self.host.is_none_or(|t| now.duration_since(t) >= HOST_TTL) {
            self.host = None;
            self.share = None;
        } else if self.share.as_ref().is_some_and(|s| {
            now.duration_since(s.last_poll) >= VIEWER_TTL
                || match s.approved {
                    Some(at) => now.duration_since(at) >= SESSION_TTL,
                    None => now.duration_since(s.requested) >= APPROVAL_TTL,
                }
        }) {
            self.share = None;
        }
    }
}

#[derive(Default)]
pub struct Desktop(Mutex<Inner>);

impl Desktop {
    fn lock(&self) -> MutexGuard<'_, Inner> {
        let mut state = self.0.lock().unwrap_or_else(|poisoned| {
            let mut state = poisoned.into_inner();
            *state = Inner::default();
            state
        });
        state.expire(Instant::now());
        state
    }

    pub fn stop(&self) {
        *self.lock() = Inner::default();
    }

    pub fn revoke(&self, device: &str) {
        let mut inner = self.lock();
        if inner
            .share
            .as_ref()
            .is_some_and(|s| s.peer.device_id == device)
        {
            inner.share = None;
        }
    }

    pub fn active(&self, id: &str) -> bool {
        self.lock()
            .share
            .as_ref()
            .is_some_and(|s| s.approved.is_some() && s.peer.id == id)
    }

    pub fn host_poll(&self) -> HostState {
        let mut inner = self.lock();
        inner.host = Some(Instant::now());
        let mut view = HostState {
            requests: vec![],
            session: None,
            events: vec![],
        };
        if let Some(share) = &mut inner.share {
            if share.approved.is_some() {
                view.session = Some(share.peer.clone());
                view.events = std::mem::take(&mut share.events);
            } else {
                view.requests.push(share.peer.clone());
            }
        }
        view
    }

    pub fn respond(&self, id: &str, accept: bool, control: bool) -> bool {
        let mut inner = self.lock();
        let Some(s) = &mut inner.share else {
            return false;
        };
        if s.peer.id != id || s.approved.is_some() {
            return false;
        }
        if !accept {
            inner.share = None;
        } else {
            s.peer.control &= control;
            s.approved = Some(Instant::now());
        }
        true
    }

    pub fn publish(&self, id: &str, width: u32, height: u32, jpeg: &[u8]) -> bool {
        if !(1..=4096).contains(&width)
            || !(1..=4096).contains(&height)
            || jpeg.len() > MAX_FRAME_BYTES
            || !jpeg.starts_with(&[0xff, 0xd8])
            || !jpeg.ends_with(&[0xff, 0xd9])
        {
            return false;
        }
        let jpeg = STANDARD.encode(jpeg);
        let mut inner = self.lock();
        let Some(s) = &mut inner.share else {
            return false;
        };
        if s.approved.is_none() || s.peer.id != id {
            return false;
        }
        s.frame = Frame {
            seq: s.frame.seq + 1,
            width,
            height,
            jpeg,
        };
        true
    }

    fn viewer(
        &self,
        host_id: &str,
        device: &str,
        name: &str,
        cookie_hash: [u8; 32],
        command: DesktopCommand,
    ) -> Result<Value, StatusCode> {
        let mut inner = self.lock();
        let now = Instant::now();
        let id = match &command {
            DesktopCommand::Request { control } => {
                if inner.host.is_none() {
                    return Err(StatusCode::SERVICE_UNAVAILABLE);
                }
                if inner.share.is_some() {
                    return Err(StatusCode::CONFLICT);
                }
                let id = format!("{host_id}:{}", uuid::Uuid::new_v4());
                inner.share = Some(Share {
                    cookie_hash,
                    peer: Peer {
                        id: id.clone(),
                        device_id: device.to_owned(),
                        device_name: name.to_owned(),
                        control: *control,
                    },
                    requested: now,
                    approved: None,
                    last_poll: now,
                    frame: Frame::default(),
                    events: vec![],
                });
                return Ok(json!({"ok":true, "id":id}));
            }
            DesktopCommand::Poll { id, .. }
            | DesktopCommand::Input { id, .. }
            | DesktopCommand::Close { id } => id,
        };
        let Some(share) = inner.share.as_mut().filter(|s| s.peer.id == *id) else {
            return match command {
                DesktopCommand::Close { .. } => Ok(json!({"ok":true})),
                DesktopCommand::Poll { .. } => Ok(json!({
                    "ok":true, "status":"closed", "control":false,
                    "seq":0, "width":0, "height":0, "jpeg_base64":null
                })),
                _ => Err(StatusCode::GONE),
            };
        };
        if share.peer.device_id != device || share.cookie_hash != cookie_hash {
            return Err(StatusCode::FORBIDDEN);
        }
        match command {
            DesktopCommand::Poll { after, .. } => {
                share.last_poll = now;
                let frame = &share.frame;
                let active = share.approved.is_some();
                Ok(json!({
                    "ok":true, "status": if active { "active" } else { "pending" },
                    "control":active && share.peer.control,
                    "seq":frame.seq, "width":frame.width, "height":frame.height,
                    "jpeg_base64": (active && frame.seq > after).then_some(&frame.jpeg)
                }))
            }
            DesktopCommand::Input { events, .. } => {
                if share.approved.is_none() || !share.peer.control || share.frame.seq == 0 {
                    return Err(StatusCode::FORBIDDEN);
                }
                if events.is_empty()
                    || events.len() > MAX_BATCH
                    || !events.iter().all(DesktopInput::valid)
                {
                    return Err(StatusCode::BAD_REQUEST);
                }
                if share.events.len() + events.len() > MAX_PENDING_INPUTS {
                    // Losing a key-up event would leave the host with a stuck key.
                    inner.share = None;
                    return Err(StatusCode::TOO_MANY_REQUESTS);
                }
                share.events.extend(events);
                Ok(json!({"ok":true}))
            }
            DesktopCommand::Close { .. } => {
                inner.share = None;
                Ok(json!({"ok":true}))
            }
            DesktopCommand::Request { .. } => unreachable!(),
        }
    }
}

pub(super) async fn handle(
    State(state): State<Arc<AppState>>,
    ConnectInfo(connection): ConnectInfo<LanConnectionInfo>,
    Extension(session): Extension<SessionInfo>,
    cookies: tower_cookies::Cookies,
    Json(command): Json<DesktopCommand>,
) -> Response {
    if !connection.secure || session.is_admin {
        return StatusCode::FORBIDDEN.into_response();
    }
    if let Err(response) = super::require_accepting_tasks(&state) {
        return response;
    }
    let Some(device) = session.device_id else {
        return StatusCode::FORBIDDEN.into_response();
    };
    let Ok(Some(peer)) = state.db.get_trusted_peer(&device) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    let Some(cookie) = cookies.get(super::SESSION_COOKIE_NAME) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    let cookie_hash = lanvault_core::blake3_hash(cookie.value().as_bytes());
    match state.desktop.viewer(
        &state.device_id,
        &device,
        &peer.device_name,
        cookie_hash,
        command,
    ) {
        Ok(value) => ([(CACHE_CONTROL, "no-store")], Json(value)).into_response(),
        Err(status) => status.into_response(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const JPEG: &[u8] = &[0xff, 0xd8, 0xff, 0xd9];

    fn call(host: &Desktop, command: DesktopCommand) -> Result<Value, StatusCode> {
        host.viewer("nas", "phone", "Alice", [1; 32], command)
    }

    fn request(host: &Desktop, control: bool) -> String {
        host.host_poll();
        call(host, DesktopCommand::Request { control }).unwrap()["id"]
            .as_str()
            .unwrap()
            .to_owned()
    }

    fn poll(id: &str, after: u64) -> DesktopCommand {
        DesktopCommand::Poll {
            id: id.to_owned(),
            after,
        }
    }

    fn input(id: &str, events: Vec<DesktopInput>) -> DesktopCommand {
        DesktopCommand::Input {
            id: id.to_owned(),
            events,
        }
    }

    fn move_to(x: f64) -> DesktopInput {
        DesktopInput::Move { x, y: 0.5 }
    }

    #[test]
    fn consent_is_local_single_use_and_bound_to_requesting_session() {
        let host = Desktop::default();
        assert_eq!(
            call(&host, DesktopCommand::Request { control: true }),
            Err(StatusCode::SERVICE_UNAVAILABLE)
        );
        let id = request(&host, true);
        assert_eq!(host.host_poll().requests[0].device_id, "phone");
        assert_eq!(
            call(&host, DesktopCommand::Request { control: false }),
            Err(StatusCode::CONFLICT)
        );
        assert!(!host.publish(&id, 2, 2, JPEG));
        assert_eq!(call(&host, poll(&id, 0)).unwrap()["status"], "pending");
        assert_eq!(
            call(&host, input(&id, vec![move_to(0.5)])),
            Err(StatusCode::FORBIDDEN)
        );
        assert!(serde_json::from_value::<DesktopCommand>(json!({
            "action":"respond","id":id,"accept":true,"control":true
        }))
        .is_err());
        assert!(host.respond(&id, true, false));
        assert!(!host.respond(&id, true, true));
        assert!(host.publish(&id, 2, 2, JPEG));
        for (device, hash) in [("other", [1; 32]), ("phone", [2; 32])] {
            for cmd in [
                poll(&id, 0),
                input(&id, vec![move_to(0.4)]),
                DesktopCommand::Close { id: id.clone() },
            ] {
                assert_eq!(
                    host.viewer("nas", device, "Alice", hash, cmd),
                    Err(StatusCode::FORBIDDEN)
                );
            }
        }
        let frame = call(&host, poll(&id, 0)).unwrap();
        assert_eq!(frame["status"], "active");
        assert_eq!(frame["control"], false);
        assert_eq!(frame["jpeg_base64"], STANDARD.encode(JPEG));
        assert!(call(&host, poll(&id, 1)).unwrap()["jpeg_base64"].is_null());
        assert_eq!(
            call(&host, input(&id, vec![move_to(0.4)])),
            Err(StatusCode::FORBIDDEN)
        );
        host.stop();
        assert_eq!(call(&host, poll(&id, 0)).unwrap()["status"], "closed");
        assert!(!host.publish(&id, 2, 2, JPEG));
    }

    #[test]
    fn control_events_are_bounded_validated_and_drained_once() {
        let host = Desktop::default();
        let id = request(&host, true);
        assert!(host.respond(&id, true, true));
        assert!(!host.publish(&id, 4097, 1, JPEG));
        assert!(!host.publish(&id, 2, 2, b"invalid"));
        assert!(host.publish(&id, 2, 2, JPEG));
        assert_eq!(
            call(&host, input(&id, vec![move_to(0.4), move_to(-0.1)])),
            Err(StatusCode::BAD_REQUEST)
        );
        assert_eq!(
            call(&host, input(&id, (0..65).map(|_| move_to(0.3)).collect())),
            Err(StatusCode::BAD_REQUEST)
        );
        let cmd = serde_json::from_value(json!({
            "action":"input","id":id,"events":[
                {"type":"move","x":0.2,"y":0.3},
                {"type":"button","button":"left","down":true,"x":0.1,"y":1.0},
                {"type":"wheel","x":0.1,"y":0.5,"delta":120},
                {"type":"key","key":"KeyA","down":false}
            ]
        }))
        .unwrap();
        call(&host, cmd).unwrap();
        assert_eq!(host.host_poll().events.len(), 4);
        assert!(host.host_poll().events.is_empty());
        for _ in 0..4 {
            call(&host, input(&id, (0..64).map(|_| move_to(0.3)).collect())).unwrap();
        }
        assert_eq!(
            call(&host, input(&id, vec![move_to(0.5)])),
            Err(StatusCode::TOO_MANY_REQUESTS)
        );
        assert!(!host.active(&id));
        assert!(host.host_poll().events.is_empty());
    }

    #[test]
    fn denial_close_and_revocation_remove_every_grant_and_frame() {
        let host = Desktop::default();
        let denied = request(&host, false);
        assert!(host.respond(&denied, false, false));
        assert!(!host.respond(&denied, true, true));
        let canceled = request(&host, true);
        call(
            &host,
            DesktopCommand::Close {
                id: canceled.clone(),
            },
        )
        .unwrap();
        assert!(!host.respond(&canceled, true, true));
        let id = request(&host, false);
        assert!(host.respond(&id, true, true));
        assert!(host.publish(&id, 2, 2, JPEG));
        assert_eq!(call(&host, poll(&id, 0)).unwrap()["control"], false);
        host.revoke("other");
        assert!(host.active(&id));
        host.revoke("phone");
        assert!(!host.active(&id));
        let next = request(&host, true);
        assert_ne!(id, next);
        assert!(call(&host, poll(&id, 0)).unwrap()["jpeg_base64"].is_null());
        assert!(host.respond(&next, true, true));
        assert!(call(&host, poll(&next, 0)).unwrap()["jpeg_base64"].is_null());
        call(&host, DesktopCommand::Close { id: next.clone() }).unwrap();
        assert!(!host.active(&next));
    }

    #[test]
    fn missing_gui_viewer_or_expired_absolute_lease_cannot_be_revived() {
        let host = Desktop::default();
        for mode in 0..4 {
            let id = request(&host, true);
            if mode != 0 {
                assert!(host.respond(&id, true, true));
                assert!(host.publish(&id, 2, 2, JPEG));
            }
            {
                let mut inner = host.lock();
                let now = Instant::now();
                match mode {
                    0 => inner.share.as_mut().unwrap().requested = now - APPROVAL_TTL,
                    1 => inner.host = Some(now - HOST_TTL),
                    2 => inner.share.as_mut().unwrap().last_poll = now - VIEWER_TTL,
                    _ => inner.share.as_mut().unwrap().approved = Some(now - SESSION_TTL),
                }
            }
            assert_eq!(call(&host, poll(&id, 0)).unwrap()["status"], "closed");
            assert!(host.host_poll().session.is_none());
            assert!(!host.respond(&id, true, true));
        }
    }
}
