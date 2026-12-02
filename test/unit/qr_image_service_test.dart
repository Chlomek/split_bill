import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:split_bill/core/services/qr_image_service.dart';
import 'package:split_bill/core/services/qr_payment_service.dart';

void main() {
  testWidgets('renders a payment card with the QR code as a PNG', (
    tester,
  ) async {
    final payload = QrPaymentService.generateSpayd(
      iban: 'CZ6508000000192000145399',
      amount: 1060,
      message: 'Chata Krkonoše · Pepa',
    );

    final png = await tester.runAsync(
      () => QrImageService.paymentCardPng(
        payload: payload,
        heading: 'Split Bill · Chata Krkonoše',
        title: 'Pepa → Kája',
        amount: '1 060 Kč',
        footer: 'QR Platba · CZK · naskenuj v bance',
      ),
    );

    final image = img.decodePng(png!)!;
    expect(image.width, 900);
    // Text above and below a 772 px square code.
    expect(image.height, greaterThan(900));

    // The QR area is not blank: it contains both dark and light modules.
    final centreY = image.height ~/ 2;
    final row = [
      for (var x = 100; x < 800; x += 4) image.getPixel(x, centreY).r,
    ];
    expect(row.any((v) => v < 60), isTrue);
    expect(row.any((v) => v > 200), isTrue);

    final out = Platform.environment['QR_CARD_OUT'];
    if (out != null) File(out).writeAsBytesSync(png);
  });
}
