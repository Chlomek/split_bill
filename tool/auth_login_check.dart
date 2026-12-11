// Checks that an anonymous Supabase account can get an email and password
// attached, keeping its user id, and that signing in again returns it.
//
//   dart run tool/auth_login_check.dart
//
// Needs "Confirm email" off and manual linking on in the Supabase project.
// Reads SUPABASE_URL and SUPABASE_ANON_KEY from app.env. It leaves ONE test
// user (the printed email) in Authentication > Users: delete it there.
import 'dart:io';
import 'dart:math';

import 'package:supabase/supabase.dart';

var _failures = 0;

Map<String, String> _readEnv() {
  final env = <String, String>{};
  for (final line in File('app.env').readAsLinesSync()) {
    final i = line.indexOf('=');
    if (line.trimLeft().startsWith('#') || i < 0) continue;
    env[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  return env;
}

SupabaseClient _client(Map<String, String> env) => SupabaseClient(
  env['SUPABASE_URL']!,
  env['SUPABASE_ANON_KEY']!,
  authOptions: const AuthClientOptions(
    autoRefreshToken: false,
    authFlowType: AuthFlowType.implicit,
  ),
);

Future<void> check(String name, Future<void> Function() body) async {
  try {
    await body();
    stdout.writeln('OK   $name');
  } catch (e, st) {
    _failures++;
    stdout.writeln('FAIL $name: $e');
    stdout.writeln(st.toString().split('\n').take(4).join('\n'));
  }
}

void expectThat(bool condition, String what) {
  if (!condition) throw StateError(what);
}

Future<void> main() async {
  final env = _readEnv();
  final suffix = Random.secure().nextInt(1 << 30).toRadixString(36);
  final email = 'rozdelto-check-$suffix@example.com';
  const password = 'check-password-123';
  stdout.writeln('Test email: $email');

  final a = _client(env);
  final b = _client(env);
  try {
    final anon = (await a.auth.signInAnonymously()).user!;
    String? linkedId;

    await check('link email and password in one call', () async {
      final res = await a.auth.updateUser(
        UserAttributes(email: email, password: password),
      );
      linkedId = res.user?.id;
      expectThat(linkedId == anon.id, 'user id changed');
      stdout.writeln(
        '     email=${res.user?.email} confirmed=${res.user?.emailConfirmedAt != null} '
        'anonymous=${res.user?.isAnonymous}',
      );
    });

    await check(
      'sign in again with the password returns the same user',
      () async {
        await a.auth.signOut();
        final res = await b.auth.signInWithPassword(
          email: email,
          password: password,
        );
        expectThat(res.user?.id == anon.id, 'different user id');
      },
    );

    await check('wrong password is refused', () async {
      final c = _client(env);
      try {
        await c.auth.signInWithPassword(email: email, password: 'nope-nope-1');
        throw StateError('wrong password was accepted');
      } on AuthException catch (e) {
        stdout.writeln('     code=${e.code}');
      } finally {
        await c.dispose();
      }
    });

    await check('a second anonymous user cannot take the same email', () async {
      final d = _client(env);
      try {
        await d.auth.signInAnonymously();
        await d.auth.updateUser(
          UserAttributes(email: email, password: password),
        );
        throw StateError('the taken email was accepted');
      } on AuthException catch (e) {
        stdout.writeln('     code=${e.code}');
      } finally {
        await d.auth.signOut();
        await d.dispose();
      }
    });
  } finally {
    await b.auth.signOut();
    await a.dispose();
    await b.dispose();
  }
  stdout.writeln(_failures == 0 ? 'ALL OK' : '$_failures FAILED');
  stdout.writeln('Delete the test user $email in the Supabase dashboard.');
  exit(_failures == 0 ? 0 : 1);
}
