import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/admin/next_year_card.dart';

// user, 2026-12-03: "year label not changing when date changed" -- Year End's
// Create the Next Academic Year card shows the year the picked dates make and
// says why dates outside the next year cannot be created.
void main() {
  String? problem(DateTime s, DateTime e) =>
      nextYearDateProblem(expected: '2027-2028', current: '2026-2027', start: s, end: e);

  test('the label follows the dates', () {
    expect(nextYearLabel(DateTime(2027, 6, 1), DateTime(2028, 5, 31)), '2027-2028');
    expect(nextYearLabel(DateTime(2028, 1, 1), DateTime(2029, 1, 31)), '2028-2029');
  });

  test('June to May of the next year is fine', () {
    expect(problem(DateTime(2027, 6, 1), DateTime(2028, 5, 31)), isNull);
    expect(problem(DateTime(2027, 4, 1), DateTime(2028, 3, 31)), isNull);
  });

  test('dates that make another year: says which year is needed', () {
    final p = problem(DateTime(2028, 1, 1), DateTime(2029, 1, 31));
    expect(p, contains('These dates make 2028-2029'));
    expect(p, contains('Year End needs 2027-2028'));
    expect(p, contains('Start Date in 2027 and an End Date in 2028'));
  });

  test('end before start, or not about a year long', () {
    expect(problem(DateTime(2027, 6, 1), DateTime(2027, 5, 1)), 'The End Date must be after the Start Date.');
    expect(problem(DateTime(2027, 12, 1), DateTime(2028, 2, 28)), contains('about twelve months'));
  });
}
