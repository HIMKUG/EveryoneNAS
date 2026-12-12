import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:basic_utils/basic_utils.dart';
import 'package:lanvault_app/features/tv/receivers.dart';
import 'package:lanvault_app/features/tv/transcoding.dart';
import 'package:lanvault_app/features/tv/screen_server.dart';
import 'package:lanvault_app/features/extensions/plugin_host.dart';
import 'package:lanvault_app/features/library/files.dart';

void main() {
  late Directory dir;
  late Entry film;
  late HttpClient http;
  final loop = InternetAddress.loopbackIPv4;
  setUp(() async {
    final prev = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prev);
    dir = await Directory.systemTemp.createTemp('enas-render-');
    await File(p.join(dir.path, '假日.mp4')).writeAsString('0123456789');
    film = (await scan(dir.path)).single;
    http = HttpClient()..findProxy = (_) => 'DIRECT';
  });
  tearDown(() async {
    http.close(force: true);
    await dir.delete(recursive: true);
  });
  test(
      'TV refuses unpaired browsers, pairs once, acknowledges commands and revokes playback',
      () async {
    final server = ScreenServer((v) async => utf8.encode(v));
    addTearDown(server.close);
    await server.start(loop, [film]);
    final base = Uri.parse(server.url);
    final cookies = <Cookie>[];
    Future<(int, String)> get(String name,
        {bool post = false, String? range}) async {
      final req = await http.openUrl(post ? 'POST' : 'GET', base.resolve(name));
      req.cookies.addAll(cookies);
      if (post) {
        req.headers.set('X-EveryoneNAS', 'tv');
        req.contentLength = 0;
      }
      if (range != null) req.headers.set('Range', range);
      final r = await req.close();
      cookies.addAll(r.cookies);
      return (r.statusCode, await utf8.decoder.bind(r).join());
    }

    expect((await get('catalog')).$1, 401);
    final response = await get('pair', post: true);
    expect(response.$1, 200);
    final session = server.sessions.values.single;
    expect(jsonDecode(response.$2)['code'], session.code);
    expect((await get('media/0/file')).$1, 401);
    server.approve(session);
    expect((await get('catalog')).$2, contains('假日.mp4'));
    expect(await get('media/0/file', range: 'bytes=3-6'), (206, '3456'));
    expect(await get('media/0/file', range: 'bytes=-2'), (206, '89'));
    session.send('pause');
    expect((await get('status?ack=0', post: true)).$2, contains('pause'));
    expect(
        (await get('status?ack=1', post: true)).$2, isNot(contains('pause')));
    expect((await get('resume?id=0&pos=3&v=0', post: true)).$1, 200);
    expect((await get('resume?id=0&pos=9&v=0', post: true)).$1, 409);
    server.revoke(session);
    expect((await get('media/0/file')).$1, 401);
    final link = server.issue(loop.address, 0);
    expect(await get('${link}file'), (200, '0123456789'));
    expect((await get('${link.replaceFirst('/0/', '/1/')}file')).$1, 403);
    server.withdraw(link);
    expect((await get('${link}file')).$1, 403);
  });
  test('DLNA device description and SOAP play, seek, pause, volume, stop',
      () async {
    final receiver = await HttpServer.bind(loop, 0);
    addTearDown(() => receiver.close(force: true));
    final calls = <String>[], bodies = <String>[];
    receiver.listen((req) async {
      calls.add(
          req.headers.value('SOAPACTION')!.split('#').last.replaceAll('"', ''));
      bodies.add(await utf8.decoder.bind(req).join());
      req.response.write('<ok/>');
      await req.response.close();
    });
    final base = Uri.parse('http://127.0.0.1:${receiver.port}/description.xml');
    const template =
        '<root><device><friendlyName>TV</friendlyName><serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/av</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service></serviceList></device></root>';
    expect(
        parseRenderer(template.replaceAll('/av', 'http://192.0.2.1/av'), base),
        isNull);
    final renderer = Dlna(parseRenderer(template, base)!);
    await renderer.load('http://127.0.0.1/0', 'video/mp4', 'A & B');
    await renderer.command('seek', 125);
    await renderer.command('pause');
    await renderer.command('volume', .75);
    await renderer.command('stop');
    expect(calls,
        ['SetAVTransportURI', 'Play', 'Seek', 'Pause', 'SetVolume', 'Stop']);
    expect(bodies[2], contains('00:02:05'));
    expect(bodies[4], contains('>75<'));
  });
  test(
      'Google Cast V2 framed TLS receiver launches, plays and accepts playback commands',
      () async {
    final keys = CryptoUtils.generateRSAKeyPair(keySize: 2048);
    final key = keys.privateKey as RSAPrivateKey;
    final request = X509Utils.generateRsaCsrPem(
        {'CN': 'loopback'}, key, keys.publicKey as RSAPublicKey);
    final cert = X509Utils.generateSelfSignedCertificate(key, request, 1);
    final ctx = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(cert))
      ..usePrivateKeyBytes(
          utf8.encode(CryptoUtils.encodeRSAPrivateKeyToPem(key)));
    final socket = await SecureServerSocket.bind(loop, 0, ctx);
    addTearDown(socket.close);
    final calls = <String>[];
    socket.listen((s) {
      var buf = Uint8List(0);
      s.listen((block) {
        buf = Uint8List.fromList([...buf, ...block]);
        while (buf.length >= 4) {
          final n = ByteData.sublistView(buf).getUint32(0);
          if (buf.length < n + 4) return;
          final msg = decodeCast(buf.sublist(4, n + 4))!;
          buf = buf.sublist(n + 4);
          final op = msg.$2['type'] as String;
          calls.add(op);
          if (!msg.$2.containsKey('requestId')) continue;
          final reply = castFrame('receiver-0', 'sender', msg.$1, {
            'requestId': msg.$2['requestId'],
            'type':
                msg.$1 == GoogleCast.media ? 'MEDIA_STATUS' : 'RECEIVER_STATUS',
            'status': msg.$1 == GoogleCast.media
                ? [
                    {'mediaSessionId': 22}
                  ]
                : {
                    'applications': [
                      if (op == 'LAUNCH')
                        {'appId': 'CC1AD845', 'transportId': 'lane'}
                    ]
                  }
          });
          s.add(reply.sublist(0, 5));
          s.add(reply.sublist(5));
        }
      }, onDone: s.destroy);
    });
    final cast = GoogleCast(
        Receiver('loop', loop.address, CastType.google, port: socket.port));
    addTearDown(cast.close);
    await cast.load(
        'http://127.0.0.1/list', 'application/vnd.apple.mpegurl', '长标题' * 100);
    await cast.command('pause');
    await cast.command('seek', 12);
    await cast.command('volume', .25);
    await cast.command('play');
    await cast.command('stop');
    expect(
        calls,
        containsAllInOrder([
          'GET_STATUS',
          'LAUNCH',
          'LOAD',
          'PAUSE',
          'SEEK',
          'SET_VOLUME',
          'PLAY',
          'STOP'
        ]));
  });
  test(
      'Plugin API scopes files, rejects unsupported permissions, stages suggestions and revokes immediately',
      () async {
    final host = PluginHost();
    addTearDown(host.close);
    PluginManifest spec(List<String> p) => PluginManifest.parse(jsonEncode({
          'api': 1,
          'id': 'demo.test',
          'name': 'Demo',
          'version': '1',
          'permissions': p
        }));
    expect(() => spec(['catalog.read', 'files.delete']), throwsFormatException);
    final grant =
        await host.authorize(spec(['catalog.read', 'tags.propose']), [film]);
    final second =
        await host.authorize(spec(['catalog.read', 'file.read']), [film]);
    Future<(int, String)> send(String route, String token,
        {bool post = false}) async {
      final req = await http.openUrl(
          post ? 'POST' : 'GET', Uri.parse('${host.endpoint}/$route'));
      req.headers.set('Authorization', 'Bearer $token');
      if (post) {
        final data = utf8.encode(jsonEncode({'tags': '假日'}));
        req.contentLength = data.length;
        req.add(data);
      }
      final res = await req.close();
      return (res.statusCode, await utf8.decoder.bind(res).join());
    }

    expect((await send('catalog', 'bad')).$1, 401);
    expect((await send('catalog', grant.secret)).$2, isNot(contains(dir.path)));
    expect((await send('files/0', grant.secret)).$1, 403);
    expect((await send('tags/0', grant.secret, post: true)).$1, 202);
    expect(grant.suggestions.single.tags, '假日');
    expect(await send('files/0', second.secret), (200, '0123456789'));
    expect((await send('files/1', second.secret)).$1, 404);
    host.revoke(second);
    expect((await send('files/0', second.secret)).$1, 401);
  });
  test('HLS includes seekable last partial segment and refuses invalid sizes',
      () {
    const m = PlaybackInfo(10.125, 1920, 1080, 'hevc', ['a'], []);
    expect(m.playlist(720, 0), contains('#EXTINF:2.1250,\n720-0-2.ts'));
    expect(m.master(0), contains('1080-0.m3u8'));
    expect(() => m.playlist(2160, 0), throwsFormatException);
  });
  final input = Platform.environment['MEDIA_DIR'];
  test('Real HEVC to HLS: random seek and parallel duplicate requests coalesce',
      () async {
    final e = (await scan(input!)).firstWhere((v) => v.title == 'sample.mkv');
    final t = Transcoder();
    addTearDown(t.close);
    final meta = await t.info(e);
    expect(meta.codec, 'hevc');
    final pieces =
        await Future.wait([t.segment(e, 720, 0, 3), t.segment(e, 720, 0, 3)]);
    expect(pieces.first.first, 0x47);
    expect(pieces.first, same(pieces.last));
    expect(t.segments, 1);
    expect((await t.segment(e, 480, 0, 0)).length, greaterThan(188));
  }, skip: input == null);
}
