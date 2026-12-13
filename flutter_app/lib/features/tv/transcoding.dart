import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../library/files.dart';

const profiles = <int, int>{480: 1150, 720: 2850, 1080: 5600, 2160: 14500};
const seconds = 4;
String toolPath(String program) {
  final exe = Platform.isWindows ? '$program.exe' : program;
  final local =
      File(p.join(p.dirname(Platform.resolvedExecutable), 'tools', exe));
  return local.existsSync() ? local.path : exe;
}

class PlaybackInfo {
  final double duration;
  final int width, height;
  final String codec;
  final List<String> audio;
  final List<(int, String)> subtitles;
  const PlaybackInfo(this.duration, this.width, this.height, this.codec,
      this.audio, this.subtitles);
  factory PlaybackInfo.parse(Json data) {
    final streams = (data['streams'] as List).cast<Json>();
    final video = streams
        .where((s) =>
            s['codec_type'] == 'video' &&
            s['disposition']?['attached_pic'] != 1)
        .firstOrNull;
    String title(Json s) => [
          s['tags']?['language'],
          s['tags']?['title'],
          s['codec_name']
        ].whereType<String>().join(' · ');
    final duration = double.tryParse(
            '${data['format']?['duration'] ?? video?['duration']}') ??
        0;
    return PlaybackInfo(
        duration.isFinite && duration > 0 && duration < 604800 ? duration : 0,
        video?['width'] ?? 0,
        video?['height'] ?? 0,
        video?['codec_name'] ?? '', [
      for (final s in streams)
        if (s['codec_type'] == 'audio') title(s)
    ], [
      for (final s in streams)
        if (s['codec_type'] == 'subtitle' &&
            {'subrip', 'ass', 'ssa', 'mov_text', 'webvtt'}
                .contains(s['codec_name']))
          (s['index'] as int, title(s))
    ]);
  }
  int get count => (duration / seconds).ceil();
  List<int> get sizes => profiles.keys
      .where((h) => width > 0 && duration > 0 && (h <= height || h == 480))
      .toList();
  Json get json => {
        'duration': duration,
        'codec': codec,
        'height': height,
        'width': width,
        'audio': audio,
        'subtitles': [
          for (final s in subtitles) {'index': s.$1, 'name': s.$2}
        ],
        'sizes': sizes
      };
  String master(int track) {
    if (sizes.isEmpty) throw StateError('没有可供转码的视频');
    final text = StringBuffer(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-INDEPENDENT-SEGMENTS\n');
    for (final h in sizes) {
      text.writeln(
          '#EXT-X-STREAM-INF:BANDWIDTH=${(profiles[h]! + 256) * 1200}');
      text.writeln('$h-$track.m3u8');
    }
    return text.toString();
  }

  String playlist(int h, int track) {
    if (!sizes.contains(h) || track < 0 || track >= max(1, audio.length)) {
      throw const FormatException('媒体规格不可用');
    }
    final text = StringBuffer(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:$seconds\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-INDEPENDENT-SEGMENTS\n');
    for (int i = 0; i < count; i++) {
      text.writeln(
          '#EXTINF:${min(seconds.toDouble(), duration - i * seconds).toStringAsFixed(4)},');
      text.writeln('$h-$track-$i.ts');
    }
    text.writeln('#EXT-X-ENDLIST');
    return text.toString();
  }
}

class Transcoder {
  Transcoder({this.onChange});
  final void Function()? onChange;
  final _processes = <Process>{};
  final _cache = <String, Uint8List>{};
  final _requests = <String, Future<Uint8List>>{};
  final _info = <String, Future<PlaybackInfo>>{};
  final _slots = Queue<Completer<void>>();
  int _size = 0, _workers = 0, segments = 0;
  bool _closed = false;
  String? encoder, diagnostic;
  Future<String>? _probe;
  final _failed = <String>{};
  Future<T> _slot<T>(Future<T> Function() work) async {
    if (_closed || _slots.length >= 10) throw StateError('转码繁忙或已停止');
    if (_workers >= 2) {
      final ticket = Completer<void>();
      _slots.add(ticket);
      await ticket.future;
    } else {
      _workers++;
    }
    try {
      if (_closed) throw StateError('服务已停止');
      return await work();
    } finally {
      if (_slots.isNotEmpty) {
        _slots.removeFirst().complete();
      } else {
        _workers--;
      }
    }
  }

  Future<Uint8List> _run(String tool, List<String> args,
      {int timeout = 30, int limit = 32 * 1024 * 1024}) async {
    if (_closed) throw StateError('服务已停止');
    final process =
        await Process.start(toolPath(tool), args, runInShell: false);
    if (_closed) {
      process.kill();
      throw StateError('已取消');
    }
    _processes.add(process);
    final buffer = BytesBuilder(copy: false);
    final error = StringBuffer();
    bool timedOut = false, tooBig = false;
    final timer = Timer(Duration(seconds: timeout), () {
      timedOut = true;
      process.kill();
    });
    try {
      final out = process.stdout.forEach((bytes) {
        if (buffer.length + bytes.length > limit) {
          tooBig = true;
          process.kill();
        } else {
          buffer.add(bytes);
        }
      });
      final err = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .forEach((line) {
        if (error.length < 1024) error.write(line);
      });
      final code = await process.exitCode;
      await Future.wait([out, err]);
      if (timedOut || tooBig || code != 0) {
        throw StateError(timedOut
            ? '处理超时'
            : tooBig
                ? '分段过大'
                : '$tool · ${error.toString().trim()}');
      }
      return buffer.takeBytes();
    } finally {
      timer.cancel();
      _processes.remove(process);
    }
  }

  Future<PlaybackInfo> info(Entry e) async {
    await e.checked();
    final future = _info.putIfAbsent(
        e.key,
        () => _slot(() async {
              final data = await _run(
                  'ffprobe',
                  [
                    '-v',
                    'error',
                    '-protocol_whitelist',
                    'file,pipe',
                    '-show_entries',
                    'format=duration:stream=index,codec_type,codec_name,width,height,duration:stream_tags=title,language:stream_disposition=attached_pic',
                    '-of',
                    'json',
                    e.path
                  ],
                  limit: 2 * 1024 * 1024,
                  timeout: 12);
              return PlaybackInfo.parse(jsonDecode(utf8.decode(data)));
            }));
    try {
      return await future;
    } catch (_) {
      _info.remove(e.key);
      rethrow;
    }
  }

  static List<String> tuning(String codec) => switch (codec) {
        'h264_nvenc' => ['-preset', 'p3', '-tune', 'll'],
        'h264_qsv' => ['-preset', 'veryfast'],
        'h264_amf' => ['-quality', 'speed'],
        'libx264' => [
            '-preset',
            'veryfast',
            '-tune',
            'zerolatency',
            '-threads',
            '4'
          ],
        _ => []
      };
  Future<String> probe() async {
    if (encoder != null) return encoder!;
    try {
      return await (_probe ??= _detect());
    } finally {
      _probe = null;
    }
  }

  Future<String> _detect() async {
    for (final candidate in [
      'h264_nvenc',
      if (Platform.isWindows) ...['h264_qsv', 'h264_amf'],
      if (Platform.isMacOS) 'h264_videotoolbox',
      'libx264'
    ]) {
      if (_closed || _failed.contains(candidate)) continue;
      try {
        await _run(
            'ffmpeg',
            [
              '-v',
              'error',
              '-nostdin',
              '-f',
              'lavfi',
              '-i',
              'color=size=640x360:rate=24',
              '-frames:v',
              '6',
              '-c:v',
              candidate,
              ...tuning(candidate),
              '-f',
              'null',
              '-'
            ],
            timeout: 10);
        encoder = candidate;
        onChange?.call();
        return candidate;
      } on ProcessException {
        throw StateError('未找到 FFmpeg，请检查 tools 目录');
      } catch (_) {
        _failed.add(candidate);
      }
    }
    throw StateError('未找到能实际工作的 H.264 编码器');
  }

  final _posters = <String, Uint8List>{};
  Future<Uint8List> poster(Entry e) async {
    final known = _posters[e.key];
    if (known != null) return known;
    if (_slots.length >= 3) throw StateError('正在转码');
    await e.checked();
    final data = await _slot(() => _run(
        'ffmpeg',
        [
          '-v',
          'error',
          '-nostdin',
          '-protocol_whitelist',
          'file,pipe',
          '-i',
          e.path,
          '-map',
          '0:v:0',
          '-frames:v',
          '1',
          '-vf',
          'scale=768:-2',
          '-q:v',
          '5',
          '-c:v',
          'mjpeg',
          '-f',
          'image2pipe',
          'pipe:1'
        ],
        limit: 2 * 1024 * 1024,
        timeout: 10));
    if (data.isEmpty) throw StateError('无封面');
    if (_posters.length >= 64) _posters.remove(_posters.keys.first);
    return _posters[e.key] = data;
  }

  Future<Uint8List> subtitle(Entry e, int index) async {
    final data = await info(e);
    if (!data.subtitles.any((s) => s.$1 == index)) {
      throw const FormatException('字幕编号不可用');
    }
    return _slot(() => _run(
        'ffmpeg',
        [
          '-v',
          'error',
          '-nostdin',
          '-protocol_whitelist',
          'file,pipe',
          '-i',
          e.path,
          '-map',
          '0:$index',
          '-c:s',
          'webvtt',
          '-f',
          'webvtt',
          'pipe:1'
        ],
        limit: 4 * 1024 * 1024));
  }

  Future<Uint8List> segment(Entry e, int h, int track, int i) async {
    final meta = await info(e);
    if (i < 0 ||
        i >= meta.count ||
        !meta.sizes.contains(h) ||
        track < 0 ||
        track >= max(1, meta.audio.length)) {
      throw const FormatException('无效分段');
    }
    final key = '${e.key}/$h/$track/$i';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
      return hit;
    }
    final existing = _requests[key];
    if (existing != null) return existing;
    final work = _slot(() async {
      final start = i * seconds, rate = profiles[h]!;
      while (!_closed) {
        final codec = await probe();
        try {
          await e.checked();
          final data = await _run(
              'ffmpeg',
              [
                '-hide_banner',
                '-nostdin',
                '-v',
                'error',
                '-protocol_whitelist',
                'file,pipe',
                '-ss',
                '$start',
                '-i',
                e.path,
                '-t',
                '$seconds',
                '-map',
                '0:V:0',
                '-map',
                '0:a:$track?',
                '-sn',
                '-dn',
                '-vf',
                "scale=w='min(iw,${(h * 16 / 9).round()})':h='min(ih,$h)':force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1,format=yuv420p",
                '-c:v',
                codec,
                ...tuning(codec),
                '-b:v',
                '${rate}k',
                '-maxrate',
                '${rate}k',
                '-bufsize',
                '${rate * 2}k',
                '-bf',
                '0',
                '-c:a',
                'aac',
                '-ac',
                '2',
                '-ar',
                '48000',
                '-b:a',
                '160k',
                '-output_ts_offset',
                '$start',
                '-muxdelay',
                '0',
                '-muxpreload',
                '0',
                '-f',
                'mpegts',
                'pipe:1'
              ],
              timeout: 40);
          if (data.length < 188 || data.first != 0x47) {
            throw StateError('视频流无数据');
          }
          if (_closed) throw StateError('已停止');
          while (_size + data.length > 96 * 1024 * 1024 && _cache.isNotEmpty) {
            _size -= _cache.remove(_cache.keys.first)!.length;
          }
          _cache[key] = data;
          _size += data.length;
          segments++;
          onChange?.call();
          return data;
        } on StateError {
          if (_closed || codec == 'libx264') rethrow;
          diagnostic = '$codec 未能处理当前片源，已尝试备用编码器';
          _failed.add(codec);
          if (encoder == codec) encoder = null;
        }
      }
      throw StateError('转码已结束');
    });
    _requests[key] = work;
    try {
      return await work;
    } finally {
      _requests.remove(key);
    }
  }

  void close() {
    _closed = true;
    for (final task in _processes.toList()) {
      task.kill();
    }
    _cache.clear();
    _size = 0;
    _info.clear();
  }
}
