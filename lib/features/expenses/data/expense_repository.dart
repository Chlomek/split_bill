import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../domain/expense.dart';
import '../domain/expense_item.dart';
import '../domain/expense_split.dart';

/// Expenses with their receipt lines and per-member splits: reads from the
/// local copy, writes through the server's `save_expense` and
/// `delete_expense`, which store an expense with its lines and splits in one
/// step and refuse edits based on an old version.
class ExpenseRepository {
  final BackendApi _api;
  final SyncService _sync;
  final LocalStore _store;

  ExpenseRepository(this._api, this._sync, this._store);

  Future<List<Expense>> getExpenses(String groupId) async =>
      _store.expenses.where((e) => e.groupId == groupId).toList();

  /// All splits belonging to the expenses of [groupId].
  Future<List<ExpenseSplit>> getSplits(String groupId) async {
    final expenseIds = _expenseIds(groupId);
    return _store.splits
        .where((s) => expenseIds.contains(s.expenseId))
        .toList();
  }

  /// Receipt lines saved with the expenses of [groupId].
  Future<List<ExpenseItem>> getItems(String groupId) async {
    final expenseIds = _expenseIds(groupId);
    return _store.expenseItems
        .where((i) => expenseIds.contains(i.expenseId))
        .toList();
  }

  Set<String> _expenseIds(String groupId) => {
    for (final e in _store.expenses)
      if (e.groupId == groupId) e.id,
  };

  /// Stores an expense together with its splits (and receipt lines) as one
  /// unit. An existing expense with the same ID is replaced. When editing,
  /// [expectedUpdatedAt] is the version the phone last saw; the server
  /// refuses the save if someone changed the expense since.
  Future<void> saveExpense(
    Expense expense,
    List<ExpenseSplit> splits, {
    List<ExpenseItem> items = const [],
    DateTime? expectedUpdatedAt,
  }) => writeThenRefresh(
    _sync,
    () => _api.rpc('save_expense', {
      'p_expense': expense.toJson(),
      'p_items': [for (final item in items) item.toJson()],
      'p_splits': [for (final split in splits) split.toJson()],
      'p_expected_updated_at': expectedUpdatedAt?.toUtc().toIso8601String(),
    }),
  );

  Future<void> deleteExpense(String expenseId, {DateTime? expectedUpdatedAt}) =>
      writeThenRefresh(
        _sync,
        () => _api.rpc('delete_expense', {
          'p_expense_id': expenseId,
          'p_expected_updated_at': expectedUpdatedAt?.toUtc().toIso8601String(),
        }),
      );
}

final expenseRepositoryProvider = Provider<ExpenseRepository>(
  (ref) => ExpenseRepository(
    ref.watch(backendApiProvider),
    ref.watch(syncServiceProvider),
    ref.watch(localStoreProvider),
  ),
);
