// 13 S95c: in the smooth looks too, the app's own icons lie on whole device pixels at 100 % and a button is a whole
// number of pixels wide at a whole pixel, wherever the widths of texts before it put it.
@Tags(<String>['ux-crawl'])
library;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show SkinButton;

import 'ux_world.dart' show inScene, uxScenes;

bool _whole(double v) => (v - v.roundToDouble()).abs() < 0.01;

/// Unscaled app icons and buttons under [root] that lie between pixels.
List<String> softParts(WidgetTester t) {
  final out = <String>[];
  void walk(RenderObject o) {
    if (o is RenderCustomPaint && o.painter.runtimeType.toString() == '_IconPainter') {
      // an icon a FittedBox scales (the 12 px chevron of a combo box) is soft at any place
      var scaled = false;
      for (RenderObject? p = o.parent; p != null; p = p.parent) {
        scaled = scaled || p is RenderFittedBox;
      }
      final at = MatrixUtils.transformPoint(o.getTransformTo(null), Offset.zero);
      if (!scaled && (!_whole(at.dx) || !_whole(at.dy))) {
        out.add('icon at ${at.dx.toStringAsFixed(2)},${at.dy.toStringAsFixed(2)}');
      }
    }
    o.visitChildren(walk);
  }

  walk(t.binding.renderViews.first);
  for (final e in find.byType(SkinButton).evaluate()) {
    final r = e.findRenderObject();
    if (r is RenderBox && r.hasSize && r.attached) {
      final at = r.localToGlobal(Offset.zero);
      final label = (e.widget as SkinButton).label ?? '(icon)';
      if (!_whole(at.dx) || !_whole(r.size.width)) {
        out.add('button "$label" at x ${at.dx.toStringAsFixed(2)}, ${r.size.width.toStringAsFixed(2)} wide');
      }
    }
  }
  return out;
}

void main() {
  for (final look in const <String>['reHLSW', 'Retro Dark']) {
    testWidgets('13 S95c $look: icons and buttons of every window on whole pixels', (t) async {
      final bad = <String>[];
      for (final s in uxScenes) {
        await inScene(t, look, s.window, (w) async {
          bad.addAll(softParts(t).map((f) => '${s.window}: $f'));
        });
      }
      expect(bad, isEmpty, reason: '${bad.length}: ${bad.take(12).join('; ')}');
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
