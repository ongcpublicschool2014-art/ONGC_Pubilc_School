import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/transport_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/pill_tab.dart';
import 'transport_master_panel.dart';

/// Crew Requests (transport_37): what the crew app's drivers and attenders
/// ask the office for, one kind per tab, waiting first.
///
/// * Leave: approve or reject. Approved, it lists the trips already made on
///   those days that have the crew member (change them in Daily Trips).
/// * Expenses: approve or reject; an approved one marked reimbursed.
/// * Fuel and Service: the crew's entries checked (verified) or rejected.
/// * Alternate Vehicle: approved with the vehicle that runs instead (the
///   trips already made get it, as Daily Trips changes them; those made
///   later are made with it), or rejected; an approved one closed.
/// * Added Riders: riders the crew added to a trip, when Transport Setup
///   asks for the office's approval.
///
/// Rejecting needs the reason: the crew member sees it.
class CrewRequestsScreen extends StatefulWidget {
  final Future<Map<String, dynamic>> Function(String kind, {bool all})? load;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> row)? decide;
  const CrewRequestsScreen({super.key, this.load, this.decide});

  @override
  State<CrewRequestsScreen> createState() => _CrewRequestsScreenState();
}

const _kinds = [
  ('LEAVE', 'Leave', 'calendar-remove'),
  ('EXPENSE', 'Expenses', 'receipt-item'),
  ('FUEL', 'Fuel', 'gas-station'),
  ('SERVICE', 'Service', 'setting-2'),
  ('VEHICLE_CHANGE', 'Alternate Vehicle', 'arrow-swap-horizontal'),
  ('EXTRA_RIDER', 'Added Riders', 'user-add'),
];

class _CrewRequestsScreenState extends State<CrewRequestsScreen> {
  String _kind = 'LEAVE';
  bool _all = false, _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];
  List<Map<String, dynamic>> _vehicles = const [];
  Map<String, dynamic> _counts = const {};
  final Set<String> _busy = {};

  Future<Map<String, dynamic>> Function(String kind, {bool all}) get _load => widget.load ?? TransportService.crewRequests;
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
      final r = await _load(_kind, all: _all);
      if (!mounted) return;
      setState(() {
        _rows = _maps(r['rows']);
        _vehicles = _maps(r['vehicles']);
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

  void _open(String kind) {
    if (kind == _kind) return;
    setState(() => _kind = kind);
    _reload();
  }

  /// Asks why (a rejection) or anything to add, and the vehicle (an
  /// approved alternate vehicle). Null: not now.
  Future<({String remarks, int? vehicleId})?> _ask(Map<String, dynamic> r, String decision) => showDialog<({String remarks, int? vehicleId})>(
        context: context,
        builder: (_) => _DecisionDialog(
          rejecting: decision == 'REJECTED',
          vehicles: _kind == 'VEHICLE_CHANGE' && decision == 'APPROVED'
              ? [for (final v in _vehicles) if (trId(v['vehicle_id']) != trId(r['original_vehicle_id'])) v]
              : null,
          replacing: trText(r['original_vehicle_code']),
        ),
      );

  Future<void> _act(Map<String, dynamic> r, String decision, {bool ask = true}) async {
    final key = '${r['id']}';
    ({String remarks, int? vehicleId})? input = (remarks: '', vehicleId: null);
    if (ask) input = await _ask(r, decision);
    if (input == null || !mounted) return;
    setState(() => _busy.add(key));
    try {
      final res = await _decide({
        'kind': _kind,
        'id': trId(r['id']),
        'day': r['day'],
        'decision': decision,
        if (input.remarks.isNotEmpty) 'remarks': input.remarks,
        if (input.vehicleId != null) 'alternate_vehicle_id': input.vehicleId,
      });
      if (!mounted) return;
      final trips = [for (final t in (res['trips'] as List? ?? const [])) '$t'];
      if (trips.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(_kind == 'LEAVE' ? 'Trips already made on those days' : 'Trips changed'),
            content: SizedBox(
              width: 420,
              child: Text(
                (_kind == 'LEAVE' ? 'The crew member is on these trips. Change them in Daily Trips:\n\n' : 'These trips now run with the vehicle:\n\n') +
                    trips.map((t) => '• $t').join('\n'),
                key: const ValueKey('cr-trips'),
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
          ),
        );
      } else {
        trSnack(context, 'Saved.', AppColors.success);
      }
      await _reload();
    } catch (e) {
      if (!mounted) return;
      trSnack(context, AppText.couldNot('save', friendlyError(e)), AppColors.error);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  /// What can be done with a row now.
  List<(String, String, bool)> _actions(Map<String, dynamic> r) {
    final s = trText(r['status']);
    return switch (_kind) {
      'LEAVE' || 'EXTRA_RIDER' when s == (_kind == 'LEAVE' ? 'APPLIED' : 'PENDING') => [('APPROVED', 'Approve', true), ('REJECTED', 'Reject', false)],
      'EXPENSE' when s == 'PENDING' => [('APPROVED', 'Approve', true), ('REJECTED', 'Reject', false)],
      'EXPENSE' when s == 'APPROVED' => [('REIMBURSED', 'Mark Reimbursed', true)],
      'FUEL' || 'SERVICE' when s == 'PENDING' => [('VERIFIED', 'Verify', true), ('REJECTED', 'Reject', false)],
      'VEHICLE_CHANGE' when s == 'REQUESTED' => [('APPROVED', 'Approve', true), ('REJECTED', 'Reject', false)],
      'VEHICLE_CHANGE' when s == 'APPROVED' => [('CLOSED', 'Close', false)],
      _ => const [],
    };
  }

  static AppStatus _statusOf(String s) => switch (s) {
        'APPROVED' || 'VERIFIED' || 'REIMBURSED' => AppStatus.success,
        'REJECTED' => AppStatus.danger,
        'CANCELLED' || 'CLOSED' => AppStatus.neutral,
        _ => AppStatus.warning,
      };

  static String _words(String s) => switch (s) {
        'APPLIED' || 'PENDING' || 'REQUESTED' => 'Waiting',
        'CANCELLED' => 'Withdrawn',
        _ => s.isEmpty ? '-' : s[0] + s.substring(1).toLowerCase(),
      };

  /// The row's main line and its details, in the office's words.
  (String, String) _describe(Map<String, dynamic> r) {
    String d(String k) => formatDate(trText(r[k]));
    String money(String k) => r[k] == null ? '' : '₹${formatIndianNumber(num.tryParse('${r[k]}') ?? 0)}';
    final who = [trText(r['staff_name']), trText(r['staff_code'])].where((s) => s.isNotEmpty).join(' · ');
    switch (_kind) {
      case 'LEAVE':
        final days = d('from_date') == d('to_date') ? d('from_date') : '${d('from_date')} – ${d('to_date')}';
        return ('$who · $days', [
          _title(trText(r['leave_type'])),
          if (r['half_day'] == true) 'Half day',
          trText(r['reason']),
        ].where((s) => s.isNotEmpty).join(' · '));
      case 'EXPENSE':
        return ('$who · ${_title(trText(r['expense_type']))} · ${money('amount')}', [
          d('expense_date'),
          trText(r['vehicle_code']),
          if (trText(r['schedule_code']).isNotEmpty) 'Trip ${trText(r['schedule_code'])}',
          if (trText(r['payment_mode']).isNotEmpty) _title(trText(r['payment_mode'])),
          if (trText(r['bill_no']).isNotEmpty) 'Bill ${trText(r['bill_no'])}',
          trText(r['remarks']),
        ].where((s) => s.isNotEmpty).join(' · '));
      case 'FUEL':
        return ('$who · ${trText(r['vehicle_code'])} · ${trText(r['quantity'])} L · ${money('amount')}', [
          d('fill_date'),
          if (r['rate'] != null) '₹${trText(r['rate'])}/L',
          if (r['odometer_km'] != null) '${trText(r['odometer_km'])} km',
          if (trText(r['fuel_station']).isNotEmpty) trText(r['fuel_station']),
          if (trText(r['payment_mode']).isNotEmpty) _title(trText(r['payment_mode'])),
          if (r['is_full_tank'] == false) 'Not a full tank',
          if (trText(r['bill_no']).isNotEmpty) 'Bill ${trText(r['bill_no'])}',
        ].where((s) => s.isNotEmpty).join(' · '));
      case 'SERVICE':
        return ('$who · ${trText(r['vehicle_code'])} · ${_title(trText(r['service_type']))} · ${_title(trText(r['service_status']))}', [
          d('service_date'),
          trText(r['description']),
          trText(r['workshop']),
          if (r['amount'] != null) money('amount'),
          if (trText(r['bill_no']).isNotEmpty) 'Bill ${trText(r['bill_no'])}',
          if (r['next_due_date'] != null) 'Next ${d('next_due_date')}',
        ].where((s) => s.isNotEmpty).join(' · '));
      case 'VEHICLE_CHANGE':
        final codes = (r['schedule_codes'] as List? ?? const []).join(', ');
        return ('$who · ${trText(r['original_vehicle_code'])} · ${d('from_date')} – ${d('to_date')}', [
          _title(trText(r['reason_code'])),
          codes.isEmpty ? 'All its trips' : codes,
          trText(r['remarks']),
          if (trText(r['alternate_vehicle_code']).isNotEmpty) '${trText(r['alternate_vehicle_code'])} runs instead',
          if (r['trips_changed'] != null) '${trText(r['trips_changed'])} trips changed',
        ].where((s) => s.isNotEmpty).join(' · '));
      default:
        return ('${trText(r['stuname'])} · ${trText(r['stuadmno'])} · ${trText(r['stuclass'])}', [
          '${d('trip_date')} · Trip ${trText(r['schedule_code'])} · ${trText(r['vehicle_code'])}',
          trText(r['rider_type']) == 'NON_ENROLLED' ? 'Not enrolled for the bus' : 'From another bus',
          _title(trText(r['extra_reason'])),
          trText(r['extra_remarks']),
        ].where((s) => s.isNotEmpty).join(' · '));
    }
  }

  static String _title(String code) => code.isEmpty
      ? ''
      : code.split('_').map((w) => w.isEmpty ? w : w[0] + w.substring(1).toLowerCase()).join(' ');

  /// The photos of a row (bill, meter, the problem), as links.
  List<(String, String)> _photos(Map<String, dynamic> r) => [
        for (final (k, label) in [('bill_photo_url', 'Bill'), ('odometer_photo_url', 'Meter'), ('photo_url', 'Photo')])
          if (trText(r[k]).isNotEmpty) (label, trText(r[k])),
      ];

  Widget _row(Map<String, dynamic> r, int i) {
    final (title, detail) = _describe(r);
    final status = trText(r['status']);
    final busy = _busy.contains('${r['id']}');
    final decided = [
      if (trText(r['decided_by_name']).isNotEmpty) trText(r['decided_by_name']),
      if (r['decided_at'] != null) formatDate(trText(r['decided_at'])),
      if (trText(r['decision_remarks']).isNotEmpty) '"${trText(r['decision_remarks'])}"',
    ].join(' · ');
    return Container(
      key: ValueKey('cr-row-${r['id']}'),
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
      decoration: BoxDecoration(
        color: i.isEven ? Colors.white : AppColors.surface,
        border: const Border(bottom: BorderSide(color: AppColors.divider)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(title, style: AppUI.cell.copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis)),
              SizedBox(width: 8.w),
              AppUI.chip(_words(status), _statusOf(status)),
            ]),
            if (detail.isNotEmpty) Padding(padding: EdgeInsets.only(top: 2.h), child: Text(detail, style: AppUI.muted)),
            if (decided.isNotEmpty) Padding(padding: EdgeInsets.only(top: 2.h), child: Text(decided, style: AppUI.muted.copyWith(fontStyle: FontStyle.italic))),
            if (_photos(r).isNotEmpty)
              Wrap(spacing: 4.w, children: [
                for (final (label, url) in _photos(r))
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(url)),
                    icon: const Icon(Icons.image_outlined, size: 16),
                    label: Text(label),
                  ),
              ]),
          ]),
        ),
        SizedBox(width: 10.w),
        Wrap(spacing: 6.w, children: [
          for (final (decision, label, primary) in _actions(r))
            primary
                ? ElevatedButton(
                    key: ValueKey('cr-${r['id']}-$decision'),
                    style: AppUI.primary(context),
                    onPressed: busy ? null : () => _act(r, decision, ask: _kind == 'VEHICLE_CHANGE'),
                    child: Text(label),
                  )
                : OutlinedButton(
                    key: ValueKey('cr-${r['id']}-$decision'),
                    style: AppUI.secondary(context),
                    onPressed: busy ? null : () => _act(r, decision),
                    child: Text(label),
                  ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppUI.card(),
      padding: EdgeInsets.all(AppUI.cardPad),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppUI.cardHeader(
          icon: 'message-question',
          title: 'Crew Requests',
          subtitle: 'What the drivers and attenders ask for on the crew app: approve, verify or reject. A rejection tells them why.',
        ),
        SizedBox(height: 12.h),
        Wrap(spacing: PillTab.gap(context), runSpacing: 6.h, children: [
          for (final (kind, label, icon) in _kinds)
            PillTab(
              key: ValueKey('cr-tab-$kind'),
              icon: icon,
              label: (_counts[kind] ?? 0) == 0 ? label : '$label · ${_counts[kind]}',
              selected: _kind == kind,
              onTap: () => _open(kind),
            ),
        ]),
        SizedBox(height: 10.h),
        Row(children: [
          ChoiceChip(
            key: const ValueKey('cr-pending'),
            label: const Text('Waiting'),
            selected: !_all,
            onSelected: (_) {
              if (!_all) return;
              setState(() => _all = false);
              _reload();
            },
          ),
          SizedBox(width: 8.w),
          ChoiceChip(
            key: const ValueKey('cr-all'),
            label: const Text('Last 60 days'),
            selected: _all,
            onSelected: (_) {
              if (_all) return;
              setState(() => _all = true);
              _reload();
            },
          ),
          const Spacer(),
          IconButton(tooltip: 'Refresh', onPressed: _loading ? null : _reload, icon: const Icon(Icons.refresh)),
        ]),
        SizedBox(height: 8.h),
        Expanded(
          child: Container(
            decoration: AppUI.card(),
            clipBehavior: Clip.antiAlias,
            child: _loading
                ? const AppLoading()
                : _error != null
                    ? AppUI.empty(title: 'Could not load the requests', why: _error, icon: 'info-circle')
                    : _rows.isEmpty
                        ? AppUI.empty(title: _all ? 'Nothing in the last 60 days' : 'Nothing waiting', icon: 'tick-circle')
                        : ListView.builder(
                            key: const ValueKey('cr-list'),
                            itemCount: _rows.length,
                            itemBuilder: (_, i) => _row(_rows[i], i),
                          ),
          ),
        ),
      ]),
    );
  }
}

/// Reject (why, which the crew member sees), approve (remarks if any), or
/// approve an alternate vehicle with the vehicle ([vehicles]: the ones that
/// can run instead of [replacing]). Pops with what was entered.
class _DecisionDialog extends StatefulWidget {
  final bool rejecting;
  final List<Map<String, dynamic>>? vehicles;
  final String replacing;
  const _DecisionDialog({required this.rejecting, required this.vehicles, required this.replacing});

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final _remarks = TextEditingController();
  int? _vehicleId;

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picking = widget.vehicles != null;
    final rejecting = widget.rejecting;
    return AlertDialog(
      title: Text(rejecting ? 'Reject' : (picking ? 'Approve with a vehicle' : 'Approve')),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (picking) ...[
            Text('The vehicle that runs the trips of ${widget.replacing} instead', style: AppUI.label),
            SizedBox(height: 6.h),
            DropdownButtonFormField<int>(
              key: const ValueKey('cr-vehicle'),
              initialValue: _vehicleId,
              items: [
                for (final v in widget.vehicles!)
                  DropdownMenuItem(
                    value: trId(v['vehicle_id']),
                    child: Text('${trText(v['vehicle_code'])} · ${trText(v['registration_no'])} · ${trText(v['capacity'])} seats'),
                  ),
              ],
              onChanged: (v) => setState(() => _vehicleId = v),
            ),
            SizedBox(height: 12.h),
          ],
          TextField(
            key: const ValueKey('cr-remarks'),
            controller: _remarks,
            maxLength: 300,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(labelText: rejecting ? 'Why (the crew member sees it)' : 'Remarks (optional)'),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          key: const ValueKey('cr-confirm'),
          style: AppUI.primary(context),
          onPressed: (rejecting && _remarks.text.trim().isEmpty) || (picking && _vehicleId == null)
              ? null
              : () => Navigator.pop(context, (remarks: _remarks.text.trim(), vehicleId: _vehicleId)),
          child: Text(rejecting ? 'Reject' : 'Approve'),
        ),
      ],
    );
  }
}
