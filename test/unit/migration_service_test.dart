import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/sync_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/core/sync/migration_service.dart';

import '../fakes/fake_backend_api.dart';

/// Data saved by the phone-only version: the profile had its own id.
Map<String, dynamic> _phoneOnlyData() => {
  'version': 1,
  'profile': {
    'id': 'old-id',
    'email': '',
    'name': 'Kája',
    'created_at': '2026-11-01T10:00:00.000',
  },
  'groups': [
    {
      'id': 'g1',
      'name': 'Nákupy',
      'invite_code': 'ABCDEFGH',
      'created_by': 'old-id',
      'created_at': '2026-11-01T10:00:00.000',
      'type': 'other',
    },
  ],
  'members': [
    {
      'id': 'm1',
      'group_id': 'g1',
      'user_id': 'old-id',
      'display_name': 'Kája',
      'is_virtual': false,
    },
    {
      'id': 'm2',
      'group_id': 'g1',
      'user_id': null,
      'display_name': 'Pepa',
      'is_virtual': true,
    },
  ],
  'expenses': [
    {
      'id': 'e1',
      'group_id': 'g1',
      'paid_by_member_id': 'm1',
      'total_amount': 100.0,
      'title': 'Albert',
      'created_at': '2026-11-02T10:00:00.000',
      'source': 'manual',
    },
  ],
  'splits': [
    {'id': 's1', 'expense_id': 'e1', 'member_id': 'm1', 'amount_owed': 50.0},
    {'id': 's2', 'expense_id': 'e1', 'member_id': 'm2', 'amount_owed': 50.0},
  ],
  'expense_items': [],
  'settlements': [],
};

void main() {
  late SharedPreferences prefs;
  late FakeBackendApi api;
  late LocalStore store;
  late MigrationService migration;

  Future<void> setUpWith(Map<String, Object> initial) async {
    SharedPreferences.setMockInitialValues(initial);
    prefs = await SharedPreferences.getInstance();
    api = FakeBackendApi(userId: null);
    api.handler = (function, params) =>
        function == 'get_my_data' ? <String, dynamic>{} : null;
    store = LocalStore(prefs);
    migration = MigrationService(prefs, api, store, SyncService(api, store));
  }

  Map<String, dynamic> payload(int i) =>
      api.callsOf('import_local_data')[i]['p_data'] as Map<String, dynamic>;

  test('upload rewrites the old profile id everywhere', () async {
    await setUpWith({LocalStore.storageKey: jsonEncode(_phoneOnlyData())});
    expect(migration.needsDecision, isTrue);

    await migration.upload();

    final data = payload(0);
    expect(jsonEncode(data), isNot(contains('old-id')));
    final group = (data['groups'] as List).single as Map;
    expect(group['created_by_member_id'], 'm1');
    expect(group['created_by'], 'user-1');
    final members = data['members'] as List;
    expect(members.firstWhere((m) => m['id'] == 'm1')['user_id'], 'user-1');
    expect(data['expense_splits'], hasLength(2));
    expect(api.callsOf('rename_me').single, {'p_display_name': 'Kája'});
    expect(store.profile!.id, 'user-1');
    expect(prefs.getBool(MigrationService.doneKey), isTrue);
    expect(migration.needsDecision, isFalse);
  });

  test('an interrupted upload can run again', () async {
    await setUpWith({LocalStore.storageKey: jsonEncode(_phoneOnlyData())});
    api.fail('import_local_data', BackendOffline());

    await expectLater(migration.upload(), throwsA(isA<BackendOffline>()));
    expect(prefs.getBool(MigrationService.doneKey), isNull);
    expect(prefs.getString(MigrationService.backupKey), isNotNull);
    expect(migration.needsDecision, isTrue);

    // Signed in now, so a refresh may have replaced the copy on the phone
    // with the (still empty) server data. The backup still has everything.
    store.replaceAll(const {});
    store.lastSyncedAt = DateTime.now();
    await store.save();
    expect(migration.needsDecision, isTrue);

    await migration.upload();

    expect(prefs.getBool(MigrationService.doneKey), isTrue);
    expect(jsonEncode(payload(1)), jsonEncode(payload(0)));
  });

  test('needsDecision is false when there are no local groups', () async {
    await setUpWith({});
    expect(migration.needsDecision, isFalse);
  });

  test('a copy filled from the server needs no decision', () async {
    final data = _phoneOnlyData()..['last_synced_at'] = '2026-12-01T10:00:00Z';
    await setUpWith({LocalStore.storageKey: jsonEncode(data)});
    expect(migration.needsDecision, isFalse);
  });

  test('discard starts fresh without uploading', () async {
    await setUpWith({LocalStore.storageKey: jsonEncode(_phoneOnlyData())});

    await migration.discard();

    expect(api.callsOf('import_local_data'), isEmpty);
    expect(api.callsOf('rename_me').single, {'p_display_name': 'Kája'});
    expect(store.groups, isEmpty);
    expect(store.profile!.id, 'user-1');
    expect(migration.needsDecision, isFalse);
  });
}
