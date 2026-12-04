import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/auth/first_setup_screen.dart';
import 'package:school_admin/screens/auth/register_screen.dart';

/// The first launch on a new database (user, 2026-11-25): single school or
/// trust first; a single school is asked no trust; the school's own steps
/// follow in first-setup mode.
void main() {
  Future<void> open(WidgetTester t, {Size size = const Size(1366, 768)}) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => const MaterialApp(home: FirstSetupScreen()),
    ));
    await t.pump(const Duration(milliseconds: 300));
  }

  for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
    testWidgets('the choice lays out at ${size.width.toInt()}x${size.height.toInt()}', (t) async {
      await open(t, size: size);
      expect(t.takeException(), isNull);
      expect(find.text('A single school'), findsOneWidget);
      expect(find.text('A trust with several schools'), findsOneWidget);
      // the trust form, opened
      await t.tap(find.byKey(const ValueKey('first-setup-TRUST')));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('nothing is chosen yet: Continue waits', (t) async {
    await open(t);
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('first-setup-continue'))).onPressed, isNull);
  });

  testWidgets('a single school: no trust asked, but its own Super Admin login, then the school\'s steps', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('first-setup-SCHOOL')));
    await t.pump();
    expect(find.byKey(const ValueKey('first-setup-trust')), findsNothing, reason: 'no trust name for a single school');
    expect(find.text('The Super Admin login'), findsOneWidget, reason: 'asked for a single school too');
    await t.tap(find.byKey(const ValueKey('first-setup-continue')));
    await t.pump();
    expect(find.text('Enter the Super Admin username.'), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
    await t.enterText(find.byKey(const ValueKey('first-setup-office-name')), 'SUPERADMIN');
    await t.enterText(find.byKey(const ValueKey('first-setup-office-mobile')), '9840099999');
    await t.enterText(find.byKey(const ValueKey('first-setup-office-email')), 'super@school.org');
    await t.enterText(find.byKey(const ValueKey('first-setup-password')), 'SUPERADMIN');
    await t.enterText(find.byKey(const ValueKey('first-setup-confirm')), 'SUPERADMIN');
    await t.tap(find.byKey(const ValueKey('first-setup-continue')));
    await t.pumpAndSettle();
    final reg = t.widget<RegisterScreen>(find.byType(RegisterScreen));
    expect(reg.firstSetup?.mode, 'SCHOOL');
    expect(reg.firstSetup?.trustName, isNull);
    expect(reg.firstSetup?.office, {'name': 'SUPERADMIN', 'email': 'super@school.org', 'mobile': '9840099999', 'password': 'SUPERADMIN'});
    expect(find.text('SINGLE SCHOOL'), findsOneWidget, reason: 'the chip above the steps');
    expect(find.text('Finish Setup'), findsNothing, reason: 'the button is on the last step');
    // back to the choice
    await t.tap(find.byKey(const ValueKey('first-setup-back')));
    await t.pumpAndSettle();
    expect(find.text('A single school'), findsOneWidget);
  });

  testWidgets('a trust: its name and the office login are needed first', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('first-setup-TRUST')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('first-setup-continue')));
    await t.pump();
    expect(find.text('Enter the trust name.'), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
    await t.enterText(find.byKey(const ValueKey('first-setup-trust')), 'SRI DEMO EDUCATIONAL TRUST');
    await t.enterText(find.byKey(const ValueKey('first-setup-office-name')), 'OFFICE');
    await t.enterText(find.byKey(const ValueKey('first-setup-office-mobile')), '98400-99999xx');
    await t.enterText(find.byKey(const ValueKey('first-setup-office-email')), 'office@trust.org');
    await t.enterText(find.byKey(const ValueKey('first-setup-password')), 'Office#2026');
    await t.enterText(find.byKey(const ValueKey('first-setup-confirm')), 'Office#2027');
    await t.tap(find.byKey(const ValueKey('first-setup-continue')));
    await t.pump();
    expect(find.text('The passwords do not match.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('first-setup-confirm')), 'Office#2026');
    await t.tap(find.byKey(const ValueKey('first-setup-continue')));
    await t.pumpAndSettle();
    final info = t.widget<RegisterScreen>(find.byType(RegisterScreen)).firstSetup!;
    expect(info.isTrust, isTrue);
    expect(info.trustName, 'SRI DEMO EDUCATIONAL TRUST');
    expect(info.office, {'name': 'OFFICE', 'email': 'office@trust.org', 'mobile': '9840099999', 'password': 'Office#2026'},
        reason: 'the mobile keeps its 10 digits only');
  });
}
