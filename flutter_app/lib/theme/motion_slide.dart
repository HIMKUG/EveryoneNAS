import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'neu_theme.dart';

class SlideSwitchViewport extends StatefulWidget {
  const SlideSwitchViewport({
    required this.index,
    required this.children,
    this.axis = Axis.horizontal,
    this.keepAlive = true,
    super.key,
  }) : assert(index >= 0 && index < children.length);

  final int index;
  final List<Widget> children;
  final Axis axis;
  final bool keepAlive;

  @override
  State<SlideSwitchViewport> createState() => _SlideSwitchViewportState();
}

class _SlideSwitchViewportState extends State<SlideSwitchViewport>
    with SingleTickerProviderStateMixin {
  late int _index;
  late AnimationController _controller;
  double _startOffset = 0;
  double _startOpacity = 0;
  final Map<int, Widget> _mountedChildren = <int, Widget>{};
  final Set<int> _visitedPages = <int>{};

  @override
  void initState() {
    super.initState();
    _index = widget.index;
    _visitedPages.add(_index);
    _controller = AnimationController(vsync: this);
    _controller.addStatusListener(_handleStatus);
  }

  @override
  void didUpdateWidget(covariant SlideSwitchViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.children, widget.children)) {
      _mountedChildren.clear();
      _visitedPages
        ..clear()
        ..add(_index);
    }
    if (_index == widget.index) return;

    final direction = widget.index > _index ? 1.0 : -1.0;
    final progress = Curves.easeOutCubic.transform(_controller.value);
    final currentOffset =
        _controller.isAnimating ? _startOffset * (1 - progress) : 0.0;
    final currentOpacity = _controller.isAnimating
        ? _startOpacity + (1 - _startOpacity) * progress
        : 0.0;
    _index = widget.index;
    _visitedPages.add(_index);
    if (NeuMotion.isReduced(context)) {
      _controller.stop();
      _controller.value = 0;
      _startOffset = 0;
      _startOpacity = 0;
      return;
    }

    final startOffset =
        currentOffset.abs() < 0.5 ? 5 * direction : currentOffset;
    final startOpacity = currentOffset.abs() < 0.5 ? 0.0 : currentOpacity;
    _controller.stop();
    _controller.value = 0;
    _startOffset = startOffset;
    _startOpacity = startOpacity;
    setState(() {});
    _controller.forward(from: 0);
  }

  void _handleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _startOffset = 0;
    _startOpacity = 0;
    _controller.value = 0;
    if (mounted) setState(() {});
    unawaited(_synchronizeChildren());
  }

  Future<void> _synchronizeChildren() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final nextChildren = <int, Widget>{};
    for (var pageIndex = 0; pageIndex < widget.children.length; pageIndex++) {
      if (widget.keepAlive
          ? !_visitedPages.contains(pageIndex)
          : pageIndex != _index) {
        continue;
      }
      final child = widget.children[pageIndex];
      nextChildren[pageIndex] = identical(_mountedChildren[pageIndex], child)
          ? _mountedChildren[pageIndex]!
          : child;
    }
    if (!mounted) return;
    setState(() {
      _mountedChildren
        ..clear()
        ..addAll(nextChildren);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = NeuMotion.scaleDuration(
      const Duration(milliseconds: 90),
      NeuMotion.resolveSpeed(context),
      reduced: NeuMotion.isReduced(context),
    );
    unawaited(_synchronizeChildren());
  }

  @override
  void deactivate() {
    if (widget.keepAlive) _mountedChildren.clear();
    super.deactivate();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.keepAlive) {
      _mountedChildren
        ..clear()
        ..[_index] = widget.children[_index];
    } else {
      // The current page must exist on the very first frame (and immediately
      // after a reduced-motion switch) instead of waiting for the post-frame
      // synchronize pass.
      _mountedChildren.putIfAbsent(
        _index,
        () => widget.children[_index],
      );
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          for (final entry in _mountedChildren.entries)
            _buildMountedPage(entry),
        ],
      ),
    );
  }

  Widget _buildMountedPage(MapEntry<int, Widget> entry) {
    final isCurrent = entry.key == _index;
    final reduced = NeuMotion.isReduced(context);
    final progress = Curves.easeOutCubic.transform(_controller.value);
    final animating = _controller.isAnimating;
    final opacity = reduced || !animating
        ? 1.0
        : _startOpacity + (1 - _startOpacity) * progress;
    final offsetValue = reduced || !animating
        ? 0.0
        : _startOffset * (1 - progress);
    // Keep previous pages alive for their state, but never paint them on top of
    // the active page. Previously every mounted page stayed fully visible in
    // the Stack, so switching storage/transfer/settings stacked all pages.
    return Offstage(
      offstage: !isCurrent,
      child: Transform.translate(
        offset: isCurrent
            ? (widget.axis == Axis.horizontal
                ? Offset(offsetValue, 0)
                : Offset(0, offsetValue))
            : Offset.zero,
        child: Opacity(
          opacity: isCurrent ? opacity.clamp(0.0, 1.0) : 1.0,
          child: ExcludeSemantics(
            excluding: !isCurrent,
            child: TickerMode(
              enabled: isCurrent,
              child: KeyedSubtree(
                key: ValueKey<int>(entry.key),
                child: entry.value,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NeuSlidePageRoute<T> extends PageRoute<T> {
  NeuSlidePageRoute({
    required this.builder,
    super.settings,
    Color? modalBarrierColor,
    String? barrierLabel,
  })  : _barrierColor = modalBarrierColor,
        _barrierLabel = barrierLabel;

  final WidgetBuilder builder;
  @override
  bool get maintainState => true;

  @override
  bool get allowSnapshotting => true;

  Duration _transitionDuration = NeuMotion.reducedDuration;
  Duration _reverseTransitionDuration = NeuMotion.reducedDuration;
  final Color? _barrierColor;
  final String? _barrierLabel;

  @override
  Color? get barrierColor => _barrierColor;

  @override
  String? get barrierLabel => _barrierLabel;

  @override
  bool get opaque => true;

  @override
  bool get barrierDismissible => false;

  @override
  Duration get transitionDuration => _transitionDuration;

  @override
  Duration get reverseTransitionDuration => _reverseTransitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final content = builder(context);
    final reduced = NeuMotion.isReduced(context);
    final speed = NeuMotion.resolveSpeed(context);
    final duration = NeuMotion.scaleDuration(
      NeuMotion.pageEnterDuration,
      speed,
      reduced: reduced,
    );
    final reverseDuration = NeuMotion.scaleDuration(
      NeuMotion.pageExitDuration,
      speed,
      reduced: reduced,
    );
    _transitionDuration = duration;
    _reverseTransitionDuration = reverseDuration;
    final theme = Theme.of(context);
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) => ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ColoredBox(color: theme.scaffoldBackgroundColor),
              SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).animate(CurvedAnimation(
                  parent: animation,
                  curve: reduced ? Curves.linear : NeuMotion.appleSheetCurve,
                )),
                child: child,
              ),
            ],
          ),
        ),
        child: ColoredBox(
          color: theme.scaffoldBackgroundColor,
          child: content,
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}
