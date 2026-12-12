import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:lanvault_app/features/library/retrieval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:lanvault_app/bridge/lanvault_bridge.dart';
import 'package:lanvault_app/features/library/files.dart';
import 'package:lanvault_app/features/library/jobs.dart';
import 'package:lanvault_app/features/library/workspace.dart';
import 'package:lanvault_app/features/library/library_screen.dart';
import 'package:lanvault_app/features/library/portal.dart';
import 'package:lanvault_app/features/library/qr_widget.dart';

class _Bridge implements LanVaultBridge {
  @override
  Future<List<SnapshotSummaryModel>> listSnapshots({String? vaultId}) async =>
      [];
  @override
  Future<List<VaultSummaryModel>> listVaults() async => [];
  @override
  final pairedPeersNotifier = ValueNotifier<List<PairedPeerModel>>([]);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends Library {
  _Library() : super(_Bridge()) {
    loaded = true;
    files.addAll([
      const Entry('sample', '资料/长文件名-示例文件.txt', 113, 1500),
      const Entry('media', 'music.mp3', 15, 200)
    ]);
  }
  @override
  Future<void> refresh() async {}
}

void main() {
  testWidgets('筛选后批量操作只包含可见的已选文件', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lib = _Library();
    addTearDown(lib.dispose);
    await tester.pumpWidget(MaterialApp(home: LibraryScreen(library: lib)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全选'));
    await tester.pumpAndSettle();
    expect(find.text('操作 2 项'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '示例');
    await tester.pumpAndSettle();
    expect(find.text('操作 1 项'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '没有匹配的文件');
    await tester.pumpAndSettle();
    expect(find.textContaining('操作 '), findsNothing);
  });

  test('按问题找到文末原文、保留偏移并过滤弱匹配', () {
    final docs = {'a': '${"前言" * 5000}冷却风扇的转速是 2380 RPM', 'b': '无关章节'};
    final matches = retrieve(docs, '风扇的转速是多少？');
    expect(matches.first.file, 'a');
    expect(matches.first.start, greaterThan(8000));
    expect(matches.first.text, contains('2380 RPM'));
    expect(retrieve(docs, '宠物摄影'), isEmpty);
    expect(retrieve({'a': '测试设备' * 3000}, '设备'), hasLength(2));
  });
  test('相似照片分桶匹配与全量基准一致', () {
    final random = Random(12);
    final hashes = <String, String>{
      'a': '0000000000000000',
      'b': '0000000000000000',
      'c': '000000000000000f',
      'd': '00000000001f0000',
      for (int i = 0; i < 200; i++)
        '$i': List.generate(16, (_) => random.nextInt(16).toRadixString(16))
            .join()
    };
    final expected = {
      for (final a in hashes.entries)
        if (hashes.entries
            .any((b) => a.key != b.key && distance(a.value, b.value) <= 4))
          a.key
    };
    expect(similarKeys(hashes), expected);
    expect(expected, {'a', 'b', 'c'});
  });
  test('仅唯一内容匹配才推断改名', () {
    const a = Entry('r', 'a', 30, 0, hash: 'h');
    const b = Entry('r', 'b', 30, 0, hash: 'h');
    const c = Entry('r', 'c', 30, 0, hash: 'h');
    expect(diff([a], [b]), {'b': '重命名 · 原为 a'});
    expect(diff([a, c], [b]), {'a': '删除', 'c': '删除', 'b': '新增'});
  });
  test('多语言字幕不能串片或跨目录', () {
    const movie = Entry('s', 'E01.mp4', 1, 0);
    String? language(String s) => subtitleLanguage(movie, Entry('s', s, 1, 0));
    expect(language('E01.srt'), 'und');
    expect(language('E01.chs.forced.vtt'), 'zh-Hans');
    expect(language('E010.en.vtt'), isNull);
    expect(language('sub/E01.srt'), isNull);
  });
  test('仅强验证标签续传，按服务端限流提示调度', () {
    expect(strongTag('W/"x"'), false);
    expect(strongTag('"v1"'), true);
    expect(DownloadFailure.http(429, '120').retryAfter,
        const Duration(minutes: 2));
    expect(DownloadFailure.http(403, null).pause, true);
    expect(DownloadFailure.http(503, null).pause, false);
    expect(DownloadFailure.http(503, 'unknown').pause, false);
  });
  group('临时目录与传输', () {
    late Directory temp, a, b;
    late File src;
    setUp(() async {
      final original = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = original);
      temp = await Directory.systemTemp.createTemp('enas-library-');
      a = await Directory(p.join(temp.path, 'a')).create();
      b = await Directory(p.join(temp.path, 'b')).create();
      src = await File(p.join(a.path, '测试.txt')).writeAsString('hello, world');
    });
    tearDown(() async {
      await temp.delete(recursive: true);
    });
    test('HTTPS 投递需要授权且不能反向读取', () async {
      final portal = Portal();
      addTearDown(portal.close);
      final g = Grant(
          '临时', [], DateTime.now().add(const Duration(minutes: 5)), 1,
          inbox: b, password: 'test');
      final uri =
          Uri.parse(await portal.open(g, bind: InternetAddress.loopbackIPv4));
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      client.badCertificateCallback =
          (cert, host, port) => host == '127.0.0.1' && port == uri.port;
      addTearDown(() => client.close(force: true));
      final wrong = await client.postUrl(uri);
      wrong.contentLength = 6;
      wrong.write('pin=no');
      final denied = await wrong.close();
      expect(denied.statusCode, 403);
      await denied.drain<void>();
      final login = await client.postUrl(uri);
      login.followRedirects = false;
      login.contentLength = 8;
      login.write('pin=test');
      final session = await login.close();
      expect(session.statusCode, 303);
      await session.drain<void>();
      final put = await client.putUrl(uri.resolve('inbox?name=sample.txt'));
      put.cookies.addAll(session.cookies);
      put.headers.set('X-Upload-Id', 'a' * 36);
      put.contentLength = 3;
      put.write('abc');
      final uploaded = await put.close();
      expect(uploaded.statusCode, 201);
      await uploaded.drain<void>();
      final again = await client.putUrl(uri.resolve('inbox?name=sample.txt'));
      again.cookies.addAll(session.cookies);
      again.headers.set('X-Upload-Id', 'a' * 36);
      again.contentLength = 3;
      again.write('abc');
      final previous = await again.close();
      expect(previous.statusCode, 200);
      await previous.drain<void>();
      expect(g.uploads, 1);
      expect(g.bytes, 3);
      expect(await scan(b.path), hasLength(1));
      final req = await client.getUrl(uri.resolve('0'));
      req.cookies.addAll(session.cookies);
      final page = await utf8.decoder.bind(await req.close()).join();
      expect(page, contains('仅上传'));
      expect(page, isNot(contains('sample.txt')));
      expect(await File(p.join(b.path, 'sample.txt')).readAsString(), 'abc');
      expect(g.visits, 1);
      final missing = Grant('失效目录', [], g.expires, 1,
          local: true, inbox: Directory(p.join(temp.path, 'absent')));
      final base = Uri.parse(await portal.open(missing));
      final rejectedUpload =
          await client.putUrl(base.resolve('inbox?name=bad.txt'));
      rejectedUpload.contentLength = 1;
      rejectedUpload.write('a');
      final failure = await rejectedUpload.close();
      await failure.drain<void>();
      expect(failure.statusCode, 400);
      expect(
          missing.pendingFiles +
              missing.pendingBytes +
              missing.bytes +
              missing.uploads,
          0);
      final api = Grant('only', await scan(a.path),
          DateTime.now().add(const Duration(minutes: 1)), 2,
          api: true);
      final index = Uri.parse(await portal.open(api)).resolve('index');
      final unauthorized = await (await client.getUrl(index)).close();
      expect(unauthorized.statusCode, 403);
      await unauthorized.drain<void>();
      final authorized = await client.getUrl(index);
      authorized.headers.set('Authorization', 'Bearer ${api.id}');
      final catalog =
          jsonDecode(await utf8.decoder.bind(await authorized.close()).join());
      expect(catalog.single['name'], '测试.txt');
      expect(catalog.single.containsKey('path'), false);
      final dav = index.resolve('dav/');
      final access = 'Basic ${base64Encode(utf8.encode("reader:${api.id}"))}';
      final f = await client.openUrl('PROPFIND', dav);
      f.headers.set('Authorization', access);
      f.headers.set('Depth', '1');
      final props = await f.close();
      expect(props.statusCode, 207);
      expect(await utf8.decoder.bind(props).join(), contains('测试.txt'));
      final fileUri = dav.resolve(Uri.encodeComponent('1 - 测试.txt'));
      final file = await client.getUrl(fileUri);
      file.headers.set('Authorization', access);
      expect(
          await utf8.decoder.bind(await file.close()).join(), 'hello, world');
      final write = await client.putUrl(fileUri);
      write.headers.set('Authorization', access);
      final rejected = await write.close();
      expect(rejected.statusCode, 405);
      await rejected.drain<void>();
      portal.revoke(api);
      final expired = await (await client.getUrl(index)).close();
      expect(expired.statusCode, 404);
      await expired.drain<void>();
    });
    test('独立副本被修改时阻止释放，重新验证成功才移除', () async {
      final lib =
          Library(_Bridge(), home: Directory(p.join(temp.path, 'private')));
      addTearDown(lib.dispose);
      await lib.init();
      await lib.add(a.path);
      await lib.refresh();
      final e = lib.files.single;
      final copy = await verifiedCopy(e, b.path);
      lib.details(e)['verified'] = {
        'copy': copy.path,
        'hash': await digest(src.path),
        'root': b.path,
        'key': e.key
      };
      await lib.recycle(e);
      final key = lib.trash.keys.single;
      await copy.writeAsString('changed');
      await expectLater(lib.purgeVerified(key), throwsStateError);
      expect(await File(key).readAsString(), 'hello, world');
      await copy.writeAsString('hello, world');
      await lib.purgeVerified(key);
      expect(await File(key).exists(), false);
      expect(await copy.readAsString(), 'hello, world');
    });
    test('批量改写先暂停，批准后应用变更', () async {
      for (var i = 0; i < 20; i++) {
        await File(p.join(a.path, '$i.txt')).writeAsString('old');
      }
      final cache = <String, dynamic>{};
      final baseline = await replicate(a.path, b.path, {}, cache: cache);
      for (var i = 0; i < 20; i++) {
        await File(p.join(a.path, '$i.txt')).writeAsString('new content');
      }
      final hold =
          await replicate(a.path, b.path, baseline['history'], cache: cache);
      expect(hold['hold'], true);
      expect(await File(p.join(b.path, '0.txt')).readAsString(), 'old');
      final updated = await replicate(a.path, b.path, baseline['history'],
          cache: cache, approveBatch: true);
      expect(updated['copied'], 20);
      expect(await File(p.join(b.path, '0.txt')).readAsString(), 'new content');
    });
    test('目录按月份与文件类型自动分类并遵守扩展名筛选', () async {
      await File(p.join(a.path, 'skip.json')).writeAsString('{}');
      await replicate(a.path, b.path, {}, organize: true, filter: 'txt');
      expect((await scan(b.path)).single.title, '测试.txt');
      expect((await scan(b.path)).single.name, contains('阅读'));
    });
    test('多端进度拒绝迟到的旧版本并接受完播归零', () async {
      final portal = Portal();
      addTearDown(portal.close);
      final state = <String, dynamic>{};
      final file = (await scan(a.path)).single;
      final g = Grant(
          'demo', [file], DateTime.now().add(const Duration(minutes: 1)), 1,
          local: true, progress: state);
      final url = Uri.parse(await portal.open(g));
      final http = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => http.close(force: true));
      Future<int> save(int version, int pos) async {
        final r = await (await http
                .postUrl(url.resolve('position?i=0&v=$version&s=$pos')))
            .close();
        await r.drain<void>();
        return r.statusCode;
      }

      expect(await save(0, 20), 204);
      expect(await save(0, 4), 409);
      expect(state[file.key], 20);
      expect(await save(1, 0), 204);
      expect(state[file.key], 0);
    });
    test('清单区分同名来源并查出后来被修改的文件', () async {
      final other =
          await File(p.join(b.path, '测试.txt')).writeAsString('different');
      final file = await freeze(
          [...await scan(a.path), ...await scan(b.path)], temp.path);
      final data = jsonDecode(await File(file).readAsString());
      final roots = {'source-1': a.path, 'source-2': b.path};
      expect(await verifyManifest(data, roots), isEmpty);
      await other.writeAsString('altered');
      expect((await verifyManifest(data, roots)).single, contains('source-2'));
    });
    test('服务端换源后持久化失败，重启不得复用旧前缀；校验失败无成品', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = <String?>[];
      server.listen((r) {
        received.add(r.headers.value('range'));
        r.response.headers.set('etag', '"new"');
        r.response
          ..write('new-content')
          ..close();
      });
      final part = await File(p.join(b.path, '.everyone-retry.part'))
          .writeAsString('old');
      final job = <String, dynamic>{
        'url': 'http://127.0.0.1:${server.port}/demo',
        'id': 'retry',
        'target': b.path,
        'name': 'release.zip',
        'etag': '"old"'
      };
      await expectLater(
          download(job, (_, __) {}, () => false, checkpoint: () async {
            if (await part.length() != 0) {
              throw const FormatException('stale prefix');
            }
            throw StateError('checkpoint interrupted');
          }),
          throwsStateError);
      job['sha256'] = '0' * 64;
      await expectLater(download(job, (_, __) {}, () => false),
          throwsA(isA<DownloadFailure>()));
      expect(received, ['bytes=3-', null]);
      expect(await File(p.join(b.path, 'release.zip')).exists(), isFalse);
    });
    test('拒绝目录穿越、嵌套和非法名称', () async {
      for (final bad in ['..', 'a/b', 'C:x', 'con.txt', 'file.']) {
        expect(() => leaf(bad), throwsFormatException);
      }
      expect(() => safeJoin(a.path, '../b'), throwsFormatException);
      await expectLater(
          replicate(a.path, temp.path, {}), throwsFormatException);
    });
    test('预览不写入，双向同步保留冲突与上一个版本', () async {
      final preview =
          await replicate(a.path, b.path, {}, both: true, preview: true);
      expect(preview['changes'], hasLength(1));
      expect(await scan(b.path), isEmpty);
      Json state = {};
      Future<int> sync() async {
        final result = await replicate(a.path, b.path, state, both: true);
        state = result['history'];
        return result['copied'];
      }

      expect(await sync(), 1);
      final target = File(p.join(b.path, '测试.txt'));
      expect(await target.readAsString(), 'hello, world');
      expect(await sync(), 0);
      await target.writeAsString('来自右侧');
      expect(await sync(), 1);
      expect(await src.readAsString(), '来自右侧');
      await target.writeAsString('rr');
      await src.writeAsString('ll');
      expect(await sync(), 1);
      expect(await target.readAsString(), 'rr');
      expect(await src.readAsString(), 'll');
      expect(await scan(b.path), hasLength(2));
      await sync();
      expect(await scan(a.path), hasLength(1), reason: '冲突副本留在生成端，禁止自动回流');
      expect(await sync(), 0);
    });
    test('加密归档可还原，错误口令不会生成明文', () async {
      final encrypted = await encryptedCopy(
          (await scan(a.path)).single, b.path, 'correct passphrase');
      final enc = await localEntry(encrypted.path);
      await expectLater(
          encryptedCopy(enc, b.path, 'wrong passphrase', restore: true),
          throwsA(anything));
      expect(await scan(b.path), hasLength(1));
      final plain =
          await encryptedCopy(enc, b.path, 'correct passphrase', restore: true);
      expect(await plain.readAsString(), await src.readAsString());
    });
    test('回收站重启还原，路径冲突不覆盖', () async {
      final state = Directory(p.join(temp.path, 'app'));
      Library lib = Library(_Bridge(), home: state);
      await lib.init();
      await lib.add(a.path);
      await lib.refresh();
      await lib.recycle(lib.files.single);
      expect(await src.exists(), false);
      lib.dispose();
      lib = Library(_Bridge(), home: state);
      addTearDown(lib.dispose);
      await lib.init();
      final path = lib.trash.keys.single;
      await src.writeAsString('new');
      await expectLater(lib.undo(path), throwsA(isA<FileSystemException>()));
      expect(await src.readAsString(), 'new');
      await src.delete();
      await lib.undo(path);
      expect(await src.readAsString(), 'hello, world');
    });
    test('本机播放支持 Range 与错误范围', () async {
      final portal = Portal();
      addTearDown(portal.close);
      final grant = Grant('标题', await scan(a.path),
          DateTime.now().add(const Duration(minutes: 1)), 1,
          local: true);
      final uri = Uri.parse(await portal.open(grant));
      final http = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => http.close(force: true));
      final request = await http.getUrl(uri.resolve('0'));
      request.headers.set('Range', 'bytes=2-4');
      final result = await request.close();
      expect(result.statusCode, 206);
      expect(await utf8.decoder.bind(result).join(), 'llo');
      final bad = await http.getUrl(uri.resolve('0'));
      bad.headers.set('Range', 'bytes=22-');
      final invalid = await bad.close();
      expect(invalid.statusCode, 416);
      await invalid.drain<void>();
    });
    test('下载断点续传且不覆盖已有同名文件', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((r) {
        expect(r.headers.value('Range'), 'bytes=3-');
        expect(r.headers.value('If-Range'), '"1"');
        r.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes 3-5/6')
          ..contentLength = 3
          ..write('def')
          ..close();
      });
      await File(p.join(a.path, '.everyone-id.part')).writeAsString('abc');
      final f = await download({
        'id': 'id',
        'target': a.path,
        'name': '测试.txt',
        'etag': '"1"',
        'url': 'http://127.0.0.1:${server.port}/file'
      }, (_, __) {}, () => false);
      expect(await f.readAsString(), 'abcdef');
      expect(await src.readAsString(), 'hello, world');
    });
  });
  test('快照按路径和摘要对比', () {
    expect(
        diff([
          const Entry('v', 'a', 3, 0),
          const Entry('v', 'b', 1, 0)
        ], [
          const Entry('v', 'a', 3, 1, hash: 'new'),
          const Entry('v', 'c', 0, 0)
        ]),
        {'a': '修改', 'b': '删除', 'c': '新增'});
  });
  test('扫码仅接受配对格式并保持端口及前导零', () {
    final v = decodePairing(
        'lanvault://pair?ip=192.168.1.2&port=7842&fp=00112233445566778899aabbccddeeff&pin=001122');
    expect(v.pin, '001122');
    expect(v.port, 7842);
    expect(() => decodePairing('https://example.org'), throwsFormatException);
  });
  for (final width in [360, 1280]) {
    testWidgets('$width px 全部应用与搜索', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = _Library();
      addTearDown(lib.dispose);
      for (var i = 0; i < sections.length; i++) {
        await tester.pumpWidget(MaterialApp(
            home: LibraryScreen(key: ValueKey(i), library: lib, section: i)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (i == 0) {
          await tester.enterText(find.byType(TextField), '示例');
          await tester.pumpAndSettle();
          expect(find.text('1 项'), findsOneWidget);
        }
      }
    });
  }
}
