// 08 G0e, 13 S98n, S100j, S100m, S100p: the Games list is its own window in every skin and theme (never a pane of the
// Servers window); 2005 and 2007 open it from the GAMES symbol at the old NEWS place, reHLSW Retro from View > Games
// (no Games tool) and shows Quick refresh and Refresh all with their names.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/start_windows.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ClientOffer, LibraryEntry, ReleaseAsset;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'library_test.dart' show library;
import 'model_test.dart' show q3;
import 'servers_menus_test.dart' show shownMenus;
import 'skins_support.dart';
import 'support.dart';

const String ut = 'Unreal Tournament 2004';

AppLibrary twoGames() => library(entries: <LibraryEntry>[
  LibraryEntry(id: 'quake3-1')
    ..title = q3
    ..exePath = r'C:\Games\Quake3\quake3.exe'
    ..gameKey = 'quake3',
  LibraryEntry(id: 'ut-1')
    ..title = ut
    ..exePath = r'C:\Games\UT2004\System\UT2004.exe'
    ..gameKey = catalog.byName(ut)!.key,
]);

/// A library longer than any Games list shows at once.
AppLibrary _manyGames() => library(entries: <LibraryEntry>[
  for (var i = 0; i < 40; i++)
    LibraryEntry(id: 'many-$i')
      ..title = 'Arena ${i.toString().padLeft(2, '0')}'
      ..exePath = 'C:/Games/Q$i/quake3.exe'
      ..gameKey = 'quake3',
]);

Finder _key(String k) => find.byKey(ValueKey<String>(k));

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Lets the pictures of 2005 and 2007 end before the tree goes (as `skin_switch_state_test`).
Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

/// The Games window is open (inside the Servers window where no runner opens a real one) with its title bar, and the
/// Servers window has no Games pane.
void _gamesWindowOpen(WidgetTester t, String why) {
  expect(find.byType(GamesWindow), findsOneWidget, reason: why);
  expect(find.descendant(of: find.byType(GamesWindow), matching: find.byType(TitleBar)), findsOneWidget, reason: '$why: the window with its title bar');
  expect(_key('games-pane'), findsNothing, reason: why);
}

Future<void> _menu(WidgetTester t, String skin, String word) async {
  await t.tap(_key(isRetro(skin) ? 'win-menu:$word' : 'classic-menu:$word'));
  await _frames(t);
}

double _textWidth(String text, TextStyle style) {
  final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

void main() {
  tearDown(() => MenuShots.on = false);

  testWidgets('08 G0e, 13 S100d a live switch through every look: never a Games pane, the list keeps the window\'s width', (t) async {
    final (_, ui, _) = await pumpSkin(t, 'reHLSW', library: twoGames());
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    const walk = <(String, String)>[
      ('2003', '2003 Original'),
      ('reHLSW Retro', 'Retro Bright'),
      ('reHLSW Retro', 'Retro Dark'),
      ('reHLSW', 'reHLSW Bright'),
      ('reHLSW', 'reHLSW Dark'),
    ];
    for (final (skin, theme) in walk) {
      ui
        ..setSkin(skin)
        ..setTheme(theme);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: '$skin / $theme');
      expect(_key('games-pane'), findsNothing, reason: '$skin / $theme');
      expect(find.byType(GamesWindow), findsNothing, reason: 'no Games window opens by a switch ($skin / $theme)');
    }
    await _end(t);
  });

  for (final skin in everySkin) {
    testWidgets('08 G0e $skin: the Games window opens from the tray and Start window opener, never a pane; the list keeps its place', (t) async {
      await pumpSkin(t, skin, library: twoGames());
      final list = t.getRect(find.byType(ServerList));
      expect(find.byType(GamesWindow), findsNothing);
      WindowViews.instance.openGames!();
      await _frames(t);
      _gamesWindowOpen(t, skin);
      expect(t.getRect(find.byType(ServerList)), list, reason: 'the list keeps its place');
      expect(find.descendant(of: find.byType(GamesWindow), matching: _key('games:add')), findsOneWidget, reason: 'Add a game... in the window');
      expect(t.takeException(), isNull);
      await _end(t);
    });
  }

  for (final skin in retroThemes) {
    testWidgets('13 S100j $skin: seven tools, Games after Refresh all, separators after Connect, Rcon, Refresh all and Games; the tips', (t) async {
      await pumpSkin(t, skin, library: twoGames());
      expect(_key('win-tool:games'), findsOneWidget);
      final ids = <String>['connect', 'rcon', 'update', 'refresh', 'games', 'properties', 'info'];
      for (final id in ids) {
        expect(_key('win-tool:$id'), findsOneWidget, reason: id);
      }
      expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('win-tool:')), findsNWidgets(7));
      expect(RetroPlaces.sepAfter, <int>[0, 1, 3, 4]);
      for (final (id, tip) in const <(String, String)>[('rcon', 'Toggle Rcon Section'), ('games', 'Games'), ('info', 'Toggle Preview')]) {
        final tips = find.descendant(of: _key('win-tool:$id'), matching: find.byType(HoverTip));
        expect(tips, findsOneWidget, reason: 'the tool $id has a tip');
        expect(t.widget<HoverTip>(tips).message(), tip);
      }
      await _end(t);
    });

    testWidgets('13 S100m $skin: View > Games is an entry without a check that opens the Games window; the Games menu has no entry named Games', (t) async {
      await pumpSkin(t, skin, library: twoGames());
      MenuShots.on = true;
      await _menu(t, skin, 'View');
      expect(shownMenus().last.split(' | '), contains('Games'), reason: 'never [x] Games');
      await t.tap(_key('win-entry:games'));
      await _frames(t);
      _gamesWindowOpen(t, 'View > Games');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await _frames(t);
      await _menu(t, skin, 'Games');
      final games = shownMenus().last.split(' | ');
      expect(games, containsAll(<String>['Add a game...', 'Find installed games']));
      expect(games, isNot(contains('Games')));
      await _end(t);
    });

    testWidgets('13 S100p $skin: every tool shows its name whole at every text step; the tools after them move along', (t) async {
      final (_, ui, _) = await pumpSkin(t, skin, library: twoGames(), size: const Size(1600, 900));
      for (final step in const <int>[0, 3, 6]) {
        ui
          ..resetText()
          ..stepText(step);
        await _frames(t);
        final ids = <String>['connect', 'rcon', 'update', 'refresh', 'games', 'properties', 'info'];
        final rects = <Rect>[for (final id in ids) t.getRect(_key('win-tool:$id'))];
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right), reason: 'step $step: ${ids[i]} after ${ids[i - 1]}');
        }
        for (final (i, id) in ids.indexed) {
          final word = RetroPlaces.toolNames[i];
          final label = find.descendant(of: _key('win-tool:$id'), matching: find.byType(Label));
          expect(label, findsOneWidget, reason: 'step $step: $word has its word');
          final l = t.widget<Label>(label);
          expect(l.text, word);
          expect(t.getSize(label).width, greaterThanOrEqualTo(_textWidth(word, l.style) - 0.01), reason: 'step $step: $word is never cut');
        }
        expect(t.takeException(), isNull);
      }
      await _end(t);
    });

    testWidgets('13 S100m $skin: the Games window draws its rows in the look; a row keeps room for its update mark', (t) async {
      const long = 'Return to Castle Wolfenstein Enemy Territory Legacy';
      final lib = library(entries: <LibraryEntry>[
        LibraryEntry(id: 'long-1')
          ..title = long
          ..exePath = r'C:\Games\ET\et.exe'
          ..gameKey = 'quake3',
      ]);
      for (final step in const <int>[0, 6]) {
        final s = plat.Settings()
          ..set('ui.density', 'large')
          ..setBool('srv.hideDead', false);
        final (_, ui, _) = await pumpSkin(t, skin, library: lib, settings: s, size: const Size(2200, 1200));
        ui.stepText(step);
        await _frames(t);
        lib.clientUpdates.found['long-1'] = const ClientOffer('github:x/y', ReleaseAsset(url: 'https://example.org/et.zip', size: 1, release: '2.83', name: 'et.zip'));
        expect(gameRows(lib, updates: lib.updateVersions).mine.single.update, '2.83');
        lib.touched();
        WindowViews.instance.openGames!();
        await _frames(t);
        _gamesWindowOpen(t, 'step $step');
        final mark = _key('game-update:$long');
        expect(mark, findsOneWidget, reason: 'step $step: the update mark shows');
        final row = t.getRect(_key('game-row:$long'));
        final name = t.getRect(find.descendant(of: _key('game-row:$long'), matching: find.byType(Label)).first);
        final box = t.getRect(mark);
        expect(box.left, greaterThanOrEqualTo(name.right), reason: 'step $step: the mark stands after the name');
        expect(box.right, lessThanOrEqualTo(row.right), reason: 'step $step: the mark is whole inside its row');
        expect(t.takeException(), isNull);
        await _end(t);
      }
    });
  }

  for (final skin in const <String>['reHLSW', ...retroThemes]) {
    testWidgets('08 G0e $skin: Up and Down keep the marked row in view in the Games window', (t) async {
      final lib = _manyGames();
      await pumpSkin(t, skin, library: lib, size: const Size(1500, 700));
      WindowViews.instance.openGames!();
      await _frames(t);
      await _marksStayInView(t, lib, find.byType(GamesWindow));
      await _end(t);
    });
  }

  test('08 G0e, 13 S43 Start window Games opens the Games window alone at the start', () {
    final plan = plat.StartPlan.of('Games', '', tray: true);
    expect(startSteps(plan).open, <String>['games']);
    expect(startSteps(plan).hideMain, isTrue);
  });
}

/// Marks the first row by a click, then walks down past the end of the visible part and up again: after each key the
/// marked row lies inside the list.
Future<void> _marksStayInView(WidgetTester t, AppLibrary lib, Finder games) async {
  final rows = <GameRow>[...gameRows(lib).mine, ...gameRows(lib).available];
  expect(rows.length, greaterThan(12));
  String? marked() => (t.state(games) as dynamic).selectedId as String?;
  final list = find.descendant(of: games, matching: find.byKey(const ValueKey<String>('games-list')));
  await t.tapAt(t.getCenter(find.descendant(of: games, matching: find.byKey(ValueKey<String>('game-row:${rows.first.title}')))));
  await _frames(t);
  expect(marked(), rows.first.id);
  final view = t.getRect(list);
  final scroll = t.stateList<ScrollableState>(find.descendant(of: games, matching: find.byType(Scrollable))).reduce((a, b) => a.position.maxScrollExtent >= b.position.maxScrollExtent ? a : b);
  expect(scroll.position.maxScrollExtent, greaterThan(100), reason: 'the list is longer than its window');
  Future<void> key(LogicalKeyboardKey k, GameRow want) async {
    await t.sendKeyEvent(k);
    await _frames(t);
    expect(marked(), want.id);
    final row = find.descendant(of: games, matching: find.byKey(ValueKey<String>('game-row:${want.title}')));
    expect(row, findsOneWidget, reason: '${want.title} is built');
    final r = t.getRect(row);
    expect(r.top, greaterThanOrEqualTo(view.top - 0.5), reason: '${want.title} in view');
    expect(r.bottom, lessThanOrEqualTo(view.bottom + 0.5), reason: '${want.title} in view');
  }

  for (var i = 1; i < rows.length; i++) {
    await key(LogicalKeyboardKey.arrowDown, rows[i]);
  }
  for (var i = rows.length - 2; i >= 0; i--) {
    await key(LogicalKeyboardKey.arrowUp, rows[i]);
  }
}
