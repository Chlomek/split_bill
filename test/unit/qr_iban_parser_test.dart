import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/services/qr_iban_parser.dart';

void main() {
  const iban = 'CZ6508000000192000145399';

  test('Czech QR platba: the account is the IBAN', () {
    expect(
      QrIbanParser.extract('SPD*1.0*ACC:$iban*AM:120.50*CC:CZK*MSG:Pivo'),
      iban,
    );
  });

  test('QR platba with a BIC after the IBAN', () {
    expect(
      QrIbanParser.extract('SPD*1.0*ACC:$iban+GIBACZPX*AM:1*CC:CZK'),
      iban,
    );
  });

  test('QR platba without a payment amount (just the account)', () {
    expect(QrIbanParser.extract('SPD*1.0*ACC:$iban'), iban);
  });

  test('the account is found wherever it stands, and in lower case', () {
    expect(
      QrIbanParser.extract('SPD*1.0*CC:CZK*acc:${iban.toLowerCase()}'),
      iban,
    );
  });

  test('EU payment QR (EPC) keeps the IBAN on line 7', () {
    const epc =
        'BCD\n002\n1\nSCT\nGIBACZPX\nJan Novák\n$iban\nEUR12.50\n\n\nPivo';
    expect(QrIbanParser.extract(epc), iban);
  });

  test('a bare IBAN, with spaces', () {
    expect(QrIbanParser.extract('CZ65 0800 0000 1920 0014 5399'), iban);
  });

  test('an IBAN inside other text', () {
    expect(QrIbanParser.extract('Platba na účet $iban díky'), iban);
  });

  test('a foreign IBAN is accepted when its checksum is right', () {
    expect(
      QrIbanParser.extract('SPD*1.0*ACC:DE89370400440532013000'),
      'DE89370400440532013000',
    );
  });

  test('a wrong checksum, no account or junk gives null', () {
    expect(
      QrIbanParser.extract('SPD*1.0*ACC:CZ6508000000192000145398'),
      isNull,
    );
    expect(QrIbanParser.extract('SPD*1.0*AM:100*CC:CZK'), isNull);
    expect(QrIbanParser.extract('https://example.com/menu'), isNull);
    expect(QrIbanParser.extract(''), isNull);
  });
}
