import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/screens/attendance/attendance_entry_screen.dart';
import 'package:school_admin/screens/attendance/attendance_report_screen.dart';
import 'package:school_admin/screens/attendance/attendance_setup_screen.dart';
import 'package:school_admin/screens/attendance/leave_outpass_screen.dart';
import 'package:school_admin/services/attendance_service.dart';
import 'package:school_admin/utils/app_menu.dart';
import 'package:school_admin/utils/app_text.dart';
import 'package:school_admin/utils/module_control.dart';
import 'package:school_admin/utils/school_terms.dart';
import 'package:school_admin/widgets/app_fit_text.dart';

/// The ATTENDANCE screens (2026-11-24) against answers shaped like the
/// att_* functions' (school_attendance_api.sql, checked on the test database).
void main() {
  const statuses = [
    {'status_code': 'P', 'status_name': 'Present', 'counts_as_present': true, 'notify_parent': false, 'display_color': '#2E7D32', 'display_order': 1, 'is_active': true},
    {'status_code': 'A', 'status_name': 'Absent', 'counts_as_present': false, 'notify_parent': true, 'display_color': '#C62828', 'display_order': 2, 'is_active': true},
    {'status_code': 'L', 'status_name': 'Leave (approved)', 'counts_as_present': false, 'notify_parent': false, 'display_color': '#F9A825', 'display_order': 3, 'is_active': true},
    {'status_code': 'OD', 'status_name': 'On duty', 'counts_as_present': true, 'notify_parent': false, 'display_color': '#1565C0', 'display_order': 4, 'is_active': true},
    {'status_code': 'LT', 'status_name': 'Late', 'counts_as_present': true, 'notify_parent': false, 'display_color': '#6A1B9A', 'display_order': 5, 'is_active': true},
  ];
  const settings = {
    'fn_start_time': '08:45:00', 'an_start_time': '13:15:00', 'teacher_edit_window_minutes': 120, 'auto_lock_time': '18:00:00',
    'absent_sms_delay_minutes': 30, 'min_attendance_pct': 75.0, 'allow_backdated_days': 3,
  };
  Map<String, dynamic> lookups() => {
        'yrlabel': '2026-2027',
        'today': '2026-11-24',
        'year': {'start': '2026-06-01', 'end': '2027-05-31'},
        'streams': [
          {'stream_id': 1, 'stream_code': 'CBSE', 'stream_name': 'CBSE', 'is_active': true, 'academic_year_id': 1, 'start_date': '2026-06-01', 'end_date': '2027-05-31', 'status': 'OPEN'},
        ],
        'terms': [
          {'term_id': 1, 'academic_year_id': 1, 'sem_id': 1, 'term_name': 'Term I', 'term_seq': 1, 'start_date': '2026-06-01', 'end_date': '2026-09-30', 'sheets': 0, 'calendar_days': 103.5},
          {'term_id': 2, 'academic_year_id': 1, 'term_name': 'Term II', 'term_seq': 2, 'start_date': '2026-10-01', 'end_date': '2027-01-31', 'sheets': 3, 'planned_working_days': 90.0, 'calendar_days': 88.0},
        ],
        // the Term master (Fee Master -> Term)
        'semesters': [
          {'sem_id': 1, 'semname': 'TERM 1', 'semstart': '2026-06-01', 'semend': '2026-11-30', 'ordid': 1},
          {'sem_id': 2, 'semname': 'TERM II', 'semstart': '2026-12-01', 'semend': '2027-02-28', 'ordid': 2},
        ],
        'sections': [
          {'cla_id': 10, 'claname': 'I A', 'cour_id': 4, 'courname': 'I', 'div_id': 2, 'divname': 'PRIMARY', 'academic_year_id': 1, 'stream_id': 1,
            'class_teacher_staf_id': 3, 'class_teacher': 'Lakshmi Narayanan R', 'room_no': '101', 'is_active': true, 'set_up': true, 'strength': 3, 'sheets': 2},
          {'cla_id': 11, 'claname': 'I B', 'cour_id': 4, 'courname': 'I', 'div_id': 2, 'divname': 'PRIMARY', 'academic_year_id': null, 'stream_id': null,
            'class_teacher_staf_id': null, 'class_teacher': null, 'room_no': null, 'is_active': false, 'set_up': false, 'strength': 10, 'sheets': 0},
        ],
        'staff': [
          {'staf_id': 3, 'stafname': 'Lakshmi Narayanan R', 'emp_code': 'EMP001', 'designation': 'Principal'},
          {'staf_id': 4, 'stafname': 'Senthil Kumar P', 'emp_code': 'EMP002', 'designation': 'Teacher'},
          {'staf_id': 5, 'stafname': 'Fathima Begum S', 'emp_code': 'EMP003', 'designation': 'Teacher', 'mobile_no': '9840011003', 'email': 'fathima.s@example.com'},
        ],
        // the attendance staff (<year>.att_staff): Fathima is not on it
        'att_staff': [
          {'staff_id': 1, 'staffmast_id': 3, 'staf_id': 3, 'emp_code': 'EMP001', 'full_name': 'Lakshmi Narayanan R', 'designation': 'Principal',
            'mobile_no': '9840011001', 'email': null, 'is_active': true, 'class_teacher_of': 1, 'marks_sessions': 1, 'roles': []},
          {'staff_id': 2, 'staffmast_id': 4, 'staf_id': 4, 'emp_code': 'EMP002', 'full_name': 'Senthil Kumar P', 'designation': 'Teacher',
            'mobile_no': null, 'email': null, 'is_active': true, 'class_teacher_of': 0, 'marks_sessions': 0,
            'roles': [
              {'staff_role_id': 1, 'role_code': 'DIVISION_INCHARGE', 'div_id': 2, 'divname': 'PRIMARY', 'is_active': true},
            ]},
        ],
        'divisions': [
          {'div_id': 2, 'divname': 'PRIMARY'},
        ],
        'statuses': statuses,
        'staff_roles': [
          {'staff_role_id': 1, 'staf_id': 4, 'stafname': 'Senthil Kumar P', 'role_code': 'DIVISION_INCHARGE', 'div_id': 2, 'divname': 'PRIMARY', 'is_active': true},
        ],
        'session_teachers': [
          {'session_teacher_id': 1, 'cla_id': 10, 'weekday': 1, 'session_code': 'FN', 'staf_id': 3, 'stafname': 'Lakshmi Narayanan R', 'effective_from': '2026-11-24'},
        ],
        'settings': settings,
      };
  Map<String, dynamic> day({List<Map<String, dynamic>>? sections}) => {
        'date': '2026-11-24',
        'today': '2026-11-24',
        'settings': settings,
        'sections': sections ??
            [
              {'cla_id': 10, 'claname': 'I A', 'courname': 'I', 'div_id': 2, 'stream_id': 1, 'stream_code': 'CBSE', 'class_teacher': 'Lakshmi Narayanan R',
                'strength': 3, 'in_year': true, 'fn_working': true, 'an_working': true, 'day_type': 'WORKING', 'term_name': 'Term II',
                'fn': {'status': 'SUBMITTED', 'total': 3, 'present': 2, 'absent': 1, 'leave': 0}, 'an': null},
            ],
      };
  Map<String, dynamic> register({bool editable = true, String? why, String? status}) => {
        'cla_id': 10,
        'att_date': '2026-11-24',
        'session_code': 'FN',
        'today': '2026-11-24',
        'day': {'fn_working': true, 'an_working': true, 'day_type': 'WORKING', 'in_year': true},
        'term_id': 2,
        'term_name': 'Term II',
        'sheet': status == null ? null : {'sheet_id': 1, 'status': status, 'entry_mode': 'OFFICE_REGISTER', 'marked_by_name': 'ADMIN', 'submitted_at': '2026-11-24T10:00:00'},
        'editable': editable,
        'why_locked': why,
        'needs_reason': status == 'SUBMITTED',
        'students': [
          {'stu_id': 492, 'stuadmno': 'ADM00180', 'stuname': 'DHARSHINI S', 'stugender': 'F', 'status_code': 'P', 'saved': status != null},
          {'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'stugender': 'M', 'status_code': 'L', 'leave_id': 5, 'saved': status != null, 'note': 'On leave (Medical)'},
          {'stu_id': 513, 'stuadmno': 'ADM00183', 'stuname': 'POOJA S', 'stugender': 'F', 'status_code': 'P', 'saved': status != null},
        ],
      };

  /// Shows [screen] at [size] with the att_* calls answered by [rpc];
  /// returns the calls made.
  Future<List<(String, Map<String, dynamic>)>> show(WidgetTester t, Widget screen, Future<dynamic> Function(String fn, Map<String, dynamic> p) rpc,
      {Size size = const Size(1366, 768)}) async {
    final calls = <(String, Map<String, dynamic>)>[];
    AttendanceService.debugRpc = (fn, p) {
      calls.add((fn, p));
      return rpc(fn, p);
    };
    addTearDown(() => AttendanceService.debugRpc = null);
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ScreenUtilInit(
      designSize: const Size(1750, 984),
      builder: (_, __) => MaterialApp(
        home: Scaffold(body: SizedBox(width: size.width - 300, height: size.height - 130, child: screen)),
      ),
    ));
    await t.pumpAndSettle();
    return calls;
  }

  group('Attendance Entry', () {
    /// Picks [name] in the student's status dropdown.
    Future<void> mark(WidgetTester t, int stu, String name) async {
      await t.tap(find.byKey(ValueKey('att-status-$stu')));
      await t.pumpAndSettle();
      await t.tap(find.text(name).last);
      await t.pumpAndSettle();
    }

    Future<dynamic> Function(String, Map<String, dynamic>) entryRpc({String? status, bool editable = true, String? why}) => (fn, p) async => switch (fn) {
          'att_lookups' => lookups(),
          'att_register_day' => day(),
          'att_register_get' => register(status: status, editable: editable, why: why),
          'att_register_save' => register(status: p['p_submit'] == true ? 'SUBMITTED' : (status ?? 'DRAFT')),
          _ => null,
        };

    for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
      testWidgets('lays out at ${size.width.toInt()} x ${size.height.toInt()}', (t) async {
        await show(t, const AttendanceEntryScreen(), entryRpc(), size: size);
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('att-section-10')), findsOneWidget);
        expect(find.text('DHARSHINI S'), findsOneWidget);
        expect(find.text('On leave (Medical)'), findsOneWidget, reason: 'the approved leave is shown');
        expect(find.byKey(const ValueKey('att-status-492')), findsOneWidget, reason: 'a status dropdown per student');
        expect(t.getSize(find.byKey(const ValueKey('att-row-492'))).height, lessThan(70), reason: 'one line per student');
      });
    }

    testWidgets('marking absent and submitting sends every student', (t) async {
      final calls = await show(t, const AttendanceEntryScreen(), entryRpc());
      await mark(t, 492, 'Absent');
      await t.tap(find.byKey(const ValueKey('att-submit')));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Submit')));
      await t.pumpAndSettle();
      final save = calls.lastWhere((c) => c.$1 == 'att_register_save').$2;
      expect(save['p_submit'], isTrue);
      expect(save['p_session'], 'FN');
      expect(save['p_date'], '2026-11-24');
      final entries = (save['p_entries'] as List).cast<Map<String, dynamic>>();
      expect(entries.length, 3);
      expect(entries.firstWhere((e) => e['stu_id'] == 492)['status_code'], 'A');
      expect(entries.firstWhere((e) => e['stu_id'] == 683)['status_code'], 'L', reason: 'the leave stays');
      expect(find.text('SUBMITTED'), findsOneWidget);
    });

    testWidgets('All Present keeps a student on leave', (t) async {
      final calls = await show(t, const AttendanceEntryScreen(), entryRpc());
      await mark(t, 513, 'Absent');
      await t.tap(find.byKey(const ValueKey('att-all-present')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('att-save-draft')));
      await t.pumpAndSettle();
      final entries = (calls.lastWhere((c) => c.$1 == 'att_register_save').$2['p_entries'] as List).cast<Map<String, dynamic>>();
      expect({for (final e in entries) e['stu_id']: e['status_code']}, {492: 'P', 683: 'L', 513: 'P'});
    });

    testWidgets('a change to a submitted register asks for the reason', (t) async {
      final calls = await show(t, const AttendanceEntryScreen(), entryRpc(status: 'SUBMITTED'));
      expect(find.text('Save Changes'), findsOneWidget);
      await mark(t, 513, 'Absent');
      await t.tap(find.byKey(const ValueKey('att-submit')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('att-reason')), 'Was sent home sick');
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      final save = calls.lastWhere((c) => c.$1 == 'att_register_save').$2;
      expect(save['p_reason'], 'Was sent home sick');
      expect(save['p_submit'], isFalse);
    });

    testWidgets('the dropdown offers every status in use, with its name', (t) async {
      await show(t, const AttendanceEntryScreen(), entryRpc());
      await t.tap(find.byKey(const ValueKey('att-status-492')));
      await t.pumpAndSettle();
      for (final n in ['Present', 'Absent', 'Leave (approved)', 'On duty', 'Late']) {
        expect(find.text(n), findsWidgets, reason: n);
      }
    });

    testWidgets('the field shows the short name; the list the whole of it', (t) async {
      await show(t, const AttendanceEntryScreen(), entryRpc());
      await mark(t, 492, 'On duty');
      final field = find.byKey(const ValueKey('att-status-492'));
      expect(find.descendant(of: field, matching: find.text('On duty')), findsOneWidget);
      expect(find.descendant(of: field, matching: find.textContaining('(')), findsNothing);
      await t.tap(find.byKey(const ValueKey('att-status-513')));
      await t.pumpAndSettle();
      expect(find.text('Leave (approved)'), findsWidgets, reason: 'the list keeps the whole name');
    });

    testWidgets('a register that cannot be changed says why and offers no save', (t) async {
      await show(t, const AttendanceEntryScreen(), entryRpc(editable: false, why: 'This date is still to come.'));
      expect(find.text('This date is still to come.'), findsOneWidget);
      expect(find.byKey(const ValueKey('att-submit')), findsNothing);
      expect(find.byKey(const ValueKey('att-all-present')), findsNothing);
    });

    testWidgets('no sections yet: points to Attendance Setup', (t) async {
      await show(t, const AttendanceEntryScreen(), (fn, p) async => switch (fn) {
            'att_lookups' => lookups(),
            'att_register_day' => day(sections: const []),
            _ => null,
          });
      expect(find.text('No sections take attendance yet'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('Attendance Setup', () {
    Future<dynamic> setupRpc(String fn, Map<String, dynamic> p) async => switch (fn) {
          'att_lookups' => lookups(),
          'att_calendar_list' => [
              {'calendar_day_id': 1, 'cal_date': '2026-11-14', 'div_id': null, 'fn_working': false, 'an_working': false, 'day_type': 'HOLIDAY', 'remarks': "Children's Day"},
              {'calendar_day_id': 2, 'cal_date': '2026-11-21', 'div_id': null, 'fn_working': true, 'an_working': false, 'day_type': 'HALF_DAY', 'remarks': null},
              // still to come (today is 24-Nov-2026)
              {'calendar_day_id': 3, 'cal_date': '2026-12-25', 'div_id': null, 'fn_working': false, 'an_working': false, 'day_type': 'HOLIDAY', 'remarks': 'Christmas'},
            ],
          _ => 1,
        };

    testWidgets('every tab lays out at 1366 x 768', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      for (var i = 0; i < AttendanceSetupScreen.tabLabels.length; i++) {
        await t.tap(find.byKey(ValueKey('att-setup-tab-$i')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: AttendanceSetupScreen.tabLabels[i]);
      }
    });

    testWidgets('Year & Terms lists the stream and its terms', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      expect(find.text('CBSE'), findsWidgets);
      expect(find.text('Term I'), findsOneWidget);
      expect(find.text('Term II'), findsOneWidget);
    });

    // user, 2026-11-26: "bring stream and term in to single"
    testWidgets('Year & Terms: one card -- the stream, its year bar, its terms, the dates no term covers', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      expect(t.takeException(), isNull);
      expect(find.text('Streams & Terms'), findsOneWidget);
      expect(find.text('Terms of CBSE'), findsNothing, reason: 'no second card');
      final block = find.byKey(const ValueKey('stream-1'));
      expect(find.descendant(of: block, matching: find.text('Term I')), findsOneWidget);
      expect(find.descendant(of: block, matching: find.text('Term II')), findsOneWidget);
      expect(find.descendant(of: block, matching: find.textContaining('2 terms')), findsOneWidget);
      expect(find.descendant(of: block, matching: find.byKey(const ValueKey('year-bar'))), findsOneWidget);
      expect(find.byTooltip('Term II · 01-Oct-2026 to 31-Jan-2027'), findsOneWidget);
      expect(find.descendant(of: block, matching: find.text('Today')), findsOneWidget);
      // today (24-Nov-2026) is in Term II
      expect(find.descendant(of: find.byKey(const ValueKey('term-2')), matching: find.text('NOW')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('term-1')), matching: find.text('NOW')), findsNothing);
      // the year runs to 31-May-2027, Term II ends 31-Jan-2027
      expect(find.descendant(of: find.byKey(const ValueKey('stream-gaps-1')), matching: find.textContaining('01-Feb-2027 to 31-May-2027')),
          findsOneWidget);
      // a term with registers cannot be removed; one without can
      expect(find.descendant(of: find.byKey(const ValueKey('term-1')), matching: find.byTooltip('Remove')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('term-2')), matching: find.byTooltip('Remove')), findsNothing);
    });

    // user, 2026-12-02: "planned days shows empty"
    testWidgets('Year & Terms: Planned days is the published number, else the Calendar count', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      expect(t.takeException(), isNull);
      final t1 = find.byKey(const ValueKey('term-1'));
      final t2 = find.byKey(const ValueKey('term-2'));
      // nothing typed for Term I: the Calendar's count, marked as such
      expect(find.descendant(of: t1, matching: find.textContaining('103.5', findRichText: true)), findsOneWidget);
      expect(find.descendant(of: t1, matching: find.textContaining('from Calendar', findRichText: true)), findsOneWidget);
      expect(find.descendant(of: t1, matching: find.text('-')), findsNothing);
      // Term II has a published number: that one, the count on hover
      expect(find.descendant(of: t2, matching: find.text('90')), findsOneWidget);
      expect(find.descendant(of: t2, matching: find.textContaining('from Calendar', findRichText: true)), findsNothing);
      expect(find.byTooltip('As published. The Calendar counts 88.'), findsOneWidget);
      // Edit Term says what the Calendar counts
      await t.tap(find.descendant(of: t1, matching: find.byTooltip('Edit')));
      await t.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is AppFitText && w.text == 'Optional -- the Calendar counts 103.5'), findsOneWidget);
    });

    // user, 2026-11-27: "term can be creatable not use academic term"
    testWidgets('Add Term: typed, not picked; starts on the part of the year no term covers', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-add-term-1')));
      await t.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      final save = find.byKey(const ValueKey('term-save'));
      expect(find.byKey(const ValueKey('term-pick')), findsNothing, reason: 'no Term master picker');
      expect(t.widget<ElevatedButton>(save).onPressed, isNull, reason: 'no name yet');
      // Term I and II run to 31-Jan-2027; the year to 31-May-2027
      expect(find.descendant(of: dialog, matching: find.text('01-Feb-2027')), findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('31-May-2027')), findsOneWidget);
      // "term 2" is Term II, already a term of the stream
      await t.enterText(find.byKey(const ValueKey('term-name')), 'term 2');
      await t.pumpAndSettle();
      expect(find.text('term 2 is already a term of this stream.'), findsOneWidget);
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      // the next name is offered
      await t.tap(find.byKey(const ValueKey('term-idea-Term III')));
      await t.pumpAndSettle();
      expect(t.widget<ElevatedButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_term_save').$2['p_row'] as Map<String, dynamic>;
      expect(row['term_name'], 'Term III');
      expect(row.containsKey('sem_id'), isFalse, reason: 'not the fee Term master');
      expect(row['start_date'], '2027-02-01');
      expect(row['end_date'], '2027-05-31');
    });

    testWidgets('Edit Term: the name can be changed', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.descendant(of: find.byKey(const ValueKey('term-1')), matching: find.byTooltip('Edit')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const ValueKey('term-name'))).controller!.text, 'Term I');
      expect(find.byKey(const ValueKey('term-idea-Term III')), findsNothing, reason: 'no ideas when editing');
      await t.enterText(find.byKey(const ValueKey('term-name')), 'First Term');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('term-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_term_save').$2['p_row'] as Map<String, dynamic>;
      expect(row['term_id'], 1);
      expect(row['term_name'], 'First Term');
      expect(row['start_date'], '2026-06-01');
    });

    testWidgets('Calendar: a day in the list opens for editing', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('cal-list-3')));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Back to normal'), findsOneWidget, reason: 'an existing entry');
      expect(find.text('Christmas'), findsWidgets, reason: 'its note loaded');
    });

    // user, 2026-11-25: "if the date is finished cannot edit"
    testWidgets('Calendar: a day that is over shows what it was but does not open', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      InkWell day(int d) => t.widget<InkWell>(find.byKey(ValueKey('cal-day-$d')));
      expect(day(14).onTap, isNull, reason: '14-Nov is over');
      expect(find.descendant(of: find.byKey(const ValueKey('cal-day-14')), matching: find.text('Holiday')), findsOneWidget,
          reason: 'still shows what it was');
      expect(day(24).onTap, isNotNull, reason: 'today');
      expect(day(30).onTap, isNotNull, reason: 'still to come');
      // the list: a past entry has no Back to normal, and says why it does not open
      expect(find.byKey(const ValueKey('cal-list-clear-1')), findsNothing);
      expect(find.byKey(const ValueKey('cal-list-clear-3')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('cal-list-1')));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('14-Nov-2026 is over: a day that has passed cannot be changed.'), findsOneWidget);
    });

    testWidgets('Attendance Staff: add one from this year\'s staff; Add All', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-1')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Lakshmi Narayanan R'), findsOneWidget);
      expect(find.text('Class teacher of 1 · Who Marks 1'), findsOneWidget);
      // only the one not on the list is offered
      await t.tap(find.byKey(const ValueKey('attstaff-staff')));
      await t.pumpAndSettle();
      final list = find.byType(ListView).last;
      expect(find.descendant(of: list, matching: find.text('Fathima Begum S')), findsOneWidget);
      expect(find.descendant(of: list, matching: find.text('Senthil Kumar P')), findsNothing);
      await t.tap(find.descendant(of: list, matching: find.text('Fathima Begum S')));
      await t.pumpAndSettle();
      // filled from Staff Details
      expect(find.text('9840011003'), findsOneWidget);
      expect(find.text('fathima.s@example.com'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('attstaff-mobile')), '9876500011');
      await t.tap(find.byKey(const ValueKey('attstaff-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_staff_save').$2['p_row'] as Map<String, dynamic>;
      expect(row, {'staf_id': 5, 'mobile_no': '9876500011', 'email': 'fathima.s@example.com', 'roles': []});
      await t.tap(find.byKey(const ValueKey('attstaff-add-all')));
      await t.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'att_staff_add_all'), isTrue);
    });

    testWidgets('Attendance Staff: edit makes one inactive', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-edit-2')));
      await t.pumpAndSettle();
      expect(find.text('Edit Attendance Staff'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('attstaff-active')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-active')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('attstaff-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_staff_save').$2['p_row'] as Map<String, dynamic>;
      expect(row, {
        'staff_id': 2, 'mobile_no': '', 'email': '', 'is_active': false,
        'roles': [
          {'role_code': 'DIVISION_INCHARGE', 'div_id': 2},
        ],
      });
    });

    testWidgets('Attendance Staff: roles are shown, added and removed in the same form', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-1')));
      await t.pumpAndSettle();
      expect(find.text('Division in-charge'), findsOneWidget, reason: 'the Role column');
      expect(t.widget<Text>(find.byKey(const ValueKey('attstaff-div-2'))).data, 'PRIMARY', reason: 'the Division column');
      expect(find.text('Staff Roles'), findsNothing, reason: 'no tab of its own any more');
      // edit Lakshmi: make her Principal (all divisions) and a Teacher of PRIMARY
      await t.tap(find.byKey(const ValueKey('attstaff-edit-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-role')));
      await t.pumpAndSettle();
      await t.tap(find.text('Principal').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-division')));
      await t.pumpAndSettle();
      await t.tap(find.text('All divisions').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-add-role')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('attstaff-role-PRINCIPAL-null')), findsOneWidget);
      // a division in-charge needs a division: the only one is filled in
      await t.tap(find.byKey(const ValueKey('attstaff-role')));
      await t.pumpAndSettle();
      await t.tap(find.text('Division in-charge').last);
      await t.pumpAndSettle();
      // Save takes the one being picked too
      await t.tap(find.byKey(const ValueKey('attstaff-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_staff_save').$2['p_row'] as Map<String, dynamic>;
      expect(row['roles'], [
        {'role_code': 'PRINCIPAL', 'div_id': null},
        {'role_code': 'DIVISION_INCHARGE', 'div_id': 2},
      ]);
    });

    testWidgets('Attendance Staff: Division is always shown; a division needs a role', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-1')));
      await t.pumpAndSettle();
      expect(find.text('Division'), findsWidgets, reason: 'the form field and the column');
      await t.tap(find.byKey(const ValueKey('attstaff-edit-1')));
      await t.pumpAndSettle();
      // division first, no role yet: Save waits for the role
      await t.tap(find.byKey(const ValueKey('attstaff-division')));
      await t.pumpAndSettle();
      await t.tap(find.text('PRIMARY').last);
      await t.pumpAndSettle();
      expect(find.text('Pick the role for this division.'), findsOneWidget);
      expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('attstaff-save'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('attstaff-role')));
      await t.pumpAndSettle();
      await t.tap(find.text('Teacher').last);
      await t.pumpAndSettle();
      expect(find.text('Pick the role for this division.'), findsNothing);
      await t.tap(find.byKey(const ValueKey('attstaff-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_staff_save').$2['p_row'] as Map<String, dynamic>;
      expect(row['roles'], [
        {'role_code': 'TEACHER', 'div_id': 2},
      ]);
    });

    testWidgets('Attendance Staff: x removes a role', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-edit-2')));
      await t.pumpAndSettle();
      final chip = find.byKey(const ValueKey('attstaff-role-DIVISION_INCHARGE-2'));
      expect(chip, findsOneWidget);
      await t.ensureVisible(chip);
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: chip, matching: find.byType(Icon)).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('attstaff-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_staff_save').$2['p_row'] as Map<String, dynamic>;
      expect(row['roles'], isEmpty);
    });

    testWidgets('the teacher pickers offer only the attendance staff', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-4')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('who-10-1-AN')));
      await t.pumpAndSettle();
      final list = find.byType(ListView).last;
      expect(find.descendant(of: list, matching: find.text('Senthil Kumar P')), findsOneWidget);
      expect(find.descendant(of: list, matching: find.text('Fathima Begum S')), findsNothing, reason: 'not an attendance staff');
    });

    testWidgets('Sections: picking a stream saves that section', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-2')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('sec-stream-11')));
      await t.pumpAndSettle();
      await t.tap(find.text('CBSE').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('att-sections-save')));
      await t.pumpAndSettle();
      final rows = (calls.lastWhere((c) => c.$1 == 'att_section_save').$2['p_rows'] as List).cast<Map<String, dynamic>>();
      expect(rows.length, 1);
      expect(rows.single['cla_id'], 11);
      expect(rows.single['academic_year_id'], 1);
      expect(rows.single['is_active'], isTrue);
    });

    testWidgets('the calendar: a colour per kind of day, half day says which session works', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(find.textContaining("Children's Day"), findsWidgets);
      final half = find.descendant(of: find.byKey(const ValueKey('cal-day-21')), matching: find.text('Half day (FN)'));
      final holiday = find.descendant(of: find.byKey(const ValueKey('cal-day-14')), matching: find.text('Holiday'));
      final off = find.descendant(of: find.byKey(const ValueKey('cal-day-15')), matching: find.text('Weekly off'));
      expect(half, findsOneWidget);
      expect(holiday, findsOneWidget);
      expect(off, findsOneWidget, reason: 'a Sunday with no entry');
      final colours = {for (final f in [half, holiday, off]) t.widget<Text>(f).style!.color};
      expect(colours.length, 3, reason: 'three kinds, three colours');
    });

    // user, 2026-12-01: "remove stream selection and add term selection and
    // redesign": the terms as tabs (no stream dropdown), today's picked
    testWidgets("the calendar: term tabs, today's term picked, no stream dropdown", (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('cal-term-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('cal-term-2')), findsOneWidget);
      expect(find.text('01-Oct-2026 to 31-Jan-2027'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('cal-term-2')), matching: find.text('NOW')), findsOneWidget, reason: 'today is in Term II');
      expect(find.descendant(of: find.byKey(const ValueKey('cal-term-1')), matching: find.text('OVER')), findsOneWidget);
      expect(find.text('CBSE'), findsNothing, reason: 'no stream dropdown');
      // Term II runs October to January: one button a month
      for (final m in ['2026-10', '2026-11', '2026-12', '2027-1']) {
        expect(find.byKey(ValueKey('cal-mon-$m')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('cal-mon-2026-9')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('cal-day-18')), matching: find.text('Term II')), findsNothing,
          reason: 'no term inside the day boxes');
      expect(find.byKey(const ValueKey('cal-term-gap')), findsNothing);
      // the term at a glance: Oct-Jan, the 14 Nov holiday, the 21 Nov half day
      expect(find.descendant(of: find.byKey(const ValueKey('cal-stat-HOLIDAY')), matching: find.text('2')), findsOneWidget,
          reason: '14-Nov and 25-Dec');
      expect(find.descendant(of: find.byKey(const ValueKey('cal-stat-HALF_DAY')), matching: find.text('1')), findsOneWidget);
      // Term I: opens on its first month, its own (empty) list, no reload (same stream year)
      final loads = calls.where((c) => c.$1 == 'att_calendar_list').length;
      await t.tap(find.byKey(const ValueKey('cal-term-1')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'June 2026');
      expect(find.byKey(const ValueKey('cal-list-1')), findsNothing, reason: 'the list follows the term');
      expect(t.widget<InkWell>(find.byKey(const ValueKey('cal-day-15'))).onTap, isNull, reason: 'Term I is over');
      expect(calls.where((c) => c.$1 == 'att_calendar_list').length, loads);
      // Today brings Term II and November back
      await t.tap(find.byKey(const ValueKey('cal-today')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'November 2026');
      expect(find.byKey(const ValueKey('cal-list-1')), findsOneWidget);
    });

    testWidgets("the calendar: another term's day is faded, a tap shows that term", (t) async {
      Future<dynamic> rpc(String fn, Map<String, dynamic> p) async {
        if (fn != 'att_lookups') return setupRpc(fn, p);
        final l = lookups();
        // Term II ends on 26 November, Term III starts the next day
        l['terms'] = [
          for (final x in (l['terms'] as List).cast<Map<String, dynamic>>())
            x['term_id'] == 2 ? {...x, 'end_date': '2026-11-26'} : x,
          {'term_id': 3, 'academic_year_id': 1, 'term_name': 'Term III', 'term_seq': 3, 'start_date': '2026-11-27', 'end_date': '2027-05-31', 'sheets': 0},
        ];
        return l;
      }

      await show(t, const AttendanceSetupScreen(), rpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('cal-term-gap')), findsNothing, reason: 'every day has a term');
      expect(find.byKey(const ValueKey('cal-list-3')), findsNothing, reason: '25-Dec is in Term III');
      await t.tap(find.byKey(const ValueKey('cal-day-28')));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing, reason: 'a tap on another term shows it, it does not open the day');
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'November 2026', reason: 'the month stays');
      expect(find.byKey(const ValueKey('cal-list-3')), findsOneWidget, reason: 'Term III picked');
      expect(t.widget<InkWell>(find.byKey(const ValueKey('cal-day-25'))).onTap, isNotNull, reason: 'Term II: shows it again');
      await t.tap(find.byKey(const ValueKey('cal-day-28')));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'now its own term: opens');
      await t.tap(find.text(AppText.cancel));
      await t.pumpAndSettle();
    });

    // user, 2026-11-25: "redesign calender"
    testWidgets('the calendar: month bar, Today, the month\'s counts, the list by month', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc, size: const Size(1920, 1080));
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'November 2026');
      // Nov 2026 in Term II: 5 Sundays off, the 14th a holiday, the 21st a half day
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-summary'))).textSpan!.toPlainText(),
          '23½ working days  ·  1 holiday  ·  5 weekly offs');
      expect(find.text('NOVEMBER 2026'), findsOneWidget, reason: 'the list is grouped by month');
      // Today: off in this month, brings the month back after moving
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('cal-today'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('cal-mon-2026-12')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'December 2026');
      await t.tap(find.byKey(const ValueKey('cal-today')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('cal-month'))).data, 'November 2026');
    });

    testWidgets('the calendar: a day no term covers is greyed and does not open', (t) async {
      Future<dynamic> rpc(String fn, Map<String, dynamic> p) async {
        if (fn != 'att_lookups') return setupRpc(fn, p);
        final l = lookups();
        // Term II ends on 26 November
        l['terms'] = [
          for (final x in (l['terms'] as List).cast<Map<String, dynamic>>())
            x['term_id'] == 2 ? {...x, 'end_date': '2026-11-26'} : x,
        ];
        return l;
      }

      await show(t, const AttendanceSetupScreen(), rpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('cal-term-gap')), findsOneWidget);
      InkWell day(int d) => t.widget<InkWell>(find.byKey(ValueKey('cal-day-$d')));
      expect(day(25).onTap, isNotNull, reason: 'in Term II (ends on the 26th), not over');
      expect(day(27).onTap, isNull, reason: 'no term: cannot be changed');
    });

    testWidgets('the calendar: no terms at all, nothing opens and Weekly Offs is off', (t) async {
      Future<dynamic> rpc(String fn, Map<String, dynamic> p) async {
        if (fn != 'att_lookups') return setupRpc(fn, p);
        return lookups()..['terms'] = <Map<String, dynamic>>[];
      }

      await show(t, const AttendanceSetupScreen(), rpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-3')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text("Add the terms in Year & Terms first: the calendar opens for the terms' dates."), findsOneWidget);
      expect(find.byKey(const ValueKey('cal-day-18')), findsNothing, reason: 'no terms: no calendar to tap');
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('att-weekly-offs'))).onPressed, isNull);
    });

    testWidgets('Who Marks: teachers searched; Same as Monday and Class Teacher for FN', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-4')));
      await t.pumpAndSettle();
      // Monday AN: search "sent"
      await t.tap(find.byKey(const ValueKey('who-10-1-AN')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('search-pick-field')), 'sent');
      await t.pump();
      await t.tap(find.text('Senthil Kumar P').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('who-copy-monday')));
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      final rows = (calls.lastWhere((c) => c.$1 == 'att_session_teachers_save').$2['p_rows'] as List).cast<Map<String, dynamic>>();
      num? at(int w, String s) => rows.firstWhere((r) => r['weekday'] == w && r['session_code'] == s)['staf_id'] as num?;
      for (var w = 1; w <= 6; w++) {
        expect(at(w, 'FN'), 3, reason: 'Monday FN copied to day $w');
        expect(at(w, 'AN'), 4, reason: 'Monday AN copied to day $w');
      }
      expect(at(7, 'FN'), isNull, reason: 'Sunday left alone');
    });

    // the redesign (user, 2026-11-25): sections down the left, the week, and
    // who marks what this week
    Map<String, dynamic> twoSections() {
      final l = lookups();
      l['sections'] = [
        for (final s in (l['sections'] as List).cast<Map<String, dynamic>>())
          s['cla_id'] == 11 ? {...s, 'academic_year_id': 1, 'stream_id': 1, 'set_up': true, 'is_active': true} : s,
      ];
      return l;
    }

    Future<dynamic> twoRpc(String fn, Map<String, dynamic> p) async => fn == 'att_lookups' ? twoSections() : setupRpc(fn, p);

    for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
      testWidgets('Who Marks lays out at ${size.width.toInt()}: sections, week, this week', (t) async {
        await show(t, const AttendanceSetupScreen(), twoRpc, size: size);
        await t.tap(find.byKey(const ValueKey('att-setup-tab-4')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('who-sec-10')), findsOneWidget);
        expect(find.byKey(const ValueKey('who-sec-11')), findsOneWidget);
        expect(find.text('PRIMARY'), findsOneWidget, reason: 'grouped by division');
        expect(find.text('Who Marks · I A'), findsOneWidget);
        expect(find.text('Wednesday'), findsOneWidget);
        expect(find.text('FN (FORENOON) · FROM 8:45 AM'), findsOneWidget);
        // only Monday FN is set: Lakshmi (the class teacher) marks it
        final week = find.byKey(const ValueKey('who-this-week'));
        expect(find.descendant(of: week, matching: find.text('Lakshmi Narayanan R')), findsOneWidget);
        expect(find.descendant(of: week, matching: find.text('Class teacher')), findsOneWidget);
        expect(find.descendant(of: week, matching: find.text('FN  Mon')), findsOneWidget);
        expect(find.descendant(of: week, matching: find.text('1 of 12 sessions, Monday to Saturday, have a teacher')), findsOneWidget);
        expect(find.descendant(of: week, matching: find.text('FN  Tue–Sat')), findsOneWidget, reason: 'the sessions still without a teacher');
        expect(find.descendant(of: week, matching: find.text('AN  Mon–Sat')), findsOneWidget);
      });
    }

    testWidgets('Who Marks: a changed day shows until saved; Undo puts it back; Class Teacher for FN fills the week', (t) async {
      await show(t, const AttendanceSetupScreen(), twoRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-4')));
      await t.pumpAndSettle();
      expect(find.text('Not saved'), findsNothing);
      expect(find.byKey(const ValueKey('who-undo')), findsNothing);
      expect(t.widget<ElevatedButton>(find.byKey(const ValueKey('who-save'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('who-class-teacher')));
      await t.pumpAndSettle();
      expect(find.text('Not saved'), findsNWidgets(5), reason: 'Tue to Sat change; Monday FN was already the class teacher');
      expect(find.byKey(const ValueKey('who-sec-unsaved')), findsOneWidget);
      final week = find.byKey(const ValueKey('who-this-week'));
      expect(find.descendant(of: week, matching: find.text('FN  Mon–Sat')), findsOneWidget);
      expect(find.byTooltip('6 sessions a week'), findsOneWidget);
      expect(find.byTooltip('6 of 12 sessions, Monday to Saturday, have a teacher'), findsNWidgets(2), reason: 'the ring in the list and in This Week');
      await t.tap(find.byKey(const ValueKey('who-undo')));
      await t.pumpAndSettle();
      expect(find.text('Not saved'), findsNothing);
      expect(find.descendant(of: week, matching: find.text('FN  Mon')), findsOneWidget);
    });

    testWidgets('Who Marks: another section asks before dropping changes; the picked one stays after Save', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), twoRpc);
      await t.tap(find.byKey(const ValueKey('att-setup-tab-4')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('who-sec-11')));
      await t.pumpAndSettle();
      expect(find.text('Who Marks · I B'), findsOneWidget, reason: 'nothing changed: no question');
      expect(find.text('Nobody picked yet. Pick the first-hour teacher of each session.'), findsOneWidget);
      // I B has no class teacher: no Class Teacher for FN
      expect(find.byKey(const ValueKey('who-class-teacher')), findsNothing);
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('who-copy-monday'))).onPressed, isNull, reason: 'Monday is empty');
      await t.tap(find.byKey(const ValueKey('who-11-1-FN')));
      await t.pumpAndSettle();
      await t.tap(find.text('Senthil Kumar P').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('who-sec-10')));
      await t.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text('Who Marks · I B'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('who-save')));
      await t.pumpAndSettle();
      final save = calls.lastWhere((c) => c.$1 == 'att_session_teachers_save').$2;
      expect(save['p_cla'], 11);
      expect(find.text('Who Marks · I B'), findsOneWidget, reason: 'still on I B after the reload');
    });

    // Settings redesign (2026-11-26): the day line, three groups of tiles,
    // each value in words, Not saved / Undo like Who Marks.
    Future<void> openSettings(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('att-setup-tab-5')));
      await t.pumpAndSettle();
    }

    ElevatedButton saveButton(WidgetTester t) => t.widget<ElevatedButton>(find.byKey(const ValueKey('att-settings-save')));

    for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
      testWidgets('Settings lays out at ${size.width.toInt()}: the day line and the three groups', (t) async {
        await show(t, const AttendanceSetupScreen(), setupRpc, size: size);
        await openSettings(t);
        expect(t.takeException(), isNull);
        final line = find.byKey(const ValueKey('settings-day-line'));
        expect(find.descendant(of: line, matching: find.text('8:45 AM')), findsOneWidget);
        expect(find.descendant(of: line, matching: find.text('1:15 PM')), findsOneWidget);
        expect(find.descendant(of: line, matching: find.text('6:00 PM')), findsOneWidget);
        expect(find.descendant(of: line, matching: find.text('Forenoon · 4 h 30 min')), findsOneWidget);
        for (final g in ['THE SCHOOL DAY', 'OFFICE', 'TEACHER APP & PARENT SMS']) {
          expect(find.text(g), findsOneWidget);
        }
        // every value in words (today is 24-Nov-2026)
        expect(find.text('Today and 3 days back · from 21-Nov-2026'), findsOneWidget);
        expect(find.text('Below 75% a student is on the shortage list'), findsOneWidget);
        expect(find.text('For 2 h after submitting'), findsOneWidget);
        expect(find.text('Sent 30 min after a register is submitted'), findsOneWidget);
        expect(find.text('Not saved'), findsNothing);
        expect(saveButton(t).onPressed, isNull, reason: 'nothing changed');
      });
    }

    testWidgets('Settings: a change shows until saved; Undo puts it back; Save sends every rule', (t) async {
      final calls = await show(t, const AttendanceSetupScreen(), setupRpc);
      await openSettings(t);
      expect(find.byKey(const ValueKey('att-settings-undo')), findsNothing);
      await t.tap(find.byKey(const ValueKey('setting-allow_backdated_days-minus')));
      await t.pumpAndSettle();
      expect(find.text('Today and 2 days back · from 22-Nov-2026'), findsOneWidget);
      expect(find.text('Not saved'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('att-settings-undo')));
      await t.pumpAndSettle();
      expect(find.text('Not saved'), findsNothing);
      expect(find.text('Today and 3 days back · from 21-Nov-2026'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('setting-teacher_edit_window_minutes-add')));
      await t.pumpAndSettle();
      expect(find.text('For 2 h 15 min after submitting'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('att-settings-save')));
      await t.pumpAndSettle();
      final row = calls.lastWhere((c) => c.$1 == 'att_settings_save').$2['p_row'] as Map;
      expect(row['teacher_edit_window_minutes'], '135');
      expect(row['allow_backdated_days'], '3');
      expect(row['min_attendance_pct'], '75');
      expect(row['fn_start_time'], '08:45:00');
      expect(row['auto_lock_time'], '18:00:00');
    });

    testWidgets('Settings: a wrong value says why and blocks Save', (t) async {
      await show(t, const AttendanceSetupScreen(), setupRpc);
      await openSettings(t);
      await t.enterText(find.byKey(const ValueKey('setting-min_attendance_pct')), '120');
      await t.pumpAndSettle();
      expect(find.text('Enter 0 to 100'), findsOneWidget);
      expect(saveButton(t).onPressed, isNull);
      expect(t.widget<InkWell>(find.byKey(const ValueKey('setting-min_attendance_pct-add'))).onTap, isNull, reason: 'already over 100');
      await t.enterText(find.byKey(const ValueKey('setting-min_attendance_pct')), '80');
      await t.pumpAndSettle();
      expect(find.text('Below 80% a student is on the shortage list'), findsOneWidget);
      expect(saveButton(t).onPressed, isNotNull);
      await t.enterText(find.byKey(const ValueKey('setting-absent_sms_delay_minutes')), '');
      await t.pumpAndSettle();
      expect(find.text('Enter a number'), findsOneWidget);
      expect(saveButton(t).onPressed, isNull);
    });
  });

  group('Leave & Out-pass', () {
    const leave = {
      'leave_id': 5, 'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'claname': 'I A', 'leave_type': 'MEDICAL',
      'from_date': '2026-11-24', 'from_session': 'FN', 'to_date': '2026-11-25', 'to_session': 'AN', 'reason': 'Fever',
      'certificate_required': true, 'status': 'PENDING_CLASS_INCHARGE', 'requested_by_name': 'Father', 'approvals': [],
    };

    testWidgets('a pending leave is approved from the list', (t) async {
      final calls = await show(t, const LeaveOutpassScreen(), (fn, p) async => switch (fn) {
            'att_leave_list' => [leave],
            'att_leave_act' => 'PENDING_DIVISION_INCHARGE',
            _ => const [],
          });
      expect(find.text('MANOJ'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const ValueKey('leave-approve-5')));
      await t.pumpAndSettle();
      final act = calls.lastWhere((c) => c.$1 == 'att_leave_act').$2;
      expect(act['p_leave_id'], 5);
      expect(act['p_action'], 'APPROVE');
    });

    testWidgets('the out-pass tab lists the day\'s out-passes', (t) async {
      await show(t, const LeaveOutpassScreen(), (fn, p) async => switch (fn) {
            'att_outpass_list' => [
                {'outpass_id': 1, 'outpass_no': 'OP0001', 'stu_id': 492, 'stuadmno': 'ADM00180', 'stuname': 'DHARSHINI S', 'claname': 'I A',
                  'out_date': '2026-11-24', 'out_time': '12:00:00', 'reason_category': 'SICKNESS', 'picked_up_by_name': 'Father',
                  'picked_up_by_mobile': '9876543210', 'leave_session': 'AN', 'status': 'ISSUED'},
              ],
            _ => const [],
          });
      await t.tap(find.byKey(const ValueKey('lo-tab-outpass')));
      await t.pumpAndSettle();
      expect(find.text('OP0001'), findsOneWidget);
      expect(find.textContaining('12:00 PM'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('Attendance Report', () {
    Future<dynamic> reportRpc(String fn, Map<String, dynamic> p) async => switch (fn) {
          'att_lookups' => lookups(),
          'att_report_summary' => {
              'min_pct': 75,
              'rows': [
                {'stu_id': 492, 'stuadmno': 'ADM00180', 'stuname': 'DHARSHINI S', 'claname': 'I A', 'working_sessions': 40, 'present_sessions': 38,
                  'absent_sessions': 2, 'leave_sessions': 0, 'working_days': 20.0, 'present_days': 19.0, 'attendance_pct': 95.0},
                {'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'claname': 'I A', 'working_sessions': 40, 'present_sessions': 20,
                  'absent_sessions': 10, 'leave_sessions': 10, 'working_days': 20.0, 'present_days': 10.0, 'attendance_pct': 50.0},
              ],
            },
          'att_report_absentees' => const [],
          'att_report_register' => {
              'from': '2026-11-01',
              'to': '2026-11-30',
              'days': [
                for (var d = 1; d <= 30; d++)
                  {'date': '2026-11-${d.toString().padLeft(2, '0')}', 'fn_working': d % 7 != 1, 'an_working': d % 7 != 1, 'day_type': 'WORKING'},
              ],
              'students': [
                {'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'marks': {'2026-11-24 FN': 'A', '2026-11-24 AN': 'L'}, 'working_sessions': 2, 'present_sessions': 0},
              ],
            },
          _ => null,
        };

    testWidgets('summary: shortage only leaves the students below the minimum', (t) async {
      await show(t, const AttendanceReportScreen(), reportRpc);
      expect(find.text('DHARSHINI S'), findsOneWidget);
      expect(find.text('MANOJ'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('rep-short')));
      await t.pumpAndSettle();
      expect(find.text('DHARSHINI S'), findsNothing);
      expect(find.text('MANOJ'), findsOneWidget);
    });

    testWidgets('absentees and the monthly register lay out', (t) async {
      await show(t, const AttendanceReportScreen(), reportRpc);
      await t.tap(find.byKey(const ValueKey('rep-tab-2')));
      await t.pumpAndSettle();
      expect(find.text('Nobody missed a session on these dates'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('rep-tab-3')));
      await t.pumpAndSettle();
      expect(find.textContaining('MANOJ'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    // Standard filter + Shortage only as a tick (user, 2026-11-26)
    Map<String, dynamic> twoStandards() {
      final l = lookups();
      l['sections'] = [
        {'cla_id': 10, 'claname': 'I A', 'cour_id': 4, 'courname': 'I', 'div_id': 2, 'set_up': true, 'is_active': true, 'strength': 3},
        {'cla_id': 12, 'claname': 'II A', 'cour_id': 5, 'courname': 'II', 'div_id': 2, 'set_up': true, 'is_active': true, 'strength': 2},
        {'cla_id': 13, 'claname': 'II B', 'cour_id': 5, 'courname': 'II', 'div_id': 2, 'set_up': true, 'is_active': true, 'strength': 2},
      ];
      return l;
    }

    Future<dynamic> stdRpc(String fn, Map<String, dynamic> p) async => switch (fn) {
          'att_lookups' => twoStandards(),
          'att_report_summary' => {
              'min_pct': 75,
              'rows': [
                {'stu_id': 492, 'stuadmno': 'ADM00180', 'stuname': 'DHARSHINI S', 'cla_id': 10, 'claname': 'I A', 'working_days': 20.0, 'present_days': 19.0,
                  'absent_sessions': 2, 'leave_sessions': 0, 'attendance_pct': 95.0},
                {'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'cla_id': 10, 'claname': 'I A', 'working_days': 20.0, 'present_days': 10.0,
                  'absent_sessions': 10, 'leave_sessions': 10, 'attendance_pct': 50.0},
                {'stu_id': 700, 'stuadmno': 'ADM00210', 'stuname': 'RAGHU K', 'cla_id': 12, 'claname': 'II A', 'working_days': 20.0, 'present_days': 20.0,
                  'absent_sessions': 0, 'leave_sessions': 0, 'attendance_pct': 100.0},
                {'stu_id': 701, 'stuadmno': 'ADM00211', 'stuname': 'SELVI M', 'cla_id': 13, 'claname': 'II B', 'working_days': 20.0, 'present_days': 12.0,
                  'absent_sessions': 16, 'leave_sessions': 0, 'attendance_pct': 60.0},
              ],
            },
          'att_report_absentees' => [
              {'att_date': '2026-11-24', 'session_code': 'FN', 'stu_id': 683, 'stuadmno': 'ADM00202', 'stuname': 'MANOJ', 'cla_id': 10, 'claname': 'I A',
                'status_code': 'A', 'status_name': 'Absent'},
              {'att_date': '2026-11-24', 'session_code': 'FN', 'stu_id': 701, 'stuadmno': 'ADM00211', 'stuname': 'SELVI M', 'cla_id': 13, 'claname': 'II B',
                'status_code': 'A', 'status_name': 'Absent'},
            ],
          _ => reportRpc(fn, p),
        };

    Future<void> pick(WidgetTester t, String key, String item) async {
      await t.tap(find.byKey(ValueKey(key)));
      await t.pumpAndSettle();
      await t.tap(find.text(item).last);
      await t.pumpAndSettle();
    }

    testWidgets('summary: a standard keeps its sections; Shortage only is a tick', (t) async {
      await show(t, const AttendanceReportScreen(), stdRpc);
      expect(find.text('SELVI M'), findsOneWidget);
      expect(find.byType(FilterChip), findsNothing);
      await pick(t, 'rep-standard', 'II');
      expect(find.text('DHARSHINI S'), findsNothing);
      expect(find.text('MANOJ'), findsNothing);
      expect(find.text('RAGHU K'), findsOneWidget);
      expect(find.text('SELVI M'), findsOneWidget);
      // Shortage only: only SELVI (60%) of II is below 75%
      final tick = find.descendant(of: find.byKey(const ValueKey('rep-short')), matching: find.byType(Checkbox));
      expect(t.widget<Checkbox>(tick).value, isFalse);
      await t.tap(find.text('Shortage only'));
      await t.pumpAndSettle();
      expect(t.widget<Checkbox>(tick).value, isTrue);
      expect(find.text('RAGHU K'), findsNothing);
      expect(find.text('SELVI M'), findsOneWidget);
      // back to every standard: the tick stays, MANOJ (50%) comes back
      await pick(t, 'rep-standard', 'All standards');
      expect(find.text('MANOJ'), findsOneWidget);
      expect(find.text('DHARSHINI S'), findsNothing);
    });

    /// Ticks [items] in the open section panel and applies.
    Future<void> tickSections(WidgetTester t, String field, List<String> items) async {
      await t.tap(find.byKey(ValueKey(field)));
      await t.pumpAndSettle();
      for (final i in items) {
        await t.tap(find.widgetWithText(CheckboxListTile, i));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const ValueKey('multi-pick-apply')));
      await t.pumpAndSettle();
    }

    testWidgets('summary: sections are ticks -- only the standard\'s; one ticked is asked for alone', (t) async {
      final calls = await show(t, const AttendanceReportScreen(), stdRpc);
      await pick(t, 'rep-standard', 'II');
      await t.tap(find.byKey(const ValueKey('rep-section')));
      await t.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'II A'), findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, 'II B'), findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, 'I A'), findsNothing, reason: 'another standard');
      await t.tap(find.widgetWithText(CheckboxListTile, 'II B'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('multi-pick-apply')));
      await t.pumpAndSettle();
      expect(calls.lastWhere((c) => c.$1 == 'att_report_summary').$2['p_cla'], 13);
      expect(find.text('RAGHU K'), findsNothing);
      expect(find.text('SELVI M'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('rep-section')), matching: find.text('II B')), findsOneWidget);
      // another standard keeps no tick of II
      await pick(t, 'rep-standard', 'I');
      expect(find.descendant(of: find.byKey(const ValueKey('rep-section')), matching: find.text('All sections')), findsOneWidget);
      expect(find.text('MANOJ'), findsOneWidget);
    });

    testWidgets('the Section box is the same size as the Standard dropdown beside it', (t) async {
      await show(t, const AttendanceReportScreen(), stdRpc);
      for (final (tab, key) in const [(0, 'rep'), (1, 'day'), (2, 'abs'), (3, 'reg')]) {
        await t.tap(find.byKey(ValueKey('rep-tab-$tab')));
        await t.pumpAndSettle();
        final std = t.getRect(find.byKey(ValueKey('$key-standard')));
        final sec = t.getRect(find.byKey(ValueKey('$key-section')));
        expect(sec.height, moreOrLessEquals(std.height, epsilon: 0.01), reason: '$key: same height');
        expect(sec.width, moreOrLessEquals(std.width, epsilon: 0.01), reason: '$key: same width');
        expect(sec.top, moreOrLessEquals(std.top, epsilon: 0.01), reason: '$key: on one line');
      }
    });

    testWidgets('summary: no standard -- sections grouped by standard, a heading ticks its standard', (t) async {
      final calls = await show(t, const AttendanceReportScreen(), stdRpc);
      await t.tap(find.byKey(const ValueKey('rep-section')));
      await t.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'I A'), findsOneWidget);
      await t.tap(find.widgetWithText(CheckboxListTile, 'II'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('multi-pick-apply')));
      await t.pumpAndSettle();
      expect(calls.lastWhere((c) => c.$1 == 'att_report_summary').$2['p_cla'], isNull, reason: 'two sections: all asked for, kept here');
      expect(find.text('MANOJ'), findsNothing);
      expect(find.text('RAGHU K'), findsOneWidget);
      expect(find.text('SELVI M'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('rep-section')), matching: find.text('II A, II B')), findsOneWidget);
    });

    // Day-wise (user, 2026-11-27: "add day wise attendance report")
    Map<String, dynamic> dayOf(String date) => {
          'date': date,
          'today': '2026-11-24',
          'settings': settings,
          'sections': [
            {'cla_id': 10, 'claname': 'I A', 'courname': 'I', 'class_teacher': 'Lakshmi Narayanan R', 'strength': 30, 'in_year': true,
              'fn_working': true, 'an_working': true, 'day_type': 'WORKING', 'term_name': 'Term II',
              'fn': {'status': 'SUBMITTED', 'total': 30, 'present': 27, 'absent': 2, 'leave': 1},
              'an': {'status': 'DRAFT', 'total': 30, 'present': 28, 'absent': 2, 'leave': 0}},
            {'cla_id': 12, 'claname': 'II A', 'courname': 'II', 'strength': 20, 'in_year': true,
              'fn_working': true, 'an_working': true, 'day_type': 'WORKING', 'term_name': 'Term II',
              'fn': {'status': 'SUBMITTED', 'total': 20, 'present': 20, 'absent': 0, 'leave': 0}, 'an': null},
            {'cla_id': 13, 'claname': 'II B', 'courname': 'II', 'strength': 20, 'in_year': true,
              'fn_working': true, 'an_working': true, 'day_type': 'WORKING', 'term_name': 'Term II',
              'fn': {'status': 'LOCKED', 'total': 20, 'present': 10, 'absent': 10, 'leave': 0}, 'an': null},
          ],
        };

    Future<dynamic> dayRpc(String fn, Map<String, dynamic> p) async => fn == 'att_register_day' ? dayOf(p['p_date'] as String) : stdRpc(fn, p);

    for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
      testWidgets('day-wise at ${size.width.toInt()}: each section FN / AN, registers, subtotal and total', (t) async {
        await show(t, const AttendanceReportScreen(), dayRpc, size: size);
        await t.tap(find.byKey(const ValueKey('rep-tab-1')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Day-wise Attendance'), findsOneWidget);
        final banner = find.byKey(const ValueKey('day-banner'));
        expect(find.descendant(of: banner, matching: find.text('Tuesday, 24 November 2026')), findsOneWidget);
        expect(find.descendant(of: banner, matching: find.textContaining('Term II')), findsOneWidget);
        // I A: FN 27 of 30 = 90.0%, AN (draft) 28 of 30 = 93.3%
        final ia = find.byKey(const ValueKey('day-sec-10'));
        expect(find.descendant(of: ia, matching: find.text('90.0%')), findsOneWidget);
        expect(find.descendant(of: ia, matching: find.text('93.3%')), findsOneWidget);
        expect(find.descendant(of: ia, matching: find.text('FN Submitted')), findsOneWidget);
        expect(find.descendant(of: ia, matching: find.text('AN Draft')), findsOneWidget);
        expect(find.descendant(of: ia, matching: find.text('Lakshmi Narayanan R')), findsOneWidget);
        // II A: AN not entered
        final iia = find.byKey(const ValueKey('day-sec-12'));
        expect(find.descendant(of: iia, matching: find.text('AN Not entered')), findsOneWidget);
        expect(find.descendant(of: iia, matching: find.text('100%')), findsOneWidget);
        expect(find.descendant(of: find.byKey(const ValueKey('day-sec-13')), matching: find.text('FN Locked')), findsOneWidget);
        // II's two sections: FN 30 of 40 = 75.0%
        expect(find.descendant(of: find.byKey(const ValueKey('day-sub-II')), matching: find.text('75.0%')), findsOneWidget);
        expect(find.byKey(const ValueKey('day-sub-I')), findsNothing, reason: 'one section: no subtotal');
        // all: strength 70, FN 57 of 70 = 81.4%
        final total = find.byKey(const ValueKey('day-total'));
        expect(find.descendant(of: total, matching: find.text('All 3 sections')), findsOneWidget);
        expect(find.descendant(of: total, matching: find.text('70')), findsWidgets);
        expect(find.descendant(of: total, matching: find.text('81.4%')), findsOneWidget);
        final strip = find.byKey(const ValueKey('day-strip'));
        expect(find.descendant(of: strip, matching: find.textContaining('Registers not entered')), findsOneWidget);
        expect(find.descendant(of: strip, matching: find.textContaining('57 of 70')), findsOneWidget);
      });
    }

    testWidgets('day-wise: a standard keeps its sections; the days step back, not past today', (t) async {
      final calls = await show(t, const AttendanceReportScreen(), dayRpc);
      await t.tap(find.byKey(const ValueKey('rep-tab-1')));
      await t.pumpAndSettle();
      await pick(t, 'day-standard', 'II');
      expect(find.byKey(const ValueKey('day-sec-10')), findsNothing);
      expect(find.byKey(const ValueKey('day-sec-12')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('day-total')), matching: find.text('All 2 sections')), findsOneWidget);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('day-next'))).onPressed, isNull, reason: 'today is the last day');
      await t.tap(find.byKey(const ValueKey('day-prev')));
      await t.pumpAndSettle();
      expect(calls.lastWhere((c) => c.$1 == 'att_register_day').$2['p_date'], '2026-11-23');
      expect(find.text('Monday, 23 November 2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('day-sec-10')), findsNothing, reason: 'the standard stays picked');
      expect(t.widget<IconButton>(find.byKey(const ValueKey('day-next'))).onPressed, isNotNull);
    });

    testWidgets('absentees: a standard keeps its sections', (t) async {
      await show(t, const AttendanceReportScreen(), stdRpc);
      await t.tap(find.byKey(const ValueKey('rep-tab-2')));
      await t.pumpAndSettle();
      expect(find.text('MANOJ'), findsOneWidget);
      expect(find.text('SELVI M'), findsOneWidget);
      await pick(t, 'abs-standard', 'I');
      expect(find.text('MANOJ'), findsOneWidget);
      expect(find.text('SELVI M'), findsNothing);
      // ticks: II B alone
      await pick(t, 'abs-standard', 'All standards');
      await tickSections(t, 'abs-section', ['II B']);
      expect(find.text('MANOJ'), findsNothing);
      expect(find.text('SELVI M'), findsOneWidget);
    });

    // Monthly Register redesign (2026-11-26): the month fits, names whole
    // (admission no under them), counts on top, key at the foot.
    Future<dynamic> regRpc(String fn, Map<String, dynamic> p) async => switch (fn) {
          'att_report_register' => {
              'days': [
                for (var d = 1; d <= 30; d++)
                  {
                    'date': '2026-11-${d.toString().padLeft(2, '0')}',
                    'fn_working': DateTime(2026, 11, d).weekday != 7 && d != 14,
                    'an_working': DateTime(2026, 11, d).weekday != 7 && d != 14,
                    'day_type': d == 14 ? 'HOLIDAY' : (DateTime(2026, 11, d).weekday == 7 ? 'WEEKEND' : 'WORKING'),
                    'remarks': d == 14 ? "Children's Day" : null,
                  },
              ],
              'students': [
                {'stu_id': 1, 'stuadmno': 'ADM00810', 'stuname': 'ISHWARYA VIJAYAKUMAR RAJALAKSHMI',
                  'marks': {'2026-11-23 FN': 'P', '2026-11-23 AN': 'P', '2026-11-24 FN': 'A', '2026-11-24 AN': 'P'}, 'working_sessions': 4, 'present_sessions': 3},
                {'stu_id': 2, 'stuadmno': 'ADM00811', 'stuname': 'ADITHYA ELANGOVAN',
                  'marks': {'2026-11-23 FN': 'P', '2026-11-23 AN': 'P', '2026-11-24 FN': 'P', '2026-11-24 AN': 'P'}, 'working_sessions': 4, 'present_sessions': 4},
              ],
            },
          _ => reportRpc(fn, p),
        };

    for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
      testWidgets('monthly register at ${size.width.toInt()}: the month fits, names whole, counts and key', (t) async {
        await show(t, const AttendanceReportScreen(), regRpc, size: size);
        await t.tap(find.byKey(const ValueKey('rep-tab-3')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('November 2026'), findsOneWidget);
        expect(t.widget<IconButton>(find.byKey(const ValueKey('reg-next'))).onPressed, isNull, reason: 'no month after today\'s');
        expect(t.widget<IconButton>(find.byKey(const ValueKey('reg-prev'))).onPressed, isNotNull);
        // the 30th is on screen: the month needs no sideways scroll
        expect(t.getRect(find.byKey(const ValueKey('reg-day-30'))).right, lessThanOrEqualTo(size.width - 300));
        // the long name is whole, the admission no on its own line
        final name = find.text('ISHWARYA VIJAYAKUMAR RAJALAKSHMI');
        expect(name, findsOneWidget);
        expect(t.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse);
        expect(find.text('ADM00810'), findsOneWidget);
        // present days / working days and the %
        expect(find.text('1½ / 2'), findsOneWidget);
        expect(find.text('75.0%'), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);
        final strip = find.byKey(const ValueKey('reg-strip'));
        expect(find.descendant(of: strip, matching: find.textContaining('Registers not entered')), findsOneWidget);
        expect(find.byKey(const ValueKey('reg-key')), findsOneWidget);
        expect(find.text('Not entered'), findsOneWidget);
        expect(find.byTooltip("Holiday · Children's Day"), findsOneWidget);
      });
    }

    testWidgets('monthly register: sections are ticks; several show under their own headings', (t) async {
      final calls = await show(t, const AttendanceReportScreen(), stdRpc);
      List<Object?> asked() => [for (final c in calls) if (c.$1 == 'att_report_register') c.$2['p_cla']];
      await t.tap(find.byKey(const ValueKey('rep-tab-3')));
      await t.pumpAndSettle();
      expect(asked(), [10], reason: 'opens on the first section');
      expect(find.byKey(const ValueKey('reg-head-10')), findsNothing, reason: 'one section: no heading');
      // a new standard, nothing ticked: all its sections
      calls.clear();
      await pick(t, 'reg-standard', 'II');
      expect(asked().toSet(), {12, 13});
      expect(find.byKey(const ValueKey('reg-head-12')), findsOneWidget);
      expect(find.byKey(const ValueKey('reg-head-13')), findsOneWidget);
      // II B ticked alone
      calls.clear();
      await tickSections(t, 'reg-section', ['II B']);
      expect(asked(), [13]);
      expect(find.byKey(const ValueKey('reg-head-13')), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  group('menu', () {
    test('an ATTENDANCE section with the four menus the server checks', () {
      final items = kAppNavItems.where((i) => i.section == 'ATTENDANCE').map((i) => i.label).toList();
      // The report last, in its Reports group (user, 2026-12-14: "group reports inside their menu").
      expect(items, ['Attendance Entry', 'Leave & Out-pass', 'Attendance Setup', 'Attendance Report']);
      expect(kSectionMeta.containsKey('ATTENDANCE'), isTrue);
      expect(kModuleOfSection['ATTENDANCE']?.$1, 'ATT');
    });

    test('it comes right after Staff', () {
      final sections = <String>[];
      for (final i in kAppNavItems) {
        if (sections.isEmpty || sections.last != i.section) sections.add(i.section);
      }
      expect(sections.indexOf('ATTENDANCE'), sections.indexOf('STAFF') + 1);
    });

    test('a college does not get it', () {
      for (final l in const ['Attendance Entry', 'Leave & Out-pass', 'Attendance Report', 'Attendance Setup']) {
        expect(kCollegeHiddenSubItems.contains(l), isTrue, reason: l);
      }
    });
  });
}
