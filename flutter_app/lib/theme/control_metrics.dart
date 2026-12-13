import 'package:material_ui/material_ui.dart';

/// Size, emphasis (NeuButtonTone), and available width are independent.
/// A browse button uses the same size as its adjacent text field.
enum ControlSize {
  small(28, 10, 6, 6, 12.5),
  medium(36, 14, 8, 8, 14),
  large(44, 18, 11, 12, 15);

  const ControlSize(
      this.height, this.inset, this.radius, this.gap, this.fontSize);
  final double height;
  final double inset;
  final double radius;
  final double gap;
  final double fontSize;

  double minHeight(BuildContext context) {
    final platform = Theme.of(context).platform;
    if (platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS ||
        MediaQuery.sizeOf(context).width < 600) {
      return 48;
    }
    return height;
  }

  EdgeInsets get padding =>
      EdgeInsets.symmetric(horizontal: inset, vertical: 3);
  BorderRadius get corners => BorderRadius.circular(radius);
}

abstract final class WorkspaceSpacing {
  static const double labelGap = 6;
  static const double fieldGap = 16;
  static const double sectionGap = 24;
  static const double gutter = 32;
  static const double sideInset = 24;
  static double page(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 840 ? gutter : 16;
}

/// The same track positions labels, values and right-aligned actions. Text
/// slots grow at large accessibility scales, without clipping the glyphs.
abstract final class WorkspaceGrid {
  static const double heading = 32;
  static const double line = 20;
  static const double caption = 18;
  static const double innerGap = 4;
  static const double row = 64;
  static const double peerRow = 48;
  static const double gap = 24;
  static const double topInset = 16;
  static const double summaryHeight = topInset + heading + 3 * peerRow;

  static double slot(BuildContext context, double height, double fontSize) {
    final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
    return height + (scaled - fontSize).clamp(0, double.infinity) * 1.5;
  }
}
