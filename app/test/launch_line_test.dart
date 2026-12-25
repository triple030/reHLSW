// 07 J10b to J10h (one line): Launch goes the way the options show, through the one planned start.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/desktop.dart' show DesktopPlatform, StubDesktopPlatform;
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/start_check.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'add_game_flow_test.dart' show World, exeNamed;
import 'game_actions_test.dart' show FakeSys;
import 'library_test.dart' show library;
import 'model_test.dart' show q3;
import 'servers_menus_test.dart' show shownMenus;
import 'skins_support.dart';
import 'support.dart';

const String steamHl = '/mock/steam/steamapps/common/Half-Life/hl.exe';

class _WinDesktop extends StubDesktopPlatform {
  const _WinDesktop();

  @override
  bool get isWindows => true;

  @override
  String get folderOpener => r'C:\Windows\explorer.exe';
}

GameRow rowOf(LibraryEntry e) => GameRow(id: e.id, gameKey: e.gameKey, title: e.title, version: '', entry: e);

/// A launcher whose first program start asks for administrator rights.
class ElevatingLauncher extends FakeLauncher {
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return spec.shellLine == null ? 'elevation' : null;
  }
}

void main() {
  var n = 0;
  LibraryEntry entry(String key, String exe, {String options = ''}) => LibraryEntry(id: '00000000-0000-4000-8000-0000000001${(n++).toString().padLeft(2, '0')}')
    ..title = key
    ..gameKey = key
    ..exePath = exe
    ..launchOptions = options;

  Future<(String?, FakeLauncher)> launch(LibraryEntry e, {FakeLauncher? launcher, bool? windows}) async {
    final l = launcher ?? FakeLauncher();
    if (windows != null) {
      return (await launchEntry(library(entries: [e]), l, e, windows: windows), l);
    }
    final acts = gamesActions(library(entries: [e]), l, findServers: (_) {});
    return (await acts.launch!(rowOf(e)), l);
  }

  test('07 J10c: a program in a Steam folder without an own app starts by Steam, as its options show', () async {
    final e = entry('cs_source', '/mock/steam/steamapps/common/Counter-Strike Source/hl2.exe', options: '-console');
    expect(startsUsingSteam(e), isTrue, reason: 'the options show Steam (08 G15)');
    final (err, l) = await launch(e);
    expect(err, isNull);
    expect(l.opened, ['steam://run/240//-console/']);
    expect(l.started, isEmpty);
  });

  test('07 J10c, 08 G23d: Start game with Steam and a typed id on a program added by hand', () async {
    final e = entry('', '/mock/games/x/x')
      ..useSteam = true
      ..launcher = 'steam'
      ..launchIds = {'steam': '12345'};
    final (err, l) = await launch(e);
    expect(err, isNull);
    expect(l.opened, ['steam://rungameid/12345']);
    expect(l.started, isEmpty);
  });

  test('07 J10d: a mod of Half-Life without an app of its own keeps -game in the Steam link', () async {
    final e = entry('halflife_steam', steamHl, options: '-game ns');
    final (_, l) = await launch(e);
    expect(l.opened, ['steam://run/70//-game%20ns/']);
  });

  test('07 J10d: Counter-Strike of hl.exe in a Steam folder starts its own app without -game', () async {
    final e = entry('halflife_steam', steamHl, options: '-game cstrike -console');
    final (_, l) = await launch(e);
    expect(l.opened, ['steam://run/10//-console/']);
  });

  test('07 J10e: a program that needs administrator rights starts through the shell from Launch', () async {
    final e = entry('quake3', '/mock/games/quake3/quake3.exe', options: '+set r_mode 4');
    final (err, l) = await launch(e, launcher: ElevatingLauncher(), windows: true);
    expect(err, isNull, reason: 'never the word elevation as a note');
    expect(l.started.length, 2);
    expect(l.started.last.shellLine, '+set r_mode 4');
  });

  test('07 J10c, 08 G8: an install that did not finish does not start', () async {
    final e = entry('quake3', '/mock/games/quake3/quake3')..incomplete = true;
    final (err, l) = await launch(e);
    expect(err, 'The install is not finished.');
    expect(l.started, isEmpty);
  });

  test('08 G13a: Game executable chosen on a Steam copy starts the program', () async {
    final e = entry('cs_source', '/mock/steam/steamapps/common/Counter-Strike Source/hl2.exe', options: '-console')
      ..steamAppId = 240
      ..useSteam = false;
    final (_, l) = await launch(e, windows: true);
    expect(l.opened, isEmpty);
    expect(l.started.single.args, ['-console']);
  });

  test('07 J10f: a game started by Launch tells the program (Close all windows when a game starts, recent games)', () async {
    final started = <String>[];
    onGameStarted = (e, _) => started.add(e.gameKey);
    addTearDown(() => onGameStarted = null);
    final e = entry('quake3', '/mock/games/quake3/quake3');
    await launch(e);
    expect(started, ['quake3']);
    // a start that failed is no game start
    await launch(entry('quake3', '/mock/games/quake3/quake3'), launcher: FakeLauncher()..fail = 'no');
    expect(started, ['quake3']);
  });

  test('07 J10g: the entry the game actions act on: the only install, the chosen version, else the first', () {
    final a = entry('quake3', '/mock/games/q3a/quake3')..title = 'Quake 3 Arena';
    final b = entry('quake3', '/mock/games/q3b/quake3')..title = 'Quake 3 Arena';
    final lib = library(entries: [a, b]);
    expect(actEntryOf(lib, 'quake3', (_) => '')?.id, gameMenuRows(lib, 'quake3').first.id);
    expect(actEntryOf(lib, 'quake3', (k) => k == 'join.pick.Quake 3 Arena' ? b.id : '')?.id, b.id);
    expect(actEntryOf(lib, 'quake3', (k) => 'gone')?.id, gameMenuRows(lib, 'quake3').first.id);
    expect(actEntryOf(library(entries: [b]), 'quake3', (_) => a.id)?.id, b.id);
    expect(actEntryOf(lib, 'ut99', (_) => ''), isNull);
  });

  test('07 J10h: the desktop shortcut of a start by Steam is an internet shortcut with the Steam link', () {
    final prevDesktop = DesktopPlatform.current;
    DesktopPlatform.current = const _WinDesktop();
    addTearDown(() => DesktopPlatform.current = prevDesktop);
    final f = FakeSys()
      ..desk = '/mock/desktop'
      ..dirs.add('/mock/desktop');
    final e = entry('counterstrike2', '')..steamAppId = 730;
    final lib = library(entries: [e]);
    expect(addDesktopShortcut(launchPlanOf(lib, e, windows: true), 'Counter-Strike 2', f.sys), 'Shortcut added: Counter-Strike 2.url');
    expect(String.fromCharCodes(f.files['/mock/desktop/Counter-Strike 2.url']!), '[InternetShortcut]\r\nURL=steam://rungameid/730\r\n');
    // nothing to start: the reason, nothing written
    final none = entry('quake3', '');
    expect(addDesktopShortcut(launchPlanOf(library(entries: [none]), none, windows: true), 'Q', f.sys), 'No program to start. Choose it in Options.');
    expect(f.files.length, 1);
  });

  test('07 J10i: Launch passes launch options in quotes as one argument each', () async {
    final (err, l) = await launch(entry('quake3', '/mock/games/quake3/quake3.exe', options: r'+set name "Old Fox" -cfg "/mock/my games/q3.cfg"'), windows: true);
    expect(err, isNull);
    expect(l.started.single.args, ['+set', 'name', 'Old Fox', '-cfg', '/mock/my games/q3.cfg']);
    // the shortcut of that start (07 J10h) holds the line as typed
    final e = entry('quake3', '/mock/games/quake3/quake3.exe', options: '+set name "Old Fox"');
    expect(quoteArgs(launchPlanOf(library(entries: [e]), e, windows: true).spec!.args), '+set name "Old Fox"');
  });

  test('07 J10b: the launcher of a check run records every start, opens no link, starts no program outside its folder', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-start-check');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    final inner = FakeLauncher();
    final log = '${dir.path}${sep}starts.jsonl';
    final l = CheckLauncher(inner, log, startsInside: true);
    final own = '${dir.path}${sep}games${sep}quake3.exe';
    expect(await l.start(LaunchSpec(own, const ['+set', 'name', 'Old Fox'], dir.path)), isNull);
    expect(await l.start(const LaunchSpec('/mock/games/quake3/quake3.exe', ['+connect', '192.0.2.7:27960'], '/mock/games/quake3')), isNull);
    expect(await l.start(LaunchSpec(own, const [], dir.path, shellLine: '')), isNull);
    expect(await l.open('steam://run/240//-console/'), isNull);
    // only the program in the check folder reached the real launcher; no link, nothing with administrator rights
    expect(inner.started.map((s) => s.file), [own]);
    expect(inner.opened, isEmpty);
    final lines = [for (final x in File(log).readAsLinesSync()) jsonDecode(x) as Map<String, dynamic>];
    expect(lines.map((x) => (x['kind'], x['started'])), [('program', true), ('program', false), ('program', false), ('link', false)]);
    expect(lines[0]['args'], ['+set', 'name', 'Old Fox']);
    expect(lines[1]['workDir'], '/mock/games/quake3');
    expect(lines[3]['url'], 'steam://run/240//-console/');
  });

  // every look: the game menu is the one block, and its entries act on the one entry
  const q3a = '00000000-0000-4000-8000-0000000002a1', q3b = '00000000-0000-4000-8000-0000000002b2';
  AppLibrary two() => library(entries: <LibraryEntry>[
    LibraryEntry(id: q3a)
      ..title = 'Quake 3 Arena'
      ..exePath = '/mock/games/q3a/quake3'
      ..gameKey = 'quake3'
      ..buildVersion = '1.32c',
    LibraryEntry(id: q3b)
      ..title = 'Quake 3 Arena'
      ..exePath = '/mock/games/q3b/quake3'
      ..gameKey = 'quake3'
      ..buildVersion = '1.17'
      ..launchOptions = '+set r_mode 4',
  ]);

  Future<void> openGameMenu(WidgetTester t, String skin) async {
    final at = skin == 'reHLSW' ? find.byKey(const ValueKey<String>('game:$q3')) : find.byKey(const ValueKey<String>('filter:game'));
    expect(at, findsOneWidget, reason: skin);
    final g = await t.startGesture(t.getCenter(at), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await t.pump();
    await t.pump();
  }

  Future<void> tapEntry(WidgetTester t, String label) async {
    await t.tap(find.byKey(ValueKey<String>('game-menu:$label')));
    await t.pump();
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();
  }

  testWidgets('05 L28c, 07 J10a: Launch and the shortcut of the game menu are lit for a game with an entry, as in the Games window', (t) async {
    // the entry the menu acts on did not finish its install; another entry of the game could start by Steam
    final lib = library(entries: <LibraryEntry>[
      LibraryEntry(id: '00000000-0000-4000-8000-0000000003a1')
        ..title = 'Quake 3 Arena'
        ..exePath = '/mock/games/q3a/quake3'
        ..gameKey = 'quake3'
        ..incomplete = true,
      LibraryEntry(id: '00000000-0000-4000-8000-0000000003b2')
        ..title = 'Quake 3 Arena Steam'
        ..gameKey = 'quake3'
        ..steamAppId = 2200,
    ]);
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: FakeLauncher(), library: lib);
    m.togglePin(q3);
    await t.pump();
    MenuShots.on = true;
    await openGameMenu(t, 'reHLSW');
    final all = shownMenus().single.split(' | ');
    MenuShots.on = false;
    // a game with an entry: both lit, whatever the entry can do (the reason shows at the click, 07 J10a)
    expect(all, containsAll(<String>['Launch', 'Add desktop shortcut']));
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  test('07 J10i: Add a game keeps the typed launch options, quotes included (was: stored without them)', () async {
    final w = World();
    w.fs.put('/games/tool/tool.exe', exeNamed('Quake 3 Arena'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/tool/tool.exe');
    await f.next();
    f
      ..name = 'My Tool'
      ..launchOptions = r'+set name "Old Fox" -cfg "C:\My Games\q3.cfg"';
    expect(await f.addWithoutServers(), isNull);
    final e = w.lib.lib.entries.single;
    expect(e.launchOptions, r'+set name "Old Fox" -cfg "C:\My Games\q3.cfg"');
    expect(launchPlanOf(w.lib, e, windows: true).spec!.args, ['+set', 'name', 'Old Fox', '-cfg', r'C:\My Games\q3.cfg']);
  });

  test('07 J10e: Configure... starts the config program by the run step: elevation through the shell, a reason is said', () async {
    final l = ElevatingLauncher();
    expect(await configureProgram(l, '/mock/games/nwn/nwconfig.exe', windows: true), isNull);
    expect(l.started.map((s) => (s.file, s.workDir, s.shellLine != null)), [('/mock/games/nwn/nwconfig.exe', '/mock/games/nwn', false), ('/mock/games/nwn/nwconfig.exe', '/mock/games/nwn', true)]);
    final gone = FakeLauncher()..fail = 'The game executable was not found: X';
    expect(await gamesActions(library(), gone, findServers: (_) {}).configure!('/mock/games/nwn/nwconfig.exe'), 'The game executable was not found: X');
  });

  test('07 J10d: Launch by a Steam link that cannot carry the launch options starts and says so', () async {
    final e = entry('cs_source', '', options: List.filled(400, '-abcd').join(' '))..steamAppId = 240;
    final (err, l) = await launch(e);
    expect(l.opened, ['steam://rungameid/240']);
    expect(err, optionsDroppedText);
  });

  // wired through the Servers window: each fails with its line of the window taken out
  testWidgets('07 J16a: Connect without a chosen server says so in the footer', (t) async {
    final l = FakeLauncher();
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: l, library: two());
    expect(m.selected, isNull);
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(m.note, 'Choose a server first.');
    expect(find.textContaining('Choose a server first.', findRichText: true), findsWidgets, reason: 'the note shows');
    expect(l.started, isEmpty);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('07 J10f: Launch from the game menu is a game start for the Servers window: the game moves up in the recent games', (t) async {
    final l = FakeLauncher();
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: l, library: two());
    m.togglePin(q3);
    m.used('Unreal Tournament');
    await t.pump();
    expect(m.settings.get('srv.mru'), isNot(startsWith('Quake 3 Arena')));
    await openGameMenu(t, 'reHLSW');
    m.settings.set('join.pick.Quake 3 Arena', q3a);
    await tapEntry(t, 'Launch');
    expect(l.started, hasLength(1));
    expect(m.settings.get('srv.mru'), startsWith('Quake 3 Arena'));
    await t.pumpWidget(const SizedBox());
    await settle(t);
    // 07 J10f: the hook goes with its window
    expect(onGameStarted, isNull);
  });

  testWidgets('07 J10f: a join asks for the missing runtimes of the game before its program starts', (t) async {
    const cod4 = 'Call of Duty 4';
    final entry = LibraryEntry(id: '00000000-0000-4000-8000-0000000004a1')
      ..title = cod4
      ..exePath = '/mock/games/cod4/iw3mp.exe'
      ..gameKey = 'callofduty4';
    final lib = AppLibrary(
      catalog,
      Library(MemLibFs(), '/user')..entries.add(entry),
      fs: MemLibFs(),
      redist: readRedistCatalog(File('../data/redist/redist.yml').readAsStringSync()),
    );
    expect(catalog.byKey('callofduty4')!.redist, isNotEmpty);
    final l = FakeLauncher();
    final srv = rec('CoD4 one', '203.0.113.5', 28960, game: cod4);
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{cod4: [srv]},
      answers: <String, ServerRecord>{'203.0.113.5:28960': srv},
    );
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: l, library: lib, net: net, game: false);
    m.chooseGame(cod4);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(seconds: 1));
    m.setFilters(dead: false, fake: false);
    await t.pump();
    expect(m.view, hasLength(1));
    await t.tap(find.byKey(ValueKey<String>('row:${m.view.single.key}')));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.byKey(const ValueKey<String>('redist:skip')), findsOneWidget, reason: 'the runtimes question shows');
    expect(l.started, isEmpty, reason: 'nothing starts before the answer');
    await t.pumpWidget(const SizedBox());
    await settle(t);
  }, skip: !Platform.isWindows);

  testWidgets('05 L36a, 07 J10g: Game options... of the row menu and Open game folder of the game menu act on the chosen version', (t) async {
    final opened = <String>[];
    gameActionSys = GameActionSys(isDir: (_) => true, exists: (_) => true, write: (_, _) {}, start: (_, args) async => opened.addAll(args), desktop: () => '/mock/desktop');
    addTearDown(() => gameActionSys = GameActionSys.real());
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: FakeLauncher(), library: two());
    m.togglePin(q3);
    // the chosen version is not the first of the list
    m.settings.set('join.pick.Quake 3 Arena', gameMenuRows(two(), 'quake3').first.id == q3a ? q3b : q3a);
    final want = gameMenuRows(two(), 'quake3').first.id == q3a ? 'q3b' : 'q3a', other = want == 'q3a' ? 'q3b' : 'q3a';
    m.setFilters(dead: false, fake: false);
    await t.pump();
    await openGameMenu(t, 'reHLSW');
    await tapEntry(t, 'Open game folder');
    final expectedDir = DesktopPlatform.current.isWindows ? '\\mock\\games\\$want' : '/mock/games/$want';
    expect(opened, [expectedDir]);
    // the row menu of a server of that game
    final g = await t.startGesture(t.getCenter(find.byKey(ValueKey<String>('row:${m.view.first.key}'))), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await t.pump();
    await t.pump();
    await t.tap(find.byWidgetPredicate((w) => w is Label && w.text == 'Game options...'));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();
    expect(find.text('/mock/games/$want/quake3'), findsWidgets);
    expect(find.text('/mock/games/$other/quake3'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('07 J1h: the example of Game Options follows Join servers with and the program field at once', (t) async {
    final e = LibraryEntry(id: '00000000-0000-4000-8000-0000000005a1')
      ..title = 'Counter-Strike: Source'
      ..gameKey = 'cs_source'
      ..exePath = '/mock/steam/steamapps/common/Counter-Strike Source/hl2.exe'
      ..steamAppId = 240;
    final lib = library(entries: [e]);
    final (m, _, _) = await pumpSkin(t, 'reHLSW', launcher: FakeLauncher(), library: lib, game: false);
    m.chooseGame('Counter-Strike: Source');
    m.togglePin('Counter-Strike: Source');
    await t.pump();
    final at = find.byKey(const ValueKey<String>('game:Counter-Strike: Source'));
    final g = await t.startGesture(t.getCenter(at), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await t.pump();
    await t.pump();
    await tapEntry(t, 'Game options...');
    Finder example(String text) => find.byWidgetPredicate((w) => w is Label && w.text == text);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('options:join')), matching: find.byWidgetPredicate((w) => w is Label && w.text == 'Steam')), findsOneWidget,
        reason: 'a Steam copy joins by Steam while never set');
    expect(example('Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015'), findsOneWidget,
        reason: 'passworded Source Steam joins route via steam run with +password before +connect');
    // Join servers with: Game executable; the example is the program's arguments at once, before OK
    await t.tap(find.byKey(const ValueKey<String>('options:join')));
    await t.pump();
    await t.pump();
    await t.tap(find.byWidgetPredicate((w) => w is Label && w.text == 'Game executable').last);
    await t.pump();
    await t.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('options:join')), matching: find.byWidgetPredicate((w) => w is Label && w.text == 'Game executable')), findsOneWidget);
    expect(example('Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  for (final skin in everySkin) {
    testWidgets('05 L28c, 07 J10g ($skin): the game menu is the shared block; Launch and Game options act on the chosen version', (t) async {
      final l = FakeLauncher();
      gameActionSys = GameActionSys(isDir: (_) => true, exists: (_) => true, write: (_, _) {}, start: (_, _) async {}, desktop: () => '/mock/desktop');
      addTearDown(() => gameActionSys = GameActionSys.real());
      final (m, _, _) = await pumpSkin(t, skin, launcher: l, library: two(), setUp: (ui) => ui.setFilters(true));
      m.togglePin(q3);
      m.settings.set('join.pick.Quake 3 Arena', q3b);
      await t.pump();
      MenuShots.on = true;
      await openGameMenu(t, skin);
      final all = shownMenus().single.split(' | ');
      MenuShots.on = false;
      // the block of the core, in its order, between the server entries and Pin
      final from = all.indexOf('Launch');
      final block = gameMenuActs().map((x) => x.isEmpty ? '-' : gameMenuName(x)).toList();
      expect(all.sublist(0, from), ['Refresh servers', 'Add a server...', '-'], reason: skin);
      expect(all.sublist(from, from + block.length).map((x) => x.startsWith('~') ? x.substring(1) : x).toList(), block, reason: skin);
      // Launch starts the version of Choose version... without asking
      await tapEntry(t, 'Launch');
      expect(l.started.single.file, '/mock/games/q3b/quake3', reason: skin);
      expect(l.started.single.args, ['+set', 'r_mode', '4'], reason: skin);
      // Game options... opens the options of that same version
      await openGameMenu(t, skin);
      final asked = Lang.debugAsked = <String>[];
      addTearDown(() => Lang.debugAsked = null);
      await tapEntry(t, 'Game options...');
      expect(find.text('/mock/games/q3b/quake3'), findsWidgets, reason: '$skin: the options of the chosen version');
      expect(find.text('/mock/games/q3a/quake3'), findsNothing, reason: skin);
      // its example is what a join of this version passes after the launch options (07 J1h); every look draws it
      expect(asked, contains('Example: +set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015'), reason: skin);
      Lang.debugAsked = null;
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }

  // the Games window
  Future<FakeLauncher> pumpGames(WidgetTester t, AppLibrary lib, {RehlswColors? colors}) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final launcher = FakeLauncher();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: colors ?? RehlswColors.dark,
          metrics: RehlswMetrics.design,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, launcher, findServers: (_) {})),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    return launcher;
  }

  /// The keyboard's way to the first of my games (13 S56a): the list takes the focus at its heading, Down chooses.
  Future<void> firstRow(WidgetTester t) async {
    await t.tapAt(t.getTopLeft(find.byKey(const ValueKey<String>('games-list'))) + const Offset(60, 6));
    await t.pump(const Duration(seconds: 1));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    final s = t.state(find.byType(GamesWindow)) as dynamic;
    // ignore: avoid_dynamic_calls
    expect(s.selectedId, isNot(startsWith('free:')), reason: 'one of my games is chosen');
  }

  for (final (name, colors) in <(String, RehlswColors)>[('reHLSW', RehlswColors.dark), ('2003 Original', classic2003Original)]) {
    testWidgets('08 G0f, G8a ($name): Enter on an install that did not finish never starts it', (t) async {
      // a game without a free client: nothing to resume, and never a start
      final e = LibraryEntry(id: 'css-1')
        ..title = 'Counter-Strike: Source'
        ..gameKey = 'cs_source'
        ..exePath = '/mock/games/css/hl2'
        ..path = '/mock/games/css'
        ..incomplete = true;
      final lib = library(entries: [e]);
      expect(lib.clientsOf('cs_source').where((m) => m.steamApp == 0), isEmpty);
      final l = await pumpGames(t, lib, colors: colors);
      await firstRow(t);
      await t.pump(const Duration(seconds: 1));
      final asked = Lang.debugAsked = <String>[];
      addTearDown(() => Lang.debugAsked = null);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(l.started, isEmpty);
      expect(l.opened, isEmpty);
      // no start was tried: the refusal of a start is not shown either
      expect(asked, isNot(contains(incompleteText)));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('08 G0, G0f ($name): the row menu of the Games window is the table in the names and order of G0', (t) async {
      final e = LibraryEntry(id: 'q3-1')
        ..title = 'Quake 3 Arena'
        ..gameKey = 'quake3'
        ..exePath = '/mock/games/quake3/quake3';
      await pumpGames(t, library(entries: [e]), colors: colors);
      MenuShots.on = true;
      // the keyboard's way in (13 S56a): the list, the first row, the menu key
      await firstRow(t);
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await t.pump();
      await t.pump();
      final all = shownMenus().single.split(' | ').map((x) => x.startsWith('~') ? x.substring(1) : x).toList();
      MenuShots.on = false;
      expect(all, [
        'Launch', 'Find servers', 'Install Client...', '-', 'Rename...', 'Duplicate', 'Open File Location', 'Add Desktop Shortcut', '-',
        'Remove from library', '-', 'Master servers...', 'Options...',
      ]);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });
  }
}
