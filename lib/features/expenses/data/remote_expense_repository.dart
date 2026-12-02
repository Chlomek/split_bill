import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../domain/expense.dart';
import '../domain/expense_item.dart';
import '../domain/expense_split.dart';
import 'expense_repository.dart';

/// Reads from the local copy; writes through the server's `save_expense` and
/// `delete_expense`, which store an expense with its lines and splits in one
/// step and refuse edits based on an old version.
class RemoteExpenseRepository extends LocalExpenseRepository {
  final BackendApi _api;
  final SyncService _sync;

  RemoteExpenseRepository(this._api, this._sync, LocalStore store)
    : super(store);

  @override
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

  @override
  Future<void> deleteExpense(String expenseId, {DateTime? expectedUpdatedAt}) =>
      writeThenRefresh(
        _sync,
        () => _api.rpc('delete_expense', {
          'p_expense_id': expenseId,
          'p_expected_updated_at': expectedUpdatedAt?.toUtc().toIso8601String(),
        }),
      );
}
