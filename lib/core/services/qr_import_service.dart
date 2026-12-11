import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';

import 'qr_iban_parser.dart';

/// Lets the person pick an image (a bank app screenshot) from the gallery.
/// Returns its path, or null when the picker was closed. Replaceable in
/// tests.
final qrImagePickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () async =>
          (await ImagePicker().pickImage(source: ImageSource.gallery))?.path,
);

/// Reads the text of every QR code in the image at a path, on the phone.
/// Replaceable in tests.
final qrReaderProvider = Provider<Future<List<String>> Function(String path)>(
  (ref) => (path) async {
    final scanner = BarcodeScanner(formats: [BarcodeFormat.qrCode]);
    try {
      final codes = await scanner.processImage(InputImage.fromFilePath(path));
      return [
        for (final code in codes)
          if (code.rawValue != null) code.rawValue!,
      ];
    } finally {
      await scanner.close();
    }
  },
);

/// Result of [importIbanFromQr].
sealed class QrImport {
  const QrImport();
}

/// The picker was closed.
class QrImportCancelled extends QrImport {
  const QrImportCancelled();
}

/// A QR code with an account was found.
class QrImportFound extends QrImport {
  final String iban;

  const QrImportFound(this.iban);
}

/// The image had no QR code, or none with an account.
class QrImportNothing extends QrImport {
  const QrImportNothing();
}

/// Picks an image and looks for an IBAN in its QR codes.
Future<QrImport> importIbanFromQr(WidgetRef ref) async {
  final path = await ref.read(qrImagePickerProvider)();
  if (path == null) return const QrImportCancelled();
  final texts = await ref.read(qrReaderProvider)(path);
  for (final text in texts) {
    final iban = QrIbanParser.extract(text);
    if (iban != null) return QrImportFound(iban);
  }
  return const QrImportNothing();
}
