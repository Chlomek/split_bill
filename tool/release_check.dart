// Checks the hosted latest_app_release() function as an anonymous user, and
// that the table itself is not readable.   dart run tool/release_check.dart
import 'dart:io';

import 'package:supabase/supabase.dart';

Future<void> main() async {
  final env = <String, String>{};
  for (final line in File('app.env').readAsLinesSync()) {
    final i = line.indexOf('=');
    if (line.trimLeft().startsWith('#') || i < 0) continue;
    env[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  final client = SupabaseClient(env['SUPABASE_URL']!, env['SUPABASE_ANON_KEY']!);
  await client.auth.signInAnonymously();
  stdout.writeln('rpc: ${await client.rpc('latest_app_release')}');
  final rows = await client.from('app_release').select();
  stdout.writeln('direct table read returns ${rows.length} rows (expect 0)');
  await client.auth.signOut();
  await client.dispose();
}
