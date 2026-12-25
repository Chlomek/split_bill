import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/supabase_backend_api.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The real Supabase client against a pretend server, so what happens to the
/// stored session is the library's own behaviour.
void main() {
  late bool offline;
  late bool logoutFails;
  late Duration signUpDelay;
  late List<http.Request> requests;
  late SupabaseClient client;
  late SupabaseBackendApi api;

  String token(String userId) {
    String part(Object json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final expires = DateTime.now().add(const Duration(hours: 1));
    return '${part({'alg': 'HS256'})}.'
        '${part({'sub': userId, 'exp': expires.millisecondsSinceEpoch ~/ 1000})}.'
        '${part('signature')}';
  }

  Map<String, dynamic> session(String userId, {required bool anonymous}) => {
    'access_token': token(userId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-$userId',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'created_at': '2026-12-01T10:00:00Z',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'is_anonymous': anonymous,
    },
  };

  setUp(() async {
    offline = false;
    logoutFails = false;
    signUpDelay = Duration.zero;
    requests = [];
    final server = MockClient((request) async {
      if (offline) throw const SocketException('no signal');
      requests.add(request);
      final path = request.url.path;
      if (path.endsWith('/logout')) {
        if (logoutFails) throw const SocketException('no signal');
        return http.Response('', 204, request: request);
      }
      if (path.endsWith('/signup')) await Future<void>.delayed(signUpDelay);
      final body = path.endsWith('/signup')
          ? session('anon-2', anonymous: true)
          : session('user-1', anonymous: false);
      return http.Response(jsonEncode(body), 200, request: request);
    });
    client = SupabaseClient(
      'http://localhost',
      'anon-key',
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
      httpClient: server,
    );
    api = SupabaseBackendApi(
      client: client,
      signUpTimeout: const Duration(milliseconds: 100),
      signUpClient: () => GoTrueClient(
        url: 'http://localhost/auth/v1',
        autoRefreshToken: false,
        flowType: AuthFlowType.implicit,
        httpClient: server,
      ),
    );
    await api.signInWithPassword('kaja@seznam.cz', 'heslo1234');
    requests.clear();
  });

  tearDown(() => client.dispose());

  test('signing out without signal keeps the account signed in', () async {
    offline = true;

    await expectLater(api.signOut(), throwsA(isA<BackendOffline>()));

    expect(api.userId, 'user-1');
    expect(client.auth.currentSession?.refreshToken, 'refresh-user-1');
  });

  test(
    'signing out starts an anonymous session and ends the old one',
    () async {
      final oldToken = client.auth.currentSession!.accessToken;

      await api.signOut();

      expect(api.userId, 'anon-2');
      final logout = requests.singleWhere(
        (r) => r.url.path.endsWith('/logout'),
      );
      expect(logout.headers['Authorization'], 'Bearer $oldToken');
      expect(logout.url.queryParameters['scope'], 'local');
    },
  );

  test('a reply that comes too late does not sign out', () async {
    signUpDelay = const Duration(milliseconds: 300);

    await expectLater(api.signOut(), throwsA(isA<BackendOffline>()));
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(api.userId, 'user-1');
  });

  test('a lost signal after the switch does not undo signing out', () async {
    logoutFails = true;

    await api.signOut();

    expect(api.userId, 'anon-2');
  });
}
