import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:file_picker/file_picker.dart';
import 'package:animate_do/animate_do.dart';
import '../../services/pc_code_file.dart';
import '../../widgets/ask_office_dialog.dart';
import '../../config/device_code_key.dart';
import '../../services/device_service.dart';
import '../../services/supabase_service.dart';
import '../../utils/app_routes.dart';
import '../../utils/app_theme.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/peacock_backdrop.dart';
import '../../widgets/app_dropdown_field.dart';

/// First-launch gate. Two tabs:
///   1. Enter Code  — user types the code emailed by the office.
///   2. Request Code — fills a form; the Edge Function validates the
///      username, generates a code and emails it to the office.
class DeviceActivationScreen extends StatefulWidget {
  const DeviceActivationScreen({super.key});

  @override
  State<DeviceActivationScreen> createState() => _DeviceActivationScreenState();
}

// Sentinel dropdown value for the trust (office / super-admin) device.
const int _kTrustSentinel = -1;

class _DeviceActivationScreenState extends State<DeviceActivationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  final _codeController = TextEditingController();
  bool _activating = false;
  String? _activateError;

  final _usernameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _emailController = TextEditingController();
  List<Map<String, dynamic>> _institutions = [];
  int? _selectedInsId;
  bool _loadingInstitutions = true;
  final String _trustName = 'Super Admin';
  bool _requesting = false;
  String? _requestError;
  bool _requestSent = false;

  String? _deviceId;
  String? _machineName;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadDeviceInfo();
    _loadInstitutions();
  }

  Future<void> _loadDeviceInfo() async {
    final id = await DeviceService.getDeviceId();
    final name = await DeviceService.getMachineName();
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _machineName = name;
    });
  }

  Future<void> _loadInstitutions() async {
    try {
      final list = await SupabaseService.getInstitutionNames();
      if (!mounted) return;
      setState(() {
        _institutions = list;
        _loadingInstitutions = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingInstitutions = false);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _codeController.dispose();
    _usernameController.dispose();
    _mobileController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  /// Import the activation code from the file the office sends (the
  /// attached .json, or the email saved as a file); see
  /// [activationCodeFromFile]. Fills the code in and activates.
  Future<void> _importCode() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'txt', 'dat'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      String content;
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (file.path != null) {
        content = await File(file.path!).readAsString();
      } else {
        setState(() => _activateError = 'Could not read the selected file');
        return;
      }

      final code = await activationCodeFromFile(content, DeviceCodeKey.base64Key);
      if (!mounted) return;
      if (code == null) {
        setState(() => _activateError = 'No activation code found in the file');
        return;
      }
      _codeController.text = code;
      await _activate();
    } catch (e) {
      if (!mounted) return;
      setState(() => _activateError =
          'This is not an activation file. Choose the file the office sent you.');
    }
  }

  Future<void> _activate() async {
    final code = _codeController.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _activateError = 'Enter the activation code');
      return;
    }
    setState(() {
      _activating = true;
      _activateError = null;
    });
    final result = await DeviceService.activate(code);
    if (!mounted) return;
    if (result.ok) {
      Navigator.pushReplacementNamed(context, AppRoutes.welcome);
    } else {
      setState(() {
        _activating = false;
        _activateError = result.error ?? 'Activation failed. Check the code and try again.';
      });
    }
  }

  Future<void> _requestCode() async {
    if (_selectedInsId == null) {
      setState(() => _requestError = 'Pick your institution or trust');
      return;
    }
    if (_usernameController.text.trim().isEmpty) {
      setState(() => _requestError = 'Username is required');
      return;
    }
    if (_mobileController.text.replaceAll(RegExp(r'\D'), '').length < 10) {
      setState(() => _requestError = 'Enter a valid 10-digit mobile number');
      return;
    }
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _requestError = 'Enter a valid email address');
      return;
    }
    setState(() {
      _requesting = true;
      _requestError = null;
    });
    try {
      final isTrust = _selectedInsId == _kTrustSentinel;
      final insName = isTrust
          ? _trustName
          : _institutions.firstWhere(
              (i) => i['ins_id'] == _selectedInsId,
              orElse: () => const {'insname': null},
            )['insname'] as String?;
      final resp = await SupabaseService.client.functions.invoke(
        'request-device-code',
        body: {
          'insId': isTrust ? null : _selectedInsId,
          'insName': insName,
          'username': _usernameController.text.trim(),
          'mobile': _mobileController.text.trim(),
          'email': _emailController.text.trim(),
          'machineName': _machineName ?? '',
          'deviceId': _deviceId ?? '',
        },
      );
      if (!mounted) return;
      if (resp.status >= 400) {
        // the server could not send it (no email key on a new school's
        // project ...): the school's own email does it instead
        setState(() => _requesting = false);
        await _askOfficeByEmail();
        return;
      }
      setState(() {
        _requesting = false;
        _requestSent = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _requesting = false);
      // Whatever stopped it (no function or no email key on a new school's
      // server, no connection ...), the school's own email can still send it
      // (2026-12-01: "anyways more simple" -- so no email key is needed)
      await _askOfficeByEmail();
    }
  }

  /// The PC's details for the FIT School office, ready to email or copy.
  Future<void> _askOfficeByEmail() async {
    final isTrust = _selectedInsId == _kTrustSentinel;
    final insName = isTrust
        ? _trustName
        : _institutions.firstWhere((i) => i['ins_id'] == _selectedInsId, orElse: () => const {'insname': null})['insname'] as String?;
    await showAskOfficeDialog(
      context,
      title: 'Ask FIT School for a PC code',
      intro: 'Please send a code to activate this PC for FIT School:',
      subject: 'PC code for ${insName ?? 'FIT School'}',
      keyPrefix: 'device-ask',
      lines: [
        'School: ${insName ?? '-'}',
        'Username: ${_usernameController.text.trim()}',
        'Mobile: ${_mobileController.text.trim()}',
        'Email: ${_emailController.text.trim()}',
        'PC name: ${_machineName ?? '-'}',
        'Device ID: ${_deviceId ?? '-'}',
      ],
    );
  }

  /// Field label rendered above each input (the kit label; a trailing
  /// " *" becomes the kit's required marker).
  Widget _fieldLabel(String text) => text.endsWith(' *')
      ? AppUI.fieldLabel(text.substring(0, text.length - 2), required: true)
      : AppUI.fieldLabel(text);

  /// The kit input decoration with a leading AppIcon.
  InputDecoration _inputDecoration(String hint, String iconName,
          {bool filled = false}) =>
      AppUI.field(context, hint, filled: filled, leadingIcon: iconName);

  /// Text style for a field's value (the kit field text).
  TextStyle _valueStyle(bool filled) => AppUI.fieldText(context);

  @override
  Widget build(BuildContext context) {
    // The sign-in screen's Peacock background and card (peacock_backdrop.dart).
    return PeacockBackdrop(
      child: FadeInUp(
        duration: const Duration(milliseconds: 350),
        child: PeacockCard(
          width: 720.w,
          icon: Icons.verified_user_rounded,
          title: 'Activate This PC',
          subtitle: 'Each PC is activated once by the office before it can sign in.',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TabBar(
                      controller: _tabController,
                      dividerColor: AppColors.divider,
                      tabs: const [
                        Tab(text: 'Request Code'),
                        Tab(text: 'Enter Code'),
                      ],
                    ),
                    SizedBox(height: 12.h),
                    SizedBox(
                      height: 400.h,
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _buildRequestCodeTab(),
                          _buildEnterCodeTab()
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildEnterCodeTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 8.h),
          FadeInDown(
            child: Text(
              'Import the PC code file (.json) the office sent you, or type the code.',
              textAlign: TextAlign.center,
              style: AppUI.muted,
            ),
          ),
          SizedBox(height: 14.h),
          FadeInDown(
            delay: const Duration(milliseconds: 100),
            child: OutlinedButton.icon(
              onPressed: _activating ? null : _importCode,
              style: AppUI.secondary(context),
              icon: AppIcon.linear('document-upload',
                  size: 18, color: AppColors.primary),
              label: const Text('Import Code File'),
            ),
          ),
          SizedBox(height: 14.h),
          FadeInDown(
            delay: const Duration(milliseconds: 150),
            child: Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10.w),
                  child: Text('or enter manually', style: AppUI.muted),
                ),
                const Expanded(child: Divider()),
              ],
            ),
          ),
          SizedBox(height: 14.h),
          FadeInDown(
            delay: const Duration(milliseconds: 200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _fieldLabel('Activation Code'),
                TextField(
                  controller: _codeController,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => setState(() {}),
                  // The code itself stays monospace so every character lines up.
                  style: AppUI.fieldText(context).copyWith(
                      fontFamily: 'monospace',
                      fontSize: 18.sp,
                      letterSpacing: 2),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-]')),
                    LengthLimitingTextInputFormatter(19),
                  ],
                  decoration: _inputDecoration(
                          'XXXX-XXXX-XXXX-XXXX', 'key',
                          filled: _codeController.text.trim().isNotEmpty)
                      .copyWith(hintStyle: const TextStyle(fontFamily: 'monospace', color: AppColors.textLight)),
                  onSubmitted: (_) => _activate(),
                ),
              ],
            ),
          ),
          if (_activateError != null) ...[
            SizedBox(height: 12.h),
            _errorBox(_activateError!),
          ],
          SizedBox(height: 18.h),
          FadeInDown(
            delay: const Duration(milliseconds: 300),
            child: Center(
              child: SizedBox(
                height: AppUI.controlHeight(context),
                child: ElevatedButton(
                  onPressed: _activating ? null : _activate,
                  style: AppUI.primary(context).copyWith(
                    padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 40)),
                  ),
                  child: _activating
                      ? SizedBox(
                          height: 20.h,
                          width: 20.h,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Text('Activate'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestCodeTab() {
    if (_loadingInstitutions) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_requestSent) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(16.w),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.mark_email_read_rounded, size: 56.sp, color: AppColors.success),
              SizedBox(height: 16.h),
              Text('Request sent', style: AppUI.cardTitle),
              SizedBox(height: 8.h),
              Text(
                'The office will send you a PC code file (.json) shortly. When it arrives, save it, open the Enter Code tab and press Import Code File.',
                textAlign: TextAlign.center,
                style: AppUI.muted,
              ),
              SizedBox(height: 16.h),
              TextButton.icon(
                onPressed: () => _tabController.animateTo(1),
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Go to Enter Code'),
              ),
            ],
          ),
        ),
      );
    }
    final institutionField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel('Institution / Trust'),
        AppDropdownField<int>(
          value: _selectedInsId,
          isExpanded: true,
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          // Match the text size of the other input fields.
          style: AppUI.fieldText(context),
          decoration: _inputDecoration(
            'Select your institution or trust',
            'teacher',
            filled: _selectedInsId != null,
          ),
          icon: const Icon(Icons.arrow_drop_down, color: AppColors.textLight),
          items: [
            DropdownMenuItem<int>(
              value: _kTrustSentinel,
              child: Text('★ $_trustName',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textPrimary)),
            ),
            ..._institutions.map<DropdownMenuItem<int>>(
              (i) => DropdownMenuItem<int>(
                value: i['ins_id'] as int,
                child: Text(i['insname']?.toString() ?? '—',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textPrimary)),
              ),
            ),
          ],
          onChanged: (v) => setState(() => _selectedInsId = v),
        ),
      ],
    );

    final usernameField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel('Username *'),
        TextField(
          controller: _usernameController,
          onChanged: (_) => setState(() {}),
          style: _valueStyle(_usernameController.text.trim().isNotEmpty),
          decoration: _inputDecoration('Enter your username or email', 'user',
              filled: _usernameController.text.trim().isNotEmpty),
        ),
      ],
    );

    final mobileField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel('Mobile Number *'),
        TextField(
          controller: _mobileController,
          keyboardType: TextInputType.phone,
          onChanged: (_) => setState(() {}),
          style: _valueStyle(_mobileController.text.trim().isNotEmpty),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(10),
          ],
          decoration: _inputDecoration('10-digit mobile number', 'call',
              filled: _mobileController.text.trim().isNotEmpty),
        ),
      ],
    );

    final emailField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel('Email *'),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          onChanged: (_) => setState(() {}),
          style: _valueStyle(_emailController.text.trim().isNotEmpty),
          decoration: _inputDecoration('name@example.com', 'sms',
              filled: _emailController.text.trim().isNotEmpty),
        ),
      ],
    );

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 8.h),
          FadeInDown(
            child: Text(
              'Fill the form and we will email a fresh code to the office. They will forward it to you.',
              style: AppUI.muted,
            ),
          ),
          SizedBox(height: 16.h),
          // Two fields per row.
          FadeInDown(
            delay: const Duration(milliseconds: 100),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: institutionField),
                SizedBox(width: 18.w),
                Expanded(child: usernameField),
              ],
            ),
          ),
          SizedBox(height: 16.h),
          FadeInDown(
            delay: const Duration(milliseconds: 200),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: mobileField),
                SizedBox(width: 18.w),
                Expanded(child: emailField),
              ],
            ),
          ),
          if (_requestError != null) ...[
            SizedBox(height: 12.h),
            _errorBox(_requestError!),
          ],
          SizedBox(height: 18.h),
          FadeInDown(
            delay: const Duration(milliseconds: 300),
            child: Center(
              child: SizedBox(
                height: AppUI.controlHeight(context),
                child: ElevatedButton.icon(
                onPressed: _requesting ? null : _requestCode,
                style: AppUI.primary(context).copyWith(
                  padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 32)),
                ),
                icon: _requesting
                    ? SizedBox(
                        height: 18.h,
                        width: 18.h,
                        child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white)))
                    : Icon(Icons.send_rounded, size: 18.sp),
                label: const Text('Request Activation Code'),
              ),
              ),
            ),
          ),
          SizedBox(height: 10.h),
          Center(child: AppUI.requiredNote()),
        ],
      ),
    );
  }

  Widget _errorBox(String msg) {
    return Container(
      padding: EdgeInsets.all(12.w),
      decoration: BoxDecoration(
        color: AppColors.errorBg,
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          AppIcon.linear('info-circle', size: 18, color: AppColors.error),
          SizedBox(width: 10.w),
          Expanded(
            child: Text(msg,
                style: AppUI.body.copyWith(color: AppColors.error, fontSize: 13.sp)),
          ),
        ],
      ),
    );
  }

}
