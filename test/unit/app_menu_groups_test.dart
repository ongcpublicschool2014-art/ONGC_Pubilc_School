import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/app_menu.dart';

/// Reports sit in their own modules (user, 2026-12-14: "move reports to their
/// own modules"), in one 'Reports' group at the end of each module's menu
/// ("group reports inside their menu"): the fee reports in Fees, with the
/// kinds as captions (subGroup, user 2026-11-23: "in reports under grouped by
/// submenu"), Admission Register in Admission, Attendance Report in
/// Attendance, TC Report in TC. Group and caption are display only: every
/// report keeps its own label (the Roles & Access key).
void main() {
  const feeReports = {
    'Daily Collection', 'Receiptwise Report', 'Receiptwise Abstract', 'Datewise Abstract', 'Division Summary',
    'Student Ledger', 'Consolidated Status', 'Consolidated Summary',
    'Pending Payment', 'Pending Details', 'Pending Fee Report', 'Fee Matrix', 'DCB Register', 'DCB Statement',
    'Advance Reconciliation Report', 'Advance Register',
  };
  const otherReports = {'Admission Register': 'ADMISSION', 'Attendance Report': 'ATTENDANCE', 'TC Report': 'TC'};
  AppNavItem item(String label) => kAppNavItems.firstWhere((i) => i.label == label);

  test('no Reports section any more', () {
    expect(kAppNavItems.where((i) => i.section == 'REPORTS'), isEmpty);
    expect(kSectionMeta.containsKey('REPORTS'), isFalse);
  });

  test('every report is in its own module, in its Reports group, none lost or renamed', () {
    for (final r in feeReports) {
      expect((item(r).section, item(r).group), ('FEES', 'Reports'), reason: r);
    }
    otherReports.forEach((r, section) => expect((item(r).section, item(r).group), (section, 'Reports'), reason: r));
    expect(kAppNavItems.where((i) => i.group == 'Reports').map((i) => i.label).toSet(), {...feeReports, ...otherReports.keys});
  });

  test('every group has an icon', () {
    for (final i in kAppNavItems.where((i) => i.group != null)) {
      expect(kNavGroupIcons.containsKey(i.group), isTrue, reason: '${i.label} -> ${i.group}');
    }
  });

  test('the Reports group is last in each module', () {
    for (final section in {'FEES', ...otherReports.values}) {
      final items = kAppNavItems.where((i) => i.section == section).toList();
      final first = items.indexWhere((i) => i.group == 'Reports');
      expect(items.skip(first).every((i) => i.group == 'Reports'), isTrue, reason: '$section: a work menu after the reports');
    }
  });

  test('fee report captions in order, each one together', () {
    final order = <String>[];
    for (final r in kAppNavItems.where((i) => i.section == 'FEES' && i.group == 'Reports')) {
      expect(r.subGroup, isNotNull, reason: r.label);
      if (order.isEmpty || order.last != r.subGroup) {
        expect(order.contains(r.subGroup), isFalse, reason: '${r.subGroup} is split: ${r.label}');
        order.add(r.subGroup!);
      }
    }
    expect(order, ['Collection', 'Student-wise', 'Pending & DCB', 'Advance']);
  });
}
