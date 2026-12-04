import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/crew_requests_screen.dart';

// Crew Requests (transport_37): RAVI's leave waiting, MANI's approved one;
// a vehicle change for VAN-02 waiting; how many of each wait.
void main() {
  final counts = {'LEAVE': 1, 'EXPENSE': 0, 'FUEL': 2, 'SERVICE': 0, 'VEHICLE_CHANGE': 1, 'EXTRA_RIDER': 0};
  final rows = <String, List<Map<String, dynamic>>>{
    'LEAVE': [
      {'id': 11, 'day': '2026-12-02', 'staff_name': 'RAVI', 'staff_code': 'D1', 'from_date': '2026-12-02', 'to_date': '2026-12-03',
       'leave_type': 'SICK', 'reason': 'Fever', 'status': 'APPLIED'},
      {'id': 12, 'day': '2026-11-20', 'staff_name': 'MANI', 'staff_code': 'D2', 'from_date': '2026-11-20', 'to_date': '2026-11-20',
       'leave_type': 'CASUAL', 'half_day': true, 'reason': 'Bank', 'status': 'APPROVED', 'decided_by_name': 'Admin'},
    ],
    'VEHICLE_CHANGE': [
      {'id': 21, 'day': '2026-12-02', 'staff_name': 'RAVI', 'original_vehicle_id': 7, 'original_vehicle_code': 'VAN-02',
       'from_date': '2026-12-02', 'to_date': '2026-12-04', 'reason_code': 'BREAKDOWN', 'schedule_codes': ['KLM-A'], 'status': 'REQUESTED'},
    ],
  };
  final vehicles = [
    {'vehicle_id': 7, 'vehicle_code': 'VAN-02', 'registration_no': 'TN01', 'capacity': 2},
    {'vehicle_id': 8, 'vehicle_code': 'BUS-40', 'registration_no': 'TN02', 'capacity': 40},
  ];
  late List<String> loads;
  late List<Map<String, dynamic>> decided;
  List<String> trips = const [];
  Object? refuse;

  Future<void> open(WidgetTester t) async {
    loads = [];
    decided = [];
    await t.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1680,
            height: 950,
            child: CrewRequestsScreen(
              load: (kind, {all = false}) async {
                loads.add('$kind${all ? ' all' : ''}');
                final list = rows[kind] ?? const <Map<String, dynamic>>[];
                return {
                  'kind': kind,
                  'rows': all ? list : list.where((r) => const ['APPLIED', 'PENDING', 'REQUESTED'].contains(r['status'])).toList(),
                  'vehicles': kind == 'VEHICLE_CHANGE' ? vehicles : const [],
                  'counts': counts,
                };
              },
              decide: (row) async {
                if (refuse != null) throw refuse!;
                decided.add(row);
                return {'status': row['decision'], 'trips': trips};
              },
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('waiting leave first, with each kind\'s count; approved, it names the trips to change', (t) async {
    trips = ['KLM-A on 02-12-2026 (driver)'];
    await open(t);
    expect(loads, ['LEAVE']);
    expect(find.text('Fuel · 2'), findsOneWidget);
    expect(find.text('Alternate Vehicle · 1'), findsOneWidget);
    expect(find.textContaining('RAVI · D1'), findsOneWidget);
    expect(find.textContaining('MANI'), findsNothing, reason: 'decided: only in the last 60 days');

    await t.tap(find.byKey(const ValueKey('cr-11-APPROVED')));
    await t.pumpAndSettle();
    expect(decided.single, {'kind': 'LEAVE', 'id': 11, 'day': '2026-12-02', 'decision': 'APPROVED'});
    expect(find.textContaining('KLM-A on 02-12-2026 (driver)'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('cr-all')));
    await t.pumpAndSettle();
    expect(loads.last, 'LEAVE all');
    expect(find.textContaining('Half day'), findsOneWidget);
    expect(find.byKey(const ValueKey('cr-12-APPROVED')), findsNothing, reason: 'already decided');
  });

  testWidgets('a rejection needs the reason', (t) async {
    trips = const [];
    await open(t);
    await t.tap(find.byKey(const ValueKey('cr-11-REJECTED')));
    await t.pumpAndSettle();
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('cr-confirm'))).onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('cr-remarks')), 'Too many on leave that day');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('cr-confirm')));
    await t.pumpAndSettle();
    expect(decided.single, {'kind': 'LEAVE', 'id': 11, 'day': '2026-12-02', 'decision': 'REJECTED', 'remarks': 'Too many on leave that day'});
  });

  testWidgets('an alternate vehicle is approved with the vehicle (not the one it replaces)', (t) async {
    trips = ['KLM-A on 02-12-2026', 'KLM-A on 03-12-2026'];
    await open(t);
    await t.tap(find.byKey(const ValueKey('cr-tab-VEHICLE_CHANGE')));
    await t.pumpAndSettle();
    expect(find.textContaining('VAN-02 · 02-12-2026 – 04-12-2026'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('cr-21-APPROVED')));
    await t.pumpAndSettle();
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('cr-confirm'))).onPressed, isNull, reason: 'the vehicle first');
    await t.tap(find.byKey(const ValueKey('cr-vehicle')));
    await t.pumpAndSettle();
    expect(find.textContaining('VAN-02 · TN01'), findsNothing);
    await t.tap(find.textContaining('BUS-40 · TN02').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cr-confirm')));
    await t.pumpAndSettle();
    expect(decided.single, {'kind': 'VEHICLE_CHANGE', 'id': 21, 'day': '2026-12-02', 'decision': 'APPROVED', 'alternate_vehicle_id': 8});
    expect(find.textContaining('These trips now run with the vehicle'), findsOneWidget);
  });

  testWidgets('what the server refuses is said', (t) async {
    refuse = Exception('PostgrestException(message: Trip KLM-A: BUS-40 is on another trip then., code: P0001, details: null)');
    await open(t);
    await t.tap(find.byKey(const ValueKey('cr-11-APPROVED')));
    await t.pumpAndSettle();
    expect(find.textContaining('BUS-40 is on another trip then'), findsOneWidget);
    refuse = null;
  });
}
