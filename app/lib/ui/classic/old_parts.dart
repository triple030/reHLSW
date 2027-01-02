import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import 'px2003.dart';
import 'px_paint.dart';

/// Parts of the old app's windows for the 2003 Original look (13 S97b). A window picks them by [oldLook].

/// The Original look of [context]: '2003', or null.
String? oldLook(BuildContext context) => isPx2003(context) ? '2003' : null;

/// The old palette of 2003 Original from the theme.
class OldInk {
  OldInk._(this.look, this.base, this.dim, this.white, this.gold, this.list, this.light, this.dark, this.window, this.dimList);

  factory OldInk.of(BuildContext context, String look) => OldInk.ofS3(S3.of(context));

  /// The 2003 palette.
  factory OldInk.ofS3(S3 s) => OldInk._('2003', s.base, s.dim, s.white, s.gold, s.list, s.light, s.dark, s.window, s.dimList);

  final String look;
  final Color base, dim, white, gold, list, light, dark, window, dimList;

  /// Equal by look and every colour: a picture keyed by the ink repaints at any slider step (13 S85e).
  @override
  bool operator ==(Object other) =>
      other is OldInk &&
      other.look == look &&
      other.base == base &&
      other.dim == dim &&
      other.white == white &&
      other.gold == gold &&
      other.list == list &&
      other.light == light &&
      other.dark == dark &&
      other.window == window &&
      other.dimList == dimList;

  @override
  int get hashCode => Object.hash(look, base, dim, white, gold, list, light, dark, window, dimList);

  /// Errors of the log and the status (old `#D98A7A`).
  static const Color error = Color(0xFFD98A7A);

  /// Solid olive fill of the 2003 dialog progress bar.
  static const Color olive = Color(0xFF7E8B63);

  /// The frame and the words of the content host box.
  static const Color hostGold = Color(0xFFC4A24C);
  static const Color hostName = Color(0xFFE0C070);
}

/// Plain pixels of the old parts.
final Paint _p = Paint()..isAntiAlias = false;

void oldFill(Canvas c, Color col, double x, double y, double w, double h) {
  if (w > 0 && h > 0) {
    c.drawRect(Rect.fromLTWH(x, y, w, h), _p..color = col);
  }
}

/// The sunken field of an old bar: the 1 px bevel on the list colour.
void paintOldWell(Canvas c, Rect r, OldInk k) {
  oldFill(c, k.list, r.left, r.top, r.width, r.height);
  paintBevelRect(c, r, raised: false, light: k.light, dark: k.dark);
}

/// A line of old text by its baseline: [size] 13 on the baseline 12 of a 16 px box, else 10 of a 14 px box.
class OldText extends StatelessWidget {
  const OldText(this.text, {super.key, required this.look, required this.color, this.size = 13, this.width});

  final String text;
  final String look;
  final Color color;
  final double size;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final shown = width == null ? tr(text) : PxPaint.fit(look, text, width!, size: size);
    return PxCanvas(
      sig: (shown, color, size, look),
      size: Size(width ?? PxPaint.width(look, shown, size: size, raw: true) + 1, size >= 13 ? 16 : 14),
      paint: (c, _) => PxPaint.text(c, look, shown, color, 0, size >= 13 ? 12 : 10, size: size, raw: true),
    );
  }
}

/// A sunken list area of 2003 Original: the 1 px bevel on the list colour with the 17 px bar;
/// [contentHeight] scrolled by [step] (whole rows) or by pixels.
class OldPanel extends StatelessWidget {
  const OldPanel({super.key, required this.look, required this.contentHeight, required this.builder, this.step = 1, this.reveal});

  final String look;
  final double Function(double paintWidth) contentHeight;
  final Widget Function(BuildContext context, double paintWidth) builder;
  final double step;

  /// A part of the content (top and height) that moves into view whenever it changes, e.g. the row a key chose.
  final ({double y, double h})? reveal;

  @override
  Widget build(BuildContext context) =>
      PxPanel(contentHeight: contentHeight, builder: builder, step: step, reveal: reveal);
}

/// The sunken ground of a list or note: the well on the list colour.
class OldWell extends StatelessWidget {
  const OldWell({super.key, required this.look});

  final String look;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return PxCanvas(sig: s, paint: (canvas, size) => Px.well(canvas, Offset.zero & size, s));
  }
}

/// The old push button of 2003 Original: 24 high, at least [minWidth].
class OldButton extends StatelessWidget {
  const OldButton(this.label, {super.key, required this.look, this.onTap, this.minWidth = 80, this.isDefault = false});

  final String label;
  final String look;
  final VoidCallback? onTap;
  final double minWidth;
  final bool isDefault;

  static double widthOf(String look, String label, {double minWidth = 80}) =>
      PxButton.widthOf(label, minWidth: minWidth);

  @override
  Widget build(BuildContext context) =>
      PxButton(label, onTap: onTap, minWidth: minWidth, isDefault: isDefault);
}

/// Lines of old text, wrapped by words: 17 px a line in size 13, 14 in size 11. The whole text is translated before it
/// is wrapped (13 S65); [raw] for foreign data.
class OldLines extends StatelessWidget {
  const OldLines(this.text, {super.key, required this.look, required this.color, this.size = 13, this.maxLines = 8, this.raw = false});

  final String text;
  final bool raw;
  final String look;
  final Color color;
  final double size;

  /// Optional line cap; null renders every wrapped line (for use inside scroll views).
  final int? maxLines;

  /// Wraps [text] (already translated when [raw] is true) to fit within [maxWidth] using pixel font metrics,
  /// breaking oversized words/paths or spaceless text across lines when needed.
  static List<String> wrapLines(String look, String text, double maxWidth, {double size = 13, bool raw = false}) {
    final shown0 = raw ? text : tr(text);
    final avail = math.max(1.0, maxWidth - 2);
    final lines = <String>[];
    for (final para in shown0.split('\n')) {
      var cur = '';
      for (final word0 in para.split(' ')) {
        var word = word0;
        final trial = cur.isEmpty ? word : '$cur $word';
        if (PxPaint.width(look, trial, size: size, raw: true) <= avail) {
          cur = trial;
          continue;
        }
        if (cur.isNotEmpty) {
          lines.add(cur);
          cur = '';
        }
        while (word.length > 1 && PxPaint.width(look, word, size: size, raw: true) > avail) {
          var lo = 1;
          var hi = word.length - 1;
          while (lo < hi) {
            final mid = (lo + hi + 1) ~/ 2;
            if (PxPaint.width(look, word.substring(0, mid), size: size, raw: true) <= avail) {
              lo = mid;
            } else {
              hi = mid - 1;
            }
          }
          lines.add(word.substring(0, lo));
          word = word.substring(lo);
        }
        cur = word;
      }
      lines.add(cur);
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final lh = size >= 13 ? 17.0 : 14.0;
    return LayoutBuilder(
      builder: (context, box) {
        final shown0 = raw ? text : tr(text);
        final lines = wrapLines(look, shown0, box.maxWidth, size: size, raw: true);
        final cap = maxLines;
        final shown = cap == null ? lines : lines.take(cap < 1 ? 1 : cap).toList();
        return PxCanvas(
          sig: (shown0, color, size, box.maxWidth, look, cap),
          size: Size(box.maxWidth, shown.length * lh),
          paint: (canvas, _) {
            for (var i = 0; i < shown.length; i++) {
              PxPaint.text(canvas, look, shown[i], color, 1, (size >= 13 ? 12 : 10) + lh * i, size: size, raw: true);
            }
          },
        );
      },
    );
  }
}

/// The 13 px check box of the old lists: the sunken field of the look with the white tick.
void oldCheckBox(Canvas c, double x, double y, OldInk k, {required bool on}) {
  paintOldWell(c, Rect.fromLTWH(x, y, 13, 13), k);
  if (!on) {
    return;
  }
  for (var i = 0; i < 3; i++) {
    oldFill(c, k.white, x + 3 + i, y + 5 + i, 1, 3);
  }
  for (var i = 0; i < 5; i++) {
    oldFill(c, k.white, x + 6 + i, y + 7 - i, 1, 3);
  }
}

/// Old text in a painter by its baseline; returns its width.
double oldDraw(Canvas c, String look, String text, Color color, double x, double baseline, {double size = 13, bool bold = false, bool raw = false}) {
  if (text.isEmpty) {
    return 0;
  }
  PxPaint.text(c, look, text, color, x, baseline, size: size, bold: bold, raw: raw);
  return PxPaint.width(look, text, size: size, bold: bold, raw: raw);
}
