import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/attendance_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_search_pick.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/pill_tab.dart';
import 'attendance_common.dart';

/// ATTENDANCE SETUP (school_attendance_api.sql, 'Attendance Setup' menu):
///   Year & Terms       the school's streams (CBSE / State Board ...) with
///                      this year's dates, and each stream's terms
///   Attendance Staff   the staff who take attendance this year (<year>.att_staff,
///                      each one of Staff Details' list) with their roles --
///                      principal, division in-charge (the second leave
///                      approval), teacher (user 2026-11-24: "bring attendance
///                      staff roles into this"); the teacher pickers offer only them
///   Sections           which sections take attendance: stream, class
///                      teacher (class in-charge), room
///   Calendar           holidays, half days, weekly offs, term by term (a
///                      Sunday with no entry is a weekly off; any other day works)
///   Who Marks          the first-hour teacher of FN / AN for each weekday
///   Settings           the school's rules. The marks are fixed: P, A, L, OD, LT
///                      (the Status Codes card was removed, user 2026-11-24)
class AttendanceSetupScreen extends StatefulWidget {
  const AttendanceSetupScreen({super.key});

  static const tabLabels = ['Year & Terms', 'Attendance Staff', 'Sections', 'Calendar', 'Who Marks', 'Settings'];
  static const _icons = ['calendar-1', 'people', 'teacher', 'calendar-2', 'user-tick', 'setting-2'];

  @override
  State<AttendanceSetupScreen> createState() => _AttendanceSetupScreenState();
}

class _AttendanceSetupScreenState extends State<AttendanceSetupScreen> {
  int _tab = 0;
  Map<String, dynamic>? _l;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await AttendanceService.lookups();
      if (mounted) {
        setState(() {
          _l = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Wrap(spacing: PillTab.gap(context), runSpacing: 8, children: [
          for (var i = 0; i < AttendanceSetupScreen.tabLabels.length; i++)
            PillTab(
              key: ValueKey('att-setup-tab-$i'),
              icon: AttendanceSetupScreen._icons[i],
              label: AttendanceSetupScreen.tabLabels[i],
              selected: _tab == i,
              onTap: () => setState(() => _tab = i),
            ),
        ]),
      ),
      SizedBox(height: 6.h),
      Expanded(
        child: _error != null
            ? Container(decoration: AppUI.card(), child: AppUI.empty(title: 'Could not load Attendance Setup', why: _error, icon: 'warning-2'))
            : l == null
                ? Container(decoration: AppUI.card(), child: const AppLoading())
                : switch (_tab) {
                    0 => _YearTermsTab(l: l, reload: _load),
                    1 => _AttStaffTab(l: l, reload: _load),
                    2 => _SectionsTab(key: ValueKey('sec-${l.hashCode}'), l: l, reload: _load),
                    3 => _CalendarTab(l: l, reload: _load),
                    4 => _WhoMarksTab(key: ValueKey('who-${l.hashCode}'), l: l, reload: _load),
                    _ => _StatusSettingsTab(key: ValueKey('set-${l.hashCode}'), l: l, reload: _load),
                  },
      ),
    ]);
  }
}

List<Map<String, dynamic>> _list(Map<String, dynamic> l, String k) => [
      for (final x in (l[k] as List? ?? const []))
        if (x is Map) Map<String, dynamic>.from(x),
    ];

/// The active attendance staff for the teacher pickers (class teacher, Who
/// Marks, Staff Roles): name, with the employee code and designation (both
/// searched too). The value is the staff member's staf_id.
List<AppSearchPickItem<num>> _staffPicks(Map<String, dynamic> l) => [
      for (final s in _list(l, 'att_staff'))
        if (s['staf_id'] is num && s['is_active'] != false)
          AppSearchPickItem<num>(s['staf_id'] as num, attText(s['full_name']),
              detail: [attText(s['emp_code']), attText(s['designation'])].where((x) => x.isNotEmpty).join(' · ')),
    ];

const _kNoAttStaff = 'No attendance staff yet (Attendance Staff tab)';

const _kMonthsLong = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// The streams that have this year's dates (academic_year_id).
List<Map<String, dynamic>> _streamYears(Map<String, dynamic> l) => [
      for (final s in _list(l, 'streams'))
        if (attIntOrNull(s['academic_year_id']) != null) s
    ];

Widget _dialogField(String label, Widget field, {bool required = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [AppUI.fieldLabel(label, required: required), field]),
    );

Widget _drop<T>(BuildContext context,
        {required T? value, required List<(T, String)> items, required ValueChanged<T?> onChanged, String hint = 'Select', Key? key}) =>
    AppDropdownField<T>(
      key: key,
      initialValue: items.any((i) => i.$1 == value) ? value : null,
      isExpanded: true,
      decoration: AppUI.field(context, hint, filled: value != null, dense: true),
      style: AppUI.fieldText(context),
      items: [for (final i in items) DropdownMenuItem(value: i.$1, child: Text(i.$2, overflow: TextOverflow.ellipsis))],
      onChanged: onChanged,
    );

// ── Year & Terms ─────────────────────────────────────────────────────────────
class _YearTermsTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _YearTermsTab({required this.l, required this.reload});

  @override
  State<_YearTermsTab> createState() => _YearTermsTabState();
}

class _YearTermsTabState extends State<_YearTermsTab> {
  List<Map<String, dynamic>> get _streams => _list(widget.l, 'streams');

  Future<void> _editStream([Map<String, dynamic>? s]) async {
    final year = widget.l['year'] is Map ? Map<String, dynamic>.from(widget.l['year'] as Map) : const <String, dynamic>{};
    final code = TextEditingController(text: attText(s?['stream_code']));
    final name = TextEditingController(text: attText(s?['stream_name']));
    DateTime? from = attParse(s?['start_date']) ?? attParse(year['start']);
    DateTime? to = attParse(s?['end_date']) ?? attParse(year['end']);
    var status = attText(s?['status']).isEmpty ? 'OPEN' : attText(s?['status']);
    var active = s?['is_active'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(s == null ? 'Add Stream' : 'Edit Stream'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('A board the school teaches (CBSE, State Board, Matric ...) and this year\'s dates for it.', style: AppUI.muted),
                const SizedBox(height: 12),
                _dialogField(
                    'Code',
                    TextField(
                        key: const ValueKey('stream-code'),
                        controller: code,
                        maxLength: 20,
                        style: AppUI.fieldText(ctx),
                        textCapitalization: TextCapitalization.characters,
                        decoration: AppUI.field(ctx, 'e.g. CBSE').copyWith(counterText: '')),
                    required: true),
                _dialogField(
                    'Name',
                    TextField(
                        key: const ValueKey('stream-name'),
                        controller: name,
                        maxLength: 100,
                        style: AppUI.fieldText(ctx),
                        decoration: AppUI.field(ctx, 'e.g. CBSE').copyWith(counterText: '')),
                    required: true),
                Row(children: [
                  Expanded(child: _dialogField('Year starts', AttDateField(value: from, onPicked: (d) => set(() => from = d)), required: true)),
                  const SizedBox(width: 12),
                  Expanded(child: _dialogField('Year ends', AttDateField(value: to, onPicked: (d) => set(() => to = d)), required: true)),
                ]),
                _dialogField(
                    'Year status',
                    _drop<String>(ctx,
                        value: status,
                        items: const [('OPEN', 'Open'), ('PLANNED', 'Planned'), ('CLOSED', 'Closed')],
                        onChanged: (v) => set(() => status = v ?? 'OPEN'))),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: active,
                  onChanged: (v) => set(() => active = v),
                  title: Text('Active', style: AppUI.body),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text(AppText.cancel)),
            ElevatedButton(style: AppUI.primary(ctx), onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await AttendanceService.saveStream({
        if (s != null) 'stream_id': attInt(s['stream_id']),
        'stream_code': code.text.trim(),
        'stream_name': name.text.trim(),
        'start_date': from == null ? null : AttendanceService.day(from!),
        'end_date': to == null ? null : AttendanceService.day(to!),
        'status': status,
        'is_active': active,
      });
      if (!mounted) return;
      attSnack(context, 'Stream saved.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  /// "TERM 1" and "Term I" are the same term: upper case, one space, a
  /// closing number as a Roman numeral.
  static String _termKey(String name) {
    var k = name.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
    final m = RegExp(r'^(.*\S)\s*([1-6])$').firstMatch(k);
    if (m != null) k = '${m.group(1)} ${const ['I', 'II', 'III', 'IV', 'V', 'VI'][int.parse(m.group(2)!) - 1]}';
    return k;
  }

  /// A term is made here (user, 2026-11-27: "term can be creatable not use
  /// academic term"): its own name and dates for this stream, not the fee
  /// Term master. A new term starts on the first stretch of the year no term
  /// covers yet, and the next name ("Term III") is offered.
  Future<void> _editTerm(Map<String, dynamic> stream, [Map<String, dynamic>? t]) async {
    final others = [
      for (final x in _list(widget.l, 'terms'))
        if (attInt(x['academic_year_id']) == attInt(stream['academic_year_id']) && attInt(x['term_id']) != attInt(t?['term_id'])) x
    ]..sort((a, b) => attText(a['start_date']).compareTo(attText(b['start_date'])));
    final taken = {for (final x in others) _termKey(attText(x['term_name']))};
    final first = attParse(stream['start_date']);
    final last = attParse(stream['end_date']);
    final gap = t == null && first != null && last != null ? _gaps(first, last, others).firstOrNull : null;
    const roman = ['I', 'II', 'III', 'IV', 'V', 'VI'];
    final ideas = [
      for (var i = others.length; i < roman.length; i++)
        if (!taken.contains('TERM ${roman[i]}')) 'Term ${roman[i]}'
    ].take(2).toList();
    final name = TextEditingController(text: attText(t?['term_name']));
    final days = TextEditingController(text: _termDays(t?['planned_working_days']));
    final counted = _termDays(t?['calendar_days']);
    DateTime? from = attParse(t?['start_date']) ?? gap?.$1;
    DateTime? to = attParse(t?['end_date']) ?? gap?.$2;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final typed = name.text.trim();
        final dup = typed.isNotEmpty && taken.contains(_termKey(typed));
        final canSave = typed.isNotEmpty && !dup && from != null && to != null && !to!.isBefore(from!);
        return AlertDialog(
          title: Text(t == null ? 'Add Term' : 'Edit Term'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              _dialogField(
                  'Term name',
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    TextField(
                      key: const ValueKey('term-name'),
                      controller: name,
                      autofocus: t == null,
                      maxLength: 30,
                      style: AppUI.fieldText(ctx),
                      onChanged: (_) => set(() {}),
                      decoration: AppUI.field(ctx, ideas.isEmpty ? 'e.g. Term I' : 'e.g. ${ideas.first}').copyWith(counterText: ''),
                    ),
                    if (t == null && ideas.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        for (final i in ideas)
                          ActionChip(
                            key: ValueKey('term-idea-$i'),
                            label: Text(i),
                            onPressed: () => set(() => name.text = i),
                          ),
                      ]),
                    ],
                    if (dup)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('$typed is already a term of this stream.', style: AppUI.muted.copyWith(color: AppColors.error)),
                      ),
                  ]),
                  required: true),
              Row(children: [
                Expanded(
                    child: _dialogField('From', AttDateField(value: from, first: first, last: last, onPicked: (d) => set(() => from = d)), required: true)),
                const SizedBox(width: 12),
                Expanded(child: _dialogField('To', AttDateField(value: to, first: from ?? first, last: last, onPicked: (d) => set(() => to = d)), required: true)),
              ]),
              if (gap != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('The dates start on the part of the year no term covers yet.', style: AppUI.muted.copyWith(fontSize: 12.5)),
                ),
              _dialogField(
                  'Planned working days (as published)',
                  TextField(
                      controller: days,
                      style: AppUI.fieldText(ctx),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                      decoration: AppUI.field(ctx, counted.isEmpty ? 'Optional' : 'Optional -- the Calendar counts $counted'))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text(AppText.cancel)),
            ElevatedButton(
                key: const ValueKey('term-save'),
                style: AppUI.primary(ctx),
                onPressed: canSave ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Save')),
          ],
        );
      }),
    );
    if (ok != true) return;
    try {
      await AttendanceService.saveTerm({
        if (t != null) 'term_id': attInt(t['term_id']),
        'academic_year_id': attInt(stream['academic_year_id']),
        'term_name': name.text.trim(),
        'start_date': from == null ? null : AttendanceService.day(from!),
        'end_date': to == null ? null : AttendanceService.day(to!),
        'planned_working_days': days.text.trim(),
      });
      if (!mounted) return;
      attSnack(context, 'Term saved.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  Future<void> _deleteTerm(Map<String, dynamic> t) async {
    if (!await confirmAtt(context, title: 'Remove ${attText(t['term_name'])}?', message: 'The term is removed from this stream.', ok: 'Remove', danger: true)) {
      return;
    }
    try {
      await AttendanceService.deleteTerm(attInt(t['term_id']));
      if (!mounted) return;
      attSnack(context, 'Term removed.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  /// Streams and their terms in one card (user, 2026-11-26: "bring stream
  /// and term in to single"): a block per stream -- its code, name, this
  /// year's dates and status, Add Term and Edit on the head; a bar through
  /// the year with the terms on it and today marked; the terms below; and
  /// the dates no term covers (no attendance on those days).
  @override
  Widget build(BuildContext context) {
    final streams = _streams;
    return AttCard(
      icon: 'calendar-1',
      title: 'Streams & Terms',
      subtitle: "Each board the school teaches, with this year's dates and its terms",
      trailing: [
        ElevatedButton.icon(
          key: const ValueKey('att-add-stream'),
          style: AppUI.primary(context),
          onPressed: () => _editStream(),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Add Stream'),
        ),
      ],
      child: streams.isEmpty
          ? AppUI.empty(title: 'No streams yet', why: 'Add the board the school teaches (e.g. CBSE) with this year\'s start and end dates.', icon: 'book-1')
          : ListView(padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 20.h), children: [
              for (var i = 0; i < streams.length; i++) ...[if (i > 0) SizedBox(height: 16.h), _streamBlock(streams[i])],
            ]),
    );
  }

  /// The terms' colours on the year bar and beside their names.
  static const _tones = [AppColors.primary, AppColors.gold, AppColors.teal, AppColors.info, AppColors.error];

  DateTime get _today => attParse(widget.l['today']) ?? attOnly(DateTime.now());

  static DateTime _next(DateTime d) => DateTime(d.year, d.month, d.day + 1);
  static DateTime _prev(DateTime d) => DateTime(d.year, d.month, d.day - 1);

  /// The stretches of [start]..[end] that no term covers.
  static List<(DateTime, DateTime)> _gaps(DateTime start, DateTime end, List<Map<String, dynamic>> terms) {
    final out = <(DateTime, DateTime)>[];
    var at = start;
    for (final t in terms) {
      final a = attParse(t['start_date']), b = attParse(t['end_date']);
      if (a == null || b == null) continue;
      if (a.isAfter(at)) out.add((at, _prev(a).isAfter(end) ? end : _prev(a)));
      if (!b.isBefore(at)) at = _next(b);
      if (at.isAfter(end)) break;
    }
    if (!at.isAfter(end)) out.add((at, end));
    return out;
  }

  Widget _streamBlock(Map<String, dynamic> s) {
    final id = attInt(s['stream_id']);
    final hasYear = attIntOrNull(s['academic_year_id']) != null;
    final terms = !hasYear
        ? <Map<String, dynamic>>[]
        : ([
            for (final t in _list(widget.l, 'terms'))
              if (attInt(t['academic_year_id']) == attInt(s['academic_year_id'])) t
          ]..sort((a, b) => attText(a['start_date']).compareTo(attText(b['start_date']))));
    final start = attParse(s['start_date']), end = attParse(s['end_date']);
    final gaps = start == null || end == null || terms.isEmpty ? const <(DateTime, DateTime)>[] : _gaps(start, end, terms);
    final inactive = s['is_active'] == false;
    final status = attText(s['status']);
    return Container(
      key: ValueKey('stream-$id'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // the stream
        Container(
          color: AppColors.sunken,
          padding: EdgeInsets.fromLTRB(16.w, 12.h, 10.w, 12.h),
          child: Row(children: [
            Container(
              padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 7.h),
              decoration: BoxDecoration(color: inactive ? AppColors.segmentBg : AppColors.primarySoft, borderRadius: BorderRadius.circular(8)),
              child: Text(attText(s['stream_code']),
                  style: AppUI.label.copyWith(fontSize: 14.sp, fontWeight: FontWeight.w800, color: inactive ? AppColors.ink3 : AppColors.primary)),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(attText(s['stream_name']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.label.copyWith(fontSize: 14.5.sp)),
                SizedBox(height: 2.h),
                Text(
                    !hasYear
                        ? 'This year\'s dates are not set -- edit the stream'
                        : '${attShow(s['start_date'])} to ${attShow(s['end_date'])}  ·  ${terms.length == 1 ? '1 term' : '${terms.length} terms'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppUI.muted.copyWith(fontSize: 12.5.sp)),
              ]),
            ),
            SizedBox(width: 8.w),
            AppUI.chip(inactive ? 'Inactive' : (status.isEmpty ? '-' : status), inactive ? AppStatus.neutral : AppStatus.success),
            SizedBox(width: 10.w),
            if (hasYear)
              OutlinedButton.icon(
                key: ValueKey('att-add-term-$id'),
                style: AppUI.secondary(context),
                onPressed: () => _editTerm(s),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Term'),
              ),
            IconButton(
                key: ValueKey('stream-edit-$id'),
                tooltip: 'Edit stream',
                onPressed: () => _editStream(s),
                icon: const Icon(Icons.edit_outlined, size: 18)),
          ]),
        ),
        // the year, with its terms on it
        if (start != null && end != null && end.isAfter(start))
          Padding(
            padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 6.h),
            child: LayoutBuilder(builder: (context, c) => _yearBar(start, end, terms, c.maxWidth)),
          ),
        // its terms
        if (terms.isEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(16.w, 10.h, 16.w, 16.h),
            child: Text(
                hasYear
                    ? 'No terms yet. Add the terms of this year -- attendance is taken only on days inside a term.'
                    : 'Set this year\'s dates (Edit), then add its terms.',
                style: AppUI.muted),
          )
        else ...[
          attHeadRow([
            AppUI.th('No.'),
            AppUI.th('Term', flex: 3),
            AppUI.th('From', flex: 2),
            AppUI.th('To', flex: 2),
            AppUI.th('Planned days', flex: 2),
            AppUI.th('Registers', flex: 2),
            const SizedBox(width: 96),
          ]),
          for (var i = 0; i < terms.length; i++) _termRow(s, terms[i], _tones[i % _tones.length]),
        ],
        // what no term covers
        if (gaps.isNotEmpty)
          Container(
            key: ValueKey('stream-gaps-$id'),
            margin: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 14.h),
            padding: EdgeInsets.all(10.w),
            decoration: BoxDecoration(
              color: AppColors.goldSoft,
              borderRadius: BorderRadius.circular(AppUI.controlRadius),
              border: Border.all(color: AppColors.goldLine),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, size: 16, color: AppColors.goldInk),
              SizedBox(width: 8.w),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: 'Not inside a term: ', style: AppUI.label.copyWith(color: AppColors.goldInk)),
                  TextSpan(
                      text: gaps.map((g) => g.$1 == g.$2 ? attDate(g.$1) : '${attDate(g.$1)} to ${attDate(g.$2)}').join(', '),
                      style: AppUI.body.copyWith(fontSize: 13.sp, color: AppColors.goldInk)),
                  TextSpan(
                      text: '. No attendance is taken on these days (the Calendar greys them).',
                      style: AppUI.body.copyWith(fontSize: 13.sp, color: AppColors.goldInk)),
                ])),
              ),
            ]),
          )
        else if (terms.isNotEmpty)
          SizedBox(height: 8.h),
      ]),
    );
  }

  /// The year as a bar: each term in its colour (its name and dates on
  /// hover), today marked, the months under it.
  Widget _yearBar(DateTime start, DateTime end, List<Map<String, dynamic>> terms, double w) {
    final total = end.difference(start).inDays + 1;
    double x(DateTime d) => (d.difference(start).inDays.clamp(0, total) / total) * w;
    const top = 16.0, barH = 10.0;
    final today = _today;
    final months = <DateTime>[for (var m = DateTime(start.year, start.month); !m.isAfter(end); m = DateTime(m.year, m.month + 1)) m];
    final showMonths = w / months.length >= 30;
    return SizedBox(
      key: const ValueKey('year-bar'),
      height: top + barH + (showMonths ? 18 : 6),
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: 0,
          right: 0,
          top: top,
          height: barH,
          child: DecoratedBox(decoration: BoxDecoration(color: AppColors.track, borderRadius: BorderRadius.circular(barH / 2))),
        ),
        for (var i = 0; i < terms.length; i++)
          if (attParse(terms[i]['start_date']) != null && attParse(terms[i]['end_date']) != null)
            Positioned(
              left: x(attParse(terms[i]['start_date'])!),
              width: (x(_next(attParse(terms[i]['end_date'])!)) - x(attParse(terms[i]['start_date'])!)).clamp(2.0, w),
              top: top,
              height: barH,
              child: Tooltip(
                message: '${attText(terms[i]['term_name'])} · ${attShow(terms[i]['start_date'])} to ${attShow(terms[i]['end_date'])}',
                child: DecoratedBox(
                  decoration: BoxDecoration(color: _tones[i % _tones.length], borderRadius: BorderRadius.circular(barH / 2)),
                ),
              ),
            ),
        if (!today.isBefore(start) && !today.isAfter(end)) ...[
          Positioned(left: x(today) - 1, top: top - 4, width: 2, height: barH + 8, child: const ColoredBox(color: AppColors.ink)),
          Positioned(
            left: (x(today) - 30).clamp(0.0, w > 60 ? w - 60 : 0.0),
            width: 60,
            top: 0,
            child: const Text('Today', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
          ),
        ],
        if (showMonths)
          for (final m in months)
            Positioned(
              left: x(m.isBefore(start) ? start : m),
              top: top + barH + 4,
              child: Text(kAttMonths[m.month - 1], style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.ink3)),
            ),
      ]),
    );
  }

  /// Planned days of a term (user 2026-12-02: "planned days shows empty"):
  /// the published number when the office typed one in Edit Term, else the
  /// working days the Calendar counts (att_lookups' calendar_days).
  Widget _plannedDays(Map<String, dynamic> t) {
    final typed = _termDays(t['planned_working_days']);
    final counted = _termDays(t['calendar_days']);
    if (typed.isNotEmpty) {
      return Tooltip(
          message: counted.isEmpty || counted == typed ? 'As published' : 'As published. The Calendar counts $counted.',
          child: Text(typed, style: AppUI.cell));
    }
    if (counted.isEmpty) return Text('-', style: AppUI.cell);
    return Tooltip(
      message: 'Counted from the Calendar: every day of the term except Sundays, holidays and days marked off (a half day is 0.5). '
          'Type the published number in Edit Term to show that instead.',
      child: Text.rich(
          key: ValueKey('term-days-${attInt(t['term_id'])}'),
          TextSpan(children: [
            TextSpan(text: counted, style: AppUI.cell),
            TextSpan(text: '  from Calendar', style: AppUI.muted.copyWith(fontSize: 11.5.sp)),
          ])),
    );
  }

  Widget _termRow(Map<String, dynamic> s, Map<String, dynamic> t, Color tone) {
    final a = attParse(t['start_date']), b = attParse(t['end_date']);
    final now = a != null && b != null && !_today.isBefore(a) && !_today.isAfter(b);
    return Container(
      key: ValueKey('term-${attInt(t['term_id'])}'),
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(children: [
        Expanded(
          child: Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: tone, shape: BoxShape.circle)),
            SizedBox(width: 8.w),
            Text('${attInt(t['term_seq'])}', style: AppUI.cell),
          ]),
        ),
        Expanded(
          flex: 3,
          child: Row(children: [
            Flexible(child: Text(attText(t['term_name']), overflow: TextOverflow.ellipsis, style: AppUI.label)),
            if (now) ...[SizedBox(width: 8.w), AppUI.chip('Now', AppStatus.info)],
          ]),
        ),
        Expanded(flex: 2, child: Text(attShow(t['start_date']), style: AppUI.cell)),
        Expanded(flex: 2, child: Text(attShow(t['end_date']), style: AppUI.cell)),
        Expanded(flex: 2, child: _plannedDays(t)),
        Expanded(flex: 2, child: Text('${attInt(t['sheets'])}', style: AppUI.cell)),
        SizedBox(
          width: 96,
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            IconButton(tooltip: 'Edit', onPressed: () => _editTerm(s, t), icon: const Icon(Icons.edit_outlined, size: 18)),
            if (attInt(t['sheets']) == 0)
              IconButton(tooltip: 'Remove', onPressed: () => _deleteTerm(t), icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error)),
          ]),
        ),
      ]),
    );
  }
}

/// A term's day count as shown: 153.5 stays, 77.0 shows as 77, empty if none.
String _termDays(dynamic v) {
  final n = v is num ? v : num.tryParse(attText(v));
  if (n == null) return '';
  return n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(1);
}

// ── Attendance Staff ─────────────────────────────────────────────────────────
/// The staff who take attendance this year (user, 2026-11-24: "this table is
/// missing ... single screen to add the attendance staff"): <year>.att_staff,
/// each one of Staff Details' year list. Code and name come from Staff
/// Details; mobile and e-mail default to it.
class _AttStaffTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _AttStaffTab({required this.l, required this.reload});

  @override
  State<_AttStaffTab> createState() => _AttStaffTabState();
}

class _AttStaffTabState extends State<_AttStaffTab> {
  num? _staf;
  int? _editId;
  bool _active = true;
  bool _saving = false;

  /// The staff member's roles: (role_code, div_id). [_role] / [_div] is the one
  /// being picked; Save includes it too.
  final List<(String, int?)> _roles = [];
  String? _role;
  int? _div;
  final _mobile = TextEditingController();
  final _email = TextEditingController();

  @override
  void dispose() {
    _mobile.dispose();
    _email.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _rows => _list(widget.l, 'att_staff');

  /// This year's staff not on the list yet.
  List<AppSearchPickItem<num>> get _candidates {
    final on = {for (final r in _rows) attIntOrNull(r['staf_id'])};
    return [
      for (final s in _list(widget.l, 'staff'))
        if (s['staf_id'] is num && !on.contains(attInt(s['staf_id'])))
          AppSearchPickItem<num>(s['staf_id'] as num, attText(s['stafname']),
              detail: [attText(s['emp_code']), attText(s['designation'])].where((x) => x.isNotEmpty).join(' · ')),
    ];
  }

  Map<String, dynamic>? get _editing => _rows.where((r) => attInt(r['staff_id']) == _editId).firstOrNull;

  void _clear() {
    _editId = null;
    _staf = null;
    _active = true;
    _mobile.clear();
    _email.clear();
    _roles.clear();
    _role = null;
    _div = null;
  }

  void _edit(Map<String, dynamic> r) => setState(() {
        _clear();
        _editId = attInt(r['staff_id']);
        _staf = r['staf_id'] as num?;
        _active = r['is_active'] != false;
        _mobile.text = attText(r['mobile_no']);
        _email.text = attText(r['email']);
        for (final x in (r['roles'] as List? ?? const [])) {
          if (x is Map) _roles.add((attText(x['role_code']), attIntOrNull(x['div_id'])));
        }
      });

  String _divName(int? id) {
    if (id == null) return 'All divisions';
    for (final d in _list(widget.l, 'divisions')) {
      if (attInt(d['div_id']) == id) return attText(d['divname']);
    }
    return '';
  }

  String _roleText((String, int?) r) =>
      '${_kRoles[r.$1] ?? r.$1}${r.$2 == null ? '' : ' (${_divName(r.$2)})'}';

  /// The role being picked is complete (a division in-charge has a division).
  bool get _pickedOk => _role != null && (_role != 'DIVISION_INCHARGE' || _div != null);

  void _addPicked() {
    if (!_pickedOk) return;
    final r = (_role!, _div);
    if (!_roles.contains(r)) _roles.add(r);
    _role = null;
    _div = null;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      _addPicked();
      await AttendanceService.saveAttStaff({
        if (_editId != null) 'staff_id': _editId else 'staf_id': _staf,
        'mobile_no': _mobile.text.trim(),
        'email': _email.text.trim(),
        if (_editId != null) 'is_active': _active,
        'roles': [for (final r in _roles) {'role_code': r.$1, 'div_id': r.$2}],
      });
      if (!mounted) return;
      attSnack(context, _editId == null ? 'Added to the attendance staff.' : 'Saved.');
      setState(_clear);
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addAll() async {
    try {
      final n = await AttendanceService.addAllAttStaff();
      if (!mounted) return;
      attSnack(context, n == 0 ? 'Everyone on this year\'s staff is already here.' : '$n added.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  Future<void> _remove(Map<String, dynamic> r) async {
    if (!await confirmAtt(context,
        title: 'Remove ${attText(r['full_name'])}?', message: 'They are taken off the attendance staff. Staff Details is not changed.', ok: 'Remove', danger: true)) {
      return;
    }
    try {
      await AttendanceService.deleteAttStaff(attInt(r['staff_id']));
      if (!mounted) return;
      if (_editId == attInt(r['staff_id'])) setState(_clear);
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  /// "Class teacher of 4 · Who Marks 6"
  static String _uses(Map<String, dynamic> r) => [
        if (attInt(r['class_teacher_of']) > 0) 'Class teacher of ${attInt(r['class_teacher_of'])}',
        if (attInt(r['marks_sessions']) > 0) 'Who Marks ${attInt(r['marks_sessions'])}',
      ].join(' · ');

  static List<(String, int?)> _rolesList(Map<String, dynamic> r) => [
        for (final x in (r['roles'] as List? ?? const []))
          if (x is Map) (attText(x['role_code']), attIntOrNull(x['div_id'])),
      ];

  /// The Role column: "Division in-charge, Teacher"
  String _rolesOf(Map<String, dynamic> r) => {for (final x in _rolesList(r)) _kRoles[x.$1] ?? x.$1}.join(', ');

  /// The Division column (user, 2026-11-25: "add division"): "PRIMARY",
  /// "All divisions", or both when the roles differ.
  String _divisionsOf(Map<String, dynamic> r) => {for (final x in _rolesList(r)) _divName(x.$2)}.join(', ');

  /// A division is picked but no role for it yet.
  bool get _divWithoutRole => _role == null && _div != null;

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final candidates = _candidates;
    final editing = _editing;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 380.w,
        child: AttCard(
          icon: _editId == null ? 'profile-add' : 'user-edit',
          title: _editId == null ? 'Add Attendance Staff' : 'Edit Attendance Staff',
          subtitle: 'From this year\'s staff (Staff Details)',
          padding: EdgeInsets.all(AppUI.cardPad),
          // the fields scroll; Cancel / Save stay at the bottom of the card
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _dialogField(
                  'Staff',
                  editing != null
                      ? Text('${attText(editing['full_name'])} (${attText(editing['emp_code'])})', style: AppUI.label)
                      : AppSearchPickField<num>(
                          key: const ValueKey('attstaff-staff'),
                          value: _staf,
                          items: candidates,
                          hint: candidates.isEmpty ? 'Everyone is already added' : 'Search staff',
                          title: 'Staff',
                          dense: false,
                          // mobile and e-mail as Staff Details has them (user, 2026-11-24)
                          onChanged: (v) => setState(() {
                                _staf = v;
                                final st = _list(widget.l, 'staff').where((x) => attIntOrNull(x['staf_id']) == attIntOrNull(v)).firstOrNull;
                                _mobile.text = attText(st?['mobile_no']);
                                _email.text = attText(st?['email']);
                              })),
                  required: true),
              _dialogField(
                  'Mobile',
                  TextField(
                    key: const ValueKey('attstaff-mobile'),
                    controller: _mobile,
                    maxLength: 10,
                    style: AppUI.fieldText(context),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: AppUI.field(context, '10 digits (from Staff Details)').copyWith(counterText: ''),
                  )),
              _dialogField(
                  'E-mail',
                  TextField(
                    controller: _email,
                    maxLength: 120,
                    style: AppUI.fieldText(context),
                    decoration: AppUI.field(context, 'From Staff Details').copyWith(counterText: ''),
                  )),
              AppUI.fieldLabel('Roles'),
              if (_roles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final r in _roles)
                      InputChip(
                        key: ValueKey('attstaff-role-${r.$1}-${r.$2}'),
                        label: Text(_roleText(r)),
                        onDeleted: () => setState(() => _roles.remove(r)),
                      ),
                  ]),
                ),
              // role and its division side by side, both always shown
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('Role', style: AppUI.muted),
                    const SizedBox(height: 4),
                    _drop<String>(context,
                        key: const ValueKey('attstaff-role'),
                        value: _role,
                        hint: _roles.isEmpty ? 'Select role' : 'Another role',
                        items: [for (final e in _kRoles.entries) (e.key, e.value)],
                        onChanged: (v) => setState(() {
                              _role = v;
                              final divs = _list(widget.l, 'divisions');
                              if (v == 'DIVISION_INCHARGE' && _div == null && divs.length == 1) _div = attInt(divs.first['div_id']);
                            })),
                  ]),
                ),
                SizedBox(width: 10.w),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('Division', style: AppUI.muted),
                    const SizedBox(height: 4),
                    // rebuilt when the role changes: a division in-charge has no "All divisions"
                    KeyedSubtree(
                      key: ValueKey('attstaff-division-$_role-$_div'),
                      child: _drop<int?>(context,
                          key: const ValueKey('attstaff-division'),
                          value: _div,
                          hint: 'Select division',
                          items: [
                            if (_role != 'DIVISION_INCHARGE') (null, 'All divisions'),
                            for (final d in _list(widget.l, 'divisions')) (attInt(d['div_id']), attText(d['divname'])),
                          ],
                          onChanged: (v) => setState(() => _div = v)),
                    ),
                  ]),
                ),
              ]),
              if (_divWithoutRole)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Pick the role for this division.', style: AppUI.muted.copyWith(color: AppColors.error)),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const ValueKey('attstaff-add-role'),
                  onPressed: _pickedOk ? () => setState(_addPicked) : null,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Role'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text('A division in-charge gives the second approval of a leave for the students of that division.', style: AppUI.muted),
              ),
              if (_editId != null)
                SwitchListTile(
                  key: const ValueKey('attstaff-active'),
                  contentPadding: EdgeInsets.zero,
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                  title: Text('Active', style: AppUI.body),
                  subtitle: Text('Only active attendance staff can be picked as class teacher or in Who Marks, or give leave approvals.', style: AppUI.muted),
                ),
            ]),
              ),
            ),
            SizedBox(height: 12.h),
              Row(children: [
                if (_editId != null) ...[
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('attstaff-cancel'),
                      style: AppUI.secondary(context),
                      onPressed: _saving ? null : () => setState(_clear),
                      child: const Text(AppText.cancel),
                    ),
                  ),
                  SizedBox(width: 10.w),
                ],
                Expanded(
                  child: ElevatedButton.icon(
                    key: const ValueKey('attstaff-save'),
                    style: AppUI.primary(context),
                    onPressed: (_editId == null && _staf == null) || (_role != null && !_pickedOk) || _divWithoutRole || _saving ? null : _save,
                    icon: Icon(_editId == null ? Icons.add : Icons.check, size: 16),
                    label: Text(_editId == null ? 'Add' : 'Save'),
                  ),
                ),
              ]),
          ]),
        ),
      ),
      SizedBox(width: AppUI.gap),
      Expanded(
        child: AttCard(
          icon: 'people',
          title: 'Attendance Staff',
          subtitle: '${rows.length} this year · the class teacher and Who Marks are picked from these',
          trailing: [
            OutlinedButton.icon(
              key: const ValueKey('attstaff-add-all'),
              style: AppUI.secondary(context),
              onPressed: candidates.isEmpty ? null : _addAll,
              icon: const Icon(Icons.group_add_outlined, size: 16),
              label: Text('Add All Staff (${candidates.length})'),
            ),
          ],
          child: rows.isEmpty
              ? AppUI.empty(title: 'No attendance staff yet', why: 'Add them one by one, or Add All Staff from this year\'s list.', icon: 'people')
              : ListView(children: [
                  attHeadRow([
                    AppUI.th('Code', flex: 2),
                    AppUI.th('Name', flex: 4),
                    AppUI.th('Mobile', flex: 2),
                    AppUI.th('Role', flex: 2),
                    AppUI.th('Division', flex: 2),
                    AppUI.th('Used as', flex: 3),
                    AppUI.th('Status', flex: 2),
                    const SizedBox(width: 96),
                  ]),
                  for (final r in rows)
                    Container(
                      color: attInt(r['staff_id']) == _editId ? AppColors.goldSoft : null,
                      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 5.h),
                      child: Row(children: [
                        Expanded(flex: 2, child: Text(attText(r['emp_code']), style: AppUI.mono)),
                        Expanded(
                          flex: 4,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(attText(r['full_name']), style: AppUI.label, overflow: TextOverflow.ellipsis),
                            if (attText(r['designation']).isNotEmpty) Text(attText(r['designation']), style: AppUI.muted),
                          ]),
                        ),
                        Expanded(flex: 2, child: Text(attText(r['mobile_no']).isEmpty ? '-' : attText(r['mobile_no']), style: AppUI.cell)),
                        Expanded(
                            flex: 2,
                            child: Text(_rolesOf(r).isEmpty ? '-' : _rolesOf(r), style: AppUI.cell, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        Expanded(
                            flex: 2,
                            child: Text(_divisionsOf(r).isEmpty ? '-' : _divisionsOf(r),
                                key: ValueKey('attstaff-div-${attInt(r['staff_id'])}'), style: AppUI.cell, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        Expanded(flex: 3, child: Text(_uses(r).isEmpty ? '-' : _uses(r), style: AppUI.muted, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: AppUI.chip(r['is_active'] == false ? 'Inactive' : 'Active', r['is_active'] == false ? AppStatus.neutral : AppStatus.success),
                          ),
                        ),
                        SizedBox(
                          width: 96,
                          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            IconButton(
                                key: ValueKey('attstaff-edit-${attInt(r['staff_id'])}'),
                                tooltip: 'Edit',
                                onPressed: () => _edit(r),
                                icon: const Icon(Icons.edit_outlined, size: 18)),
                            IconButton(
                                key: ValueKey('attstaff-remove-${attInt(r['staff_id'])}'),
                                tooltip: 'Remove',
                                onPressed: () => _remove(r),
                                icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error)),
                          ]),
                        ),
                      ]),
                    ),
                ]),
        ),
      ),
    ]);
  }
}

// ── Sections ─────────────────────────────────────────────────────────────────
class _SectionsTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _SectionsTab({super.key, required this.l, required this.reload});

  @override
  State<_SectionsTab> createState() => _SectionsTabState();
}

class _SectionsTabState extends State<_SectionsTab> {
  /// cla_id -> the row being edited.
  final Map<int, Map<String, dynamic>> _rows = {};
  final Map<int, TextEditingController> _rooms = {};
  final Set<int> _changed = {};
  bool _saving = false;
  int? _bulkYear;

  @override
  void initState() {
    super.initState();
    for (final s in _list(widget.l, 'sections')) {
      final id = attInt(s['cla_id']);
      _rows[id] = s;
      _rooms[id] = TextEditingController(text: attText(s['room_no']));
    }
  }

  @override
  void dispose() {
    for (final c in _rooms.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(int id, String k, Object? v) => setState(() {
        _rows[id]![k] = v;
        if (k == 'academic_year_id' && v != null && _rows[id]!['set_up'] != true) _rows[id]!['is_active'] = true;
        _changed.add(id);
      });

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await AttendanceService.saveSections([
        for (final id in _changed)
          {
            'cla_id': id,
            'academic_year_id': _rows[id]!['academic_year_id'],
            'class_teacher_staf_id': _rows[id]!['class_teacher_staf_id'],
            'room_no': _rooms[id]!.text.trim(),
            'is_active': _rows[id]!['is_active'] != false,
          },
      ]);
      if (!mounted) return;
      attSnack(context, 'Sections saved.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final years = _streamYears(widget.l);
    final staff = _staffPicks(widget.l);
    final yearItems = <(int?, String)>[(null, 'No attendance'), for (final y in years) (attInt(y['academic_year_id']), attText(y['stream_code']))];
    final staffPicks = _staffPicks(widget.l);
    final ids = _rows.keys.toList();
    return AttCard(
      icon: 'teacher',
      title: 'Sections',
      subtitle: 'The stream, class teacher (class in-charge) and room of each section this year',
      trailing: [
        if (years.isNotEmpty) ...[
          SizedBox(
            width: 170.w,
            child: _drop<int>(context,
                value: _bulkYear,
                hint: 'Stream for all',
                items: [for (final y in yearItems.skip(1)) (y.$1!, y.$2)],
                onChanged: (v) => setState(() => _bulkYear = v)),
          ),
          OutlinedButton(
            style: AppUI.secondary(context),
            onPressed: _bulkYear == null
                ? null
                : () {
                    for (final id in ids) {
                      if (_rows[id]!['set_up'] != true || attInt(_rows[id]!['sheets']) == 0) _set(id, 'academic_year_id', _bulkYear);
                    }
                  },
            child: const Text('Apply to All'),
          ),
        ],
        ElevatedButton(
          key: const ValueKey('att-sections-save'),
          style: AppUI.primary(context),
          onPressed: _changed.isEmpty || _saving ? null : _save,
          child: Text(_changed.isEmpty ? 'Saved' : 'Save (${_changed.length})'),
        ),
      ],
      child: years.isEmpty
          ? AppUI.empty(
              title: 'Add a stream first', why: 'Year & Terms: add the board with this year\'s dates, then pick it for each section here.', icon: 'teacher')
          : Column(children: [
              attHeadRow([
                AppUI.th('Section', flex: 2),
                AppUI.th('Standard', flex: 2),
                AppUI.th('Division', flex: 2),
                AppUI.th('Students', flex: 1),
                AppUI.th('Stream', flex: 3),
                AppUI.th('Class teacher', flex: 4),
                AppUI.th('Room', flex: 2),
                AppUI.th('Active', flex: 1),
              ]),
              Expanded(
                child: ListView.builder(
                  itemCount: ids.length,
                  itemBuilder: (_, i) {
                    final id = ids[i];
                    final r = _rows[id]!;
                    final on = attIntOrNull(r['academic_year_id']) != null;
                    return Container(
                      color: _changed.contains(id) ? AppColors.goldSoft : (i.isEven ? Colors.white : AppColors.surface),
                      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
                      child: Row(children: [
                        Expanded(flex: 2, child: Text(attText(r['claname']), style: AppUI.label)),
                        Expanded(flex: 2, child: Text(attText(r['courname']), style: AppUI.cell)),
                        Expanded(flex: 2, child: Text(attText(r['divname']).isEmpty ? '-' : attText(r['divname']), style: AppUI.cell)),
                        Expanded(flex: 1, child: Text('${attInt(r['strength'])}', style: AppUI.cell)),
                        Expanded(
                          flex: 3,
                          child: Padding(
                            padding: EdgeInsets.only(right: 8.w),
                            child: _drop<int?>(context,
                                key: ValueKey('sec-stream-$id'),
                                value: attIntOrNull(r['academic_year_id']),
                                items: yearItems,
                                onChanged: (v) => _set(id, 'academic_year_id', v)),
                          ),
                        ),
                        Expanded(
                          flex: 4,
                          child: Padding(
                            padding: EdgeInsets.only(right: 8.w),
                            child: AppSearchPickField<num>(
                                key: ValueKey('sec-teacher-$id'),
                                value: r['class_teacher_staf_id'] as num?,
                                items: staffPicks,
                                hint: staff.isEmpty ? _kNoAttStaff : 'Search teacher',
                                title: 'Class teacher of ${attText(r['claname'])}',
                                noneLabel: '-',
                                onChanged: (v) => _set(id, 'class_teacher_staf_id', v)),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Padding(
                            padding: EdgeInsets.only(right: 8.w),
                            child: TextField(
                              controller: _rooms[id],
                              enabled: on,
                              maxLength: 20,
                              style: AppUI.fieldText(context),
                              onChanged: (_) => setState(() => _changed.add(id)),
                              decoration: AppUI.field(context, '', dense: true).copyWith(counterText: ''),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 1,
                          child: Switch(value: on && r['is_active'] != false, onChanged: on ? (v) => _set(id, 'is_active', v) : null),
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

// ── Calendar ─────────────────────────────────────────────────────────────────
class _CalendarTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _CalendarTab({required this.l, required this.reload});

  @override
  State<_CalendarTab> createState() => _CalendarTabState();
}

/// Redesigned (user, 2026-12-01: "remove stream selection and add term
/// selection and redesign"): no stream dropdown; the terms sit as tabs across
/// the top (dates, how far through, NOW on today's). The picked term decides
/// the month buttons, the counts and the Holidays & Special Days list; its
/// days show in full, another term's days are faded (a tap shows that term).
/// A school with more than one stream sees "CBSE · Term I" on the tabs.
class _CalendarTabState extends State<_CalendarTab> {
  int? _termId;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  /// The stream year whose calendar is in [_days].
  int? _loadedAy;
  List<Map<String, dynamic>> _days = const [];
  bool _loading = false;

  /// The term colours, as Year & Terms paints them.
  static const _tones = [AppColors.primary, AppColors.gold, AppColors.teal, AppColors.info, AppColors.error];

  @override
  void initState() {
    super.initState();
    _pickStart();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CalendarTab old) {
    super.didUpdateWidget(old);
    // the term shown is gone (removed in Year & Terms): start again
    if (_term == null) {
      _pickStart();
      if (_ay != _loadedAy) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _load();
        });
      }
    }
  }

  /// Today, by the server's clock.
  DateTime get _today => DateUtils.dateOnly(attParse(widget.l['today']) ?? DateTime.now());

  List<Map<String, dynamic>> get _years => _streamYears(widget.l);

  /// Every term of every stream year: stream by stream, each in date order
  /// (the order Year & Terms colours them in).
  List<Map<String, dynamic>> get _allTerms {
    final ays = [for (final y in _years) attInt(y['academic_year_id'])];
    return [
      for (final t in _list(widget.l, 'terms'))
        if (ays.contains(attInt(t['academic_year_id']))) t
    ]..sort((a, b) {
        final s = ays.indexOf(attInt(a['academic_year_id'])).compareTo(ays.indexOf(attInt(b['academic_year_id'])));
        return s != 0 ? s : attText(a['start_date']).compareTo(attText(b['start_date']));
      });
  }

  /// The term picked.
  Map<String, dynamic>? get _term {
    for (final t in _allTerms) {
      if (attInt(t['term_id']) == _termId) return t;
    }
    return null;
  }

  /// The stream year shown: the picked term's.
  int? get _ay {
    final t = _term;
    if (t != null) return attInt(t['academic_year_id']);
    return _years.isEmpty ? null : attInt(_years.first['academic_year_id']);
  }

  Map<String, dynamic>? get _year {
    for (final y in _years) {
      if (attInt(y['academic_year_id']) == _ay) return y;
    }
    return null;
  }

  /// The terms of the stream year shown.
  List<Map<String, dynamic>> get _terms => [
        for (final t in _allTerms)
          if (attInt(t['academic_year_id']) == _ay) t
      ];

  static bool _covers(Map<String, dynamic> t, DateTime d) {
    final s = attParse(t['start_date']), e = attParse(t['end_date']);
    return s != null && e != null && !d.isBefore(s) && !d.isAfter(e);
  }

  /// The term a date falls in (of the stream shown); null = none (no
  /// attendance can be taken).
  Map<String, dynamic>? _termOf(DateTime d) {
    for (final t in _terms) {
      if (_covers(t, d)) return t;
    }
    return null;
  }

  /// The term today falls in, the shown stream's first; null = none.
  Map<String, dynamic>? get _todayTerm {
    final today = _today;
    final hits = [
      for (final t in _allTerms)
        if (_covers(t, today)) t
    ];
    if (hits.isEmpty) return null;
    return hits.firstWhere((t) => attInt(t['academic_year_id']) == _ay, orElse: () => hits.first);
  }

  /// Opens on today's term; else the next to start; else the last one.
  void _pickStart() {
    final all = _allTerms;
    var pick = _todayTerm;
    if (pick == null) {
      for (final t in all) {
        if (attParse(t['start_date'])?.isAfter(_today) ?? false) {
          pick = t;
          break;
        }
      }
    }
    pick ??= all.isEmpty ? null : all.last;
    _termId = pick == null ? null : attInt(pick['term_id']);
    _month = _startMonth(pick);
  }

  /// Today's month when the term has today, else the term's first month.
  DateTime _startMonth(Map<String, dynamic>? t) {
    final today = _today;
    final s = attParse(t?['start_date']);
    if (t == null || s == null || _covers(t, today)) return DateTime(today.year, today.month);
    return DateTime(s.year, s.month);
  }

  void _pickTerm(Map<String, dynamic> t, {DateTime? month}) {
    setState(() {
      _termId = attInt(t['term_id']);
      _month = month ?? _startMonth(t);
    });
    if (_ay != _loadedAy) _load();
  }

  /// The months a term runs through.
  static List<DateTime> _termMonths(Map<String, dynamic> t) {
    final s = attParse(t['start_date']), e = attParse(t['end_date']);
    if (s == null || e == null) return const [];
    return [for (var m = DateTime(s.year, s.month); !m.isAfter(DateTime(e.year, e.month)); m = DateTime(m.year, m.month + 1)) m];
  }

  /// "Term II", or "CBSE · Term II" when more than one stream has terms.
  String _termName(Map<String, dynamic> t, bool multi) {
    if (!multi) return attText(t['term_name']);
    final ay = attInt(t['academic_year_id']);
    final y = _years.firstWhere((y) => attInt(y['academic_year_id']) == ay, orElse: () => const {});
    return '${attText(y['stream_code'])} · ${attText(t['term_name'])}';
  }

  bool get _multi => {for (final t in _allTerms) attInt(t['academic_year_id'])}.length > 1;

  Future<void> _load() async {
    final ay = _ay;
    if (ay == null) return;
    setState(() => _loading = true);
    try {
      final d = await AttendanceService.calendar(ay);
      if (mounted) {
        setState(() {
          _days = d;
          _loadedAy = ay;
        });
      }
    } catch (e) {
      if (mounted) attError(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The stream-wide calendar row of a date, if any.
  Map<String, dynamic>? _row(DateTime d) {
    for (final r in _days) {
      if (attParse(r['cal_date']) == d && r['div_id'] == null) return r;
    }
    return null;
  }

  /// A day of the calendar: inside the stream's year and a term. Only one
  /// that is not over can be changed (user, 2026-11-25: "if the date is
  /// finished cannot edit").
  bool _inTerm(DateTime d, DateTime? ys, DateTime? ye) =>
      ys != null && ye != null && !d.isBefore(ys) && !d.isAfter(ye) && _termOf(d) != null;

  /// The picked term's days from [from] to [to]: working days (a half day
  /// counts as half) and how many of each kind.
  ({double work, int holiday, int half, int exam, int event, int off}) _counts(Map<String, dynamic> t, DateTime from, DateTime to) {
    double work = 0;
    var holiday = 0, half = 0, exam = 0, event = 0, off = 0;
    for (var d = from; !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1)) {
      if (!_covers(t, d)) continue;
      final r = _row(d);
      final whole = r == null || (r['fn_working'] != false && r['an_working'] != false) ? 1.0 : 0.5;
      switch (_look(d).$1) {
        case 'HOLIDAY':
          holiday++;
        case 'WEEKEND':
          off++;
        case 'HALF_DAY':
          half++;
          work += 0.5;
        case 'EXAM':
          exam++;
          work += whole;
        case 'EVENT':
          event++;
          work += whole;
        default:
          work += whole;
      }
    }
    return (work: work, holiday: holiday, half: half, exam: exam, event: event, off: off);
  }

  static String _half(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '${v.floor()}½';

  List<Map<String, dynamic>> _divRows(DateTime d) => [
        for (final r in _days)
          if (attParse(r['cal_date']) == d && r['div_id'] != null) r
      ];

  (String, Color) _look(DateTime d) {
    final r = _row(d);
    final type = r == null ? (d.weekday == 7 ? 'WEEKEND' : 'WORKING') : attText(r['day_type']);
    return (type, attDayColor(type));
  }

  /// "Half day (FN)" says which session works.
  static String _typeText(String type, Map<String, dynamic>? r) =>
      type == 'HALF_DAY' && r != null ? 'Half day (${r['fn_working'] == true ? 'FN' : 'AN'})' : (kAttDayTypes[type] ?? type);

  /// The kinds of day, each in its own colour (the one picked filled).
  static const _kinds = ['HOLIDAY', 'HALF_DAY', 'EXAM', 'EVENT', 'WEEKEND', 'WORKING'];

  Widget _kindChips(String value, ValueChanged<String> onPick) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in _kinds)
          InkWell(
            key: ValueKey('cal-kind-$k'),
            borderRadius: BorderRadius.circular(20),
            onTap: () => onPick(k),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: value == k ? attDayColor(k) : attDayColor(k).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: attDayColor(k).withValues(alpha: value == k ? 1 : 0.45)),
              ),
              child:
                  Text(kAttDayTypes[k] ?? k, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: value == k ? Colors.white : attDayColor(k))),
            ),
          ),
      ]);

  /// [row]: a calendar entry picked in the list (a division's own too);
  /// else the date's stream-wide entry, if any.
  Future<void> _editDay(DateTime d, {Map<String, dynamic>? row}) async {
    final y = _year;
    if (y == null) return;
    // user, 2026-11-25: "if the date is finished cannot edit"
    if (d.isBefore(_today)) {
      attSnack(context, '${attDate(d)} is over: a day that has passed cannot be changed.', error: true);
      return;
    }
    // user, 2026-11-25: "if term not created calender cannot be edit"
    if (_termOf(d) == null) {
      attSnack(context, 'No term covers ${attDate(d)}: add the term in Year & Terms first.', error: true);
      return;
    }
    final existing = row ?? _row(d);
    var type = existing == null ? 'HOLIDAY' : attText(existing['day_type']);
    var half = existing != null && existing['an_working'] == true && existing['fn_working'] != true ? 'AN' : 'FN';
    DateTime? to = d;
    int? div = attIntOrNull(existing?['div_id']);
    final remarks = TextEditingController(text: attText(existing?['remarks']));
    final divisions = _list(widget.l, 'divisions');
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(attDayLabel(d)),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              _dialogField('This day is', _kindChips(type, (k) => set(() => type = k))),
              if (type == 'HALF_DAY')
                _dialogField(
                    'The session that works',
                    _drop<String>(ctx,
                        value: half, items: const [('FN', 'FN (forenoon)'), ('AN', 'AN (afternoon)')], onChanged: (v) => set(() => half = v ?? 'FN'))),
              _dialogField(
                  'Till (for more than one day)', AttDateField(value: to, first: d, last: attParse(y['end_date']), onPicked: (v) => set(() => to = v))),
              if (divisions.isNotEmpty)
                _dialogField(
                    'Only for a division',
                    _drop<int?>(ctx,
                        value: div,
                        items: [
                          (null, 'Whole school'),
                          for (final dv in divisions) (attInt(dv['div_id']), attText(dv['divname'])),
                        ],
                        onChanged: (v) => set(() => div = v))),
              _dialogField(
                  'Note',
                  TextField(
                      key: const ValueKey('cal-note'),
                      controller: remarks,
                      maxLength: 200,
                      style: AppUI.fieldText(ctx),
                      decoration: AppUI.field(ctx, 'e.g. Diwali').copyWith(counterText: ''))),
            ]),
          ),
          actions: [
            if (existing != null)
              TextButton(onPressed: () => Navigator.pop(ctx, 'reset'), child: const Text('Back to normal', style: TextStyle(color: AppColors.error))),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text(AppText.cancel)),
            ElevatedButton(style: AppUI.primary(ctx), onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
          ],
        ),
      ),
    );
    try {
      if (r == 'reset' && existing != null) {
        await AttendanceService.deleteCalendarDay(attInt(existing['calendar_day_id']));
      } else if (r == 'save') {
        await AttendanceService.saveCalendar({
          'academic_year_id': _ay,
          'from_date': AttendanceService.day(d),
          'to_date': AttendanceService.day(to ?? d),
          'div_id': div,
          'day_type': type,
          'working_session': half,
          'remarks': remarks.text.trim(),
        });
      } else {
        return;
      }
      if (!mounted) return;
      attSnack(context, 'Calendar saved.');
      await _load();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  Future<void> _weeklyOffs() async {
    var sunday = true, saturday = false;
    final sats = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Weekly Offs'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Marked on the days of every term this year. Days already in the calendar, or already entered, are left as they are.',
                  style: AppUI.muted),
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero, value: sunday, onChanged: (v) => set(() => sunday = v ?? false), title: const Text('Every Sunday')),
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero, value: saturday, onChanged: (v) => set(() => saturday = v ?? false), title: const Text('Every Saturday')),
              if (!saturday)
                Wrap(spacing: 8, children: [
                  for (final n in [1, 2, 3, 4, 5])
                    FilterChip(
                      label: Text('$n${n == 1 ? 'st' : n == 2 ? 'nd' : n == 3 ? 'rd' : 'th'} Saturday'),
                      selected: sats.contains(n),
                      onSelected: (v) => set(() => v ? sats.add(n) : sats.remove(n)),
                    ),
                ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text(AppText.cancel)),
            ElevatedButton(style: AppUI.primary(ctx), onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark')),
          ],
        ),
      ),
    );
    if (ok != true || _ay == null) return;
    try {
      final n = await AttendanceService.markWeekends(_ay!, [if (sunday) 7, if (saturday) 6], saturday ? const [] : (sats.toList()..sort()));
      if (!mounted) return;
      attSnack(context, n == 0 ? 'Nothing new to mark.' : '$n weekly offs marked.');
      await _load();
    } catch (e) {
      if (mounted) attError(context, e);
    }
  }

  // ── the term tabs ──────────────────────────────────────────────────────
  /// The terms side by side; scrolls sideways only when they do not fit.
  Widget _termTabs() {
    final all = _allTerms;
    final multi = _multi;
    Color tone(Map<String, dynamic> t) {
      final same = [
        for (final x in all)
          if (attInt(x['academic_year_id']) == attInt(t['academic_year_id'])) x
      ];
      return _tones[same.indexOf(t) % _tones.length];
    }

    return LayoutBuilder(builder: (context, c) {
      final gap = 10.w;
      const minW = 200.0;
      final fits = all.length * minW + (all.length - 1) * gap <= c.maxWidth;
      // (no LayoutBuilder inside: IntrinsicHeight cannot measure one)
      final each = fits && all.isNotEmpty ? (c.maxWidth - (all.length - 1) * gap) / all.length : minW;
      final tabs = [for (final t in all) _termTab(t, tone(t), multi, wide: each >= 270)];
      if (fits) {
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < tabs.length; i++) ...[if (i > 0) SizedBox(width: gap), Expanded(child: tabs[i])],
          ]),
        );
      }
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < tabs.length; i++) ...[if (i > 0) SizedBox(width: gap), SizedBox(width: minW, child: tabs[i])],
          ]),
        ),
      );
    });
  }

  /// A term: colour, name, NOW / OVER, its dates and how far through it is.
  /// [wide]: room for "Day 1 of 90" beside the dates.
  Widget _termTab(Map<String, dynamic> t, Color tone, bool multi, {bool wide = false}) {
    final id = attInt(t['term_id']);
    final sel = id == _termId;
    final s = attParse(t['start_date']), e = attParse(t['end_date']);
    final today = _today;
    final total = s == null || e == null ? 0 : e.difference(s).inDays + 1;
    final now = _covers(t, today);
    final over = e != null && today.isAfter(e);
    final done = over ? total : (now ? today.difference(s!).inDays + 1 : 0);
    return Material(
      color: sel ? AppColors.primaryTint : AppColors.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.r),
        side: BorderSide(color: sel ? AppColors.primary : AppColors.line, width: sel ? 1.6 : 1),
      ),
      child: InkWell(
        key: ValueKey('cal-term-$id'),
        onTap: sel ? null : () => _pickTerm(t),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12.w, 9.h, 12.w, 10.h),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(3))),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(_termName(t, multi),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppUI.label.copyWith(fontSize: 13.5.sp, color: sel ? AppColors.primaryText : AppColors.ink)),
              ),
              if (now)
                AppUI.chip('Now', AppStatus.success)
              else if (over)
                Text('OVER', style: AppUI.caps.copyWith(fontSize: 10.sp))
              else
                Text('TO COME', style: AppUI.caps.copyWith(fontSize: 10.sp, color: AppColors.teal)),
            ]),
            SizedBox(height: 3.h),
            // the dates always whole; "Day 1 of 90" beside them when there is room
            Row(children: [
              Expanded(
                child: Text(s == null || e == null ? '-' : '${attDate(s)} to ${attDate(e)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 12.sp)),
              ),
              if (wide) ...[
                SizedBox(width: 8.w),
                Text(now ? 'Day $done of $total' : '$total days', style: AppUI.muted.copyWith(fontSize: 11.sp)),
              ],
            ]),
            SizedBox(height: 7.h),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 4, color: tone, backgroundColor: AppColors.segmentBg),
            ),
          ]),
        ),
      ),
    );
  }

  // ── the month ──────────────────────────────────────────────────────────
  /// "December 2026" with the month's counts under it; the term's months as
  /// buttons on the right, then Today.
  Widget _monthRow(Map<String, dynamic> t, DateTime today) {
    final todayTerm = _todayTerm;
    final atToday = todayTerm != null && attInt(todayTerm['term_id']) == _termId && _month.year == today.year && _month.month == today.month;
    return Row(children: [
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('${_kMonthsLong[_month.month - 1]} ${_month.year}', key: const ValueKey('cal-month'), maxLines: 1, style: AppUI.cardTitle.copyWith(fontSize: 18.sp)),
        SizedBox(height: 2.h),
        _summary(t),
      ]),
      SizedBox(width: 16.w),
      Expanded(
        child: Align(
          alignment: Alignment.centerRight,
          child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6.w, runSpacing: 6.h, children: [
            for (final m in _termMonths(t)) _monthPill(m, today),
            SizedBox(width: 4.w),
            OutlinedButton(
                key: const ValueKey('cal-today'),
                style: AppUI.secondary(context),
                onPressed: atToday || todayTerm == null ? null : () => _pickTerm(todayTerm, month: DateTime(today.year, today.month)),
                child: const Text('Today')),
          ]),
        ),
      ),
    ]);
  }

  Widget _monthPill(DateTime m, DateTime today) {
    final sel = m.year == _month.year && m.month == _month.month;
    final isNow = m.year == today.year && m.month == today.month;
    return Tooltip(
      message: '${_kMonthsLong[m.month - 1]} ${m.year}',
      child: InkWell(
        key: ValueKey('cal-mon-${m.year}-${m.month}'),
        borderRadius: BorderRadius.circular(20),
        onTap: sel ? null : () => setState(() => _month = m),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 13.w, vertical: 6.h),
          decoration: BoxDecoration(
            color: sel ? AppColors.primary : (isNow ? AppColors.primaryTint : AppColors.card),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: sel ? AppColors.primary : (isNow ? AppColors.primaryLine : AppColors.line)),
          ),
          child: Text(kAttMonths[m.month - 1],
              style: TextStyle(
                  fontSize: 12.5.sp, fontWeight: FontWeight.w700, color: sel ? AppColors.onPrimary : (isNow ? AppColors.primary : AppColors.ink2))),
        ),
      ),
    );
  }

  /// "20½ working days · 1 holiday · 5 weekly offs": the picked term's days
  /// in the month shown.
  Widget _summary(Map<String, dynamic> t) {
    final first = DateTime(_month.year, _month.month), last = DateTime(_month.year, _month.month + 1, 0);
    final c = _counts(t, first, last);
    TextSpan n(String v) => TextSpan(text: v, style: AppUI.label.copyWith(fontSize: 13.sp));
    TextSpan w(String v) => TextSpan(text: v, style: AppUI.muted);
    return Text.rich(
      key: const ValueKey('cal-summary'),
      TextSpan(children: [
        n(_half(c.work)), w(c.work == 1 ? ' working day' : ' working days'), w('  ·  '),
        n('${c.holiday}'), w(c.holiday == 1 ? ' holiday' : ' holidays'), w('  ·  '),
        n('${c.off}'), w(c.off == 1 ? ' weekly off' : ' weekly offs'),
      ]),
    );
  }

  /// A day of the month inside the year that no term covers.
  bool _monthHasGap(DateTime? ys, DateTime? ye) {
    if (ys == null || ye == null) return false;
    final last = DateTime(_month.year, _month.month + 1, 0);
    for (var d = DateTime(_month.year, _month.month); !d.isAfter(last); d = DateTime(d.year, d.month, d.day + 1)) {
      if (!d.isBefore(ys) && !d.isAfter(ye) && _termOf(d) == null) return true;
    }
    return false;
  }

  Widget _gapNote() => Container(
        key: const ValueKey('cal-term-gap'),
        margin: EdgeInsets.only(top: 8.h),
        padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 7.h),
        decoration: BoxDecoration(
          color: AppColors.goldSoft,
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          border: Border.all(color: AppColors.goldLine),
        ),
        child: Row(children: [
          const Icon(Icons.info_outline, size: 15, color: AppColors.goldInk),
          SizedBox(width: 8.w),
          Expanded(
            child: Text('Greyed days are outside the terms and cannot be changed: add the term in Year & Terms.',
                style: AppUI.body.copyWith(fontSize: 12.5.sp, color: AppColors.goldInk)),
          ),
        ]),
      );

  /// The colour key, under the calendar.
  Widget _legend() => Wrap(spacing: 14.w, runSpacing: 6.h, children: [
        for (final k in _kinds)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: k == 'WORKING' ? AppColors.card : (k == 'WEEKEND' ? AppColors.sunken : attDayColor(k)),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: k == 'WORKING' || k == 'WEEKEND' ? AppColors.lineStrong : attDayColor(k)),
              ),
            ),
            const SizedBox(width: 5),
            Text(kAttDayTypes[k] ?? k, style: AppUI.muted.copyWith(fontSize: 12.sp)),
          ]),
      ]);

  /// The month: one row per week, always fitting the card (no scrolling).
  Widget _grid(DateTime today, DateTime? ys, DateTime? ye) {
    final first = DateTime(_month.year, _month.month);
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final lead = first.weekday - 1;
    final weeks = ((lead + days) / 7).ceil();
    return Column(children: [
      Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: 6.h),
              child: Text(kAttWeekdays[i].toUpperCase(),
                  textAlign: TextAlign.center, style: AppUI.tableHead.copyWith(color: i >= 5 ? AppColors.faint : AppColors.ink3)),
            ),
          ),
      ]),
      Expanded(
        child: Column(children: [
          for (var w = 0; w < weeks; w++)
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: Builder(builder: (_) {
                      final d = w * 7 + c - lead + 1;
                      return d < 1 || d > days ? const SizedBox() : _cell(d, ys, ye, today);
                    }),
                  ),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _cell(int d, DateTime? ys, DateTime? ye, DateTime today) {
    final date = DateTime(_month.year, _month.month, d);
    final term = _term;
    // the picked term's days show in full; only one not over can be changed
    // (user, 2026-11-25); another term's days are faded, a tap shows that term
    final inTerm = _inTerm(date, ys, ye);
    final mine = inTerm && term != null && _covers(term, date);
    final other = inTerm && !mine ? _termOf(date) : null;
    final open = mine && !date.isBefore(today);
    final past = mine && !open;
    final (type, c) = _look(date);
    final r = _row(date);
    final divs = _divRows(date);
    final isToday = date == today;
    final off = type == 'WEEKEND';
    final special = inTerm && type != 'WORKING';
    final remarks = attText(r?['remarks']);
    final cell = Padding(
      padding: EdgeInsets.all(3.w),
      child: InkWell(
        key: ValueKey('cal-day-$d'),
        borderRadius: BorderRadius.circular(10.r),
        onTap: open ? () => _editDay(date) : (other != null ? () => _pickTerm(other, month: _month) : null),
        child: Opacity(
          opacity: other != null ? 0.4 : (past ? 0.55 : 1),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: !inTerm ? AppColors.paper : (off ? AppColors.sunken : (special ? c.withValues(alpha: 0.08) : AppColors.card)),
              borderRadius: BorderRadius.circular(10.r),
              border: Border.all(
                  color: isToday ? AppColors.primary : (special && !off ? c.withValues(alpha: 0.35) : AppColors.line), width: isToday ? 1.5 : 1),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // a holiday, half day, exam or event: its colour down the left edge
              if (special && !off) Container(width: 3, color: c),
              Expanded(
                // a short cell shows the lines that fit whole; nothing overflows
                child: LayoutBuilder(builder: (context, box) {
                  final lines = ((box.maxHeight - 9.h - 24.w) / (13.5.sp)).floor();
                  return ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    maxHeight: double.infinity,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(7.w, 5.h, 6.w, 4.h),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Row(children: [
                          Container(
                            width: 24.w,
                            height: 24.w,
                            alignment: isToday ? Alignment.center : Alignment.centerLeft,
                            decoration: isToday ? const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle) : null,
                            child: Text('$d',
                                style: TextStyle(
                                    fontSize: 13.sp,
                                    fontWeight: FontWeight.w800,
                                    color: isToday ? AppColors.onPrimary : (inTerm ? AppColors.ink : AppColors.faint))),
                          ),
                          const Spacer(),
                          if (inTerm && divs.isNotEmpty)
                            Tooltip(
                              message: [for (final x in divs) '${attText(x['divname'])}: ${_typeText(attText(x['day_type']), x)}'].join('\n'),
                              child: Text('+${divs.length} div', style: TextStyle(fontSize: 9.5.sp, fontWeight: FontWeight.w700, color: AppColors.teal)),
                            ),
                        ]),
                        if (special)
                          Text(_typeText(type, r),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5.sp, fontWeight: FontWeight.w700, color: c)),
                        if (inTerm && remarks.isNotEmpty && lines >= (special ? 2 : 1))
                          Text(remarks, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.sp, color: AppColors.ink2)),
                      ]),
                    ),
                  ),
                  );
                }),
              ),
            ]),
          ),
        ),
      ),
    );
    return other == null ? cell : Tooltip(message: '${attText(other['term_name'])}: tap to show that term', child: cell);
  }

  // ── the term at a glance + Holidays & Special Days ─────────────────────
  /// The picked term's days by kind (weekly offs, holidays ... as tiles).
  Widget _termStats(Map<String, dynamic> t) {
    final s = attParse(t['start_date']), e = attParse(t['end_date']);
    if (s == null || e == null) return const SizedBox.shrink();
    final c = _counts(t, s, e);
    final gap = 8.w;
    Widget stat(String k, String value, String label) {
      final tint = k == 'WORKING' ? AppColors.primary : attDayColor(k);
      return Expanded(
        child: Container(
          key: ValueKey('cal-stat-$k'),
          padding: EdgeInsets.fromLTRB(10.w, 8.h, 8.w, 8.h),
          decoration: BoxDecoration(
            color: k == 'WORKING' ? AppColors.primaryTint : (k == 'WEEKEND' ? AppColors.sunken : tint.withValues(alpha: 0.06)),
            borderRadius: BorderRadius.circular(10.r),
            border: Border.all(color: k == 'WORKING' ? AppColors.primaryLine : (k == 'WEEKEND' ? AppColors.line : tint.withValues(alpha: 0.25))),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, maxLines: 1, style: AppFonts.figure(size: 20.sp, height: 1.1, color: k == 'WEEKEND' ? AppColors.ink2 : tint)),
            ),
            SizedBox(height: 3.h),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 11.5.sp, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
    }

    final total = e.difference(s).inDays + 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Text('${_termName(t, _multi).toUpperCase()} AT A GLANCE', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.caps)),
        Text('$total days', style: AppUI.muted.copyWith(fontSize: 12.sp)),
      ]),
      SizedBox(height: 8.h),
      Row(children: [
        stat('WORKING', _half(c.work), 'Working days'),
        SizedBox(width: gap),
        stat('HOLIDAY', '${c.holiday}', c.holiday == 1 ? 'Holiday' : 'Holidays'),
        SizedBox(width: gap),
        stat('HALF_DAY', '${c.half}', c.half == 1 ? 'Half day' : 'Half days'),
      ]),
      SizedBox(height: gap),
      Row(children: [
        stat('EXAM', '${c.exam}', c.exam == 1 ? 'Exam day' : 'Exam days'),
        SizedBox(width: gap),
        stat('EVENT', '${c.event}', c.event == 1 ? 'Event day' : 'Event days'),
        SizedBox(width: gap),
        stat('WEEKEND', '${c.off}', c.off == 1 ? 'Weekly off' : 'Weekly offs'),
      ]),
    ]);
  }

  /// The Holidays & Special Days list, month by month.
  Widget _specialList(List<Map<String, dynamic>> special) {
    final sorted = [...special]..sort((a, b) => attText(a['cal_date']).compareTo(attText(b['cal_date'])));
    final items = <Widget>[];
    String? month;
    for (final r in sorted) {
      final d = attParse(r['cal_date']);
      if (d == null) continue;
      final m = '${_kMonthsLong[d.month - 1]} ${d.year}';
      if (m != month) {
        month = m;
        items.add(Padding(padding: EdgeInsets.fromLTRB(16.w, 14.h, 16.w, 4.h), child: Text(m.toUpperCase(), style: AppUI.caps)));
      }
      items.add(_specialRow(r, d));
    }
    return ListView(padding: EdgeInsets.only(bottom: 8.h), children: items);
  }

  Widget _specialRow(Map<String, dynamic> r, DateTime d) {
    final type = attText(r['day_type']);
    final c = attDayColor(type);
    final sub = [if (attText(r['remarks']).isNotEmpty) attText(r['remarks']), if (attText(r['divname']).isNotEmpty) 'Only ${attText(r['divname'])}']
        .join(' · ');
    // a day that is over is kept as it was: faded, no Back to normal
    final past = d.isBefore(_today);
    return InkWell(
      key: ValueKey('cal-list-${attInt(r['calendar_day_id'])}'),
      // opens the day to change it (and shows its month); a past day says why not
      onTap: () {
        setState(() => _month = DateTime(d.year, d.month));
        _editDay(d, row: r);
      },
      child: Opacity(
        opacity: past ? 0.55 : 1,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
          child: Row(children: [
            Container(
              width: 46.w,
              height: 46.w,
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10.r),
                border: Border.all(color: c.withValues(alpha: 0.35)),
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${d.day}', style: TextStyle(fontSize: 16.sp, fontWeight: FontWeight.w800, color: c, height: 1.1)),
                Text(kAttWeekdays[d.weekday - 1].toUpperCase(), style: TextStyle(fontSize: 9.sp, fontWeight: FontWeight.w700, color: c)),
              ]),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(_typeText(type, r), style: AppUI.label.copyWith(color: c)),
                if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
              ]),
            ),
            if (past)
              Padding(padding: EdgeInsets.symmetric(horizontal: 10.w), child: Text('Over', style: AppUI.muted.copyWith(fontSize: 11.sp)))
            else
              IconButton(
                key: ValueKey('cal-list-clear-${attInt(r['calendar_day_id'])}'),
                tooltip: 'Back to normal',
                icon: const Icon(Icons.close, size: 16, color: AppColors.ink3),
                onPressed: () async {
                  try {
                    await AttendanceService.deleteCalendarDay(attInt(r['calendar_day_id']));
                    await _load();
                  } catch (e) {
                    if (mounted) attError(context, e);
                  }
                },
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final years = _years;
    if (years.isEmpty) {
      return Container(
          decoration: AppUI.card(),
          child: AppUI.empty(title: 'Add a stream first', why: 'Year & Terms: add the board with this year\'s dates.', icon: 'calendar-2'));
    }
    final today = _today;
    final term = _term;
    final y = _year;
    final ys = attParse(y?['start_date']);
    final ye = attParse(y?['end_date']);
    final multi = _multi;
    final nTerms = _terms.length;
    final special = term == null
        ? <Map<String, dynamic>>[]
        : [
            for (final r in _days)
              if (attText(r['day_type']) != 'WEEKEND' && _covers(term, attParse(r['cal_date']) ?? DateTime(0))) r,
          ];
    final termName = term == null ? '' : _termName(term, multi);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        flex: 7,
        child: AttCard(
          icon: 'calendar-2',
          title: 'Calendar',
          subtitle: ys == null || ye == null
              ? null
              : '${multi ? '${attText(y?['stream_code'])} year' : 'This year'}: ${attDate(ys)} to ${attDate(ye)}  ·  ${nTerms == 1 ? '1 term' : '$nTerms terms'}',
          trailing: [
            // the weekly offs are marked inside the terms only
            OutlinedButton.icon(
                key: const ValueKey('att-weekly-offs'),
                style: AppUI.secondary(context),
                onPressed: _terms.isEmpty ? null : _weeklyOffs,
                icon: const Icon(Icons.event_repeat, size: 16),
                label: const Text('Weekly Offs')),
          ],
          padding: EdgeInsets.fromLTRB(14.w, 12.h, 14.w, 10.h),
          child: term == null
              ? AppUI.empty(title: 'No terms yet', why: "Add the terms in Year & Terms first: the calendar opens for the terms' dates.", icon: 'calendar-2')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _termTabs(),
                  SizedBox(height: 12.h),
                  if (_loading)
                    const Expanded(child: AppLoading())
                  else ...[
                    _monthRow(term, today),
                    SizedBox(height: 10.h),
                    Expanded(child: _grid(today, ys, ye)),
                    if (_monthHasGap(ys, ye)) _gapNote(),
                    SizedBox(height: 8.h),
                    LayoutBuilder(
                      builder: (context, c) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: _legend()),
                        // a narrow window: the key alone (past days show faded)
                        if (c.maxWidth >= 860) ...[
                          SizedBox(width: 12.w),
                          Text('Tap a day to change it; a day that is over cannot be changed', style: AppUI.muted.copyWith(fontSize: 12.sp)),
                        ],
                      ]),
                    ),
                  ],
                ]),
        ),
      ),
      SizedBox(width: AppUI.gap),
      Expanded(
        flex: 4,
        child: AttCard(
          icon: 'calendar-remove',
          title: 'Holidays & Special Days',
          subtitle: term == null ? 'Weekly offs are not listed' : '$termName · ${special.length == 1 ? '1 day' : '${special.length} days'} (weekly offs not listed)',
          child: term == null
              ? AppUI.empty(title: 'None yet', why: 'Add the terms in Year & Terms, then tap a day on the calendar.', icon: 'calendar-remove')
              : _loading
                  ? const AppLoading()
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Padding(padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 12.h), child: _termStats(term)),
                      const Divider(height: 1, color: AppColors.divider),
                      Expanded(
                        child: special.isEmpty
                            ? AppUI.empty(title: 'None yet', why: 'Tap a day of $termName on the calendar.', icon: 'calendar-remove')
                            : _specialList(special),
                      ),
                    ]),
        ),
      ),
    ]);
  }
}

// ── Who Marks ────────────────────────────────────────────────────────────────
const _kWeekdaysLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// '08:45:00' -> '8:45 AM'; '' when not set.
String _clock(Object? v) {
  final p = attText(v).split(':');
  final h = p.length < 2 ? null : int.tryParse(p[0]);
  if (h == null) return '';
  return '${h % 12 == 0 ? 12 : h % 12}:${p[1]} ${h < 12 ? 'AM' : 'PM'}';
}

/// [1, 2, 3, 4, 5, 6] -> 'Mon–Sat'; [1, 3] -> 'Mon, Wed'; [1, 2, 6] -> 'Mon, Tue, Sat'.
String _dayRuns(Iterable<int> days) {
  final d = days.toSet().toList()..sort();
  final out = <String>[];
  var i = 0;
  while (i < d.length) {
    var j = i;
    while (j + 1 < d.length && d[j + 1] == d[j] + 1) {
      j++;
    }
    if (j - i >= 2) {
      out.add('${kAttWeekdays[d[i] - 1]}–${kAttWeekdays[d[j] - 1]}');
    } else {
      for (var k = i; k <= j; k++) {
        out.add(kAttWeekdays[d[k] - 1]);
      }
    }
    i = j + 1;
  }
  return out.join(', ');
}

/// Who marks each section's register, Monday to Sunday, FN and AN.
/// Redesigned (user, 2026-11-25: "redesign"): the sections down the left,
/// grouped by division, each with a ring showing how much of its Monday to
/// Saturday has a teacher; the picked section's week in the middle (a changed
/// day is highlighted until saved, Undo puts it back); on the right, who marks
/// what this week and the sessions still without a teacher.
class _WhoMarksTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _WhoMarksTab({super.key, required this.l, required this.reload});

  @override
  State<_WhoMarksTab> createState() => _WhoMarksTabState();
}

class _WhoMarksTabState extends State<_WhoMarksTab> {
  /// The section picked last: still picked when the tab is rebuilt after a save.
  static int? _lastCla;

  static const _kSessions = ['FN', 'AN'];

  /// Monday to Saturday, FN and AN.
  static const _kWeek = 12;

  int? _cla;

  /// "weekday-session" -> staf_id: as being edited, and as saved.
  final Map<String, num?> _plan = {};
  final Map<String, num?> _saved = {};
  bool _saving = false;
  final _search = TextEditingController();

  List<Map<String, dynamic>> get _sections => [
        for (final s in _list(widget.l, 'sections'))
          if (s['set_up'] == true) s
      ];

  /// Each section's saved week.
  late final Map<int, Map<String, num?>> _weeks = () {
    final m = <int, Map<String, num?>>{};
    for (final t in _list(widget.l, 'session_teachers')) {
      (m[attInt(t['cla_id'])] ??= {})['${attInt(t['weekday'])}-${t['session_code']}'] = t['staf_id'] as num?;
    }
    return m;
  }();

  @override
  void initState() {
    super.initState();
    final secs = _sections;
    if (secs.isEmpty) return;
    _pick(secs.any((s) => attInt(s['cla_id']) == _lastCla) ? _lastCla! : attInt(secs.first['cla_id']));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _pick(int cla) {
    _cla = cla;
    _lastCla = cla;
    _saved
      ..clear()
      ..addAll(_weeks[cla] ?? const {});
    _plan
      ..clear()
      ..addAll(_saved);
  }

  bool _changed(String k) => _plan[k] != _saved[k];

  bool get _dirty => [
        for (var w = 1; w <= 7; w++)
          for (final s in _kSessions) '$w-$s'
      ].any(_changed);

  /// The Monday-to-Saturday sessions of [p] that have a teacher.
  int _filled(Map<String, num?> p) => [
        for (var w = 1; w <= 6; w++)
          for (final s in _kSessions) p['$w-$s']
      ].where((x) => x != null).length;

  /// The week of [s]: as being edited for the picked section, else as saved.
  Map<String, num?> _weekOf(Map<String, dynamic> s) {
    final id = attInt(s['cla_id']);
    return id == _cla ? _plan : (_weeks[id] ?? const {});
  }

  Future<void> _choose(int cla) async {
    if (cla == _cla) return;
    if (_dirty && !await confirmAtt(context, title: 'Discard changes?', message: 'This section\'s week is not saved yet.', ok: 'Discard', danger: true)) {
      return;
    }
    if (mounted) setState(() => _pick(cla));
  }

  Future<void> _save() async {
    final cla = _cla;
    if (cla == null) return;
    setState(() => _saving = true);
    try {
      await AttendanceService.saveSessionTeachers(cla, [
        for (var w = 1; w <= 7; w++)
          for (final s in _kSessions) {'weekday': w, 'session_code': s, 'staf_id': _plan['$w-$s']},
      ]);
      if (!mounted) return;
      attSnack(context, 'Saved. It applies from today.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final secs = _sections;
    if (secs.isEmpty) {
      return Container(
          decoration: AppUI.card(), child: AppUI.empty(title: 'No sections take attendance yet', why: 'Set them up under Sections.', icon: 'user-tick'));
    }
    final sec = secs.where((x) => attInt(x['cla_id']) == _cla).firstOrNull;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: 320.w, child: _sectionPanel(secs)),
      SizedBox(width: AppUI.gap),
      Expanded(child: sec == null ? const SizedBox() : _weekCard(sec)),
    ]);
  }

  // ── the sections ──────────────────────────────────────────────────────────
  Widget _sectionPanel(List<Map<String, dynamic>> secs) {
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final s in secs)
        if (q.isEmpty || [s['claname'], s['courname'], s['divname'], s['class_teacher']].any((v) => attText(v).toLowerCase().contains(q))) s
    ];
    final whole = secs.where((s) => _filled(_weekOf(s)) == _kWeek).length;
    // grouped by division, in the order they come
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final s in shown) {
      (groups[attText(s['divname'])] ??= []).add(s);
    }
    final named = groups.keys.any((k) => k.isNotEmpty);
    return Container(
      decoration: AppUI.card(),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(AppUI.cardPad, 14.h, AppUI.cardPad, 10.h),
          child: AppUI.cardHeader(icon: 'teacher', title: 'Sections', subtitle: 'Whole week set: $whole of ${secs.length}'),
        ),
        if (secs.length > 8)
          Padding(
            padding: EdgeInsets.fromLTRB(12.w, 0, 12.w, 10.h),
            child: TextField(
              key: const ValueKey('who-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              style: AppUI.fieldText(context),
              decoration: AppUI.field(context, 'Search section or teacher', leadingIcon: 'search-normal', dense: true),
            ),
          ),
        const Divider(height: 1, color: AppColors.divider),
        Expanded(
          child: Material(
            type: MaterialType.transparency,
            child: shown.isEmpty
                ? AppUI.empty(title: 'No section matches', icon: 'search-normal')
                : ListView(padding: EdgeInsets.symmetric(vertical: 6.h), children: [
                    for (final g in groups.entries) ...[
                      if (named)
                        Padding(
                          padding: EdgeInsets.fromLTRB(18.w, 10.h, 18.w, 4.h),
                          child: Text((g.key.isEmpty ? 'No division' : g.key).toUpperCase(), style: AppUI.caps),
                        ),
                      for (final s in g.value) _sectionRow(s),
                    ],
                  ]),
          ),
        ),
      ]),
    );
  }

  Widget _sectionRow(Map<String, dynamic> s) {
    final id = attInt(s['cla_id']);
    final on = id == _cla;
    final teacher = attText(s['class_teacher']);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 2.h),
      child: InkWell(
        key: ValueKey('who-sec-$id'),
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        onTap: () => _choose(id),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 8.h),
          decoration: BoxDecoration(
            color: on ? AppColors.primaryTint : null,
            borderRadius: BorderRadius.circular(AppUI.controlRadius),
            border: Border.all(color: on ? AppColors.primaryLine : Colors.transparent),
          ),
          child: Row(children: [
            _ring(_filled(_weekOf(s))),
            SizedBox(width: 10.w),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(attText(s['claname']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppUI.label.copyWith(fontSize: 13.5.sp, color: on ? AppColors.primaryText : AppColors.ink)),
                Text(teacher.isEmpty ? 'No class teacher' : teacher,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 12.sp)),
              ]),
            ),
            if (on && _dirty) ...[
              SizedBox(width: 6.w),
              Tooltip(
                message: 'Not saved yet',
                child: Container(
                    key: const ValueKey('who-sec-unsaved'),
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(color: AppColors.gold, shape: BoxShape.circle)),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  /// How much of Monday to Saturday has a teacher: a ring with the count, a
  /// tick when all 12 sessions do.
  Widget _ring(int f) {
    final all = f == _kWeek;
    final c = all ? AppColors.primary : (f == 0 ? AppColors.ink3 : AppColors.goldDark);
    final size = 30.w < 26 ? 26.0 : 30.w;
    return Tooltip(
      message: '$f of $_kWeek sessions, Monday to Saturday, have a teacher',
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(child: CircularProgressIndicator(value: f / _kWeek, strokeWidth: 3, backgroundColor: AppColors.track, color: c)),
          all
              ? Icon(Icons.check_rounded, size: size * 0.5, color: c)
              : Text('$f', style: TextStyle(fontSize: 11.sp < 10 ? 10 : 11.sp, fontWeight: FontWeight.w800, color: c)),
        ]),
      ),
    );
  }

  // ── the picked section's week ─────────────────────────────────────────────
  double get _dayW => 150.w;

  Widget _weekCard(Map<String, dynamic> sec) {
    final teacher = sec['class_teacher_staf_id'] as num?;
    final staffPicks = _staffPicks(widget.l);
    final stream = [
      for (final x in _list(widget.l, 'streams'))
        if (attIntOrNull(x['stream_id']) != null && attIntOrNull(x['stream_id']) == attIntOrNull(sec['stream_id'])) attText(x['stream_code'])
    ].firstOrNull;
    final facts = [
      if (stream != null && stream.isNotEmpty) stream,
      '${attInt(sec['strength'])} students',
      attText(sec['class_teacher']).isEmpty ? 'No class teacher' : 'Class teacher ${attText(sec['class_teacher'])}',
    ].join('  ·  ');
    final dirty = _dirty;
    final monday = _plan['1-FN'] != null || _plan['1-AN'] != null;
    return AttCard(
      icon: 'user-tick',
      title: 'Who Marks · ${attText(sec['claname'])}',
      subtitle: facts,
      trailing: [
        if (dirty)
          OutlinedButton(
            key: const ValueKey('who-undo'),
            style: AppUI.secondary(context),
            onPressed: _saving
                ? null
                : () => setState(() => _plan
                  ..clear()
                  ..addAll(_saved)),
            child: const Text('Undo'),
          ),
        ElevatedButton(
          key: const ValueKey('who-save'),
          style: AppUI.primary(context),
          onPressed: !dirty || _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
      child: LayoutBuilder(builder: (context, c) {
        // the quick fills sit over the week they fill (they wrap, never overflow)
        final tools = Padding(
          padding: EdgeInsets.fromLTRB(16.w, 10.h, 16.w, 10.h),
          child: Wrap(spacing: 10.w, runSpacing: 8.h, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('QUICK FILL', style: AppUI.caps),
            // the same teachers on every working day
            OutlinedButton(
              key: const ValueKey('who-copy-monday'),
              style: AppUI.secondary(context),
              onPressed: !monday
                  ? null
                  : () => setState(() {
                        for (var w = 2; w <= 6; w++) {
                          for (final s in _kSessions) {
                            _plan['$w-$s'] = _plan['1-$s'];
                          }
                        }
                      }),
              child: const Text('Same as Monday'),
            ),
            if (teacher != null)
              OutlinedButton(
                key: const ValueKey('who-class-teacher'),
                style: AppUI.secondary(context),
                onPressed: () => setState(() {
                  for (var w = 1; w <= 6; w++) {
                    _plan['$w-FN'] = teacher;
                  }
                }),
                child: const Text('Class Teacher for FN'),
              ),
          ]),
        );
        final rows = <Widget>[tools, _weekHead(), for (var w = 1; w <= 7; w++) _dayRow(w, staffPicks), _note()];
        // narrow: the summary under the week
        if (c.maxWidth < 700) {
          return ListView(children: [...rows, const Divider(height: 1, color: AppColors.divider), _thisWeek(sec)]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: ListView(children: rows)),
          const VerticalDivider(width: 1, thickness: 1, color: AppColors.divider),
          SizedBox(width: (c.maxWidth * 0.3).clamp(230.0, 360.0), child: ListView(children: [_thisWeek(sec)])),
        ]);
      }),
    );
  }

  Widget _weekHead() {
    final st = widget.l['settings'] is Map ? widget.l['settings'] as Map : const {};
    String head(String s, String name, String key) {
      final t = _clock(st[key]);
      return t.isEmpty ? '$s ($name)' : '$s ($name) · from $t';
    }

    return attHeadRow([
      SizedBox(width: _dayW, child: Text('DAY', style: AppUI.tableHead)),
      AppUI.th(head('FN', 'forenoon', 'fn_start_time')),
      SizedBox(width: 12.w),
      AppUI.th(head('AN', 'afternoon', 'an_start_time')),
    ]);
  }

  Widget _dayRow(int w, List<AppSearchPickItem<num>> staffPicks) {
    final changed = _kSessions.any((s) => _changed('$w-$s'));
    final sunday = w == 7;
    final tile = 36.w < 30 ? 30.0 : 36.w;
    return Container(
      key: ValueKey('who-day-$w'),
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 7.h),
      decoration: BoxDecoration(
        color: changed ? AppColors.goldSoft : null,
        border: const Border(bottom: BorderSide(color: AppColors.divider)),
      ),
      child: Row(children: [
        SizedBox(
          width: _dayW,
          child: Row(children: [
            Container(
              width: tile,
              height: tile,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: sunday ? AppColors.sunken : AppColors.primarySoft, borderRadius: BorderRadius.circular(8.r)),
              child: Text(kAttWeekdays[w - 1].toUpperCase(),
                  style: TextStyle(
                      fontSize: 10.sp < 9.5 ? 9.5 : 10.sp,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                      color: sunday ? AppColors.ink3 : AppColors.primary)),
            ),
            SizedBox(width: 10.w),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(_kWeekdaysLong[w - 1],
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.label.copyWith(color: sunday ? AppColors.ink2 : AppColors.ink)),
                if (changed)
                  Text('Not saved', style: TextStyle(fontSize: 11.sp < 9.5 ? 9.5 : 11.sp, fontWeight: FontWeight.w700, color: AppColors.goldDark)),
              ]),
            ),
          ]),
        ),
        for (final s in _kSessions) ...[
          if (s == 'AN') SizedBox(width: 12.w),
          Expanded(
            child: AppSearchPickField<num>(
              key: ValueKey('who-$_cla-$w-$s'),
              value: _plan['$w-$s'],
              items: staffPicks,
              hint: staffPicks.isEmpty ? _kNoAttStaff : 'Search teacher',
              title: '${_kWeekdaysLong[w - 1]} ${s == 'FN' ? 'forenoon' : 'afternoon'}',
              noneLabel: 'Nobody',
              onChanged: (v) => setState(() => _plan['$w-$s'] = v),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _note() => Padding(
        padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 12.h),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 16, color: AppColors.ink3),
          SizedBox(width: 8.w),
          Expanded(
            child: Text(
                'The first-hour teacher of each session marks the register in the teacher app; the office can always enter it. A change applies from today.',
                style: AppUI.muted.copyWith(fontSize: 12.sp)),
          ),
        ]),
      );

  // ── this week ─────────────────────────────────────────────────────────────
  /// Who marks what this week, and the sessions still without a teacher.
  Widget _thisWeek(Map<String, dynamic> sec) {
    final classTeacher = sec['class_teacher_staf_id'] as num?;
    final names = <num, String>{for (final p in _staffPicks(widget.l)) p.value: p.label};
    // a teacher no longer on the attendance staff keeps the saved name
    for (final t in _list(widget.l, 'session_teachers')) {
      if (t['staf_id'] is num) names.putIfAbsent(t['staf_id'] as num, () => attText(t['stafname']));
    }
    final by = <num, Map<String, List<int>>>{};
    for (var w = 1; w <= 7; w++) {
      for (final s in _kSessions) {
        final id = _plan['$w-$s'];
        if (id != null) ((by[id] ??= {})[s] ??= []).add(w);
      }
    }
    int count(num id) => by[id]!.values.fold(0, (x, l) => x + l.length);
    final order = by.keys.toList()
      ..sort((a, b) {
        final c = count(b).compareTo(count(a));
        return c != 0 ? c : (names[a] ?? '').compareTo(names[b] ?? '');
      });
    final gaps = {
      for (final s in _kSessions) s: [for (var w = 1; w <= 6; w++) if (_plan['$w-$s'] == null) w]
    };
    final f = _filled(_plan);
    return Padding(
      key: const ValueKey('who-this-week'),
      padding: EdgeInsets.fromLTRB(16.w, 14.h, 16.w, 14.h),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('THIS WEEK', style: AppUI.caps),
        SizedBox(height: 8.h),
        Row(children: [
          _ring(f),
          SizedBox(width: 10.w),
          Expanded(
            child: Text(f == _kWeek ? 'Every session, Monday to Saturday, has a teacher' : '$f of $_kWeek sessions, Monday to Saturday, have a teacher',
                style: AppUI.body.copyWith(fontSize: 13.sp)),
          ),
        ]),
        if (f < _kWeek) ...[
          SizedBox(height: 10.h),
          Container(
            key: const ValueKey('who-gaps'),
            padding: EdgeInsets.all(10.w),
            decoration: BoxDecoration(
              color: AppColors.goldSoft,
              borderRadius: BorderRadius.circular(AppUI.controlRadius),
              border: Border.all(color: AppColors.goldLine),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('No teacher yet: the office enters these', style: AppUI.label.copyWith(color: AppColors.goldInk)),
              SizedBox(height: 4.h),
              for (final s in _kSessions)
                if (gaps[s]!.isNotEmpty) Text('$s  ${_dayRuns(gaps[s]!)}', style: AppUI.body.copyWith(fontSize: 12.5.sp)),
            ]),
          ),
        ],
        SizedBox(height: 16.h),
        Text('TEACHERS', style: AppUI.caps),
        SizedBox(height: 4.h),
        if (order.isEmpty)
          Text('Nobody picked yet. Pick the first-hour teacher of each session.', style: AppUI.muted.copyWith(fontSize: 12.5.sp))
        else
          for (final id in order) _teacherRow(names[id] ?? '-', by[id]!, id == classTeacher),
      ]),
    );
  }

  Widget _teacherRow(String name, Map<String, List<int>> sessions, bool classTeacher) {
    final n = sessions.values.fold<int>(0, (x, l) => x + l.length);
    final initials = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).take(2).map((p) => p[0].toUpperCase()).join();
    final dot = 32.w < 28 ? 28.0 : 32.w;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6.h),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: dot,
          height: dot,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
          child: Text(initials, style: TextStyle(fontSize: 11.sp < 10 ? 10 : 11.sp, fontWeight: FontWeight.w800, color: AppColors.primary)),
        ),
        SizedBox(width: 10.w),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.label),
            if (classTeacher) Text('Class teacher', style: TextStyle(fontSize: 11.sp < 9.5 ? 9.5 : 11.sp, fontWeight: FontWeight.w700, color: AppColors.teal)),
            for (final s in _kSessions)
              if (sessions[s] != null) Text('$s  ${_dayRuns(sessions[s]!)}', style: AppUI.muted.copyWith(fontSize: 12.sp)),
          ]),
        ),
        SizedBox(width: 8.w),
        Tooltip(
          message: n == 1 ? '1 session a week' : '$n sessions a week',
          child: Text('$n', style: TextStyle(fontSize: 15.sp, fontWeight: FontWeight.w800, color: AppColors.primary)),
        ),
      ]),
    );
  }
}

// ── role names ───────────────────────────────────────────────────────────────
const _kRoles = {
  'PRINCIPAL': 'Principal',
  'DIVISION_INCHARGE': 'Division in-charge',
  'TEACHER': 'Teacher',
  'OFFICE_ADMIN': 'Office admin',
};

// ── Settings ─────────────────────────────────────────────────────────────────
/// The school's attendance rules (redesign, user 2026-11-26): the school day
/// as a timeline on top (tap a time to change it), then the rules as tiles in
/// three groups -- The School Day, Office, Teacher App & Parent SMS. Each tile
/// says in words what its value means; a changed tile is tinted "Not saved"
/// until saved, and Undo puts everything back. Same RPC (att_settings_save).
const _kSetTimes = ['fn_start_time', 'an_start_time', 'auto_lock_time'];
const _kSetNums = ['allow_backdated_days', 'min_attendance_pct', 'absent_sms_delay_minutes', 'teacher_edit_window_minutes'];

class _StatusSettingsTab extends StatefulWidget {
  final Map<String, dynamic> l;
  final Future<void> Function() reload;
  const _StatusSettingsTab({super.key, required this.l, required this.reload});

  @override
  State<_StatusSettingsTab> createState() => _StatusSettingsTabState();
}

class _StatusSettingsTabState extends State<_StatusSettingsTab> {
  late final Map<String, dynamic> _s = widget.l['settings'] is Map ? Map<String, dynamic>.from(widget.l['settings'] as Map) : <String, dynamic>{};

  /// The values as saved: what a tile compares with, and what Undo restores.
  late final Map<String, String> _saved = {
    for (final k in _kSetTimes) k: attText(_s[k]),
    for (final k in _kSetNums) k: _numText(_s[k]),
  };
  late final Map<String, TextEditingController> _n = {
    for (final k in _kSetNums) k: TextEditingController(text: _saved[k])..addListener(_typed),
  };
  /// The number boxes' focus: the box's edge turns teal while typing.
  late final Map<String, FocusNode> _f = {
    for (final k in _kSetNums) k: FocusNode()..addListener(_typed),
  };
  late final DateTime _today = attParse(widget.l['today']) ?? attOnly(DateTime.now());
  bool _saving = false;

  @override
  void dispose() {
    for (final c in _n.values) {
      c.dispose();
    }
    for (final f in _f.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _typed() {
    if (mounted) setState(() {});
  }

  /// 75.0 -> '75', 7.5 -> '7.5'.
  static String _numText(Object? v) {
    final n = num.tryParse(attText(v));
    if (n == null) return attText(v);
    return n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  }

  /// 90 -> '1 h 30 min'.
  static String _span(int m) => m < 60 ? '$m min' : (m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min');

  String _now(String k) => _kSetTimes.contains(k) ? attText(_s[k]) : _n[k]!.text.trim();

  bool _changed(String k) {
    if (_kSetTimes.contains(k)) return _now(k) != _saved[k];
    final a = num.tryParse(_now(k)), b = num.tryParse(_saved[k]!);
    return a == null || b == null ? _now(k) != _saved[k] : a != b;
  }

  bool get _dirty => [..._kSetTimes, ..._kSetNums].any(_changed);

  /// A time as minutes from midnight.
  int? _mins(String k) {
    final p = attText(_s[k]).split(':');
    if (p.length < 2) return null;
    final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
    return h == null || m == null ? null : h * 60 + m;
  }

  /// What stops a Save (the server refuses the same).
  String? _error(String k) {
    final t = _now(k);
    switch (k) {
      case 'an_start_time':
        final fn = _mins('fn_start_time'), an = _mins('an_start_time');
        return fn != null && an != null && an <= fn ? 'AN must start after FN (${_clock(_s['fn_start_time'])})' : null;
      case 'min_attendance_pct':
        final v = num.tryParse(t);
        return v == null ? 'Enter a number' : (v > 100 ? 'Enter 0 to 100' : null);
      case 'allow_backdated_days' || 'absent_sms_delay_minutes' || 'teacher_edit_window_minutes':
        return int.tryParse(t) == null ? 'Enter a number' : null;
    }
    return null;
  }

  /// Allowed, but probably not meant.
  bool _warn(String k) {
    if (k != 'auto_lock_time') return false;
    final an = _mins('an_start_time'), lock = _mins('auto_lock_time');
    return an != null && lock != null && lock <= an;
  }

  /// The value in words.
  String? _note(String k) {
    final t = _now(k);
    switch (k) {
      case 'fn_start_time':
        final an = _clock(_s['an_start_time']);
        return an.isEmpty ? null : 'Forenoon ${_clock(_s[k])} – $an';
      case 'an_start_time':
        return 'Afternoon from ${_clock(_s[k])}';
      case 'auto_lock_time':
        return _warn(k) ? 'Before AN starts: the AN register would close early' : 'The day\'s registers close at ${_clock(_s[k])}';
      case 'allow_backdated_days':
        final d = int.tryParse(t);
        if (d == null) return null;
        if (d == 0) return 'Today only';
        return 'Today and ${d == 1 ? 'yesterday' : '$d days back'} · from ${attDate(_today.subtract(Duration(days: d)))}';
      case 'min_attendance_pct':
        return num.tryParse(t) == null ? null : 'Below $t% a student is on the shortage list';
      case 'absent_sms_delay_minutes':
        final m = int.tryParse(t);
        return m == null ? null : (m == 0 ? 'Sent as soon as a register is submitted' : 'Sent ${_span(m)} after a register is submitted');
      case 'teacher_edit_window_minutes':
        final m = int.tryParse(t);
        return m == null ? null : (m == 0 ? 'No changes after submitting' : 'For ${_span(m)} after submitting');
    }
    return null;
  }

  Future<void> _pickTime(String k) async {
    final p = attText(_s[k]).split(':');
    final t =
        await showTimePicker(context: context, initialTime: TimeOfDay(hour: int.tryParse(p.first) ?? 9, minute: p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0));
    if (t == null || !mounted) return;
    setState(() => _s[k] = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00');
  }

  void _undo() {
    for (final k in _kSetNums) {
      _n[k]!.text = _saved[k]!;
    }
    setState(() {
      for (final k in _kSetTimes) {
        _s[k] = _saved[k];
      }
    });
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await AttendanceService.saveSettings({
        for (final k in _kSetTimes) k: _s[k],
        for (final e in _n.entries) e.key: e.value.text.trim(),
      });
      if (!mounted) return;
      attSnack(context, 'Settings saved.');
      await widget.reload();
    } catch (e) {
      if (mounted) attError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _dirty;
    final ok = ![..._kSetTimes, ..._kSetNums].any((k) => _error(k) != null);
    return AttCard(
      icon: 'setting-2',
      title: 'Settings',
      subtitle: 'The school\'s attendance rules',
      trailing: [
        if (dirty)
          OutlinedButton(
            key: const ValueKey('att-settings-undo'),
            style: AppUI.secondary(context),
            onPressed: _saving ? null : _undo,
            child: const Text('Undo'),
          ),
        ElevatedButton(
          key: const ValueKey('att-settings-save'),
          style: AppUI.primary(context),
          onPressed: !dirty || !ok || _saving ? null : _saveSettings,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
      child: LayoutBuilder(builder: (context, c) {
        final pad = AppUI.cardPad;
        final cols = c.maxWidth >= 980 ? 3 : (c.maxWidth >= 640 ? 2 : 1);
        final gap = 16.w;
        final w = ((c.maxWidth - pad * 2 - gap * (cols - 1)) / cols).floorToDouble();
        return ListView(padding: EdgeInsets.fromLTRB(pad, 16.h, pad, 20.h), children: [
          _dayLine(),
          SizedBox(height: 18.h),
          Wrap(spacing: gap, runSpacing: 18.h, children: [
            SizedBox(
              width: w,
              child: _group('THE SCHOOL DAY', 'When each register opens', [
                _tile('fn_start_time',
                    icon: 'sun-1',
                    tone: AppColors.primary,
                    label: 'FN starts',
                    help: 'The forenoon register is taken in the first hour.',
                    control: _timeControl('fn_start_time')),
                _tile('an_start_time',
                    icon: 'sun',
                    tone: AppColors.goldDark,
                    label: 'AN starts',
                    help: 'A student who leaves on an out-pass before this is suggested Absent for AN.',
                    control: _timeControl('an_start_time')),
              ]),
            ),
            SizedBox(
              width: w,
              child: _group('OFFICE', 'Entering registers and the shortage list', [
                _tile('allow_backdated_days',
                    icon: 'calendar-edit',
                    tone: AppColors.teal,
                    label: 'Days back the office can enter',
                    help: 'The office can enter or correct a register this many days back (0 = today only).',
                    control: _stepper('allow_backdated_days', unit: 'days', step: 1)),
                _tile('min_attendance_pct',
                    icon: 'percentage-square',
                    tone: AppColors.info,
                    label: 'Minimum attendance',
                    help: 'CBSE asks for 75 for the board exams.',
                    control: _stepper('min_attendance_pct', unit: '%', step: 1, max: 100, decimal: true)),
              ]),
            ),
            SizedBox(
              width: w,
              child: _group('TEACHER APP & PARENT SMS', 'Used by the teacher app and the absent SMS', [
                _tile('teacher_edit_window_minutes',
                    icon: 'user-edit',
                    tone: AppColors.primary,
                    label: 'Teacher can correct for',
                    help: 'In the teacher app, after submitting a register.',
                    control: _stepper('teacher_edit_window_minutes', unit: 'min', step: 15)),
                _tile('absent_sms_delay_minutes',
                    icon: 'sms-tracking',
                    tone: AppColors.goldDark,
                    label: 'Wait before the absent SMS',
                    help: 'So a teacher\'s mistake can be corrected before the parent is told.',
                    control: _stepper('absent_sms_delay_minutes', unit: 'min', step: 5)),
                _tile('auto_lock_time',
                    icon: 'lock',
                    tone: AppColors.error,
                    label: 'Registers lock at',
                    help: 'In the teacher app, the day\'s registers close at this time.',
                    control: _timeControl('auto_lock_time')),
              ]),
            ),
          ]),
        ]);
      }),
    );
  }

  // ── the school day ─────────────────────────────────────────────────────────
  /// FN, AN and the lock on one line through the day; tap a time to change it.
  Widget _dayLine() {
    final marks = <(String, int, String, Color)>[
      for (final (k, cap, tone) in const [
        ('fn_start_time', 'FN register', AppColors.primary),
        ('an_start_time', 'AN register', AppColors.goldDark),
        ('auto_lock_time', 'Registers lock', AppColors.error),
      ])
        if (_mins(k) != null) (k, _mins(k)!, cap, tone),
    ];
    return Container(
      key: const ValueKey('settings-day-line'),
      padding: EdgeInsets.fromLTRB(18.w, 14.h, 18.w, 12.h),
      decoration: BoxDecoration(
        color: AppColors.sunken,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('A SCHOOL DAY', style: AppUI.caps),
          SizedBox(width: 12.w),
          Expanded(
            child: Text('Tap a time to change it',
                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: AppUI.muted.copyWith(fontSize: 12.sp)),
          ),
        ]),
        SizedBox(height: 10.h),
        if (marks.isEmpty)
          Text('No times set yet.', style: AppUI.muted)
        else
          LayoutBuilder(builder: (context, c) => _dayTrack(marks, c.maxWidth)),
      ]),
    );
  }

  Widget _dayTrack(List<(String, int, String, Color)> marks, double w) {
    final ms = marks.map((m) => m.$2);
    final lo = ((ms.reduce((a, b) => a < b ? a : b) - 45) / 60).floor().clamp(0, 24) * 60;
    final hi = ((ms.reduce((a, b) => a > b ? a : b) + 45) / 60).ceil().clamp(0, 24) * 60;
    final span = hi - lo <= 0 ? 60 : hi - lo;
    double x(int m) => (m - lo) / span * w;
    const labelW = 132.0, trackH = 8.0, dot = 16.0;
    final top = 40.0 + (15.sp > 15 ? 15.sp - 15 : 0);
    final small = 11.5.sp < 10 ? 10.0 : 11.5.sp;
    final fn = _mins('fn_start_time'), an = _mins('an_start_time'), lock = _mins('auto_lock_time');
    List<Widget> part(int? a, int? b, Color col, String name) => a == null || b == null || b <= a
        ? const []
        : [
            Positioned(
              left: x(a),
              width: x(b) - x(a),
              top: top,
              height: trackH,
              child: DecoratedBox(decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(4))),
            ),
            Positioned(
              left: x(a),
              width: x(b) - x(a),
              top: top + trackH + 6,
              child: Text(name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: small, fontWeight: FontWeight.w700, color: AppColors.ink2)),
            ),
          ];
    return SizedBox(
      height: top + trackH + 6 + small * 1.5,
      child: Stack(clipBehavior: Clip.none, children: [
        // the whole day, then the forenoon and the afternoon on it
        Positioned(
          left: 0,
          right: 0,
          top: top,
          height: trackH,
          child: DecoratedBox(decoration: BoxDecoration(color: AppColors.track, borderRadius: BorderRadius.circular(4))),
        ),
        ...part(fn, an, AppColors.primary, fn == null || an == null ? '' : 'Forenoon · ${_span(an - fn)}'),
        ...part(an, lock, AppColors.gold, 'Afternoon'),
        for (final (k, m, cap, tone) in marks) ...[
          Positioned(
            left: x(m) - dot / 2,
            top: top + trackH / 2 - dot / 2,
            width: dot,
            height: dot,
            child: Container(
              decoration: BoxDecoration(color: AppColors.card, shape: BoxShape.circle, border: Border.all(color: tone, width: 3)),
            ),
          ),
          Positioned(
            left: (x(m) - labelW / 2).clamp(0.0, w > labelW ? w - labelW : 0.0),
            width: labelW,
            top: 0,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('settings-mark-$k'),
                onTap: () => _pickTime(k),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_clock(_s[k]), maxLines: 1, style: AppFonts.figure(size: 15.sp < 13 ? 13 : 15.sp, weight: FontWeight.w800, color: tone)),
                  Text(cap, maxLines: 1, style: TextStyle(fontSize: small, fontWeight: FontWeight.w600, color: AppColors.ink3)),
                ]),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  // ── groups and tiles ───────────────────────────────────────────────────────
  Widget _group(String title, String sub, List<Widget> tiles) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: AppUI.caps),
        SizedBox(height: 2.h),
        Text(sub, style: AppUI.muted.copyWith(fontSize: 12.sp)),
        SizedBox(height: 10.h),
        for (var i = 0; i < tiles.length; i++) ...[if (i > 0) SizedBox(height: 12.h), tiles[i]],
      ]);

  /// One rule: its icon tile and name, the control, the value in words, and
  /// why the rule is there. Tinted while not saved; red edge on a wrong value.
  Widget _tile(String k, {required String icon, required Color tone, required String label, required String help, required Widget control}) {
    final changed = _changed(k);
    final err = _error(k);
    final note = err ?? _note(k);
    final noteColor = err != null ? AppColors.error : (_warn(k) ? AppColors.goldDark : AppColors.primaryText);
    final box = 34.w < 30 ? 30.0 : 34.w;
    final small = 12.sp < 10 ? 10.0 : 12.sp;
    // its own Material: the controls' ink paints on the tile, not under it
    return Material(
      key: ValueKey('setting-tile-$k'),
      color: changed ? AppColors.goldTint : AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: err != null ? AppColors.error : (changed ? AppColors.goldLine : AppColors.line)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14.w, 12.h, 14.w, 12.h),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: box,
              height: box,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
              child: AppIcon.linear(icon, size: box * 0.53, color: tone),
            ),
            SizedBox(width: 10.w),
            Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.label.copyWith(fontSize: 13.5.sp))),
            if (changed) ...[
              SizedBox(width: 6.w),
              Text('Not saved', style: TextStyle(fontSize: 11.sp < 9.5 ? 9.5 : 11.sp, fontWeight: FontWeight.w700, color: AppColors.goldDark)),
            ],
          ]),
          SizedBox(height: 10.h),
          control,
          if (note != null) ...[
            SizedBox(height: 7.h),
            Text(note, key: ValueKey('setting-note-$k'), style: TextStyle(fontSize: small, fontWeight: FontWeight.w700, color: noteColor)),
          ],
          SizedBox(height: 3.h),
          Text(help, style: AppUI.muted.copyWith(fontSize: small, height: 1.35)),
        ]),
      ),
    );
  }

  /// A time: the clock in big figures; tap to change it.
  Widget _timeControl(String k) => InkWell(
        key: ValueKey('setting-$k'),
        onTap: () => _pickTime(k),
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        child: Ink(
          height: AppUI.controlHeight(context) + 2,
          padding: EdgeInsets.symmetric(horizontal: 12.w),
          decoration: BoxDecoration(
            color: AppColors.fieldBg,
            borderRadius: BorderRadius.circular(AppUI.controlRadius),
            border: Border.all(color: AppColors.lineStrong),
          ),
          child: Row(children: [
            const AppIcon.linear('clock', size: 18, color: AppColors.primary),
            SizedBox(width: 10.w),
            Expanded(child: Text(_clock(_s[k]), maxLines: 1, style: AppFonts.figure(size: 17.sp < 14 ? 14 : 17.sp, weight: FontWeight.w700))),
            Text('Change', style: AppUI.label.copyWith(color: AppColors.primary)),
          ]),
        ),
      );

  /// A number: − [value unit] +. Typing works too.
  Widget _stepper(String k, {required String unit, required num step, num? max, bool decimal = false}) {
    final h = AppUI.controlHeight(context) + 2;
    final v = num.tryParse(_n[k]!.text.trim());
    Widget btn(String icon, String name, num? next) {
      final on = next != null && !_saving;
      return InkWell(
        key: ValueKey('setting-$k-$name'),
        onTap: on ? () => _n[k]!.text = _numText(next) : null,
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        child: Ink(
          width: h,
          height: h,
          decoration: BoxDecoration(
            color: on ? AppColors.primarySoft : AppColors.sunken,
            borderRadius: BorderRadius.circular(AppUI.controlRadius),
            border: Border.all(color: on ? AppColors.primaryLine : AppColors.line),
          ),
          child: Center(child: AppIcon.linear(icon, size: 18, color: on ? AppColors.primary : AppColors.faint)),
        ),
      );
    }

    final down = v == null || v <= 0 ? null : (v - step < 0 ? 0 : v - step);
    final up = max != null && (v ?? 0) >= max ? null : ((v ?? 0) + step > (max ?? double.infinity) ? max : (v ?? 0) + step);
    return Row(children: [
      btn('minus', 'minus', down),
      SizedBox(width: 8.w),
      // the number and its unit sit together in the middle of the box; a
      // click anywhere in the box types into it
      Expanded(
        child: GestureDetector(
          onTap: () => _f[k]!.requestFocus(),
          child: Container(
            height: h,
            padding: EdgeInsets.symmetric(horizontal: 10.w),
            decoration: BoxDecoration(
              color: AppColors.fieldBg,
              borderRadius: BorderRadius.circular(AppUI.controlRadius),
              border: Border.all(color: _f[k]!.hasFocus ? AppColors.primary : AppColors.lineStrong, width: _f[k]!.hasFocus ? 1.5 : 1),
            ),
            alignment: Alignment.center,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: IntrinsicWidth(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 14),
                    child: TextField(
                      key: ValueKey('setting-$k'),
                      controller: _n[k],
                      focusNode: _f[k],
                      textAlign: TextAlign.center,
                      style: AppFonts.figure(size: 17.sp < 14 ? 14 : 17.sp, weight: FontWeight.w700),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimal ? r'[0-9.]' : r'[0-9]'))],
                      // bare text: the box around it is the field (the app
                      // theme would otherwise draw its own border and height)
                      decoration: const InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        constraints: BoxConstraints(),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: 6.w),
              Text(unit, style: AppUI.muted.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ),
      SizedBox(width: 8.w),
      btn('add', 'add', up),
    ]);
  }
}
