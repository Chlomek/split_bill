import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/settlements/presentation/qr_payment_screen.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  late ProviderContainer container;
  late String groupId;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Pepa owes me 100, Honza 50. Opens the QR screen at [from].
  Future<void> open(WidgetTester tester, String from) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        backendApiProvider.overrideWithValue(InMemoryBackend()),
      ],
    );
    addTearDown(container.dispose);
    late String fromId;
    await tester.runAsync(() async {
      final actions = container.read(groupActionsProvider);
      await actions.saveProfile(name: 'Kája');
      final group = await actions.createGroup(
        'Hory',
        otherMembers: ['Pepa', 'Honza'],
      );
      groupId = group.id;
      final d = (await container.read(groupDetailProvider(groupId).future))!;
      String id(String name) =>
          d.members.firstWhere((m) => m.displayName == name).id;
      await actions.addExpense(
        groupId: groupId,
        title: 'Albert',
        paidByMemberId: d.me!.id,
        shares: {id('Pepa'): 100, id('Honza'): 50},
      );
      fromId = id(from);
      await container.read(groupDetailProvider(groupId).future);
      await container.read(ibanProvider.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: QrPaymentScreen(groupId: groupId, fromMemberId: fromId),
        ),
      ),
    );
    await settle(tester);
  }

  Future<int> settlements(WidgetTester tester) async => (await tester.runAsync(
    () => container.read(groupDetailProvider(groupId).future),
  ))!.settlements.length;

  Future<void> pay(WidgetTester tester) async {
    await tester.tap(find.text('Přišly peníze?'));
    await tester.pump();
    await tester.tap(find.text('Ano, přišly'));
    await settle(tester);
  }

  testWidgets('paging back to a paid debt does not offer it again', (
    tester,
  ) async {
    await open(tester, 'Pepa');
    await pay(tester);
    await tester.tap(find.text('Další: Honza'));
    await tester.pump();
    await tester.tap(find.byTooltip('Předchozí'));
    await tester.pump();
    expect(find.text('Pepa: vyrovnáno.'), findsOneWidget);
    expect(find.text('Přišly peníze?'), findsNothing);
  });

  testWidgets('paying the last one first does not say everyone has paid', (
    tester,
  ) async {
    await open(tester, 'Honza');
    await pay(tester);
    expect(find.text('Všichni ti zaplatili · Hotovo'), findsNothing);
    expect(find.text('Další: Pepa'), findsOneWidget);
  });

  testWidgets('a double tap records the payment once', (tester) async {
    await open(tester, 'Pepa');
    await tester.tap(find.text('Přišly peníze?'));
    await tester.pump();
    await tester.tap(find.text('Ano, přišly'));
    await tester.tap(find.text('Ano, přišly'));
    await settle(tester);
    expect(await settlements(tester), 1);
  });
}
