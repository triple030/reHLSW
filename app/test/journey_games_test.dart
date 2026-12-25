// Charter 4: games and library journeys in the real app shell, in reHLSW, 2005 Original and reHLSW Retro
// Windows XP Silver: Add a game from the first click to the game lists and away again, Cancel at every step, several
// installs of one game, Game Options, the same names and order in every window (08 G6). Findings J-70 to J-80 are skipped
// unless QA_FINDINGS=1.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/lists_parts.dart' show showAddServer;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show exeNamed;
import 'journey_support_b.dart';
import 'skins_support.dart';
import 'support.dart';

const String q3 = 'Quake 3 Arena';
const String hut = 'Hut Shooter';
const String hutExe = '/games/hut/hut.exe';

/// Two installs of Quake 3 (library.json keeps GUID ids only).
const String idA = '0a0a0a0a-0000-4000-8000-00000000000a';
const String idB = '0b0b0b0b-0000-4000-8000-00000000000b';

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Opens Add a game from the open Games window.
Future<void> openAdd(WidgetTester t) async {
  await t.tap(key('games:add'));
  await step(t);
  expect(key('dialog:add-game'), findsOneWidget, reason: 'Add a game is open');
}

/// The step Add a game shows, told by that step's own field (08 G50a: no step counter on screen): `Step N`.
String stepLine(WidgetTester t) {
  for (final (n, k) in const <(int, String)>[(1, 'add-game:exe'), (2, 'add-game:name'), (3, 'add-game:address'), (4, 'add-game:join'), (5, 'add-game:advanced')]) {
    if (key(k).evaluate().isNotEmpty) {
      return 'Step $n';
    }
  }
  return '';
}

/// Walks the open Add a game window from step 1 to step [to] with the made-up game.
Future<void> walkTo(WidgetTester t, int to) async {
  expect(stepLine(t), startsWith('Step 1'));
  if (to == 1) {
    return;
  }
  NativeWindow.instance.debugDrop(<Object?>[hutExe]);
  await step(t);
  expect(fieldText(t, 'add-game:exe'), hutExe);
  await t.tap(key('add-game:next'));
  // the program's icon is read on another isolate
  await pumpUntil(t, () => key('add-game:name').evaluate().isNotEmpty);
  expect(stepLine(t), startsWith('Step 2'));
  if (to == 2) {
    return;
  }
  await t.tap(key('add-game:next'));
  await step(t);
  expect(stepLine(t), startsWith('Step 3'));
  if (to == 3) {
    return;
  }
  await t.enterText(key('add-game:address'), '203.0.113.7:29070');
  await t.tap(key('add-game:find'));
  await step(t);
  await t.tap(key('add-game:next'));
  await step(t);
  expect(stepLine(t), startsWith('Step 4'));
  if (to == 4) {
    return;
  }
  await t.tap(key('add-game:next'));
  await step(t);
  expect(stepLine(t), startsWith('Step 5'));
}

/// Opens the game menu of [game] the look's way: the sidebar row (reHLSW), else the Game box.
Future<void> openGameMenu(WidgetTester t, String skin, Shell s, String game) async {
  if (isClassic(skin) && !s.ui.filters) {
    s.ui.setFilters(true);
    await step(t);
  }
  final at = skin == 'reHLSW' ? key('game:$game') : key('filter:game');
  expect(at, findsOneWidget, reason: '$skin: the place of the game menu');
  final g = await t.startGesture(t.getCenter(at), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await step(t);
}

Future<void> gameMenu(WidgetTester t, String skin, Shell s, String game, String entry) async {
  await openGameMenu(t, skin, s, game);
  expect(key('game-menu:$entry'), findsOneWidget, reason: '$skin: the game menu has $entry');
  await t.tap(key('game-menu:$entry'));
  await step(t);
}

FakeNet q3Servers() {
  final rows = <ServerRecord>[for (var i = 0; i < 5; i++) rec('Server $i', '198.51.100.${i + 1}', 27960, players: i, ping: 20 + i)];
  return FakeNet(internet: <String, List<ServerRecord>>{q3: rows}, answers: <String, ServerRecord>{for (final r in rows) '${r.host}:${r.port}': r});
}

List<LibraryEntry> twoQuakes() => <LibraryEntry>[
  entry(idA, 'quake3', q3, exe: '/games/q3a/quake3.exe', version: '1.32c'),
  entry(idB, 'quake3', q3, exe: '/games/q3b/quake3.exe', version: '1.16n'),
];

Future<Shell> quakeShell(WidgetTester t, String skin) async {
  final s = await pumpShell(t, skin, net: q3Servers(), game: q3, entries: twoQuakes(), before: (m) => m.settings.set('games.pinned', 'quake3'));
  putExe(s.w, '/games/q3a/quake3.exe');
  putExe(s.w, '/games/q3b/quake3.exe');
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await step(t);
  expect(s.m.view, hasLength(5));
  return s;
}

/// The ids of the Choose a version rows from top to bottom.
List<String> chooseOrder(WidgetTester t) {
  final rows = <(double, String)>[
    for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^choose:0[ab]0').hasMatch((w.key! as ValueKey<String>).value)).evaluate())
      (t.getTopLeft(find.byWidget(e.widget)).dy, (e.widget.key! as ValueKey<String>).value.substring(7)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return <String>[for (final r in rows) r.$2];
}

void main() {
  for (final skin in journeyLooks) {
    testWidgets('08 G50 G56 $skin: an unknown game from the Games window, back and forth, to the Games list and the game lists', (t) async {
      final s = await pumpShell(t, skin);
      s.w.fs.put(hutExe, exeNamed(hut));
      await openGames(t, skin);
      await openAdd(t);
      await walkTo(t, 4);
      // back to the name and forth again: the name typed, the address and the answer stay
      await t.tap(key('add-game:back'));
      await step(t);
      expect(stepLine(t), startsWith('Step 3'));
      expect(fieldText(t, 'add-game:address'), '203.0.113.7:29070');
      await t.tap(key('add-game:back'));
      await step(t);
      expect(fieldText(t, 'add-game:name'), hut);
      await t.enterText(key('add-game:name'), 'Hut Shooter 2');
      await t.tap(key('add-game:back'));
      await step(t);
      expect(stepLine(t), startsWith('Step 1'));
      expect(fieldText(t, 'add-game:exe'), hutExe, reason: 'the program stays on the way back');
      await t.tap(key('add-game:next'));
      await pumpUntil(t, () => key('add-game:name').evaluate().isNotEmpty);
      expect(fieldText(t, 'add-game:name'), 'Hut Shooter 2', reason: 'the typed name stays');
      await t.tap(key('add-game:next'));
      await step(t);
      expect(fieldText(t, 'add-game:address'), '203.0.113.7:29070');
      await t.tap(key('add-game:next'));
      await step(t);
      await t.tap(key('add-game:next'));
      await step(t);
      expect(shownText(t, 'add-game:summary:0'), 'Name: Hut Shooter 2');
      expect(shownText(t, 'add-game:summary:1'), 'Servers: Quake 3 style on port 29070');
      await t.tap(key('add-game:add'));
      await pumpUntil(t, () => key('dialog:add-game').evaluate().isEmpty, tries: 50);
      expect(key('dialog:add-game'), findsNothing);
      // the game is written (G56), its row is there, and the game lists of the Servers window know it at once
      final text = utf8.decode(s.w.fs.read('/user/games_user.yml', max: 1 << 20)!);
      expect(text, contains('title: Hut Shooter 2'));
      expect(s.m.catalog.byName('Hut Shooter 2'), isNotNull);
      expect(gameRowShown(t, s.w.lib, 'Hut Shooter 2'), isTrue, reason: '$skin: the new game is in MY GAMES');
      expect(s.w.lib.lib.entries.single.exePath, hutExe);
      expect(Library(s.w.fs, '/user')..load(), isA<Library>().having((l) => l.entries.length, 'entries after a restart', 1));
      s.m.setTab(ServersTab.lan);
      expect(s.m.allGames, contains('Hut Shooter 2'));
      // a second Add a game starts empty (nothing of the last one left)
      await openAdd(t);
      expect(fieldText(t, 'add-game:exe'), '');
      expect(stepLine(t), startsWith('Step 1'));
      await t.tap(key('add-game:cancel'));
      await step(t);
      expect(takeErrors(t), '');
      await endShell(t);
    });

    testWidgets('08 G50 $skin: Cancel or Escape at every step of Add a game writes nothing', (t) async {
      final s = await pumpShell(t, skin);
      s.w.fs.put(hutExe, exeNamed(hut));
      await openGames(t, skin);
      final before = s.w.fs.fileData.keys.toSet();
      // Cancel at every step, then Escape at every step (steps 4 and 5 have no field that holds the keyboard: J-81)
      for (final (n, esc) in const <(int, bool)>[(1, false), (2, false), (3, false), (4, false), (5, false), (1, true), (2, true), (3, true), (4, true), (5, true)]) {
        await openAdd(t);
        await walkTo(t, n);
        if (esc) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await t.tap(key('add-game:cancel'));
        }
        await step(t);
        final how = esc ? 'Escape' : 'Cancel';
        expect(key('dialog:add-game'), findsNothing, reason: '$skin: $how at step $n closes');
        expect(s.w.fs.fileData.keys.toSet(), before, reason: '$skin: $how at step $n wrote a file');
        expect(s.w.lib.lib.entries, isEmpty, reason: '$skin: $how at step $n made an entry');
        expect(s.m.catalog.byName(hut), isNull);
      }
      expect(gameRowShown(t, s.w.lib, hut), isFalse);
      expect(takeErrors(t), '');
      await endShell(t);
    });

    testWidgets('08 G50 G51 $skin: a known program dropped on the Games window is recognised, added and counts as installed', (t) async {
      final s = await pumpShell(t, skin);
      putExe(s.w, '/games/q3/quake3.exe');
      await openGames(t, skin);
      await bringGameRow(t, s.w.lib, q3);
      expect(gameRowShown(t, s.w.lib, q3), isTrue, reason: 'an available game before');
      expect(s.w.lib.installed, isNot(contains(q3)));
      NativeWindow.instance.debugDrop(<Object?>['/games/q3/quake3.exe']);
      await step(t);
      expect(key('dialog:add-game'), findsOneWidget, reason: '$skin: the drop opens Add a game');
      expect(shownText(t, 'add-game:recognized'), 'Recognized: Quake 3 Arena');
      await t.tap(key('add-game:add'));
      await step(t);
      expect(key('dialog:add-game'), findsNothing);
      final e = s.w.lib.lib.entries.single;
      expect((e.gameKey, e.exePath), ('quake3', '/games/q3/quake3.exe'));
      expect(s.w.lib.installed, contains(q3));
      expect(gameRows(s.w.lib).available.where((r) => r.title == q3), isEmpty, reason: 'no longer under AVAILABLE GAMES');
      expect(gameRowShown(t, s.w.lib, q3), isTrue);
      expect(takeErrors(t), '');
      await endShell(t);
    });

    testWidgets('05 L28 07 J14 $skin: Choose version... keeps the pick; Launch and Connect start it; with that install gone the other starts', (t) async {
      final s = await quakeShell(t, skin);
      await gameMenu(t, skin, s, q3, 'Choose version...');
      expect(key('choose:$idA'), findsOneWidget);
      expect(key('choose:$idB'), findsOneWidget);
      await t.tap(key('choose:$idA'), warnIfMissed: false);
      await t.pump();
      await t.tap(key('join-button:OK'));
      await step(t);
      expect(s.m.settings.get('join.pick.$q3'), idA);
      await gameMenu(t, skin, s, q3, 'Launch');
      expect(<String>[for (final x in s.launcher.started) x.file], <String>['/games/q3a/quake3.exe'], reason: '$skin: Launch starts the chosen version without asking');
      await t.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Server 2')));
      await t.pump();
      await t.tap(skinButton(skin, 'Connect'));
      await step(t);
      expect(key('choose:$idA'), findsNothing, reason: '$skin: the join does not ask again');
      expect(s.launcher.started.last.file, '/games/q3a/quake3.exe');
      expect(s.launcher.started.last.args, containsAll(<String>['+connect', '198.51.100.3:27960']));
      // the chosen install leaves the library: the other one starts, nothing asks for a version that is gone
      await openGames(t, skin);
      await t.tapAt(gameRowOf(t, s.w.lib, idA), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Remove from library'));
      await step(t);
      await t.tap(key('join-button:Remove'));
      await step(t);
      expect(<String>[for (final e in s.w.lib.lib.entries) e.id], <String>[idB]);
      await closeGames(t);
      await t.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Server 3')));
      await t.pump();
      await t.tap(skinButton(skin, 'Connect'));
      await step(t);
      expect(s.launcher.started.last.file, '/games/q3b/quake3.exe', reason: '$skin: the remaining install joins');
      expect(takeErrors(t), '');
      await endShell(t);
    });

    testWidgets('08 G6 GD1 G23 $skin: a renamed install reads the same in the Games list, Choose a version and Game Options; Cancel of the options drops, OK keeps', (t) async {
      final s = await quakeShell(t, skin);
      await openGames(t, skin);
      await t.tapAt(gameRowOf(t, s.w.lib, idB), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Rename...'));
      await step(t);
      await t.enterText(key('rename:field'), 'Q3 for the LAN');
      await t.tap(key('dialog-button:OK'));
      await step(t);
      expect(<String>[for (final r in gameRows(s.w.lib).mine) r.title], containsAll(<String>['Q3 for the LAN', q3]));
      expect(gameRowShown(t, s.w.lib, 'Q3 for the LAN'), isTrue);
      // Game Options of that row: its title; a change and Cancel leaves the entry, a change and OK keeps it for a restart
      Future<void> options() async {
        await t.tapAt(gameRowOf(t, s.w.lib, idB), buttons: kSecondaryButton);
        await step(t);
        await t.tap(key('games-menu:Options...'));
        await step(t);
        expect(key('options:launch'), findsOneWidget, reason: '$skin: Game Options is open');
      }

      await options();
      final b = s.w.lib.lib.byId(idB)!;
      expect(optionsTitle(s.w.lib, b), 'Options - Q3 for the LAN');
      if (skin == 'reHLSW') {
        expect(find.text('Options - Q3 for the LAN'), findsOneWidget);
      }
      final was = b.launchOptions;
      await t.enterText(key('options:launch'), '+set com_hunkmegs 128');
      await t.ensureVisible(key('options:cancel'));
      await t.tap(key('options:cancel'));
      await step(t);
      expect(key('options:launch'), findsNothing);
      expect(b.launchOptions, was, reason: '$skin: Cancel drops the change');
      await options();
      expect(fieldText(t, 'options:launch'), was, reason: '$skin: a cancelled text does not come back');
      await t.enterText(key('options:launch'), '+set com_hunkmegs 128');
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await step(t);
      expect(b.launchOptions, '+set com_hunkmegs 128');
      final again = Library(s.w.fs, '/user')..load();
      expect(again.byId(idB)!.launchOptions, '+set com_hunkmegs 128', reason: 'kept for a restart');
      expect(again.shownTitle(again.byId(idB)!), 'Q3 for the LAN');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }


  testWidgets('J-70 08 G51a: a program path typed into Add a game counts at Next, as at Enter', (t) async {
    final s = await pumpShell(t, 'reHLSW');
    s.w.fs.put(hutExe, exeNamed(hut));
    await openGames(t, 'reHLSW');
    await openAdd(t);
    await t.enterText(key('add-game:exe'), hutExe);
    await t.pump();
    await t.tap(key('add-game:next'));
    await pumpUntil(t, () => key('add-game:name').evaluate().isNotEmpty, tries: 40);
    final note = shownText(t, 'add-game:note');
    expect(stepLine(t), startsWith('Step 2'), reason: 'the field holds $hutExe, Next says "$note"');
    await endShell(t);
  });

  testWidgets('J-71 08 G53a: back on the servers step of Add a game the answer found before still shows', (t) async {
    final s = await pumpShell(t, 'reHLSW');
    s.w.fs.put(hutExe, exeNamed(hut));
    await openGames(t, 'reHLSW');
    await openAdd(t);
    await walkTo(t, 4);
    await t.tap(key('add-game:back'));
    await step(t);
    expect(stepLine(t), startsWith('Step 3'));
    expect(fieldText(t, 'add-game:address'), '203.0.113.7:29070');
    expect(shownText(t, 'add-game:found'), 'Found: Hut Arena, hut1, 3/16 players.', reason: 'the address stands there without a result, yet Next goes on with the old answer');
    await endShell(t);
  });

  // 08 G51a, the same field at its other buttons and with its other answers
  testWidgets('08 G51a: a typed path of a known game shows Recognized at Next and is added at Add; a bad path says why', (t) async {
    final s = await pumpShell(t, 'reHLSW');
    putExe(s.w, '/games/q3/quake3.exe');
    s.w.fs.put('/games/notes.exe', <int>[1, 2, 3, 4]);
    await openGames(t, 'reHLSW');
    await openAdd(t);
    // a file that is no program
    await t.enterText(key('add-game:exe'), '/games/notes.exe');
    await t.pump();
    await t.tap(key('add-game:next'));
    await step(t);
    expect(stepLine(t), startsWith('Step 1'));
    expect(shownText(t, 'add-game:note'), 'This is not a program file.', reason: 'the sentence of the file, not the hint to choose a program first');
    // a known program: the window says what it is before anything is added
    await t.enterText(key('add-game:exe'), '/games/q3/quake3.exe');
    await t.pump();
    await t.tap(key('add-game:next'));
    await step(t);
    expect(stepLine(t), startsWith('Step 1'));
    expect(shownText(t, 'add-game:recognized'), 'Recognized: Quake 3 Arena');
    expect(s.w.lib.lib.entries, isEmpty);
    await t.tap(key('add-game:add'));
    await step(t);
    expect(key('dialog:add-game'), findsNothing);
    expect((s.w.lib.lib.entries.single.gameKey, s.w.lib.lib.entries.single.exePath), ('quake3', '/games/q3/quake3.exe'));
    expect(takeErrors(t), '');
    await endShell(t);
  });

  testWidgets('08 G51a: a game picked in the list and a path typed: Add takes the path first and adds the program to that game', (t) async {
    final s = await pumpShell(t, 'reHLSW');
    s.w.fs.put(hutExe, exeNamed(hut));
    await openGames(t, 'reHLSW');
    await openAdd(t);
    final box = t.widget<ChoiceBox>(key('add-game:preset'));
    box.onChanged(q3);
    await step(t);
    await t.enterText(key('add-game:exe'), hutExe);
    await t.pump();
    await t.tap(key('add-game:add'));
    await step(t);
    expect(key('dialog:add-game'), findsNothing, reason: 'Add did nothing over a typed path');
    expect((s.w.lib.lib.entries.single.gameKey, s.w.lib.lib.entries.single.exePath), ('quake3', hutExe));
    expect(takeErrors(t), '');
    await endShell(t);
  });

  testWidgets('08 G53a: step 3 shows its answer again when it comes back by Next from step 2', (t) async {
    final s = await pumpShell(t, 'reHLSW');
    s.w.fs.put(hutExe, exeNamed(hut));
    await openGames(t, 'reHLSW');
    await openAdd(t);
    await walkTo(t, 4);
    await t.tap(key('add-game:back'));
    await step(t);
    await t.tap(key('add-game:back'));
    await step(t);
    expect(stepLine(t), startsWith('Step 2'));
    await t.tap(key('add-game:next'));
    await step(t);
    expect(stepLine(t), startsWith('Step 3'));
    expect(shownText(t, 'add-game:found'), 'Found: Hut Arena, hut1, 3/16 players.');
    await endShell(t);
  });

  for (final skin in everySkin) {
    testWidgets('J-81 08 G50 (13 S56a) $skin: Escape closes Add a game at the joining and summary steps too', (t) async {
      final s = await pumpShell(t, skin);
      s.w.fs.put(hutExe, exeNamed(hut));
      await openGames(t, skin);
      final open = <String>[];
      for (final n in const <int>[4, 5]) {
        await openAdd(t);
        await walkTo(t, n);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await step(t);
        if (key('dialog:add-game').evaluate().isNotEmpty) {
          open.add('step $n');
          await t.tap(key('add-game:cancel'));
          await step(t);
        }
      }
      expect(open, isEmpty, reason: '$skin: the field that had the keyboard left with its step, the key reaches nobody');
      await endShell(t);
    });

    testWidgets('08 G50 (13 S56a) $skin: Escape closes a menu of Add a game first, then the window, at a step without a field', (t) async {
      final s = await pumpShell(t, skin);
      s.w.fs.put(hutExe, exeNamed(hut));
      await openGames(t, skin);
      await openAdd(t);
      await walkTo(t, 4);
      await t.tap(key('add-game:join'));
      await step(t);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await step(t);
      expect(key('dialog:add-game'), findsOneWidget, reason: '$skin: the first Escape closes the menu of the join forms');
      expect(stepLine(t), startsWith('Step 4'));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await step(t);
      expect(key('dialog:add-game'), findsNothing, reason: '$skin: the keyboard is back in the window after its menu closed');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }

  for (final skin in journeyLooks) {
    testWidgets('08 G0g (J-73) $skin: Find servers of a game without an online source opens Lan, not an empty Internet list', (t) async {
      final s = await pumpShell(t, skin, entries: <LibraryEntry>[entry('prey-1', 'prey', 'Prey', exe: '/games/prey/prey.exe')]);
      putExe(s.w, '/games/prey/prey.exe');
      expect(s.m.catalog.byKey('prey')!.onlineSource, isEmpty, reason: 'the catalog changed: pick another game without a list');
      await openGames(t, skin);
      await gameMenuTap(t, s.w.lib, 'Prey', 'Find servers');
      expect(s.m.tab, ServersTab.lan, reason: '$skin: Prey has no Internet list; the window shows ${s.m.tab.label} with "${s.m.game}" (scans ${s.net.scans})');
      await endShell(t);
    });

    testWidgets('08 G0g (J-76) $skin: Find installed games of Add a game says what it found', (t) async {
      final s = await pumpShell(t, skin);
      await openGames(t, skin);
      await openAdd(t);
      await t.tap(key('add-game:find-installed'));
      await step(t);
      expect(key('dialog:add-game'), findsNothing);
      final said = shownText(t, 'games:note');
      expect('$said${s.m.note}', contains('installed games found'), reason: '$skin: the window closes without a word (the 2005 and 2007 menu says "No new installed games found.")');
      await endShell(t);
    });

    testWidgets('08 G6c (J-77) $skin: two installs of one name stand in the same order in the Games list and in Choose a version', (t) async {
      final s = await quakeShell(t, skin);
      final games = <String>[for (final r in gameRows(s.w.lib).mine) r.id];
      await gameMenu(t, skin, s, q3, 'Choose version...');
      expect(chooseOrder(t), games, reason: '$skin: Games lists ${games.join(', ')} (by name, then note)');
      await endShell(t);
    });

    testWidgets('08 G0g (J-78) $skin: Choose version... of the game menu offers no Start and no Remember my choice (it starts nothing and always keeps the pick)', (t) async {
      final s = await quakeShell(t, skin);
      await gameMenu(t, skin, s, q3, 'Choose version...');
      expect(key('choose:$idA'), findsOneWidget);
      final wrong = <String>[if (key('join-button:Start').evaluate().isNotEmpty) 'a Start button', if (key('choose:remember').evaluate().isNotEmpty) 'Remember my choice'];
      expect(wrong, isEmpty, reason: '$skin: the dialog of the join is reused as it is');
      await endShell(t);
    });

    testWidgets('07 J10g (J-79) $skin: Game options... of the game menu opens the chosen version', (t) async {
      final s = await quakeShell(t, skin);
      s.m.settings.set('join.pick.$q3', idA);
      await gameMenu(t, skin, s, q3, 'Game options...');
      expect(fieldText(t, 'options:exe'), '/games/q3a/quake3.exe', reason: '$skin: Launch and joins start the chosen install, the options show another install');
      await endShell(t);
    });

    testWidgets('08 G6c (J-80) $skin: OK of Game Options opened from the Servers window tells the other windows (library.changed)', (t) async {
      final s = await quakeShell(t, skin);
      await gameMenu(t, skin, s, q3, 'Game options...');
      final before = s.w.lib.changed.value;
      await t.ensureVisible(key('options:show-version'));
      await t.tap(key('options:show-version'));
      await t.pump();
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await step(t);
      expect(key('options:launch'), findsNothing);
      expect(s.w.lib.changed.value, greaterThan(before), reason: '$skin: an open Games window draws on library.changed only and keeps the old name');
      await endShell(t);
    });
  }

  testWidgets('08 G57a (J-74): Remove game of an own game leaves no trace (the chosen game, settings, lists, a restart)', (t) async {
    final settings = plat.Settings()
      ..set('ui.density', 'compact')
      ..setBool('srv.hideDead', false);
    final fs = plat.MemFs();
    // a server of the game answers on the LAN: the Lan tab keeps the game chosen (05 L24)
    final lanRow = rec('Hut on the LAN', '192.168.1.50', 29070, game: hut);
    final net = FakeNet(lan: <ServerRecord>[lanRow], answers: <String, ServerRecord>{'192.168.1.50:29070': lanRow});
    final s = await pumpShell(t, 'reHLSW', settings: settings, fs: fs, net: net);
    s.w.fs.put(hutExe, exeNamed(hut));
    await openGames(t, 'reHLSW');
    await openAdd(t);
    await walkTo(t, 5);
    await t.tap(key('add-game:add'));
    await pumpUntil(t, () => key('dialog:add-game').evaluate().isEmpty, tries: 50);
    final def = s.m.catalog.byName(hut);
    expect(def, isNotNull);
    final hutKey = def!.key;
    final entryId = s.w.lib.lib.entries.firstWhere((e) => e.gameKey == hutKey).id;
    // the user looks at its servers (Find servers puts it on a tab), pins it, keeps a server and a version choice
    await gameMenuTap(t, s.w.lib, hut, 'Find servers');
    await step(t);
    expect(s.m.game, hut);
    final tab = s.m.tab;
    s.m
      ..togglePin(hut)
      ..toggleFavorite(s.m.view.firstWhere((r) => r.rec.game == hut));
    s.m.history.record(hut, '192.168.1.50', 29070, 0, 'Hut on the LAN');
    s.m.saveHistory();
    settings
      ..set('join.pick.$hut', entryId)
      ..set('join.mode.$hutKey', 'direct')
      ..set('lists.off.$hut', 'some master')
      ..set('redist.skip.$entryId', '1');
    s.w.fs
      ..put('/user/icons/$entryId-32.png', Uint8List(4))
      ..put('/user/icons/$entryId-16.png', Uint8List(4))
      ..put('/user/icons/exe-$entryId-0123abcd-32.png', Uint8List(4))
      ..put('/user/icons/exe-$entryId-0123abcd-16.png', Uint8List(4))
      ..put('/user/icons/other-32.png', Uint8List(4));
    expect(s.m.pinned, contains(hut));
    await openGames(t, 'reHLSW');
    await gameMenuTap(t, s.w.lib, hut, 'Remove game');
    await t.tap(key('join-button:Remove'));
    await step(t);
    expect(s.m.catalog.byName(hut), isNull);
    expect(gameRowShown(t, s.w.lib, hut), isFalse);
    expect(s.m.game, isNot(hut), reason: 'the ${tab.label} tab still has the removed game chosen');
    final left = <String>[
      for (final e in settings.ini.entries)
        if (e.key.contains(hut) || e.key.contains(hutKey) || e.key.contains(entryId) || e.value.split(RegExp('[,\t\n]')).any((v) => v == hut || v == hutKey)) '${e.key}=${e.value}',
    ];
    expect(left, isEmpty, reason: 'settings that still name the removed game');
    expect(s.m.lan.rows.where((r) => r.rec.game == hut), isEmpty, reason: 'Lan rows of the removed game');
    final fav = s.m.lists.entries('Favorites');
    expect(fav, hasLength(1), reason: 'the saved server stays');
    expect(fav.single.game, '', reason: 'a saved server no longer names the removed game');
    expect(s.m.history.all.single.game, '');
    expect(s.w.fs.files('/user/icons'), <String>['other-32.png'], reason: 'the pictures of the removed entries');
    final again = ServersModel(catalog: s.w.catalog, net: FakeNet(), settings: settings, fs: fs, userDir: '/user');
    expect(again.game, isNot(hut), reason: 'a restart opens on a game that is gone');
    expect(again.lists.entries('Favorites').single.game, '');
    expect(again.history.all.single.game, '');
    await endShell(t);
  });

  test('08 G57a: a start never opens on a chosen game the catalog does not know; a game file edit heals the open tabs', () {
    final settings = plat.Settings()
      ..set('srv.tab', '${ServersTab.lan.id}')
      ..set('srv.game.${ServersTab.lan.id}', 'No Such Game')
      ..set('games.pinned', 'nosuchkey,quake3');
    final m = ServersModel(catalog: catalog, net: FakeNet(), settings: settings, fs: plat.MemFs(), userDir: '/user');
    expect(m.game, '');
    expect(m.pinned, <String>[q3]);
    // the other settings stay: a block put back has them again
    expect(settings.get('games.pinned'), 'nosuchkey,quake3');
    m.dispose();
  });

  testWidgets('05 L29b (J-75, 08 G6): the sidebar follows the library at once (a game removed in the Games window turns " free" again)', (t) async {
    final s = await pumpShell(
      t,
      'reHLSW',
      entries: <LibraryEntry>[entry('oa-1', 'openarena', 'OpenArena', exe: '/games/oa/openarena.exe', version: '0.8.8')],
      before: (m) => m.settings.set('games.pinned', 'openarena,xonotic'),
    );
    putExe(s.w, '/games/oa/openarena.exe');
    Finder free(String game) => find.descendant(of: key('game:$game'), matching: find.text('free'));
    expect(free('OpenArena'), findsNothing);
    expect(free('Xonotic'), findsOneWidget);
    await openGames(t, 'reHLSW');
    await gameMenuTap(t, s.w.lib, 'OpenArena', 'Remove from library');
    await t.tap(key('join-button:Remove'));
    await step(t);
    expect(s.w.lib.lib.entries, isEmpty);
    await t.pump(const Duration(seconds: 30));
    expect(free('OpenArena'), findsOneWidget, reason: '30 s after Remove the sidebar still shows OpenArena as installed');
    // a game that comes in (Find installed games, an install) is shown at library.changed alone
    s.w.lib.lib.entries.add(entry('xo-1', 'xonotic', 'Xonotic', exe: '/games/xo/xonotic.exe'));
    putExe(s.w, '/games/xo/xonotic.exe');
    s.w.lib.touched();
    await t.pump();
    expect(free('Xonotic'), findsNothing, reason: 'the sidebar still shows Xonotic as free after the library got it');
    await endShell(t);
  });

  testWidgets('J-72 05 L17e (L14, 08 G6): the Game box of Add a server lists the installed games in list order', (t) async {
    final s = await pumpShell(t, 'reHLSW', entries: <LibraryEntry>[
      entry('d3', 'doom3', 'Doom 3', exe: '/g/d3/doom3.exe'),
      entry('d2', 'doom2', 'Doom II', exe: '/g/d2/doom2.exe'),
      entry('q2', 'quake2', 'Quake 2', exe: '/g/q2/quake2.exe'),
      entry('qw', 'quakeworld', 'QuakeWorld', exe: '/g/qw/ezquake.exe'),
    ]);
    showAddServer(t.element(key('header:servers')), s.m);
    await step(t);
    final box = t.widget<ChoiceBox>(key('add:game'));
    final games = box.choices.where((g) => g.isNotEmpty).toList();
    expect(games, orderGames(games), reason: 'every list of games is in the order of 05 L14 (Doom II before Doom 3, QuakeWorld before Quake 2)');
    await endShell(t);
  });
}
