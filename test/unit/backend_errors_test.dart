import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/supabase_backend_api.dart';

Future<Object> errorFrom(Object thrown) async {
  try {
    await SupabaseBackendApi.guard<void>(() async => throw thrown);
  } catch (e) {
    return e;
  }
  fail('no error');
}

void main() {
  group('temporary trouble counts as offline, so the outbox keeps waiting', () {
    for (final (name, error) in <(String, Object)>[
      ('no connection', const SocketException('down')),
      ('timeout', TimeoutException('slow')),
      ('TLS failure (shop Wi-Fi login page)', const HandshakeException('x')),
      ('HTML instead of JSON', const FormatException('<html>')),
      ('server error 503', const PostgrestException(message: 'x', code: '503')),
      ('gateway 520', const PostgrestException(message: 'x', code: '520')),
      (
        'too many requests',
        const PostgrestException(message: 'x', code: '429'),
      ),
      (
        'expired token',
        const PostgrestException(message: 'x', code: 'PGRST301'),
      ),
      ('no code at all', const PostgrestException(message: 'x')),
    ]) {
      test(name, () async {
        expect(await errorFrom(error), isA<BackendOffline>());
      });
    }
  });

  test('a stale edit is a conflict', () async {
    expect(
      await errorFrom(const PostgrestException(message: 'x', code: 'SB409')),
      isA<BackendConflict>(),
    );
  });

  test('a real refusal stays a refusal', () async {
    for (final code in ['SB403', 'SB404', '23505', '42501', '400']) {
      expect(
        await errorFrom(PostgrestException(message: 'x', code: code)),
        isA<BackendRejected>(),
        reason: code,
      );
    }
  });

  test('sign-in errors map to their own types by code', () async {
    final cases = <String, Matcher>{
      'email_exists': isA<AuthEmailTaken>(),
      'invalid_credentials': isA<AuthWrongPassword>(),
      'identity_already_exists': isA<AuthIdentityTaken>(),
      'weak_password': isA<AuthWeakPassword>(),
      'email_address_invalid': isA<AuthInvalidEmail>(),
      'over_request_rate_limit': isA<AuthRateLimited>(),
      'over_email_send_rate_limit': isA<AuthRateLimited>(),
    };
    for (final entry in cases.entries) {
      expect(
        await errorFrom(
          AuthApiException('x', statusCode: '400', code: entry.key),
        ),
        entry.value,
        reason: entry.key,
      );
    }
  });
}
