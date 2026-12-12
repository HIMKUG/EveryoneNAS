import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/window_chrome.dart';
import '../theme/appearance_controller.dart';
import '../theme/neu_theme.dart';
import '../theme/theme_reveal.dart';

// Windows 桌面端通顶自绘标题栏。
// 职责：承接品牌线稿与名称（片头落点坐标）、全局搜索入口、日夜切换揭示触发器和原生窗口三键。
// 比例与排版：背景色在 NeuTokens.railWidth 处与下方通顶侧栏无缝齐平过渡；品牌区左内距 22px 视觉锚定侧栏；
// 右侧按钮与居中搜索条精确回传 Win32 客户区排除矩形，其余区域保留原生拖动与双击最大化。
class WindowsTitleBar extends StatefulWidget {
  const WindowsTitleBar({
    super.key,
    this.centerWidget,
    this.showRailSeam,
  });

  /// 标题栏高度（逻辑像素），同时决定原生侧拖动条带的高度。
  static const double height = 54.0;

  /// 居中显示的交互控件（例如桌面宽屏全局搜索按钮）。
  final Widget? centerWidget;

  /// 是否在 [NeuTokens.railWidth] 处绘制侧栏/内容区无缝色带分界；未指定时按是否存在 [centerWidget] 推断。
  final bool? showRailSeam;

  @override
  State<WindowsTitleBar> createState() => _WindowsTitleBarState();
}

class _WindowsTitleBarState extends State<WindowsTitleBar> {
  final GlobalKey _controlsKey = GlobalKey(debugLabel: 'CaptionControls');
  final GlobalKey _centerKey = GlobalKey(debugLabel: 'CaptionCenter');
  // 全屏子路由（如远程桌面/文件中心）临时接管原生标题栏拖拽区，退出后恢复主壳控制区与搜索入口排除矩形。
  static final _bars = <_WindowsTitleBarState>[];
  bool _maximized = false;
  double? _reportedHeight;
  List<Rect> _reportedExclusions = const <Rect>[];

  @override
  void initState() {
    super.initState();
    _bars.add(this);
    _activate();
  }

  void _activate() {
    _reportedHeight = null;
    WindowChrome.attach(onMaximizedChanged: _onMaximizedChanged);
    unawaited(
      WindowChrome.isMaximized().then((value) {
        if (!mounted || value == _maximized) return;
        setState(() => _maximized = value);
      }),
    );
  }

  @override
  void dispose() {
    final wasActive = _bars.last == this;
    _bars.remove(this);
    if (wasActive && _bars.isEmpty) {
      WindowChrome.detach();
    } else if (wasActive) {
      final previous = _bars.last;
      previous._activate();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (previous.mounted) previous._syncCaptionMetrics();
      });
    }
    super.dispose();
  }

  void _onMaximizedChanged(bool value) {
    if (!mounted || value == _maximized) return;
    setState(() => _maximized = value);
  }

  void _syncCaptionMetrics() {
    if (_bars.last != this) return;
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.hasSize) return;

    final List<Rect> exclusions = <Rect>[];
    for (final key in <GlobalKey>[_controlsKey, _centerKey]) {
      final RenderObject? box = key.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        final Offset origin =
            root.globalToLocal(box.localToGlobal(Offset.zero));
        exclusions.add(origin & box.size);
      }
    }

    final double height = root.size.height;
    if (height == _reportedHeight &&
        listEquals<Rect>(exclusions, _reportedExclusions)) {
      return;
    }
    _reportedHeight = height;
    _reportedExclusions = exclusions;
    unawaited(
      WindowChrome.setCaptionMetrics(
        captionHeight: height,
        exclusions: exclusions,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final appearance = AppearanceScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncCaptionMetrics();
    });

    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: Container(
        width: MediaQuery.sizeOf(context).width,
        height: WindowsTitleBar.height,
        padding: const EdgeInsets.only(left: 22, right: 8),
        decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: neu.dividerSubtle.withValues(alpha: 0.45),
              ),
            ),
            gradient: LinearGradient(
                colors: [neu.chromeSurface, neu.canvas],
                stops: List.filled(
                    2,
                    !(widget.showRailSeam ?? (widget.centerWidget != null))
                        ? 0.0
                        : NeuTokens.railWidth /
                            MediaQuery.sizeOf(context).width))),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: BrandLogoFull(height: 32),
                  ),
                ),
                Padding(
                  key: _controlsKey,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      KeyedSubtree(
                        key: const ValueKey<String>('CaptionThemeToggle'),
                        child: Builder(
                          builder: (buttonContext) => _CaptionButton(
                            icon: neu.isDark
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined,
                            label: neu.isDark ? '切换到日间模式' : '切换到夜间模式',
                            isAppControl: true,
                            onPressed: () {
                              final nextMode = neu.isDark
                                  ? ThemeModePreference.light
                                  : ThemeModePreference.dark;
                              ThemeRevealHost.of(buttonContext).reveal(
                                buttonContext,
                                () => appearance.setThemeMode(nextMode),
                              );
                            },
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 20,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        color: neu.hairlineBorder,
                      ),
                      _CaptionButton(
                        icon: Icons.remove_rounded,
                        label: '最小化',
                        onPressed: () => unawaited(WindowChrome.minimize()),
                      ),
                      _CaptionButton(
                        icon: _maximized
                            ? Icons.filter_none_rounded
                            : Icons.crop_square_rounded,
                        label: _maximized ? '向下还原' : '最大化',
                        iconSize: 14,
                        onPressed: () =>
                            unawaited(WindowChrome.toggleMaximize()),
                      ),
                      _CaptionButton(
                        icon: Icons.close_rounded,
                        label: '关闭',
                        destructive: true,
                        onPressed: () => unawaited(WindowChrome.close()),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.centerWidget != null)
              KeyedSubtree(
                key: _centerKey,
                child: widget.centerWidget!,
              ),
          ],
        ),
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.iconSize = 16,
    this.destructive = false,
    this.isAppControl = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final double iconSize;
  final bool destructive;
  final bool isAppControl;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  // 尺寸例外（四段式）：
  // 默认规则：桌面可点控件最小高度为 36px（medium）；
  // 这里为何偏离：遵循 Windows 11 标题栏窗口控制按钮惯例，42×32 在 54px 标题栏内保留上下呼吸留白；
  // 只在什么条件生效：仅 Windows 桌面无边框标题栏的窗口三键与日夜切换按钮；
  // 怎样确认没有误伤：所有按钮均纳入 Win32 客户区排除矩形且支持键盘 Tab/Enter/Space 与完整 Tooltip。
  static const double _buttonWidth = 42;
  static const double _buttonHeight = 32;
  static const Offset _destructivePressedOffset = Offset(0, 1);

  final FocusNode _focusNode = FocusNode(debugLabel: 'CaptionButton');
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus == _focused) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      widget.onPressed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Color _background(NeuTheme neu) {
    if (widget.destructive) {
      if (_pressed) {
        return const Color(0xFFA82317);
      }
      if (_hovered) {
        return const Color(0xFFC42B1C);
      }
      return Colors.transparent;
    }
    if (_pressed) return neu.surfacePressed;
    if (_hovered) return neu.insetSurface;
    return Colors.transparent;
  }

  Color _foreground(NeuTheme neu) {
    // 窗口关闭键悬停/按压使用高对比深红底配纯白图标（对比度 ≥5.5:1），避免暗色/浅色皮肤下前景色翻转发糊。
    if (widget.destructive && (_hovered || _pressed)) return Colors.white;
    return neu.textSecondary;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final Duration duration = NeuMotion.resolveState(context);
    final bool reduceMotion = NeuMotion.isReduced(context);
    final Offset pressedOffset =
        widget.destructive && _pressed && !reduceMotion
            ? _destructivePressedOffset
            : Offset.zero;

    return Semantics(
      button: true,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        waitDuration: const Duration(milliseconds: 500),
        child: Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKey,
          child: MouseRegion(
            cursor: widget.isAppControl
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() {
              _hovered = false;
              _pressed = false;
            }),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _pressed = true),
              onTapUp: (_) => setState(() => _pressed = false),
              onTapCancel: () => setState(() => _pressed = false),
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: duration,
                curve: NeuMotion.resolveStateCurve(context),
                transform: Matrix4.translationValues(
                  pressedOffset.dx,
                  pressedOffset.dy,
                  0,
                ),
                width: _buttonWidth,
                height: _buttonHeight,
                decoration: BoxDecoration(
                  color: _background(neu),
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                  border: Border.all(
                    color: _focused ? neu.accent : Colors.transparent,
                    width: 1.5,
                  ),
                ),
                child: Center(
                  child: Icon(
                    widget.icon,
                    size: widget.iconSize,
                    color: _foreground(neu),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
