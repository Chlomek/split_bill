import 'backend_api.dart';
import 'sync_service.dart';

/// Runs a server write, then refreshes the local copy. A refresh that fails
/// for lack of signal is not an error: the write itself went through, and
/// the next refresh will bring it in.
Future<T> writeThenRefresh<T>(
  SyncService sync,
  Future<T> Function() write,
) async {
  final result = await write();
  try {
    await sync.refresh();
  } on BackendOffline {
    // The copy catches up on the next refresh.
  }
  return result;
}
