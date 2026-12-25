// 13 S100j, S100k, S100l, S100p: reHLSW Retro has the tool Games after Refresh all, shows the games in its menu bar in
// every theme, writes out every tool's name, and tells the chosen server's name without colour codes. The tool and
// View > Games open the Games window (13 S100m; the window in every look: `games_window_looks_test`).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;

import 'model_test.dart' show q3;
import 'servers_game_menu_test.dart' show q3Library;
import 'servers_menus_test.dart' show shownMenus;
import 'skins_support.dart';
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

/// The key of the tool or menu bar word the keyboard is on ('' elsewhere).
String _focusedPart() {
  var out = '';
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && (k.value.startsWith('win-tool:') || k.value.startsWith('win-menu:'))) {
      out = k.value;
      return false;
    }
    return true;
  });
  return out;
}

/// Tab until the keyboard is on [part]; false when a whole round never reached it.
Future<bool> _tabTo(WidgetTester t, String part) async {
  for (var i = 0; i < 200; i++) {
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    if (_focusedPart() == part) {
      return true;
    }
  }
  return false;
}

Future<void> _openMenu(WidgetTester t, String word) async {
  await t.tap(_key('win-menu:$word'));
  await t.pump();
  await t.pump();
}

void main() {
  final started = <String>[];
  setUp(() {
    started.clear();
    gameActionSys = GameActionSys(
      isDir: (_) => true,
      exists: (_) => true,
      write: (p, _) => started.add('write $p'),
      start: (exe, args) async => started.add('start $exe'),
      desktop: () => r'C:\Users\x\Desktop',
    );
  });
  tearDown(() {
    gameActionSys = GameActionSys.real();
    MenuShots.on = false;
  });

  for (final theme in retroThemes) {
    group(theme, () {
      testWidgets('13 S100j, S100p the tool bar: seven tools, Games after Refresh all, separators after Connect, Rcon, Refresh all and Games; each tool with its word', (t) async {
        await pumpSkin(t, theme, library: q3Library());
        expect(_key('win-tool:games'), findsOneWidget);
        final ctx = t.element(find.byType(RetroServersView));
        final p = RetroScope.of(ctx)!.places(ctx);
        const ids = <String>['connect', 'rcon', 'update', 'refresh', 'games', 'properties', 'info'];
        final rects = <Rect>[for (final id in ids) t.getRect(_key('win-tool:$id'))];
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right), reason: '${ids[i]} after ${ids[i - 1]}');
          expect(rects[i].center.dy, rects[0].center.dy, reason: '${ids[i]} in the row');
        }
        // the separators: after Connect, Rcon, Refresh all and Games; none between the two refresh tools, none ends the bar
        final dx = rects[0].left - p.toolXs[0];
        final gaps = <int>[
          for (final x in p.sepXs)
            for (var i = 0; i + 1 < rects.length; i++)
              if (x + dx >= rects[i].right && x + dx < rects[i + 1].left) i,
        ];
        expect(p.sepXs, hasLength(4));
        expect(gaps, <int>[0, 1, 3, 4], reason: 'separators after Connect, Rcon, Refresh all, Games');
        // 13 S100p: every tool shows its word beside the picture (Icons + text, the default)
        for (final (i, word) in RetroPlaces.toolNames.indexed) {
          expect(rects[i].width, greaterThan(p.toolW + 20), reason: 'room for $word');
          final worded = find.descendant(of: _key('win-tool:${ids[i]}'), matching: find.byWidgetPredicate((w) => w is SkinButton && w.label == word && !w.iconOnly));
          expect(worded, findsOneWidget, reason: 'the tool shows the word $word');
        }
        await settle(t);
      });

      testWidgets('13 S100p keyboard: Tab reaches Quick refresh and Refresh all with their words (13 S56a)', (t) async {
        await pumpSkin(t, theme, library: q3Library());
        expect(await _tabTo(t, 'win-tool:update'), isTrue, reason: 'Tab never reached Quick refresh');
        expect(await _tabTo(t, 'win-tool:refresh'), isTrue, reason: 'Tab never reached Refresh all');
        await settle(t);
      });

      testWidgets('13 S100j the tool Games opens the Games window, is drawn on while it is open, a second press brings it to the front; Enter presses it (13 S56a)', (t) async {
        await pumpSkin(t, theme, library: q3Library());
        bool on() => t.widget<RetroServersView>(find.byType(RetroServersView)).gamesOn;
        expect(find.byType(GamesWindow), findsNothing);
        expect(on(), isFalse);
        await t.tap(_key('win-tool:games'));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(GamesWindow), findsOneWidget);
        expect(on(), isTrue, reason: 'on while the Games window is open');
        await t.tap(_key('win-tool:games'));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(GamesWindow), findsOneWidget, reason: 'one Games window at a time');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(GamesWindow), findsNothing);
        expect(on(), isFalse, reason: 'off once it closed');
        expect(await _tabTo(t, 'win-tool:games'), isTrue, reason: 'Tab never reached Games');
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(GamesWindow), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
      });

      testWidgets('13 S100k the menu bar has Games between Server and View with the game part, Add a game... and Find installed games', (t) async {
        await pumpSkin(t, theme, library: q3Library());
        final server = t.getRect(_key('win-menu:Server'));
        final games = t.getRect(_key('win-menu:Games'));
        final view = t.getRect(_key('win-menu:View'));
        expect(games.left, greaterThanOrEqualTo(server.right));
        expect(view.left, greaterThanOrEqualTo(games.right));
        MenuShots.on = true;
        await _openMenu(t, 'Games');
        final all = shownMenus().single.split(' | ');
        final labels = <String>[for (final e in all) e.startsWith('~') ? e.substring(1) : e];
        expect(labels, <String>[
          'Launch',
          'Choose version...',
          '-',
          'Game options...',
          'Open game folder',
          'Add desktop shortcut',
          '-',
          'Install client...',
          '-',
          'Add a game...',
          'Find installed games',
        ]);
        // one installed Quake 3: the game part acts on it
        expect(all, containsAll(<String>['Launch', 'Game options...', 'Open game folder', 'Add desktop shortcut', 'Add a game...', 'Find installed games']));
        expect(all, contains('~Choose version...'), reason: 'one version only');
        // never an entry that only repeats the menu's name; the Games window opens from View (13 S100m)
        expect(labels.where((e) => e == 'Games' || e == 'Games...'), isEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await _openMenu(t, 'View');
        expect(shownMenus().single, contains(' | - | Games | - | '));
        await settle(t);
      });

      testWidgets('13 S100k Games > Launch starts the game of the Game box; Open game folder opens it', (t) async {
        final l = FakeLauncher();
        final (m, _, _) = await pumpSkin(t, theme, launcher: l, library: q3Library());
        expect(m.game, q3);
        await _openMenu(t, 'Games');
        await t.tap(_key('game-menu:Launch'));
        await t.pump();
        await t.runAsync(pumpEventQueue);
        await t.pump();
        expect(l.started, hasLength(1), reason: 'Launch started nothing');
        await _openMenu(t, 'Games');
        await t.tap(_key('game-menu:Open game folder'));
        await t.pump();
        await t.runAsync(pumpEventQueue);
        await t.pump();
        expect(started, isNotEmpty, reason: 'Open game folder opened nothing');
        await settle(t);
      });

      testWidgets('13 S100k without a chosen game the game part is disabled, the library part works', (t) async {
        final (m, _, _) = await pumpSkin(t, theme, game: false, library: q3Library());
        expect(m.game, '');
        MenuShots.on = true;
        await _openMenu(t, 'Games');
        expect(
          shownMenus().single,
          '~Launch | ~Choose version... | - | ~Game options... | ~Open game folder | ~Add desktop shortcut | - | ~Install client... | - | Add a game... | Find installed games',
        );
        await t.tap(_key('win-entry:find-games'));
        await t.pump(const Duration(milliseconds: 300));
        expect(m.note, anyOf('No new installed games found.', matches(RegExp(r'^\d+ installed games found\.$'))));
        await settle(t);
      });

      testWidgets('13 S100k Games > Add a game... opens Add a game', (t) async {
        await pumpSkin(t, theme, library: q3Library());
        await _openMenu(t, 'Games');
        await t.tap(_key('win-entry:add-game'));
        await t.pump(const Duration(milliseconds: 300));
        expect(_key('dialog:add-game'), findsOneWidget, reason: 'Add a game is open');
        await settle(t);
      });

      testWidgets('13 S100k keyboard: Tab reaches the Games menu, Enter opens it, Down and Enter pick (13 S56a)', (t) async {
        final l = FakeLauncher();
        await pumpSkin(t, theme, launcher: l, library: q3Library());
        expect(await _tabTo(t, 'win-menu:Games'), isTrue, reason: 'Tab never reached the Games menu');
        MenuShots.on = true;
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        await t.pump();
        expect(shownMenus().single, startsWith('Launch'));
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        await t.runAsync(pumpEventQueue);
        await t.pump();
        expect(l.started, hasLength(1), reason: 'Down and Enter picked Launch');
        // Left and Right go along the bar through the new word
        await _openMenu(t, 'Server');
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump();
        expect(shownMenus().single, startsWith('Launch'), reason: 'Right of Server is Games');
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump();
        expect(shownMenus().single, contains('Rcon Section'), reason: 'Right of Games is View');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await settle(t);
      });

      // the Game box of reHLSW Retro is the one of the Original looks
      testWidgets('13 S100g, 05 L14, 05 L28b the Game box shows the game icon, jumps by letter and opens the game menu on a right click', (t) async {
        final (m, _, _) = await pumpSkin(t, theme, library: q3Library());
        final box = _key('filter:game');
        expect(box, findsOneWidget);
        final icons = t.widgetList<GameIcon>(find.descendant(of: box, matching: find.byType(GameIcon))).toList();
        expect(<String>[for (final i in icons) i.name], <String>[m.iconOf(q3)], reason: 'the icon of the chosen game in the box');
        expect(m.iconOf(q3), isNotEmpty);
        // the list: every game with its icon; a letter goes to the next game under it, Enter chooses it
        await t.tap(box);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await t.sendKeyEvent(LogicalKeyboardKey.keyC, character: 'c');
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(m.game, <String>[for (final g in m.gameChoices) if (g.toLowerCase().startsWith('c')) g].first);
        m.chooseGame(q3);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        // right click: the game menu of 05 L28 without Pin
        MenuShots.on = true;
        final g = await t.startGesture(t.getCenter(box), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
        await g.up();
        await t.pump();
        await t.pump();
        final menu = shownMenus().single.split(' | ');
        expect(menu, containsAll(<String>['Refresh servers', 'Add a server...', 'Launch', 'Game options...', 'Open game folder', 'Add desktop shortcut', 'Master servers...']));
        expect(menu.where((e) => e.toLowerCase().contains('pin')), isEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await settle(t);
      });

      testWidgets('13 S100l the caption and IP/Port show the server name without colour codes', (t) async {
        final s = rec('^1Red^7 Rail Arena', '198.51.100.1', 27960);
        final (m, _, _) = await pumpSkin(t, theme, net: FakeNet(internet: {q3: [s]}, answers: {'198.51.100.1:27960': s}));
        await t.pump(const Duration(milliseconds: 300));
        m.select(m.view.single);
        await t.pump();
        await t.pump();
        final edit = find.descendant(of: _key('win-address'), matching: find.byType(EditableText));
        expect(t.widget<EditableText>(edit).controller.text, '198.51.100.1:27960 Red Rail Arena');
        await settle(t);
      });
    });
  }
}
