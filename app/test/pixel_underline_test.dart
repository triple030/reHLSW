// 13 S22e: an underline under pixel text (a link of the count line, a dialog's link) is one whole pixel row, never on
// the text (one or two free rows), in every pixel face and text style of the Original looks; text and line stay
// two-coloured at 100 %.
import 'dart:typed_data';
import 'dart:ui' as dui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;

import 'skins_support.dart' show loadFonts, pumpSkin, settle;

/// What is wrong with the underlined text [style] drawn at a place between pixels; empty: nothing.
Future<List<String>> underlineFaults(WidgetTester t, TextStyle style, String name) async {
  const w = 160, h = 40;
  t.view.physicalSize = const Size(160, 40);
  t.view.devicePixelRatio = 1;
  final st = style.copyWith(color: const Color(0xFFFFFFFF), decoration: TextDecoration.underline, decorationColor: const Color(0xFFFFFFFF));
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF000000),
        // a place between pixels, as a centred or scrolled part has it
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3.5, 7.25, 0, 0),
          child: Align(alignment: Alignment.topLeft, child: PText('fake hidden', style: st, raw: true)),
        ),
      ),
    ),
  );
  late Uint8List px;
  await t.runAsync(() async {
    final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
    final img = await layer.toImage(const Rect.fromLTWH(0, 0, 160, 40));
    px = (await img.toByteData(format: dui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    img.dispose();
  });
  int at(int x, int y) => px[(y * w + x) * 4];
  final mixed = <String>[];
  final ink = List<int>.filled(h, 0);
  var x0 = w, x1 = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = at(x, y);
      if (v != 0 && v != 255) {
        mixed.add('$x,$y=$v');
      }
      if (v == 255) {
        ink[y]++;
        x0 = x < x0 ? x : x0;
        x1 = x > x1 ? x : x1;
      }
    }
  }
  // the underline: the row inked across the text's width
  final line = ink.indexWhere((n) => n >= (x1 - x0 + 1) * 0.9);
  var lastText = -1;
  for (var y = 0; y < (line < 0 ? h : line); y++) {
    if (ink[y] > 0) {
      lastText = y;
    }
  }
  final face = PixelFont.resolve(style).fontFamily;
  return <String>[
    if (mixed.isNotEmpty) '$name ($face): ${mixed.length} mixed pixels, first ${mixed.take(4).join(' ')}',
    if (line < 0) '$name ($face): no underline row',
    if (line >= 0 && ink[line + 1] >= ink[line] ~/ 4) '$name ($face): the underline is more than one row',
    // one free row, or two where the style's line height puts the baseline half a pixel lower (13 S22b)
    if (line >= 0 && (line - lastText < 2 || line - lastText > 3)) '$name ($face): ${line - lastText - 1} free rows between the text and its underline',
  ];
}

void main() {
  for (final look in const <String>['2003', '2005', '2007']) {
    testWidgets('13 S22e $look: an underline is one whole pixel row under the text, never on it, in every text style', (t) async {
      await t.runAsync(loadFonts);
      addTearDown(t.view.reset);
      await pumpSkin(t, look);
      final ts = RehlswTheme.textOf(t.element(find.byType(Label).first));
      final styles = <String, TextStyle>{
        'list': ts.list,
        'listBold': ts.listBold,
        'listSecondary': ts.listSecondary,
        'secondary': ts.secondary,
        'body': ts.body,
        'bodyBold': ts.bodyBold,
        'count': ts.count,
      };
      await settle(t);
      final bad = <String>[];
      for (final e in styles.entries) {
        expect(PixelFont.isPixel(e.value), isTrue, reason: '${e.key} is a pixel face in $look');
        bad.addAll(await underlineFaults(t, e.value, e.key));
      }
      expect(bad, isEmpty, reason: bad.join('; '));
    });
  }
}
