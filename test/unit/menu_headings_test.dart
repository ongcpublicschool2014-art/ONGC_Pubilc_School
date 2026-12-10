import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/app_menu.dart';

/// Sidebar headings (user, 2026-12-09: "group the menus"): every section sits
/// under exactly one heading, and the headings come in a fixed order.
void main() {
  final sections = {for (final i in kAppNavItems) i.section};

  test('every menu section is under exactly one heading', () {
    for (final s in sections) {
      final holders = [for (final g in kMenuGroups) if (g.$2.contains(s)) g.$1];
      expect(holders.length, 1, reason: '$s is under $holders');
    }
  });

  test('headings list only sections that exist', () {
    for (final g in kMenuGroups) {
      for (final s in g.$2) {
        expect(sections.contains(s), isTrue, reason: '${g.$1} lists unknown section $s');
      }
    }
  });

  test('sidebar order: Dashboard, Students, Accounts, Staff & Transport, Administration', () {
    final ordered = sections.toList()..sort((a, b) => menuSectionRank(a).compareTo(menuSectionRank(b)));
    expect(ordered, [
      'MAIN MENU',
      'ADMISSION', 'STUDENTS', 'ATTENDANCE', 'TC',
      'FEES', 'REPORTS', 'BANKING',
      'STAFF', 'TRANSPORT',
      'SETUP', 'GENERAL',
    ]);
    expect(kMenuGroups.map((g) => g.$1).toList(), ['', 'Students', 'Accounts', 'Staff & Transport', 'Administration']);
  });

  test('an unknown section goes last', () {
    expect(menuGroupOf('SOMETHING NEW'), kMenuGroups.length);
    expect(menuSectionRank('SOMETHING NEW') > menuSectionRank('GENERAL'), isTrue);
  });
}
