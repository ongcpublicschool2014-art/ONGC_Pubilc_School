import 'package:flutter/services.dart';

/// An amount box's typing rule: up to 8 digits and 2 decimals
/// (₹9,99,99,999.99 at most).
///
/// Fee amounts are kept as NUMERIC(10,2) or wider (misc collections
/// NUMERIC(12,2)), so a longer number could only be refused by the database at
/// save time — the counter saw "Could not save the collection. Something went
/// wrong" for a mistyped 1000000000000000000.
///
/// A key that would break the rule is ignored. Deleting is always allowed, so
/// a box that already holds a longer number can still be corrected.
class AmountInputFormatter extends TextInputFormatter {
  const AmountInputFormatter();

  static final _ok = RegExp(r'^\d{0,8}(\.\d{0,2})?$');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (_ok.hasMatch(newValue.text)) return newValue;
    if (newValue.text.length < oldValue.text.length) return newValue;
    return oldValue;
  }
}
