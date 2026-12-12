import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/window_chrome.dart';
import '../../theme/appearance_controller.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../widgets/windows_title_bar.dart';
import 'session_panel.dart';

// 远程桌面共享端（仅 Windows）。
// 主任务：明确开启待命、核对来访设备 ID 后在「拒绝 / 仅允许查看 / 允许查看和控制」间做出授权，
// 并在共享期间始终提供醒目的危险色「立即停止共享」按钮；切离页面或隐藏窗口自动断开。
class DesktopHost extends StatefulWidget {
  const DesktopHost({super.key, required this.bridge});

  final LanVaultBridge bridge;

  @override
  State<DesktopHost> createState() => _DesktopHostState();
}

class _DesktopHostState extends State<DesktopHost> with WidgetsBindingObserver {
  Timer? _timer;
  int _generation = 0;
  bool _armed = false;
  String? _respondingAction;
  Map<String, dynamic>? _request;
  Map<String, dynamic>? _session;
  String? _notice;
  NeuStatusTone _noticeTone = NeuStatusTone.accent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _stop('窗口已隐藏，本次共享已结束');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    if (_armed) unawaited(_closeNative(++_generation));
    super.dispose();
  }

  Future<void> _closeNative(int generation) async {
    try {
      await widget.bridge.desktopHostStop();
    } catch (error) {
      if (mounted && _generation == generation) {
        setState(() {
          _notice = '已停止发送画面。连接关闭失败，请等待会话超时。';
          _noticeTone = NeuStatusTone.warning;
        });
      }
    }
  }

  void _stop(String message, {NeuStatusTone tone = NeuStatusTone.accent}) {
    if (!_armed) return;
    _timer?.cancel();
    setState(() {
      _armed = false;
      _request = null;
      _session = null;
      _respondingAction = null;
      _notice = message;
      _noticeTone = tone;
    });
    unawaited(_closeNative(++_generation));
  }

  void _start() {
    if (_armed) return;
    if (!widget.bridge.serverRunningNotifier.value) {
      setState(() {
        _notice = '本机存储服务尚未启动，请先在「设置 > 服务与诊断」或存储页启用服务后再允许远程桌面连接。';
        _noticeTone = NeuStatusTone.warning;
      });
      return;
    }
    setState(() {
      _notice = null;
      _noticeTone = NeuStatusTone.accent;
      _armed = true;
    });
    unawaited(_poll(++_generation));
  }

  bool _current(int generation) =>
      mounted && _armed && generation == _generation;

  Future<void> _poll(int generation) async {
    if (!_current(generation)) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      _stop('已离开共享页面，连接已关闭');
      return;
    }
    try {
      final result = await widget.bridge.desktopHostPoll();
      if (!_current(generation)) return;
      final requests = result['requests'] as List;
      final request = requests.firstOrNull as Map<String, dynamic>?;
      final session = result['session'] as Map<String, dynamic>?;
      if (_session != null && session == null) {
        _stop('对方已断开或本次共享已到期');
        return;
      }
      if (_request?['id'] != request?['id'] ||
          _session?['id'] != session?['id'] ||
          _session?['control'] != session?['control']) {
        setState(() {
          _session = session;
          _request = request;
        });
      }
      _timer = Timer(Duration(milliseconds: session == null ? 600 : 150),
          () => _poll(generation));
    } catch (error) {
      if (_current(generation)) {
        _stop(
          '请确认本机存储服务已启动。${LanVaultBridge.formatUserError(error)}',
          tone: NeuStatusTone.danger,
        );
      }
    }
  }

  Future<void> _respond({required bool accept, bool control = false}) async {
    final request = _request;
    if (_respondingAction != null || request == null || !_armed) return;
    _timer?.cancel();
    final generation = ++_generation;
    final actionKey = !accept ? 'reject' : (control ? 'control' : 'view');
    setState(() => _respondingAction = actionKey);
    try {
      final requestId = request['id']?.toString() ?? '';
      await widget.bridge.desktopHostRespond(requestId,
          accept: accept, control: control);
      if (!_current(generation)) return;
      if (!accept) {
        _stop('已拒绝本次连接请求');
        return;
      }
      setState(() {
        _respondingAction = null;
        _session = {...request, 'control': control};
        _request = null;
      });
      // Show the sharing status and stop button before capturing any frame.
      await WidgetsBinding.instance.endOfFrame;
      if (_current(generation)) await _poll(generation);
    } catch (error) {
      if (_current(generation)) {
        _stop(LanVaultBridge.formatUserError(error), tone: NeuStatusTone.danger);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    final peer = _session ?? _request;
    final sharing = _session != null;
    final controlling = peer?['control'] == true;
    final responding = _respondingAction != null;
    final peerName = peer?['device_name']?.toString() ?? '已配对设备';
    final peerId = peer?['device_id']?.toString() ?? '';
    final heading = peer == null
        ? (_armed ? '等待已配对设备' : '共享本机桌面')
        : peerName;
    final description = sharing
        ? (controlling
            ? '对方可查看主屏幕、操作鼠标和键盘。请移开（勿最小化）本窗口并打开目标程序；对方无法操作 EveryoneNAS 自身。'
            : '对方正在查看主屏幕，无法操作鼠标和键盘。请勿最小化本窗口，最小化将自动结束共享。')
        : peer != null
            ? (controlling
                ? '对方申请查看并控制主屏幕（含鼠标与键盘输入）。请核对设备身份后再决定仅允许查看或授予控制权限。'
                : '对方申请查看主屏幕，请先关闭敏感窗口并核对设备身份。')
            : _armed
                ? '请对方在「远程桌面」页选择本机并发来连接请求。你逐次确认后才会发送画面。'
                : '启动本机存储服务后，允许已配对设备发来请求。你确认前不会发送画面。';
    final status = sharing
        ? (controlling ? '共享中 · 允许控制' : '共享中 · 仅查看')
        : _request != null
            ? '等待你的确认'
            : _armed
                ? '等待连接'
                : '未共享';
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _stop('已离开共享页面，本次共享已结束');
      },
      child: Scaffold(
        backgroundColor: neu.canvas,
        body: SafeArea(
          child: Column(children: [
            if (WindowChrome.isSupported &&
                AppearanceScope.maybeOf(context) != null)
              const WindowsTitleBar(showRailSeam: false),
            DecoratedBox(
              decoration: BoxDecoration(
                  color: neu.surface,
                  border: Border(bottom: BorderSide(color: neu.dividerSubtle))),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  NeuButton(
                    size: ControlSize.small,
                    tone: NeuButtonTone.quiet,
                    glyph: AppIconGlyph.back,
                    label: '返回远程桌面',
                    onPressed: () {
                      _stop(sharing ? '共享已结束' : '已停止等待连接');
                      Navigator.of(context).pop();
                    },
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '共享本机桌面',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  NeuStatusBadge(
                    label: status,
                    tone: sharing
                        ? NeuStatusTone.danger
                        : _request != null
                            ? NeuStatusTone.warning
                            : _armed
                                ? NeuStatusTone.accent
                                : NeuStatusTone.neutral,
                  ),
                ]),
              ),
            ),
            Expanded(
              child: SessionPanel(
                heading: heading,
                description: description,
                waiting: _armed && _request == null && !sharing,
                sharing: sharing,
                notice: _notice,
                noticeTone: sharing ? NeuStatusTone.danger : _noticeTone,
                facts: [
                  if (peer != null && peerId.isNotEmpty)
                    (Icons.devices_outlined, '设备 ID', peerId),
                  (Icons.desktop_windows_outlined, '共享范围', '整个主屏幕'),
                  (Icons.schedule_rounded, '单次授权', '最长 30 分钟'),
                  (Icons.cancel_presentation_rounded, '结束共享', '离开页面或最小化窗口'),
                ],
                actions: [
                  if (!_armed)
                    NeuButton(
                      size: ControlSize.large,
                      label: '允许本次连接请求',
                      tone: NeuButtonTone.primary,
                      glyph: AppIconGlyph.remoteDesktop,
                      onPressed: _start,
                    )
                  else if (_request != null && !sharing) ...[
                    NeuButton(
                      label: '拒绝',
                      loading: _respondingAction == 'reject',
                      onPressed:
                          responding ? null : () => _respond(accept: false),
                    ),
                    NeuButton(
                      label: '仅允许查看',
                      tone: NeuButtonTone.primary,
                      loading: _respondingAction == 'view',
                      onPressed:
                          responding ? null : () => _respond(accept: true),
                    ),
                    if (controlling)
                      NeuButton(
                        label: '允许查看和控制',
                        tone: NeuButtonTone.danger,
                        loading: _respondingAction == 'control',
                        onPressed: responding
                            ? null
                            : () => _respond(accept: true, control: true),
                      ),
                  ] else
                    NeuButton(
                      label: sharing ? '立即停止共享' : '停止等待',
                      icon: Icons.stop_circle_outlined,
                      tone:
                          sharing ? NeuButtonTone.danger : NeuButtonTone.neutral,
                      onPressed: () =>
                          _stop(sharing ? '已停止共享' : '已停止等待连接'),
                    ),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
