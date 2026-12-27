import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../domain/settlement.dart';

/// Recorded payments between group members: reads from the local copy,
/// deletes through the server. New ones go through the outbox.
class SettlementRepository {
  final BackendApi _api;
  final SyncService _sync;
  final LocalStore _store;

  SettlementRepository(this._api, this._sync, this._store);

  Future<List<Settlement>> getSettlements(String groupId) async =>
      _store.settlements.where((s) => s.groupId == groupId).toList();

  Future<void> deleteSettlement(String settlementId) => writeThenRefresh(
    _sync,
    () => _api.rpc('delete_settlement', {'p_settlement_id': settlementId}),
  );
}

final settlementRepositoryProvider = Provider<SettlementRepository>(
  (ref) => SettlementRepository(
    ref.watch(backendApiProvider),
    ref.watch(syncServiceProvider),
    ref.watch(localStoreProvider),
  ),
);
