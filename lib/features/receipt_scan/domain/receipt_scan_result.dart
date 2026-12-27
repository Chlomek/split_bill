import 'scanned_receipt_item.dart';

/// Identifier for which OCR / Vision engine produced the scan.
enum ReceiptScannerType { aiVision, mlKit }

/// Why the AI could not read the receipt and the on-device reader was used.
enum AiFallbackReason {
  /// Not signed in, so the AI reader on the server can't be used.
  noKey,

  /// The AI service was overloaded (or timed out), even after retrying.
  busy,

  /// The API key's quota (requests per minute or per day) is used up.
  quota,

  /// No connection to the AI service.
  offline,

  /// Any other error (bad response, unexpected status).
  error,
}

/// Normalized output produced by any receipt scanning engine.
class ReceiptScanResult {
  final List<ScannedReceiptItem> items;

  /// Discount on the whole purchase (e.g. a percentage coupon), as a positive
  /// number. It is already reflected in [totalAmount].
  final double? generalDiscount;
  final double? totalAmount;
  final String? currency;
  final String? merchantName;
  final String? rawText;
  final ReceiptScannerType scannerType;

  /// Set when the AI was tried but the on-device reader produced this result.
  final AiFallbackReason? fallbackReason;

  const ReceiptScanResult({
    required this.items,
    this.generalDiscount,
    this.totalAmount,
    this.currency,
    this.merchantName,
    this.rawText,
    required this.scannerType,
    this.fallbackReason,
  });

  /// The same result, marked with why the AI was not used.
  ReceiptScanResult withFallbackReason(AiFallbackReason reason) =>
      ReceiptScanResult(
        items: items,
        generalDiscount: generalDiscount,
        totalAmount: totalAmount,
        currency: currency,
        merchantName: merchantName,
        rawText: rawText,
        scannerType: scannerType,
        fallbackReason: reason,
      );
}
