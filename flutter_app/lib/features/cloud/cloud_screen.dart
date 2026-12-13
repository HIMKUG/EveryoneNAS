import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/neu_theme.dart';
import 'cloud_queue.dart';
import 'rclone.dart';

/// Browse rclone's configured providers. Local NAS, UNC and removable folders
/// can also be added as named connections without exposing them to the LAN.
class CloudScreen extends StatefulWidget {
  const CloudScreen({super.key, required this.bridge, this.engine});
  final LanVaultBridge bridge;
  final Rclone? engine;
  @override
  State<CloudScreen> createState() => _CloudScreenState();
}

class _CloudScreenState extends State<CloudScreen> {
  late final queue = CloudQueue.forOwner(widget.bridge);
  final search = TextEditingController();
  Rclone? engine;
  String version = '', query = '';
  String? warning, status, setupIssue;
  CloudRemote? remote;
  List<String> folder = [];
  List<CloudRemote> sources = [];
  List<CloudEntry> entries = [];
  bool loading = false, showQueue = false, settingUp = false;
  CloudCancel? _browse;
  int completed = 0;
  int generation = 0;
  late final String appConfig = p.join(
      Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path,
      'EveryoneNAS',
      'Cloud',
      'rclone.conf');
  String? lastDownload;
  bool get supported => Platform.isWindows || widget.engine != null;
  bool get wide => MediaQuery.sizeOf(context).width >= 870;
  @override
  void initState() {
    super.initState();
    completed = doneCount;
    queue.addListener(onQueue);
    if (supported) unawaited(discover());
  }

  int get doneCount =>
      queue.jobs.where((e) => e.stage == TransferStage.done).length;
  void onQueue() {
    if (!mounted) return;
    final next = doneCount;
    if (next > completed &&
        remote != null &&
        !loading &&
        queue.jobs.where((j) => j.stage == TransferStage.done).any((j) =>
            j.spec.upload &&
            j.spec.remote.name == remote!.name &&
            j.spec.remote.managed == remote!.managed &&
            j.spec.path.take(j.spec.path.length - 1).join('/') ==
                folder.join('/'))) {
      unawaited(open(remote!, folder, keepSearch: true));
    }
    completed = next;
    setState(() {});
  }

  @override
  void dispose() {
    _browse?.cancel();
    queue.removeListener(onQueue);
    search.dispose();
    super.dispose();
  }

  void notify(String? text, {bool failure = false}) {
    if (!mounted) return;
    setState(() {
      status = failure ? null : text;
      warning = failure ? text : null;
    });
  }

  String readable(Object e) => e is CloudException
      ? e.message
      : e is FormatException
          ? '无法解析 rclone 输出，请更新至随应用提供的版本'
          : '操作未完成，请检查程序位置和文件夹权限';
  Future<void> run(Future<void> Function() work) async {
    if (!mounted) return;
    notify(null);
    try {
      await work();
    } catch (e) {
      notify(readable(e), failure: true);
    }
  }

  Future<void> discover({String? path}) async {
    final rev = ++generation;
    _browse?.cancel();
    setState(() {
      loading = true;
      warning = status = setupIssue = null;
      remote = null;
      folder = [];
      entries = [];
      sources = [];
      showQueue = false;
      version = '';
    });
    try {
      final installed = path ??
          engine?.executable ??
          widget.engine?.executable ??
          Rclone.find();
      if (installed == null) {
        engine = null;
        return;
      }
      final client = widget.engine ?? Rclone(installed, appConfig);
      final info = await client.version();
      final list = <CloudRemote>[...queue.temporary];
      final issues = <String>[];
      for (final managed in [true, false]) {
        try {
          list.addAll(await client.remotes(managed: managed));
        } catch (e) {
          issues.add('${managed ? "应用" : "系统"}连接 · ${readable(e)}');
        }
      }
      if (!mounted || rev != generation) return;
      engine = client;
      version = info;
      sources = list;
      if (issues.isNotEmpty) setupIssue = issues.join('\n');
    } catch (e) {
      if (mounted && rev == generation) {
        warning = readable(e);
        engine = null;
      }
    } finally {
      if (mounted && rev == generation) setState(() => loading = false);
    }
  }

  Future<void> open(CloudRemote target, List<String> path,
      {bool keepSearch = false}) async {
    final rev = ++generation;
    _browse?.cancel();
    final cancel = _browse = CloudCancel();
    setState(() {
      loading = true;
      remote = target;
      folder = List.of(path);
      entries = [];
      warning = status = null;
      if (!keepSearch) {
        search.clear();
        query = '';
        showQueue = false;
      }
    });
    try {
      final items = await engine!.list(target, path, cancel: cancel);
      if (!mounted || rev != generation) return;
      entries = items;
    } catch (e) {
      if (mounted && rev == generation && !cancel.cancelled) {
        warning = readable(e);
      }
    } finally {
      if (mounted && rev == generation) setState(() => loading = false);
    }
  }

  void home() {
    generation++;
    _browse?.cancel();
    setState(() {
      remote = null;
      folder = [];
      entries = [];
      warning = status = null;
      loading = false;
      showQueue = false;
    });
  }

  Future<String?> prompt(
      String title, String label, String initial, String note,
      {String ok = '确定'}) async {
    if (!mounted) return null;
    String value = initial;
    return showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(
                    child: SizedBox(
                        width: 440,
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (note.isNotEmpty)
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 16),
                                    child: Text(note)),
                              if (label.isNotEmpty)
                                TextFormField(
                                    initialValue: initial,
                                    decoration: InputDecoration(
                                        labelText: label,
                                        border: const OutlineInputBorder()),
                                    onChanged: (s) => value = s.trim())
                            ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, value),
                      child: Text(ok)),
                ]));
  }

  Future<void> locate() async {
    final path = await widget.bridge.pickFile(title: '选择已安装的 rclone.exe');
    if (path == null) return;
    if (p.basename(path).toLowerCase() != 'rclone.exe') {
      throw const CloudException('请选择 rclone.exe');
    }
    if (await prompt('使用本机程序？', '', '', '将执行 $path 来访问已配置的存储。请确认程序来自可信来源。',
                ok: '使用') !=
            null &&
        mounted) {
      await discover(path: path);
    }
  }

  Future<void> setup() async {
    if (settingUp) return;
    if (await prompt('配置云盘', '', '',
                '将在单独的 rclone 窗口中打开应用专属配置。按 n 新增，选择云服务并按提示授权，完成后按 q 返回并自动刷新。不会修改系统 rclone 配置。',
                ok: '打开向导') ==
            null ||
        !mounted) {
      return;
    }
    setState(() => settingUp = true);
    try {
      await engine!.setup();
      if (mounted) await discover();
    } finally {
      if (mounted) setState(() => settingUp = false);
    }
  }

  Future<void> webDav() async {
    String url = 'https://', user = '', password = '';
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('快速连接 WebDAV'),
                content: SingleChildScrollView(
                    child: SizedBox(
                        width: 448,
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                  '临时连接仅在本次运行期间保留。使用服务的 HTTPS 目录地址和应用专用密码。'),
                              const SizedBox(height: 16),
                              TextFormField(
                                  initialValue: url,
                                  autofocus: true,
                                  autocorrect: false,
                                  keyboardType: TextInputType.url,
                                  decoration: const InputDecoration(
                                      labelText: '目录地址',
                                      hintText: 'https://storage.example/dav/',
                                      border: OutlineInputBorder()),
                                  onChanged: (s) => url = s.trim()),
                              const SizedBox(height: 14),
                              TextFormField(
                                  autocorrect: false,
                                  decoration: const InputDecoration(
                                      labelText: '账号（可选）',
                                      border: OutlineInputBorder()),
                                  onChanged: (s) => user = s.trim()),
                              const SizedBox(height: 14),
                              TextFormField(
                                  obscureText: true,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: const InputDecoration(
                                      labelText: '应用专用密码（可选）',
                                      border: OutlineInputBorder()),
                                  onChanged: (s) => password = s),
                            ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('连接'))
                ]));
    if (yes != true || !mounted) return;
    final client = engine!;
    final session = await client.webDav(url, user, password);
    password = '';
    if (!mounted) {
      session.disconnect();
      return;
    }
    queue.temporary.add(session);
    setState(() => sources = [session, ...sources]);
    await open(session, []);
  }

  Future<void> disconnect(WebDavSession session) async {
    if (await prompt(
                '断开临时连接？', '', '', '将清除本次连接信息、取消此连接的传输，并移除对应任务记录。已写入的文件保留。',
                ok: '断开') ==
            null ||
        !mounted) {
      return;
    }
    home();
    queue.disconnect(session);
    setState(() => sources.remove(session));
  }

  Future<void> addLocal() async {
    final path =
        await widget.bridge.pickDirectory(description: '选择已挂载的网盘、NAS 共享或本地目录');
    if (path == null) return;
    final base = p
        .basename(path)
        .replaceAll(RegExp(r'[^\p{L}\p{N}_ -]', unicode: true), '')
        .trim();
    var label = base.length < 2 || base.length > 55 || base.startsWith('-')
        ? '本地存储'
        : base;
    for (int i = 2; sources.any((r) => r.name == label); i++) {
      label = '本地存储 $i';
    }
    final name = await prompt(
        '添加文件夹连接', '显示名称', label, '$path\n仅在本机创建入口，不复制内容、不向网络开放。',
        ok: '连接');
    if (name == null || !mounted) return;
    final connection = await engine!.addDirectory(name, path);
    if (!mounted) return;
    await discover();
    if (mounted && engine != null) await open(connection, []);
  }

  Future<void> quota() async {
    final target = remote!;
    final value = await engine!.usage(target);
    String format(int? n) =>
        n == null || n < 0 ? '未报告' : SystemEnvHelper.formatBytes(n);
    if (mounted && target == remote) {
      notify(
          '已用 ${format(value.used)}   ·   可用 ${format(value.free)}   ·   总量 ${format(value.total)}');
    }
  }

  Future<void> createFolder() async {
    final target = remote!;
    final current = List.of(folder);
    String suggestion = '新建文件夹';
    for (int n = 2; entries.any((f) => f.name == suggestion); n++) {
      suggestion = '新建文件夹 $n';
    }
    final name = await prompt(
        '新建文件夹', '名称', suggestion, '${target.title} / ${current.join("/")}',
        ok: '创建');
    if (name == null || !mounted) return;
    await engine!.createFolder(target, current, name);
    if (mounted && target == remote) await open(target, current);
  }

  Future<void> upload(bool directory) async {
    final target = remote!;
    final current = List.of(folder);
    final client = engine!;
    final source = directory
        ? await widget.bridge.pickDirectory(description: '选择上传的文件夹')
        : await widget.bridge.pickFile(title: '选择上传文件');
    if (source == null || !mounted) return;
    final name = await prompt(
        directory ? '上传文件夹' : '上传文件',
        '云端名称',
        p.basename(source),
        '$source\n→ ${target.title} / ${current.join("/")}\n保留已有内容。同名且内容不同会报告冲突。',
        ok: '开始上传');
    if (name == null || !mounted) return;
    queue.enqueue(
        CloudTransfer(
            remote: target,
            path: [...current, segment(name)],
            local: source,
            upload: true,
            directory: directory),
        client);
    notify('上传已加入队列 · $name');
  }

  Future<void> download(CloudEntry entry) async {
    final target = remote!;
    final path = [...folder, segment(entry.name)];
    final client = engine!;
    final defaultDir = lastDownload ??
        p.join(Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path,
            'Downloads', 'EveryoneNAS');
    var dir = await prompt('下载到电脑', '保存目录（清空后浏览）', defaultDir,
        '${target.title} / ${path.join("/")}\n保留已有内容，不传播远端删除。',
        ok: '继续');
    if (dir == null) return;
    if (dir.isEmpty) {
      dir = await widget.bridge.pickDirectory(description: '选择保存位置');
    }
    if (dir == null || !mounted) return;
    if (!p.isAbsolute(dir)) throw const CloudException('请输入完整的保存目录');
    var name = suggestLocalName(entry.name);
    if (name != entry.name) {
      final edited =
          await prompt('调整本机名称', '文件名', name, '已替换 Windows 不支持的字符。云端名称不会更改。');
      if (edited == null || !mounted) return;
      name = localLeaf(edited);
    }
    await Directory(dir).create(recursive: true);
    final local = await Directory(dir).resolveSymbolicLinks();
    String file = p.join(local, name);
    if (await FileSystemEntity.type(file, followLinks: false) !=
        FileSystemEntityType.notFound) {
      final unique = await prompt(
          '目标已存在',
          '另存名称',
          '${p.basenameWithoutExtension(name)}-副本${p.extension(name)}',
          '已有同名对象。换名会保留两份。重用原名时仅补充缺失项目。');
      if (unique == null || !mounted) return;
      file = p.join(local, localLeaf(unique));
    }
    if (!mounted) return;
    lastDownload = local;
    queue.enqueue(
        CloudTransfer(
            remote: target,
            path: path,
            local: file,
            upload: false,
            directory: entry.directory),
        client);
    notify('下载已加入队列 · $file');
  }

  Widget action(String label, IconData icon, Future<void> Function() callback,
      {bool primary = false, bool enabled = true}) {
    final onTap = enabled ? () => run(callback) : null;
    return primary
        ? FilledButton.icon(
            onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label))
        : OutlinedButton.icon(
            onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label));
  }

  Widget commands(List<Widget> items) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: items));
  Widget glyph(IconData icon) {
    final theme = NeuTheme.of(context);
    return DecoratedBox(
        decoration: BoxDecoration(
            color: theme.accent.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(10)),
        child: SizedBox.square(
            dimension: 40, child: Icon(icon, color: theme.accent, size: 21)));
  }

  Widget sourceRow(CloudRemote r) => ListTile(
      key: ValueKey('${r.managed}/${r.name}'),
      leading: glyph(r.type == 'alias'
          ? Icons.folder_open_outlined
          : Icons.cloud_outlined),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${r.type} · ${r.displayType}'),
      selected: r == remote,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      selectedTileColor: NeuTheme.of(context).accent.withValues(alpha: .08),
      trailing: const Icon(Icons.chevron_right, size: 17),
      onTap: () => open(r, []));
  Widget landing() {
    final theme = Theme.of(context).textTheme;
    return ListView(
        padding: const EdgeInsets.only(top: 18, bottom: 24),
        children: [
          Align(
              alignment: Alignment.centerLeft, child: glyph(Icons.cloud_queue)),
          const SizedBox(height: 16),
          Text(
              !supported
                  ? '请使用 Windows 电脑'
                  : engine == null
                      ? '连接本机 rclone'
                      : sources.isEmpty
                          ? '添加第一处存储'
                          : '选择存储位置',
              style: theme.headlineSmall),
          const SizedBox(height: 8),
          if (!supported)
            const Text('此设备使用「同步与下载 → 导入 WebDAV」。多后端连接由 Windows 桌面版运行。')
          else if (engine == null) ...[
            const Text(
                '没有检测到 rclone。请使用带有 tools 目录的 Windows 版本，或选择已安装的 rclone.exe。'),
            commands([
              action('选择程序', Icons.folder_open, locate, primary: true),
              action('重新检测', Icons.refresh, discover)
            ])
          ] else ...[
            Text(
                '系统现有连接会自动列出。可将本机目录、已挂载的 NAS 或网盘添加为入口，也可以通过官方向导连接 OneDrive、Google Drive、S3 等服务。',
                style: theme.bodyMedium),
            commands([
              action('添加文件夹连接', Icons.add_box_outlined, addLocal,
                  primary: true, enabled: !settingUp),
              action('快速连接 WebDAV', Icons.link, webDav),
              action(settingUp ? '正在配置…' : '配置云盘', Icons.cloud_outlined, setup,
                  enabled: !settingUp)
            ]),
            if (setupIssue != null) Text(setupIssue!),
            if (sources.isNotEmpty) ...[
              const Divider(),
              const SizedBox(height: 12),
              Text('可用连接 · ${sources.length}', style: theme.titleMedium),
              const SizedBox(height: 6),
              ...sources.map(sourceRow)
            ],
            const SizedBox(height: 16),
            Text('$version · 连接时按需读取目录，传输使用云服务自身的权限和加密设置。',
                style: theme.bodySmall)
          ]
        ]);
  }

  Widget listing() {
    final target = remote!;
    final current = entries
        .where((e) => e.name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    final tint = NeuTheme.of(context);
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(children: [
              TextButton.icon(
                  icon: const Icon(Icons.home_outlined),
                  label: const Text('全部连接'),
                  onPressed: home),
              for (int i = 0; i <= folder.length; i++) ...[
                const Icon(Icons.chevron_right, size: 16),
                TextButton(
                    onPressed: () => open(target, folder.take(i).toList()),
                    child: Text(i == 0 ? target.title : folder[i - 1]))
              ]
            ])),
        commands([
          action('上传文件', Icons.upload_file_outlined, () => upload(false),
              primary: true, enabled: !loading),
          action('上传目录', Icons.drive_folder_upload_outlined, () => upload(true),
              enabled: !loading),
          action('新建目录', Icons.create_new_folder_outlined, createFolder,
              enabled: !loading),
          action('查询容量', Icons.pie_chart_outline, quota, enabled: !loading),
          if (target is WebDavSession)
            action('断开连接', Icons.link_off, () => disconnect(target))
        ]),
        TextField(
            controller: search,
            onChanged: (v) => setState(() => query = v),
            decoration: InputDecoration(
                hintText: '筛选当前目录中的 ${entries.length} 项',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          search.clear();
                          setState(() => query = '');
                        }),
                filled: true,
                fillColor: tint.insetSurface,
                border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(12)))),
        if (folder.isNotEmpty)
          TextButton.icon(
              onPressed: () =>
                  open(target, folder.take(folder.length - 1).toList()),
              icon: const Icon(Icons.arrow_upward, size: 17),
              label: const Text('上一级')),
        if (loading)
          const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator()),
        if (!loading && current.isEmpty && warning == null)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 50),
              child: Center(
                  child: Text(query.isEmpty ? '空目录，可上传文件' : '当前目录没有匹配项'))),
      ])),
      SliverList.builder(
          itemCount: current.length,
          itemBuilder: (c, i) {
            final entry = current[i];
            final detail = [
              if (entry.directory)
                '文件夹'
              else if (entry.size >= 0)
                SystemEnvHelper.formatBytes(entry.size),
              if (entry.date != null && entry.date!.year > 1)
                entry.date.toString().substring(0, 16)
            ].join(' · ');
            return ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                title: Text(entry.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: detail.isEmpty ? null : Text(detail),
                leading: glyph(entry.directory
                    ? Icons.folder_outlined
                    : Icons.description_outlined),
                trailing: IconButton(
                    tooltip: '下载 ${entry.name}',
                    onPressed: () => run(() => download(entry)),
                    icon: const Icon(Icons.file_download_outlined)),
                onTap: () => entry.directory
                    ? open(target, [...folder, entry.name])
                    : run(() => download(entry)));
          }),
      const SliverToBoxAdapter(child: SizedBox(height: 26))
    ]);
  }

  Widget transfers() {
    final items = queue.jobs.reversed.toList();
    return ListView.builder(
        itemCount: items.length + 1,
        itemBuilder: (c, i) {
          if (i == 0) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  commands([
                    action('返回云盘', Icons.arrow_back, () async {
                      setState(() => showQueue = false);
                    }),
                    if (items.any((v) => v.finished))
                      action('清除已结束记录', Icons.clear_all, () async {
                        queue.clearFinished();
                      })
                  ]),
                  const Text('关闭此页面后任务继续。应用退出后不自动恢复队列，同名文件不会主动替换。'),
                  if (items.isEmpty)
                    const Padding(
                        padding: EdgeInsets.only(top: 52),
                        child: Center(child: Text('暂无传输任务')))
                ]);
          }
          final item = items[i - 1];
          final spec = item.spec;
          final stats = item.progress;
          final info = [
            item.label,
            if (stats != null) ...[
              if (stats.total > 0)
                '${SystemEnvHelper.formatBytes(stats.bytes)} / ${SystemEnvHelper.formatBytes(stats.total)}',
              if (stats.speed > 0 && !item.finished)
                '${SystemEnvHelper.formatBytes(stats.speed)}/s',
              if (stats.files > 1) '${stats.done} / ${stats.files} 项'
            ]
          ].join(' · ');
          return Column(children: [
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: glyph(spec.upload
                    ? Icons.cloud_upload_outlined
                    : Icons.cloud_download_outlined),
                title: Text(spec.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '$info\n${spec.remote.title} / ${spec.path.join("/")}\n${spec.local}'),
                trailing: item.finished
                    ? (item.stage == TransferStage.done
                        ? const Icon(Icons.check_circle_outline)
                        : IconButton(
                            tooltip: '重试',
                            onPressed: () => run(() async {
                                  queue.enqueue(item.spec, item.engine);
                                }),
                            icon: const Icon(Icons.refresh)))
                    : IconButton(
                        tooltip: '取消传输',
                        onPressed: () => queue.stop(item),
                        icon: const Icon(Icons.cancel_outlined))),
            if (!item.finished)
              LinearProgressIndicator(
                  value: stats != null && stats.total > 0
                      ? (stats.bytes / stats.total).clamp(0.0, 1.0)
                      : null)
          ]);
        });
  }

  @override
  Widget build(BuildContext context) {
    final showSide = wide && remote != null && !showQueue;
    return Scaffold(
        appBar: AppBar(title: const Text('云盘'), actions: [
          if (supported && !showQueue)
            IconButton(
                tooltip: '刷新',
                onPressed: loading
                    ? null
                    : () {
                        if (remote == null) {
                          unawaited(discover());
                        } else {
                          unawaited(open(remote!, folder, keepSearch: true));
                        }
                      },
                icon: const Icon(Icons.refresh)),
          TextButton.icon(
              onPressed: () => setState(() => showQueue = !showQueue),
              icon: Icon(showQueue ? Icons.cloud_outlined : Icons.swap_vert),
              label: Text(showQueue ? '云盘' : '传输 ${queue.active}')),
        ]),
        body: SafeArea(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showSide) ...[
            SizedBox(
                width: 232,
                child: ListView(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 12),
                    children: [
                      ListTile(
                          title: const Text('管理连接'),
                          leading:
                              const Icon(Icons.settings_outlined, size: 20),
                          onTap: home),
                      const Divider(),
                      ...sources.map(sourceRow)
                    ])),
            const VerticalDivider(width: 1)
          ],
          Expanded(
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1040),
                      child: Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: wide ? 28 : 14),
                          child: Column(children: [
                            if (status != null || warning != null)
                              ListTile(
                                  leading: Icon(warning != null
                                      ? Icons.warning_amber
                                      : Icons.info_outline),
                                  title: Text(warning ?? status!,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis),
                                  trailing: IconButton(
                                      tooltip: '关闭提示',
                                      onPressed: () => notify(null),
                                      icon: const Icon(Icons.close))),
                            Expanded(
                                child: showQueue
                                    ? transfers()
                                    : remote != null
                                        ? listing()
                                        : loading
                                            ? const Center(
                                                child:
                                                    CircularProgressIndicator())
                                            : landing())
                          ])))))
        ])));
  }
}
