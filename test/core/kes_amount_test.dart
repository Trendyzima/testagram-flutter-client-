import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/core/money/kes_amount.dart';

void main() {
  group('normalizeKesAmount', () {
    test('canonicalizes valid amounts using integer minor units', () {
      expect(normalizeKesAmount('1'), '1.00');
      expect(normalizeKesAmount('1.2'), '1.20');
      expect(normalizeKesAmount('00025.5'), '25.50');
      expect(normalizeKesAmount('0.01'), '0.01');
      expect(normalizeKesAmount('10000.00'), '10000.00');
    });

    test('rejects zero, over-limit and sub-cent amounts', () {
      expect(normalizeKesAmount('0'), isNull);
      expect(normalizeKesAmount('0.00'), isNull);
      expect(normalizeKesAmount('10000.01'), isNull);
      expect(normalizeKesAmount('10001'), isNull);
      expect(normalizeKesAmount('0.001'), isNull);
    });

    test('rejects exponent, sign, comma and malformed decimal notation', () {
      for (final input in ['1e2', '-1', '+1', '1.', '.5', '1,000', 'NaN', 'Infinity']) {
        expect(normalizeKesAmount(input), isNull, reason: input);
      }
    });

    test('trims surrounding whitespace but never rounds', () {
      expect(normalizeKesAmount('  12.34  '), '12.34');
      expect(normalizeKesAmount('12.345'), isNull);
    });
  });
}
