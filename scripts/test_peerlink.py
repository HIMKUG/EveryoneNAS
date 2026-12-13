"""Local-only QUIC capability + device TLS + 2 independent FFI instances."""
import secrets
import socket
import subprocess
import tempfile
import time
import sys
import ssl
from pathlib import Path
from urllib.parse import parse_qs, urlparse
from test_wan import Node


def launch(mode, text, children):
    p = subprocess.Popen([sys.argv[2], mode, '--loopback-test'], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True)
    children.append(p)
    p.stdin.write(text + '\n')
    p.stdin.flush()
    reply = p.stdout.readline().strip()
    assert reply, mode
    return reply


def test(root):
    children = []
    server, client = Node(root/'nas'), Node(root/'phone')
    try:
        server('set_role_mode', mode='server_only')
        storage = root/'storage'
        bound = server('start_local_server', vault_path=str(storage), quota_gb=1,
                       web_password=secrets.token_hex(24), port=0)
        info = server('get_pairing_info')
        fp = parse_qs(urlparse(info['pairing_qr_uri']).query)['fp'][0]
        invite = launch('host', str(bound['port']), children)
        port = int(launch('join', invite, children).split(':')[1])
        client('set_role_mode',mode='client_only')
        peer = client('pair_with_pin',ip='127.0.0.1#'+fp,port=port,pin=info['pairing_pin'])['device_id']
        print('Paired using pinned TLS via isolated QUIC')
        with socket.create_connection(('127.0.0.1',port),timeout=8) as sock:
            sock.sendall(b'GET / HTTP/1.0\r\n\r\n')
            try:
                assert not sock.recv(64).startswith(b'HTTP/'), 'unexpected plain HTTP'
            except ConnectionResetError:
                pass
        print('No loopback HTTP privileges')
        source=root/'video.bin'
        data=secrets.token_bytes(6*1024*1024+3)
        source.write_bytes(data)
        client('enqueue_message_file',target_device_ids=[peer],file_path=str(source))
        until=time.monotonic()+35
        out=storage/'received'/source.name
        while time.monotonic()<until:
            if out.exists() and out.stat().st_size==len(data):
                break
            time.sleep(.2)
        assert out.read_bytes()==data
        print('6 MiB + 3 bytes verified, loopback only')
    finally:
        for p in children:
            p.stdin.close()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
        client.close()
        server.close()


if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='enas-link-') as directory:
        test(Path(directory))
