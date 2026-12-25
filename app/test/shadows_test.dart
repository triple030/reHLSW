// design-rules: shadows as on macOS; a window's shadow fades out inside its shadow margins, never cut.
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/shadows.dart';
import 'package:rehlsw/theme/tokens.g.dart';
import 'package:rehlsw/ui/window/window_frame.dart';

/// Upper tail of the normal distribution (Abramowitz and Stegun 7.1.26).
double _tail(double x) {
  final z = x / math.sqrt2;
  final t = 1 / (1 + 0.3275911 * z);
  final y = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
  return 0.5 * y * math.exp(-z * z);
}

void main() {
  for (final c in <RehlswColors>[RehlswColors.dark, RehlswColors.bright]) {
    final mode = c.isDark ? 'dark' : 'light';
    test('$mode: the window shadow is gone at the edge of its margins (no cut line)', () {
      for (final s in windowShadows(c)) {
        final sigma = Shadow.convertRadiusToSigma(s.blurRadius);
        final sides = <String, double>{
          'left': shadowMargins.left - s.spreadRadius + s.offset.dx,
          'right': shadowMargins.right - s.spreadRadius - s.offset.dx,
          'top': shadowMargins.top - s.spreadRadius + s.offset.dy,
          'bottom': shadowMargins.bottom - s.spreadRadius - s.offset.dy,
        };
        sides.forEach((side, d) {
          final left = sigma == 0 ? (d > 0 ? 0.0 : 1.0) : _tail(d / sigma);
          expect(s.color.a * left * 255, lessThan(3), reason: '$side: shadow $s ends visibly at the margin');
        });
      }
    });

    test('$mode: a dark outer ring, a tight shadow falling down; a light inner edge only in dark modes', () {
      for (final list in <List<BoxShadow>>[windowShadows(c), dialogShadows(c), menuShadows(c)]) {
        expect(list.any((s) => s.spreadRadius == 1 && s.blurRadius == 0 && s.offset == Offset.zero), isTrue);
        expect(list.any((s) => s.offset.dy >= 4 && s.blurRadius >= 10 && s.blurRadius <= 16), isTrue);
      }
      final inner = windowInnerEdge(c);
      if (c.isDark) {
        expect(inner.computeLuminance(), greaterThan(0.5));
        expect(inner.a, inInclusiveRange(0.1, 0.2));
      } else {
        expect(inner, c.edge);
      }
    });
  }
}
