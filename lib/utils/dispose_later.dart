import 'package:flutter/foundation.dart';

/// Dispose a popup's controller once the popup has finished closing.
///
/// `await showDialog(...)` returns as soon as the popup starts to close, but
/// its closing animation keeps drawing the popup -- and its text boxes -- for
/// a few more frames. Disposing the controller at once made those frames touch
/// a dead controller and turned the whole window red ("TextEditingController
/// was used after being disposed"; user, 2026-12-14: Admission Entry > Add
/// Sibling > Esc). The delay outlasts the closing animation.
void disposeAfterPopup(ChangeNotifier c) =>
    Future<void>.delayed(const Duration(milliseconds: 600), c.dispose);
