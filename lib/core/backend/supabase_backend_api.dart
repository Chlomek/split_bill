import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_api.dart';

/// [BackendApi] on the Supabase client set up in `main()`.
class SupabaseBackendApi implements BackendApi {
  static const Duration callTimeout = Duration(seconds: 15);

  SupabaseClient get _client => Supabase.instance.client;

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
    final response = await _guard(
      () => _client.auth.signInAnonymously().timeout(callTimeout),
    );
    return response.user!.id;
  }

  @override
  Future<dynamic> rpc(String function, Map<String, dynamic> params) =>
      _guard(() => _client.rpc(function, params: params).timeout(callTimeout));

  /// Turns client errors into the app's three kinds.
  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on SocketException {
      throw BackendOffline();
    } on TimeoutException {
      throw BackendOffline();
    } on http.ClientException {
      throw BackendOffline();
    } on AuthRetryableFetchException {
      throw BackendOffline();
    } on PostgrestException catch (e) {
      if (e.code == 'SB409') throw BackendConflict();
      throw BackendRejected(e.code ?? '', e.message);
    } on AuthException catch (e) {
      throw BackendRejected(e.code ?? 'auth', e.message);
    }
  }
}
