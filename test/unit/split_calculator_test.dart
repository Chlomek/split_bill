import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/utils/split_calculator.dart';

double _sum(Map<String, double> shares) => SplitCalculator.fromMinor(
  shares.values.fold<int>(0, (s, v) => s + SplitCalculator.toMinor(v)),
);

void main() {
  group('SplitCalculator.equalSplit', () {
    test('splits evenly when divisible', () {
      final shares = SplitCalculator.equalSplit(300, ['a', 'b', 'c']);
      expect(shares, {'a': 100.0, 'b': 100.0, 'c': 100.0});
    });

    test('hands leftover hallers to the first members and keeps the total', () {
      final shares = SplitCalculator.equalSplit(100, ['a', 'b', 'c']);
      expect(shares, {'a': 33.34, 'b': 33.33, 'c': 33.33});
      expect(_sum(shares), 100.0);
    });

    test('throws without members', () {
      expect(() => SplitCalculator.equalSplit(100, []), throwsArgumentError);
    });
  });
}
