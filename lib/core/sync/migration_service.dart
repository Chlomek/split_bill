import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/auth/domain/user_profile.dart';
import '../backend/backend_api.dart';
import '../backend/sync_service.dart';
import '../storage/local_store.dart';

/// One-time move of the groups the phone-only version saved, onto the
/// server, on the first launch of the shared version.
///
/// Before anything else the saved data is copied aside ([backupKey]) and
/// the upload always works from that copy. So an upload cut off half way
/// (no signal) can simply run again with the same ids, even if a refresh
/// in between replaced the data on the phone with the server's.
class MigrationService {
  static const String doneKey = 'migration_v1_done';
  static const String backupKey = 'split_bill_data_backup_v1';

  final SharedPreferences _prefs;
  final BackendApi _api;
  final LocalStore _store;
  final SyncService _sync;

  MigrationService(this._prefs, this._api, this._store, this._sync);

  /// The phone has groups from the phone-only version that were neither
  /// uploaded nor discarded yet. A copy filled from the server (it has a
  /// last sync time) never counts.
  bool get needsDecision {
    if (_prefs.getBool(doneKey) ?? false) return false;
    final backup = _backup();
    if (backup != null) return _hasGroups(backup);
    return _store.groups.isNotEmpty && _store.lastSyncedAt == null;
  }

  Future<void> upload() async {
    final doc = _backup() ?? await _makeBackup();
    final userId = await _api.ensureSignedIn();
    final profile = _profileOf(doc);
    final data = _payload(
      doc,
      oldId: profile?['id'] as String?,
      userId: userId,
    );

    await _renameMe(profile);
    await _api.rpc('import_local_data', {'p_data': data});
    await _finish(userId, profile);
  }

  Future<void> discard() async {
    final doc = _backup() ?? await _makeBackup();
    final userId = await _api.ensureSignedIn();
    final profile = _profileOf(doc);
    await _renameMe(profile);
    _store.replaceAll(const {});
    await _finish(userId, profile);
  }

  /// Makes the profile's id the signed-in user's id. An upgraded user who
  /// had no groups never goes through [upload], and kept the old local id,
  /// so the server would not know them. Returns whether the id changed.
  Future<bool> ensureIdentity() async {
    final profile = _store.profile;
    if (profile == null || needsDecision) return false;
    if (_api.userId == profile.id) return false;
    final userId = await _api.ensureSignedIn();
    if (userId == profile.id) return false;
    final json = profile.toJson();
    await _renameMe(json);
    _store.profile = UserProfile.fromJson({...json, 'id': userId});
    await _store.save();
    return true;
  }

  Future<void> _renameMe(Map<String, dynamic>? profile) async {
    final name = profile?['name'] as String?;
    if (name != null && name.isNotEmpty) {
      await _api.rpc('rename_me', {'p_display_name': name});
    }
  }

  /// The profile's id becomes the signed-in user's id, as for new users.
  Future<void> _finish(String userId, Map<String, dynamic>? profile) async {
    if (profile != null) {
      _store.profile = UserProfile.fromJson({...profile, 'id': userId});
    }
    await _store.save();
    await _prefs.setBool(doneKey, true);
    try {
      await _sync.refresh();
    } on BackendOffline {
      // The next refresh fetches it.
    }
  }

  Map<String, dynamic>? _backup() {
    final raw = _prefs.getString(backupKey);
    if (raw == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _makeBackup() async {
    final raw = _prefs.getString(LocalStore.storageKey) ?? '{}';
    await _prefs.setString(backupKey, raw);
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  static bool _hasGroups(Map<String, dynamic> doc) =>
      (doc['groups'] as List? ?? const []).isNotEmpty;

  static Map<String, dynamic>? _profileOf(Map<String, dynamic> doc) {
    final p = doc['profile'];
    return p == null ? null : Map<String, dynamic>.from(p as Map);
  }

  /// The saved data in the `get_my_data` shape, with the old profile id
  /// replaced by [userId] everywhere, and each group's creator member set.
  static Map<String, dynamic> _payload(
    Map<String, dynamic> doc, {
    required String? oldId,
    required String userId,
  }) {
    Object? swap(Object? value) => switch (value) {
      String s when s == oldId => userId,
      Map m => {for (final e in m.entries) e.key as String: swap(e.value)},
      List l => [for (final v in l) swap(v)],
      _ => value,
    };
    List<Map<String, dynamic>> list(String key) => [
      for (final e in doc[key] as List? ?? const [])
        Map<String, dynamic>.from(swap(e) as Map),
    ];

    final members = list('members');
    final groups = list('groups');
    for (final group in groups) {
      group['created_by_member_id'] ??= members
          .where((m) => m['group_id'] == group['id'] && m['user_id'] == userId)
          .map((m) => m['id'])
          .firstOrNull;
    }
    return {
      'groups': groups,
      'members': members,
      'expenses': list('expenses'),
      'expense_items': list('expense_items'),
      'expense_splits': list('splits'),
      'settlements': list('settlements'),
    };
  }
}

final migrationServiceProvider = Provider<MigrationService>(
  (ref) => MigrationService(
    ref.watch(sharedPreferencesProvider),
    ref.watch(backendApiProvider),
    ref.watch(localStoreProvider),
    ref.watch(syncServiceProvider),
  ),
);
