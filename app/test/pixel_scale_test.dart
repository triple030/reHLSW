import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

// 13 S22d: pixel text of the Original themes at Windows display scales. Whole scales stay two coloured (sharp);
// fractional scales are measured and written as pictures (REHLSW_SCALE_OUT=DIR) for a look.
void main() {
  setUpAll(() async {
    for (final (fam, f) in const [('Px Tahoma 13', 'px-tahoma-13.ttf')]) {
      final loader = FontLoader(fam)..addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/$f').readAsBytesSync())));
      await loader.load();
    }
  });

  Future<Set<int>> colours(WidgetTester t, double dpr, String family, String name) async {
    t.view.devicePixelRatio = dpr;
    t.view.physicalSize = Size(400 * dpr, 100 * dpr);
    addTearDown(t.view.reset);
    final key = GlobalKey();
    const ink = Color(0xFFFFFFFF), paper = Color(0xFF4C5844);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: Container(
              width: 71,
              height: 25,
              color: paper,
              child: Center(child: Label('Internet', style: TextStyle(fontFamily: family, fontSize: 13, height: 16 / 13), color: ink)),
            ),
          ),
        ),
      ),
    );
    late Set<int> seen;
    await t.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: dpr);
      final data = (await image.toByteData())!;
      seen = <int>{for (var i = 0; i < data.lengthInBytes; i += 4) data.getUint32(i)};
      final out = Platform.environment['REHLSW_SCALE_OUT'] ?? Platform.environment['LB_SCALE_OUT'];
      if (out != null) {
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File('$out/$name-${(dpr * 100).round()}.png').writeAsBytesSync(png.buffer.asUint8List());
      }
    });
    return seen;
  }

  for (final family in const ['Px2003']) {
    for (final dpr in const [1.0, 2.0, 3.0]) {
      testWidgets('$family stays sharp at ${(dpr * 100).round()} %', (t) async {
        expect(await colours(t, dpr, family, family), <int>{0xFFFFFFFF, 0x4C5844FF});
      });
    }
    for (final dpr in const [1.25, 1.5, 1.75]) {
      testWidgets('$family at ${(dpr * 100).round()} % is measured', (t) async {
        final seen = await colours(t, dpr, family, family);
        // ignore: avoid_print
        print('$family ${(dpr * 100).round()} %: ${seen.length} colours');
        expect(seen.length, greaterThanOrEqualTo(2));
      });
    }
  }
}
