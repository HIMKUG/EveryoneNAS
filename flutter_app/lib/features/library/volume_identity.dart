import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'files.dart';

/// Bind once to the chosen volume. Do not use a moved drive letter to guess a
/// replacement volume. Only the original volume can resume a scheduled task.
class VolumeUnavailable implements Exception {
  const VolumeUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef _PathNative = Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32);
typedef _PathDart = int Function(Pointer<Utf16>, Pointer<Utf16>, int);
final _kernel = DynamicLibrary.open('kernel32.dll');
final _volumeRoot =
    _kernel.lookupFunction<_PathNative, _PathDart>('GetVolumePathNameW');
final _nameOfVolume = _kernel.lookupFunction<_PathNative, _PathDart>(
    'GetVolumeNameForVolumeMountPointW');
final _volumeInfo = _kernel.lookupFunction<
    Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>,
        Pointer<Uint32>, Pointer<Uint32>, Pointer<Utf16>, Uint32),
    int Function(
        Pointer<Utf16>,
        Pointer<Utf16>,
        int,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Utf16>,
        int)>('GetVolumeInformationW');
final _driveKind = _kernel.lookupFunction<Uint32 Function(Pointer<Utf16>),
    int Function(Pointer<Utf16>)>('GetDriveTypeW');
final _listMounts = _kernel.lookupFunction<
    Int32 Function(Pointer<Utf16>, Pointer<Uint16>, Uint32, Pointer<Uint32>),
    int Function(Pointer<Utf16>, Pointer<Uint16>, int,
        Pointer<Uint32>)>('GetVolumePathNamesForVolumeNameW');
final _driveMask = _kernel
    .lookupFunction<Uint32 Function(), int Function()>('GetLogicalDrives');

class VolumeRef {
  const VolumeRef(this.guid, this.serial, this.mount, this.relative);
  final String guid, serial, mount, relative;
  String get path => relative.isEmpty ? mount : p.windows.join(mount, relative);
  String get summary => '$mount · 卷序列号 $serial';
  Json json() =>
      {'guid': guid, 'serial': serial, 'mount': mount, 'relative': relative};
  factory VolumeRef.fromJson(Json v) {
    if (v['guid'] is! String ||
        v['serial'] is! String ||
        v['mount'] is! String ||
        v['relative'] is! String) {
      throw const FormatException('原磁盘记录缺失，请核对任务');
    }
    final ref = VolumeRef(v['guid'], v['serial'], v['mount'], v['relative']);
    if (!RegExp(r'^\\\\\?\\Volume\{[A-Fa-f0-9-]{36}\}\\$').hasMatch(ref.guid) ||
        !RegExp(r'^[A-F0-9]{8}$').hasMatch(ref.serial) ||
        !RegExp(r'^[a-zA-Z]:\\').hasMatch(ref.mount) ||
        p.windows.isAbsolute(ref.relative) ||
        p.windows.split(ref.relative).contains('..')) {
      throw const FormatException('卷记录无效，请重新选择目录');
    }
    return ref;
  }

  /// Resolve the filesystem at the actual directory, including mount points.
  /// Network shares have no local volume GUID and keep the existing UNC flow.
  static VolumeRef? capture(String folder) {
    if (!Platform.isWindows) return null;
    final canonical = Directory(folder).resolveSymbolicLinksSync();
    if (canonical.startsWith(r'\\') && !canonical.startsWith(r'\\?\')) {
      return null;
    }
    final dir =
        canonical.startsWith(r'\\?\') ? canonical.substring(4) : canonical;
    if (dir.startsWith(r'UNC\')) return null;
    return using((arena) {
      final input = dir.toNativeUtf16(allocator: arena);
      final root = arena<Uint16>(32768).cast<Utf16>();
      final name = arena<Uint16>(64).cast<Utf16>();
      final serial = arena<Uint32>();
      if (_volumeRoot(input, root, 32768) == 0) {
        throw VolumeUnavailable('目录离线，无法识别卷 · $folder');
      }
      if (_driveKind(root) == 4) return null;
      if (_nameOfVolume(root, name, 64) == 0 ||
          _volumeInfo(root, nullptr, 0, serial, nullptr, nullptr, nullptr, 0) ==
              0) {
        throw VolumeUnavailable('无法核验 ${root.toDartString()} 的卷标识，已停止写入');
      }
      final mount = root.toDartString();
      if (!p.windows.equals(mount, dir) && !p.windows.isWithin(mount, dir)) {
        throw const VolumeUnavailable('目录不在选定的卷上');
      }
      final relative = p.windows.equals(mount, dir)
          ? ''
          : p.windows.relative(dir, from: mount);
      return VolumeRef(
          name.toDartString(),
          serial.value.toRadixString(16).padLeft(8, '0').toUpperCase(),
          mount,
          relative);
    });
  }

  static List<String> mounts(String volume) => using((arena) {
        final roots = arena<Uint16>(32768);
        final count = arena<Uint32>();
        if (_listMounts(
                volume.toNativeUtf16(allocator: arena), roots, 32768, count) ==
            0) {
          return [];
        }
        final result = <String>[];
        for (int start = 0; start < count.value && roots[start] != 0;) {
          var end = start;
          while (end < count.value && roots[end] != 0) {
            end++;
          }
          result.add(
              String.fromCharCodes(roots.asTypedList(count.value), start, end));
          start = end + 1;
        }
        return result;
      });

  VolumeRef resolve(
      {VolumeRef? Function(String) inspect = capture,
      List<String> Function(String) locate = mounts}) {
    bool changed = false;
    for (final candidate in {mount, ...locate(guid)}) {
      final directory =
          relative.isEmpty ? candidate : p.windows.join(candidate, relative);
      try {
        final found = inspect(directory);
        if (found != null &&
            guid.toLowerCase() == found.guid.toLowerCase() &&
            serial == found.serial &&
            p.windows.equals(relative, found.relative)) {
          return found;
        }
        changed = true;
      } on FileSystemException {
        continue;
      } on VolumeUnavailable {
        continue;
      }
    }
    throw VolumeUnavailable(changed
        ? '$mount 介质已更换，未读写新盘。正在等待原卷 $serial'
        : '原卷 $serial 或目录 $path 不可用，重新连接后自动继续');
  }

  /// Use the GUID itself for writes, avoiding a letter switch between checking
  /// and publishing a file. Check the serial again before each write phase.
  String pinned(String destination) {
    if (!p.windows.equals(destination, path) &&
        !p.windows.isWithin(path, destination)) {
      throw const VolumeUnavailable('写入位置超出绑定目录');
    }
    return using((arena) {
      final current = arena<Uint32>();
      if (_volumeInfo(guid.toNativeUtf16(allocator: arena), nullptr, 0, current,
                  nullptr, nullptr, nullptr, 0) ==
              0 ||
          current.value != int.parse(serial, radix: 16)) {
        throw VolumeUnavailable('原卷 $serial 未连接或已重新格式化');
      }
      return p.windows.equals(destination, mount)
          ? guid
          : p.windows.join(guid, p.windows.relative(destination, from: mount));
    });
  }
}

Future<Json> bindVolumes(String? src, String dest) async {
  if (!Platform.isWindows) return {};
  return Isolate.run(() {
    final source = src == null ? null : VolumeRef.capture(src);
    final target = VolumeRef.capture(dest);
    return <String, dynamic>{
      'bound': true,
      if (source != null) 'sourceVolume': source.json(),
      if (target != null) 'targetVolume': target.json(),
      if (src != null)
        'source': source?.path ?? Directory(src).resolveSymbolicLinksSync(),
      'target': target?.path ?? Directory(dest).resolveSymbolicLinksSync()
    };
  });
}

class JobVolumes {
  const JobVolumes({this.source, this.target});
  final VolumeRef? source, target;
  static Future<JobVolumes> check(Json job) async {
    if (!Platform.isWindows) return const JobVolumes();
    final a = job['sourceVolume'] as Json?, b = job['targetVolume'] as Json?;
    final src = job['source'] as String?, dest = job['target'] as String;
    final refs = await Isolate.run(() {
      VolumeRef? resolve(Json? stored, String? alias) {
        if (stored != null) return VolumeRef.fromJson(stored).resolve();
        if (alias != null && VolumeRef.capture(alias) != null) {
          throw const VolumeUnavailable('共享路径已变为本机磁盘，已停止读写');
        }
        return null;
      }

      return JobVolumes(source: resolve(a, src), target: resolve(b, dest));
    });
    if (refs.source != null) {
      job['source'] = refs.source!.path;
      job['sourceVolume'] = refs.source!.json();
    }
    if (refs.target != null) {
      job['target'] = refs.target!.path;
      job['targetVolume'] = refs.target!.json();
    }
    return refs;
  }
}

// Win32 JOBOBJECT_EXTENDED_LIMIT_INFORMATION. Keep the two inner structs
// distinct so the ABI also includes padding after SchedulingClass.
final class _JobLimits extends Struct {
  @Int64()
  external int perProcess;
  @Int64()
  external int perJob;
  @Uint32()
  external int flags;
  @UintPtr()
  external int minSet;
  @UintPtr()
  external int maxSet;
  @Uint32()
  external int active;
  @UintPtr()
  external int affinity;
  @Uint32()
  external int priority;
  @Uint32()
  external int scheduling;
}

final class _ExtendedJobLimits extends Struct {
  external _JobLimits limits;
  @Array(6)
  external Array<Uint64> counters;
  @Array(4)
  external Array<UintPtr> memory;
}

/// The application can exit without Flutter calling dispose (e.g. closing a
/// desktop window). The kernel then closes this private job's only handle.
class MountLifetime {
  static final _create = _kernel.lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>),
      Pointer<Void> Function(
          Pointer<Void>, Pointer<Utf16>)>('CreateJobObjectW');
  static final _set = _kernel.lookupFunction<
      Int32 Function(Pointer<Void>, Int32, Pointer<_ExtendedJobLimits>, Uint32),
      int Function(Pointer<Void>, int, Pointer<_ExtendedJobLimits>,
          int)>('SetInformationJobObject');
  static final _open = _kernel.lookupFunction<
      Pointer<Void> Function(Uint32, Int32, Uint32),
      Pointer<Void> Function(int, int, int)>('OpenProcess');
  static final _assign = _kernel.lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Void>),
      int Function(Pointer<Void>, Pointer<Void>)>('AssignProcessToJobObject');
  static final _close = _kernel.lookupFunction<Int32 Function(Pointer<Void>),
      int Function(Pointer<Void>)>('CloseHandle');
  Pointer<Void> _job = nullptr;

  MountLifetime(Process child) {
    final handle = _open(0x0101, 0, child.pid); // SET_QUOTA | TERMINATE
    if (handle == nullptr) throw StateError('只读盘进程不可用，请检查 WinFsp 和工具版本');
    try {
      _job = _create(nullptr, nullptr);
      final ready = using((arena) {
        final info = arena<_ExtendedJobLimits>();
        info.ref.limits.flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        return _job != nullptr &&
            _set(_job, 9, info, sizeOf<_ExtendedJobLimits>()) != 0 &&
            _assign(_job, handle) != 0;
      });
      if (!ready) {
        close();
        throw StateError('无法为按需盘启用退出清理，本次挂载已中止');
      }
    } finally {
      _close(handle);
    }
  }
  void close() {
    if (_job != nullptr) {
      _close(_job);
      _job = nullptr;
    }
  }
}

/// A loopback-only, immutable view of a single chosen snapshot. Listing,
/// GetFileAttributes/HEAD and capacity queries must not restore any plaintext.
class SnapshotDisk {
  SnapshotDisk(this._fetch, {this.changed});
  final Future<Entry> Function(Entry) _fetch;
  final void Function()? changed;
  HttpServer? _server;
  Process? _process;
  MountLifetime? _lifetime;
  String _token = '';
  final Map<String, Map<String, Entry?>> _tree = {};
  final Map<String, Entry> _files = {};
  final Map<String, Future<Entry>> _pending = {};
  final Queue<Completer<void>> _waiters = Queue();
  int _busy = 0;
  final Map<String, Entry> _ready = {};
  String label = '', letter = '', problem = '';
  bool starting = false;
  int get cached => _ready.length;
  bool get active => _server != null;
  Uri get address => Uri.parse('http://127.0.0.1:${_server!.port}/$_token/');
  String get unc => '\\\\127.0.0.1@${_server!.port}\\DavWWWRoot\\$_token';
  static String? freeLetter() {
    if (!Platform.isWindows) return null;
    final mask = _driveMask();
    if (mask == 0) return null;
    for (int i = 25; i >= 3; i--) {
      if (mask & (1 << i) == 0) return '${String.fromCharCode(65 + i)}:';
    }
    return null;
  }

  static Future<String?> rclone() async {
    final file = File(
        p.join(p.dirname(Platform.resolvedExecutable), 'tools', 'rclone.exe'));
    if (!await file.exists()) return null;
    return file.path;
  }

  /// File names never escape this in-memory directory. The resolver only sees
  /// previously indexed objects, never a path submitted by a DAV client.
  Future<void> serve(String description, List<Entry> entries) async {
    if (_server != null) throw StateError('已有按需盘');
    if (entries.isEmpty ||
        entries.any((e) => !e.remote || e.revision != entries.first.revision)) {
      throw const FormatException('需要同一份非空快照');
    }
    final nodes = <String, Map<String, Entry?>>{'': {}};
    final items = <String, Entry>{};
    final caseMap = <String, String>{};
    for (final e in entries) {
      final names = e.name.split(RegExp(r'[/\\]'));
      var folder = '';
      for (final (i, name) in names.indexed) {
        if (name != leaf(name)) {
          throw const FormatException('快照包含 Windows 不支持的文件名');
        }
        final path = folder.isEmpty ? name : '$folder/$name';
        final existing = caseMap.putIfAbsent(path.toLowerCase(), () => path);
        if (existing != path ||
            items.containsKey(path) ||
            i == names.length - 1 && nodes.containsKey(path)) {
          throw FormatException('此快照存在 Windows 名称冲突 · $path');
        }
        if (i == names.length - 1) {
          items[path] = e;
          nodes[folder]![name] = e;
        } else {
          nodes[folder]![name] = null;
          nodes.putIfAbsent(path, () => {});
        }
        folder = path;
      }
    }
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _token = token(32);
    _tree.addAll(nodes);
    _files.addAll(items);
    label = description;
    problem = '';
    _server!.listen(_handle, onError: (Object error) {
      problem = '本机按需服务已中断';
      changed?.call();
    });
    changed?.call();
  }

  Future<Entry> _open(Entry e) async {
    final id = _token;
    final path = e.key;
    final ready = _ready[path];
    if (ready != null) {
      try {
        await ready.checked();
        return ready;
      } on FileSystemException {
        _ready.remove(path);
      }
    }
    if (id.isEmpty || id != _token) throw const FileSystemException('按需盘已关闭');
    return _pending.putIfAbsent(path, () async {
      // Explorer may probe many media files at once. Keep at most two
      // full-file restores in flight and coalesce ranges for the same file.
      if (_busy >= 2) {
        final waiter = Completer<void>();
        _waiters.add(waiter);
        await waiter.future;
        if (id != _token) throw const FileSystemException('按需盘已关闭');
      } else {
        _busy++;
      }
      try {
        final item = await _fetch(e);
        if (id != _token || item.size != e.size) {
          throw const FileSystemException('快照文件已不可用');
        }
        _ready[path] = item;
        return item;
      } finally {
        if (id == _token) {
          _pending.remove(path);
          if (_waiters.isNotEmpty) {
            _waiters.removeFirst().complete();
          } else {
            _busy--;
          }
          changed?.call();
        }
      }
    });
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final id = _token;
    try {
      final parts = req.uri.pathSegments.toList();
      if (req.connectionInfo?.remoteAddress.isLoopback != true ||
          req.headers.host != '127.0.0.1' ||
          id.isEmpty) {
        res.statusCode = 404;
        return;
      }
      // Windows WebClient probes the origin before accessing a subdirectory.
      // No authority to list snapshots is granted at the origin itself.
      res.headers.set('MS-Author-Via', 'DAV');
      res.headers.set('DAV', '1');
      res.headers.set('Allow', 'GET, HEAD, OPTIONS, PROPFIND');
      if (req.method == 'OPTIONS') {
        res.statusCode = 204;
        return;
      }
      if (req.uri.path == '/' && req.method == 'PROPFIND') {
        await req.drain<void>().timeout(const Duration(seconds: 8));
        res.statusCode = 207;
        res.headers.contentType =
            ContentType('application', 'xml', charset: 'utf-8');
        res.write(
            '<?xml version="1.0" encoding="UTF-8"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>');
        return;
      }
      if (parts.isEmpty || parts.removeAt(0) != id) {
        res.statusCode = 404;
        return;
      }
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      if (parts.any((s) =>
          s.isEmpty ||
          s.contains('/') ||
          s.contains('\\') ||
          s == '..' ||
          s == '.')) {
        res.statusCode = 404;
        return;
      }
      final key = parts.join('/');
      final entries = _tree[key];
      final file = _files[key];
      res.headers.set('Cache-Control', 'no-store');
      if (!{'PROPFIND', 'GET', 'HEAD'}.contains(req.method)) {
        res.statusCode = 405;
        return;
      }
      if (file == null && entries == null) {
        res.statusCode = 404;
        return;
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
        await req.drain<void>().timeout(const Duration(seconds: 8));
        const xml = HtmlEscape(HtmlEscapeMode.element);
        res.statusCode = 207;
        res.headers.contentType =
            ContentType('application', 'xml', charset: 'utf-8');
        res.write(
            '<?xml version="1.0" encoding="UTF-8"?><D:multistatus xmlns:D="DAV:">');
        void prop(List<String> names, Entry? item) {
          final href = Uri(pathSegments: [id, ...names, if (item == null) ''])
              .toString();
          final attrs = item == null
              ? '<D:resourcetype><D:collection/></D:resourcetype>'
              : '<D:resourcetype/><D:getcontentlength>${item.size}</D:getcontentlength><D:getlastmodified>${HttpDate.format(item.date.toUtc())}</D:getlastmodified><D:getetag>"${item.size}-${item.stamp}"</D:getetag>';
          res.write(
              '<D:response><D:href>/${xml.convert(href)}</D:href><D:propstat><D:prop><D:displayname>${xml.convert(names.lastOrNull ?? 'EveryoneNAS')}</D:displayname>$attrs</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>');
        }

        prop(parts, file);
        if (entries != null && depth == '1') {
          int i = 0;
          for (final pair in entries.entries) {
            if (++i % 256 == 0) {
              await res.flush();
              if (id != _token) return;
            }
            prop([...parts, pair.key], pair.value);
          }
        }
        res.write('</D:multistatus>');
        return;
      }
      if (file == null) {
        res.statusCode = req.method == 'HEAD' ? 200 : 405;
        return;
      }
      var start = 0, end = file.size;
      final range = req.headers.value('Range');
      res.headers.set('Accept-Ranges', 'bytes');
      res.headers.set('Last-Modified', HttpDate.format(file.date.toUtc()));
      res.headers.contentType = ContentType.binary;
      if (range != null) {
        final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        final first = int.tryParse(m?[1] ?? '');
        final last = int.tryParse(m?[2] ?? '');
        if (first == null) {
          start = math.max(0, file.size - (last ?? 0));
        } else {
          start = first;
          if (last != null && last < file.size) end = last + 1;
        }
        if (m == null || start >= end) {
          res.statusCode = 416;
          res.headers.set('Content-Range', 'bytes */${file.size}');
          return;
        }
        res.statusCode = 206;
        res.headers
            .set('Content-Range', 'bytes $start-${end - 1}/${file.size}');
      }
      if (req.method == 'HEAD' || file.size == 0) {
        res.contentLength = end - start;
        return;
      }
      final cached = await _open(file);
      final content = await cached.checked();
      if (_token != id) {
        res.statusCode = 410;
        return;
      }
      res.contentLength = end - start;
      await res.addStream(
          content.openRead(start, end).takeWhile((_) => id == _token));
    } catch (_) {
      try {
        res.statusCode = 503;
      } catch (_) {/* Response was already streaming. */}
      if (_token == id) {
        problem = '读取失败，请确认快照仍可用、存储节点在线、本机空间充足。重试时会重新取回文件。';
        changed?.call();
      }
    } finally {
      try {
        await res.close();
      } catch (_) {/* The user closed the file. */}
    }
  }

  /// rclone reads only our ephemeral endpoint and ignores inherited remote
  /// profiles. The secret is kept out of the command line and process logs.
  Map<String, String> get environment => {
        for (final pair in Platform.environment.entries)
          if (!pair.key.toUpperCase().startsWith('RCLONE_') &&
              !{'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY'}
                  .contains(pair.key.toUpperCase()))
            pair.key: pair.value,
        'NO_PROXY': '127.0.0.1',
        'RCLONE_WEBDAV_URL': address.toString(),
        'RCLONE_WEBDAV_VENDOR': 'other',
      };
  static const commonArgs = [
    '--config',
    'NUL',
    '--ask-password=false',
    '--retries',
    '2',
    '--low-level-retries',
    '2'
  ];
  static List<String> mountArgs(String drive) => [
        'mount',
        ':webdav:',
        drive,
        ...commonArgs,
        '--read-only',
        '--network-mode',
        '--vfs-cache-mode',
        'off',
        '--volname',
        'EveryoneNAS',
        '--dir-cache-time',
        '1h',
        '--poll-interval',
        '0',
        '--timeout',
        '10m'
      ];
  Future<void> mount(
      String description, List<Entry> files, String drive) async {
    if (starting || active) throw StateError('已有按需盘');
    if (!Platform.isWindows || !RegExp('^[D-Z]:\$').hasMatch(drive)) {
      throw const FormatException('请选择可用盘符 D: 到 Z:');
    }
    final mask = _driveMask();
    if (mask == 0 || mask & (1 << (drive.codeUnitAt(0) - 65)) != 0) {
      throw StateError('所选盘符已占用');
    }
    starting = true;
    changed?.call();
    try {
      final exe = await rclone();
      if (exe == null) throw StateError('未找到随包的 tools/rclone.exe，仍可使用文件中心按需取回');
      await serve(description, files);
      final process = await Process.start(exe, mountArgs(drive),
          environment: environment,
          includeParentEnvironment: false,
          runInShell: false);
      _process = process;
      _lifetime = MountLifetime(process);
      var winfsp = false;
      final errors = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach((line) {
        if (line.toLowerCase().contains('winfsp')) winfsp = true;
      });
      unawaited(process.stdout.drain<void>());
      final exited = process.exitCode.then((code) async {
        if (_process != process) return;
        await errors;
        if (_process != process) return;
        problem = winfsp
            ? '该电脑未安装或未启动 WinFsp，请安装后重新启用，或使用本机 WebDAV 地址。'
            : '按需盘已停止（rclone $code），请核对 WinFsp 和盘符。';
        await close();
      });
      for (int i = 0; i < 100; i++) {
        if (_process != process) throw StateError(problem);
        if (await Directory('$drive\\').exists()) {
          letter = drive;
          return;
        }
        await Future.any(
            [exited, Future<void>.delayed(const Duration(milliseconds: 150))]);
      }
      throw StateError('盘符未就绪，请核对 WinFsp 是否可用');
    } catch (_) {
      await close();
      rethrow;
    } finally {
      starting = false;
      changed?.call();
    }
  }

  Future<void> close() async {
    final server = _server, process = _process;
    _server = null;
    _token = '';
    _process = null;
    letter = '';
    label = '';
    _files.clear();
    _tree.clear();
    _pending.clear();
    _ready.clear();
    while (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    }
    _busy = 0;
    if (_lifetime != null) {
      _lifetime!.close();
      _lifetime = null;
    } else {
      process?.kill();
    }
    if (server != null) await server.close(force: true);
    if (process != null) {
      await process.exitCode
          .timeout(const Duration(seconds: 5), onTimeout: () => -1);
    }
    changed?.call();
  }
}
