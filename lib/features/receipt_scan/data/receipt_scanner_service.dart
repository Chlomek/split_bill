import 'dart:io';
import '../domain/receipt_scan_result.dart';

/// Contract for all receipt scanning engines (AI, ML Kit).
/// This makes OCR engines fully swappable without affecting UI or business logic.
abstract class ReceiptScannerService {
  /// Reads one receipt from [photos] and returns structured line items.
  /// A long receipt may be photographed in several parts, possibly
  /// overlapping; together they make one result.
  Future<ReceiptScanResult> scanReceipt(List<File> photos);
}
