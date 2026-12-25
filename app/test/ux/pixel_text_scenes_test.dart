// 13 S22c: in every window the crawler knows, the Original looks draw each text in a pixel face (never the smooth
// fallback a bare marker family gets) and start it on a whole pixel column (a pixel face between columns is grey).
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../popup_sharp_test.dart' show devicePlace;
import 'ux_fix_test.dart' show inScene;
import 'ux_world.dart' show uxScenes;

/// Texts under [root] in a bare pixel marker family (`Px2003`) and pixel texts that start between pixel columns.
List<String> pixelTextFaults(RenderObject root) {
  final out = <String>[];
  void walk(RenderObject o) {
    if (o is RenderParagraph) {
      var pixel = false;
      void span(InlineSpan s, String? fam) {
        final f = s.style?.fontFamily ?? fam;
        if (s is TextSpan) {
          if ((s.text ?? '').trim().isNotEmpty && f != null && f.startsWith('Px')) {
            pixel = true;
            if (!f.startsWith('Px ')) {
              out.add('"${s.text}" in the bare marker $f');
            }
          }
          for (final c in s.children ?? const <InlineSpan>[]) {
            span(c, f);
          }
        }
      }

      span(o.text, null);
      final x = devicePlace(o, 1).dx;
      if (pixel && (x - x.roundToDouble()).abs() > 0.01) {
        out.add('"${o.text.toPlainText()}" at x ${x.toStringAsFixed(2)}');
      }
    }
    o.visitChildren(walk);
  }

  walk(root);
  return out;
}

void main() {
  for (final look in const <String>['2003', '2005', '2007']) {
    testWidgets('13 S22c $look: every window draws its texts in pixel faces on whole pixel columns', (t) async {
      final bad = <String>[];
      for (final s in uxScenes) {
        await inScene(t, look, s.window, (w) async {
          bad.addAll(pixelTextFaults(t.binding.renderViews.first).map((f) => '${s.window}: $f'));
        });
      }
      expect(bad, isEmpty, reason: bad.take(10).join('; '));
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
