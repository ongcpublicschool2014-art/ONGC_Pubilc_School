import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/formatters.dart';

void main() {
  group('formatIndianNumber', () {
    test('numbers under 1000 unchanged', () {
      expect(formatIndianNumber(0), '0');
      expect(formatIndianNumber(1), '1');
      expect(formatIndianNumber(100), '100');
      expect(formatIndianNumber(999), '999');
    });

    test('1,000 grouped 3-digit', () {
      expect(formatIndianNumber(1000), '1,000');
      expect(formatIndianNumber(9999), '9,999');
    });

    test('Indian lakh grouping (5 digits)', () {
      expect(formatIndianNumber(12345), '12,345');
      expect(formatIndianNumber(99999), '99,999');
    });

    test('Indian lakh grouping (6 digits)', () {
      expect(formatIndianNumber(123456), '1,23,456');
      expect(formatIndianNumber(999999), '9,99,999');
    });

    test('Indian crore grouping (8 digits)', () {
      expect(formatIndianNumber(12345678), '1,23,45,678');
    });

    test('decimals retained when present', () {
      expect(formatIndianNumber(1234.5), '1,234.50');
      expect(formatIndianNumber(123456.78), '1,23,456.78');
    });

    test('negative numbers keep sign', () {
      expect(formatIndianNumber(-1234), '-1,234');
      expect(formatIndianNumber(-100000), '-1,00,000');
    });

    test('integer doubles formatted without decimals', () {
      expect(formatIndianNumber(1000.0), '1,000');
    });
  });

  group('formatCurrency', () {
    test('with rupee symbol by default', () {
      expect(formatCurrency(1234), '₹1,234');
    });

    test('without symbol when withSymbol=false', () {
      expect(formatCurrency(1234, withSymbol: false), '1,234');
    });

    test('handles 0', () {
      expect(formatCurrency(0), '₹0');
    });

    test('handles large lakh value', () {
      expect(formatCurrency(1234567), '₹12,34,567');
    });
  });

  group('formatIndianMoney', () {
    test('always two decimals, Indian grouping', () {
      expect(formatIndianMoney(0), '0.00');
      expect(formatIndianMoney(4000), '4,000.00');
      expect(formatIndianMoney(100000), '1,00,000.00');
      expect(formatIndianMoney(2672442), '26,72,442.00');
      expect(formatIndianMoney(1234.5), '1,234.50');
      expect(formatIndianMoney(99999999.99), '9,99,99,999.99');
    });

    test('negatives keep the sign, a rounded-away one does not', () {
      expect(formatIndianMoney(-12.5), '-12.50');
      expect(formatIndianMoney(-0.5), '-0.50');
      expect(formatIndianMoney(-100000), '-1,00,000.00');
      expect(formatIndianMoney(-0.001), '0.00');
    });

    test('an amount too big for an int still shows (Advance Reconcile went red)', () {
      // the screen added up a mistyped 55555555555555555555
      expect(formatIndianMoney(55555555555555555555.0), '5,55,55,55,55,55,55,55,57,376.00');
      expect(formatIndianMoney(1e21), '1e+21');
    });
  });
}
