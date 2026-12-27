import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../../core/sync/migration_service.dart';
import '../../../core/sync/outbox.dart';
import '../../auth/data/profile_repository.dart';
import '../../auth/domain/user_profile.dart';
import '../../expenses/data/expense_repository.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/domain/expense_split.dart';
import '../../settlements/data/settlement_repository.dart';
import '../../settlements/domain/settlement.dart';
import '../data/group_repository.dart';
import '../domain/group.dart';
import 'group_providers.dart';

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

  /// Saves the display name of the current user.
  Future<void> saveProfile({required String name}) async {
    await _ref.read(profileRepositoryProvider).saveName(name);
    // The server renamed the memberships too; fetch them.
    try {
      await _ref.read(syncServiceProvider).refresh();
    } on BackendOffline {
      // Catches up on the next refresh.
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
