//! Pair through a real relay and run the viewer in separate CLI processes.
//! The host supplies a synthetic frame. No real desktop or input is accessed.
#![cfg(windows)]

mod common;

use std::path::Path;
use std::process::Command;

use base64::{engine::general_purpose::STANDARD, Engine};
use common::invoke;
use lanvault_server::web::desktop::DesktopInput;
use lanvault_server::{serve_with_shutdown_and_state, ServerConfig};
use serde_json::json;
use tokio::net::TcpListener;
use tokio::sync::oneshot;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn synthetic_desktop_through_relay() {
    // Run the NAS in a child so its relay settings cannot leak into other tests.
    if std::env::var_os("ENAS_TEST_RELAY_PORT").is_none() {
        let control = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let public = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let registration = control.local_addr().unwrap();
        let port = public.local_addr().unwrap().port();
        let key = rand::random();
        let relay = tokio::spawn(lanvault_relay::serve(control, public, key));
        let result = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "synthetic_desktop_through_relay"])
            .env("ENAS_TEST_RELAY_PORT", port.to_string())
            .env("EVERYONENAS_RELAY_ADDR", registration.to_string())
            .env("EVERYONENAS_RELAY_KEY", hex::encode(key))
            .status()
            .unwrap();
        relay.abort();
        assert!(result.success());
        return;
    }
    let port: u16 = std::env::var("ENAS_TEST_RELAY_PORT")
        .unwrap()
        .parse()
        .unwrap();
    let root =
        Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("desk-{:016x}", rand::random::<u64>()));
    let client = root.join("viewer");
    let config = ServerConfig {
        bind_addr: "127.0.0.1".into(),
        vault_root: root.join("nas"),
        port: 0,
        web_password: hex::encode(rand::random::<[u8; 16]>()),
        ..ServerConfig::default()
    };
    let (shutdown, stop) = oneshot::channel();
    let (tx, state) = oneshot::channel();
    let task = tokio::spawn(serve_with_shutdown_and_state(config, stop, None, Some(tx)));
    let app = state.await.unwrap();
    let pin = app.pairing_pin.lock().unwrap().clone();
    let paired = invoke(
        &client,
        "pair_with_pin",
        json!({
            "ip":format!("127.0.0.1#{}", app.identity.fingerprint_hex()),
            "port": port, "pin":pin
        }),
        true,
    );
    let request = json!({"device_id": paired["device_id"], "control": true});
    invoke(&client, "desktop_request", request.clone(), false);
    let mut jpeg = Vec::new();
    jpeg_encoder::Encoder::new(&mut jpeg, 80)
        .encode(
            &[30, 120, 230].repeat(16),
            4,
            4,
            jpeg_encoder::ColorType::Rgb,
        )
        .unwrap();
    for control in [false, true] {
        app.desktop.host_poll();
        let reply = invoke(&client, "desktop_request", request.clone(), true);
        let id = reply["id"].as_str().unwrap();
        let poll = json!({"id": id, "after":0});
        let pending = invoke(&client, "desktop_poll", poll.clone(), true);
        assert_eq!(pending["status"], "pending");
        assert!(pending["jpeg_base64"].is_null());
        assert_eq!(app.desktop.host_poll().requests[0].id, id);
        assert!(app.desktop.respond(id, true, control));
        assert!(app.desktop.publish(id, 4, 4, &jpeg));
        let frame = invoke(&client, "desktop_poll", poll.clone(), true);
        assert_eq!(frame["control"], control);
        assert_eq!(frame["jpeg_base64"], STANDARD.encode(&jpeg));
        let input = json!({"id":id,"events":[{"type":"move","x":0.25,"y":0.5}]});
        invoke(&client, "desktop_input", input, control);
        let events = app.desktop.host_poll().events;
        if control {
            assert!(matches!(
                events.as_slice(),
                [DesktopInput::Move { x: 0.25, y: 0.5 }]
            ));
        } else {
            assert!(events.is_empty());
        }
        app.desktop.stop();
        let closed = invoke(&client, "desktop_poll", poll, true);
        assert_eq!(closed["status"], "closed");
        assert!(closed["jpeg_base64"].is_null());
    }
    drop(app);
    shutdown.send(()).unwrap();
    task.await.unwrap().unwrap();
    let _ = std::fs::remove_dir_all(root);
}
