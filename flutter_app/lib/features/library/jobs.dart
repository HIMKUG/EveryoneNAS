import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import 'files.dart';
import 'volume_identity.dart';

class DownloadFailure implements Exception {
  const DownloadFailure(this.reason, {this.pause = false, this.retryAfter});
  final String reason;
  final bool pause;
  final Duration? retryAfter;
  @override
  String toString() => reason;
  factory DownloadFailure.http(int status, String? hint) {
    Duration? wait;
    if (hint != null) {
      final sec = int.tryParse(hint);
      if (sec != null) {
        wait = Duration(seconds: sec.clamp(0, 604800));
      } else {
        try {
          wait = HttpDate.parse(hint).difference(DateTime.now());
        } on HttpException {
          /* ignore invalid server hints */
        } on FormatException {/* invalid date */}
      }
    }
    final transient = status == 408 ||
        status == 416 ||
        status == 425 ||
        status == 429 ||
        status >= 500;
    return DownloadFailure(
        'HTTP $status · ${transient ? "服务暂时不可用" : "请核对下载地址与访问权限"}',
        pause: !transient,
        retryAfter: wait);
  }
}

bool strongTag(Object? value) =>
    value is String && RegExp(r'^"[^"\r\n]*"$').hasMatch(value);

// A pinned local source also avoids reading a replacement device that was
// assigned the same drive letter during a transfer.
Future<File> _copyForJob(Entry from, String dir, String name, VolumeRef? source,
    String expected) async {
  if (source == null) return verifiedCopy(from, dir, name: name);
  final file = File(source.pinned((await from.checked()).path));
  final out = await uniqueFile(dir, name);
  try {
    await file.openRead().pipe(out.openWrite());
    await from.checked();
    if (await digest(out.path) != expected) {
      throw const FileSystemException('复制期间源文件变化');
    }
    return out;
  } catch (_) {
    if (await out.exists()) await out.delete();
    rethrow;
  }
}

/// Synchronize two authorized folders, including locally mounted SMB/NFS paths.
/// Deletions are never propagated. A simultaneous change creates sibling files.
Future<Json> replicate(String src, String dest, Json previous,
    {bool both = false,
    bool organize = false,
    bool media = false,
    String filter = '',
    Json? cache,
    bool Function()? cancelled,
    bool approveBatch = false,
    JobVolumes volumes = const JobVolumes(),
    Future<void> Function(Json)? checkpoint,
    bool preview = false}) async {
  final a = await Directory(src).resolveSymbolicLinks(),
      b = await Directory(dest).resolveSymbolicLinks();
  if (p.equals(a, b) || p.isWithin(a, b) || p.isWithin(b, a)) {
    throw const FormatException('两个目录不能相同或相互嵌套');
  }
  final extensions = filter
      .toLowerCase()
      .split(RegExp('[ ,，.]+'))
      .where((v) => v.isNotEmpty)
      .toSet();
  final left = <String, Entry>{};
  for (final e in await scan(a)) {
    if (extensions.isNotEmpty && !extensions.contains(e.ext)) continue;
    if (media && !pictures.contains(e.ext) && !videos.contains(e.ext)) continue;
    final name = organize
        ? p.join(e.category, day(e.date).substring(0, 7), e.name)
        : e.name;
    left[name] = e;
  }
  final right = {
    for (final e in await scan(b))
      if (extensions.isEmpty || extensions.contains(e.ext)) e.name: e
  };
  final history = Json.of(previous);
  final nextCache = <String, dynamic>{};
  Future<String?> hash(Entry? entry, VolumeRef? ref) async {
    if (entry == null) return null;
    final file = await entry.checked();
    final key = entry.key;
    final value = cache?[key] as String? ??
        await digest(ref?.pinned(file.path) ?? file.path);
    nextCache[key] = value;
    return value;
  }

  int copied = 0, conflicts = 0;
  final actions = <String>[];
  final pending = <Future<void> Function()>[];
  for (final name in {...left.keys, if (both) ...right.keys}) {
    final source = left[name], target = right[name];
    // A sibling generated for a conflict stays local. A user-created file
    // with a similar name is an ordinary file and is not affected.
    if (previous[name] is Map && previous[name]['conflictCopy'] == true) {
      continue;
    }
    if (cancelled?.call() == true) throw StateError('已暂停');
    final lh = await hash(source, volumes.source);
    final rh = await hash(target, volumes.target);
    if (lh == rh) {
      history[name] = lh;
      continue;
    }
    final known = history[name];
    final useRight = source == null || both && target != null && known == lh;
    final from = (useRight ? target : source)!;
    final existing = useRight ? source : target;
    final root = useRight ? a : b;
    final input = useRight ? volumes.target : volumes.source;
    final output = useRight ? volumes.source : volumes.target;
    final alias = safeJoin(root, name);
    final conflict = existing != null && known != (useRight ? lh : rh);
    final expected = (useRight ? rh : lh)!;
    if (conflict && known == '$lh:$rh') continue;
    if (conflict) conflicts++;
    actions.add('${conflict ? '冲突留副本' : useRight ? '取回' : '复制'} · $name');
    pending.add(() async {
      await guard(root, alias, missing: true);
      final path = output?.pinned(alias) ?? alias;
      final dir = p.dirname(path);
      await Directory(dir).create(recursive: true);
      await guard(root, alias, missing: true);
      output?.pinned(alias);
      final base = p.basename(path);
      if (conflict) {
        final sibling = await _copyForJob(
            from,
            dir,
            '${p.basenameWithoutExtension(base)} (冲突 ${day(DateTime.now())})${p.extension(base)}',
            input,
            expected);
        history[name] = '$lh:$rh';
        history[p.relative(sibling.path, from: output?.pinned(root) ?? root)] =
            {'conflictCopy': true, 'for': name};
      } else {
        final temp = await _copyForJob(
            from, dir, '.everyone-${token()}.part', input, expected);
        if (input == null && await digest(temp.path) != expected) {
          await temp.delete();
          throw const FileSystemException('复制期间源文件变化');
        }
        File? old;
        try {
          output?.pinned(alias);
          if (existing != null) {
            await existing.checked();
            if (await digest(path) != (useRight ? lh : rh)) {
              throw const FileSystemException('目标在同步期间已更改');
            }
            final versions = Directory(p.join(dir, '.everyone-versions'));
            await guard(root, p.join(p.dirname(alias), '.everyone-versions'),
                missing: true);
            await versions.create();
            old = await File(path)
                .rename(p.join(versions.path, '${token(8)}-$base'));
          }
          final out = await File(path).create(exclusive: true);
          try {
            await temp.rename(out.path);
          } catch (_) {
            if (await out.length() == 0) await out.delete();
            rethrow;
          }
          history[name] = expected;
        } catch (_) {
          if (old != null && !await File(path).exists()) await old.rename(path);
          if (await temp.exists()) await temp.delete();
          rethrow;
        }
      }
      copied++;
    });
  }
  if (!preview &&
      !approveBatch &&
      previous.length >= 20 &&
      pending.length >= 20 &&
      pending.length * 2 >= previous.length) {
    return {'hold': true, 'changes': actions};
  }
  if (!preview) {
    for (final run in pending) {
      if (cancelled?.call() == true) throw StateError('已暂停');
      await run();
      if (copied % 32 == 0) await checkpoint?.call(history);
    }
    cache
      ?..clear()
      ..addAll(nextCache);
  }
  return {
    'history': history,
    'changes': actions,
    'copied': copied,
    'conflicts': conflicts
  };
}

Future<File> download(
    Json job, void Function(int, int) progress, bool Function() cancelled,
    {String? auth,
    Future<void> Function()? checkpoint,
    VolumeRef? targetVolume}) async {
  final uri = Uri.parse(job['url']);
  if (!{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('请输入 HTTP 或 HTTPS 地址，不能在地址中保存密码');
  }
  final alias = job['target'] as String;
  final root = targetVolume?.pinned(alias) ?? alias;
  final partName = '.everyone-${job['id']}.part';
  final part = File(safeJoin(root, partName));
  await guard(alias, safeJoin(alias, partName), missing: true);
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await client.getUrl(uri);
    if (auth != null) {
      request.headers.set('Authorization', auth);
      request.followRedirects = false;
    }
    request.headers.set('Accept-Encoding', 'identity');
    var offset = await part.exists() ? await part.length() : 0;
    if (offset > 0 && strongTag(job['etag'])) {
      request.headers.set('Range', 'bytes=$offset-');
      request.headers.set('If-Range', job['etag']);
    } else {
      offset = 0;
    }
    final response = await request.close().timeout(const Duration(seconds: 25));
    int? expectedTotal;
    if (response.statusCode == 200) {
      offset = 0;
    } else if (response.statusCode == 206) {
      final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
          .firstMatch(response.headers.value('content-range') ?? '');
      final start = int.tryParse(range?[1] ?? '');
      final end = int.tryParse(range?[2] ?? '');
      expectedTotal = int.tryParse(range?[3] ?? '');
      final etag = response.headers.value('etag');
      if (offset == 0 ||
          start != offset ||
          end == null ||
          expectedTotal == null ||
          end + 1 != expectedTotal ||
          etag != null && etag != job['etag']) {
        job.remove('etag');
        throw const HttpException('下载源已变化，将从头重新获取');
      }
    } else {
      if (response.statusCode == 416) job.remove('etag');
      throw DownloadFailure.http(
          response.statusCode, response.headers.value('retry-after'));
    }
    // The old bytes must be gone before persisting a new validator.
    targetVolume?.pinned(alias);
    if (offset == 0 && await part.exists()) {
      await part.writeAsBytes([], flush: true);
    }
    job['etag'] =
        response.headers.value('etag') ?? (offset == 0 ? null : job['etag']);
    await checkpoint?.call();
    final total =
        response.contentLength < 0 ? 0 : offset + response.contentLength;
    final sink =
        part.openWrite(mode: offset == 0 ? FileMode.write : FileMode.append);
    int written = 0;
    final watch = Stopwatch()..start();
    try {
      await for (final block in response.timeout(const Duration(seconds: 40))) {
        if (cancelled()) throw const HttpException('已暂停');
        sink.add(block);
        written += block.length;
        if (written % 1048576 < block.length) await sink.flush();
        final rate = job['kb'] as int? ?? 0;
        if (rate > 0) {
          final delay =
              written * 1000 ~/ (rate * 1024) - watch.elapsedMilliseconds;
          if (delay > 0) await Future.delayed(Duration(milliseconds: delay));
        }
        progress(offset + written, total);
      }
    } finally {
      await sink.close();
    }
    if (cancelled()) throw const HttpException('已暂停');
    if (total > 0 && total != offset + written ||
        expectedTotal != null && expectedTotal != offset + written) {
      throw const HttpException('下载不完整');
    }
    final expected = job['sha256'] as String? ?? '';
    if (expected.isNotEmpty &&
        await digest(part.path) != expected.toLowerCase()) {
      job.remove('etag');
      throw const DownloadFailure('SHA-256 校验失败，未发布文件，请核实来源或摘要', pause: true);
    }
    targetVolume?.pinned(alias);
    final out = await publish(part, root, job['name']);
    return File(p.join(alias, p.basename(out.path)));
  } finally {
    client.close(force: true);
  }
}

Future<List<Uri>> davFiles(Uri base, String? auth) async {
  if (base.scheme != 'https' || base.userInfo.isNotEmpty) {
    throw const FormatException('WebDAV 需要 HTTPS 地址');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req = await client.openUrl('PROPFIND', base);
    req.followRedirects = false;
    req.headers.set('Depth', '1');
    if (auth != null) req.headers.set('Authorization', auth);
    req.headers.contentType = ContentType('application', 'xml');
    req.write(
        '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>');
    final response = await req.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 207) {
      throw HttpException('WebDAV 返回 ${response.statusCode}');
    }
    final buf = StringBuffer();
    await for (final block in response
        .transform(utf8.decoder)
        .timeout(const Duration(seconds: 20))) {
      buf.write(block);
      if (buf.length > 4096000) throw const FormatException('目录过大，请选择子目录');
    }
    final data = XmlDocument.parse(buf.toString());
    return data
        .findAllElements('response', namespaceUri: 'DAV:')
        .where((v) =>
            v.findAllElements('collection', namespaceUri: 'DAV:').isEmpty)
        .map((v) => base.resolve(
            v.findAllElements('href', namespaceUri: 'DAV:').first.innerText))
        .where((u) =>
            u.origin == base.origin &&
            u.userInfo.isEmpty &&
            !u.path.endsWith('/') &&
            u.path != base.path)
        .toList();
  } finally {
    client.close(force: true);
  }
}

/// Portable encrypted export for an already mounted cloud folder. Each frame
/// authenticates its position and a final empty frame detects truncation.
Future<File> encryptedCopy(Entry e, String folder, String password,
    {bool restore = false}) async {
  if (password.length < 10) throw const FormatException('密码至少 10 个字符');
  final file = await e.checked();
  final source = await file.open();
  final cipher = AesGcm.with256bits();
  final nonce = cipher.newNonce();
  final staging = await uniqueFile(folder, '.everyone-${token()}.part');
  final output = await staging.open(mode: FileMode.write);
  String name = '${token()}.enas';
  try {
    final salt = restore ? await source.read(16) : utf8.encode(token(12));
    if (salt.length != 16) throw const FormatException('无效的加密文件');
    final key = await Pbkdf2(
            macAlgorithm: Hmac.sha256(), iterations: 210000, bits: 256)
        .deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
    if (!restore) await output.writeFrom(salt);
    int i = 0;
    while (true) {
      final aad = utf8.encode('EveryoneNAS/1/$i');
      if (restore) {
        final count = int.tryParse(ascii.decode(await source.read(8)));
        if (count == null || count < 28 || count > 1048604) {
          throw const FormatException('文件不完整');
        }
        final bytes = await source.read(count);
        if (bytes.length != count) throw const FormatException('文件不完整');
        final plain = await cipher.decrypt(
            SecretBox.fromConcatenation(bytes, nonceLength: 12, macLength: 16),
            secretKey: key,
            aad: aad);
        if (i == 0) {
          name = leaf(utf8.decode(plain));
        } else if (plain.isEmpty) {
          if (await source.position() != await source.length()) {
            throw const FormatException('无效尾部');
          }
          break;
        } else {
          await output.writeFrom(plain);
        }
      } else {
        final plain =
            i == 0 ? utf8.encode(e.title) : await source.read(1048576);
        final box = await cipher.encrypt(plain,
            secretKey: key,
            nonce: i == 0 ? nonce : cipher.newNonce(),
            aad: aad);
        final bytes = box.concatenation();
        await output.writeString(bytes.length.toString().padLeft(8, '0'));
        await output.writeFrom(bytes);
        if (plain.isEmpty) break;
      }
      i++;
    }
    await output.flush();
    await e.checked();
  } catch (_) {
    await output.close();
    await staging.delete();
    rethrow;
  } finally {
    await source.close();
  }
  await output.close();
  return publish(staging, folder, name);
}

Future<Json> localAI(String prompt, {bool vision = false, Entry? image}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..findProxy = (_) => 'DIRECT';
  try {
    var base = Uri.parse('http://127.0.0.1:11434/api/');
    Future<Json> call(String endpoint, [Json? body]) async {
      final request = await client.openUrl(
          body == null ? 'GET' : 'POST', base.resolve(endpoint));
      request.followRedirects = false;
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final r = await request.close().timeout(const Duration(minutes: 3));
      if (r.statusCode != 200) throw HttpException('本地模型返回 ${r.statusCode}');
      return jsonDecode(await utf8.decoder.bind(r).join()) as Json;
    }

    var openAI = false;
    var models = <String>[];
    try {
      models = ((await call('tags'))['models'] as List)
          .map((v) => v['name'] as String)
          .where((v) => !v.toLowerCase().contains('cloud'))
          .toList();
    } on SocketException {
      // Try a locally running LM Studio instance if Ollama is unavailable.
    }
    if (models.isEmpty) {
      base = Uri.parse('http://127.0.0.1:1234/v1/');
      models = ((await call('models'))['data'] as List)
          .map((v) => v['id'] as String)
          .where((v) => !v.toLowerCase().contains('cloud'))
          .toList();
      openAI = true;
    }
    final visual = RegExp(r'vision|llava|moondream|gemma3|vl[:\-]|minicpm-v',
        caseSensitive: false);
    final model = models
        .where((v) => vision ? visual.hasMatch(v) : !v.contains('embed'))
        .firstOrNull;
    if (model == null) {
      throw StateError(vision ? '未检测到本机视觉模型' : '未检测到本机文本模型');
    }
    if (image != null && image.size > 12000000) {
      throw const FormatException('请先缩小图片到 12 MB 以内');
    }
    if (openAI) {
      final content = <Json>[
        {'type': 'text', 'text': prompt}
      ];
      if (image != null) {
        final type = image.ext == 'jpg' ? 'jpeg' : image.ext;
        final data = base64Encode(await (await image.checked()).readAsBytes());
        content.add({
          'type': 'image_url',
          'image_url': {'url': 'data:image/$type;base64,$data'}
        });
      }
      final r = await call('chat/completions', {
        'model': model,
        'max_tokens': 512,
        'messages': [
          {'role': 'user', 'content': content}
        ]
      });
      return {
        'model': model,
        'response': r['choices'][0]['message']['content']
      };
    }
    return await call('generate', {
      'model': model,
      'prompt': prompt,
      'stream': false,
      'options': {'num_predict': 512},
      if (image != null)
        'images': [base64Encode(await (await image.checked()).readAsBytes())]
    });
  } on SocketException {
    throw StateError('请打开本机 Ollama 或 LM Studio 服务，仍可使用全文检索');
  } finally {
    client.close(force: true);
  }
}

Future<String> freeze(List<Entry> entries, String folder) async {
  final files = <Json>[];
  final sources = <String, String>{};
  for (final e in entries) {
    final sha = await digest((await e.checked()).path);
    await e.checked();
    files.add({
      'source_id':
          sources.putIfAbsent(e.root, () => 'source-${sources.length + 1}'),
      'name': p.split(e.name).join('/'),
      'bytes': e.size,
      'sha256': sha,
      'type': e.category
    });
  }
  final file = await uniqueFile(folder, 'dataset-${day(DateTime.now())}.json');
  await atomicJson(file, {
    'schema': 'EveryoneNAS.dataset.v1',
    'createdAt': DateTime.now().toUtc().toIso8601String(),
    'files': files
  });
  return file.path;
}

Future<List<String>> verifyManifest(
    Json manifest, Map<String, String> sources) async {
  if (manifest['schema'] != 'EveryoneNAS.dataset.v1') {
    throw const FormatException('不支持的清单版本');
  }
  final issues = <String>[];
  for (final row in manifest['files'] as List) {
    final root = sources[row['source_id']];
    if (root == null) throw const FormatException('需要选择每个来源的目录');
    final file = safeJoin(root, row['name']);
    final label = '${row["source_id"]}/${row["name"]}';
    try {
      await guard(root, file);
      if (await File(file).length() != row['bytes'] ||
          await digest(file) != row['sha256']) {
        issues.add('内容变化 · $label');
      }
    } on FileSystemException {
      issues.add('缺失或不可读 · $label');
    }
  }
  return issues;
}
