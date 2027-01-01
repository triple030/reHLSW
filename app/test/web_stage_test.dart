// The page around the program's window in the web version: where the window lies, how it moves and is sized, what its
// title bar has there, and that menus and popups open at their place when the window does not start at the corner.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/app_shell.dart';
import 'package:rehlsw/ui/classic/font_watch.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show Px;
import 'package:rehlsw/ui/classic/px_paint.dart' show PxPaint;
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/desktop_app.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon, LogoMarkPainter, RehlswAppBadge, SkinIcon;
import 'package:rehlsw/web/web_stage.dart';

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// The window on its stage, nested as `RehlswWebApp` does it.
Future<(ServersModel, UiSettings)> pumpStage(
  WidgetTester t, {
  Size page = const Size(1920, 1080),
  String skin = 'reHLSW',
  bool game = true,
  double dpr = 1,
  bool hasGames = true,
}) async {
  await faces(t);
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = page * dpr;
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
  final m = model(net: q3Net());
  useSkin(m, skin);
  if (game) {
    m.chooseGame(q3);
  }
  final ui = UiSettings(m.settings);
  await t.pumpWidget(
    WidgetsApp(
      color: ui.colors.frame,
      builder: (context, _) => Overlay(
        initialEntries: <OverlayEntry>[
          OverlayEntry(
            builder: (_) => TextSizeKeys(
              ui: ui,
              closeKeys: false,
              child: Skin(
                ui: ui,
                child: WebStage(
                  minOf: () => ui.serversMin,
                  // the overlay of WindowFrame, without the shadow margins it has on Windows
                  child: Overlay(
                    key: const ValueKey<String>('window-overlay'),
                    initialEntries: <OverlayEntry>[
                      OverlayEntry(
                        builder: (_) => StageScroll(
                          minOf: () => ui.serversMin,
                          child: ServersWindow(
                            model: m,
                            ui: ui,
                            launcher: FakeLauncher(),
                            store: MemStore(),
                            system: FakeSystem(),
                            hasGames: hasGames,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
  await t.pump();
  await t.pump();
  return (m, ui);
}

Rect window(WidgetTester t) => t.getRect(key('stage-window'));

/// An empty place of the title bar.
Offset bar(WidgetTester t) => window(t).topLeft + const Offset(400, 14);

Future<void> drag(WidgetTester t, Offset from, Offset by) async {
  final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
  // the first step is taken for the start of the drag
  await g.moveBy(Offset(by.dx.sign * 4, by.dy.sign * 4));
  await g.moveBy(by - Offset(by.dx.sign * 4, by.dy.sign * 4));
  await g.up();
  await g.removePointer();
  await t.pump();
}

Future<void> doubleTap(WidgetTester t, Offset at) async {
  await t.tapAt(at);
  await t.pump(const Duration(milliseconds: 60));
  await t.tapAt(at);
  await t.pumpAndSettle();
}

Future<void> end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

void main() {
  late List<String> opened;

  setUp(() {
    opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() {
      OpenPopups.closeAll();
      openDesktopApp = before;
    });
  });

  group('the place of the window', () {
    const min = Size(920, 560);
    const page = Size(1600, 900);
    const from = Rect.fromLTWH(200, 100, 1200, 700);

    test('starts in the middle, at most 1440 x 880', () {
      expect(StagePlace.first(const Size(1920, 1080)), const Rect.fromLTWH(240, 100, 1440, 880));
      expect(StagePlace.first(const Size(2560, 1440)), const Rect.fromLTWH(560, 280, 1440, 880));
    });

    test('leaves the shortcuts 104 px at the left where the smallest window still fits beside them', () {
      for (final min in const <Size>[Size.zero, Size(1000, 600), Size(1080, 600)]) {
        for (final width in const <double>[1200, 1280, 1366, 1440, 1536, 1600, 1647, 1648, 1920, 2560]) {
          final r = StagePlace.first(Size(width, 900), min);
          final reason = '$width with $min: $r';
          expect(r.left, greaterThanOrEqualTo(104), reason: reason);
          expect(r.right, lessThanOrEqualTo(width - 16), reason: reason);
          expect(r.width, inInclusiveRange(min.width, 1440), reason: reason);
        }
      }
      expect(StagePlace.first(const Size(1120, 680)), const Rect.fromLTWH(104, 28, 1000, 624));
      expect(StagePlace.first(const Size(1366, 768)), const Rect.fromLTWH(104, 28, 1246, 712));
      expect(StagePlace.first(const Size(1600, 900)), const Rect.fromLTWH(104, 28, 1440, 844));
      // from 1648 on the middle leaves them enough by itself
      expect(StagePlace.first(const Size(1648, 900)).left, 104);
      expect(StagePlace.first(const Size(1700, 900)).left, 130);
    });

    test('lies in the middle where the smallest window and the shortcuts do not fit side by side', () {
      const min = Size(1080, 600);
      expect(StagePlace.first(const Size(1200, 680), min), const Rect.fromLTWH(104, 28, 1080, 624));
      expect(StagePlace.first(const Size(1199, 680), min), const Rect.fromLTWH(32, 28, 1135, 624));
    });

    test('never starts smaller than the smallest window, where the page has room for it', () {
      expect(StagePlace.first(const Size(1120, 680), const Size(1080, 600)), const Rect.fromLTWH(20, 28, 1080, 624));
      expect(StagePlace.first(const Size(1120, 680), const Size(1000, 660)), const Rect.fromLTWH(104, 10, 1000, 660));
      // more than the page less 16 is not to be had
      expect(StagePlace.first(const Size(1120, 680), const Size(2000, 2000)), const Rect.fromLTWH(8, 8, 1104, 664));
      expect(StagePlace.first(const Size(1920, 1080), const Size(1080, 600)), const Rect.fromLTWH(240, 100, 1440, 880));
    });

    test('most of a zone lies outside the window: 4 of 6 px at an edge, 8 of 12 px at a corner', () {
      Rect zone(StageGrip g) => StagePlace.zone(from, g);
      expect(zone(StageGrip.left), const Rect.fromLTRB(196, 100, 202, 800));
      expect(zone(StageGrip.right), const Rect.fromLTRB(1398, 100, 1404, 800));
      expect(zone(StageGrip.top), const Rect.fromLTRB(200, 96, 1400, 102));
      expect(zone(StageGrip.bottom), const Rect.fromLTRB(200, 798, 1400, 804));
      expect(zone(StageGrip.topLeft), const Rect.fromLTRB(192, 92, 204, 104));
      expect(zone(StageGrip.topRight), const Rect.fromLTRB(1396, 92, 1408, 104));
      expect(zone(StageGrip.bottomLeft), const Rect.fromLTRB(192, 796, 204, 808));
      expect(zone(StageGrip.bottomRight), const Rect.fromLTRB(1396, 796, 1408, 808));
    });

    test('the page is wide from 1120 x 680', () {
      expect(<bool>[for (final s in const <Size>[Size(1120, 680), Size(1119, 680), Size(1120, 679)]) StagePlace.isWide(s)], <bool>[true, false, false]);
    });

    test('a side dragged past a limit stops there and the side across from it stays', () {
      for (final g in StageGrip.values) {
        for (final by in const <Offset>[Offset(5000, 5000), Offset(-5000, -5000), Offset(37.4, -21.6)]) {
          final r = StagePlace.sized(from, g, by, page, min);
          final reason = '$g by $by: $r';
          expect(r.width, inInclusiveRange(min.width, page.width - 16), reason: reason);
          expect(r.height, inInclusiveRange(min.height, page.height - 16), reason: reason);
          expect(r.left >= 0 && r.top >= 0 && r.right <= page.width && r.bottom <= page.height, isTrue, reason: reason);
          if (g.x >= 0) expect(r.left, from.left, reason: reason);
          if (g.x <= 0) expect(r.right, from.right, reason: reason);
          if (g.y >= 0) expect(r.top, from.top, reason: reason);
          if (g.y <= 0) expect(r.bottom, from.bottom, reason: reason);
        }
      }
    });

    test('a smaller page moves the window in first, then makes it smaller and lays it in the middle', () {
      expect(StagePlace.within(const Rect.fromLTWH(600, 300, 1000, 600), const Size(1400, 800), min), const Rect.fromLTWH(400, 200, 1000, 600));
      expect(StagePlace.within(const Rect.fromLTWH(240, 100, 1440, 880), const Size(1200, 700), min), const Rect.fromLTWH(8, 8, 1184, 684));
      // only the side the page cut is laid in the middle
      expect(StagePlace.within(const Rect.fromLTWH(240, 30, 1440, 600), const Size(1200, 700), min), const Rect.fromLTWH(8, 30, 1184, 600));
    });
  });

  testWidgets('a wide page shows the window floating in the middle, with a frame and a shadow', (t) async {
    for (final (page, want) in const <(Size, Rect)>[(Size(1920, 1080), Rect.fromLTWH(240, 100, 1440, 880)), (Size(2560, 1440), Rect.fromLTWH(560, 280, 1440, 880))]) {
      await pumpStage(t, page: page);
      expect(t.takeException(), isNull);
      expect(window(t), want);
      expect(t.getRect(find.byType(ServersWindow)), want);
      expect(StageGrip.values.map((g) => key('stage-grip:${g.name}').evaluate().length), everyElement(1));
      final box = t.widget<DecoratedBox>(find.descendant(of: key('stage-window'), matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
      expect((box.borderRadius, box.boxShadow!.length > 1), (BorderRadius.circular(6), true));
      // a shadow, no glow
      for (final s in box.boxShadow!) {
        expect((s.color.r, s.color.g, s.color.b), (0, 0, 0));
      }
      await end(t);
    }
  });

  testWidgets('each look has its ground and its corners', (t) async {
    for (final (skin, ground, radius, dark) in const <(String, int, double, bool)>[
      ('reHLSW', 0xFF111317, 6, true),
      ('Retro Dark', 0xFF171D26, 6, true),
      ('Retro Bright', 0xFFB9BEC6, 6, false),
      ('2003', 0xFF252A22, 0, true),
    ]) {
      await pumpStage(t, skin: skin);
      expect(t.takeException(), isNull, reason: skin);
      expect(t.widget<ColoredBox>(key('stage-ground')).color, Color(ground), reason: skin);
      final clip = t.widget<ClipRRect>(find.descendant(of: key('stage-window'), matching: find.byType(ClipRRect)).first);
      expect(clip.borderRadius, BorderRadius.circular(radius), reason: skin);
      // dots and shade over the tone, drawn apart from the window that moves over them
      final paint = find.descendant(of: key('stage-ground'), matching: find.byType(CustomPaint));
      final painter = t.widget<CustomPaint>(paint).painter! as StageGroundPainter;
      expect((painter.dark, painter.dpr), (dark, 1), reason: skin);
      expect(find.ancestor(of: paint, matching: find.descendant(of: key('stage-ground'), matching: find.byType(RepaintBoundary))), findsOneWidget, reason: skin);
      await end(t);
    }
  });

  test('the ground draws faint dots and a dark shade, never a light or a colour', () {
    for (final dark in const <bool>[true, false]) {
      final p = StageGroundPainter(dark: dark, dpr: 1);
      expect(p.dot.a, inInclusiveRange(0.06, 0.08), reason: 'a dot at 6 to 8 %');
      expect((p.dot.r == p.dot.g, p.dot.g == p.dot.b), (true, true));
      expect((p.shade.r, p.shade.g, p.shade.b), (0, 0, 0));
      expect(p.shade.a, lessThan(0.3));
    }
    expect(StageGroundPainter.pitch, 20);
  });

  testWidgets('the ground shows one dot each 20 px, one device pixel large, darker toward the corners', (t) async {
    for (final dpr in const <double>[1, 1.25, 2]) {
      t.view.devicePixelRatio = dpr;
      t.view.physicalSize = Size(200 * dpr, 120 * dpr);
      addTearDown(t.view.reset);
      final boundary = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ColoredBox(
            color: const Color(0xFF111317),
            child: CustomPaint(painter: StageGroundPainter(dark: true, dpr: dpr), child: const SizedBox.expand()),
          ),
        ),
      );
      late ByteData px;
      late int w;
      await t.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: dpr);
        w = image.width;
        px = (await image.toByteData())!;
        image.dispose();
      });
      int red(int x, int y) => px.getUint8((y * w + x) * 4);
      // the dot of the first cell, and the ground beside it
      final at = (10 * dpr).floor(), size = dpr.floor();
      final dot = red(at, at), ground = red(at - 1, at - 1);
      expect(dot, greaterThan(ground), reason: '$dpr');
      expect(dot - ground, lessThan(30), reason: 'a faint dot at $dpr');
      // sharp: its neighbours have the ground's tone (the shade changes it by a step at most)
      for (final beside in <int>[red(at + size, at), red(at, at + size), red(at - 1, at)]) {
        expect(beside, closeTo(ground, 1), reason: '$dpr');
      }
      // the middle is the lightest place, a corner the darkest
      final mid = red((100 * dpr).round() + 3, (60 * dpr).round() + 3);
      expect(red(2, 2), lessThan(mid), reason: '$dpr');
      expect(mid, 0x11, reason: 'no shade in the middle at $dpr');
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a small page is filled, without Maximize or extra title bar button', (t) async {
    for (final skin in const <String>['reHLSW', 'Retro Dark', '2003']) {
      for (final page in const <Size>[Size(1119, 900), Size(1400, 679), Size(760, 620)]) {
        await pumpStage(t, page: page, skin: skin);
        expect(t.takeException(), isNull, reason: '$skin $page');
        expect(window(t), Offset.zero & page, reason: '$skin $page');
        expect(key('stage-grip:left'), findsNothing);
        expect(key('caption:stage'), findsNothing);
        expect(key('caption:desktop-app'), findsNothing);
        // nothing to maximize there
        await doubleTap(t, bar(t));
        expect(window(t), Offset.zero & page);
        await end(t);
      }
    }
  });

  testWidgets('the notice of a game for the desktop app stands in the part of a small page that is in view', (t) async {
    final (m, ui) = await pumpStage(t, page: const Size(760, 620), game: false);
    ui.setInfo(false);
    (m.net as FakeNet).onDesktopOnly = (d) => d.name == 'Xonotic';
    m.chooseGame('Xonotic');
    await t.pump();
    await t.pump();
    await t.pump();
    final stage = t.state<WebStageState>(find.byType(WebStage));
    expect(stage.hiddenX.value, (left: 0.0, right: 240.0));
    final area = t.getRect(find.byType(DesktopAppNotice));
    var text = t.getRect(find.text('Xonotic requires the desktop app'));
    expect((text.left > 200, text.right < 760), (true, true), reason: '$text');
    // in the middle of what the page shows of its place
    expect(text.center.dx, closeTo((area.left + 760) / 2, 1));
    // scrolled to the other end the left part is away: the notice stays between the ends of the page
    final x = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.horizontal).first).position;
    x.jumpTo(x.maxScrollExtent);
    await t.pump();
    await t.pump();
    await t.pump();
    expect(stage.hiddenX.value, (left: 240.0, right: 0.0));
    final moved = t.getRect(find.byType(DesktopAppNotice));
    text = t.getRect(find.text('Xonotic requires the desktop app'));
    expect((text.left >= 0, text.right <= 760), (true, true), reason: '$text');
    expect(text.center.dx, closeTo((math.max(0, moved.left) + math.min(760, moved.right)) / 2, 1));
    await end(t);
  });

  testWidgets('on a scrolled small page Maximize stays hidden', (t) async {
    await pumpStage(t, page: const Size(760, 620));
    expect(t.getSize(find.byType(ServersWindow)), const Size(1000, 620));
    final x = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.horizontal).first).position;
    x.jumpTo(x.maxScrollExtent);
    await t.pump();
    await t.pump();
    expect(key('caption:desktop-app'), findsNothing);
    expect(key('caption:stage'), findsNothing);
    await end(t);
  });

  testWidgets('Maximize fills the page and Restore brings the place back, by button and by double click', (t) async {
    for (final skin in const <String>['reHLSW', 'Retro Dark', '2003']) {
      final (m, _) = await pumpStage(t, skin: skin);
      final kept = t.state(find.byType(ServersWindow));
      await drag(t, bar(t), const Offset(-60, 40));
      final placed = window(t);
      expect(placed.topLeft, const Offset(180, 140), reason: skin);
      expect(t.getRect(key('caption:stage')).right, inInclusiveRange(placed.right - 7, placed.right), reason: skin);
      await t.tap(key('caption:stage'));
      await t.pump();
      expect(window(t), const Rect.fromLTWH(0, 0, 1920, 1080), reason: skin);
      expect(key('stage-grip:left'), findsNothing);
      // a drag of the bar moves nothing now
      await drag(t, bar(t), const Offset(50, 50));
      expect(window(t).topLeft, Offset.zero);
      await t.tap(key('caption:stage'));
      await t.pump();
      expect(window(t), placed, reason: skin);
      await t.pump(const Duration(seconds: 1));
      await doubleTap(t, bar(t));
      expect(window(t), const Rect.fromLTWH(0, 0, 1920, 1080), reason: skin);
      await doubleTap(t, bar(t));
      expect(window(t), placed, reason: skin);
      expect(t.state(find.byType(ServersWindow)), same(kept), reason: 'the window keeps its state');
      expect(opened, isEmpty);
      expect((m.game, t.takeException()), (q3, null));
      await end(t);
    }
  });

  testWidgets('the Maximize button of the bar does not move the window', (t) async {
    for (final skin in const <String>['reHLSW', 'Retro Dark', '2003']) {
      await pumpStage(t, skin: skin);
      final at = window(t);
      expect(key('caption:desktop-app'), findsNothing, reason: skin);
      await drag(t, t.getCenter(key('caption:stage')), const Offset(-80, 60));
      expect(window(t), at, reason: skin);
      await end(t);
    }
  });

  testWidgets('the Maximize button shows its tooltip on hover', (t) async {
    await pumpStage(t);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(key('caption:stage')));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Maximize'), findsOneWidget);
    await mouse.removePointer();
    await end(t);
  });

  testWidgets('the title bar moves the window, never beyond the page', (t) async {
    await pumpStage(t);
    await drag(t, bar(t), const Offset(100, 50));
    expect(window(t), const Rect.fromLTWH(340, 150, 1440, 880));
    await drag(t, bar(t), const Offset(3000, 3000));
    expect(window(t), const Rect.fromLTWH(480, 200, 1440, 880));
    await drag(t, bar(t), const Offset(-3000, -3000));
    expect(window(t), const Rect.fromLTWH(0, 0, 1440, 880));
    await end(t);
  });

  testWidgets('2003 moves by its title too, and a click on it opens the switcher', (t) async {
    await pumpStage(t, skin: '2003');
    await drag(t, window(t).topLeft + const Offset(40, 16), const Offset(30, 20));
    expect(window(t).topLeft, const Offset(270, 120));
    await end(t);
  });

  testWidgets('edges and corners size the window within the smallest one of the look and the page less 16', (t) async {
    final (_, ui) = await pumpStage(t);
    expect(ui.serversMin, const Size(1000, 600));
    const cursors = <StageGrip, MouseCursor>{
      StageGrip.left: SystemMouseCursors.resizeLeftRight,
      StageGrip.right: SystemMouseCursors.resizeLeftRight,
      StageGrip.top: SystemMouseCursors.resizeUpDown,
      StageGrip.bottom: SystemMouseCursors.resizeUpDown,
      StageGrip.topLeft: SystemMouseCursors.resizeUpLeftDownRight,
      StageGrip.bottomRight: SystemMouseCursors.resizeUpLeftDownRight,
      StageGrip.topRight: SystemMouseCursors.resizeUpRightDownLeft,
      StageGrip.bottomLeft: SystemMouseCursors.resizeUpRightDownLeft,
    };
    for (final e in cursors.entries) {
      final zone = key('stage-grip:${e.key.name}');
      expect(t.widget<MouseRegion>(find.descendant(of: zone, matching: find.byType(MouseRegion))).cursor, e.value);
      final size = t.getSize(zone);
      expect(e.key.corner ? size : Size(size.shortestSide, 0), e.key.corner ? const Size(12, 12) : const Size(6, 0));
    }
    await drag(t, window(t).centerLeft, const Offset(100, 0));
    expect(window(t), const Rect.fromLTRB(340, 100, 1680, 980));
    await drag(t, window(t).centerLeft, const Offset(3000, 0));
    expect(window(t), const Rect.fromLTRB(680, 100, 1680, 980), reason: 'the right side stays');
    await drag(t, window(t).topCenter, const Offset(0, 3000));
    expect(window(t), const Rect.fromLTRB(680, 380, 1680, 980), reason: 'the bottom stays');
    // at its smallest the window still shows all of itself: nothing scrolls inside
    expect(t.getSize(find.byType(ServersWindow)), const Size(1000, 600));
    await drag(t, window(t).topLeft, const Offset(-3000, -3000));
    expect(window(t), const Rect.fromLTRB(0, 0, 1680, 980));
    await drag(t, window(t).bottomRight, const Offset(3000, 3000));
    expect(window(t), const Rect.fromLTRB(0, 0, 1904, 1064));
    await drag(t, window(t).bottomRight, const Offset(-3000, -3000));
    expect(window(t), const Rect.fromLTRB(0, 0, 1000, 600));
    expect(t.takeException(), isNull);
    await end(t);
  });

  testWidgets('the smallest window follows the look, and the first place is never smaller', (t) async {
    final (_, ui) = await pumpStage(t, skin: '2003', page: const Size(1120, 680));
    expect(ui.serversMin, const Size(1080, 600));
    expect(window(t), const Rect.fromLTWH(20, 28, 1080, 624));
    // the title bar and the whole window are in view: no scroll inside
    expect(t.getRect(find.byType(ServersWindow)), window(t));
    expect(t.state<WebStageState>(find.byType(WebStage)).hiddenX.value, (left: 0.0, right: 0.0));
    await drag(t, window(t).bottomRight, const Offset(-3000, -3000));
    expect(window(t).size, const Size(1080, 600));
    expect(t.takeException(), isNull);
    await end(t);
  });

  testWidgets('back over a limit the edge follows the pointer from where it was taken', (t) async {
    await pumpStage(t);
    final g = await t.startGesture(window(t).centerLeft, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(1500, 0));
    await t.pump();
    expect(window(t).left, 680);
    await g.moveBy(const Offset(-1450, 0));
    await t.pump();
    expect((window(t).left, window(t).right), (290, 1680));
    await g.up();
    await end(t);
  });

  testWidgets('while an edge is dragged its cursor lies over the whole page, and a second drag starts nothing', (t) async {
    await pumpStage(t);
    expect(key('stage-held'), findsNothing);
    final g = await t.startGesture(window(t).centerRight, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(-40, 0));
    await t.pump();
    final held = t.widget<MouseRegion>(key('stage-held'));
    expect((held.cursor, held.opaque), (SystemMouseCursors.resizeLeftRight, true));
    expect(t.getRect(key('stage-held')), const Rect.fromLTWH(0, 0, 1920, 1080));
    // far from the edge the cursor is still the one of the edge
    await g.moveBy(const Offset(-200, 37));
    await t.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.resizeLeftRight);
    final sized = window(t);
    expect(sized, const Rect.fromLTRB(240, 100, 1440, 980));
    // the title bar taken by another pointer moves nothing while the edge is held
    t.state<WebStageState>(find.byType(WebStage))
      ..dragStart(const Offset(500, 110))
      ..dragMove(const Offset(600, 210))
      ..dragEnd();
    await t.pump();
    expect(window(t), sized);
    await g.moveBy(const Offset(40, 0));
    await t.pump();
    expect(window(t).right, 1480, reason: 'the drag of the edge goes on');
    await g.up();
    await t.pump();
    expect(key('stage-held'), findsNothing);
    await end(t);
  });

  testWidgets('a click on the ground or on an edge closes an open popup, and so does a move of the window', (t) async {
    await pumpStage(t);
    Future<void> open() async {
      await t.tap(key('game-picker'));
      await t.pumpAndSettle();
      expect(key('game-picker-popup'), findsOneWidget);
    }

    await open();
    await t.tapAt(const Offset(120, 900));
    await t.pumpAndSettle();
    expect(key('game-picker-popup'), findsNothing, reason: 'the ground');
    await open();
    final g = await t.startGesture(window(t).centerRight + const Offset(2, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(key('game-picker-popup'), findsNothing, reason: 'an edge');
    await g.up();
    await g.removePointer();
    await t.pump();
    await open();
    t.state<WebStageState>(find.byType(WebStage)).toggleMaximized();
    await t.pumpAndSettle();
    expect(key('game-picker-popup'), findsNothing, reason: 'Maximize');
    await end(t);
  });

  testWidgets('a smaller page keeps the window inside, a small one is filled, and the place comes back', (t) async {
    await pumpStage(t);
    await drag(t, bar(t), const Offset(3000, 3000));
    t.view.physicalSize = const Size(1300, 760);
    await t.pump();
    // made smaller by the page, the window lies in its middle
    expect(window(t), const Rect.fromLTRB(8, 8, 1292, 752));
    t.view.physicalSize = const Size(900, 700);
    await t.pump();
    expect(window(t), const Rect.fromLTWH(0, 0, 900, 700));
    t.view.physicalSize = const Size(1920, 1080);
    await t.pump();
    expect(window(t), const Rect.fromLTWH(480, 200, 1440, 880));
    expect(t.takeException(), isNull);
    await end(t);
  });

  group('on a window away from the corner', () {
    for (final maximized in const <bool>[false, true]) {
      final how = maximized ? 'maximized' : 'floating';

      Future<(ServersModel, UiSettings)> open(WidgetTester t, String skin) async {
        final got = await pumpStage(t, skin: skin);
        if (maximized) {
          await t.tap(key('caption:stage'));
        } else {
          await drag(t, bar(t), const Offset(70, 30));
          expect(window(t).topLeft, const Offset(310, 130));
        }
        await t.pump(const Duration(seconds: 1));
        expect(t.getRect(key('window-overlay')), window(t));
        return got;
      }

      testWidgets('Choose game opens under its field, $how', (t) async {
        await open(t, 'reHLSW');
        final field = t.getRect(key('game-picker'));
        await t.tap(key('game-picker'));
        await t.pumpAndSettle();
        final popup = t.getRect(key('game-picker-popup'));
        final inner = t.renderObject<RenderBox>(find.descendant(of: key('game-picker'), matching: find.byType(GestureDetector)).first);
        final box = inner.localToGlobal(Offset.zero) & inner.size;
        expect((popup.top - box.bottom).abs(), lessThanOrEqualTo(4), reason: '$popup under $field');
        expect((popup.left - box.left).abs(), lessThanOrEqualTo(8), reason: '$popup under $field');
        const stage = Rect.fromLTWH(0, 0, 1920, 1080);
        expect(stage.expandToInclude(popup), stage);
        await end(t);
      });

      testWidgets('a menu opens at the pointer, $how', (t) async {
        await open(t, 'reHLSW');
        final at = window(t).topLeft + const Offset(500, 300);
        final close = showMenuAt(t.element(find.byType(ServersWindow)), at, <MenuEntry>[MenuEntry('Copy', onTap: () {})]);
        await t.pumpAndSettle();
        final entry = t.getRect(find.text('Copy'));
        expect(entry.left - at.dx, inInclusiveRange(0, 40));
        expect(entry.top - at.dy, inInclusiveRange(0, 16));
        close();
        await end(t);
      });

      testWidgets('the menu of a row opens at the click, $how', (t) async {
        await open(t, 'reHLSW');
        final at = t.getCenter(find.text('Server 1').first);
        await t.tapAt(at, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
        await t.pumpAndSettle();
        final entry = t.getRect(find.text('Connect').last);
        expect(entry.left - at.dx, inInclusiveRange(0, 40));
        expect(entry.top - at.dy, inInclusiveRange(0, 16));
        await end(t);
      });

      testWidgets('the Server list box of Retro drops under itself, $how', (t) async {
        await open(t, 'Retro Dark');
        final box = t.getRect(key('win-source'));
        await t.tap(key('win-source'));
        await t.pumpAndSettle();
        final first = t.getRect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('win-source:')).first);
        expect(first.top - box.bottom, inInclusiveRange(-1, 12));
        expect((first.left - box.left).abs(), lessThanOrEqualTo(12));
        await end(t);
      });

      testWidgets('a tip opens by the pointer, $how', (t) async {
        await open(t, 'reHLSW');
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        final at = t.getCenter(key('caption:stage'));
        await mouse.moveTo(at);
        await t.pump(const Duration(milliseconds: 600));
        final tip = t.getRect(find.text(maximized ? 'Restore' : 'Maximize'));
        expect(tip.top - at.dy, inInclusiveRange(0, 40));
        const stage = Rect.fromLTWH(0, 0, 1920, 1080);
        expect(stage.expandToInclude(tip), stage);
        await mouse.removePointer();
        await end(t);
      });

      testWidgets('the 2003 switcher menu opens at the title, $how', (t) async {
        await open(t, '2003');
        final at = window(t).topLeft + const Offset(40, 16);
        await t.tapAt(at);
        await t.pumpAndSettle();
        final entry = t.getRect(key('switcher:about'));
        expect(entry.left - at.dx, inInclusiveRange(0, 4));
        expect(entry.top - at.dy, inInclusiveRange(0, 180));
        await end(t);
      });
    }
  });

  testWidgets('dialogs know the size of the window, not of the page', (t) async {
    await pumpStage(t);
    expect(MediaQuery.sizeOf(t.element(find.byType(ServersWindow))), const Size(1440, 880));
    await t.tap(key('caption:stage'));
    await t.pump();
    expect(MediaQuery.sizeOf(t.element(find.byType(ServersWindow))), const Size(1920, 1080));
    await end(t);
  });

  group('the shortcuts on the ground', () {
    final desktop = key('stage-desktop-shortcut'), github = key('stage-github-shortcut'), discord = key('stage-discord-shortcut');
    const page = 'https://github.com/triple030/reHLSW', download = 'https://github.com/triple030/reHLSW/releases/latest', chat = 'https://discord.gg/JsQGqjFXR';
    final all = <({Finder at, String label, String url, String address, String says})>[
      (at: desktop, label: 'Download', url: download, address: 'github.com/triple030/reHLSW/releases/latest', says: 'Download reHLSW desktop app on GitHub'),
      (at: github, label: 'GitHub', url: page, address: 'github.com/triple030/reHLSW', says: 'GitHub'),
      (at: discord, label: 'Discord', url: chat, address: 'discord.gg/JsQGqjFXR', says: 'Discord'),
    ];

    BoxDecoration frame(WidgetTester t, Finder at) =>
        t.widget<Container>(find.descendant(of: at, matching: find.byType(Container)).first).decoration! as BoxDecoration;
    FocusNode node(WidgetTester t, Finder at) => Focus.of(t.element(find.descendant(of: at, matching: find.byType(GestureDetector)).first));
    Finder painted(Finder at, double size) => find.descendant(of: at, matching: find.byWidgetPredicate((w) => w is CustomPaint && w.size == Size.square(size)));

    testWidgets('stand in a column at the top left with icon, arrow and name, and open their pages, in every look', (t) async {
      for (final skin in const <String>['reHLSW', 'Retro Dark', 'Retro Bright', '2003']) {
        await pumpStage(t, skin: skin);
        expect(t.takeException(), isNull, reason: skin);
        expect(find.descendant(of: desktop, matching: find.byType(RehlswAppBadge)), findsOneWidget, reason: skin);
        final badgePaint = t.widget<CustomPaint>(painted(desktop, 32));
        expect(badgePaint.painter, isA<LogoMarkPainter>(), reason: skin);
        var above = 0.0;
        for (final s in all) {
          final reason = '$skin ${s.label}';
          final at = t.getRect(s.at);
          expect((at.left, at.width), (18, 76), reason: reason);
          if (s.at == desktop) {
            expect(at.top, 20, reason: reason);
          } else {
            expect(at.top - above, inInclusiveRange(12, 14), reason: reason);
          }
          above = at.bottom;
          expect(at.right, lessThan(window(t).left), reason: reason);
          final icon = t.getRect(painted(s.at, 32));
          expect(icon.size, const Size(32, 32), reason: reason);
          expect((icon.left, icon.top), (icon.left.roundToDouble(), icon.top.roundToDouble()), reason: '$reason: on whole pixels');
          final arrow = t.getRect(painted(s.at, 11));
          expect((arrow.left, arrow.bottom), (icon.left, icon.bottom), reason: reason);
          final name = t.widget<Text>(find.descendant(of: s.at, matching: find.text(s.label)));
          expect((name.maxLines, name.textAlign), (2, TextAlign.center), reason: reason);
          final text = t.getRect(find.descendant(of: s.at, matching: find.text(s.label)));
          expect(text.center.dx, closeTo(icon.center.dx, 1), reason: reason);
          final bright = skin == 'Retro Bright';
          expect(name.style!.color, Color(bright ? 0xFF16181C : 0xFFFFFFFF), reason: reason);
          // one hard pixel of shadow on a dark ground, none on a bright one
          expect(
            <(Offset, double)>[for (final s in name.style!.shadows ?? const <Shadow>[]) (s.offset, s.blurRadius)],
            bright ? isEmpty : <(Offset, double)>[(const Offset(0, 1), 0)],
            reason: reason,
          );
          await t.tap(s.at);
          await t.pump();
          expect(opened, <String>[s.url], reason: reason);
          opened.clear();
        }
        await end(t);
      }
    });

    testWidgets('the GitHub and the Discord icon are drawn sharp in their colours, the mark white', (t) async {
      final boundary = GlobalKey();
      for (final (painter, badge) in const <(CustomPainter, int)>[(GitHubIconPainter(), 0x1F2328), (DiscordIconPainter(), 0x5865F2)]) {
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(key: boundary, child: CustomPaint(size: const Size(32, 32), painter: painter)),
          ),
        );
        late ByteData px;
        await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          px = (await image.toByteData())!;
          image.dispose();
        });
        int rgba(int x, int y) => px.getUint32((y * 32 + x) * 4);
        expect(rgba(0, 0) & 0xFF, lessThan(128), reason: 'a round corner');
        // inside the badge, beside the mark
        expect(rgba(16, 2) >> 8, badge);
        final count = <int, int>{};
        for (var y = 0; y < 32; y++) {
          for (var x = 0; x < 32; x++) {
            count.update(rgba(x, y) >> 8, (n) => n + 1, ifAbsent: () => 1);
          }
        }
        expect(count[0xFFFFFF], greaterThan(120), reason: 'the white mark');
        expect(count[badge], greaterThan(300), reason: 'the badge around it');
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('are clear of the window on every common width', (t) async {
      for (final skin in const <String>['reHLSW', '2003']) {
        for (final size in const <Size>[Size(1366, 768), Size(1440, 900), Size(1536, 864), Size(1600, 900), Size(1920, 1080), Size(2560, 1440)]) {
          await pumpStage(t, skin: skin, page: size);
          final reason = '$skin $size';
          expect(t.takeException(), isNull, reason: reason);
          expect(window(t).left, greaterThanOrEqualTo(104), reason: reason);
          expect(window(t).right, lessThanOrEqualTo(size.width - 16), reason: reason);
          for (final s in all) {
            expect(t.getRect(s.at).overlaps(window(t)), isFalse, reason: '$reason ${s.label}');
            expect(node(t, s.at).canRequestFocus, isTrue, reason: '$reason ${s.label}');
            await t.tap(s.at);
          }
          expect(opened, <String>[for (final s in all) s.url], reason: '$reason: nothing lies over them');
          opened.clear();
          await end(t);
        }
      }
    });

    testWidgets('show the frame of a chosen icon and a hand under the pointer, and their address as the tip', (t) async {
      await pumpStage(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(900, 1050));
      for (final s in all) {
        expect((frame(t, s.at).color, (frame(t, s.at).border! as Border).top.color.a), (null, 0), reason: s.label);
        await mouse.moveTo(t.getCenter(s.at));
        await t.pump();
        expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.click, reason: s.label);
        for (final other in all) {
          expect(frame(t, other.at).color != null, other.at == s.at, reason: 'the pointer on ${s.label}: ${other.label}');
        }
        final lit = frame(t, s.at);
        expect((lit.color!.r, lit.color!.g, lit.color!.b), (const Color(0xFF2563EB).r, const Color(0xFF2563EB).g, const Color(0xFF2563EB).b));
        expect(lit.color!.a, inInclusiveRange(0.15, 0.4), reason: 'a tint, the ground shows through');
        final edge = (lit.border! as Border).top;
        expect((edge.width, edge.color.a > 0.7), (1, true));
        await t.pump(const Duration(milliseconds: 600));
        expect(find.text(s.address), findsOneWidget, reason: s.label);
        await mouse.moveTo(const Offset(900, 1050));
        await t.pump();
        expect(frame(t, s.at).color, isNull, reason: s.label);
        expect(find.text(s.address), findsNothing, reason: s.label);
      }
      await mouse.removePointer();
      await end(t);
    });

    testWidgets('are links for the keyboard and for a screen reader', (t) async {
      final semantics = t.ensureSemantics();
      await pumpStage(t);
      for (final s in all) {
        expect(t.getSemantics(find.bySemanticsLabel(s.says)), isSemantics(isLink: true, hasTapAction: true, isFocusable: true), reason: s.label);
        node(t, s.at).requestFocus();
        await t.pump();
        expect(frame(t, s.at).color, isNotNull, reason: '${s.label}: the focus shows as the pointer does');
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await t.pump();
        expect(opened, <String>[s.url, s.url], reason: s.label);
        opened.clear();
      }
      semantics.dispose();
      await end(t);
    });

    testWidgets('one the window lies over takes no keyboard focus, one beside it does', (t) async {
      await pumpStage(t);
      List<bool> takes() => <bool>[for (final s in all) node(t, s.at).canRequestFocus];
      expect(takes(), <bool>[true, true, true]);
      node(t, discord).requestFocus();
      await t.pump();
      expect(node(t, discord).hasFocus, isTrue);
      // the window over the lower two: its top edge lies between the first and the second one
      final between = ((t.getRect(desktop).bottom + t.getRect(github).top) / 2).roundToDouble();
      await drag(t, bar(t), Offset(-window(t).left, between - window(t).top));
      expect(window(t).topLeft, Offset(0, between));
      expect(takes(), <bool>[true, false, false]);
      await t.pump();
      expect((node(t, discord).hasFocus, frame(t, discord).color), (false, null), reason: 'a covered one gives the focus up');
      await drag(t, bar(t), const Offset(0, -3000));
      expect(takes(), <bool>[false, false, false]);
      // Tab goes round without them
      for (var i = 0; i < 40; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        for (final s in all) {
          expect(node(t, s.at).hasFocus, isFalse, reason: 'Tab $i ${s.label}');
        }
      }
      await drag(t, bar(t), const Offset(3000, 0));
      expect(takes(), <bool>[true, true, true]);
      await end(t);
      // no room beside the 2003 window at 1120: it starts over all three
      await pumpStage(t, skin: '2003', page: const Size(1120, 680));
      expect(takes(), <bool>[false, false, false]);
      await end(t);
    });

    testWidgets('a click on one closes an open popup', (t) async {
      await pumpStage(t);
      for (final s in all) {
        await t.tap(key('game-picker'));
        await t.pumpAndSettle();
        expect(key('game-picker-popup'), findsOneWidget, reason: s.label);
        // the full-viewport popup barrier consumes the click outside the window and closes the popup cleanly
        await t.tapAt(t.getCenter(s.at));
        await t.pumpAndSettle();
        expect((key('game-picker-popup').evaluate().length, OpenPopups.count), (0, 0), reason: s.label);
        expect(opened, isEmpty, reason: '${s.label}: barrier absorbs outside click');
        // a second click now activates the desktop shortcut
        await t.tap(s.at);
        await t.pump();
        expect(opened, <String>[s.url], reason: s.label);
        opened.clear();
      }
      await end(t);
    });

    testWidgets('the window glides over them, and a window that fills the page has none', (t) async {
      await pumpStage(t);
      await drag(t, bar(t), const Offset(-3000, -3000));
      expect(window(t).topLeft, Offset.zero);
      for (final s in all) {
        expect(s.at, findsOneWidget);
        // the window lies over it and takes the click
        await t.tapAt(t.getCenter(s.at));
        await t.pump();
      }
      expect(opened, isEmpty);
      await t.pump(const Duration(seconds: 1));
      await t.tap(key('caption:stage'));
      await t.pump();
      for (final s in all) {
        expect(s.at, findsNothing, reason: 'maximized');
      }
      await end(t);
      await pumpStage(t, page: const Size(760, 620));
      for (final s in all) {
        expect(s.at, findsNothing, reason: 'a small page');
      }
      await end(t);
    });
  });

  testWidgets('stage watermark sits top-right behind the window, ignores taps, and hides when maximized or narrow', (t) async {
    for (final (skin, opacity, ink) in const <(String, double, int)>[
      ('reHLSW', 0.24, 0xFFFFFFFF),
      ('Retro Bright', 0.28, 0xFF1F2328),
    ]) {
      await pumpStage(t, skin: skin, page: const Size(1920, 1080));
      final watermark = key('stage-watermark');
      expect(watermark, findsOneWidget, reason: skin);
      final rect = t.getRect(watermark);
      expect(rect.top, 20, reason: skin);
      expect(rect.right, closeTo(1920 - 22, 0.5), reason: skin);
      expect(rect.height, closeTo(28, 0.5), reason: skin);

      final op = t.widget<Opacity>(find.descendant(of: watermark, matching: find.byType(Opacity)));
      expect(op.opacity, opacity, reason: skin);
      final label = t.widget<Text>(find.descendant(of: watermark, matching: find.text('reHLSW')));
      expect(label.style!.color, Color(ink), reason: skin);
      final markPaint = t.widget<CustomPaint>(find.descendant(of: watermark, matching: find.byType(CustomPaint)));
      final markPainter = markPaint.painter! as LogoMarkPainter;
      expect((markPainter.head, markPainter.nine, markPainter.plate), (const Color(0xFFFFB020), Color(ink), null), reason: skin);

      // behind stage-window in the stage Stack
      final stack = t.widget<Stack>(find.descendant(of: find.byType(WebStage), matching: find.byType(Stack)).first);
      final watermarkIndex = stack.children.indexWhere(
        (w) => w is Positioned && w.child.key == const ValueKey<String>('stage-watermark'),
      );
      final windowIndex = stack.children.indexWhere((w) => w.key == const ValueKey<String>('stage-window'));
      expect(watermarkIndex, greaterThanOrEqualTo(0), reason: skin);
      expect(watermarkIndex, lessThan(windowIndex), reason: skin);

      // does not intercept taps on stage-ground
      final center = rect.center;
      final hit = HitTestResult();
      t.binding.hitTestInView(hit, center, t.view.viewId);
      final groundRender = t.renderObject(key('stage-ground'));
      final watermarkRender = t.renderObject(watermark);
      expect(hit.path.any((e) => identical(e.target, groundRender)), isTrue, reason: skin);
      expect(hit.path.any((e) => identical(e.target, watermarkRender)), isFalse, reason: skin);

      // tapping over the watermark still closes an open popup cleanly
      await t.tap(skin == 'reHLSW' ? key('game-picker') : key('win-source'));
      await t.pumpAndSettle();
      expect(OpenPopups.count, greaterThan(0), reason: skin);
      await t.tapAt(center);
      await t.pumpAndSettle();
      expect(OpenPopups.count, 0, reason: skin);

      // hidden when maximized, restored when unmaximized
      await t.tap(key('caption:stage'));
      await t.pump();
      expect(watermark, findsNothing, reason: '$skin maximized');
      await t.tap(key('caption:stage'));
      await t.pump();
      expect(watermark, findsOneWidget, reason: '$skin restored');

      expect(t.takeException(), isNull, reason: skin);
      await end(t);
    }

    // absent on narrow viewports
    await pumpStage(t, page: const Size(760, 620));
    expect(key('stage-watermark'), findsNothing);
    expect(t.takeException(), isNull);
    await end(t);
  });

  testWidgets('a page made small in the middle of a drag ends it: made wide again nothing is held and a new drag works', (t) async {
    for (final edge in const <bool>[true, false]) {
      final reason = edge ? 'an edge' : 'the title bar';
      await pumpStage(t);
      final g = await t.startGesture(edge ? window(t).centerRight : bar(t), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(-40, 0));
      await t.pump();
      expect(key('stage-held'), edge ? findsOneWidget : findsNothing, reason: reason);
      final placed = window(t);
      t.view.physicalSize = const Size(1000, 640);
      await t.pump();
      expect((t.takeException(), window(t)), (null, const Rect.fromLTWH(0, 0, 1000, 640)), reason: reason);
      expect(key('stage-held'), findsNothing, reason: reason);
      // wide again with the button still down
      t.view.physicalSize = const Size(1920, 1080);
      await t.pump();
      expect(key('stage-held'), findsNothing, reason: reason);
      expect(window(t), placed, reason: reason);
      await g.moveBy(const Offset(-90, 30));
      await t.pump();
      expect(window(t), placed, reason: '$reason: the old drag is over');
      await g.up();
      await g.removePointer();
      await t.pump(const Duration(seconds: 1));
      await drag(t, bar(t), const Offset(20, 30));
      expect(window(t).topLeft, placed.topLeft + const Offset(20, 30), reason: '$reason: the title bar moves the window');
      await drag(t, window(t).centerRight, const Offset(-50, 0));
      expect(window(t).width, placed.width - 50, reason: '$reason: an edge sizes it');
      expect((key('stage-held').evaluate().length, t.takeException()), (0, null), reason: reason);
      await end(t);
    }
  });

  testWidgets('a font that arrives late drops the painted texts and draws the windows again', (t) async {
    await pumpStage(t, skin: '2003');
    watchSystemFonts();
    // the menu of the title is painted text
    await t.tapAt(window(t).topLeft + const Offset(40, 16));
    await t.pumpAndSettle();
    expect(key('switcher:about'), findsOneWidget);
    PxPaint.width('2003', 'late face');
    expect((Px.cached > 0, PxPaint.cached > 0), (true, true));
    // what the engine sends when a fallback face was loaded
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.system.name,
      SystemChannels.system.codec.encodeMessage(<String, String>{'type': 'fontsChange'}),
      (_) {},
    );
    expect((Px.cached, PxPaint.cached), (0, 0));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(Px.cached, greaterThan(0), reason: 'the menu was painted again');
    await end(t);
  });

  testWidgets('a double click of the bar counts though the hand moves, a move or a slow second click does not', (t) async {
    const full = Rect.fromLTWH(0, 0, 1920, 1080);
    for (final skin in const <String>['reHLSW', '2003']) {
      await pumpStage(t, skin: skin);
      // the hand moves 3 px while the button is down: a drag begins, and it is still the first click
      final at = bar(t);
      final g = await t.startGesture(at, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(3, 0));
      await g.up();
      await g.removePointer();
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(at + const Offset(3, 1), kind: PointerDeviceKind.mouse);
      await t.pump();
      expect(window(t), full, reason: skin);
      await t.pump(const Duration(seconds: 1));
      await t.tap(key('caption:stage'));
      await t.pump(const Duration(seconds: 1));
      // a move of the window, then a click at once
      await drag(t, bar(t), const Offset(-60, 40));
      final moved = window(t);
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse);
      await t.pump();
      expect(window(t), moved, reason: '$skin: a click after a move');
      // two clicks further apart than a double click
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse);
      await t.pump();
      expect(window(t), moved, reason: '$skin: slow clicks');
      // the other button
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await t.pump();
      expect(window(t), moved, reason: '$skin: the right button');
      // and two clicks at two places
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(bar(t), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(bar(t) + const Offset(40, 0), kind: PointerDeviceKind.mouse);
      await t.pump();
      expect(window(t), moved, reason: '$skin: two places');
      expect(opened, isEmpty, reason: skin);
      expect(t.takeException(), isNull, reason: skin);
      await t.pump(const Duration(seconds: 1));
      await end(t);
    }
  });

  testWidgets('the line around the window is whole device pixels wide at every zoom, and the window lies on them', (t) async {
    for (final skin in const <String>['reHLSW', '2003']) {
      for (final (dpr, line) in const <(double, double)>[(1, 1), (1.1, 1 / 1.1), (1.25, 0.8), (1.5, 1 / 1.5), (2, 1), (2.5, 0.8)]) {
        await pumpStage(t, skin: skin, dpr: dpr);
        expect(t.takeException(), isNull, reason: '$skin $dpr');
        // ignore: avoid_dynamic_calls
        expect((t.widget<CustomPaint>(key('stage-frame')).foregroundPainter! as dynamic).line as double, closeTo(line, 1e-9), reason: '$skin $dpr');
        final r = window(t);
        for (final v in <double>[r.left, r.top, r.width, r.height]) {
          expect(v * dpr, closeTo((v * dpr).roundToDouble(), 1e-6), reason: '$skin $dpr: $r');
        }
        await end(t);
      }
    }
  });

  testWidgets('the Maximize and Restore button says what it is', (t) async {
    final semantics = t.ensureSemantics();
    for (final skin in const <String>['reHLSW', '2003']) {
      await pumpStage(t, skin: skin);
      expect(key('caption:desktop-app'), findsNothing, reason: skin);
      expect(t.getSemantics(find.bySemanticsLabel('Maximize')), isSemantics(isButton: true, hasTapAction: true), reason: skin);
      await t.tap(key('caption:stage'));
      await t.pump();
      expect(t.getSemantics(find.bySemanticsLabel('Restore')), isSemantics(isButton: true, hasTapAction: true), reason: skin);
      await end(t);
    }
    semantics.dispose();
  });

  // For a look at the stage: REHLSW_STAGE_OUT=DIR (environment or --dart-define) writes a picture of each look there.
  // No picture is compared.
  const defined = String.fromEnvironment('REHLSW_STAGE_OUT');
  final shots = Platform.environment['REHLSW_STAGE_OUT'] ?? (defined.isEmpty ? null : defined);
  testWidgets('the stage as a picture', skip: shots == null, (t) async {
    final out = shots!;
    for (final (skin, dpr) in const <(String, double)>[('reHLSW', 1), ('Retro Dark', 1), ('Retro Bright', 1), ('2003', 1), ('2003', 1.25)]) {
      await pumpStage(t, skin: skin, dpr: dpr, page: const Size(1600, 900));
      // the mark of the shortcut is read from the files of the program
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      final view = t.binding.renderViews.first;
      await t.runAsync(() async {
        final image = await (view.debugLayer! as OffsetLayer).toImage(Offset.zero & view.size * dpr);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File('$out/stage-${skin.replaceAll(' ', '-')}-${(dpr * 100).round()}.png').writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
      await end(t);
    }
  });

  testWidgets('without a stage the title bar has none of its buttons', (t) async {
    await pumpSkin(t, 'reHLSW');
    expect((key('caption:desktop-app').evaluate().length, key('caption:stage').evaluate().length), (0, 0));
    expect(find.byType(Interactive), findsWidgets);
    await settle(t);
  });

  group('stage-level popup overlay', () {
    testWidgets('dropdowns and pickers overflow past the floating window onto the stage backdrop', (t) async {
      for (final skin in const <String>['reHLSW', '2003']) {
        final (_, ui) = await pumpStage(t, skin: skin, page: const Size(1920, 1080));
        if (skin == '2003') {
          ui.setFilters(true);
          await t.pumpAndSettle();
        }
        // shrink the floating window vertically so plenty of stage backdrop sits below its bottom edge
        await drag(t, window(t).bottomCenter, const Offset(0, -240));
        final win = window(t);
        expect(win.bottom, lessThan(800), reason: skin);

        final Finder trigger = skin == '2003'
            ? find.byWidgetPredicate((w) => w is ChoiceBox && w.choices.contains(q3)).first
            : key('game-picker');
        final triggerRect = t.getRect(trigger);
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(OpenPopups.count, greaterThan(0), reason: skin);

        final Rect popupRect = skin == '2003'
            ? t.getRect(key('menu-panel'))
            : t.getRect(key('game-picker-popup'));
        if (skin == 'reHLSW') {
          expect(popupRect.top, greaterThanOrEqualTo(triggerRect.bottom - 2), reason: '$skin: opens below trigger');
        } else {
          // tall 2003 Game dropdown grows beyond both top and bottom of the floating window across the full stage
          expect(popupRect.top, lessThan(win.top), reason: '$skin: extends above floating window top ($win)');
        }
        expect(popupRect.bottom, greaterThan(win.bottom), reason: '$skin: overflows past floating window bottom ($win)');
        expect(popupRect.bottom, lessThanOrEqualTo(1080), reason: '$skin: stays within stage viewport');

        // keyboard navigation and Escape work in the stage overlay
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(OpenPopups.count, 0, reason: '$skin: Escape closes popup');

        // reopen and dismiss by clicking the stage backdrop outside the window
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(OpenPopups.count, greaterThan(0), reason: skin);
        await t.tapAt(const Offset(50, 1020));
        await t.pumpAndSettle();
        expect(OpenPopups.count, 0, reason: '$skin: outside click closes popup');

        // reopen and verify dragging the window dismisses the popup
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(OpenPopups.count, greaterThan(0), reason: skin);
        t.state<WebStageState>(find.byType(WebStage)).dragStart(bar(t));
        t.state<WebStageState>(find.byType(WebStage)).dragEnd();
        await t.pumpAndSettle();
        expect(OpenPopups.count, 0, reason: '$skin: window drag closes popup');

        // reopen and verify browser viewport resize dismisses the open popup cleanly
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(OpenPopups.count, greaterThan(0), reason: skin);
        t.view.physicalSize = const Size(1600, 960);
        await t.pump();
        await t.pumpAndSettle();
        expect(OpenPopups.count, 0, reason: '$skin: viewport resize closes popup');

        expect(t.takeException(), isNull, reason: skin);
        await end(t);
      }
    });

    testWidgets('dropdown opened inside a modal dialog appears above both dialog and window, and Escape closes only the dropdown', (t) async {
      final (_, ui) = await pumpStage(t, skin: 'reHLSW', page: const Size(1920, 1080));
      ui.stepText(3);
      await t.pumpAndSettle();
      // shrink the floating window so the tall Theme dropdown overflows past both Settings and stage-window
      await drag(t, window(t).bottomCenter, const Offset(0, -280));
      final win = window(t);
      await t.tap(key('nav:Settings'));
      await t.pumpAndSettle();
      expect(key('settings-floating'), findsOneWidget);
      final dialogRect = t.getRect(key('settings-floating'));

      final langBox = find.descendant(
        of: key('settings-floating'),
        matching: find.byWidgetPredicate((w) => w is ChoiceBox && w.choices.length > 10),
      ).first;
      await t.tap(langBox);
      await t.pumpAndSettle();
      expect(OpenPopups.count, greaterThan(0));

      final menuRect = t.getRect(key('menu-panel'));
      expect(menuRect.bottom, greaterThan(dialogRect.bottom), reason: 'dropdown overflows past modal dialog');
      expect(menuRect.bottom, greaterThan(win.bottom), reason: 'dropdown overflows past floating window onto stage');
      expect(menuRect.bottom, lessThanOrEqualTo(1080), reason: 'dropdown stays inside stage viewport');

      // Escape closes only the dropdown, leaving Settings open
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(OpenPopups.count, 0);
      expect(key('settings-floating'), findsOneWidget);

      expect(t.takeException(), isNull);
      await end(t);
    });
  });

  group('Web Lite muted Games tab', () {
    testWidgets('Modern skin shows Games muted in Desktop tab order and opens DesktopAppNotice with GitHub link', (t) async {
      await pumpStage(t, skin: 'reHLSW', hasGames: false);
      final gamesNav = key('nav:Games');
      final serversNav = key('nav:Servers');
      final settingsNav = key('nav:Settings');
      expect(gamesNav, findsOneWidget);
      expect(serversNav, findsOneWidget);
      expect(settingsNav, findsOneWidget);
      expect(t.getRect(gamesNav).left, lessThan(t.getRect(serversNav).left));
      expect(t.getRect(serversNav).left, lessThan(t.getRect(settingsNav).left));

      final c = RehlswTheme.of(t.element(gamesNav));
      final icon = t.widget<SkinIcon>(find.descendant(of: gamesNav, matching: find.byType(SkinIcon)).first);
      expect(icon.color, c.textDisabled, reason: 'Games icon uses muted disabled tint');
      final label = t.widget<Text>(find.descendant(of: gamesNav, matching: find.text('Games')).first);
      expect(label.style!.color, c.textDisabled, reason: 'Games label uses muted disabled tint');

      await t.tap(gamesNav);
      await t.pumpAndSettle();
      expect(key('games-window'), findsOneWidget);
      expect(find.descendant(of: key('games-window'), matching: find.byType(DesktopAppNotice)), findsOneWidget);
      expect(find.text('Games requires the desktop app'), findsOneWidget);

      await t.tap(key('desktop-notice:download'));
      await t.pump();
      expect(opened, <String>[desktopAppUrl]);

      // Escape closes the Games notice window
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(key('games-window'), findsNothing);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('2003 skin shows Games muted in button bar and opens DesktopAppNotice with GitHub link', (t) async {
      await pumpStage(t, skin: '2003', hasGames: false);
      final gamesBtn = key('classic-games');
      expect(gamesBtn, findsOneWidget);
      final btn = t.widget<SkinButton>(gamesBtn);
      expect(btn.muted, isTrue);

      await t.tap(gamesBtn);
      await t.pumpAndSettle();
      expect(key('games-window'), findsOneWidget);
      expect(find.descendant(of: key('games-window'), matching: find.byType(DesktopAppNotice)), findsOneWidget);
      expect(find.text('Games requires the desktop app'), findsOneWidget);

      await t.tap(key('desktop-notice:download'));
      await t.pump();
      expect(opened, <String>[desktopAppUrl]);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('Retro skin shows Games muted in toolbar and opens DesktopAppNotice with GitHub link', (t) async {
      await pumpStage(t, skin: 'Retro Dark', hasGames: false);
      final gamesTool = key('win-tool:games');
      expect(gamesTool, findsOneWidget);
      final btn = t.widget<SkinButton>(find.descendant(of: gamesTool, matching: find.byType(SkinButton)).first);
      expect(btn.muted, isTrue);

      await t.tap(gamesTool);
      await t.pumpAndSettle();
      expect(key('games-window'), findsOneWidget);
      expect(find.descendant(of: key('games-window'), matching: find.byType(DesktopAppNotice)), findsOneWidget);
      expect(find.text('Games requires the desktop app'), findsOneWidget);

      await t.tap(key('desktop-notice:download'));
      await t.pump();
      expect(opened, <String>[desktopAppUrl]);
      expect(t.takeException(), isNull);
      await end(t);
    });
  });
}
