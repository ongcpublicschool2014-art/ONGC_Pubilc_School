import 'package:flutter/material.dart';

import '../utils/app_theme.dart';
import 'app_icon.dart';

// The pieces of a sidebar menu row shared by the institution menu
// (dashboard_screen.dart) and the Super Admin menu (super_admin_dashboard.dart),
// so both menus look and behave the same (user, 2026-12-01: "redesign super
// admin"; the "menu attraction" look of 2026-11-26).

/// Tells a menu row whether the mouse is on it, so the row can lift onto a
/// card. Kept per row: hovering never rebuilds the whole dashboard.
class MenuHover extends StatefulWidget {
  final Widget Function(bool hovered) builder;
  const MenuHover({required this.builder});

  @override
  State<MenuHover> createState() => _MenuHoverState();
}

class _MenuHoverState extends State<MenuHover> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _on = true),
        onExit: (_) => setState(() => _on = false),
        child: widget.builder(_on),
      );
}

/// The coloured icon tile in front of a top-level menu row: a soft tile in
/// the group's colour, filled solid under the mouse, and a light glassy
/// tile on the teal pill of the open page.
class MenuIconTile extends StatelessWidget {
  final String icon;
  final Color tone;
  final double size;
  final double iconSize;
  final bool active;
  final bool hovered;

  const MenuIconTile({
    required this.icon,
    required this.tone,
    required this.size,
    required this.iconSize,
    required this.active,
    required this.hovered,
  });

  @override
  Widget build(BuildContext context) {
    final filled = active || hovered;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active
            ? AppColors.onPrimary.withValues(alpha: 0.16)
            : (hovered ? tone : tone.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(
          color: active ? AppColors.onPrimary.withValues(alpha: 0.28) : tone.withValues(alpha: hovered ? 0 : 0.18),
        ),
      ),
      child: AppIcon(
        icon,
        style: AppIconStyle.linear,
        size: iconSize,
        color: filled ? AppColors.onPrimary : tone,
      ),
    );
  }
}
