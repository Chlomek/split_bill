import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/groups/presentation/group_detail_screen.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  Future<void> pumpGroup(
    WidgetTester tester, {
    required Map<String, double> Function(String me, String friend) shares,
    double? total,
    int receipts = 1,
  }) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        backendApiProvider.overrideWithValue(InMemoryBackend()),
      ],
    );
    addTearDown(container.dispose);
    final actions = container.read(groupActionsProvider);
    final groupId = (await tester.runAsync(() async {
      await actions.saveProfile(name: 'Kája');
      final group = await actions.createGroup('Nákupy', otherMembers: ['Pepa']);
      final d = await container.read(groupDetailProvider(group.id).future);
      final me = d!.me!.id;
      final friend = d.members.firstWhere((m) => m.id != me).id;
      for (var i = 0; i < receipts; i++) {
        await actions.addExpense(
          groupId: group.id,
          title: 'Účtenka $i',
          paidByMemberId: me,
          shares: shares(me, friend),
          totalAmount: total,
        );
      }
      await container.read(groupDetailProvider(group.id).future);
      return group.id;
    }))!;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: GroupDetailScreen(groupId: groupId)),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows one banner for an unsplit receipt', (tester) async {
    await pumpGroup(tester, shares: (me, f) => {me: 100}, total: 300);
    expect(find.text('Účtenka čeká na rozdělení · 200 Kč'), findsOneWidget);
  });

  testWidgets('counts several unsplit receipts in one banner', (tester) async {
    await pumpGroup(
      tester,
      shares: (me, f) => {me: 100},
      total: 300,
      receipts: 2,
    );
    expect(find.text('2 účtenky čekají na rozdělení · 400 Kč'), findsOneWidget);
  });

  testWidgets('no banner when everything is split', (tester) async {
    await pumpGroup(tester, shares: (me, f) => {me: 100, f: 200}, total: 300);
    expect(find.textContaining('na rozdělení'), findsNothing);
  });
}
