use serde_json::Value;
use std::{path::Path, process::Command};

pub fn invoke(client: &Path, method: &str, payload: Value, expected_ok: bool) -> Value {
    let output = Command::new(env!("CARGO_BIN_EXE_lanvault_debug_cli"))
        .env_remove("EVERYONENAS_RELAY_ADDR")
        .env_remove("EVERYONENAS_RELAY_KEY")
        .arg("--data-dir")
        .arg(client)
        .args(["invoke", method, &payload.to_string()])
        .output()
        .unwrap();
    let stdout = String::from_utf8(output.stdout).unwrap();
    let response: Value = serde_json::from_str(&stdout).unwrap_or_else(|err| {
        panic!(
            "{method}: {err}: {}",
            String::from_utf8_lossy(&output.stderr)
        )
    });
    assert_eq!(output.status.success(), expected_ok, "{stdout}");
    assert_eq!(response["response"]["ok"], expected_ok, "{stdout}");
    response["response"].clone()
}
