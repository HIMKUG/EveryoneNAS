// Shared workspace typography, surfaces and controls.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'skins.dart';
import 'brand_mark.dart';
import 'control_metrics.dart';
import 'nav_icons.dart';
export 'control_metrics.dart';

enum MotionSpeed {
  fast(1.0, '极速'),
  balanced(1.46, '均衡'),
  elegant(1.7, '优雅');

  const MotionSpeed(this.scale, this.label);

  final double scale;
  final String label;
}

/// 统一动效 Token。
abstract final class NeuMotion {
  static const Curve enterCurve = Cubic(0.16, 1.0, 0.3, 1.0);
  static const Curve exitCurve = Cubic(0.4, 0.0, 1.0, 1.0);
  static const Curve appleSheetCurve = Cubic(0.32, 0.72, 0.0, 1.0);
  static const Curve revealCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  static const Duration pressDuration = Duration(milliseconds: 180);
  static const Duration pageEnterDuration = Duration(milliseconds: 132);
  static const Duration pageExitDuration = Duration(milliseconds: 84);
  static const Duration modalDuration = Duration(milliseconds: 240);
  static const Duration revealDuration = Duration(milliseconds: 280);
  static const Duration sheetDuration = Duration(milliseconds: 420);
  static const Duration pulsePeriod = Duration(milliseconds: 1100);
  static const Duration pulseBlend = Duration(milliseconds: 900);
  static const Duration skeletonPeriod = Duration(milliseconds: 900);
  static const Duration skeletonBlend = Duration(milliseconds: 820);
  static const Duration staggerUnit = Duration(milliseconds: 24);
  static const Duration staggerMaxDelay = Duration(milliseconds: 144);
  static const Duration staggerBlend = Duration(milliseconds: 260);

  static const Curve pressCurve = enterCurve;
  static const Duration stateDuration = pageEnterDuration;
  static const Curve stateCurve = enterCurve;
  static const Curve pulseCurve = Curves.easeInOutSine;
  static const Curve skeletonCurve = Curves.easeInOut;

  static const Duration reducedDuration = Duration(milliseconds: 100);
  static const Curve reducedCurve = Curves.easeOut;

  static MotionSpeed speed = MotionSpeed.balanced;

  static Duration staggerDelay(int index) {
    final step = staggerUnit.inMilliseconds;
    final maxDelay = staggerMaxDelay.inMilliseconds;
    return Duration(
      milliseconds: math.min(math.max(index, 0) * step, maxDelay),
    );
  }

  static const double pressedScale = 0.968;
  static const double cardPressedScale = 0.985;

  static bool isReduced(BuildContext context) {
    return MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  static MotionSpeed resolveSpeed(BuildContext context) {
    return Theme.of(context).extension<NeuTheme>()?.motionSpeed ?? speed;
  }

  static Duration scaleDuration(
    Duration duration,
    MotionSpeed speed, {
    bool reduced = false,
  }) {
    if (reduced) return reducedDuration;
    return Duration(
      microseconds: (duration.inMicroseconds * speed.scale).round(),
    );
  }

  static Duration resolvePress(BuildContext context) {
    return scaleDuration(
      pressDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolvePageEnter(BuildContext context) {
    return scaleDuration(
      pageEnterDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolvePageExit(BuildContext context) {
    return scaleDuration(
      pageExitDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolveModal(BuildContext context) {
    return scaleDuration(
      modalDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolveReveal(BuildContext context) {
    return scaleDuration(
      revealDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolveSheet(BuildContext context) {
    return scaleDuration(
      sheetDuration,
      resolveSpeed(context),
      reduced: isReduced(context),
    );
  }

  static Duration resolveState(BuildContext context) {
    return resolvePageEnter(context);
  }

  /// 分段/视图切换动效的时长倍率：在状态时长基础上乘以该系数，1 为最初速度，
  /// 0.5 即两倍速；让滑块、页头淡换与正文滑动同步调整。
  static const double switchSlowdown = 0.5;

  static Duration scaleSwitchDuration(Duration duration) {
    return Duration(
      microseconds: (duration.inMicroseconds * switchSlowdown).round(),
    );
  }

  static Duration resolveSwitch(BuildContext context) {
    final base = resolveState(context);
    return isReduced(context) ? base : scaleSwitchDuration(base);
  }

  static Duration resolveSwitchExit(BuildContext context) {
    final base = resolvePageExit(context);
    return isReduced(context) ? base : scaleSwitchDuration(base);
  }

  static Curve resolvePressCurve(BuildContext context) {
    return isReduced(context) ? reducedCurve : pressCurve;
  }

  static Curve resolveStateCurve(BuildContext context) {
    return isReduced(context) ? reducedCurve : stateCurve;
  }

  static Curve resolveExitCurve(BuildContext context) {
    return isReduced(context) ? reducedCurve : exitCurve;
  }

  static Curve resolveSheetCurve(BuildContext context) {
    return isReduced(context) ? reducedCurve : appleSheetCurve;
  }

  static Curve resolveRevealCurve(BuildContext context) {
    return isReduced(context) ? reducedCurve : revealCurve;
  }
}

/// 同心圆角 Token 与嵌套计算公式。
abstract final class NeuRadius {
  static const double card = 11.0;
  static const double group = 10.0;
  static const double segmentedTrack = 9.0;
  static const double control = 8.0;
  static const double pill = 999.0;

  static double concentric(double outer, double padding, {double min = 8.0}) {
    return math.max(min, outer - padding);
  }
}

/// 4pt / 8pt 间距栅格 Token。
abstract final class NeuSpace {
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 16.0;
  static const double lg = 24.0;
  static const double xl = 32.0;
}

/// 布局与平台 Token；组件颜色统一从 [NeuTheme] 读取。
/// 字体家族绑定三档真实字重（均为 SIL OFL 1.1）：
/// - 350 Normal (`SourceHanSansSC-Normal.woff2`)：导航分组提示、次级路径与元数据；
/// - 500 Medium (`SourceHanSansOLD-Medium.woff2`)：正文、对象名称与常规操作按钮；
/// - 700 Bold (`SourceHanSansOLD-Bold.woff2`)：页面标题、分区标题与主导航可点击栏目。
/// 保留原家族键名 `SourceHanSansOLD-Medium` 兼容既有测试与字体注册表，
/// 三份 SFNT 按各自的 OS/2 usWeightClass（350/500/700）在 Skia 中自动匹配。
abstract final class NeuTokens {
  static const String appFontFamily = 'SourceHanSansOLD-Medium';
  static const String appFontAsset = 'assets/fonts/SourceHanSansOLD-Medium.woff2';
  static const String appFontNormalAsset =
      'assets/fonts/SourceHanSansSC-Normal.woff2';
  static const String appFontBoldAsset =
      'assets/fonts/SourceHanSansOLD-Bold.woff2';
  static const List<String> appFontAssets = <String>[
    appFontNormalAsset,
    appFontAsset,
    appFontBoldAsset,
  ];
  static const List<String> appFontFamilyFallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Segoe UI',
    'Noto Sans SC',
    'Noto Sans CJK SC',
    'Roboto',
    'sans-serif',
  ];
  // 导航栏由纯文字升级为“17px 线性 SVG + 15px 粗体栏目名 + 右侧两位数计数列”，
  // 宽度从 208 扩至 218，使「Web 访问与安全」和带计数的「设备 99」在大字体缩放前不截断。
  static const double railWidth = 218;
  static const double breakpointWide = 840.0;
  static const double maxContentWidth = 1360.0;

  static const double minTouchTarget = 36.0;
  static const double minMobileTouchTarget = 48.0;

  static const double spaceXs = NeuSpace.xs;
  static const double spaceSm = NeuSpace.sm;
  static const double spaceMd = NeuSpace.md;
  static const double spaceLg = NeuSpace.lg;

  static double resolveMinTouchTarget(BuildContext context) {
    final platform = Theme.of(context).platform;
    final isMobile = MediaQuery.sizeOf(context).width < breakpointWide ||
        platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS;
    return isMobile ? minMobileTouchTarget : minTouchTarget;
  }
}

@immutable
class NeuTheme extends ThemeExtension<NeuTheme> {
  const NeuTheme({
    this.palette = defaultLightPalette,
    this.brightness = Brightness.light,
    this.skinId = defaultSkinId,
    this.motionSpeed = MotionSpeed.balanced,
    this.borderRadius = NeuRadius.card,
  });

  final SkinPalette palette;
  final Brightness brightness;
  final String skinId;
  final MotionSpeed motionSpeed;
  final double borderRadius;

  static NeuTheme of(BuildContext context) {
    final ext = Theme.of(context).extension<NeuTheme>();
    final platformBrightness = Theme.of(context).brightness;
    return ext ??
        NeuTheme(
          palette: platformBrightness == Brightness.dark
              ? defaultDarkPalette
              : defaultLightPalette,
          brightness: platformBrightness,
        );
  }

  Color get canvas => palette.canvas;
  Color get surface => palette.surface;
  Color get surfaceColor => palette.surface;
  Color get insetSurface => palette.insetSurface;
  Color get insetColor => palette.insetSurface;
  Color get hoverSurface => palette.hoverSurface;
  Color get chromeSurface => palette.chromeSurface;
  Color get surfacePressed => palette.surfacePressed;
  Color get hairlineBorder => palette.hairlineBorder;
  Color get controlOutline => palette.controlOutline;
  Color get dividerSubtle => palette.dividerSubtle;
  Color get textPrimary => palette.textPrimary;
  Color get textSecondary => palette.textSecondary;
  Color get slateMuted => palette.slateMuted;
  Color get accent => palette.accent;
  Color get accentLight => palette.accentLight;
  Color get accentPressed => palette.accentPressed;
  Color get accentSoft => palette.accentSoft;
  Color get onAccent => palette.onAccent;
  Color get healthy => palette.healthy;
  Color get healthyAlt => palette.healthyAlt;
  Color get healthyButton => palette.healthyButton;
  Color get healthySoft => palette.healthySoft;
  Color get folderGold => palette.folderGold;
  Color get folderGoldSoft => palette.folderGoldSoft;
  Color get warning => palette.warning;
  Color get danger => palette.danger;
  Color get dangerSoft => palette.dangerSoft;
  Color get disabledDarkSurface => palette.disabledDarkSurface;
  Color get disabledDarkBorder => palette.disabledDarkBorder;
  Color get disabledDarkForeground => palette.disabledDarkForeground;
  Color get chartSky => palette.chartSky;
  Color get chartIndigo => palette.chartIndigo;
  Color get chartIndigoSoft => palette.chartIndigoSoft;
  Color get timelineInactive => palette.timelineInactive;
  Color get timelineHalo => palette.timelineHalo;
  Color get timelineLine => palette.timelineLine;
  Color get dialogBarrier => palette.dialogBarrier;
  Color get switchTrackDisabled => palette.switchTrackDisabled;
  Color get switchTrackOff => palette.switchTrackOff;
  List<BoxShadow> get extrudedShadows => [
        BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .19 : .038),
            blurRadius: 22,
            offset: const Offset(0, 7)),
        BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .12 : .035),
            blurRadius: 3,
            offset: const Offset(0, 1)),
      ];
  List<BoxShadow> get controlShadows => [
        BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .20 : .06),
            blurRadius: 4,
            offset: const Offset(0, 1)),
      ];
  List<BoxShadow> get primaryButtonShadows => [
        BoxShadow(
            color: accent.withValues(alpha: isDark ? .06 : .13),
            blurRadius: 9,
            offset: const Offset(0, 3)),
      ];
  List<BoxShadow> get pressedShadows => const [];
  Color get transparent => palette.transparent;

  Color get primaryGradientStart => palette.primaryGradientStart ?? accent;

  LinearGradient get primaryGradient => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[primaryGradientStart, accentLight],
      );

  LinearGradient get pressedGradient => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[accentPressed, primaryGradientStart],
      );

  Color get primaryAction => primaryGradientStart;
  Color get primaryActionPressed => accentPressed;
  LinearGradient get primaryActionGradient => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [accentLight, primaryAction]);
  LinearGradient get primaryActionPressedGradient => pressedGradient;

  SweepGradient get chartGradient => SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 1.5,
        colors: <Color>[chartSky, accent, chartIndigo, chartSky],
        stops: const <double>[0.0, 0.45, 0.8, 1.0],
      );

  bool get isDark => brightness == Brightness.dark;

  @override
  NeuTheme copyWith({
    SkinPalette? palette,
    Brightness? brightness,
    String? skinId,
    MotionSpeed? motionSpeed,
    double? borderRadius,
  }) {
    return NeuTheme(
      palette: palette ?? this.palette,
      brightness: brightness ?? this.brightness,
      skinId: skinId ?? this.skinId,
      motionSpeed: motionSpeed ?? this.motionSpeed,
      borderRadius: borderRadius ?? this.borderRadius,
    );
  }

  @override
  NeuTheme lerp(ThemeExtension<NeuTheme>? other, double t) {
    if (other is! NeuTheme) return this;
    final nextBrightness = t < 0.5 ? brightness : other.brightness;
    return NeuTheme(
      palette: palette.lerp(other.palette, t),
      brightness: nextBrightness,
      skinId: t < 0.5 ? skinId : other.skinId,
      motionSpeed: t < 0.5 ? motionSpeed : other.motionSpeed,
      borderRadius: borderRadius + (other.borderRadius - borderRadius) * t,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NeuTheme &&
        other.palette == palette &&
        other.brightness == brightness &&
        other.skinId == skinId &&
        other.motionSpeed == motionSpeed &&
        other.borderRadius == borderRadius;
  }

  @override
  int get hashCode => Object.hash(
        palette,
        brightness,
        skinId,
        motionSpeed,
        borderRadius,
      );
}

ThemeData buildLanVaultTheme({
  SkinPalette? palette,
  Brightness brightness = Brightness.light,
  String skinId = defaultSkinId,
  MotionSpeed motionSpeed = MotionSpeed.balanced,
}) {
  final activePalette = palette ??
      (brightness == Brightness.dark
          ? defaultDarkPalette
          : defaultLightPalette);
  final colorScheme = brightness == Brightness.dark
      ? ColorScheme.dark(
          surface: activePalette.surface,
          primary: activePalette.accent,
          onPrimary: activePalette.onAccent,
          secondary: activePalette.healthy,
          onSecondary: pickContrastInk(activePalette.healthy),
          error: activePalette.danger,
          onError: pickContrastInk(activePalette.danger),
          onSurface: activePalette.textPrimary,
          onSurfaceVariant: activePalette.textSecondary,
          outline: activePalette.hairlineBorder,
        )
      : ColorScheme.light(
          surface: activePalette.surface,
          primary: activePalette.accent,
          onPrimary: activePalette.onAccent,
          secondary: activePalette.healthy,
          onSecondary: pickContrastInk(activePalette.healthy),
          error: activePalette.danger,
          onError: pickContrastInk(activePalette.danger),
          onSurface: activePalette.textPrimary,
          onSurfaceVariant: activePalette.textSecondary,
          outline: activePalette.hairlineBorder,
        );
  final neu = NeuTheme(
    palette: activePalette,
    brightness: brightness,
    skinId: skinId,
    motionSpeed: motionSpeed,
  );

  // 排版字重阶梯：绑定三档真实字重（Normal 350 -> w400 / Medium 500 -> w500 / Bold 700 -> w700）。
  // 中文标题保持 0 字距以避免方块字挤压，通过字重、字号与墨色共同建立扫描层级。
  TextStyle type(
    double size,
    double line, {
    bool secondary = false,
    bool muted = false,
    FontWeight weight = FontWeight.w500,
  }) =>
      TextStyle(
        color: muted
            ? activePalette.slateMuted
            : (secondary
                ? activePalette.textSecondary
                : activePalette.textPrimary),
        fontSize: size,
        height: line / size,
        leadingDistribution: TextLeadingDistribution.even,
        letterSpacing: 0,
        fontWeight: weight,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
  final textTheme = TextTheme(
    headlineSmall: type(24, 32, weight: FontWeight.w700),
    titleLarge: type(20, 28, weight: FontWeight.w700),
    titleMedium: type(16, 24, weight: FontWeight.w700),
    titleSmall: type(14, 20, weight: FontWeight.w500),
    bodyMedium: type(14, 20, weight: FontWeight.w500),
    bodySmall: type(13, 18, secondary: true, weight: FontWeight.w400),
    labelLarge: type(14, 20, weight: FontWeight.w500),
    labelMedium: type(12.5, 18, secondary: true, weight: FontWeight.w400),
    labelSmall: type(11.5, 16, muted: true, weight: FontWeight.w400),
  ).apply(
    fontFamily: NeuTokens.appFontFamily,
    fontFamilyFallback: NeuTokens.appFontFamilyFallback,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: NeuTokens.appFontFamily,
    fontFamilyFallback: NeuTokens.appFontFamilyFallback,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: activePalette.canvas,
    canvasColor: activePalette.canvas,
    dividerColor: activePalette.dividerSubtle,
    dividerTheme:
        DividerThemeData(color: activePalette.dividerSubtle, thickness: 1),
    popupMenuTheme: PopupMenuThemeData(
      color: activePalette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        side: BorderSide(color: activePalette.hairlineBorder),
      ),
      textStyle: textTheme.bodyMedium,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: brightness == Brightness.dark
            ? activePalette.surfacePressed
            : activePalette.textPrimary,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      textStyle: textTheme.labelSmall?.copyWith(
        color: brightness == Brightness.dark
            ? activePalette.textPrimary
            : activePalette.surface,
      ),
      waitDuration: const Duration(milliseconds: 450),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: activePalette.surface,
      barrierColor: activePalette.dialogBarrier,
    ),
    textTheme: textTheme,
    extensions: <ThemeExtension<dynamic>>[neu],
  );
}

class BrandLogoMark extends StatelessWidget {
  const BrandLogoMark({super.key, this.size = 28, this.color});
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'EveryoneNAS',
        child: CustomPaint(
            size: Size.square(size),
            painter: NasMark(color ?? NeuTheme.of(context).textPrimary)),
      );
}

class BrandLogoFull extends StatelessWidget {
  const BrandLogoFull({super.key, this.height = 44});
  final double height;
  @override
  Widget build(BuildContext context) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(
            child:
                BrandLanding.mark(context, BrandLogoMark(size: height * .84))),
        SizedBox(width: height * .31),
        BrandLanding.label(
            context,
            Text('EveryoneNAS',
                style: TextStyle(
                    color: NeuTheme.of(context).textPrimary,
                    fontSize: height * .51,
                    letterSpacing: -.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700))),
      ]));
}

/// 环形存储占比图（设计稿总览页同款：蓝紫/天蓝渐变圆环 + 居中百分比）。
class StorageDonutRing extends StatelessWidget {
  const StorageDonutRing({
    super.key,
    required this.ratio,
    this.size = 112,
    this.strokeWidth = 11,
    this.centerLabel = '已使用',
  });

  final double ratio;
  final double size;
  final double strokeWidth;
  final String centerLabel;

  @override
  Widget build(BuildContext context) {
    final clamped = ratio.clamp(0.0, 1.0);
    final percent = (clamped * 100).round();
    final isCompact = size < 84;
    final neu = NeuTheme.of(context);
    final numberSize = isCompact ? 15.0 : 22.0;

    return RepaintBoundary(
      child: Semantics(
        label: '$centerLabel $percent%',
        child: SizedBox(
          width: size,
          height: size,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: clamped),
            duration: NeuMotion.resolveState(context),
            curve: NeuMotion.resolveStateCurve(context),
            builder: (context, animatedValue, _) {
              return CustomPaint(
                painter: _StorageDonutPainter(
                  progress: animatedValue,
                  strokeWidth: strokeWidth,
                  palette: neu.palette,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          Text(
                            '${(animatedValue * 100).round()}',
                            style: TextStyle(
                              color: neu.textPrimary,
                              fontSize: numberSize,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.5,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            '%',
                            style: TextStyle(
                              color: neu.textSecondary,
                              fontSize: numberSize * 0.6,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (centerLabel.isNotEmpty)
                        Text(
                          centerLabel,
                          style: TextStyle(
                            color: neu.textSecondary,
                            fontSize: isCompact ? 10 : 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StorageDonutPainter extends CustomPainter {
  const _StorageDonutPainter({
    required this.progress,
    required this.strokeWidth,
    required this.palette,
  });

  final double progress;
  final double strokeWidth;
  final SkinPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final trackPaint = Paint()
      ..color = palette.timelineInactive
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0.001) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    final sweepGradient = SweepGradient(
      startAngle: -math.pi / 2,
      endAngle: math.pi * 1.5,
      colors: <Color>[
        palette.chartSky,
        palette.accent,
        palette.chartIndigo,
        palette.chartSky,
      ],
      stops: <double>[0.0, 0.45, 0.8, 1.0],
    );

    final progressPaint = Paint()
      ..shader = sweepGradient.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      progressPaint,
    );

    if (progress > 0.02) {
      final endAngle = -math.pi / 2 + math.pi * 2 * progress;
      final endCenter = Offset(
        center.dx + math.cos(endAngle) * radius,
        center.dy + math.sin(endAngle) * radius,
      );
      final dotRadius = strokeWidth * 0.225;
      final glowPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.30)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, strokeWidth * 0.45);
      canvas.drawCircle(endCenter, dotRadius * 1.55, glowPaint);
      final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.92);
      canvas.drawCircle(endCenter, dotRadius, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _StorageDonutPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.palette != palette;
  }
}

/// 语义状态徽章（圆点 + 柔色底胶囊）。
enum NeuStatusTone { neutral, accent, healthy, warning, danger }

class NeuStatusBadge extends StatelessWidget {
  const NeuStatusBadge({
    super.key,
    required this.label,
    this.tone = NeuStatusTone.neutral,
    this.showDot = true,
  });

  final String label;
  final NeuStatusTone tone;
  final bool showDot;

  (Color fg, Color bg) _resolveColors(NeuTheme neu) {
    return switch (tone) {
      NeuStatusTone.neutral => (neu.textSecondary, neu.insetSurface),
      NeuStatusTone.accent => (neu.accent, neu.accentSoft),
      NeuStatusTone.healthy => (neu.healthyAlt, neu.healthySoft),
      NeuStatusTone.warning => (neu.warning, neu.folderGoldSoft),
      NeuStatusTone.danger => (neu.danger, neu.dangerSoft),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = _resolveColors(NeuTheme.of(context));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.all(Radius.circular(NeuRadius.pill)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (showDot) ...<Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: fg,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 通用卡片表面容器：支持凸起 / 凹陷 / 语义柔底与可选交互反馈，随浅深色及自定义皮肤自适应。
class NeuCard extends StatefulWidget {
  const NeuCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(NeuSpace.md),
    this.radius,
    this.inset = false,
    this.backgroundColor,
    this.borderColor,
    this.semanticLabel,
    this.onTap,
    this.hoverable = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? radius;
  final bool inset;
  final Color? backgroundColor;
  final Color? borderColor;
  final String? semanticLabel;
  final VoidCallback? onTap;

  /// 无点击行为时仍启用与可点击卡片一致的悬停反馈。
  final bool hoverable;

  @override
  State<NeuCard> createState() => _NeuCardState();
}

class _NeuCardState extends State<NeuCard> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'NeuCard');
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;
  String? _lastThemeKey;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (widget.onTap == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onTap!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final resolvedRadius = widget.radius ?? neu.borderRadius;
    final interactive = widget.onTap != null;
    final hoverFeedback = interactive || widget.hoverable;
    final reduced = NeuMotion.isReduced(context);
    final pressDuration = NeuMotion.resolvePress(context);
    final pressCurve = NeuMotion.resolvePressCurve(context);

    final resolvedBg = widget.backgroundColor ??
        (widget.inset
            ? neu.insetColor
            : (_hovered && hoverFeedback
                ? neu.hoverSurface
                : neu.surfaceColor));
    final resolvedBorder = widget.borderColor ??
        (widget.inset
            ? neu.hairlineBorder
            : ((_hovered && hoverFeedback) || (_focused && interactive)
                ? neu.accent.withValues(alpha: _focused ? 0.55 : 0.35)
                : neu.hairlineBorder));
    final resolvedShadows = widget.inset
        ? null
        : (_pressed && interactive ? neu.pressedShadows : neu.extrudedShadows);

    final themeKey = '${neu.skinId}:${neu.brightness.name}';
    final themeChanged = _lastThemeKey != null && _lastThemeKey != themeKey;
    _lastThemeKey = themeKey;

    Widget box = AnimatedContainer(
      // Theme/skin switches should apply card surfaces atomically without
      // tearing down child widget state (e.g. scroll positions inside dialogs).
      duration: themeChanged ? Duration.zero : pressDuration,
      curve: pressCurve,
      padding: widget.padding,
      decoration: BoxDecoration(
        color: resolvedBg,
        borderRadius: BorderRadius.all(Radius.circular(resolvedRadius)),
        border: Border.all(
          color: resolvedBorder,
          width: _focused && interactive ? 1.5 : 1,
        ),
        boxShadow: resolvedShadows,
      ),
      child: widget.child,
    );

    if (hoverFeedback) {
      final targetScale = interactive && _pressed && !reduced
          ? NeuMotion.cardPressedScale
          : 1.0;
      final targetOffsetY = (_hovered && !_pressed && !reduced)
          ? -1.5
          : (_pressed && !reduced ? 1.0 : 0.0);
      Widget animatedBox = TweenAnimationBuilder<double>(
        tween: Tween<double>(end: targetOffsetY),
        duration: pressDuration,
        curve: pressCurve,
        builder: (context, dy, inner) {
          return Transform.translate(
            offset: Offset(0, dy),
            child: inner,
          );
        },
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: targetScale),
          duration: pressDuration,
          curve: pressCurve,
          builder: (context, scale, inner) {
            return Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: inner,
            );
          },
          child: box,
        ),
      );

      if (interactive) {
        animatedBox = Focus(
          focusNode: _focusNode,
          onFocusChange: (value) {
            if (_focused != value) {
              setState(() => _focused = value);
            }
          },
          onKeyEvent: _handleKey,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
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
              onTap: widget.onTap,
              child: animatedBox,
            ),
          ),
        );
      } else {
        animatedBox = MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: animatedBox,
        );
      }
      box = animatedBox;
    }

    final wrapped = RepaintBoundary(child: box);
    // A tappable card must always announce itself as a button. Previously the
    // Semantics wrapper was gated on `semanticLabel`, so 8 of 9 tappable cards
    // shipped as unlabelled, role-less regions. Now the label falls back to the
    // card's own text content.
    if (!interactive) {
      if (widget.semanticLabel == null) return wrapped;
      return Semantics(
        container: true,
        label: widget.semanticLabel,
        child: wrapped,
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: widget.semanticLabel,
      child: wrapped,
    );
  }
}

/// 120Hz 双向顺滑展开/收起容器（展开与收起均有连续高度与透明度过渡）。
class NeuAnimatedExpand extends StatelessWidget {
  const NeuAnimatedExpand({
    super.key,
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = NeuMotion.resolveState(context);
    final curve = NeuMotion.resolveStateCurve(context);
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: expanded ? 1.0 : 0.0,
        duration: duration,
        curve: curve,
        child: AnimatedOpacity(
          opacity: expanded ? 1.0 : 0.0,
          duration:
              Duration(milliseconds: (duration.inMilliseconds * 0.85).round()),
          curve: curve,
          child: ExcludeFocus(
            excluding: !expanded,
            child: ExcludeSemantics(
              excluding: !expanded,
              child: IgnorePointer(
                ignoring: !expanded,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轻量错峰入场：列表项首次出现时做极短的透明度和上移过渡。
///
/// 动画只执行一次，父级轮询刷新重建时保持最终状态，不会反复闪烁；
/// 开启系统「减弱动态效果」时直接返回 child。
/// 错峰计时从挂载后的首帧呈现完毕才开始：进入新页面/二级目录的那一帧往往同时承担
/// 新页面首次构建（如 LibraryScreen），若在 build 期间就启动计时，帧耗时超过
/// 错峰总延迟时所有定时器会同时到期、错峰塌缩成一次性淡入。
class NeuStaggeredFadeIn extends StatefulWidget {
  const NeuStaggeredFadeIn({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<NeuStaggeredFadeIn> createState() => _NeuStaggeredFadeInState();
}

class _NeuStaggeredFadeInState extends State<NeuStaggeredFadeIn> {
  Timer? _delayTimer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final delay = NeuMotion.staggerDelay(widget.index);
      if (delay == Duration.zero) {
        setState(() => _visible = true);
      } else {
        _delayTimer = Timer(delay, () {
          if (mounted) setState(() => _visible = true);
        });
      }
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (NeuMotion.isReduced(context)) return widget.child;
    final duration = NeuMotion.scaleDuration(
      NeuMotion.staggerBlend,
      NeuMotion.resolveSpeed(context),
    );
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: duration,
      curve: NeuMotion.enterCurve,
      child: AnimatedContainer(
        duration: duration,
        curve: NeuMotion.enterCurve,
        transform: Matrix4.translationValues(0, _visible ? 0 : 8, 0),
        child: widget.child,
      ),
    );
  }
}

/// 轻拟态内容切换器（顶部对齐、快速退场消除双重文字重影，保留丝滑上浮渐显）。
class NeuMotionSwitcher extends StatelessWidget {
  const NeuMotionSwitcher({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = NeuMotion.isReduced(context);
    return AnimatedSwitcher(
      duration: reduced
          ? NeuMotion.reducedDuration
          : NeuMotion.resolveSwitch(context),
      reverseDuration: reduced
          ? NeuMotion.reducedDuration
          : NeuMotion.resolveSwitchExit(context),
      switchInCurve: NeuMotion.resolvePressCurve(context),
      switchOutCurve: NeuMotion.resolveExitCurve(context),
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: Alignment.topLeft,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      transitionBuilder: (widget, animation) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: widget);
        }
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.015),
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: slide,
            child: widget,
          ),
        );
      },
      child: child,
    );
  }
}

/// 横向滑动切换器：分段/视图横向切换时，旧内容向切换反方向滑出并淡出，
/// 新内容从切换方向滑入并淡入；`direction > 0` 表示切向右侧选项（新内容自右侧进入）。
///
/// 传入的 [child] 必须带随视图变化的 key，key 变化才触发过渡；仅数据刷新时保持原位。
/// 高度变化由 [AnimatedSize] 平滑过渡；开启系统「减弱动态效果」时直接切换。
class NeuSlideSwitcher extends StatefulWidget {
  const NeuSlideSwitcher({
    super.key,
    required this.child,
    this.direction = 1,
    this.slideDistance = 32,
  });

  final Widget child;
  final int direction;
  final double slideDistance;

  @override
  State<NeuSlideSwitcher> createState() => _NeuSlideSwitcherState();
}

class _NeuSlideSwitcherState extends State<NeuSlideSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Duration _duration = NeuMotion.stateDuration;
  Curve _curve = NeuMotion.stateCurve;
  bool _reduced = false;
  Widget? _current;
  Widget? _outgoing;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _current = widget.child;
    _direction = widget.direction >= 0 ? 1 : -1;
    _controller = AnimationController(
      vsync: this,
      value: 1,
      duration: _duration,
    )..addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = NeuMotion.isReduced(context);
    _duration = NeuMotion.resolveSwitch(context);
    _curve = NeuMotion.resolveStateCurve(context);
    _controller.duration = _duration;
    if (_reduced) {
      _outgoing = null;
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant NeuSlideSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child.key != oldWidget.child.key) {
      _outgoing = _current;
      _current = widget.child;
      _direction = widget.direction >= 0 ? 1 : -1;
      if (_reduced) {
        _outgoing = null;
        _controller.value = 1;
      } else {
        _controller.duration = _duration;
        _controller.forward(from: 0);
      }
    } else {
      _current = widget.child;
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoing != null) {
      setState(() => _outgoing = null);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_reduced) return widget.child;
    final current = _current ?? widget.child;
    final outgoing = _outgoing;
    final distance = widget.slideDistance;
    return ClipRect(
      child: AnimatedSize(
        duration: _duration,
        curve: _curve,
        alignment: Alignment.topCenter,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _curve.transform(_controller.value).clamp(0.0, 1.0);
            double dx(double progress) => _direction * distance * progress;
            Widget layer(Widget child, double offset, double opacity) {
              return Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(offset, 0),
                  child: SizedBox(width: double.infinity, child: child),
                ),
              );
            }

            return Stack(
              alignment: Alignment.topLeft,
              clipBehavior: Clip.hardEdge,
              children: <Widget>[
                if (outgoing != null)
                  IgnorePointer(
                    child: ExcludeSemantics(
                      child: layer(outgoing, dx(-t), 1 - t),
                    ),
                  ),
                layer(current, dx(1 - t), t),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 统一的破坏性操作确认框。
///
/// 删除设备组、删除备份任务、恢复快照等高风险动作使用此确认框：
/// 写清后果、隐藏右上角误触关闭键、默认键盘焦点落在「取消」、危险按钮用 danger 语义。
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String body,
  String confirmLabel = '删除',
  String cancelLabel = '取消',
  bool danger = true,
}) async {
  final confirmed = await showNeuDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => NeuDialog(
      title: title,
      subtitle: body,
      maxWidth: 440,
      showCloseButton: false,
      actions: <Widget>[
        NeuButton(
          label: cancelLabel,
          autofocus: true,
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
        NeuButton(
          label: confirmLabel,
          tone: danger ? NeuButtonTone.danger : NeuButtonTone.primary,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
      child: const SizedBox.shrink(),
    ),
  );
  return confirmed ?? false;
}

/// 统一模态弹窗宿主（`NeuMotion.resolveModal` 缩放 `0.94 -> 1.0` + 渐显，减动效时仅淡入）。
Future<T?> showNeuDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final reduced = NeuMotion.isReduced(context);
  final neu = NeuTheme.of(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: '关闭弹窗',
    barrierColor: neu.dialogBarrier,
    transitionDuration: NeuMotion.resolveModal(context),
    pageBuilder: (dialogContext, _, __) => builder(dialogContext),
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: NeuMotion.resolveSheetCurve(context),
        reverseCurve: NeuMotion.resolveExitCurve(context),
      );
      if (reduced) {
        return FadeTransition(opacity: curved, child: child);
      }
      final scale = Tween<double>(begin: 0.94, end: 1.0).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: scale,
          child: child,
        ),
      );
    },
  );
}

enum NeuButtonTone { neutral, primary, danger, healthy, quiet }

/// Action priority, visual scale and row width are orthogonal.
/// The leading symbol is optional. Supplying an icon never replaces the label.
class NeuButton extends StatefulWidget {
  const NeuButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.glyph,
    this.tone = NeuButtonTone.neutral,
    this.loading = false,
    this.expanded = false,
    this.disabledLook = false,
    this.flushEnd = false,
    this.autofocus = false,
    this.size = ControlSize.medium,
    this.radius,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppIconGlyph? glyph;
  final NeuButtonTone tone;
  final bool loading;
  final bool expanded;

  /// 为 true 时渲染为深炭黑色"未就绪/禁用态"，但若仍传入 [onPressed] 则保留点击以弹出提示。
  final bool disabledLook;
  final bool flushEnd;
  final bool autofocus;
  final ControlSize size;
  final double? radius;
  final String? semanticLabel;

  @override
  State<NeuButton> createState() => _NeuButtonState();
}

class _NeuButtonState extends State<NeuButton> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'NeuButton');
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onPressed != null && !widget.loading;
  bool get _looksDisabled => !_enabled || widget.disabledLook;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus != _focused) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  void _setPressed(bool value) {
    if (_pressed != value) {
      setState(() => _pressed = value);
    }
  }

  void _setHovered(bool value) {
    if (_hovered != value) {
      setState(() => _hovered = value);
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!_enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onPressed!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Color _resolveForeground(NeuTheme neu, Color background) {
    if (widget.disabledLook) return neu.disabledDarkForeground;
    if (!_enabled) return neu.textSecondary;
    return switch (widget.tone) {
      NeuButtonTone.neutral => neu.textPrimary,
      NeuButtonTone.quiet =>
        _hovered || _focused ? neu.textPrimary : neu.textSecondary,
      NeuButtonTone.primary => pickContrastInk(background),
      NeuButtonTone.danger => pickContrastInk(background),
      NeuButtonTone.healthy => pickContrastInk(background),
    };
  }

  Color? _resolveBackground(NeuTheme neu) {
    if (widget.disabledLook) return neu.disabledDarkSurface;
    if (!_enabled) return neu.insetColor;
    return switch (widget.tone) {
      NeuButtonTone.quiet => _pressed
          ? neu.surfacePressed
          : _hovered
              ? neu.insetSurface
              : neu.transparent,
      NeuButtonTone.neutral =>
        _hovered && !_pressed ? neu.hoverSurface : neu.surfaceColor,
      NeuButtonTone.primary =>
        _pressed ? neu.primaryActionPressed : neu.primaryAction,
      NeuButtonTone.danger => neu.danger,
      NeuButtonTone.healthy => neu.healthyButton,
    };
  }

  Gradient? _resolveGradient(NeuTheme neu) {
    if (_looksDisabled || widget.tone != NeuButtonTone.primary) {
      return null;
    }
    if (_pressed) {
      return neu.primaryActionPressedGradient;
    }
    return neu.primaryActionGradient;
  }

  List<BoxShadow>? _resolveShadows(NeuTheme neu) {
    if (_looksDisabled ||
        widget.tone == NeuButtonTone.quiet ||
        widget.size == ControlSize.small) {
      return null;
    }
    if (_pressed) return neu.pressedShadows;
    if (widget.tone == NeuButtonTone.primary) {
      return neu.primaryButtonShadows;
    }
    return neu.controlShadows;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final reduced = NeuMotion.isReduced(context);
    final duration = NeuMotion.resolvePress(context);
    final curve = NeuMotion.resolvePressCurve(context);
    final metric = widget.size;
    final minTouch = metric.minHeight(context);
    final radius = widget.radius ?? metric.radius;
    final compact = metric == ControlSize.small;
    final quiet = widget.tone == NeuButtonTone.quiet;
    final bg = _resolveBackground(neu);
    final gradient = _resolveGradient(neu);
    final fg = _resolveForeground(
      neu,
      _pressed && widget.tone == NeuButtonTone.primary
          ? neu.accentPressed
          : bg ?? neu.accent,
    );
    final targetScale =
        (_pressed && _enabled && !reduced) ? NeuMotion.pressedScale : 1.0;

    final content = Stack(alignment: Alignment.center, children: [
      Opacity(
          opacity: widget.loading ? 0 : 1,
          child: Row(
            mainAxisSize: widget.expanded ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: widget.flushEnd
                ? MainAxisAlignment.end
                : MainAxisAlignment.center,
            children: [
              if (widget.glyph != null) ...[
                AppSvgIcon(
                  widget.glyph!,
                  size: compact ? 14 : 16,
                  color: fg,
                  strokeWidth: compact ? 1.75 : 1.65,
                ),
                SizedBox(width: compact ? 4 : 6),
              ] else if (widget.icon != null) ...[
                Icon(widget.icon, size: compact ? 14 : 16, color: fg),
                SizedBox(width: compact ? 4 : 6),
              ],
              Flexible(
                  child: Text(widget.label,
                      textAlign:
                          widget.flushEnd ? TextAlign.end : TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontSize: metric.fontSize, color: fg, height: 1.3))),
            ],
          )),
      if (widget.loading)
        Positioned.fill(
            child: Center(
                child: SizedBox.square(
                    dimension: compact ? 13 : 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.6, color: fg)))),
    ]);

    final decoratedButton = AnimatedContainer(
      key: ValueKey<String>('${neu.skinId}:${neu.brightness.name}'),
      duration: duration,
      curve: curve,
      constraints: BoxConstraints(
        minWidth: widget.flushEnd ? 0 : minTouch,
        minHeight: minTouch,
      ),
      padding: quiet
          ? EdgeInsets.fromLTRB(6, 3, widget.flushEnd ? 0 : 6, 3)
          : metric.padding,
      decoration: BoxDecoration(
        color: gradient == null ? bg : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        // Reserve the same stroke in every state to avoid text jitter.
        // Ultra-light custom skins (e.g. 霜白) keep a 1px outline on primary buttons
        // so the button never melts into the white card surface.
        border: Border.all(
            width: widget.flushEnd && !(_focused && _enabled) ? 0 : 1,
            color: _focused && _enabled
                ? neu.accent
                : widget.disabledLook
                    ? neu.disabledDarkBorder
                    : quiet
                        ? neu.transparent
                        : widget.tone == NeuButtonTone.neutral || !_enabled
                            ? _hovered && _enabled
                                ? neu.controlOutline
                                : neu.hairlineBorder
                            : widget.tone == NeuButtonTone.primary &&
                                    bg != null &&
                                    contrastRatio(bg, neu.surface) < 1.5
                                ? neu.controlOutline
                                : neu.transparent),
        boxShadow: _resolveShadows(neu),
      ),
      child: content,
    );

    return RepaintBoundary(
      child: Semantics(
        button: true,
        enabled: !_looksDisabled,
        label: widget.semanticLabel ?? widget.label,
        child: Focus(
          focusNode: _focusNode,
          autofocus: widget.autofocus,
          canRequestFocus: _enabled,
          onKeyEvent: _handleKey,
          child: MouseRegion(
            cursor: !_looksDisabled
                ? SystemMouseCursors.click
                : (_enabled
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.forbidden),
            onEnter: (_) => _setHovered(true),
            onExit: (_) {
              _setHovered(false);
              _setPressed(false);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: _enabled && !widget.disabledLook
                  ? (_) => _setPressed(true)
                  : null,
              onTapUp: _enabled && !widget.disabledLook
                  ? (_) => _setPressed(false)
                  : null,
              onTapCancel: _enabled && !widget.disabledLook
                  ? () => _setPressed(false)
                  : null,
              onTap: _enabled ? widget.onPressed : null,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: targetScale),
                duration: duration,
                curve: curve,
                child: LightSurface(
                    radius: radius,
                    inverse: widget.tone == NeuButtonTone.primary,
                    enabled: _enabled && !widget.disabledLook,
                    child: decoratedButton),
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    alignment: Alignment.center,
                    child: child,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轻拟态开关（支持完整标题行或紧凑纯开关两种展示）。
class NeuSwitch extends StatefulWidget {
  const NeuSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.semanticLabel,
    this.padding = const EdgeInsets.symmetric(vertical: NeuSpace.xs),
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String title;
  final String? subtitle;
  final String? semanticLabel;
  final EdgeInsetsGeometry padding;

  @override
  State<NeuSwitch> createState() => _NeuSwitchState();
}

class _NeuSwitchState extends State<NeuSwitch> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'NeuSwitch');
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus != _focused) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  void _toggle() {
    if (_enabled) {
      widget.onChanged!(!widget.value);
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!_enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _toggle();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final textTheme = Theme.of(context).textTheme;
    final stateDuration = NeuMotion.resolveState(context);
    final stateCurve = NeuMotion.resolveStateCurve(context);
    final pressDuration = NeuMotion.resolvePress(context);
    final pressCurve = NeuMotion.resolvePressCurve(context);
    final reduced = NeuMotion.isReduced(context);

    final thumbScale =
        (_pressed && _enabled && !reduced) ? NeuMotion.pressedScale : 1.0;

    final trackHeight =
        MediaQuery.sizeOf(context).width < NeuTokens.breakpointWide
            ? 26.0
            : 21.0;
    // 暗色默认皮肤下开启态使用高对比浅石色轨道配深墨色滑块，避免灰上加灰难以分辨开关状态；
    // 全皮肤按轨道末端色动态选取滑块前景色，确保浅色系/渐变至纯白的自定义皮肤滑块同样 ≥4.5:1 可见。
    final activeTrackColor = neu.isDark && neu.skinId == defaultSkinId
        ? const Color(0xFFE6E6E2)
        : neu.accent;
    final activeTrackEndColor = neu.isDark && neu.skinId == defaultSkinId
        ? const Color(0xFFD6D6D1)
        : neu.accentLight;
    final offTrackColor = neu.isDark
        ? neu.switchTrackOff
        : ensureVisibleLine(neu.canvas, neu.surface, neu.switchTrackOff);
    final effectiveTrackSample = !_enabled
        ? neu.switchTrackDisabled
        : (widget.value ? activeTrackEndColor : offTrackColor);
    final thumbColor = pickContrastInk(effectiveTrackSample);

    final switchTrack = AnimatedContainer(
      key: ValueKey<String>('${neu.skinId}:${neu.brightness.name}'),
      duration: stateDuration,
      curve: stateCurve,
      width: trackHeight * 1.7,
      height: trackHeight,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: !_enabled
            ? neu.switchTrackDisabled
            : (widget.value ? null : offTrackColor),
        gradient: _enabled && widget.value
            ? LinearGradient(
                colors: <Color>[activeTrackColor, activeTrackEndColor],
              )
            : null,
        borderRadius: const BorderRadius.all(Radius.circular(NeuRadius.pill)),
        border: Border.all(
          color: widget.value && _enabled
              ? (contrastRatio(activeTrackColor, neu.surface) < 1.5
                  ? neu.controlOutline
                  : Colors.transparent)
              : neu.hairlineBorder,
          width: 1,
        ),
        // 焦点环采用外扩 BoxShadow，避免切换边框粗细挤压 15px 滑块。
        boxShadow: _focused && _enabled
            ? <BoxShadow>[
                BoxShadow(
                  color: neu.accent.withValues(alpha: 0.72),
                  spreadRadius: 2,
                  blurRadius: 0,
                ),
              ]
            : null,
      ),
      child: AnimatedAlign(
        alignment: widget.value ? Alignment.centerRight : Alignment.centerLeft,
        duration: stateDuration,
        curve: stateCurve,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: thumbScale),
          duration: pressDuration,
          curve: pressCurve,
          builder: (context, scale, child) {
            return Transform.scale(
              scale: scale,
              child: child,
            );
          },
          child: Container(
            width: trackHeight - 8,
            height: trackHeight - 8,
            decoration: BoxDecoration(
              color: thumbColor,
              shape: BoxShape.circle,
              boxShadow: neu.controlShadows,
            ),
          ),
        ),
      ),
    );

    final compactMode = widget.title.isEmpty && widget.subtitle == null;

    return RepaintBoundary(
      child: Semantics(
        toggled: widget.value,
        enabled: _enabled,
        label: widget.semanticLabel ??
            (widget.title.isEmpty ? '开关' : widget.title),
        hint: widget.subtitle,
        child: Focus(
          focusNode: _focusNode,
          canRequestFocus: _enabled,
          onKeyEvent: _handleKey,
          child: MouseRegion(
            cursor: _enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.forbidden,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown:
                  _enabled ? (_) => setState(() => _pressed = true) : null,
              onTapUp:
                  _enabled ? (_) => setState(() => _pressed = false) : null,
              onTapCancel:
                  _enabled ? () => setState(() => _pressed = false) : null,
              onTap: _enabled ? _toggle : null,
              child: compactMode
                  ? Padding(
                      padding: const EdgeInsets.all(4),
                      child: switchTrack,
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: NeuTokens.minMobileTouchTarget,
                      ),
                      child: Padding(
                        padding: widget.padding,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    widget.title,
                                    style: textTheme.titleSmall?.copyWith(
                                      color: _enabled
                                          ? neu.textPrimary
                                          : neu.textSecondary,
                                    ),
                                  ),
                                  if (widget.subtitle != null) ...<Widget>[
                                    const SizedBox(height: 2),
                                    Text(
                                      widget.subtitle!,
                                      style: textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: NeuSpace.md),
                            switchTrack,
                          ],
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

/// 分段控件选项定义。
@immutable
class NeuSegment<T> {
  const NeuSegment({
    required this.value,
    required this.label,
    this.semanticLabel,
  });

  final T value;
  final String label;
  final String? semanticLabel;
}

/// 分段切换器：在少量互斥视图或选项间就地切换，选中滑块使用主题强调色与对比前景色。
class NeuSegmentedControl<T> extends StatefulWidget {
  const NeuSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.semanticLabel,
  }) : assert(
          segments.length >= 2,
          'NeuSegmentedControl requires at least 2 segments.',
        );

  final List<NeuSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<NeuSegmentedControl<T>> createState() => _NeuSegmentedControlState<T>();
}

class _NeuSegmentedControlState<T> extends State<NeuSegmentedControl<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'NeuSegmentedControl');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus != _focused) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  int get _selectedIndex {
    final idx = widget.segments.indexWhere((s) => s.value == widget.value);
    return idx >= 0 ? idx : 0;
  }

  Alignment _thumbAlignment() {
    final count = widget.segments.length;
    if (count <= 1) return Alignment.center;
    final alignX = -1.0 + (2.0 * _selectedIndex / (count - 1));
    return Alignment(alignX, 0.0);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final count = widget.segments.length;
    final current = _selectedIndex;
    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      final next = (current + 1) % count;
      widget.onChanged(widget.segments[next].value);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final prev = (current - 1 + count) % count;
      widget.onChanged(widget.segments[prev].value);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.home) {
      widget.onChanged(widget.segments.first.value);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.end) {
      widget.onChanged(widget.segments.last.value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final duration = NeuMotion.resolveSwitch(context);
    final curve = NeuMotion.resolveStateCurve(context);

    const double outerRadius = NeuRadius.segmentedTrack;
    const double trackPadding = 3.0;
    final double thumbRadius = NeuRadius.concentric(outerRadius, trackPadding);

    return RepaintBoundary(
      child: Semantics(
        container: true,
        label: widget.semanticLabel,
        child: Focus(
          focusNode: _focusNode,
          canRequestFocus: widget.enabled,
          onKeyEvent: _handleKey,
          child: Container(
            padding: const EdgeInsets.all(trackPadding),
            decoration: BoxDecoration(
              color: neu.insetColor,
              borderRadius: const BorderRadius.all(
                Radius.circular(outerRadius),
              ),
              border: Border.all(
                color: _focused && widget.enabled
                    ? neu.accent.withValues(alpha: 0.85)
                    : neu.hairlineBorder,
                width: 1.0,
              ),
              boxShadow: _focused && widget.enabled
                  ? <BoxShadow>[
                      BoxShadow(
                        color: neu.accent.withValues(alpha: 0.28),
                        spreadRadius: 1.5,
                        blurRadius: 0,
                      ),
                    ]
                  : null,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: ControlSize.medium.minHeight(context) - 8,
              ),
              child: IntrinsicHeight(
                child: Stack(
                  children: <Widget>[
                  Positioned.fill(
                    child: AnimatedAlign(
                      alignment: _thumbAlignment(),
                      duration: duration,
                      curve: curve,
                      child: FractionallySizedBox(
                        widthFactor: 1 / widget.segments.length,
                        heightFactor: 1.0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: neu.primaryGradient,
                            borderRadius: BorderRadius.all(
                              Radius.circular(thumbRadius),
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: neu.accent.withValues(alpha: 0.07),
                                offset: Offset(0, 3),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      for (final segment in widget.segments)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: segment.value == widget.value,
                            enabled: widget.enabled,
                            label: segment.semanticLabel ?? segment.label,
                            child: MouseRegion(
                              cursor: widget.enabled
                                  ? SystemMouseCursors.click
                                  : SystemMouseCursors.forbidden,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: widget.enabled
                                    ? () => widget.onChanged(segment.value)
                                    : null,
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: AnimatedDefaultTextStyle(
                                      duration: duration,
                                      curve: curve,
                                      style: (Theme.of(context)
                                                  .textTheme
                                                  .labelLarge ??
                                              const TextStyle(fontSize: 13.5))
                                          .copyWith(
                                        fontSize: 13.5,
                                        color: segment.value == widget.value
                                            ? neu.onAccent
                                            : neu.textSecondary,
                                      ),
                                      child: Text(
                                        segment.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A shared shell keeps text baselines, padding, focus and validation
/// consistent between text input and selection controls.
class _FormControl extends StatefulWidget {
  const _FormControl(
      {required this.size,
      required this.enabled,
      required this.child,
      this.label,
      this.error,
      this.leading,
      this.onTap});
  final ControlSize size;
  final bool enabled;
  final String? label, error;
  final Widget child;
  final IconData? leading;
  final VoidCallback? onTap;
  @override
  State<_FormControl> createState() => _FormControlState();
}

class _FormControlState extends State<_FormControl> {
  bool focused = false, hover = false;
  @override
  Widget build(BuildContext context) {
    final n = NeuTheme.of(context);
    final m = widget.size;
    final text = Theme.of(context).textTheme;
    final invalid = widget.error?.isNotEmpty == true;
    final edge = invalid
        ? n.danger
        : focused
            ? n.accent
            : hover
                ? n.controlOutline
                : n.hairlineBorder;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.label != null) ...[
            Text(widget.label!,
                style: text.labelMedium
                    ?.copyWith(fontSize: 12.5, color: n.textPrimary)),
            const SizedBox(height: WorkspaceSpacing.labelGap),
          ],
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (v) => setState(() => focused = v),
            child: MouseRegion(
              onEnter: (_) => setState(() => hover = widget.enabled),
              onExit: (_) => setState(() => hover = false),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: widget.enabled ? widget.onTap : null,
                child: AnimatedContainer(
                  duration: NeuMotion.isReduced(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  constraints: BoxConstraints(minHeight: m.minHeight(context)),
                  padding: EdgeInsets.symmetric(horizontal: m.inset - 2),
                  decoration: BoxDecoration(
                      color: !widget.enabled
                          ? n.insetSurface
                          : focused
                              ? n.surface
                              : Color.lerp(n.insetSurface, n.surface, .30),
                      borderRadius: m.corners,
                      border: Border.all(color: edge),
                      boxShadow: focused
                          ? [
                              BoxShadow(
                                  color: edge.withValues(alpha: .10),
                                  blurRadius: 4,
                                  spreadRadius: 1,
                                  offset: const Offset(0, 1))
                            ]
                          : null),
                  child: Row(children: [
                    if (widget.leading != null) ...[
                      Icon(widget.leading,
                          size: 16,
                          color: focused ? n.accent : n.textSecondary),
                      const SizedBox(width: 8),
                    ],
                    Expanded(child: widget.child),
                  ]),
                ),
              ),
            ),
          ),
          if (invalid) ...[
            const SizedBox(height: 4),
            Semantics(
                liveRegion: true,
                child: Text(widget.error!,
                    style: text.bodySmall?.copyWith(color: n.danger))),
          ],
        ]);
  }
}

class NeuInsetField extends StatefulWidget {
  const NeuInsetField({
    super.key,
    required this.controller,
    this.label,
    this.hint,
    this.errorText,
    this.obscureText = false,
    this.maxLines = 1,
    this.keyboardType,
    this.prefixIcon,
    this.suffixWidget,
    this.enabled = true,
    this.autofocus = false,
    this.size = ControlSize.medium,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String? errorText;
  final bool obscureText;
  final int maxLines;
  final TextInputType? keyboardType;
  final IconData? prefixIcon;
  final Widget? suffixWidget;
  final bool enabled;
  final bool autofocus;
  final ControlSize size;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<NeuInsetField> createState() => _NeuInsetFieldState();
}

class _NeuInsetFieldState extends State<NeuInsetField> {
  final _focus = FocusNode(debugLabel: 'NeuInsetField');
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = NeuTheme.of(context);
    return _FormControl(
        size: widget.size,
        label: widget.label,
        error: widget.errorText,
        enabled: widget.enabled,
        leading: widget.prefixIcon,
        onTap: () => _focus.requestFocus(),
        child: Row(children: [
          Expanded(
              child: TextField(
            controller: widget.controller,
            focusNode: _focus,
            autofocus: widget.autofocus,
            enabled: widget.enabled,
            maxLines: widget.maxLines,
            obscureText: widget.obscureText,
            keyboardType: widget.keyboardType,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            cursorColor: n.accent,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.35,
                fontSize: widget.size.fontSize,
                color: widget.enabled ? n.textPrimary : n.textSecondary),
            decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: widget.hint,
                hintMaxLines: 1,
                hintStyle: TextStyle(
                    color: n.textSecondary, fontSize: widget.size.fontSize),
                contentPadding: EdgeInsets.symmetric(
                    vertical: widget.maxLines == 1 ? 4 : 10)),
          )),
          if (widget.suffixWidget != null) ...[
            const SizedBox(width: 8),
            widget.suffixWidget!
          ],
        ]));
  }
}

class NeuProgressBar extends StatelessWidget {
  const NeuProgressBar({
    super.key,
    required this.value,
    this.height = 8,
    this.fillColor,
    this.trackColor,
    this.active = false,
    this.showPercentage = true,
    this.semanticLabel,
  }) : assert(value >= 0.0 && value <= 1.0, 'value must be in [0.0, 1.0].');

  final double value;
  final double height;
  final Color? fillColor;
  final Color? trackColor;
  final bool active;
  final bool showPercentage;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final duration = NeuMotion.resolveState(context);
    final curve = NeuMotion.resolveStateCurve(context);
    const radius = BorderRadius.all(Radius.circular(NeuRadius.pill));
    final percent = (value * 100).round();
    final effectiveFill = fillColor ?? neu.accent;
    final usePrimaryGradient = fillColor == null;

    final track = Container(
      height: height,
      decoration: BoxDecoration(
        color: trackColor ?? neu.insetColor,
        borderRadius: radius,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: duration,
          curve: curve,
          widthFactor: value,
          heightFactor: 1.0,
          child: _TransferLight(
            enabled: active &&
                value > 0 &&
                value < 1 &&
                !NeuMotion.isReduced(context),
            child: DecoratedBox(
                decoration: BoxDecoration(
              color: usePrimaryGradient ? null : effectiveFill,
              gradient: usePrimaryGradient ? neu.primaryGradient : null,
              borderRadius: radius,
            )),
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: Semantics(
        label: semanticLabel,
        value: '$percent%',
        child: showPercentage
            ? Row(
                children: <Widget>[
                  Expanded(child: track),
                  const SizedBox(width: NeuSpace.sm),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 40),
                    child: Text(
                      '$percent%',
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: neu.textPrimary,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : track,
      ),
    );
  }
}

/// 下拉选择项模型。
@immutable
class NeuDropdownOption<T> {
  const NeuDropdownOption({
    required this.value,
    required this.label,
    this.subtitle,
  });

  final T value;
  final String label;
  final String? subtitle;
}

/// 统一下拉选择框，与 NeuInsetField 共用表单外壳、高度档位与焦点/报错反馈。
class NeuDropdown<T> extends StatelessWidget {
  const NeuDropdown({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.emptyHint = '暂无可选项',
    this.prefixIcon,
    this.enabled = true,
    this.size = ControlSize.medium,
  });

  final List<NeuDropdownOption<T>> options;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final String? label;
  final String emptyHint;
  final IconData? prefixIcon;
  final bool enabled;
  final ControlSize size;

  @override
  Widget build(BuildContext context) {
    final n = NeuTheme.of(context);
    final canSelect = enabled && onChanged != null && options.isNotEmpty;
    final current = options.any((o) => o.value == value) ? value : null;
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(
        fontSize: size.fontSize,
        color: canSelect ? n.textPrimary : n.textSecondary,
        height: 1.35);
    return _FormControl(
        size: size,
        enabled: canSelect,
        label: label,
        leading: prefixIcon,
        child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
          value: current,
          isExpanded: true,
          isDense: true,
          alignment: AlignmentDirectional.centerStart,
          dropdownColor: n.surface,
          borderRadius: size.corners,
          menuMaxHeight: 360,
          icon: Icon(Icons.keyboard_arrow_down_rounded,
              size: 18, color: n.textSecondary),
          hint: Text(emptyHint,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          style: style,
          onChanged: canSelect ? onChanged : null,
          items: [
            for (final opt in options)
              DropdownMenuItem<T>(
                  value: opt.value,
                  child: Text(
                      opt.subtitle == null
                          ? opt.label
                          : '${opt.label} (${opt.subtitle})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis))
          ],
        )));
  }
}

class NeuIconBadge extends StatelessWidget {
  const NeuIconBadge({
    super.key,
    this.icon,
    this.glyph,
    this.color,
    this.backgroundColor,
    this.size = 40,
    this.iconSize = 20,
    this.radius = NeuRadius.control,
  }) : assert(icon != null || glyph != null, 'Provide icon or glyph.');

  final IconData? icon;
  final AppIconGlyph? glyph;
  final Color? color;
  final Color? backgroundColor;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final fg = color ?? neu.accent;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor ?? neu.accentSoft,
        borderRadius: BorderRadius.all(Radius.circular(radius)),
      ),
      child: Center(
        child: glyph != null
            ? AppSvgIcon(glyph!, size: iconSize, color: fg)
            : Icon(icon, size: iconSize, color: fg),
      ),
    );
  }
}

/// 统一轻拟态弹窗外壳（标题 + 可选副标题 + 关闭按钮 + 内容区 + 底部操作区）。
class NeuDialog extends StatelessWidget {
  const NeuDialog({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.maxWidth = 460,
    this.showCloseButton = true,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final double maxWidth;
  final bool showCloseButton;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 500;
    final pad = compact ? 16.0 : 24.0;
    return SafeArea(
      child: AnimatedPadding(
        duration: NeuMotion.resolveState(context),
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 24, vertical: 18),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: MediaQuery.sizeOf(context).height * .9,
              ),
              child: Material(
                color: neu.surface,
                surfaceTintColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                elevation: 0,
                shadowColor: Colors.black26,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: neu.hairlineBorder),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 12, 10, 12),
                      child: Row(children: [
                        Expanded(
                            child: Text(title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 17))),
                        if (showCloseButton)
                          IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: neu.textSecondary,
                            ),
                          ),
                      ]),
                    ),
                    Divider(height: 1, color: neu.dividerSubtle),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(pad),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (subtitle != null && subtitle!.isNotEmpty) ...[
                              Text(subtitle!, style: textTheme.bodySmall),
                              const SizedBox(height: 16),
                            ],
                            child,
                          ],
                        ),
                      ),
                    ),
                    if (actions.isNotEmpty)
                      Container(
                        padding:
                            EdgeInsets.symmetric(horizontal: pad, vertical: 12),
                        decoration: BoxDecoration(
                          color: neu.chromeSurface,
                          border:
                              Border(top: BorderSide(color: neu.dividerSubtle)),
                        ),
                        child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 10,
                            runSpacing: 8,
                            children: actions),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一键值对展示行（桌面端水平对齐，窄屏自动折行不挤压）。
class NeuKeyValueRow extends StatelessWidget {
  const NeuKeyValueRow({
    super.key,
    required this.label,
    required this.value,
    this.leadingIcon,
    this.leadingColor,
    this.valueColor,
  });

  final String label;
  final String value;
  final IconData? leadingIcon;
  final Color? leadingColor;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    final effectiveLeadingColor = leadingColor ?? neu.healthy;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 340;
          final labelWidget = Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (leadingIcon != null) ...<Widget>[
                Icon(leadingIcon, size: 17, color: effectiveLeadingColor),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          );
          final valueWidget = Text(
            value,
            style: textTheme.bodySmall?.copyWith(
              color: valueColor ?? neu.textSecondary,
            ),
            textAlign: narrow ? TextAlign.left : TextAlign.right,
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                labelWidget,
                const SizedBox(height: 4),
                valueWidget,
              ],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: labelWidget),
              const SizedBox(width: 12),
              Flexible(child: valueWidget),
            ],
          );
        },
      ),
    );
  }
}

/// 统一轻拟态空状态提示块。
class NeuEmptyState extends StatelessWidget {
  const NeuEmptyState({
    super.key,
    this.icon,
    this.glyph,
    required this.title,
    required this.subtitle,
    this.action,
  }) : assert(icon != null || glyph != null, 'Provide icon or glyph.');

  final IconData? icon;
  final AppIconGlyph? glyph;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final neu = NeuTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 34),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (glyph != null)
            AppSvgIcon(glyph!, size: 32, color: neu.textSecondary)
          else
            Icon(icon, size: 32, color: neu.textSecondary),
          const SizedBox(height: 14),
          Text(
            title,
            style: textTheme.titleSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          if (action != null) ...<Widget>[
            const SizedBox(height: 14),
            action!,
          ],
        ],
      ),
    );
  }
}

/// 统一内容宽度约束容器：宽屏居中限制到 [NeuTokens.maxContentWidth]，避免超宽屏卡片拉散。
class NeuPageContainer extends StatelessWidget {
  const NeuPageContainer({
    super.key,
    required this.child,
    this.maxWidth = NeuTokens.maxContentWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isWide ? maxWidth : double.infinity,
        ),
        child: child,
      ),
    );
  }
}

/// 统一页面头部：与总览页视觉基线对齐（大标题 + 可选副标题 + 右侧操作区）。
class NeuPageHeader extends StatelessWidget {
  const NeuPageHeader({
    super.key,
    this.title,
    this.subtitle,
    this.meta,
    this.actions = const <Widget>[],
  });

  final String? title;
  final String? subtitle;
  final Widget? meta;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final hasLeft = (title != null && title!.isNotEmpty) ||
        (subtitle != null && subtitle!.isNotEmpty) ||
        meta != null;
    final compact = MediaQuery.sizeOf(context).width < 520;

    final leftColumn = hasLeft
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (title != null && title!.isNotEmpty)
                Text(
                  title!,
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                if (title != null && title!.isNotEmpty)
                  const SizedBox(height: 4),
                Text(subtitle!, style: textTheme.bodySmall),
              ],
              if (meta != null) ...<Widget>[
                if ((title != null && title!.isNotEmpty) ||
                    (subtitle != null && subtitle!.isNotEmpty))
                  const SizedBox(height: 6),
                meta!,
              ],
            ],
          )
        : null;

    if (compact && actions.length > 1 && leftColumn != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          leftColumn,
          const SizedBox(height: NeuSpace.sm),
          Wrap(
            spacing: NeuSpace.sm,
            runSpacing: NeuSpace.sm,
            children: actions,
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (leftColumn != null)
          Expanded(child: leftColumn)
        else
          const Spacer(),
        if (actions.isNotEmpty) ...<Widget>[
          const SizedBox(width: NeuSpace.sm),
          for (var i = 0; i < actions.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: NeuSpace.sm),
            actions[i],
          ],
        ],
      ],
    );
  }
}

/// 轻拟态骨架屏卡片：与总览页骨架复用同一套呼吸节奏，尊重系统「减弱动态效果」。
class NeuSkeletonCard extends StatefulWidget {
  const NeuSkeletonCard({
    super.key,
    this.rows = 3,
    this.compact = false,
  });

  final int rows;
  final bool compact;

  @override
  State<NeuSkeletonCard> createState() => _NeuSkeletonCardState();
}

class _NeuSkeletonCardState extends State<NeuSkeletonCard> {
  Timer? _pulseTimer;
  bool _bright = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = NeuMotion.isReduced(context);
    if (reduced) {
      _pulseTimer?.cancel();
      _pulseTimer = null;
    } else {
      _pulseTimer ??= Timer.periodic(NeuMotion.skeletonPeriod, (_) {
        if (mounted) setState(() => _bright = !_bright);
      });
    }
  }

  @override
  void dispose() {
    _pulseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final reduced = NeuMotion.isReduced(context);
    final duration = reduced ? Duration.zero : NeuMotion.skeletonBlend;
    final fill = neu.insetSurface;
    final highlight = Color.lerp(
      neu.insetSurface,
      neu.surface,
      neu.isDark ? 0.30 : 0.55,
    )!;

    Widget bar({required double height, double? width}) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: highlight,
          borderRadius: const BorderRadius.all(Radius.circular(NeuRadius.pill)),
        ),
      );
    }

    return Semantics(
      label: '正在加载',
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: reduced ? 0.85 : (_bright ? 0.92 : 0.52),
          duration: duration,
          curve: NeuMotion.skeletonCurve,
          child: Container(
            padding: EdgeInsets.all(widget.compact ? 14 : 18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[fill, highlight],
              ),
              borderRadius:
                  const BorderRadius.all(Radius.circular(NeuRadius.card)),
              border: Border.all(
                color: neu.hairlineBorder.withValues(alpha: 0.7),
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (var i = 0; i < widget.rows; i++) ...<Widget>[
                  if (i > 0) SizedBox(height: widget.compact ? 12 : 16),
                  Row(
                    children: <Widget>[
                      Container(
                        width: widget.compact ? 34 : 40,
                        height: widget.compact ? 34 : 40,
                        decoration: BoxDecoration(
                          color: highlight,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(NeuRadius.control),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            bar(height: 13, width: i.isEven ? 156 : 124),
                            const SizedBox(height: 8),
                            bar(height: 10, width: i.isEven ? 240 : 188),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      bar(height: 22, width: 58),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Local pointer illumination. Repaint the highlight without rebuilding the
/// contents or changing the hit-test area. No animation runs while idle.
class LightSurface extends StatefulWidget {
  const LightSurface(
      {super.key,
      required this.child,
      this.radius = 10,
      this.inverse = false,
      this.enabled = true});
  final Widget child;
  final double radius;
  final bool inverse, enabled;
  @override
  State<LightSurface> createState() => _LightSurfaceState();
}

class _LightSurfaceState extends State<LightSurface>
    with SingleTickerProviderStateMixin {
  final _point = ValueNotifier<Offset>(Offset.zero);
  late final _presence = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 145),
      reverseDuration: const Duration(milliseconds: 200));
  @override
  void dispose() {
    _presence.dispose();
    _point.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || NeuMotion.isReduced(context)) return widget.child;
    return MouseRegion(
      onEnter: (event) {
        _point.value = event.localPosition;
        _presence.forward();
      },
      onHover: (event) => _point.value = event.localPosition,
      onExit: (_) => _presence.reverse(),
      child: Listener(
          onPointerDown: (event) {
            _point.value = event.localPosition;
            _presence.forward();
          },
          onPointerUp: (event) => _presence.reverse(),
          onPointerCancel: (_) => _presence.reverse(),
          child: RepaintBoundary(
              child: CustomPaint(
                  foregroundPainter: _LightPainter(
                      _point,
                      _presence,
                      NeuTheme.of(context).isDark != widget.inverse,
                      widget.radius),
                  child: widget.child))),
    );
  }
}

/// Surface and rim share the same local light source. Pointer movement
/// repaints this control only; no continuous timer runs at rest.
class _LightPainter extends CustomPainter {
  _LightPainter(this.point, this.presence, this.dark, this.radius)
      : super(repaint: Listenable.merge([point, presence]));
  final ValueNotifier<Offset> point;
  final Animation<double> presence;
  final bool dark;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final t = presence.value;
    if (size.isEmpty || t <= 0) return;
    final plane =
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    final tint = dark ? Colors.white : Colors.black;
    final p = point.value;
    final reach = (size.width * .64).clamp(48.0, 260.0);
    final fill = RadialGradient(colors: [
      tint.withValues(alpha: t * (dark ? .10 : .043)),
      tint.withValues(alpha: 0)
    ]);
    canvas.drawRRect(
        plane,
        Paint()
          ..shader =
              fill.createShader(Rect.fromCircle(center: p, radius: reach)));
    final rim = RadialGradient(colors: [
      tint.withValues(alpha: t * (dark ? .46 : .22)),
      tint.withValues(alpha: 0)
    ]);
    canvas.drawRRect(
        plane.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = rim
              .createShader(Rect.fromCircle(center: p, radius: reach * .85)));
  }

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.dark != dark || old.radius != radius || old.point != point;
}

class _TransferLight extends StatefulWidget {
  const _TransferLight({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;
  @override
  State<_TransferLight> createState() => _TransferLightState();
}

class _TransferLightState extends State<_TransferLight>
    with SingleTickerProviderStateMixin {
  late final _ticker = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1650));
  @override
  void initState() {
    super.initState();
    if (widget.enabled) _ticker.repeat();
  }

  @override
  void didUpdateWidget(_TransferLight old) {
    super.didUpdateWidget(old);
    if (old.enabled != widget.enabled) {
      if (widget.enabled) {
        _ticker.repeat();
      } else {
        _ticker.stop();
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final neu = NeuTheme.of(context);
    final shine = neu.isDark
        ? Colors.white.withValues(alpha: 0.24)
        : Colors.white.withValues(alpha: 0.60);
    return AnimatedBuilder(
        animation: _ticker,
        child: widget.child,
        builder: (ctx, child) {
          final x = _ticker.value * 3 - 1.5;
          return DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(30),
                  gradient: LinearGradient(
                      begin: Alignment(x - .4, 0),
                      end: Alignment(x + .4, 0),
                      colors: [
                        shine.withValues(alpha: 0),
                        shine,
                        shine.withValues(alpha: 0)
                      ])),
              child: child);
        });
  }
}

/// 侧滑对象检查器（Inspector Drawer）。
/// 默认规则：桌面宽屏右缘固定宽度 `width`（448px），保留左侧列表滚动位置与上下文；
/// 这里为何偏离：窄屏与手机（< breakpointWide 或宽度不足）继续锁死 448px 会导致水平溢出并挤压正文；
/// 只在什么条件生效：视口宽度 < NeuTokens.breakpointWide 时铺满全屏宽并收窄内边距至 16px，宽屏按 min(width, viewportWidth) 钳制；
/// 怎样确认没有误伤：在 360px/390px 手机及 1360px 桌面实测设备详情、存储池详情、备份规则与备份位置抽屉均零溢出。
Future<T?> showInspector<T>(
    BuildContext context, String title, WidgetBuilder content,
    {double width = 448, bool scroll = true}) {
  final neu = NeuTheme.of(context);
  final duration = NeuMotion.resolveState(context);
  final curve = NeuMotion.resolveSheetCurve(context);
  return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭详情',
      barrierColor: Colors.black.withValues(alpha: neu.isDark ? .42 : .15),
      transitionDuration: duration,
      transitionBuilder: (_, a, __, child) => SlideTransition(
          position: Tween(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: a, curve: curve)),
          child: child),
      pageBuilder: (ctx, _, __) {
        final n = NeuTheme.of(ctx);
        final viewportWidth = MediaQuery.sizeOf(ctx).width;
        final isNarrow = viewportWidth < NeuTokens.breakpointWide;
        final drawerWidth =
            isNarrow ? viewportWidth : math.min(width, viewportWidth);
        final horizontalInset = isNarrow ? 16.0 : 24.0;
        return Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
                width: drawerWidth,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: isNarrow
                          ? null
                          : Border(
                              left: BorderSide(color: n.hairlineBorder),
                            ),
                      boxShadow: n.extrudedShadows,
                    ),
                    child: Material(
                        color: n.surface,
                        child: SafeArea(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                              Padding(
                                  padding: EdgeInsets.fromLTRB(
                                      horizontalInset, 14, 14, 14),
                                  child: Row(children: [
                                    Expanded(
                                        child: Text(title,
                                            style: Theme.of(ctx)
                                                .textTheme
                                                .titleLarge,
                                            overflow: TextOverflow.ellipsis)),
                                    IconButton(
                                        tooltip: '关闭详情',
                                        onPressed: () =>
                                            Navigator.maybePop(ctx),
                                        icon: Icon(Icons.close_rounded,
                                            size: 18, color: n.textSecondary))
                                  ])),
                              Divider(height: 1, color: n.dividerSubtle),
                              Expanded(
                                  child: scroll
                                      ? SingleChildScrollView(
                                          padding: EdgeInsets.all(
                                              horizontalInset),
                                          child: content(ctx))
                                      : content(ctx)),
                            ]))))));
      });
}
