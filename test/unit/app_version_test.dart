import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/utils/app_version.dart';

void main() {
  test('a higher version is newer, compared by number not by text', () {
    expect(isNewerVersion('0.1.4', '0.1.3'), isTrue);
    expect(isNewerVersion('0.2.0', '0.1.9'), isTrue);
    expect(isNewerVersion('1.0.0', '0.9.9'), isTrue);
    expect(isNewerVersion('0.1.10', '0.1.9'), isTrue);
  });

  test('the same or an older version is not newer', () {
    expect(isNewerVersion('0.1.3', '0.1.3'), isFalse);
    expect(isNewerVersion('0.1.2', '0.1.3'), isFalse);
    expect(isNewerVersion('0.1.9', '0.1.10'), isFalse);
  });

  test('missing parts count as zero and junk is never newer', () {
    expect(isNewerVersion('1.2', '1.1.9'), isTrue);
    expect(isNewerVersion('1.2.0', '1.2'), isFalse);
    expect(isNewerVersion('', '0.1.3'), isFalse);
    expect(isNewerVersion('abc', '0.1.3'), isFalse);
    expect(isNewerVersion('0.1.4', 'abc'), isFalse);
  });
}
