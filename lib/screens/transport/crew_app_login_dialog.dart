import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../services/transport_service.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_ui.dart';
import 'transport_master_panel.dart';

/// Crew App Login (Transport Staff, a row's phone button): the password a
/// driver or attender signs in to the FIT Transport Crew app with, and the
/// phones they have signed in on (transport_33, tr_staff_app_*).
///
/// The office sets a starting password and, by default, asks the crew member
/// to choose their own after signing in. A lost or replaced phone is removed
/// here: its sessions end at once and it cannot sign in until allowed again.
/// The login is the staff member's mobile number, so it must be unique.
class CrewAppLoginDialog extends StatefulWidget {
  final Map<String, dynamic> staff;
  final Future<Map<String, dynamic>> Function(int staffId)? load;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> row)? setPassword;
  final Future<Map<String, dynamic>> Function(int appDeviceId, bool active)? setDevice;

  const CrewAppLoginDialog({super.key, required this.staff, this.load, this.setPassword, this.setDevice});

  @override
  State<CrewAppLoginDialog> createState() => _CrewAppLoginDialogState();
}

/// Opens [CrewAppLoginDialog] for a Transport Staff row.
Future<void> showCrewAppLoginDialog(BuildContext context, Map<String, dynamic> staff) =>
    showDialog<void>(context: context, builder: (_) => CrewAppLoginDialog(staff: staff));

class _CrewAppLoginDialogState extends State<CrewAppLoginDialog> {
  final _password = TextEditingController();
  Map<String, dynamic>? _access;
  String? _error;
  bool _loading = true, _saving = false, _show = false, _mustChange = true, _signOut = false;

  int get _staffId => trId(widget.staff['staff_id'])!;
  bool get _hasPassword => _access?['has_password'] == true;
  List<Map<String, dynamic>> get _devices =>
      [for (final d in (_access?['devices'] as List? ?? const [])) Map<String, dynamic>.from(d as Map)];
  List<String> get _sameMobile => [for (final n in (_access?['same_mobile'] as List? ?? const [])) '$n'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() call, {String? done}) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final a = await call();
      if (!mounted) return;
      setState(() {
        _access = a;
        _saving = false;
        _loading = false;
      });
      if (done != null) {
        _password.clear();
        trSnack(context, done, AppColors.success);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _saving = false;
        _loading = false;
      });
    }
  }

  Future<void> _load() => _run(() => (widget.load ?? TransportService.staffAppAccess)(_staffId));

  void _setPassword() {
    final pw = _password.text;
    if (pw.length < 6) {
      setState(() => _error = 'The app password needs 6 to 64 letters or digits.');
      return;
    }
    final name = trText(widget.staff['full_name']);
    _run(
      () => (widget.setPassword ?? TransportService.staffAppPasswordSet)(
          {'staff_id': _staffId, 'password': pw, 'must_change': _mustChange, 'sign_out': _signOut}),
      done: _hasPassword ? 'Password reset for $name.' : 'Password set for $name. They can sign in to the crew app now.',
    );
  }

  void _device(Map<String, dynamic> d, bool active) => _run(
        () => (widget.setDevice ?? TransportService.staffAppDeviceSet)(trId(d['app_device_id'])!, active),
        done: active ? 'The phone may sign in again.' : 'The phone was removed and signed out.',
      );

  /// dd-MM-yyyy h:mm AM, in local time.
  static String _when(dynamic iso) {
    final p = DateTime.tryParse('${iso ?? ''}');
    if (p == null) return '-';
    final t = p.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${two(t.day)}-${two(t.month)}-${t.year} $h:${two(t.minute)} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  Widget _status() {
    final a = _access!;
    final chips = <Widget>[
      _hasPassword ? AppUI.chip('Password set', AppStatus.success) : AppUI.chip('No password', AppStatus.warning),
      if (_hasPassword && a['must_change'] == true) AppUI.chip('Will choose their own', AppStatus.info),
      if (a['locked_until'] != null) AppUI.chip('Locked till ${_when(a['locked_until'])}', AppStatus.danger),
    ];
    return Column(key: const ValueKey('cal-status'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8.w, runSpacing: 6.h, children: chips),
      SizedBox(height: 6.h),
      Text(
        a['last_login_at'] == null ? 'Not signed in to the crew app yet.' : 'Last signed in ${_when(a['last_login_at'])}.',
        style: AppUI.muted,
      ),
      if (_sameMobile.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: 6.h),
          child: Text(
            key: const ValueKey('cal-same-mobile'),
            'The same mobile number is on ${_sameMobile.join(', ')}. Each person needs their own number to sign in.',
            style: AppUI.muted.copyWith(color: AppColors.error),
          ),
        ),
    ]);
  }

  Widget _passwordForm() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_hasPassword ? 'Reset the password' : 'Set a password', style: AppUI.label),
        SizedBox(height: 6.h),
        TextField(
          key: const ValueKey('cal-password'),
          controller: _password,
          obscureText: !_show,
          maxLength: 64,
          enabled: !_saving,
          decoration: InputDecoration(
            hintText: '6 or more letters or digits',
            counterText: '',
            suffixIcon: IconButton(
              tooltip: _show ? 'Hide' : 'Show',
              icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
          onSubmitted: (_) => _setPassword(),
        ),
        CheckboxListTile(
          key: const ValueKey('cal-must-change'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: _mustChange,
          onChanged: _saving ? null : (v) => setState(() => _mustChange = v ?? true),
          title: Text('Ask them to choose their own password after signing in', style: AppUI.body),
        ),
        if (_hasPassword)
          CheckboxListTile(
            key: const ValueKey('cal-sign-out'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _signOut,
            onChanged: _saving ? null : (v) => setState(() => _signOut = v ?? false),
            title: Text('Sign out their phones now', style: AppUI.body),
          ),
      ]);

  Widget _deviceRow(Map<String, dynamic> d) {
    final id = trId(d['app_device_id']);
    final active = d['is_active'] == true;
    final model = [trText(d['model']), trText(d['platform'])].where((s) => s.isNotEmpty).join(' · ');
    final version = trText(d['app_version']);
    return Container(
      key: ValueKey('cal-device-$id'),
      padding: EdgeInsets.symmetric(vertical: 8.h),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border.withValues(alpha: 0.6)))),
      child: Row(children: [
        Icon(Icons.phone_android, size: 20, color: active ? AppColors.primary : AppColors.ink3),
        SizedBox(width: 10.w),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(model.isEmpty ? 'Phone' : model, style: AppUI.cell),
            Text(
              '${version.isEmpty ? '' : 'App $version · '}last seen ${_when(d['last_seen_at'])}'
              '${active ? '' : ' · removed ${_when(d['revoked_at'])}'}',
              style: AppUI.muted,
            ),
          ]),
        ),
        AppUI.chip(active ? 'Allowed' : 'Removed', active ? AppStatus.success : AppStatus.neutral),
        SizedBox(width: 8.w),
        TextButton(
          key: ValueKey('cal-device-${active ? 'remove' : 'allow'}-$id'),
          onPressed: _saving ? null : () => _device(d, !active),
          child: Text(active ? 'Remove' : 'Allow again'),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = trText(widget.staff['full_name']);
    final mobile = trText(widget.staff['mobile']);
    return Dialog(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppUI.cardRadius)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(AppUI.cardPad, AppUI.cardPad, AppUI.cardPad, 12.h),
            child: AppUI.cardHeader(
              icon: 'mobile',
              title: 'Crew App Login: $name',
              subtitle: 'Signs in to FIT Transport Crew with mobile $mobile',
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: AppUI.cardPad),
              child: _loading
                  ? Padding(padding: EdgeInsets.all(24.h), child: const Center(child: CircularProgressIndicator()))
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (_access != null) ...[_status(), SizedBox(height: 16.h), _passwordForm(), SizedBox(height: 14.h)],
                      if (_access != null) ...[
                        Text('Phones', style: AppUI.label),
                        SizedBox(height: 4.h),
                        if (_devices.isEmpty)
                          Text('No phone has signed in yet.', style: AppUI.muted)
                        else
                          for (final d in _devices) _deviceRow(d),
                      ],
                      if (_error != null)
                        Padding(
                          padding: EdgeInsets.only(top: 10.h),
                          child: Text(_error!, key: const ValueKey('cal-error'), style: AppUI.muted.copyWith(color: AppColors.error)),
                        ),
                      SizedBox(height: 12.h),
                    ]),
            ),
          ),
          AppFormFooter(
            onCancel: _saving ? null : () => Navigator.pop(context),
            cancelLabel: 'Close',
            actions: [
              ElevatedButton(
                key: const ValueKey('cal-set'),
                onPressed: _saving || _loading || _access == null ? null : _setPassword,
                style: AppUI.primary(context),
                child: Text(_saving ? 'Saving...' : (_hasPassword ? 'Reset Password' : 'Set Password')),
              ),
            ],
          ),
        ]),
      ),
    );
  }
}
