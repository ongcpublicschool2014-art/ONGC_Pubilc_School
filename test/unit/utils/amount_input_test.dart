import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/amount_input.dart';

TextEditingValue _v(String t) => TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));

void main() {
  const f = AmountInputFormatter();
  String type(String from, String to) => f.formatEditUpdate(_v(from), _v(to)).text;

  test('takes amounts up to 8 digits and 2 decimals', () {
    expect(type('', '5'), '5');
    expect(type('9999999', '99999999'), '99999999');
    expect(type('99999999', '99999999.'), '99999999.');
    expect(type('99999999.9', '99999999.99'), '99999999.99');
    expect(type('', '.5'), '.5');
  });

  test('ignores a key that would break the rule', () {
    expect(type('99999999', '999999999'), '99999999'); // 9th digit
    expect(type('12.34', '12.345'), '12.34'); // 3rd decimal
    expect(type('12', '12a'), '12');
    expect(type('12.3', '12.3.'), '12.3');
    expect(type('', '1000000000000000000'), ''); // pasted
  });

  test('a box already too long can still be corrected by deleting', () {
    expect(type('1000000000000000000', '100000000000000000'), '100000000000000000');
  });
}
