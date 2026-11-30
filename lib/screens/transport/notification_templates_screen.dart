import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/transport_service.dart';
import '../../utils/app_text.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/empty_state.dart';
import 'transport_master_panel.dart';

/// One transport alert (tr_notification_template.event_code): its name, when
/// it goes and to whom, the {fields} its text may use and a suggested English
/// text. The fields are the server's (transport_core._template_fields in
/// migrations/desktop/transport_02_phase1_api.sql): keep the two the same.
class TrAlert {
  final String code;
  final String label;
  final String when;
  final List<String> fields;
  final String suggested;

  /// Goes to the school office, not to the parents.
  final bool toOffice;

  const TrAlert(this.code, this.label, this.when, this.fields, this.suggested, {this.toOffice = false});
}

const kTrAlerts = <TrAlert>[
  TrAlert('ETA_ALERT', 'Bus Arriving Soon', 'When the bus is a few minutes from the stop (GPS)',
      ['vehicle_code', 'vehicle_no', 'stop_name', 'eta_min'],
      'Dear Parent, school bus {vehicle_code} will reach {stop_name} in about {eta_min} minutes.'),
  TrAlert('TRIP_STARTED', 'Trip Started', 'When the trip starts',
      ['vehicle_code', 'vehicle_no', 'route_name', 'time'],
      'Dear Parent, school bus {vehicle_code} ({route_name}) started its trip at {time}.'),
  TrAlert('BOARDED', 'Boarded', 'A pickup trip: the student is marked Present',
      ['student_name', 'vehicle_code', 'vehicle_no', 'stop_name', 'time'],
      'Dear Parent, {student_name} boarded school bus {vehicle_code} at {stop_name} at {time}.'),
  TrAlert('NOT_BOARDED', 'Not Boarded', 'A pickup trip: the student is marked Absent',
      ['student_name', 'vehicle_code', 'stop_name', 'trip_date'],
      'Dear Parent, {student_name} did not board school bus {vehicle_code} at {stop_name} on {trip_date}.'),
  TrAlert('DROPPED', 'Dropped', 'A drop trip: the student is marked Dropped',
      ['student_name', 'vehicle_code', 'stop_name', 'time'],
      'Dear Parent, {student_name} was dropped at {stop_name} by school bus {vehicle_code} at {time}.'),
  TrAlert('REACHED_SCHOOL', 'Reached School', 'A pickup trip is completed at the school',
      ['student_name', 'vehicle_code', 'time'],
      'Dear Parent, {student_name} reached school safely by bus {vehicle_code} at {time}.'),
  TrAlert('DELAY', 'Running Late', 'When the bus is running late',
      ['vehicle_code', 'vehicle_no', 'route_name', 'delay_min'],
      'Dear Parent, school bus {vehicle_code} ({route_name}) is running about {delay_min} minutes late.'),
  TrAlert('TRIP_CANCELLED', 'Trip Cancelled', 'Daily Trips: a trip is cancelled',
      ['vehicle_code', 'route_name', 'trip_date', 'reason'],
      'Dear Parent, the trip of school bus {vehicle_code} ({route_name}) on {trip_date} is cancelled: {reason}.'),
  TrAlert('VEHICLE_CHANGED', 'Vehicle Changed', 'Daily Trips: Replace Trip, another vehicle runs the trip',
      ['old_vehicle', 'vehicle_code', 'vehicle_no', 'route_name', 'trip_date', 'driver_name', 'driver_mobile'],
      'Dear Parent, on {trip_date} bus {vehicle_code} ({vehicle_no}) runs instead of {old_vehicle} on {route_name}. '
          'Driver {driver_name}, {driver_mobile}.'),
  TrAlert('SOS', 'SOS', 'The driver presses SOS',
      ['vehicle_code', 'vehicle_no', 'route_name', 'driver_name', 'driver_mobile', 'location', 'time'],
      'SOS from school bus {vehicle_code} ({route_name}) at {time}, {location}. Driver {driver_name}, {driver_mobile}.',
      toOffice: true),
  TrAlert('DOC_EXPIRY', 'Document Expiry', 'A vehicle or staff document is due to expire',
      ['name', 'document', 'expiry_date'],
      'Reminder: the {document} of {name} expires on {expiry_date}.',
      toOffice: true),
];

/// Each field: what it is, and the value the preview shows.
const kTrAlertFields = <String, (String, String)>{
  'student_name': ('The student\'s name', 'ARUN K'),
  'vehicle_code': ('The vehicle code', 'KLM-D'),
  'vehicle_no': ('The registration number', 'TN01AB1234'),
  'old_vehicle': ('The vehicle that was to run the trip', 'KLM-P'),
  'route_name': ('The route', 'Kolumam'),
  'stop_name': ('The student\'s stop', 'Mill Gate'),
  'eta_min': ('Minutes until the bus reaches the stop', '10'),
  'delay_min': ('Minutes late', '15'),
  'time': ('The time it happened', '7:45 AM'),
  'trip_date': ('The trip\'s date', '25-11-2026'),
  'reason': ('Why the trip is cancelled', 'Vehicle breakdown'),
  'driver_name': ('The driver', 'RAVI'),
  'driver_mobile': ('The driver\'s mobile', '9876543210'),
  'location': ('Where the bus is', 'near the Bus Stand'),
  'name': ('The vehicle or staff member', 'KLM-D'),
  'document': ('The document', 'Insurance'),
  'expiry_date': ('The expiry date', '30-11-2026'),
};

const kTrChannels = <(String, String)>[('SMS', 'SMS'), ('WHATSAPP', 'WhatsApp'), ('PUSH', 'Push'), ('EMAIL', 'Email')];

const kTrLanguages = <(String, String)>[
  ('en', 'English'),
  ('ta', 'Tamil'),
  ('hi', 'Hindi'),
  ('ml', 'Malayalam'),
  ('te', 'Telugu'),
  ('kn', 'Kannada'),
];

/// The most a text may hold (the server's limit; WhatsApp takes 1024).
const kTrTemplateMax = 1000;

final _fieldPattern = RegExp(r'\{([^{}]*)\}');

/// The {fields} in [text] that [alert] cannot fill, each once.
List<String> trUnknownFields(String text, TrAlert alert) => [
      for (final m in _fieldPattern.allMatches(text).map((m) => m.group(1)!).toSet())
        if (!alert.fields.contains(m)) '{$m}',
    ];

/// A { or } in [text] that does not close a field.
bool trOpenBrace(String text) => text.replaceAll(_fieldPattern, '').contains(RegExp(r'[{}]'));

/// [text] with each field the alert fills replaced by its sample value.
String trPreview(String text, TrAlert alert) => text.replaceAllMapped(_fieldPattern, (m) {
      final f = m.group(1)!;
      return alert.fields.contains(f) ? (kTrAlertFields[f]?.$2 ?? m.group(0)!) : m.group(0)!;
    });

const _gsmBasic = '@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?¡'
    'ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà';
const _gsmExtended = '^{}\\[~]|€';

/// How an SMS of [text] goes: its length and the number of SMS it takes.
/// Plain text (the GSM letters) fits 160 characters in one SMS and 153 in
/// each part of a longer one; any other letter (Tamil, Hindi, an emoji ...)
/// makes it Unicode: 70 in one SMS, 67 a part.
({int chars, int parts, bool unicode}) trSmsSize(String text) {
  var gsm = 0;
  for (final r in text.runes) {
    final ch = String.fromCharCode(r);
    if (_gsmBasic.contains(ch)) {
      gsm += 1;
    } else if (_gsmExtended.contains(ch)) {
      gsm += 2;
    } else {
      final n = text.length;
      return (chars: n, parts: n <= 70 ? 1 : (n + 66) ~/ 67, unicode: true);
    }
  }
  return (chars: gsm, parts: gsm == 0 ? 0 : (gsm <= 160 ? 1 : (gsm + 152) ~/ 153), unicode: false);
}

String _channelName(String code) => kTrChannels.firstWhere((c) => c.$1 == code, orElse: () => (code, code)).$2;
String _languageName(String code) => kTrLanguages.firstWhere((l) => l.$1 == code, orElse: () => (code, code)).$2;

/// NOTIFICATION TEMPLATES -- the text of each transport alert, for each
/// channel (SMS, WhatsApp, push, email) and language
/// (public.tr_notification_template, a master shared by every year). Pick an
/// alert on the left, then a channel; type the text with its {fields}, and
/// see it with sample values. An SMS needs its DLT template ID before it can
/// be switched on. Nothing is sent from here: the alerts are queued when the
/// trips happen.
class NotificationTemplatesScreen extends StatefulWidget {
  /// The server calls; the tests give their own.
  final Future<List<Map<String, dynamic>>> Function()? load;
  final Future<void> Function(Map<String, dynamic> row)? save;
  final Future<void> Function(int id)? remove;

  const NotificationTemplatesScreen({super.key, this.load, this.save, this.remove});

  @override
  State<NotificationTemplatesScreen> createState() => _NotificationTemplatesScreenState();
}

class _NotificationTemplatesScreenState extends State<NotificationTemplatesScreen> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _loadError;

  String _lang = 'en';
  int _langPicks = 0;
  String _event = kTrAlerts.first.code;
  String _channel = 'SMS';

  /// On a narrow window the list and the editor take turns.
  bool _picked = false;

  final _body = TextEditingController();
  final _dlt = TextEditingController();
  final _bodyFocus = FocusNode();
  bool _active = true;

  // what the editor opened with, to tell a change not saved
  String _baseBody = '';
  String _baseDlt = '';
  bool _baseActive = true;

  bool _saving = false;
  bool _deleting = false;
  String? _error;

  TrAlert get _alert => kTrAlerts.firstWhere((a) => a.code == _event);

  Map<String, dynamic>? _find(String event, String channel, String lang) {
    for (final r in _rows) {
      if (r['event_code'] == event && r['channel'] == channel && r['language_code'] == lang) return r;
    }
    return null;
  }

  Map<String, dynamic>? get _current => _find(_event, _channel, _lang);

  bool get _busy => _saving || _deleting;

  bool get _dirty => _body.text != _baseBody || _dlt.text != _baseDlt || _active != _baseActive;

  @override
  void initState() {
    super.initState();
    _body.addListener(_changed);
    _dlt.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    _dlt.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load({bool keep = false}) async {
    setState(() {
      _loading = !keep;
      _loadError = null;
    });
    try {
      final rows = await (widget.load ?? () => TransportService.list('notification_template'))();
      if (!mounted) return;
      _rows = rows;
      _fill();
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = friendlyError(e);
      });
    }
  }

  /// Puts the chosen text in the editor: the saved one, else (in English)
  /// the suggested text.
  void _fill() {
    final r = _current;
    _baseBody = r == null ? (_lang == 'en' ? _alert.suggested : '') : trText(r['body']);
    _baseDlt = r == null ? '' : trText(r['dlt_template_id']);
    _baseActive = r == null || r['is_active'] != false;
    _body.text = _baseBody;
    _dlt.text = _baseDlt;
    _active = _baseActive;
    _error = null;
  }

  Future<bool> _discardOk() async {
    if (!_dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Discard the changes?'),
            content: Text('The ${_channelName(_channel)} text of "${_alert.label}" in ${_languageName(_lang)} '
                'has changes that are not saved.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep Editing')),
              ElevatedButton(
                key: const ValueKey('nt-discard'),
                onPressed: () => Navigator.pop(ctx, true),
                style: AppUI.danger(ctx),
                child: const Text('Discard'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _go({String? event, String? channel, String? lang}) async {
    final picked = event != null;
    if ((event ?? _event) == _event && (channel ?? _channel) == _channel && (lang ?? _lang) == _lang) {
      if (picked) setState(() => _picked = true);
      return;
    }
    if (!await _discardOk() || !mounted) return;
    _event = event ?? _event;
    _channel = channel ?? _channel;
    _lang = lang ?? _lang;
    _fill();
    setState(() => _picked = _picked || picked);
  }

  void _insert(String field) {
    final token = '{$field}';
    final text = _body.text;
    final sel = _body.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    _body.value = TextEditingValue(
      text: text.replaceRange(start, end, token),
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    _bodyFocus.requestFocus();
  }

  Future<void> _save() async {
    final r = _current;
    final what = '${_channelName(_channel)} text of "${_alert.label}"';
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await (widget.save ?? (row) => TransportService.save('notification_template', row))({
        if (r != null) 'template_id': trId(r['template_id']),
        'event_code': _event,
        'channel': _channel,
        'language_code': _lang,
        'dlt_template_id': _channel == 'SMS' ? _dlt.text.trim() : null,
        'body': _body.text.trim(),
        'is_active': _active,
      });
      if (!mounted) return;
      trSnack(context, 'The $what saved.', AppColors.success);
      await _load(keep: true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final id = trId(_current?['template_id']);
    if (id == null) return;
    final ch = _channelName(_channel);
    final ok = await trAskDelete(
      context,
      TrDelete('Delete this text?',
          'The $ch text of "${_alert.label}" in ${_languageName(_lang)} will be deleted. No $ch goes for this alert in that language until a text is saved again.'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await (widget.remove ?? (id) => TransportService.remove('notification_template', id))(id);
      if (!mounted) return;
      trSnack(context, 'The $ch text of "${_alert.label}" deleted.', AppColors.success);
      await _load(keep: true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  // ── the list of alerts ──────────────────────────────────────────────────

  Widget _alertRow(TrAlert a) {
    final selected = a.code == _event;
    final saved = [
      for (final c in kTrChannels)
        if (_find(a.code, c.$1, _lang) case final r?) r['is_active'] == false ? '${c.$2} (off)' : c.$2,
    ];
    return Material(
      color: selected ? AppColors.primaryTint : Colors.transparent,
      child: InkWell(
        key: ValueKey('nt-event-${a.code}'),
        onTap: _busy ? null : () => _go(event: a.code),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: AppUI.cardPad, vertical: 10.h),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: selected ? AppColors.primary : Colors.transparent, width: 3),
              bottom: const BorderSide(color: AppColors.line2),
            ),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.label, style: AppUI.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                SizedBox(height: 2.h),
                Text(
                  saved.isEmpty ? 'No text yet' : saved.join(' · '),
                  style: AppUI.muted.copyWith(color: saved.isEmpty ? AppColors.ink3 : AppColors.primaryText),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ]),
            ),
            if (a.toOffice) ...[SizedBox(width: 8.w), AppUI.chip('Office', AppStatus.warning)],
          ]),
        ),
      ),
    );
  }

  Widget _languagePick() => KeyedSubtree(
        // a fresh field after each pick, so it shows the language kept when
        // the change was not discarded (Keep Editing)
        key: ValueKey('nt-lang-at-$_lang-$_langPicks'),
        child: AppDropdownField<String>(
          key: const ValueKey('nt-lang'),
          initialValue: _lang,
          isExpanded: true,
          dropdownColor: AppColors.card,
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          style: AppUI.fieldText(context),
          decoration: AppUI.field(context, 'Language', leadingIcon: 'language-square'),
          items: [for (final l in kTrLanguages) DropdownMenuItem(value: l.$1, child: Text(l.$2))],
          onChanged: _busy
              ? null
              : (v) async {
                  if (v == null || v == _lang) return;
                  await _go(lang: v);
                  if (mounted) setState(() => _langPicks++);
                },
        ),
      );

  // ── the editor ──────────────────────────────────────────────────────────

  Widget _channelChip((String, String) c) {
    final r = _find(_event, c.$1, _lang);
    return ChoiceChip(
      key: ValueKey('nt-channel-${c.$1}'),
      selected: c.$1 == _channel,
      onSelected: _busy ? null : (_) => _go(channel: c.$1),
      label: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(c.$2),
        if (r != null) ...[
          SizedBox(width: 6.w),
          Tooltip(
            message: r['is_active'] == false ? 'Saved, switched off' : 'Saved and on',
            child: Icon(r['is_active'] == false ? Icons.circle_outlined : Icons.circle,
                size: 9, color: r['is_active'] == false ? AppColors.ink3 : AppColors.success),
          ),
        ],
      ]),
    );
  }

  String get _channelNote => switch (_channel) {
        'SMS' => 'The text must match the one registered on DLT word for word, with a {field} where DLT has {#var#}.',
        'WHATSAPP' => 'The text must match the template approved for WhatsApp (Utility), with a {field} where it has {{1}}, {{2}} ...',
        'PUSH' => 'Shown as the app\'s notification.',
        _ => 'Sent as the text of the email.',
      };

  Widget _editor() {
    final a = _alert;
    final ch = _channelName(_channel);
    final text = _body.text;
    final preview = trPreview(text.trim(), a);
    final unknown = trUnknownFields(text, a);
    final open = trOpenBrace(text);
    final saved = _current != null;
    final size = trSmsSize(preview);
    final count = _channel == 'SMS' && preview.isNotEmpty
        ? '${size.chars} characters · ${size.parts} SMS${size.unicode ? ' (Unicode)' : ''} with the sample values'
        : '${text.trim().length} of $kTrTemplateMax characters';
    final suggested = _lang == 'en' && text != a.suggested;
    final canSave = !_busy && text.trim().isNotEmpty && (!saved || _dirty);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(AppUI.cardPad),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppUI.cardHeader(
              icon: 'message-text',
              title: a.label,
              subtitle: '${a.when}. To ${a.toOffice ? 'the school office' : 'the parents'}.',
            ),
            SizedBox(height: 16.h),
            Wrap(spacing: 8.w, runSpacing: 6.h, children: [for (final c in kTrChannels) _channelChip(c)]),
            SizedBox(height: 14.h),
            Row(children: [
              Switch(
                key: const ValueKey('nt-active'),
                value: _active,
                onChanged: _busy ? null : (v) => setState(() => _active = v),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  _active ? 'On: this alert goes by $ch in ${_languageName(_lang)}' : 'Off: no $ch goes for this alert in ${_languageName(_lang)}',
                  style: AppUI.body,
                ),
              ),
              if (!saved) AppUI.chip('Not saved', AppStatus.warning),
            ]),
            SizedBox(height: 14.h),
            if (_channel == 'SMS') ...[
              AppUI.fieldLabel('DLT Template ID', required: _active),
              TextField(
                key: const ValueKey('nt-dlt'),
                controller: _dlt,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')), LengthLimitingTextInputFormatter(30)],
                style: AppUI.fieldText(context),
                decoration: AppUI.field(context, 'The number DLT gave this text, e.g. 1207161234567890123', filled: _dlt.text.isNotEmpty),
              ),
              SizedBox(height: 14.h),
            ],
            AppUI.fieldLabel('Message Text', required: true),
            TextField(
              key: const ValueKey('nt-body'),
              controller: _body,
              focusNode: _bodyFocus,
              enabled: !_busy,
              minLines: 4,
              maxLines: 8,
              inputFormatters: [LengthLimitingTextInputFormatter(kTrTemplateMax)],
              style: AppUI.fieldText(context).copyWith(height: 1.4),
              decoration: AppUI.field(context, _lang == 'en' ? 'Type the message' : 'Type the message in ${_languageName(_lang)}',
                  filled: text.isNotEmpty),
            ),
            SizedBox(height: 6.h),
            Text(count, key: const ValueKey('nt-count'), style: AppUI.muted),
            if (unknown.isNotEmpty || open) ...[
              SizedBox(height: 6.h),
              Text(
                open
                    ? 'A { or } is not closed. A field is written like {${a.fields.first}}.'
                    : '${unknown.join(', ')} ${unknown.length == 1 ? 'is not a field' : 'are not fields'} of this alert. Use the fields below.',
                key: const ValueKey('nt-field-warning'),
                style: AppUI.muted.copyWith(color: AppColors.error, fontWeight: FontWeight.w700),
              ),
            ],
            SizedBox(height: 16.h),
            AppUI.sectionLabel('Insert a field'),
            Wrap(spacing: 8.w, runSpacing: 6.h, children: [
              for (final f in a.fields)
                Tooltip(
                  message: '${kTrAlertFields[f]?.$1 ?? f}, e.g. ${kTrAlertFields[f]?.$2 ?? ''}',
                  child: ActionChip(
                    key: ValueKey('nt-field-$f'),
                    label: Text('{$f}', style: AppUI.mono),
                    onPressed: _busy ? null : () => _insert(f),
                  ),
                ),
            ]),
            SizedBox(height: 16.h),
            AppUI.sectionLabel('Preview'),
            Container(
              key: const ValueKey('nt-preview'),
              padding: EdgeInsets.all(14.w),
              decoration: BoxDecoration(
                color: AppColors.primaryTint,
                border: Border.all(color: AppColors.primaryLine),
                borderRadius: BorderRadius.circular(AppUI.controlRadius),
              ),
              child: Text(preview.isEmpty ? 'The message shows here as it will be read.' : preview,
                  style: preview.isEmpty ? AppUI.muted : AppUI.body.copyWith(height: 1.45)),
            ),
            SizedBox(height: 8.h),
            Text(_channelNote, style: AppUI.muted),
            if (_error != null) ...[
              SizedBox(height: 12.h),
              Container(
                key: const ValueKey('nt-error'),
                padding: EdgeInsets.all(12.w),
                decoration: BoxDecoration(color: AppColors.errorBg, borderRadius: BorderRadius.circular(AppUI.controlRadius)),
                child: Text(_error!, style: AppUI.body.copyWith(color: AppColors.errorInk)),
              ),
            ],
          ]),
        ),
      ),
      AppFormFooter(
        note: saved ? null : 'This text is not saved yet.',
        actions: [
          if (saved)
            OutlinedButton.icon(
              key: const ValueKey('nt-delete'),
              onPressed: _busy ? null : _delete,
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.error, side: const BorderSide(color: AppColors.error)),
              icon: AppIcon('trash', size: AppBtn.iconSize(context), color: AppColors.error),
              label: Text(_deleting ? 'Deleting...' : AppText.delete),
            ),
          if (suggested)
            OutlinedButton(
              key: const ValueKey('nt-suggested'),
              onPressed: _busy ? null : () => _body.text = a.suggested,
              style: AppUI.secondary(context),
              child: const Text('Use Suggested Text'),
            ),
          if (_dirty)
            OutlinedButton(
              key: const ValueKey('nt-undo'),
              onPressed: _busy ? null : () => setState(_fill),
              style: AppUI.secondary(context),
              child: const Text('Undo'),
            ),
          ElevatedButton(
            key: const ValueKey('nt-save'),
            onPressed: canSave ? _save : null,
            style: AppUI.primary(context),
            child: Text(_saving ? 'Saving...' : AppText.save),
          ),
        ],
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const AppLoading();
    if (_loadError != null) {
      return AppUI.empty(
        title: 'Could not open Notification Templates',
        why: _loadError,
        icon: 'info-circle',
        action: OutlinedButton(onPressed: _load, style: AppUI.secondary(context), child: const Text('Retry')),
      );
    }
    final inLanguage = _rows.where((r) => r['language_code'] == _lang).length;
    return AppMasterDetail(
      listTitle: 'Notification Templates',
      listIcon: 'notification-bing',
      listSubtitle: 'The text of each transport alert, by channel and language.',
      filters: [_languagePick()],
      list: ListView(children: [for (final a in kTrAlerts) _alertRow(a)]),
      footer: Text('$inLanguage text${inLanguage == 1 ? '' : 's'} saved in ${_languageName(_lang)}', style: AppUI.muted),
      detail: _editor(),
      showDetail: _picked,
      onBack: () async {
        if (await _discardOk() && mounted) {
          setState(() {
            _fill();
            _picked = false;
          });
        }
      },
    );
  }
}
