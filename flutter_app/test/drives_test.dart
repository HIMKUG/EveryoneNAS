import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/features/library/files.dart';
import 'package:lanvault_app/features/library/volume_identity.dart';
import 'package:lanvault_app/features/library/workspace.dart';
import 'package:lanvault_app/features/library/jobs.dart';
import 'package:path/path.dart' as p;

class _Bridge implements LanVaultBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;
  late Directory source;
  late Directory target;
  setUp(() async {
    final original = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = original);
    tmp = await Directory.systemTemp.createTemp('enas-bound-');
    source = await Directory(p.join(tmp.path, 'source')).create();
    target = await Directory(p.join(tmp.path, 'target')).create();
  });
  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  test('wrong disk, reformat and a moved original drive letter', () {
    const id = r'\\?\Volume{00000000-0000-0000-0000-000000000000}\';
    const ref = VolumeRef(id, '0000000A', r'H:\', 'camera');
    final chosen = VolumeRef.fromJson(ref.json());
    expect(
        () => chosen.resolve(
            inspect: (_) => const VolumeRef(id, '0000000B', r'H:\', 'camera'),
            locate: (_) => []),
        throwsA(isA<VolumeUnavailable>()));
    expect(
        () => chosen.resolve(
            inspect: (_) =>
                const VolumeRef('other', '0000000A', r'H:\', 'camera'),
            locate: (_) => []),
        throwsA(isA<VolumeUnavailable>()));
    expect(() => chosen.resolve(inspect: (_) => null, locate: (_) => []),
        throwsA(isA<VolumeUnavailable>()));
    final moved = chosen.resolve(
        inspect: (path) => path.startsWith('Q:')
            ? const VolumeRef(id, '0000000A', r'Q:\', 'camera')
            : null,
        locate: (_) => [r'Q:\']);
    expect(moved.path, r'Q:\camera');
  });

  test(
      'job refuses a serial mismatch, preserves data, and resumes on the correct volume',
      () async {
    final file = File(p.join(source.path, '图片.txt'));
    await file.writeAsString('old');
    final lib = Library(_Bridge(), home: Directory(p.join(tmp.path, 'app')));
    addTearDown(lib.dispose);
    await lib.init();
    await Future<void>.delayed(Duration.zero);
    final binding = await bindVolumes(source.path, target.path);
    final record = binding['targetVolume'] as Json;
    final serial = record['serial'] as String;
    record['serial'] = serial == '00000000' ? '00000001' : '00000000';
    final job = <String, dynamic>{
      ...binding,
      'id': 'case',
      'name': '复制',
      'interval': 0
    };
    lib.jobs.add(job);
    await lib.tick();
    expect(job['status'], contains('原卷'));
    expect(await scan(target.path), isEmpty);
    expect(job['paused'], isNot(true));
    record['serial'] = serial;
    await lib.tick();
    expect(job['done'], true, reason: job['status']);
    final copy = File(p.join(target.path, '图片.txt'));
    expect(await copy.readAsString(), 'old');
    await copy.writeAsString('right');
    final volumes = await JobVolumes.check(job);
    await replicate(source.path, target.path, job['history'],
        both: true, volumes: volumes);
    expect(await file.readAsString(), 'right');
    expect(await Directory(p.join(source.path, '.everyone-versions')).exists(),
        true);
  }, skip: !Platform.isWindows);

  test('imported legacy rules wait for local binding', () async {
    final lib = Library(_Bridge(), home: Directory(p.join(tmp.path, 'app')));
    addTearDown(lib.dispose);
    await lib.init();
    await Future<void>.delayed(Duration.zero);
    final j = <String, dynamic>{
      'name': 'imported',
      'id': 'x',
      'source': source.path,
      'target': target.path
    };
    lib.jobs.add(j);
    await lib.tick();
    expect(j['paused'], true);
    expect(j['status'], contains('核对'));
  }, skip: !Platform.isWindows);

  test(
      'download uses the selected volume for temporary files and final publication',
      () async {
    final binding = await bindVolumes(null, target.path);
    final pins = await JobVolumes.check(binding);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      r.response
        ..contentLength = 5
        ..write('hello')
        ..close();
    });
    final out = await download({
      'id': 'x',
      'name': 'item.bin',
      'target': target.path,
      'url': 'http://127.0.0.1:${server.port}/'
    }, (_, __) {}, () => false, targetVolume: pins.target);
    expect(await out.readAsString(), 'hello');
    expect(p.equals(out.parent.path, target.path), true);
  }, skip: !Platform.isWindows);

  test(
      'immutable snapshot DAV lists without fetch, single-flights readers and rejects writes',
      () async {
    final e =
        Entry('vault', 'sub/a & b.txt', 5, 1700000000000, revision: 'snapshot');
    final file =
        await File(p.join(target.path, 'content.txt')).writeAsString('hello');
    int calls = 0;
    final service = SnapshotDisk((item) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      return localEntry(file.path);
    });
    addTearDown(service.close);
    await service.serve('Demo', [e]);
    final uri = service.address.resolve('sub/a%20%26%20b.txt');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final props =
        await client.openUrl('PROPFIND', service.address.resolve('sub/'));
    props.headers.set('Depth', '1');
    final r = await props.close();
    expect(r.statusCode, 207);
    expect(await utf8.decoder.bind(r).join(), contains('a &amp; b.txt'));
    final h = await (await client.headUrl(uri)).close();
    expect(h.contentLength, 5);
    await h.drain<void>();
    final put = await (await client.putUrl(uri)).close();
    expect(put.statusCode, 405);
    await put.drain<void>();
    final gone =
        await (await client.getUrl(uri.resolve('/bad-token/sub'))).close();
    expect(gone.statusCode, 404);
    await gone.drain<void>();
    expect(calls, 0);
    Future<String> part(String range) async {
      final req = await client.getUrl(uri);
      req.headers.set('Range', range);
      final r = await req.close();
      expect(r.statusCode, 206);
      return utf8.decoder.bind(r).join();
    }

    expect(await Future.wait([part('bytes=0-1'), part('bytes=-3')]),
        ['he', 'llo']);
    expect(calls, 1);
    expect(await part('bytes=1-3'), 'ell');
    expect(calls, 1);
    expect(SnapshotDisk.mountArgs('Z:'),
        containsAll(['--read-only', '--network-mode', 'off']));
    expect(SnapshotDisk.mountArgs('Z:').join(' '),
        isNot(contains(service.address.path)));
    await service.close();
    expect(service.active, false);
  });

  test(
      'Explorer prefetch stays bounded and does not disclose snapshot paths through the root',
      () async {
    final out =
        await File(p.join(target.path, 'test.txt')).writeAsString('hello');
    int active = 0, peak = 0;
    final disk = SnapshotDisk((entry) async {
      active++;
      if (peak < active) peak = active;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      active--;
      return localEntry(out.path);
    });
    addTearDown(disk.close);
    await disk.serve('private album', [
      for (int i = 0; i < 6; i++)
        Entry('v', 'album$i.txt', 5, 1700000000000, revision: '1')
    ]);
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
    final before = await http.openUrl('PROPFIND', disk.address.resolve('/'));
    final public = await utf8.decoder.bind(await before.close()).join();
    expect(public, isNot(contains('album')));
    expect(public, isNot(contains(disk.address.pathSegments.first)));
    final parts = await Future.wait([
      for (int i = 0; i < 6; i++)
        http
            .getUrl(disk.address.resolve('album$i.txt'))
            .then((r) async => utf8.decoder.bind(await r.close()).join())
    ]);
    expect(peak, 2);
    expect(parts, everyElement('hello'));
  });

  test('failed hydration is retried and revoking a drive invalidates old URLs',
      () async {
    final out =
        await File(p.join(target.path, 'test.txt')).writeAsString('hello');
    int fetched = 0;
    final disk = SnapshotDisk((entry) async {
      if (++fetched == 1) throw const FileSystemException('test timeout');
      return localEntry(out.path);
    });
    addTearDown(disk.close);
    const files = [Entry('v', 'asset.txt', 5, 1700000000000, revision: '1')];
    await disk.serve('test', files);
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
    final first = disk.address.resolve('asset.txt');
    final failed = await (await http.getUrl(first)).close();
    expect(failed.statusCode, 503);
    await failed.drain<void>();
    expect(
        await utf8.decoder
            .bind(await (await http.getUrl(first)).close())
            .join(),
        'hello');
    expect(fetched, 2);
    await disk.close();
    await disk.serve('test', files);
    final prev =
        await (await http.getUrl(disk.address.resolve(first.path))).close();
    expect(prev.statusCode, 404);
    await prev.drain<void>();
  });

  test('snapshot provider rejects ambiguous names before binding', () async {
    final disk = SnapshotDisk((e) async => e);
    addTearDown(disk.close);
    for (final key in ['../evil', 'a.txt', 'A.txt/child', 'bad:name']) {
      await expectLater(
          disk.serve('Test', [
            const Entry('v', 'A.txt', 1, 0, revision: 'v1'),
            Entry('v', key, 1, 0, revision: 'v1')
          ]),
          throwsFormatException);
      expect(disk.active, false);
    }
  });

  test('Windows private job cleans up the launched helper on shutdown',
      () async {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final program =
        p.join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
    final child = await Process.start(program, [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      'Start-Sleep -Seconds 20'
    ]);
    try {
      final lease = MountLifetime(child);
      lease.close();
      lease.close();
      await child.exitCode.timeout(const Duration(seconds: 4));
    } finally {
      child.kill();
    }
  }, skip: !Platform.isWindows);

  final exe = Platform.environment['EN_TEST_RCLONE'];
  test('real rclone client reads only requested snapshot bytes via WebDAV',
      () async {
    final data = await File(p.join(tmp.path, 'data')).writeAsString('hello');
    var calls = 0;
    final disk = SnapshotDisk((_) async {
      calls++;
      return localEntry(data.path);
    });
    addTearDown(disk.close);
    const key = '来源 #1/a & b + 01.txt';
    await disk.serve(
        'test', [const Entry('v', key, 5, 1700000000000, revision: 's')]);
    Future<String> execute(List<String> args) async {
      final r = await Process.run(
          exe!, [...args, ...SnapshotDisk.commonArgs, '--timeout', '8s'],
          environment: disk.environment,
          includeParentEnvironment: false,
          stdoutEncoding: utf8,
          stderrEncoding: utf8);
      expect(r.exitCode, 0, reason: r.stderr.toString());
      return r.stdout;
    }

    expect(await execute(['lsf', ':webdav:', '-R']), contains(key));
    expect(calls, 0);
    expect(
        await execute(['cat', ':webdav:$key', '--offset', '1', '--count', '2']),
        'el');
    expect(calls, 1);
  }, skip: exe == null);
}
