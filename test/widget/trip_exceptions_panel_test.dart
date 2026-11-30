import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/trip_exceptions_panel.dart';

// Today is Friday 27-11-2026. Three students travel: Asha (both ways), Bala
// (pickup only) and Chitra (both ways, on another route), and Chitra's
// parents take her home today (one exception, on the drop trip KLM-D).
void main() {
  late List<Map<String, dynamic>> rows;
  late List<String> loads;
  late List<List<Map<String, dynamic>>> sent;
  late List<(String, int)> removed;
  String? refuse;

  const students = [
    {'enrollment_id': 1, 'stuadmno': 'A101', 'stuname': 'Asha', 'stuclass': 'V A', 'route_id': 7, 'route_code': 'R1', 'service_type': 'BOTH'},
    {'enrollment_id': 2, 'stuadmno': 'A102', 'stuname': 'Bala', 'stuclass': 'V A', 'route_id': 7, 'route_code': 'R1', 'service_type': 'PICKUP'},
    {'enrollment_id': 3, 'stuadmno': 'A103', 'stuname': 'Chitra', 'stuclass': 'VI B', 'route_id': 8, 'route_code': 'R2', 'service_type': 'BOTH'},
  ];

  Map<String, dynamic> chitra({List<Map<String, dynamic>>? trips}) => {
        'exception_id': 50, 'enrollment_id': 3, 'stuadmno': 'A103', 'stuname': 'Chitra', 'stuclass': 'VI B', 'route_code': 'R2',
        'service_type': 'BOTH', 'direction': 'DROP', 'reason': 'PARENT_PICKUP', 'remarks': 'Grandfather comes',
        'updated_at': '2026-11-27T08:00:00+00:00', 'exception_date': '2026-11-27',
        'trips': trips ??
            [
              {'trip_id': 9, 'schedule_code': 'KLM-D', 'vehicle_code': 'VAN-2', 'direction': 'DROP', 'trip_status': 'SCHEDULED',
               'status': 'PARENT_PICKUP', 'mark_method': null},
            ],
      };

  Future<void> open(WidgetTester t, {List<Map<String, dynamic>>? start}) async {
    rows = start ?? [chitra()];
    loads = [];
    sent = [];
    removed = [];
    refuse = null;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.reset);
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: TripExceptionsPanel(
            today: DateTime(2026, 11, 27, 10, 30),
            load: (date) async {
              loads.add(date);
              return {
                'exception_date': date,
                'editable': date.compareTo('2026-11-27') >= 0,
                'exceptions': [
                  for (final r in rows)
                    if (r['exception_date'] == date) Map<String, dynamic>.from(r),
                ],
                'students': students,
              };
            },
            save: (date, list) async {
              // as the server's own refusal reaches the app (RAISE EXCEPTION, P0001)
              if (refuse != null) throw Exception('PostgrestException(message: $refuse, code: P0001, details: null)');
              sent.add(list);
              return {'saved': list.length, 'riders': 3};
            },
            remove: (date, id) async {
              removed.add((date, id));
              rows.removeWhere((r) => r['exception_id'] == id);
              return 1;
            },
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  ElevatedButton save(WidgetTester t) => t.widget<ElevatedButton>(find.byKey(const ValueKey('te-save')));

  testWidgets('the day\'s exceptions are listed with how the day\'s trips show them', (t) async {
    await open(t);
    expect(t.takeException(), isNull);
    expect(loads, ['2026-11-27']);
    expect(find.text('Chitra'), findsOneWidget);
    expect(find.text('PARENT PICKUP'), findsOneWidget); // the reason chip
    expect(find.text('Grandfather comes'), findsOneWidget);
    expect(find.text('KLM-D · Drop: Parent pickup'), findsOneWidget);
    expect(find.text('1 exception · 1 parent pickup'), findsOneWidget);
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('te-add'))).onPressed, isNotNull);
  });

  testWidgets('Add Exceptions: several students at once, the same way and reason', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-add')));
    await t.pumpAndSettle();
    expect(find.text('Add Exceptions'), findsOneWidget);
    // Chitra already has one today: not chosen again
    expect(t.widget<Checkbox>(find.byKey(const ValueKey('te-pick-3'))).onChanged, isNull);
    expect(find.text('Has one: Drop · Parent pickup'), findsOneWidget);
    expect(save(t).onPressed, isNull);
    expect(find.text('Choose the students who will not travel.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('te-pick-1')));
    await t.tap(find.byKey(const ValueKey('te-pick-2')));
    await t.pump();
    expect(find.text('2 students chosen'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Save 2'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('te-save')));
    await t.pumpAndSettle();
    expect(sent.single, [
      {'enrollment_id': 1, 'direction': 'BOTH', 'reason': 'ABSENT', 'remarks': ''},
      {'enrollment_id': 2, 'direction': 'BOTH', 'reason': 'ABSENT', 'remarks': ''},
    ]);
    expect(find.text('Add Exceptions'), findsNothing);
    expect(find.text('Saved 2 exceptions · 3 trip entries on the day\'s trips updated.'), findsOneWidget);
    expect(loads.length, 2, reason: 'the list is loaded again');
  });

  testWidgets('a one-way student only that way, or both ways', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('te-pick-2'))); // Bala: pickup only
    await t.tap(find.byKey(const ValueKey('te-way-DROP')));
    await t.pump();
    expect(find.text('Bala travels pickup only: choose Both ways, or that way.'), findsOneWidget);
    expect(save(t).onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('te-way-PICKUP')));
    await t.pump();
    expect(save(t).onPressed, isNotNull);
    await t.tap(find.byKey(const ValueKey('te-save')));
    await t.pumpAndSettle();
    expect(sent.single.single['direction'], 'PICKUP');
  });

  testWidgets('Other needs its remarks, sent trimmed', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('te-pick-1')));
    await t.tap(find.byKey(const ValueKey('te-reason-OTHER')));
    await t.pump();
    expect(find.text('Give the remarks: the reason is Other.'), findsOneWidget);
    expect(save(t).onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('te-remarks')), '  Goes by car this week  ');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('te-save')));
    await t.pumpAndSettle();
    expect(sent.single.single, {'enrollment_id': 1, 'direction': 'BOTH', 'reason': 'OTHER', 'remarks': 'Goes by car this week'});
  });

  testWidgets('a route and All shown choose a route\'s students together', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('te-route')));
    await t.pumpAndSettle();
    await t.tap(find.text('R1').last);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('te-pick-3')), findsNothing, reason: 'Chitra is on R2');
    expect(find.text('All shown (2)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('te-pick-all')));
    await t.pump();
    expect(find.text('2 students chosen'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('te-pick-all')));
    await t.pump();
    expect(find.text('0 students chosen'), findsNothing);
    expect(find.text('Choose the students who will not travel.'), findsOneWidget);
  });

  testWidgets('a saved exception changes its way, reason and remarks; its student stays', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-edit-50')));
    await t.pumpAndSettle();
    expect(find.text('Change the Exception'), findsOneWidget);
    expect(find.byKey(const ValueKey('te-pick-list')), findsNothing);
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('te-way-DROP'))).selected, isTrue);
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('te-reason-PARENT_PICKUP'))).selected, isTrue);
    expect(t.widget<TextField>(find.byKey(const ValueKey('te-remarks'))).controller!.text, 'Grandfather comes');
    await t.tap(find.byKey(const ValueKey('te-reason-ABSENT')));
    await t.tap(find.byKey(const ValueKey('te-way-BOTH')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('te-save')));
    await t.pumpAndSettle();
    expect(sent.single, [
      {'exception_id': 50, 'updated_at': '2026-11-27T08:00:00+00:00', 'direction': 'BOTH', 'reason': 'ABSENT', 'remarks': 'Grandfather comes'},
    ]);
  });

  testWidgets('a refusal is shown in the window, which stays open with the choices', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('te-pick-1')));
    await t.pump();
    refuse = 'A101 Asha does not travel by school transport on 27-11-2026.';
    await t.tap(find.byKey(const ValueKey('te-save')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('te-error')), findsOneWidget);
    expect(find.textContaining('does not travel by school transport'), findsOneWidget);
    expect(find.text('Add Exceptions'), findsOneWidget);
    expect(t.widget<Checkbox>(find.byKey(const ValueKey('te-pick-1'))).value, isTrue);
  });

  testWidgets('delete asks first; the trips expect the student again', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('te-delete-50')));
    await t.pumpAndSettle();
    expect(find.text('Delete the exception of Chitra?'), findsOneWidget);
    await t.tap(find.widgetWithText(ElevatedButton, 'Delete'));
    await t.pumpAndSettle();
    expect(removed, [('2026-11-27', 50)]);
    expect(find.text('Deleted. 1 trip entry on the day\'s trips set back to expected.'), findsOneWidget);
    expect(find.text('Chitra'), findsNothing);
    expect(find.text('No exceptions on 27-11-2026'), findsOneWidget);
  });

  testWidgets('a past day is shown only', (t) async {
    await open(t, start: [
      {...chitra(), 'exception_date': '2026-11-26'},
    ]);
    await t.tap(find.byKey(const ValueKey('te-prev')));
    await t.pumpAndSettle();
    expect(loads.last, '2026-11-26');
    expect(find.text('Chitra'), findsOneWidget);
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('te-add'))).onPressed, isNull);
    expect(find.byKey(const ValueKey('te-edit-50')), findsNothing);
    expect(find.byKey(const ValueKey('te-delete-50')), findsNothing);
    expect(find.textContaining('A past day: shown only'), findsOneWidget);
    // tapping the row opens nothing
    await t.tap(find.text('Chitra'));
    await t.pumpAndSettle();
    expect(find.text('Change the Exception'), findsNothing);
  });

  testWidgets('trips not made yet, and a place marked on the bus, are said so', (t) async {
    await open(t, start: [
      chitra(trips: const []),
      {
        ...chitra(trips: [
          {'trip_id': 11, 'schedule_code': 'KLM-P', 'vehicle_code': 'VAN-2', 'direction': 'PICKUP', 'trip_status': 'SCHEDULED',
           'status': 'BOARDED', 'mark_method': 'MANUAL'},
        ]),
        'exception_id': 51, 'enrollment_id': 1, 'stuname': 'Asha', 'direction': 'PICKUP', 'reason': 'ABSENT',
      },
    ]);
    expect(find.text('Trips not made yet'), findsOneWidget);
    expect(find.text('KLM-P · Pickup: Boarded (marked on the bus)'), findsOneWidget);
    expect(find.text('2 exceptions · 1 absent · 1 parent pickup'), findsOneWidget);
  });

  testWidgets('the search narrows the list', (t) async {
    await open(t, start: [
      chitra(),
      {...chitra(), 'exception_id': 51, 'enrollment_id': 1, 'stuadmno': 'A101', 'stuname': 'Asha', 'route_code': 'R1', 'remarks': null},
    ]);
    expect(find.text('Asha'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'chit');
    await t.pump();
    expect(find.text('Asha'), findsNothing);
    expect(find.text('Chitra'), findsOneWidget);
  });
}
