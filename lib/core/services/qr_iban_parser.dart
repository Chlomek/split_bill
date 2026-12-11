import '../utils/iban_validator.dart';

/// Finds the account number in the text of a payment QR code.
///
/// Understands the Czech "QR platba" (`SPD*1.0*ACC:CZ65…*AM:…`), the EU
/// payment QR (EPC: `BCD`, IBAN on line 7), and a bare IBAN, alone or inside
/// other text. Only an IBAN with a correct checksum is returned.
class QrIbanParser {
  QrIbanParser._();

  static final RegExp _ibanStart = RegExp(r'[A-Z]{2}\d{2}');

  /// The normalised IBAN, or null when [raw] holds none.
  static String? extract(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    if (text.toUpperCase().startsWith('SPD*')) {
      for (final part in text.split('*')) {
        if (part.toUpperCase().startsWith('ACC:')) {
          // "ACC:IBAN" or "ACC:IBAN+BIC".
          final value = part.substring(4).split('+').first;
          final iban = _valid(value);
          if (iban != null) return iban;
        }
      }
      return null;
    }

    final lines = text.split(RegExp(r'\r?\n'));
    if (lines.first.trim() == 'BCD' && lines.length > 6) {
      final iban = _valid(lines[6]);
      if (iban != null) return iban;
    }

    final whole = _valid(text);
    if (whole != null) return whole;

    // Somewhere in other text: from each "CC00" start, the letters and
    // digits that follow (spaces allowed), trying every length.
    final upper = text.toUpperCase();
    for (final start in _ibanStart.allMatches(upper)) {
      final chars = StringBuffer();
      for (var i = start.start; i < upper.length && chars.length < 34; i++) {
        final c = upper[i];
        if (RegExp('[A-Z0-9]').hasMatch(c)) {
          chars.write(c);
        } else if (c != ' ') {
          break;
        }
      }
      final candidate = chars.toString();
      for (var length = candidate.length; length >= 15; length--) {
        final iban = _valid(candidate.substring(0, length));
        if (iban != null) return iban;
      }
    }
    return null;
  }

  static String? _valid(String value) {
    final iban = IbanValidator.normalize(value);
    return IbanValidator.isValid(iban) ? iban : null;
  }
}
