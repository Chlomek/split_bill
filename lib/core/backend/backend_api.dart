import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'supabase_backend_api.dart';

/// No connection to the server (no signal, timeout). Safe to try again later.
class BackendOffline implements Exception {
  @override
  String toString() => 'BackendOffline';
}

/// The server has a newer version of what was being changed (SQL code SB409).
class BackendConflict implements Exception {
  @override
  String toString() => 'BackendConflict';
}

/// The server refused the call: not a member, not found, invalid data
/// (SB403, SB404 or any other error). Retrying the same call won't help.
class BackendRejected implements Exception {
  final String code;
  final String message;

  BackendRejected(this.code, this.message);

  @override
  String toString() => 'BackendRejected($code: $message)';
}

/// The person closed the Google dialog. Not an error to show.
class AuthCancelled implements Exception {
  @override
  String toString() => 'AuthCancelled';
}

/// Wrong password, or no account with that email (the server doesn't say
/// which, on purpose).
class AuthWrongPassword implements Exception {
  @override
  String toString() => 'AuthWrongPassword';
}

/// That email already belongs to another account.
class AuthEmailTaken implements Exception {
  @override
  String toString() => 'AuthEmailTaken';
}

/// That Google account is already linked to another account.
class AuthIdentityTaken implements Exception {
  @override
  String toString() => 'AuthIdentityTaken';
}

/// That Google account has no Rozdělto account yet (signing in would only
/// have made a new empty one).
class AuthNoAccount implements Exception {
  @override
  String toString() => 'AuthNoAccount';
}

/// The server finds the password too weak.
class AuthWeakPassword implements Exception {
  @override
  String toString() => 'AuthWeakPassword';
}

/// The server doesn't accept this email address.
class AuthInvalidEmail implements Exception {
  @override
  String toString() => 'AuthInvalidEmail';
}

/// Too many sign-in attempts or emails; try again later.
class AuthRateLimited implements Exception {
  @override
  String toString() => 'AuthRateLimited';
}

/// How the signed-in account can be recovered.
class AccountInfo {
  /// No email or Google account attached: lost with the phone.
  final bool isAnonymous;
  final String? email;

  /// 'email', 'google' or null while anonymous.
  final String? provider;

  const AccountInfo({required this.isAnonymous, this.email, this.provider});
}

/// Everything the app needs from Supabase: an anonymous session and calls of
/// the server functions (see supabase/migrations/*_functions.sql).
abstract class BackendApi {
  /// The signed-in user's id (auth.uid()), or null when signed out.
  String? get userId;

  /// Signs in anonymously if there is no session yet; returns the user id.
  Future<String> ensureSignedIn();

  /// The signed-in account's kind and email.
  AccountInfo get account;

  /// Attaches an email and password to the current (anonymous) account. The
  /// user id stays the same. Throws [AuthEmailTaken], [BackendOffline].
  Future<void> linkEmailPassword(String email, String password);

  /// Attaches a Google account to the current account (asks the person to
  /// pick one). Throws [AuthCancelled], [AuthIdentityTaken], [BackendOffline].
  Future<void> linkGoogle();

  /// Signs in to an existing account, replacing the current session. Throws
  /// [AuthWrongPassword], [BackendOffline].
  Future<void> signInWithPassword(String email, String password);

  /// Signs out and starts a new anonymous session, so the app keeps working
  /// (the signed-out account stays on the server). Throws [BackendOffline]
  /// without changing anything.
  Future<void> signOut();

  /// Signs in with a Google account. Throws [AuthCancelled], [BackendOffline].
  Future<void> signInWithGoogle();

  /// Calls the server function [function]. Throws [BackendOffline],
  /// [BackendConflict] or [BackendRejected].
  Future<dynamic> rpc(String function, Map<String, dynamic> params);
}

final backendApiProvider = Provider<BackendApi>((ref) => SupabaseBackendApi());
