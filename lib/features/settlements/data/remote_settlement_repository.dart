import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../domain/settlement.dart';
import 'settlement_repository.dart';

/// Reads from the local copy; writes through the server.
class RemoteSettlementRepository extends LocalSettlementRepository {
  final BackendApi _api;
  final SyncService _sync;

  RemoteSettlementRepository(this._api, this._sync, LocalStore store)
    : super(store);

  @override
  Future<void> addSettlement(Settlement settlement) => writeThenRefresh(
    _sync,
    () => _api.rpc('add_settlement', {'p_settlement': settlement.toJson()}),
  );

  @override
  Future<void> deleteSettlement(String settlementId) => writeThenRefresh(
    _sync,
    () => _api.rpc('delete_settlement', {'p_settlement_id': settlementId}),
  );
}
