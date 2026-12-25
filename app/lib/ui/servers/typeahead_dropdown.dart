import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Incremental keyboard type-ahead matcher for dropdowns and combo boxes.
class TypeaheadMatcher {
  TypeaheadMatcher({
    DateTime Function()? now,
    this.timeout = const Duration(milliseconds: 700),
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration timeout;

  String _buffer = '';
  DateTime? _lastAt;

  /// Current active search buffer (for diagnostics/tests).
  String get buffer => _buffer;

  void reset() {
    _buffer = '';
    _lastAt = null;
  }

  /// Processes one typed character [ch] and returns the matched choice from [choices], or null if none matched.
  String? onChar(
    String ch,
    List<String> choices, {
    required String current,
    String Function(String choice)? labelOf,
  }) {
    if (choices.isEmpty || ch.isEmpty) {
      return null;
    }
    final char = ch.toLowerCase();
    if (char.trim().isEmpty) {
      return null;
    }
    final now = _now();
    final expired = _lastAt == null || now.difference(_lastAt!) > timeout;
    final repeatedSingle = !expired && _buffer.length == 1 && _buffer == char;
    _lastAt = now;

    String textOf(String c) => (labelOf?.call(c) ?? c).trimLeft().toLowerCase();

    if (repeatedSingle) {
      // Pressing the same letter repeatedly cycles to the next entry starting with that letter.
      final curIdx = choices.indexOf(current);
      final n = choices.length;
      for (var step = 1; step <= n; step++) {
        final idx = (curIdx + step) % n;
        if (textOf(choices[idx]).startsWith(char)) {
          return choices[idx];
        }
      }
      return null;
    }

    _buffer = expired ? char : '$_buffer$char';
    for (final c in choices) {
      if (textOf(c).startsWith(_buffer)) {
        return c;
      }
    }
    // Fall back to starting a fresh prefix when the extended buffer has no match.
    if (_buffer.length > 1) {
      _buffer = char;
      for (final c in choices) {
        if (textOf(c).startsWith(char)) {
          return c;
        }
      }
    }
    return null;
  }
}

/// Focusable wrapper adding keyboard type-ahead jump and arrow navigation to any dropdown trigger.
class TypeaheadDropdown extends StatefulWidget {
  const TypeaheadDropdown({
    super.key,
    required this.value,
    required this.choices,
    required this.onChanged,
    required this.child,
    this.labelOf,
    this.onOpen,
  });

  final String value;
  final List<String> choices;
  final ValueChanged<String> onChanged;
  final String Function(String choice)? labelOf;
  final VoidCallback? onOpen;
  final Widget child;

  @override
  State<TypeaheadDropdown> createState() => _TypeaheadDropdownState();
}

class _TypeaheadDropdownState extends State<TypeaheadDropdown> {
  final TypeaheadMatcher _matcher = TypeaheadMatcher();

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final kb = HardwareKeyboard.instance;
    if (kb.isControlPressed || kb.isAltPressed || kb.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    final choices = widget.choices;
    if (choices.isEmpty) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _matcher.reset();
      final idx = choices.indexOf(widget.value);
      final next = (idx + 1).clamp(0, choices.length - 1);
      if (choices[next] != widget.value) {
        widget.onChanged(choices[next]);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _matcher.reset();
      final idx = choices.indexOf(widget.value);
      final next = (idx <= 0 ? 0 : idx - 1).clamp(0, choices.length - 1);
      if (choices[next] != widget.value) {
        widget.onChanged(choices[next]);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home) {
      _matcher.reset();
      if (choices.first != widget.value) {
        widget.onChanged(choices.first);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.end) {
      _matcher.reset();
      if (choices.last != widget.value) {
        widget.onChanged(choices.last);
      }
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && widget.onOpen != null) {
      _matcher.reset();
      widget.onOpen!();
      return KeyEventResult.handled;
    }
    final ch = event.character;
    if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 0x20) {
      final hit = _matcher.onChar(ch, choices, current: widget.value, labelOf: widget.labelOf);
      if (hit != null) {
        if (hit != widget.value) {
          widget.onChanged(hit);
        }
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    skipTraversal: true,
    canRequestFocus: false,
    onKeyEvent: _handleKey,
    child: widget.child,
  );
}
