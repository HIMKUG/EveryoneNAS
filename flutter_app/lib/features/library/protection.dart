part of 'library_screen.dart';

extension _Protection on _LibraryScreenState {
  Future<void> diskProbe() async {
    final dir =
        await bridge.pickDirectory(description: '选择要测量的目录（临时写入 16 MiB）');
    if (dir == null) return;
    final temp = await uniqueFile(dir, '.everyone-${token(5)}.part');
    try {
      final random = Random();
      final block = Uint8List.fromList(
          List.generate(1024 * 1024, (_) => random.nextInt(256)));
      final time = Stopwatch()..start();
      final writer = await temp.open(mode: FileMode.write);
      try {
        for (int i = 0; i < 16; i++) {
          await writer.writeFrom(block);
        }
        await writer.flush();
      } finally {
        await writer.close();
      }
      final write =
          (16000000 / max(1, time.elapsedMicroseconds)).toStringAsFixed(1);
      time.reset();
      await temp.openRead().drain<void>();
      final read =
          (16000000 / max(1, time.elapsedMicroseconds)).toStringAsFixed(1);
      report('16 MiB 临时文件 · 写入 $write MiB/s · 回读 $read MiB/s。结果包含系统缓存。');
    } finally {
      await temp.delete();
    }
  }

  Future<void> hold() async {
    final snapshots = await bridge.listSnapshots();
    if (snapshots.isEmpty) throw StateError('请在保存快照的设备上设置保护期');
    final holds = await bridge.snapshotHolds();
    String until(int value) =>
        day(DateTime.fromMillisecondsSinceEpoch(value * 1000));
    final labels = [
      for (final (i, s) in snapshots.indexed)
        '${i + 1} · ${snapName(s)}${holds.containsKey(s.snapshotId) ? " · 已保护至 ${until(holds[s.snapshotId]!)}" : ""}'
    ];
    final item = await choose('设置保护期', labels);
    if (item == null) return;
    final settings = await form('保护快照', {'自今天起保留天数': '30'},
        note: '$item\n生效后应用的自动清理将跳过这份快照。期限只能延长。该功能无法阻止管理员直接删除底层存储。',
        ok: '确认保护');
    if (settings == null) return;
    final days = int.tryParse(settings.first) ?? 0;
    if (days < 1 || days > 3650) throw const FormatException('请输入 1 至 3650 天');
    final id = snapshots[labels.indexOf(item)].snapshotId;
    final dates = await bridge.snapshotHolds(id: id, days: days);
    final text = '快照 $id 已保护至 ${until(dates[id]!)}';
    lib.record(text);
    await lib.save();
    report(text);
  }

  Future<void> weekly() async {
    final since = DateTime.now().subtract(const Duration(days: 7));
    final snapshots = lib.snapshots
        .where((s) =>
            (int.tryParse(s.createdAt) ?? 0) * 1000 >=
            since.millisecondsSinceEpoch)
        .toList();
    final jobs = lib.jobs
        .where((j) =>
            j['last'] != null && DateTime.parse(j['last']).isAfter(since))
        .length;
    final summary = [
      '最近七天 · ${day(since)} 至 ${day(DateTime.now())}',
      '可见快照 ${snapshots.length} 份，涉及 ${snapshots.map((v) => v.deviceId).toSet().length} 台设备。',
      '完成过的同步或下载任务 $jobs 个，当前等待重试 ${lib.jobs.where((j) => (j["failures"] ?? 0) > 0).length} 个。',
      '已记录活动 ${lib.journal.where((s) => s.compareTo(day(since)) >= 0).length} 条。',
      for (final v in lib.volumes)
        '${v.name} · ${bytes(v.usedBytes)} / ${bytes(v.quotaBytes)}${v.usageRatio > .9 ? " · 空间不足" : ""}',
      '摘要按已加载数据生成，远端快照最多读取 200 条。'
    ].join('\n\n');
    if (await confirm('存储与备份周报', summary, ok: '复制摘要')) {
      await Clipboard.setData(ClipboardData(text: summary));
      report('已复制周报摘要');
    }
  }

  Future<void> photoCheck(List<Entry> visible) async {
    final chosen = visible
        .where(
            (e) => !e.remote && (selected.isEmpty || selected.contains(e.path)))
        .toList();
    if (chosen.isEmpty) throw StateError('请先选择本机照片或视频');
    final dir = await bridge.pickDirectory(description: '选择独立备份盘上的照片副本目录');
    if (dir == null) return;
    final copyRoot = await Directory(dir).resolveSymbolicLinks();
    if (chosen.any((e) =>
        p.isWithin(e.root, copyRoot) ||
        p.isWithin(copyRoot, e.root) ||
        p.equals(e.root, copyRoot))) {
      throw StateError('副本目录与源相册不能重叠');
    }
    final peers = await bridge.listGroupRules();
    final mirrored = [
      for (final g in peers)
        if (g.rule.enabled) ...[
          g.rule.sourceRoot,
          ...g.bindings
              .where((b) => b.enabled)
              .map((b) => b.targetRoot)
              .whereType<String>()
        ],
      for (final job in lib.jobs)
        if (job['both'] == true) ...[
          job['source'] as String,
          job['target'] as String
        ]
    ];
    if (mirrored.any((m) =>
        m.isNotEmpty &&
        (p.equals(m, copyRoot) ||
            p.isWithin(m, copyRoot) ||
            p.isWithin(copyRoot, m)))) {
      throw StateError('该目录可能跟随镜像变化，不能作为独立备份');
    }
    final copyMap = <String, List<Entry>>{};
    final verified = <Entry>[];
    await run(() async {
      for (final item in await scan(copyRoot)) {
        copyMap.putIfAbsent('${item.title}/${item.size}', () => []).add(item);
      }
      for (final (i, e) in chosen.indexed) {
        if (!mounted) return;
        change(() => activity = '正在比对内容 · ${i + 1} / ${chosen.length}');
        final possible = copyMap['${e.title}/${e.size}'] ?? [];
        for (final c in possible) {
          if (await FileSystemEntity.identical(c.path, e.path)) continue;
          final hash = await digest((await e.checked()).path);
          if (hash == await digest((await c.checked()).path)) {
            lib.details(e)['verified'] = {
              'hash': hash,
              'copy': c.path,
              'root': copyRoot,
              'at': day(DateTime.now()),
              'key': e.key
            };
            verified.add(e);
            break;
          }
        }
      }
      await lib.save();
      if (verified.isEmpty) {
        report('没有找到文件名、大小和 SHA-256 全部一致的副本，未移动任何文件。');
        return;
      }
      final size = verified.fold<int>(0, (n, e) => n + e.size);
      final review = await choose(
          '已验证 ${verified.length} / ${chosen.length} 项', ['只标记核验结果', '选中已验证项'],
          note:
              '备份位置 $copyRoot\n合计 ${bytes(size)}。文件相同不能证明使用了不同物理磁盘。选中后可用「操作 → 移入回收站」，清理时会再次比对。');
      if (review == '选中已验证项') {
        change(() {
          selected
            ..clear()
            ..addAll(verified.map((e) => e.path));
        });
      }
    }, label: '核对独立副本');
  }

  Future<void> trashAction(String path) async {
    final record = lib.trash[path];
    final copy = record['verified'] as Json?;
    final mode = await choose('回收站', ['恢复到原位置', if (copy != null) '复核副本并释放空间'],
        note: record['original']);
    if (mode == null) return;
    if (mode == '恢复到原位置') {
      await lib.undo(path);
      await lib.refresh();
      return;
    }
    if (copy == null) return;
    if (!await confirm('永久移除此回收站副本？',
        '${record['original']}\n保留已核验副本 ${copy['copy']}。永久移除无法撤销，请确认备份位置独立且不会跟随同步删除。', danger: true,
        ok: '复核后移除')) {
      return;
    }
    await lib.purgeVerified(path);
    report('已移除回收站副本。实际可用空间以系统显示为准。');
  }

  Future<void> health() async {
    const script = r'''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
  $d=$_
  $s=Get-StorageReliabilityCounter -PhysicalDisk $d -ErrorAction SilentlyContinue
  [pscustomobject]@{disk=$d.FriendlyName;health=[string]$d.HealthStatus;temp=$s.Temperature;hours=$s.PowerOnHours;read=$s.ReadErrorsUncorrected;write=$s.WriteErrorsUncorrected}
} | ConvertTo-Json -Compress
''';
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final exe =
        p.join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
    final raw = await convert('本机存储', exe, [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      script
    ]);
    if (raw.trim().isEmpty) throw StateError('当前系统没有返回磁盘状态');
    final data = jsonDecode(raw);
    String value(Object? v) => v?.toString() ?? '未报告';
    final lines = [
      for (final d in (data is List ? data : [data]))
        '${d['disk']} · ${value(d['health'])}\n温度 ${value(d['temp'])} °C  ·  通电 ${value(d['hours'])} 小时\n不可纠正读写错误 ${value(d['read'])} / ${value(d['write'])}'
    ];
    await form('物理磁盘健康', {}, note: lines.join('\n\n'));
  }

  Future<void> migrate(bool save) async {
    if (save) {
      final dir = await bridge.pickDirectory(description: '导出目录和任务设置');
      if (dir == null) return;
      final file = await uniqueFile(
          dir, 'EveryoneNAS-config-${day(DateTime.now())}.json');
      await atomicJson(file, {
        'format': 'EveryoneNAS/Library/1',
        'roots': lib.roots,
        'tasks': [
          for (final j in lib.jobs)
            if (j['source'] != null)
              {
                for (final k in [
                  'source',
                  'target',
                  'name',
                  'interval',
                  'both',
                  'organize',
                  'media',
                  'filter'
                ])
                  k: j[k]
              }
        ]
      });
      report('配置已导出，不含密钥、密码和文件内容 · ${file.path}');
      return;
    }
    final name = await bridge.pickFile(title: '选择文件中心配置');
    if (name == null) return;
    final file = File(name);
    if (await file.length() > 1048576) throw const FormatException('配置文件过大');
    final cfg = jsonDecode(await file.readAsString());
    if (cfg['format'] != 'EveryoneNAS/Library/1') {
      throw const FormatException('不支持的配置文件');
    }
    final tasks = (cfg['tasks'] as List).cast<Json>();
    final roots = (cfg['roots'] as List).cast<String>();
    if (!await confirm('核对要迁入的配置',
        '将收录可用的本机目录，任务默认暂停。请仅导入自己导出的文件。\n${roots.join("\n")}\n${tasks.map((t) => "${t['source']} → ${t['target']}").join("\n")}')) {
      return;
    }
    for (final root in roots) {
      if (p.isAbsolute(root) && await Directory(root).exists()) {
        await lib.add(root);
      }
    }
    for (final t in tasks) {
      if (t['source'] is! String ||
          t['target'] is! String ||
          t['name'] is! String ||
          !p.isAbsolute(t['source']) ||
          !p.isAbsolute(t['target']) ||
          t['interval'] is! int ||
          t['interval'] < 0 ||
          t['filter'] is! String) {
        continue;
      }
      if (lib.jobs.any(
          (j) => j['source'] == t['source'] && j['target'] == t['target'])) {
        continue;
      }
      await lib.enqueue({
        for (final k in [
          'source',
          'target',
          'name',
          'interval',
          'both',
          'organize',
          'media',
          'filter'
        ])
          k: t[k],
        'paused': true,
        'status': '待核对目录'
      });
    }
    await lib.save();
    await lib.refresh();
    report('配置已迁入，请核对任务中的来源和目标');
  }
}
