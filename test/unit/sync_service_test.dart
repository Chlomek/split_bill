import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/sync_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/auth/domain/user_profile.dart';
import 'package:split_bill/features/groups/domain/group.dart';

import '../fakes/fake_backend_api.dart';

Map<String, dynamic> snapshot({String groupId = 'g2'}) => {
  'groups': [
    {
      'id': groupId,
      'name': 'Nákupy',
      'invite_code': 'ABCDEFGH',
      'created_by': 'user-1',
      'created_by_member_id': 'm1',
      'created_at': '2026-12-01T10:00:00+00:00',
      'type': 'other',
    },
  ],
  'members': [
    {
      'id': 'm1',
      'group_id': groupId,
      'user_id': 'user-1',
      'display_name': 'Kája',
      'is_virtual': false,
    },
  ],
  'expenses': [
    {
      'id': 'e1',
      'group_id': groupId,
      'paid_by_member_id': 'm1',
      'total_amount': 120.5,
      'title': 'Albert',
      'created_at': '2026-12-01T10:00:00+00:00',
      'updated_at': '2026-12-01T10:00:00.123456+00:00',
    },
  ],
  'expense_items': [
    {
      'id': 'i1',
      'expense_id': 'e1',
      'name': 'Rohlík',
      'quantity': 2,
      'line_total': 120.5,
      'discount': 0,
      'everyone': true,
      'rest_to_everyone': false,
      'pieces': {},
    },
  ],
  'expense_splits': [
    {'id': 's1', 'expense_id': 'e1', 'member_id': 'm1', 'amount_owed': 120.5},
  ],
  'settlements': [],
};

void main() {
  late SharedPreferences prefs;
  late LocalStore store;
  late FakeBackendApi api;
  final statuses = <SyncStatus>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = LocalStore(prefs)
      ..profile = UserProfile(
        id: 'user-1',
        email: '',
        name: 'Kája',
        createdAt: DateTime(2026),
      )
      ..groups.add(
        Group(
          id: 'old',
          name: 'Stará',
          inviteCode: 'X',
          createdBy: 'user-1',
          createdAt: DateTime(2026),
        ),
      );
    api = FakeBackendApi();
    statuses.clear();
  });

  SyncService sync() => SyncService(api, store, onStatus: statuses.add);

  test('refresh replaces the cache and keeps the profile', () async {
    api.respond('get_my_data', snapshot());

    await sync().refresh();

    expect(store.groups.map((g) => g.id), ['g2']);
    expect(store.expenses.single.totalAmount, 120.5);
    expect(store.splits.single.memberId, 'm1');
    expect(store.expenseItems.single.name, 'Rohlík');
    expect(store.profile!.name, 'Kája');
    expect(store.lastSyncedAt, isNotNull);
    expect(statuses.last, SyncStatus.online);

    // Saved: a fresh store over the same preferences sees the same data.
    final reloaded = LocalStore(prefs);
    expect(reloaded.groups.map((g) => g.id), ['g2']);
    expect(reloaded.lastSyncedAt, store.lastSyncedAt);
  });

  test(
    'refresh while offline keeps the old cache and reports offline',
    () async {
      api.fail('get_my_data', BackendOffline());

      await expectLater(sync().refresh(), throwsA(isA<BackendOffline>()));

      expect(store.groups.map((g) => g.id), ['old']);
      expect(statuses.last, SyncStatus.offline);
    },
  );

  test('an older refresh that finishes last does not win', () async {
    final older = Completer<Object?>();
    var calls = 0;
    api.handler = (function, params) =>
        calls++ == 0 ? older.future : snapshot(groupId: 'newer');
    final service = sync();

    final first = service.refresh(); // started before a save
    await Future<void>.delayed(Duration.zero);
    await service.refresh(); // started after it
    older.complete(snapshot(groupId: 'older'));
    await first;

    expect(store.groups.map((g) => g.id), ['newer']);
  });

  test('refresh keeps the group notes and saves them', () async {
    api.respond('get_my_data', {
      ...snapshot(),
      'events': [
        {
          'id': 'ev1',
          'group_id': 'g2',
          'kind': 'unlink',
          'actor_member_id': 'm1',
          'target_member_id': 'm2',
          'created_at': '2026-12-02T18:00:00+00:00',
        },
      ],
    });

    await sync().refresh();

    final note = store.events.single;
    expect(note.kind, 'unlink');
    expect(note.actorMemberId, 'm1');
    expect(note.targetMemberId, 'm2');
    expect(LocalStore(prefs).events.single.id, 'ev1');
  });

  test('replaceAll drops a group that disappeared from the server', () {
    store.replaceAll(snapshot(groupId: 'g3'));
    expect(store.groups.map((g) => g.id), ['g3']);
    expect(store.members.single.groupId, 'g3');
  });

  test('reset drops an answer that was already on its way', () async {
    final late = Completer<Object?>();
    api.handler = (fn, _) => late.future;
    final service = sync();
    final pending = service.refresh();
    service.reset();

    late.complete(snapshot());
    await pending;

    expect(store.groups.single.id, 'old'); // untouched
  });
}
