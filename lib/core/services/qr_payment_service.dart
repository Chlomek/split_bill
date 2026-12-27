/// Service for generating Czech QR payment strings (SPAYD, "QR Platba").
class QrPaymentService {
  /// The message that goes with the QR image when the person who is owed
  /// money shares it: it works as a reminder and as the payment details.
  /// [account] is the Czech account number form, null for foreign IBANs.
  static String shareText({
    required String debtorName,
    required String groupName,
    required String amount,
    required String? account,
    required String iban,
    required String message,
  }) =>
      '$debtorName, za „$groupName“ mi dlužíš $amount. '
      'Zaplatit můžeš QR kódem v příloze, nebo na účet:\n'
      '${account != null ? 'Účet: $account\n' : ''}'
      'IBAN: $iban\n'
      'Zpráva: $message';

  QrPaymentService._();

  /// Generates a Czech SPAYD (Short Payment Descriptor) string for "QR Platba".
  /// Standard: SPD*1.0*ACC:CZ...*AM:120.50*CC:CZK*MSG:Split bill*
  static String generateSpayd({
    required String iban,
    required double amount,
    String currency = 'CZK',
    String? message,
  }) {
    final cleanIban = iban.replaceAll(' ', '').toUpperCase();
    final buffer = StringBuffer('SPD*1.0*');

    buffer.write('ACC:$cleanIban*');
    buffer.write('AM:${amount.toStringAsFixed(2)}*');
    buffer.write('CC:$currency*');

    if (message != null && message.isNotEmpty) {
      // Limit message to 60 alphanumeric characters per SPAYD spec
      final cleanMsg = message.replaceAll('*', ' ').trim();
      buffer.write(
        'MSG:${cleanMsg.length > 60 ? cleanMsg.substring(0, 60) : cleanMsg}*',
      );
    }

    return buffer.toString();
  }
}
