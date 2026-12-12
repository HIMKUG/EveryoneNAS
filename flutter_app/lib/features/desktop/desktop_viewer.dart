import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/window_chrome.dart';
import '../../theme/appearance_controller.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../widgets/windows_title_bar.dart';
import '../library/workspace.dart';
import 'session_panel.dart';

enum _Phase { ready, pending, active, closed }

// 远程桌面查看/控制端。
// 主任务：发起「仅查看」或「请求控制」申请、清晰展示等待 45s 倒计时语义与对端授予的实际权限，
// 始终在顶栏保留高对比「断开 / 返回」出口，切到后台自动释放按键并结束会话。
class DesktopViewer extends StatefulWidget {
  const DesktopViewer({super.key, required this.bridge, required this.peer});

  final LanVaultBridge bridge;
  final PairedPeerModel peer;

  @override
  State<DesktopViewer> createState() => _DesktopViewerState();
}

class _DesktopViewerState extends State<DesktopViewer>
    with WidgetsBindingObserver {
  late final LanVaultBridge _bridge;
  final _focus = FocusNode(debugLabel: 'remote desktop');
  final _events = <Map<String, Object?>>[];
  final _keysDown = <String>{};
  final _buttonsDown = <int, String>{};
  Offset _position = Offset.zero;
  _Phase _phase = _Phase.ready;
  String? _session;
  String? _reason;
  bool _requestedControl = false;
  bool _control = false;
  bool _sending = false;
  int _pollFailures = 0;
  int _seq = 0;
  ui.Image? _frame;
  Timer? _pollTimer;
  Timer? _inputTimer;
  Timer? _approvalTimer;

  bool get _interactive =>
      _pollFailures == 0 && _control && _frame != null && _session != null;

  @override
  void initState() {
    super.initState();
    _bridge = widget.bridge;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_phase == _Phase.ready || _phase == _Phase.closed) return;
    if (state == AppLifecycleState.inactive) {
      _releaseInput();
      _focus.unfocus();
    } else if (state != AppLifecycleState.resumed) {
      _finish('应用已进入后台，本次连接已结束。');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _closeRemote(String id) async {
    try {
      await _bridge.desktopClose(id);
    } catch (error) {
      // The host expires a disconnected viewer on its short heartbeat lease.
      debugPrint('Desktop close failed: ${error.runtimeType}');
    }
  }

  void _stop() {
    if (_phase == _Phase.active) {
      Library.activity(_bridge, '桌面协助结束 · ${widget.peer.deviceName}');
    }
    _pollTimer?.cancel();
    _inputTimer?.cancel();
    _approvalTimer?.cancel();
    _events.clear();
    _keysDown.clear();
    _buttonsDown.clear();
    _frame?.dispose();
    _frame = null;
    _control = false;
    _phase = _Phase.closed;
    final id = _session;
    _session = null;
    if (id != null) unawaited(_closeRemote(id));
  }

  void _finish(String reason) {
    if (!mounted || _phase == _Phase.closed) return;
    setState(() {
      _reason = reason;
      _stop();
    });
  }

  void _fail(Object error) {
    final message = error.toString().toLowerCase();
    if (message.contains('not accepting desktop requests')) {
      _finish('请对方在 Windows「远程桌面」页打开“共享本机桌面”，点击“允许本次连接请求”后再试。');
    } else if (message.contains('remote desktop is busy')) {
      _finish('对方正在处理其他连接，请稍后再试。');
    } else if (message.contains('does not support desktop sharing')) {
      _finish('对方的服务版本不支持远程桌面，请先更新。');
    } else if (message.contains('pair with the target device') ||
        message.contains('no longer paired')) {
      _finish('请先从本机发起配对，再连接对方桌面。');
    } else if (error is FormatException || error is TypeError) {
      _finish('无法读取远程桌面数据，请确认双方的软件版本兼容。');
    } else if (error is TimeoutException) {
      _finish('远程桌面响应超时，请检查网络连接。');
    } else {
      _finish(LanVaultBridge.formatUserError(error));
    }
  }

  void _exit() {
    setState(_stop);
    Navigator.of(context).pop();
  }

  Future<void> _request(bool control) async {
    if (_phase != _Phase.ready) return;
    setState(() {
      _requestedControl = control;
      _phase = _Phase.pending;
    });
    _approvalTimer =
        Timer(const Duration(seconds: 45), () => _finish('等待超过 45 秒，连接请求已过期。'));
    try {
      final id = await _bridge.desktopRequest(widget.peer.deviceId, control);
      if (!mounted || _phase != _Phase.pending) {
        await _closeRemote(id);
        return;
      }
      _session = id;
      await _poll(id);
    } catch (error) {
      _fail(error);
    }
  }

  // Do not add desktop frames to Flutter's global image cache.
  Future<ui.Image> _decode(String encoded) async {
    const maxEncodedLength = ((2 * 1024 * 1024 + 2) ~/ 3) * 4;
    if (encoded.length > maxEncodedLength) {
      throw const FormatException('桌面帧过大');
    }
    final buffer =
        await ui.ImmutableBuffer.fromUint8List(base64Decode(encoded));
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width > 4096 || descriptor.height > 4096) {
        throw const FormatException('远程画面尺寸超出范围');
      }
      codec = await descriptor.instantiateCodec();
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<void> _poll(String id) async {
    if (_session != id) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      _finish('已离开远程桌面，本次连接已结束。');
      return;
    }
    // Schedule the next request only after decoding this one. A slow link
    // cannot accumulate outstanding frame downloads or reorder their results.
    final elapsed = Stopwatch()..start();
    try {
      final response = await _bridge
          .desktopPoll(id, _seq)
          .timeout(const Duration(seconds: 7));
      if (_session != id) return;
      if (_pollFailures != 0) setState(() => _pollFailures = 0);
      switch (response['status']) {
        case 'pending':
          if (_phase != _Phase.pending) {
            _finish('对端已停止共享。');
            return;
          }
        case 'active':
          _approvalTimer?.cancel();
          final allowed = _requestedControl && response['control'] == true;
          final encoded = response['jpeg_base64'] as String?;
          final seq = response['seq'] as int;
          final next =
              encoded != null && seq > _seq ? await _decode(encoded) : null;
          if (_session != id) {
            next?.dispose();
            return;
          }
          if (_control && !allowed) {
            next?.dispose();
            _finish('对端已撤销控制权限。');
            return;
          }
          if (_phase != _Phase.active || next != null || _control != allowed) {
            final enteringActive = _phase != _Phase.active;
            if (enteringActive) {
              Library.activity(_bridge,
                  '桌面协助开始 · ${widget.peer.deviceName} · ${allowed ? "控制" : "只读"}');
            }
            setState(() {
              _phase = _Phase.active;
              _control = allowed;
              if (next != null) {
                _frame?.dispose();
                _frame = next;
                _seq = seq;
              }
            });
          }
        default:
          _finish(_phase == _Phase.pending ? '对端未批准本次连接。' : '本次桌面共享已结束。');
          return;
      }
      final interval = _phase == _Phase.active ? 150 : 700;
      _pollTimer = Timer(Duration(milliseconds: interval) - elapsed.elapsed,
          () => unawaited(_poll(id)));
    } catch (error) {
      if (_session != id) return;
      final transient = error is TimeoutException ||
          RegExp('connection reset|timed out|connection closed|network unreachable|error sending request',
                  caseSensitive: false)
              .hasMatch(error.toString());
      // Retry status reads only within this same session. Never replay input.
      if (transient &&
          _pollFailures < 2 &&
          !_sending &&
          _events.isEmpty &&
          _keysDown.isEmpty &&
          _buttonsDown.isEmpty) {
        setState(() => _pollFailures++);
        _pollTimer = Timer(Duration(milliseconds: 250 * _pollFailures),
            () => unawaited(_poll(id)));
        return;
      }
      _fail(error);
    }
  }

  void _enqueue(Map<String, Object?> event) {
    if (!_interactive) return;
    if (event['type'] == 'move' && _events.lastOrNull?['type'] == 'move') {
      _events.last = event;
      return;
    }
    if (_events.length >= 64) {
      _finish('网络响应过慢，已断开以避免积压操作。');
      return;
    }
    _events.add(event);
    if (!_sending) {
      _inputTimer ??= Timer(const Duration(milliseconds: 40), _flush);
    }
  }

  Future<void> _flush() async {
    _inputTimer = null;
    final id = _session;
    if (id == null || !_interactive || _events.isEmpty) return;
    final batch = _events.toList(growable: false);
    _events.clear();
    _sending = true;
    try {
      await _bridge.desktopInput(id, batch).timeout(const Duration(seconds: 4));
    } catch (error) {
      // Never replay a batch after an uncertain acknowledgement.
      _fail(error);
    } finally {
      _sending = false;
      if (_events.isNotEmpty) {
        _inputTimer = Timer(const Duration(milliseconds: 40), _flush);
      }
    }
  }

  void _button(String button, bool down) {
    _enqueue({
      'type': 'button',
      'button': button,
      'down': down,
      'x': _position.dx,
      'y': _position.dy
    });
  }

  void _releaseInput() {
    for (final button in _buttonsDown.values.toList()) {
      _button(button, false);
    }
    _buttonsDown.clear();
    for (final key in _keysDown.toList()) {
      _enqueue({'type': 'key', 'key': key, 'down': false});
    }
    _keysDown.clear();
  }

  void _pointer(PointerEvent event, Size size) {
    if (!_interactive ||
        size.isEmpty ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive) {
      return;
    }
    final point = event.localPosition;
    _position = Offset((point.dx / size.width).clamp(0.0, 1.0),
        (point.dy / size.height).clamp(0.0, 1.0));
    if (event is PointerDownEvent) {
      if (_buttonsDown.isNotEmpty) return;
      _focus.requestFocus();
      final button = switch (event.buttons) {
        kPrimaryButton => 'left',
        kSecondaryButton => 'right',
        kMiddleMouseButton => 'middle',
        _ => null,
      };
      if (button == null) return;
      _buttonsDown[event.pointer] = button;
      _button(button, true);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      final button = _buttonsDown.remove(event.pointer);
      if (button != null) _button(button, false);
    } else if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
      final steps = (event.scrollDelta.dy.abs() / 100).round().clamp(1, 10);
      _enqueue({
        'type': 'wheel',
        'delta': event.scrollDelta.dy > 0 ? -120 * steps : 120 * steps,
        'x': _position.dx,
        'y': _position.dy
      });
    } else if ((event is PointerHoverEvent && _focus.hasFocus) ||
        (event is PointerMoveEvent &&
            _buttonsDown.containsKey(event.pointer))) {
      _enqueue({'type': 'move', 'x': _position.dx, 'y': _position.dy});
    }
  }

  KeyEventResult _keyboard(FocusNode node, KeyEvent event) {
    if (!_interactive || !node.hasPrimaryFocus || event.synthesized) {
      return KeyEventResult.ignored;
    }
    final key = _keyCode(event.physicalKey);
    if (key == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent && _keysDown.add(key)) {
      _enqueue({'type': 'key', 'key': key, 'down': true});
    } else if (event is KeyUpEvent && _keysDown.remove(key)) {
      _enqueue({'type': 'key', 'key': key, 'down': false});
    }
    return KeyEventResult.handled;
  }

  bool _surfaceFocused = false;

  Widget _surface(ui.Image image) {
    final neu = NeuTheme.of(context);
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: image.width / image.height,
          child: LayoutBuilder(builder: (context, constraints) {
            final size = constraints.biggest;
            void handle(PointerEvent event) => _pointer(event, size);
            return Semantics(
              label: _interactive
                  ? '${widget.peer.deviceName} 远程桌面画面（可控制）'
                  : '${widget.peer.deviceName} 远程桌面画面（只读查看）',
              child: Focus(
                focusNode: _focus,
                canRequestFocus: _interactive,
                onFocusChange: (focused) {
                  if (_surfaceFocused != focused) {
                    setState(() => _surfaceFocused = focused);
                  }
                  if (!focused) _releaseInput();
                },
                onKeyEvent: _keyboard,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: _interactive && _surfaceFocused
                        ? Border.all(color: neu.warning, width: 2)
                        : null,
                  ),
                  child: Listener(
                    key: const ValueKey('desktop-surface'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: handle,
                    onPointerUp: handle,
                    onPointerCancel: handle,
                    onPointerHover: handle,
                    onPointerMove: handle,
                    onPointerSignal: handle,
                    child: RawImage(
                        image: image,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.low),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  void _resetForRetry() {
    setState(() {
      _reason = null;
      _seq = 0;
      _pollFailures = 0;
      _phase = _Phase.ready;
    });
  }

  Widget _prompt() {
    final waiting = _phase == _Phase.pending || _phase == _Phase.active;
    final (title, detail) = switch (_phase) {
      _Phase.ready => (
          '远程桌面',
          '请对方在 Windows「远程桌面」页打开“共享本机桌面”并允许本次请求。对方确认后开始共享，也可以只允许查看。'
        ),
      _Phase.pending => (
          '等待对方确认',
          _requestedControl
              ? '已请求查看并控制桌面，45 秒内未确认将自动取消。'
              : '已请求查看桌面，45 秒内未确认将自动取消。'
        ),
      _Phase.active => ('对方已确认', '正在接收第一帧画面…'),
      _Phase.closed => ('连接已结束', _reason ?? '本次桌面共享已结束。'),
    };
    final peer = widget.peer;
    return SessionPanel(
      heading: title,
      description: detail,
      waiting: waiting,
      facts: [
        (Icons.devices_outlined, '设备 ID', peer.deviceId),
        (Icons.desktop_windows_outlined, '操作系统', peer.osType),
        if (peer.ip case final host?)
          (Icons.language_rounded, '连接地址', formatEndpoint(host, peer.port)),
        if (_phase == _Phase.ready)
          (Icons.verified_user_outlined, '授权方式', '每次由对方确认'),
      ],
      actions: [
        if (_phase == _Phase.ready) ...[
          NeuButton(
            size: ControlSize.large,
            label: '仅查看',
            icon: Icons.visibility_outlined,
            tone: NeuButtonTone.primary,
            onPressed: () => _request(false),
          ),
          NeuButton(
            size: ControlSize.large,
            label: '请求控制',
            icon: Icons.mouse_outlined,
            onPressed: () => _request(true),
          ),
        ] else if (_phase == _Phase.closed)
          NeuButton(
            size: ControlSize.medium,
            label: '重新申请连接',
            onPressed: _resetForRetry,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final peer = widget.peer;
    final frame = _frame;
    final open = _phase == _Phase.pending || _phase == _Phase.active;
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _stop();
      },
      child: Scaffold(
        backgroundColor: neu.canvas,
        body: SafeArea(
            child: Column(children: [
          if (WindowChrome.isSupported &&
              AppearanceScope.maybeOf(context) != null)
            const WindowsTitleBar(showRailSeam: false),
          Container(
              decoration: BoxDecoration(
                  color: neu.surface,
                  border: Border(bottom: BorderSide(color: neu.dividerSubtle))),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(children: [
                AppSvgIcon(AppIconGlyph.remoteDesktop,
                    size: 19, color: neu.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(
                        peer.deviceName.trim().isEmpty
                            ? peer.deviceId
                            : peer.deviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium)),
                if (_phase == _Phase.active || _phase == _Phase.pending)
                  NeuStatusBadge(
                      label: _phase == _Phase.pending
                          ? '等待确认'
                          : _pollFailures > 0
                              ? '正在重连'
                              : _control
                                  ? '允许控制'
                                  : '只读查看',
                      tone: _phase == _Phase.pending
                          ? NeuStatusTone.accent
                          : (_pollFailures > 0 || _control)
                              ? NeuStatusTone.warning
                              : NeuStatusTone.healthy),
                const SizedBox(width: 10),
                NeuButton(
                    size: ControlSize.small,
                    label: open ? '断开' : '返回',
                    tone: open ? NeuButtonTone.danger : NeuButtonTone.neutral,
                    onPressed: _exit),
              ])),
          Expanded(child: frame != null ? _surface(frame) : _prompt()),
          if (_phase==_Phase.active&&_requestedControl&&!_control)
            const Padding(padding:EdgeInsets.all(10),child:Text('对方仅批准了只读查看权限，鼠标和键盘控制未启用。')),
          if (_interactive)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: neu.surface,
                border: Border(top: BorderSide(color: neu.dividerSubtle)),
              ),
              child: Text(
                Theme.of(context).platform == TargetPlatform.android ||
                        Theme.of(context).platform == TargetPlatform.iOS
                    ? '当前已授予控制权限：点按画面可操控远程指针，切到后台将自动断开。'
                    : '当前已授予控制权限：点击画面后可使用鼠标和键盘，切到后台将自动断开。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ])),
      ),
    );
  }
}

// USB HID keyboard usages map to physical positions, independent of the local
// keyboard layout. Deliberately exclude Meta, media and system-control keys.
String? _keyCode(PhysicalKeyboardKey key) {
  final usage = key.usbHidUsage;
  if (usage >= PhysicalKeyboardKey.keyA.usbHidUsage &&
      usage <= PhysicalKeyboardKey.keyZ.usbHidUsage) {
    return 'Key${String.fromCharCode(65 + usage - PhysicalKeyboardKey.keyA.usbHidUsage)}';
  }
  if (usage >= PhysicalKeyboardKey.digit1.usbHidUsage &&
      usage <= PhysicalKeyboardKey.digit0.usbHidUsage) {
    return 'Digit${(1 + usage - PhysicalKeyboardKey.digit1.usbHidUsage) % 10}';
  }
  if (usage >= PhysicalKeyboardKey.f1.usbHidUsage &&
      usage <= PhysicalKeyboardKey.f12.usbHidUsage) {
    return 'F${1 + usage - PhysicalKeyboardKey.f1.usbHidUsage}';
  }
  return _specialKeys[key];
}

final _specialKeys = {
  PhysicalKeyboardKey.enter: 'Enter',
  PhysicalKeyboardKey.backspace: 'Backspace',
  PhysicalKeyboardKey.space: 'Space',
  PhysicalKeyboardKey.tab: 'Tab',
  PhysicalKeyboardKey.escape: 'Escape',
  PhysicalKeyboardKey.shiftLeft: 'ShiftLeft',
  PhysicalKeyboardKey.shiftRight: 'ShiftRight',
  PhysicalKeyboardKey.controlLeft: 'ControlLeft',
  PhysicalKeyboardKey.controlRight: 'ControlRight',
  PhysicalKeyboardKey.altLeft: 'AltLeft',
  PhysicalKeyboardKey.altRight: 'AltRight',
  PhysicalKeyboardKey.arrowUp: 'ArrowUp',
  PhysicalKeyboardKey.arrowDown: 'ArrowDown',
  PhysicalKeyboardKey.arrowLeft: 'ArrowLeft',
  PhysicalKeyboardKey.arrowRight: 'ArrowRight',
  PhysicalKeyboardKey.pageUp: 'PageUp',
  PhysicalKeyboardKey.pageDown: 'PageDown',
  PhysicalKeyboardKey.home: 'Home',
  PhysicalKeyboardKey.end: 'End',
  PhysicalKeyboardKey.insert: 'Insert',
  PhysicalKeyboardKey.delete: 'Delete',
  PhysicalKeyboardKey.minus: 'Minus',
  PhysicalKeyboardKey.equal: 'Equal',
  PhysicalKeyboardKey.bracketLeft: 'BracketLeft',
  PhysicalKeyboardKey.bracketRight: 'BracketRight',
  PhysicalKeyboardKey.backslash: 'Backslash',
  PhysicalKeyboardKey.semicolon: 'Semicolon',
  PhysicalKeyboardKey.quote: 'Quote',
  PhysicalKeyboardKey.backquote: 'Backquote',
  PhysicalKeyboardKey.comma: 'Comma',
  PhysicalKeyboardKey.period: 'Period',
  PhysicalKeyboardKey.slash: 'Slash',
};
