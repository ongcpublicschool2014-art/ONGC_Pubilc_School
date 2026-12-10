import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/live_tracking_screen.dart';

/// Live Tracking shows each bus with its state. Data is injected (no server),
/// and the map tiles are off so no network tile is fetched.
void main() {
  setUp(() => LiveTrackingScreen.tilesEnabled = false);

  Map<String, dynamic> payload() => {
        'now': DateTime.now().toUtc().toIso8601String(),
        'offline_after_min': 10,
        'vehicles': [
          {
            'vehicle_id': 1, 'code': 'BUS-01', 'registration_no': 'TN 78 W 8678', 'tracking_mode': 'HARDWARE_GPS',
            'lat': 11.94, 'lon': 79.80, 'speed_kmph': 32, 'heading_deg': 44,
            'recorded_at': DateTime.now().toUtc().toIso8601String(),
            'route_name': 'Route A', 'schedule_name': 'Morning Pickup', 'state': 'MOVING',
          },
          {
            'vehicle_id': 2, 'code': 'BUS-02', 'registration_no': 'TN 78 AS 4752', 'tracking_mode': 'HARDWARE_GPS',
            'lat': 11.93, 'lon': 79.81, 'speed_kmph': 0,
            'recorded_at': DateTime.now().toUtc().toIso8601String(), 'state': 'STOPPED',
          },
          {
            'vehicle_id': 3, 'code': 'VAN-01', 'registration_no': 'TN 41 CD 5678', 'tracking_mode': 'HARDWARE_GPS',
            'lat': null, 'lon': null, 'speed_kmph': null, 'recorded_at': null, 'state': 'OFFLINE',
          },
        ],
      };

  Future<void> pump(WidgetTester t, {Future<Map<String, dynamic>> Function()? load}) async {
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 1300, height: 760, child: LiveTrackingScreen(load: load ?? () async => payload())),
        ),
      ),
    ));
    await t.pump(); // run the first load future
    await t.pump(const Duration(milliseconds: 50));
  }

  // dispose the screen so its refresh timer is cancelled before the test ends
  Future<void> teardown(WidgetTester t) async => t.pumpWidget(const SizedBox());

  testWidgets('each bus shows with its state chip', (t) async {
    await pump(t);
    expect(t.takeException(), isNull);
    // the code shows in the list and (when it has a position) on the map marker
    expect(find.text('BUS-01'), findsWidgets);
    expect(find.text('BUS-02'), findsWidgets);
    expect(find.text('VAN-01'), findsOneWidget); // offline, no marker
    // chips render upper-case
    expect(find.text('MOVING'), findsWidgets);
    expect(find.text('STOPPED'), findsWidgets);
    expect(find.text('OFFLINE'), findsWidgets);
    await teardown(t);
  });

  testWidgets('the count line reads moving and offline', (t) async {
    await pump(t);
    expect(find.text('3 buses · 1 moving · 1 offline'), findsOneWidget);
    await teardown(t);
  });

  testWidgets('no buses shows the empty state', (t) async {
    await pump(t, load: () async => {'now': DateTime.now().toUtc().toIso8601String(), 'vehicles': const []});
    expect(find.text('No buses yet'), findsOneWidget);
    await teardown(t);
  });

  testWidgets('a load error shows Try again', (t) async {
    await pump(t, load: () async => throw Exception('network'));
    expect(find.text('Could not load live tracking'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await teardown(t);
  });
}
