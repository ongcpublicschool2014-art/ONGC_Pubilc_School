import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/transport_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/pill_tab.dart';
import 'transport_master_panel.dart';

/// TRANSPORT SETUP -- one record per school: its location, the limits the
/// GPS and document alerts work from, and the crew app's rules (Settings);
/// and the checks the crew app asks before and after each trip (Crew
/// Checklist, transport_35).
class TransportSetupScreen extends StatefulWidget {
  const TransportSetupScreen({super.key});

  @override
  State<TransportSetupScreen> createState() => _TransportSetupScreenState();
}

class _TransportSetupScreenState extends State<TransportSetupScreen> {
  static const _tabSettings = 0, _tabChecklist = 1;
  int _tab = _tabSettings;
  final _form = GlobalKey<TrFormBodyState>();
  Map<String, dynamic>? _settings;
  String? _error;
  bool _saving = false;
  int _nonce = 0;

  static const _fields = <TrField>[
    TrField('school_latitude', 'School Latitude', kind: TrKind.decimal, section: 'School Location', hint: 'e.g. 13.0827'),
    TrField('school_longitude', 'School Longitude', kind: TrKind.decimal, hint: 'e.g. 80.2707'),
    TrField('school_geofence_m', 'School Arrival Radius (metres)', kind: TrKind.integer, required: true),
    TrField('default_geofence_m', 'Stop Arrival Radius (metres)', kind: TrKind.integer, required: true),
    TrField('overspeed_kmph', 'Overspeed Limit (km/h)', kind: TrKind.integer, required: true, section: 'Trip Limits'),
    TrField('long_halt_minutes', 'Long Halt After (minutes)', kind: TrKind.integer, required: true),
    TrField('gps_ping_interval_sec', 'GPS Update Every (seconds)', kind: TrKind.integer, required: true),
    TrField('auto_start_trip', 'Start Trips Automatically From GPS', kind: TrKind.toggle),
    TrField('doc_expiry_alert_days', 'Warn Before Document Expiry (days)', kind: TrKind.integer, required: true, section: 'Documents'),
    // the crew app's rules (transport_35): the app and the server check them
    TrField('trip_start_early_min', 'Trips Can Start Early By (minutes)', kind: TrKind.integer, required: true, section: 'Crew App',
        hint: 'Before the planned start; 0 = not before it'),
    TrField('odometer_tolerance_km', 'Start Reading May Be Lower By (km)', kind: TrKind.integer, required: true,
        hint: "Below the bus's last reading"),
    TrField('max_trip_km', 'Longest Trip (km)', kind: TrKind.integer, required: true, hint: 'A longer one is a wrong reading'),
    TrField('expense_auto_approve_limit', 'Approve Expenses Up To (₹)', kind: TrKind.decimal, required: true,
        hint: '0 = every expense waits for approval'),
    TrField('transport_incharge_mobile', 'Transport In-charge Mobile', kind: TrKind.mobile, hint: 'The SOS button calls this number'),
    TrField('require_odometer_photo', 'Meter Photo at Start and End', kind: TrKind.toggle),
    TrField('require_pre_trip_checklist', 'Pre-trip Checklist Before the Start', kind: TrKind.toggle),
    TrField('require_child_check_on_close', 'Post-trip Checks Before the End', kind: TrKind.toggle),
    // riders the crew may add to a trip (transport_36), with a reason
    TrField('allow_other_vehicle_riders', 'Crew May Add a Rider From Another Bus', kind: TrKind.toggle),
    TrField('allow_non_enrolled_riders', 'Crew May Add a Rider Not Enrolled for the Bus', kind: TrKind.toggle),
    // the office then approves each one in Crew Requests (transport_37)
    TrField('extra_rider_needs_approval', 'Office Approves Riders the Crew Add', kind: TrKind.toggle),
    // transport_39: from the crew's and the office's marks on today's trips, in the parent app
    TrField('manual_mode_notifications', 'Tell Parents When a Child Boards or Gets Off', kind: TrKind.toggle, section: 'Parents',
        hint: 'In the parent app and on their phone; the text is the PUSH one in Notification Templates'),
    // transport_42: the bus started / near the stop, also on the parent's phone (Firebase)
    TrField('notify_trip_started', 'Tell Parents When the Bus Starts', kind: TrKind.toggle,
        hint: 'With the time the bus should reach their stop'),
    TrField('notify_bus_near', 'Tell Parents When the Bus Is Near Their Stop', kind: TrKind.toggle,
        hint: 'From the trip timetable and the last stop reached'),
    TrField('eta_alert_minutes', 'Bus-near Alert Before the Stop (minutes)', kind: TrKind.integer, required: true),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await TransportService.settings();
      if (!mounted) return;
      setState(() {
        _settings = s;
        _error = null;
        _nonce++;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _save() async {
    final row = _form.currentState?.collect();
    if (row == null) return;
    setState(() => _saving = true);
    try {
      await TransportService.saveSettings(row);
      if (!mounted) return;
      trSnack(context, 'Transport settings saved.', AppColors.success);
      await _load();
    } catch (e) {
      if (mounted) trSnack(context, AppText.couldNot('save the settings', friendlyError(e)), AppColors.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _settingsTab() {
    if (_error != null) {
      return AppUI.empty(
        title: 'Could not open Transport Setup',
        why: _error,
        icon: 'info-circle',
        action: OutlinedButton(onPressed: _load, style: AppUI.secondary(context), child: const Text('Retry')),
      );
    }
    final s = _settings;
    if (s == null) return const AppLoading();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppUI.cardHeader(
        icon: 'setting-2',
        title: 'Transport Setup',
        subtitle: "The school location, the limits used for trips and document alerts, and the crew app's rules.",
      ),
      SizedBox(height: 12.h),
      const Divider(height: 1),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(vertical: AppUI.cardPad),
          child: KeyedSubtree(
              key: ValueKey('setup-$_nonce'), child: TrFormBody(key: _form, fields: _fields, initial: s, enabled: !_saving, sectionPanels: true)),
        ),
      ),
      AppFormFooter(
        note: AppText.requiredNote,
        actions: [
          ElevatedButton(onPressed: _saving ? null : _save, style: AppUI.primary(context), child: Text(_saving ? 'Saving...' : AppText.save)),
        ],
      ),
    ]);
  }

  static const _phases = <(Object?, String)>[('PRE_TRIP', 'Before the trip'), ('POST_TRIP', 'After the trip')];
  static const _appliesTo = <(Object?, String)>[('ANY', 'Pickup and drop'), ('PICKUP', 'Pickup only'), ('DROP', 'Drop only')];
  static const _roles = <(Object?, String)>[('DRIVER', 'Driver'), ('ATTENDER', 'Attender'), ('ANY', 'Driver or attender')];

  static String _label(List<(Object?, String)> list, Object? v) => list.firstWhere((o) => o.$1 == v, orElse: () => (v, trText(v))).$2;

  Widget _checklistPanel() => TrPanel(
        key: const ValueKey('crew-checklist'),
        entity: 'checklist_item',
        pk: 'item_id',
        title: 'Crew Checklist',
        subtitle: 'What the crew app asks before a trip starts and when it ends. A must-check item answered "Not OK" stops the start.',
        icon: 'task-square',
        noun: 'checklist item',
        deleteNote: 'An item that trips have answered is switched off and kept for those trips.',
        emptyWhy: 'Add the checks the crew answer before and after each trip.',
        columns: [
          TrColumn('When', flex: 2, text: (r) => _label(_phases, r['phase'])),
          TrColumn('Check', flex: 6, text: (r) => trText(r['item_text'])),
          TrColumn('Code', flex: 2, text: (r) => trText(r['item_code']), mono: true),
          TrColumn('Trips', flex: 2, text: (r) => _label(_appliesTo, r['applies_to'])),
          TrColumn('Checked By', flex: 2, text: (r) => _label(_roles, r['for_role'])),
          TrColumn('Must Check', flex: 2, text: (r) => r['is_mandatory'] == true ? 'Yes' : 'No'),
          TrColumn('Photo', flex: 1, text: (r) => r['needs_photo'] == true ? 'Yes' : 'No'),
          const TrColumn('Status', flex: 2, cell: trActiveChip),
        ],
        searchText: (r) => '${r['item_code']} ${r['item_text']}',
        newValues: (rows) => {
          'phase': 'PRE_TRIP',
          'applies_to': 'ANY',
          'for_role': 'DRIVER',
          'is_mandatory': true,
          'needs_photo': false,
          'is_active': true,
          'sort_order': rows.fold<int>(0, (m, r) => (r['sort_order'] as num? ?? 0).toInt() > m ? (r['sort_order'] as num).toInt() : m) + 10,
        },
        fields: (_) => const [
          TrField('phase', 'When', kind: TrKind.choice, required: true, options: _phases, section: 'Check'),
          TrField('item_text', 'What to Check', required: true, maxLength: 200, full: true, hint: 'e.g. Brakes work'),
          TrField('item_code', 'Code', kind: TrKind.upper, required: true, maxLength: 30, hint: 'e.g. BRAKES'),
          TrField('sort_order', 'Order', kind: TrKind.integer, hint: 'Smaller first'),
          TrField('applies_to', 'Trips', kind: TrKind.choice, required: true, options: _appliesTo),
          TrField('for_role', 'Checked By', kind: TrKind.choice, required: true, options: _roles),
          TrField('is_mandatory', 'Must Be Checked', kind: TrKind.toggle, section: 'Rules'),
          TrField('needs_photo', 'Photo Needed', kind: TrKind.toggle),
          TrField('is_active', 'Active', kind: TrKind.toggle),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppUI.card(),
      padding: EdgeInsets.all(AppUI.cardPad),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          PillTab(icon: 'setting-2', label: 'Settings', selected: _tab == _tabSettings, onTap: () => setState(() => _tab = _tabSettings)),
          SizedBox(width: PillTab.gap(context)),
          PillTab(icon: 'task-square', label: 'Crew Checklist', selected: _tab == _tabChecklist, onTap: () => setState(() => _tab = _tabChecklist)),
        ]),
        SizedBox(height: 14.h),
        // both kept: switching tabs does not lose unsaved settings
        Expanded(child: IndexedStack(index: _tab, children: [_settingsTab(), _checklistPanel()])),
      ]),
    );
  }
}
