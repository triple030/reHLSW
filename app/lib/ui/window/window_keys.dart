import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart';
import '../widgets/controls.dart' show DialogEscapes;

/// Keys a window takes wherever the keyboard focus is in its view: a part of it, or the view's own node above the
/// window, which has the focus while no part has it (05 L2f: F5 and F6 of the Servers window, every look). The window
/// puts its actions at each build; a key without an action is left to others.
class WindowKeys {
  final Map<LogicalKeyboardKey, VoidCallback?> _on = <LogicalKeyboardKey, VoidCallback?>{};
  final Map<LogicalKeyboardKey, VoidCallback?> _shift = <LogicalKeyboardKey, VoidCallback?>{};
  final Map<LogicalKeyboardKey, VoidCallback?> _ctrl = <LogicalKeyboardKey, VoidCallback?>{};
  final Map<LogicalKeyboardKey, VoidCallback?> _ctrlShift = <LogicalKeyboardKey, VoidCallback?>{};

  /// [key] alone (no Ctrl, Alt, Shift or Win) runs [action]; null: not taken.
  void set(LogicalKeyboardKey key, VoidCallback? action) => _on[key] = action;

  /// Shift+[key] (no Ctrl, Alt or Win) runs [action]; null: not taken.
  void setShift(LogicalKeyboardKey key, VoidCallback? action) => _shift[key] = action;

  /// Ctrl+[key] (no Alt, Shift or Win) runs [action]; null: not taken.
  void setCtrl(LogicalKeyboardKey key, VoidCallback? action) => _ctrl[key] = action;

  /// Ctrl+Shift+[key] (no Alt or Win) runs [action]; null: not taken.
  void setCtrlShift(LogicalKeyboardKey key, VoidCallback? action) => _ctrlShift[key] = action;

  /// Every action gone (the window closed).
  void clear() {
    _on.clear();
    _shift.clear();
    _ctrl.clear();
    _ctrlShift.clear();
  }

  /// For the view's own [Focus]: events of its parts come here when they leave them.
  KeyEventResult handle(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final kb = HardwareKeyboard.instance;
    if (kb.isAltPressed || (kb.isMetaPressed && !commandIsMeta)) {
      return KeyEventResult.ignored;
    }
    // a dialog over the page has the keys; on the desktop it is a window of its own
    final ctx = node.context;
    if (!hostHasDesktop && ctx != null && DialogEscapes.anyOpen(View.maybeOf(ctx)?.viewId ?? 0)) {
      return KeyEventResult.ignored;
    }
    final VoidCallback? f;
    if (commandPressed) {
      f = kb.isShiftPressed ? _ctrlShift[e.logicalKey] : _ctrl[e.logicalKey];
    } else {
      f = kb.isShiftPressed ? _shift[e.logicalKey] : _on[e.logicalKey];
    }
    if (f == null) {
      return KeyEventResult.ignored;
    }
    f();
    return KeyEventResult.handled;
  }

  /// The keys of the view [context] is in; null outside a view that has them (tests of a part alone).
  static WindowKeys? of(BuildContext context) => context.getInheritedWidgetOfExactType<WindowKeysScope>()?.keys;
}

/// Hands the view's [WindowKeys] to its window.
class WindowKeysScope extends InheritedWidget {
  const WindowKeysScope({super.key, required this.keys, required super.child});

  final WindowKeys keys;

  @override
  bool updateShouldNotify(WindowKeysScope old) => old.keys != keys;
}
