part of 'library_screen.dart';

extension _FileActions on _LibraryScreenState {
  List<Widget> controls(List<Entry> list) {
    final visibleSelection =
        list.where((e) => selected.contains(e.path)).toList();
    final scopes = lib.files.map((e) => e.remote ? e.source : e.root).toSet();
    final labels = tab == 6
        ? ['全部', '新增', '修改', '重命名', '删除']
        : tab == 1
            ? ['全部', '收藏', '往年今日', '带坐标', '原片', '图片', '视频']
            : tab == 2
                ? ['全部', '收藏', '最近', '视频', '音乐', '阅读']
                : ['全部', '最近', '收藏', '离线', '图片', '视频', '音乐', '文档', '阅读', '大文件'];

    final buttons = <Widget>[
      if (tab == 6) ...[
        action('选择版本对比', Icons.difference_outlined, compare, primary: true),
        action('抽样恢复校验', Icons.fact_check_outlined, drill),
        action('本机快照保护', Icons.lock_clock_outlined, hold),
      ] else ...[
        action('收录文件夹', Icons.create_new_folder_outlined, addFolder,
            primary: true),
        if (tab == 0) ...[
          action('浏览目录', Icons.account_tree_outlined, browse),
          action('检测重复', Icons.copy_all_outlined, () => duplicates(false)),
          action('离线副本', Icons.offline_pin_outlined, offline),
          action('核验数据集', Icons.fact_check_outlined, checkDataset),
          action('相机备份', Icons.add_a_photo_outlined, camera),
          action(
              '核验备份副本',
              Icons.verified_outlined,
              () => photoCheck(list
                  .where(
                      (e) => pictures.contains(e.ext) || videos.contains(e.ext))
                  .toList())),
          action('文字索引', Icons.text_snippet_outlined, () => analyze(list)),
          action('清除索引', Icons.clear_all, () async {
            if (await confirm('清除本机索引', '删除本机已提取的文字、图像分析记录及缓存的描述，不影响原文件。',
                danger: true)) {
              lib.indexes.clear();
              await lib.save();
            }
          }),
        ],
        if (tab == 2) ...[
          action('电视与投屏', Icons.cast, () async {
            tvSelection = visibleSelection.isEmpty
                ? null
                : list.where((e) => selected.contains(e.path)).toList();
            jump(1);
          }),
          action('系列 / 歌单', Icons.library_music_outlined, group),
          action('匹配本地海报', Icons.movie_outlined, matchPosters),
          action(
              '连续播放',
              Icons.play_circle,
              () => player(list
                  .where((e) => !e.remote && {'视频', '音乐'}.contains(e.category))
                  .take(100)
                  .toList())),
        ],
      ]
    ];
    return [
      if (compact || buttons.length > 5)
        bar([
          ...buttons.take(compact ? 1 : 3),
          OutlinedButton.icon(
              onPressed: () async {
                await showModalBottomSheet<void>(
                    context: context,
                    builder: (c) => SafeArea(
                        child: SingleChildScrollView(
                            child: Padding(
                                padding: const EdgeInsets.all(18),
                                child:
                                    Wrap(spacing: 8, runSpacing: 8, children: [
                                  for (final item
                                      in buttons.skip(compact ? 1 : 3))
                                    if (item is OutlinedButton)
                                      OutlinedButton(
                                          onPressed: item.onPressed == null
                                              ? null
                                              : () {
                                                  Navigator.pop(c);
                                                  item.onPressed?.call();
                                                },
                                          child: item.child)
                                ])))));
              },
              icon: const Icon(Icons.more_horiz, size: 18),
              label: const Text('更多工具'))
        ])
      else
        bar(buttons),
      NeuInsetField(
          controller: query,
          onChanged: (_) => change(() {}),
          prefixIcon: Icons.search,
          hint: '文件、标签、日期或正文',
          suffixWidget: query.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空搜索',
                  icon: const Icon(Icons.clear),
                  onPressed: () => change(query.clear))),
      const SizedBox(height: 12),
      SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: bar([
            for (final v in labels)
              WorkspaceFilterChip(
                  label: v,
                  selected: filter == v,
                  onTap: () => change(() => filter = v)),
            if (!labels.contains(filter))
              InputChip(
                  label: Text(filter),
                  onDeleted: () => change(() => filter = '全部')),
          ])),
      bar([
        Text('${list.length} 项',
            style: Theme.of(context).textTheme.titleMedium),
        TextButton.icon(
            icon: const Icon(Icons.devices, size: 17),
            label: Text(scope.isEmpty ? '所有来源' : p.basename(scope),
                overflow: TextOverflow.ellipsis),
            onPressed: () async {
              final s = await choose('来源设备或目录', {'所有来源', ...scopes});
              if (s != null) change(() => scope = s == '所有来源' ? '' : s);
            }),
        if (filter == '最近')
          const Text('按最近打开排序')
        else
          WorkspaceActionTrigger<String>(
              value: sort,
              label: sort == '名称' ? '名称 ↑' : '$sort ↓',
              tooltip: '排序',
              choices: const [
                WorkspaceMenuChoice(value: '名称', label: '名称 ↑'),
                WorkspaceMenuChoice(value: '时间', label: '时间 ↓'),
                WorkspaceMenuChoice(value: '大小', label: '大小 ↓'),
              ],
              onSelected: (v) => change(() => sort = v)),
        if (tab != 1 && tab != 2)
          IconButton(
              tooltip: '切换视图',
              onPressed: () => change(() => grid = !grid),
              icon: Icon(grid ? Icons.view_list_outlined : Icons.grid_view)),
        if (list.isNotEmpty)
          IconButton(
              tooltip: visibleSelection.isEmpty ? '全选' : '取消选择',
              onPressed: () => change(() {
                    if (visibleSelection.isEmpty) {
                      selected.addAll(list.map((e) => e.path));
                    } else {
                      selected.removeAll(visibleSelection.map((e) => e.path));
                    }
                  }),
              icon: Icon(
                  visibleSelection.isEmpty ? Icons.select_all : Icons.deselect,
                  size: 20)),
        if (visibleSelection.isNotEmpty)
          action('操作 ${visibleSelection.length} 项', Icons.more_horiz,
              () => actions(visibleSelection),
              primary: true),
        if (folder.isNotEmpty || album.isNotEmpty)
          InputChip(
              label: Text(album.isEmpty ? p.basename(folder) : album),
              onDeleted: () => change(() => folder = album = '')),
      ]),
      if (columns && !tiles && list.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(left: 98, right: 48, bottom: 6),
            child: DefaultTextStyle(
                style: Theme.of(context).textTheme.bodySmall!,
                child: const Row(children: [
                  Expanded(flex: 5, child: Text('文件名称')),
                  Expanded(flex: 3, child: Text('来源设备')),
                  Expanded(flex: 2, child: Text('日期')),
                  Expanded(flex: 2, child: Text('大小'))
                ]))),
    ];
  }

  Future<void> addFolder() async {
    final dir = await bridge.pickDirectory(description: '选择本机、外接盘或已挂载的网络文件夹');
    if (dir == null) return;
    await lib.add(dir);
    await lib.refresh();
    change(() {
      scope = '';
      folder = album = '';
      query.clear();
      filter = '全部';
    });
  }

  Future<void> browse() async {
    if (lib.roots.isEmpty) return addFolder();
    var root = await choose('资料目录', lib.roots);
    if (root == null) return;
    while (mounted) {
      final here = root!;
      final sub = await Directory(here)
          .list(followLinks: false)
          .where((e) =>
              e is Directory && !p.basename(e.path).startsWith('.everyone-'))
          .map((e) => p.basename(e.path))
          .toList();
      final selected = await choose(here,
          ['打开此目录', '＋ 新建文件夹', if (!lib.roots.contains(here)) '↑ 上一级', ...sub]);
      if (selected == null) return;
      if (selected == '打开此目录') {
        change(() {
          folder = here;
          scope = '';
        });
        return;
      }
      if (selected == '＋ 新建文件夹') {
        final values = await form('新建文件夹', {'名称': '新建文件夹'});
        if (values != null) {
          await Directory(p.join(here, leaf(values.first))).create();
        }
      } else {
        root = selected == '↑ 上一级'
            ? p.dirname(here)
            : p.join(here, leaf(selected));
      }
    }
  }

  Future<void> offline() async {
    final path = p.join(lib.home!.path, 'offline');
    if (!await Directory(path).exists()) {
      report('打开快照文件后可离线查看');
      return;
    }
    final all = await scan(path);
    final choice = await choose('离线副本', all.map((v) => v.name));
    if (choice != null) await preview(all.firstWhere((e) => e.name == choice));
  }

  Future<void> group() async {
    final all = lib.files.where((e) => tab == 1
        ? pictures.contains(e.ext) || videos.contains(e.ext)
        : {'视频', '音乐', '阅读'}.contains(e.category));
    final choice = await choose(tab == 1 ? '按原相册浏览' : '按系列或目录浏览', {
      for (final e in all) e.album,
      if (tab == 2)
        for (final e in all) e.series
    });
    if (choice != null) change(() => album = choice);
  }

  Future<void> preview(Entry entry) async {
    final e = await lib.materialize(entry);
    final f = await e.checked();
    lib.details(entry)['recent'] = DateTime.now().millisecondsSinceEpoch;
    await lib.save();
    if (!mounted) return;
    if (videos.contains(e.ext) || sounds.contains(e.ext) || e.ext == 'pdf') {
      final sub =
          lib.files.where((v) => !v.remote && subtitleLanguage(e, v) != null);
      return player([e, ...sub]);
    }
    Widget body;
    if (pictures.contains(e.ext)) {
      body = InteractiveViewer(
          maxScale: 8,
          child: Image.file(f,
              cacheWidth: 2200,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const Center(child: Text('当前设备不能解码此图，可保存原片'))));
    } else if (e.ext == 'cbz') {
      if (e.size > 128 * 1024 * 1024) {
        throw const FormatException('漫画文件超过 128 MB');
      }
      final data = await Isolate.run(() {
        final zip = ZipDecoder().decodeBytes(f.readAsBytesSync());
        final images = zip.files
            .where((v) => pictures.contains(
                p.extension(v.name).toLowerCase().replaceFirst('.', '')))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
        if (images.fold<int>(0, (n, i) => n + i.size) > 192 * 1024 * 1024) {
          throw const FormatException('漫画解压体积过大');
        }
        return images.map((i) => i.content).toList();
      });
      if (data.isEmpty) throw const FormatException('漫画中没有可预览的图片');
      body = _ComicReader(data);
    } else if (readable.contains(e.ext) ||
        {'epub', 'docx', 'xlsx', 'pptx'}.contains(e.ext)) {
      final text = await readDocument(e);
      body = SingleChildScrollView(
          child: SelectableText(text.isEmpty ? '无可提取文本' : text,
              style: const TextStyle(height: 1.85)));
    } else {
      body = SelectableText(
          '${entry.name}\n${bytes(e.size)}\n${e.date}\n${e.path}');
    }
    if (!mounted) return;
    final next = await showNeuDialog<bool>(
        context: context,
        builder: (c) => NeuDialog(
              title: e.title,
              maxWidth: 900,
              actions: [
                NeuButton(
                    label: '更多操作', onPressed: () => Navigator.pop(c, true)),
                NeuButton(label: '关闭', onPressed: () => Navigator.pop(c)),
              ],
              child: SizedBox(
                  width: double.infinity,
                  height: min(580.0, MediaQuery.sizeOf(c).height * .60),
                  child: body),
            ));
    if (next == true && mounted) {
      change(() => activity = null);
      await actions([entry]);
    }
  }

  Future<void> player(List<Entry> items) async {
    if (items.isEmpty) throw StateError('没有可直接播放的本机文件');
    final url = items.first.ext == 'pdf'
        ? await lib.portal.open(Grant(items.first.title, items,
            DateTime.now().add(const Duration(hours: 8)), 1,
            local: true))
        : await lib.television.localPlayer(items);
    try {
      await native.invokeMethod<void>('openViewer', url);
    } catch (_) {
      report('在本机浏览器打开 $url');
    }
  }

  Future<void> actions(List<Entry> entries) async {
    if (entries.isEmpty) {
      change(selected.clear);
      return;
    }
    final first = entries.first;
    final one = entries.length == 1;
    final details = lib.details(first);
    final local = entries.every((v) => !v.remote);
    final a = await choose(one ? first.title : '已选择 ${entries.length} 项', [
      if (one) '文件信息',
      details['star'] == true ? '取消收藏' : '收藏',
      '标签与批注',
      '发送到设备',
      if (local &&
          entries.any((e) => videos.contains(e.ext) || sounds.contains(e.ext)))
        '投到电视',
      if (local) '授权插件',
      '家庭分享',
      if (members.isNotEmpty) '授权家庭成员',
      '只读 API 与 WebDAV',
      '复制到…',
      if (!local) '离线保存',
      if (one && details['offline'] != null) '释放离线副本',
      if (local) ...[
        if (one) '重命名',
        '移动到…',
        '移入回收站',
        '生成数据集清单',
        if (one) first.ext == 'enas' ? '解密取回' : '加密导出',
        if (one && pictures.contains(first.ext)) '照片信息',
        if (one && videos.contains(first.ext)) ...[
          '匹配剧集资料',
          '生成封面',
          '转为 MP4',
          '生成剪辑代理'
        ],
        if (one && {'视频', '音乐'}.contains(first.category)) '编辑媒体信息',
        if (one && pictures.contains(first.ext)) '转换为 JPEG',
      ],
    ]);
    if (a == null) return;
    await run(() async {
      switch (a) {
        case '投到电视':
          if (lib.television.server != null) {
            if (!await confirm('更换播放清单？', '正在使用的电视连接将断开。')) return;
            await lib.television.close();
          }
          tvSelection = List.of(entries);
          jump(1);
          return;
        case '授权插件':
          pluginSelection = List.of(entries);
          jump(11);
          return;
        case '文件信息':
        case '照片信息':
          if (a == '照片信息') {
            lib.indexes[first.key] = {
              ...?lib.indexes[first.key] as Json?,
              ...await photoFacts(first)
            };
          }
          final data = lib.indexes[first.key];
          await form(first.title, {},
              note: [
                first.remote ? '${first.source} · ${first.name}' : first.path,
                bytes(first.size),
                lib.dateOf(first).toString(),
                if (data?['resolution'] != null) data['resolution'],
                if (data?['lat'] != null) '坐标 ${data['lat']}, ${data['lon']}',
                details['note'],
                details['summary'],
                details['credit'],
              ].whereType<String>().join('\n'));
        case '收藏':
        case '取消收藏':
          for (final e in entries) {
            lib.details(e)['star'] = a == '收藏';
          }
        case '标签与批注':
        case '编辑媒体信息':
          final input = await form(a, {
            '标签（空格分隔）': details['tags'] ?? '',
            '说明 / 时间码批注': details['note'] ?? '',
            if (a == '编辑媒体信息') '标题': details['title'] ?? first.series
          });
          if (input == null) return;
          for (final e in entries) {
            lib.details(e).addAll({
              'tags': input[0],
              'note': input[1],
              if (input.length > 2) 'title': input[2]
            });
          }
        case '离线保存':
          for (final e in entries) {
            await lib.materialize(e);
          }
        case '释放离线副本':
          await lib.release(first);
        case '发送到设备':
          final peers = await bridge.refreshPairedPeers();
          final targets = {
            for (final peer in peers)
              '${peer.displayLabel} · ${peer.deviceId}': peer.deviceId
          };
          final dest = await choose('发送到', targets.keys);
          if (dest == null) return;
          for (final e in entries) {
            final file = await lib.materialize(e);
            await file.checked();
            await bridge.enqueueMessageFile(
                targetDeviceIds: [targets[dest]!], filePath: file.path);
          }
          report('已加入传输队列');
        case '家庭分享':
          await share(entries);
        case '匹配剧集资料':
          await tvMetadata(first);
        case '授权家庭成员':
          final user = await choose('选择成员', members.keys);
          if (user != null) await issue(entries, account: user);
        case '只读 API 与 WebDAV':
          await issue(entries, api: true);
        case '重命名':
          final value = await form('重命名', {'文件名': first.title});
          if (value == null) return;
          final dst = p.join(p.dirname(first.path), leaf(value.first));
          if (await FileSystemEntity.type(dst, followLinks: false) !=
              FileSystemEntityType.notFound) {
            throw const FileSystemException('名称已存在');
          }
          await (await first.checked()).rename(dst);
          final oldMeta = lib.meta.remove(first.path);
          if (oldMeta != null) lib.meta[dst] = oldMeta;
        case '移入回收站':
          if (!await confirm(
              '移入回收站？', '将移动 ${entries.length} 个本机原件。同步目录的变化可能传播到其他设备。',
              danger: true, ok: '移入回收站')) {
            return;
          }
          for (final e in entries) {
            await lib.recycle(e);
          }
        default:
          final dest = await bridge.pickDirectory(description: '选择目标目录');
          if (dest == null) return;
          if (a == '生成数据集清单') {
            report('清单已保存到 ${await freeze(entries, dest)}');
            break;
          }
          if (a == '加密导出' || a == '解密取回') {
            final value = await form(
                a, {'密码（至少 10 位）': '', if (a == '加密导出') '再次输入密码': ''},
                note: '使用独立密码，遗失后无法解密。可选择已经挂载的网盘或移动硬盘。');
            if (value == null) return;
            if (value.first != value.last) {
              throw const FormatException('两次密码不一致');
            }
            final out = await encryptedCopy(first, dest, value.first,
                restore: a == '解密取回');
            report('已写入 ${out.path}');
            break;
          }
          if ({'生成封面', '转为 MP4', '生成剪辑代理', '转换为 JPEG'}.contains(a)) {
            await first.checked();
            final picture = a == '生成封面' || a == '转换为 JPEG';
            final out = p.join(
                dest, '${first.series}-${token(4)}.${picture ? "jpg" : "mp4"}');
            await convert(first.path, 'ffmpeg', [
              '-nostdin',
              '-n',
              '-i',
              first.path,
              if (picture) ...[
                '-frames:v',
                '1'
              ] else ...[
                '-c:v',
                'libx264',
                '-c:a',
                'aac',
                '-movflags',
                '+faststart'
              ],
              if (a == '生成剪辑代理') ...['-vf', 'scale=-2:540'],
              out
            ]);
            if (a == '生成封面') details['poster'] = out;
            report(out);
            break;
          }
          for (final e in entries) {
            if (e.remote) {
              await lib.materialize(e, folder: dest);
            } else {
              if (a == '移动到…' && p.equals(p.dirname(e.path), dest)) continue;
              await verifiedCopy(e, dest);
              if (a == '移动到…') await lib.recycle(e);
            }
          }
          report('已保存到 $dest');
      }
      await lib.save();
      change(selected.clear);
      if ({'重命名', '移动到…', '移入回收站', '复制到…'}.contains(a)) await lib.refresh();
    }, label: '$a · ${entries.length} 项');
  }
}

class _ComicReader extends StatefulWidget {
  const _ComicReader(this.pages);
  final List<Uint8List> pages;
  @override
  State<_ComicReader> createState() => _ComicReaderState();
}

class _ComicReaderState extends State<_ComicReader> {
  final controller = PageController();
  int index = 0;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void step(int delta) {
    final target = index + delta;
    if (target >= 0 && target < widget.pages.length) {
      controller.jumpToPage(target);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => step(1),
          },
          child: Focus(
              autofocus: true,
              child: Column(children: [
                Expanded(
                    child: PageView.builder(
                        controller: controller,
                        itemCount: widget.pages.length,
                        onPageChanged: (i) => setState(() => index = i),
                        itemBuilder: (_, i) => InteractiveViewer(
                            child: Image.memory(widget.pages[i],
                                errorBuilder: (_, __, ___) =>
                                    const Center(child: Text('此页无法解码')))))),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                      tooltip: '上一页',
                      onPressed: index == 0 ? null : () => step(-1),
                      icon: const Icon(Icons.chevron_left)),
                  Flexible(
                      child: Text('${index + 1} / ${widget.pages.length}')),
                  IconButton(
                      tooltip: '下一页',
                      onPressed: index + 1 == widget.pages.length
                          ? null
                          : () => step(1),
                      icon: const Icon(Icons.chevron_right)),
                ]),
              ])));
}
