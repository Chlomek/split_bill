import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/backend/backend_api.dart';

import '../fakes/fake_backend_api.dart';

void main() {
  late FakeBackendApi api;

  setUp(() async {
    api = FakeBackendApi();
    await api.ensureSignedIn();
  });

  test('a new account is anonymous', () {
    expect(api.account.isAnonymous, isTrue);
    expect(api.account.email, isNull);
  });

  test(
    'link email keeps the user id and marks the account non-anonymous',
    () async {
      final id = api.userId;
      await api.linkEmailPassword('a@b.cz', 'heslo1234');
      expect(api.userId, id);
      expect(api.account.isAnonymous, isFalse);
      expect(api.account.email, 'a@b.cz');
      expect(api.account.provider, 'email');
    },
  );

  test(
    'linking a taken email throws AuthEmailTaken and changes nothing',
    () async {
      final other = FakeBackendApi(userId: 'user-2', accounts: api.accounts);
      await other.linkEmailPassword('a@b.cz', 'heslo1234');

      await expectLater(
        api.linkEmailPassword('a@b.cz', 'jine-heslo1'),
        throwsA(isA<AuthEmailTaken>()),
      );
      expect(api.account.isAnonymous, isTrue);
      expect(api.userId, 'user-1');
    },
  );

  test('signInWithPassword switches the user id', () async {
    final other = FakeBackendApi(userId: 'user-2', accounts: api.accounts);
    await other.linkEmailPassword('a@b.cz', 'heslo1234');

    await api.signInWithPassword('a@b.cz', 'heslo1234');
    expect(api.userId, 'user-2');
    expect(api.account.isAnonymous, isFalse);
  });

  test('wrong password throws AuthWrongPassword', () async {
    final other = FakeBackendApi(userId: 'user-2', accounts: api.accounts);
    await other.linkEmailPassword('a@b.cz', 'heslo1234');

    await expectLater(
      api.signInWithPassword('a@b.cz', 'spatne-heslo'),
      throwsA(isA<AuthWrongPassword>()),
    );
    await expectLater(
      api.signInWithPassword('nikdo@b.cz', 'heslo1234'),
      throwsA(isA<AuthWrongPassword>()),
    );
    expect(api.userId, 'user-1');
  });

  test(
    'linking Google keeps the id; a Google account of another user is taken',
    () async {
      api.googleAccount = 'google-1';
      await api.linkGoogle();
      expect(api.userId, 'user-1');
      expect(api.account.provider, 'google');
      expect(api.account.isAnonymous, isFalse);

      final other = FakeBackendApi(
        userId: 'user-2',
        accounts: api.accounts,
        googleAccounts: api.googleAccounts,
      )..googleAccount = 'google-1';
      await expectLater(other.linkGoogle(), throwsA(isA<AuthIdentityTaken>()));
      expect(other.account.isAnonymous, isTrue);
    },
  );

  test('signing in with Google switches to the linked user', () async {
    final other = FakeBackendApi(
      userId: 'user-2',
      accounts: api.accounts,
      googleAccounts: api.googleAccounts,
    )..googleAccount = 'google-1';
    await other.linkGoogle();

    api.googleAccount = 'google-1';
    await api.signInWithGoogle();
    expect(api.userId, 'user-2');
  });

  test('signing in with an unknown Google account is refused', () async {
    api.googleAccount = 'nobody';
    await expectLater(api.signInWithGoogle(), throwsA(isA<AuthNoAccount>()));
    expect(api.userId, 'user-1');
    expect(api.account.isAnonymous, isTrue);
  });

  test('a cancelled Google dialog throws AuthCancelled', () async {
    api.googleAccount = null;
    await expectLater(api.linkGoogle(), throwsA(isA<AuthCancelled>()));
    await expectLater(api.signInWithGoogle(), throwsA(isA<AuthCancelled>()));
  });

  test('offline throws BackendOffline and changes nothing', () async {
    api.offline = true;
    api.googleAccount = 'google-1';
    await expectLater(
      api.linkEmailPassword('a@b.cz', 'heslo1234'),
      throwsA(isA<BackendOffline>()),
    );
    await expectLater(api.linkGoogle(), throwsA(isA<BackendOffline>()));
    await expectLater(
      api.signInWithPassword('a@b.cz', 'heslo1234'),
      throwsA(isA<BackendOffline>()),
    );
    expect(api.account.isAnonymous, isTrue);
  });

  test('signOut leaves a new, anonymous user', () async {
    await api.linkEmailPassword('a@b.cz', 'heslo1234');
    final id = api.userId;

    await api.signOut();

    expect(api.userId, isNot(id));
    expect(api.userId, isNotNull);
    expect(api.account.isAnonymous, isTrue);
    expect(api.account.email, isNull);
    // The old account is untouched on the server.
    await api.signInWithPassword('a@b.cz', 'heslo1234');
    expect(api.userId, id);
  });

  test('signOut offline throws BackendOffline and changes nothing', () async {
    await api.linkEmailPassword('a@b.cz', 'heslo1234');
    final id = api.userId;
    api.offline = true;

    await expectLater(api.signOut(), throwsA(isA<BackendOffline>()));
    expect(api.userId, id);
    expect(api.account.isAnonymous, isFalse);
  });
}
