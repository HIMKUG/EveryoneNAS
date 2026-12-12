"""Local two-process regression for the library's snapshot index and partial restore.

Pass the directory containing a built FFI library, as for test_wan.py.
"""
import secrets
import tempfile
import time
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from test_wan import Node


def exercise(root):
    server = Node(root / "nas")
    client = Node(root / "pc")
    try:
        server("set_role_mode", mode="server_only")
        bound = server("start_local_server", vault_path=str(root / "vault"),
                       quota_gb=1, web_password=secrets.token_hex(20), port=0)
        info = server("get_pairing_info")
        fp = parse_qs(urlparse(info["pairing_qr_uri"]).query)["fp"][0]
        client("set_role_mode", mode="client_only")
        client("pair_with_pin", ip="127.0.0.1#" + fp, port=bound["port"],
               pin=info["pairing_pin"])
        source = root / "source"
        source.mkdir()
        (source / "test.txt").write_bytes(b"chosen")
        (source / "another.txt").write_bytes(b"skip")
        client("upsert_sync_rule", rule_id="test-library", local_dir=str(source),
               target_vault_id="default", enabled=True)
        client("trigger_incremental_scan", rule_id="test-library")
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            snaps = client("peer_snapshots")["snapshots"]
            if snaps:
                break
            time.sleep(0.25)
        assert snaps and snaps[0]["rule_id"] == "test-library", snaps
        sid = snaps[0]["snapshot_id"]
        files = client("snapshot_index", snapshot_id=sid)["files"]
        assert {r["name"] for r in files} == {"test.txt", "another.txt"}, files
        assert server("snapshot_index", snapshot_id=sid)["files"] == files
        expiry = server("snapshot_holds", snapshot_id=sid, days=7)["holds"][sid]
        assert server("snapshot_holds", snapshot_id=sid, days=1)["holds"][sid] == expiry
        assert server("snapshot_holds")["holds"][sid] == expiry
        assert all(len(r["digest"]) == 64 for r in files)
        dest = root / "restore"
        dest.mkdir()
        for paths in ([], ["../test.txt"], ["test.txt", "missing"]):
            try:
                client("restore_snapshot", snapshot_id=sid, target_dir=str(dest), paths=paths)
            except RuntimeError:
                pass
            else:
                raise AssertionError("invalid selection accepted")
        assert not list(dest.iterdir())
        for _ in range(2):
            result = client("restore_snapshot", snapshot_id=sid,
                            target_dir=str(dest), paths=["test.txt"])
            out = Path(result["output_path"])
            assert [f.name for f in out.iterdir()] == ["test.txt"]
            assert (out / "test.txt").read_bytes() == b"chosen"
        assert len(list(dest.iterdir())) == 2
        print("Local/remote index, partial restore, rejection and no-overwrite passed")
    finally:
        client.close()
        server.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="enas-library-") as tmp:
        exercise(Path(tmp))
