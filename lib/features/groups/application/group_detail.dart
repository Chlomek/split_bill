import '../../../core/utils/split_calculator.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/domain/expense_split.dart';
import '../../settlements/domain/settlement.dart';
import '../../settlements/domain/settlement_debt.dart';
import '../domain/group.dart';
import '../domain/group_event.dart';
import '../domain/group_member.dart';

/// Everything the group detail screen needs, with balances already computed.
class GroupDetail {
  final Group group;
  final List<GroupMember> members;
  final List<Expense> expenses;
  final List<ExpenseSplit> splits;
  final List<ExpenseItem> items;
  final List<Settlement> settlements;

  /// Notes in the history, such as who unlinked whom from their phone.
  final List<GroupEvent> events;

  /// Member ID -> net balance (positive = is owed, negative = owes).
  final Map<String, double> balances;

  /// Expense ID to the amount nobody has claimed yet, in minor units; only
  /// receipts with something left. Worked out from the saved item
  /// assignments, because the payer's share already includes it.
  final Map<String, int> unsplitMinor;

  /// Minimal list of payments that settles the whole group.
  final List<SettlementDebt> debts;

  /// The membership of the current user in this group, if any.
  final GroupMember? me;

  /// Expenses and settlements on this phone that the server doesn't have
  /// yet ("Čeká na uložení"). They are counted in [balances].
  final Set<String> pendingIds;

  /// Expenses and settlements the server refused, with the message to show.
  /// Also counted, until the user retries or discards them.
  final Map<String, String> failedIds;

  /// The last refresh couldn't reach the server; data is from [lastSyncedAt].
  final bool offline;
  final DateTime? lastSyncedAt;

  const GroupDetail({
    required this.group,
    required this.members,
    required this.expenses,
    required this.splits,
    required this.items,
    required this.settlements,
    this.events = const [],
    required this.balances,
    this.unsplitMinor = const {},
    required this.debts,
    required this.me,
    this.pendingIds = const {},
    this.failedIds = const {},
    this.offline = false,
    this.lastSyncedAt,
  });

  double get totalSpent => expenses.fold(0.0, (sum, e) => sum + e.totalAmount);

  List<ExpenseItem> itemsOf(String expenseId) =>
      items.where((i) => i.expenseId == expenseId).toList();

  List<ExpenseSplit> splitsOf(String expenseId) =>
      splits.where((s) => s.expenseId == expenseId).toList();

  GroupMember? member(String memberId) =>
      members.where((m) => m.id == memberId).firstOrNull;

  /// Simplified debts in which the current user pays or is paid.
  List<SettlementDebt> get myDebts => me == null
      ? const []
      : debts
            .where((d) => d.fromMemberId == me!.id || d.toMemberId == me!.id)
            .toList();

  /// Simplified debts paid to the current user, largest first.
  List<SettlementDebt> get owedToMe => me == null
      ? const []
      : (debts.where((d) => d.toMemberId == me!.id).toList()
          ..sort((a, b) => b.amount.compareTo(a.amount)));

  double get myBalance => me == null ? 0 : balances[me!.id] ?? 0;

  /// What nobody has claimed yet on an expense, in crowns (0 when fully
  /// split). It sits in the payer's share until someone claims it.
  double unsplitOf(String expenseId) =>
      SplitCalculator.fromMinor(unsplitMinor[expenseId] ?? 0);

  /// Receipts with something still unclaimed, newest first.
  List<Expense> get unsplitExpenses =>
      expenses.where((e) => (unsplitMinor[e.id] ?? 0) > 0).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  String memberName(String memberId) =>
      member(memberId)?.displayName ?? 'Neznámý člen';

  DateTime? get lastActivity {
    final dates = [
      ...expenses.map((e) => e.createdAt),
      ...settlements.map((s) => s.createdAt),
    ];
    if (dates.isEmpty) return null;
    return dates.reduce((a, b) => a.isAfter(b) ? a : b);
  }
}
