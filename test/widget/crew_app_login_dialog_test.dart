import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/crew_app_login_dialog.dart';

/// Crew App Login (Transport Staff): set / reset the crew app password and
/// remove or allow a phone. The server functions are faked.
void main() {
  late Map<String, dynamic> access;
  late List<Map<String, dynamic>> passwordCalls;
  late List<(int, bool)> deviceCalls;
  String? refuse;

  Map<String, dynamic> phone(int id, {bool active = true}) => {
        'app_device_id': id, 'platform': 'ANDROID', 'model': 'Redmi 12', 'app_version': '1.0.0',
        'is_active': active, 'last_seen_at': '2026-11-30T09:15:00+05:30', 'revoked_at': active ? null : '2026-11-30T10:00:00+05:30',
        'sessions': active ? 1 : 0,
      };

  Future<void> open(WidgetTester t, {Map<String, dynamic>? start}) async {
    access = start ??
        {'staff_id': 7, 'mobile': '9876500001', 'has_password': false, 'must_change': true, 'locked_until': null,
         'last_login_at': null, 'same_mobile': <String>[], 'devices': <Map<String, dynamic>>[]};
    passwordCalls = [];
    deviceCalls = [];
    refuse = null;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.reset);
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: CrewAppLoginDialog(
            staff: const {'staff_id': 7, 'full_name': 'Murugan', 'mobile': '9876500001'},
            load: (id) async => Map<String, dynamic>.from(access),
            setPassword: (row) async {
              passwordCalls.add(row);
              if (refuse != null) throw Exception('PostgrestException(message: $refuse, code: P0001, details: null)');
              access = {...access, 'has_password': true, 'must_change': row['must_change']};
              return Map<String, dynamic>.from(access);
            },
            setDevice: (id, active) async {
              deviceCalls.add((id, active));
              access = {
                ...access,
                'devices': [
                  for (final d in access['devices'] as List)
                    if ((d as Map)['app_device_id'] == id) phone(id, active: active) else d,
                ],
              };
              return Map<String, dynamic>.from(access);
            },
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('no password yet: sets one, asking them to choose their own by default', (t) async {
    await open(t);
    expect(find.text('NO PASSWORD'), findsOneWidget);
    expect(find.text('Not signed in to the crew app yet.'), findsOneWidget);
    expect(find.text('No phone has signed in yet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('cal-sign-out')), findsNothing, reason: 'nothing to sign out before a password exists');

    await t.enterText(find.byKey(const ValueKey('cal-password')), 'bus123');
    await t.tap(find.byKey(const ValueKey('cal-set')));
    await t.pumpAndSettle();
    expect(passwordCalls.single, {'staff_id': 7, 'password': 'bus123', 'must_change': true, 'sign_out': false});
    expect(find.text('PASSWORD SET'), findsOneWidget);
    expect(find.text('WILL CHOOSE THEIR OWN'), findsOneWidget);
    expect(find.text('Reset Password'), findsOneWidget);
  });

  testWidgets('a short password is stopped here; a server refusal is shown in the dialog', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('cal-password')), 'abc');
    await t.tap(find.byKey(const ValueKey('cal-set')));
    await t.pump();
    expect(passwordCalls, isEmpty);
    expect(find.byKey(const ValueKey('cal-error')), findsOneWidget);

    refuse = 'Murugan has the same mobile number as Ravi. Each person needs their own number to sign in to the crew app.';
    await t.enterText(find.byKey(const ValueKey('cal-password')), 'bus12345');
    await t.tap(find.byKey(const ValueKey('cal-set')));
    await t.pumpAndSettle();
    expect(find.textContaining('same mobile number as Ravi'), findsOneWidget);
  });

  testWidgets('reset: keeps their own choice when unticked and signs their phones out when asked', (t) async {
    await open(t, start: {
      'staff_id': 7, 'mobile': '9876500001', 'has_password': true, 'must_change': false, 'locked_until': '2099-01-01T10:00:00Z',
      'last_login_at': '2026-11-30T09:00:00+05:30', 'same_mobile': ['Ravi'], 'devices': [phone(31)],
    });
    expect(find.textContaining('LOCKED TILL'), findsOneWidget);
    expect(find.byKey(const ValueKey('cal-same-mobile')), findsOneWidget);
    expect(find.textContaining('Last signed in 30-11-2026'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('cal-must-change')));
    await t.tap(find.byKey(const ValueKey('cal-sign-out')));
    await t.enterText(find.byKey(const ValueKey('cal-password')), 'newpass1');
    await t.tap(find.byKey(const ValueKey('cal-set')));
    await t.pumpAndSettle();
    expect(passwordCalls.single, {'staff_id': 7, 'password': 'newpass1', 'must_change': false, 'sign_out': true});
  });

  testWidgets('a phone is removed and allowed again', (t) async {
    await open(t, start: {
      'staff_id': 7, 'mobile': '9876500001', 'has_password': true, 'must_change': false, 'locked_until': null,
      'last_login_at': null, 'same_mobile': <String>[], 'devices': [phone(31)],
    });
    expect(find.text('Redmi 12 · ANDROID'), findsOneWidget);
    expect(find.text('ALLOWED'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('cal-device-remove-31')));
    await t.pumpAndSettle();
    expect(deviceCalls.single, (31, false));
    expect(find.text('REMOVED'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('cal-device-allow-31')));
    await t.pumpAndSettle();
    expect(deviceCalls.last, (31, true));
    expect(find.text('ALLOWED'), findsOneWidget);
  });
}
