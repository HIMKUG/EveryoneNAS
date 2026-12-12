import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// A single aperture across the whole Navigator, including its overlays.
/// Only the transparent light layer repaints, and only during movement.
class WorkspaceLight extends StatefulWidget {
  const WorkspaceLight({super.key, required this.child, required this.launch});
  final Widget child;
  final ValueNotifier<double> launch;
  @override
  State<WorkspaceLight> createState() => _WorkspaceLightState();
}

class _WorkspaceLightState extends State<WorkspaceLight>
    with TickerProviderStateMixin {
  late final _travel = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 125), value: 1);
  late final _level = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
      reverseDuration: const Duration(milliseconds: 360));
  Offset _from = Offset.zero, _target = Offset.zero;
  Offset get _current => Offset.lerp(
      _from, _target, Curves.easeOutCubic.transform(_travel.value))!;
  void _steer(Offset p) {
    if (p == _target && !_level.isDismissed) return;
    _from = _level.isDismissed ? p : _current;
    _target = p;
    _travel.forward(from: 0);
    _level.forward();
  }

  @override
  void dispose() {
    _travel.dispose();
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
        onExit: (_) => _level.reverse(),
        child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: reduce ? null : (e) => _steer(e.localPosition),
            onPointerDown: reduce ? null : (e) => _steer(e.localPosition),
            onPointerMove: reduce ? null : (e) => _steer(e.localPosition),
            onPointerUp: (_) => _level.reverse(),
            onPointerCancel: (_) => _level.reverse(),
            child: Stack(fit: StackFit.expand, children: [
              widget.child,
              Positioned.fill(
                  child: IgnorePointer(
                      child: RepaintBoundary(
                          child: CustomPaint(
                key: const ValueKey('workspace-light'),
                painter: _WindowLight(
                    dark: Theme.of(context).brightness == Brightness.dark,
                    strength: _level,
                    travel: _travel,
                    position: () => _current,
                    launch: widget.launch,
                    reduce: reduce),
              )))),
            ])));
  }
}

class _WindowLight extends CustomPainter {
  _WindowLight(
      {required this.dark,
      required this.strength,
      required this.travel,
      required this.position,
      required this.launch,
      required this.reduce})
      : super(repaint: Listenable.merge([strength, travel, launch]));
  final bool dark, reduce;
  final Animation<double> strength, travel;
  final Offset Function() position;
  final ValueNotifier<double> launch;
  @override
  void paint(Canvas c, Size s) {
    if (s.isEmpty) return;
    final rect = Offset.zero & s;
    final t = reduce ? 1.0 : launch.value;
    final phase = ((t - .76) / .24).clamp(0.0, 1.0);
    final arrival = math.sin(math.pi * phase);
    final intensity = reduce ? 0.0 : strength.value;
    final rest = Offset(.70 * s.width, .10 * s.height);
    final cursor = Offset.lerp(rest, position(), intensity)!;
    final origin = Offset.lerp(Offset(s.width * .50, s.height * .72), cursor,
        Curves.easeOutCubic.transform(phase))!;
    final radius = math.max(s.width * .51, s.height * .72);
    // A diffuse reflection and a wider grazing highlight share the same
    // light source. The main axis runs continuously across panel seams.
    final white = Colors.white.withValues(alpha: 0);
    final black = Colors.black.withValues(alpha: 0);
    c.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(colors: [
            Colors.white.withValues(
                alpha: (dark ? .055 : .13) +
                    intensity * (dark ? .060 : .04) +
                    .17 * arrival),
            white,
          ]).createShader(Rect.fromCircle(center: origin, radius: radius)));
    c.save();
    c.clipRect(rect);
    c.translate(origin.dx, origin.dy);
    c.rotate(.45 + (origin.dx / s.width - .5) * .23);
    final world = rect.longestSide * 2;
    final stripe = Rect.fromLTRB(-radius, -world, radius, world);
    final glow = Colors.white.withValues(
        alpha: (dark ? .026 : .07) + .042 * intensity + .10 * arrival);
    final shadow = Colors.black.withValues(
        alpha: dark ? .068 + intensity * .04 : .042 + intensity * .023);
    c.drawRect(
        stripe,
        Paint()
          ..shader = LinearGradient(stops: const [
            0,
            .20,
            .36,
            .485,
            .525,
            .615,
            .67,
            .81,
            1
          ], colors: [
            black,
            shadow,
            black,
            glow,
            white,
            shadow,
            black,
            glow.withValues(alpha: glow.a * .50),
            white
          ]).createShader(stripe));
    c.restore();
  }

  @override
  bool shouldRepaint(_WindowLight old) =>
      old.dark != dark || old.reduce != reduce || old.launch != launch;
}
