import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../theme/brand_mark.dart';

// 启动开场片头（3 秒日出揭示）：
// 职责：首次至第 5 次启动时由轨道日出连续揭开已挂载的真实工作台，并将双盘 NAS 线稿精确落位到
// 真实标题栏坐标，随后淡入 EveryoneNAS 字标；不阻塞底层挂载，支持点击跳过 / Esc / Space 及系统减弱动效。
class IntroFilm extends StatefulWidget {
  const IntroFilm(
      {super.key, required this.onFinished, this.landing, this.onProgress});
  final GlobalKey? landing;
  final ValueChanged<double>? onProgress;

  final VoidCallback onFinished;
  static const duration = Duration(seconds: 3);

  @override
  State<IntroFilm> createState() => _IntroFilmState();
}

class _IntroFilmState extends State<IntroFilm>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock;
  late Timer _deadline;
  bool _finished = false;
  bool _reducedScheduled = false;
  Rect? _target;
  void _tick() {
    widget.onProgress?.call(_clock.value);
    if (_clock.value < .68 || widget.landing == null) return;
    final anchor = widget.landing!.currentContext?.findRenderObject();
    if (anchor is RenderBox && anchor.attached && anchor.hasSize) {
      _target = Rect.fromPoints(anchor.localToGlobal(Offset.zero),
          anchor.localToGlobal(anchor.size.bottomRight(Offset.zero)));
    }
  }

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(vsync: this, duration: IntroFilm.duration)
      ..addListener(_tick)
      ..forward();
    // Completion must not depend on an extra frame after the three-second
    // boundary, for example when the desktop window is briefly occluded.
    _deadline = Timer(IntroFilm.duration, _finish);
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _deadline.cancel();
    _clock.stop();
    widget.onFinished();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_reducedScheduled && MediaQuery.disableAnimationsOf(context)) {
      _reducedScheduled = true;
      _deadline.cancel();
      _clock.stop();
      widget.onProgress?.call(1.0);
      // 减弱动态效果开启时不再冻结空等 3 秒，仅做极短驻留后直达已挂载工作台。
      _deadline = Timer(const Duration(milliseconds: 220), _finish);
    }
  }

  @override
  void dispose() {
    _deadline.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _finish,
        const SingleActivator(LogicalKeyboardKey.space): _finish,
        const SingleActivator(LogicalKeyboardKey.enter): _finish,
      },
      child: Focus(
        autofocus: true,
        child: Stack(fit: StackFit.expand, children: [
          const ModalBarrier(dismissible: false),
          if (reduced)
            const IntroFilmFrame(progress: .8)
          else
            AnimatedBuilder(
              animation: _clock,
              builder: (_, __) =>
                  IntroFilmFrame(progress: _clock.value, landing: _target),
            ),
          AnimatedBuilder(
              animation: _clock,
              builder: (_, child) {
                final opacity =
                    reduced ? 1.0 : 1 - _step(.72, .81, _clock.value);
                final hidden = opacity <= 0.01;
                return IgnorePointer(
                  ignoring: hidden,
                  child: ExcludeFocus(
                    excluding: hidden,
                    child: ExcludeSemantics(
                      excluding: hidden,
                      child: Opacity(opacity: opacity, child: child),
                    ),
                  ),
                );
              },
              child: SafeArea(
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Material(
                      color: const Color(0x70080808),
                      borderRadius: BorderRadius.circular(24),
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xD9FFFFFF),
                          minimumSize: Size(0, isNarrow ? 48 : 36),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        onPressed: _finish,
                        icon: const Icon(Icons.skip_next_rounded, size: 18),
                        label: const Text('跳过'),
                      ),
                    ),
                  ),
                ),
              )),
        ]),
      ),
    );
  }
}

double _step(double a, double b, double t) {
  final k = ((t - a) / (b - a)).clamp(0.0, 1.0);
  return k * k * (3 - 2 * k);
}

/// A deterministic shot at a normalized time, useful for preview and tests.
class IntroFilmFrame extends StatefulWidget {
  const IntroFilmFrame({super.key, required this.progress, this.landing});
  final Rect? landing;
  final double progress;
  @override
  State<IntroFilmFrame> createState() => _IntroFilmFrameState();
}

class _IntroFilmFrameState extends State<IntroFilmFrame> {
  static final _program = ui.FragmentProgram.fromAsset('shaders/orbit.frag');
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final program = await _program;
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (e) {
      // Some older software renderers have no runtime-effect support.
      debugPrint('EveryoneNAS intro using vector backdrop: $e');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.progress.clamp(0.0, 1.0);
    final reveal = _step(.422, .587, t);
    final settle = math.pow(1 - _step(.43, .92, t), 2).toDouble();
    final arrival = _step(.765, .957, t);
    final dissolve = _step(.795, .985, t);
    return RepaintBoundary(child: LayoutBuilder(builder: (context, bounds) {
      final size = bounds.biggest;
      final unit = size.shortestSide;
      final shortViewport = size.height < 520;
      final start = Rect.fromCenter(
          center: Offset(
              size.width / 2,
              size.height * (shortViewport ? .38 : .47) -
                  unit * (shortViewport ? .06 : .095)),
          width: unit * ((shortViewport ? .16 : .19) + .14 * settle),
          height: unit * ((shortViewport ? .16 : .19) + .14 * settle));
      final target = widget.landing;
      // At rest use the exact header bounds. Even sin(pi) has a small
      // residual that can push a stroke off its pixel when rasterized.
      final flight = arrival == 1 && target != null
          ? target
          : Rect.lerp(start, target ?? start, arrival)!;
      final center = arrival == 1
          ? flight.center
          : flight.center
              .translate(0, -math.sin(math.pi * arrival) * unit * .055);
      final ink = Color.lerp(const Color(0xfffafafa),
          Theme.of(context).colorScheme.onSurface, _step(.886, .953, t))!;
      final sky = ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            .26,
            .64,
            .10,
            0,
            0,
            .26,
            .64,
            .10,
            0,
            0,
            .26,
            .64,
            .10,
            0,
            0,
            0,
            0,
            0,
            1,
            0
          ]),
          child: CustomPaint(
              painter: _OrbitPainter(t, _shader), willChange: true));
      return Semantics(
          label: 'EveryoneNAS',
          child: Stack(fit: StackFit.expand, children: [
            // Reveal the actual live navigator from the sunrise, then leave the
            // single moving mark precisely over the hidden mark in the title bar.
            if (dissolve == 0)
              sky
            else if (dissolve < 1)
              ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) {
                    final sun = Offset(rect.width * .5, rect.height * .72);
                    final radius = math.sqrt(math.pow(rect.width * .5, 2) +
                        math.pow(rect.height * .72, 2));
                    final edge = (dissolve * 1.50 - .25);
                    return RadialGradient(colors: [
                      Colors.white
                          .withValues(alpha: 1 - _step(0, .25, dissolve)),
                      Colors.white
                          .withValues(alpha: 1 - _step(.74, 1, dissolve))
                    ], stops: [
                      (edge - .29).clamp(0.0, 1.0),
                      (edge + .29).clamp(0.0, 1.0)
                    ]).createShader(
                        Rect.fromCircle(center: sun, radius: radius));
                  },
                  child: sky),
            Positioned.fromRect(
                rect: Rect.fromCenter(
                    center: center, width: flight.width, height: flight.height),
                child: Opacity(
                    opacity: reveal * (target == null ? 1 - dissolve : 1),
                    child: CustomPaint(painter: NasMark(ink)))),
          ]));
    }));
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.t, this.shader);
  final double t;
  final ui.FragmentShader? shader;
  static final _rng = math.Random(9173);
  static final _dust = List.generate(
      180,
      (_) => (
            angle: _rng.nextDouble() * math.pi * 2,
            near: _rng.nextDouble(),
            speed: .42 + _rng.nextDouble() * .68,
          ));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final unit = size.shortestSide;
    final settle = _step(0, .62, t);
    final pivot = Offset((.42 + .08 * settle) * size.width,
        size.height * (.49 + .21 * settle + .024 * t));
    final radius =
        math.max(size.width * .85, size.height * .80) * (1.27 - .27 * settle);
    final tilt = -.55 * (1 - settle);
    final angle = (-.34 + .34 * _step(0, .47, t)) * size.width / radius;
    final light = .13 + .87 * _step(.015, .43, t) - .46 * _step(.54, .87, t);
    final center = pivot + Offset(-math.sin(tilt), math.cos(tilt)) * radius;
    final sun = center +
        Offset(math.sin(tilt + angle), -math.cos(tilt + angle)) * radius;

    canvas.save();
    canvas.clipRect(rect);
    if (shader case final effect?) {
      effect
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, t)
        ..setFloat(3, pivot.dx)
        ..setFloat(4, pivot.dy)
        ..setFloat(5, radius)
        ..setFloat(6, tilt)
        ..setFloat(7, angle)
        ..setFloat(8, light);
      canvas.drawRect(rect, Paint()..shader = effect);
    } else {
      _fallback(canvas, rect, center, radius, sun);
    }

    if (t < .61) _orbits(canvas, size, sun, tilt);
    if (t > .32 && t < .86) _sparks(canvas, size, sun);
    final reveal = _step(.425, .58, t);
    if (reveal > 0) {
      _halo(canvas, Offset(size.width * .5, size.height * .47 - unit * .095),
          unit * .265, const Color(0xFF367CFF), reveal * .25);
      final width = math.min(size.width * .755, unit * .738);
      _title(canvas, Offset(size.width * .5, size.height * .47 + unit * .065),
          width);
    }
    if (t < .085) {
      canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.black.withValues(alpha: 1 - _step(0, .085, t)));
    }
    canvas.restore();
  }

  void _halo(
      Canvas canvas, Offset point, double radius, Color color, double opacity) {
    canvas.drawCircle(
        point,
        radius,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(point, radius,
              [color.withValues(alpha: opacity), color.withValues(alpha: 0)]));
  }

  void _fallback(
      Canvas canvas, Rect rect, Offset center, double radius, Offset sun) {
    canvas.drawRect(rect, Paint()..color = const Color(0xFF050D1C));
    final ink = Paint()..color = const Color(0x887993BF);
    for (final star in _dust) {
      canvas.drawCircle(
          rect.center +
              Offset.fromDirection(
                  star.angle, star.near * rect.longestSide * .65),
          star.speed,
          ink);
    }
    canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(center, radius, const [
            Color(0xFF030612),
            Color(0xFF05122D),
            Color(0xFF2965B3),
            Color(0xFFE0FAFF)
          ], const [
            0,
            .93,
            .994,
            1
          ]));
    _halo(canvas, sun, rect.shortestSide * .37, const Color(0xFF3D95FE), .56);
    _halo(canvas, sun, rect.shortestSide * .11, const Color(0xFFFFFFE7), .92);
  }

  void _orbits(Canvas canvas, Size size, Offset sun, double tilt) {
    final u = size.shortestSide;
    final brightness = _step(.02, .17, t) * (1 - _step(.43, .58, t));
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    canvas.save();
    canvas.translate(sun.dx, sun.dy);
    canvas.rotate(tilt);
    for (int i = 0; i < 8; i++) {
      final side = i.isEven ? -1.0 : 1.0;
      final lane = i ~/ 2;
      final h = u * (.13 + .16 * lane + .04 * math.sin(i * 2.4));
      final w = size.width * (.29 + .152 * lane + .048 * math.cos(i * 2.0));
      final arc = Path()
        ..moveTo(w * side, u * .19)
        ..cubicTo(w * side * 1.08, -h, side * w * .26, -h * .9, 0, 0);
      final metric = arc.computeMetrics().first;
      final head = _step(.0 + .032 * i, .425 + .012 * i, t);
      final tail = _step(.155 + .022 * i, .487 + .008 * i, t);
      if (head <= tail) continue;
      final color =
          i % 3 == 0 ? const Color(0xFFFFDDB0) : const Color(0xFF78DBFF);
      for (int j = 0; j < 5; j++) {
        final a = tail + (head - tail) * (j / 5);
        final b = tail + (head - tail) * ((j + 1) / 5);
        final path = metric.extractPath(metric.length * a, metric.length * b);
        ink
          ..strokeWidth = u * .0012
          ..color = color.withValues(alpha: brightness * (.06 + .12 * j));
        canvas.drawPath(path, ink);
      }
      final point = metric.getTangentForOffset(metric.length * head)!.position;
      _halo(canvas, point, u * .017, color, .40 * brightness);
      canvas.drawCircle(point, u * .0022,
          Paint()..color = Colors.white.withValues(alpha: brightness));
    }
    canvas.restore();
  }

  void _sparks(Canvas canvas, Size size, Offset sun) {
    final u = size.shortestSide;
    final travel = _step(.32, .81, t);
    final energy = _step(.35, .465, t) * (1 - _step(.51, .855, t));
    final ink = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    // Perspective divide gives close particles a longer exposure streak.
    for (final p in _dust) {
      final z = 1.28 - p.near * .72 - travel * .56;
      if (z < .05) continue;
      final k = travel * p.speed / z;
      final r = k * u * .61;
      final point = Offset.fromDirection(p.angle, r);
      final start = sun + point;
      final alpha = (energy * (.2 + p.near * .60) * (1 - _step(.52, 1.4, k)))
          .clamp(0.0, 1.0);
      ink
        ..color = const Color(0xFFDEEDFF).withValues(alpha: alpha)
        ..strokeWidth = u * (.00065 + .001 * p.near);
      canvas.drawLine(start, start + point * (.019 / z), ink);
    }
  }

  // Custom all-capital lettering in one-em coordinates keeps the title
  // independent of font-loading order on first launch.
  static final _letter = <String, Path>{
    'E': Path()
      ..moveTo(.68, 0)
      ..lineTo(0, 0)
      ..lineTo(0, 1)
      ..lineTo(.68, 1)
      ..moveTo(0, .48)
      ..lineTo(.56, .48),
    'V': Path()
      ..moveTo(0, 0)
      ..lineTo(.39, 1)
      ..lineTo(.78, 0),
    'R': Path()
      ..moveTo(0, 1)
      ..lineTo(0, 0)
      ..lineTo(.41, 0)
      ..cubicTo(.82, 0, .82, .56, .41, .56)
      ..lineTo(0, .56)
      ..moveTo(.35, .56)
      ..lineTo(.72, 1),
    'Y': Path()
      ..moveTo(0, 0)
      ..lineTo(.39, .56)
      ..lineTo(.78, 0)
      ..moveTo(.39, .56)
      ..lineTo(.39, 1),
    'O': Path()..addOval(const Rect.fromLTWH(0, -.012, .85, 1.024)),
    'N': Path()
      ..moveTo(0, 1)
      ..lineTo(0, 0)
      ..lineTo(.74, 1)
      ..lineTo(.74, 0),
    'A': Path()
      ..moveTo(0, 1)
      ..lineTo(.4, 0)
      ..lineTo(.8, 1)
      ..moveTo(.15, .66)
      ..lineTo(.65, .66),
    'S': Path()
      ..moveTo(.68, .12)
      ..cubicTo(.41, -.13, 0, -.005, 0, .24)
      ..cubicTo(0, .62, .69, .36, .69, .74)
      ..cubicTo(.69, 1.05, .24, 1.1, 0, .87),
  };

  void _title(Canvas canvas, Offset center, double width) {
    const text = 'EVERYONENAS';
    final open = _step(.46, .88, t);
    final sweep = _step(.49, .84, t);
    final ascent = width / 12.5;
    final pitch =
        (width - ascent * .72) / (text.length - 1) * (1.14 - .14 * open);
    for (int i = 0; i < text.length; i++) {
      final alpha =
          _step(.45 + i * .009, .596 + i * .009, t) * (1 - _step(.74, .82, t));
      if (alpha <= 0) continue;
      final path = _letter[text[i]]!;
      final x = (i - 5) * pitch;
      final blue = i >= 8;
      final glint = (1 - ((i * .1 - sweep) * 6).abs()).clamp(0.0, 1.0);
      Color tint(int c) =>
          Color.lerp(Color(c), Colors.white, glint)!.withValues(alpha: alpha);
      canvas.save();
      canvas.translate(center.dx + x, center.dy + ascent * (.55 - alpha * .55));
      canvas.scale(ascent);
      canvas.translate(-path.getBounds().center.dx, -.5);
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.bevel
            ..strokeWidth = blue ? 0.143 : 0.113
            ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 1), [
              tint(blue ? 0xFFE7FDFF : 0xFFFFFFFF),
              tint(blue ? 0xFF53DCF9 : 0xFFE7F0FF),
              tint(blue ? 0xFF4586EE : 0xFF9DB9DF),
            ], const [
              0,
              .52,
              1
            ]));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.shader != shader;
}
