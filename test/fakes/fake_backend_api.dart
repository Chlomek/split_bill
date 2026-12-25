import 'package:split_bill/core/backend/backend_api.dart';

/// Stands in for Supabase in tests. Records every call; answers from queued
/// responses (or throws queued errors) per function name.
class FakeBackendApi implements BackendApi {
  FakeBackendApi({
    this.userId = 'user-1',
    Map<String, ({String userId, String password})>? accounts,
    Map<String, String>? googleAccounts,
  }) : accounts = accounts ?? {},
       googleAccounts = googleAccounts ?? {};

  /// Accounts with an email: email to user id and password. Share one map
  /// between fakes to model several users of the same server.
  final Map<String, ({String userId, String password})> accounts;

  /// Linked Google accounts: Google id to user id.
  final Map<String, String> googleAccounts;

  /// The Google account the next dialog returns; null means "cancelled".
  String? googleAccount;

  String? _email;
  String? _provider;
  bool _anonymous = true;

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
  AccountInfo get account =>
      AccountInfo(isAnonymous: _anonymous, email: _email, provider: _provider);

  static int _anonymousCount = 0;

  @override
  Future<void> signOut() async {
    _need();
    becomeAnonymous('user-anon-${++_anonymousCount}');
  }

  /// Test helper: act as another, anonymous user of the same server.
  void becomeAnonymous(String id) {
    userId = id;
    _email = null;
    _provider = null;
    _anonymous = true;
  }

  void _need() {
    if (offline) throw BackendOffline();
  }

  @override
  Future<void> linkEmailPassword(String email, String password) async {
    _need();
    if (accounts.containsKey(email)) throw AuthEmailTaken();
    accounts[email] = (userId: userId!, password: password);
    _email = email;
    _provider = 'email';
    _anonymous = false;
  }

  @override
  Future<void> linkGoogle() async {
    _need();
    final google = googleAccount;
    if (google == null) throw AuthCancelled();
    final owner = googleAccounts[google];
    if (owner != null && owner != userId) throw AuthIdentityTaken();
    googleAccounts[google] = userId!;
    _provider = 'google';
    _anonymous = false;
  }

  @override
  Future<void> signInWithPassword(String email, String password) async {
    _need();
    final account = accounts[email];
    if (account == null || account.password != password) {
      throw AuthWrongPassword();
    }
    userId = account.userId;
    _email = email;
    _provider = 'email';
    _anonymous = false;
  }

  @override
  Future<void> signInWithGoogle() async {
    _need();
    final google = googleAccount;
    if (google == null) throw AuthCancelled();
    final owner = googleAccounts[google];
    if (owner == null) throw AuthNoAccount();
    userId = owner;
    _provider = 'google';
    _email = null;
    _anonymous = false;
  }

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
