import '../../../core/utils/assignment_calculator.dart';
import '../../expenses/domain/expense_item.dart';

/// A receipt line as it is edited on the assignment screen.
class AssignLine {
  final String id;
  String name;
  int quantity;
  double lineTotal;
  double discount;

  AssignLine({
    required this.id,
    required this.name,
    required this.quantity,
    required this.lineTotal,
    this.discount = 0,
  });

  AssignLine.fromItem(ExpenseItem item)
    : this(
        id: item.id,
        name: item.name,
        quantity: item.quantity,
        lineTotal: item.lineTotal,
        discount: item.discount,
      );

  AssignLine copy() => AssignLine(
    id: id,
    name: name,
    quantity: quantity,
    lineTotal: lineTotal,
    discount: discount,
  );

  ReceiptLine get receiptLine =>
      ReceiptLine(id: id, quantity: quantity, lineTotal: lineTotal);
}
