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

/// Everything the app needs from Supabase: an anonymous session and calls of
/// the server functions (see supabase/migrations/*_functions.sql).
abstract class BackendApi {
  /// The signed-in user's id (auth.uid()), or null when signed out.
  String? get userId;

  /// Signs in anonymously if there is no session yet; returns the user id.
  Future<String> ensureSignedIn();

  /// Calls the server function [function]. Throws [BackendOffline],
  /// [BackendConflict] or [BackendRejected].
  Future<dynamic> rpc(String function, Map<String, dynamic> params);
}

final backendApiProvider = Provider<BackendApi>((ref) => SupabaseBackendApi());
