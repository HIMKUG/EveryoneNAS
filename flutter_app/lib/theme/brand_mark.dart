import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// A two-bay desktop NAS in three-quarter view. All parts are strokes.
/// Draw the profile once for the app, the vector master and launcher sizes.
class NasMark extends CustomPainter {
  const NasMark(this.ink);
  final Color ink;

  static void _trace(_Outline pen, double extent) {
    if (extent < 19) {
      pen
        ..move(5, 23)
        ..quad(5, 17, 11, 17)
        ..line(43, 17)
        ..quad(49, 17, 49, 23)
        ..line(49, 50)
        ..quad(49, 56, 43, 56)
        ..line(11, 56)
        ..quad(5, 56, 5, 50)
        ..close()
        ..move(7, 18)
        ..line(21, 8)
        ..line(54, 8)
        ..quad(60, 8, 60, 14)
        ..line(60, 44)
        ..line(48, 54)
        ..move(16, 30)
        ..line(37, 30)
        ..move(16, 43)
        ..line(37, 43);
      return;
    }
    // The front bezel is wider than it is tall. Its top and bottom
    // tangents are shared with the folded lid and the right side.
    pen
      ..move(12, 17)
      ..line(39, 17)
      ..quad(47, 17, 47, 25)
      ..line(47, 48)
      ..quad(47, 56, 39, 56)
      ..line(12, 56)
      ..quad(4, 56, 4, 48)
      ..line(4, 25)
      ..quad(4, 17, 12, 17)
      ..close()
      ..move(7, 18.5)
      ..line(19, 9.5)
      ..quad(21, 8, 25, 8)
      ..line(51, 8)
      ..quad(60, 8, 60, 17)
      ..line(60, 39)
      ..quad(60, 44, 56, 47)
      ..line(44, 54.5);
    if (extent >= 36) {
      pen
        ..move(45, 20)
        ..line(56, 12)
        ..move(53.5, 29)
        ..line(53.5, 38);
    }
    // The bay pulls and the two small drive lights remain optically separate.
    for (final y in [30.0, 43.0]) {
      pen
        ..move(13, y)
        ..line(29, y)
        ..move(37, y)
        ..line(37.35, y);
    }
  }

  static double _weight(double extent) => extent < 19
      ? 5.8
      : extent < 30
          ? 4.25
          : 3.45;

  static String svg({String color = '#161616'}) {
    final outline = _Outline();
    _trace(outline, 64);
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">'
        '<title>EveryoneNAS</title><path d="${outline.d}" fill="none" stroke="$color" '
        'stroke-width="${_weight(64)}" stroke-linecap="round" stroke-linejoin="round"/></svg>';
  }

  static final _paths = <double, ui.Path>{};
  @override
  void paint(Canvas canvas, Size size) {
    final extent = size.shortestSide;
    final outline = _paths.putIfAbsent(
        extent < 19
            ? 16
            : extent < 36
                ? 28
                : 64, () {
      final geometry = _Outline();
      _trace(geometry, extent);
      return geometry.path;
    });
    canvas.save();
    canvas.translate((size.width - extent) / 2, (size.height - extent) / 2);
    canvas.scale(extent / 64);
    canvas.drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _weight(extent)
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(NasMark oldDelegate) => ink != oldDelegate.ink;
}

class _Outline {
  final path = ui.Path();
  final d = StringBuffer();
  void move(double x, double y) {
    path.moveTo(x, y);
    d.write('M$x $y');
  }

  void line(double x, double y) {
    path.lineTo(x, y);
    d.write('L$x $y');
  }

  void quad(double a, double b, double x, double y) {
    path.quadraticBezierTo(a, b, x, y);
    d.write('Q$a $b $x $y');
  }

  void close() {
    path.close();
    d.write('Z');
  }
}

/// The real landing point follows the current platform's header and scale.
class BrandLanding extends InheritedWidget {
  const BrandLanding(
      {super.key,
      required this.target,
      required this.launch,
      required super.child});
  final ValueNotifier<double> launch;
  // The adjacent name is revealed after the travelling mark has cleared it.
  static Widget label(BuildContext context, Widget child) {
    final landing = context.dependOnInheritedWidgetOfExactType<BrandLanding>();
    if (landing == null || landing.target == null) return child;
    return ValueListenableBuilder<double>(
      valueListenable: landing.launch,
      child: child,
      builder: (context, t, content) => Opacity(
          opacity: Curves.easeOut.transform(((t - .95) / .05).clamp(0, 1)),
          child: content),
    );
  }

  final GlobalKey? target;
  static Widget mark(BuildContext context, Widget child) {
    final key =
        context.dependOnInheritedWidgetOfExactType<BrandLanding>()?.target;
    return Opacity(key: key, opacity: key == null ? 1 : 0, child: child);
  }

  @override
  bool updateShouldNotify(BrandLanding old) => target != old.target;
}
