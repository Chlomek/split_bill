import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/core/sync/outbox.dart';
import 'package:split_bill/core/ui/backend_messages.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_detail.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/auth/domain/user_profile.dart';
import 'package:split_bill/features/expenses/domain/expense.dart';
import 'package:split_bill/features/expenses/domain/expense_item.dart';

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

  test(
    'a receipt with unclaimed items: the payer carries them, the rest shows as unsplit',
    () async {
      // Two lines of 100 and 200. Only the first is claimed (by the friend),
      // so the payer carries the 200 and everyone's balances are as if the
      // payer had paid for it themselves.
      await container
          .read(groupActionsProvider)
          .addExpense(
            groupId: groupId,
            title: 'Účtenka',
            paidByMemberId: me,
            shares: {me: 200, friend: 100},
            items: (expenseId) => [
              ExpenseItem(
                id: 'i1',
                expenseId: expenseId,
                name: 'Pivo',
                quantity: 1,
                lineTotal: 100,
                pieces: {friend: 1},
              ),
              ExpenseItem(
                id: 'i2',
                expenseId: expenseId,
                name: 'Řízek',
                quantity: 1,
                lineTotal: 200,
              ),
            ],
          );
      final d = await detail();
      final saved = d.expenses.single;
      expect(saved.totalAmount, 300);
      expect(d.unsplitOf(saved.id), 200);
      expect(d.unsplitExpenses.map((e) => e.id), [saved.id]);
      expect(d.balances[me], 100);
      expect(d.balances[friend], -100);
    },
  );

  test('a fully claimed receipt is not unsplit', () async {
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Účtenka',
          paidByMemberId: me,
          shares: {me: 200, friend: 100},
          items: (expenseId) => [
            ExpenseItem(
              id: 'i1',
              expenseId: expenseId,
              name: 'Pivo',
              quantity: 1,
              lineTotal: 100,
              pieces: {friend: 1},
            ),
            ExpenseItem(
              id: 'i2',
              expenseId: expenseId,
              name: 'Řízek',
              quantity: 1,
              lineTotal: 200,
              pieces: {me: 1},
            ),
          ],
        );
    final d = await detail();
    expect(d.unsplitExpenses, isEmpty);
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

  Future<Expense> addOnline() async {
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Albert',
          paidByMemberId: me,
          shares: {me: 60, friend: 40},
        );
    return (await detail()).expenses.single;
  }

  Future<void> editTo5050(Expense e, {DateTime? expected}) => container
      .read(groupActionsProvider)
      .addExpense(
        groupId: groupId,
        expenseId: e.id,
        createdAt: e.createdAt,
        expectedUpdatedAt: expected,
        title: 'Albert',
        paidByMemberId: me,
        shares: {me: 50, friend: 50},
      );

  test(
    'a saved expense stays counted when the refresh after it fails',
    () async {
      server.fail('get_my_data', BackendOffline());
      await container
          .read(groupActionsProvider)
          .addExpense(
            groupId: groupId,
            title: 'Albert',
            paidByMemberId: me,
            shares: {me: 60, friend: 40},
          );
      container.invalidate(groupDetailProvider);

      final d = await detail();
      expect(d.expenses, hasLength(1));
      expect(d.pendingIds, isEmpty, reason: 'it is on the server');
      expect(d.balances[me], 40);
    },
  );

  test(
    'editing an expense still waiting to be sent changes what is sent',
    () async {
      final id = await addOffline();
      final waiting = (await detail()).expenses.single;

      await editTo5050(waiting);

      expect(
        server
            .callsOf('save_expense')
            .where((c) => c['p_expected_updated_at'] != null),
        isEmpty,
      );
      final entry = container.read(outboxProvider).entries.single;
      expect(entry.id, id);
      expect((entry.payload['splits'] as List).map((s) => s['amount_owed']), [
        50,
        50,
      ]);
      container.invalidate(groupDetailProvider);
      expect((await detail()).balances[me], 50);
    },
  );

  test(
    'an edit without a known version fetches it first, never a no-op',
    () async {
      final saved = await addOnline();

      await editTo5050(saved); // no expected version known on the phone

      container.invalidate(groupDetailProvider);
      expect((await detail()).balances[me], 50);
    },
  );

  test('a conflict loads the latest copy', () async {
    final saved = await addOnline();
    // A friend edits it on their phone.
    final current = server.expenses.single['updated_at'] as String;
    await server.rpc('save_expense', {
      'p_expense': {...server.expenses.single},
      'p_items': const [],
      'p_splits': const [],
      'p_expected_updated_at': current,
    });

    await expectLater(
      editTo5050(saved, expected: saved.updatedAt),
      throwsA(isA<BackendConflict>()),
    );

    final cached = container.read(localStoreProvider).expenses.single;
    expect(
      cached.updatedAt,
      DateTime.parse(server.expenses.single['updated_at'] as String),
    );
  });

  test('a phone signed in as someone else takes the signed-in id', () async {
    // An upgraded user without groups: the profile kept its old local id.
    final store = container.read(localStoreProvider);
    store.profile = UserProfile(
      id: 'old-local-id',
      email: '',
      name: 'Kája',
      createdAt: DateTime(2026),
    );
    await store.save();

    await container.read(groupActionsProvider).refresh();

    expect(store.profile!.id, server.userId);
    expect((await container.read(profileProvider.future))!.id, server.userId);
  });

  /// Starts saving an expense and stops when the server has stored it but
  /// its answer is still on the way. Completing the result lets it arrive.
  Future<(String, Completer<void>, Future<void>)> saveHeldUp() async {
    final gate = Completer<void>();
    final stored = Completer<void>();
    final inner = server.handler!;
    server.handler = (function, params) {
      final result = inner(function, params);
      if (function != 'save_expense' || stored.isCompleted) return result;
      stored.complete();
      return gate.future.then((_) => result);
    };
    final saving = container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Albert',
          paidByMemberId: me,
          shares: {me: 60, friend: 40},
        );
    await stored.future;
    final id = container.read(outboxProvider).entries.single.id;
    return (id, gate, saving);
  }

  test('an edit made while the expense is being sent is kept', () async {
    final (id, gate, saving) = await saveHeldUp();
    final editing = container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Billa',
          paidByMemberId: me,
          shares: {me: 100, friend: 100},
          expenseId: id,
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gate.complete();
    await Future.wait([saving, editing]);

    final d = await detail();
    expect(d.expenses.single.title, 'Billa');
    expect(d.balances[friend], -100);
  });

  test('a delete made while the expense is being sent is kept', () async {
    final (id, gate, saving) = await saveHeldUp();
    final deleting = container.read(groupActionsProvider).deleteExpense(id);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gate.complete();
    await Future.wait([saving, deleting]);
    await container.read(groupActionsProvider).refresh();

    expect((await detail()).expenses, isEmpty);
  });

  /// The server stores the next save_expense, but its answer is lost (a
  /// timeout after the commit), so the outbox keeps the entry waiting.
  Future<String> addWithLostAnswer() async {
    final inner = server.handler!;
    var lost = false;
    server.handler = (function, params) {
      final result = inner(function, params);
      if (function == 'save_expense' && !lost) {
        lost = true;
        throw BackendOffline();
      }
      return result;
    };
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Albert',
          paidByMemberId: me,
          shares: {me: 60, friend: 40},
        );
    final entry = container.read(outboxProvider).entries.single;
    expect(entry.state, OutboxState.waiting);
    expect(server.expenses, hasLength(1)); // it did reach the server
    return entry.id;
  }

  test('an edit after a lost answer reaches the server', () async {
    final id = await addWithLostAnswer();

    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Billa',
          paidByMemberId: me,
          shares: {me: 100, friend: 100},
          expenseId: id,
        );
    await container.read(groupActionsProvider).refresh();

    expect(server.expenses.single['title'], 'Billa');
    final d = await detail();
    expect(d.expenses.single.title, 'Billa');
    expect(d.balances[friend], -100);
  });

  test('a delete after a lost answer reaches the server', () async {
    final id = await addWithLostAnswer();

    await container.read(groupActionsProvider).deleteExpense(id);
    expect((await detail()).expenses, isEmpty);
    await container.read(groupActionsProvider).refresh();

    expect(server.expenses.single['deleted_at'], isNotNull);
    expect((await detail()).expenses, isEmpty);
  });

  test('a delete of something the server never got is just done', () async {
    final id = await addOffline();
    await container.read(groupActionsProvider).deleteExpense(id);
    server.offline = false;

    await container.read(groupActionsProvider).refresh();

    expect(server.expenses, isEmpty);
    expect(container.read(outboxProvider).entries, isEmpty);
    expect((await detail()).expenses, isEmpty);
  });

  test('a waiting expense that is edited shows its latest version', () async {
    final id = await addWithLostAnswer();
    server.offline = true;
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: groupId,
          title: 'Billa',
          paidByMemberId: me,
          shares: {me: 100, friend: 100},
          expenseId: id,
        );
    await container.read(groupActionsProvider).refresh(); // server copy known

    final d = await detail();
    expect(d.expenses.single.title, 'Billa');
    expect(d.pendingIds, {id});
  });

  test(
    'a settlement deleted after a lost answer is deleted on the server',
    () async {
      final inner = server.handler!;
      var lost = false;
      server.handler = (function, params) {
        final result = inner(function, params);
        if (function == 'add_settlement' && !lost) {
          lost = true;
          throw BackendOffline();
        }
        return result;
      };
      final settlement = await container
          .read(groupActionsProvider)
          .addSettlement(
            groupId: groupId,
            fromMemberId: friend,
            toMemberId: me,
            amount: 10,
          );
      expect(server.settlements, hasLength(1));

      await container
          .read(groupActionsProvider)
          .deleteSettlement(settlement.id);
      await container.read(groupActionsProvider).refresh();

      expect(server.settlements.single['deleted_at'], isNotNull);
      expect((await detail()).settlements, isEmpty);
    },
  );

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
