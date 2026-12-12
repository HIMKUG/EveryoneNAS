import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/window_chrome.dart';
import '../widgets/windows_title_bar.dart';
import 'neu_theme.dart';

enum NeuToastTone { info, success, warning, error }

// 非阻塞短通知层（NeuToast）：
// 职责：承载保存成功、复制完成、轻度警告与可忽略瞬态错误提示，不打断当前焦点和滚动位置；
// 桌面端悬浮右上角标题栏下方，移动端避开底部五项导航栏（bottom: 84），点击即可提前关闭。
abstract final class NeuToast {
  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;

  static void info(BuildContext context, String message) {
    show(context, message, tone: NeuToastTone.info);
  }

  static void success(BuildContext context, String message) {
    show(context, message, tone: NeuToastTone.success);
  }

  static void warning(BuildContext context, String message) {
    show(context, message, tone: NeuToastTone.warning);
  }

  static void error(BuildContext context, String message) {
    show(
      context,
      message,
      tone: NeuToastTone.error,
      duration: const Duration(milliseconds: 4200),
    );
  }

  static void show(
    BuildContext context,
    String message, {
    NeuToastTone tone = NeuToastTone.info,
    Duration duration = const Duration(milliseconds: 2800),
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    dismiss();

    late final OverlayEntry entry;
    void scheduleDismiss() {
      _dismissTimer?.cancel();
      _dismissTimer = Timer(duration, () {
        if (_activeEntry == entry) {
          dismiss();
        }
      });
    }

    entry = OverlayEntry(
      builder: (overlayContext) => _NeuToastOverlay(
        message: message,
        tone: tone,
        onHoverChanged: (hovering) {
          if (_activeEntry != entry) return;
          if (hovering) {
            _dismissTimer?.cancel();
          } else {
            scheduleDismiss();
          }
        },
        onDismiss: () {
          if (_activeEntry == entry) {
            dismiss();
          }
        },
      ),
    );

    entry.addListener(() {
      if (!entry.mounted && _activeEntry == entry) {
        _dismissTimer?.cancel();
        _dismissTimer = null;
        _activeEntry = null;
      }
    });
    _activeEntry = entry;
    overlay.insert(entry);
    scheduleDismiss();
  }

  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (_activeEntry?.mounted == true) {
      _activeEntry!.remove();
    }
    _activeEntry = null;
  }
}

class _NeuToastOverlay extends StatefulWidget {
  const _NeuToastOverlay({
    required this.message,
    required this.tone,
    required this.onDismiss,
    this.onHoverChanged,
  });

  final String message;
  final NeuToastTone tone;
  final VoidCallback onDismiss;
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<_NeuToastOverlay> createState() => _NeuToastOverlayState();
}

class _NeuToastOverlayState extends State<_NeuToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  late final Animation<double> _scale;
  late final CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: NeuMotion.pressDuration,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: NeuMotion.pressCurve,
    );
    _opacity = _curved;
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.18),
      end: Offset.zero,
    ).animate(_curved);
    _scale = Tween<double>(begin: 0.94, end: 1.0).animate(_curved);
    _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = NeuMotion.resolvePress(context);
    _curved.curve = NeuMotion.resolvePressCurve(context);
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  (IconData, Color, Color) _resolveVisual(NeuTheme neu) {
    return switch (widget.tone) {
      NeuToastTone.info => (
          Icons.info_outline_rounded,
          neu.accent,
          neu.accentSoft,
        ),
      NeuToastTone.success => (
          Icons.check_circle_rounded,
          neu.healthy,
          neu.healthySoft,
        ),
      NeuToastTone.warning => (
          Icons.warning_amber_rounded,
          neu.warning,
          neu.folderGoldSoft,
        ),
      NeuToastTone.error => (
          Icons.error_outline_rounded,
          neu.danger,
          neu.dangerSoft,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final neu = NeuTheme.of(context);
    final reduced = NeuMotion.isReduced(context);
    final (icon, accentColor, badgeBg) = _resolveVisual(neu);

    final toastCard = Semantics(
      liveRegion: true,
      container: true,
      button: true,
      hint: '点击关闭提示',
      label: widget.message,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => widget.onHoverChanged?.call(true),
        onExit: (_) => widget.onHoverChanged?.call(false),
        child: GestureDetector(
          onTap: widget.onDismiss,
          child: Material(
            color: neu.transparent,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: neu.surface,
                borderRadius: const BorderRadius.all(
                  Radius.circular(NeuRadius.group),
                ),
                border: Border.all(
                  color: neu.hairlineBorder,
                  width: 1,
                ),
                boxShadow: neu.extrudedShadows,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                    ),
                    child: Icon(icon, size: 17, color: accentColor),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      widget.message,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: neu.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: neu.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Widget animatedToast = toastCard;
    if (!reduced) {
      animatedToast = SlideTransition(
        position: _slide,
        child: ScaleTransition(
          scale: _scale,
          child: toastCard,
        ),
      );
    }

    final topOffset = WindowChrome.isSupported
        ? WindowsTitleBar.height + 12
        : 20.0;

    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Positioned(
      top: isWide ? topOffset : null,
      right: isWide ? 24 : 16,
      left: isWide ? null : 16,
      bottom: isWide ? null : (keyboardInset > 0 ? keyboardInset + 16 : 84),
      child: SafeArea(
        child: Align(
          alignment: isWide ? Alignment.topRight : Alignment.bottomCenter,
          child: FadeTransition(
            opacity: _opacity,
            child: animatedToast,
          ),
        ),
      ),
    );
  }
}
