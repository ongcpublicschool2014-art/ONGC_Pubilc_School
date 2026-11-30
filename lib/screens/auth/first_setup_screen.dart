import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../utils/app_routes.dart';
import '../../utils/app_theme.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/peacock_backdrop.dart';
import 'register_screen.dart';

/// The FIRST LAUNCH on a new database (no office account yet), in one place
/// (user, 2026-11-25: "some school doesn't have trust and its not easy for
/// user point of view"). The user chose:
///   * ask first: a single school, or a trust with several schools;
///   * a single school is asked no trust (the school's name stands for it);
///   * the Super Admin login is asked for both (the "one login" for a single
///     school was withdrawn the same day: "where u asking superadmin
///     credientials for single institution");
///   * the licence code typed in the school's details also activates this PC
///     (no separate PC code on the first PC);
///   * no mobile OTP at setup.
/// Then the school's own steps (RegisterScreen in first-setup mode); one call,
/// setup_first_school (setup part 93), makes everything, and Sign In follows.
/// Replaces the Super Admin screen (Trust Name + OTP) and the PC code on the
/// first PC.
class FirstSetupScreen extends StatefulWidget {
  const FirstSetupScreen({super.key});

  @override
  State<FirstSetupScreen> createState() => _FirstSetupScreenState();
}

class _FirstSetupScreenState extends State<FirstSetupScreen> {
  /// 'SCHOOL' / 'TRUST'; null = not chosen yet.
  String? _mode;

  /// False = the choice; true = the school's own steps.
  bool _details = false;

  final _trustName = TextEditingController();
  final _officeName = TextEditingController();
  final _officeEmail = TextEditingController();
  final _officeMobile = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    for (final c in [_trustName, _officeName, _officeEmail, _officeMobile, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The trust name (a trust) and the Super Admin login (both) are complete;
  /// the server checks the same.
  String? _problem() {
    if (_mode == 'TRUST' && _trustName.text.trim().isEmpty) return 'Enter the trust name.';
    if (_officeName.text.trim().isEmpty) return 'Enter the Super Admin username.';
    if (_officeMobile.text.trim().length != 10) return 'Enter the Super Admin\'s 10-digit mobile number.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_officeEmail.text.trim())) return 'Enter a valid Super Admin email address.';
    if (_password.text.trim().length < 6) return 'The password needs at least 6 characters.';
    if (_password.text != _confirm.text) return 'The passwords do not match.';
    return null;
  }

  void _continue() {
    if (_mode == null) return;
    final problem = _problem();
    setState(() {
      _error = problem;
      if (problem == null) _details = true;
    });
  }

  FirstSetupInfo get _info => FirstSetupInfo(
        mode: _mode ?? 'SCHOOL',
        trustName: _mode == 'TRUST' ? _trustName.text.trim() : null,
        office: {
          'name': _officeName.text.trim(),
          'email': _officeEmail.text.trim(),
          'mobile': _officeMobile.text.trim(),
          'password': _password.text,
        },
      );

  /// Set up: on to Sign In, saying how to sign in.
  void _done() {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pushReplacementNamed(context, AppRoutes.welcome);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      backgroundColor: AppColors.success,
      content: Text(_mode == 'TRUST'
          ? 'The trust and its first school are set up. Sign in on Super Admin with its username and password.'
          : 'Your school is set up. Sign in on Super Admin with its username and password, or on Institution with the Admin login.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_details) {
      // the same painting as the choice and sign-in, washed more under the forms
      return Scaffold(
        backgroundColor: AppColors.loginBg,
        body: Stack(fit: StackFit.expand, children: [
          const SchoolPainting(wash: 0.86),
          SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(24.w, 14.h, 24.w, 0),
              child: Row(children: [
                OutlinedButton.icon(
                  key: const ValueKey('first-setup-back'),
                  style: AppUI.secondary(context),
                  onPressed: () => setState(() => _details = false),
                  icon: const AppIcon.linear('Chevron Left', size: 16),
                  label: const Text('Back'),
                ),
                SizedBox(width: 14.w),
                Expanded(
                  child: Text('Set Up FIT School', style: AppUI.cardTitle, overflow: TextOverflow.ellipsis),
                ),
                AppUI.chip(_mode == 'TRUST' ? 'Trust: ${_trustName.text.trim()}' : 'Single school', AppStatus.info),
              ]),
            ),
            Expanded(child: RegisterScreen(firstSetup: _info, onRegistered: _done)),
          ]),
          ),
        ]),
      );
    }
    return PeacockBackdrop(
      child: PeacockCard(
        width: 680.w,
        icon: Icons.school_rounded,
        title: 'Set Up FIT School',
        subtitle: 'A one-time setup for this database. Your licence code also activates this PC.',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: 4.h),
            Text('Who is FIT School for?', style: AppUI.label),
            SizedBox(height: 10.h),
            _choice('SCHOOL', Icons.school_outlined, 'A single school', 'One school: a Super Admin login, and the school\'s Admin login.'),
            SizedBox(height: 10.h),
            _choice('TRUST', Icons.account_balance_outlined, 'A trust with several schools',
                'A Super Admin login for the trust office, and a login for each school.'),
            // the Super Admin login is asked for both (user, 2026-11-25: "where u
            // asking superadmin credientials for single institution")
            if (_mode != null) ...[
              SizedBox(height: 16.h),
              if (_mode == 'TRUST') ...[
                Text('The trust', style: AppUI.label),
                SizedBox(height: 10.h),
                _field(_trustName, 'Trust Name *', Icons.account_balance_outlined, key: 'first-setup-trust'),
                SizedBox(height: 16.h),
              ],
              Text('The Super Admin login', style: AppUI.label),
              SizedBox(height: 2.h),
              Text(
                  _mode == 'TRUST'
                      ? 'The trust office signs in with it on the Super Admin tab, to add and manage the schools.'
                      : 'Signs in on the Super Admin tab, to manage the school (and add more schools later).',
                  style: AppUI.muted.copyWith(fontSize: 12.5.sp)),
              SizedBox(height: 10.h),
              Row(children: [
                Expanded(child: _field(_officeName, 'Super Admin Username *', Icons.person_outline, key: 'first-setup-office-name')),
                SizedBox(width: 10.w),
                Expanded(
                  child: _field(_officeMobile, 'Mobile Number *', Icons.phone_outlined,
                      key: 'first-setup-office-mobile', digits: 10, keyboard: TextInputType.phone),
                ),
              ]),
              SizedBox(height: 10.h),
              _field(_officeEmail, 'Email *', Icons.mail_outline, key: 'first-setup-office-email', keyboard: TextInputType.emailAddress),
              SizedBox(height: 10.h),
              Row(children: [
                Expanded(child: _field(_password, 'Password *', Icons.lock_outline, key: 'first-setup-password', secret: true)),
                SizedBox(width: 10.w),
                Expanded(child: _field(_confirm, 'Confirm Password *', Icons.lock_outline, key: 'first-setup-confirm', secret: true)),
              ]),
            ],
            if (_error != null) ...[
              SizedBox(height: 12.h),
              Container(
                key: const ValueKey('first-setup-error'),
                padding: EdgeInsets.all(10.w),
                decoration: BoxDecoration(
                  color: AppColors.errorBg,
                  borderRadius: BorderRadius.circular(AppUI.controlRadius),
                  border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
                ),
                child: Text(_error!, style: AppUI.body.copyWith(color: AppColors.error, fontSize: 13.sp)),
              ),
            ],
            SizedBox(height: 18.h),
            ElevatedButton(
              key: const ValueKey('first-setup-continue'),
              style: AppUI.primary(context),
              onPressed: _mode == null ? null : _continue,
              child: const Text('Continue'),
            ),
            SizedBox(height: 8.h),
            Text(
              'Next: the school\'s details, its licence code, the academic year and the Admin login.',
              textAlign: TextAlign.center,
              style: AppUI.muted.copyWith(fontSize: 12.sp),
            ),
          ],
        ),
      ),
    );
  }

  /// One of the two choices, as a card.
  Widget _choice(String mode, IconData icon, String title, String detail) {
    final on = _mode == mode;
    return InkWell(
      key: ValueKey('first-setup-$mode'),
      borderRadius: BorderRadius.circular(AppUI.controlRadius),
      onTap: () => setState(() {
        _mode = mode;
        _error = null;
      }),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
        decoration: BoxDecoration(
          color: on ? AppColors.primaryTint : AppColors.card,
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          border: Border.all(color: on ? AppColors.primary : AppColors.line, width: on ? 1.6 : 1),
        ),
        child: Row(children: [
          Icon(icon, color: on ? AppColors.primary : AppColors.ink3, size: 26),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppUI.label.copyWith(fontSize: 14.sp, color: on ? AppColors.primaryText : AppColors.ink)),
              SizedBox(height: 2.h),
              Text(detail, style: AppUI.muted.copyWith(fontSize: 12.5.sp)),
            ]),
          ),
          Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? AppColors.primary : AppColors.ink3),
        ]),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, IconData icon,
      {required String key, TextInputType? keyboard, bool secret = false, int? digits}) {
    return TextField(
      key: ValueKey(key),
      controller: c,
      keyboardType: keyboard,
      obscureText: secret && _obscure,
      inputFormatters: digits == null ? null : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
      onChanged: (_) => setState(() {}),
      style: AppUI.fieldText(context),
      decoration: AppUI.field(context, '', label: label, filled: c.text.trim().isNotEmpty).copyWith(
        prefixIcon: Padding(padding: const EdgeInsets.only(left: 12, right: 8), child: Icon(icon)),
        suffixIcon: secret
            ? IconButton(
                icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              )
            : null,
      ),
    );
  }
}
