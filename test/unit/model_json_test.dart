import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/features/expenses/domain/expense.dart';
import 'package:split_bill/features/groups/domain/group.dart';
import 'package:split_bill/features/settlements/domain/settlement.dart';

void main() {
  test('expense round-trips audit fields', () {
    final expense = Expense(
      id: 'e1',
      groupId: 'g1',
      paidByMemberId: 'm1',
      totalAmount: 10,
      title: 'Nákup',
      createdAt: DateTime.utc(2026, 12, 1),
      createdBy: 'u1',
      updatedBy: 'u2',
      updatedAt: DateTime.utc(2026, 12, 2, 10),
    );
    final copy = Expense.fromJson(expense.toJson());
    expect(copy.updatedAt, DateTime.utc(2026, 12, 2, 10));
    expect(copy.createdBy, 'u1');
    expect(copy.updatedBy, 'u2');
  });

  test('old local expense JSON without audit fields still loads', () {
    final expense = Expense.fromJson({
      'id': 'e1',
      'group_id': 'g1',
      'paid_by_member_id': 'm1',
      'total_amount': 10,
      'title': 'Nákup',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    expect(expense.updatedAt, isNull);
    expect(expense.createdBy, isNull);
    expect(expense.updatedBy, isNull);
  });

  test('settlement round-trips createdBy', () {
    final settlement = Settlement(
      id: 's1',
      groupId: 'g1',
      fromMemberId: 'm1',
      toMemberId: 'm2',
      amount: 5,
      createdAt: DateTime.utc(2026),
      createdBy: 'u1',
    );
    expect(Settlement.fromJson(settlement.toJson()).createdBy, 'u1');
  });

  test('old local settlement JSON without createdBy still loads', () {
    final settlement = Settlement.fromJson({
      'id': 's1',
      'group_id': 'g1',
      'from_member_id': 'm1',
      'to_member_id': 'm2',
      'amount': 5,
    });
    expect(settlement.createdBy, isNull);
  });

  test('group round-trips createdByMemberId', () {
    final group = Group(
      id: 'g1',
      name: 'Nákupy',
      inviteCode: 'ABCDEFGH',
      createdBy: 'u1',
      createdAt: DateTime.utc(2026),
      createdByMemberId: 'm1',
    );
    expect(Group.fromJson(group.toJson()).createdByMemberId, 'm1');
  });

  test('old local group JSON without createdByMemberId still loads', () {
    final group = Group.fromJson({'id': 'g1', 'name': 'Nákupy'});
    expect(group.createdByMemberId, isNull);
  });

  test('server JSON with null created_by loads', () {
    // The server sends created_by as null once a user account is deleted.
    final group = Group.fromJson({
      'id': 'g1',
      'name': 'Nákupy',
      'created_by': null,
      'created_by_member_id': 'm1',
    });
    expect(group.createdBy, '');
  });
}
