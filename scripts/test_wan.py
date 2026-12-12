"""Exercise a real relay, two independent FFI instances and the Flutter outbox.

After cargo build -p lanvault-ffi -p lanvault-relay:
    python scripts/test_wan.py [directory-containing-relay-and-ffi]
Uses a temporary data directory. The FFI NAS binds its normal dual-stack listener
on an ephemeral port. The relay and all test clients use loopback.
"""
import ctypes
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time
from urllib.parse import parse_qs, urlparse

BUILD = (Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else
         Path(__file__).resolve().parents[1] / "target" / "debug")
WINDOWS = sys.platform == "win32"
DLL = "lanvault_ffi.dll" if WINDOWS else (
    "liblanvault_ffi.dylib" if sys.platform == "darwin" else "liblanvault_ffi.so"
)


def worker():
    lib = ctypes.CDLL(str(BUILD / DLL))
    invoke = lib.lanvault_ffi_invoke_json
    invoke.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    invoke.restype = ctypes.c_void_p
    lib.lanvault_ffi_free_string.argtypes = [ctypes.c_void_p]
    lib.lanvault_ffi_free_string.restype = None
    for line in sys.stdin:
        name, payload = json.loads(line)
        ptr = invoke(name.encode(), json.dumps(payload).encode())
        try:
            result = json.loads(ctypes.string_at(ptr))
            print(json.dumps(result), flush=True)
        finally:
            lib.lanvault_ffi_free_string(ptr)


class Node:
    def __init__(self, path, **settings):
        env = dict(os.environ)
        for name in ("EVERYONENAS_RELAY_KEY", "EVERYONENAS_RELAY_ADDR"):
            env.pop(name, None)
        env.update(settings, LANVAULT_DATA_DIR=str(path))
        self.process = subprocess.Popen(
            [sys.executable, __file__, str(BUILD), "worker"], env=env, text=True,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        )

    def __call__(self, name, /, **payload):
        print(json.dumps([name, payload]), file=self.process.stdin, flush=True)
        reply = json.loads(self.process.stdout.readline())
        if not reply["ok"]:
            raise RuntimeError(f"{name}: {reply['error']}")
        return reply

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.process.stdout.close()


def exercise(root, relay, key):
    line = relay.stderr.readline()
    if not line.startswith("registration "):
        raise RuntimeError(line)
    control, public = line.split()[1::3]
    port = int(public.rsplit(":", 1)[1])
    server = Node(root / "server", EVERYONENAS_RELAY_ADDR=control,
                  EVERYONENAS_RELAY_KEY=key)
    client = Node(root / "client")
    try:
        storage = root / "vault"
        server("set_role_mode", mode="server_only")
        server("set_dual_stack", enabled=True)
        bound = server("start_local_server", vault_path=str(storage),
                       quota_gb=1, web_password=secrets.token_hex(20), port=0)
        assert server("get_dual_stack")["active"]
        info = server("get_pairing_info")
        fp = parse_qs(urlparse(info["pairing_qr_uri"]).query)["fp"][0]
        client("set_role_mode", mode="client_only")
        paired = client("pair_with_pin", ip="localhost#" + fp, port=port,
                        pin=info["pairing_pin"])
        peer = paired["device_id"]
        print("DNS + relay pairing passed")
        # Exercise both sides of the automatic clipboard / multipart boundary.
        for host, target_port, name, size, channel in [
            ("[::1]", bound["port"], "direct", 5 * 1024 * 1024, "clipboard"),
            ("127.0.0.1", port, "relay", 5 * 1024 * 1024 + 1, "transfer"),
        ]:
            client("update_peer_endpoint", device_id=peer, ip=host, port=target_port)
            text = name + " " + secrets.token_hex(8) + " 中文"
            file = root / (name + "-测试.bin")
            payload = os.urandom(size)
            file.write_bytes(payload)
            client("enqueue_message_text", target_device_ids=[peer], text=text)
            client("enqueue_message_file", target_device_ids=[peer], file_path=str(file))
            file.write_bytes(b"new local version")
            deadline = time.monotonic() + 30
            while True:
                out = client("list_outbox_messages")["messages"]
                rows = server("list_transfer_history")["records"]
                statuses = [row["message"]["overall_status"] for row in out]
                if statuses and all(s == "sent" for s in statuses):
                    break
                if "failed" in statuses or time.monotonic() > deadline:
                    raise AssertionError(out)
                time.sleep(0.25)
            assert sum(row["content"] == text for row in rows) == 1, rows
            assert any(row["kind"] == "file" and row["title"] == file.name for row in rows), rows
            queued = [row for row in out if row["message"]["title"] == file.name]
            assert len(queued) == 1 and queued[0]["targets"][0]["channel"] == channel
            assert (storage / "received" / file.name).read_bytes() == payload
            print(f"{name} text + {len(payload)} bytes verified via {channel}")
        server("prepare_graceful_restart")
    finally:
        client.close()
        server.close()


def main():
    key = secrets.token_hex(32)
    with tempfile.TemporaryDirectory(prefix="everyone-wan-") as root:
        relay = subprocess.Popen(
            [BUILD / ("lanvault-relay.exe" if WINDOWS else "lanvault-relay"),
             "127.0.0.1:0", "127.0.0.1:0"],
            env=dict(os.environ, EVERYONENAS_RELAY_KEY=key),
            stderr=subprocess.PIPE, text=True,
        )
        try:
            exercise(Path(root), relay, key)
        finally:
            relay.terminate()
            relay.wait()


if __name__ == "__main__":
    if sys.argv[2:] == ["worker"]:
        worker()
    else:
        main()
