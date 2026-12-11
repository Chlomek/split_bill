import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_api.dart';
import 'google_auth.dart';

/// [BackendApi] on the Supabase client set up in `main()`.
class SupabaseBackendApi implements BackendApi {
  static const Duration callTimeout = Duration(seconds: 15);

  final GoogleAuth _google;

  SupabaseBackendApi({GoogleAuth? google})
    : _google = google ?? GoogleSignInAuth();

  SupabaseClient get _client => Supabase.instance.client;

  @override
  AccountInfo get account {
    final user = _client.auth.currentUser;
    if (user == null || user.isAnonymous) {
      return const AccountInfo(isAnonymous: true);
    }
    final google = user.identities?.any((i) => i.provider == 'google') ?? false;
    return AccountInfo(
      isAnonymous: false,
      email: user.email,
      provider: google ? 'google' : 'email',
    );
  }

  @override
  Future<void> linkEmailPassword(String email, String password) =>
      guard(() async {
        await _client.auth
            .updateUser(UserAttributes(email: email, password: password))
            .timeout(callTimeout);
        await _refreshQuietly();
      });

  @override
  Future<void> linkGoogle() async {
    final tokens = await _google.signIn();
    await guard(() async {
      await _client.auth
          .linkIdentityWithIdToken(
            provider: OAuthProvider.google,
            idToken: tokens.idToken,
            accessToken: tokens.accessToken,
          )
          .timeout(callTimeout);
      await _refreshQuietly();
    });
  }

  @override
  Future<void> signInWithPassword(String email, String password) => guard(
    () => _client.auth
        .signInWithPassword(email: email, password: password)
        .timeout(callTimeout),
  );

  @override
  Future<void> signOut() => guard(() async {
    await _client.auth.signOut().timeout(callTimeout);
    await _client.auth.signInAnonymously().timeout(callTimeout);
  });

  /// The linking already succeeded and updated the current user; a failed
  /// refresh must not turn that into a reported failure (a retry would fail).
  Future<void> _refreshQuietly() async {
    try {
      await _client.auth.refreshSession().timeout(callTimeout);
    } on Object {
      // The next automatic refresh picks it up.
    }
  }

  @override
  Future<void> signInWithGoogle() async {
    final tokens = await _google.signIn();
    final previous = _client.auth.currentSession?.refreshToken;
    final response = await guard(
      () => _client.auth
          .signInWithIdToken(
            provider: OAuthProvider.google,
            idToken: tokens.idToken,
            accessToken: tokens.accessToken,
          )
          .timeout(callTimeout),
    );
    // Supabase makes a new, empty user for a Google account it has not seen.
    // That is not "signing in": go back to the account we had.
    final created = DateTime.tryParse(response.user?.createdAt ?? '');
    final isNew =
        created != null &&
        DateTime.now().toUtc().difference(created.toUtc()).inSeconds.abs() < 60;
    if (isNew) {
      if (previous != null) {
        await guard(() => _client.auth.setSession(previous));
      }
      throw AuthNoAccount();
    }
  }

  @override
  String? get userId {
    try {
      return _client.auth.currentUser?.id;
    } catch (_) {
      return null; // Supabase not initialised (no configuration).
    }
  }

  @override
  Future<String> ensureSignedIn() async {
    final existing = userId;
    if (existing != null) return existing;
    final response = await guard(
      () => _client.auth.signInAnonymously().timeout(callTimeout),
    );
    return response.user!.id;
  }

  @override
  Future<dynamic> rpc(String function, Map<String, dynamic> params) =>
      guard(() => _client.rpc(function, params: params).timeout(callTimeout));

  /// Turns client errors into the app's three kinds. Anything temporary
  /// (no signal, a shop Wi-Fi login page, an overloaded server, an expired
  /// token) is "offline", so the outbox keeps waiting instead of marking a
  /// receipt as failed.
  @visibleForTesting
  static Future<T> guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on IOException {
      throw BackendOffline();
    } on FormatException {
      throw BackendOffline();
    } on TimeoutException {
      throw BackendOffline();
    } on http.ClientException {
      throw BackendOffline();
    } on AuthRetryableFetchException {
      throw BackendOffline();
    } on PostgrestException catch (e) {
      if (e.code == 'SB409') throw BackendConflict();
      if (_temporary(e.code)) throw BackendOffline();
      throw BackendRejected(e.code ?? '', e.message);
    } on AuthException catch (e) {
      throw switch (e.code) {
        'email_exists' || 'user_already_exists' => AuthEmailTaken(),
        'identity_already_exists' => AuthIdentityTaken(),
        'invalid_credentials' => AuthWrongPassword(),
        'weak_password' => AuthWeakPassword(),
        'email_address_invalid' => AuthInvalidEmail(),
        'over_request_rate_limit' ||
        'over_email_send_rate_limit' => AuthRateLimited(),
        _ => BackendRejected(e.code ?? 'auth', e.message),
      };
    }
  }

  /// No code (not our database answering), an HTTP 5xx or 429, or a JWT
  /// problem (PGRST3xx, fixed by the next token refresh).
  static bool _temporary(String? code) {
    if (code == null || code.isEmpty || code.startsWith('PGRST3')) return true;
    final status = int.tryParse(code);
    // HTTP statuses only: SQLSTATEs such as 23505 are real refusals.
    return status != null && ((status >= 500 && status < 600) || status == 429);
  }
}
