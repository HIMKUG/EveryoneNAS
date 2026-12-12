import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../library/files.dart';
import '../library/portal.dart' show lanAddresses;
import 'receivers.dart';
import 'screen_server.dart';

class TvController extends ChangeNotifier {
  TvController(this.positions, this.persist);
  final Json Function() positions;
  final Future<void> Function() persist;
  ScreenServer? server;
  ScreenServer? _local;
  Future<String> localPlayer(List<Entry> items) async {
    await _local?.close();
    final s = ScreenServer(
        (key) async =>
            (await rootBundle.load('assets/tv/$key')).buffer.asUint8List(),
        save: persist,
        positions: positions());
    _local = s;
    await s.start(InternetAddress.loopbackIPv4, items);
    return s.issueLocalLaunch();
  }

  List<Receiver> devices = [];
  InternetAddress? host;
  ScreenSession? web;
  Receiver? target;
  Renderer? _renderer;
  String _prefix = '';
  int? selected;
  double volume = .6;
  bool _disposed = false, busy = false;
  String? status;
  String quality = 'auto';
  void refresh() {
    if (!_disposed) notifyListeners();
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy || _disposed) return;
    status = null;
    busy = true;
    refresh();
    try {
      await work();
    } catch (e) {
      status = e.toString();
    } finally {
      busy = false;
      refresh();
    }
  }

  Future<void> start(List<Entry> items, {String? address}) async {
    final addresses = await lanAddresses();
    final bind = addresses.where((a) => a.address == address).firstOrNull ??
        addresses.firstOrNull;
    if (bind == null) throw StateError('请连接到家庭局域网后再试');
    if (server != null) await close();
    final s = ScreenServer(
        (key) async =>
            (await rootBundle.load('assets/tv/$key')).buffer.asUint8List(),
        save: persist,
        changed: refresh,
        positions: positions());
    await s.start(bind, items, port: 7846);
    if (_disposed) {
      await s.close();
      return;
    }
    host = bind;
    server = s;
    selected = s.items
        .indexWhere((e) => videos.contains(e.ext) || sounds.contains(e.ext));
    refresh();
    unawaited(s.transcode.probe().then<void>((_) {}).catchError((Object error) {
      if (server == s) {
        status = '仅可直放 · $error';
        refresh();
      }
    }));
  }

  Future<void> search() async {
    devices = await discover(host!);
    status = devices.isEmpty
        ? '没有发现接收器。可在电视浏览器输入上方网址，或确认已开启 DLNA / Google Cast。'
        : '已找到 ${devices.length} 台局域网接收器';
  }

  Future<void> selectWeb(ScreenSession session) async {
    await disconnect();
    web = session;
    server!.approve(session);
    refresh();
  }

  Future<void> choose(Receiver device) async {
    await disconnect();
    target = device;
    _renderer =
        device.type == CastType.dlna ? Dlna(device) : GoogleCast(device);
    await play(selected!);
  }

  bool get ready => _renderer != null || web?.valid == true && web!.approved;
  Future<void> play(int index) async {
    final s = server!;
    final e = s.items[index];
    await e.checked();
    if (!ready) throw StateError('请在下方确认浏览器，或选择局域网接收器');
    if (web != null) {
      web!.send('open', {'index': index, 'quality': quality});
    } else {
      final raw = quality == 'direct' ||
          sounds.contains(e.ext) ||
          quality == 'auto' && {'mp4', 'm4v', 'webm'}.contains(e.ext);
      String file = 'file';
      if (!raw) {
        await s.transcode.probe();
        final info = await s.transcode.info(e);
        if (info.sizes.isEmpty) throw StateError('无法转码此媒体，请选择原片');
        final chosen = quality == 'auto'
            ? info.sizes.where((h) => h <= 1080).last
            : int.parse(quality);
        file = '${info.sizes.where((h) => h <= chosen).last}-0.m3u8';
      }
      final ticket = s.issue(target!.ip, index);
      try {
        await _renderer!.load('$ticket$file',
            raw ? mediaMime(e) : 'application/vnd.apple.mpegurl', e.title);
      } catch (_) {
        s.withdraw(ticket);
        rethrow;
      }
      s.withdraw(_prefix);
      _prefix = ticket;
    }
    selected = index;
    refresh();
  }

  Future<void> control(String op, [double? value]) async {
    if (!ready) throw StateError('接收器已断开');
    if (op == 'next' || op == 'prev') {
      final all = [
        for (final (i, e) in server!.items.indexed)
          if (videos.contains(e.ext) || sounds.contains(e.ext)) i
      ];
      final index = all.indexOf(web?.state['index'] ?? selected);
      await play(all[(index + (op == 'next' ? 1 : -1)) % all.length]);
      return;
    }
    if (web != null) {
      web!.send(op, value);
    } else {
      await _renderer!.command(op, value);
    }
    if (op == 'volume') volume = value!;
    if (op == 'stop') server?.withdraw(_prefix);
    refresh();
  }

  Future<void> disconnect() async {
    final renderer = _renderer;
    _renderer = null;
    target = null;
    web = null;
    server?.withdraw(_prefix);
    _prefix = '';
    if (renderer != null) await renderer.close();
  }

  Future<void> close() async {
    await disconnect();
    final previous = server;
    server = null;
    await previous?.close();
    devices = [];
    selected = null;
    refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_local?.close());
    unawaited(close());
    super.dispose();
  }
}
