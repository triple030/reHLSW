// 12 R18, R22, R25: the old panel's console, tables and map grid scroll without a wheel as the old
// RLog, RList and RGrid did (drag the thumb, click beside it), and a chosen map does not pull the grid back.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart' show faces;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// A server with 300 maps.
class ManyMaps extends FakeRcon {
  ManyMaps(super.password, super.protocol);

  @override
  Future<List<(String, String)>> mapFiles() async => <(String, String)>[for (var i = 0; i < 300; i++) ('q3map_$i.bsp', 'q3map_$i')];
}

/// The pixels of [f] now.
Future<Uint8List> pixels(WidgetTester t, Finder f) async {
  final img = await captureImage(t.element(f));
  final data = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.rawRgba));
  return data!.buffer.asUint8List();
}

void main() {
  for (final look in const <String>['2003']) {
    Future<void> start(WidgetTester t) async {
      await faces(t);
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', look)
        ..set('ui.theme', '$look Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      m.select(m.view[1]);
      final ui = UiSettings(m.settings)..setRcon(true);
      await pumpApp(t, m, ui: ui, rconOpen: (h, p, pw, s, {user = ''}) => ManyMaps(pw, s.protocol), size: const Size(1080, 886));
      await t.pump();
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
    }

    testWidgets('$look Original: the console scrolls by its bar: a drag on the thumb, a click above it (R18)', (t) async {
      await start(t);
      for (var i = 0; i < 40; i++) {
        await t.enterText(key('rcon:input'), 'say line $i');
        await t.tap(key('rcon:send'));
        await t.pump();
        await t.pump();
      }
      final log = key('rcon:console-text');
      final r = t.getRect(log);
      final end = await pixels(t, log);
      // the thumb sits at the bottom (the console follows); drag it up
      await t.dragFrom(Offset(r.right - 7, r.bottom - 8), const Offset(0, -80));
      await t.pump();
      final dragged = await pixels(t, log);
      expect(dragged, isNot(equals(end)), reason: 'the drag moved the lines');
      // a click below the thumb goes one page down
      await t.tapAt(Offset(r.right - 7, r.bottom - 5));
      await t.pump();
      expect(await pixels(t, log), isNot(equals(dragged)), reason: 'the click moved one page');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: the map grid scrolls by its bar and the wheel away from the chosen map (R22)', (t) async {
      await start(t);
      await t.tap(key('rcon-tab:Maps'));
      await t.pump();
      await t.pump();
      final band = t.getRect(find.byType(RconBand));
      final grid = Rect.fromLTRB(band.left + 180, band.top + 62, band.right, band.bottom - 2);
      // choose the first map, then scroll away with the wheel: the grid stays where it was scrolled to
      await t.tapAt(grid.topLeft + const Offset(20, 10));
      await t.pump(const Duration(milliseconds: 600));
      final gridFinder = find.descendant(of: find.byType(RconBand), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_OldGrid'));
      final chosen = await pixels(t, gridFinder);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(mouse.hover(grid.center));
      await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await t.pump();
      await t.pump();
      final wheeled = await pixels(t, gridFinder);
      expect(wheeled, isNot(equals(chosen)), reason: 'the wheel scrolled away from the chosen map');
      // the bar at the bottom: a drag moves the columns
      await t.dragFrom(Offset(grid.left + 40, grid.bottom - 6), const Offset(200, 0));
      await t.pump();
      expect(await pixels(t, gridFinder), isNot(equals(wheeled)), reason: 'the bar drag moved the columns');
      await t.pump(const Duration(seconds: 1));
    });
  }
}
