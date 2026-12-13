import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../bridge/lanvault_bridge.dart';
import 'files.dart';
import 'jobs.dart';
import 'portal.dart';
import '../tv/tv_controller.dart';
import '../extensions/plugin_host.dart';
import '../pairing/peer_link.dart';
import 'volume_identity.dart';

const native = MethodChannel('com.lanvault.app/keep_alive');

class Library extends ChangeNotifier {
  static final _active = Expando<Library>();
  static void activity(LanVaultBridge bridge, String message) {
    final owner = _active[bridge];
    if (owner == null || !owner.loaded || owner.closed) return;
    owner.record(message);
    unawaited(owner.save().catchError((Object error) {
      owner.problem = '活动记录写入失败 · $error';
    }));
  }

  Library(this.bridge, {this.home}) {
    _active[bridge] = this;
    portal.changed = update;
    portal.persist = save;
  }
  final LanVaultBridge bridge;
  Directory? home;
  final portal = Portal();
  late final television = TvController(
      () => prefs.putIfAbsent('playback', () => <String, dynamic>{}), save);
  final plugins = PluginHost();
  final peerLink = PeerLink();
  late final disk = SnapshotDisk((e) => materialize(e), changed: update);
  String? suggestedLetter() => SnapshotDisk.freeLetter();
  Future<Json> volumeBinding(String? source, String target) =>
      bindVolumes(source, target);

  String volumeSummary(Json task) {
    final lines = <String>[];
    for (final role in ['source', 'target']) {
      final ref = task['${role}Volume'] as Json?;
      if (ref == null) continue;
      lines.add(
          '${role == 'source' ? '来源' : '目标'} · ${VolumeRef.fromJson(ref).summary}');
    }
    return lines.join('\n');
  }

  bool needsVolumeReview(Json job) =>
      Platform.isWindows && job['bound'] != true;
  Json prefs = {};
  final files = <Entry>[], issues = <String>[], roots = <String>[];
  final jobs = <Json>[], journal = <String>[];
  final snapshots = <SnapshotSummaryModel>[];
  final volumes = <VaultSummaryModel>[];
  final queue = <String, String>{};
  final snapshotsById = <String, List<Entry>>{};
  bool closed = false, loaded = false, working = false;
  final _running = <bool>{};
  Timer? clock;
  String? problem;
  Future<void>? startup;
  Future<void> _writes = Future.value();
  Future<void> init() => startup ??= _init();
  Json get meta => prefs.putIfAbsent('meta', () => <String, dynamic>{});
  Json get trash => prefs.putIfAbsent('trash', () => <String, dynamic>{});
  Json get indexes => prefs.putIfAbsent('indexes', () => <String, dynamic>{});
  Json details(Entry e) => meta.putIfAbsent(e.path, () => <String, dynamic>{});
  DateTime dateOf(Entry e) =>
      DateTime.fromMillisecondsSinceEpoch(indexes[e.key]?['taken'] ?? e.stamp);
  String description(Entry e) => [
        e.name,
        e.source,
        e.album,
        meta[e.path]?['tags'],
        meta[e.path]?['note'],
        meta[e.path]?['title'],
        meta[e.path]?['summary'],
        indexes[e.key]?['text'],
        meta[e.path]?['proxy'],
        day(dateOf(e))
      ].whereType<String>().join(' ');
  File get config => File(p.join(home!.path, 'library.json'));
  Future<void> _init() async {
    try {
      if (home == null) {
        final dir = Platform.isAndroid
            ? await native.invokeMethod<String>('getFilesDir')
            : Platform.environment['LOCALAPPDATA'];
        if (dir == null) throw const FileSystemException('无法定位应用目录');
        home = Directory(p.join(dir, 'EveryoneNAS', 'Library'));
      }
      if (await config.exists()) {
        prefs = jsonDecode(await config.readAsString()) as Json;
        roots.addAll(List<String>.from(prefs['roots'] ?? []));
        jobs.addAll(List<Json>.from(prefs['jobs'] ?? []));
        journal.addAll(List<String>.from(prefs['journal'] ?? []));
      }
      loaded = true;
      if (closed) return;
      clock = Timer.periodic(const Duration(seconds: 20), (_) => tick());
      unawaited(tick());
    } catch (e) {
      problem = '文件中心配置无法读取，未改写原文件。$e';
    }
    update();
  }

  void update() {
    if (!closed) notifyListeners();
  }

  Future<void> save() {
    if (!loaded) throw StateError(problem ?? '目录还未就绪');
    prefs.addAll({'roots': roots, 'jobs': jobs, 'journal': journal});
    update();
    _writes = _writes
        .catchError((Object _) {})
        .then((_) => atomicJson(config, prefs));
    return _writes;
  }

  void record(String text) {
    journal.insert(0, '${DateTime.now().toString().substring(0, 16)}   $text');
    if (journal.length > 250) journal.removeLast();
  }

  Future<void> refresh() async {
    await init();
    if (!loaded || working) return;
    working = true;
    update();
    issues.clear();
    try {
      files.clear();
      final batch = Stopwatch()..start();
      for (final root in roots.toList()) {
        try {
          await for (final file in scanFiles(root)) {
            if (closed || !roots.contains(root)) break;
            files.add(file);
            if (files.length == 32 || batch.elapsedMilliseconds >= 400) {
              update();
              batch.reset();
            }
          }
          update();
        } catch (e) {
          issues.add('$root · $e');
        }
      }
      snapshots.clear();
      snapshotsById.clear();
      volumes.clear();
      try {
        volumes.addAll(await bridge.listVaults());
      } catch (e) {
        issues.add('存储池 · ${LanVaultBridge.formatUserError(e)}');
      }
      try {
        snapshots.addAll(await bridge.listSnapshots());
      } catch (e) {
        issues.add('快照 · ${LanVaultBridge.formatUserError(e)}');
      }
      if (bridge.pairedPeersNotifier.value.any((v) => v.online)) {
        try {
          final ids = snapshots.map((v) => v.snapshotId).toSet();
          snapshots.addAll((await bridge.peerSnapshots())
              .where((s) => ids.add(s.snapshotId)));
        } catch (e) {
          issues.add('远端快照 · ${LanVaultBridge.formatUserError(e)}');
        }
      }
      snapshots.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final seen = <String>{};
      for (final s in snapshots) {
        if (closed) break;
        final scope = '${s.deviceId}/${s.vaultId}/${s.ruleId}';
        if (!seen.add(scope)) continue;
        try {
          files.addAll(await index(s));
        } catch (e) {
          issues.add('$scope · $e');
        }
      }
      final usage =
          prefs.putIfAbsent('usage', () => <String, dynamic>{}) as Json;
      if (volumes.isNotEmpty) {
        usage[day(DateTime.now())] =
            volumes.fold<int>(0, (n, v) => n + v.usedBytes);
      }
      if (usage.length > 90) usage.remove(usage.keys.first);
      if (volumes.isNotEmpty) await save();
    } finally {
      working = false;
      update();
    }
  }

  Future<List<Entry>> index(SnapshotSummaryModel s) async {
    if (snapshotsById.containsKey(s.snapshotId)) {
      return snapshotsById[s.snapshotId]!;
    }
    final peers = bridge.pairedPeersNotifier.value;
    final source =
        peers.where((v) => v.deviceId == s.deviceId).firstOrNull?.deviceName ??
            s.deviceId;
    final raw = await bridge.snapshotIndex(s.snapshotId);
    return snapshotsById[s.snapshotId] = (raw['files'] as List)
        .map((f) => Entry(s.vaultId, f['name'], f['size'], f['time'],
            revision: s.snapshotId, source: source, hash: f['digest']))
        .toList();
  }

  Future<void> add(String path) async {
    final root = await Directory(path).resolveSymbolicLinks();
    if (p.dirname(root) == root ||
        p.equals(root, home!.path) ||
        p.isWithin(root, home!.path)) {
      throw const FormatException('请选择具体资料文件夹，不要选择磁盘根目录或应用数据目录');
    }
    if (roots.any((r) => p.equals(r, root) || p.isWithin(r, root))) return;
    if (roots.any((r) => p.isWithin(root, r))) {
      throw const FormatException('已收录此目录下的子目录，请先移除子目录');
    }
    roots.add(root);
    await save();
  }

  Future<void> forget(String root) async {
    roots.remove(root);
    for (final g in portal.grants.values
        .where((g) => g.items.any((e) => e.root == root))
        .toList()) {
      portal.revoke(g);
    }
    indexes.removeWhere((k, _) => k.startsWith('$root${p.separator}'));
    meta.removeWhere((k, _) => p.isWithin(root, k));
    files.removeWhere((e) => e.root == root && !e.remote);
    await save();
  }

  Future<void> recycle(Entry e) async {
    final src = await e.checked();
    final dir = Directory(p.join(e.root, '.everyone-trash'));
    await guard(e.root, dir.path, missing: true);
    await dir.create();
    final path = p.join(dir.path, token());
    trash[path] = {
      if (meta[e.path]?['verified']?['key'] == e.key)
        'verified': meta[e.path]['verified'],
      'original': e.path,
      'date': day(DateTime.now()),
      'root': e.root
    };
    await save();
    try {
      await src.rename(path);
    } catch (_) {
      trash.remove(path);
      await save();
      rethrow;
    }
    files.remove(e);
    record('移入回收站 · ${e.title}');
    await save();
  }

  Future<void> purgeVerified(String file) async {
    final item = trash[file];
    final info = item?['verified'];
    if (info == null ||
        !p.equals(p.dirname(file), p.join(item['root'], '.everyone-trash'))) {
      throw StateError('只能移除已核验的回收站副本');
    }
    final copy = info['copy'] as String;
    await guard(item['root'], file);
    await guard(info['root'], copy);
    if (p.isWithin(item['root'], copy) ||
        await FileSystemEntity.identical(file, copy) ||
        await digest(file) != info['hash'] ||
        await digest(copy) != info['hash']) {
      throw StateError('副本无法核验，已保留回收站原件');
    }
    await File(file).delete();
    trash.remove(file);
    record('移除已复核的回收站副本 · ${p.basename(item['original'])}');
    await save();
  }

  Future<void> undo(String path) async {
    final item = trash[path];
    final original = item['original'] as String;
    await guard(item['root'], path);
    await guard(item['root'], original, missing: true);
    if (await FileSystemEntity.type(original, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException('原位置已有同名文件，请先改名');
    }
    await Directory(p.dirname(original)).create(recursive: true);
    await File(path).rename(original);
    trash.remove(path);
    record('撤销删除 · ${p.basename(original)}');
    await save();
  }

  Future<Entry> materialize(Entry e, {String? folder}) async {
    if (!e.remote) return e;
    final dir = folder ?? p.join(home!.path, 'offline');
    final cached = meta[e.path]?['offline'] as String?;
    if (folder == null &&
        cached != null &&
        p.isWithin(dir, cached) &&
        await File(cached).exists()) {
      await guard(dir, cached);
      if (await digest(cached) == meta[e.path]?['checksum']) {
        return localEntry(cached);
      }
    }
    await Directory(dir).create(recursive: true);
    final result = await bridge.restoreSelection(e.revision, [e.name], dir);
    final path = safeJoin(result.outputPath, e.name);
    await guard(result.outputPath, path);
    final file = await localEntry(path);
    if (folder == null) {
      details(e).addAll(
          {'offline': path, 'checksum': await digest(path), 'origin': e.name});
    }
    record('取回 ${e.title} → $path');
    await save();
    return file;
  }

  Future<void> release(Entry e) async {
    final path = details(e)['offline'] as String;
    await guard(p.join(home!.path, 'offline'), path);
    if (await digest(path) != details(e)['checksum']) {
      throw const FileSystemException('本地内容已被修改，请先另存');
    }
    await File(path).delete();
    details(e).remove('offline');
    await save();
  }

  Future<void> enqueue(Json job) async {
    // Imported paused jobs contain no machine identity. Bind only after the
    // local user has reviewed the selected source and destination.
    if (needsVolumeReview(job) && job['paused'] != true) {
      job.addAll(await bindVolumes(job['source'] as String?, job['target']));
    }
    jobs.insert(0, {'id': token(), 'status': '等待', 'next': 0, ...job});
    await save();
    unawaited(tick());
  }

  Future<void> tick() async {
    await Future.wait([_runQueue(true), _runQueue(false)]);
  }

  // One download and one directory scan may run at the same time. Never
  // schedule two directory writers over the same storage.
  Future<void> _runQueue(bool downloads) async {
    if (closed || !loaded || !_running.add(downloads)) return;
    try {
      for (final job in jobs.toList()) {
        if (closed) break;
        if (!jobs.contains(job) || (job['url'] != null) != downloads) continue;
        if (job['paused'] == true ||
            job['done'] == true ||
            (job['next'] ?? 0) > DateTime.now().millisecondsSinceEpoch) {
          continue;
        }
        final id = job['id'] as String;
        final label = job['name'] as String;
        queue[id] = '准备中';
        update();
        try {
          if (needsVolumeReview(job)) {
            job['paused'] = true;
            job['status'] = '请先核对旧任务的磁盘和目录，再继续';
            continue;
          }
          final pinned = await JobVolumes.check(job);
          if (closed || job['paused'] == true) continue;
          final target = job['target'] as String;
          if (!await Directory(target).exists()) {
            throw const FileSystemException('目标离线，等待重新连接');
          }
          if (job['url'] != null) {
            var last = DateTime.now();
            int? baseline;
            final result = await download(job, (n, total) {
              baseline ??= n;
              final elapsed = DateTime.now().difference(last).inMilliseconds;
              if (elapsed < 500) return;
              final speed = (n - baseline!) * 1000 ~/ elapsed;
              baseline = n;
              last = DateTime.now();
              queue[id] = total > 0
                  ? '${(100 * n / total).toStringAsFixed(1)}%'
                  : '${n ~/ 1024} KB';
              if (speed > 0) {
                queue[id] =
                    '${queue[id]} · ${(speed / 1048576).toStringAsFixed(2)} MiB/s${total > n ? " · 约 ${((total - n) / speed).ceil()} 秒" : ""}';
              }
              update();
            }, () => closed || job['paused'] == true,
                checkpoint: save, targetVolume: pinned.target);
            job['done'] = true;
            job['status'] = '完成 · ${result.path}';
          } else {
            final result = await replicate(
                job['source'], target, job['history'] ?? <String, dynamic>{},
                both: job['both'] == true,
                volumes: pinned,
                cache: job.putIfAbsent('stamps', () => <String, dynamic>{}),
                cancelled: () => closed || job['paused'] == true,
                approveBatch: job.remove('approved') == true,
                checkpoint: (history) async {
                  job['history'] = history;
                  await save();
                },
                organize: job['organize'] == true,
                media: job['media'] == true,
                filter: job['filter'] ?? '');
            if (result['hold'] == true) {
              job['paused'] = true;
              job['hold'] = true;
              job['status'] =
                  '大量变化，已暂停 · ${(result["changes"] as List).length} 项\n${(result["changes"] as List).take(8).join("\n")}';
              record('$label · 大量变化，等待核对');
              continue;
            }
            job['history'] = result['history'];
            job['status'] =
                '${result['copied']} 项已复制 · ${result['conflicts']} 个冲突';
            job['next'] = DateTime.now()
                .add(Duration(minutes: job['interval'] ?? 30))
                .millisecondsSinceEpoch;
            job['done'] = job['interval'] == 0;
          }
          job['failures'] = 0;
          job['last'] = DateTime.now().toIso8601String();
          record('$label · ${job['status']}');
        } catch (e) {
          if (closed || job['paused'] == true) {
            job['status'] = '已暂停';
            continue;
          }
          if (e is VolumeUnavailable) {
            final status = '$e · 每 20 秒检查';
            if (job['status'] != status) record('$label · $e');
            job['status'] = status;
            job['next'] = 0;
            continue;
          }
          if (e is DownloadFailure && e.pause || e is FormatException) {
            job['paused'] = true;
            job['status'] = '$e';
            record('$label · $e');
            continue;
          }
          final n = (job['failures'] ?? 0) + 1;
          job['failures'] = n;
          final hint = e is DownloadFailure ? e.retryAfter?.inSeconds ?? 0 : 0;
          final when = DateTime.now().add(
              Duration(seconds: max(hint, 20 * (1 << min<int>(n - 1, 6)))));
          job['next'] = when.millisecondsSinceEpoch;
          job['status'] = '${when.toString().substring(5, 16)} 自动重试 · $e';
          if (n == 1) record('$label · ${job['status']}');
        } finally {
          queue.remove(id);
          await save();
        }
      }
    } catch (e) {
      problem = '写入任务记录失败 · $e';
      update();
    } finally {
      _running.remove(downloads);
    }
  }

  @override
  void dispose() {
    if (_active[bridge] == this) _active[bridge] = null;
    closed = true;
    clock?.cancel();
    unawaited(disk.close());
    portal.close();
    television.dispose();
    plugins.close();
    peerLink.dispose();
    super.dispose();
  }
}

Future<Entry> localEntry(String path) async {
  final f = File(path);
  final stat = await f.stat();
  return Entry(f.parent.path, p.basename(path), stat.size,
      stat.modified.millisecondsSinceEpoch);
}
