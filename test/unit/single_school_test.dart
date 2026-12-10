import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/superadmin/super_admin_dashboard.dart';

/// user, 2026-12-01: "for single instiution don't required trust" -- first
/// setup's "A single school" sets public.trust.single_school. Then: "this
/// test db have trust setup but on superadmin only one instituion option" --
/// a trust named as its one school is still a trust.
void main() {
  test('set up as a single school, with its one school', () {
    expect(isSingleSchool(true, 1), isTrue);
  });

  test('a trust, even with one school named as the trust', () {
    expect(isSingleSchool(false, 1), isFalse, reason: 'the test database: trust DEMO SCHOOL, school DEMO SCHOOL');
    expect(isSingleSchool(true, 2), isFalse, reason: 'a second school makes it a trust');
    expect(isSingleSchool(true, 0), isFalse);
  });
}
