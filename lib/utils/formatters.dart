// Pure formatting helpers shared across the app. Extracted so they can be
// unit-tested without spinning up Flutter.

/// Format a date string as `DD-MM-YYYY`. Accepts ISO `YYYY-MM-DD` or any
/// `DateTime.parse`-compatible string. Returns `'-'` for null/empty and the
/// raw input when parsing fails.
String formatDate(String? dateStr) {
  if (dateStr == null || dateStr.isEmpty) return '-';
  try {
    final dt = DateTime.parse(dateStr);
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  } catch (_) {
    return dateStr;
  }
}

/// Format a number with the Indian thousands grouping (`12,34,567`).
/// The integer portion is grouped 3-2-2-... from the right; the decimal
/// portion (when present) is rounded to 2 places. Negatives keep the sign.
String formatIndianNumber(num value) {
  final negative = value < 0;
  final abs = value.abs();
  final str = abs.toStringAsFixed(_hasDecimals(abs) ? 2 : 0);
  final dot = str.indexOf('.');
  final intPart = dot >= 0 ? str.substring(0, dot) : str;
  final decPart = dot >= 0 ? str.substring(dot) : '';
  return '${negative ? '-' : ''}${_groupIndian(intPart)}$decPart';
}

/// An amount with the Indian grouping and always two decimals
/// (`4,000.00`, `1,00,000.00`, `-12.50`). The digits are grouped as text, so
/// no amount is too large to show: an `int.parse` of the whole-rupee part
/// threw on a mistyped 55555555555555555555 and the screen went red.
String formatIndianMoney(num value) {
  var s = value.toStringAsFixed(2);
  var negative = s.startsWith('-');
  if (negative) s = s.substring(1);
  final dot = s.indexOf('.');
  if (dot < 0) return '${negative ? '-' : ''}$s'; // 1e21 and up: Dart's exponent form
  if (negative && s == '0.00') negative = false; // -0.001 reads 0.00
  return '${negative ? '-' : ''}${_groupIndian(s.substring(0, dot))}${s.substring(dot)}';
}

/// `1234567` -> `12,34,567`: the last three digits, then pairs.
String _groupIndian(String digits) {
  if (digits.length <= 3) return digits;
  final pieces = <String>[digits.substring(digits.length - 3)];
  var r = digits.substring(0, digits.length - 3);
  while (r.length > 2) {
    pieces.add(r.substring(r.length - 2));
    r = r.substring(0, r.length - 2);
  }
  if (r.isNotEmpty) pieces.add(r);
  return pieces.reversed.join(',');
}

bool _hasDecimals(num v) {
  if (v is int) return false;
  return (v - v.truncate()).abs() > 1e-9;
}

/// Format an amount like `₹1,23,456.00`. Pass [withSymbol] = false for the
/// number-only variant.
String formatCurrency(num value, {bool withSymbol = true}) {
  final n = formatIndianNumber(value);
  return withSymbol ? '₹$n' : n;
}

/// A time the server stored (payment.paydate and friends are kept in UTC with
/// no zone mark) as local time. A plain date ("2026-11-05") is already a
/// local date and comes back as is. Without this a receipt taken between
/// midnight and 05:30 India time reads as the previous day.
DateTime? serverTimeToLocal(dynamic v) {
  final s = (v?.toString() ?? '').trim();
  if (s.isEmpty) return null;
  final hasTime = s.contains('T') || s.contains(' ');
  if (!hasTime) return DateTime.tryParse(s);
  final zoned = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s);
  return DateTime.tryParse(zoned ? s : '${s.replaceFirst(' ', 'T')}Z')?.toLocal();
}
