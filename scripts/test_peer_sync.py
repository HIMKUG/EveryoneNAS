"""Two real FFI processes and the native relay, with a switchable loopback path.

Run python scripts/test_peer_sync.py <directory containing relay and FFI>.
"""
import os
import secrets
import socket
import socketserver
import select
import threading
import time
from urllib.parse import urlparse, parse_qs
from contextlib import ExitStack
import test_wan


class Proxy(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


class Forward(socketserver.BaseRequestHandler):
    def handle(self):
        try:
            with socket.create_connection(('127.0.0.1', self.server.port)) as nas:
                pair = (self.request, nas)
                while self.server.online:
                    for current in select.select(pair, [], [], 0.05)[0]:
                        block = current.recv(65536)
                        if not block:
                            return
                        (nas if current == self.request else self.request).sendall(block)
        except OSError:
            return


def until(check, label, timeout=45):
    start = time.monotonic()
    while time.monotonic() - start < timeout:
        if check():
            print(label, round(time.monotonic() - start, 2), 'seconds', flush=True)
            return
        time.sleep(.25)
    raise AssertionError(label)


def denied(call):
    try:
        call()
    except RuntimeError as exc:
        assert '授权' in str(exc) or '403' in str(exc), str(exc)
        return
    raise AssertionError('unexpected directory access')


def exercise(root, relay, key):
    control, public = relay.stderr.readline().split()[1::3]
    relay_port = int(public.rsplit(':', 1)[1])
    with ExitStack() as stack:
        host = test_wan.Node(root/'host', EVERYONENAS_RELAY_ADDR=control, EVERYONENAS_RELAY_KEY=key)
        stack.callback(host.close)
        client = test_wan.Node(root/'client')
        stack.callback(client.close)
        host('set_role_mode', mode='server_only')
        host('set_dual_stack', enabled=True)
        client('set_role_mode', mode='client_only')
        other = test_wan.Node(root / 'other')
        stack.callback(other.close)
        other('set_role_mode',mode='server_only')
        other_port = other('start_local_server',vault_path=str(root/'other-vault'),
                           quota_gb=1,web_password=secrets.token_hex(20),port=0)['port']
        meta = other('get_pairing_info')
        other_fp = parse_qs(urlparse(meta['pairing_qr_uri']).query)['fp'][0]
        other_id = client('pair_with_pin',ip='127.0.0.1#'+other_fp,
                          port=other_port,pin=meta['pairing_pin'])['device_id']
        bound = host('start_local_server', vault_path=str(root/'vault'), quota_gb=1,
                     web_password=secrets.token_hex(20), port=0)
        proxy = stack.enter_context(Proxy(('127.0.0.1', 0), Forward))
        proxy.online = True
        proxy.port = bound['port']
        threading.Thread(target=proxy.serve_forever, daemon=True).start()
        stack.callback(proxy.shutdown)
        info = host('get_pairing_info')
        fp = parse_qs(urlparse(info['pairing_qr_uri']).query)['fp'][0]
        peer = client('pair_with_pin', ip='127.0.0.1#'+fp, port=proxy.server_address[1],
                      pin=info['pairing_pin'])['device_id']
        sender = host('list_paired_peers')['peers'][0]['device_id']

        def local(op, **args):
            return client('network_action', device_id=peer, action=op, **args)

        def remote(op, **args):
            return host('network_action', device_id=sender, action=op, **args)

        left, right = root/'left', root/'right'
        left.mkdir()
        right.mkdir()
        (left/'中文').mkdir()
        data = os.urandom(3*1024*1024+13)
        (left/'中文/data.bin').write_bytes(data)
        (right/'incoming.txt').write_bytes(b'original')
        denied(lambda: local('link', path=str(left)))
        remote('grant', path=str(right))
        try:
            local('add_route',host='127.0.0.1',port=other_port,relay=False)
        except RuntimeError:
            assert len(local('status')['routes'])==1
        else:
            raise AssertionError('accepted wrong identity as alternate route')
        first = local('link', path=str(left))
        print('paired folder', first['status'], flush=True)
        assert (right/'中文/data.bin').read_bytes() == data
        assert (left/'incoming.txt').read_bytes() == b'original'
        (right/'incoming.txt').write_bytes(b'changed')
        local('sync')
        assert (left/'incoming.txt').read_bytes() == b'changed'
        (left/'incoming.txt').write_bytes(b'left')
        (right/'incoming.txt').write_bytes(b'right')
        assert '冲突' in local('sync')['status']
        assert (left/'incoming.txt').read_bytes() == b'left'
        assert (right/'incoming.txt').read_bytes() == b'right'
        (left/'中文/data.bin').unlink()
        local('sync')
        assert (left/'中文/data.bin').read_bytes() == data
        assert (right/'中文/data.bin').read_bytes() == data
        remote('revoke')
        denied(lambda: local('sync'))
        local('unlink')
        print('revocation, conflict, missing copy, multi-part bytes verified', flush=True)

        group = client('create_device_group', name='backup')['group']['group_id']
        client('add_group_member', group_id=group, device_id=peer)
        client('add_group_member', group_id=group, device_id=other_id)
        rule = client('upsert_group_rule', group_id=group, source_root=str(left),
                      name='offline', mode='diff_backup',wifi_only=False)['rule']
        client('upsert_rule_target_binding',rule_id=rule['rule_id'],target_device_id=peer)
        client('upsert_rule_target_binding',rule_id=rule['rule_id'],target_device_id=other_id)
        proxy.online = False
        time.sleep(.25)
        results = client('trigger_group_rule_sync',rule_id=rule['rule_id'])['outcome']['bindings']
        targets = {row['target_device_id']:row for row in results}
        outcome = targets[peer]
        assert targets[other_id]['status']=='synced',targets[other_id].get('error')
        before = other('list_snapshots')['snapshots']
        assert len(before)==1
        print('offline status',outcome['status'],outcome.get('error'),flush=True)
        assert outcome['status']=='offline_pending'
        local('add_route',host='127.0.0.1',port=relay_port,relay=True)
        until(lambda: local('status')['current']==f'https://127.0.0.1:{relay_port}','relay takeover')
        (left/'from-relay').write_bytes(b'over relay')
        client('enqueue_message_file',target_device_ids=[peer],file_path=str(left/'from-relay'))
        until(lambda: (root/'vault/received/from-relay').exists(),'queued file delivered')
        assert (root/'vault/received/from-relay').read_bytes()==b'over relay'
        def finished():
            rows=client('list_group_rules',group_id=group)['rules'][0]['bindings']
            status=next(row for row in rows if row['target_device_id']==peer)
            if status['status'] not in ('offline_pending','synced'):
                raise AssertionError(status.get('last_error'))
            return status['status']=='synced'
        until(finished,'offline backup reconciled')
        assert host('list_snapshots')['snapshots']
        assert other('list_snapshots')['snapshots']==before, 'already complete target was replayed'
        print('successful target unchanged; wrong-identity route rejected',flush=True)
        local('add_route',host='::1',port=bound['port'],relay=False)
        until(lambda: local('status')['current']==f'https://[::1]:{bound["port"]}','IPv6 direct restored')
        other('prepare_graceful_restart')
        host('prepare_graceful_restart')


if __name__ == '__main__':
    test_wan.exercise = exercise
    test_wan.main()
