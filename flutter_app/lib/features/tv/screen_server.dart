import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../library/files.dart';
import '../library/portal.dart' show privateV4, positionVersion, setPosition;
import 'transcoding.dart';

typedef WebAsset = Future<Uint8List> Function(String);

class ScreenSession {
  ScreenSession(this.address, this.code, this.name);
  final String address, code, name;
  final id = token(32);
  final created = DateTime.now();
  DateTime last = DateTime.now();
  bool approved = false, revoked = false;
  Json state = {};
  final commands = <Json>[];
  int serial = 0;
  bool get valid =>
      !revoked &&
      DateTime.now().difference(approved ? last : created) <
          (approved ? const Duration(hours: 8) : const Duration(minutes: 3));
  void send(String op, [Object? value]) {
    if (!approved || !valid) return;
    commands.add({'seq': ++serial, 'op': op, 'value': value});
    if (commands.length > 32) commands.removeAt(0);
  }
}

/// A dedicated capability server. No path from HTTP is ever treated as a
/// filesystem path, and a renderer ticket can only read one item.
class ScreenServer {
  ScreenServer(this.assets, {this.changed, this.save, Json? positions})
      : progress = positions ?? {} {
    transcode = Transcoder(onChange: changed);
  }
  final WebAsset assets;
  final Json progress;
  final void Function()? changed;
  final Future<void> Function()? save;
  late final Transcoder transcode;
  final sessions = <String, ScreenSession>{};
  final _tickets = <String, ({String ip, int item, DateTime end})>{};
  List<Entry> _items = [];
  List<Entry> get items => List.unmodifiable(_items);
  HttpServer? _server;
  String? _localTicket;
  String issueLocalLaunch() {
    if (_server?.address.isLoopback != true) throw StateError('只支持本机播放器');
    _localTicket = token(32);
    return '$url#$_localTicket';
  }

  Timer? _reaper;
  String get url => _server == null
      ? ''
      : 'http://${_server!.address.address}:${_server!.port}/';
  String get _cookie => 'enas_tv_${_server!.port}';
  bool get active => _server != null;
  Future<void> start(InternetAddress ip, List<Entry> media,
      {int port = 0}) async {
    if (active) throw StateError('电视服务已在运行');
    if (!privateV4(ip) && !ip.isLoopback) {
      throw const FormatException('仅允许在局域网开启电视端');
    }
    _items = List.unmodifiable(media.where((f) =>
        !f.remote &&
        (videos.contains(f.ext) ||
            sounds.contains(f.ext) ||
            {'vtt', 'srt'}.contains(f.ext))));
    if (!_items.any((e) => videos.contains(e.ext) || sounds.contains(e.ext))) {
      throw const FormatException('请选择本机视频或音频');
    }
    try {
      _server = await HttpServer.bind(ip, port);
    } on SocketException {
      if (port == 0) rethrow;
      _server = await HttpServer.bind(ip, 0);
    }
    _server!.idleTimeout = const Duration(seconds: 45);
    _server!.listen(_serve, onError: (Object _) {});
    _reaper = Timer.periodic(const Duration(seconds: 15), (_) {
      final n = sessions.length;
      sessions.removeWhere((_, s) => !s.valid);
      _tickets.removeWhere((_, t) => t.end.isBefore(DateTime.now()));
      if (sessions.length != n) changed?.call();
    });
    changed?.call();
  }

  void approve(ScreenSession s) {
    if (sessions[s.id] != s || !s.valid) return;
    s.approved = true;
    s.last = DateTime.now();
    changed?.call();
  }

  void revoke(ScreenSession s) {
    s.revoked = true;
    sessions.remove(s.id);
    changed?.call();
  }

  String issue(String ip, int index) {
    if (!active || index < 0 || index >= _items.length) {
      throw StateError('请选择有效的投屏媒体');
    }
    final addr = InternetAddress.tryParse(ip);
    if (addr == null || !privateV4(addr) && !addr.isLoopback) {
      throw StateError('需要局域网播放设备');
    }
    final id = token(24);
    _tickets[id] = (
      ip: ip,
      item: index,
      end: DateTime.now().add(const Duration(hours: 8))
    );
    return '${url}c/$id/media/$index/';
  }

  void withdraw(String prefix) {
    final route = Uri.parse(prefix).pathSegments;
    if (route.length > 1) _tickets.remove(route[1]);
  }

  Future<void> close() async {
    _reaper?.cancel();
    _tickets.clear();
    for (final s in sessions.values) {
      s.revoked = true;
    }
    sessions.clear();
    transcode.close();
    final server = _server;
    _server = null;
    await server?.close(force: true);
    changed?.call();
  }

  Future<void> _serve(HttpRequest r) async {
    final res = r.response;
    void reject(int code) {
      res.statusCode = code;
    }

    void json(Object v) {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(v));
    }

    try {
      final address = r.connectionInfo?.remoteAddress;
      final host = _server?.address.address;
      if (!active ||
          address == null ||
          (!privateV4(address) && !address.isLoopback) ||
          r.headers.host != host) {
        reject(403);
        return;
      }
      final ip = address.address;
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('Referrer-Policy', 'no-referrer');
      res.headers.set('X-Content-Type-Options', 'nosniff');
      res.headers.set('Content-Security-Policy',
          "default-src 'none'; style-src 'self'; script-src 'self'; media-src 'self' blob:; img-src 'self' data:; connect-src 'self'; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'");
      final route = r.uri.pathSegments;
      final cookie =
          r.cookies.where((v) => v.name == _cookie).firstOrNull?.value;
      var session = sessions[cookie];
      if (session != null && (!session.valid || session.address != ip)) {
        session = null;
      }
      final post = r.method == 'POST';
      if (post &&
          (r.headers.value('x-everyonenas') != 'tv' ||
              r.contentLength > 4096 ||
              r.contentLength < 0)) {
        reject(403);
        return;
      }
      final path = r.uri.path;
      if (path == '/' ||
          path == '/tv' ||
          path == '/tv/' ||
          path == '/tv.css' ||
          path == '/tv.js' ||
          path == '/hls.min.js') {
        if (r.method != 'GET') {
          reject(405);
          return;
        }
        final name = path.contains('.') ? path.substring(1) : 'index.html';
        res.headers.contentType = ContentType(
            'text',
            name.endsWith('.css')
                ? 'css'
                : name.endsWith('.js')
                    ? 'javascript'
                    : 'html',
            charset: 'utf-8');
        res.add(await assets(name));
        return;
      }
      if (path == '/pair' && post) {
        if (session == null) {
          if (sessions.length >= 20 ||
              sessions.values
                      .where((s) => s.address == ip && !s.approved)
                      .length >=
                  3) {
            reject(429);
            return;
          }
          final code = (Random.secure().nextInt(900000) + 100000).toString();
          final agent = r.headers.value('user-agent') ?? '';
          final label = RegExp('TV|Tizen|WebOS|HbbTV', caseSensitive: false)
                  .hasMatch(agent)
              ? '电视浏览器'
              : agent.contains('Mobile')
                  ? '移动浏览器'
                  : '浏览器';
          session = ScreenSession(ip, code, label);
          if (address.isLoopback &&
              _server?.address.isLoopback == true &&
              _localTicket != null &&
              r.headers.value('X-Local-Launch') == _localTicket) {
            session.approved = true;
            _localTicket = null;
          }
          sessions[session.id] = session;
          res.cookies.add(Cookie(_cookie, session.id)
            ..path = '/'
            ..httpOnly = true
            ..sameSite = SameSite.strict);
          changed?.call();
        }
        json({'code': session.code, 'ready': session.approved});
        return;
      }
      if (route.length >= 5 && route[0] == 'c') {
        final t = _tickets[route[1]];
        if (t == null ||
            t.ip != ip ||
            t.end.isBefore(DateTime.now()) ||
            route[2] != 'media' ||
            route[3] != '${t.item}') {
          reject(403);
          return;
        }
        res.headers.set('Access-Control-Allow-Origin', '*');
        res.headers.set('Access-Control-Allow-Headers', 'Range,Content-Type');
        res.headers.set('Access-Control-Allow-Methods', 'GET,HEAD,OPTIONS');
        if (r.method == 'OPTIONS') {
          res.statusCode = 204;
          return;
        }
        if (!{'GET', 'HEAD'}.contains(r.method) || route.length != 5) {
          reject(405);
          return;
        }
        await _serveMedia(r, t.item, route.last,
            () => active && _tickets.containsKey(route[1]));
        return;
      }
      if (session == null || !session.approved) {
        reject(401);
        return;
      }
      final s = session;
      s.last = DateTime.now();
      if (path == '/catalog') {
        json({
          'items': [
            for (final (i, e) in _items.indexed)
              if (videos.contains(e.ext) || sounds.contains(e.ext))
                {
                  'id': i,
                  'title': e.title,
                  'group': e.album,
                  'series': e.series,
                  'size': e.size,
                  'audio': sounds.contains(e.ext),
                  'pos': progress[e.key] ?? 0,
                  'version': positionVersion(progress, e),
                  'tracks': [
                    for (final (j, sub) in _items.indexed)
                      if (subtitleLanguage(e, sub) != null)
                        {
                          'name': sub.title,
                          'src': '/media/$j/file',
                          'lang': subtitleLanguage(e, sub)
                        }
                  ]
                }
          ]
        });
        return;
      }
      if (path == '/status' && post) {
        final q = r.uri.queryParameters;
        final ack = int.tryParse(q['ack'] ?? '') ?? 0;
        s.commands.removeWhere((v) => v['seq'] <= ack);
        final i = int.tryParse(q['id'] ?? '') ?? -1;
        final pos = double.tryParse(q['pos'] ?? '') ?? 0;
        if (i >= 0 && i < _items.length && pos.isFinite && pos >= 0) {
          final duration = double.tryParse(q['duration'] ?? '') ?? 0;
          s.state = {
            'index': i,
            'position': pos,
            'duration': duration.isFinite ? duration : 0.0,
            'playing': q['playing'] == '1',
            'quality': (q['quality'] ?? '')
                .substring(0, min(32, (q['quality'] ?? '').length))
          };
          changed?.call();
        }
        json({'commands': s.commands});
        return;
      }
      if (path == '/resume' && post) {
        final q = r.uri.queryParameters;
        final i = int.tryParse(q['id'] ?? '') ?? -1;
        final pos = double.tryParse(q['pos'] ?? '');
        if (i < 0 ||
            i >= _items.length ||
            pos == null ||
            !pos.isFinite ||
            pos < 0 ||
            pos > 604800) {
          reject(400);
          return;
        }
        final e = _items[i];
        if (int.tryParse(q['v'] ?? '') != positionVersion(progress, e)) {
          reject(409);
          json({
            'version': positionVersion(progress, e),
            'pos': progress[e.key] ?? 0
          });
          return;
        }
        setPosition(progress, e, pos);
        await save?.call();
        json({'version': positionVersion(progress, e)});
        return;
      }
      if (path == '/logout' && post) {
        revoke(s);
        res.statusCode = 204;
        return;
      }
      if (route.length == 3 &&
          route.first == 'media' &&
          {'GET', 'HEAD'}.contains(r.method)) {
        final i = int.tryParse(route[1]) ?? -1;
        if (i < 0 || i >= _items.length) {
          reject(404);
          return;
        }
        await _serveMedia(r, i, route.last, () => s.valid && active);
        return;
      }
      reject(404);
    } catch (e) {
      try {
        res.statusCode = e is FormatException
            ? 400
            : e is FileSystemException
                ? 404
                : 503;
      } catch (_) {/* response already started */}
    } finally {
      try {
        await res.close();
      } catch (_) {/* TV changed sources */}
    }
  }

  Future<void> _serveMedia(
      HttpRequest req, int index, String leaf, bool Function() valid) async {
    final res = req.response, e = _items[index];
    final file = await e.checked();
    void bytes(List<int> data, String mime) {
      if (!valid()) {
        res.statusCode = 403;
        return;
      }
      res.headers.contentType = ContentType.parse(mime);
      res.contentLength = data.length;
      if (req.method != 'HEAD') res.add(data);
    }

    if (leaf == 'file') {
      if (e.ext == 'srt' || e.ext == 'vtt') {
        if (e.size > 4 * 1024 * 1024) {
          res.statusCode = 413;
          return;
        }
        var text = await file.readAsString();
        if (e.ext == 'srt') {
          text =
              'WEBVTT\n\n${text.replaceAllMapped(RegExp(r"(\d\d:\d\d:\d\d),(\d{3})"), (m) => "${m[1]}.${m[2]}")}';
        }
        bytes(utf8.encode(text), 'text/vtt; charset=utf-8');
        return;
      }
      final mime = mediaMime(e);
      res.headers.set('transferMode.dlna.org', 'Streaming');
      res.headers.set('contentFeatures.dlna.org',
          'DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000');
      res.headers.contentType = ContentType.parse(mime);
      res.headers.set('Accept-Ranges', 'bytes');
      int start = 0, end = e.size;
      final range = req.headers.value('range');
      if (range != null) {
        final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        final first = int.tryParse(match?[1] ?? ''),
            last = int.tryParse(match?[2] ?? '');
        if (first == null) {
          start = last == null ? end : max(0, end - last);
        } else {
          start = first;
          if (last != null) end = min(end, last + 1);
        }
        if (start >= end) {
          res.statusCode = 416;
          res.headers.set('Content-Range', 'bytes */${e.size}');
          return;
        }
        res.statusCode = 206;
        res.headers.set('Content-Range', 'bytes $start-${end - 1}/${e.size}');
      }
      res.contentLength = end - start;
      if (req.method != 'HEAD') {
        await res
            .addStream(file.openRead(start, end).takeWhile((_) => valid()));
      }
      return;
    }
    if (leaf == 'poster.jpg') {
      bytes(await transcode.poster(e), 'image/jpeg');
      return;
    }
    if (leaf == 'info') {
      final info = await transcode.info(e);
      bytes(
          utf8.encode(jsonEncode({...info.json, 'encoder': transcode.encoder})),
          'application/json');
      return;
    }
    final sub = RegExp(r'^sub-(\d+)\.vtt$').firstMatch(leaf);
    if (sub != null) {
      bytes(await transcode.subtitle(e, int.parse(sub[1]!)),
          'text/vtt; charset=utf-8');
      return;
    }
    final manifest =
        RegExp(r'^(auto|480|720|1080|2160)-(\d+)\.m3u8$').firstMatch(leaf);
    if (manifest != null) {
      final info = await transcode.info(e);
      final audio = int.parse(manifest[2]!);
      final playlist = manifest[1] == 'auto'
          ? info.master(audio)
          : info.playlist(int.parse(manifest[1]!), audio);
      bytes(utf8.encode(playlist), 'application/vnd.apple.mpegurl');
      return;
    }
    final part =
        RegExp(r'^(480|720|1080|2160)-(\d+)-(\d+)\.ts$').firstMatch(leaf);
    if (part != null) {
      bytes(
          await transcode.segment(
              e, int.parse(part[1]!), int.parse(part[2]!), int.parse(part[3]!)),
          'video/mp2t');
      return;
    }
    res.statusCode = 404;
  }
}

String mediaMime(Entry e) =>
    const {
      'mp4': 'video/mp4',
      'm4v': 'video/mp4',
      'webm': 'video/webm',
      'mov': 'video/quicktime',
      'mkv': 'video/x-matroska',
      'avi': 'video/x-msvideo',
      'ts': 'video/mp2t',
      'mp3': 'audio/mpeg',
      'm4b': 'audio/mp4',
      'm4a': 'audio/mp4',
      'flac': 'audio/flac',
      'wav': 'audio/wav',
      'aac': 'audio/aac',
      'ogg': 'audio/ogg',
      'opus': 'audio/ogg'
    }[e.ext] ??
    'application/octet-stream';
