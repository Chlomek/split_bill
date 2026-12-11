import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/backend_api.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../../core/sync/migration_service.dart';
import '../../../core/sync/outbox.dart';
import '../../groups/application/group_providers.dart';
import '../domain/user_profile.dart';

/// Whether the account can be recovered (email or Google attached) or is
/// still anonymous. Updated by [AccountActions].
final accountProvider = StateProvider<AccountInfo>(
  (ref) => ref.read(backendApiProvider).account,
);

/// Securing the account and signing in on another phone.
class AccountActions {
  final Ref _ref;

  AccountActions(this._ref);

  BackendApi get _api => _ref.read(backendApiProvider);

  /// The phone shows at least one group.
  bool get hasGroups => _ref.read(localStoreProvider).groups.isNotEmpty;

  /// Attaches an email and password to this account. Nothing else changes:
  /// the user id, and so every group, stays.
  Future<void> secureWithEmail(String email, String password) async {
    await _api.linkEmailPassword(email, password);
    _publish();
  }

  Future<void> secureWithGoogle() async {
    await _api.linkGoogle();
    _publish();
  }

  /// Signs in to an existing account. When that is another user than this
  /// phone had, the phone switches to the new account's data.
  Future<void> signInWithEmail(String email, String password) =>
      _signedIn(() => _api.signInWithPassword(email, password));

  Future<void> signInWithGoogle() => _signedIn(_api.signInWithGoogle);

  void _publish() => _ref.read(accountProvider.notifier).state = _api.account;

  Future<void> _signedIn(Future<void> Function() signIn) async {
    final before = _api.userId;
    await signIn(); // Fails without changing anything.
    _publish();
    if (_api.userId == before) return;

    // Another account: forget the old one completely, then load this one.
    await _ref.read(outboxProvider).clear();
    final store = _ref.read(localStoreProvider);
    store.clearGroupData();
    await store.save();
    // The phone-only version's backup belongs to the old account.
    await _ref
        .read(sharedPreferencesProvider)
        .setBool(MigrationService.doneKey, true);
    try {
      await _ref.read(syncServiceProvider).refresh();
    } on BackendOffline {
      // The next refresh fills it in.
    }

    final me = _api.userId;
    final mine = store.members.where((m) => m.userId == me).firstOrNull;
    if (me != null && mine != null && mine.displayName.isNotEmpty) {
      store.profile = UserProfile(
        id: me,
        email: _api.account.email ?? '',
        name: mine.displayName,
        createdAt: DateTime.now(),
      );
      await store.save();
    }
    _ref.invalidate(profileProvider);
    _ref.invalidate(groupDetailProvider);
    _ref.invalidate(groupListProvider);
  }
}

final accountActionsProvider = Provider<AccountActions>(AccountActions.new);
