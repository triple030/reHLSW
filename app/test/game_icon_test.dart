// Game icons are drawn at their own size, 16 or 32 px, never scaled. A 32 px place without a 32 px
// picture shows the 16 px picture at 16 px in its middle.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

class _StrokeRecorder implements Canvas {
  final List<Paint> strokes = <Paint>[];
  @override
  void drawPath(Path path, Paint paint) {
    if (paint.style == PaintingStyle.stroke) {
      strokes.add(paint);
    }
  }

  @override
  void save() {}
  @override
  void restore() {}
  @override
  void scale(double sx, [double? sy]) {}
  @override
  void translate(double dx, double dy) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUp(() => GameIcon.dir = '../assets/icons/games');

  testWidgets('a 32 px place with only the 16 px picture: drawn 16 x 16, centred in a 32 x 32 slot', (t) async {
    expect(File('../assets/icons/games/hl.png').existsSync(), isTrue);
    await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Center(child: GameIcon('hl', size: 32))));
    final slot = t.getRect(find.byType(GameIcon));
    final img = t.getRect(find.byType(Image));
    expect(slot.size, const Size(32, 32));
    expect(img.size, const Size(16, 16));
    expect(img.center, slot.center);
  });

  testWidgets('16 px places draw the 16 px picture as it is', (t) async {
    await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Center(child: GameIcon('hl'))));
    expect(t.getSize(find.byType(Image)), const Size(16, 16));
  });

  testWidgets('a 32 px imported icon (file:...-32.png) is used at 32 px when there is one', (t) async {
    final dir = Directory.systemTemp.createTempSync('rehlsw_icons');
    addTearDown(() => dir.deleteSync(recursive: true));
    final base = '${dir.path}/custom';
    File('../assets/icons/games/hl.png').copySync('$base-16.png');
    File('../assets/icons/games/hl.png').copySync('$base-32.png');
    addTearDown(() => GameIcon.forget('file:$base'));
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Center(child: GameIcon('file:$base', size: 32))));
    expect(t.getSize(find.byType(Image)), const Size(32, 32));
    expect((t.widget<Image>(find.byType(Image)).image as FileImage).file.path, endsWith('-32.png'));
  });

  testWidgets('warm: PNG only, at most 64 KB, a broken file is no icon, a missing folder is nothing', (t) async {
    final dir = Directory.systemTemp.createTempSync('rehlsw_warm');
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(() => GameIconCache.images.value = const {});
    File('../assets/icons/games/hl.png').copySync('${dir.path}/hl.png');
    File('../assets/icons/games/hl.png').copySync('${dir.path}/note.txt');
    File('${dir.path}/broken.png').writeAsBytesSync(<int>[1, 2, 3]);
    File('${dir.path}/big.png').writeAsBytesSync(List<int>.filled(64 * 1024 + 1, 0));
    await t.runAsync(() => GameIconCache.warm(dir.path));
    expect(GameIconCache.images.value.keys.toSet(), <String>{'hl'});
    await t.runAsync(() => GameIconCache.warm('${dir.path}/missing'));
    expect(GameIconCache.images.value, isEmpty);
  });

  testWidgets('a warm icon cache draws every icon of the picker in its first frame (no icon pops in)', (t) async {
    await t.runAsync(() => GameIconCache.warm('../assets/icons/games'));
    addTearDown(() => GameIconCache.images.value = const {});
    expect(GameIconCache.images.value.length, greaterThan(200));
    expect(GameIconCache.warmMicros, isNotNull);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('game-picker')));
    // one frame: every visible icon with a picture is drawn from the cache, none waits for a file
    await t.pump();
    final firstGame = m.pickerSections('').first.$2.first;
    final icons = find.descendant(of: find.byKey(ValueKey<String>('popup:$firstGame')), matching: find.byType(RawImage));
    expect(icons, findsOneWidget);
    final raw = t.widget<RawImage>(icons);
    expect(raw.image, isNotNull);
    expect((raw.filterQuality, raw.fit, raw.isAntiAlias), (FilterQuality.low, BoxFit.contain, true));
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('SkinIcon and CaptionGlyphView draw anti-aliased strokes with round caps and joins', (t) async {
    await t.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: <Widget>[
            SkinIcon(RehlswIcon.settings, color: Color(0xFFFFFFFF)),
            CaptionGlyphView(CaptionGlyph.close, color: Color(0xFFFFFFFF)),
          ],
        ),
      ),
    );
    final painters = t.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter!).toList();
    expect(painters, hasLength(2));
    for (final p in painters) {
      final rec = _StrokeRecorder();
      p.paint(rec, const Size.square(16));
      expect(rec.strokes, isNotEmpty);
      for (final s in rec.strokes) {
        expect(s.isAntiAlias, isTrue);
        expect(s.strokeCap, ui.StrokeCap.round);
        expect(s.strokeJoin, ui.StrokeJoin.round);
      }
    }
  });

  test('GameIcon file existence cache stays bounded at 2048 entries', () {
    GameIcon.clearExistCache();
    addTearDown(GameIcon.clearExistCache);
    for (var i = 0; i < 2300; i++) {
      expect(GameIcon.exists('file:/nonexistent/path/icon_$i'), isFalse);
    }
    expect(GameIcon.cachedExistCount, 2048);
  });
}
