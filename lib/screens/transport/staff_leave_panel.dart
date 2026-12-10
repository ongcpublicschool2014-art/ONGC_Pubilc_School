import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/transport_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import 'transport_master_panel.dart';

/// STAFF LEAVE -- Daily Trips' third tab (transport_40): the leave of the
/// drivers, attenders and conductors.
///
/// The process: a crew member applies on the crew app (or phones, and the
/// office enters it with Add Leave, approved as it is made); the office
/// approves or rejects it here (or in Crew Requests; a rejection says why,
/// and the crew member sees it); then gives another crew to the trips
/// already made that still have them on those days (each leave lists them;
/// Open Day goes to that day in Daily Trips). Trips made later leave them
/// out, and Daily Trips refuses a crew member on leave. An approved leave
/// not over yet can be taken back, with why.
class StaffLeavePanel extends StatefulWidget {
  /// The server calls; the tests give their own.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> filter)? load;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> row)? save;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> row)? decide;

  /// Opens Daily Trips on that day (a trip still has the crew member).
  final void Function(DateTime day)? onOpenDay;

  /// Today; the computer's date when null.
  final DateTime? today;

  const StaffLeavePanel({super.key, this.load, this.save, this.decide, this.onOpenDay, this.today});

  @override
  State<StaffLeavePanel> createState() => _StaffLeavePanelState();
}

/// The kinds of leave (tr_staff_leave.leave_type), as the crew app has them.
const kLeaveKinds = <(String, String)>[
  ('CASUAL', 'Casual'),
  ('SICK', 'Sick'),
  ('EARNED', 'Earned'),
  ('EMERGENCY', 'Emergency'),
  ('OTHER', 'Other'),
];

String _kindText(Object? code) => kLeaveKinds.firstWhere((k) => k.$1 == code, orElse: () => ('', trText(code))).$2;

String _title(String code) =>
    code.isEmpty ? '' : code.split('_').map((w) => w.isEmpty ? w : w[0] + w.substring(1).toLowerCase()).join(' ');

/// "06-12-2026" of a date; of a timestamp, in this computer's time.
String _day(dynamic v) {
  final s = trText(v);
  if (s.length <= 10) return formatDate(s);
  final t = DateTime.tryParse(s)?.toLocal();
  return t == null ? '–' : formatDate(t.toIso8601String());
}

/// The days of a leave: "06-12-2026" or "06-12-2026 – 07-12-2026".
String leaveDaysText(Map<String, dynamic> r) {
  final from = _day(r['from_date']), to = _day(r['to_date']);
  return from == to ? from : '$from – $to';
}

class _StaffLeavePanelState extends State<StaffLeavePanel> {
  /// WAITING (applied), APPROVED (approved, not over) or ALL (30 days back to 60 ahead).
  String _view = 'WAITING';
  bool _loading = true;
  String? _error;
  String _query = '';
  List<Map<String, dynamic>> _rows = const [];
  List<Map<String, dynamic>> _staff = const [];
  Map<String, dynamic> _counts = const {};
  final Set<int> _busy = {};

  DateTime get _today {
    final t = widget.today ?? DateTime.now();
    return DateTime(t.year, t.month, t.day);
  }

  Future<Map<String, dynamic>> Function(Map<String, dynamic>) get _load => widget.load ?? TransportService.staffLeaves;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) get _save => widget.save ?? TransportService.saveStaffLeave;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) get _decide => widget.decide ?? TransportService.decideCrewRequest;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  static List<Map<String, dynamic>> _maps(dynamic v) => [
        for (final x in (v is List ? v : const []))
          if (x is Map) Map<String, dynamic>.from(x),
      ];

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _load({'status': _view});
      if (!mounted) return;
      final rows = _maps(r['rows'])
        ..sort((a, b) {
          final w = (a['status'] == 'APPLIED' ? 0 : 1).compareTo(b['status'] == 'APPLIED' ? 0 : 1);
          if (w != 0) return w;
          final d = trText(a['from_date']).compareTo(trText(b['from_date']));
          return d != 0 ? d : trText(a['staff_name']).compareTo(trText(b['staff_name']));
        });
      setState(() {
        _rows = rows;
        _staff = _maps(r['staff']);
        _counts = r['counts'] is Map ? Map<String, dynamic>.from(r['counts'] as Map) : const {};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  void _show(String view) {
    if (view == _view) return;
    setState(() => _view = view);
    _reload();
  }

  List<Map<String, dynamic>> get _shown {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return [
      for (final r in _rows)
        if ([r['staff_name'], r['staff_code'], r['staff_type'], _kindText(r['leave_type']), r['reason']]
            .map(trText)
            .join(' ')
            .toLowerCase()
            .contains(q))
          r,
    ];
  }

  // ── the office's part ───────────────────────────────────────────────────────

  /// Approve, reject or take back [r] (asks first; a rejection and a taking
  /// back need why). Approved, the trips that still have the crew member.
  Future<void> _act(Map<String, dynamic> r, String decision) async {
    final id = trId(r['id'])!;
    final remarks = await showDialog<String>(
      context: context,
      builder: (_) => _LeaveDecisionDialog(leave: r, decision: decision),
    );
    if (remarks == null || !mounted) return;
    setState(() => _busy.add(id));
    try {
      await _decide({
        'kind': 'LEAVE',
        'id': id,
        'day': r['from_date'],
        'decision': decision,
        if (remarks.isNotEmpty) 'remarks': remarks,
      });
      if (!mounted) return;
      final trips = _maps(r['trips']);
      if (decision == 'APPROVED' && trips.isNotEmpty) {
        await _tripsToChange(r, trips);
      } else {
        trSnack(context, switch (decision) { 'APPROVED' => 'Leave approved.', 'REJECTED' => 'Leave rejected.', _ => 'Leave taken back.' },
            AppColors.success);
      }
      await _reload();
    } catch (e) {
      if (!mounted) return;
      trSnack(context, AppText.couldNot('save', friendlyError(e)), AppColors.error);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// Add Leave: for a crew member who phoned; approved as it is made.
  Future<void> _add() async {
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _AddLeaveDialog(staff: _staff, save: _save, today: _today),
    );
    if (res == null || !mounted) return;
    final trips = _maps(res['trips']);
    if (trips.isNotEmpty) {
      await _tripsToChange(res, trips);
    } else {
      trSnack(context, 'Leave saved and approved.', AppColors.success);
    }
    if (_view == 'WAITING') {
      setState(() => _view = 'APPROVED');
    }
    await _reload();
  }

  /// The trips already made that still have the crew member: change them in Daily Trips.
  Future<void> _tripsToChange(Map<String, dynamic> leave, List<Map<String, dynamic>> trips) async {
    final first = DateTime.tryParse(trText(trips.first['trip_date']));
    final open = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Give these trips another crew'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${trText(leave['staff_name']).isEmpty ? 'The crew member' : trText(leave['staff_name'])} is on leave and still on '
                '${trips.length == 1 ? 'this trip' : 'these ${trips.length} trips'}. Choose another one for each in Daily Trips:'),
            SizedBox(height: 10.h),
            Text(trips.map((t) => '• ${_tripLine(t)}').join('\n'), key: const ValueKey('sl-trips')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
          if (first != null && widget.onOpenDay != null)
            ElevatedButton(
              key: const ValueKey('sl-open-day'),
              style: AppUI.primary(c),
              onPressed: () => Navigator.pop(c, true),
              child: Text('Open ${formatDate(trText(trips.first['trip_date']))} in Daily Trips'),
            ),
        ],
      ),
    );
    if (open == true && first != null) widget.onOpenDay?.call(first);
  }

  static String _tripLine(Map<String, dynamic> t) => [
        _day(t['trip_date']),
        trText(t['schedule_code']),
        t['direction'] == 'DROP' ? 'Drop' : 'Pickup',
        trText(t['vehicle_code']),
        'as ${_title(trText(t['duty_role'])).toLowerCase()}',
      ].where((s) => s.isNotEmpty).join(' · ');

  // ── pieces ──────────────────────────────────────────────────────────────────

  static AppStatus _statusOf(Map<String, dynamic> r) => switch (trText(r['status'])) {
        'APPROVED' => AppStatus.success,
        'REJECTED' => AppStatus.danger,
        'CANCELLED' => AppStatus.neutral,
        _ => AppStatus.warning,
      };

  /// Withdrawn by the crew member, or taken back by the office (it decided).
  static String _statusText(Map<String, dynamic> r) => switch (trText(r['status'])) {
        'APPLIED' => 'Waiting',
        'APPROVED' => 'Approved',
        'REJECTED' => 'Rejected',
        'CANCELLED' => r['decided_at'] == null ? 'Withdrawn' : 'Taken Back',
        final s => _title(s),
      };

  /// What can be done with a leave now.
  List<(String, String, bool)> _actions(Map<String, dynamic> r) {
    final s = trText(r['status']);
    if (s == 'APPLIED') return const [('APPROVED', 'Approve', true), ('REJECTED', 'Reject', false)];
    final to = DateTime.tryParse(trText(r['to_date']));
    if (s == 'APPROVED' && to != null && !to.isBefore(_today)) {
      return const [('CANCELLED', 'Take Back', false)];
    }
    return const [];
  }

  Widget _cell(int flex, Widget child) => Expanded(
        flex: flex,
        child: Padding(padding: EdgeInsets.only(right: 8.w), child: Align(alignment: Alignment.centerLeft, child: child)),
      );

  static const _columns = [
    ('STAFF', 5), ('DAYS', 4), ('KIND', 2), ('WHY', 4), ('APPLIED', 3), ('TRIPS STILL WITH THEM', 6), ('STATUS', 3),
  ];
  static const double _wActions = 190;

  Widget _head() => Container(
        height: 42.h,
        padding: EdgeInsets.symmetric(horizontal: 12.w),
        decoration: const BoxDecoration(color: AppColors.tableHeadBg, border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(children: [
          for (final (label, flex) in _columns) _cell(flex, Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.tableHead)),
          const SizedBox(width: _wActions),
        ]),
      );

  /// The trips already made that still have them; on an approved leave they
  /// need another crew (gold), each with the way to its day.
  Widget _trips(Map<String, dynamic> r) {
    final id = trId(r['id']);
    final trips = _maps(r['trips']);
    if (trips.isEmpty) return Text('–', key: ValueKey('sl-trips-$id'), style: AppUI.muted);
    final approved = r['status'] == 'APPROVED';
    final style = approved ? AppUI.muted.copyWith(color: AppColors.goldDark, fontWeight: FontWeight.w700) : AppUI.muted;
    return Column(key: ValueKey('sl-trips-$id'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (approved) Text('Give another crew:', style: style),
      for (final t in trips)
        InkWell(
          key: ValueKey('sl-trip-$id-${trId(t['trip_id'])}'),
          onTap: widget.onOpenDay == null
              ? null
              : () {
                  final d = DateTime.tryParse(trText(t['trip_date']));
                  if (d != null) widget.onOpenDay!(d);
                },
          child: Tooltip(
            message: widget.onOpenDay == null ? '' : 'Open this day in Daily Trips',
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 1.h),
              child: Text(_tripLine(t), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: style.copyWith(decoration: widget.onOpenDay == null ? null : TextDecoration.underline)),
            ),
          ),
        ),
    ]);
  }

  Widget _row(Map<String, dynamic> r, int i) {
    final id = trId(r['id'])!;
    final busy = _busy.contains(id);
    String text(dynamic v) => trText(v).isEmpty ? '–' : trText(v);
    final days = (r['days'] as num?) ?? 0;
    final decided = [
      if (trText(r['decided_by_name']).isNotEmpty) trText(r['decided_by_name']),
      if (r['decided_at'] != null) _day(r['decided_at']),
      if (trText(r['decision_remarks']).isNotEmpty) '"${trText(r['decision_remarks'])}"',
    ].join(' · ');
    return Container(
      key: ValueKey('sl-row-$id'),
      constraints: BoxConstraints(minHeight: 52.h),
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
      decoration: BoxDecoration(
        color: i.isEven ? Colors.white : AppColors.surface,
        border: const Border(bottom: BorderSide(color: AppColors.divider)),
      ),
      child: Row(children: [
        _cell(
          5,
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text(r['staff_name']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell.copyWith(fontWeight: FontWeight.w700)),
            Text([trText(r['staff_code']), _title(trText(r['staff_type'])), trText(r['mobile'])].where((s) => s.isNotEmpty).join(' · '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted),
          ]),
        ),
        _cell(
          4,
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(leaveDaysText(r), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell),
            Text(r['half_day'] == true ? 'Half day' : '${days == days.roundToDouble() ? days.toInt() : days} day${days == 1 ? '' : 's'}',
                style: AppUI.muted),
          ]),
        ),
        _cell(2, Text(_kindText(r['leave_type']), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.cell)),
        _cell(4, Tooltip(message: trText(r['reason']), child: Text(text(r['reason']), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.muted))),
        _cell(
          3,
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_day(r['applied_at']), style: AppUI.cell),
            Text(r['by_app'] == true ? 'On the crew app' : 'By the office', style: AppUI.muted),
          ]),
        ),
        _cell(6, _trips(r)),
        _cell(
          3,
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            AppUI.chip(_statusText(r), _statusOf(r)),
            if (decided.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: 2.h),
                child: Tooltip(
                  message: decided,
                  child: Text(decided, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontStyle: FontStyle.italic)),
                ),
              ),
          ]),
        ),
        SizedBox(
          width: _wActions,
          child: Wrap(alignment: WrapAlignment.end, spacing: 6.w, runSpacing: 4.h, children: [
            for (final (decision, label, primary) in _actions(r))
              primary
                  ? ElevatedButton(
                      key: ValueKey('sl-$id-$decision'),
                      style: AppUI.primary(context),
                      onPressed: busy ? null : () => _act(r, decision),
                      child: Text(label),
                    )
                  : OutlinedButton(
                      key: ValueKey('sl-$id-$decision'),
                      style: AppUI.secondary(context),
                      onPressed: busy ? null : () => _act(r, decision),
                      child: Text(label),
                    ),
          ]),
        ),
      ]),
    );
  }

  Widget _body() {
    if (_loading) return const AppLoading();
    if (_error != null) {
      return AppUI.empty(
        title: 'Could not load the leave',
        why: _error,
        icon: 'info-circle',
        action: OutlinedButton(onPressed: _reload, style: AppUI.secondary(context), child: const Text('Retry')),
      );
    }
    if (_rows.isEmpty) {
      return AppUI.empty(
        title: switch (_view) { 'WAITING' => 'No leave waiting', 'APPROVED' => 'Nobody is on leave now or later', _ => 'No leave in these days' },
        why: _view == 'WAITING'
            ? 'Leave the crew apply for on the crew app waits here. For one who phoned, use Add Leave.'
            : 'Approved leave shows here until its last day.',
        icon: 'tick-circle',
      );
    }
    final shown = _shown;
    return LayoutBuilder(builder: (context, c) {
      final width = c.maxWidth < 1150 ? 1150.0 : c.maxWidth;
      final table = SizedBox(
        width: width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _head(),
          Expanded(
            child: shown.isEmpty
                ? AppUI.empty(title: 'No leave matches', why: 'Try another search.', icon: 'search-normal')
                : ListView.builder(key: const ValueKey('sl-list'), itemCount: shown.length, itemBuilder: (_, i) => _row(shown[i], i)),
          ),
        ]),
      );
      return width <= c.maxWidth ? table : SingleChildScrollView(scrollDirection: Axis.horizontal, child: table);
    });
  }

  @override
  Widget build(BuildContext context) {
    final waiting = (_counts['waiting'] as num?)?.toInt() ?? 0;
    final approved = (_counts['approved'] as num?)?.toInt() ?? 0;
    final toChange = _rows.where((r) => r['status'] == 'APPROVED').fold<int>(0, (n, r) => n + _maps(r['trips']).length);
    Widget view(String key, String label) => ChoiceChip(
          key: ValueKey('sl-${key.toLowerCase()}'),
          label: Text(label),
          selected: _view == key,
          onSelected: (_) => _show(key),
        );
    // inside the Daily Trips card (its tab): no card of its own
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppUI.cardHeader(
        icon: 'profile-remove',
        title: 'Staff Leave',
        subtitle: 'Leave of the drivers, attenders and conductors: approve or reject what they apply for on the crew app, '
            'or add it for one who phoned. Then give their trips another crew.',
        trailing: [IconButton(key: const ValueKey('sl-refresh'), tooltip: 'Refresh', onPressed: _loading ? null : _reload, icon: const Icon(Icons.refresh))],
      ),
      SizedBox(height: 12.h),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10.w,
        runSpacing: 8.h,
        children: [
          Wrap(spacing: 8.w, runSpacing: 6.h, crossAxisAlignment: WrapCrossAlignment.center, children: [
            view('WAITING', waiting == 0 ? 'Waiting' : 'Waiting · $waiting'),
            view('APPROVED', approved == 0 ? 'Approved' : 'Approved · $approved'),
            view('ALL', 'All (30 days back, 60 ahead)'),
            SizedBox(width: 260.w, child: TrSearchField(hint: 'Name, code, kind or why', onChanged: (v) => setState(() => _query = v))),
          ]),
          Tooltip(
            message: 'For a crew member who phoned: approved as it is made',
            child: ElevatedButton.icon(
              key: const ValueKey('sl-add'),
              onPressed: _loading || _error != null ? null : _add,
              style: AppUI.primary(context),
              icon: AppIcon('calendar-edit', size: AppBtn.iconSize(context), color: AppColors.onPrimary),
              label: const Text('Add Leave'),
            ),
          ),
        ],
      ),
      SizedBox(height: 8.h),
      Text(
        key: const ValueKey('sl-summary'),
        [
          '$waiting waiting for a decision',
          '$approved approved, not over',
          if (toChange > 0) '$toChange trip${toChange == 1 ? '' : 's'} still with a crew member on leave',
        ].join(' · '),
        style: toChange > 0 ? AppUI.muted.copyWith(color: AppColors.goldDark, fontWeight: FontWeight.w700) : AppUI.muted,
      ),
      SizedBox(height: 10.h),
      Expanded(child: Container(decoration: AppUI.card(), clipBehavior: Clip.antiAlias, child: _body())),
    ]);
  }
}

/// Approve (remarks if any; the trips that will need another crew), reject
/// or take back (why: the crew member sees it). Pops with the remarks ('' for
/// none), or null: not now.
class _LeaveDecisionDialog extends StatefulWidget {
  final Map<String, dynamic> leave;
  final String decision;
  const _LeaveDecisionDialog({required this.leave, required this.decision});

  @override
  State<_LeaveDecisionDialog> createState() => _LeaveDecisionDialogState();
}

class _LeaveDecisionDialogState extends State<_LeaveDecisionDialog> {
  final _remarks = TextEditingController();

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.leave;
    final approving = widget.decision == 'APPROVED';
    final needWhy = !approving;
    final trips = [
      for (final x in (r['trips'] as List? ?? const []))
        if (x is Map) Map<String, dynamic>.from(x),
    ];
    final verb = switch (widget.decision) { 'APPROVED' => 'Approve', 'REJECTED' => 'Reject', _ => 'Take Back' };
    return AlertDialog(
      title: Text('$verb Leave'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${trText(r['staff_name'])} · ${leaveDaysText(r)} · ${_kindText(r['leave_type'])}', style: AppUI.cell.copyWith(fontWeight: FontWeight.w700)),
          if (trText(r['reason']).isNotEmpty) Padding(padding: EdgeInsets.only(top: 4.h), child: Text(trText(r['reason']), style: AppUI.muted)),
          if (approving && trips.isNotEmpty) ...[
            SizedBox(height: 10.h),
            Text(
              'Still on ${trips.length == 1 ? 'a trip' : '${trips.length} trips'} on those days: after approving, give '
              '${trips.length == 1 ? 'it' : 'them'} another crew in Daily Trips.',
              style: AppUI.muted.copyWith(color: AppColors.goldDark, fontWeight: FontWeight.w700),
            ),
          ],
          if (widget.decision == 'CANCELLED') ...[
            SizedBox(height: 10.h),
            Text('The crew member works on those days again; trips made from now on can have them.', style: AppUI.muted),
          ],
          SizedBox(height: 12.h),
          TextField(
            key: const ValueKey('sl-remarks'),
            controller: _remarks,
            maxLength: 300,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(labelText: needWhy ? 'Why (the crew member sees it)' : 'Remarks (optional)'),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          key: const ValueKey('sl-confirm'),
          style: approving ? AppUI.primary(context) : AppUI.danger(context),
          onPressed: needWhy && _remarks.text.trim().isEmpty ? null : () => Navigator.pop(context, _remarks.text.trim()),
          child: Text(verb),
        ),
      ],
    );
  }
}

/// Add Leave: the crew member, the days (a half day is one day), the kind
/// and why. Saves itself (the server's rules show here) and pops with the
/// server's {id, day, status, trips}.
class _AddLeaveDialog extends StatefulWidget {
  final List<Map<String, dynamic>> staff;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> row) save;
  final DateTime today;
  const _AddLeaveDialog({required this.staff, required this.save, required this.today});

  @override
  State<_AddLeaveDialog> createState() => _AddLeaveDialogState();
}

class _AddLeaveDialogState extends State<_AddLeaveDialog> {
  final _reason = TextEditingController();
  int? _staffId;
  // today, as most leave starts; the office changes it
  late DateTime? _from = widget.today, _to = widget.today;
  bool _half = false;
  String? _kind;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pick(bool from) async {
    final today = widget.today;
    final d = await trPickDate(context,
        initialDate: (from ? _from : _to) ?? _from ?? today,
        firstDate: today.subtract(const Duration(days: 30)),
        lastDate: today.add(const Duration(days: 180)),
        helpText: from ? 'First day of leave' : 'Last day of leave');
    if (d == null || !mounted) return;
    setState(() {
      if (from) {
        _from = d;
        if (_to == null || _to!.isBefore(d) || _half) _to = d;
      } else {
        _to = d;
        if (_to != _from) _half = false;
      }
    });
  }

  bool get _ready => _staffId != null && _from != null && _kind != null && _reason.text.trim().isNotEmpty && !_saving;

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await widget.save({
        'staff_id': _staffId,
        'from_date': _iso(_from!),
        'to_date': _iso(_to ?? _from!),
        'half_day': _half,
        'leave_type': _kind,
        'reason': _reason.text.trim(),
      });
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget dateButton(String key, String label, DateTime? d, VoidCallback? onTap) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: AppUI.label),
            SizedBox(height: 4.h),
            OutlinedButton.icon(
              key: ValueKey(key),
              onPressed: onTap,
              style: AppUI.secondary(context),
              icon: AppIcon('calendar', size: AppBtn.iconSize(context), color: AppColors.primaryText),
              label: Text(d == null ? 'Choose' : formatDate(_iso(d))),
            ),
          ]),
        );
    return AlertDialog(
      title: const Text('Add Leave'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('For a crew member who phoned: approved as it is saved.', style: AppUI.muted),
            SizedBox(height: 12.h),
            Text('Staff member', style: AppUI.label),
            SizedBox(height: 4.h),
            DropdownButtonFormField<int>(
              key: const ValueKey('sl-staff'),
              initialValue: _staffId,
              isExpanded: true,
              hint: const Text('Choose'),
              items: [
                for (final s in widget.staff)
                  DropdownMenuItem(
                    value: trId(s['staff_id']),
                    child: Text([trText(s['full_name']), trText(s['staff_code']), _title(trText(s['staff_type']))]
                        .where((x) => x.isNotEmpty)
                        .join(' · ')),
                  ),
              ],
              onChanged: (v) => setState(() => _staffId = v),
            ),
            SizedBox(height: 12.h),
            Row(children: [
              dateButton('sl-from', 'From', _from, () => _pick(true)),
              SizedBox(width: 12.w),
              dateButton('sl-to', 'To', _to, _from == null || _half ? null : () => _pick(false)),
            ]),
            CheckboxListTile(
              key: const ValueKey('sl-half'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Half day (one day only)'),
              value: _half,
              onChanged: _from == null
                  ? null
                  : (v) => setState(() {
                        _half = v ?? false;
                        if (_half) _to = _from;
                      }),
            ),
            Text('Kind of leave', style: AppUI.label),
            SizedBox(height: 4.h),
            Wrap(spacing: 8.w, runSpacing: 6.h, children: [
              for (final (code, label) in kLeaveKinds)
                ChoiceChip(
                  key: ValueKey('sl-kind-$code'),
                  label: Text(label),
                  selected: _kind == code,
                  onSelected: (_) => setState(() => _kind = code),
                ),
            ]),
            SizedBox(height: 12.h),
            TextField(
              key: const ValueKey('sl-reason'),
              controller: _reason,
              maxLength: 500,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(labelText: 'Why'),
              onChanged: (_) => setState(() {}),
            ),
            if (_error != null) Text(_error!, key: const ValueKey('sl-error'), style: AppUI.muted.copyWith(color: AppColors.error)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          key: const ValueKey('sl-save'),
          style: AppUI.primary(context),
          onPressed: _ready ? _submit : null,
          child: Text(_saving ? 'Saving…' : 'Save Leave'),
        ),
      ],
    );
  }
}
