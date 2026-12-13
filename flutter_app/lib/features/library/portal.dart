import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as auth;
import 'package:path/path.dart' as p;
import 'files.dart';

String escape(String value) => const HtmlEscape().convert(value);
bool privateV4(InternetAddress ip) {
  if (ip.type != InternetAddressType.IPv4) return false;
  final v = ip.rawAddress;
  return v[0] == 10 ||
      v[0] == 192 && v[1] == 168 ||
      v[0] == 172 && v[1] >= 16 && v[1] <= 31;
}

Future<List<InternetAddress>> lanAddresses() async =>
    (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((v) => v.addresses)
        .where(privateV4)
        .toList();

Future<String> memberHash(String pin, String salt) async {
  final k = await auth.Pbkdf2(
          macAlgorithm: auth.Hmac.sha256(), iterations: 210000, bits: 256)
      .deriveKey(
          secretKey: auth.SecretKey(utf8.encode(pin)),
          nonce: utf8.encode(salt));
  return base64Encode(await k.extractBytes());
}

int positionVersion(Json? state, Entry e) =>
    state?['revision:${e.key}'] as int? ?? 0;
void setPosition(Json state, Entry e, double time) {
  state[e.key] = time;
  state['revision:${e.key}'] = positionVersion(state, e) + 1;
}

class Grant {
  Grant(
    this.name,
    this.items,
    this.expires,
    this.limit, {
    this.inbox,
    this.password = '',
    this.local = false,
    this.profile = '',
    this.canRequest = false,
    this.api = false,
    this.progress,
    this.account = '',
    this.salt = '',
  });
  final String profile, account, salt;
  final bool canRequest, api;
  final Json? progress;
  final requests = <String>[];
  final String name, password;
  final bool local;
  final List<Entry> items;
  final DateTime expires;
  final int limit;
  final Directory? inbox;
  final id = token(24);
  final sessions = <String>{};
  final _completed = <String>{}, _uploading = <String>{};
  final log = <String>[];
  int visits = 0, bytes = 0, tries = 0, uploads = 0;
  int pendingFiles = 0, pendingBytes = 0;
  bool active = true;
  bool get valid => active && DateTime.now().isBefore(expires);
  String url = '';
}

(String, String, String) _tls() {
  final keys = CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final key = keys.privateKey as RSAPrivateKey;
  final request = X509Utils.generateRsaCsrPem(
      {'CN': 'EveryoneNAS'}, key, keys.publicKey as RSAPublicKey);
  final cert = X509Utils.generateSelfSignedCertificate(key, request, 31);
  final der = base64Decode(const LineSplitter()
      .convert(cert)
      .where((v) => !v.startsWith('-'))
      .join()
      .trim());
  return (
    cert,
    CryptoUtils.encodeRSAPrivateKeyToPem(key),
    sha256.convert(der).toString()
  );
}

class Portal {
  HttpServer? _local, _lan;
  String fingerprint = '';
  final grants = <String, Grant>{};
  Future<void> Function()? persist;
  void Function()? changed;
  Timer? _timer;
  Future<String> open(Grant g, {InternetAddress? bind}) async {
    if (g.local) {
      _local ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen(_serve);
    } else if (_lan == null) {
      final address = bind ?? (await lanAddresses()).firstOrNull;
      if (address == null || !(privateV4(address) || address.isLoopback)) {
        throw StateError('请先连接家庭局域网');
      }
      final (cert, key, fp) = await Isolate.run(_tls);
      fingerprint = fp;
      final ctx = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(cert))
        ..usePrivateKeyBytes(utf8.encode(key));
      _lan = await HttpServer.bindSecure(address, 0, ctx)
        ..listen(_serve, onError: (Object _) {});
    }
    final server = (g.local ? _local : _lan)!;
    final scheme = g.local ? 'http' : 'https';
    g.url = '$scheme://${server.address.address}:${server.port}/${g.id}/';
    grants[g.id] = g;
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => expire());
    return g.url;
  }

  void expire() {
    for (final g in grants.values.where((g) => !g.valid).toList()) {
      revoke(g);
    }
  }

  void revoke(Grant g) {
    g.active = false;
    grants.remove(g.id);
    if (!grants.values.any((v) => v.local == g.local)) {
      if (g.local) {
        _local?.close(force: true);
        _local = null;
      } else {
        _lan?.close(force: true);
        _lan = null;
      }
    }
    if (grants.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
    changed?.call();
  }

  void close() {
    for (final g in grants.values.toList()) {
      revoke(g);
    }
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    try {
      final parts = req.uri.pathSegments;
      final g = grants[parts.firstOrNull];
      final addr = req.connectionInfo?.remoteAddress;
      if (g == null ||
          addr == null ||
          !g.valid ||
          parts.length < 2 ||
          (g.local
              ? !addr.isLoopback ||
                  req.certificate != null ||
                  req.connectionInfo!.localPort != _local?.port
              : !(privateV4(addr) || addr.isLoopback) ||
                  req.connectionInfo!.localPort != _lan?.port)) {
        res.statusCode = 404;
        return;
      }
      if (req.headers.host != Uri.parse(g.url).host) {
        res.statusCode = 403;
        return;
      }
      res.headers.set('Cache-Control', 'private, no-store');
      res.headers.set('Referrer-Policy', 'no-referrer');
      res.headers.set('X-Content-Type-Options', 'nosniff');
      final nonce = token();
      res.headers.set('Content-Security-Policy',
          "default-src 'none'; style-src 'unsafe-inline'; media-src 'self'; img-src 'self'; connect-src 'self'; script-src 'nonce-$nonce'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'");
      void page(String body) {
        res.headers.contentType = ContentType.html;
        res.write(
            '''<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>EveryoneNAS</title><style>body{margin:auto;padding:4vw;max-width:1080px;background:#171716;color:#f5f4f1;font:16px/1.6 system-ui;overflow-wrap:anywhere}h1{font-size:24px}small{color:#c5c2ba;letter-spacing:2px}a,button,input,select{display:inline-block;border:0;border-radius:9px;background:#31312f;color:#f5f4f1;padding:12px;margin:4px;text-decoration:none;font-size:16px}button{background:#f5f4f1;color:#171716}img{max-width:100%;max-height:65vh}video,audio{display:block;width:100%;max-height:75vh;margin:16px 0}pre{white-space:pre-wrap;font:18px/1.9 system-ui}</style><small>EVERYONENAS</small><h1>${escape(g.name)}</h1>$body</html>''');
      }

      final key = 'en_${g.id}';
      final dav = g.api && parts[1] == 'dav';
      if (dav && req.method == 'OPTIONS') {
        res.headers.set('DAV', '1');
        res.headers.set('Allow', 'OPTIONS, PROPFIND, GET, HEAD');
        res.statusCode = 204;
        return;
      }
      final signed = g.local ||
          (dav &&
              req.headers.value('Authorization') ==
                  'Basic ${base64Encode(utf8.encode("reader:${g.id}"))}') ||
          (g.api && req.headers.value('Authorization') == 'Bearer ${g.id}') ||
          req.cookies.any((c) => c.name == key && g.sessions.contains(c.value));
      if (!signed) {
        if (dav) {
          res.headers.set('WWW-Authenticate', 'Basic realm="EveryoneNAS"');
          res.statusCode = 401;
          return;
        }
        if (parts[1].isNotEmpty || g.visits >= g.limit || g.tries >= 12) {
          res.statusCode = 403;
          return;
        }
        if (req.method != 'POST') {
          page(
              '<form method="post">${g.account.isEmpty ? "" : '<input required name="name" placeholder="家庭账号" autocomplete="username">'}${g.password.isEmpty ? "" : '<input required type="password" name="pin" placeholder="访问密码">'}<button>打开分享</button></form>');
          return;
        }
        if (req.contentLength < 0 || req.contentLength > 1024) {
          res.statusCode = 400;
          return;
        }
        final body = await utf8.decoder
            .bind(req)
            .join()
            .timeout(const Duration(seconds: 8));
        final form = Uri.splitQueryString(body);
        g.tries++;
        final supplied = form['pin'] ?? '';
        if ((form['name'] ?? '') != g.account ||
            (g.salt.isEmpty ? supplied : await memberHash(supplied, g.salt)) !=
                g.password) {
          res.statusCode = 403;
          page('密码不正确，请返回重试。');
          return;
        }
        if (!g.valid || g.visits >= g.limit) {
          res.statusCode = 403;
          return;
        }
        final session = token();
        g.tries = 0;
        g.sessions.add(session);
        res.cookies.add(Cookie(key, session)
          ..secure = true
          ..httpOnly = true
          ..sameSite = SameSite.strict
          ..path = '/${g.id}/');
        g.visits++;
        g.log.add(
            '${DateTime.now().toString().substring(0, 16)} · ${addr.address}');
        changed?.call();
        res.statusCode = 303;
        res.headers.set('Location', g.url);
        return;
      }
      if (g.canRequest && parts[1] == 'request' && req.method == 'POST') {
        if (req.contentLength < 1 ||
            req.contentLength > 4096 ||
            g.requests.length >= 20) {
          res.statusCode = 400;
          return;
        }
        final value = Uri.splitQueryString(await utf8.decoder
            .bind(req)
            .join()
            .timeout(const Duration(seconds: 6)))['url'];
        final uri = Uri.tryParse(value ?? '');
        if (uri == null ||
            uri.host.isEmpty ||
            uri.scheme != 'https' ||
            uri.userInfo.isNotEmpty) {
          res.statusCode = 400;
          return;
        }
        g.requests.add(uri.toString());
        changed?.call();
        page('已提交，等待设备所有者确认。');
        return;
      }
      if (g.api && parts[1] == 'index' && req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode([
          for (final (i, f) in g.items.indexed)
            {'id': i, 'name': f.title, 'bytes': f.size, 'modified': f.stamp}
        ]));
        return;
      }
      if (g.progress != null &&
          parts[1] == 'position' &&
          req.method == 'POST') {
        final index = int.tryParse(req.uri.queryParameters['i'] ?? '') ?? -1;
        final pos = double.tryParse(req.uri.queryParameters['s'] ?? '');
        if (pos == null ||
            !pos.isFinite ||
            pos < 0 ||
            index < 0 ||
            index >= g.items.length) {
          res.statusCode = 400;
          return;
        }
        final item = g.items[index];
        final version = int.tryParse(req.uri.queryParameters['v'] ?? '');
        if (version != positionVersion(g.progress, item)) {
          res.statusCode = 409;
          return;
        }
        setPosition(g.progress!, item, pos);
        await persist?.call();
        res.statusCode = 204;
        return;
      }
      int? davIndex;
      if (dav) {
        String davName(int i) => '${i + 1} - ${g.items[i].title}';
        if (parts.length > 3) {
          res.statusCode = 404;
          return;
        }
        if (parts.length == 3 && parts[2].isNotEmpty) {
          final i = (int.tryParse(parts[2].split(' ').first) ?? 0) - 1;
          if (i < 0 || i >= g.items.length || parts[2] != davName(i)) {
            res.statusCode = 404;
            return;
          }
          davIndex = i;
        }
        if (req.method == 'PROPFIND') {
          final depth = req.headers.value('depth') ?? '1';
          if (depth != '0' && depth != '1') {
            res.statusCode = 403;
            return;
          }
          if (req.contentLength > 65536) {
            res.statusCode = 413;
            return;
          }
          await req.drain<void>().timeout(const Duration(seconds: 10));
          res.statusCode = 207;
          res.headers.contentType =
              ContentType('application', 'xml', charset: 'utf-8');
          res.write(
              '<?xml version="1.0" encoding="UTF-8"?><D:multistatus xmlns:D="DAV:">');
          void property(int? i) {
            final file = i == null ? null : g.items[i];
            final path =
                '/${g.id}/dav/${i == null ? "" : Uri.encodeComponent(davName(i))}';
            final detail = file == null
                ? '<D:resourcetype><D:collection/></D:resourcetype>'
                : '<D:resourcetype/><D:getcontentlength>${file.size}</D:getcontentlength><D:getlastmodified>${HttpDate.format(file.date.toUtc())}</D:getlastmodified><D:getetag>"${file.stamp}-${file.size}"</D:getetag>';
            res.write(
                '<D:response><D:href>$path</D:href><D:propstat><D:prop><D:displayname>${escape(file?.title ?? g.name)}</D:displayname>$detail</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>');
          }

          property(davIndex);
          if (depth == '1' && davIndex == null) {
            for (int i = 0; i < g.items.length; i++) {
              property(i);
            }
          }
          res.write('</D:multistatus>');
          return;
        }
      }
      if (g.inbox != null) {
        if (req.method == 'PUT' && parts[1] == 'inbox') {
          final length = req.contentLength;
          final ticket = req.headers.value('X-Upload-Id');
          if (ticket != null && !RegExp(r'^[0-9a-f-]{36}$').hasMatch(ticket)) {
            res.statusCode = 400;
            return;
          }
          final session = req.cookies
              .where((c) => c.name == key && g.sessions.contains(c.value))
              .firstOrNull
              ?.value;
          final ref = ticket == null ? null : '$session/$ticket';
          if (g._completed.contains(ref)) {
            res.statusCode = 200;
            return;
          }
          if (g._uploading.contains(ref)) {
            res.statusCode = 409;
            return;
          }
          if (g.uploads + g.pendingFiles >= 200 ||
              length < 1 ||
              length + g.bytes + g.pendingBytes > 1073741824) {
            res.statusCode = 413;
            return;
          }
          final name = leaf(req.uri.queryParameters['name'] ?? '');
          if (name.length > 160) {
            res.statusCode = 400;
            return;
          }
          g.pendingBytes += length;
          g.pendingFiles++;
          if (ref != null) g._uploading.add(ref);
          File? temp;
          try {
            final folder = g.inbox!;
            await guard(folder.path, p.join(folder.path, name), missing: true);
            temp = await uniqueFile(folder.path, '.everyone-${token()}.part');
            await req
                .timeout(const Duration(seconds: 45))
                .map<List<int>>((chunk) {
              if (!g.valid) throw const HttpException('已过期');
              return chunk;
            }).pipe(temp.openWrite());
            if (!g.valid || await temp.length() != length) {
              throw const HttpException('上传中止');
            }
            await publish(temp, folder.path, name);
            g.bytes += length;
            g.uploads++;
            if (ref != null) g._completed.add(ref);
            g.log.add('收到 $name');
            changed?.call();
            res.statusCode = 201;
          } finally {
            g.pendingBytes -= length;
            g.pendingFiles--;
            if (ref != null) g._uploading.remove(ref);
            if (temp != null && await temp.exists()) await temp.delete();
          }
          return;
        }
        if (req.method != 'GET') {
          res.statusCode = 405;
          return;
        }
        page('''<p>仅上传 · 每个链接合计 1 GB，最多 200 个文件</p>
            <input id="files" type="file" multiple><button id="send" disabled>上传</button>
            <div id="result" aria-live="polite"></div>
            <script nonce="$nonce">
            const pick=document.getElementById('files'),submit=document.getElementById('send'),log=document.getElementById('result');
            const list=[];
            pick.onchange=()=>{for(const file of pick.files){
              const line=document.createElement('p');log.append(line);
              line.textContent=file.name+' · 等待上传';
              const ticket=Array.from(crypto.getRandomValues(new Uint8Array(18)),b=>b.toString(16).padStart(2,'0')).join('');
              list.push({file,line,ticket,done:false});
            }pick.value='';submit.disabled=false;submit.textContent='上传待处理文件'};
            function upload(item){return new Promise(resolve=>{
              const xhr=new XMLHttpRequest(), f=item.file;
              const show=msg=>item.line.textContent=f.name+' · '+msg;
              xhr.open('PUT','inbox?name='+encodeURIComponent(f.name));
              xhr.setRequestHeader('X-Upload-Id',item.ticket);
              xhr.upload.onprogress=e=>show((f.size===0?100:Math.min(100,Math.floor(100*e.loaded/f.size)))+'%');
              xhr.onloadend=()=>{item.done=xhr.status===200||xhr.status===201;
                show(item.done?'已收到':xhr.status===413?'超过限额或文件为空':xhr.status===409?'服务器仍在处理':xhr.status===403||xhr.status===404?'链接或会话已失效':'传输中断，可重试');resolve()};
              xhr.send(f);
            })}
            submit.onclick=async()=>{submit.disabled=true;pick.disabled=true;
              try{for(const item of list){if(!item.done)await upload(item)}}
              finally{pick.disabled=false;submit.disabled=list.every(v=>v.done);submit.textContent=submit.disabled?'已全部上传':'重试未完成项'}};
            </script>''');
        return;
      }
      if (!{'HEAD', 'GET'}.contains(req.method)) {
        res.statusCode = 405;
        return;
      }
      if (parts[1].isEmpty) {
        final sb = StringBuffer();
        if (g.profile == '长辈') {
          sb.write(
              '<style>body,a,button{font-size:24px}video{max-height:65vh}</style>');
        }
        if (g.canRequest) {
          sb.write(
              '<form method="post" action="request"><input type="url" name="url" required placeholder="https://"><button>请求下载到 NAS</button></form>');
        }
        if (g.api) sb.write('<a href="index">只读 JSON 目录</a>');
        for (final (i, e) in g.items.indexed) {
          final title = escape(e.title);
          if (videos.contains(e.ext) || sounds.contains(e.ext)) {
            final tag = videos.contains(e.ext) ? 'video' : 'audio';
            sb.write(
                '<$tag id="m$i" controls playsinline preload="metadata" src="$i">');
            bool first = true;
            for (final (j, track) in g.items.indexed) {
              final lang = subtitleLanguage(e, track);
              if (lang == null) continue;
              sb.write(
                  '<track kind="subtitles" label="${escape(track.title)}" srclang="$lang" src="$j" ${first ? "default" : ""}>');
              first = false;
            }
            sb.write('</$tag>');
            sb.write(
                '''<select aria-label="播放速度"><option>1</option><option>0.75</option><option>1.25</option><option>1.5</option><option>2</option></select> 倍速<script nonce="$nonce">{
                  const m=document.getElementById("m$i");
                  m.nextElementSibling.onchange=e=>m.playbackRate=+e.target.value;
                  const key=location.pathname+"$i";
                  let last=0,version=${positionVersion(g.progress, e)},pending=false,dirty=false,stale=false;
                  const resume=()=>{m.currentTime=${jsonEncode(g.progress?[e.key])}??(+localStorage.getItem(key)||0)};
                  if(m.readyState)resume();else m.onloadedmetadata=resume;
                  async function remember(){
                    if(pending){dirty=true;return}
                    const time=m.ended?0:m.currentTime;
                    if(!${g.progress != null}){localStorage.setItem(key,time);return}
                    if(stale)return;
                    pending=true;
                    try{
                      const r=await fetch('position?i=$i&s='+time+'&v='+version,{method:'POST',keepalive:true});
                      if(r.ok)version++;
                      else if(r.status===409){stale=true;const note=document.createElement('p');note.textContent='另一设备已更新进度，本页停止写入。刷新后可继续。';m.after(note)}
                    }catch{}finally{pending=false;if(dirty){dirty=false;remember()}}
                  }
                  m.ontimeupdate=()=>{if(Math.abs(m.currentTime-last)>10){last=m.currentTime;remember()}};
                  m.onpause=remember;
                  m.onended=()=>{remember();const queue=[...document.querySelectorAll('audio,video')];queue[queue.indexOf(m)+1]?.play()};
                }</script>''');
          } else if (pictures.contains(e.ext)) {
            sb.write('<p><img loading="lazy" src="$i" alt="$title"></p>');
          }
          if (g.profile == '儿童') {
            sb.write('<p>$title</p>');
          } else {
            sb.write('<a href="$i" download="$title">$title ↓</a>');
          }
          if (e.ext == 'pdf') sb.write('<a href="$i">预览 PDF</a>');
        }
        page(sb.toString());
        return;
      }
      final i = davIndex ?? int.tryParse(parts[1]);
      if (i == null || i < 0 || i >= g.items.length) {
        res.statusCode = 404;
        return;
      }
      final e = g.items[i];
      final file = await e.checked();
      if (!g.api && e.ext == 'srt' && e.size < 4 * 1024 * 1024) {
        final input = await file.readAsString();
        final vtt = input.replaceAllMapped(
            RegExp(r'(\d{2}:\d{2}:\d{2}),(\d{3})'), (m) => '${m[1]}.${m[2]}');
        res.headers.contentType = ContentType('text', 'vtt', charset: 'utf-8');
        res.write('WEBVTT\n\n$vtt');
        return;
      }
      final type = const {
        'mp4': 'video/mp4',
        'webm': 'video/webm',
        'mov': 'video/quicktime',
        'mp3': 'audio/mpeg',
        'm4a': 'audio/mp4',
        'ogg': 'audio/ogg',
        'wav': 'audio/wav',
        'flac': 'audio/flac',
        'png': 'image/png',
        'gif': 'image/gif',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'webp': 'image/webp',
        'pdf': 'application/pdf',
        'vtt': 'text/vtt'
      }[e.ext];
      res.headers.contentType =
          ContentType.parse(type ?? 'application/octet-stream');
      if (type == null) res.headers.set('Content-Disposition', 'attachment');
      res.headers.set('Accept-Ranges', 'bytes');
      int start = 0, end = e.size;
      final range = req.headers.value('Range');
      if (range != null) {
        final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
        start = int.tryParse(m?[1] ?? '') ?? -1;
        end =
            ((int.tryParse(m?[2] ?? '') ?? (e.size - 1)) + 1).clamp(0, e.size);
        if (start < 0 || start >= end) {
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
            .addStream(file.openRead(start, end).takeWhile((_) => g.valid));
      }
    } catch (_) {
      try {
        res.statusCode = 400;
      } catch (_) {/* already streaming */}
    } finally {
      try {
        await res.close();
      } catch (_) {/* client cancelled playback */}
    }
  }
}
