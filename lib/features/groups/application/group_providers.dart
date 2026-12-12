import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/sync/migration_service.dart';
import '../../../core/sync/outbox.dart';
import '../../../core/utils/assignment_calculator.dart';
import '../../../core/utils/balance_calculator.dart';
import '../../../core/utils/debt_simplifier.dart';
import '../../../core/utils/split_calculator.dart';
import '../../auth/data/profile_repository.dart';
import '../../auth/domain/user_profile.dart';
import '../../expenses/data/expense_repository.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/domain/expense_split.dart';
import '../../settlements/data/settlement_repository.dart';
import '../../settlements/domain/settlement.dart';
import '../../settlements/domain/settlement_debt.dart';
import '../data/group_repository.dart';
import '../domain/group.dart';
import '../domain/group_event.dart';
import '../domain/group_member.dart';

/// The person using this device; null until onboarding is finished.
final profileProvider = FutureProvider<UserProfile?>(
  (ref) => ref.watch(profileRepositoryProvider).getProfile(),
);

/// IBAN stored on this device only.
final ibanProvider = FutureProvider<String?>(
  (ref) => ref.watch(profileRepositoryProvider).getIban(),
);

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

  /// Saved on this phone only, waiting or failed.
  bool isUnsaved(String id) =>
      pendingIds.contains(id) || failedIds.containsKey(id);

  double get totalSpent => expenses.fold(0.0, (sum, e) => sum + e.totalAmount);

  List<ExpenseItem> itemsOf(String expenseId) =>
      items.where((i) => i.expenseId == expenseId).toList();

  List<ExpenseSplit> splitsOf(String expenseId) =>
      splits.where((s) => s.expenseId == expenseId).toList();

  GroupMember? member(String memberId) {
    for (final m in members) {
      if (m.id == memberId) return m;
    }
    return null;
  }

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

  String memberName(String memberId) {
    for (final member in members) {
      if (member.id == memberId) return member.displayName;
    }
    return 'Neznámý člen';
  }

  DateTime? get lastActivity {
    final dates = [
      ...expenses.map((e) => e.createdAt),
      ...settlements.map((s) => s.createdAt),
    ];
    if (dates.isEmpty) return null;
    return dates.reduce((a, b) => a.isAfter(b) ? a : b);
  }
}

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
  final pendingIds = <String>{};
  final failedIds = <String, String>{};
  final knownIds = {
    ...expenses.map((e) => e.id),
    ...settlements.map((s) => s.id),
  };
  // Deletions not on the server yet: the item is gone from every view
  // already, even if the copy from the server still has it.
  final deletedIds = <String>{};
  for (final entry in ref.read(outboxProvider).entries) {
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
  for (final entry in ref.read(outboxProvider).entries) {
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

  final balances = BalanceCalculator.netBalances(
    memberIds: members.map((m) => m.id),
    expenses: expenses,
    splits: splits,
    settlements: settlements,
  );

  GroupMember? me;
  if (profile != null) {
    for (final member in members) {
      if (member.userId == profile.id) me = member;
    }
  }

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
    pendingIds: pendingIds,
    failedIds: failedIds,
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
      lines: [
        for (final i in lines)
          ReceiptLine(
            id: i.id,
            name: i.name,
            quantity: i.quantity,
            lineTotal: i.lineTotal,
          ),
      ],
      assignments: {
        for (final i in lines)
          i.id: LineAssignment(
            everyone: i.everyone,
            restToEveryone: i.restToEveryone,
            pieces: i.pieces,
          ),
      },
      members: memberIds,
      receiptTotal: expense.totalAmount,
    ).openMinor;
    if (open > 0) result[expense.id] = open;
  }
  return result;
}

Map<String, dynamic> _json(Object? value) =>
    Map<String, dynamic>.from(value as Map);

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

/// All write operations of the app. Each one refreshes the affected providers
/// so every screen shows the new state.
class GroupActions {
  final Ref _ref;
  final Uuid _uuid = const Uuid();

  GroupActions(this._ref);

  void _refresh() {
    _ref.invalidate(groupDetailProvider);
    _ref.invalidate(groupListProvider);
  }

  /// Saves the display name and (device-only) IBAN of the current user.
  Future<void> saveProfile({required String name, String? iban}) async {
    final repo = _ref.read(profileRepositoryProvider);
    final profile = await repo.saveName(name);
    await _ref
        .read(groupRepositoryProvider)
        .renameUserMembers(profile.id, name);
    if (iban != null) {
      await repo.setIban(iban);
      _ref.invalidate(ibanProvider);
    }
    _ref.invalidate(profileProvider);
    _refresh();
  }

  /// Creates a group with the current user and, optionally, members
  /// without the app ([otherMembers], by name).
  Future<Group> createGroup(
    String name, {
    GroupType type = GroupType.other,
    List<String> otherMembers = const [],
  }) async {
    final profile = await _ref.read(profileProvider.future);
    if (profile == null) {
      throw StateError('A profile is required before creating a group.');
    }
    final repo = _ref.read(groupRepositoryProvider);
    final group = await repo.createGroup(
      name: name,
      creator: profile,
      type: type,
    );
    for (final member in otherMembers) {
      await repo.addVirtualMember(groupId: group.id, displayName: member);
    }
    _refresh();
    return group;
  }

  Future<void> renameGroup(String groupId, String name) async {
    await _ref.read(groupRepositoryProvider).renameGroup(groupId, name);
    _refresh();
  }

  Future<void> deleteGroup(String groupId) async {
    await _ref.read(groupRepositoryProvider).deleteGroup(groupId);
    _refresh();
  }

  Future<void> addVirtualMember(String groupId, String displayName) async {
    await _ref
        .read(groupRepositoryProvider)
        .addVirtualMember(groupId: groupId, displayName: displayName);
    _refresh();
  }

  /// Stores an expense; [shares] maps member ID to the amount that member
  /// owes. Pass [expenseId] to replace an existing expense (its date is
  /// kept), and [items] to keep the receipt lines with it.
  Future<void> addExpense({
    required String groupId,
    required String title,
    required String paidByMemberId,
    required Map<String, double> shares,
    String? expenseId,
    DateTime? createdAt,
    String? source,
    List<ExpenseItem> Function(String expenseId)? items,
    DateTime? expectedUpdatedAt,
  }) async {
    final expense = Expense(
      id: expenseId ?? _uuid.v4(),
      groupId: groupId,
      paidByMemberId: paidByMemberId,
      totalAmount: shares.values.fold(0.0, (sum, v) => sum + v),
      title: title,
      createdAt: createdAt ?? DateTime.now(),
      source: source,
    );
    final splits = [
      for (final entry in shares.entries)
        ExpenseSplit(
          id: _uuid.v4(),
          expenseId: expense.id,
          memberId: entry.key,
          amountOwed: entry.value,
        ),
    ];
    final lines = items?.call(expense.id) ?? const <ExpenseItem>[];
    if (expenseId != null) await _ref.read(outboxProvider).idle;
    if (expenseId == null || _unsent(expenseId) != null) {
      // New, or not on the server yet: goes through the outbox (replacing
      // what was waiting), so it survives having no signal.
      await _ref
          .read(outboxProvider)
          .add(
            OutboxEntry(
              id: expense.id,
              groupId: groupId,
              kind: OutboxKind.expense,
              payload: {
                'expense': expense.toJson(),
                'items': [for (final i in lines) i.toJson()],
                'splits': [for (final s in splits) s.toJson()],
              },
            ),
          );
    } else {
      // Edit: needs the server, which refuses it if someone changed the
      // expense since the version this phone saw.
      final expected = await _serverVersion(expenseId, expectedUpdatedAt);
      await _onConflictReload(
        () => _ref
            .read(expenseRepositoryProvider)
            .saveExpense(
              expense,
              splits,
              items: lines,
              expectedUpdatedAt: expected,
            ),
      );
    }
    _refresh();
  }

  Future<void> deleteExpense(
    String expenseId, {
    DateTime? expectedUpdatedAt,
  }) async {
    await _ref.read(outboxProvider).idle;
    final unsent = _unsent(expenseId);
    if (unsent != null) {
      await _deleteUnsent(unsent, OutboxKind.deleteExpense);
    } else {
      final expected = await _serverVersion(expenseId, expectedUpdatedAt);
      await _onConflictReload(
        () => _ref
            .read(expenseRepositoryProvider)
            .deleteExpense(expenseId, expectedUpdatedAt: expected),
      );
    }
    _refresh();
  }

  /// Deletes something this phone hasn't had confirmed. A refused one is not
  /// on the server, so it is just dropped. A waiting one may be: its answer
  /// can have been lost after the server stored it, and dropping it here
  /// would bring it back at the next refresh. So it becomes a delete in the
  /// outbox, which also works without signal, and a server that never had it
  /// counts as done.
  Future<void> _deleteUnsent(OutboxEntry unsent, OutboxKind deleteKind) async {
    final outbox = _ref.read(outboxProvider);
    if (unsent.state == OutboxState.failed) {
      await outbox.discard(unsent.id);
      return;
    }
    await outbox.add(
      OutboxEntry(
        id: unsent.id,
        groupId: unsent.groupId,
        kind: deleteKind,
        payload: const {},
      ),
    );
  }

  /// The outbox entry for [id] that the server doesn't have yet.
  OutboxEntry? _unsent(String id) => _ref
      .read(outboxProvider)
      .entries
      .where((e) => e.id == id && e.state != OutboxState.sent)
      .firstOrNull;

  /// The server's version of an expense, for an edit or delete. An edit
  /// without one would be taken as a repeated create and do nothing, so
  /// when the phone doesn't know it (just sent, or uploaded from the old
  /// version) it is fetched first.
  Future<DateTime> _serverVersion(String expenseId, DateTime? known) async {
    if (known != null) return known;
    await _ref.read(syncServiceProvider).refresh();
    final version = _ref
        .read(localStoreProvider)
        .expenses
        .where((e) => e.id == expenseId)
        .firstOrNull
        ?.updatedAt;
    if (version == null) throw BackendConflict();
    return version;
  }

  /// On a conflict, fetch the latest copy before telling the user, so the
  /// next try works from it.
  Future<void> _onConflictReload(Future<void> Function() write) async {
    try {
      await write();
    } on BackendConflict {
      try {
        await _ref.read(syncServiceProvider).refresh();
      } on Exception {
        // Shown as offline; the message about the conflict still stands.
      }
      _refresh();
      rethrow;
    }
  }

  /// Records that [fromMemberId] paid [amount] to [toMemberId].
  Future<Settlement> addSettlement({
    required String groupId,
    required String fromMemberId,
    required String toMemberId,
    required double amount,
  }) async {
    final settlement = Settlement(
      id: _uuid.v4(),
      groupId: groupId,
      fromMemberId: fromMemberId,
      toMemberId: toMemberId,
      amount: amount,
      createdAt: DateTime.now(),
    );
    await _ref
        .read(outboxProvider)
        .add(
          OutboxEntry(
            id: settlement.id,
            groupId: groupId,
            kind: OutboxKind.settlement,
            payload: {'settlement': settlement.toJson()},
          ),
        );
    _refresh();
    return settlement;
  }

  Future<void> deleteSettlement(String settlementId) async {
    await _ref.read(outboxProvider).idle;
    final unsent = _unsent(settlementId);
    if (unsent != null) {
      await _deleteUnsent(unsent, OutboxKind.deleteSettlement);
    } else {
      await _ref
          .read(settlementRepositoryProvider)
          .deleteSettlement(settlementId);
    }
    _refresh();
  }

  /// Sends a failed entry again ("Zkusit znovu").
  Future<void> retryUnsaved(String id) async {
    await _ref.read(outboxProvider).retry(id);
    _refresh();
  }

  /// After signing in to an account on this phone, its profile is rebuilt
  /// from the member row the server has. Without one (the sign-in's refresh
  /// failed) the app would ask for a name and overwrite the real one.
  /// Returns whether a profile was made.
  Future<bool> adoptExistingProfile() async {
    final store = _ref.read(localStoreProvider);
    final api = _ref.read(backendApiProvider);
    final me = api.userId;
    if (store.profile != null || me == null) return false;
    final mine = store.members
        .where((m) => m.userId == me && m.displayName.isNotEmpty)
        .firstOrNull;
    if (mine == null) return false;
    store.profile = UserProfile(
      id: me,
      email: api.account.email ?? '',
      name: mine.displayName,
      createdAt: DateTime.now(),
    );
    await store.save();
    _ref.invalidate(profileProvider);
    return true;
  }

  /// Drops a failed entry from this phone ("Zahodit").
  Future<void> discardUnsaved(String id) async {
    await _ref.read(outboxProvider).discard(id);
    _refresh();
  }

  /// Sends what's waiting and fetches the latest data. Offline is not an
  /// error: the views say so and keep showing the copy.
  Future<void> refresh() async {
    try {
      if (await _ref.read(migrationServiceProvider).ensureIdentity()) {
        _ref.invalidate(profileProvider);
      }
      await _ref.read(outboxProvider).flush();
      await _ref.read(syncServiceProvider).refresh();
      await adoptExistingProfile();
    } on Exception {
      // Shown through syncStatusProvider.
    }
    _refresh();
  }
}

final groupActionsProvider = Provider<GroupActions>((ref) => GroupActions(ref));
