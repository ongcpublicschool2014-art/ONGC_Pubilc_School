import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/transport_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import 'transport_master_panel.dart';

/// DAY-WISE EXCEPTIONS -- the students who will not travel on a day, as the
/// parents told the school beforehand (tr_student_trip_exception): Absent,
/// Parent pickup (the parents bring the child to school, or take the child
/// home) or Other (not on the bus that day; the remarks say why), for the
/// pickup, the drop or both ways. The day's trips show it on the student's
/// place straight away (ABSENT or PARENT_PICKUP; Other as ABSENT), and trips
/// made later take it too; a student already marked on the bus stays as
/// marked (tr_trip_exception_save, transport_core._exception_apply). Today
/// and later can change; a past day is shown only. The Daily Trips screen's
/// second tab (its menu gives access), whose Riders window shows these as
/// "Told before".
class TripExceptionsPanel extends StatefulWidget {
  /// The server calls; the tests give their own.
  final Future<Map<String, dynamic>> Function(String date)? load;
  final Future<Map<String, dynamic>> Function(String date, List<Map<String, dynamic>> rows)? save;
  final Future<int> Function(String date, int id)? remove;

  /// Today; the computer's date when null.
  final DateTime? today;

  /// The day it opens on (Daily Trips' day); today when null.
  final DateTime? initialDate;

  /// Another day chosen here, for Daily Trips to follow.
  final ValueChanged<DateTime>? onDateChanged;

  /// An exception saved or deleted: the day's trips changed.
  final VoidCallback? onSaved;

  const TripExceptionsPanel({
    super.key,
    this.load,
    this.save,
    this.remove,
    this.today,
    this.initialDate,
    this.onDateChanged,
    this.onSaved,
  });

  @override
  State<TripExceptionsPanel> createState() => _TripExceptionsPanelState();
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

List<Map<String, dynamic>> _maps(dynamic v) => [
      for (final x in (v is List ? v : const []))
        if (x is Map) Map<String, dynamic>.from(x),
    ];

/// The ways an exception covers, as the server keeps them.
const kTeWays = [('BOTH', 'Both ways'), ('PICKUP', 'Pickup'), ('DROP', 'Drop')];

/// The reasons, with what each one means.
const kTeReasons = [
  ('ABSENT', 'Absent', 'Not coming to school that day'),
  ('PARENT_PICKUP', 'Parent pickup', 'The parents bring the child to school, or take the child home'),
  ('OTHER', 'Other', 'Not on the bus that day for another reason: say why in the remarks'),
];

/// At most this many characters of remarks (the server's limit too).
const kTeRemarksMax = 200;

String teWayText(String v) => switch (v) { 'PICKUP' => 'Pickup', 'DROP' => 'Drop', _ => 'Both ways' };
String teReasonText(String v) => switch (v) { 'PARENT_PICKUP' => 'Parent pickup', 'OTHER' => 'Other', _ => 'Absent' };
String _serviceText(String v) => switch (v) { 'PICKUP' => 'Pickup only', 'DROP' => 'Drop only', _ => 'Both ways' };

/// How a student's place on a trip reads: told before (no one marked it) or
/// as marked on the bus.
String _placeText(String status, {required bool drop, required bool marked}) => switch (status) {
      'EXPECTED' => 'Expected',
      'ABSENT' || 'NO_SHOW' => marked && drop ? 'Not boarded' : 'Absent',
      'PARENT_PICKUP' => 'Parent pickup',
      'BOARDED' => 'Boarded',
      'ALIGHTED' => 'Dropped',
      _ => status,
    };

/// "1 trip entry" / "3 trip entries".
String _entries(int n) => n == 1 ? '1 trip entry' : '$n trip entries';

class _TripExceptionsPanelState extends State<TripExceptionsPanel> {
  late DateTime _date = widget.initialDate == null
      ? _today
      : DateTime(widget.initialDate!.year, widget.initialDate!.month, widget.initialDate!.day);
  List<Map<String, dynamic>> _rows = const [];
  List<Map<String, dynamic>> _students = const [];
  bool _editable = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _query = '';

  /// The latest load: an older one that comes back later is dropped.
  int _seq = 0;

  DateTime get _today {
    final t = widget.today ?? DateTime.now();
    return DateTime(t.year, t.month, t.day);
  }

  bool get _pastDay => _date.isBefore(_today);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await (widget.load ?? TransportService.tripExceptions)(_iso(_date));
      if (!mounted || seq != _seq) return;
      setState(() {
        _rows = [
          for (final x in _maps(r['exceptions']))
            if (trId(x['exception_id']) != null) x,
        ];
        _students = [
          for (final x in _maps(r['students']))
            if (trId(x['enrollment_id']) != null) x,
        ];
        _editable = r['editable'] == true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _rows = const [];
        _students = const [];
        _editable = false;
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  Future<void> _goTo(DateTime d) async {
    final day = DateTime(d.year, d.month, d.day);
    if (day == _date) return;
    setState(() => _date = day);
    widget.onDateChanged?.call(day);
    await _load();
  }

  Future<void> _pickDate() async {
    final d = await trPickDate(context,
        initialDate: _date, firstDate: DateTime(_today.year - 1), lastDate: DateTime(_today.year + 1, 12, 31), helpText: 'Exceptions of the day');
    if (d != null && mounted) await _goTo(d);
  }

  bool get _canEdit => _editable && !_busy && !_loading;

  /// Add Exceptions (no [row]) or change one.
  Future<void> _edit([Map<String, dynamic>? row]) async {
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ExceptionDialog(
        date: _iso(_date),
        students: _students,
        taken: {
          for (final r in _rows)
            if (trId(r['enrollment_id']) != null) trId(r['enrollment_id'])!: r,
        },
        row: row,
        save: (rows) => (widget.save ?? TransportService.saveTripExceptions)(_iso(_date), rows),
      ),
    );
    if (res == null || !mounted) return;
    widget.onSaved?.call();
    final n = trId(res['saved']) ?? 0;
    final riders = trId(res['riders']) ?? 0;
    trSnack(
      context,
      '${n == 1 ? 'Saved 1 exception' : 'Saved $n exceptions'}${riders > 0 ? ' · ${_entries(riders)} on the day\'s trips updated' : ''}.',
      AppColors.success,
    );
    await _load();
  }

  Future<void> _delete(Map<String, dynamic> r) async {
    final name = trText(r['stuname']).isEmpty ? 'the student' : trText(r['stuname']);
    final ok = await trAskDelete(
      context,
      TrDelete('Delete the exception of $name?',
          '$name is expected on the day\'s trips again (${teWayText(trText(r['direction'])).toLowerCase()}), unless already marked on the bus.'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final n = await (widget.remove ?? TransportService.deleteTripException)(_iso(_date), trId(r['exception_id'])!);
      widget.onSaved?.call();
      if (!mounted) return;
      trSnack(context, 'Deleted.${n > 0 ? ' ${_entries(n)} on the day\'s trips set back to expected.' : ''}', AppColors.success);
      setState(() => _busy = false);
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      trSnack(context, AppText.couldNot('delete', friendlyError(e)), AppColors.error);
    }
  }

  // ── pieces ─────────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> get _shown {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return [
      for (final r in _rows)
        if ([r['stuadmno'], r['stuname'], r['stuclass'], r['route_code'], teReasonText(trText(r['reason'])), r['remarks']]
            .map(trText)
            .join(' ')
            .toLowerCase()
            .contains(q))
          r,
    ];
  }

  Widget _cell(int flex, Widget child) => Expanded(
        flex: flex,
        child: Padding(padding: EdgeInsets.only(right: 8.w), child: Align(alignment: Alignment.centerLeft, child: child)),
      );

  static const _columns = [
    ('ADM NO', 2), ('NAME · CLASS', 5), ('ROUTE', 2), ('WAY', 2), ('REASON', 3), ('REMARKS', 4), ('ON THE DAY\'S TRIPS', 6),
  ];

  /// The row's last column: change and delete.
  static const double _wActions = 88;

  Widget _head() => Container(
        height: 42.h,
        padding: EdgeInsets.symmetric(horizontal: 12.w),
        decoration: const BoxDecoration(color: AppColors.tableHeadBg, border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(children: [
          for (final (label, flex) in _columns) _cell(flex, Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.tableHead)),
          const SizedBox(width: _wActions),
        ]),
      );

  static AppStatus _reasonStatus(String reason) => switch (reason) {
        'PARENT_PICKUP' => AppStatus.warning,
        'OTHER' => AppStatus.neutral,
        _ => AppStatus.danger,
      };

  /// How the day's trips show the exception: each trip of that way with the
  /// student's place on it; one marked on the bus stays as marked.
  Widget _trips(Map<String, dynamic> r) {
    final id = trId(r['exception_id']);
    final trips = _maps(r['trips']);
    if (trips.isEmpty) {
      return Tooltip(
        message: 'The day\'s trips are made at 9 PM the evening before; they show it when made',
        child: Text('Trips not made yet', key: ValueKey('te-trips-$id'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final t in trips) _tripLine(id, t),
    ]);
  }

  Widget _tripLine(int? id, Map<String, dynamic> t) {
    final drop = t['direction'] == 'DROP';
    final marked = trText(t['mark_method']).isNotEmpty;
    final cancelled = t['trip_status'] == 'CANCELLED';
    final place = _placeText(trText(t['status']), drop: drop, marked: marked);
    final line = '${trText(t['schedule_code'])} · ${drop ? 'Drop' : 'Pickup'}: $place'
        '${marked ? ' (marked on the bus)' : ''}${cancelled ? ' · trip cancelled' : ''}';
    return Tooltip(
      message: marked
          ? 'Marked on the bus, so it stays as marked'
          : '${trText(t['vehicle_code'])}${cancelled ? ' · this trip is cancelled' : ''}',
      child: Text(
        line,
        key: ValueKey('te-trip-$id-${trId(t['trip_id'])}'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: marked ? AppUI.muted.copyWith(color: AppColors.goldDark, fontWeight: FontWeight.w700) : AppUI.muted,
      ),
    );
  }

  Widget _row(Map<String, dynamic> r, int i) {
    final id = trId(r['exception_id'])!;
    final edit = _canEdit;
    String text(dynamic v) => trText(v).isEmpty ? '–' : trText(v);
    final reason = trText(r['reason']);
    final remarks = trText(r['remarks']);
    return InkWell(
      key: ValueKey('te-row-$id'),
      onTap: edit ? () => _edit(r) : null,
      child: Container(
        constraints: BoxConstraints(minHeight: 44.h),
        padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 4.h),
        decoration: BoxDecoration(
          color: i.isEven ? Colors.white : AppColors.surface,
          border: const Border(bottom: BorderSide(color: AppColors.divider)),
        ),
        child: Row(children: [
          _cell(2, Text(text(r['stuadmno']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
          _cell(
            5,
            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text(r['stuname']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell),
              Text(text(r['stuclass']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
            ]),
          ),
          _cell(2, Text(text(r['route_code']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
          _cell(2, Text(teWayText(trText(r['direction'])), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
          _cell(3, AppUI.chip(teReasonText(reason), _reasonStatus(reason))),
          _cell(
            4,
            Tooltip(
              message: remarks,
              child: Text(remarks.isEmpty ? '–' : remarks, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.muted),
            ),
          ),
          _cell(6, _trips(r)),
          SizedBox(
            width: _wActions,
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (_editable) ...[
                IconButton(
                  key: ValueKey('te-edit-$id'),
                  tooltip: 'Change this exception',
                  visualDensity: VisualDensity.compact,
                  onPressed: edit ? () => _edit(r) : null,
                  icon: const AppIcon('edit-2', size: 18, color: AppColors.primary),
                ),
                IconButton(
                  key: ValueKey('te-delete-$id'),
                  tooltip: 'Delete this exception: the student is expected on the trips again',
                  visualDensity: VisualDensity.compact,
                  onPressed: edit ? () => _delete(r) : null,
                  icon: const AppIcon('trash', size: 18, color: AppColors.error),
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _dayBar() {
    final today = _today;
    Widget day(String label, DateTime d) => ChoiceChip(
          key: ValueKey('te-day-$label'),
          label: Text(label),
          selected: _date == d,
          onSelected: _busy ? null : (_) => _goTo(d),
        );
    return Wrap(spacing: 8.w, runSpacing: 6.h, crossAxisAlignment: WrapCrossAlignment.center, children: [
      IconButton(
        key: const ValueKey('te-prev'),
        tooltip: 'The day before',
        onPressed: _busy ? null : () => _goTo(_date.subtract(const Duration(days: 1))),
        icon: const Icon(Icons.chevron_left),
      ),
      OutlinedButton.icon(
        key: const ValueKey('te-date'),
        onPressed: _busy ? null : _pickDate,
        style: AppUI.secondary(context),
        icon: AppIcon('calendar', size: AppBtn.iconSize(context), color: AppColors.primaryText),
        label: Text(formatDate(_iso(_date))),
      ),
      IconButton(
        key: const ValueKey('te-next'),
        tooltip: 'The next day',
        onPressed: _busy ? null : () => _goTo(_date.add(const Duration(days: 1))),
        icon: const Icon(Icons.chevron_right),
      ),
      day('Today', today),
      day('Tomorrow', today.add(const Duration(days: 1))),
    ]);
  }

  Widget _toolbar() => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10.w,
        runSpacing: 8.h,
        children: [
          SizedBox(width: 260.w, child: TrSearchField(hint: 'Adm no, name, class, route or reason', onChanged: (v) => setState(() => _query = v))),
          Tooltip(
            message: _pastDay
                ? 'A past day\'s exceptions are shown only: its riders are marked in Daily Trips'
                : 'Students who will not travel this day, as the parents told the school',
            child: ElevatedButton.icon(
              key: const ValueKey('te-add'),
              onPressed: _canEdit ? () => _edit() : null,
              style: AppUI.primary(context),
              icon: AppIcon('add-circle', size: AppBtn.iconSize(context), color: AppColors.onPrimary),
              label: const Text('Add Exception'),
            ),
          ),
        ],
      );

  Widget _body() {
    if (_loading) return const AppLoading();
    if (_error != null) {
      return AppUI.empty(
        title: 'Could not load the exceptions',
        why: _error,
        icon: 'info-circle',
        action: OutlinedButton(onPressed: _load, style: AppUI.secondary(context), child: const Text('Retry')),
      );
    }
    if (_rows.isEmpty) {
      return AppUI.empty(
        title: 'No exceptions on ${formatDate(_iso(_date))}',
        why: _editable
            ? 'When parents say their child will not take the bus that day, add it with Add Exception. The day\'s trips show it.'
            : 'No student was away from the bus that day.',
        icon: 'calendar-remove',
      );
    }
    final shown = _shown;
    return LayoutBuilder(builder: (context, c) {
      final width = c.maxWidth < 1100 ? 1100.0 : c.maxWidth;
      final table = SizedBox(
        width: width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _head(),
          Expanded(
            child: shown.isEmpty
                ? AppUI.empty(title: 'No exception matches', why: 'Try another search.', icon: 'search-normal')
                : ListView.builder(itemCount: shown.length, itemBuilder: (_, i) => _row(shown[i], i)),
          ),
        ]),
      );
      return width <= c.maxWidth ? table : SingleChildScrollView(scrollDirection: Axis.horizontal, child: table);
    });
  }

  @override
  Widget build(BuildContext context) {
    int count(String reason) => _rows.where((r) => r['reason'] == reason).length;
    final absent = count('ABSENT'), pickup = count('PARENT_PICKUP'), other = count('OTHER');
    final n = _rows.length;
    // inside the Daily Trips card (its tab): no card of its own
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppUI.cardHeader(
        icon: 'calendar-remove',
        title: 'Day-wise Exceptions',
        subtitle: 'Students who will not travel on a day, as the parents told the school: absent, or parent pickup. '
            'The day\'s trips show it; a student already marked on the bus stays as marked.',
        trailing: [_dayBar()],
      ),
      SizedBox(height: 12.h),
      _toolbar(),
      SizedBox(height: 8.h),
      Text.rich(
        key: const ValueKey('te-summary'),
        TextSpan(children: [
          TextSpan(
            text: '$n exception${n == 1 ? '' : 's'}'
                '${absent > 0 ? ' · $absent absent' : ''}${pickup > 0 ? ' · $pickup parent pickup' : ''}${other > 0 ? ' · $other other' : ''}',
            style: AppUI.muted,
          ),
          if (_pastDay) TextSpan(text: '   ·   A past day: shown only. Its riders are marked in the Daily Trips tab.', style: AppUI.muted),
        ]),
      ),
      SizedBox(height: 10.h),
      Expanded(
        child: Container(decoration: AppUI.card(), clipBehavior: Clip.antiAlias, child: _body()),
      ),
    ]);
  }
}

/// Add Exceptions (several students at once, the same way and reason), or
/// change one ([row]: its way, reason and remarks; the student stays). A
/// student who already has an exception that day is not chosen again: change
/// that one instead. Pops with the server's {saved, riders}.
class _ExceptionDialog extends StatefulWidget {
  /// The day (yyyy-mm-dd).
  final String date;

  /// The students who travel that day.
  final List<Map<String, dynamic>> students;

  /// Enrollment id -> the exception it already has that day.
  final Map<int, Map<String, dynamic>> taken;

  /// The exception to change; null: add new ones.
  final Map<String, dynamic>? row;
  final Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> rows) save;

  const _ExceptionDialog({required this.date, required this.students, required this.taken, required this.save, this.row});

  @override
  State<_ExceptionDialog> createState() => _ExceptionDialogState();
}

class _ExceptionDialogState extends State<_ExceptionDialog> {
  final Set<int> _ticked = {};
  String _q = '';
  int? _route;
  late String _way = trText(widget.row?['direction']).isEmpty ? 'BOTH' : trText(widget.row!['direction']);
  late String _reason = trText(widget.row?['reason']).isEmpty ? 'ABSENT' : trText(widget.row!['reason']);
  late final TextEditingController _remarks = TextEditingController(text: trText(widget.row?['remarks']));
  bool _saving = false;
  String? _error;

  bool get _editing => widget.row != null;

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  int _id(Map<String, dynamic> s) => trId(s['enrollment_id'])!;
  bool _free(Map<String, dynamic> s) => !widget.taken.containsKey(_id(s));

  /// The routes of the day's students, for the filter.
  List<(int?, String)> get _routes {
    final seen = <int, String>{};
    for (final s in widget.students) {
      final id = trId(s['route_id']);
      if (id != null) seen.putIfAbsent(id, () => trText(s['route_code']));
    }
    final list = seen.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    return [(null, 'All routes'), for (final e in list) (e.key, e.value)];
  }

  List<Map<String, dynamic>> get _shown {
    final q = _q.trim().toLowerCase();
    return [
      for (final s in widget.students)
        if ((_route == null || trId(s['route_id']) == _route) &&
            (q.isEmpty ||
                [s['stuadmno'], s['stuname'], s['stuclass'], s['route_code']].map(trText).join(' ').toLowerCase().contains(q)))
          s,
    ];
  }

  /// Those chosen (new), or the one changed.
  List<Map<String, dynamic>> get _picked => _editing
      ? [widget.row!]
      : [
          for (final s in widget.students)
            if (_ticked.contains(_id(s))) s,
        ];

  /// Why it cannot be saved yet; null: it can.
  String? get _problem {
    if (!_editing && _ticked.isEmpty) return 'Choose the students who will not travel.';
    if (_way != 'BOTH') {
      final wrong = [
        for (final s in _picked)
          if (!{'BOTH', _way}.contains(trText(s['service_type']))) s,
      ];
      if (wrong.length == 1) {
        final name = trText(wrong.first['stuname']).isEmpty ? 'The student' : trText(wrong.first['stuname']);
        return '$name travels ${_serviceText(trText(wrong.first['service_type'])).toLowerCase()}: choose Both ways, or that way.';
      }
      if (wrong.length > 1) return '${wrong.length} of the students chosen do not travel ${_way.toLowerCase()}: choose Both ways.';
    }
    if (_reason == 'OTHER' && _remarks.text.trim().isEmpty) return 'Give the remarks: the reason is Other.';
    return null;
  }

  Future<void> _save() async {
    final remarks = _remarks.text.trim();
    final rows = _editing
        ? [
            {
              'exception_id': trId(widget.row!['exception_id']),
              'updated_at': widget.row!['updated_at'],
              'direction': _way,
              'reason': _reason,
              'remarks': remarks,
            },
          ]
        : [
            for (final s in _picked) {'enrollment_id': _id(s), 'direction': _way, 'reason': _reason, 'remarks': remarks},
          ];
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await widget.save(rows);
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = friendlyError(e);
      });
    }
  }

  // ── the students (Add) ─────────────────────────────────────────────────────
  void _toggle(int id) => setState(() => _ticked.contains(id) ? _ticked.remove(id) : _ticked.add(id));

  /// All the students shown who can be chosen: ticked, or all unticked again.
  void _toggleShown(List<Map<String, dynamic>> free) => setState(() {
        if (free.every((s) => _ticked.contains(_id(s)))) {
          _ticked.removeAll(free.map(_id));
        } else {
          _ticked.addAll(free.map(_id));
        }
      });

  Widget _studentRow(Map<String, dynamic> s, int i) {
    final id = _id(s);
    final has = widget.taken[id];
    final on = _ticked.contains(id);
    final can = has == null && !_saving;
    return InkWell(
      onTap: can ? () => _toggle(id) : null,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 2.h),
        decoration: BoxDecoration(
          color: on ? AppColors.accent.withValues(alpha: 0.08) : (i.isEven ? Colors.white : AppColors.surface),
          border: const Border(bottom: BorderSide(color: AppColors.divider)),
        ),
        child: Row(children: [
          Checkbox(key: ValueKey('te-pick-$id'), value: on, onChanged: can ? (_) => _toggle(id) : null),
          SizedBox(width: 100, child: Text(trText(s['stuadmno']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(trText(s['stuname']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell),
              Text(trText(s['stuclass']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
            ]),
          ),
          SizedBox(width: 90, child: Text(trText(s['route_code']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
          SizedBox(
            width: 100,
            child: Text(_serviceText(trText(s['service_type'])), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
          ),
          SizedBox(
            width: 230,
            child: has == null
                ? null
                : Tooltip(
                    message: 'This student has an exception this day: change that one in the list',
                    child: Text(
                      'Has one: ${teWayText(trText(has['direction']))} · ${teReasonText(trText(has['reason']))}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppUI.muted.copyWith(color: AppColors.goldDark, fontWeight: FontWeight.w700),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }

  Widget _picker() {
    final shown = _shown;
    final free = [
      for (final s in shown)
        if (_free(s)) s,
    ];
    final ticked = free.where((s) => _ticked.contains(_id(s))).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(AppUI.cardPad, 0, AppUI.cardPad, 8.h),
        child: Row(children: [
          SizedBox(
            width: 300,
            child: TrSearchField(hint: 'Adm no, name, class or route', onChanged: (v) => setState(() => _q = v)),
          ),
          SizedBox(width: 10.w),
          SizedBox(
            width: 200,
            child: AppDropdownField<int?>(
              key: const ValueKey('te-route'),
              initialValue: _route,
              isExpanded: true,
              menuMaxHeight: 380,
              dropdownColor: AppColors.card,
              borderRadius: BorderRadius.circular(AppUI.controlRadius),
              style: AppUI.fieldText(context),
              decoration: AppUI.field(context, '', dense: true, filled: _route != null),
              items: [
                for (final (id, code) in _routes) DropdownMenuItem<int?>(value: id, child: Text(code, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _route = v),
            ),
          ),
          const Spacer(),
          if (free.isNotEmpty)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Checkbox(
                key: const ValueKey('te-pick-all'),
                tristate: true,
                value: ticked == 0 ? false : (ticked == free.length ? true : null),
                onChanged: _saving ? null : (_) => _toggleShown(free),
              ),
              Text('All shown (${free.length})', style: AppUI.muted),
            ]),
        ]),
      ),
      Expanded(
        child: Container(
          margin: EdgeInsets.symmetric(horizontal: AppUI.cardPad),
          decoration: BoxDecoration(border: Border.all(color: AppColors.divider), borderRadius: BorderRadius.circular(AppUI.controlRadius)),
          clipBehavior: Clip.antiAlias,
          child: widget.students.isEmpty
              ? AppUI.empty(title: 'No students travel this day', why: 'No student\'s transport covers this day.', icon: 'people')
              : shown.isEmpty
                  ? AppUI.empty(title: 'No student matches', why: 'Try another search or route.', icon: 'search-normal')
                  : ListView.builder(
                      key: const ValueKey('te-pick-list'),
                      itemCount: shown.length,
                      itemBuilder: (_, i) => _studentRow(shown[i], i),
                    ),
        ),
      ),
    ]);
  }

  // ── the way, the reason, the remarks ───────────────────────────────────────
  Widget _label(String text) => Padding(
        padding: EdgeInsets.only(bottom: 6.h),
        child: Text(text, style: AppUI.tableHead),
      );

  Widget _options() => Padding(
        padding: EdgeInsets.fromLTRB(AppUI.cardPad, 12.h, AppUI.cardPad, 12.h),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 28.w, runSpacing: 10.h, children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              _label('WAY'),
              Wrap(spacing: 6.w, children: [
                for (final (value, label) in kTeWays)
                  ChoiceChip(
                    key: ValueKey('te-way-$value'),
                    label: Text(label),
                    selected: _way == value,
                    onSelected: _saving ? null : (_) => setState(() => _way = value),
                  ),
              ]),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              _label('REASON'),
              Wrap(spacing: 6.w, children: [
                for (final (value, label, tip) in kTeReasons)
                  ChoiceChip(
                    key: ValueKey('te-reason-$value'),
                    label: Text(label),
                    tooltip: tip,
                    selected: _reason == value,
                    onSelected: _saving ? null : (_) => setState(() => _reason = value),
                  ),
              ]),
            ]),
          ]),
          SizedBox(height: 12.h),
          TextField(
            key: const ValueKey('te-remarks'),
            controller: _remarks,
            enabled: !_saving,
            maxLength: kTeRemarksMax,
            decoration: AppUI.field(context, _reason == 'OTHER' ? 'Remarks (needed for Other), e.g. goes by car this week' : 'Remarks (optional), e.g. grandfather picks up'),
            onChanged: (_) => setState(() {}),
          ),
          if (_error != null)
            Text(_error!, key: const ValueKey('te-error'), style: AppUI.muted.copyWith(color: AppColors.error, fontWeight: FontWeight.w700)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final r = widget.row;
    final n = _ticked.length;
    final who = r == null
        ? 'Choose the students who will not travel that day, then the way and the reason.'
        : [r['stuadmno'], r['stuname'], r['stuclass'], r['route_code']].map(trText).where((s) => s.isNotEmpty).join(' · ');
    final header = Padding(
      padding: EdgeInsets.fromLTRB(AppUI.cardPad, AppUI.cardPad, AppUI.cardPad, 10.h),
      child: AppUI.cardHeader(
        icon: 'calendar-remove',
        title: _editing ? 'Change the Exception' : 'Add Exceptions',
        subtitle: '${formatDate(widget.date)}. $who',
      ),
    );
    final footer = AppFormFooter(
      note: problem ?? (_editing ? null : '$n student${n == 1 ? '' : 's'} chosen'),
      onCancel: _saving ? null : () => Navigator.pop(context),
      actions: [
        ElevatedButton(
          key: const ValueKey('te-save'),
          onPressed: _saving || problem != null ? null : _save,
          style: AppUI.primary(context),
          child: Text(_saving ? 'Saving...' : (_editing || n <= 1 ? AppText.save : 'Save $n')),
        ),
      ],
    );
    return Dialog(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppUI.cardRadius)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _editing ? 640 : 980, maxHeight: 720),
        child: _editing
            ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                header,
                Flexible(child: SingleChildScrollView(child: _options())),
                footer,
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                header,
                Expanded(child: _picker()),
                _options(),
                footer,
              ]),
      ),
    );
  }
}
