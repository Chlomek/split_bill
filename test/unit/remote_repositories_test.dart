import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/sync_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/auth/domain/user_profile.dart';
import 'package:split_bill/features/expenses/data/remote_expense_repository.dart';
import 'package:split_bill/features/expenses/domain/expense.dart';
import 'package:split_bill/features/expenses/domain/expense_item.dart';
import 'package:split_bill/features/expenses/domain/expense_split.dart';
import 'package:split_bill/features/groups/data/invite_repository.dart';
import 'package:split_bill/features/groups/data/remote_group_repository.dart';

import '../fakes/fake_backend_api.dart';

const emptyData = {
  'groups': [],
  'members': [],
  'expenses': [],
  'expense_items': [],
  'expense_splits': [],
  'settlements': [],
};

void main() {
  late LocalStore store;
  late FakeBackendApi api;
  late SyncService sync;

  final expense = Expense(
    id: 'e1',
    groupId: 'g1',
    paidByMemberId: 'm1',
    totalAmount: 30,
    title: 'Albert',
    createdAt: DateTime.utc(2026, 12, 2),
  );
  final splits = [
    const ExpenseSplit(
      id: 's1',
      expenseId: 'e1',
      memberId: 'm1',
      amountOwed: 20,
    ),
    const ExpenseSplit(
      id: 's2',
      expenseId: 'e1',
      memberId: 'm2',
      amountOwed: 10,
    ),
  ];
  const items = [
    ExpenseItem(
      id: 'i1',
      expenseId: 'e1',
      name: 'Rohlík',
      quantity: 3,
      lineTotal: 30,
    ),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = LocalStore(await SharedPreferences.getInstance());
    api = FakeBackendApi()
      ..handler = (fn, _) => fn == 'get_my_data' ? emptyData : null;
    sync = SyncService(api, store);
  });

  test(
    'saveExpense sends one save_expense call with items and splits',
    () async {
      await RemoteExpenseRepository(
        api,
        sync,
        store,
      ).saveExpense(expense, splits, items: items);

      final call = api.callsOf('save_expense').single;
      expect(call['p_expense']['id'], 'e1');
      expect(call['p_splits'], hasLength(2));
      expect(call['p_items'], hasLength(1));
      expect(call['p_expected_updated_at'], isNull);
    },
  );

  test('editing passes the expected version', () async {
    final seen = DateTime.utc(2026, 12, 2, 10, 0, 0, 123);
    await RemoteExpenseRepository(
      api,
      sync,
      store,
    ).saveExpense(expense, splits, expectedUpdatedAt: seen);

    expect(
      api.callsOf('save_expense').single['p_expected_updated_at'],
      '2026-12-02T10:00:00.123Z',
    );
  });

  test(
    'a conflict surfaces as BackendConflict and nothing is refreshed',
    () async {
      api.fail('save_expense', BackendConflict());

      await expectLater(
        RemoteExpenseRepository(
          api,
          sync,
          store,
        ).saveExpense(expense, splits, expectedUpdatedAt: DateTime.utc(2026)),
        throwsA(isA<BackendConflict>()),
      );
      expect(api.callsOf('get_my_data'), isEmpty);
    },
  );

  test(
    'offline during the refresh after a successful write is not an error',
    () async {
      api.fail('get_my_data', BackendOffline());

      await RemoteExpenseRepository(
        api,
        sync,
        store,
      ).deleteExpense('e1', expectedUpdatedAt: DateTime.utc(2026));

      expect(api.callsOf('delete_expense').single['p_expense_id'], 'e1');
    },
  );

  test('createGroup sends the group with the creator membership', () async {
    final creator = UserProfile(
      id: 'user-1',
      email: '',
      name: 'Kája',
      createdAt: DateTime(2026),
    );
    final group = await RemoteGroupRepository(
      api,
      sync,
      store,
    ).createGroup(name: 'Nákupy', creator: creator);

    final call = api.callsOf('create_group').single;
    expect(call['p_group']['id'], group.id);
    expect(call['p_group']['invite_code'], hasLength(8));
    expect(call['p_member']['id'], group.createdByMemberId);
    expect(call['p_member']['display_name'], 'Kája');
  });

  test('join returns the group id and refreshes', () async {
    api.respond('join_group', 'g9');

    final groupId = await InviteRepository(
      api,
      sync,
    ).join('ABCD-EFGH', claimMemberId: 'm-honza');

    expect(groupId, 'g9');
    expect(api.callsOf('join_group').single, {
      'p_code': 'ABCDEFGH',
      'p_claim_member_id': 'm-honza',
    });
    expect(api.callsOf('get_my_data'), hasLength(1));
  });

  test('preview lists the placeholders', () async {
    api.respond('preview_invite', {
      'group_id': 'g9',
      'group_name': 'Nákupy',
      'placeholders': [
        {'id': 'm-honza', 'display_name': 'Honza'},
      ],
    });

    final preview = await InviteRepository(api, sync).preview('abcdefgh');

    expect(preview.groupName, 'Nákupy');
    expect(preview.placeholders.single.displayName, 'Honza');
    expect(preview.placeholders.single.isVirtual, isTrue);
  });
}
