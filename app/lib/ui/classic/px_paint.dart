import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart';

import '../../core/lang.dart';
import '../../theme/theme.dart';
import 'fit_prefix.dart';

/// Pixel text inside a painter: the face of the look, size and weight at whole pixels, placed by its baseline.
abstract final class PxPaint {
  static final Map<(String, String, int, int, int), TextPainter> _cache = <(String, String, int, int, int), TextPainter>{};

  /// The laid out texts kept now.
  @visibleForTesting
  static int get cached => _cache.length;

  /// Drops the laid out texts: they keep the faces they were laid out with.
  static void clearCache() {
    for (final p in _cache.values) {
      p.dispose();
    }
    _cache.clear();
  }

  static TextPainter _of(String look, String english, double size, bool bold, Color color, bool raw) {
    // 13 S65: painted texts in the chosen language too; [raw] = foreign data (names, maps), never translated
    final text = raw ? english : tr(english);
    final f = PixelFont.face(look, size, bold);
    // the weight too: the face of a zoomed page has its bold in the same family
    final key = (f.family, text, f.px, color.toARGB32(), f.weight.value);
    final hit = _cache[key];
    if (hit != null) {
      return hit;
    }
    if (_cache.length > 600) {
      clearCache();
    }
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: f.family,
          fontWeight: f.weight,
          fontSize: f.px.toDouble(),
          height: f.cell / f.px,
          color: color,
          leadingDistribution: TextLeadingDistribution.even,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return _cache[key] = tp;
  }

  /// Width in pixels (the sum of the advances).
  static double width(String look, String text, {double size = 13, bool bold = false, bool raw = false}) =>
      _of(look, text, size, bold, const Color(0xFF000000), raw).width.roundToDouble();

  /// [text] with its first pixel column at [x] and its baseline at [baseline].
  static void text(Canvas canvas, String look, String text, Color color, double x, double baseline, {double size = 13, bool bold = false, bool raw = false}) {
    if (text.isEmpty) {
      return;
    }
    final f = PixelFont.face(look, size, bold);
    _of(look, text, size, bold, color, raw).paint(canvas, Offset(x, baseline - f.ascent));
  }

  /// [text] cut with "..." so it fits [width].
  static String fit(String look, String text, double width, {double size = 13, bool bold = false, bool raw = false}) {
    // the shown (translated) text is cut, not the English one
    final s = raw ? text : tr(text);
    if (s.isEmpty || PxPaint.width(look, s, size: size, bold: bold, raw: true) <= width) {
      return s;
    }
    final n = s.length < 2 ? s.length : fitPrefix(s.length - 1, (n) => PxPaint.width(look, '${s.substring(0, wholeAt(s, n))}...', size: size, bold: bold, raw: true) <= width);
    return '${s.substring(0, wholeAt(s, n)).trimRight()}...';
  }
}
