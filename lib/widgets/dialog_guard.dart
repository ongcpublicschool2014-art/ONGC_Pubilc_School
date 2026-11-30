import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/app_theme.dart';

/// Popups stay open when the user clicks outside them (user, 2026-11-25:
/// "make all popup responsive when i click outside its closing" -- a click
/// beside the calendar's day popup threw away what was typed in it).
///
/// Every dialog (showDialog, showGeneralDialog, the date and time pickers) is
/// guarded here, in one place, through MaterialApp.navigatorObservers:
///   * a click on the dimmed area around a popup no longer closes it; the
///     popup answers with a short marigold ring round itself instead;
///   * Esc, Cancel, Close and the popup's own buttons close it as before (a
///     close button that asks the navigator to "maybe pop" works too);
///   * a popup's own guard (PopScope) still has its say;
///   * menus and dropdowns are not dialogs and still close on an outside click;
///   * popups opened with barrierDismissible: false are left as they are.
class DialogGuard extends NavigatorObserver {
  DialogGuard._() {
    _Input.ensure();
  }

  /// The one guard, given to MaterialApp.navigatorObservers.
  static final DialogGuard instance = DialogGuard._();

  final Map<Route<dynamic>, _StayOpen> _guards = {};

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is RawDialogRoute && route.barrierDismissible && !_guards.containsKey(route)) {
      _Input.ensure();
      final guard = _StayOpen(route);
      _guards[route] = guard;
      route.registerPopEntry(guard);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _drop(oldRoute);
    if (newRoute != null) didPush(newRoute, null);
  }

  void _drop(Route<dynamic> route) {
    final guard = _guards.remove(route);
    if (guard == null) return;
    guard.dispose();
    if (route is ModalRoute) route.unregisterPopEntry(guard);
  }
}

/// The last pointer press, forgotten once a key is pressed (so Esc after a
/// click outside still closes). [seq] counts presses, so a popup only reacts
/// to presses made after it opened.
abstract final class _Input {
  static bool _on = false;
  static PointerDownEvent? lastDown;
  static int seq = 0;

  static void ensure() {
    // the key handler again on every popup: HardwareKeyboard.clearState()
    // (tests) drops every handler; removing first keeps it to one
    HardwareKeyboard.instance
      ..removeHandler(_onKey)
      ..addHandler(_onKey);
    if (_on) return;
    _on = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) {
        lastDown = event;
        seq++;
      }
    });
  }

  static bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) lastDown = null;
    return false;
  }
}

/// Keeps one popup open against a click outside it.
class _StayOpen extends PopEntry<Object?> {
  _StayOpen(this.route) : _openedAt = _Input.seq;

  final ModalRoute<dynamic> route;
  final int _openedAt;
  late final _canPop = _LiveFlag(() => !_clickedOutside());
  OverlayEntry? _ring;

  @override
  ValueListenable<bool> get canPopNotifier => _canPop;

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop && _clickedOutside()) _showRing();
  }

  /// The close attempt came from a press outside the popup: the last input
  /// was a press made after it opened, and the popup was not under it.
  bool _clickedOutside() {
    final down = _Input.lastDown;
    if (down == null || _Input.seq <= _openedAt) return false;
    final page = route.subtreeContext?.findRenderObject();
    if (page == null || !page.attached) return false;
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, down.position, down.viewId);
    return !hit.path.any((e) => e.target == page);
  }

  /// A short marigold ring round the popup's card: "still open".
  void _showRing() {
    final overlay = route.navigator?.overlay;
    final page = route.subtreeContext;
    final overlayBox = overlay?.context.findRenderObject();
    if (overlay == null || page == null || overlayBox is! RenderBox) return;
    final card = _card(page);
    final box = card?.findRenderObject();
    if (card == null || box is! RenderBox || !box.attached || !box.hasSize) return;
    final rect = MatrixUtils.transformRect(box.getTransformTo(overlayBox), Offset.zero & box.size);
    final shape = card.widget is Material ? (card.widget as Material).shape : null;
    final radius = shape is RoundedRectangleBorder ? shape.borderRadius.resolve(TextDirection.ltr).topLeft.x : 16.0;

    _ring?.remove();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _Ring(
        rect: rect,
        radius: radius,
        onDone: () {
          if (_ring == entry) _ring = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _ring = entry;
    overlay.insert(entry);
  }

  /// The popup's card: the first non-transparent Material in it.
  static Element? _card(BuildContext page) {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      final w = e.widget;
      if (w is Material && w.type != MaterialType.transparency) {
        found = e;
        return;
      }
      e.visitChildren(visit);
    }

    page.visitChildElements(visit);
    return found;
  }

  void dispose() {
    final ring = _ring;
    _ring = null;
    if (ring != null && ring.mounted) ring.remove();
  }
}

/// canPop worked out when it is asked for (the route asks while handling a
/// close attempt), not stored.
class _LiveFlag implements ValueListenable<bool> {
  _LiveFlag(this._read);
  final bool Function() _read;

  @override
  bool get value => _read();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _Ring extends StatefulWidget {
  const _Ring({required this.rect, required this.radius, required this.onDone});
  final Rect rect;
  final double radius;
  final VoidCallback onDone;

  @override
  State<_Ring> createState() => _RingState();
}

class _RingState extends State<_Ring> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 650))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    })
    ..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const room = 24.0; // space round the card for the ring and its glow
    return Positioned.fromRect(
      rect: widget.rect.inflate(room),
      child: IgnorePointer(
        child: CustomPaint(
          key: const ValueKey('dialog-guard-ring'),
          painter: _RingPainter(_c, widget.radius, room),
        ),
      ),
    );
  }
}

/// Strokes only (a blurred glow and a crisp ring) just outside the card, so
/// nothing is painted over what is in it.
class _RingPainter extends CustomPainter {
  _RingPainter(this.t, this.radius, this.room) : super(repaint: t);
  final Animation<double> t;
  final double radius;
  final double room;

  @override
  void paint(Canvas canvas, Size size) {
    // two quick pulses
    final a = math.sin(t.value * math.pi * 2).abs();
    final spread = 3 + 4 * a;
    final card = (Offset.zero & size).deflate(room);
    final ring = RRect.fromRectAndRadius(card.inflate(spread), Radius.circular(radius + spread));
    canvas.drawRRect(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = AppColors.gold.withValues(alpha: 0.4 * a)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawRRect(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = AppColors.gold.withValues(alpha: 0.35 + 0.65 * a),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.radius != radius || old.room != room;
}
