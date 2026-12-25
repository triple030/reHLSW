import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/pixel_glyphs.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

/// 2003 Original, parts measured against the old app (13 S97a).
void main() {
  test('S97a classic lists keep the old column widths', () {
    expect(ServerListController.classicWidths, <String, double>{
      '#': 27, 'lock': 14, 'Game': 95, 'Mode': 102, 'Players': 75, 'Map': 110, 'Latency': 53, 'Version': 79, 'IP address': 139, //
    });
  });

  test('S97a the glyph tables are whole pixels of three values each', () {
    for (final g in <List<int>>[PixelGlyphs.close, PixelGlyphs.minimize, PixelGlyphs.grip, PixelGlyphs.arrowUp, PixelGlyphs.arrowDown]) {
      expect(g.length % 3, 0);
      expect(g, isNotEmpty);
    }
    // the grip lies in the 11 x 11 corner the frame gives it
    for (var i = 0; i < PixelGlyphs.grip.length; i += 3) {
      expect(PixelGlyphs.grip[i] - 10, inInclusiveRange(0, 10));
      expect(PixelGlyphs.grip[i + 1] - 9, inInclusiveRange(0, 10));
    }
  });

  testWidgets('S97a the 2003 scroll bar: 18 px buttons, track between, thumb only while rows overflow', (tester) async {
    final key = GlobalKey();
    Future<List<int>> column(int rows) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classic2003Original,
            metrics: RehlswMetrics.design,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: SizedBox(width: 17, height: 136, child: ScrollBar2003(rows: rows, visible: 5, first: 0, onTo: (_) {})),
              ),
            ),
          ),
        ),
      );
      late List<int> out;
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final data = (await image.toByteData())!;
        // the pixel column x = 8, one value per row
        out = <int>[for (var y = 0; y < 136; y++) data.getUint32((y * 17 + 8) * 4)];
      });
      return out;
    }

    const light = 0x889180FF, window = 0x4C5844FF, track = 0x5A6A50FF, dark = 0x282E22FF;
    final fits = await column(5);
    expect(fits[0], light);
    expect(fits[2], window);
    expect(fits[18], track);
    expect(fits[60], track);
    expect(fits[117], track);
    expect(fits[118], light);
    expect(fits[135], dark);
    final overflow = await column(50);
    // the thumb starts under the top button: a light edge, then the window colour
    expect(overflow[18], light);
    expect(overflow[20], window);
    expect(overflow[100], track);
  });
}
