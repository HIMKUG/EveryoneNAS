part of 'library_screen.dart';

extension _LibraryTools on _LibraryScreenState {
  Future<void> checkDataset() async {
    final path = await bridge.pickFile(title: '选择数据集清单');
    if (path == null) return;
    final file = File(path);
    if (await file.length() > 32 * 1024 * 1024) {
      throw const FormatException('清单大于 32 MiB');
    }
    final manifest = jsonDecode(await file.readAsString()) as Json;
    if (manifest['schema'] != 'EveryoneNAS.dataset.v1') {
      throw const FormatException('清单版本不受支持');
    }
    final rows = (manifest['files'] as List).cast<Json>();
    final roots = <String, String>{};
    for (final id in rows.map((r) => r['source_id'] as String).toSet()) {
      final examples = rows
          .where((r) => r['source_id'] == id)
          .take(3)
          .map((r) => r['name'])
          .join('、');
      final root =
          await bridge.pickDirectory(description: '$id 所在目录 · $examples');
      if (root == null) return;
      roots[id] = await Directory(root).resolveSymbolicLinks();
    }
    await run(() async {
      final errors = await verifyManifest(manifest, roots);
      report(
          '核验 ${rows.length} 项，异常 ${errors.length} 项\n${errors.take(15).join("\n")}');
    }, label: '正在核验数据集…');
  }

  Future<void> analyze(List<Entry> list) async {
    final items = list
        .where((e) =>
            !e.remote &&
            (pictures.contains(e.ext) ||
                readable.contains(e.ext) ||
                {'pdf', 'epub', 'docx', 'pptx', 'xlsx'}.contains(e.ext)))
        .toList();
    if (items.isEmpty) throw StateError('当前没有可提取文字的文件');
    if (!await confirm('文字索引 · ${items.length} 项',
        '仅提取文件正文和 OCR 文字，每个文件至多 32,000 字符，明文索引保存在本机。')) {
      return;
    }
    await run(() async {
      int ok = 0, failed = 0;
      String? error;
      for (final e in items) {
        if (!mounted) break;
        try {
          final text = pictures.contains(e.ext)
              ? await recognizeText(e)
              : await readDocument(e);
          await e.checked();
          if (!lib.roots.contains(e.root)) continue;
          lib.indexes[e.key] = {
            'text': text.substring(0, min(text.length, 32000))
          };
          ok++;
        } catch (ex) {
          failed++;
          error = ex.toString();
        }
        change(() => activity = '正在处理 ${ok + failed} / ${items.length}');
      }
      await lib.save();
      report('已索引 $ok 项，失败 $failed 项。${error ?? ""}');
    }, label: '提取文字');
  }

  Future<void> duplicates(bool similar) async {
    await run(() async {
      final seen = <String, String>{};
      final found = <String>{};
      final groups = <int, List<Entry>>{};
      for (final e in lib.files.where((e) => !e.remote)) {
        groups.putIfAbsent(e.size, () => []).add(e);
      }
      if (similar) {
        final photos = <String, String>{};
        for (final e in lib.files) {
          final v = lib.indexes[e.key]?['visual'] as String?;
          if (v == null) continue;
          photos[e.key] = v;
        }
        if (photos.isEmpty) throw StateError('请先进行照片分析');
        found.addAll(await Isolate.run(() => similarKeys(photos)));
      } else {
        for (final e
            in groups.values.where((g) => g.length > 1).expand((g) => g)) {
          if (!mounted) return;
          final hash = await digest((await e.checked()).path);
          if (seen.containsKey(hash)) found.addAll([e.key, seen[hash]!]);
          seen[hash] = e.key;
        }
      }
      change(() {
        matches = found;
        query.clear();
        filter = similar ? '相似图片' : '重复项';
      });
      report(
          '找到 ${found.length} 项。${similar ? "画面相似仅供参考，请逐张核对。" : "仅列出大小与 SHA-256 均相同的本机文件。"}');
    }, label: '正在检查文件');
  }

  Future<void> camera() async {
    final defaultDir = Platform.isAndroid
        ? '/storage/emulated/0/DCIM/Camera'
        : p.join(Platform.environment['USERPROFILE'] ?? '', 'Pictures');
    final use = await Directory(defaultDir).exists()
        ? await choose('照片来源', [defaultDir, '选择其他相册'])
        : '选择其他相册';
    if (use == null) return;
    final dir = use == defaultDir
        ? defaultDir
        : await bridge.pickDirectory(description: '选择相册、截图或微信附件目录');
    if (dir == null) return;
    final pools = lib.volumes;
    final target = pools.length > 1
        ? await choose('备份到', pools.map((v) => v.name))
        : pools.firstOrNull?.name;
    if (pools.isNotEmpty && target == null) return;
    final vault =
        pools.where((v) => v.name == target).firstOrNull?.vaultId ?? 'default';
    final rules = await bridge.listSyncRules();
    final rule = rules.where((v) => p.equals(v.localDir, dir)).firstOrNull;
    if (rule != null) {
      report('此目录已有任务 · ${rule.scheduleLabel}');
      return;
    }
    if (!await confirm('开启相册备份？',
        '$dir → ${target ?? "默认存储池"}\n备份目录内所有现有和新增文件，沿用备份网络和充电策略。原件不会被清理。',
        ok: '开启备份')) {
      return;
    }
    await bridge.upsertSyncRule(
        ruleId: 'photos-${token(9)}', localDir: dir, targetVaultId: vault);
    await lib.add(dir);
    await lib.refresh();
    report('已建立相册备份规则，可在备份页查看进度');
  }

  Future<void> compare() async {
    if (lib.snapshots.length < 2) throw StateError('需要同一来源的两份快照');
    Future<SnapshotSummaryModel?> pick(
        String title, List<SnapshotSummaryModel> list) async {
      final labels = [
        for (final (i, s) in list.indexed) '${i + 1}. ${snapName(s)}'
      ];
      final text = await choose(title, labels);
      return text == null ? null : list[labels.indexOf(text)];
    }

    final b = await pick('选择基准时间（较新）', lib.snapshots);
    if (b == null) return;
    final a = await pick(
        '对比之前的版本',
        lib.snapshots
            .where((s) =>
                s.vaultId == b.vaultId &&
                s.deviceId == b.deviceId &&
                s.ruleId == b.ruleId &&
                s.createdAt.compareTo(b.createdAt) < 0)
            .toList());
    if (a == null) return;
    final left = await lib.index(a), right = await lib.index(b);
    final delta = diff(left, right);
    change(() {
      changes = delta;
      comparison = [
        ...right.where((e) => delta.containsKey(e.name)),
        ...left.where((e) => delta[e.name] == '删除')
      ];
      filter = '全部';
      query.clear();
      selected.clear();
    });
    report(
        '${snapName(a)} → ${snapName(b)}\n${delta.length} 项不同。删除项取自旧版，其余取自新版。');
  }

  Future<void> drill() async {
    if (lib.snapshots.isEmpty) throw StateError('没有可校验的快照');
    final s = lib.snapshots.first;
    final list = await lib.index(s);
    if (list.isEmpty) throw StateError('最新快照为空');
    final checks =
        lib.prefs.putIfAbsent('checks', () => <String, dynamic>{}) as Json;
    final progress =
        checks.putIfAbsent(s.snapshotId, () => <String, dynamic>{}) as Json;
    final completed = progress['count'] as int? ?? 0;
    final next = completed >= list.length ? 0 : completed;
    final total = next == 0 ? 0 : progress['bytes'] as int;
    final e = list[next];
    if (!await confirm('轮换抽检 · ${next + 1} / ${list.length}',
        '将临时取回 ${e.name}（${bytes(e.size)}），按恢复协议校验分块和长度。仅统计本次快照实际检查过的文件。')) {
      return;
    }
    final folder = await Directory.systemTemp.createTemp('enas-check-');
    try {
      final out = await lib.materialize(e, folder: folder.path);
      if (out.size != e.size) throw StateError('抽检失败，长度不一致');
      progress.addAll({'count': next + 1, 'bytes': total + e.size});
      if (checks.length > 100) checks.remove(checks.keys.first);
      final result =
          '当前快照已抽检 ${next + 1} / ${list.length} 项 · ${bytes(total + e.size)} · ${e.name}';
      lib.record(result);
      await lib.save();
      report(result);
    } finally {
      await folder.delete(recursive: true);
    }
  }

  Future<void> share(List<Entry> entries, {bool inbox = false}) async {
    if (entries.isEmpty && !inbox) return;
    final dest =
        inbox ? await bridge.pickDirectory(description: '选择独立的收件文件夹') : null;
    if (inbox && dest == null) return;
    final addresses = await lanAddresses();
    if (addresses.isEmpty) throw StateError('没有可用的家庭局域网地址');
    final address = addresses.length == 1
        ? addresses.first.address
        : await choose('选择局域网地址', addresses.map((a) => a.address));
    if (address == null) return;
    final bind = addresses.firstWhere((a) => a.address == address);
    final values = await form(
        inbox ? '创建只收不看的投递箱' : '分享给家人',
        {
          '名称 / 收件人': inbox
              ? '家庭投递箱'
              : entries.length == 1
                  ? entries.first.title
                  : '共享相册',
          '有效小时数': '24',
          '最多访客会话数': '10',
          '访问密码（可选）': '',
        },
        note:
            '仅在当前应用运行期间开放局域网 HTTPS 链接。使用临时自签名证书，请核对指纹。${inbox ? "只允许上传，限 1 GB 和 200 项，陌生文件请谨慎打开。" : "获得链接及密码的访客可查看并下载选中的 ${entries.length} 个文件。"}',
        ok: '创建链接');
    if (values == null) return;
    final hours = int.tryParse(values[1]) ?? 0,
        limit = int.tryParse(values[2]) ?? 0;
    if (hours < 1 || hours > 720 || limit < 1 || limit > 500) {
      throw const FormatException('有效期 1–720 小时，访客数 1–500');
    }
    final files = <Entry>[];
    for (final e in entries) {
      files.add(await lib.materialize(e));
    }
    final grant = Grant(
        values.first, files, DateTime.now().add(Duration(hours: hours)), limit,
        password: values[3],
        inbox: dest == null
            ? null
            : Directory(await Directory(dest).resolveSymbolicLinks()));
    await lib.portal.open(grant, bind: bind);
    lib.record('已创建 · ${grant.name}');
    await lib.save();
    await showLink(grant);
  }

  Future<void> showLink(Grant grant) async {
    if (!mounted) return;
    await showNeuDialog<void>(
        context: context,
        builder: (c) => NeuDialog(
              title: grant.name,
              actions: [
                NeuButton(
                    label: '撤销分享',
                    tone: NeuButtonTone.danger,
                    onPressed: () async {
                      if (!await confirmDestructive(c,
                              title: '撤销分享？',
                              body: '链接将立即失效，已下载的文件仍会保留。',
                              confirmLabel: '撤销分享') ||
                          !c.mounted) {
                        return;
                      }
                      lib.portal.revoke(grant);
                      Navigator.pop(c);
                    }),
                NeuButton(label: '关闭', onPressed: () => Navigator.pop(c)),
                NeuButton(
                    label: '复制链接',
                    tone: NeuButtonTone.primary,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: grant.url));
                      if (c.mounted) Navigator.pop(c);
                      report('已复制分享链接');
                    }),
              ],
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LocalQr(grant.url),
                    SelectableText(grant.url),
                    if (grant.api)
                      SelectableText(
                          '只读 WebDAV\n${grant.url}dav/\n账号 reader\n密码 ${grant.id}'),
                    if (grant.api)
                      SelectableText(
                          'GET ${grant.url}index\nAuthorization: Bearer ${grant.id}\n使用相同请求头读取编号对应的文件。'),
                    Text(
                        '${grant.visits} / ${grant.limit} 个会话 · ${grant.expires.toString().substring(0, 16)} 到期'),
                    SelectableText('证书 SHA-256\n${lib.portal.fingerprint}'),
                    for (final s in grant.log) Text(s)
                  ]),
            ));
  }

  Future<void> task() async {
    final mode = await choose('选择自动化任务',
        ['单向增量复制', '双向同步', '按类型和月份整理', '相机 / SD 卡导入', '微信附件归档', '移动硬盘备份']);
    if (mode == null) return;
    final suggestions = <String>{...lib.roots};
    if (mode == '微信附件归档') {
      final wechat = Platform.isAndroid
          ? '/storage/emulated/0/Download/WeiXin'
          : p.join(Platform.environment['USERPROFILE'] ?? '', 'Documents',
              'xwechat_files');
      if (await Directory(wechat).exists()) {
        if (Platform.isAndroid) {
          suggestions.add(wechat);
        } else {
          await for (final account
              in Directory(wechat).list(followLinks: false)) {
            final documents = p.join(account.path, 'msg', 'file');
            if (await Directory(documents).exists()) suggestions.add(documents);
          }
        }
      }
    }
    final pref = suggestions.isEmpty
        ? '浏览其他位置'
        : await choose('选择来源文件夹', [...suggestions, '浏览其他位置']);
    if (pref == null) return;
    final source = pref == '浏览其他位置'
        ? await bridge.pickDirectory(description: '选择来源文件夹（支持已挂载网络盘）')
        : pref;
    if (source == null) return;
    final dir = await bridge.pickDirectory(description: '选择独立目标位置');
    if (dir == null) return;
    final input = await form(
        mode,
        {
          '名称': '${p.basename(source)} → ${p.basename(dir)}',
          '执行间隔（分钟，0 为单次）': '30',
          '只包含扩展名（空格分隔，留空为全部）': ''
        },
        note: '应用运行期间自动执行。保留目标已有文件，删除不会同步。两边同时变更会保留冲突副本。');
    if (input == null) return;
    final minutes = int.tryParse(input[1]) ?? -1;
    if (minutes < 0 || minutes > 525600) {
      throw const FormatException('间隔须为 0 至 525600 分钟');
    }
    final both = mode == '双向同步',
        media = mode == '相机 / SD 卡导入',
        organize = mode.contains('整理') || mode.contains('归档');
    final binding = await lib.volumeBinding(source, dir);
    final plan = await replicate(source, dir, {},
        both: both,
        media: media,
        organize: organize,
        filter: input[2],
        preview: true);
    final actions = plan['changes'] as List;
    if (!await confirm('核对 ${actions.length} 项变化',
        '$source\n→ $dir\n${lib.volumeSummary(binding)}\n${actions.take(12).join('\n')}\n${actions.length > 12 ? "…" : ""}',
        ok: '执行')) {
      return;
    }
    await lib.enqueue({
      'name': input.first,
      'interval': minutes,
      'filter': input[2],
      'both': both,
      'media': media,
      'organize': organize,
      'source': source,
      'target': dir,
      ...binding
    });
  }

  Future<void> newDownload([String url = '']) async {
    final defaultDir = Platform.isWindows
        ? p.join(Platform.environment['USERPROFILE'] ?? '', 'Downloads',
            'EveryoneNAS')
        : '/storage/emulated/0/Download/EveryoneNAS';
    final fields = await form(
        '新建下载',
        {
          '下载网址': url,
          '文件名（自动识别）': '',
          '限速 KB/s（0 不限）': '${lib.prefs["rate"] ?? 0}',
          '延迟启动（分钟）': '0',
          '保存目录（清空后浏览）': lib.prefs['downloadDir'] ?? defaultDir,
          'SHA-256（可选）': '',
        },
        note: '仅添加自己信任的网址。下载地址和断点保存在此设备，失败后自动重试。');
    if (fields == null) return;
    final uri = Uri.parse(fields[0].trim());
    if (fields[5].trim().isNotEmpty &&
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(fields[5].trim())) {
      throw const FormatException('SHA-256 应为 64 位十六进制');
    }
    if (!{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入有效的下载网址');
    }
    final name = leaf(fields[1].isNotEmpty
        ? fields[1]
        : uri.pathSegments.lastOrNull?.isNotEmpty == true
            ? uri.pathSegments.last
            : 'download-${token(4)}');
    final dest = fields[4].trim().isEmpty
        ? await bridge.pickDirectory(description: '下载 $name 到…')
        : fields[4].trim();
    if (dest == null) return;
    final kb = int.tryParse(fields[2]), delay = int.tryParse(fields[3]);
    if (kb == null || kb < 0 || delay == null || delay < 0) {
      throw const FormatException('请输入非负整数');
    }
    if (!p.isAbsolute(dest)) throw const FormatException('需要完整的目录地址');
    if (!await Directory(dest).exists()) {
      if (dest != defaultDir && !await confirm('创建新目录？', dest)) return;
      await Directory(dest).create(recursive: true);
    }
    lib.prefs['downloadDir'] = dest;
    lib.prefs['rate'] = kb;
    await lib.enqueue({
      'name': name,
      'url': uri.toString(),
      'sha256': fields[5].trim(),
      'target': dest,
      'kb': kb,
      'next':
          DateTime.now().add(Duration(minutes: delay)).millisecondsSinceEpoch
    });
  }

  Future<void> dav() async {
    final values = await form('读取 WebDAV',
        {'HTTPS 目录地址': lib.prefs['dav'] ?? 'https://', '用户名（可选）': '', '密码': ''},
        note: '只读取当前目录。密码只用于本次连接。');
    if (values == null) return;
    final uri = Uri.parse(values.first);
    final auth = values[1].isEmpty
        ? null
        : 'Basic ${base64Encode(utf8.encode('${values[1]}:${values[2]}'))}';
    final files = await davFiles(uri, auth);
    if (uri.query.isEmpty) lib.prefs['dav'] = uri.toString();
    final item =
        await choose('选择要导入的文件', files.map((v) => v.pathSegments.last));
    if (item == null) return;
    final dir = await bridge.pickDirectory(description: '导入到');
    if (dir == null) return;
    final url = files.firstWhere((u) => u.pathSegments.last == item);
    final out = await download({
      'url': url.toString(),
      'id': token(),
      'target': dir,
      'name': item
    }, (_, __) {}, () => false, auth: auth);
    report('已保存 ${out.path}');
  }

  Future<void> manageJob(Json job) async {
    final cmd = await choose(
        job['name'],
        [
          if (!lib.queue.containsKey(job['id'])) '立即执行',
          if (job['url'] != null && !lib.queue.containsKey(job['id']))
            '修改下载地址或校验值',
          if (job['done'] != true) job['paused'] == true ? '继续' : '暂停',
          if (!lib.queue.containsKey(job['id'])) '移除任务'
        ],
        note:
            '${job['source'] ?? job['url']}\n→ ${job['target']}\n${lib.volumeSummary(job)}\n${job['status']}');
    if (cmd == null) return;
    if (cmd != '暂停' && cmd != '移除任务' && lib.needsVolumeReview(job)) {
      final binding = await lib.volumeBinding(job['source'], job['target']);
      if (!await confirm('确认原任务磁盘',
          '此任务还没有本机的卷记录。请核对目录及当前磁盘，换盘后将等待原盘重新连接。\n${job["source"] ?? ""}\n→ ${job["target"]}\n${lib.volumeSummary(binding)}',
          ok: '绑定当前磁盘')) {
        return;
      }
      job.addAll(binding);
      await lib.save();
    }
    if (cmd == '修改下载地址或校验值') {
      final v = await form(
          cmd, {'下载网址': job['url'], 'SHA-256（可选）': job['sha256'] ?? ''});
      if (v == null) return;
      final u = Uri.parse(v.first.trim());
      if (!{'http', 'https'}.contains(u.scheme) ||
          u.host.isEmpty ||
          u.userInfo.isNotEmpty) {
        throw const FormatException('下载地址不合法');
      }
      if (v.last.trim().isNotEmpty &&
          !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(v.last.trim())) {
        throw const FormatException('SHA-256 应为 64 位十六进制');
      }
      if (job['url'] != u.toString()) job.remove('etag');
      job.addAll({
        'url': u.toString(),
        'sha256': v.last.trim(),
        'paused': false,
        'next': 0,
        'done': false,
        'failures': 0
      });
    } else if (cmd == '移除任务') {
      if (!await confirm('移除任务', '已保存的文件将保留。', danger: true)) return;
      lib.jobs.remove(job);
    } else {
      if (job['hold'] == true && cmd != '暂停') {
        if (!await confirm('允许本次批量变更？', job['status'], ok: '继续同步')) return;
        job.remove('hold');
        job['approved'] = true;
      }
      job['paused'] = cmd == '暂停';
      job['next'] = 0;
      job['done'] = false;
    }
    await lib.save();
    unawaited(lib.tick());
  }

  Future<void> inspectDevice(PairedPeerModel peer) async {
    final option = await choose(peer.deviceName, ['测试连接', '发送协助请求']);
    if (option == null) return;
    if (option == '发送协助请求') {
      final msg = await form(
          '向 ${peer.deviceName} 求助', {'消息': '我需要帮助，请打开 EveryoneNAS 的设备页联系我。'},
          note: '仅发送文字提醒，远程桌面仍需单独授权。', ok: '发送');
      if (msg != null) {
        await bridge.enqueueMessageText(
            targetDeviceIds: [peer.deviceId], text: msg.first);
        report('求助信息已加入发送队列');
      }
      return;
    }
    final host = peer.ip;
    if (host == null || host.isEmpty) throw StateError('等待设备上线');
    final t = Stopwatch()..start();
    final socket = await Socket.connect(host, peer.port ?? 7842,
        timeout: const Duration(seconds: 5));
    t.stop();
    socket.destroy();
    report('${peer.displayLabel} · TCP 建连 ${t.elapsedMilliseconds} ms，未传输文件');
  }

  Future<void> installSendTo() async {
    if (!await confirm('启用资源管理器发送',
        '将为当前 Windows 用户创建或更新「发送到 → EveryoneNAS」快捷方式。右键选择文件后仍需确认接收设备。',
        ok: '启用')) {
      return;
    }
    await native.invokeMethod<void>('sendTo');
    report('已添加到 Windows 发送到菜单');
  }

  Future<void> diagnose() async {
    final info = await bridge.runSelfDiagnostics();
    if (!mounted) return;
    await form('本机诊断', {},
        note: const JsonEncoder.withIndent('  ').convert(info));
  }

  Future<void> checkFeatures() async {
    await run(() async {
      final results = <String>[];
      final env = Platform.environment;
      final search = [
        p.join(p.dirname(Platform.resolvedExecutable), "tools"),
        p.dirname(Platform.resolvedExecutable),
        ...(env['PATH'] ?? '')
            .split(Platform.isWindows ? ';' : ':')
            .where(p.isAbsolute)
      ];
      for (final tool in ['ffmpeg', 'tesseract', 'pdftotext', 'python']) {
        final exe = Platform.isWindows ? '$tool.exe' : tool;
        String? found;
        for (final base in search) {
          final path = p.join(base, exe);
          if (await File(path).exists()) {
            found = path;
            break;
          }
        }
        results.add('$tool · ${found ?? "未找到"}');
      }
      if (Platform.isWindows) {
        results.add('Windows OCR · 默认优先使用系统语言包');
      }
      await form('扩展能力检查', {},
          note: '仅检查程序路径。实际解码与语言包需用目标文件验证。\n\n${results.join("\n\n")}');
    }, label: '正在检查本机扩展能力');
  }

  Future<void> openSnapshotDisk() async {
    final disk = lib.disk;
    if (disk.starting) return;
    if (disk.active) {
      final menu = await choose(disk.label, ['复制本机只读地址', '断开按需盘'],
          note:
              '${disk.letter.isEmpty ? "本机 WebDAV" : disk.letter} · 本次已打开 ${disk.cached} 项\n断开后不再提供文件，已取回的离线副本可从文件中心管理。');
      if (menu == '复制本机只读地址') {
        await Clipboard.setData(ClipboardData(text: disk.unc));
        report('已复制到剪贴板，可粘贴到本机资源管理器，需 Windows WebClient 支持。请勿转发此地址。');
      } else if (menu == '断开按需盘') {
        await disk.close();
        report('已断开按需盘');
      }
      return;
    }
    if (lib.snapshots.isEmpty) throw StateError('请先完成一次备份，或连接已有快照的设备');
    final snapshots = lib.snapshots.toList();
    final names = [
      for (final (i, s) in snapshots.indexed)
        '${i + 1} · ${snapName(s)} · ${s.deviceId}'
    ];
    final pick =
        names.length == 1 ? names.first : await choose('选择只读快照', names);
    if (pick == null) return;
    final selected = snapshots[names.indexOf(pick)];
    final mode = await choose(
        '在资源管理器中按需访问', ['只读盘符（需 WinFsp）', '本机 WebDAV 地址（需 WebClient）'],
        note: '$pick\n仅限本机。浏览目录只取清单，打开文件时取回完整内容，保存到本机离线目录。资源管理器预览也可能触发取回。');
    if (mode == null) return;
    final drive = mode.startsWith('只读盘符');
    final fields = await form(
        '启用只读快照', drive ? {'盘符': lib.suggestedLetter() ?? ''} : {},
        note: '$pick\n本次运行有效，断开后不会自动重新挂载。应用不会修改驱动或系统服务设置。', ok: '启用');
    if (fields == null) return;
    await run(() async {
      final files = await lib.index(selected);
      if (drive) {
        await disk.mount(pick, files, fields.first.trim().toUpperCase());
        report('请在资源管理器打开 ${disk.letter}');
      } else {
        await disk.serve(pick, files);
        await Clipboard.setData(ClipboardData(text: disk.unc));
        report('已复制只读目录地址，请在本机资源管理器粘贴。请勿转发此地址。');
      }
    }, label: '准备只读目录');
  }

  List<Widget> tools() {
    final links = lib.portal.grants.values.where((v) => !v.local).toList();
    final usage = lib.prefs['usage'] as Json? ?? {};
    final dates = usage.keys.toList()..sort();
    final peers = bridge.pairedPeersNotifier.value;
    return switch (tab) {
      4 => [
          bar([
            action('添加成员', Icons.person_add_alt, addMember),
            action('分享文件或相册', Icons.ios_share, () async {
              jump(0);
              report('勾选文件，选择「操作 → 家庭分享」即可生成链接');
            }, primary: true),
            action('创建投递箱', Icons.inbox_outlined, () => share([], inbox: true))
          ]),
          const Text('访客只能访问指定内容。应用退出或撤销后链接失效，已下载的副本无法收回。'),
          for (final name in members.keys)
            row(name, '${members[name]["role"]} · 授权资料或投递目录',
                Icons.account_circle_outlined, () => permissions(name)),
          for (final g in links)
            for (final url in g.requests)
              row('${g.account} 请求下载', url, Icons.download, () async {
                final answer = await choose(
                    '来自 ${g.account} 的请求', ['核对并下载', '拒绝'],
                    note: url);
                if (answer == null) return;
                if (answer == '核对并下载') await newDownload(url);
                change(() => g.requests.remove(url));
              }),
          for (final g in links)
            row(
                g.name,
                '${g.inbox == null ? "${g.items.length} 项文件" : "仅上传"} · ${g.visits}/${g.limit} 次 · ${g.expires.toString().substring(0, 16)} 到期',
                Icons.link,
                () => showLink(g)),
          if (links.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Text('暂无有效分享')),
        ],
      5 => [
          bar([
            action('新建同步', Icons.sync, task, primary: true),
            action('添加下载', Icons.download_outlined, newDownload),
            action('导入 WebDAV', Icons.cloud_download_outlined, dav)
          ]),
          const Text('任务在应用运行期间执行。离线后自动退避重试，双向任务保留删除项，替换前保留旧版。'),
          if (lib.jobs.any((j) =>
              j['hold'] == true || j['failures'] != null && j['failures'] > 0))
            const ListTile(
                leading: Icon(Icons.warning_amber),
                title: Text('有任务待处理，点按任务可查看原因或立即重试')),
          for (final j in lib.jobs)
            row(
                j['name'],
                '${j["paused"] == true ? "暂停 · " : ""}${lib.queue[j['id']] ?? j['status']}\n${j['target']}',
                j['url'] == null ? Icons.sync : Icons.downloading,
                () => manageJob(j)),
          if (lib.jobs.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Text('暂无同步或下载任务。可连接移动硬盘、SD 卡或系统挂载的共享目录。')),
        ],
      7 => [
          bar([
            action('添加本机或网络目录', Icons.folder_open, addFolder, primary: true),
            action('WebDAV', Icons.cloud_outlined, dav),
            action('自检', Icons.monitor_heart_outlined, diagnose),
            if (Platform.isWindows)
              action(lib.disk.active ? '管理按需盘' : '快照按需盘',
                  Icons.drive_folder_upload_outlined, openSnapshotDisk),
            action('扩展能力', Icons.extension_outlined, checkFeatures),
            action('目录测速', Icons.speed, diskProbe),
            if (Platform.isWindows)
              action('磁盘健康', Icons.monitor_heart_outlined, health),
            action('导出配置', Icons.ios_share, () => migrate(true)),
            action('迁入配置', Icons.input, () => migrate(false)),
            if (Platform.isWindows)
              action('启用右键发送', Icons.send_outlined, installSendTo)
          ]),
          if (Platform.isWindows && lib.disk.active)
            row(
                '${lib.disk.letter.isEmpty ? "本机只读目录" : lib.disk.letter} · ${lib.disk.label}',
                '本次已打开 ${lib.disk.cached} 项 · 点按复制地址或断开',
                Icons.folder_open,
                openSnapshotDisk),
          if (lib.disk.problem.isNotEmpty) Text(lib.disk.problem),
          for (final root in lib.roots)
            WorkspaceObjectRow(
                title: p.basename(root),
                subtitle: root,
                leading: const Icon(Icons.folder_outlined),
                onTap: () {
                  jump(0);
                  change(() => scope = root);
                },
                trailingActions: [
                  IconButton(
                      tooltip: '浏览',
                      icon: const Icon(Icons.folder_open),
                      onPressed: () {
                        jump(0);
                        change(() => scope = root);
                      }),
                  IconButton(
                      tooltip: '停止收录',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => run(() async {
                            if (await confirm(
                                '停止收录？', '$root\n清除本机索引、标签和当前目录的分享，保留源文件和独立任务。',
                                danger: true, ok: '停止收录')) {
                              await lib.forget(root);
                            }
                          }))
                ]),
          const Divider(),
          for (final v in lib.volumes) ...[
            ListTile(
                title: Text(v.name),
                subtitle: Text(
                    '${bytes(v.usedBytes)} / ${bytes(v.quotaBytes)} · ${v.e2eeEnabled ? "内容加密" : "未启用内容加密"}')),
            NeuProgressBar(
                value: v.usageRatio.clamp(0.0, 1.0), semanticLabel: '配额使用率'),
            const Text('按存储池配额计算，不代表磁盘实际剩余空间。'),
            for (final volume in v.volumes)
              ListTile(
                  leading: Icon(
                      volume.isOnline ? Icons.storage : Icons.warning_amber),
                  title: Text(volume.mountPath),
                  subtitle: Text(volume.isOnline ? '已挂载' : '离线')),
          ],
          if (dates.length > 1)
            Text(
                '${dates.first} 至 ${dates.last} · 总使用量 ${bytes(usage[dates.first])} → ${bytes(usage[dates.last])}'),
          const Divider(),
          const Text('已配对设备 · 点按测试连接或向家人求助'),
          for (final peer in peers)
            row(peer.deviceName, '${peer.presenceLabel} · ${peer.ip ?? "等待地址"}',
                Icons.devices, () => inspectDevice(peer)),
        ],
      8 => [
          const Text('只列出通过文件中心移入回收站的文件，恢复时不会覆盖同名项。'),
          for (final path in lib.trash.keys)
            row(
                p.basename(lib.trash[path]['original']),
                '${lib.trash[path]['date']} · ${lib.trash[path]['original']}',
                Icons.restore,
                () => trashAction(path)),
          if (lib.trash.isEmpty)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(32), child: Text('回收站是空的'))),
        ],
      _ => [
          bar([
            action('近七日摘要', Icons.insights_outlined, weekly),
            action('导出活动记录', Icons.download, () async {
              final target = await bridge.pickDirectory(description: '保存活动记录');
              if (target == null) return;
              final out = await uniqueFile(
                  target, 'EveryoneNAS-${day(DateTime.now())}.txt');
              await out.writeAsString(lib.journal.join('\n'), flush: true);
              report(out.path);
            })
          ]),
          const Text('文件中心最近 250 条活动'),
          for (final s in lib.journal)
            ListTile(
                leading: const Icon(Icons.history), title: SelectableText(s))
        ],
    };
  }
}
