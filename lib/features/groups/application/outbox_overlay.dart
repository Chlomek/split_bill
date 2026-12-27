import '../../../core/sync/outbox.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/domain/expense_split.dart';
import '../../settlements/domain/settlement.dart';

/// Puts what this phone hasn't got onto the server yet ([entries]) on top of
/// the server's copy of one group, changing the given lists. Returns the ids
/// still waiting, and those the server refused with the message to show.
({Set<String> pendingIds, Map<String, String> failedIds}) applyOutbox(
  List<OutboxEntry> entries, {
  required String groupId,
  required List<Expense> expenses,
  required List<ExpenseSplit> splits,
  required List<ExpenseItem> items,
  required List<Settlement> settlements,
}) {
  final pendingIds = <String>{};
  final failedIds = <String, String>{};
  final knownIds = {
    ...expenses.map((e) => e.id),
    ...settlements.map((s) => s.id),
  };
  // Deletions not on the server yet: the item is gone from every view
  // already, even if the copy from the server still has it.
  final deletedIds = <String>{};
  for (final entry in entries) {
    if (entry.groupId != groupId) continue;
    if (entry.kind == OutboxKind.deleteExpense ||
        entry.kind == OutboxKind.deleteSettlement) {
      deletedIds.add(entry.id);
    }
  }
  if (deletedIds.isNotEmpty) {
    expenses.removeWhere((e) => deletedIds.contains(e.id));
    splits.removeWhere((s) => deletedIds.contains(s.expenseId));
    items.removeWhere((i) => deletedIds.contains(i.expenseId));
    settlements.removeWhere((s) => deletedIds.contains(s.id));
  }
  for (final entry in entries) {
    if (entry.groupId != groupId || deletedIds.contains(entry.id)) continue;
    if (knownIds.contains(entry.id)) {
      // The server has it. A waiting expense is a later version of it (its
      // first answer was lost, then it was edited): show that version.
      if (entry.kind != OutboxKind.expense ||
          entry.state != OutboxState.waiting) {
        continue;
      }
      expenses.removeWhere((e) => e.id == entry.id);
      splits.removeWhere((s) => s.expenseId == entry.id);
      items.removeWhere((i) => i.expenseId == entry.id);
    }
    // A sent one is on the server already: counted, without a badge,
    // until the copy on the phone has it.
    if (entry.state == OutboxState.failed) {
      failedIds[entry.id] = entry.error ?? 'Nepodařilo se uložit';
    } else if (entry.state == OutboxState.waiting) {
      pendingIds.add(entry.id);
    }
    final p = entry.payload;
    switch (entry.kind) {
      case OutboxKind.expense:
        expenses.add(Expense.fromJson(_json(p['expense'])));
        splits.addAll([
          for (final s in p['splits'] as List? ?? const [])
            ExpenseSplit.fromJson(_json(s)),
        ]);
        items.addAll([
          for (final i in p['items'] as List? ?? const [])
            ExpenseItem.fromJson(_json(i)),
        ]);
      case OutboxKind.settlement:
        settlements.add(Settlement.fromJson(_json(p['settlement'])));
      case OutboxKind.deleteExpense || OutboxKind.deleteSettlement:
        break; // handled above
    }
  }
  return (pendingIds: pendingIds, failedIds: failedIds);
}

Map<String, dynamic> _json(Object? value) =>
    Map<String, dynamic>.from(value as Map);
