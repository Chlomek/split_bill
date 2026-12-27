import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../storage/local_store.dart';
import 'backend_api.dart';

enum SyncStatus { unknown, online, offline }

/// Whether the last refresh reached the server.
final syncStatusProvider = StateProvider<SyncStatus>(
  (ref) => SyncStatus.unknown,
);

/// Keeps [LocalStore] as a copy of everything in the user's groups on the
/// server. The app reads only from that copy.
class SyncService {
  final BackendApi _api;
  final LocalStore _store;
  final void Function(SyncStatus status)? _onStatus;

  /// Refreshes started and the newest one applied: several may overlap
  /// (app start, opening a group, after a save), and an older answer must
  /// not overwrite a newer one that already has a just-saved expense.
  int _started = 0;
  int _applied = 0;

  SyncService(this._api, this._store, {void Function(SyncStatus)? onStatus})
    : _onStatus = onStatus;

  /// Forgets refreshes already on their way: their answers belong to a
  /// previous account and must not be applied. Call when the account changes.
  void reset() => _applied = ++_started;

  /// Replaces the local copy with the server's data. Rethrows
  /// [BackendOffline], leaving the copy as it was.
  Future<void> refresh() async {
    final generation = ++_started;
    final dynamic data;
    try {
      data = await _api.rpc('get_my_data', const {});
    } on BackendOffline {
      _onStatus?.call(SyncStatus.offline);
      rethrow;
    }
    if (generation < _applied) return; // a newer answer is already in
    _applied = generation;
    _store.replaceAll(Map<String, dynamic>.from(data as Map));
    _store.lastSyncedAt = DateTime.now();
    await _store.save();
    _onStatus?.call(SyncStatus.online);
  }
}

final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(
    ref.watch(backendApiProvider),
    ref.watch(localStoreProvider),
    onStatus: (status) => ref.read(syncStatusProvider.notifier).state = status,
  ),
);
