import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/widgets/dialog_guard.dart';

/// Popups stay open on a click outside them (user, 2026-11-25: "make all popup
/// responsive when i click outside its closing").
void main() {
  Future<void> app(WidgetTester t, void Function(BuildContext) open) async {
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [DialogGuard.instance],
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(key: const ValueKey('open'), onPressed: () => open(context), child: const Text('Open')),
          ),
        ),
      ),
    ));
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
  }

  void dayDialog(BuildContext context, {bool dismissible = true}) {
    showDialog<void>(
      context: context,
      barrierDismissible: dismissible,
      builder: (ctx) => AlertDialog(
        title: const Text('Wed, 25-Nov-2026'),
        content: const SizedBox(width: 300, child: TextField(key: ValueKey('note'))),
        actions: [
          IconButton(key: const ValueKey('x'), onPressed: () => Navigator.maybePop(ctx), icon: const Icon(Icons.close)),
          TextButton(key: const ValueKey('cancel'), onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ],
      ),
    );
  }

  final title = find.text('Wed, 25-Nov-2026');
  final ring = find.byKey(const ValueKey('dialog-guard-ring'));

  testWidgets('a click outside keeps the popup and what was typed; a ring answers', (t) async {
    await app(t, dayDialog);
    await t.enterText(find.byKey(const ValueKey('note')), 'Diwali');
    await t.tapAt(const Offset(10, 10));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(title, findsOneWidget);
    expect(find.text('Diwali'), findsOneWidget);
    expect(ring, findsOneWidget);
    await t.pumpAndSettle();
    expect(ring, findsNothing);
    expect(title, findsOneWidget);
  });

  testWidgets('Esc still closes, even right after a click outside', (t) async {
    await app(t, dayDialog);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(title, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(title, findsNothing);
  });

  testWidgets('Cancel closes', (t) async {
    await app(t, dayDialog);
    await t.tap(find.byKey(const ValueKey('cancel')));
    await t.pumpAndSettle();
    expect(title, findsNothing);
  });

  testWidgets('a close button that asks to "maybe pop" still closes', (t) async {
    await app(t, dayDialog);
    await t.tap(find.byKey(const ValueKey('x')));
    await t.pumpAndSettle();
    expect(title, findsNothing);
  });

  testWidgets('a popup that could never be clicked away is left alone (no ring)', (t) async {
    await app(t, (c) => dayDialog(c, dismissible: false));
    await t.tapAt(const Offset(10, 10));
    await t.pump(const Duration(milliseconds: 100));
    expect(title, findsOneWidget);
    expect(ring, findsNothing);
  });

  testWidgets("the popup's own guard still has its say on Esc", (t) async {
    await app(
      t,
      (c) => showDialog<void>(
        context: c,
        builder: (ctx) => const PopScope(canPop: false, child: AlertDialog(title: Text('Guarded'))),
      ),
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Guarded'), findsOneWidget);
  });

  testWidgets('the date picker stays open on a click outside; Cancel closes it', (t) async {
    await app(t, (c) => showDatePicker(context: c, initialDate: DateTime(2026, 11, 25), firstDate: DateTime(2026), lastDate: DateTime(2027)));
    final picker = find.byType(DatePickerDialog);
    expect(picker, findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(picker, findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(picker, findsNothing);
  });

  testWidgets('menus are not popups: they still close on a click outside', (t) async {
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [DialogGuard.instance],
      home: Scaffold(
        body: Center(
          child: PopupMenuButton<int>(
            key: const ValueKey('menu'),
            itemBuilder: (_) => const [PopupMenuItem(value: 1, child: Text('One'))],
          ),
        ),
      ),
    ));
    await t.tap(find.byKey(const ValueKey('menu')));
    await t.pumpAndSettle();
    expect(find.text('One'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(find.text('One'), findsNothing);
  });

  testWidgets('a popup on a popup: a click outside the top one keeps both', (t) async {
    await app(t, (c) {
      showDialog<void>(
        context: c,
        builder: (ctx) => AlertDialog(
          title: const Text('First'),
          actions: [
            TextButton(
              key: const ValueKey('more'),
              onPressed: () => showDialog<void>(context: ctx, builder: (_) => const AlertDialog(title: Text('Second'))),
              child: const Text('More'),
            ),
          ],
        ),
      );
    });
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
    expect(find.text('First'), findsOneWidget);
  });
}
