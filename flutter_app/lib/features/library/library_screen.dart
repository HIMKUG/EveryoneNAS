import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../widgets/workspace_controls.dart';
import '../cloud/cloud_screen.dart';
import '../tv/tv_panel.dart';
import '../pairing/peer_link.dart';
import '../extensions/plugin_panel.dart';
import 'files.dart';
import 'jobs.dart';
import 'portal.dart';
import 'workspace.dart';
import 'qr_widget.dart';

part 'actions.dart';
part 'tools.dart';
part 'accounts.dart';
part 'protection.dart';
part 'media.dart';

const sections = <String, IconData>{
  '文件中心': Icons.folder_open_rounded,
  '电视与投屏': Icons.cast_rounded,
  '影音阅读': Icons.play_circle_outline,
  'AI 检索 · 延期': Icons.manage_search,
  '家庭分享': Icons.people_outline,
  '同步与下载': Icons.sync_rounded,
  '版本对比': Icons.history_rounded,
  '存储与设备': Icons.dns_outlined,
  '回收站': Icons.delete_outline,
  '活动记录': Icons.receipt_long_outlined,
  '云盘': Icons.cloud_outlined,
  '插件接口': Icons.extension_outlined,
  '异地互联': Icons.hub_outlined
};
String bytes(int size) => SystemEnvHelper.formatBytes(size);
String snapName(SnapshotSummaryModel s) {
  final seconds = int.tryParse(s.createdAt);
  return '${seconds == null ? s.createdAt : DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toString().substring(0, 16)} · ${s.vaultId} · ${s.fileCount} 项';
}

IconData symbol(Entry f) => switch (f.category) {
      '图片' => Icons.image_outlined,
      '音乐' => Icons.music_note_outlined,
      '视频' => Icons.movie_outlined,
      '阅读' => Icons.menu_book_outlined,
      _ => Icons.insert_drive_file_outlined
    };

class LibraryScreen extends StatefulWidget {
  const LibraryScreen(
      {super.key, required this.library, this.section = 0, this.query = ''});
  final Library library;
  final int section;
  final String query;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  Library get lib => widget.library;
  LanVaultBridge get bridge => lib.bridge;
  late int tab = widget.section;
  late final query = TextEditingController(text: widget.query);
  final selected = <String>{};
  final scroll = ScrollController();
  String filter = '全部', scope = '', sort = '时间', album = '', folder = '';
  bool grid = false;
  bool get compact => MediaQuery.sizeOf(context).width < 620;
  bool get columns => MediaQuery.sizeOf(context).width >= 1060;
  String? activity;
  List<Entry> comparison = [];
  Map<String, String> changes = {};
  Set<String> matches = {};
  List<Entry>? tvSelection, pluginSelection;
  String get title => sections.keys.elementAt(tab);
  bool get browser => tab == 0 || tab == 2 || tab == 6;
  bool get tiles => grid || tab == 1 || tab == 2;
  @override
  void initState() {
    super.initState();
    unawaited(run(lib.refresh));
  }

  @override
  void didUpdateWidget(LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.section != oldWidget.section ||
        widget.library != oldWidget.library) {
      jump(widget.section);
      query.text = widget.query;
      if (widget.library != oldWidget.library) unawaited(run(lib.refresh));
    } else if (widget.query != oldWidget.query) {
      query.text = widget.query;
      selected.clear();
    }
  }

  @override
  void dispose() {
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void change(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  void report(String text) {
    if (mounted) NeuToast.info(context, text);
  }

  Future<void> run(Future<void> Function() work, {String? label}) async {
    if (label != null && activity != null) return;
    change(() {
      if (label != null) activity = label;
    });
    try {
      await work();
    } catch (e) {
      report(e is FileSystemException
          ? '${e.message} · ${e.path ?? ''}'
          : LanVaultBridge.formatUserError(e));
    } finally {
      if (label != null) change(() => activity = null);
    }
  }

  void jump(int index) => change(() {
        tab = index;
        scope = folder = album = '';
        filter = '全部';
        query.clear();
        selected.clear();
        if (scroll.hasClients) scroll.jumpTo(0);
      });
  Future<String?> choose(String heading, Iterable<String> values,
      {String? note}) async {
    final list = values.toList();
    if (list.isEmpty) {
      report('暂无可选项目');
      return null;
    }
    if (!mounted) return null;
    return showNeuDialog<String>(
      context: context,
      builder: (c) => NeuDialog(
        title: heading,
        subtitle: note,
        actions: [NeuButton(label: '取消', onPressed: () => Navigator.pop(c))],
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final v in list)
            WorkspaceObjectRow(title: v, onTap: () => Navigator.pop(c, v)),
        ]),
      ),
    );
  }

  Future<List<String>?> form(String heading, Map<String, String> fields,
      {String? note, String ok = '确定'}) async {
    if (!mounted) return null;
    final values = fields.values.toList();
    return showNeuDialog<List<String>>(
      context: context,
      builder: (c) => NeuDialog(
        title: heading,
        actions: [
          NeuButton(
              label: fields.isEmpty ? '关闭' : '取消',
              onPressed: () => Navigator.pop(c)),
          if (fields.isNotEmpty)
            NeuButton(
                label: ok,
                tone: NeuButtonTone.primary,
                onPressed: () => Navigator.pop(c, values)),
        ],
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (note != null) SelectableText(note),
              for (final (i, k) in fields.keys.indexed)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: _LibraryField(
                        label: k,
                        initial: values[i],
                        changed: (v) => values[i] = v)),
            ]),
      ),
    );
  }

  Future<bool> confirm(String heading, String note,
          {String ok = '继续', bool danger = false}) async =>
      mounted &&
      await confirmDestructive(context,
          title: heading, body: note, confirmLabel: ok, danger: danger);

  Widget action(String text, IconData icon, Future<void> Function() fn,
      {bool primary = false}) {
    final callback = activity != null ? null : () => run(fn);
    return primary
        ? FilledButton.icon(
            onPressed: callback, icon: Icon(icon, size: 18), label: Text(text))
        : OutlinedButton.icon(
            onPressed: callback, icon: Icon(icon, size: 17), label: Text(text));
  }

  Widget row(String title, String subtitle, IconData icon,
          Future<void> Function() fn, {Widget? trailing}) =>
      ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: Icon(icon),
          title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle:
              Text(subtitle, maxLines: 4, overflow: TextOverflow.ellipsis),
          trailing: trailing ?? const Icon(Icons.chevron_right),
          onTap: () => run(fn));
  Widget bar(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children));
  List<Entry> get visible {
    final q = query.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final list = (tab == 6 ? comparison : lib.files).where((e) {
      if (tab == 1 && !pictures.contains(e.ext) && !videos.contains(e.ext)) {
        return false;
      }
      if (tab == 2 &&
          !videos.contains(e.ext) &&
          !sounds.contains(e.ext) &&
          !books.contains(e.ext) &&
          e.ext != 'cbz') {
        return false;
      }
      if (scope.isNotEmpty && scope != (e.remote ? e.source : e.root)) {
        return false;
      }
      if (folder.isNotEmpty && !p.isWithin(folder, e.path)) return false;
      if (album.isNotEmpty && album != e.album && album != e.series) {
        return false;
      }
      final m = lib.meta[e.path];
      final date = lib.dateOf(e);
      final now = DateTime.now();
      final match = switch (filter) {
        '全部' => true,
        '收藏' => m?['star'] == true,
        '最近' => m?['recent'] != null,
        '离线' => m?['offline'] != null,
        '往年今日' => date.month == now.month &&
            date.day == now.day &&
            date.year != now.year,
        '重复项' || '相似图片' => matches.contains(e.key),
        '大文件' => e.size >= 100 * 1024 * 1024,
        '新增' || '修改' || '删除' => changes[e.name] == filter,
        '重命名' => changes[e.name]?.startsWith('重命名') == true,
        '带坐标' => lib.indexes[e.key]?['lat'] != null,
        '原片' => {'dng', 'raw', 'nef', 'cr2', 'arw'}.contains(e.ext),
        _ => e.category == filter
      };
      if (!match) return false;
      if (q.first.isEmpty) return true;
      final text = lib.description(e).toLowerCase();
      return q.every(text.contains);
    }).toList();
    list.sort((a, b) => filter == '最近'
        ? (lib.meta[b.path]['recent'] as int)
            .compareTo(lib.meta[a.path]['recent'])
        : switch (sort) {
            '名称' => a.name.compareTo(b.name),
            '大小' => b.size.compareTo(a.size),
            _ => lib.dateOf(b).compareTo(lib.dateOf(a))
          });
    return list;
  }

  Widget thumb(Entry e, {bool large = false}) {
    final n = NeuTheme.of(context);
    final tint = switch (e.category) {
      '音乐' => const Color(0xffab64bc),
      '视频' => const Color(0xff627dde),
      '阅读' => const Color(0xffce7947),
      '图片' => const Color(0xff36888c),
      '文档' => const Color(0xff31926f),
      _ => n.accent
    };
    Widget fallback() => ColoredBox(
        color: tint.withValues(alpha: .12),
        child:
            Center(child: Icon(symbol(e), size: large ? 36 : 21, color: tint)));
    if (pictures.contains(e.ext) && !e.remote) {
      return Image.file(File(e.path),
          fit: BoxFit.cover,
          cacheWidth: large ? 360 : 92,
          errorBuilder: (_, __, ___) => fallback());
    }
    final poster = lib.meta[e.path]?['poster'];
    if (large && poster != null) {
      return Image.file(File(poster),
          fit: BoxFit.cover,
          cacheWidth: 340,
          errorBuilder: (_, __, ___) => fallback());
    }
    return fallback();
  }

  void toggle(Entry e) => change(() {
        if (!selected.remove(e.path)) selected.add(e.path);
      });
  Widget item(Entry e, bool selecting) {
    final busy = activity != null || lib.working;
    final checked = selected.contains(e.path);
    final meta = lib.meta[e.path];
    final subtitle = [
      if (tab == 6) changes[e.name],
      if (meta?['verified']?['key'] == e.key) '副本已核验',
      if (e.remote) '备份 · ${e.source}' else e.album,
      day(lib.dateOf(e)),
      bytes(e.size).replaceAll(' ', '\u00a0'),
      if (meta?['tags'] != null) meta['tags'],
      if (meta?['offline'] != null) '已离线'
    ].join('  ·  ');
    final icon = IconButton(
        tooltip: '更多操作',
        onPressed: busy ? null : () => run(() => actions([e])),
        icon: const Icon(Icons.more_horiz));
    void open() => selecting
        ? toggle(e)
        : unawaited(run(() => preview(e), label: '正在准备预览…'));
    if (tiles) {
      return Card(
          color: checked
              ? NeuTheme.of(context).accent.withValues(alpha: .12)
              : null,
          shape: checked
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side:
                      BorderSide(color: NeuTheme.of(context).accent, width: 2))
              : null,
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: InkWell(
              onTap: busy ? null : open,
              onLongPress: busy ? null : () => toggle(e),
              child: Column(children: [
                Expanded(
                    child: Stack(fit: StackFit.expand, children: [
                  thumb(e, large: true),
                  Positioned(
                      left: 5,
                      top: 5,
                      child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: IconButton(
                              tooltip: '选择 ${e.title}',
                              onPressed: () => toggle(e),
                              icon: Icon(
                                  checked
                                      ? Icons.check_circle
                                      : Icons.circle_outlined,
                                  color: Colors.white,
                                  size: 20)))),
                  if (meta?['star'] == true)
                    const Positioned(
                        right: 9,
                        top: 10,
                        child: Material(
                            color: Colors.black87,
                            shape: CircleBorder(),
                            child: Padding(
                                padding: EdgeInsets.all(3),
                                child: Icon(Icons.star,
                                    color: Colors.amber,
                                    semanticLabel: '已收藏'))))
                ])),
                Row(children: [
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(meta?['title'] ?? e.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
                  icon
                ]),
                Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 8, 8),
                    child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall)))
              ])));
    }
    if (columns) {
      final n = NeuTheme.of(context);
      Widget cell(String s, int flex) => Expanded(
          flex: flex,
          child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(s,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall)));
      return Material(
          color: checked ? n.accent.withValues(alpha: .10) : Colors.transparent,
          shape: RoundedRectangleBorder(
              side: BorderSide(
                  color: checked ? n.accent : n.hairlineBorder,
                  width: checked ? 1.5 : .5),
              borderRadius: BorderRadius.circular(8)),
          child: InkWell(
              onTap: busy ? null : open,
              onLongPress: busy ? null : () => toggle(e),
              child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(children: [
                    Checkbox(value: checked, onChanged: (_) => toggle(e)),
                    ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox.square(dimension: 38, child: thumb(e))),
                    const SizedBox(width: 12),
                    Expanded(
                        flex: 5,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  '${meta?["star"] == true ? "★ " : ""}${meta?["title"] ?? e.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              Text(
                                  [
                                    if (tab == 6) changes[e.name],
                                    if (meta?['verified']?['key'] == e.key)
                                      '副本已核验',
                                    e.album,
                                    meta?['tags'],
                                    if (meta?['offline'] != null) '离线可用'
                                  ].whereType<String>().join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall)
                            ])),
                    cell(e.remote ? e.source : '本机', 3),
                    cell(day(lib.dateOf(e)), 2),
                    cell(bytes(e.size), 2),
                    icon
                  ]))));
    }
    return ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: busy ? null : open,
        onLongPress: busy ? null : () => toggle(e),
        selected: checked,
        leading: Row(mainAxisSize: MainAxisSize.min, children: [
          if (!compact || selecting)
            Checkbox(value: checked, onChanged: (_) => toggle(e)),
          ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: SizedBox.square(dimension: 36, child: thumb(e)))
        ]),
        title: Text('${meta?['star'] == true ? '★ ' : ''}${e.title}',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: icon);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 900;
        final n = NeuTheme.of(context);
        final list = browser ? visible : <Entry>[];
        final selecting = list.any((e) => selected.contains(e.path));
        if (tab == 10) return CloudScreen(bridge: bridge);
        return Scaffold(
            appBar: AppBar(title: Text(title), actions: [
              if ((lib.working || activity != null) &&
                  ModalRoute.isCurrentOf(context) != false)
                const SizedBox.square(
                    dimension: 17,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              IconButton(
                  tooltip: '刷新目录',
                  onPressed: lib.working ? null : () => run(lib.refresh),
                  icon: const Icon(Icons.refresh)),
              if (!wide)
                PopupMenuButton<int>(
                    icon: const Icon(Icons.apps_rounded),
                    tooltip: '全部应用',
                    onSelected: jump,
                    itemBuilder: (_) => [
                          for (final (i, k) in sections.keys.indexed)
                            CheckedPopupMenuItem(
                                checked: tab == i,
                                value: i,
                                child: Row(children: [
                                  Icon(sections[k], size: 18),
                                  const SizedBox(width: 12),
                                  Text(k)
                                ]))
                        ]),
            ]),
            body: SafeArea(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  if (wide)
                    Material(
                        color: n.chromeSurface,
                        child: SizedBox(
                            width: NeuTokens.railWidth,
                            child: ListView(
                                padding: const EdgeInsets.all(12),
                                children: [
                                  for (final (i, k) in sections.keys.indexed)
                                    ListTile(
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10)),
                                        leading: Icon(sections[k], size: 19),
                                        title: Text(k),
                                        selected: i == tab,
                                        selectedColor: n.accent,
                                        selectedTileColor:
                                            n.accent.withValues(alpha: .10),
                                        onTap: () => jump(i))
                                ]))),
                  if (wide) const VerticalDivider(width: 1),
                  Expanded(
                      child: Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: wide ? 28 : 14),
                          child: NeuPageContainer(
                              maxWidth: 1360,
                              child: CustomScrollView(
                                  controller: scroll,
                                  slivers: [
                                    SliverToBoxAdapter(
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                          const SizedBox(height: 14),
                                          if (lib.problem != null)
                                            WorkspaceStatusBanner(
                                                message: lib.problem!,
                                                tone: NeuStatusTone.warning),
                                          if (!lib.loaded && lib.working)
                                            const NeuSkeletonCard(),
                                          if (activity != null)
                                            Padding(
                                                padding:
                                                    const EdgeInsets.all(10),
                                                child: Text(activity!)),
                                          if (lib.issues.isNotEmpty)
                                            ExpansionTile(
                                                title: Text(
                                                    '${lib.issues.length} 个来源暂时无法读取'),
                                                children: [
                                                  for (final err in lib.issues)
                                                    ListTile(title: Text(err))
                                                ]),
                                          if (lib.loaded) ...[
                                            if (browser)
                                              ...controls(list)
                                            else if (tab == 1)
                                              TvPanel(
                                                  library: lib,
                                                  onAdd: () => run(addFolder),
                                                  selection: tvSelection)
                                            else if (tab == 3)
                                              Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 22,
                                                      vertical: 52),
                                                  child: Column(children: [
                                                    Icon(Icons.manage_search,
                                                        size: 52,
                                                        color: n.accent),
                                                    const SizedBox(height: 18),
                                                    Text('AI 检索已延期',
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .headlineSmall),
                                                    const SizedBox(height: 12),
                                                    const Text(
                                                        '暂不进行模型推理、语义索引或资料问答。仍可在文件中心按文件名、标签和已索引的文字查找。',
                                                        textAlign:
                                                            TextAlign.center),
                                                    const SizedBox(height: 20),
                                                    FilledButton(
                                                        onPressed: () =>
                                                            jump(0),
                                                        child: const Text(
                                                            '前往文件中心'))
                                                  ]))
                                            else if (tab == 12)
                                              PeerLinkPanel(
                                                  bridge: bridge,
                                                  link: lib.peerLink)
                                            else if (tab == 11)
                                              PluginPanel(
                                                  library: lib,
                                                  entries: pluginSelection)
                                            else
                                              ...tools(),
                                            if (browser &&
                                                list.isEmpty &&
                                                !lib.working)
                                              Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 44),
                                                  child: Column(children: [
                                                    Icon(sections[title],
                                                        size: 48,
                                                        color: n.accent),
                                                    const SizedBox(height: 14),
                                                    Text(
                                                        tab == 6
                                                            ? '请选择两个版本进行对比'
                                                            : lib.files.isEmpty
                                                                ? '添加资料文件夹，或连接已有备份'
                                                                : '当前条件下没有文件',
                                                        textAlign:
                                                            TextAlign.center),
                                                    if (tab != 6)
                                                      const Padding(
                                                          padding:
                                                              EdgeInsets.all(
                                                                  10),
                                                          child: Text(
                                                              '本机目录只在当前设备收录。备份文件在打开时取回。',
                                                              textAlign:
                                                                  TextAlign
                                                                      .center))
                                                  ]))
                                          ]
                                        ])),
                                    if (browser && tiles)
                                      SliverGrid.builder(
                                          itemCount: list.length,
                                          gridDelegate:
                                              SliverGridDelegateWithMaxCrossAxisExtent(
                                                  maxCrossAxisExtent:
                                                      tab == 2 ? 205 : 225,
                                                  mainAxisExtent:
                                                      tab == 2 ? 280 : 232,
                                                  crossAxisSpacing: 12,
                                                  mainAxisSpacing: 12),
                                          itemBuilder: (_, i) =>
                                              item(list[i], selecting))
                                    else if (browser)
                                      SliverList.builder(
                                          itemCount: list.length,
                                          itemBuilder: (_, i) =>
                                              item(list[i], selecting)),
                                    const SliverToBoxAdapter(
                                        child: SizedBox(height: 52))
                                  ]))))
                ])));
      });
}

class _LibraryField extends StatefulWidget {
  const _LibraryField(
      {required this.label, required this.initial, required this.changed});
  final String label, initial;
  final ValueChanged<String> changed;
  @override
  State<_LibraryField> createState() => _LibraryFieldState();
}

class _LibraryFieldState extends State<_LibraryField> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NeuInsetField(
      controller: controller,
      label: widget.label,
      obscureText: widget.label.contains('密码'),
      onChanged: widget.changed);
}
