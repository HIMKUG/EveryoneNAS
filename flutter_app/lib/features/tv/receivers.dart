import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:xml/xml.dart';
import '../library/portal.dart' show privateV4;
import '../library/files.dart';

enum CastType { dlna, google }

class Receiver {
  final String name, ip;
  final CastType type;
  final int port;
  final Map<String, (Uri, String)> services;
  Receiver(this.name, this.ip, this.type,
      {this.port = 8009, this.services = const {}});
  String get label => type == CastType.dlna ? 'DLNA' : 'Google Cast';
}

Future<List<Receiver>> discover(InternetAddress bind) async {
  final found = <String, Receiver>{};
  final errors = <Object>[];
  Future<void> upnp() async {
    final socket = await RawDatagramSocket.bind(bind, 0);
    try {
      final pending = <Future<void>>[];
      final seen = <String>{};
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket.receive();
        if (d == null || !privateV4(d.address) || seen.length > 32) return;
        final location =
            RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true)
                .firstMatch(ascii.decode(d.data, allowInvalid: true))?[1];
        final uri = Uri.tryParse(location ?? '');
        final ip = d.address.address;
        if (uri == null ||
            uri.host != ip ||
            uri.scheme != 'http' ||
            uri.userInfo.isNotEmpty ||
            !seen.add(location!)) {
          return;
        }
        pending.add(() async {
          try {
            final xml = await _request(uri);
            final r = parseRenderer(xml, uri);
            if (r != null) found['dlna:$ip'] = r;
          } catch (_) {/* ignore non-renderer advertisements */}
        }());
      });
      const target = 'urn:schemas-upnp-org:device:MediaRenderer:1';
      final message = ascii.encode(
          'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $target\r\n\r\n');
      for (int i = 0; i < 2; i++) {
        socket.send(message, InternetAddress('239.255.255.250'), 1900);
        await Future.delayed(const Duration(milliseconds: 1200));
      }
      await Future.wait(pending);
    } finally {
      socket.close();
    }
  }

  Future<void> cast() async {
    const type = '_googlecast._tcp.local';
    final client = MDnsClient();
    await client.start();
    try {
      final futures = <Future<void>>[];
      const limit = Duration(milliseconds: 1400);
      await for (final ptr in client.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(type),
          timeout: limit)) {
        if (futures.length >= 24) break;
        futures.add(() async {
          final srv = await client
              .lookup<SrvResourceRecord>(
                  ResourceRecordQuery.service(ptr.domainName),
                  timeout: limit)
              .first;
          final ip = (await client
                  .lookup<IPAddressResourceRecord>(
                      ResourceRecordQuery.addressIPv4(srv.target),
                      timeout: limit)
                  .first)
              .address;
          if (!privateV4(ip)) return;
          final label = ptr.domainName.split('._googlecast').first;
          found['cast:${ip.address}'] =
              Receiver(label, ip.address, CastType.google, port: srv.port);
        }()
            .catchError((Object _) {}));
      }
      await Future.wait(futures);
    } finally {
      client.stop();
    }
  }

  await Future.wait([
    upnp().catchError((Object e) {
      errors.add(e);
    }),
    cast().catchError((Object e) {
      errors.add(e);
    })
  ]);
  if (errors.length == 2) throw StateError('局域网发现不可用，检查网络或手动选择电视浏览器连接');
  return found.values.toList();
}

Receiver? parseRenderer(String text, Uri location) {
  final doc = XmlDocument.parse(text);
  final host = location.host;
  String? value(XmlElement n, String name) => n.childElements
      .where((e) => e.name.local == name)
      .firstOrNull
      ?.innerText
      .trim();
  final services = <String, (Uri, String)>{};
  for (final n
      in doc.descendantElements.where((e) => e.name.local == 'service')) {
    final type = value(n, 'serviceType') ?? '';
    final name = RegExp(
            r'^urn:schemas-upnp-org:service:(AVTransport|RenderingControl):\d+$')
        .firstMatch(type)?[1];
    final path = value(n, 'controlURL');
    if (name == null || path == null) continue;
    final uri = location.resolve(path);
    if (uri.host == host && uri.userInfo.isEmpty && uri.scheme == 'http') {
      services[name] = (uri, type);
    }
  }
  if (!services.containsKey('AVTransport')) return null;
  final name = doc.descendantElements
      .where((e) => e.name.local == 'friendlyName')
      .firstOrNull
      ?.innerText;
  return Receiver(name ?? host, host, CastType.dlna, services: services);
}

Future<String> _request(Uri url, {String? action, String? body}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..findProxy = (_) => 'DIRECT';
  try {
    final req = await client.openUrl(action == null ? 'GET' : 'POST', url);
    req.followRedirects = false;
    if (action != null) {
      req.headers.set('SOAPACTION', '"$action"');
      req.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
      final b = utf8.encode(body!);
      req.contentLength = b.length;
      req.add(b);
    }
    final res =
        await req.close().timeout(Duration(seconds: action == null ? 4 : 15));
    final buf = BytesBuilder();
    await for (final block in res.timeout(const Duration(seconds: 6))) {
      if (buf.length + block.length > 1048576) {
        throw const FormatException('设备返回数据过大');
      }
      buf.add(block);
    }
    if (res.statusCode < 200 || res.statusCode > 299) {
      throw HttpException('播放设备返回 HTTP ${res.statusCode}');
    }
    return utf8.decode(buf.takeBytes(), allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}

abstract class Renderer {
  Future<void> load(String url, String mime, String title);
  Future<void> command(String op, [double? value]);
  Future<void> close();
}

String _xml(String s) => const HtmlEscape().convert(s);

class Dlna implements Renderer {
  Dlna(this.device);
  final Receiver device;
  Future<void> invoke(String action, Map<String, String> params,
      {String service = 'AVTransport'}) async {
    final pair = device.services[service];
    if (pair == null) throw StateError('该设备不支持 $service');
    final envelope =
        '<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:$action xmlns:u="${pair.$2}"><InstanceID>0</InstanceID>${params.entries.map((p) => "<${p.key}>${_xml(p.value)}</${p.key}>").join()}</u:$action></s:Body></s:Envelope>';
    await _request(pair.$1, action: '${pair.$2}#$action', body: envelope);
  }

  @override
  Future<void> load(String url, String mime, String title) async {
    final kind =
        mime.startsWith('audio/') ? 'audioItem.musicTrack' : 'videoItem';
    final meta =
        '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"><item id="1" parentID="0" restricted="1"><dc:title>${_xml(title)}</dc:title><upnp:class>object.item.$kind</upnp:class><res protocolInfo="http-get:*:$mime:*">${_xml(url)}</res></item></DIDL-Lite>';
    try {
      await invoke(
          'SetAVTransportURI', {'CurrentURI': url, 'CurrentURIMetaData': meta});
    } on HttpException {
      await invoke(
          'SetAVTransportURI', {'CurrentURI': url, 'CurrentURIMetaData': ''});
    }
    await command('play');
  }

  @override
  Future<void> command(String op, [double? value]) async {
    switch (op) {
      case 'play':
        await invoke('Play', {'Speed': '1'});
      case 'pause':
        await invoke('Pause', {});
      case 'stop':
        await invoke('Stop', {});
      case 'volume':
        await invoke(
            'SetVolume',
            {
              'Channel': 'Master',
              'DesiredVolume': '${(value!.clamp(0, 1) * 100).round()}'
            },
            service: 'RenderingControl');
      case 'seek':
        final s = value!.round();
        String two(int n) => n.toString().padLeft(2, '0');
        await invoke('Seek', {
          'Unit': 'REL_TIME',
          'Target': '${two(s ~/ 3600)}:${two(s ~/ 60 % 60)}:${two(s % 60)}'
        });
      default:
        throw UnsupportedError(op);
    }
  }

  @override
  Future<void> close() async {}
}

/// Cast V2: a length-prefixed protobuf envelope around UTF-8 messages.
Uint8List castFrame(
    String source, String destination, String ns, Json payload) {
  final body = BytesBuilder()..add([8, 0]);
  void field(int tag, String text) {
    final b = utf8.encode(text);
    body.addByte(tag);
    var n = b.length;
    while (n >= 128) {
      body.addByte((n & 127) | 128);
      n >>= 7;
    }
    body.addByte(n);
    body.add(b);
  }

  field(18, source);
  field(26, destination);
  field(34, ns);
  body.add([40, 0]);
  field(50, jsonEncode(payload));
  return (BytesBuilder()
        ..add((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List())
        ..add(body.takeBytes()))
      .takeBytes();
}

(String, Json)? decodeCast(List<int> bytes) {
  int i = 0;
  int number() {
    int out = 0;
    for (int n = 0; n < 35 && i < bytes.length; n += 7) {
      final b = bytes[i++];
      out |= (b & 127) << n;
      if (b < 128) return out;
    }
    throw const FormatException('Cast 消息无效');
  }

  String? data, ns;
  while (i < bytes.length) {
    final tag = number();
    if (tag % 8 == 0) {
      number();
      continue;
    }
    if (tag % 8 != 2) return null;
    final length = number();
    if (i + length > bytes.length) return null;
    if (tag == 34) ns = utf8.decode(bytes.sublist(i, i + length));
    if (tag == 50) data = utf8.decode(bytes.sublist(i, i + length));
    i += length;
  }
  if (data == null || ns == null) return null;
  return (ns, jsonDecode(data) as Json);
}

class GoogleCast implements Renderer {
  GoogleCast(this.device);
  final Receiver device;
  static const receiver = 'urn:x-cast:com.google.cast.receiver',
      media = 'urn:x-cast:com.google.cast.media',
      beat = 'urn:x-cast:com.google.cast.tp.heartbeat',
      connection = 'urn:x-cast:com.google.cast.tp.connection';
  static const appId = 'CC1AD845';
  final sender = 'sender-${token(6)}';
  int seq = 0;
  SecureSocket? _socket;
  Timer? _heartbeat;
  String? _target;
  int? _media;
  final _pending = <int, Completer<Json>>{};
  Uint8List _buf = Uint8List(0);
  void _send(String ns, Json message, [String dest = 'receiver-0']) {
    final socket = _socket;
    if (socket == null) throw StateError('投屏已断开');
    socket.add(castFrame(sender, dest, ns, message));
  }

  Future<Json> _ask(String ns, Json body, [String dest = 'receiver-0']) async {
    final id = ++seq;
    final completer = Completer<Json>();
    _pending[id] = completer;
    try {
      _send(ns, {...body, 'requestId': id}, dest);
      final r = await completer.future.timeout(const Duration(seconds: 15));
      if ({
        'LOAD_FAILED',
        'LAUNCH_ERROR',
        'INVALID_REQUEST',
        'INVALID_PLAYER_STATE',
        'LOAD_CANCELLED'
      }.contains(r['type'])) {
        throw StateError('设备无法播放 ${r["type"]}');
      }
      return r;
    } finally {
      _pending.remove(id);
    }
  }

  void _accept(Uint8List b) {
    try {
      _buf = Uint8List.fromList([..._buf, ...b]);
      while (_buf.length >= 4) {
        final length = ByteData.sublistView(_buf).getUint32(0);
        if (length > 1048576) throw const FormatException();
        if (_buf.length < length + 4) return;
        final decoded = decodeCast(_buf.sublist(4, 4 + length));
        _buf = _buf.sublist(4 + length);
        if (decoded == null) continue;
        final (ns, msg) = decoded;
        if (ns == beat && msg['type'] == 'PING') _send(beat, {'type': 'PONG'});
        if (ns == media && msg['type'] == 'MEDIA_STATUS') {
          final status = msg['status'] as List?;
          if (status != null && status.isNotEmpty) {
            _media = status.first['mediaSessionId'];
          }
        }
        _pending.remove(msg['requestId'])?.complete(msg);
      }
    } catch (_) {
      unawaited(close());
    }
  }

  Future<void> _connect() async {
    final addr = InternetAddress(device.ip);
    if (!privateV4(addr) && !addr.isLoopback) throw StateError('请使用局域网设备');
    final s = await SecureSocket.connect(addr, device.port,
        timeout: const Duration(seconds: 6),
        onBadCertificate: (cert) =>
            cert.endValidity.isAfter(DateTime.now()) &&
            cert.startValidity.isBefore(DateTime.now()));
    _socket = s;
    s.listen(_accept, onDone: close, onError: (Object e) => close());
    _send(connection, {'type': 'CONNECT', 'origin': {}});
    _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_socket != null) _send(beat, {'type': 'PING'});
    });
    final state = await _ask(receiver, {'type': 'GET_STATUS'});
    String? target(Json data) {
      final list = data['status']?['applications'] as List? ?? [];
      return list.where((e) => e['appId'] == appId).firstOrNull?['transportId'];
    }

    _target = target(state);
    _target ??=
        target(await _ask(receiver, {'type': 'LAUNCH', 'appId': appId}));
    if (_target == null) throw StateError('电视没有启动媒体接收器');
    _send(connection, {'type': 'CONNECT', 'origin': {}}, _target!);
  }

  @override
  Future<void> load(String url, String mime, String title) async {
    if (_socket == null) await _connect();
    await _ask(
        media,
        {
          'type': 'LOAD',
          'autoplay': true,
          'media': {
            'contentId': url,
            'streamType': 'BUFFERED',
            'contentType': mime,
            'metadata': {'metadataType': 0, 'title': title}
          }
        },
        _target!);
  }

  @override
  Future<void> command(String op, [double? value]) async {
    if (op == 'volume') {
      await _ask(receiver, {
        'type': 'SET_VOLUME',
        'volume': {'level': value!.clamp(0, 1)}
      });
      return;
    }
    if (_media == null) throw StateError('电视尚未返回播放状态');
    await _ask(
        media,
        {
          'type': op.toUpperCase(),
          'mediaSessionId': _media,
          if (op == 'seek') 'currentTime': value
        },
        _target!);
  }

  @override
  Future<void> close() async {
    _heartbeat?.cancel();
    final socket = _socket;
    _socket = null;
    socket?.destroy();
    _media = null;
    _target = null;
    for (final request in _pending.values) {
      if (!request.isCompleted) request.completeError(StateError('投屏连接中断'));
    }
    _pending.clear();
  }
}
