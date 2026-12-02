import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/core/sync/outbox.dart';
import 'package:split_bill/core/ui/backend_messages.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  late ProviderContainer container;
  late InMemoryBackend server;
  late String groupId;
  late String me;
  late String friend;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    server = InMemoryBackend();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        backendApiProvider.overrideWithValue(server),
      ],
    );
    final actions = container.read(groupActionsProvider);
    await actions.saveProfile(name: 'Kája');
    final group = await actions.createGroup('Nákupy', otherMembers: ['Pepa']);
    groupId = group.id;
    final initial = await container.read(groupDetailProvider(groupId).future);
    me = initial!.me!.id;
    friend = initial.members.firstWhere((m) => m.id != me).id;
  });

  tearDown(() => container.dispose());

  Future<GroupDetail> detail() async {
    final GroupDetail? d = await container.read(
      groupDetailProvider(groupId).future,
    );
    return d!;
  }

  Future<String> addOffline() async {
    server.offline = true;
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Albert',
          paidByMemberId: me,
          shares: {me: 60, friend: 40},
        );
    return container.read(outboxProvider).entries.single.id;
  }

  test(
    'a new expense made offline is pending and counted in balances',
    () async {
      final id = await addOffline();

      final d = await detail();
      expect(d.pendingIds, {id});
      expect(d.expenses.where((e) => e.id == id), hasLength(1));
      expect(d.balances[me], 40);
      expect(d.balances[friend], -40);
    },
  );

  test('after the save the expense is counted once', () async {
    final id = await addOffline();
    server.offline = false;

    await container.read(outboxProvider).flush();
    container.invalidate(groupDetailProvider);

    final d = await detail();
    expect(d.pendingIds, isEmpty);
    expect(d.expenses.where((e) => e.id == id), hasLength(1));
    expect(d.balances[me], 40);
  });

  test('a stale edit throws BackendConflict and is not queued', () async {
    final actions = container.read(groupActionsProvider);
    await actions.addExpense(
      groupId: groupId,
      title: 'Albert',
      paidByMemberId: me,
      shares: {me: 60, friend: 40},
    );
    final saved = (await detail()).expenses.single;

    await expectLater(
      actions.addExpense(
        groupId: groupId,
        expenseId: saved.id,
        createdAt: saved.createdAt,
        expectedUpdatedAt: DateTime.utc(2000),
        title: 'Albert',
        paidByMemberId: me,
        shares: {me: 50, friend: 50},
      ),
      throwsA(isA<BackendConflict>()),
    );
    expect(container.read(outboxProvider).entries, isEmpty);
  });

  test('a failed save stays visible with its message', () async {
    server.fail('save_expense', BackendRejected('SB403', 'no'));
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Albert',
          paidByMemberId: me,
          shares: {me: 60, friend: 40},
        );
    final id = container.read(outboxProvider).entries.single.id;

    final d = await detail();
    expect(d.failedIds, {id: 'Nepodařilo se uložit'});
    expect(d.pendingIds, isEmpty);
  });

  test('backendErrorMessage maps each exception to its exact Czech text', () {
    expect(
      backendErrorMessage(BackendOffline()),
      'Bez připojení k internetu. Zkus to znovu, až budeš online.',
    );
    expect(
      backendErrorMessage(BackendConflict()),
      'Někdo tenhle výdaj mezitím upravil',
    );
    expect(
      backendErrorMessage(BackendRejected('SB403', 'x')),
      'Nepodařilo se uložit',
    );
  });
}
