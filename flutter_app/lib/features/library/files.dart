import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:image/image.dart' as img;
import 'package:archive/archive_io.dart';
import 'package:xml/xml.dart';

typedef Json = Map<String, dynamic>;
const pictures = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'avif',
  'heic',
  'tif',
  'tiff',
  'dng',
  'raw',
  'nef',
  'cr2',
  'arw'
};
const videos = {'mp4', 'mkv', 'avi', 'mov', 'webm', 'm4v', 'ts', 'flv'};
const sounds = {'wav', 'mp3', 'aac', 'flac', 'ogg', 'm4a', 'm4b', 'opus'};
const readable = {
  'txt',
  'md',
  'log',
  'csv',
  'json',
  'xml',
  'html',
  'srt',
  'vtt',
  'ass',
  'yaml',
  'py',
  'rs',
  'dart',
  'js',
  'tsv',
  'ini',
  'lrc'
};
const books = {'pdf', 'epub', 'cbz', 'txt', 'md'};
String token([int bytes = 20]) {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(bytes, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

String day(DateTime date) => date.toLocal().toString().substring(0, 10);
String leaf(String name) {
  final v = name.trim();
  if (v.isEmpty ||
      v == '.' ||
      v == '..' ||
      v.endsWith('.') ||
      RegExp(r'[\x00-\x1F<>:"/\\|?*]').hasMatch(v) ||
      RegExp(r'^(con|nul|aux|prn|com[0-9]|lpt[0-9])(\.|$)',
              caseSensitive: false)
          .hasMatch(v)) {
    throw const FormatException('名称含有不可用的字符');
  }
  return v;
}

String safeJoin(String root, String relative) {
  final parts = relative.split(RegExp(r'[\\/]')).map(leaf);
  final out = p.normalize(p.joinAll([root, ...parts]));
  if (!p.isWithin(root, out)) throw const FormatException('文件必须在指定目录内');
  return out;
}

Future<void> guard(String root, String child, {bool missing = false}) async {
  final dir = p.normalize(p.absolute(root)),
      name = p.normalize(p.absolute(child));
  if (!p.isWithin(dir, name)) throw const FileSystemException('超出授权目录');
  if (!p.equals(await Directory(dir).resolveSymbolicLinks(), dir)) {
    throw const FileSystemException('目录已重定向');
  }
  var cursor = dir;
  for (final part in p.split(p.relative(name, from: dir))) {
    cursor = p.join(cursor, part);
    final type = await FileSystemEntity.type(cursor, followLinks: false);
    if (type == FileSystemEntityType.notFound && missing) return;
    if (type == FileSystemEntityType.link ||
        type == FileSystemEntityType.notFound ||
        !p.equals(await File(cursor).resolveSymbolicLinks(), cursor)) {
      throw FileSystemException('目录已变化或包含链接', cursor);
    }
  }
}

Future<String> digest(String file) async =>
    (await sha256.bind(File(file).openRead()).first).toString();

class Entry {
  final String root, name, source, revision, hash;
  final int size, stamp;
  const Entry(this.root, this.name, this.size, this.stamp,
      {this.source = '', this.revision = '', this.hash = ''});
  bool get remote => revision.isNotEmpty;
  String get path => remote ? '$revision/$name' : p.join(root, name);
  String get title => p.basename(name.replaceAll('\\', '/'));
  String get ext => p.extension(title).toLowerCase().replaceFirst('.', '');
  DateTime get date => DateTime.fromMillisecondsSinceEpoch(stamp);
  String get category => pictures.contains(ext)
      ? '图片'
      : videos.contains(ext)
          ? '视频'
          : sounds.contains(ext)
              ? '音乐'
              : books.contains(ext)
                  ? '阅读'
                  : readable.contains(ext) ||
                          {'docx', 'xlsx', 'pptx'}.contains(ext)
                      ? '文档'
                      : '其他';
  String get key => '$path|$stamp|$size';
  String get album =>
      p.basename(p.dirname(name) == '.' ? root : p.dirname(name));
  String get series => p
      .basenameWithoutExtension(title)
      .replaceFirst(
          RegExp(r'[. _-]+(s\d{1,3}e\d+|19\d\d|20\d\d|1080p|2160p|720p).*$',
              caseSensitive: false),
          '')
      .replaceAll(RegExp('[._]+'), ' ');
  Future<File> checked() async {
    if (remote) throw StateError('请先取回文件');
    await guard(root, path);
    final info = await File(path).stat();
    if (info.type != FileSystemEntityType.file ||
        info.size != size ||
        info.modified.millisecondsSinceEpoch != stamp) {
      throw const FileSystemException('文件已经改变，请刷新后重试');
    }
    return File(path);
  }
}

Future<List<Entry>> scan(String root) => scanFiles(root).toList();
Stream<Entry> scanFiles(String root) async* {
  if (!await Directory(root).exists()) {
    throw FileSystemException('目录离线或无法读取', root);
  }
  await for (final f
      in Directory(root).list(recursive: true, followLinks: false)) {
    if (f is! File) continue;
    final name = p.relative(f.path, from: root);
    if (p.split(name).any((s) => s.startsWith('.everyone-')) ||
        name.endsWith('.part')) {
      continue;
    }
    final stat = await f.stat();
    if (stat.type == FileSystemEntityType.file) {
      yield Entry(root, name, stat.size, stat.modified.millisecondsSinceEpoch);
    }
  }
}

Future<File> uniqueFile(String dir, String name) async {
  final normal = leaf(name);
  for (int i = 0; i < 10000; i++) {
    final f = File(p.join(
        dir,
        i == 0
            ? normal
            : '${p.basenameWithoutExtension(normal)} ($i)${p.extension(normal)}'));
    try {
      await f.create(exclusive: true);
      return f;
    } on PathExistsException {
      continue;
    }
  }
  throw const FileSystemException('重名文件太多');
}

Future<void> atomicJson(File target, Object value) async {
  await target.parent.create(recursive: true);
  final temp = File('${target.path}.${token(6)}.part');
  await temp.writeAsString(jsonEncode(value), flush: true);
  await temp.rename(target.path);
}

Future<File> verifiedCopy(Entry e, String dir, {String? name}) async {
  final f = await e.checked();
  await Directory(dir).create(recursive: true);
  final out = await uniqueFile(dir, name ?? e.title);
  try {
    await f.openRead().pipe(out.openWrite());
    await e.checked();
    if (await digest(f.path) != await digest(out.path)) {
      throw const FileSystemException('复制后校验失败');
    }
    return out;
  } catch (_) {
    if (await out.exists()) await out.delete();
    rethrow;
  }
}

Map<String, String> diff(List<Entry> a, List<Entry> b) {
  final left = {for (final f in a) f.name: f};
  final result = <String, String>{};
  for (final f in b) {
    final prev = left.remove(f.name);
    if (prev == null) {
      result[f.name] = '新增';
    } else if (prev.size != f.size || prev.hash != f.hash) {
      result[f.name] = '修改';
    }
  }
  for (final name in left.keys) {
    result[name] = '删除';
  }
  // Never infer identity from a common digest when either side has duplicates.
  Map<String, String?> unique(List<Entry> rows) {
    final keys = <String, String?>{};
    for (final e in rows) {
      if (e.hash.isEmpty || e.size == 0) continue;
      final id = '${e.size}:${e.hash}';
      keys[id] = keys.containsKey(id) ? null : e.name;
    }
    return keys;
  }

  final before = unique(a), after = unique(b);
  for (final pair in before.entries) {
    final old = pair.value, next = after[pair.key];
    if (old != null &&
        next != null &&
        result[old] == '删除' &&
        result[next] == '新增') {
      result.remove(old);
      result[next] = '重命名 · 原为 $old';
    }
  }
  return result;
}

/// Five disjoint slices guarantee a shared bucket for 64-bit hashes at
/// distance <= 4. The full comparison still decides every match.
Set<String> similarKeys(Map<String, String> photos) {
  final buckets = <String, List<String>>{};
  final byHash = <String, List<String>>{};
  final hit = <String>{};
  for (final pair in photos.entries) {
    if (pair.value.length == 16) {
      byHash.putIfAbsent(pair.value, () => []).add(pair.key);
    }
  }
  for (final entry in byHash.entries) {
    final value = entry.key;
    if (entry.value.length > 1) hit.add(value);
    final candidates = <String>{};
    for (int i = 0; i < 5; i++) {
      final key = '$i:${value.substring(3 * i, i == 4 ? 16 : 3 * i + 3)}';
      final bin = buckets.putIfAbsent(key, () => []);
      candidates.addAll(bin);
      bin.add(value);
    }
    for (final prev in candidates) {
      if (hit.contains(value) && hit.contains(prev)) continue;
      if (distance(value, prev) <= 4) hit.addAll([value, prev]);
    }
  }
  return {for (final h in hit) ...byHash[h]!};
}

/// A failed publish leaves the verified part intact. Never remove a non-empty
/// destination, even if another process wrote to our exclusive reservation.
Future<File> publish(File part, String dir, String name) async {
  final reserved = await uniqueFile(dir, name);
  try {
    return await part.rename(reserved.path);
  } catch (_) {
    if (await reserved.exists() && await reserved.length() == 0) {
      await reserved.delete();
    }
    rethrow;
  }
}

String? subtitleLanguage(Entry media, Entry text) {
  if (!{'srt', 'vtt'}.contains(text.ext) ||
      media.root != text.root ||
      p.dirname(media.path) != p.dirname(text.path)) {
    return null;
  }
  final base = p.basenameWithoutExtension(media.title).toLowerCase();
  final stem = p.basenameWithoutExtension(text.title).toLowerCase();
  if (stem == base) return 'und';
  if (!stem.startsWith('$base.')) return null;
  final parts = stem.substring(base.length + 1).split('.');
  final language = parts.first;
  if (!RegExp(r'^[a-z]{2,3}(-[a-z]{2,4})?$').hasMatch(language) ||
      parts
          .skip(1)
          .any((v) => !{'default', 'forced', 'sdh', 'cc'}.contains(v))) {
    return null;
  }
  return const {
        'eng': 'en',
        'chi': 'zh',
        'chs': 'zh-Hans',
        'cht': 'zh-Hant',
        'zho': 'zh',
        'jpn': 'ja'
      }[language] ??
      language;
}

Future<String> readDocument(Entry e) async {
  final file = await e.checked();
  if (readable.contains(e.ext)) {
    final bytes = await file
        .openRead(0, min(e.size, 1024 * 1024))
        .expand((v) => v)
        .toList();
    return utf8.decode(bytes, allowMalformed: true);
  }
  if (e.size > 64 * 1024 * 1024) throw const FormatException('请使用系统阅读器打开大文档');
  if (e.ext == 'pdf') {
    try {
      return await convert(file.path, 'pdftotext',
          ['-l', '60', '-enc', 'UTF-8', file.path, '-']);
    } on ProcessException {
      if (!Platform.isWindows) rethrow;
      return convert(file.path, 'python', [
        '-I',
        '-X',
        'utf8',
        '-c',
        r'''import sys, pymupdf
with pymupdf.open(sys.argv[1]) as doc:
 for i, page in enumerate(doc):
  if i>=60: break
  print('[%d]' % (i+1), page.get_text()[:32000])''',
        file.path
      ]);
    }
  }
  return Isolate.run(() {
    final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
    final out = StringBuffer();
    var total = 0;
    for (final f in archive.files) {
      if (!RegExp(
              r'(\.x?html?$|word/document.xml$|xl/sharedStrings.xml$|ppt/slides/slide\d+.xml$)')
          .hasMatch(f.name)) {
        continue;
      }
      total += f.size;
      if (total > 4 * 1024 * 1024) break;
      final xml =
          XmlDocument.parse(utf8.decode(f.content, allowMalformed: true));
      for (final t in xml.descendants.whereType<XmlText>()) {
        if (t.value.trim().isNotEmpty) out.writeln(t.value);
      }
    }
    return out.toString();
  });
}

Future<String> convert(String input, String program, List<String> args) async {
  if(Platform.isWindows&&program=='ffmpeg'){
    final bundled=File(p.join(p.dirname(Platform.resolvedExecutable),'tools','ffmpeg.exe'));
    if(await bundled.exists())program=bundled.path;
  }
  final process = await Process.start(program, args, runInShell: false);
  final out = process.stdout.transform(utf8.decoder).join();
  final err = process.stderr.drain<void>();
  final result =
      await process.exitCode.timeout(const Duration(minutes: 3), onTimeout: () {
    process.kill();
    return -1;
  });
  await err;
  final text = await out;
  if (result != 0) {
    throw FileSystemException('$program 未能处理文件', p.basename(input));
  }
  return text;
}

Future<Json> photoFacts(Entry e) async {
  final f = await e.checked();
  if (e.size > 48 * 1024 * 1024) throw const FormatException('大图跳过智能分析');
  return Isolate.run(() {
    final bytes = f.readAsBytesSync();
    final decoder = img.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null || info.width * info.height > 50000000) {
      throw const FormatException('无法解析图片或分辨率过高');
    }
    final im = decoder!.decodeFrame(0)!;
    final small = img.copyResize(im,
        width: 9, height: 8, interpolation: img.Interpolation.average);
    var bits = BigInt.zero;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        bits = bits << 1;
        if (small.getPixel(x, y).luminance >
            small.getPixel(x + 1, y).luminance) {
          bits += BigInt.one;
        }
      }
    }
    final result = <String, dynamic>{
      'visual': bits.toRadixString(16).padLeft(16, '0'),
      'resolution': '${im.width} × ${im.height}'
    };
    final exif = im.exif;
    final ts = exif.exifIfd[0x9003]?.toString();
    if (ts != null && ts.length >= 19) {
      final d = DateTime.tryParse(
          '${ts.substring(0, 10).replaceAll(':', '-')}${ts.substring(10, 19)}');
      if (d != null) result['taken'] = d.millisecondsSinceEpoch;
    }
    final gps = exif.gpsIfd;
    double coord(int i) =>
        gps[i]!.toDouble(0) +
        gps[i]!.toDouble(1) / 60 +
        gps[i]!.toDouble(2) / 3600;
    if (gps[2] != null && gps[4] != null) {
      result['lat'] = coord(2) * (gps[1].toString().contains('S') ? -1 : 1);
      result['lon'] = coord(4) * (gps[3].toString().contains('W') ? -1 : 1);
    }
    return result;
  });
}

int distance(String a, String b) {
  var n = BigInt.parse(a, radix: 16) ^ BigInt.parse(b, radix: 16);
  var count = 0;
  while (n > BigInt.zero) {
    n &= n - BigInt.one;
    count++;
  }
  return count;
}
