import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../../core/sync/outbox.dart';
import '../../../core/utils/assignment_calculator.dart';
import '../../../core/utils/balance_calculator.dart';
import '../../../core/utils/debt_simplifier.dart';
import '../../auth/data/profile_repository.dart';
import '../../auth/domain/user_profile.dart';
import '../../expenses/data/expense_repository.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../settlements/data/settlement_repository.dart';
import '../data/group_repository.dart';
import '../domain/group_member.dart';
import 'group_detail.dart';
import 'outbox_overlay.dart';

/// The person using this device; null until onboarding is finished.
final profileProvider = FutureProvider<UserProfile?>(
  (ref) => ref.watch(profileRepositoryProvider).getProfile(),
);

/// IBAN stored on this device only.
final ibanProvider = FutureProvider<String?>(
  (ref) => ref.watch(profileRepositoryProvider).getIban(),
);

final groupDetailProvider = FutureProvider.family<GroupDetail?, String>((
  ref,
  groupId,
) async {
  final group = await ref.watch(groupRepositoryProvider).getGroup(groupId);
  if (group == null) return null;

  final members = await ref.watch(groupRepositoryProvider).getMembers(groupId);
  final expenses = await ref
      .watch(expenseRepositoryProvider)
      .getExpenses(groupId);
  final splits = await ref.watch(expenseRepositoryProvider).getSplits(groupId);
  final items = await ref.watch(expenseRepositoryProvider).getItems(groupId);
  final settlements = await ref
      .watch(settlementRepositoryProvider)
      .getSettlements(groupId);
  final profile = await ref.watch(profileProvider.future);

  // Add what this phone hasn't got onto the server yet. An entry whose
  // expense is already in the copy from the server is counted only once.
  ref.watch(outboxEntriesProvider);
  final unsent = applyOutbox(
    ref.read(outboxProvider).entries,
    groupId: groupId,
    expenses: expenses,
    splits: splits,
    items: items,
    settlements: settlements,
  );

  final balances = BalanceCalculator.netBalances(
    memberIds: members.map((m) => m.id),
    expenses: expenses,
    splits: splits,
    settlements: settlements,
  );

  final me = profile == null
      ? null
      : members.where((m) => m.userId == profile.id).lastOrNull;

  return GroupDetail(
    group: group,
    members: members,
    expenses: expenses,
    splits: splits,
    items: items,
    settlements: settlements,
    events: [
      for (final e in ref.read(localStoreProvider).events)
        if (e.groupId == groupId) e,
    ],
    balances: balances,
    unsplitMinor: _unsplitAmounts(expenses, items, members),
    debts: DebtSimplifier.simplifyDebts(balances),
    me: me,
    pendingIds: unsent.pendingIds,
    failedIds: unsent.failedIds,
    offline: ref.watch(syncStatusProvider) == SyncStatus.offline,
    lastSyncedAt: ref.read(localStoreProvider).lastSyncedAt,
  );
});

/// Per expense, what the saved item assignments leave unclaimed.
Map<String, int> _unsplitAmounts(
  List<Expense> expenses,
  List<ExpenseItem> items,
  List<GroupMember> members,
) {
  final memberIds = members.map((m) => m.id).toList();
  final byExpense = <String, List<ExpenseItem>>{};
  for (final item in items) {
    (byExpense[item.expenseId] ??= []).add(item);
  }
  final result = <String, int>{};
  for (final expense in expenses) {
    final lines = byExpense[expense.id];
    if (lines == null) continue;
    final open = AssignmentCalculator.calculate(
      lines: [for (final i in lines) i.receiptLine],
      assignments: {for (final i in lines) i.id: i.assignment},
      members: memberIds,
      receiptTotal: expense.totalAmount,
    ).openMinor;
    if (open > 0) result[expense.id] = open;
  }
  return result;
}

/// Rebuilds the group views whenever the outbox changes.
final outboxEntriesProvider = StreamProvider<List<OutboxEntry>>((ref) async* {
  final outbox = ref.watch(outboxProvider);
  yield outbox.entries;
  yield* outbox.changes;
});

/// All groups, newest activity first, for the home screen.
final groupListProvider = FutureProvider<List<GroupDetail>>((ref) async {
  final groups = await ref.watch(groupRepositoryProvider).getGroups();
  final details = <GroupDetail>[];
  for (final group in groups) {
    final detail = await ref.watch(groupDetailProvider(group.id).future);
    if (detail != null) details.add(detail);
  }
  details.sort((a, b) {
    final aDate = a.lastActivity ?? a.group.createdAt;
    final bDate = b.lastActivity ?? b.group.createdAt;
    return bDate.compareTo(aDate);
  });
  return details;
});
