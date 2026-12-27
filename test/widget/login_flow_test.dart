import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/auth/application/account_actions.dart';
import 'package:split_bill/features/auth/presentation/account_sheet.dart';
import 'package:split_bill/features/auth/presentation/onboarding_view.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/groups/presentation/groups_screen.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  late ProviderContainer container;
  late InMemoryBackend server;

  Future<void> setUpApp(
    WidgetTester tester, {
    bool withProfile = false,
    bool withGroup = false,
    required Widget Function(BuildContext) home,
  }) async {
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
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      final actions = container.read(groupActionsProvider);
      if (withProfile) await actions.saveProfile(name: 'Kája');
      if (withGroup) await actions.createGroup('Nákupy');
      // Another person with an email account and a group.
      server.becomeAnonymous('user-2');
      await server.rpc('rename_me', {'p_display_name': 'Bára'});
      await server.rpc('create_group', {
        'p_group': {
          'id': 'g-2',
          'name': 'Pacienti',
          'invite_code': 'ABCDEFGH',
          'type': 'other',
        },
        'p_member': {'id': 'm-2', 'display_name': 'Bára'},
      });
      await server.linkEmailPassword('bara@seznam.cz', 'heslo1234');
      server.becomeAnonymous('user-1');
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Builder(builder: home)),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Widget opener(BuildContext context, {bool signIn = false}) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () =>
            signIn ? showSignInSheet(context) : showSecureAccountSheet(context),
        child: const Text('open'),
      ),
    ),
  );

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String email, String password) async {
    await tester.enterText(find.byKey(const Key('account_email')), email);
    await tester.enterText(find.byKey(const Key('account_password')), password);
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String label) {
    final button = find.widgetWithText(ElevatedButton, label);
    if (button.evaluate().isNotEmpty) {
      return tester.widget<ElevatedButton>(button).onPressed != null;
    }
    // AppButton may not use ElevatedButton: fall back to any ancestor button.
    final any = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    return tester.widget<ButtonStyleButton>(any.first).onPressed != null;
  }

  testWidgets('the welcome screen has a sign-in button that works', (
    tester,
  ) async {
    await setUpApp(tester, home: (_) => const OnboardingView());
    expect(find.text('Už mám účet · Přihlásit se'), findsOneWidget);

    await tester.tap(find.text('Už mám účet · Přihlásit se'));
    await tester.pumpAndSettle();
    await fill(tester, 'bara@seznam.cz', 'heslo1234');
    await tester.tap(find.widgetWithText(TextButton, 'Přihlásit se'));
    await settle(tester);

    final profile = await tester.runAsync(
      () => container.read(profileProvider.future),
    );
    expect(profile!.name, 'Bára');
    expect(container.read(localStoreProvider).groups.single.name, 'Pacienti');
  });

  testWidgets('secure: the button needs a valid email and 8+ characters', (
    tester,
  ) async {
    await setUpApp(tester, withProfile: true, home: opener);
    await openSheet(tester);

    await fill(tester, 'kaja@seznam.cz', '1234567');
    expect(enabled(tester, 'Zabezpečit'), isFalse);
    await fill(tester, 'kaja@seznam.cz', '12345678');
    expect(enabled(tester, 'Zabezpečit'), isTrue);
    await fill(tester, 'kaja-bez-zavinace', '12345678');
    expect(enabled(tester, 'Zabezpečit'), isFalse);
  });

  testWidgets('a taken email offers signing in, with a warning for groups', (
    tester,
  ) async {
    await setUpApp(tester, withProfile: true, withGroup: true, home: opener);
    await openSheet(tester);

    await fill(tester, 'bara@seznam.cz', 'heslo1234');
    await tester.tap(find.widgetWithText(TextButton, 'Zabezpečit'));
    await settle(tester);

    expect(find.text('Tenhle e-mail už má jiný účet.'), findsOneWidget);
    await tester.tap(find.text('Přihlásit se do něj'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Po přihlášení je neuvidíš'), findsOneWidget);
  });

  testWidgets('a cancelled Google dialog shows no error', (tester) async {
    await setUpApp(tester, withProfile: true, home: opener);
    server.googleAccount = null;
    await openSheet(tester);

    await tester.tap(find.text('Pokračovat přes Google'));
    await settle(tester);

    expect(find.text('Zabezpečit účet'), findsOneWidget); // still open
    expect(find.textContaining('Nepodařilo'), findsNothing);
    expect(find.textContaining('Špatn'), findsNothing);
    expect(container.read(accountProvider).isAnonymous, isTrue);
  });

  testWidgets('signing in away from groups asks first', (tester) async {
    await setUpApp(
      tester,
      withProfile: true,
      withGroup: true,
      home: (c) => opener(c, signIn: true),
    );
    await openSheet(tester);
    await fill(tester, 'bara@seznam.cz', 'heslo1234');

    await tester.tap(find.widgetWithText(TextButton, 'Přihlásit se'));
    await tester.pumpAndSettle();
    expect(find.text('Opravdu se přihlásit?'), findsOneWidget);

    await tester.tap(find.text('Zůstat'));
    await settle(tester);
    expect(server.userId, 'user-1');
    expect(container.read(localStoreProvider).groups.single.name, 'Nákupy');

    await tester.tap(find.widgetWithText(TextButton, 'Přihlásit se'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Přihlásit a odejít'));
    await settle(tester);
    expect(server.userId, 'user-2');
  });

  testWidgets('onboarding adopts an existing account instead of renaming it', (
    tester,
  ) async {
    await setUpApp(tester, home: (_) => const OnboardingView());
    // This phone's session is Bára's account (e.g. sign-in could not load).
    server.becomeAnonymous('user-2');

    await tester.enterText(find.byType(TextField).first, 'Úplně jiné');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Začít'));
    await settle(tester);

    final profile = await tester.runAsync(
      () => container.read(profileProvider.future),
    );
    expect(profile!.name, 'Bára');
    expect(
      server.calls.where((c) => c.$1 == 'rename_me').toList(),
      hasLength(1),
    );
  });

  testWidgets('a secured account can sign out, after a confirmation', (
    tester,
  ) async {
    await setUpApp(tester, withProfile: true, withGroup: true, home: opener);
    await tester.runAsync(
      () => container
          .read(accountActionsProvider)
          .secureWithEmail('kaja@seznam.cz', 'heslo1234'),
    );
    await openSheet(tester);

    await tester.tap(find.text('Odhlásit se'));
    await tester.pumpAndSettle();
    expect(find.text('Opravdu se odhlásit?'), findsOneWidget);

    await tester.tap(find.text('Zůstat'));
    await settle(tester);
    expect(container.read(accountProvider).isAnonymous, isFalse);

    await tester.tap(find.text('Odhlásit se'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Odhlásit'));
    await settle(tester);
    expect(container.read(accountProvider).isAnonymous, isTrue);
    expect(container.read(localStoreProvider).groups, isEmpty);
  });

  testWidgets('an anonymous account has no sign-out', (tester) async {
    await setUpApp(tester, withProfile: true, home: opener);
    await openSheet(tester);
    expect(find.text('Odhlásit se'), findsNothing);
  });

  testWidgets('the nudge shows for anonymous accounts and can be snoozed', (
    tester,
  ) async {
    await setUpApp(tester, home: (_) => const Scaffold(body: SecureNudge()));
    expect(find.textContaining('Zabezpeč si účet'), findsOneWidget);

    await tester.tap(find.text('Později'));
    await tester.pump();
    expect(find.textContaining('Zabezpeč si účet'), findsNothing);
    expect(
      container.read(sharedPreferencesProvider).getInt(SecureNudge.snoozeKey),
      greaterThan(DateTime.now().millisecondsSinceEpoch),
    );
  });

  testWidgets('the nudge is hidden for a secured account', (tester) async {
    await setUpApp(tester, home: (_) => const Scaffold(body: SecureNudge()));
    await tester.runAsync(
      () => container
          .read(accountActionsProvider)
          .secureWithEmail('kaja@seznam.cz', 'heslo1234'),
    );
    await tester.pump();
    expect(find.textContaining('Zabezpeč si účet'), findsNothing);
  });

  testWidgets('a secured account shows its email instead of the form', (
    tester,
  ) async {
    await setUpApp(tester, withProfile: true, home: opener);
    await tester.runAsync(
      () => container
          .read(accountActionsProvider)
          .secureWithEmail('kaja@seznam.cz', 'heslo1234'),
    );
    await openSheet(tester);

    expect(find.text('Účet je zabezpečený'), findsOneWidget);
    expect(find.textContaining('kaja@seznam.cz'), findsOneWidget);
    expect(find.byKey(const Key('account_email')), findsNothing);
  });
}
