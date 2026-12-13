import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/neu_theme.dart';

// 远程桌面会话等待与授权确认面板（观看端与共享端共用）。
// 布局比例：宽屏 >= 740 采用 39.5:60.5 左右图文分栏，左区绘制与片头呼应的设备联机线稿，
// 右区按「标题 -> 授权后果说明 -> 状态提示/等待条 -> 设备事实键值表 -> 主次动作」自上而下组织；
// 窄屏自动折叠为纵排，矮窗（< 460）隐藏插画优先保障授权按钮可见。
class SessionPanel extends StatelessWidget {
  const SessionPanel({
    super.key,
    required this.heading,
    required this.description,
    required this.facts,
    required this.actions,
    this.notice,
    this.noticeTone,
    this.waiting = false,
    this.sharing = false,
  });

  final String heading;
  final String description;
  final List<(IconData, String, String)> facts;
  final List<Widget> actions;
  final String? notice;
  final NeuStatusTone? noticeTone;
  final bool waiting;
  final bool sharing;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, constraints) {
      final split = constraints.maxWidth >= 740;
      final compact = constraints.maxHeight < 460;
      final illustration = ColoredBox(
        color:
            Color.lerp(neu.insetSurface, neu.accent, neu.isDark ? .056 : .045)!,
        child: Center(
            child: Padding(
          padding: EdgeInsets.all(split ? 24 : 10),
          child: ExcludeSemantics(
            child: RepaintBoundary(
              child: AspectRatio(
                aspectRatio: 1.45,
                child: CustomPaint(painter: _DisplayPainter(neu, sharing)),
              ),
            ),
          ),
        )),
      );
      final details = Padding(
        padding: EdgeInsets.all(split ? 32 : 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(heading,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(description,
                style: text.bodyMedium
                    ?.copyWith(color: neu.textSecondary, height: 1.6)),
            if (notice != null) ...[
              const SizedBox(height: 12),
              Builder(builder: (_) {
                final resolvedTone = noticeTone ??
                    (sharing ? NeuStatusTone.danger : NeuStatusTone.accent);
                final (Color fg, Color bg, Color edge) = switch (resolvedTone) {
                  NeuStatusTone.danger => (
                      neu.danger,
                      neu.dangerSoft,
                      neu.danger.withValues(alpha: 0.28),
                    ),
                  NeuStatusTone.warning => (
                      neu.warning,
                      neu.folderGoldSoft,
                      neu.warning.withValues(alpha: 0.28),
                    ),
                  NeuStatusTone.healthy => (
                      neu.healthy,
                      neu.healthySoft,
                      neu.healthy.withValues(alpha: 0.28),
                    ),
                  _ => (
                      neu.textPrimary,
                      neu.accentSoft,
                      neu.accent.withValues(alpha: 0.25),
                    ),
                };
                return Semantics(
                  liveRegion: true,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      border: Border.all(color: edge),
                    ),
                    child: Text(
                      notice!,
                      style: text.bodySmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                );
              }),
            ],
            if (waiting) ...[
              const SizedBox(height: 18),
              Semantics(
                label: '正在等待远程桌面连接响应',
                child: LinearProgressIndicator(
                    minHeight: 2,
                    color: neu.accent,
                    backgroundColor: neu.accentSoft),
              ),
            ],
            const SizedBox(height: 20),
            Divider(height: 1, color: neu.hairlineBorder),
            const SizedBox(height: 8),
            for (final (icon, label, value) in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Icon(icon, size: 17, color: neu.textSecondary),
                    const SizedBox(width: 9),
                    Text(label,
                        style: text.bodyMedium
                            ?.copyWith(color: neu.textSecondary)),
                    const SizedBox(width: 14),
                    Expanded(
                        child: SelectableText(value,
                            textAlign: TextAlign.end,
                            style: text.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w500))),
                  ],
                ),
              ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 20),
              Wrap(spacing: 10, runSpacing: 10, children: actions),
            ],
          ],
        ),
      );
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(split ? 28 : 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: split ? 880 : 460),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: neu.surface,
                border: Border.all(color: neu.hairlineBorder),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: split
                      ? Stack(children: [
                          Positioned.fill(
                              child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: .395,
                                  child: illustration)),
                          Row(children: [
                            const Spacer(flex: 395),
                            Expanded(flex: 605, child: details)
                          ]),
                        ])
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!compact)
                              SizedBox(height: 148, child: illustration),
                            details,
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// A small monitor with the same orbital horizon as the startup sequence.
/// Drawn from paths so it stays sharp at fractional desktop scale factors.
class _DisplayPainter extends CustomPainter {
  const _DisplayPainter(this.neu, this.sharing);
  final NeuTheme neu;
  final bool sharing;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 290, size.height / 200);
    final shell =
        Color.lerp(neu.textPrimary, neu.surface, neu.isDark ? .27 : .45)!;
    final edge = Paint()
      ..color = shell
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.translate(
        (size.width - 290 * scale) / 2, (size.height - 200 * scale) / 2);
    canvas.scale(scale);
    final grid = Paint()..color = neu.accent.withValues(alpha: .20);
    for (int i = 0; i < 21; i++) {
      for (int j = 0; j < 14; j++) {
        canvas.drawCircle(Offset(i * 14 + 5, j * 14 + 9), 1, grid);
      }
    }
    canvas.drawPath(
        Path()
          ..moveTo(121, 145)
          ..lineTo(117, 172)
          ..lineTo(160, 172)
          ..lineTo(156, 145)
          ..close(),
        Paint()..color = Color.lerp(neu.surface, shell, .24)!);
    canvas.drawLine(const Offset(101, 173), const Offset(176, 173), edge);
    final outer = RRect.fromRectAndRadius(
        const Rect.fromLTWH(18, 17, 238, 134), const Radius.circular(10));
    canvas.drawRRect(outer, Paint()..color = neu.surface);
    canvas.drawRRect(outer, edge);
    final screen = outer.deflate(6);
    canvas.save();
    canvas.clipRRect(screen);
    final color = neu.accent;
    final paint = Paint();
    canvas.drawRect(
        screen.outerRect,
        paint
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFF08172F),
              Color.lerp(color, const Color(0xFF132742), .55)!
            ],
          ).createShader(screen.outerRect));
    final stars = Paint()..color = const Color(0x99EDF6FF);
    final r = math.Random(694);
    for (int i = 0; i < 83; i++) {
      canvas.drawCircle(
          Offset(25 + r.nextDouble() * 225, 23 + r.nextDouble() * 100),
          r.nextDouble() * .75,
          stars);
    }
    const planet = Offset(193, 343);
    canvas.drawCircle(
        planet,
        264,
        paint
          ..shader = RadialGradient(
            colors: [
              const Color(0xFF080E23),
              const Color(0xFF172A50),
              color,
              const Color(0xFFE6FAFF)
            ],
            stops: const [0, .87, .98, 1],
          ).createShader(Rect.fromCircle(center: planet, radius: 264)));
    const light = Offset(118, 90);
    canvas.drawCircle(
        light,
        57,
        paint
          ..shader = const RadialGradient(
            colors: [Color(0xFFFFFFFF), Color(0x9C8BD7FF), Color(0x002983FF)],
            stops: [0, .18, 1],
          ).createShader(Rect.fromCircle(center: light, radius: 57)));
    canvas.restore();
    final remote = RRect.fromRectAndRadius(
        const Rect.fromLTWH(213, 86, 59, 100), const Radius.circular(9));
    canvas.drawRRect(remote, Paint()..color = neu.surface);
    canvas.drawRRect(remote, edge);
    canvas.drawLine(const Offset(235, 94), const Offset(250, 94), edge);
    canvas.drawLine(const Offset(234, 178), const Offset(251, 178), edge);
    final accent = sharing ? neu.danger : neu.accent;
    const point = Offset(242, 137);
    canvas.drawCircle(
        point, 20, Paint()..color = accent.withValues(alpha: .09));
    edge
      ..color = accent
      ..strokeWidth = 2.3;
    canvas.drawPath(
        Path()
          ..moveTo(231, 132)
          ..lineTo(252, 132)
          ..lineTo(246, 126),
        edge);
    canvas.drawPath(
        Path()
          ..moveTo(253, 142)
          ..lineTo(232, 142)
          ..lineTo(238, 148),
        edge);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DisplayPainter oldDelegate) =>
      neu != oldDelegate.neu || sharing != oldDelegate.sharing;
}
