import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lanvault_app/theme/nav_icons.dart';

/// Exports every [AppIconGlyph] vector source as a standalone 20×20 SVG file
/// into `assets/icons/` so SVG assets stay 1:1 synchronized with Flutter paths.
void main() {
  test('export SVG icon masters', () {
    final outDir = Directory('assets/icons')..createSync(recursive: true);
    for (final glyph in AppIconGlyph.values) {
      final file = File('${outDir.path}/${glyph.assetName}.svg');
      file.writeAsStringSync(AppSvgIcon.toSvg(glyph));
    }
    expect(outDir.listSync().whereType<File>().length, AppIconGlyph.values.length);
  });
}
