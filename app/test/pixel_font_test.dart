import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

/// Pixel text of the Original themes (13 S22a to S22c).
void main() {
  test('S22a every pixel face is a font asset of the app', () {
    final spec = File('pubspec.yaml').readAsStringSync();
    for (final look in const ['2003']) {
      for (final size in const [10.0, 11.0, 13.0]) {
        for (final bold in const [false, true]) {
          final f = PixelFont.face(look, size, bold);
          expect(spec, contains('family: ${f.family}\n'.replaceAll('\n', '')), reason: f.family);
          final file = 'fonts/${f.family.toLowerCase().replaceAll(' ', '-')}.ttf';
          expect(File(file).existsSync(), isTrue, reason: file);
        }
      }
    }
  });

  test('S22b a size takes the face of the old app at whole pixels', () {
    expect(PixelFont.face('2003', 13, false).family, 'Px Tahoma 13');
    expect(PixelFont.face('2003', 12, false).family, 'Px Tahoma 13');
    expect(PixelFont.face('2003', 11.5, false).family, 'Px Tahoma 11');
    expect(PixelFont.face('2003', 9, true).family, 'Px Tahoma 10 Bold');
    const s = TextStyle(fontFamily: 'Px2003', fontSize: 13, height: 16 / 13, fontWeight: FontWeight.w700);
    final r = PixelFont.resolve(s);
    expect(r.fontFamily, 'Px Tahoma 13 Bold');
    expect(r.fontSize, 13);
    expect(r.fontWeight, FontWeight.w400);
    expect((r.height! * r.fontSize!).round(), 16);
    // a vector style passes unchanged
    const v = TextStyle(fontFamily: 'Tahoma', fontSize: 12.5);
    expect(identical(PixelFont.resolve(v), v), isTrue);
  });

  test('S22b an odd leading is taken out by half a pixel', () {
    final even = PixelFont.resolve(const TextStyle(fontFamily: 'Px2003', fontSize: 11, height: 17 / 11));
    final odd = PixelFont.resolve(const TextStyle(fontFamily: 'Px2003', fontSize: 13, height: 16 / 13));
    expect(PixelFont.halfLead(even), 0);
    expect(PixelFont.halfLead(odd), 0.5);
  });

  testWidgets('S22c free text and text spans take the pixel face too (PText), other styles pass', (tester) async {
    // the picture is taken at one pixel per logical pixel: the view's scale too (the snap lands on device pixels)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final loader = FontLoader('Px Tahoma 11')..addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/px-tahoma-11.ttf').readAsBytesSync())));
    await loader.load();
    final key = GlobalKey();
    const marker = TextStyle(fontFamily: 'Px2003', fontSize: 11, height: 14 / 11, color: Color(0xFFFFFFFF));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: Container(
              width: 91,
              height: 41,
              color: const Color(0xFF4C5844),
              child: const Center(
                child: PText.rich(
                  TextSpan(children: <InlineSpan>[TextSpan(text: 'two '), TextSpan(text: 'lines', style: TextStyle(fontWeight: FontWeight.w700))]),
                  style: marker,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final para = tester.renderObject<RenderParagraph>(find.byType(RichText));
    expect(para.text.style!.fontFamily, 'Px Tahoma 11');
    final bold = (para.text as TextSpan).children!.single as TextSpan;
    expect((bold.children![1] as TextSpan).style!.fontFamily, 'Px Tahoma 11 Bold');
    expect((bold.children![1] as TextSpan).style!.fontWeight, FontWeight.w400);
    await tester.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final data = (await image.toByteData())!;
      final seen = <int>{for (var i = 0; i < data.lengthInBytes; i += 4) data.getUint32(i)};
      expect(seen.difference(<int>{0xFFFFFFFF, 0x4C5844FF}), isEmpty);
    });
    // a vector style is left to Text
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: PText('x', style: TextStyle(fontFamily: 'Tahoma', fontSize: 12.5))));
    expect(find.byType(PixelSnap), findsNothing);
  });

  testWidgets('S22c a pixel label is painted on whole pixels and only in its face colour', (tester) async {
    // the picture is taken at one pixel per logical pixel: the view's scale too (the snap lands on device pixels)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final f in const ['px-tahoma-13.ttf']) {
      final loader = FontLoader('Px Tahoma 13')..addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/$f').readAsBytesSync())));
      await loader.load();
    }
    final key = GlobalKey();
    const ink = Color(0xFFFFFFFF), paper = Color(0xFF4C5844);
    await tester.pumpWidget(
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
              // centred in odd room: without the snap the text lands on half pixels
              child: const Center(
                child: Label('Internet', style: TextStyle(fontFamily: 'Px2003', fontSize: 13, height: 16 / 13), color: ink),
              ),
            ),
          ),
        ),
      ),
    );
    final snap = tester.renderObject<RenderPixelSnap>(find.byType(PixelSnap));
    final text = snap.child!;
    // the free 71 - width is odd here or the test proves nothing
    expect((71 - text.size.width) % 2, 1);
    await tester.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final data = (await image.toByteData())!;
      final seen = <int>{};
      for (var i = 0; i < data.lengthInBytes; i += 4) {
        seen.add(data.getUint32(i));
      }
      // hard edges: the face colour and the ground, nothing between
      expect(seen, <int>{0xFFFFFFFF, 0x4C5844FF});
    });
  });
}
