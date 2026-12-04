import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/services/admission_service.dart';

// user, 2026-12-02: "for new admission students demands should automatically
// create (regular fees)" -- the save message of Fast Admission / Section
// Allocation says what the placed students got.
void main() {
  test('fees created: how many, ready to collect, optional ones by hand', () {
    final s = AdmissionService.placedFeesNote(placed: 2, fees: 6, known: true);
    expect(s, contains('6 regular fee demands are ready to collect'));
    expect(s, contains('Optional fees'));
    expect(AdmissionService.placedFeesNote(placed: 1, fees: 1, known: true), startsWith('1 regular fee demand is ready'));
  });

  test('none set for the section: says where to set them', () {
    final s = AdmissionService.placedFeesNote(placed: 1, fees: 0, known: true);
    expect(s, startsWith('The student got no regular fees'));
    expect(s, contains('Section Fee Demand'));
  });

  test('an older server that creates none: the old advice', () {
    final s = AdmissionService.placedFeesNote(placed: 3, fees: 0, known: false);
    expect(s, startsWith('The 3 students got no fee demand'));
    expect(s, contains('Fee Definition'));
  });
}
