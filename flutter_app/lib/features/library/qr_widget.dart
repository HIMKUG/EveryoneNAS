import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

class LocalQr extends StatelessWidget {
  const LocalQr(
    this.value, {
    super.key,
    this.semanticLabel = '二维码',
    this.size = 184,
  });

  final String value;
  final String semanticLabel;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Semantics(
        image: true,
        label: semanticLabel,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark
                  ? const Color(0x28FFFFFF)
                  : const Color(0x1F000000),
            ),
          ),
          child: CustomPaint(
            size: Size.square(size),
            painter: _Code(value),
          ),
        ),
      ),
    );
  }
}

class _Code extends CustomPainter {
  _Code(this.value);
  final String value;
  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(
        QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M));
    final step = size.width / (image.moduleCount + 8);
    final paint = Paint()
      ..isAntiAlias = false
      ..color = Colors.white;
    canvas.drawRect(Offset.zero & size, paint);
    paint.color = Colors.black;
    for (int r = 0; r < image.moduleCount; r++) {
      for (int c = 0; c < image.moduleCount; c++) {
        if (image.isDark(r, c)) {
          canvas.drawRect(
              Rect.fromLTWH((c + 4) * step, (r + 4) * step, step, step), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Code old) => old.value != value;
}

({String address, int port, String fingerprint, String pin}) decodePairing(
    String text) {
  final uri = Uri.parse(text.trim());
  final q = uri.queryParameters;
  final host = q['ip'] ?? '', fp = q['fp'] ?? '', pin = q['pin'] ?? '';
  final port = int.tryParse(q['port'] ?? '');
  if (uri.scheme != 'lanvault' ||
      uri.host != 'pair' ||
      host.isEmpty ||
      host.length > 253 ||
      !RegExp(r'^[a-zA-Z0-9:._-]+$').hasMatch(host) ||
      port == null ||
      port < 1 ||
      port > 65535 ||
      !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(fp) ||
      pin.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(pin)) {
    throw const FormatException('无效的配对信息，请重新扫码或复制完整链接');
  }
  return (address: host, port: port, fingerprint: fp, pin: pin);
}
