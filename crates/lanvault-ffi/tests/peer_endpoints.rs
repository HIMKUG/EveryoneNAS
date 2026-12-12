//! Every client invocation is a fresh process. Address changes, trust and
//! encrypted sessions must survive restart for the following call to work.

use std::{fs, path::Path};

use lanvault_server::{serve_with_shutdown_and_state, ServerConfig};
use serde_json::json;
use tokio::sync::oneshot;

mod common;
use common::invoke;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn pair_over_dns_rebind_to_ipv6_and_transfer_after_restart() {
    let root = Path::new(env!("CARGO_TARGET_TMPDIR"))
        .join(format!("direct-{:016x}", rand::random::<u64>()));
    let client = root.join("client");
    let server = root.join("nas");
    let initial = invoke(&client, "get_dual_stack", json!({}), true);
    assert_eq!(initial["enabled"], false);
    assert!(initial["ipv6_addresses"].is_array());
    invoke(&client, "set_dual_stack", json!({"enabled": true}), true);
    let saved = invoke(&client, "get_dual_stack", json!({}), true);
    assert_eq!(saved["enabled"], true);
    assert_eq!(saved["active"], false);
    let launch = |bind_addr: &str, vault_root| {
        let config = ServerConfig {
            bind_addr: bind_addr.into(),
            vault_root,
            port: 0,
            web_password: "direct-test-local".into(),
            ..ServerConfig::default()
        };
        let (shutdown, stop) = oneshot::channel();
        let (tx, state) = oneshot::channel();
        let task = tokio::spawn(serve_with_shutdown_and_state(config, stop, None, Some(tx)));
        (shutdown, task, state)
    };
    let (shutdown, task, state) = launch("127.0.0.1", server.clone());
    let state = state.await.unwrap();
    let peer = state.device_id.clone();
    let pin = state.pairing_pin.lock().unwrap().clone();
    let paired = invoke(
        &client,
        "pair_with_pin",
        json!({
            "ip": format!("localhost#{}", state.identity.fingerprint_hex()),
            "port": state.port, "pin": pin
        }),
        true,
    );
    assert_eq!(paired["device_id"], peer);
    drop(state);
    shutdown.send(()).unwrap();
    task.await.unwrap().unwrap();

    let (shutdown, task, state) = launch("::1", server.clone());
    let state = state.await.unwrap();
    let (stop_other, other_task, other) = launch("127.0.0.1", root.join("other"));
    let other = other.await.unwrap();
    invoke(
        &client,
        "update_peer_endpoint",
        json!({"device_id": peer, "ip": "127.0.0.1", "port": other.port}),
        false,
    );
    let peers = invoke(&client, "list_paired_peers", json!({}), true);
    assert_eq!(peers["peers"][0]["ip"], "localhost");
    invoke(
        &client,
        "update_peer_endpoint",
        json!({"device_id": peer, "ip": "[::1]", "port": state.port}),
        true,
    );
    let peers = invoke(&client, "list_paired_peers", json!({}), true);
    assert_eq!(peers["peers"][0]["ip"], "::1");
    assert_eq!(peers["peers"][0]["port"], state.port);
    let bytes = vec![0x57; 1024 * 1024 + 17];
    let file = client.join("direct.bin");
    fs::write(&file, &bytes).unwrap();
    invoke(
        &client,
        "push_clipboard_file",
        json!({"target_device_id": peer, "file_path": file}),
        true,
    );
    assert!(fs::read(server.join("received/direct.bin")).unwrap() == bytes);
    drop((state, other));
    shutdown.send(()).unwrap();
    stop_other.send(()).unwrap();
    task.await.unwrap().unwrap();
    other_task.await.unwrap().unwrap();
    let _ = fs::remove_dir_all(root);
}
