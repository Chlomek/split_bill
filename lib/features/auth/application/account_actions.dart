import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/backend/backend_api.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../../core/sync/migration_service.dart';
import '../../../core/sync/outbox.dart';
import '../../groups/application/group_actions.dart';
import '../../groups/application/group_providers.dart';
import '../data/profile_repository.dart';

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

  /// Signs out of a secured account. The account and its groups stay on the
  /// server; this phone forgets them, and a new anonymous session starts.
  /// An anonymous account can't sign out: nothing could bring it back.
  Future<void> signOut() async {
    if (_api.account.isAnonymous) {
      throw StateError('An anonymous account cannot sign out.');
    }
    final outbox = _ref.read(outboxProvider);
    final sync = _ref.read(syncServiceProvider);
    await outbox.pause();
    try {
      sync.reset();
      await _api.signOut(); // Fails without changing anything.
      _publish();
      await _forgetThisPhone();
      sync.reset();
      _ref.invalidate(profileProvider);
      _ref.invalidate(groupDetailProvider);
      _ref.invalidate(groupListProvider);
    } finally {
      outbox.resume();
    }
  }

  /// Drops everything of the previous account from this phone: unsent
  /// receipts, the copy of its groups, the profile and the IBAN (the QR
  /// payments would otherwise ask for the previous person's account).
  Future<void> _forgetThisPhone() async {
    await _ref.read(outboxProvider).clear();
    final store = _ref.read(localStoreProvider);
    store.clearGroupData();
    await store.save();
    await _ref.read(profileRepositoryProvider).setIban(null);
    _ref.invalidate(ibanProvider);
    // The phone-only version's backup belongs to the old account.
    await _ref
        .read(sharedPreferencesProvider)
        .setBool(MigrationService.doneKey, true);
  }

  Future<void> _signedIn(Future<void> Function() signIn) async {
    final outbox = _ref.read(outboxProvider);
    final sync = _ref.read(syncServiceProvider);
    // Nothing of the old account may be sent, or applied, under the new one.
    await outbox.pause();
    try {
      final before = _api.userId;
      sync.reset();
      await signIn(); // Fails without changing anything.
      _publish();
      if (_api.userId == before) return;

      // Another account: forget the old one completely, then load this one.
      await _forgetThisPhone();
      sync.reset();
      try {
        await sync.refresh();
      } on Exception {
        // Signed in anyway; the next refresh fills the groups in.
      } finally {
        await _ref.read(groupActionsProvider).adoptExistingProfile();
        _ref.invalidate(profileProvider);
        _ref.invalidate(groupDetailProvider);
        _ref.invalidate(groupListProvider);
      }
    } finally {
      outbox.resume();
    }
  }
}

final accountActionsProvider = Provider<AccountActions>(AccountActions.new);
