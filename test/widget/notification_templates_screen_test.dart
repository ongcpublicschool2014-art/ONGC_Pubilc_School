import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/transport/notification_templates_screen.dart';

// One saved text: the SMS of "Bus Arriving Soon" in English, with its DLT ID.
void main() {
  late List<Map<String, dynamic>> rows;
  late List<Map<String, dynamic>> sent;
  late List<int> removed;
  String? refuse;

  /// [width]: the window's width; below 1100 the list and the editor take turns.
  Future<void> open(WidgetTester t, {double width = 1920}) async {
    rows = [
      {
        'template_id': 5, 'event_code': 'ETA_ALERT', 'channel': 'SMS', 'language_code': 'en',
        'dlt_template_id': '1207161234567890123', 'is_active': true,
        'body': 'Dear Parent, bus {vehicle_code} reaches {stop_name} in {eta_min} min.',
      },
    ];
    sent = [];
    removed = [];
    refuse = null;
    // the window itself (MediaQuery), which the list/editor layout reads
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 1080);
    addTearDown(t.view.reset);
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(
          body: NotificationTemplatesScreen(
            load: () async => [for (final r in rows) Map<String, dynamic>.from(r)],
            save: (row) async {
              if (refuse != null) throw Exception(refuse);
              sent.add(row);
              final id = row['template_id'];
              if (id == null) {
                rows.add({...row, 'template_id': 100 + rows.length});
              } else {
                final i = rows.indexWhere((r) => r['template_id'] == id);
                rows[i] = {...rows[i], ...row};
              }
            },
            remove: (id) async {
              removed.add(id);
              rows.removeWhere((r) => r['template_id'] == id);
            },
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  String body(WidgetTester t) => t.widget<TextField>(find.byKey(const ValueKey('nt-body'))).controller!.text;
  String preview(WidgetTester t) =>
      t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('nt-preview')), matching: find.byType(Text))).data!;

  testWidgets('every alert is listed; a saved text opens with its DLT ID and a preview', (t) async {
    await open(t);
    expect(t.takeException(), isNull);
    for (final a in kTrAlerts) {
      expect(find.byKey(ValueKey('nt-event-${a.code}')), findsOneWidget);
    }
    expect(find.text('SMS'), findsWidgets);
    expect(body(t), 'Dear Parent, bus {vehicle_code} reaches {stop_name} in {eta_min} min.');
    expect(t.widget<TextField>(find.byKey(const ValueKey('nt-dlt'))).controller!.text, '1207161234567890123');
    expect(preview(t), 'Dear Parent, bus KLM-D reaches Mill Gate in 10 min.');
    expect(find.byKey(const ValueKey('nt-delete')), findsOneWidget);
    // saved and not changed: nothing to save
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('nt-save'))).onPressed, isNull);
    expect(find.text('1 text saved in English'), findsOneWidget);
  });

  testWidgets('a change is saved with the text trimmed and the DLT ID; the list reloads', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('nt-body')), '  Bus {vehicle_no} is {eta_min} min away.  ');
    await t.pump();
    expect(preview(t), 'Bus TN01AB1234 is 10 min away.');
    await t.tap(find.byKey(const ValueKey('nt-save')));
    await t.pumpAndSettle();
    expect(sent, [
      {
        'template_id': 5, 'event_code': 'ETA_ALERT', 'channel': 'SMS', 'language_code': 'en',
        'dlt_template_id': '1207161234567890123', 'body': 'Bus {vehicle_no} is {eta_min} min away.', 'is_active': true,
      },
    ]);
    expect(find.textContaining('saved.'), findsOneWidget);
    expect(body(t), 'Bus {vehicle_no} is {eta_min} min away.');
  });

  testWidgets('an alert with no text opens on the suggested text, not saved; Save keeps it', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('nt-event-TRIP_CANCELLED')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('nt-channel-PUSH')));
    await t.pumpAndSettle();
    final a = kTrAlerts.firstWhere((a) => a.code == 'TRIP_CANCELLED');
    expect(body(t), a.suggested);
    expect(find.text('NOT SAVED'), findsOneWidget);
    expect(find.byKey(const ValueKey('nt-dlt')), findsNothing, reason: 'only an SMS has a DLT ID');
    expect(preview(t), contains('Vehicle breakdown'));
    await t.tap(find.byKey(const ValueKey('nt-save')));
    await t.pumpAndSettle();
    expect(sent.single, {
      'event_code': 'TRIP_CANCELLED', 'channel': 'PUSH', 'language_code': 'en', 'dlt_template_id': null,
      'body': a.suggested, 'is_active': true,
    });
    expect(find.text('NOT SAVED'), findsNothing);
  });

  testWidgets('a field chip goes in where the cursor is; an unknown field is pointed out', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'Bus  is near.');
    final c = t.widget<TextField>(find.byKey(const ValueKey('nt-body'))).controller!;
    c.selection = const TextSelection.collapsed(offset: 4);
    await t.tap(find.byKey(const ValueKey('nt-field-vehicle_code')));
    await t.pump();
    expect(body(t), 'Bus {vehicle_code} is near.');
    expect(find.byKey(const ValueKey('nt-field-student_name')), findsNothing, reason: 'not a field of this alert');
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'Dear {student_name}, bus {vehicle_code}.');
    await t.pump();
    expect(find.text('{student_name} is not a field of this alert. Use the fields below.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'Bus {vehicle_code is near.');
    await t.pump();
    expect(find.byKey(const ValueKey('nt-field-warning')), findsOneWidget);
    expect(find.textContaining('is not closed'), findsOneWidget);
  });

  testWidgets('leaving a changed text asks first: Keep Editing stays, Discard goes', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'Changed {eta_min}');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('nt-channel-WHATSAPP')));
    await t.pumpAndSettle();
    expect(find.text('Discard the changes?'), findsOneWidget);
    await t.tap(find.text('Keep Editing'));
    await t.pumpAndSettle();
    expect(body(t), 'Changed {eta_min}');
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('nt-channel-SMS'))).selected, isTrue);

    await t.tap(find.byKey(const ValueKey('nt-event-BOARDED')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('nt-discard')));
    await t.pumpAndSettle();
    expect(body(t), kTrAlerts.firstWhere((a) => a.code == 'BOARDED').suggested);
  });

  testWidgets('the server\'s refusal shows in the editor', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('nt-dlt')), '');
    await t.pump();
    refuse = 'Enter the DLT template ID';
    await t.tap(find.byKey(const ValueKey('nt-save')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('nt-error')), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('Delete asks, then removes the saved text', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('nt-delete')));
    await t.pumpAndSettle();
    expect(find.text('Delete this text?'), findsOneWidget);
    await t.tap(find.widgetWithText(ElevatedButton, 'Delete'));
    await t.pumpAndSettle();
    expect(removed, [5]);
    expect(find.text('NOT SAVED'), findsOneWidget);
    expect(find.text('0 texts saved in English'), findsOneWidget);
  });

  testWidgets('another language starts empty, and its SMS counts as Unicode', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('nt-lang')));
    await t.pumpAndSettle();
    await t.tap(find.text('Tamil').last);
    await t.pumpAndSettle();
    expect(body(t), isEmpty);
    expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('nt-save'))).onPressed, isNull, reason: 'no text yet');
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'பேருந்து {vehicle_code}');
    await t.pump();
    expect(find.textContaining('(Unicode)'), findsOneWidget);
  });

  testWidgets('Keep Editing on a language change keeps the language shown too', (t) async {
    await open(t);
    await t.enterText(find.byKey(const ValueKey('nt-body')), 'Changed {eta_min}');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('nt-lang')));
    await t.pumpAndSettle();
    await t.tap(find.text('Tamil').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Keep Editing'));
    await t.pumpAndSettle();
    expect(body(t), 'Changed {eta_min}');
    expect(find.descendant(of: find.byKey(const ValueKey('nt-lang')), matching: find.text('English')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('nt-lang')), matching: find.text('Tamil')), findsNothing);
  });

  testWidgets('on a narrow window the list comes first; Back returns to it', (t) async {
    await open(t, width: 1000);
    expect(find.byKey(const ValueKey('nt-body')), findsNothing);
    await t.tap(find.byKey(const ValueKey('nt-event-DROPPED')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(body(t), kTrAlerts.firstWhere((a) => a.code == 'DROPPED').suggested);
    expect(find.byKey(const ValueKey('nt-event-DROPPED')), findsNothing);
    await t.tap(find.text('Back to Notification Templates'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('nt-event-DROPPED')), findsOneWidget);
  });

  test('SMS size: 160 plain letters in one SMS, 153 a part; 70 Unicode, 67 a part', () {
    expect(trSmsSize('a' * 160), (chars: 160, parts: 1, unicode: false));
    expect(trSmsSize('a' * 161), (chars: 161, parts: 2, unicode: false));
    expect(trSmsSize('a' * 306), (chars: 306, parts: 2, unicode: false));
    expect(trSmsSize('a' * 307), (chars: 307, parts: 3, unicode: false));
    expect(trSmsSize('[x]'), (chars: 5, parts: 1, unicode: false), reason: '[ and ] take two each');
    expect(trSmsSize('அ' * 70), (chars: 70, parts: 1, unicode: true));
    expect(trSmsSize('அ' * 71), (chars: 71, parts: 2, unicode: true));
    expect(trSmsSize(''), (chars: 0, parts: 0, unicode: false));
  });

  // The fields offered here are the ones the server lets a text use
  // (transport_core._template_fields): read from the SQL file itself.
  test('each alert offers the fields the server accepts', () {
    final sql = File('migrations/desktop/transport_02_phase1_api.sql').readAsStringSync();
    final fn = RegExp(r'FUNCTION transport_core\._template_fields.*?\$\$;', dotAll: true).firstMatch(sql)!.group(0)!;
    final server = <String, List<String>>{
      for (final m in RegExp(r"WHEN '(\w+)'\s+THEN ARRAY\[([^\]]*)\]").allMatches(fn))
        m.group(1)!: [for (final f in RegExp(r"'(\w+)'").allMatches(m.group(2)!)) f.group(1)!],
    };
    expect({for (final a in kTrAlerts) a.code: a.fields}, server);
    // and the alerts are the ones the table takes (its event check, transport_31)
    final check = RegExp(r'event_code IN \(([^)]*)\)')
        .firstMatch(File('migrations/desktop/transport_31_notification_templates.sql').readAsStringSync())!
        .group(1)!;
    expect({for (final m in RegExp(r"'(\w+)'").allMatches(check)) m.group(1)!}, {for (final a in kTrAlerts) a.code});
    for (final a in kTrAlerts) {
      for (final f in a.fields) {
        expect(kTrAlertFields.containsKey(f), isTrue, reason: '{$f} has a sample value');
      }
      expect(trUnknownFields(a.suggested, a), isEmpty, reason: '${a.code}: its suggested text uses its own fields');
      expect(a.suggested.length, lessThanOrEqualTo(kTrTemplateMax));
    }
  });
}
