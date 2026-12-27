import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/core/sync/outbox.dart';
import 'package:split_bill/features/auth/application/account_actions.dart';
import 'package:split_bill/features/auth/data/profile_repository.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';

import '../fakes/in_memory_backend.dart';

void main() {
  late ProviderContainer container;
  late InMemoryBackend server;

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
    await actions.createGroup('Nákupy', otherMembers: ['Pepa']);
  });

  tearDown(() => container.dispose());

  AccountActions account() => container.read(accountActionsProvider);
  List<String> groupNames() =>
      container.read(localStoreProvider).groups.map((g) => g.name).toList();

  /// Another person with an email account (and a group unless [withGroup]
  /// is false), made directly on the server.
  Future<void> seedOtherUser({bool withGroup = true}) async {
    server.becomeAnonymous('user-2');
    await server.rpc('rename_me', {'p_display_name': 'Bára'});
    if (withGroup) {
      await server.rpc('create_group', {
        'p_group': {
          'id': 'g-2',
          'name': 'Pacienti',
          'invite_code': 'ABCDEFGH',
          'type': 'other',
        },
        'p_member': {'id': 'm-2', 'display_name': 'Bára'},
      });
    }
    await server.linkEmailPassword('bara@seznam.cz', 'heslo1234');
    server.becomeAnonymous('user-1');
  }

  test('secureWithEmail keeps groups, id and profile', () async {
    await account().secureWithEmail('kaja@seznam.cz', 'heslo1234');

    expect(container.read(accountProvider).isAnonymous, isFalse);
    expect(container.read(accountProvider).email, 'kaja@seznam.cz');
    expect(server.userId, 'user-1');
    expect(groupNames(), ['Nákupy']);
    expect((await container.read(profileProvider.future))!.name, 'Kája');
  });

  test("signing in as another user shows only that user's groups", () async {
    await seedOtherUser();
    await account().signInWithEmail('bara@seznam.cz', 'heslo1234');

    expect(groupNames(), ['Pacienti']);
    final profile = await container.read(profileProvider.future);
    expect(profile!.id, 'user-2');
    expect(profile.name, 'Bára');
    expect(container.read(accountProvider).email, 'bara@seznam.cz');
  });

  test('unsent expenses of the old user are dropped, not sent', () async {
    server.offline = true;
    await container
        .read(groupActionsProvider)
        .addExpense(
          groupId: container.read(localStoreProvider).groups.single.id,
          title: 'Albert',
          paidByMemberId: container.read(localStoreProvider).members.first.id,
          shares: {container.read(localStoreProvider).members.first.id: 10},
        );
    expect(container.read(outboxProvider).entries, hasLength(1));
    server.offline = false;
    await seedOtherUser();

    await account().signInWithEmail('bara@seznam.cz', 'heslo1234');

    expect(container.read(outboxProvider).entries, isEmpty);
    expect(server.expenses, isEmpty);
  });

  test('an account with no groups leaves the profile empty', () async {
    await seedOtherUser(withGroup: false);
    await account().signInWithEmail('bara@seznam.cz', 'heslo1234');

    expect(groupNames(), isEmpty);
    expect(await container.read(profileProvider.future), isNull);
  });

  test('a taken email leaves the session and groups unchanged', () async {
    await seedOtherUser();

    await expectLater(
      account().secureWithEmail('bara@seznam.cz', 'heslo1234'),
      throwsA(isA<AuthEmailTaken>()),
    );
    expect(server.userId, 'user-1');
    expect(container.read(accountProvider).isAnonymous, isTrue);
    expect(groupNames(), ['Nákupy']);
  });

  test('offline leaves everything unchanged', () async {
    await seedOtherUser();
    server.offline = true;

    await expectLater(
      account().signInWithEmail('bara@seznam.cz', 'heslo1234'),
      throwsA(isA<BackendOffline>()),
    );
    expect(server.userId, 'user-1');
    expect(groupNames(), ['Nákupy']);
  });

  test('a wrong password leaves everything unchanged', () async {
    await seedOtherUser();

    await expectLater(
      account().signInWithEmail('bara@seznam.cz', 'spatne-heslo'),
      throwsA(isA<AuthWrongPassword>()),
    );
    expect(groupNames(), ['Nákupy']);
  });

  test('hasGroups is true only when the phone shows groups', () async {
    expect(account().hasGroups, isTrue);
    await seedOtherUser(withGroup: false);
    await account().signInWithEmail('bara@seznam.cz', 'heslo1234');
    expect(account().hasGroups, isFalse);
  });

  test('Google works like email for linking and signing in', () async {
    server.googleAccount = 'g-kaja';
    await account().secureWithGoogle();
    expect(container.read(accountProvider).provider, 'google');
    expect(server.userId, 'user-1');

    server.becomeAnonymous('user-9');
    await account().signInWithGoogle();
    expect(server.userId, 'user-1');
    expect(groupNames(), ['Nákupy']);
  });

  test('sync refused after the switch: no stale groups, and a later '
      'refresh restores the name', () async {
    await seedOtherUser();
    server.fail('get_my_data', BackendRejected('500', 'boom'));

    await account().signInWithEmail('bara@seznam.cz', 'heslo1234');

    expect(server.userId, 'user-2');
    expect(groupNames(), isEmpty);
    expect(await container.read(profileProvider.future), isNull);
    expect(container.read(accountProvider).email, 'bara@seznam.cz');

    await container.read(groupActionsProvider).refresh();

    expect(groupNames(), ['Pacienti']);
    expect((await container.read(profileProvider.future))!.name, 'Bára');
  });

  test(
    'adoptExistingProfile rebuilds the profile from the member row',
    () async {
      await seedOtherUser();
      server.offline = false;
      await account().signInWithEmail('bara@seznam.cz', 'heslo1234');
      final store = container.read(localStoreProvider);
      store.profile = null;

      final adopted = await container
          .read(groupActionsProvider)
          .adoptExistingProfile();

      expect(adopted, isTrue);
      expect(store.profile!.name, 'Bára');
    },
  );

  test(
    'a failed sign-in does not stop the outbox from sending later',
    () async {
      await seedOtherUser();
      server.offline = true;
      final store = container.read(localStoreProvider);
      final me = store.members.first.id;
      await container
          .read(groupActionsProvider)
          .addExpense(
            groupId: store.groups.single.id,
            title: 'Albert',
            paidByMemberId: me,
            shares: {me: 10},
          );
      server.offline = false;

      await expectLater(
        account().signInWithEmail('bara@seznam.cz', 'spatne-heslo'),
        throwsA(isA<AuthWrongPassword>()),
      );
      await container.read(outboxProvider).idle;
      await container.read(outboxProvider).flush();

      expect(server.expenses, hasLength(1));
    },
  );

  test('signOut forgets this phone but the account keeps its groups', () async {
    await account().secureWithEmail('kaja@seznam.cz', 'heslo1234');
    await container
        .read(profileRepositoryProvider)
        .setIban('CZ6508000000192000145399');

    await account().signOut();

    expect(container.read(accountProvider).isAnonymous, isTrue);
    expect(server.userId, isNot('user-1'));
    expect(groupNames(), isEmpty);
    expect(await container.read(profileProvider.future), isNull);
    expect(await container.read(ibanProvider.future), isNull);
    expect(container.read(outboxProvider).entries, isEmpty);

    // Signing back in brings everything back.
    await account().signInWithEmail('kaja@seznam.cz', 'heslo1234');
    expect(groupNames(), ['Nákupy']);
    expect((await container.read(profileProvider.future))!.name, 'Kája');
  });

  test('signOut offline changes nothing', () async {
    await account().secureWithEmail('kaja@seznam.cz', 'heslo1234');
    server.offline = true;

    await expectLater(account().signOut(), throwsA(isA<BackendOffline>()));

    expect(server.userId, 'user-1');
    expect(groupNames(), ['Nákupy']);
    expect(container.read(accountProvider).isAnonymous, isFalse);
  });

  test(
    'an anonymous account cannot sign out (it would lose its groups)',
    () async {
      await expectLater(account().signOut(), throwsA(isA<StateError>()));
      expect(groupNames(), ['Nákupy']);
    },
  );
}
