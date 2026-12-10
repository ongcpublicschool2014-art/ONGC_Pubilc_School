import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/auth/register_screen.dart';
import 'package:school_admin/services/supabase_service.dart';

/// The school's steps (RegisterScreen), redesigned 2026-11-25 (user: "redesign
/// it"): the step list with the school at a glance on the left, the step's
/// card on the right; the licence code first; four steps (three when editing).
void main() {
  /// At the real window size (ScreenUtil reads the view, not the surface).
  Future<void> open(WidgetTester t, {Size size = const Size(1366, 768), RegisterScreen? screen}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(home: Scaffold(body: screen ?? const RegisterScreen(firstSetup: FirstSetupInfo(mode: 'SCHOOL')))),
    ));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> type(WidgetTester t, String key, String text) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.enterText(f, text);
    await t.pump();
  }

  Future<void> tap(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// Picks [name] in the authorized person's Designation dropdown.
  Future<void> pickDesignation(WidgetTester t, String name) async {
    await tap(t, 'register-designation');
    await t.tap(find.text(name).last);
    await t.pumpAndSettle();
  }

  /// Step 1 filled in, with the licence checked by a fake server.
  Future<void> fillSchool(WidgetTester t) async {
    SupabaseService.debugVerifyLicenseKey = (k) async => k == 'FITTEST-1'
        ? {'valid': true, 'message': 'Activation code verified'}
        : {'valid': false, 'message': 'Activation code not recognised'};
    addTearDown(() => SupabaseService.debugVerifyLicenseKey = null);
    await type(t, 'register-licence-code', 'FITTEST-1');
    await tap(t, 'register-licence-check');
    await type(t, 'register-name', 'DEMO SCHOOL');
    await type(t, 'register-short', 'DEMO');
    await type(t, 'register-code', 'DEMO01');
    await type(t, 'register-email', 'office@demo.edu.in');
    await type(t, 'register-mobile', '9840011001');
    // required since 2026-12-01 ("authorised and designation mandatory")
    await type(t, 'register-authorized', 'R. KUMAR');
    await pickDesignation(t, 'Correspondent');
  }

  for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
    testWidgets('lays out at ${size.width.toInt()}: the steps, the licence first, at a glance', (t) async {
      await open(t, size: size);
      expect(t.takeException(), isNull);
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('register-step-$i')), findsOneWidget);
      }
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('register-licence')), findsOneWidget);
      expect(find.byKey(const ValueKey('register-glance')), findsOneWidget);
      expect(find.text('A single school'), findsOneWidget, reason: 'at a glance: how it is set up');
      expect(find.text('Institution Type'), findsNothing, reason: 'FIT School is for schools: not asked');
      expect(find.byKey(const ValueKey('register-finish')), findsNothing);
    });
  }

  testWidgets('narrow: dots on top instead of the step list', (t) async {
    await open(t, size: const Size(900, 700));
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('register-dot-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('register-step-0')), findsNothing);
  });

  testWidgets('Next waits for the licence to be checked; a wrong code says so', (t) async {
    await open(t);
    SupabaseService.debugVerifyLicenseKey = (k) async => {'valid': false, 'message': 'Activation code not recognised'};
    addTearDown(() => SupabaseService.debugVerifyLicenseKey = null);
    await tap(t, 'register-next');
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(find.text('Enter the licence code'), findsOneWidget);
    await type(t, 'register-licence-code', 'WRONG');
    await tap(t, 'register-licence-check');
    expect(find.text('Activation code not recognised'), findsOneWidget);
    expect(find.text('Not valid'), findsOneWidget, reason: 'at a glance');
    // later steps cannot be opened from the list yet
    expect(t.widget<InkWell>(find.byKey(const ValueKey('register-step-2'))).onTap, isNull);
  });

  testWidgets('Check Code with the box empty: one message, nothing marked not valid', (t) async {
    await open(t);
    var asked = false;
    SupabaseService.debugVerifyLicenseKey = (k) async {
      asked = true;
      return {'valid': true};
    };
    addTearDown(() => SupabaseService.debugVerifyLicenseKey = null);
    await tap(t, 'register-licence-check');
    expect(asked, isFalse, reason: 'nothing to check');
    expect(find.text('Enter the licence code'), findsOneWidget);
    expect(find.textContaining('activation code'), findsNothing, reason: 'no second message');
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(find.text('Not valid'), findsNothing);
    // a right code clears the field's message
    await type(t, 'register-licence-code', 'FITTEST-1');
    await tap(t, 'register-licence-check');
    expect(find.text('Enter the licence code'), findsNothing);
    expect(find.text('Check the licence code before going on'), findsNothing);
    expect(find.text('Verified'), findsWidgets);
  });

  testWidgets('the short name names the year\'s data: letters and digits, up to 12', (t) async {
    await open(t);
    await type(t, 'register-short', 'ONGC School');
    expect(find.text('Letters and digits only, starting with a letter (no spaces)'), findsOneWidget);
    await type(t, 'register-short', 'ONGC');
    expect(find.text('Letters and digits only, starting with a letter (no spaces)'), findsNothing);
  });

  testWidgets('a whole first setup walks through the four steps to Finish Setup', (t) async {
    await open(t);
    await fillSchool(t);
    expect(find.text('Verified'), findsWidgets, reason: 'the button and at a glance');
    expect(find.text('DEMO SCHOOL'), findsWidgets, reason: 'at a glance follows the name');
    await tap(t, 'register-next');
    expect(find.text('Step 2 of 4'), findsOneWidget);
    expect(t.widget<TextFormField>(find.byKey(const ValueKey('register-country'))).controller!.text, 'India', reason: 'a new school starts in India');
    await tap(t, 'register-next');
    expect(find.text('Step 2 of 4'), findsOneWidget, reason: 'address line 1 and PIN code are needed');
    await type(t, 'register-address1', 'MAIN ROAD');
    await type(t, 'register-pin', '605001');
    await type(t, 'register-city', 'PUDUCHERRY');
    await tap(t, 'register-next');
    // the year is filled in: this academic year, June to May
    expect(find.text('Step 3 of 4'), findsOneWidget);
    final now = DateTime.now();
    final y = now.month >= 4 ? now.year : now.year - 1;
    expect(t.widget<TextFormField>(find.byKey(const ValueKey('register-year-label'))).controller!.text, '$y-${y + 1}');
    expect(find.text('365 days, June $y to May ${y + 1}'), findsOneWidget);
    // user, 2026-12-01: "year label cannot edit" -- it is set from the start date
    final label = t.widget<TextFormField>(find.byKey(const ValueKey('register-year-label')));
    expect(label.enabled, isFalse);
    expect(find.text('Set from the start date'), findsOneWidget);
    await tap(t, 'register-next');
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(find.text('The school\'s Admin signs in on the Institution tab. The Super Admin has its own login, given on the first screen.'), findsOneWidget);
    expect(find.text('Finish Setup'), findsOneWidget);
    // back to the first step from the list, and forward again: all complete
    await tap(t, 'register-step-0');
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(t.widget<InkWell>(find.byKey(const ValueKey('register-step-3'))).onTap, isNotNull, reason: 'steps 1 to 3 are complete');
    await tap(t, 'register-step-3');
    expect(find.text('Step 4 of 4'), findsOneWidget);
    // Finish with the admin login missing: stays, with the messages
    await tap(t, 'register-finish');
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(find.text('Admin name is required'), findsOneWidget);
    // a changed licence code is no longer checked: Finish goes back to step 1
    await tap(t, 'register-step-0');
    await type(t, 'register-licence-code', 'FITTEST-2');
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(t.widget<InkWell>(find.byKey(const ValueKey('register-step-3'))).onTap, isNull);
  });

  testWidgets('editing a school: three steps, code and short name locked, the year read-only, Update School', (t) async {
    await open(
      t,
      screen: const RegisterScreen(editInstitution: {
        'ins_id': 1,
        'insname': 'DEMO SCHOOL',
        'inshortname': 'DEMO',
        'inscode': 'DEMO01',
        'insmail': 'office@demo.edu.in',
        'insmobno': '9840011001',
        'insaddress1': 'MAIN ROAD',
        'inspincode': '605001',
        'insautusername': 'R. KUMAR',
        // a word the list does not have stays as the school's own
        'insdesignation': 'Founder',
        'it_id': 1,
      }),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('register-step-3')), findsNothing, reason: 'no admin login when editing');
    expect(find.byKey(const ValueKey('register-licence')), findsNothing);
    expect(t.widget<TextFormField>(find.byKey(const ValueKey('register-code'))).enabled, isFalse);
    expect(t.widget<TextFormField>(find.byKey(const ValueKey('register-short'))).enabled, isFalse);
    expect(find.descendant(of: find.byKey(const ValueKey('register-designation')), matching: find.text('Founder')), findsOneWidget);
    await tap(t, 'register-step-2');
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(t.widget<TextFormField>(find.byKey(const ValueKey('register-year-label'))).enabled, isFalse);
    expect(find.text('Update School'), findsOneWidget);
  });

  // user, 2026-12-01: "designation drop down", "authorised and designation mandatory"
  testWidgets('step 1 needs the authorized person and a designation picked from the list', (t) async {
    await open(t);
    await t.pumpAndSettle();
    SupabaseService.debugVerifyLicenseKey = (k) async => {'valid': true, 'message': 'Activation code verified'};
    addTearDown(() => SupabaseService.debugVerifyLicenseKey = null);
    await type(t, 'register-licence-code', 'FITTEST-1');
    await tap(t, 'register-licence-check');
    await type(t, 'register-name', 'DEMO SCHOOL');
    await type(t, 'register-short', 'DEMO');
    await type(t, 'register-code', 'DEMO01');
    await type(t, 'register-email', 'office@demo.edu.in');
    await type(t, 'register-mobile', '9840011001');
    expect(find.text('Authorized Person *'), findsOneWidget);
    expect(find.text('Designation *'), findsOneWidget);
    await tap(t, 'register-next');
    expect(find.text('Step 1 of 4'), findsOneWidget, reason: 'neither given');
    expect(find.text('Authorized person is required'), findsOneWidget);
    expect(find.text('Select a designation'), findsOneWidget);
    await type(t, 'register-authorized', 'R. KUMAR');
    await tap(t, 'register-designation');
    for (final d in ['Correspondent', 'Chairman', 'Secretary', 'Managing Trustee', 'Principal']) {
      expect(find.text(d), findsWidgets);
    }
    await t.tap(find.text('Secretary').last);
    await t.pumpAndSettle();
    await tap(t, 'register-next');
    expect(find.text('Step 2 of 4'), findsOneWidget);
  });

  // user, 2026-12-01: "Could not send request" on a new project (no Edge
  // Functions there yet): the details are handed over to email instead
  testWidgets('Ask FIT School: when the request cannot go, the details to email or copy', (t) async {
    await open(t);
    await t.pumpAndSettle();
    await type(t, 'register-name', 'TBS');
    await type(t, 'register-code', '123');
    await type(t, 'register-email', 'tbs@gmail.com');
    await type(t, 'register-mobile', '8838098176');
    await type(t, 'register-authorized', 'Santhosh');
    await pickDesignation(t, 'Correspondent');
    await tap(t, 'register-licence-request');
    expect(find.byKey(const ValueKey('register-ask-office')), findsOneWidget);
    expect(find.textContaining('Contact: Santhosh (Correspondent)'), findsOneWidget);
    expect(find.textContaining('Mobile: 8838098176'), findsOneWidget);
    expect(find.byKey(const ValueKey('register-ask-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('register-ask-copy')), findsOneWidget);
    expect(find.textContaining('Could not send request'), findsNothing);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('register-ask-office')), findsNothing);
  });
}
