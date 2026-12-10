import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/daily_trips_screen.dart';

// Daily Trips' Staff Leave tab (transport_40): RAVI (driver) applied on the
// crew app for 26-27 Nov 2026 and is still on KLM-A both days; MANI's leave
// on 25 Nov is approved. Today is 24 Nov 2026.
void main() {
  final staff = [
    {'staff_id': 1, 'staff_code': 'D1', 'full_name': 'RAVI', 'staff_type': 'DRIVER', 'status': 'ACTIVE'},
    {'staff_id': 2, 'staff_code': 'D2', 'full_name': 'MANI', 'staff_type': 'DRIVER', 'status': 'ACTIVE'},
  ];
  final trips = [
    {'trip_id': 31, 'trip_date': '2026-11-26', 'schedule_code': 'KLM-A', 'direction': 'PICKUP', 'duty_role': 'DRIVER', 'vehicle_code': 'VAN-02'},
    {'trip_id': 41, 'trip_date': '2026-11-27', 'schedule_code': 'KLM-A', 'direction': 'PICKUP', 'duty_role': 'DRIVER', 'vehicle_code': 'VAN-02'},
  ];
  Map<String, dynamic> leave(int id, String status, {String name = 'RAVI', String from = '2026-11-26', String to = '2026-11-27'}) => {
        'id': id, 'day': from, 'staff_id': 1, 'staff_name': name, 'staff_code': 'D1', 'staff_type': 'DRIVER', 'mobile': '9876500001',
        'from_date': from, 'to_date': to, 'days': 2, 'half_day': false, 'leave_type': 'SICK', 'reason': 'Fever', 'status': status,
        'applied_at': '2026-11-24T04:00:00+00:00', 'by_app': true, 'trips': trips,
        if (status != 'APPLIED') ...{'decided_by_name': 'admin', 'decided_at': '2026-11-24T05:00:00+00:00'},
      };

  late List<String> leaveLoads, dayLoads;
  late List<Map<String, dynamic>> decided, saved;
  Object? saveRefusal;

  Future<void> open(WidgetTester t) async {
    leaveLoads = [];
    dayLoads = [];
    decided = [];
    saved = [];
    saveRefusal = null;
    await t.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1680,
            height: 950,
            child: DailyTripsScreen(
              today: DateTime(2026, 11, 24),
              loadDay: (d) async {
                dayLoads.add(d);
                return {'trip_date': d, 'trips': <Map<String, dynamic>>[]};
              },
              loadVehicles: () async => [],
              loadStaff: () async => staff,
              loadLeave: (f) async {
                leaveLoads.add('${f['status']}');
                return {
                  'counts': {'waiting': 1, 'approved': 1},
                  'rows': f['status'] == 'APPROVED' ? [leave(71, 'APPROVED', name: 'MANI', from: '2026-11-25', to: '2026-11-25')] : [leave(70, 'APPLIED')],
                  'staff': staff,
                };
              },
              decideLeave: (row) async {
                decided.add(row);
                return {'status': row['decision'], 'trips': []};
              },
              saveLeave: (row) async {
                if (saveRefusal != null) {
                  final e = saveRefusal!;
                  saveRefusal = null;
                  throw e;
                }
                saved.add(row);
                return {'id': 80, 'day': row['from_date'], 'status': 'APPROVED', 'trips': <Map<String, dynamic>>[]};
              },
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('dt-tab-leave')));
    await t.pumpAndSettle();
  }

  Finder inRow(int id, String text) => find.descendant(of: find.byKey(ValueKey('sl-row-$id')), matching: find.textContaining(text));

  testWidgets('Staff Leave is the tab after Day-wise Exceptions: the leave waiting, with the trips that still have them', (t) async {
    await open(t);
    final tabs = [for (final k in ['dt-tab-trips', 'dt-tab-exceptions', 'dt-tab-leave']) t.getTopLeft(find.byKey(ValueKey(k))).dx];
    expect(tabs[0] < tabs[1] && tabs[1] < tabs[2], isTrue, reason: 'Daily Trips, Day-wise Exceptions, then Staff Leave');
    expect(t.takeException(), isNull);
    expect(leaveLoads, ['WAITING']);
    expect(find.text('Waiting · 1'), findsOneWidget);
    for (final s in ['RAVI', '26-11-2026 – 27-11-2026', '2 days', 'Sick', 'Fever', 'On the crew app', 'WAITING', '26-11-2026 · KLM-A · Pickup · VAN-02 · as driver']) {
      expect(inRow(70, s), findsWidgets, reason: s);
    }
    expect(find.text('1 waiting for a decision · 1 approved, not over'), findsOneWidget);
  });

  testWidgets('approve: asks first; then the trips to change, and Open Day goes to that day in Daily Trips', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('sl-70-APPROVED')));
    await t.pumpAndSettle();
    expect(find.textContaining('Still on 2 trips on those days'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sl-confirm')));
    await t.pumpAndSettle();
    expect(decided.single, {'kind': 'LEAVE', 'id': 70, 'day': '2026-11-26', 'decision': 'APPROVED'});
    expect(find.text('Give these trips another crew'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('sl-trips'))).data, contains('27-11-2026 · KLM-A'));
    await t.tap(find.byKey(const ValueKey('sl-open-day')));
    await t.pumpAndSettle();
    expect(dayLoads.last, '2026-11-26', reason: 'the trips of the first day, to give KLM-A another driver');
    expect(find.byKey(const ValueKey('dt-leave')), findsNothing);
  });

  testWidgets('reject needs why; an approved leave not over can be taken back, with why', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('sl-70-REJECTED')));
    await t.pumpAndSettle();
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('sl-confirm'))).onPressed, isNull, reason: 'why is needed');
    await t.enterText(find.byKey(const ValueKey('sl-remarks')), 'Exam duty that week');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('sl-confirm')));
    await t.pumpAndSettle();
    expect(decided.single['remarks'], 'Exam duty that week');
    expect(decided.single['decision'], 'REJECTED');

    await t.tap(find.byKey(const ValueKey('sl-approved')));
    await t.pumpAndSettle();
    expect(leaveLoads.last, 'APPROVED');
    expect(inRow(71, 'APPROVED'), findsOneWidget, reason: 'the status chip is in capitals');
    expect(inRow(71, 'Give another crew:'), findsOneWidget, reason: 'approved, and still on the trips');
    await t.tap(find.byKey(const ValueKey('sl-71-CANCELLED')));
    await t.pumpAndSettle();
    expect(find.text('Take Back Leave'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('sl-remarks')), 'Needed on the trips');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('sl-confirm')));
    await t.pumpAndSettle();
    expect((decided.last['id'], decided.last['decision'], decided.last['remarks']), (71, 'CANCELLED', 'Needed on the trips'));
  });

  testWidgets('Add Leave: the staff member, today by default, a half day, the kind and why; a refusal shows in the dialog', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('sl-add')));
    await t.pumpAndSettle();
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('sl-save'))).onPressed, isNull, reason: 'nothing chosen yet');
    await t.tap(find.byKey(const ValueKey('sl-staff')));
    await t.pumpAndSettle();
    await t.tap(find.text('MANI · D2 · Driver').last);
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('sl-from')), matching: find.text('24-11-2026')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sl-half')));
    await t.tap(find.byKey(const ValueKey('sl-kind-SICK')));
    await t.enterText(find.byKey(const ValueKey('sl-reason')), 'Doctor visit');
    await t.pumpAndSettle();

    saveRefusal = Exception('MANI already has leave from 25-11-2026 (applied or approved).');
    await t.tap(find.byKey(const ValueKey('sl-save')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('sl-error')), findsOneWidget, reason: 'the server\'s rule, in the dialog');
    expect(saved, isEmpty);

    await t.tap(find.byKey(const ValueKey('sl-save')));
    await t.pumpAndSettle();
    expect(saved.single,
        {'staff_id': 2, 'from_date': '2026-11-24', 'to_date': '2026-11-24', 'half_day': true, 'leave_type': 'SICK', 'reason': 'Doctor visit'});
    expect(find.text('Add Leave'), findsOneWidget, reason: 'the dialog is closed: only the button is left');
    expect(leaveLoads.last, 'APPROVED', reason: 'saved approved, so the approved list shows');
  });
}
