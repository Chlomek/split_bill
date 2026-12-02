import 'package:split_bill/core/backend/backend_api.dart';

/// Stands in for Supabase in tests. Records every call; answers from queued
/// responses (or throws queued errors) per function name.
class FakeBackendApi implements BackendApi {
  FakeBackendApi({this.userId = 'user-1'});

  @override
  String? userId;

  final List<(String, Map<String, dynamic>)> calls = [];

  /// While true, every call fails with [BackendOffline] (no signal).
  bool offline = false;
  final Map<String, List<Object?>> _queued = {};

  /// Fallback for functions with nothing queued.
  Object? Function(String function, Map<String, dynamic> params)? handler;

  /// The next call of [function] returns [value].
  void respond(String function, Object? value) =>
      _queued.putIfAbsent(function, () => []).add(value);

  /// The next call of [function] throws [error].
  void fail(String function, Object error) =>
      _queued.putIfAbsent(function, () => []).add(_Throw(error));

  List<Map<String, dynamic>> callsOf(String function) => [
    for (final (name, params) in calls)
      if (name == function) params,
  ];

  @override
  Future<String> ensureSignedIn() async => userId ??= 'user-1';

  @override
  Future<dynamic> rpc(String function, Map<String, dynamic> params) async {
    calls.add((function, params));
    if (offline) throw BackendOffline();
    final queue = _queued[function];
    if (queue != null && queue.isNotEmpty) {
      final next = queue.removeAt(0);
      if (next is _Throw) throw next.error;
      return next;
    }
    return handler?.call(function, params);
  }
}

class _Throw {
  final Object error;
  _Throw(this.error);
}
