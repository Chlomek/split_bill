import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../config/theme.dart';

/// Draws a shareable payment card: who pays whom, the amount and the
/// QR Platba code, as a PNG image.
class QrImageService {
  QrImageService._();

  static const double _width = 900;
  static const double _padding = 64;
  static const double _qrSize = _width - 2 * _padding;

  /// Returns the card as PNG bytes.
  ///
  /// [payload] is the SPAYD string encoded in the QR code; [heading] is a
  /// small line on top (e.g. the group), [title] who pays whom, [amount] the
  /// formatted amount and [footer] a hint under the code.
  static Future<Uint8List> paymentCardPng({
    required String payload,
    required String heading,
    required String title,
    required String amount,
    required String footer,
  }) async {
    TextPainter text(String value, TextStyle style) => TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: _width - 2 * _padding);

    final headingText = text(
      heading,
      const TextStyle(
        fontFamily: AppFonts.ui,
        fontSize: 30,
        color: AppColors.muted,
      ),
    );
    final titleText = text(
      title,
      const TextStyle(
        fontFamily: AppFonts.ui,
        fontSize: 44,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
    );
    final amountText = text(
      amount,
      const TextStyle(
        fontFamily: AppFonts.mono,
        fontSize: 72,
        fontWeight: FontWeight.w600,
        color: AppColors.ink,
      ),
    );
    final footerText = text(
      footer,
      const TextStyle(
        fontFamily: AppFonts.mono,
        fontSize: 26,
        color: AppColors.muted,
      ),
    );

    final height =
        _padding +
        headingText.height +
        12 +
        titleText.height +
        12 +
        amountText.height +
        40 +
        _qrSize +
        32 +
        footerText.height +
        _padding;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, _width, height),
      Paint()..color = Colors.white,
    );

    var y = _padding;
    void drawCentered(TextPainter painter) {
      painter.paint(canvas, Offset((_width - painter.width) / 2, y));
      y += painter.height;
    }

    drawCentered(headingText);
    y += 12;
    drawCentered(titleText);
    y += 12;
    drawCentered(amountText);
    y += 40;

    canvas.save();
    canvas.translate(_padding, y);
    QrPainter(
      data: payload,
      version: QrVersions.auto,
      gapless: true,
      eyeStyle: const QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: AppColors.ink,
      ),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: AppColors.ink,
      ),
    ).paint(canvas, const Size.square(_qrSize));
    canvas.restore();
    y += _qrSize + 32;

    drawCentered(footerText);

    final image = await recorder.endRecording().toImage(
      _width.toInt(),
      height.ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return bytes!.buffer.asUint8List();
  }

  /// Writes [png] to the temporary directory for sharing and returns it.
  static Future<File> writeTemp(Uint8List png) async {
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/split_bill_qr_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(png);
    return file;
  }
}
