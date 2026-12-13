import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class CloudException implements Exception {
  const CloudException(this.message, {this.transient = false});
  final String message;
  final bool transient;
  @override
  String toString() => message;
}

class CloudRemote {
  const CloudRemote(this.name, this.type, {this.managed = false});
  final String name, type;
  final bool managed;
  String get title => name;
  String get displayType => managed ? '应用配置' : '系统配置';
  String get label => '$name · ${managed ? "应用" : "系统"}';
  String address(List<String> folders) {
    if (name.isEmpty ||
        name.contains(':') ||
        name.startsWith('-') ||
        name.length == 1 && RegExp('[a-zA-Z]').hasMatch(name)) {
      throw const CloudException('连接名无效，请改用不冲突的名称');
    }
    return '$name:${folders.map(segment).join('/')}';
  }
}

/// Session-only connection. The generated remote name is the only identifier
/// passed on the command line. The URL and login are scoped to a child process.
class WebDavSession extends CloudRemote {
  WebDavSession._(String id, this.title, this._vars)
      : super(id, 'webdav', managed: true);
  @override
  final String title;
  @override
  String get displayType => '临时连接';
  @override
  String get label => '$title · 临时';
  final Map<String, String> _vars;
  bool get active => _vars.isNotEmpty;
  void disconnect() => _vars.clear();
}

/// Treat every server-supplied name as a single child, never as a local path.
String segment(String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      RegExp(r'[/\\:\x00-\x1F]').hasMatch(name)) {
    throw const CloudException('目录名无效或超出允许的路径');
  }
  return name;
}

String localLeaf(String name) {
  if (RegExp(r'[<>|?*"]|[. ]$|^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
          caseSensitive: false)
      .hasMatch(name)) {
    throw const CloudException('此名称无法保存到 Windows，请修改文件名');
  }
  return segment(name);
}

String suggestLocalName(String remoteName) {
  final leaf = segment(remoteName);
  var name = leaf
      .replaceAll(RegExp(r'[<>|?*"]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (name.isEmpty) return '未命名';
  if (RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
          caseSensitive: false)
      .hasMatch(name)) {
    name = '_$name';
  }
  return localLeaf(name);
}

class CloudEntry {
  const CloudEntry(this.name, this.directory, this.size, this.date);
  final String name;
  final bool directory;
  final int size;
  final DateTime? date;
  factory CloudEntry.parse(Map<String, dynamic> data) => CloudEntry(
      data['Name'] as String,
      data['IsDir'] == true,
      (data['Size'] as num?)?.toInt() ?? -1,
      DateTime.tryParse(data['ModTime']?.toString() ?? '')?.toLocal());
}

class CloudProgress {
  const CloudProgress(
      this.bytes, this.total, this.speed, this.done, this.files);
  final int bytes, total, speed, done, files;
  factory CloudProgress.parse(Map<String, dynamic> data) {
    int value(String key) => (data[key] as num?)?.toInt() ?? 0;
    return CloudProgress(value('bytes'), value('totalBytes'), value('speed'),
        value('transfers'), value('totalTransfers'));
  }
}

class CloudCancel {
  bool _cancelled = false;
  Process? _child;
  final _signal = Completer<void>();
  bool get cancelled => _cancelled;
  Future<void> wait(Duration delay) =>
      Future.any([Future<void>.delayed(delay), _signal.future]);
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _child?.kill();
    _signal.complete();
  }

  void ensureRunning() {
    if (cancelled) throw const CloudException('已取消');
  }
}

/// No shell expansion or user-supplied flags. User rclone credentials remain
/// with rclone. A separate config holds only connections added in this app.
class Rclone {
  Rclone(this.executable, this.privateConfig,
      {this.systemConfig, this.isolated = false, this.bandwidthLimit});
  final String executable, privateConfig;
  final String? systemConfig;
  final bool isolated;
  final int? bandwidthLimit;
  static String? find({String? applicationFolder, String? searchPath}) {
    final base = applicationFolder ?? p.dirname(Platform.resolvedExecutable);
    final env = searchPath ?? Platform.environment['PATH'] ?? '';
    for (final dir in [
      p.join(base, 'tools'),
      ...env
          .split(Platform.isWindows ? ';' : ':')
          .map((s) => s.trim().replaceAll('"', ''))
    ]) {
      if (dir.isEmpty || !p.isAbsolute(dir)) continue;
      final file =
          File(p.join(dir, Platform.isWindows ? 'rclone.exe' : 'rclone'));
      if (file.existsSync()) return file.path;
    }
    return null;
  }

  static CloudException _failure(int code, String detail) {
    final error = detail.toLowerCase();
    if (error.contains('config password') ||
        error.contains('config decrypt') ||
        error.contains('decrypt config')) {
      return const CloudException('配置需要解锁，请在 rclone 中设置解锁方式后刷新');
    }
    if (error.contains('immutable') ||
        error.contains('object exists') ||
        error.contains('already exists')) {
      return const CloudException('同名文件已存在，本次没有覆盖。请换名重试');
    }
    if (error.contains('no space') ||
        error.contains('disk full') ||
        error.contains('quota exceeded')) {
      return const CloudException('可用空间或云盘配额不足');
    }
    if (RegExp(r'\b(401|403)\b').hasMatch(error) ||
        error.contains('permission denied') ||
        error.contains('unauthorized')) {
      return const CloudException('没有访问权限，请在 rclone 中检查账号授权');
    }
    if (code == 3 || code == 4) return const CloudException('文件或目录不存在，请刷新目录');
    if (code == 5 ||
        RegExp(r'timeout|timed out|network is unreachable|connection reset|connection refused|temporarily unavailable|\b(429|502|503|504)\b')
            .hasMatch(error)) {
      return const CloudException('网络暂时不可用或服务繁忙', transient: true);
    }
    return CloudException('rclone 操作失败（退出码 $code），请检查连接、路径和可用空间');
  }

  Future<String> _invoke(
    List<String> args, {
    bool managed = false,
    CloudCancel? cancel,
    Duration? limit = const Duration(seconds: 45),
    void Function(CloudProgress)? progress,
    CloudRemote? remote,
    String? stdinText,
  }) async {
    cancel?.ensureRunning();
    if (remote is WebDavSession && !remote.active) {
      throw const CloudException('临时连接已断开，请重新连接');
    }
    final config =
        managed || remote?.managed == true ? privateConfig : systemConfig;
    final clean =
        isolated || managed || remote?.managed == true || stdinText != null;
    final environment = <String, String>{
      if (clean)
        for (final v in Platform.environment.entries)
          if (!v.key.toUpperCase().startsWith('RCLONE_')) v.key: v.value,
      if (remote is WebDavSession) ...remote._vars,
    };
    final child = await Process.start(
        executable,
        [
          if (config != null) ...['--config', config],
          '--ask-password=false',
          '--use-json-log',
          '--contimeout=12s',
          '--timeout=45s',
          '--low-level-retries=3',
          '--retries=1',
          ...args
        ],
        runInShell: false,
        includeParentEnvironment: !clean,
        environment: environment);
    cancel?._child = child;
    if (cancel?.cancelled == true) child.kill();
    if (stdinText != null) child.stdin.add(utf8.encode('$stdinText\n'));
    final closeStdin = child.stdin.close().catchError((Object _) {});
    bool expired = false, oversized = false;
    final deadline = limit == null
        ? null
        : Timer(limit, () {
            expired = true;
            child.kill();
          });
    final output = StringBuffer();
    final log = StringBuffer();
    final stdout = child.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen((part) {
      if (output.length + part.length > 32 * 1024 * 1024) {
        oversized = true;
        child.kill();
        return;
      }
      output.write(part);
    }).asFuture<void>();
    final stderr = child.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
      if (log.length < 16384) log.writeln(line);
      if (progress != null && line.contains('"stats"')) {
        try {
          final data = jsonDecode(line);
          if (data is Map && data['stats'] is Map<String, dynamic>) {
            progress(CloudProgress.parse(data['stats']));
          }
        } on FormatException {
          /* Non-JSON diagnostics are not progress reports. */
        }
      }
    }).asFuture<void>();
    try {
      final code = await child.exitCode;
      await Future.wait([stdout, stderr]);
      await closeStdin;
      cancel?.ensureRunning();
      if (expired) throw const CloudException('连接超时，请检查网络后重试', transient: true);
      if (oversized) throw const CloudException('单层目录数据超过 32 MB，请在存储端拆分目录');
      if (code != 0) throw _failure(code, log.toString());
      return output.toString();
    } finally {
      deadline?.cancel();
      cancel?._child = null;
    }
  }

  Future<String> version() async =>
      (await _invoke(['version'], limit: const Duration(seconds: 8)))
          .split('\n')
          .first
          .trim();
  Future<WebDavSession> webDav(String url, String user, String password) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                {'127.0.0.1', '::1'}.contains(uri.host)))) {
      throw const CloudException('请输入 HTTPS 目录地址，不要把账号、令牌或密码写在地址中');
    }
    if (RegExp(r'[\r\n\x00]').hasMatch('$user$password')) {
      throw const CloudException('账号和密码不能包含换行符');
    }
    if (password.isNotEmpty && user.isEmpty) {
      throw const CloudException('使用密码时请同时填写账号');
    }
    final key = 'enasdav${DateTime.now().microsecondsSinceEpoch}';
    final prefix = 'RCLONE_CONFIG_${key.toUpperCase()}_';
    final vars = <String, String>{
      '${prefix}TYPE': 'webdav',
      '${prefix}URL': uri.toString(),
      '${prefix}VENDOR': 'other'
    };
    if (user.isNotEmpty) vars['${prefix}USER'] = user;
    if (password.isNotEmpty) {
      final masked =
          (await _invoke(['obscure', '-'], managed: true, stdinText: password))
              .trim();
      if (masked.isEmpty) throw const CloudException('无法准备临时凭据');
      vars['${prefix}PASS'] = masked;
    }
    return WebDavSession._(key, uri.host, vars);
  }

  Future<List<CloudRemote>> remotes({bool managed = false}) async {
    if (managed && !await File(privateConfig).exists()) return [];
    final list =
        jsonDecode(await _invoke(['listremotes', '--json'], managed: managed))
            as List;
    return list
        .where((v) => !managed || v['source'] == 'file')
        .map((v) => CloudRemote(v['name'], v['type'], managed: managed))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<List<CloudEntry>> list(CloudRemote remote, List<String> folders,
      {CloudCancel? cancel}) async {
    final data = await _invoke(
        ['lsjson', '--no-mimetype', '--', remote.address(folders)],
        remote: remote, cancel: cancel);
    final files = (jsonDecode(data) as List)
        .map((item) => CloudEntry.parse(item))
        .toList();
    files.sort((a, b) => a.directory == b.directory
        ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
        : a.directory
            ? -1
            : 1);
    return files;
  }

  Future<CloudRemote> addDirectory(String name, String path) async {
    if (!RegExp(r'^[\p{L}\p{N}_ -]{2,64}$', unicode: true).hasMatch(name) ||
        name.startsWith('-')) {
      throw const CloudException('请使用 2–64 个文字、数字、空格或下划线作为名称');
    }
    if (!p.isAbsolute(path) || !await Directory(path).exists()) {
      throw const CloudException('目录无法访问');
    }
    final canonical = await Directory(path).resolveSymbolicLinks();
    if (p.equals(canonical, p.dirname(privateConfig)) ||
        p.isWithin(canonical, privateConfig)) {
      throw const CloudException('请选择单独的资料目录，避开应用配置');
    }
    await File(privateConfig).parent.create(recursive: true);
    if ((await remotes(managed: true))
        .any((r) => r.name.toLowerCase() == name.toLowerCase())) {
      throw const CloudException('名称已使用，请选择其他名称');
    }
    await _invoke([
      'config',
      'create',
      name,
      'alias',
      'remote',
      canonical,
      '--non-interactive'
    ], managed: true);
    return CloudRemote(name, 'alias', managed: true);
  }

  Future<void> setup() async {
    if (!Platform.isWindows) throw const CloudException('当前仅支持 Windows 桌面');
    await File(privateConfig).parent.create(recursive: true);
    final shell = p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows',
        'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
    // Explicit UI action opens the official console wizard. Pass paths in the
    // environment, never interpolate path or account data into a shell command.
    final result = await Process.run(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          r'''$ErrorActionPreference='Stop'; Start-Process -FilePath $env:EN_CLONE_EXE -ArgumentList 'config' -WindowStyle Normal -Wait'''
        ],
        includeParentEnvironment: false,
        environment: {
          for (final v in Platform.environment.entries)
            if (!v.key.toUpperCase().startsWith('RCLONE_')) v.key: v.value,
          'EN_CLONE_EXE': executable,
          'RCLONE_CONFIG': privateConfig
        });
    if (result.exitCode != 0) {
      throw const CloudException('无法打开 rclone 配置向导，请检查程序路径');
    }
  }

  Future<void> createFolder(
      CloudRemote remote, List<String> folder, String name) async {
    await _invoke([
      'mkdir',
      '--',
      remote.address([...folder, segment(name)])
    ], remote: remote);
  }

  Future<({int? used, int? total, int? free})> usage(CloudRemote remote) async {
    final data = jsonDecode(await _invoke(
            ['about', '--json', '--', remote.address([])], remote: remote))
        as Map<String, dynamic>;
    int? value(String key) => (data[key] as num?)?.toInt();
    return (used: value('used'), total: value('total'), free: value('free'));
  }

  Future<void> copy(CloudTransfer job, CloudCancel cancel,
      void Function(CloudProgress) progress) async {
    final local = job.local;
    if (!p.isAbsolute(local)) throw const CloudException('本地文件需要完整路径');
    if (job.upload) {
      if (p.equals(local, privateConfig) ||
          job.directory && p.isWithin(local, privateConfig)) {
        throw const CloudException('所选范围包含本应用的云盘配置，请选择具体资料目录');
      }
      if (!await FileSystemEntity.type(local, followLinks: false).then((type) =>
          type ==
          (job.directory
              ? FileSystemEntityType.directory
              : FileSystemEntityType.file))) {
        throw const CloudException('本地文件不可用或是符号链接');
      }
    } else {
      localLeaf(p.basename(local));
      final existing = await FileSystemEntity.type(local, followLinks: false);
      if (existing == FileSystemEntityType.link) {
        throw const CloudException('请换用非链接路径');
      }
    }
    if (job.path.isEmpty) throw const CloudException('请选择具体文件或目录');
    final remote = job.remote.address(job.path);
    await _invoke([
      job.directory ? 'copy' : 'copyto',
      '--immutable',
      '--checksum',
      '--stats=500ms',
      '--stats-log-level=NOTICE',
      '--transfers=2',
      '--checkers=4',
      '--buffer-size=2M',
      if (bandwidthLimit != null) '--bwlimit=${bandwidthLimit!}k',
      '--',
      job.upload ? local : remote,
      job.upload ? remote : local
    ], remote: job.remote, cancel: cancel, limit: null, progress: progress);
  }
}

class CloudTransfer {
  CloudTransfer(
      {required this.remote,
      required List<String> path,
      required this.local,
      required this.upload,
      required this.directory})
      : path = List.unmodifiable(path);
  final CloudRemote remote;
  final List<String> path;
  final String local;
  final bool upload, directory;
  String get cloudPath => remote.address(path);
  String get title => path.last;
}

Future<void> runTransfer({
  required CloudCancel cancel,
  required Future<void> Function() attempt,
  required void Function(int seconds) onRetry,
  List<int> delays = const [2, 5, 15],
}) async {
  for (int n = 0;; n++) {
    cancel.ensureRunning();
    try {
      await attempt();
      cancel.ensureRunning();
      return;
    } on CloudException catch (e) {
      if (!e.transient || n >= delays.length) rethrow;
      onRetry(delays[n]);
      await cancel.wait(Duration(seconds: delays[n]));
    }
  }
}
