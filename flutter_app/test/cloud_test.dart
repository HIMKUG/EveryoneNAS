import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:lanvault_app/features/cloud/rclone.dart';
import 'package:lanvault_app/features/cloud/cloud_queue.dart';
import 'package:lanvault_app/features/cloud/cloud_screen.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';

class _Bridge implements LanVaultBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Engine extends Rclone {
  _Engine({this.empty = false}) : super('test', 'config');
  final bool empty;
  @override
  Future<String> version() async => 'rclone test';
  @override
  Future<List<CloudRemote>> remotes({bool managed = false}) async =>
      empty || managed
          ? []
          : [
              const CloudRemote('我的云盘', 'drive'),
              const CloudRemote('家庭 NAS', 'webdav')
            ];
  @override
  Future<List<CloudEntry>> list(CloudRemote remote, List<String> folders,
          {CloudCancel? cancel}) async =>
      [
        if (folders.isEmpty) const CloudEntry('相册合集', true, -1, null),
        const CloudEntry('非常长的中文照片名称-家庭相册-2026-12-13.jpg', false, 12000, null)
      ];
}

void main() {
  test('remote addresses stay under one configured name', () {
    expect(suggestLocalName('con.txt'), '_con.txt');
    expect(suggestLocalName('我的*相册?.jpg'), '我的_相册_.jpg');
    expect(() => suggestLocalName('../test'), throwsA(isA<CloudException>()));
    expect(const CloudRemote('账户 A', 'alias').address(['nested', 'file.txt']),
        '账户 A:nested/file.txt');
    for (final name in [
      '',
      '..',
      '.',
      'a/b',
      r'a\b',
      'C:local',
      'nul.txt',
      'test.',
      'a?b',
      'file*'
    ]) {
      expect(() => localLeaf(name), throwsA(isA<CloudException>()));
    }
  });
  test('only transient failures retry and cancellation stops waiting',
      () async {
    int count = 0;
    final periods = <int>[];
    await runTransfer(
        cancel: CloudCancel(),
        attempt: () async {
          if (++count < 3) {
            throw const CloudException('transient', transient: true);
          }
        },
        onRetry: periods.add,
        delays: [0, 0, 0]);
    expect(count, 3);
    expect(periods, [0, 0]);
    count = 0;
    await expectLater(
        runTransfer(
            cancel: CloudCancel(),
            attempt: () async {
              count++;
              throw const CloudException('authorization');
            },
            onRetry: periods.add),
        throwsA(isA<CloudException>()));
    expect(count, 1);
    final cancel = CloudCancel();
    await expectLater(
        runTransfer(
            cancel: cancel,
            attempt: () async {
              throw const CloudException('transient', transient: true);
            },
            onRetry: (_) => cancel.cancel()),
        throwsA(isA<CloudException>()));
  });
  for (final width in [360.0, 1240.0]) {
    testWidgets(
        'CloudScreen ${width.toInt()} px browse, filter and switch connections',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 740);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final bridge = _Bridge();
      await t.pumpWidget(
          MaterialApp(home: CloudScreen(bridge: bridge, engine: _Engine())));
      await t.pumpAndSettle();
      await t.tap(find.text('我的云盘'));
      await t.pumpAndSettle();
      expect(find.text('上传文件'), findsOneWidget);
      expect(find.text('相册合集'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'missing');
      await t.pumpAndSettle();
      expect(find.text('当前目录没有匹配项'), findsOneWidget);
      await t.tap(find.byTooltip('清空'));
      await t.pumpAndSettle();
      await t.tap(find.text('相册合集'));
      await t.pumpAndSettle();
      expect(find.text('上一级'), findsOneWidget);
      await t.tap(find.text('全部连接'));
      await t.pumpAndSettle();
      expect(find.text('家庭 NAS'), findsOneWidget);
      await t.tap(find.text('传输 0'));
      await t.pumpAndSettle();
      expect(find.text('暂无传输任务'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('an empty profile offers usable local and provider setup entries',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: CloudScreen(bridge: _Bridge(), engine: _Engine(empty: true))));
    await t.pumpAndSettle();
    expect(find.text('添加文件夹连接'), findsOneWidget);
    await t.tap(find.text('配置云盘'));
    await t.pumpAndSettle();
    expect(find.text('打开向导'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
  final path = Platform.environment['EVERYONENAS_TEST_RCLONE'];
  group('isolated rclone integration', () {
    late Directory session, source, destination;
    late Rclone engine;
    late CloudRemote first, second;
    setUp(() async {
      session = await Directory.systemTemp.createTemp('enas-cloud-');
      source = await Directory(p.join(session.path, 'first')).create();
      destination = await Directory(p.join(session.path, 'second')).create();
      final config = p.join(session.path, 'cfg', 'rclone.conf');
      final user = p.join(session.path, 'test-user.conf');
      await File(user).writeAsString(
          '[preconfigured]\ntype = alias\nremote = ${source.path}\n');
      engine = Rclone(path!, config, systemConfig: user, isolated: true);
      first = await engine.addDirectory('甲 存储', source.path);
      second = await engine.addDirectory('另一个', destination.path);
    });
    tearDown(() async {
      await session.delete(recursive: true);
    });
    test(
        'discovery and two connections, directory, upload, download, conflict preservation',
        () async {
      expect(await engine.version(), startsWith('rclone '));
      expect((await engine.remotes()).single.name, 'preconfigured');
      expect((await engine.remotes(managed: true)).map((r) => r.name),
          containsAll(['甲 存储', '另一个']));
      expect((await engine.usage(first)).total, greaterThan(0));
      await engine.createFolder(second, [], 'A 旅行');
      expect((await engine.list(second, [])).single.directory, true);
      final bytes = utf8.encode('小文件完整性校验 · 0123456789');
      final file = await File(p.join(source.path, '资料.md')).writeAsBytes(bytes);
      expect((await engine.list(first, [])).single.name, '资料.md');
      const names = ['A 旅行', '资料.md'];
      final up = CloudTransfer(
          remote: second,
          path: names,
          local: file.path,
          upload: true,
          directory: false);
      final reports = <CloudProgress>[];
      await engine.copy(up, CloudCancel(), reports.add);
      expect(reports.last.bytes, bytes.length);
      final entry = (await engine.list(second, ['A 旅行'])).single;
      expect(entry.name, '资料.md');
      expect(entry.size, bytes.length);
      final result = File(p.join(session.path, 'output.md'));
      await engine.copy(
          CloudTransfer(
              remote: second,
              path: names,
              local: result.path,
              upload: false,
              directory: false),
          CloudCancel(),
          reports.add);
      expect(await result.readAsBytes(), bytes);
      await file.writeAsString('不同内容');
      await expectLater(engine.copy(up, CloudCancel(), reports.add),
          throwsA(isA<CloudException>()));
      expect(await File(p.joinAll([destination.path, ...names])).readAsBytes(),
          bytes);
      await expectLater(engine.addDirectory('甲 存储', destination.path),
          throwsA(isA<CloudException>()));
      expect((await engine.list(first, [])).single.name, '资料.md');
    });
    test(
        'unavailable WebDAV retries after the local service starts, then round trips bytes',
        () async {
      final portReservation =
          await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = portReservation.port;
      await portReservation.close();
      await File(engine.systemConfig!).writeAsString(
          '\n[testdav]\ntype = webdav\nurl = http://127.0.0.1:$port/\nvendor = rclone\n',
          mode: FileMode.append);
      const remote = CloudRemote('testdav', 'webdav');
      int attempts = 0;
      final retries = <int>[];
      Process? webdav;
      try {
        await runTransfer(
            cancel: CloudCancel(),
            delays: [1, 1],
            onRetry: retries.add,
            attempt: () async {
              attempts++;
              if (attempts == 2) {
                webdav = await Process.start(
                    path!,
                    [
                      'serve',
                      'webdav',
                      destination.path,
                      '--addr',
                      '127.0.0.1:$port',
                      '--config',
                      engine.systemConfig!,
                      '--ask-password=false'
                    ],
                    includeParentEnvironment: false,
                    environment: Map.fromEntries(Platform.environment.entries
                        .where((v) =>
                            !v.key.toUpperCase().startsWith('RCLONE_'))));
                unawaited(webdav!.stdout.drain<void>());
                unawaited(webdav!.stderr.drain<void>());
                for (int n = 0; n < 80; n++) {
                  try {
                    final sock = await Socket.connect(
                        InternetAddress.loopbackIPv4, port,
                        timeout: const Duration(milliseconds: 100));
                    sock.destroy();
                    break;
                  } on SocketException {
                    await Future<void>.delayed(
                        const Duration(milliseconds: 50));
                  }
                }
              }
              expect(await engine.list(remote, []), isEmpty);
            });
        expect(retries, isNotEmpty);
        expect(attempts, greaterThan(1));
        final media = await File(p.join(source.path, '影像.txt'))
            .writeAsBytes(List.generate(16384, (i) => i % 251));
        final restored = File(p.join(session.path, 'result.txt'));
        await engine.createFolder(remote, [], '相册');
        const items = ['相册', '影像.txt'];
        await engine.copy(
            CloudTransfer(
                remote: remote,
                path: items,
                local: media.path,
                upload: true,
                directory: false),
            CloudCancel(),
            (_) {});
        expect((await engine.list(remote, ['相册'])).single.name, items.last);
        await engine.copy(
            CloudTransfer(
                remote: remote,
                path: items,
                local: restored.path,
                upload: false,
                directory: false),
            CloudCancel(),
            (_) {});
        expect(await sha256.bind(media.openRead()).first,
            await sha256.bind(restored.openRead()).first);
      } finally {
        if (webdav != null) {
          webdav!.kill();
          await webdav!.exitCode;
        }
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
    test('copy of nested folder preserves unrelated files', () async {
      final child = await Directory(p.join(source.path, 'more')).create();
      await File(p.join(child.path, 'file.txt')).writeAsString('content');
      await File(p.join(destination.path, 'keep.txt')).writeAsString('kept');
      final result = CloudTransfer(
          remote: second,
          path: ['copied'],
          local: source.path,
          upload: true,
          directory: true);
      await engine.copy(result, CloudCancel(), (_) {});
      expect(
          await File(p.join(destination.path, 'copied', 'more', 'file.txt'))
              .readAsString(),
          'content');
      expect(await File(p.join(destination.path, 'keep.txt')).readAsString(),
          'kept');
    });
    test(
        'WebDAV session credentials travel over stdin and child environment, never saved to config',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final expected = await File(engine.privateConfig).readAsBytes();
      final login = 'check-${DateTime.now().microsecondsSinceEpoch}';
      final password = 'local private token with spaces';
      final endpoint = 'http://127.0.0.1:${server.port}/';
      var seen = false;
      server.listen((request) async {
        final r = request.response;
        if (request.headers.value('Authorization') !=
            'Basic ${base64Encode(utf8.encode('$login:$password'))}') {
          r.headers.set('www-authenticate', 'Basic realm="test"');
          r.statusCode = 401;
          await r.close();
          return;
        }
        seen = true;
        r.statusCode = 207;
        r.headers.contentType =
            ContentType('application', 'xml', charset: 'utf-8');
        r.write('''<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">
       <d:response><d:href>/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
       <d:response><d:href>/test.txt</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>123</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
       </d:multistatus>''');
        await r.close();
      });
      try {
        await expectLater(
            engine.webDav('http://example.test/', login, password),
            throwsA(isA<CloudException>()));
        await expectLater(
            engine.webDav('https://u:p@example.test/', login, password),
            throwsA(isA<CloudException>()));
        final dav = await engine.webDav(endpoint, login, password);
        expect((await engine.list(dav, [])).single.name, 'test.txt');
        expect(seen, true);
        expect(await File(engine.privateConfig).readAsBytes(), expected);
        dav.disconnect();
        await expectLater(engine.list(dav, []), throwsA(isA<CloudException>()));
      } finally {
        await server.close(force: true);
      }
    });
    test('cancel live rate-limited copy, retry and verify digest through queue',
        () async {
      final limit = Rclone(path!, engine.privateConfig,
          systemConfig: engine.systemConfig,
          isolated: true,
          bandwidthLimit: 128);
      final src = await File(p.join(source.path, 'large.bin'))
          .writeAsBytes(List<int>.generate(4 * 1024 * 1024, (n) => n % 251));
      final job = CloudTransfer(
          remote: second,
          path: ['copy.bin'],
          local: src.path,
          upload: true,
          directory: false);
      final queue = CloudQueue();
      final firstAttempt = queue.enqueue(job, limit);
      final queued = queue.enqueue(
          CloudTransfer(
              remote: second,
              path: ['skipped.bin'],
              local: src.path,
              upload: true,
              directory: false),
          engine);
      queue.stop(queued);
      expect(queued.stage, TransferStage.cancelled);
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while ((firstAttempt.progress?.bytes ?? 0) == 0 &&
          !firstAttempt.finished &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      queue.stop(firstAttempt);
      while (!firstAttempt.finished && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(firstAttempt.stage, TransferStage.cancelled);
      expect(firstAttempt.progress?.bytes, greaterThan(0));
      expect(await File(p.join(destination.path, 'copy.bin')).exists(), false);
      final retry = queue.enqueue(job, engine);
      while (!retry.finished && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(retry.stage, TransferStage.done);
      final dst = File(p.join(destination.path, 'copy.bin'));
      expect(await sha256.bind(dst.openRead()).first,
          await sha256.bind(src.openRead()).first);
      expect(
          await File(p.join(destination.path, 'skipped.bin')).exists(), false);
      expect(queue.active, 0);
    });
  },
      skip: path == null
          ? 'Set EVERYONENAS_TEST_RCLONE to a verified rclone binary'
          : false);
}
