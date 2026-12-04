import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/fit_school_office.dart';
import '../utils/app_text.dart';
import '../utils/app_theme.dart';
import 'app_ui.dart';

/// True when [e] (or an Edge Function answer's [status]) says the function is
/// not on this project at all: a new school's own database has no Edge
/// Functions until they are deployed (the setup script makes only the
/// database).
bool isMissingEdgeFunction(Object? e, {int? status}) {
  if (status == 404) return true;
  final s = '${e ?? ''}'.toLowerCase();
  return s.contains('requested function was not found') ||
      (s.contains('functionexception') && s.contains('404')) ||
      s.contains('status: 404');
}

/// A request for FIT School the app could not send itself (a licence code,
/// a PC code ...): [lines] ready to email (opens the PC's email app) or copy.
/// Keys: '$keyPrefix-office' (the dialog), '$keyPrefix-copy', '$keyPrefix-email'.
Future<void> showAskOfficeDialog(
  BuildContext context, {
  required String title,
  required String intro,
  required String subject,
  required List<String> lines,
  required String keyPrefix,
}) async {
  final details = lines.where((l) => l.trim().isNotEmpty).join('\n');
  final body = '$intro\n\n$details\n';
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: ValueKey('$keyPrefix-office'),
      title: Text(title),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              'This school\'s server cannot send the request by itself yet. Email these details to FIT School '
              '($kFitSchoolOfficeEmail); the reply comes back to the email given.',
              style: AppUI.muted),
          SizedBox(height: 12.h),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(12.w),
            decoration: BoxDecoration(
              color: AppColors.sunken,
              borderRadius: BorderRadius.circular(AppUI.controlRadius),
              border: Border.all(color: AppColors.line),
            ),
            child: SelectableText(details, style: AppUI.body.copyWith(height: 1.5)),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text(AppText.close)),
        OutlinedButton.icon(
          key: ValueKey('$keyPrefix-copy'),
          style: AppUI.secondary(ctx),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: '$subject\n\n$details'));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Details copied.')));
            }
          },
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('Copy details'),
        ),
        ElevatedButton.icon(
          key: ValueKey('$keyPrefix-email'),
          style: AppUI.primary(ctx),
          onPressed: () async {
            final uri = Uri.parse('mailto:$kFitSchoolOfficeEmail'
                '?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}');
            final opened = await launchUrl(uri);
            if (!opened && ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                content: Text('No email app opened on this PC. Use Copy details and send them from your email.'),
                backgroundColor: AppColors.warning,
              ));
            }
          },
          icon: const Icon(Icons.mail_outline, size: 18),
          label: const Text('Email FIT School'),
        ),
      ],
    ),
  );
}

/// What Forgot Password says when this school's server has no password-reset
/// function yet (a new school's project before its Edge Functions are
/// deployed), instead of a bare "Server error (404)".
const String kResetNotSetUp = 'Password reset by SMS is not set up on this school\'s server yet. '
    'Ask FIT School ($kFitSchoolOfficeEmail) to reset the password.';
