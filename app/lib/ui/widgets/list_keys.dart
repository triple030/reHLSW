import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/letter_jump.dart';
import '../../core/mono.dart';
import 'controls.dart' show Pointer;

/// Keys of a simple list (old app `NameList`, 13 S19b): arrows, Page Up/Down (9 rows), Home, End; letters type ahead: the
/// next entry starting with what was typed in the last second, the same letter again goes on to the next one. A click
/// into the list gives it the keyboard.
class ListKeys extends StatefulWidget {
  const ListKeys({super.key, required this.names, required this.selected, required this.onSelect, required this.child, this.controller, this.rowHeight});

  /// The shown name of each row, in order.
  final List<String> names;

  /// The selected row, -1 for none.
  final int selected;
  final void Function(int index) onSelect;
  final Widget child;

  /// With [rowHeight]: the chosen row is scrolled into view.
  final ScrollController? controller;
  final double? rowHeight;

  @override
  State<ListKeys> createState() => _ListKeysState();
}

class _ListKeysState extends State<ListKeys> {
  final FocusNode _focus = FocusNode();
  String _typed = '';
  // long before the first key (a negative running time)
  Duration _typedAt = const Duration(days: -1);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _go(int i) {
    widget.onSelect(i);
    final c = widget.controller, h = widget.rowHeight;
    if (c != null && h != null && c.hasClients) {
      final top = i * h, view = c.position.viewportDimension;
      if (top < c.offset) {
        c.jumpTo(top);
      } else if (top + h > c.offset + view) {
        c.jumpTo((top + h - view).clamp(0, c.position.maxScrollExtent));
      }
    }
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final count = widget.names.length;
    if (count == 0) return KeyEventResult.ignored;
    final cur = widget.selected;
    final k = e.logicalKey;
    final step = switch (k) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.pageDown => 9,
      LogicalKeyboardKey.pageUp => -9,
      _ => 0,
    };
    if (step != 0) {
      _go(((cur < 0 ? (step > 0 ? -1 : 0) : cur) + step).clamp(0, count - 1));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home || k == LogicalKeyboardKey.end) {
      _go(k == LogicalKeyboardKey.home ? 0 : count - 1);
      return KeyEventResult.handled;
    }
    final ch = e.character;
    if (ch == null || ch.length != 1 || ch.trim().isEmpty || HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final now = monoNow();
    if ((now - _typedAt).inMilliseconds > 1000) _typed = '';
    _typedAt = now;
    final same = _typed.isNotEmpty && _typed.toLowerCase().split('').every((c) => c == ch.toLowerCase());
    _typed += ch;
    final want = (same ? ch : _typed).toLowerCase();
    // one rule with menus and lists (letterJump starts after its from: typed on, the current row counts too)
    final i = letterJump(count, same || cur < 0 ? cur : cur - 1, want, (i) => widget.names[i]);
    if (i != null) {
      _go(i);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    onKeyEvent: _key,
    child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => _focus.requestFocus(), child: widget.child),
  );
}

/// Pointer hover and tap for a row inside [ListKeys]: keeps keyboard focus on the enclosing list
/// instead of creating a separate Tab stop for every row.
class ListRowTap extends StatefulWidget {
  const ListRowTap({super.key, required this.onTap, required this.builder});

  final VoidCallback onTap;
  final Widget Function(BuildContext context, Pointer state) builder;

  @override
  State<ListRowTap> createState() => _ListRowTapState();
}

class _ListRowTapState extends State<ListRowTap> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final state = _down ? Pointer.pressed : (_hover ? Pointer.hover : Pointer.rest);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) {
          setState(() => _down = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _down = false),
        child: widget.builder(context, state),
      ),
    );
  }
}
