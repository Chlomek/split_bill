import 'package:uuid/uuid.dart';

/// Represents a single line item parsed from a receipt.
class ScannedReceiptItem {
  final String id = const Uuid().v4();
  final String name;
  final double price;
  final int quantity;

  /// Discount for this line that is already subtracted from [price]
  /// (positive number, informational only).
  final double discount;

  ScannedReceiptItem({
    required this.name,
    required this.price,
    this.quantity = 1,
    this.discount = 0,
  });
}
