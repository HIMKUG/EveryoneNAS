import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../../bridge/lanvault_bridge.dart';
import '../library/qr_widget.dart';

class PeerLink extends ChangeNotifier {
  Process? _child;
  bool busy = false, disposed = false;
  String? invitation;
  String status = '尚未开启';
  bool get running => _child != null;
  void update() {
    if (!disposed) notifyListeners();
  }

  Future<void> stop() async {
    final process = _child;
    _child = null;
    invitation = null;
    status = '已关闭临时通道';
    update();
    if (process != null) {
      try {
        await process.stdin.close();
        await process.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        process.kill();
      }
    }
  }

  Future<String> _start(String mode, String argument) async {
    final file = p.join(p.dirname(Platform.resolvedExecutable), 'tools',
        'everyonenas-peerlink.exe');
    if (!await File(file).exists()) {
      throw StateError('请使用包含 PeerLink 的 Windows 完整包');
    }
    final process = await Process.start(file, [mode]);
    if (disposed) {
      process.kill();
      throw StateError('页面已退出');
    }
    _child = process;
    unawaited(process.stderr.drain<void>());
    unawaited(process.exitCode.then((code) {
      if (_child == process) {
        _child = null;
        invitation = null;
        status = '临时连接已结束，重新连接需新的邀请';
        update();
      }
    }));
    process.stdin.writeln(argument);
    await process.stdin.flush();
    return utf8.decoder
        .bind(process.stdout)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 26));
  }

  Future<void> start(LanVaultBridge bridge, {String? code}) async {
    if (busy || running) return;
    busy = true;
    status = '正在建立加密通道…';
    update();
    try {
      if (code == null) {
        final info = await bridge.getPairingInfo();
        if (!info.serverRunning) throw StateError('请先在本机启用存储服务');
        final params = Uri.parse(info.pairingQrUri).queryParameters;
        final fp = params['fp']!, id = params['id']!;
        final ticket = await _start('host', '${info.port}');
        if (!ticket.startsWith('enp1.')) throw StateError('无法生成邀请');
        invitation =
            'enas://join?device=${Uri.encodeComponent(id)}&fp=$fp&link=$ticket';
        status = '等待对方连接 · 最长 8 小时';
      } else {
        final uri = Uri.parse(code.trim());
        final params = uri.queryParameters;
        final fp = params['fp'] ?? '',
            id = params['device'] ?? '',
            ticket = params['link'] ?? '';
        if (uri.scheme != 'enas' ||
            uri.host != 'join' ||
            ticket.length > 16000 ||
            !RegExp(r'^enp1\.[\w-]+$').hasMatch(ticket) ||
            id.isEmpty ||
            !RegExp('^[0-9a-fA-F]{32}\$').hasMatch(fp)) {
          throw const FormatException('请粘贴完整的异地邀请');
        }
        final output = await _start('join', ticket);
        if (!output.startsWith('port:')) throw StateError('未能开启本机通道');
        final port = int.parse(output.substring(5));
        final known = (await bridge.refreshPairedPeers())
            .any((peer) => peer.deviceId == id);
        if (known) {
          await bridge.networkAction(id, 'add_route',
              {'host': '127.0.0.1', 'port': port, 'relay': true});
          await bridge.updatePeerEndpoint(id, '127.0.0.1', port);
        } else {
          status = '等待对方在设备上允许配对 · 指纹 $fp';
          update();
          await bridge.requestPairing(ip: '127.0.0.1#$fp', port: port);
        }
        status = '已验证对方的设备身份 · 可使用传输和备份';
      }
    } catch (e) {
      await stop();
      status = e is FormatException
          ? e.message
          : e is StateError && e.message.contains('No element')
              ? '接入失败，请检查网络或获取新邀请。'
              : LanVaultBridge.formatUserError(e);
    } finally {
      busy = false;
      update();
    }
  }

  @override
  void dispose() {
    disposed = true;
    unawaited(stop());
    super.dispose();
  }
}

class PeerLinkPanel extends StatefulWidget {
  const PeerLinkPanel({super.key, required this.bridge, required this.link});
  final LanVaultBridge bridge;
  final PeerLink link;
  @override
  State<PeerLinkPanel> createState() => _PeerLinkState();
}

class _PeerLinkState extends State<PeerLinkPanel> {
  final code = TextEditingController();
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.link;
    return ListenableBuilder(
        listenable: s,
        builder: (context, _) =>
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('一次邀请，自动尝试直连',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              const Text(
                  'Windows 两端使用同一版本。在有存储服务的一端生成邀请，在另一端粘贴。新设备仍需对方批准。请只向可信设备共享邀请，结束后关闭通道。'),
              const SizedBox(height: 12),
              const Text(
                  '主动启用后会连接 iroh 的公共协调与中继服务，尝试 UDP 打洞，无法直连时通过中继传输。连接地址和流量等元数据可能对服务方可见。不会更改路由器，也不会开放管理台。'),
              const SizedBox(height: 18),
              if (s.busy) const LinearProgressIndicator(),
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SelectableText(s.status)),
              if (s.invitation != null) ...[
                if (s.invitation!.length < 1800)
                  LocalQr(s.invitation!, semanticLabel: '异地邀请二维码'),
                OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: s.invitation!));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制临时邀请，请只发送给可信设备')));
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('复制邀请'))
              ],
              if (s.running)
                OutlinedButton.icon(
                    onPressed: s.stop,
                    icon: const Icon(Icons.link_off),
                    label: const Text('关闭通道'))
              else if (Platform.isWindows) ...[
                OutlinedButton.icon(
                    onPressed: s.busy ? null : () => s.start(widget.bridge),
                    icon: const Icon(Icons.add_link),
                    label: const Text('生成临时邀请')),
                const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Divider()),
                TextField(
                    controller: code,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: '收到的邀请',
                        suffixIcon: IconButton(
                            tooltip: '粘贴邀请',
                            icon: const Icon(Icons.content_paste),
                            onPressed: () async {
                              final value =
                                  await Clipboard.getData('text/plain');
                              if (mounted && value?.text != null) {
                                code.text = value!.text!;
                              }
                            }))),
                const SizedBox(height: 12),
                OutlinedButton(
                    onPressed: s.busy
                        ? null
                        : () => s.start(widget.bridge, code: code.text),
                    child: const Text('连接并验证设备'))
              ] else
                const Text('当前平台可继续使用已配置的直连地址与自建中继。')
            ]));
  }
}
