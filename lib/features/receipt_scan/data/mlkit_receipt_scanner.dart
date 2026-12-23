import 'dart:io';
import 'dart:math';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../domain/receipt_scan_result.dart';
import 'receipt_ocr_layout.dart';
import 'receipt_scanner_service.dart';
import 'receipt_text_parser.dart';

/// On-device local OCR scanner using Google ML Kit Text Recognition.
/// Works offline on both Android and iOS with zero API cost.
///
/// ML Kit only finds the words; [parseReceiptPages] makes a receipt of them.
class MlKitReceiptScanner implements ReceiptScannerService {
  @override
  ReceiptScannerType get type => ReceiptScannerType.mlKit;

  @override
  String get displayName => 'On-Device ML Kit';

  @override
  Future<ReceiptScanResult> scanReceipt(List<File> photos) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final pages = <List<OcrLine>>[];
      final texts = <String>[];
      for (final photo in photos) {
        final text = await recognizer.processImage(InputImage.fromFile(photo));
        texts.add(text.text);
        pages.add([
          for (final block in text.blocks)
            for (final line in block.lines)
              OcrLine([for (final element in line.elements) _word(element)]),
        ]);
      }
      return parseReceiptPages(pages, rawText: texts.join('\n'));
    } finally {
      await recognizer.close();
    }
  }

  static OcrWord _word(TextElement element) {
    final box = element.boundingBox;
    return OcrWord(
      element.text,
      element.cornerPoints.length == 4
          ? [
              for (final p in element.cornerPoints)
                Point(p.x.toDouble(), p.y.toDouble()),
            ]
          : [
              Point(box.left, box.top),
              Point(box.right, box.top),
              Point(box.right, box.bottom),
              Point(box.left, box.bottom),
            ],
    );
  }
}
