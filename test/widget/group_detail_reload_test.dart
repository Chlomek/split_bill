import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/groups/presentation/group_detail_screen.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  testWidgets('saving an expense does not blank the group screen', (
    tester,
  ) async {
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
    await tester.runAsync(() async {
      await actions.saveProfile(name: 'Kája');
    });
    final group = (await tester.runAsync(
      () => actions.createGroup('Nákupy', otherMembers: ['Pepa']),
    ))!;

    // Storage answers only in real async; load once before pumping.
    final loaded = await tester.runAsync(
      () => container.read(groupDetailProvider(group.id).future),
    );
    final me = loaded!.me!.id;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: GroupDetailScreen(groupId: group.id)),
      ),
    );
    await tester.pump();
    expect(find.text('Nákupy'), findsOneWidget);

    await tester.runAsync(
      () => actions.addExpense(
        groupId: group.id,
        title: 'Albert',
        paidByMemberId: me,
        shares: {me: 100},
      ),
    );
    // Every frame while it reloads still shows the group.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.text('Nákupy'), findsOneWidget);
    }
    expect(find.text('Albert'), findsOneWidget);
  });
}
