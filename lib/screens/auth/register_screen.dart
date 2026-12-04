import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/ask_office_dialog.dart';
import '../../utils/app_theme.dart';
import '../../services/supabase_service.dart';
import '../../services/device_service.dart';

import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import '../../utils/friendly_error.dart';
import '../../utils/app_text.dart';
import '../../widgets/app_dropdown_field.dart';
/// The first launch on a new database (FirstSetupScreen, 2026-11-25): what
/// was chosen before the school's own steps: a single school ('SCHOOL') or a
/// trust ('TRUST', with its name), and the Super Admin login (both).
class FirstSetupInfo {
  final String mode;
  final String? trustName;
  final Map<String, String>? office; // name, email, mobile, password
  const FirstSetupInfo({required this.mode, this.trustName, this.office});
  bool get isTrust => mode == 'TRUST';
}

class RegisterScreen extends StatefulWidget {
  final VoidCallback? onRegistered;
  final Map<String, dynamic>? editInstitution; // when set, the wizard edits this institution
  /// When set, this is the first setup: one call (setup_first_school) also
  /// makes the office account and activates this PC with the licence code.
  final FirstSetupInfo? firstSetup;
  const RegisterScreen({super.key, this.onRegistered, this.editInstitution, this.firstSetup});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  int _currentStep = 0;
  // School, Address & Affiliation, Academic Year, Admin Login
  final _formKeys = [GlobalKey<FormState>(), GlobalKey<FormState>(), GlobalKey<FormState>(), GlobalKey<FormState>()];

  // Step 1: Institution Info
  String? _institutionType;
  String _institutionRecognized = 'Yes';
  DateTime? _institutionStartDate;
  File? _logoFile;
  final _institutionNameController = TextEditingController();
  final _institutionShortNameController = TextEditingController();
  final _institutionCodeController = TextEditingController();
  final _authorizedUsernameController = TextEditingController();
  final _designationController = TextEditingController();
  final _mobileNumberController = TextEditingController();
  final _activationCodeController = TextEditingController();
  // The institution type is no longer asked (FIT School is for schools): a new
  // one is a school (it_id 1); an edited one keeps the type it has.

  // Step 2: Affiliation & Address
  DateTime? _affiliationStartYear;
  final _affiliationController = TextEditingController();
  final _affiliationNumberController = TextEditingController();
  final _address1Controller = TextEditingController();
  final _address2Controller = TextEditingController();
  final _address3Controller = TextEditingController();
  final _pinCodeController = TextEditingController();
  final _cityController = TextEditingController();
  final _stateController = TextEditingController();
  final _countryController = TextEditingController();
  final _emailController = TextEditingController();

  // Academic Year
  final _yearLabelController = TextEditingController();
  DateTime? _yearStartDate;
  DateTime? _yearEndDate;
  // The label and the end date follow the start date until changed by hand.
  bool _yearEndAuto = true;

  // Step 3: Account Setup
  String _adminDesignation = 'Principal';
  final List<String> _designationOptions = [
    'Principal', 'Vice Principal', 'Director', 'Chairman',
    'Head Master', 'Administrator', 'Manager',
  ];
  final _adminNameController = TextEditingController();
  final _adminEmailController = TextEditingController();
  final _adminPhoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  DateTime? _adminDob;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _isCreating = false;
  bool _requestingCode = false;
  bool _validatingCode = false;
  // null = not checked yet, true = verified against license_keys, false = rejected.
  bool? _codeValidated;
  String? _codeValidationMsg;
  // Snapshot of the code text at the moment validation succeeded — re-typing
  // any character invalidates the verified state so a tampered code can't
  // bypass the gate.
  String _validatedCodeSnapshot = '';

  bool get _editMode => widget.editInstitution != null;

  /// True while the edit-mode prefill is still fetching. The form is blocked
  /// during it: _loadForEdit writes the controllers only after two awaited
  /// queries, so anything typed before they land was silently overwritten —
  /// which reads as "the field won't let me type".
  bool _editLoading = false;

  @override
  void initState() {
    super.initState();
    if (_editMode) {
      _loadForEdit();
    } else {
      _prefillNew();
    }
  }

  /// A new school starts with India and this academic year, June to May (the
  /// year turns in April: from April it is this year's, before it last year's).
  void _prefillNew() {
    _countryController.text = 'India';
    final now = DateTime.now();
    final y = now.month >= 4 ? now.year : now.year - 1;
    _yearStartDate = DateTime(y, 6, 1);
    _yearEndDate = DateTime(y + 1, 5, 31);
    _yearLabelController.text = '$y-${y + 1}';
    _yearEndAuto = true;
  }

  /// Edit mode: load the institution's full row and prefill steps 1 & 2.
  Future<void> _loadForEdit() async {
    setState(() => _editLoading = true);
    final insId = widget.editInstitution!['ins_id'];
    Map<String, dynamic> m = Map<String, dynamic>.from(widget.editInstitution!);
    try {
      final row = await SupabaseService.client.from('institution').select().eq('ins_id', insId).maybeSingle();
      if (row != null) m = Map<String, dynamic>.from(row);
    } catch (e) {
      debugPrint('load for edit error: $e');
    }
    if (!mounted) return;
    setState(() {
      _institutionNameController.text = m['insname']?.toString() ?? '';
      _institutionShortNameController.text = m['inshortname']?.toString() ?? '';
      _institutionCodeController.text = m['inscode']?.toString() ?? '';
      _authorizedUsernameController.text = m['insautusername']?.toString() ?? '';
      _designationController.text = m['insdesignation']?.toString() ?? '';
      _mobileNumberController.text = m['insmobno']?.toString() ?? '';
      _emailController.text = m['insmail']?.toString() ?? '';
      _affiliationController.text = m['insaffliation']?.toString() ?? '';
      _affiliationNumberController.text = m['insaffno']?.toString() ?? '';
      _cityController.text = m['inscity']?.toString() ?? '';
      _stateController.text = m['insstate']?.toString() ?? '';
      _countryController.text = m['inscountry']?.toString() ?? '';
      _pinCodeController.text = m['inspincode']?.toString() ?? '';

      // These were missing, which is why Address Line 1 and the rest came up
      // blank in edit mode — and, because Address Line 1 is required, why
      // Update Institution then failed validation and would not save.
      _address1Controller.text = m['insaddress1']?.toString() ?? '';
      _address2Controller.text = m['insaddress2']?.toString() ?? '';
      _address3Controller.text = m['insaddress3']?.toString() ?? '';

      _institutionRecognized =
          (m['insrecognised']?.toString().toUpperCase() == 'Y') ? 'Yes' : 'No';

      // it_id -> the display name the dropdown holds.
      const idToType = {
        1: 'Schools (Primary, Secondary, Higher Secondary)',
        2: 'Colleges',
        3: 'Universities',
        4: 'Polytechnic Institutions',
        5: 'Vocational Training Centers',
        6: 'Coaching Institutes',
      };
      final itId = (m['it_id'] as num?)?.toInt();
      _institutionType = itId == null ? null : idToType[itId];

      final affYear = int.tryParse((m['insaffstayear'] ?? '').toString().trim());
      _affiliationStartYear = affYear == null ? null : DateTime(affYear);

      // Institution Start Date — also missing, so the field read "Select date"
      // on a record that has one.
      _institutionStartDate =
          DateTime.tryParse(m['insstadate']?.toString() ?? '');
    });
    await _loadAcademicYearForEdit(insId);
    if (mounted) setState(() => _editLoading = false);
  }

  /// The academic year lives in public.institutionyear, not institution, so the
  /// full-row fetch above never sees it. Without this the Year Label / Start /
  /// End fields stay empty and — Year Label being required — block the save.
  Future<void> _loadAcademicYearForEdit(dynamic insId) async {
    try {
      final row = await SupabaseService.client
          .from('institutionyear')
          .select('yrlabel, iyrstadate, iyrenddate')
          .eq('ins_id', insId)
          .eq('activestatus', 1)
          .order('iyrstadate', ascending: false)
          .limit(1)
          .maybeSingle();
      if (row == null || !mounted) return;
      setState(() {
        _yearLabelController.text = row['yrlabel']?.toString() ?? '';
        _yearStartDate = DateTime.tryParse(row['iyrstadate']?.toString() ?? '');
        _yearEndDate = DateTime.tryParse(row['iyrenddate']?.toString() ?? '');
      });
    } catch (e) {
      debugPrint('load academic year for edit error: $e');
    }
  }

  /// Edit mode: update the institution's descriptive columns (no schema/admin).
  Future<void> _updateInstitution() async {
    final ok0 = _formKeys[0].currentState?.validate() ?? true;
    final ok1 = _formKeys[1].currentState?.validate() ?? true;
    if (!ok0) { _goToStep(0); return; }
    if (!ok1) { _goToStep(1); return; }
    setState(() => _isCreating = true);
    try {
      // institution has RLS (SELECT-only for anon) → write via SECURITY DEFINER RPC.
      await SupabaseService.client.rpc('admin_update_institution', params: {
        'p_ins_id': widget.editInstitution!['ins_id'],
        'p_patch': {
          'insname': _institutionNameController.text.trim(),
          'inshortname': _institutionShortNameController.text.trim(),
          'inscode': _institutionCodeController.text.trim(),
          'insautusername': _authorizedUsernameController.text.trim(),
          'insdesignation': _designationController.text.trim(),
          'insmobno': _mobileNumberController.text.trim(),
          'insmail': _emailController.text.trim(),
          'insaffliation': _affiliationController.text.trim(),
          'insaffno': _affiliationNumberController.text.trim(),
          'inscity': _cityController.text.trim(),
          'insstate': _stateController.text.trim(),
          'inscountry': _countryController.text.trim(),
          'inspincode': _pinCodeController.text.trim(),
          // Previously unsaved, so an edit silently dropped them.
          'insaddress1': _address1Controller.text.trim(),
          'insaddress2': _address2Controller.text.trim(),
          'insaddress3': _address3Controller.text.trim(),
          'insrecognised': _institutionRecognized == 'Yes' ? 'Y' : 'N',
          if (_institutionType != null)
            'it_id': const {
              'Schools (Primary, Secondary, Higher Secondary)': 1,
              'Colleges': 2,
              'Universities': 3,
              'Polytechnic Institutions': 4,
              'Vocational Training Centers': 5,
              'Coaching Institutes': 6,
            }[_institutionType!],
          if (_affiliationStartYear != null)
            'insaffstayear': _affiliationStartYear!.year.toString(),
          'updatedby': 'SUPERADMIN',
        },
      });

      // The academic year is deliberately NOT written back: it is read-only in
      // edit mode, because the tenant schema name embeds it and every demand,
      // receipt and report is keyed to it. Changing it here would silently
      // point the institution at a year its data doesn't live in.
      if (!mounted) return;
      setState(() => _isCreating = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('School updated'), backgroundColor: AppColors.success));
      widget.onRegistered?.call();
    } catch (e) {
      if (mounted) {
        setState(() => _isCreating = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not update the institution. ${friendlyError(e)}'), backgroundColor: AppColors.error));
      }
    }
  }

  @override
  void dispose() {
    _institutionNameController.dispose();
    _institutionShortNameController.dispose();
    _institutionCodeController.dispose();
    _authorizedUsernameController.dispose();
    _designationController.dispose();
    _mobileNumberController.dispose();
    _activationCodeController.dispose();
    _affiliationController.dispose();
    _affiliationNumberController.dispose();
    _address1Controller.dispose();
    _address2Controller.dispose();
    _address3Controller.dispose();
    _pinCodeController.dispose();
    _cityController.dispose();
    _stateController.dispose();
    _countryController.dispose();
    _emailController.dispose();
    _yearLabelController.dispose();
    _adminNameController.dispose();
    _adminEmailController.dispose();
    _adminPhoneController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _goToStep(int step) => setState(() => _currentStep = step);

  /// Whether [step] is complete, read from the fields themselves with the same
  /// checks as their validators, so a jump from the step list or Finish never
  /// passes a step whose form is not on screen.
  bool _stepValid(int step) {
    bool ok(String? e) => e == null;
    switch (step) {
      case 0:
        return ok(_vRequiredMax(_institutionNameController.text, 80, 'School name')) &&
            (_editMode || ok(_vShortName(_institutionShortNameController.text))) &&
            ok(_vRequiredMax(_institutionCodeController.text, 10, 'School code')) &&
            ok(_vEmail(_emailController.text)) &&
            ok(_vMobile10(_mobileNumberController.text)) &&
            // both required (user, 2026-12-01: "authorised and designation mandatory")
            ok(_vRequiredMax(_authorizedUsernameController.text, 50, 'Authorized person')) &&
            ok(_vRequiredMax(_designationController.text, 30, 'Designation')) &&
            (_editMode || ok(_vLicence(_activationCodeController.text)));
      case 1:
        return ok(_vRequiredMax(_address1Controller.text, 60, 'Address')) &&
            ok(_vOptionalMax(_address2Controller.text, 60, 'Address')) &&
            ok(_vOptionalMax(_address3Controller.text, 60, 'Address')) &&
            ok(_vPincode(_pinCodeController.text)) &&
            ok(_vOptionalMax(_cityController.text, 50, 'City')) &&
            ok(_vOptionalMax(_stateController.text, 35, 'State')) &&
            ok(_vOptionalMax(_countryController.text, 35, 'Country')) &&
            ok(_vOptionalMax(_affiliationController.text, 70, 'Affiliation')) &&
            ok(_vOptionalMax(_affiliationNumberController.text, 25, 'Affiliation number'));
      case 2:
        return _editMode || (ok(_vYearLabel(_yearLabelController.text)) && ok(_vYearStart()) && ok(_vYearEnd()));
      case 3:
        return ok(_vRequiredMax(_adminNameController.text, 50, 'Admin name')) &&
            ok(_vEmail(_adminEmailController.text)) &&
            ok(_vMobile10(_adminPhoneController.text)) &&
            ok(_vPassword(_passwordController.text)) &&
            _confirmPasswordController.text == _passwordController.text;
    }
    return true;
  }

  /// Next: the step's messages are shown and it must be complete.
  void _next() {
    final shown = _formKeys[_currentStep].currentState?.validate() ?? true;
    if (shown && _stepValid(_currentStep)) _goToStep(_currentStep + 1);
  }

  /// A step in the list opens when every step before it is complete.
  bool _canOpen(int step) {
    if (step <= _currentStep) return true;
    for (var s = 0; s < step; s++) {
      if (!_stepValid(s)) return false;
    }
    return true;
  }

  void _open(int step) {
    if (step == _currentStep) return;
    if (step > _currentStep && !(_formKeys[_currentStep].currentState?.validate() ?? true)) return;
    if (_canOpen(step)) _goToStep(step);
  }

  /// Finish Setup / Create School / Update School: every step is checked; the
  /// first one not complete opens with its messages.
  Future<void> _finish() async {
    if (!(_formKeys[_currentStep].currentState?.validate() ?? true)) return;
    for (var s = 0; s <= _last; s++) {
      if (!_stepValid(s)) {
        _goToStep(s);
        WidgetsBinding.instance.addPostFrameCallback((_) => _formKeys[s].currentState?.validate());
        return;
      }
    }
    if (_editMode) {
      await _updateInstitution();
    } else {
      await _handleRegister();
    }
  }

  /// Wipe every text field and step state so the form is back to its
  /// freshly-mounted appearance. Called after a successful institution
  /// creation so the super admin can register the next one without
  /// stale values bleeding over.
  void _resetForm() {
    _institutionNameController.clear();
    _institutionShortNameController.clear();
    _institutionCodeController.clear();
    _authorizedUsernameController.clear();
    _designationController.clear();
    _mobileNumberController.clear();
    _activationCodeController.clear();
    _affiliationController.clear();
    _affiliationNumberController.clear();
    _address1Controller.clear();
    _address2Controller.clear();
    _address3Controller.clear();
    _pinCodeController.clear();
    _cityController.clear();
    _stateController.clear();
    _countryController.clear();
    _emailController.clear();
    _yearLabelController.clear();
    _adminNameController.clear();
    _adminEmailController.clear();
    _adminPhoneController.clear();
    _passwordController.clear();
    _confirmPasswordController.clear();
    setState(() {
      _institutionType = null;
      _institutionRecognized = 'Yes';
      _institutionStartDate = null;
      _affiliationStartYear = null;
      _yearStartDate = null;
      _yearEndDate = null;
      _adminDob = null;
      _adminDesignation = 'Principal';
      _logoFile = null;
      _obscurePassword = true;
      _obscureConfirm = true;
      _codeValidated = null;
      _codeValidationMsg = null;
      _validatedCodeSnapshot = '';
      // Each step has its own form key, so just reset their internal state.
      for (final k in _formKeys) {
        k.currentState?.reset();
      }
      _prefillNew();
      // back to the first step
      _currentStep = 0;
    });
  }


  Future<void> _pickLogo() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
    );
    if (result != null && result.files.single.path != null) {
      final file = result.files.single;
      final ext = file.extension?.toLowerCase() ?? '';
      if (!['png', 'jpg', 'jpeg'].contains(ext)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Only PNG, JPG, JPEG formats are allowed'), backgroundColor: AppColors.error),
          );
        }
        return;
      }
      setState(() {
        _logoFile = File(file.path!);
      });
    }
  }

  /// Send a new-institution activation request to the office via the
  /// `request-activation-code` Edge Function. The office sees the institution
  /// name + email and replies with a code the super-admin pastes back into
  /// the Activation Code field.
  Future<void> _requestActivationCode() async {
    final insName = _institutionNameController.text.trim();
    final email = _emailController.text.trim();
    final messenger = ScaffoldMessenger.of(context);

    if (insName.isEmpty || email.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Enter the school name and email first, then ask for a code.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() => _requestingCode = true);
    try {
      await SupabaseService.client.functions.invoke(
        'request-activation-code',
        body: {
          'purpose': 'register',
          'insName': insName,
          'inscode': _institutionCodeController.text.trim(),
          'contact': _authorizedUsernameController.text.trim(),
          'mobile': _mobileNumberController.text.trim(),
          'email': email,
        },
      );
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Request sent. The office will email you an activation code shortly.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      // A new school's own database has no Edge Functions yet (the setup
      // script makes only the database), so at first setup the request
      // cannot go from here: hand the details over to send by email instead
      // (user, 2026-12-01, "Could not send request" on a new project).
      debugPrint('request-activation-code: $e');
      if (mounted) {
        setState(() => _requestingCode = false);
        await _askOfficeByEmail();
      }
    } finally {
      if (mounted) setState(() => _requestingCode = false);
    }
  }

  /// The school's details for the FIT School office, ready to email or copy.
  Future<void> _askOfficeByEmail() async {
    final name = _institutionNameController.text.trim();
    final contact = _authorizedUsernameController.text.trim();
    final designation = _designationController.text.trim();
    await showAskOfficeDialog(
      context,
      title: 'Ask FIT School for a licence code',
      intro: 'Please send a FIT School licence code for:',
      subject: 'Licence code for $name',
      keyPrefix: 'register-ask',
      lines: [
        'School: $name',
        if (_institutionCodeController.text.trim().isNotEmpty) 'School code: ${_institutionCodeController.text.trim()}',
        if (contact.isNotEmpty) 'Contact: $contact${designation.isEmpty ? '' : ' ($designation)'}',
        if (_mobileNumberController.text.trim().isNotEmpty) 'Mobile: ${_mobileNumberController.text.trim()}',
        'Email: ${_emailController.text.trim()}',
      ],
    );
  }

  Future<void> _validateActivationCode() async {
    final code = _activationCodeController.text.trim();
    if (code.isEmpty) {
      // nothing checked: the field itself says what is missing (one message)
      setState(() {
        _codeValidated = null;
        _codeValidationMsg = null;
      });
      _licenceField.currentState?.validate();
      return;
    }
    setState(() {
      _validatingCode = true;
      _codeValidationMsg = null;
    });
    try {
      final result = await SupabaseService.verifyLicenseKey(code);
      final ok = result['valid'] == true;
      if (!mounted) return;
      setState(() {
        _validatingCode = false;
        _codeValidated = ok;
        _codeValidationMsg = (result['message'] as String?) ?? (ok ? 'Activation code verified' : 'This activation code is not valid. Check it and try again.');
        _validatedCodeSnapshot = ok ? code : '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _validatingCode = false;
        _codeValidated = false;
        _codeValidationMsg = friendlyError(e);
        _validatedCodeSnapshot = '';
      });
    }
    // the field shows the answer: cleared when verified, the reason when not
    _licenceField.currentState?.validate();
  }

  /// The licence field, so a check can show (or clear) its message.
  final _licenceField = GlobalKey<FormFieldState<String>>();

  /// Creates the school (the steps were checked by [_finish]).
  Future<void> _handleRegister() async {
    if (_passwordController.text != _confirmPasswordController.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwords do not match'), backgroundColor: AppColors.error),
      );
      return;
    }

    setState(() => _isCreating = true);

    try {
      final itIdMap = {
        'Schools (Primary, Secondary, Higher Secondary)': 1,
        'Colleges': 2,
        'Universities': 3,
        'Polytechnic Institutions': 4,
        'Vocational Training Centers': 5,
        'Coaching Institutes': 6,
      };

      final yrLabel = _yearLabelController.text.trim().isNotEmpty
          ? _yearLabelController.text.trim()
          : '${DateTime.now().year}-${DateTime.now().year + 1}';
      final yrStaDate = _yearStartDate ?? DateTime(DateTime.now().year, 6, 1);
      final yrEndDate = _yearEndDate ?? DateTime(DateTime.now().year + 1, 5, 31);

      // Single atomic RPC call — creates institution rows AND schema in one
      // transaction. If validation fails or schema creation errors out, the
      // database rolls back every insert so no partial data is left behind.
      // The activation code is required: register_institution validates the
      // hash against license_keys (status='used', not 'revoked') and rejects
      // the call if it doesn't match.
      final params = <String, dynamic>{
        'p_license_key': _activationCodeController.text.trim(),
        'p_insname': _institutionNameController.text.trim(),
        'p_inscode': _institutionCodeController.text.trim(),
        'p_inshortname': _institutionShortNameController.text.trim(),
        'p_insstadate': (_institutionStartDate ?? DateTime.now()).toIso8601String().split('T').first,
        'p_insautusername': _authorizedUsernameController.text.trim(),
        'p_insdesignation': _designationController.text.trim().isNotEmpty ? _designationController.text.trim() : 'Principal',
        'p_insmobno': _mobileNumberController.text.trim(),
        'p_insmail': _emailController.text.trim(),
        'p_it_id': itIdMap[_institutionType] ?? 1,
        'p_insrecognised': _institutionRecognized == 'Yes' ? 'Y' : 'N',
        'p_insaffliation': _affiliationController.text.trim(),
        'p_insaffno': _affiliationNumberController.text.trim(),
        'p_insaffstayear': _affiliationStartYear?.year.toString() ?? '',
        'p_insaddress1': _address1Controller.text.trim(),
        'p_insaddress2': _address2Controller.text.trim(),
        'p_insaddress3': _address3Controller.text.trim(),
        'p_inscity': _cityController.text.trim(),
        'p_insstate': _stateController.text.trim(),
        'p_inscountry': _countryController.text.trim(),
        'p_inspincode': _pinCodeController.text.trim(),
        'p_yrlabel': yrLabel,
        'p_yrstadate': yrStaDate.toIso8601String().split('T').first,
        'p_yrenddate': yrEndDate.toIso8601String().split('T').first,
        'p_adminname': _adminNameController.text.trim(),
        'p_adminemail': _adminEmailController.text.trim(),
        'p_adminphone': _adminPhoneController.text.trim(),
        'p_adminpassword': _passwordController.text,
        'p_admindob': _adminDob != null ? _adminDob!.toIso8601String().split('T').first : '2000-01-01',
        'p_admindesignation': _adminDesignation,
      };
      final first = widget.firstSetup;
      final dynamic result;
      if (first == null) {
        result = await SupabaseService.client.rpc('register_institution', params: params);
      } else {
        // The first setup (2026-11-25): the school, the office account and this
        // PC in one call; the licence code is the proof (no OTP).
        result = await SupabaseService.client.rpc('setup_first_school', params: {
          'p_row': {
            'mode': first.mode,
            if (first.isTrust) 'trust_name': first.trustName,
            'office': first.office,
            'device_id': await DeviceService.getDeviceId(),
            'machine_name': await DeviceService.getMachineName(),
            'school': {for (final e in params.entries) e.key.substring(2): e.value},
          },
        });
      }

      final regResult = result is Map ? result : (result is List && result.isNotEmpty ? result.first : null);
      // the first setup activated this PC: the school's, or the office's (trust)
      if (first != null && regResult != null) {
        await DeviceService.rememberActivation(insId: regResult['office_pc'] == true ? null : regResult['ins_id'] as int?);
      }
      if (regResult == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not register the institution. Try again.'), backgroundColor: AppColors.error),
          );
          setState(() => _isCreating = false);
        }
        return;
      }

      final schemaName = regResult['schema']?.toString() ?? '';
      debugPrint('Registered ins_id=${regResult['ins_id']}, schema="$schemaName"');

      // Try to expose schema to API (best-effort — fails silently on free tier)
      if (schemaName.isNotEmpty) {
        try {
          await SupabaseService.client.rpc('expose_schema', params: {
            'p_schema': schemaName,
          });
          debugPrint('Schema "$schemaName" exposed to API');
        } catch (e) {
          debugPrint('expose_schema skipped (run manually in SQL Editor): $e');
        }
      }

      // Create the per-institution student photo bucket. Runs via a
      // SECURITY DEFINER RPC so anon can trigger it. Failure used to
      // only debugPrint, which made the missing bucket invisible until
      // someone tried to upload a photo months later. Now we surface it
      // to the super admin via a snackbar so they can re-run the RPC
      // manually if Supabase rejected the call.
      if (regResult['inscode'] != null) {
        try {
          await SupabaseService.client.rpc('ensure_student_photo_bucket', params: {
            'p_inscode': regResult['inscode'].toString(),
          });
          debugPrint('Photo bucket ready for inscode=${regResult['inscode']}');
        } catch (e) {
          debugPrint('ensure_student_photo_bucket failed: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'School created, but student photo storage could not be set up. Ask support to finish the storage setup.',
                ),
                backgroundColor: AppColors.warning,
                duration: Duration(seconds: 10),
              ),
            );
          }
        }
      }

      // Upload logo if selected
      if (_logoFile != null && regResult['inscode'] != null) {
        try {
          final inscode = regResult['inscode'].toString();
          final ext = _logoFile!.path.split('.').last.toLowerCase();
          final path = 'logos/$inscode.$ext';
          await SupabaseService.client.storage.from('InstitutionLogos').upload(
            path,
            _logoFile!,
            fileOptions: const FileOptions(upsert: true),
          );
          final logoUrl = SupabaseService.client.storage.from('InstitutionLogos').getPublicUrl(path);
          await SupabaseService.client.from('institution').update({'inslogo': logoUrl}).eq('ins_id', regResult['ins_id']);
          debugPrint('Logo uploaded: $logoUrl');
        } catch (e) {
          debugPrint('Logo upload failed: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Institution created, but logo upload failed. ${friendlyError(e)}'),
                backgroundColor: AppColors.warning,
                duration: const Duration(seconds: 6),
              ),
            );
          }
        }
      }

      // Show success and reset the form so the next institution starts
      // from a blank slate instead of the previous one's data.
      if (mounted) {
        setState(() => _isCreating = false);
        // the first setup moves on to Sign In (FirstSetupScreen says so)
        if (first == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('School created'), backgroundColor: AppColors.success),
          );
          _resetForm();
        }
        widget.onRegistered?.call();
      }
    } catch (e) {
      debugPrint('Registration error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e)), backgroundColor: AppColors.error),
        );
        setState(() => _isCreating = false);
      }
    }
  }

  Future<void> _pickInstitutionStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _institutionStartDate ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _institutionStartDate = picked);
  }

  Future<void> _pickAffiliationStartYear() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _affiliationStartYear ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      helpText: 'Select Affiliation Start Year',
    );
    if (picked != null) setState(() => _affiliationStartYear = DateTime(picked.year));
  }

  /// The year's start: the end (a year less a day) and the label follow it
  /// until they are changed by hand.
  Future<void> _pickYearStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _yearStartDate ?? DateTime(DateTime.now().year, 6, 1),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'The academic year starts on',
    );
    if (picked == null) return;
    setState(() {
      _yearStartDate = picked;
      if (_yearEndAuto || _yearEndDate == null || !_yearEndDate!.isAfter(picked)) {
        _yearEndDate = DateTime(picked.year + 1, picked.month, picked.day - 1);
      }
      // the label is the start date's year and the next (user, 2026-12-01:
      // "year label cannot edit")
      _yearLabelController.text = '${picked.year}-${picked.year + 1}';
    });
  }

  Future<void> _pickYearEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _yearEndDate ?? DateTime(DateTime.now().year + 1, 5, 31),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'The academic year ends on',
    );
    if (picked == null) return;
    setState(() {
      _yearEndDate = picked;
      _yearEndAuto = false;
    });
  }

  String _formatDate(DateTime date) {
    return formatDmy(date);
  }

  // ── layout (redesigned 2026-11-25, user: "redesign it") ───────────────────
  // The steps down the left with the school "at a glance" under them; the
  // step's card on the right with Back / Next at its foot. Steps: School (the
  // licence code first), Address & Affiliation, Academic Year, Admin Login
  // (not when editing). Narrow windows get a dot stepper on top instead.

  List<({String icon, String title, String detail, String subtitle})> get _steps => [
        (
          icon: 'building',
          title: 'School',
          detail: _editMode ? 'Name, code and contact' : 'Licence, name, code and contact',
          subtitle: _editMode ? 'The school\'s name, code and contact' : 'Check the licence code, then the school\'s name, code and contact',
        ),
        (
          icon: 'location',
          title: 'Address & Affiliation',
          detail: 'Where the school is, and its board',
          subtitle: 'The school\'s postal address and its board affiliation',
        ),
        (
          icon: 'calendar-1',
          title: 'Academic Year',
          detail: _editMode ? 'Fixed once the school is set up' : 'The year the school starts with',
          subtitle: _editMode ? 'Fixed once the school is set up' : 'The academic year the school starts with in FIT School',
        ),
        if (!_editMode)
          (
            icon: 'lock',
            title: 'Admin Login',
            detail: 'The school\'s Admin sign-in',
            subtitle: 'The school\'s Admin: signs in on the Institution tab',
          ),
      ];

  int get _last => _steps.length - 1;

  @override
  Widget build(BuildContext context) {
    // Block interaction until the edit prefill has landed, so a keystroke
    // can't be overwritten by the fetch completing a moment later.
    if (_editMode && _editLoading) {
      return Container(
        color: AppColors.surface,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(),
      );
    }
    return Container(
      // the first setup shows the school painting behind (FirstSetupScreen)
      color: widget.firstSetup != null ? Colors.transparent : AppColors.surface,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 980;
        final pad = c.maxWidth < 600 ? 12.0 : 24.w;
        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 16.h, pad, 16.h),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1480),
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SizedBox(width: (c.maxWidth * 0.24).clamp(260.0, 340.0), child: _rail()),
                      SizedBox(width: AppUI.gap),
                      Expanded(child: _stepCard()),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _dots(),
                      SizedBox(height: 12.h),
                      Expanded(child: _stepCard()),
                    ]),
            ),
          ),
        );
      }),
    );
  }

  // ── the step list ─────────────────────────────────────────────────────────
  Widget _rail() => Container(
        decoration: AppUI.card(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: ListView(padding: EdgeInsets.symmetric(vertical: 14.h), children: [
            Padding(
              padding: EdgeInsets.fromLTRB(AppUI.cardPad, 0, AppUI.cardPad, 8.h),
              child: Text(_editMode ? 'EDIT SCHOOL' : (widget.firstSetup != null ? 'FIRST SETUP' : 'NEW SCHOOL'), style: AppUI.caps),
            ),
            for (var i = 0; i < _steps.length; i++) _railStep(i),
            Padding(padding: EdgeInsets.symmetric(vertical: 12.h), child: const Divider(height: 1, color: AppColors.divider)),
            _glance(),
          ]),
        ),
      );

  Widget _railStep(int i) {
    final s = _steps[i];
    final active = i == _currentStep;
    final done = i < _currentStep && _stepValid(i);
    final open = _canOpen(i);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 2.h),
      child: InkWell(
        key: ValueKey('register-step-$i'),
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        onTap: open ? () => _open(i) : null,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 10.h),
          decoration: BoxDecoration(
            color: active ? AppColors.primaryTint : null,
            borderRadius: BorderRadius.circular(AppUI.controlRadius),
            border: Border.all(color: active ? AppColors.primaryLine : Colors.transparent),
          ),
          child: Row(children: [
            _stepDot(i, active: active, done: done),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(s.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppUI.label.copyWith(fontSize: 13.5.sp, color: active ? AppColors.primaryText : (open ? AppColors.ink : AppColors.ink3))),
                Text(s.detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 12.sp)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  /// A step's number (a tick once done) in a circle.
  Widget _stepDot(int i, {required bool active, required bool done}) {
    final size = 28.w < 26 ? 26.0 : 28.w;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active || done ? AppColors.primary : AppColors.card,
        shape: BoxShape.circle,
        border: Border.all(color: active || done ? AppColors.primary : AppColors.lineStrong),
      ),
      child: done
          ? Icon(Icons.check_rounded, size: size * 0.6, color: AppColors.onPrimary)
          : Text('${i + 1}',
              style: TextStyle(fontSize: 12.sp < 11 ? 11 : 12.sp, fontWeight: FontWeight.w800, color: active ? AppColors.onPrimary : AppColors.ink3)),
    );
  }

  /// Narrow windows: the steps as dots joined by a line.
  Widget _dots() => Container(
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 12.h),
        decoration: AppUI.card(),
        child: Row(children: [
          for (var i = 0; i < _steps.length; i++) ...[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 2,
                  margin: EdgeInsets.symmetric(horizontal: 6.w),
                  color: i <= _currentStep ? AppColors.primary : AppColors.line,
                ),
              ),
            InkWell(
              key: ValueKey('register-dot-$i'),
              customBorder: const CircleBorder(),
              onTap: _canOpen(i) ? () => _open(i) : null,
              child: _stepDot(i, active: i == _currentStep, done: i < _currentStep && _stepValid(i)),
            ),
          ],
        ]),
      );

  /// The school as filled in so far.
  Widget _glance() {
    final name = _institutionNameController.text.trim();
    final short = _institutionShortNameController.text.trim();
    final code = _institutionCodeController.text.trim();
    final letters = (short.isNotEmpty ? short : name).replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final place = [_cityController.text.trim(), _stateController.text.trim()].where((x) => x.isNotEmpty).join(', ');
    final label = _yearLabelController.text.trim();
    final years = _yearStartDate == null || _yearEndDate == null ? null : '${_formatDate(_yearStartDate!)} to ${_formatDate(_yearEndDate!)}';
    final admin = _adminNameController.text.trim();
    final tile = 48.w < 42 ? 42.0 : 48.w;
    return Padding(
      key: const ValueKey('register-glance'),
      padding: EdgeInsets.symmetric(horizontal: AppUI.cardPad),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('AT A GLANCE', style: AppUI.caps),
        SizedBox(height: 10.h),
        Row(children: [
          Container(
            width: tile,
            height: tile,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.crestBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.crestRing),
            ),
            child: _logoFile != null
                ? Image.file(_logoFile!, fit: BoxFit.contain)
                : Text(letters.isEmpty ? '?' : letters.substring(0, letters.length < 2 ? letters.length : 2).toUpperCase(),
                    style: AppFonts.heading(size: 17.sp, weight: FontWeight.w700, color: AppColors.crestInk)),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(name.isEmpty ? 'School name' : name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppFonts.heading(size: 15.sp, weight: FontWeight.w600, color: name.isEmpty ? AppColors.faint : AppColors.ink, height: 1.2)),
              if (code.isNotEmpty || short.isNotEmpty)
                Text([code, short].where((x) => x.isNotEmpty).join('  ·  '), style: AppUI.muted.copyWith(fontSize: 12.sp)),
            ]),
          ),
        ]),
        SizedBox(height: 14.h),
        if (!_editMode)
          _glanceRow('key', 'Licence', switch (_codeValidated) {
            true => 'Verified',
            false => 'Not valid',
            null => 'Not checked yet',
          },
              color: switch (_codeValidated) {
                true => AppColors.primaryText,
                false => AppColors.error,
                null => AppColors.ink3,
              }),
        _glanceRow('location', 'Place', place.isEmpty ? '-' : place),
        _glanceRow('calendar-1', 'Academic year', label.isEmpty ? '-' : label, second: years),
        if (!_editMode) _glanceRow('user', 'Admin', admin.isEmpty ? '-' : admin, second: _adminEmailController.text.trim().isEmpty ? null : _adminEmailController.text.trim()),
        if (widget.firstSetup != null)
          _glanceRow('building-4', 'Set up as', widget.firstSetup!.isTrust ? 'Trust: ${widget.firstSetup!.trustName ?? ''}' : 'A single school'),
      ]),
    );
  }

  Widget _glanceRow(String icon, String label, String value, {String? second, Color? color}) => Padding(
        padding: EdgeInsets.only(bottom: 10.h),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: EdgeInsets.only(top: 2.h), child: AppIcon.linear(icon, size: 16, color: AppColors.ink3)),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: AppUI.muted.copyWith(fontSize: 11.5.sp)),
              Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppUI.label.copyWith(color: color ?? AppColors.ink)),
              if (second != null) Text(second, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.muted.copyWith(fontSize: 11.5.sp)),
            ]),
          ),
        ]),
      );

  // ── the step's card ───────────────────────────────────────────────────────
  Widget _stepCard() {
    final s = _steps[_currentStep];
    final last = _currentStep == _last;
    final body = switch (_currentStep) {
      0 => _stepSchool(),
      1 => _stepAddress(),
      2 => _stepYear(),
      _ => _stepAdmin(),
    };
    return Container(
      decoration: AppUI.card(),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(AppUI.cardPad, 16.h, AppUI.cardPad, 12.h),
          child: AppUI.cardHeader(
            icon: s.icon,
            title: s.title,
            subtitle: s.subtitle,
            trailing: [Text('Step ${_currentStep + 1} of ${_steps.length}', key: const ValueKey('register-step-count'), style: AppUI.muted)],
          ),
        ),
        const Divider(height: 1, color: AppColors.divider),
        Expanded(
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              key: ValueKey('register-body-$_currentStep'),
              padding: EdgeInsets.fromLTRB(AppUI.cardPad, 18.h, AppUI.cardPad, 18.h),
              child: Form(key: _formKeys[_currentStep], child: body),
            ),
          ),
        ),
        const Divider(height: 1, color: AppColors.divider),
        Padding(
          padding: EdgeInsets.fromLTRB(AppUI.cardPad, 12.h, AppUI.cardPad, 12.h),
          child: Row(children: [
            if (_currentStep > 0) ...[
              OutlinedButton.icon(
                key: const ValueKey('register-back'),
                style: AppUI.secondary(context),
                onPressed: _isCreating ? null : () => _goToStep(_currentStep - 1),
                icon: const AppIcon.linear('arrow-left', size: 16),
                label: const Text('Back'),
              ),
              SizedBox(width: 14.w),
            ],
            Expanded(child: Align(alignment: Alignment.centerLeft, child: AppUI.requiredNote())),
            SizedBox(width: 14.w),
            if (!last)
              ElevatedButton.icon(
                key: const ValueKey('register-next'),
                style: AppUI.primary(context),
                onPressed: _next,
                icon: const Text('Next'),
                label: const AppIcon.linear('arrow-right', size: 16, color: AppColors.onPrimary),
              )
            else
              ElevatedButton.icon(
                key: const ValueKey('register-finish'),
                style: AppUI.primary(context),
                onPressed: _isCreating ? null : _finish,
                icon: _isCreating
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const AppIcon('tick-circle', size: 18, color: AppColors.onPrimary),
                label: Text(_isCreating
                    ? (_editMode ? 'Updating…' : (widget.firstSetup == null ? 'Creating…' : 'Setting up…'))
                    : (_editMode ? 'Update School' : (widget.firstSetup == null ? 'Create School' : 'Finish Setup'))),
              ),
          ]),
        ),
      ]),
    );
  }

  // ── step 1: the school ────────────────────────────────────────────────────
  Widget _stepSchool() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_editMode) ...[_licencePanel(), SizedBox(height: 22.h)],
        AppUI.sectionLabel('The school'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // the logo is chosen for a new school (an edit does not change it)
          if (!_editMode) ...[_logoTile(), SizedBox(width: 18.w)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _text('School Name', _institutionNameController, 'Enter the school\'s full name',
                  required: true, key: 'register-name', validator: (v) => _vRequiredMax(v, 80, 'School name')),
              SizedBox(height: 14.h),
              _formRow(context, [
                _text('Short Name', _institutionShortNameController, 'e.g. KCET',
                    key: 'register-short',
                    required: !_editMode,
                    locked: _editMode,
                    // with the year it names the year's data (kcet20262027)
                    formatters: [LengthLimitingTextInputFormatter(12)],
                    help: _editMode ? 'Cannot be changed' : 'Letters and digits, up to 12. Cannot be changed later.',
                    validator: _editMode ? null : _vShortName),
                _text('School Code', _institutionCodeController, 'Enter the code',
                    key: 'register-code',
                    required: true,
                    locked: _editMode,
                    formatters: [LengthLimitingTextInputFormatter(10)],
                    help: _editMode ? 'Cannot be changed' : 'Up to 10 characters. Cannot be changed later.',
                    validator: (v) => _vRequiredMax(v, 10, 'School code')),
                _dateField('Established On', _institutionStartDate == null ? null : _formatDate(_institutionStartDate!), 'Select date',
                    _pickInstitutionStartDate, key: 'register-established'),
              ]),
            ]),
          ),
        ]),
        SizedBox(height: 22.h),
        AppUI.sectionLabel('Contact'),
        _formRow(context, [
          _text('School Email', _emailController, 'e.g. office@school.edu.in',
              key: 'register-email', required: true, icon: 'sms', keyboard: TextInputType.emailAddress, validator: _vEmail),
          _text('Mobile Number', _mobileNumberController, 'Enter the 10-digit mobile number',
              key: 'register-mobile',
              required: true,
              icon: 'call',
              keyboard: TextInputType.phone,
              formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              validator: _vMobile10),
        ]),
        SizedBox(height: 14.h),
        _formRow(context, [
          _text('Authorized Person', _authorizedUsernameController, 'Who signs for the school',
              key: 'register-authorized', required: true, icon: 'user', validator: (v) => _vRequiredMax(v, 50, 'Authorized person')),
          _authorizedDesignation(),
          _yesNo('Recognized', _institutionRecognized, (v) => setState(() => _institutionRecognized = v)),
        ]),
      ]);

  /// Who usually signs for a school (user, 2026-12-01: "designation drop
  /// down"), in [_designationController] as before.
  static const _authorizedDesignations = [
    'Correspondent', 'Chairman', 'Secretary', 'President', 'Director',
    'Managing Trustee', 'Principal', 'Head Master', 'Administrator',
  ];

  /// The authorized person's designation (required), picked from a list; a
  /// school edited later keeps its own word even if the list does not have it.
  Widget _authorizedDesignation() {
    final saved = _designationController.text.trim();
    final options = [..._authorizedDesignations, if (saved.isNotEmpty && !_authorizedDesignations.contains(saved)) saved];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _fieldLabel('Designation *'),
      // no fixed height: "Select a designation" shows under it, as a text
      // field's message does
      SizedBox(
        child: AppDropdownField<String>(
          key: const ValueKey('register-designation'),
          initialValue: saved.isEmpty ? null : saved,
          // fills the field and shortens a long word, so a narrow window never overflows
          isExpanded: true,
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          elevation: 6,
          decoration: _inputDec('Select designation', filled: saved.isNotEmpty).copyWith(
            prefixIcon: const AppIcon.linear('personalcard', size: 16, color: AppColors.textLight),
          ),
          icon: const Icon(Icons.arrow_drop_down, color: AppColors.textLight),
          style: AppUI.fieldText(context),
          items: [for (final d in options) DropdownMenuItem(value: d, child: Text(d, style: AppUI.fieldText(context)))],
          selectedItemBuilder: (context) =>
              [for (final d in options) Align(alignment: Alignment.centerLeft, child: Text(d, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppUI.fieldText(context)))],
          onChanged: (v) => setState(() => _designationController.text = v ?? ''),
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: (v) => v == null || v.isEmpty ? 'Select a designation' : null,
        ),
      ),
    ]);
  }

  /// The licence code, checked before anything else.
  Widget _licencePanel() {
    final state = _codeValidated;
    return Container(
      key: const ValueKey('register-licence'),
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: AppColors.primaryTint,
        borderRadius: BorderRadius.circular(AppUI.cardRadius),
        border: Border.all(color: state == true ? AppColors.primary : AppColors.primaryLine),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AppUI.iconTile('key'),
        SizedBox(width: 14.w),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [
              TextSpan(text: 'Licence Code', style: AppUI.label.copyWith(fontSize: 14.sp)),
              const TextSpan(text: ' *', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w800)),
            ])),
            SizedBox(height: 2.h),
            Text(
                widget.firstSetup != null
                    ? 'The code you got from FIT School. It activates the school, and this PC too.'
                    : 'The code you got from FIT School. It activates this school.',
                style: AppUI.muted),
            SizedBox(height: 10.h),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: KeyedSubtree(
                  key: const ValueKey('register-licence-code'),
                  child: TextFormField(
                  key: _licenceField,
                  controller: _activationCodeController,
                  textCapitalization: TextCapitalization.characters,
                  decoration: _inputDec('Enter the licence code', filled: _activationCodeController.text.trim().isNotEmpty).copyWith(
                    errorMaxLines: 2,
                    suffixIcon: state == true
                        ? const Icon(Icons.check_circle, color: AppColors.success, size: 18)
                        : (state == false ? const Icon(Icons.cancel, color: AppColors.error, size: 18) : null),
                  ),
                  style: AppUI.fieldText(context).copyWith(letterSpacing: 0.8),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  onChanged: (v) {
                    // Any edit after a successful check undoes it, so a changed
                    // code can't slip past.
                    if (_codeValidated != null && v.trim() != _validatedCodeSnapshot) {
                      _codeValidated = null;
                      _codeValidationMsg = null;
                    }
                    setState(() {});
                  },
                  onFieldSubmitted: (_) => _validateActivationCode(),
                  validator: _vLicence,
                  ),
                ),
              ),
              SizedBox(width: 10.w),
              SizedBox(
                height: AppUI.controlHeight(context),
                child: ElevatedButton.icon(
                  key: const ValueKey('register-licence-check'),
                  style: AppUI.primary(context),
                  onPressed: (_validatingCode || _requestingCode) ? null : _validateActivationCode,
                  icon: _validatingCode
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(state == true ? Icons.verified : Icons.verified_outlined, size: 18),
                  label: Text(_validatingCode ? 'Checking…' : (state == true ? 'Verified' : 'Check Code')),
                ),
              ),
            ]),
            // a wrong code's reason is the field's own message; only "verified" shows here
            if (state == true && _codeValidationMsg != null) ...[
              SizedBox(height: 6.h),
              Text(
                _codeValidationMsg!,
                key: const ValueKey('register-licence-message'),
                style: AppUI.muted.copyWith(fontSize: 12.5.sp, fontWeight: FontWeight.w600, color: AppColors.primaryText),
              ),
            ],
            SizedBox(height: 2.h),
            TextButton.icon(
              key: const ValueKey('register-licence-request'),
              onPressed: _requestingCode ? null : _requestActivationCode,
              style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
              icon: _requestingCode
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const AppIcon.linear('sms', size: 15, color: AppColors.primary),
              label: Text(_requestingCode ? 'Sending…' : 'No code yet? Ask FIT School for one',
                  style: AppUI.label.copyWith(color: AppColors.primaryText)),
            ),
          ]),
        ),
      ]),
    );
  }

  /// The logo: a square to click, showing the picked picture.
  Widget _logoTile() {
    final size = 112.w < 92 ? 92.0 : 112.w;
    return Column(children: [
      InkWell(
        key: const ValueKey('register-logo'),
        onTap: _pickLogo,
        borderRadius: BorderRadius.circular(AppUI.cardRadius),
        child: Container(
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.fieldBg,
            borderRadius: BorderRadius.circular(AppUI.cardRadius),
            border: Border.all(color: _logoFile != null ? AppColors.primaryLine : AppColors.fieldBorder),
          ),
          child: _logoFile != null
              ? Padding(padding: const EdgeInsets.all(6), child: Image.file(_logoFile!, fit: BoxFit.contain))
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const AppIcon.linear('gallery-add', size: 26, color: AppColors.primary),
                  SizedBox(height: 6.h),
                  Text('Add Logo', style: AppUI.label.copyWith(color: AppColors.primaryText)),
                ]),
        ),
      ),
      SizedBox(height: 6.h),
      Text(_logoFile != null ? 'Click to change' : 'PNG or JPG', style: AppUI.muted.copyWith(fontSize: 11.5.sp)),
    ]);
  }

  // ── step 2: address & affiliation ─────────────────────────────────────────
  Widget _stepAddress() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppUI.sectionLabel('Address'),
        _text('Address Line 1', _address1Controller, 'Building and street',
            key: 'register-address1', required: true, icon: 'location', validator: (v) => _vRequiredMax(v, 60, 'Address')),
        SizedBox(height: 14.h),
        _formRow(context, [
          _text('Address Line 2', _address2Controller, 'Area or locality', key: 'register-address2', validator: (v) => _vOptionalMax(v, 60, 'Address')),
          _text('Address Line 3', _address3Controller, 'Landmark', key: 'register-address3', validator: (v) => _vOptionalMax(v, 60, 'Address')),
        ]),
        SizedBox(height: 14.h),
        _formRow(context, [
          _text('PIN Code', _pinCodeController, 'Enter the 6-digit PIN code',
              key: 'register-pin',
              required: true,
              keyboard: TextInputType.number,
              formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              validator: _vPincode),
          _text('City', _cityController, 'Enter the city', key: 'register-city', validator: (v) => _vOptionalMax(v, 50, 'City')),
          _text('State', _stateController, 'Enter the state', key: 'register-state', validator: (v) => _vOptionalMax(v, 35, 'State')),
          _text('Country', _countryController, 'Enter the country', key: 'register-country', validator: (v) => _vOptionalMax(v, 35, 'Country')),
        ]),
        SizedBox(height: 22.h),
        AppUI.sectionLabel('Affiliation'),
        _formRow(context, [
          _text('Board / Affiliation', _affiliationController, 'e.g. CBSE or State Board',
              key: 'register-affiliation', icon: 'award', validator: (v) => _vOptionalMax(v, 70, 'Affiliation')),
          _text('Affiliation No.', _affiliationNumberController, 'Enter the affiliation number',
              key: 'register-affiliation-no', validator: (v) => _vOptionalMax(v, 25, 'Affiliation number')),
          _dateField('Affiliated Since', _affiliationStartYear == null ? null : '${_affiliationStartYear!.year}', 'Select year',
              _pickAffiliationStartYear, key: 'register-affiliated-since'),
        ]),
      ]);

  // ── step 3: the academic year ─────────────────────────────────────────────
  Widget _stepYear() {
    final days = _yearStartDate == null || _yearEndDate == null ? null : _yearEndDate!.difference(_yearStartDate!).inDays + 1;
    // A new school's label is never typed: it is the start date's year and the
    // next one; put right after this frame if it was ever left different.
    final derived = _yearStartDate == null ? '' : '${_yearStartDate!.year}-${_yearStartDate!.year + 1}';
    if (!_editMode && _yearLabelController.text != derived) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editMode) return;
        setState(() => _yearLabelController.text = derived);
        // a read-only field never re-checks itself: clear an old "Enter the
        // year label" now that it is filled
        _formKeys[_currentStep].currentState?.validate();
      });
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _note(_editMode
          ? 'The school\'s data, receipts and reports are kept under this year, so it cannot be changed here.'
          : 'The school\'s data, receipts and reports are kept under this year, so it cannot be changed after setup. The year label is set from the start date.'),
      SizedBox(height: 18.h),
      _formRow(context, [
        _dateField('Starts On', _yearStartDate == null ? null : _formatDate(_yearStartDate!), 'Select the start date', _editMode ? null : _pickYearStart,
            key: 'register-year-start', required: !_editMode, validator: _editMode ? null : _vYearStart),
        _dateField('Ends On', _yearEndDate == null ? null : _formatDate(_yearEndDate!), 'Select the end date', _editMode ? null : _pickYearEnd,
            key: 'register-year-end', required: !_editMode, validator: _editMode ? null : _vYearEnd),
        _text('Year Label', _yearLabelController, 'Set from the start date',
            key: 'register-year-label',
            locked: true,
            help: _editMode ? null : 'Set from the start date',
            validator: _editMode ? null : _vYearLabel),
      ]),
      if (days != null && days > 0) ...[
        SizedBox(height: 16.h),
        Row(children: [
          const AppIcon.linear('calendar-tick', size: 16, color: AppColors.ink3),
          SizedBox(width: 8.w),
          Text('$days days, ${_kMonthNames[_yearStartDate!.month - 1]} ${_yearStartDate!.year} to ${_kMonthNames[_yearEndDate!.month - 1]} ${_yearEndDate!.year}',
              key: const ValueKey('register-year-span'), style: AppUI.muted),
        ]),
        if (_months().length <= 14) ...[SizedBox(height: 12.h), _monthStrip()],
      ],
    ]);
  }

  /// The first day of each month the year covers.
  List<DateTime> _months() {
    final s = _yearStartDate, e = _yearEndDate;
    if (s == null || e == null || e.isBefore(s)) return const [];
    return [for (var m = DateTime(s.year, s.month); !m.isAfter(e); m = DateTime(m.year, m.month + 1)) m];
  }

  /// The year's months in a row; a new calendar year is marked.
  Widget _monthStrip() {
    final ms = _months();
    return Row(key: const ValueKey('register-year-months'), children: [
      for (var i = 0; i < ms.length; i++)
        Expanded(
          child: Container(
            margin: EdgeInsets.only(right: i == ms.length - 1 ? 0 : 4.w),
            padding: EdgeInsets.symmetric(vertical: 8.h),
            decoration: BoxDecoration(
              color: AppColors.primaryTint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.primaryLine),
            ),
            child: Column(children: [
              Text(_kMonthNames[ms[i].month - 1].substring(0, 3).toUpperCase(),
                  maxLines: 1, style: AppUI.caps.copyWith(color: AppColors.primaryText)),
              Text(i == 0 || ms[i].month == 1 ? '${ms[i].year}' : '', maxLines: 1, style: AppUI.muted.copyWith(fontSize: 11.sp)),
            ]),
          ),
        ),
    ]);
  }

  static const _kMonthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

  // ── step 4: the admin login ───────────────────────────────────────────────
  Widget _stepAdmin() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.firstSetup != null) ...[
          _note('The school\'s Admin signs in on the Institution tab. The Super Admin has its own login, given on the first screen.'),
          SizedBox(height: 18.h),
        ],
        AppUI.sectionLabel('Admin'),
        _formRow(context, [
          _text('Admin Name', _adminNameController, 'Enter the full name',
              key: 'register-admin-name', required: true, icon: 'user', validator: (v) => _vRequiredMax(v, 50, 'Admin name')),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _fieldLabel('Designation *'),
            SizedBox(
              height: AppUI.controlHeight(context),
              child: AppDropdownField<String>(
                key: const ValueKey('register-admin-designation'),
                initialValue: _adminDesignation,
                dropdownColor: Colors.white,
                borderRadius: BorderRadius.circular(12),
                elevation: 6,
                decoration: _inputDec('Select designation', filled: true).copyWith(
                  prefixIcon: const AppIcon.linear('personalcard', size: 16, color: AppColors.textLight),
                ),
                icon: const Icon(Icons.arrow_drop_down, color: AppColors.textLight),
                style: AppUI.fieldText(context),
                items: _designationOptions.map((d) => DropdownMenuItem(value: d, child: Text(d, style: AppUI.fieldText(context)))).toList(),
                selectedItemBuilder: (context) =>
                    _designationOptions.map((d) => Align(alignment: Alignment.centerLeft, child: Text(d, style: AppUI.fieldText(context)))).toList(),
                onChanged: (v) => setState(() => _adminDesignation = v ?? 'Principal'),
                validator: (v) => v == null || v.isEmpty ? 'Select a designation' : null,
              ),
            ),
          ]),
        ]),
        SizedBox(height: 14.h),
        _formRow(context, [
          _text('Admin Email', _adminEmailController, 'Used to sign in',
              key: 'register-admin-email', required: true, icon: 'sms', keyboard: TextInputType.emailAddress, validator: _vEmail),
          _text('Admin Mobile', _adminPhoneController, 'Enter the 10-digit mobile number',
              key: 'register-admin-phone',
              required: true,
              icon: 'call',
              keyboard: TextInputType.phone,
              formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              validator: _vMobile10),
        ]),
        SizedBox(height: 22.h),
        AppUI.sectionLabel('Password'),
        _formRow(context, [
          _secret('Password', _passwordController, 'Enter a password', _obscurePassword, () => setState(() => _obscurePassword = !_obscurePassword),
              key: 'register-password', help: 'At least 8 characters', validator: _vPassword),
          _secret('Confirm Password', _confirmPasswordController, 'Enter it again', _obscureConfirm, () => setState(() => _obscureConfirm = !_obscureConfirm),
              key: 'register-confirm', validator: (v) => v != _passwordController.text ? 'Passwords do not match' : null),
        ]),
      ]);

  // ── field helpers ─────────────────────────────────────────────────────────
  /// A labelled text field. [locked] = shown but not editable (edit mode).
  Widget _text(String label, TextEditingController c, String hint,
      {required String key,
      bool required = false,
      bool locked = false,
      String? icon,
      String? help,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters,
      ValueChanged<String>? onChanged,
      String? Function(String?)? validator}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _fieldLabel(required ? '$label *' : label),
      TextFormField(
        key: ValueKey(key),
        controller: c,
        readOnly: locked,
        enabled: !locked,
        keyboardType: keyboard,
        inputFormatters: formatters,
        style: AppUI.fieldText(context),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        onChanged: (v) {
          onChanged?.call(v);
          setState(() {});
        },
        validator: validator,
        decoration: _inputDec(hint, filled: c.text.trim().isNotEmpty).copyWith(
          errorMaxLines: 2,
          helperText: help,
          helperMaxLines: 2,
          prefixIcon: icon == null ? null : AppIcon.linear(icon, size: 16, color: AppColors.textLight),
        ),
      ),
    ]);
  }

  /// A password field with its show / hide eye.
  Widget _secret(String label, TextEditingController c, String hint, bool obscure, VoidCallback toggle,
      {required String key, String? help, required String? Function(String?) validator}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _fieldLabel('$label *'),
      TextFormField(
        key: ValueKey(key),
        controller: c,
        obscureText: obscure,
        style: AppUI.fieldText(context),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        onChanged: (_) => setState(() {}),
        validator: validator,
        decoration: _inputDec(hint, filled: c.text.isNotEmpty).copyWith(
          errorMaxLines: 2,
          helperText: help,
          prefixIcon: const AppIcon.linear('lock', size: 16, color: AppColors.textLight),
          // a tight tap target: IconButton's 48 x 48 gets clipped in the field
          suffixIcon: InkWell(
            onTap: toggle,
            customBorder: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: AppIcon(obscure ? 'eye-slash' : 'eye', size: 18, color: AppColors.textLight),
            ),
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        ),
      ),
    ]);
  }

  /// A date shown as a field; a click picks it. [validator] gives its message.
  Widget _dateField(String label, String? value, String hint, Future<void> Function()? pick,
      {required String key, bool required = false, String? Function()? validator}) {
    return FormField<void>(
      key: ValueKey(key),
      validator: validator == null ? null : (_) => validator(),
      builder: (state) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _fieldLabel(required ? '$label *' : label),
        InkWell(
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          onTap: pick == null
              ? null
              : () async {
                  await pick();
                  if (state.hasError) state.validate();
                },
          child: InputDecorator(
            isEmpty: value == null,
            decoration: _inputDec(hint, filled: value != null).copyWith(
              enabled: pick != null,
              errorText: state.errorText,
              errorMaxLines: 2,
              suffixIcon: const AppIcon.linear('calendar-1', size: 18, color: AppColors.textLight),
            ),
            child: Text(value ?? '', style: AppUI.fieldText(context).copyWith(color: pick == null ? AppColors.ink3 : null)),
          ),
        ),
      ]),
    );
  }

  /// Yes / No as two halves of one control.
  Widget _yesNo(String label, String value, ValueChanged<String> onChanged) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _fieldLabel(label),
      Container(
        height: AppUI.controlHeight(context),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.segmentBg,
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          border: Border.all(color: AppColors.fieldBorder),
        ),
        child: Row(children: [
          for (final v in const ['Yes', 'No'])
            Expanded(
              child: InkWell(
                key: ValueKey('register-recognized-$v'),
                borderRadius: BorderRadius.circular(AppUI.controlRadius - 3),
                onTap: () => onChanged(v),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == v ? AppColors.card : null,
                    borderRadius: BorderRadius.circular(AppUI.controlRadius - 3),
                    border: Border.all(color: value == v ? AppColors.primaryLine : Colors.transparent),
                  ),
                  child: Text(v, style: AppUI.label.copyWith(color: value == v ? AppColors.primaryText : AppColors.ink3)),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }

  /// A short explanation in a tinted box.
  Widget _note(String text) => Container(
        padding: EdgeInsets.all(12.w),
        decoration: BoxDecoration(
          color: AppColors.primaryTint,
          borderRadius: BorderRadius.circular(AppUI.controlRadius),
          border: Border.all(color: AppColors.primaryLine),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const AppIcon.linear('info-circle', size: 18, color: AppColors.primary),
          SizedBox(width: 10.w),
          Expanded(child: Text(text, style: AppUI.body.copyWith(fontSize: 13.sp))),
        ]),
      );

  // Kit label above a field; a trailing " *" becomes the kit's red marker.
  Widget _fieldLabel(String label) {
    return label.endsWith(' *')
        ? AppUI.fieldLabel(label.substring(0, label.length - 2), required: true)
        : AppUI.fieldLabel(label);
  }

  // Renders [fields] as a Row on desktop and stacks them vertically on mobile.
  Widget _formRow(BuildContext context, List<Widget> fields, {double gap = 14, List<int>? flexes}) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    if (isMobile) {
      final children = <Widget>[];
      for (var i = 0; i < fields.length; i++) {
        children.add(fields[i]);
        if (i < fields.length - 1) children.add(SizedBox(height: gap));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    }
    final children = <Widget>[];
    for (var i = 0; i < fields.length; i++) {
      children.add(Expanded(flex: flexes != null && i < flexes.length ? flexes[i] : 1, child: fields[i]));
      if (i < fields.length - 1) children.add(SizedBox(width: gap));
    }
    // top-aligned: a field with a help line under it keeps its label level
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  // ── Validators (mapped to public.institution column types) ───
  String? _vRequiredMax(String? v, int max, String label) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return '$label is required';
    if (s.length > max) return '$label can be at most $max characters';
    return null;
  }
  String? _vOptionalMax(String? v, int max, String label) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return null;
    if (s.length > max) return '$label can be at most $max characters';
    return null;
  }
  String? _vEmail(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Email is required';
    if (!RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$').hasMatch(s)) return 'Enter a valid email address';
    return null;
  }
  String? _vMobile10(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter a mobile number';
    if (s.length != 10) return 'Enter a 10-digit mobile number';
    return null;
  }
  String? _vPincode(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter a PIN code';
    if (s.length != 6) return 'Enter a 6-digit PIN code';
    return null;
  }
  String? _vPassword(String? v) {
    final s = v ?? '';
    if (s.isEmpty) return 'Password is required';
    if (s.length < 8) return 'Password must be at least 8 characters';
    return null;
  }
  /// With the year it names the year's data (short name + 20262027, at most
  /// 20 characters): letters and digits only, up to 12, a letter first.
  String? _vShortName(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Short name is required';
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(s)) return 'Letters and digits only, starting with a letter (no spaces)';
    if (s.length > 12) return 'Short name can be at most 12 characters';
    return null;
  }
  String? _vLicence(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter the licence code';
    // checked and refused (the text is unchanged since: an edit clears this)
    if (_codeValidated == false) return _codeValidationMsg ?? 'This licence code is not valid';
    if (_codeValidated != true || s != _validatedCodeSnapshot) return 'Check the licence code before going on';
    return null;
  }
  /// '2026-2027': the second year follows the first.
  String? _vYearLabel(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter the year label';
    final m = RegExp(r'^(\d{4})-(\d{4})$').firstMatch(s);
    if (m == null || int.parse(m[2]!) != int.parse(m[1]!) + 1) return 'Use the form 2026-2027';
    return null;
  }
  String? _vYearStart() => _yearStartDate == null ? 'Pick the start date' : null;
  String? _vYearEnd() {
    if (_yearEndDate == null) return 'Pick the end date';
    if (_yearStartDate != null && !_yearEndDate!.isAfter(_yearStartDate!)) return 'The end date must be after the start date';
    return null;
  }

  // The kit field. [filled] gives the accent edge once the field holds a
  // value. Callers add small prefix/suffix AppIcons, so keep a tight slot.
  InputDecoration _inputDec(String hint, {bool filled = false}) {
    return AppUI.field(context, hint, filled: filled).copyWith(
      suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 16),
      prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 16),
    );
  }
}
