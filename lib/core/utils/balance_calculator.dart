import '../../features/expenses/domain/expense.dart';
import '../../features/expenses/domain/expense_split.dart';
import '../../features/settlements/domain/settlement.dart';
import 'split_calculator.dart';

/// Computes each member's net balance in a group.
///
/// Positive balance = the member is owed money, negative = the member owes.
class BalanceCalculator {
  BalanceCalculator._();

  static Map<String, double> netBalances({
    required Iterable<String> memberIds,
    required Iterable<Expense> expenses,
    required Iterable<ExpenseSplit> splits,
    Iterable<Settlement> settlements = const [],
  }) {
    final balances = <String, int>{for (final id in memberIds) id: 0};
    void add(String id, int amount) =>
        balances[id] = (balances[id] ?? 0) + amount;

    // The payer is credited with what has been claimed (the sum of the
    // splits), not the receipt total: an item nobody has claimed yet stays
    // on the payer and nobody owes anything for it.
    final payerOf = {for (final e in expenses) e.id: e.paidByMemberId};
    for (final split in splits) {
      final payer = payerOf[split.expenseId];
      if (payer == null) continue;
      final amount = SplitCalculator.toMinor(split.amountOwed);
      add(payer, amount);
      add(split.memberId, -amount);
    }

    // A settlement is money handed from the debtor to the creditor.
    for (final settlement in settlements) {
      final amount = SplitCalculator.toMinor(settlement.amount);
      add(settlement.fromMemberId, amount);
      add(settlement.toMemberId, -amount);
    }

    return balances.map(
      (id, value) => MapEntry(id, SplitCalculator.fromMinor(value)),
    );
  }

  /// What nobody has claimed yet on [expense], in minor units (0 when fully
  /// split). [splits] are that expense's splits.
  static int unsplitMinor(Expense expense, Iterable<ExpenseSplit> splits) {
    final claimed = splits
        .where((s) => s.expenseId == expense.id)
        .fold<int>(0, (sum, s) => sum + SplitCalculator.toMinor(s.amountOwed));
    final open = SplitCalculator.toMinor(expense.totalAmount) - claimed;
    return open > 0 ? open : 0;
  }
}
