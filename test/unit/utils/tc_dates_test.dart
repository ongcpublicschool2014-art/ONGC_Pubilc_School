import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/tc_dates.dart';

/// TCs are counted as the DCB Statement counts them (user, 2026-12-14: the
/// Class Strength showed 94 TC students where there are 113).
void main() {
  final start = DateTime(2026, 4, 1);
  const label = '2026-2027';

  Map<String, dynamic> tc(int id, String adm,
          {String? no = '001', String? date = '2026-06-10', int status = 3, String yr = label}) =>
      {'tc_id': id, 'stuadmno': adm, 'tcno': no, 'tcdate': date, 'status': status, 'yrlabel': yr};

  test('a TC without a TC No. still counts', () {
    final m = tcCountDates([tc(1, '6111', no: null)], yearStart: start, yearLabel: label);
    expect(m, {'6111': DateTime(2026, 6, 10)});
  });

  test('dated before the year but entered under it -> counts from the first day', () {
    final m = tcCountDates([tc(1, '6190', date: '2026-03-31')], yearStart: start, yearLabel: label);
    expect(m['6190'], DateTime(2026, 4, 1));
  });

  test('dated before the year under an older year -> keeps its date', () {
    final m = tcCountDates([tc(1, '5000', date: '2026-03-20', yr: '2025-2026')], yearStart: start, yearLabel: label);
    expect(m['5000'], DateTime(2026, 3, 20));
  });

  test('the latest row decides: a re-activation (status 1) cancels the TC', () {
    final m = tcCountDates([tc(1, '7000'), tc(2, '7000', no: null, status: 1)], yearStart: start, yearLabel: label);
    expect(m, isEmpty);
  });

  test('a TC again after a re-activation counts', () {
    final m = tcCountDates([
      tc(1, '7000'),
      tc(2, '7000', no: null, status: 1),
      tc(3, '7000', no: '020', date: '2026-09-01'),
    ], yearStart: start, yearLabel: label);
    expect(m, {'7000': DateTime(2026, 9, 1)});
  });

  test('admission nos. match regardless of case and spaces; no date -> null', () {
    final m = tcCountDates([tc(1, ' ab12 ', date: null)], yearStart: start, yearLabel: label);
    expect(m.containsKey('AB12'), isTrue);
    expect(m['AB12'], isNull);
  });

  group('counts once approved (user: "when tc is approved count should change everywhere")', () {
    Map<String, dynamic> row(String adm, Map<String, dynamic>? cert) => {'stuadmno': adm, 'cert': cert};

    test('approved, not cancelled -> approved; not approved / cancelled / no certificate -> not', () {
      final s = approvedTcAdmnos([
        row(' 6190 ', {'approval': 1, 'cancelled': 0}),
        row('5823', null), // TC Entry only
        row('6000', {'approval': 0, 'cancelled': 0}),
        row('6001', {'approval': 1, 'cancelled': 1}),
      ]);
      expect(s, {'6190'});
    });

    test('a TC counts when the student left or the certificate is approved', () {
      expect(tcCounts(onRolls: false, approved: false), isTrue); // printed / loaded as left
      expect(tcCounts(onRolls: true, approved: true), isTrue); // approved, not printed
      expect(tcCounts(onRolls: true, approved: false), isFalse); // TC Entry only
    });
  });
}
