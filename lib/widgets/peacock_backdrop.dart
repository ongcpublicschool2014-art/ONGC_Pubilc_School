import 'package:flutter/material.dart';

import '../utils/app_theme.dart';
import 'app_icon.dart';
import 'app_ui.dart';

/// The school painting under a light wash, as on the splash and sign-in
/// (user, 2026-11-25: "background not matched" -- the first-run screens were
/// dark teal). [wash] = how much of the paper colour lies over the picture.
class SchoolPainting extends StatelessWidget {
  final double wash;
  const SchoolPainting({super.key, this.wash = 0.5});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Stack(fit: StackFit.expand, children: [
          Image.asset(
            'assets/images/login_bg.jpg',
            fit: BoxFit.cover,
            alignment: const Alignment(0, 0.3),
            errorBuilder: (_, __, ___) => const ColoredBox(color: AppColors.loginBg),
          ),
          ColoredBox(color: AppColors.loginBg.withValues(alpha: wash)),
        ]),
      );
}

/// The background of the first-run screens before sign-in (Set Up FIT School,
/// Activate This PC): the school painting as on the sign-in screen, and the
/// FIT School brand top-left. [child] is centred and scrolls when the window
/// is short.
class PeacockBackdrop extends StatelessWidget {
  final Widget child;
  const PeacockBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.loginBg,
      body: Stack(fit: StackFit.expand, children: [
        const SchoolPainting(),
        SafeArea(
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(28, 22, 28, 0),
              child: Row(children: [PeacockBrand(), Spacer()]),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                  child: child,
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Logo on a cream plate with a marigold ring, and "FIT School".
class PeacockBrand extends StatelessWidget {
  final double logo;
  const PeacockBrand({super.key, this.logo = 44});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: logo,
          height: logo,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.gold, width: 2),
          ),
          child: Image.asset('assets/images/app_logo_mark.png', fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const AppIcon('teacher', color: AppColors.primary, size: 16)),
        ),
        const SizedBox(width: 10),
        Text.rich(TextSpan(children: [
          TextSpan(text: 'FIT ', style: AppFonts.heading(size: 20, weight: FontWeight.w700, color: AppColors.primaryDark)),
          TextSpan(text: 'School', style: AppFonts.heading(size: 20, weight: FontWeight.w700, color: AppColors.goldDark)),
        ])),
      ]);
}

/// The card on a [PeacockBackdrop]: the kit card with a marigold top edge,
/// an icon on a gold-ringed plate and a Fraunces title.
class PeacockCard extends StatelessWidget {
  final double width;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const PeacockCard({
    super.key,
    required this.width,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(28, 24, 28, 28),
  });

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        clipBehavior: Clip.antiAlias,
        decoration: AppUI.card().copyWith(
          boxShadow: [BoxShadow(color: AppColors.primaryDark.withValues(alpha: 0.18), blurRadius: 40, spreadRadius: -6, offset: const Offset(0, 18))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(height: 5, color: AppColors.gold),
          Padding(
            padding: padding,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: AppColors.goldSoft,
                    borderRadius: BorderRadius.circular(AppUI.controlRadius),
                    border: Border.all(color: AppColors.goldLine),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 26, color: AppColors.goldInk),
                ),
              ),
              const SizedBox(height: 12),
              Text(title, textAlign: TextAlign.center, style: AppFonts.heading(size: 26, height: 1.15)),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(subtitle!, textAlign: TextAlign.center, style: AppUI.muted),
              ],
              const SizedBox(height: 16),
              child,
            ]),
          ),
        ]),
      );
}
