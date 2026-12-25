// 13 S95b: an open menu or drop-down list lies on whole device pixels: its panel, each row and each game icon at every
// display scale, and at 100 % every text, picture and painted row inside it (the Game list opens scrolled to the chosen
// game, a scroll offset with a fraction).
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/pixel_font.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Interactive;

import 'skins_support.dart';

/// Where [o] is painted in the view, in device pixels; pixel text under a [PixelSnap] with an odd leading sits half a
/// pixel higher by design (13 S22b), its glyphs on whole pixels.
Offset devicePlace(RenderObject o, double dpr) {
  final at = MatrixUtils.transformPoint(o.getTransformTo(null), Offset.zero);
  final p = o.parent;
  final down = o is RenderParagraph && p is RenderPixelSnap ? p.down : 0.0;
  return Offset(at.dx * dpr, (at.dy + down) * dpr);
}

bool _whole(Offset p) => (p.dx - p.dx.roundToDouble()).abs() < 0.01 && (p.dy - p.dy.roundToDouble()).abs() < 0.01;

String _name(RenderObject o, Offset p, double dpr) =>
    '${o.runtimeType}${o is RenderParagraph ? ' "${o.text.toPlainText()}"' : ''} at ${(p.dx / dpr).toStringAsFixed(2)},${(p.dy / dpr).toStringAsFixed(2)}';

/// The places of [root]'s subtree that are off the device pixel grid: [all] every painting part, else game icons only.
List<String> offGrid(RenderObject root, double dpr, {required bool all}) {
  final out = <String>[];
  void walk(RenderObject o) {
    final paints = o is RenderImage ||
        (all && o is RenderParagraph && o.text.toPlainText().isNotEmpty) ||
        (all && o is RenderCustomPaint && (o.painter != null || o.foregroundPainter != null));
    if (paints) {
      final p = devicePlace(o, dpr);
      if (!_whole(p)) {
        out.add(_name(o, p, dpr));
      }
    }
    o.visitChildren(walk);
  }

  walk(root);
  return out;
}

void main() {
  for (final skin in everySkin) {
    for (final dpr in const <double>[1.0, 1.25, 1.5]) {
      testWidgets('13 S95b $skin: the open Game list lies on whole device pixels at a scale of $dpr', (t) async {
        await pumpSkin(t, skin, size: const Size(1300, 1000), setUp: (ui) => ui.setFilters(true));
        t.view.devicePixelRatio = dpr;
        t.view.physicalSize = const Size(1300, 1000) * dpr;
        await t.pump();
        final opener = skin == 'reHLSW' ? find.byKey(const ValueKey<String>('game-picker')) : find.byKey(const ValueKey<String>('filter:game'));
        await t.tap(opener.first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        final layer = skin == 'reHLSW'
            ? find.byKey(const ValueKey<String>('game-picker-popup'))
            : find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer');
        expect(layer, findsOneWidget);

        // the panel: the popup itself (reHLSW) or the box in the menu's outermost snap
        final panel = skin == 'reHLSW'
            ? t.renderObject(layer)
            : (t.renderObjectList(find.descendant(of: layer, matching: find.byType(PixelSnap))).first as RenderPixelSnap).child!;
        final rows = t.renderObjectList(
          find.descendant(of: find.descendant(of: layer, matching: find.byType(Scrollable)), matching: find.byType(Interactive)),
        ).toList();
        expect(rows.length, greaterThan(10));
        final bad = <String>[
          if (!_whole(devicePlace(panel, dpr))) 'panel ${_name(panel, devicePlace(panel, dpr), dpr)}',
          for (final r in rows)
            if (!_whole(devicePlace(r, dpr))) 'row ${_name(r, devicePlace(r, dpr), dpr)}',
          ...offGrid(t.renderObject(layer), dpr, all: dpr == 1.0),
        ];
        expect(bad, isEmpty, reason: '${bad.length} parts off the pixel grid');
        await settle(t);
      });
    }
  }
}
