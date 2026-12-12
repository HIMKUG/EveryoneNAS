import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'neu_theme.dart';

// 导航与工作台线性 SVG 图标系统。
// 设计依据：用户明确要求主导航采用成套功能性 SVG 与更大更粗的中文名称搭配，
// 替代纯文字列表与零散的 Material 实心/粗细不一图标；同时保留双盘 NAS 线稿作为品牌标志。
// 所有图标在 20×20 视口内统一采用 1.55（常态）/ 1.78（选中态）圆头圆角描边，
// 可见视觉外框落在 [2.5, 17.5] 区间，保证与思源黑体旧字形中文字面中心光学对齐，
// 并可导出标准 .svg 源文件至 assets/icons/，无需引入第三方 SVG 解析依赖。
enum AppIconGlyph {
  overview('overview', '总览'),
  devices('devices', '设备'),
  transfer('transfer', '传输'),
  remoteDesktop('remote_desktop', '远程桌面'),
  storage('storage', '存储'),
  backup('backup', '备份'),
  history('history', '历史版本'),
  settings('settings', '设置'),
  general('general', '常规与节点'),
  appearance('appearance', '外观与动效'),
  backupPolicy('backup_policy', '备份与容灾'),
  webSecurity('web_security', 'Web 访问与安全'),
  serviceDiag('service_diag', '服务与诊断'),
  about('about', '关于'),
  back('back', '返回'),
  search('search', '搜索'),
  chevronDown('chevron_down', '展开选项'),
  chevronRight('chevron_right', '进入详情'),
  more('more', '更多操作'),
  folder('folder', '文件夹'),
  schedule('schedule', '备份计划'),
  shieldCheck('shield_check', '数据健康'),
  plus('plus', '新建'),
  refresh('refresh', '刷新');

  const AppIconGlyph(this.assetName, this.semanticHint);
  final String assetName;
  final String semanticHint;
}

class AppSvgIcon extends StatelessWidget {
  const AppSvgIcon(
    this.glyph, {
    super.key,
    this.size = 17,
    this.color,
    this.active = false,
    this.strokeWidth,
    this.semanticLabel,
  });

  final AppIconGlyph glyph;
  final double size;
  final Color? color;
  final bool active;
  final double? strokeWidth;
  final String? semanticLabel;

  /// Exports a standalone 20×20 SVG document matching the exact Flutter path.
  static String toSvg(
    AppIconGlyph glyph, {
    String color = '#1A1A1A',
    double strokeWidth = 1.6,
  }) {
    final pen = _SvgPen();
    _traceGlyph(glyph, pen);
    final fillPart = pen.fillD.isEmpty
        ? ''
        : '<path d="${pen.fillD}" fill="$color" stroke="none"/>';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" '
        'width="20" height="20" fill="none">'
        '<title>${glyph.semanticHint}</title>'
        '$fillPart'
        '<path d="${pen.strokeD}" fill="none" stroke="$color" '
        'stroke-width="$strokeWidth" stroke-linecap="round" '
        'stroke-linejoin="round"/>'
        '</svg>';
  }

  @override
  Widget build(BuildContext context) {
    final resolvedColor = color ?? NeuTheme.of(context).textPrimary;
    final resolvedStroke = strokeWidth ?? (active ? 1.78 : 1.55);
    final painter = _AppSvgIconPainter(
      glyph: glyph,
      color: resolvedColor,
      strokeWidth: resolvedStroke,
      active: active,
    );
    final box = SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: painter),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: box);
    return Semantics(label: semanticLabel, child: box);
  }
}

class _AppSvgIconPainter extends CustomPainter {
  const _AppSvgIconPainter({
    required this.glyph,
    required this.color,
    required this.strokeWidth,
    required this.active,
  });

  final AppIconGlyph glyph;
  final Color color;
  final double strokeWidth;
  final bool active;

  static final Map<AppIconGlyph, ({ui.Path stroke, ui.Path fill, ui.Path tint})>
      _cache = <AppIconGlyph, ({ui.Path stroke, ui.Path fill, ui.Path tint})>{};

  static ({ui.Path stroke, ui.Path fill, ui.Path tint}) _resolve(
    AppIconGlyph glyph,
  ) {
    return _cache.putIfAbsent(glyph, () {
      final pen = _SvgPen();
      _traceGlyph(glyph, pen);
      return (stroke: pen.strokePath, fill: pen.fillPath, tint: pen.tintPath);
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final extent = math.min(size.width, size.height);
    if (extent <= 0) return;
    final data = _resolve(glyph);
    canvas.save();
    canvas.translate((size.width - extent) / 2, (size.height - extent) / 2);
    canvas.scale(extent / 20.0);

    // 选中态在封闭主体内叠一层极轻的半透明柔底（约 11%），强化当前页面定位而不破坏线性轻盈感。
    if (active && !data.tint.getBounds().isEmpty) {
      canvas.drawPath(
        data.tint,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: 0.11),
      );
    }

    if (!data.fill.getBounds().isEmpty) {
      canvas.drawPath(
        data.fill,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color,
      );
    }

    canvas.drawPath(
      data.stroke,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppSvgIconPainter oldDelegate) {
    return oldDelegate.glyph != glyph ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.active != active;
  }
}

class _SvgPen {
  final ui.Path strokePath = ui.Path();
  final ui.Path fillPath = ui.Path();
  final ui.Path tintPath = ui.Path();
  final StringBuffer strokeD = StringBuffer();
  final StringBuffer fillD = StringBuffer();

  void move(double x, double y) {
    strokePath.moveTo(x, y);
    strokeD.write('M${_f(x)} ${_f(y)}');
  }

  void line(double x, double y) {
    strokePath.lineTo(x, y);
    strokeD.write('L${_f(x)} ${_f(y)}');
  }

  void quad(double cx, double cy, double x, double y) {
    strokePath.quadraticBezierTo(cx, cy, x, y);
    strokeD.write('Q${_f(cx)} ${_f(cy)} ${_f(x)} ${_f(y)}');
  }

  void cubic(
      double c1x, double c1y, double c2x, double c2y, double x, double y) {
    strokePath.cubicTo(c1x, c1y, c2x, c2y, x, y);
    strokeD.write(
        'C${_f(c1x)} ${_f(c1y)} ${_f(c2x)} ${_f(c2y)} ${_f(x)} ${_f(y)}');
  }

  void close() {
    strokePath.close();
    strokeD.write('Z');
  }

  void rrect(double x, double y, double w, double h, double r,
      {bool tint = false}) {
    final rr = ui.RRect.fromRectAndRadius(
      Rect.fromLTWH(x, y, w, h),
      Radius.circular(r),
    );
    strokePath.addRRect(rr);
    if (tint) tintPath.addRRect(rr);
    final x2 = x + w;
    final y2 = y + h;
    final cr = math.min(r, math.min(w, h) / 2);
    strokeD.write(
      'M${_f(x + cr)} ${_f(y)}'
      'L${_f(x2 - cr)} ${_f(y)}'
      'Q${_f(x2)} ${_f(y)} ${_f(x2)} ${_f(y + cr)}'
      'L${_f(x2)} ${_f(y2 - cr)}'
      'Q${_f(x2)} ${_f(y2)} ${_f(x2 - cr)} ${_f(y2)}'
      'L${_f(x + cr)} ${_f(y2)}'
      'Q${_f(x)} ${_f(y2)} ${_f(x)} ${_f(y2 - cr)}'
      'L${_f(x)} ${_f(y + cr)}'
      'Q${_f(x)} ${_f(y)} ${_f(x + cr)} ${_f(y)}Z',
    );
  }

  void circle(double cx, double cy, double r,
      {bool filled = false, bool tint = false}) {
    final rect = Rect.fromCircle(center: Offset(cx, cy), radius: r);
    if (filled) {
      fillPath.addOval(rect);
      fillD.write(
        'M${_f(cx - r)} ${_f(cy)}'
        'A${_f(r)} ${_f(r)} 0 1 0 ${_f(cx + r)} ${_f(cy)}'
        'A${_f(r)} ${_f(r)} 0 1 0 ${_f(cx - r)} ${_f(cy)}Z',
      );
      return;
    }
    strokePath.addOval(rect);
    if (tint) tintPath.addOval(rect);
    strokeD.write(
      'M${_f(cx - r)} ${_f(cy)}'
      'A${_f(r)} ${_f(r)} 0 1 0 ${_f(cx + r)} ${_f(cy)}'
      'A${_f(r)} ${_f(r)} 0 1 0 ${_f(cx - r)} ${_f(cy)}Z',
    );
  }

  void arc(
    double cx,
    double cy,
    double r,
    double startRad,
    double sweepRad,
  ) {
    final rect = Rect.fromCircle(center: Offset(cx, cy), radius: r);
    strokePath.addArc(rect, startRad, sweepRad);
    final sx = cx + math.cos(startRad) * r;
    final sy = cy + math.sin(startRad) * r;
    final ex = cx + math.cos(startRad + sweepRad) * r;
    final ey = cy + math.sin(startRad + sweepRad) * r;
    final largeArc = sweepRad.abs() > math.pi ? 1 : 0;
    final sweepFlag = sweepRad >= 0 ? 1 : 0;
    strokeD.write(
      'M${_f(sx)} ${_f(sy)}A${_f(r)} ${_f(r)} 0 $largeArc $sweepFlag ${_f(ex)} ${_f(ey)}',
    );
  }

  void tintPoly(List<Offset> points) {
    if (points.isEmpty) return;
    tintPath.moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      tintPath.lineTo(points[i].dx, points[i].dy);
    }
    tintPath.close();
  }

  static String _f(double v) {
    final s = v.toStringAsFixed(2);
    if (s.endsWith('.00')) return s.substring(0, s.length - 3);
    if (s.endsWith('0')) return s.substring(0, s.length - 1);
    return s;
  }
}

void _traceGlyph(AppIconGlyph glyph, _SvgPen p) {
  switch (glyph) {
    case AppIconGlyph.overview:
      // 屋檐工作台首页轮廓（呼应参考图「总览」首项，线条干净利落）
      p
        ..move(3.0, 9.2)
        ..line(10.0, 3.3)
        ..line(17.0, 9.2)
        ..move(4.8, 7.9)
        ..line(4.8, 15.8)
        ..quad(4.8, 16.8, 5.8, 16.8)
        ..line(14.2, 16.8)
        ..quad(15.2, 16.8, 15.2, 15.8)
        ..line(15.2, 7.9)
        ..move(8.2, 16.8)
        ..line(8.2, 12.4)
        ..quad(8.2, 11.4, 9.2, 11.4)
        ..line(10.8, 11.4)
        ..quad(11.8, 11.4, 11.8, 12.4)
        ..line(11.8, 16.8)
        ..tintPoly(const [
          Offset(4.8, 8.2),
          Offset(10.0, 3.6),
          Offset(15.2, 8.2),
          Offset(15.2, 16.6),
          Offset(4.8, 16.6),
        ]);

    case AppIconGlyph.devices:
      // 桌面终端 + 右下角手机，清晰区分「多端设备」与「远程桌面」
      p
        ..move(11.0, 13.6)
        ..line(4.0, 13.6)
        ..quad(2.8, 13.6, 2.8, 12.4)
        ..line(2.8, 5.2)
        ..quad(2.8, 4.0, 4.0, 4.0)
        ..line(14.0, 4.0)
        ..quad(15.2, 4.0, 15.2, 5.2)
        ..line(15.2, 6.8)
        ..move(6.0, 16.4)
        ..line(10.4, 16.4)
        ..move(8.2, 13.6)
        ..line(8.2, 16.4)
        ..rrect(12.2, 8.2, 5.0, 8.4, 1.2, tint: true)
        ..move(14.2, 14.8)
        ..line(15.2, 14.8);

    case AppIconGlyph.transfer:
      // 双向快传错位箭头
      p
        ..move(4.0, 7.2)
        ..line(15.8, 7.2)
        ..move(12.6, 4.2)
        ..line(15.8, 7.2)
        ..line(12.6, 10.2)
        ..move(16.0, 13.0)
        ..line(4.2, 13.0)
        ..move(7.4, 10.0)
        ..line(4.2, 13.0)
        ..line(7.4, 16.0);

    case AppIconGlyph.remoteDesktop:
      // 宽屏显示器 + 屏内指向光标，强调“查看/受控桌面”
      p
        ..rrect(2.6, 3.8, 14.8, 10.2, 1.8, tint: true)
        ..move(7.2, 16.8)
        ..line(12.8, 16.8)
        ..move(10.0, 14.0)
        ..line(10.0, 16.8)
        ..move(8.2, 7.2)
        ..line(8.2, 11.4)
        ..line(9.6, 10.1)
        ..line(11.6, 10.4)
        ..close();

    case AppIconGlyph.storage:
      // 双盘位水平存储层，与双盘 NAS 标志共享语言
      p
        ..rrect(3.0, 4.0, 14.0, 5.0, 1.5, tint: true)
        ..rrect(3.0, 11.0, 14.0, 5.0, 1.5, tint: true)
        ..move(6.0, 6.5)
        ..line(9.6, 6.5)
        ..circle(14.0, 6.5, 0.85, filled: true)
        ..move(6.0, 13.5)
        ..line(9.6, 13.5)
        ..circle(14.0, 13.5, 0.85, filled: true);

    case AppIconGlyph.backup:
      // 增量云/同步备份轮廓 + 云端上传箭头
      p
        ..move(5.8, 14.8)
        ..cubic(3.3, 14.8, 2.4, 12.8, 3.0, 11.0)
        ..cubic(3.4, 9.6, 4.6, 8.9, 5.8, 8.9)
        ..cubic(6.4, 6.1, 9.4, 4.6, 12.0, 5.6)
        ..cubic(14.0, 6.4, 14.9, 8.2, 14.8, 9.6)
        ..cubic(16.6, 9.9, 17.5, 11.6, 16.8, 13.3)
        ..cubic(16.3, 14.3, 15.2, 14.8, 14.0, 14.8)
        ..move(10.0, 16.6)
        ..line(10.0, 10.6)
        ..move(7.7, 12.6)
        ..line(10.0, 10.3)
        ..line(12.3, 12.6);

    case AppIconGlyph.history:
      // 逆时针时间轴圆弧 + 指针
      p
        ..arc(10.2, 10.0, 6.4, -math.pi * 0.82, math.pi * 1.66)
        ..move(3.3, 5.8)
        ..line(4.1, 8.7)
        ..line(6.9, 7.6)
        ..move(10.2, 6.8)
        ..line(10.2, 10.2)
        ..line(12.8, 11.8);

    case AppIconGlyph.settings:
      // 克制的圆环六齿设置图标
      p
        ..circle(10.0, 10.0, 2.6, tint: true)
        ..circle(10.0, 10.0, 5.8);
      for (var i = 0; i < 6; i++) {
        final a = i * math.pi / 3;
        final x1 = 10.0 + math.cos(a) * 5.8;
        final y1 = 10.0 + math.sin(a) * 5.8;
        final x2 = 10.0 + math.cos(a) * 7.4;
        final y2 = 10.0 + math.sin(a) * 7.4;
        p
          ..move(x1, y1)
          ..line(x2, y2);
      }

    case AppIconGlyph.general:
      // 节点与常规滑杆
      p
        ..move(3.2, 6.5)
        ..line(6.8, 6.5)
        ..move(10.8, 6.5)
        ..line(16.8, 6.5)
        ..circle(8.8, 6.5, 1.9, tint: true)
        ..move(3.2, 13.5)
        ..line(10.6, 13.5)
        ..move(14.6, 13.5)
        ..line(16.8, 13.5)
        ..circle(12.6, 13.5, 1.9, tint: true);

    case AppIconGlyph.appearance:
      // 日夜/皮肤色板圆环
      p
        ..circle(10.0, 10.0, 6.8, tint: true)
        ..move(10.0, 3.2)
        ..line(10.0, 16.8)
        ..move(10.0, 7.0)
        ..line(15.2, 7.0)
        ..move(10.0, 10.2)
        ..line(16.5, 10.2)
        ..move(10.0, 13.4)
        ..line(15.0, 13.4);

    case AppIconGlyph.backupPolicy:
      // 备份容灾：双盘护盾
      p
        ..move(10.0, 3.2)
        ..line(16.0, 5.6)
        ..line(16.0, 10.2)
        ..cubic(16.0, 13.7, 13.4, 15.9, 10.0, 17.0)
        ..cubic(6.6, 15.9, 4.0, 13.7, 4.0, 10.2)
        ..line(4.0, 5.6)
        ..close()
        ..move(7.4, 8.8)
        ..line(12.6, 8.8)
        ..move(7.4, 11.8)
        ..line(11.4, 11.8)
        ..tintPoly(const [
          Offset(10.0, 3.4),
          Offset(15.8, 5.8),
          Offset(15.8, 10.4),
          Offset(10.0, 16.7),
          Offset(4.2, 10.4),
          Offset(4.2, 5.8),
        ]);

    case AppIconGlyph.webSecurity:
      // 安全锁具
      p
        ..rrect(4.5, 9.0, 11.0, 7.6, 1.8, tint: true)
        ..move(6.8, 9.0)
        ..line(6.8, 6.7)
        ..cubic(6.8, 4.5, 13.2, 4.5, 13.2, 6.7)
        ..line(13.2, 9.0)
        ..circle(10.0, 12.8, 1.0, filled: true);

    case AppIconGlyph.serviceDiag:
      // 链路脉冲诊断
      p
        ..rrect(3.0, 4.2, 14.0, 11.6, 2.0, tint: true)
        ..move(4.6, 10.5)
        ..line(7.4, 10.5)
        ..line(9.1, 7.0)
        ..line(11.2, 13.2)
        ..line(12.8, 10.5)
        ..line(15.4, 10.5);

    case AppIconGlyph.about:
      // 关于信息圆环
      p
        ..circle(10.0, 10.0, 6.8, tint: true)
        ..move(10.0, 9.2)
        ..line(10.0, 13.6)
        ..circle(10.0, 6.6, 0.9, filled: true);

    case AppIconGlyph.back:
      p
        ..move(15.2, 10.0)
        ..line(4.8, 10.0)
        ..move(9.0, 5.8)
        ..line(4.8, 10.0)
        ..line(9.0, 14.2);

    case AppIconGlyph.search:
      p
        ..circle(9.0, 9.0, 5.2)
        ..move(13.0, 13.0)
        ..line(16.6, 16.6);

    case AppIconGlyph.chevronDown:
      p
        ..move(5.6, 8.0)
        ..line(10.0, 12.4)
        ..line(14.4, 8.0);

    case AppIconGlyph.chevronRight:
      p
        ..move(8.0, 5.6)
        ..line(12.4, 10.0)
        ..line(8.0, 14.4);

    case AppIconGlyph.more:
      p
        ..circle(5.0, 10.0, 1.15, filled: true)
        ..circle(10.0, 10.0, 1.15, filled: true)
        ..circle(15.0, 10.0, 1.15, filled: true);

    case AppIconGlyph.folder:
      p
        ..move(3.0, 6.2)
        ..quad(3.0, 4.8, 4.4, 4.8)
        ..line(7.8, 4.8)
        ..line(9.5, 6.8)
        ..line(15.6, 6.8)
        ..quad(17.0, 6.8, 17.0, 8.2)
        ..line(17.0, 14.6)
        ..quad(17.0, 16.0, 15.6, 16.0)
        ..line(4.4, 16.0)
        ..quad(3.0, 16.0, 3.0, 14.6)
        ..close()
        ..tintPoly(const [
          Offset(3.2, 6.8),
          Offset(16.8, 6.8),
          Offset(16.8, 15.8),
          Offset(3.2, 15.8),
        ]);

    case AppIconGlyph.schedule:
      p
        ..circle(10.0, 10.0, 6.6, tint: true)
        ..move(10.0, 6.4)
        ..line(10.0, 10.2)
        ..line(12.8, 11.8);

    case AppIconGlyph.shieldCheck:
      p
        ..move(10.0, 3.2)
        ..line(16.0, 5.6)
        ..line(16.0, 10.2)
        ..cubic(16.0, 13.7, 13.4, 15.9, 10.0, 17.0)
        ..cubic(6.6, 15.9, 4.0, 13.7, 4.0, 10.2)
        ..line(4.0, 5.6)
        ..close()
        ..move(7.4, 10.2)
        ..line(9.3, 12.1)
        ..line(12.9, 8.2);

    case AppIconGlyph.plus:
      p
        ..move(10.0, 4.5)
        ..line(10.0, 15.5)
        ..move(4.5, 10.0)
        ..line(15.5, 10.0);

    case AppIconGlyph.refresh:
      p
        ..arc(10.0, 10.0, 5.8, -math.pi * 0.72, math.pi * 1.56)
        ..move(13.2, 4.4)
        ..line(15.8, 6.6)
        ..line(12.8, 7.6);
  }
}
