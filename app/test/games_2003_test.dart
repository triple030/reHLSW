// 08 G0 and 13 S97d in 2003 Original: the old Games window behaves as the reHLSW one (double click launches, AVAILABLE
// GAMES folds). Its list is painted, so the rows are hit by their places (rows 20 apart from 28).
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'support.dart';

Future<(UiSettings, FakeLauncher)> pump2003(WidgetTester t) async {
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(290, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final lib = library(entries: entries());
  final ui = UiSettings.memory();
  final launcher = FakeLauncher();
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: classicSkinThemes['2003 Original']!,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => GamesWindow(library: lib, ui: ui, iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, launcher, findServers: (_) {})),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  return (ui, launcher);
}

/// The middle of row [i] of MY GAMES in window coordinates.
Offset rowAt(WidgetTester t, int i) => t.getRect(find.byKey(const ValueKey<String>('games-list'))).topLeft + Offset(60, 28.0 + 20 * i + 8);

void main() {
  testWidgets('2003: a double click on a row launches it, one click only chooses it (08 G0, 13 S97d)', (t) async {
    final (_, launcher) = await pump2003(t);
    expect(find.byKey(const ValueKey<String>('games-list')), findsOneWidget);
    // rows by title: Counter-Strike 2, Quake 3 Arena, Wolfenstein: Enemy Territory
    final q3 = rowAt(t, 1);
    await t.tapAt(q3);
    await t.pump(const Duration(milliseconds: 50));
    expect(launcher.started, isEmpty);
    await t.tapAt(q3);
    await t.pump();
    expect(launcher.started, hasLength(1));
    expect(launcher.started.single.file, '/mock/games/quake3/quake3');
  });

  testWidgets('2003: two clicks far apart do not launch', (t) async {
    final (_, launcher) = await pump2003(t);
    final q3 = rowAt(t, 1);
    // the 2003 list reads the time of the press (tapAt sends every press at time 0)
    Future<void> click(Duration at) async {
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      await g.down(q3, timeStamp: at);
      await g.up(timeStamp: at);
      await g.removePointer(timeStamp: at);
      await t.pump();
    }

    await click(Duration.zero);
    await click(const Duration(milliseconds: 700));
    expect(launcher.started, isEmpty);
    await click(const Duration(milliseconds: 900));
    expect(launcher.started, hasLength(1), reason: '200 ms after the last click is a double click');
  });
}
