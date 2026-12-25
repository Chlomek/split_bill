import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Supabase records an applied migration by its version alone, so of two
  // files with the same version only one is ever applied.
  test('every migration has its own version', () {
    final files = Directory('supabase/migrations')
        .listSync()
        .map((f) => f.uri.pathSegments.last)
        .where((name) => name.endsWith('.sql'));
    final byVersion = <String, List<String>>{};
    for (final name in files) {
      (byVersion[name.split('_').first] ??= []).add(name);
    }

    expect(byVersion, isNotEmpty);
    expect(byVersion.values.where((names) => names.length > 1), isEmpty);
  });
}
