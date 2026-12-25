// Add a game window (08 G50 to G62) through its widgets: a dropped program walks every step to a written game; every step
// of every skin by keys alone (13 S56a: Tab reaches every control, Escape closes); Settings New game... opens step 5.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show PxCanvas;
import 'package:rehlsw/ui/games/add_game_window.dart';
import 'package:rehlsw/ui/games/dialog_shots.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/games/games_window.dart' show gameIconOf;
import 'package:rehlsw/ui/widgets/controls.dart' show ComboBox;
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, exeNamed, shippedKeys;
import 'keyboard_windows_test.dart' show colorsOf, host, report, skins, walkKeys;
import 'library_test.dart' show library;
import 'skins_support.dart' show loadFonts;
import 'support.dart' show model;

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<BuildContext> open(WidgetTester t, String theme) async {
  t.view.physicalSize = const Size(1100, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(host(colorsOf(theme), const Size(1000, 800), Builder(builder: (c) {
    ctx = c;
    return const SizedBox.expand();
  })));
  await t.pump();
  return ctx;
}

void main() {
  setUp(() => dialogWindows = false);

  testWidgets('08 G50 to G56: a program dropped on the window, every step by its buttons, the game written', (t) async {
    final ctx = await open(t, 'reHLSW Dark');
    final w = World();
    w.fs.put('/games/hut/hut.exe', exeNamed('Hut Shooter'));
    const rec = ServerRecord(name: 'Hut Arena', game: 'Quake 3 engine', players: 3, max: 16, map: 'hut1', pingMs: 20, host: '203.0.113.7', port: 29070);
    final asked = <String>[];
    final flow = AddGameFlow(AddGameSys(
      lib: w.lib,
      dataDir: '/user',
      shippedKeys: shippedKeys,
      ask: (h, p) async {
        asked.add('$h:$p');
        return [(rec, 'q3')];
      },
      reload: () => w.catalog.reload(w.build()),
    ));
    String? added;
    unawaited(showAddGameWindow(ctx, flow, onAdded: (id) => added = id));
    await t.pumpAndSettle();
    expect(key('dialog:add-game'), findsOneWidget);
    // G50: a drop on the window takes the program
    NativeWindow.instance.debugDrop(<Object?>['/games/hut/hut.exe', 42, 'x' * 2000]);
    await t.pumpAndSettle();
    expect(flow.exe, '/games/hut/hut.exe');
    await t.tap(key('add-game:next'));
    await t.pumpAndSettle();
    expect(tester(t, 'add-game:name'), 'Hut Shooter');
    await t.tap(key('add-game:next'));
    await t.pumpAndSettle();
    await t.enterText(key('add-game:address'), '203.0.113.7:29070');
    await t.tap(key('add-game:find'));
    await t.pumpAndSettle();
    expect(asked, ['203.0.113.7:29070']);
    expect(find.text('Found: Hut Arena, hut1, 3/16 players.'), findsOneWidget);
    await t.tap(key('add-game:next'));
    await t.pumpAndSettle();
    expect(find.text('hut.exe +set password <PASSWORD> +connect 203.0.113.7:29070'), findsOneWidget);
    await t.tap(key('add-game:next'));
    await t.pumpAndSettle();
    expect(find.text('Servers: Quake 3 style on port 29070'), findsOneWidget);
    await t.tap(key('add-game:add'));
    await t.pumpAndSettle();
    expect(key('dialog:add-game'), findsNothing);
    expect(added, isNotNull);
    expect(w.catalog.byKey('hutshooter')?.name, 'Hut Shooter');
    NativeWindow.instance.acceptDrops(null);
  });

  testWidgets('13 S19d: Settings New game... opens Add a game at step 5 with Advanced and Protocol; Escape adds nothing', (t) async {
    final ctx = await open(t, 'reHLSW Dark');
    final lib = library();
    final flows = GamesFlows(lib, plat.Settings(), sys: GamesSys(windows: false));
    String? added = 'x';
    unawaited(flows.newGame(ctx, '/user').then((v) => added = v));
    await t.pumpAndSettle();
    expect(key('dialog:add-game'), findsOneWidget);
    expect(key('add-game:advanced'), findsOneWidget);
    expect(key('add-game:protocol'), findsOneWidget, reason: 'every protocol of the old New game');
    expect(key('add-game:masters'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(added, isNull);
    NativeWindow.instance.acceptDrops(null);
  });

  test('08 G57: the game menu of an own game holds Edit game..., Export game..., Remove game', () {
    const r = GameRow(id: 'a', title: 'Hut Shooter', gameKey: 'hutshooter', version: '');
    expect(gameMenu(r, own: true).sublist(gameMenu(r).length), ['', 'Edit game...', 'Export game...', 'Remove game']);
    expect(gameMenu(r), isNot(contains('Edit game...')));
  });

  test('16 X91c: a drop as the runner sends it is checked again in Dart', () {
    expect(NativeWindow.droppedPaths(<Object?>['C:/a.exe', 7, null, '', 'x' * 1025, 'C:/b\u0007.exe', ...List.filled(20, 'C:/c.exe')]).length, 11, reason: 'the first 16 entries, the bad ones left out');
    expect(NativeWindow.droppedPaths('C:/a.exe'), isEmpty);
  });

  test('05 L17c, 08 G62: one address no known game claims is offered; a known game or a list is not', () async {
    const unknown = ServerRecord(name: 'Hut Arena', game: 'Quake 3 engine', players: 3, max: 16, map: 'hut1', pingMs: 20, host: '203.0.113.7', port: 29070);
    final m = model();
    final asked = <String>[];
    m.askAll = (h, p) async {
      asked.add('$h:$p');
      return [(unknown, 'q3')];
    };
    final f = await m.unknownGameAt('203.0.113.7:29070');
    expect(f?.family, 'q3');
    expect(ServersModel.proposedName(unknown), '', reason: 'only the engine named');
    expect(await m.unknownGameAt('203.0.113.7:29070, 203.0.113.8:1'), isNull);
    m.askAll = (h, p) async => [(const ServerRecord(name: 'x', game: 'Quake 3 Arena', players: 0, max: 8, map: 'q3dm1', pingMs: 1, host: 'h', port: 1), 'q3')];
    expect(await m.unknownGameAt('203.0.113.9:27960'), isNull);
    expect(asked, ['203.0.113.7:29070']);
  });

  for (final (skin, theme) in skins) {
    testWidgets('08 G50a $skin Add a game shows no step counter in any step', (t) async {
      final ctx = await open(t, theme);
      final settings = plat.Settings();
      if (skin != 'reHLSW') {
        settings
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
      }
      final lib = library();
      for (final step in const ['program', 'tie', 'name', 'servers', 'servers-many', 'join', 'more', 'advanced', 'import']) {
        showDialogShot(ctx, 'add-game-$step', lib, GamesFlows(lib, settings, sys: GamesSys(windows: false)));
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(key('dialog:add-game'), findsOneWidget, reason: '$step: the window is open');
        final steps = shownTexts(t).where((s) => RegExp(r'Step \d|of 5:|Import a game file').hasMatch(s)).toList();
        expect(steps, isEmpty, reason: '$skin $step: no step counter');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        NativeWindow.instance.acceptDrops(null);
      }
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('08 G51b G51c $skin step 1: the new texts, every known game of the list with its icon', (t) async {
      GameIcon.dir = '../assets/icons/games';
      // the real faces: a pixel text is cut by its true width
      await t.runAsync(loadFonts);
      final ctx = await open(t, theme);
      final settings = plat.Settings();
      if (skin != 'reHLSW') {
        settings
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
      }
      final lib = library();
      showDialogShot(ctx, 'add-game-program', lib, GamesFlows(lib, settings, sys: GamesSys(windows: false)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final shown = shownTexts(t).join(' | ');
      for (final s in const ["Drop the game's .exe here or click Browse.", 'Which game is it?', '(other game)']) {
        expect(shown, contains(s), reason: '$skin: "$s"');
      }
      for (final s in const ["Drop the game's program here", 'A game reHLSW knows', '(a new game)', 'Next adds it as a new game.']) {
        expect(shown, isNot(contains(s)), reason: '$skin: "$s" is gone');
      }
      await t.tap(key('add-game:preset'));
      await t.pump(const Duration(milliseconds: 300));
      final icons = <String>[for (final e in find.byType(GameIcon).evaluate()) (e.widget as GameIcon).name];
      final presets = presetGames(lib.catalog);
      final want = <String>[for (final d in presets) gameIconOf(lib.catalog, (k, [m = '', e = '']) => GameIcons(lib.catalog).of(k, m), d.key)];
      expect(want.where((n) => n.isNotEmpty).length, greaterThan(presets.length * 0.9), reason: 'the shipped pictures');
      for (final n in want.where((n) => n.isNotEmpty).toSet()) {
        expect(icons, contains(n), reason: '$skin: the picture $n before its game');
      }
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump(const Duration(milliseconds: 300));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump(const Duration(milliseconds: 300));
      NativeWindow.instance.acceptDrops(null);
      await t.pump(const Duration(seconds: 5));
    });

    for (final step in const ['program', 'name', 'servers-many', 'join', 'advanced', 'import']) {
      testWidgets('13 S56a $skin Add a game $step by keys', (t) async {
        final ctx = await open(t, theme);
        final settings = plat.Settings();
        if (skin != 'reHLSW') {
          settings
            ..set('ui.skin', skin)
            ..set('ui.theme', theme);
        }
        final lib = library();
        showDialogShot(ctx, 'add-game-$step', lib, GamesFlows(lib, settings, sys: GamesSys(windows: false)));
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byType(ModalScrim), findsWidgets, reason: 'the window is open');
        final r = await walkKeys(t, dialog: true);
        report('$skin add-game $step', r);
        expect(r.missed, isEmpty);
        expect(r.bare, isEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(ModalScrim), findsNothing, reason: 'Escape closes');
        NativeWindow.instance.acceptDrops(null);
        await t.pump(const Duration(seconds: 5));
      });
    }
  }
}

/// Every text the window shows: text widgets and the pixel text of the Original looks.
List<String> shownTexts(WidgetTester t) => <String>[
  for (final e in find.byWidgetPredicate((w) => w is RichText || w is EditableText || w is PxCanvas || w is ComboBox).evaluate())
    switch (e.widget) {
      final RichText r => r.text.toPlainText(),
      final ComboBox b => b.value,
      final EditableText x => x.controller.text,
      final PxCanvas c => '${c.sig}',
      _ => '',
    },
];

String tester(WidgetTester t, String k) => (t.widget(find.descendant(of: key(k), matching: find.byType(EditableText))) as EditableText).controller.text;

