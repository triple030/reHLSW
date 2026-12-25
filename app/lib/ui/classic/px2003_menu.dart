import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../widgets/menus.dart' show MenuEntry;
import 'px2003.dart';

export 'px2003.dart' show isPx2003;

/// The old menu (13 S97g): window colour with the raised 1 px bevel, rows from 3 px below the top.
class Menu2003Box extends StatelessWidget {
  const Menu2003Box({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return PixelSnap(
      loose: false,
      child: CustomPaint(
        foregroundPainter: _Bevel(s),
        child: ColoredBox(
          color: s.window,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 120), child: child),
          ),
        ),
      ),
    );
  }
}

class _Bevel extends CustomPainter {
  const _Bevel(this.s);

  final S3 s;

  @override
  void paint(Canvas canvas, Size size) => Px.bevel(canvas, Offset.zero & size, s, raised: true);

  @override
  bool shouldRepaint(_Bevel old) => old.s.light != s.light || old.s.dark != s.dark;
}

/// The etched line between menu groups: 6 px high, dark then light, 4 px in.
class Menu2003Separator extends StatelessWidget {
  const Menu2003Separator({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return SizedBox(
      height: 6,
      child: CustomPaint(painter: _Line(s)),
    );
  }
}

class _Line extends CustomPainter {
  const _Line(this.s);

  final S3 s;

  @override
  void paint(Canvas canvas, Size size) {
    Px.fill(canvas, s.dark, 4, 2, size.width - 8, 1);
    Px.fill(canvas, s.light, 4, 3, size.width - 8, 1);
  }

  @override
  bool shouldRepaint(_Line old) => old.s.light != s.light || old.s.dark != s.dark;
}

/// One menu row, 20 high: the text at [textX] on the baseline 14 (dim, white on the list colour while hot, sunken
/// while pressed), its first letter underlined, a gold 5 px mark when checked, the shortcut small at the right.
class Menu2003Row extends StatelessWidget {
  const Menu2003Row({super.key, required this.entry, required this.hot, required this.pressed, required this.textX});

  final MenuEntry entry;
  final bool hot;
  final bool pressed;
  final double textX;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    final e = entry;
    final label = e.label ?? '';
    final hint = e.shortcut ?? '';
    final natural =
        Px.measure(label, raw: e.raw) + (hint.isEmpty ? 0 : Px.measure(hint, size: 11) + 24) + textX + e.indent + 22 + (e.submenu != null ? 10 : 0) + (e.trailing != null ? 22 : 0);
    final col = e.heading ? s.gold : (!e.enabled ? s.disabled : (hot ? s.white : (e.dim ? s.dimList : s.dim)));
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: math.max(120, natural)),
      child: SizedBox(
        height: 20,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: _Row(
                  s: s,
                  label: label,
                  raw: e.raw,
                  hint: hint,
                  col: col,
                  hot: hot && e.enabled,
                  pressed: pressed,
                  checked: e.checked == true,
                  enabled: e.enabled,
                  submenu: e.submenu != null,
                  textX: textX + e.indent,
                ),
              ),
            ),
            if (e.icon != null) Positioned(left: 21 + e.indent, top: 2, child: Opacity(opacity: e.enabled ? 1 : 0.5, child: e.icon)),
            if (e.trailing != null) Positioned(right: 8, top: 2, child: e.trailing!),
          ],
        ),
      ),
    );
  }
}

class _Row extends CustomPainter {
  const _Row({
    required this.s,
    required this.label,
    this.raw = false,
    required this.hint,
    required this.col,
    required this.hot,
    required this.pressed,
    required this.checked,
    required this.enabled,
    required this.submenu,
    required this.textX,
  });

  final S3 s;
  final String label, hint;
  final bool raw;
  final Color col;
  final bool hot, pressed, checked, enabled, submenu;
  final double textX;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    if (hot) {
      Px.fill(canvas, s.list, 3, 0, w - 6, 20);
      if (pressed) {
        Px.bevel(canvas, Rect.fromLTWH(3, 0, w - 6, 20), s, raised: false);
      }
    }
    if (checked) {
      Px.fill(canvas, s.gold, 9, 8, 5, 5);
    }
    final shown = raw ? label : tr(label);
    Px.draw(canvas, shown, col, textX, 14, raw: true);
    if (hint.isNotEmpty) {
      Px.draw(canvas, hint, enabled ? s.dim : s.disabled, w - 10 - Px.measure(hint, size: 11), 14, size: 11);
    }
    if (shown.isNotEmpty) {
      Px.fill(canvas, col, textX, 16, Px.measure(shown.substring(0, 1), raw: true), 1);
    }
    if (submenu) {
      for (var i = 0; i < 4; i++) {
        Px.fill(canvas, col, w - 12 + i, 6.0 + i, 1, 7.0 - 2 * i);
      }
    }
  }

  @override
  bool shouldRepaint(_Row old) =>
      old.label != label ||
      old.raw != raw ||
      old.hint != hint ||
      old.col != col ||
      old.hot != hot ||
      old.pressed != pressed ||
      old.checked != checked ||
      old.submenu != submenu ||
      old.textX != textX ||
      old.s.list != s.list;
}
