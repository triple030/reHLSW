// The 2003 look in a browser at any zoom: pixel text lands on whole device pixels (the view's scale is counted once),
// between whole scales the text takes the face the page brings along, and kit parts keep their sharp edges.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/kit.dart';
import 'package:rehlsw/theme/kit_raster.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/classic/px_paint.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'skins_support.dart';
import 'support.dart';

/// Draws as a page at [ratio] does, until the test ends.
void page(double? ratio) {
  PixelFont.debugWeb = ratio != null;
  PixelFont.debugRatio = ratio;
}

void main() {
  setUpAll(() async {
    for (final (family, files) in const <(String, List<String>)>[
      ('Px Tahoma 13', <String>['px-tahoma-13.ttf']),
      ('Px Tahoma 11', <String>['px-tahoma-11.ttf']),
      ('Px Tahoma 11 Bold', <String>['px-tahoma-11-bold.ttf']),
      // one family with two weights, as the page has it
      ('Roboto', <String>['roboto-regular.ttf', 'roboto-bold.ttf']),
    ]) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/$file').readAsBytesSync())));
      }
      await loader.load();
    }
  });

  tearDown(() => page(null));

  group('the place of pixel text', () {
    /// Where the text inside a [PixelSnap] is painted, in device pixels, with its box at [at] (logical).
    Future<Offset> painted(WidgetTester t, double dpr, Offset at, {Widget Function(Widget child)? around}) async {
      t.view.devicePixelRatio = dpr;
      t.view.physicalSize = Size(400 * dpr, 200 * dpr);
      addTearDown(t.view.reset);
      // where the canvas stands when the child is painted: the place the picture really gets
      Offset? logical;
      final inner = PixelSnap(
        loose: false,
        child: CustomPaint(size: const Size(40, 12), painter: _Where((p) => logical = p)),
      );
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(padding: EdgeInsets.only(left: at.dx, top: at.dy), child: around == null ? inner : around(inner)),
          ),
        ),
      );
      expect(logical, isNotNull, reason: 'painted');
      return logical! * dpr;
    }

    for (final dpr in const <double>[1, 1.1, 1.25, 1.3, 1.5, 1.75, 2, 2.5, 3]) {
      testWidgets('is a whole device pixel at ${(dpr * 100).round()} %', (t) async {
        for (final at in const <Offset>[Offset(10, 7), Offset(10.3, 7.6), Offset(33.5, 20.25), Offset(0.4, 0.9)]) {
          final p = await painted(t, dpr, at);
          // (a canvas counts in 32 bit numbers: whole within a ten thousandth of a pixel)
          expect(p.dx, closeTo(p.dx.roundToDouble(), 1e-4), reason: '$at at $dpr: $p');
          expect(p.dy, closeTo(p.dy.roundToDouble(), 1e-4), reason: '$at at $dpr: $p');
          // up and left, never a whole device pixel away
          expect(at.dx * dpr - p.dx, inInclusiveRange(-1e-4, 1), reason: '$at at $dpr: $p');
          expect(at.dy * dpr - p.dy, inInclusiveRange(-1e-4, 1), reason: '$at at $dpr: $p');
        }
      });
    }

    testWidgets('one inside another stays on the grid: the outer one moved it there already', (t) async {
      for (final dpr in const <double>[1.25, 1.5, 2]) {
        final p = await painted(t, dpr, const Offset(10.3, 7.6), around: (child) => PixelSnap(loose: false, child: Padding(padding: const EdgeInsets.only(left: 3, top: 2), child: child)));
        expect(p.dx, closeTo(p.dx.roundToDouble(), 1e-4), reason: '$dpr: $p');
        expect(p.dy, closeTo(p.dy.roundToDouble(), 1e-4), reason: '$dpr: $p');
      }
    });

    testWidgets('at 100 % a whole place is not moved at all', (t) async {
      expect(await painted(t, 1, const Offset(10, 7)), const Offset(10, 7));
      expect(await painted(t, 2, const Offset(10.5, 7)), const Offset(21, 14));
      expect(await painted(t, 3, const Offset(10, 7)), const Offset(30, 21));
    });
  });

  group('the faces of pixel text', () {
    test('are the pixel faces on the desktop at every scale', () {
      for (final ratio in const <double>[1, 1.25, 1.5, 1.75, 2]) {
        PixelFont.debugRatio = ratio;
        expect(PixelFont.smooth, isFalse, reason: '$ratio');
        expect(PixelFont.face('2003', 11, true), (family: 'Px Tahoma 11 Bold', px: 11, cell: 13, ascent: 11, weight: FontWeight.w400), reason: '$ratio');
      }
    });

    test('are the pixel faces on a page at whole scales, and the face of the page between them', () {
      for (final (ratio, smooth) in const <(double, bool)>[(1, false), (2, false), (3, false), (1.005, false), (1.1, true), (1.25, true), (1.3, true), (1.5, true), (1.75, true), (2.5, true), (0.9, true)]) {
        page(ratio);
        expect(PixelFont.smooth, smooth, reason: '$ratio');
        for (final (size, px, cell) in const <(double, int, int)>[(10, 10, 12), (11, 11, 13), (11.5, 11, 13), (13, 13, 15)]) {
          for (final bold in const <bool>[false, true]) {
            final f = PixelFont.face('2003', size, bold);
            expect((f.px, f.cell, f.ascent), (px, cell, px == 13 ? 12 : px), reason: 'the same box at $ratio');
            expect(
              (f.family, f.weight),
              smooth ? ('Roboto', bold ? FontWeight.w700 : FontWeight.w400) : ('Px Tahoma $px${bold ? ' Bold' : ''}', FontWeight.w400),
              reason: '$size $bold at $ratio',
            );
          }
        }
      }
    });

    test('a style keeps its size and line when it takes the face of the page', () {
      const style = TextStyle(fontFamily: 'Px2003', fontSize: 13, height: 16 / 13, fontWeight: FontWeight.w700, color: Color(0xFFFFFFFF));
      page(1);
      final sharp = PixelFont.resolve(style);
      page(1.25);
      final soft = PixelFont.resolve(style);
      expect((sharp.fontFamily, sharp.fontWeight), ('Px Tahoma 13 Bold', FontWeight.w400));
      expect((soft.fontFamily, soft.fontWeight), ('Roboto', FontWeight.w700));
      expect((soft.fontSize, soft.height, soft.color), (sharp.fontSize, sharp.height, sharp.color));
      expect((PixelFont.halfLead(soft), PixelFont.halfLead(sharp)), (0.5, 0.5), reason: 'the same half pixel of an odd leading');
      // a style that asks for no pixel face is left alone
      const plain = TextStyle(fontFamily: 'Roboto', fontSize: 12);
      expect(identical(PixelFont.resolve(plain), plain), isTrue);
    });

    testWidgets('text widgets draw the face of the zoom in use', (t) async {
      final m = model();
      useSkin(m, '2003');
      final c = UiSettings(m.settings).colors;
      m.dispose();
      Future<List<(String?, FontWeight?, double?)>> shown(double ratio) async {
        page(ratio);
        t.view.devicePixelRatio = ratio;
        t.view.physicalSize = Size(400 * ratio, 200 * ratio);
        addTearDown(t.view.reset);
        await t.pumpWidget(
          RehlswHost(
            key: UniqueKey(),
            colors: c,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                PxText('Servers', size: 13, color: Color(0xFFFFFFFF)),
                PxText('Players', size: 11, bold: true, color: Color(0xFFFFFFFF)),
                PText('Map', style: TextStyle(fontFamily: 'Px2003', fontSize: 11, height: 13 / 11)),
                Label('Game', style: TextStyle(fontFamily: 'Px2003', fontSize: 10, height: 12 / 10), color: Color(0xFFFFFFFF)),
              ],
            ),
          ),
        );
        expect(t.takeException(), isNull, reason: '$ratio');
        return <(String?, FontWeight?, double?)>[
          for (final w in t.widgetList<Text>(find.byType(Text))) (w.style!.fontFamily, w.style!.fontWeight, w.style!.fontSize),
        ];
      }

      expect(await shown(1), <(String?, FontWeight?, double?)>[
        ('Px Tahoma 13', FontWeight.w400, 13),
        ('Px Tahoma 11 Bold', FontWeight.w400, 11),
        ('Px Tahoma 11', FontWeight.w400, 11),
        ('Px Tahoma 10', FontWeight.w400, 10),
      ]);
      expect(await shown(1.25), <(String?, FontWeight?, double?)>[
        ('Roboto', FontWeight.w400, 13),
        ('Roboto', FontWeight.w700, 11),
        ('Roboto', FontWeight.w400, 11),
        ('Roboto', FontWeight.w400, 10),
      ]);
      expect((await shown(2)).first, ('Px Tahoma 13', FontWeight.w400, 13.0));
      // the boxes of the lines are the same in both faces
      page(1);
      await t.pumpWidget(RehlswHost(key: UniqueKey(), colors: c, child: const PxText('Servers', size: 13, color: Color(0xFFFFFFFF))));
      final sharp = t.getSize(find.byType(PxText)).height;
      page(1.5);
      await t.pumpWidget(RehlswHost(key: UniqueKey(), colors: c, child: const PxText('Servers', size: 13, color: Color(0xFFFFFFFF))));
      expect(t.getSize(find.byType(PxText)).height, sharp);
      await t.pumpWidget(const SizedBox());
    });

    test('painted text is measured again in the other face: no width of the old one is kept', () {
      page(1);
      final sharp = (Px.measure('Counter-Strike', size: 11, raw: true), PxPaint.width('2003', 'Counter-Strike', size: 11, raw: true), PxPaint.width('2003', 'Counter-Strike', size: 11, bold: true, raw: true));
      page(1.25);
      final soft = (Px.measure('Counter-Strike', size: 11, raw: true), PxPaint.width('2003', 'Counter-Strike', size: 11, raw: true), PxPaint.width('2003', 'Counter-Strike', size: 11, bold: true, raw: true));
      expect(soft.$1, isNot(sharp.$1));
      expect(soft.$2, isNot(sharp.$2));
      expect(soft.$3, greaterThan(soft.$2), reason: 'bold is a weight of the same family there, and wider');
      page(1);
      expect((Px.measure('Counter-Strike', size: 11, raw: true), PxPaint.width('2003', 'Counter-Strike', size: 11, raw: true)), (sharp.$1, sharp.$2), reason: 'and back');
    });

    testWidgets('a change of the zoom builds every text again', (t) async {
      page(1);
      PixelFont.watch();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 200);
      addTearDown(t.view.reset);
      await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Center(child: PText('Servers', style: TextStyle(fontFamily: 'Px2003', fontSize: 13, height: 16 / 13)))));
      expect(t.widget<Text>(find.byType(Text)).style!.fontFamily, 'Px Tahoma 13');
      // the user zooms the page: nothing but the view tells it
      PixelFont.debugRatio = 1.25;
      t.view.devicePixelRatio = 1.25;
      t.view.physicalSize = const Size(500, 250);
      await t.pump();
      await t.pump();
      expect(t.widget<Text>(find.byType(Text)).style!.fontFamily, 'Roboto');
      PixelFont.debugRatio = 2;
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(800, 400);
      await t.pump();
      await t.pump();
      expect(t.widget<Text>(find.byType(Text)).style!.fontFamily, 'Px Tahoma 13');
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a kit part of a pixel look is drawn from its picture without smoothing, any other part with it', (t) async {
    final m = model();
    useSkin(m, '2003');
    final pixel = UiSettings(m.settings).colors;
    m.dispose();
    expect(pixel.kit?.pixelArt, isTrue);
    KitRaster.clear();
    addTearDown(KitRaster.clear);
    KitNode? part(SkinKit kit) {
      for (final set in const <String>['Button', 'Tooltip', 'Field', 'ListHeader', 'Window']) {
        final n = kit.pick(set)?.root;
        if (n != null && n.children.isNotEmpty) {
          return n;
        }
      }
      return null;
    }

    final node = part(pixel.kit!);
    expect(node, isNotNull, reason: 'a part of the 2003 kit with layers');
    // drawn twice: the second time out of the kept picture
    final seen = <ui.FilterQuality>[];
    for (var i = 0; i < 2; i++) {
      final canvas = _SeenCanvas(seen);
      KitRaster.paintNode(canvas, node!, const Rect.fromLTWH(3.4, 2.6, 80, 24), pixel, 1.25);
    }
    expect(KitRaster.length, 1);
    expect(seen, isNotEmpty);
    expect(seen.toSet(), <ui.FilterQuality>{ui.FilterQuality.none});
    await t.pumpWidget(const SizedBox());
  });
}

/// Tells where its canvas stands when it is painted, in logical pixels of the view.
class _Where extends CustomPainter {
  const _Where(this.at);

  final void Function(Offset at) at;

  @override
  void paint(Canvas canvas, Size size) {
    final m = canvas.getTransform();
    at(Offset(m[12], m[13]));
  }

  @override
  bool shouldRepaint(_Where old) => true;
}

/// A canvas that tells with which filter a picture is drawn on it.
class _SeenCanvas implements ui.Canvas {
  _SeenCanvas(this.seen);

  final List<ui.FilterQuality> seen;

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) => seen.add(paint.filterQuality);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
