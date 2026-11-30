import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/attendance_service.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_multi_pick.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/pill_tab.dart';
import 'attendance_common.dart';

/// ATTENDANCE REPORT (school_attendance_api.sql, 'Attendance Report' menu),
/// from submitted registers only:
///   Summary           each student's working / present days and % for a term
///                     or the whole year; Shortage only = below the school's
///                     minimum %
///   Day-wise          one day, section by section: strength, FN / AN
///                     present, absent, leave, %, registers entered; totals
///   Absentees         every session missed between two dates, with the
///                     parent's mobile
///   Monthly Register  one section's month: FN / AN marks per day
/// Each exports to Excel.
class AttendanceReportScreen extends StatefulWidget {
  const AttendanceReportScreen({super.key});

  @override
  State<AttendanceReportScreen> createState() => _AttendanceReportScreenState();
}

class _AttendanceReportScreenState extends State<AttendanceReportScreen> {
  int _tab = 0;
  Map<String, dynamic>? _l;
  String? _error;

  @override
  void initState() {
    super.initState();
    AttendanceService.lookups().then((l) {
      if (mounted) setState(() => _l = l);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = friendlyError(e));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Wrap(spacing: PillTab.gap(context), children: [
          PillTab(key: const ValueKey('rep-tab-0'), icon: 'chart-1', label: 'Summary', selected: _tab == 0, onTap: () => setState(() => _tab = 0)),
          PillTab(key: const ValueKey('rep-tab-1'), icon: 'calendar-tick', label: 'Day-wise', selected: _tab == 1, onTap: () => setState(() => _tab = 1)),
          PillTab(key: const ValueKey('rep-tab-2'), icon: 'user-remove', label: 'Absentees', selected: _tab == 2, onTap: () => setState(() => _tab = 2)),
          PillTab(key: const ValueKey('rep-tab-3'), icon: 'grid-1', label: 'Monthly Register', selected: _tab == 3, onTap: () => setState(() => _tab = 3)),
        ]),
      ),
      SizedBox(height: 6.h),
      Expanded(
        child: _error != null
            ? Container(decoration: AppUI.card(), child: AppUI.empty(title: 'Could not load the report', why: _error, icon: 'warning-2'))
            : l == null
                ? Container(decoration: AppUI.card(), child: const AppLoading())
                : switch (_tab) {
                    0 => _SummaryTab(l: l),
                    1 => _DayTab(l: l),
                    2 => _AbsenteesTab(l: l),
                    _ => _RegisterTab(l: l),
                  },
      ),
    ]);
  }
}

List<Map<String, dynamic>> _list(Map<String, dynamic> l, String k) => [
      for (final x in (l[k] as List? ?? const []))
        if (x is Map) Map<String, dynamic>.from(x),
    ];

List<Map<String, dynamic>> _setUpSections(Map<String, dynamic> l) => [for (final s in _list(l, 'sections')) if (s['set_up'] == true) s];

/// The standards that take attendance (have a set-up section), in order.
List<(int, String)> _standards(Map<String, dynamic> l) {
  final seen = <int>{};
  final out = <(int, String)>[];
  for (final s in _setUpSections(l)) {
    final c = attIntOrNull(s['cour_id']);
    if (c != null && seen.add(c)) out.add((c, attText(s['courname'])));
  }
  return out;
}

/// The set-up sections of standard [cour]; every one when [cour] is null.
List<Map<String, dynamic>> _sectionsOf(Map<String, dynamic> l, int? cour) =>
    [for (final s in _setUpSections(l)) if (cour == null || attIntOrNull(s['cour_id']) == cour) s];

/// The section ids of standard [cour], or null (no standard picked).
Set<int>? _claIdsOf(Map<String, dynamic> l, int? cour) => cour == null ? null : {for (final s in _sectionsOf(l, cour)) attInt(s['cla_id'])};

/// The rows to keep for the Standard + ticked sections filter, or null for
/// all: ticked sections win; none ticked = every section of the standard.
Set<int>? _keepClas(Map<String, dynamic> l, int? cour, Set<int> clas) => clas.isNotEmpty ? clas : _claIdsOf(l, cour);

/// The Standard filter, then the sections as ticks (user, 2026-11-26: "check
/// box for section dropdown when i select standard"): the same pick panel as
/// the other reports' many-choice filters. A standard lists only its
/// sections; with no standard the sections come grouped by standard (a
/// heading ticks its whole standard). Nothing ticked = all sections. A new
/// standard keeps only the ticks among its own sections. [anyStandard]
/// false (the Monthly Register, user: "monthly also"): a standard must be
/// picked -- no "All standards".
List<Widget> _standardTicks(BuildContext context, Map<String, dynamic> l, int? cour, Set<int> clas, void Function(int? cour, Set<int> clas) onChanged,
    {required String key, bool anyStandard = true}) {
  final secs = _sectionsOf(l, cour);
  final names = {for (final s in secs) attInt(s['cla_id']): attText(s['claname'])};
  final picked = [for (final s in secs) if (clas.contains(attInt(s['cla_id']))) names[attInt(s['cla_id'])]!];
  final label = picked.isEmpty ? 'All sections' : (picked.length <= 2 ? picked.join(', ') : '${picked.length} sections');
  Future<void> open(BuildContext field) async {
    final stds = _standards(l);
    final got = await showAppMultiPick<int>(
      context,
      anchor: field,
      title: 'Select Sections',
      searchHint: 'Search section',
      selected: clas,
      groups: cour != null
          ? [('', [for (final s in secs) (attInt(s['cla_id']), attText(s['claname']))])]
          : [
              for (final st in stds) (st.$2, [for (final s in _sectionsOf(l, st.$1)) (attInt(s['cla_id']), attText(s['claname']))]),
            ],
    );
    if (got == null) return;
    // every one ticked is the same as none: all sections
    onChanged(cour, got.length == secs.length ? <int>{} : got);
  }

  return [
    SizedBox(
      width: 150.w,
      child: _drop<int?>(context, cour, [if (anyStandard) (null, 'All standards'), for (final s in _standards(l)) (s.$1, s.$2)], (v) {
        final mine = _claIdsOf(l, v);
        onChanged(v, mine == null ? clas : clas.intersection(mine));
      }, hint: 'Standard', key: ValueKey('$key-standard')),
    ),
    SizedBox(
      width: 150.w,
      child: Builder(
        builder: (field) => InkWell(
          key: ValueKey('$key-section'),
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          onTap: () => open(field),
          // built like the dropdowns beside it (same box, text and arrow), so
          // the two read as a pair: the arrow sits in the row -- as a suffix
          // icon it would take 48px and make this box taller (user's circle,
          // 2026-11-26)
          child: InputDecorator(
            decoration: AppUI.field(context, 'Section', filled: clas.isNotEmpty, dense: true),
            child: Row(children: [
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.fieldText(context))),
              // the dropdowns' own arrow: Flutter's default, 24px
              Icon(Icons.arrow_drop_down, size: 24, color: Colors.grey.shade700),
            ]),
          ),
        ),
      ),
    ),
  ];
}


Widget _drop<T>(BuildContext context, T? value, List<(T, String)> items, ValueChanged<T?> onChanged, {String hint = 'Select', Key? key}) => AppDropdownField<T>(
      key: key,
      initialValue: items.any((i) => i.$1 == value) ? value : null,
      isExpanded: true,
      decoration: AppUI.field(context, hint, filled: value != null, dense: true),
      style: AppUI.fieldText(context),
      items: [for (final i in items) DropdownMenuItem(value: i.$1, child: Text(i.$2, overflow: TextOverflow.ellipsis))],
      onChanged: onChanged,
    );

Widget _exportButton(BuildContext context, bool enabled, Future<String?> Function() run) => OutlinedButton.icon(
      style: AppUI.secondary(context),
      onPressed: !enabled
          ? null
          : () async {
              try {
                final p = await run();
                if (p != null && context.mounted) attSnack(context, 'Saved to $p');
              } catch (e) {
                if (context.mounted) attError(context, e);
              }
            },
      icon: const Icon(Icons.download, size: 16),
      label: const Text('Excel'),
    );

// ── Summary ──────────────────────────────────────────────────────────────────
class _SummaryTab extends StatefulWidget {
  final Map<String, dynamic> l;
  const _SummaryTab({required this.l});

  @override
  State<_SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<_SummaryTab> {
  int? _term;
  int? _cour;
  Set<int> _clas = {};
  bool _shortOnly = false;
  List<Map<String, dynamic>> _rows = const [];
  double _min = 75;
  bool _loading = true;
  String? _error;

  /// One section ticked: the server is asked for it alone; otherwise for
  /// every section, and the list keeps the ticked ones / the standard's.
  int? get _one => _clas.length == 1 ? _clas.first : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await AttendanceService.summary(termId: _term, claId: _one);
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in (r['rows'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
        _min = double.tryParse('${r['min_pct']}') ?? 75;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  double _pct(Map<String, dynamic> r) => double.tryParse('${r['attendance_pct']}') ?? 0;

  /// [x] Shortage only (n): ticked, the list keeps the students below the
  /// minimum. The whole label ticks it too.
  Widget _shortTick(int below) => InkWell(
        key: const ValueKey('rep-short'),
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        onTap: () => setState(() => _shortOnly = !_shortOnly),
        child: Padding(
          padding: EdgeInsets.only(right: 8.w),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(
              value: _shortOnly,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: (v) => setState(() => _shortOnly = v ?? false),
            ),
            Text('Shortage only', style: AppUI.body.copyWith(fontSize: 13.sp, fontWeight: FontWeight.w600)),
            SizedBox(width: 6.w),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 7.w, vertical: 1.h),
              decoration: BoxDecoration(color: below > 0 ? AppColors.errorBg : AppColors.sunken, borderRadius: BorderRadius.circular(999)),
              child: Text('$below',
                  style: TextStyle(fontSize: 11.5.sp, fontWeight: FontWeight.w800, color: below > 0 ? AppColors.error : AppColors.ink3)),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final streams = {for (final s in _list(widget.l, 'streams')) attInt(s['academic_year_id']): attText(s['stream_code'])};
    final terms = [
      (null as int?, 'Whole year'),
      for (final t in _list(widget.l, 'terms')) (attInt(t['term_id']) as int?, '${attText(t['term_name'])} (${streams[attInt(t['academic_year_id'])] ?? ''})'),
    ];
    // the ticked sections, or the standard's when none is ticked
    final keep = _keepClas(widget.l, _cour, _clas);
    final all = keep == null ? _rows : _rows.where((r) => keep.contains(attInt(r['cla_id']))).toList();
    final rows = _shortOnly ? all.where((r) => _pct(r) < _min).toList() : all;
    final below = all.where((r) => _pct(r) < _min).length;
    final avg = all.isEmpty ? 0.0 : all.fold<double>(0, (a, r) => a + _pct(r)) / all.length;
    return AttCard(
      icon: 'chart-1',
      title: 'Attendance Summary',
      subtitle: 'From submitted registers. Minimum ${_min.toStringAsFixed(_min % 1 == 0 ? 0 : 2)}% (Attendance Setup -> Settings).',
      trailing: [
        SizedBox(width: 180.w, child: _drop<int?>(context, _term, terms, (v) {
          setState(() => _term = v);
          _load();
        }, key: const ValueKey('rep-term'))),
        ..._standardTicks(context, widget.l, _cour, _clas, (cour, clas) {
          final was = _one;
          setState(() {
            _cour = cour;
            _clas = clas;
          });
          if (_one != was) _load();
        }, key: 'rep'),
        // a tick, not a chip: it reads as "show only these" (user, 2026-11-26)
        _shortTick(below),
        _exportButton(
            context,
            rows.isNotEmpty,
            () => exportAttTable('Attendance Summary', [
                  'S.No', 'Adm No', 'Student', 'Section', 'Working days', 'Present days', 'Absent sessions', 'Leave sessions', 'Attendance %',
                ], [
                  for (var i = 0; i < rows.length; i++)
                    [
                      i + 1,
                      attText(rows[i]['stuadmno']),
                      attText(rows[i]['stuname']),
                      attText(rows[i]['claname']),
                      double.tryParse('${rows[i]['working_days']}'),
                      double.tryParse('${rows[i]['present_days']}'),
                      attInt(rows[i]['absent_sessions']),
                      attInt(rows[i]['leave_sessions']),
                      _pct(rows[i]),
                    ],
                ])),
      ],
      child: _loading
          ? const AppLoading()
          : _error != null
              ? AppUI.empty(title: 'Could not load the summary', why: _error, icon: 'warning-2')
              : _rows.isEmpty
                  ? AppUI.empty(title: 'Nothing submitted yet', why: 'The summary counts submitted registers.', icon: 'chart-1')
                  : all.isEmpty
                  ? AppUI.empty(title: 'Nothing submitted for this standard yet', why: 'The summary counts submitted registers.', icon: 'chart-1')
                  : Column(children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 10.h),
                        child: Wrap(spacing: 8.w, runSpacing: 8.h, children: [
                          attCount('Students', all.length, AppColors.ink2),
                          attCount('Average', '${avg.toStringAsFixed(1)}%', AppColors.primary),
                          attCount('Below minimum', below, AppColors.error),
                        ]),
                      ),
                      attHeadRow([
                        AppUI.th('S.No'),
                        AppUI.th('Adm No', flex: 2),
                        AppUI.th('Student', flex: 4),
                        AppUI.th('Section', flex: 2),
                        AppUI.th('Working days', flex: 2, align: TextAlign.right),
                        AppUI.th('Present days', flex: 2, align: TextAlign.right),
                        AppUI.th('Absent', flex: 2, align: TextAlign.right),
                        AppUI.th('Leave', flex: 2, align: TextAlign.right),
                        AppUI.th('%', flex: 2, align: TextAlign.right),
                      ]),
                      Expanded(
                        child: ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) {
                            final r = rows[i];
                            final low = _pct(r) < _min;
                            return Container(
                              color: low ? AppColors.errorBg : (i.isEven ? Colors.white : AppColors.surface),
                              padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 8.h),
                              child: Row(children: [
                                Expanded(child: Text('${i + 1}', style: AppUI.cell)),
                                Expanded(flex: 2, child: Text(attText(r['stuadmno']), style: AppUI.mono)),
                                Expanded(flex: 4, child: Text(attText(r['stuname']), style: AppUI.cell, overflow: TextOverflow.ellipsis)),
                                Expanded(flex: 2, child: Text(attText(r['claname']), style: AppUI.cell)),
                                Expanded(flex: 2, child: Text(attText(r['working_days']), textAlign: TextAlign.right, style: AppUI.money)),
                                Expanded(flex: 2, child: Text(attText(r['present_days']), textAlign: TextAlign.right, style: AppUI.money)),
                                Expanded(flex: 2, child: Text('${attInt(r['absent_sessions'])}', textAlign: TextAlign.right, style: AppUI.money)),
                                Expanded(flex: 2, child: Text('${attInt(r['leave_sessions'])}', textAlign: TextAlign.right, style: AppUI.money)),
                                Expanded(
                                  flex: 2,
                                  child: Text('${_pct(r).toStringAsFixed(2)}%',
                                      textAlign: TextAlign.right, style: AppUI.money.copyWith(color: low ? AppColors.error : AppColors.primary)),
                                ),
                              ]),
                            );
                          },
                        ),
                      ),
                    ]),
    );
  }
}

// ── Absentees ────────────────────────────────────────────────────────────────
class _AbsenteesTab extends StatefulWidget {
  final Map<String, dynamic> l;
  const _AbsenteesTab({required this.l});

  @override
  State<_AbsenteesTab> createState() => _AbsenteesTabState();
}

class _AbsenteesTabState extends State<_AbsenteesTab> {
  late DateTime _from = attParse(widget.l['today']) ?? attOnly(DateTime.now());
  late DateTime _to = _from;
  int? _cour;
  Set<int> _clas = {};
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;

  /// One section ticked: asked for alone; otherwise every section, kept below.
  int? get _one => _clas.length == 1 ? _clas.first : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await AttendanceService.absentees(_from, _to, claId: _one);
      if (mounted) {
        setState(() {
          _rows = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // the ticked sections, or the standard's when none is ticked
    final keep = _keepClas(widget.l, _cour, _clas);
    final rows = keep == null ? _rows : _rows.where((r) => keep.contains(attInt(r['cla_id']))).toList();
    return AttCard(
      icon: 'user-remove',
      title: 'Absentees',
      subtitle: 'Every session missed (absent, leave ...) in submitted registers -- at most three months at a time',
      trailing: [
        SizedBox(width: 160.w, child: AttDateField(key: const ValueKey('abs-from'), value: _from, onPicked: (d) {
          setState(() {
            _from = d;
            if (_to.isBefore(d)) _to = d;
          });
          _load();
        })),
        Text('to', style: AppUI.muted),
        SizedBox(width: 160.w, child: AttDateField(value: _to, first: _from, onPicked: (d) {
          setState(() => _to = d);
          _load();
        })),
        ..._standardTicks(context, widget.l, _cour, _clas, (cour, clas) {
          final was = _one;
          setState(() {
            _cour = cour;
            _clas = clas;
          });
          if (_one != was) _load();
        }, key: 'abs'),
        _exportButton(
            context,
            rows.isNotEmpty,
            () => exportAttTable('Absentees', ['Date', 'Session', 'Adm No', 'Student', 'Section', 'Status', 'Remarks', 'Parent mobile'], [
                  for (final r in rows)
                    [attShow(r['att_date']), attText(r['session_code']), attText(r['stuadmno']), attText(r['stuname']), attText(r['claname']),
                      attText(r['status_name']), attText(r['remarks']), attText(r['mobile'])],
                ])),
      ],
      child: _loading
          ? const AppLoading()
          : _error != null
              ? AppUI.empty(title: 'Could not load absentees', why: _error, icon: 'warning-2')
              : rows.isEmpty
                  ? AppUI.empty(title: 'Nobody missed a session on these dates', icon: 'user-remove')
                  : Column(children: [
                      attHeadRow([
                        AppUI.th('Date', flex: 2),
                        AppUI.th('Session'),
                        AppUI.th('Adm No', flex: 2),
                        AppUI.th('Student', flex: 4),
                        AppUI.th('Section', flex: 2),
                        AppUI.th('Status', flex: 3),
                        AppUI.th('Remarks', flex: 3),
                        AppUI.th('Parent mobile', flex: 2),
                      ]),
                      Expanded(
                        child: ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) {
                            final r = rows[i];
                            return Container(
                              color: i.isEven ? Colors.white : AppColors.surface,
                              padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 8.h),
                              child: Row(children: [
                                Expanded(flex: 2, child: Text(attShow(r['att_date']), style: AppUI.cell)),
                                Expanded(child: Text(attText(r['session_code']), style: AppUI.cell)),
                                Expanded(flex: 2, child: Text(attText(r['stuadmno']), style: AppUI.mono)),
                                Expanded(flex: 4, child: Text(attText(r['stuname']), style: AppUI.cell, overflow: TextOverflow.ellipsis)),
                                Expanded(flex: 2, child: Text(attText(r['claname']), style: AppUI.cell)),
                                Expanded(flex: 3, child: Text(attText(r['status_name']), style: AppUI.cell)),
                                Expanded(flex: 3, child: Text(attText(r['remarks']), style: AppUI.muted, overflow: TextOverflow.ellipsis)),
                                Expanded(flex: 2, child: Text(attText(r['mobile']), style: AppUI.mono)),
                              ]),
                            );
                          },
                        ),
                      ),
                    ]),
    );
  }
}

// ── Day-wise ─────────────────────────────────────────────────────────────────
/// One day's attendance, section by section (user, 2026-11-27: "add day wise
/// attendance report"): each section's strength, its FN and AN present /
/// absent / leave / % from the registers and whether each register is
/// entered; a subtotal per standard (with more than one section) and the
/// total of all shown at the foot. ‹ › walks the days, Excel saves the table.
/// Same server call as Attendance Entry's day list (att_register_day, open
/// to the Attendance Report menu too).
class _DayTab extends StatefulWidget {
  final Map<String, dynamic> l;
  const _DayTab({required this.l});

  @override
  State<_DayTab> createState() => _DayTabState();
}

/// A section's (or a total's) day: strength and the two sessions' counts.
class _DayCounts {
  int strength = 0;
  final Map<String, List<int>> s = {'FN': [0, 0, 0, 0], 'AN': [0, 0, 0, 0]}; // present, absent, leave, marked
  void addSheet(String ses, Map? sh) {
    if (sh == null) return;
    final v = s[ses]!;
    v[0] += attInt(sh['present']);
    v[1] += attInt(sh['absent']);
    v[2] += attInt(sh['leave']);
    v[3] += attInt(sh['total']);
  }

  void add(_DayCounts o) {
    strength += o.strength;
    for (final k in const ['FN', 'AN']) {
      for (var i = 0; i < 4; i++) {
        s[k]![i] += o.s[k]![i];
      }
    }
  }

  /// Present of those marked, or null when nobody was marked.
  double? pct(String ses) => s[ses]![3] == 0 ? null : s[ses]![0] * 100 / s[ses]![3];
}

class _DayTabState extends State<_DayTab> {
  late final DateTime _today = attParse(widget.l['today']) ?? attOnly(DateTime.now());
  late DateTime _day = _today;
  int? _cour;
  Set<int> _clas = {};
  List<Map<String, dynamic>> _secs = const [];
  bool _loading = true;
  String? _error;
  int _ask = 0;

  static const _kWeekdaysLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ask = ++_ask;
    setState(() => _loading = true);
    try {
      final r = await AttendanceService.registerDay(_day);
      if (!mounted || ask != _ask) return;
      setState(() {
        _secs = _list(r, 'sections');
        _error = null;
      });
    } catch (e) {
      if (mounted && ask == _ask) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted && ask == _ask) setState(() => _loading = false);
    }
  }

  DateTime? get _first {
    final y = widget.l['year'];
    return y is Map ? attParse(y['start']) : null;
  }

  void _go(DateTime d) {
    setState(() => _day = attOnly(d));
    _load();
  }

  double get _minPct {
    final st = widget.l['settings'];
    return (st is Map ? double.tryParse('${st['min_attendance_pct']}') : null) ?? 75;
  }

  /// The sections shown: the ticked ones, or the standard's, or all.
  List<Map<String, dynamic>> get _shown {
    final keep = _keepClas(widget.l, _cour, _clas);
    return keep == null ? _secs : [for (final s in _secs) if (keep.contains(attInt(s['cla_id']))) s];
  }

  _DayCounts _countsOf(Map<String, dynamic> s) => _DayCounts()
    ..strength = attInt(s['strength'])
    ..addSheet('FN', s['fn'] is Map ? s['fn'] as Map : null)
    ..addSheet('AN', s['an'] is Map ? s['an'] as Map : null);

  bool _works(Map<String, dynamic> s, String ses) => s['in_year'] != false && s[ses == 'FN' ? 'fn_working' : 'an_working'] == true;

  /// A register's state: Submitted / Locked / Draft / Not entered, or null
  /// when the session is not worked.
  String? _state(Map<String, dynamic> s, String ses) {
    if (!_works(s, ses)) return null;
    final sh = s[ses.toLowerCase()];
    if (sh is! Map) return 'Not entered';
    return switch (attText(sh['status'])) { 'SUBMITTED' => 'Submitted', 'LOCKED' => 'Locked', 'DRAFT' => 'Draft', final x => x };
  }

  /// The standards in the order the sections come, each with its sections.
  List<(String, List<Map<String, dynamic>>)> _groups(List<Map<String, dynamic>> secs) {
    final out = <(String, List<Map<String, dynamic>>)>[];
    for (final s in secs) {
      final std = attText(s['courname']);
      if (out.isEmpty || out.last.$1 != std) out.add((std, []));
      out.last.$2.add(s);
    }
    return out;
  }

  String _pctText(double? p) => p == null ? '-' : '${p.toStringAsFixed(p == 100 ? 0 : 1)}%';

  Future<String?> _export() {
    final secs = _shown;
    final rows = <List<Object?>>[];
    List<Object?> line(String std, String sec, _DayCounts c, {String fnReg = '', String anReg = ''}) => [
          std, sec, c.strength,
          for (final k in const ['FN', 'AN']) ...[c.s[k]![0], c.s[k]![1], c.s[k]![2], c.pct(k) == null ? null : double.parse(c.pct(k)!.toStringAsFixed(2))],
          fnReg, anReg,
        ];
    final total = _DayCounts();
    for (final (std, list) in _groups(secs)) {
      final sub = _DayCounts();
      for (final s in list) {
        final c = _countsOf(s);
        sub.add(c);
        rows.add(line(std, attText(s['claname']), c, fnReg: _state(s, 'FN') ?? 'No session', anReg: _state(s, 'AN') ?? 'No session'));
      }
      if (list.length > 1) rows.add(line(std, '$std total', sub));
      total.add(sub);
    }
    rows.add(line('', 'All sections', total));
    return exportAttTable('Day-wise attendance ${attDate(_day)}', [
      'Standard', 'Section', 'Strength',
      'FN Present', 'FN Absent', 'FN Leave', 'FN %',
      'AN Present', 'AN Absent', 'AN Leave', 'AN %',
      'FN Register', 'AN Register',
    ], rows);
  }

  // ── the day bar ──────────────────────────────────────────────────────────
  /// ‹ [date] › Today: from the start of the year up to today.
  Widget _dayBar() {
    final first = _first;
    final canBack = first == null || _day.isAfter(first);
    final canOn = _day.isBefore(_today);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
          key: const ValueKey('day-prev'),
          tooltip: 'Previous day',
          visualDensity: VisualDensity.compact,
          onPressed: canBack ? () => _go(_day.subtract(const Duration(days: 1))) : null,
          icon: const Icon(Icons.chevron_left)),
      SizedBox(width: 160.w, child: AttDateField(key: const ValueKey('day-date'), value: _day, first: first, last: _today, onPicked: _go)),
      IconButton(
          key: const ValueKey('day-next'),
          tooltip: 'Next day',
          visualDensity: VisualDensity.compact,
          onPressed: canOn ? () => _go(_day.add(const Duration(days: 1))) : null,
          icon: const Icon(Icons.chevron_right)),
      OutlinedButton(
          key: const ValueKey('day-today'), style: AppUI.secondary(context), onPressed: canOn ? () => _go(_today) : null, child: const Text('Today')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final secs = _shown;
    return AttCard(
      icon: 'calendar-tick',
      title: 'Day-wise Attendance',
      subtitle: 'Each section\'s day from its registers: FN and AN present, absent, leave and %',
      trailing: [
        ..._standardTicks(context, widget.l, _cour, _clas, (cour, clas) => setState(() {
              _cour = cour;
              _clas = clas;
            }), key: 'day'),
        _dayBar(),
        _exportButton(context, secs.isNotEmpty && !_loading, _export),
      ],
      child: _loading
          ? const AppLoading()
          : _error != null
              ? AppUI.empty(title: 'Could not load the day', why: _error, icon: 'warning-2')
              : secs.isEmpty
                  ? AppUI.empty(title: 'No sections take attendance yet', icon: 'calendar-tick')
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _banner(secs),
                      _strip(secs),
                      _head(),
                      Expanded(child: _table(secs)),
                      _totalRow(secs),
                    ]),
    );
  }

  /// "Thursday, 26 November 2026 · TERM 1" -- or what the day is when it is
  /// not a working day.
  Widget _banner(List<Map<String, dynamic>> secs) {
    final s = secs.first;
    final off = !secs.any((x) => _works(x, 'FN') || _works(x, 'AN'));
    final type = attText(s['day_type']);
    final what = [
      if (s['in_year'] == false) 'Not inside a term',
      if (off && type.isNotEmpty && type != 'WORKING') kAttDayTypes[type] ?? type,
      if (off && type == 'WORKING' && s['in_year'] != false) 'No session today',
      if (attText(s['remarks']).isNotEmpty) attText(s['remarks']),
      if (!off && attText(s['term_name']).isNotEmpty) attText(s['term_name']),
    ].join(' · ');
    return Container(
      key: const ValueKey('day-banner'),
      margin: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 0),
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
      decoration: BoxDecoration(
        color: off ? AppColors.goldSoft : AppColors.primaryTint,
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        border: Border.all(color: off ? AppColors.goldLine : AppColors.primaryLine),
      ),
      child: Row(children: [
        AppIcon.linear(off ? 'calendar-remove' : 'calendar-tick', size: 18, color: off ? AppColors.goldInk : AppColors.primary),
        SizedBox(width: 10.w),
        Text('${_kWeekdaysLong[_day.weekday - 1]}, ${_day.day} ${_kMonthNames[_day.month - 1]} ${_day.year}',
            style: AppUI.label.copyWith(fontSize: 14.sp, color: off ? AppColors.goldInk : AppColors.primaryText)),
        if (what.isNotEmpty) ...[
          SizedBox(width: 10.w),
          Flexible(
            child: Text(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.body.copyWith(fontSize: 13.sp, color: off ? AppColors.goldInk : AppColors.ink2)),
          ),
        ],
        if (attOnly(_day) == _today) ...[SizedBox(width: 10.w), AppUI.chip('Today', AppStatus.info)],
      ]),
    );
  }

  /// Sections · strength · FN / AN present of marked (%) · registers not entered.
  Widget _strip(List<Map<String, dynamic>> secs) {
    final total = _DayCounts();
    var missing = 0, worked = 0;
    for (final s in secs) {
      total.add(_countsOf(s));
      for (final ses in const ['FN', 'AN']) {
        final st = _state(s, ses);
        if (st != null) worked++;
        if (st == 'Not entered') missing++;
      }
    }
    String ses(String k) => total.s[k]![3] == 0 ? '-' : '${total.s[k]![0]} of ${total.s[k]![3]} (${_pctText(total.pct(k))})';
    return Padding(
      key: const ValueKey('day-strip'),
      padding: EdgeInsets.fromLTRB(16.w, 10.h, 16.w, 10.h),
      child: Wrap(spacing: 8.w, runSpacing: 8.h, children: [
        attCount('Sections', secs.length, AppColors.ink2),
        attCount('Strength', total.strength, AppColors.ink2),
        attCount('FN present', ses('FN'), AppColors.primary),
        attCount('AN present', ses('AN'), AppColors.primary),
        attCount('Absent', '${total.s['FN']![1]} FN · ${total.s['AN']![1]} AN', AppColors.error),
        if (worked > 0)
          missing > 0
              ? attCount(missing == 1 ? 'Register not entered' : 'Registers not entered', missing, AppColors.goldDark)
              : attCount('Registers', 'all entered', AppColors.teal),
      ]),
    );
  }

  // ── the table ────────────────────────────────────────────────────────────
  static const _fSec = 5, _fNum = 2, _fReg = 5;

  Widget _num(String text, {Color? color, bool bold = false, int flex = _fNum}) => Expanded(
        flex: flex,
        child: Text(text, textAlign: TextAlign.right, style: AppUI.money.copyWith(color: color, fontWeight: bold ? FontWeight.w800 : null)),
      );

  Widget _head() => Container(
        key: const ValueKey('day-head'),
        padding: EdgeInsets.symmetric(horizontal: 16.w),
        decoration: AppUI.tableHeadBar,
        child: Column(children: [
          // the sessions over their four columns
          Row(children: [
            const Expanded(flex: _fSec + _fNum, child: SizedBox()),
            for (final s in const ['FORENOON (FN)', 'AFTERNOON (AN)'])
              Expanded(
                flex: _fNum * 4,
                child: Container(
                  margin: const EdgeInsets.only(left: 12, top: 6),
                  padding: const EdgeInsets.only(bottom: 3),
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.lineStrong))),
                  child: Text(s, textAlign: TextAlign.center, style: AppUI.tableHead),
                ),
              ),
            const Expanded(flex: _fReg, child: SizedBox()),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              AppUI.th('Section', flex: _fSec),
              AppUI.th('Strength', flex: _fNum, align: TextAlign.right),
              for (var i = 0; i < 2; i++) ...[
                AppUI.th('Present', flex: _fNum, align: TextAlign.right),
                AppUI.th('Absent', flex: _fNum, align: TextAlign.right),
                AppUI.th('Leave', flex: _fNum, align: TextAlign.right),
                AppUI.th('%', flex: _fNum, align: TextAlign.right),
              ],
              Expanded(flex: _fReg, child: Padding(padding: const EdgeInsets.only(left: 16), child: Text('REGISTERS', style: AppUI.tableHead))),
            ]),
          ),
        ]),
      );

  Widget _table(List<Map<String, dynamic>> secs) {
    final items = <Widget>[];
    for (final (std, list) in _groups(secs)) {
      final sub = _DayCounts();
      for (final s in list) {
        final c = _countsOf(s);
        sub.add(c);
        items.add(_secRow(s, c));
      }
      if (list.length > 1) items.add(_sumRow('$std total', sub, key: ValueKey('day-sub-$std'), tint: AppColors.primaryTint));
    }
    return ListView(children: items);
  }

  /// The four numbers of a session: present, absent, leave, % -- or a dash
  /// when the session is not worked / nothing is marked yet.
  List<Widget> _session(_DayCounts c, String ses, bool works, {bool bold = false}) {
    if (!works && c.s[ses]![3] == 0) {
      return [for (var i = 0; i < 4; i++) _num('-', color: AppColors.faint)];
    }
    final v = c.s[ses]!;
    final p = c.pct(ses);
    return [
      _num(v[3] == 0 ? '-' : '${v[0]}', bold: bold),
      _num(v[3] == 0 ? '-' : '${v[1]}', color: v[1] > 0 ? AppColors.error : null, bold: bold),
      _num(v[3] == 0 ? '-' : '${v[2]}', color: v[2] > 0 ? AppColors.goldDark : null, bold: bold),
      _num(_pctText(p), color: p == null ? AppColors.faint : (p < _minPct ? AppColors.error : AppColors.primary), bold: true),
    ];
  }

  Widget _secRow(Map<String, dynamic> s, _DayCounts c) {
    final teacher = attText(s['class_teacher']);
    return Container(
      key: ValueKey('day-sec-${attInt(s['cla_id'])}'),
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 7.h),
      decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(children: [
        Expanded(
          flex: _fSec,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(attText(s['claname']), style: AppUI.cell.copyWith(fontWeight: FontWeight.w700)),
            if (teacher.isNotEmpty) Text(teacher, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 11.5.sp)),
          ]),
        ),
        _num('${c.strength}'),
        ..._session(c, 'FN', _works(s, 'FN')),
        ..._session(c, 'AN', _works(s, 'AN')),
        Expanded(
          flex: _fReg,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final ses in const ['FN', 'AN']) _regTag(ses, _state(s, ses)),
            ]),
          ),
        ),
      ]),
    );
  }

  /// "FN Submitted" in the state's colour; "FN -" for a session not worked.
  Widget _regTag(String ses, String? state) {
    final (bg, ink) = switch (state) {
      'Submitted' || 'Locked' => (AppColors.primarySoft, AppColors.primaryText),
      'Draft' => (AppColors.tealBg, AppColors.teal),
      'Not entered' => (AppColors.goldSoft, AppColors.goldInk),
      _ => (AppColors.sunken, AppColors.ink3),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text('$ses ${state ?? '-'}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ink)),
    );
  }

  Widget _sumRow(String label, _DayCounts c, {Key? key, required Color tint}) => Container(
        key: key,
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 8.h),
        decoration: BoxDecoration(color: tint, border: const Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(flex: _fSec, child: Text(label, style: AppUI.label)),
          _num('${c.strength}', bold: true),
          ..._session(c, 'FN', true, bold: true),
          ..._session(c, 'AN', true, bold: true),
          const Expanded(flex: _fReg, child: SizedBox()),
        ]),
      );

  Widget _totalRow(List<Map<String, dynamic>> secs) {
    final total = _DayCounts();
    for (final s in secs) {
      total.add(_countsOf(s));
    }
    return _sumRow(secs.length == 1 ? 'Total' : 'All ${secs.length} sections', total, key: const ValueKey('day-total'), tint: AppColors.primarySoft);
  }
}

// ── Monthly Register ─────────────────────────────────────────────────────────
class _RegisterTab extends StatefulWidget {
  final Map<String, dynamic> l;
  const _RegisterTab({required this.l});

  @override
  State<_RegisterTab> createState() => _RegisterTabState();
}

const _kMonthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// "9½" for 9.5, "10" for 10.0.
String _halves(num v) {
  final whole = v.floor();
  return v - whole >= 0.5 ? (whole == 0 ? '½' : '$whole½') : '$whole';
}

/// One line of the register: a section's heading (with several sections)
/// or a student; [day] = that section's calendar by date; [n] = the
/// section's student count (heading) or the student's place in it.
typedef _RegRow = ({Map<String, dynamic> sec, Map<String, dynamic>? stu, Map<String, Map<String, dynamic>> day, int n});

/// MONTHLY REGISTER (redesign, user 2026-11-26: "redesign"): the month fits
/// the width (day columns share what is left after the name and the
/// totals), each day an FN tile over an AN tile coloured by the mark, a
/// working session with no mark an empty outline (register not entered),
/// days that are not working days shaded as a column, today tinted. A strip
/// of the month's counts on top, the colour key at the foot, S.No / name over
/// admission no / present days / % per student.
class _RegisterTabState extends State<_RegisterTab> {
  /// The standard (always one) and its ticked sections (user, 2026-11-26:
  /// "monthly also"); nothing ticked = every section of the standard.
  int? _cour;
  Set<int> _clas = {};
  late DateTime _month;
  late final DateTime _today = attParse(widget.l['today']) ?? attOnly(DateTime.now());

  /// Each section shown, with its month register, in the sections' order.
  List<(Map<String, dynamic>, Map<String, dynamic>)> _regs = const [];
  bool _loading = false;
  String? _error;
  int _ask = 0; // an older request's answer is dropped
  final _h = ScrollController();

  @override
  void initState() {
    super.initState();
    _month = DateTime(_today.year, _today.month);
    // opens on the first section, as before; tick more to add them
    final first = _setUpSections(widget.l).firstOrNull;
    if (first != null) {
      _cour = attIntOrNull(first['cour_id']);
      _clas = {attInt(first['cla_id'])};
      _load();
    }
  }

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  /// The sections to show: the ticked ones, or all of the standard.
  List<Map<String, dynamic>> get _shown {
    final secs = _sectionsOf(widget.l, _cour);
    return _clas.isEmpty ? secs : [for (final s in secs) if (_clas.contains(attInt(s['cla_id']))) s];
  }

  Future<void> _load() async {
    final secs = _shown;
    final ask = ++_ask;
    if (secs.isEmpty) {
      setState(() => _regs = const []);
      return;
    }
    setState(() => _loading = true);
    try {
      final got = await Future.wait([for (final s in secs) AttendanceService.monthRegister(attInt(s['cla_id']), _month)]);
      if (!mounted || ask != _ask) return;
      setState(() {
        _regs = [for (var i = 0; i < secs.length; i++) (secs[i], got[i])];
        _error = null;
      });
    } catch (e) {
      if (mounted && ask == _ask) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted && ask == _ask) setState(() => _loading = false);
    }
  }

  static List<Map<String, dynamic>> _listOf(Map<String, dynamic> r, String k) => [for (final x in (r[k] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];

  /// The month's days (the same dates for every section).
  List<Map<String, dynamic>> get _days => _regs.isEmpty ? const [] : _listOf(_regs.first.$2, 'days');

  String _mark(Map<String, dynamic> s, DateTime d, String ses) {
    final m = s['marks'] is Map ? s['marks'] as Map : const {};
    return attText(m['${AttendanceService.day(d)} $ses']);
  }

  double get _minPct {
    final st = widget.l['settings'];
    return (st is Map ? double.tryParse('${st['min_attendance_pct']}') : null) ?? 75;
  }

  /// A student's month: present and working days, and the % (null: no working session yet).
  (double, double, double?) _tally(Map<String, dynamic> s) {
    final w = attInt(s['working_sessions']), p = attInt(s['present_sessions']);
    return (p / 2, w / 2, w == 0 ? null : p * 100 / w);
  }

  Future<String?> _export() {
    final days = _days;
    final many = _regs.length > 1;
    final names = [for (final r in _regs) attText(r.$1['claname'])].join(', ');
    final out = <List<Object?>>[];
    for (final (sec, reg) in _regs) {
      for (final s in _listOf(reg, 'students')) {
        out.add([
          out.length + 1,
          attText(s['stuadmno']),
          attText(s['stuname']),
          if (many) attText(sec['claname']),
          for (final d in days) ...[_mark(s, attParse(d['date'])!, 'FN'), _mark(s, attParse(d['date'])!, 'AN')],
          attInt(s['working_sessions']),
          attInt(s['present_sessions']),
        ]);
      }
    }
    return exportAttTable('Register $names ${kAttMonths[_month.month - 1]} ${_month.year}', [
      'S.No', 'Adm No', 'Student',
      if (many) 'Section',
      for (final d in days) ...['${attParse(d['date'])!.day} FN', '${attParse(d['date'])!.day} AN'],
      'Working sessions', 'Present sessions',
    ], out);
  }

  /// The marks in use, for the tiles and the key: code -> (name, colour).
  Map<String, (String, Color)> get _marks {
    final out = <String, (String, Color)>{};
    for (final s in _list(widget.l, 'statuses')) {
      if (s['is_active'] == false) continue;
      out[attText(s['status_code'])] = (attText(s['status_name']), attStatusColor(s));
    }
    if (out.isEmpty) {
      // the fixed marks (Attendance Setup no longer edits them)
      out.addAll({
        'P': ('Present', AppColors.primary),
        'A': ('Absent', AppColors.error),
        'L': ('Leave', AppColors.goldDark),
        'OD': ('On duty', AppColors.teal),
        'LT': ('Late', AppColors.info),
      });
    }
    return out;
  }

  // ── the month bar ─────────────────────────────────────────────────────────
  /// ‹ November 2026 ›, kept inside the academic year and up to this month.
  Widget _monthBar() {
    final y = widget.l['year'] is Map ? widget.l['year'] as Map : const {};
    final ys = attParse(y['start']), ye = attParse(y['end']);
    final first = ys == null ? null : DateTime(ys.year, ys.month);
    var last = DateTime(_today.year, _today.month);
    if (ye != null && DateTime(ye.year, ye.month).isBefore(last)) last = DateTime(ye.year, ye.month);
    final canBack = first == null || _month.isAfter(first);
    final canOn = _month.isBefore(last);
    void go(int by) {
      setState(() => _month = DateTime(_month.year, _month.month + by));
      _load();
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
          key: const ValueKey('reg-prev'),
          tooltip: 'Previous month',
          visualDensity: VisualDensity.compact,
          onPressed: canBack ? () => go(-1) : null,
          icon: const Icon(Icons.chevron_left)),
      SizedBox(
        width: 128.w < 112 ? 112 : 128.w,
        child: Text('${_kMonthNames[_month.month - 1]} ${_month.year}',
            key: const ValueKey('reg-month'), textAlign: TextAlign.center, maxLines: 1, style: AppUI.label.copyWith(fontSize: 14.sp)),
      ),
      IconButton(
          key: const ValueKey('reg-next'),
          tooltip: 'Next month',
          visualDensity: VisualDensity.compact,
          onPressed: canOn ? () => go(1) : null,
          icon: const Icon(Icons.chevron_right)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final secs = _setUpSections(widget.l);
    final many = _regs.length > 1;
    final rows = <_RegRow>[];
    for (final (sec, reg) in _regs) {
      final studs = _listOf(reg, 'students');
      final day = {for (final d in _listOf(reg, 'days')) attText(d['date']): d};
      if (many) rows.add((sec: sec, stu: null, day: day, n: studs.length));
      for (var i = 0; i < studs.length; i++) {
        rows.add((sec: sec, stu: studs[i], day: day, n: i));
      }
    }
    final students = rows.where((r) => r.stu != null).length;
    return AttCard(
      icon: 'grid-1',
      title: 'Monthly Register',
      subtitle: 'Each day: FN on top, AN below. From the registers entered.',
      trailing: [
        ..._standardTicks(context, widget.l, _cour, _clas, (cour, clas) {
          if (cour == null) return;
          setState(() {
            _cour = cour;
            _clas = clas;
          });
          _load();
        }, key: 'reg', anyStandard: false),
        _monthBar(),
        _exportButton(context, students > 0, _export),
      ],
      child: secs.isEmpty
          ? AppUI.empty(title: 'No sections take attendance yet', icon: 'grid-1')
          : _loading
              ? const AppLoading()
              : _error != null
                  ? AppUI.empty(title: 'Could not load the register', why: _error, icon: 'warning-2')
                  : students == 0
                      ? AppUI.empty(title: 'No students', icon: 'grid-1')
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          _strip(rows),
                          Expanded(child: _grid(rows)),
                          _key(),
                        ]),
    );
  }

  // ── the month's counts ───────────────────────────────────────────────────
  /// Students · working days so far · average · below minimum · registers
  /// not entered (working sessions up to today with no mark in a section).
  Widget _strip(List<_RegRow> rows) {
    final studs = [for (final r in rows) if (r.stu != null) r.stu!];
    final pcts = [for (final s in studs) if (_tally(s).$3 != null) _tally(s).$3!];
    final avg = pcts.isEmpty ? null : pcts.reduce((a, b) => a + b) / pcts.length;
    final below = pcts.where((p) => p < _minPct).length;
    var working = 0.0;
    var missing = 0;
    for (final (i, (_, reg)) in _regs.indexed) {
      final secStuds = _listOf(reg, 'students');
      for (final d in _listOf(reg, 'days')) {
        final date = attParse(d['date']);
        if (date == null || date.isAfter(_today)) continue;
        for (final ses in const ['FN', 'AN']) {
          if (d[ses == 'FN' ? 'fn_working' : 'an_working'] != true) continue;
          if (i == 0) working += 0.5;
          if (secStuds.isNotEmpty && !secStuds.any((s) => _mark(s, date, ses).isNotEmpty)) missing++;
        }
      }
    }
    return Padding(
      key: const ValueKey('reg-strip'),
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 10.h),
      child: Wrap(spacing: 8.w, runSpacing: 8.h, children: [
        attCount('Students', studs.length, AppColors.ink2),
        attCount('Working days so far', _halves(working), AppColors.ink2),
        attCount('Average', avg == null ? '-' : '${avg.toStringAsFixed(1)}%', AppColors.primary),
        attCount('Below ${_halves(_minPct)}%', below, AppColors.error),
        if (missing > 0) attCount(missing == 1 ? 'Register not entered' : 'Registers not entered', missing, AppColors.goldDark),
      ]),
    );
  }

  // ── the grid ─────────────────────────────────────────────────────────────
  /// A student's name in the register (the name column is measured with it).
  TextStyle get _nameStyle => AppUI.cell.copyWith(fontWeight: FontWeight.w600);

  Widget _grid(List<_RegRow> rows) => LayoutBuilder(builder: (context, c) {
        final days = _days;
        const pad = 16.0, snoW = 34.0, presW = 76.0, pctW = 58.0;
        final n = days.isEmpty ? 1 : days.length;
        // names come first (user's circle on a cut-off name, 2026-11-26):
        // the column is as wide as the longest name shown (up to 280px), the
        // admission no on its own line under it; the days share the rest
        final scaler = MediaQuery.textScalerOf(context);
        var longest = 0.0;
        for (final r in rows) {
          if (r.stu == null) continue;
          final tp = TextPainter(
              text: TextSpan(text: attText(r.stu!['stuname']), style: _nameStyle), textDirection: TextDirection.ltr, maxLines: 1, textScaler: scaler)
            ..layout();
          if (tp.width > longest) longest = tp.width;
          tp.dispose();
        }
        final wantName = (longest + 14).clamp(150.0, 280.0);
        final colW = ((c.maxWidth - pad * 2 - snoW - wantName - presW - pctW) / n).floorToDouble().clamp(20.0, 44.0);
        final nameW = (c.maxWidth - pad * 2 - snoW - presW - pctW - colW * days.length).clamp(wantName, 320.0);
        final tableW = pad * 2 + snoW + nameW + presW + pctW + colW * days.length;
        final fits = tableW <= c.maxWidth + 0.5;
        final table = SizedBox(
          width: fits ? c.maxWidth : tableW,
          child: Column(children: [
            _head(days, colW, nameW, snoW, presW, pctW, pad),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => rows[i].stu == null
                    ? _secHead(rows[i], pad)
                    : _studentRow(rows[i], days, colW, nameW, snoW, presW, pctW, pad),
              ),
            ),
          ]),
        );
        if (fits) return table;
        return Scrollbar(
          controller: _h,
          thumbVisibility: true,
          child: SingleChildScrollView(controller: _h, scrollDirection: Axis.horizontal, child: table),
        );
      });

  Widget _head(List<Map<String, dynamic>> days, double colW, double nameW, double snoW, double presW, double pctW, double pad) => Container(
        key: const ValueKey('reg-head'),
        padding: EdgeInsets.symmetric(horizontal: pad),
        decoration: AppUI.tableHeadBar,
        child: Row(children: [
          SizedBox(width: snoW, child: Text('S.NO', style: AppUI.tableHead)),
          SizedBox(width: nameW, child: Text('STUDENT', style: AppUI.tableHead)),
          for (final d in days) _dayHead(d, colW),
          SizedBox(width: presW, child: Text('PRESENT', textAlign: TextAlign.right, style: AppUI.tableHead)),
          SizedBox(width: pctW, child: Text('%', textAlign: TextAlign.right, style: AppUI.tableHead)),
        ]),
      );

  /// A day's head: its number and weekday; today ringed, a day that is not a
  /// working day greyed (its kind and note on hover).
  Widget _dayHead(Map<String, dynamic> d, double colW) {
    final date = attParse(d['date'])!;
    final off = d['fn_working'] != true && d['an_working'] != true;
    final today = attOnly(date) == attOnly(_today);
    final type = attText(d['day_type']);
    final note = [if (type.isNotEmpty && type != 'WORKING') kAttDayTypes[type] ?? type, if (attText(d['remarks']).isNotEmpty) attText(d['remarks'])].join(' · ');
    final cell = Container(
      key: ValueKey('reg-day-${date.day}'),
      width: colW,
      padding: const EdgeInsets.symmetric(vertical: 6),
      color: off ? AppColors.track.withValues(alpha: 0.7) : (today ? AppColors.primarySoft : null),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: today ? const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle) : null,
          child: Text('${date.day}',
              style: TextStyle(
                  fontSize: 11.5, fontWeight: FontWeight.w800, color: today ? AppColors.onPrimary : (off ? AppColors.ink3 : AppColors.ink))),
        ),
        Text(kAttWeekdays[date.weekday - 1].substring(0, 2),
            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: off ? AppColors.faint : AppColors.ink3)),
      ]),
    );
    return note.isEmpty ? cell : Tooltip(message: note, child: cell);
  }

  /// With several sections, each starts with its heading: name, students, average.
  Widget _secHead(_RegRow r, double pad) {
    final studs = [for (final x in _regs) if (identical(x.$1, r.sec)) ..._listOf(x.$2, 'students')];
    final pcts = [for (final s in studs) if (_tally(s).$3 != null) _tally(s).$3!];
    final avg = pcts.isEmpty ? null : pcts.reduce((a, b) => a + b) / pcts.length;
    return Container(
      key: ValueKey('reg-head-${attInt(r.sec['cla_id'])}'),
      color: AppColors.primarySoft,
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: 7),
      child: Row(children: [
        Text(attText(r.sec['claname']), style: AppUI.label.copyWith(color: AppColors.primaryText, fontSize: 13.5)),
        const SizedBox(width: 10),
        Text(r.n == 1 ? '1 student' : '${r.n} students', style: AppUI.muted.copyWith(fontSize: 12)),
        if (avg != null) ...[
          Text('  ·  ', style: AppUI.muted.copyWith(fontSize: 12)),
          Text('average ${avg.toStringAsFixed(1)}%', style: AppUI.muted.copyWith(fontSize: 12)),
        ],
      ]),
    );
  }

  Widget _studentRow(_RegRow r, List<Map<String, dynamic>> days, double colW, double nameW, double snoW, double presW, double pctW, double pad) {
    final s = r.stu!;
    final (present, working, pct) = _tally(s);
    final low = pct != null && pct < _minPct;
    return Container(
      height: 42,
      padding: EdgeInsets.symmetric(horizontal: pad),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.line2)),
      ),
      child: Row(children: [
        SizedBox(width: snoW, child: Text('${r.n + 1}', style: AppUI.cell.copyWith(color: AppColors.ink3))),
        SizedBox(
          width: nameW,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            // a name longer than the column's 280px ends in "..." -- the whole of it on hover
            Tooltip(
              message: '${attText(s['stuname'])} · ${attText(s['stuadmno'])}',
              waitDuration: const Duration(milliseconds: 500),
              child: Text(attText(s['stuname']), maxLines: 1, overflow: TextOverflow.ellipsis, style: _nameStyle),
            ),
            Text(attText(s['stuadmno']), maxLines: 1, style: AppUI.mono.copyWith(fontSize: 10.5, color: AppColors.ink3)),
          ]),
        ),
        for (final d in days) _dayCell(s, d, r.day[attText(d['date'])], colW),
        SizedBox(
          width: presW,
          child: Text(working == 0 ? '-' : '${_halves(present)} / ${_halves(working)}', textAlign: TextAlign.right, style: AppUI.money),
        ),
        SizedBox(
          width: pctW,
          child: Text(pct == null ? '-' : '${pct.toStringAsFixed(pct == 100 ? 0 : 1)}%',
              textAlign: TextAlign.right,
              style: AppUI.money.copyWith(fontWeight: FontWeight.w800, color: low ? AppColors.error : AppColors.primary)),
        ),
      ]),
    );
  }

  /// One day of one student: the FN tile over the AN tile.
  Widget _dayCell(Map<String, dynamic> s, Map<String, dynamic> headDay, Map<String, dynamic>? day, double colW) {
    final date = attParse(headDay['date'])!;
    final d = day ?? headDay;
    final fn = d['fn_working'] == true, an = d['an_working'] == true;
    final today = attOnly(date) == attOnly(_today);
    return Container(
      width: colW,
      alignment: Alignment.center,
      color: !fn && !an ? AppColors.track.withValues(alpha: 0.7) : (today ? AppColors.primaryTint : null),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        _tile(_mark(s, date, 'FN'), fn, date, colW),
        const SizedBox(height: 2),
        _tile(_mark(s, date, 'AN'), an, date, colW),
      ]),
    );
  }

  /// A session's tile: its mark in the mark's colour (Present soft teal),
  /// an empty outline when a working session has no mark yet, nothing for a
  /// day still to come or a session that is not worked.
  Widget _tile(String code, bool working, DateTime date, double colW) {
    final w = (colW - 8).clamp(14.0, 26.0);
    const h = 14.0;
    if (code.isEmpty) {
      if (!working || date.isAfter(_today)) return SizedBox(width: w, height: h);
      return Container(
        width: w,
        height: h,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), border: Border.all(color: AppColors.lineStrong)),
      );
    }
    final m = _marks[code];
    final col = m?.$2 ?? AppColors.ink3;
    final present = code == 'P';
    return Container(
      width: w,
      height: h,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: present ? AppColors.primarySoft : col, borderRadius: BorderRadius.circular(3)),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Text(code, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: present ? AppColors.primary : Colors.white)),
        ),
      ),
    );
  }

  // ── the key ──────────────────────────────────────────────────────────────
  Widget _key() {
    Widget item(Widget swatch, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          swatch,
          const SizedBox(width: 6),
          Text(label, style: AppUI.muted.copyWith(fontSize: 12)),
        ]);
    Widget box(Color c, {Color? border, String text = '', Color ink = Colors.white}) => Container(
          width: 20,
          height: 14,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3), border: border == null ? null : Border.all(color: border)),
          child: Text(text, style: TextStyle(fontSize: 8, fontWeight: FontWeight.w800, color: ink)),
        );
    return Container(
      key: const ValueKey('reg-key'),
      padding: EdgeInsets.fromLTRB(16.w, 10.h, 16.w, 10.h),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
      child: Wrap(spacing: 16.w, runSpacing: 6.h, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final e in _marks.entries)
          item(e.key == 'P' ? box(AppColors.primarySoft, text: 'P', ink: AppColors.primary) : box(e.value.$2, text: e.key), e.value.$1),
        item(box(Colors.transparent, border: AppColors.lineStrong), 'Not entered'),
        item(box(AppColors.track), 'Not a working day'),
        Text('FN on top, AN below', style: AppUI.muted.copyWith(fontSize: 12, fontStyle: FontStyle.italic)),
      ]),
    );
  }
}
