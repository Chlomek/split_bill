import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/sync_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/expenses/data/expense_repository.dart';
import 'package:split_bill/features/expenses/domain/expense.dart';
import 'package:split_bill/features/expenses/domain/expense_item.dart';
import 'package:split_bill/features/expenses/domain/expense_split.dart';
import 'package:split_bill/features/groups/data/group_repository.dart';
import 'package:split_bill/features/groups/domain/group.dart';
import 'package:split_bill/features/groups/domain/group_member.dart';
import 'package:split_bill/features/settlements/data/settlement_repository.dart';
import 'package:split_bill/features/settlements/domain/settlement.dart';

import '../fakes/fake_backend_api.dart';

/// One group with two members, a split expense with a receipt line, and a
/// settlement. Every id starts with [group].
void _addGroup(LocalStore store, String group, String name) {
  final me = '$group-me';
  final honza = '$group-honza';
  store.groups.add(
    Group(
      id: group,
      name: name,
      inviteCode: 'ABCDEFGH',
      createdBy: 'user-1',
      createdAt: DateTime(2026),
      createdByMemberId: me,
    ),
  );
  store.members.addAll([
    GroupMember(id: me, groupId: group, userId: 'user-1', displayName: 'Kája'),
    GroupMember(
      id: honza,
      groupId: group,
      displayName: 'Honza',
      isVirtual: true,
    ),
  ]);
  store.expenses.add(
    Expense(
      id: '$group-e',
      groupId: group,
      paidByMemberId: me,
      totalAmount: 300,
      title: 'Taxi',
      createdAt: DateTime(2026, 3, 1),
    ),
  );
  store.splits.addAll([
    for (final member in [me, honza])
      ExpenseSplit(
        id: '$member-s',
        expenseId: '$group-e',
        memberId: member,
        amountOwed: 150,
      ),
  ]);
  store.expenseItems.add(
    ExpenseItem(
      id: '$group-i',
      expenseId: '$group-e',
      name: 'Jízda',
      quantity: 1,
      lineTotal: 300,
    ),
  );
  store.settlements.add(
    Settlement(
      id: '$group-p',
      groupId: group,
      fromMemberId: honza,
      toMemberId: me,
      amount: 150,
      createdAt: DateTime(2026, 3, 2),
    ),
  );
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('data survives a restart, and is read per group', () async {
    final store = LocalStore(prefs);
    _addGroup(store, 'hory', 'Hory');
    _addGroup(store, 'byt', 'Byt');
    await store.save();

    // A new store on the same preferences.
    final reloaded = LocalStore(prefs);
    final api = FakeBackendApi();
    final sync = SyncService(api, reloaded);
    final groups = GroupRepository(api, sync, reloaded);
    final expenses = ExpenseRepository(api, sync, reloaded);
    final settlements = SettlementRepository(api, sync, reloaded);

    expect((await groups.getGroups()).map((g) => g.name), ['Hory', 'Byt']);
    expect((await groups.getGroup('hory'))!.createdByMemberId, 'hory-me');
    expect(await groups.getGroup('none'), isNull);

    final members = await groups.getMembers('hory');
    expect(members.map((m) => m.displayName), ['Kája', 'Honza']);
    expect(members.first.userId, 'user-1');
    expect(members.first.isVirtual, isFalse);
    expect(members.last.userId, isNull);
    expect(members.last.isVirtual, isTrue);

    expect((await expenses.getExpenses('hory')).single.id, 'hory-e');
    expect((await expenses.getSplits('hory')).map((s) => s.memberId), [
      'hory-me',
      'hory-honza',
    ]);
    expect((await expenses.getItems('hory')).single.id, 'hory-i');
    expect((await settlements.getSettlements('hory')).single.amount, 150);
  });
}
