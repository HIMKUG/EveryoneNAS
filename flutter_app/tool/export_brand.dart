import 'dart:typed_data';
// Run from flutter_app with flutter test tool/export_brand.dart.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lanvault_app/theme/brand_mark.dart';
import 'package:lanvault_app/theme/neu_theme.dart';
import 'package:lanvault_app/bridge/lanvault_bridge.dart';

Future<Uint8List> raster(
    int w, int h, void Function(Canvas canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<Uint8List> tile(int edge) => raster(edge, edge, (canvas) {
      final e = edge.toDouble();
      final rect = Offset.zero & Size.square(e);
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(e * .239)),
          Paint()
            ..shader = const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xff383838),
                  Color(0xff111111),
                  Color(0xff070707)
                ]).createShader(rect));
      final inset = edge < 32 ? .12 : .162;
      canvas.translate(e * inset, e * inset);
      const NasMark(Colors.white)
          .paint(canvas, Size.square(e * (1 - 2 * inset)));
    });

void main() {
  testWidgets('export two-bay NAS vectors and platform icon sizes',
      (tester) async {
    await tester.runAsync(() async {
      final raw = await LanVaultBridge.decodeWoff2ToSfnt(
          File('assets/fonts/SourceHanSansOLD-Medium.woff2').readAsBytesSync());
      final loader = FontLoader(NeuTokens.appFontFamily)
        ..addFont(Future.value(ByteData.sublistView(raw)));
      await loader.load();
      const ink = Color(0xff161616);
      File('assets/brand/everyonenas.svg').writeAsStringSync(NasMark.svg());
      File('assets/brand/logo_mark.png')
          .writeAsBytesSync(await raster(512, 512, (canvas) {
        const NasMark(ink).paint(canvas, const Size.square(512));
      }));

      final brand = await raster(700, 160, (canvas) {
        canvas.save();
        canvas.translate(12, 16);
        const NasMark(ink).paint(canvas, const Size.square(128));
        canvas.restore();
        final text = TextPainter(
            textDirection: TextDirection.ltr,
            text: const TextSpan(
                text: 'EveryoneNAS',
                style: TextStyle(
                    fontFamily: NeuTokens.appFontFamily,
                    color: ink,
                    fontSize: 82,
                    letterSpacing: -2.1)))
          ..layout();
        final scale = math.min(1.0, 514 / text.width);
        canvas.translate(166, (160 - text.height * scale) / 2);
        canvas.scale(scale);
        text.paint(canvas, Offset.zero);
        text.dispose();
      });
      File('assets/brand/logo_full.png').writeAsBytesSync(brand);
      for (final item in {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192
      }.entries) {
        File('android/app/src/main/res/mipmap-${item.key}/ic_launcher.png')
            .writeAsBytesSync(await tile(item.value));
      }
      const sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
      final header = ByteData(6 + 16 * sizes.length)
        ..setUint16(2, 1, Endian.little)
        ..setUint16(4, sizes.length, Endian.little);
      final payload = BytesBuilder();
      for (final (i, size) in sizes.indexed) {
        final data = await tile(size);
        final pos = 6 + 16 * i;
        header
          ..setUint8(pos, size % 256)
          ..setUint8(pos + 1, size % 256)
          ..setUint16(pos + 4, 1, Endian.little)
          ..setUint16(pos + 6, 32, Endian.little)
          ..setUint32(pos + 8, data.length, Endian.little)
          ..setUint32(
              pos + 12, header.lengthInBytes + payload.length, Endian.little);
        payload.add(data);
      }
      File('windows/runner/resources/app_icon.ico').writeAsBytesSync(
          [...header.buffer.asUint8List(), ...payload.takeBytes()]);
    });
  });
}
