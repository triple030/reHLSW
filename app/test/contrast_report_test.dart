import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/tokens.g.dart';

// Text contrast per skin and mode (WCAG 2 ratio). A report: the Original skins are historical and stay as they are.
double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double ratio(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('contrast of the text roles per skin', () {
    final all = <String, RehlswColors>{
      'reHLSW Dark': RehlswColors.dark,
      'reHLSW Bright': RehlswColors.bright,
      ...classicSkinThemes,
      for (final p in ColourModel.presets) p.name: ColourModel.colours(p.values, p, composited: false),
      for (final p in ColourModel.presets) '2003 ${p.name}': ColourModel.classic2003(p.values, p, template: classic2003Original, composited: false),
    };
    final lines = <String>['theme\ttext/list\tsecondary/list\tmuted/list\ttext/sidebar\tmuted/sidebar\ttext/frame\tlink/list\tonAccent/accent'];
    for (final e in all.entries) {
      final c = e.value;
      final r = <double>[
        ratio(c.text, c.list), ratio(c.textSecondary, c.list), ratio(c.textMuted, c.list), ratio(c.text, c.sidebar),
        ratio(c.textMuted, c.sidebar), ratio(c.text, c.frame), ratio(c.link, c.list), ratio(c.onAccent, c.accent),
      ];
      for (final v in r) {
        expect(v.isFinite && v >= 1, isTrue);
      }
      if (!e.key.startsWith('reHLSW ') && e.key != '2003 Original') {
        for (final v in r) {
          expect(v, greaterThanOrEqualTo(4.5), reason: '${e.key} contrast row ${r.map((x) => x.toStringAsFixed(2)).join(', ')}');
        }
      }
      lines.add('${e.key}\t${r.map((v) => v.toStringAsFixed(2)).join('\t')}');
    }
    // ignore: avoid_print
    print(lines.join('\n'));
  });
}
