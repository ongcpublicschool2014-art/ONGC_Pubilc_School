import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/services/tc_service.dart';

/// The dashboard's Total Students leaves out a student once their TC is
/// APPROVED, before it is printed (user, 2026-12-14). Rows are shaped like
/// tc_certificate_list's: {stu_id, stuclass, student, cert, tc, ...}.
Map<String, dynamic> row(int id, String cls,
        {Map<String, dynamic>? cert, int active = 1, int pre = 0}) =>
    {
      'stu_id': id,
      'stuclass': cls,
      'student': {'stu_id': id, 'stuclass': cls, 'activestatus': active, 'preadmission': pre},
      'cert': cert,
    };

void main() {
  test('approved, not cancelled, still active -> counted out', () {
    final m = TcService.approvedStillOnRolls([
      row(1, 'I A ', cert: {'approval': 1, 'cancelled': 0, 'printcount': 0}),
    ]);
    expect(m, {1: 'I A'});
  });

  test('not approved yet, cancelled, or no certificate -> still counted', () {
    final m = TcService.approvedStillOnRolls([
      row(1, 'I A', cert: {'approval': 0, 'cancelled': 0}),
      row(2, 'I A', cert: {'approval': 1, 'cancelled': 1}),
      row(3, 'I A'),
    ]);
    expect(m, isEmpty);
  });

  test('already printed (student left) or a pre-admission -> not taken off twice', () {
    final m = TcService.approvedStillOnRolls([
      row(1, 'I A', cert: {'approval': 1, 'cancelled': 0, 'printcount': 1}, active: 2),
      row(2, 'LKG A', cert: {'approval': 1, 'cancelled': 0}, pre: 1),
    ]);
    expect(m, isEmpty);
  });

  test('numbers sent as text are read too', () {
    final m = TcService.approvedStillOnRolls([
      {
        'stu_id': '7',
        'stuclass': 'II B',
        'student': {'activestatus': '1', 'preadmission': '0'},
        'cert': {'approval': '1', 'cancelled': '0'},
      },
    ]);
    expect(m, {7: 'II B'});
  });
}
