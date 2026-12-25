import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/services/qr_payment_service.dart';

void main() {
  group('QrPaymentService', () {
    test('generates valid Czech SPAYD payment string', () {
      final spayd = QrPaymentService.generateSpayd(
        iban: 'CZ6508000000192000145399',
        amount: 450.50,
        currency: 'CZK',
        message: 'Obed',
      );

      expect(spayd.startsWith('SPD*1.0*'), isTrue);
      expect(spayd.contains('ACC:CZ6508000000192000145399*'), isTrue);
      expect(spayd.contains('AM:450.50*'), isTrue);
      expect(spayd.contains('CC:CZK*'), isTrue);
      expect(spayd.contains('MSG:Obed*'), isTrue);
    });

    test('the shared message names the person, group and amount', () {
      final text = QrPaymentService.shareText(
        debtorName: 'Pepa',
        groupName: 'Chata Krkonoše',
        amount: '230 Kč',
        account: '19-2000145399/0800',
        iban: 'CZ65 0800 0000 1920 0014 5399',
        message: 'Chata Krkonoše · Pepa',
      );

      expect(text, contains('Pepa'));
      expect(text, contains('Chata Krkonoše'));
      expect(text, contains('230 Kč'));
      expect(text, contains('QR'));
      expect(text, contains('Účet: 19-2000145399/0800'));
      expect(text, contains('IBAN: CZ65 0800 0000 1920 0014 5399'));
      expect(text, contains('Zpráva: Chata Krkonoše · Pepa'));
      expect(text, isNot(contains('Split Bill')));
    });

    test('a foreign IBAN has no Czech account line', () {
      final text = QrPaymentService.shareText(
        debtorName: 'Pepa',
        groupName: 'Výlet',
        amount: '10 €',
        account: null,
        iban: 'DE89 3704 0044 0532 0130 00',
        message: 'Výlet · Pepa',
      );
      expect(text, isNot(contains('Účet:')));
      expect(text, contains('IBAN: DE89'));
    });
  });
}
