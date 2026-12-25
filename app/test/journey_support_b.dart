// Journeys of the games, edges and rcon charters: the real app shell on memory files, a catalog that is
// read again from them, a library on fakes and a desktop that never opens a real dialog.
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rcon.dart' show RconOpen;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/classic/px2003_menu.dart' show Menu2003Row;
import 'package:rehlsw/ui/games/add_game_window.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, shippedKeys;
import 'skins_support.dart';
import 'support.dart';

/// The looks every journey runs in: reHLSW, 2003 Original, reHLSW Retro Dark.
const List<String> journeyLooks = <String>['reHLSW', '2003', 'Retro Dark'];

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// A desktop whose dialogs answer from fields; nothing of the system opens.
class FakeDesktop extends StubDesktopPlatform {
  String? exe, image, folder;
  final List<String> asked = <String>[];
  final List<String> revealed = <String>[];

  @override
  Future<String?> pickExe(String title) async {
    asked.add('exe:$title');
    return exe;
  }

  @override
  Future<String?> pickImage(String title) async {
    asked.add('image:$title');
    return image;
  }

  @override
  Future<String?> pickFolder(String title) async {
    asked.add('folder:$title');
    return folder;
  }

  @override
  void revealFile(String filePath) => revealed.add(filePath);
}

/// The app shell of one journey.
class Shell {
  Shell(this.w, this.m, this.ui, this.net, this.launcher, this.system, this.desktop, this.store);
  final World w;
  final ServersModel m;
  final UiSettings ui;
  final FakeNet net;
  final FakeLauncher launcher;
  final FakeSystem system;
  final FakeDesktop desktop;
  final MemStore store;
}

LibraryEntry entry(String id, String key, String title, {String exe = '', int steam = 0, String version = '', String options = '', bool manual = true}) => LibraryEntry(id: id)
  ..title = title
  ..gameKey = key
  ..exePath = exe
  ..steamAppId = steam
  ..buildVersion = version
  ..launchOptions = options
  ..manual = manual;

/// The server of the made-up game "Hut Shooter": a Quake 3 engine answer on its own port, nothing else answers.
const ServerRecord hutServer = ServerRecord(name: 'Hut Arena', game: 'Quake 3 engine', players: 3, max: 16, map: 'hut1', pingMs: 20, host: '203.0.113.7', port: 29070);

Future<List<(ServerRecord, String)>> hutAsk(String host, int port) async =>
    host == hutServer.host && port == hutServer.port ? <(ServerRecord, String)>[(hutServer, 'q3')] : const <(ServerRecord, String)>[];

/// A program file of the memory disk ("MZ").
void putExe(World w, String path) => w.fs.put(path, Uint8List.fromList(<int>[0x4D, 0x5A, 0, 0]));

/// The Servers window of [skin] on a [World] (memory files, catalog read again from them) with its library; Add a game is
/// wired as main wires it. [game]: the Internet game chosen at start ('' none). [library]: another library than the
/// world's (one whose downloads never leave the computer).
Future<Shell> pumpShell(
  WidgetTester t,
  String skin, {
  World? world,
  FakeNet? net,
  ServerNet? realNet,
  List<LibraryEntry> entries = const <LibraryEntry>[],
  String game = '',
  Size size = const Size(1300, 900),
  plat.Settings? settings,
  plat.MemFs? fs,
  DateTime Function()? now,
  RconOpen? rconOpen,
  MemStore? store,
  void Function(ServersModel m)? before,
  Future<List<(ServerRecord, String)>> Function(String host, int port)? ask,
  AppLibrary? library,
}) async {
  dialogWindows = false;
  final w = world ?? World();
  w.lib.lib.entries.addAll(entries);
  final n = net ?? FakeNet();
  final m = ServersModel(
    catalog: w.catalog,
    net: realNet ?? n,
    settings: settings ??
        (plat.Settings()
          ..set('ui.density', 'compact')
          ..setBool('srv.hideDead', false)),
    fs: fs ?? plat.MemFs(),
    userDir: '/user',
    now: now,
  );
  useSkin(m, skin);
  before?.call(m);
  if (game.isNotEmpty) {
    m.chooseGame(game);
  }
  final desktop = FakeDesktop();
  final old = DesktopPlatform.current;
  DesktopPlatform.current = desktop;
  addTearDown(() => DesktopPlatform.current = old);
  AddGameHooks.ask = ask ?? hutAsk;
  AddGameHooks.reload = () => w.catalog.reload(w.build());
  AddGameHooks.shippedKeys = () => shippedKeys;
  AddGameHooks.gamesDir = '/user';
  addTearDown(() {
    AddGameHooks.ask = null;
    AddGameHooks.reload = null;
    AddGameHooks.shippedKeys = null;
    AddGameHooks.gamesDir = null;
    NativeWindow.instance.acceptDrops(null);
  });
  await t.runAsync(() async {
    await loadFonts();
    await Future<void>.delayed(Duration.zero);
  });
  final ui = UiSettings(m.settings);
  final launcher = FakeLauncher();
  final system = FakeSystem();
  final st = store ?? MemStore();
  await pumpApp(t, m, ui: ui, size: size, launcher: launcher, system: system, library: library ?? w.lib, rconOpen: rconOpen, store: st);
  await t.pump();
  return Shell(w, m, ui, n, launcher, system, desktop, st);
}

/// Ends a journey with the tree gone and no timer left.
Future<void> endShell(WidgetTester t) async {
  await t.pump(const Duration(seconds: 5));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

/// Opens the Games window the way [skin] offers it (08 G0e): the nav bar (reHLSW), the Games button (2003),
/// View > Games (2005 and 2007, no Games button, 13 S98n; reHLSW Retro, 13 S100j).
Future<void> openGames(WidgetTester t, String skin) async {
  if (isRetro(skin)) {
    await t.tap(key('win-menu:View'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(key('win-entry:games'));
  } else if (skin == '2005' || skin == '2007') {
    await t.tap(key('classic-menu:View'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(key('classic-entry:games'));
  } else if (isClassic(skin)) {
    await t.tap(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Games'));
  } else {
    await t.tap(key('nav:Games'));
  }
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  expect(find.byType(GamesWindow), findsOneWidget, reason: '$skin: the Games window is open');
}

/// A menu entry by its label, however the look draws it (a Text, a Label, the 2003 row, the painted Windows row).
Finder menuLabel(String label) => find.byWidgetPredicate((w) {
  if ((w is Text && w.data == label) || (w is Label && w.text == label) || (w is Menu2003Row && w.entry.label == label)) {
    return true;
  }
  if (w is CustomPaint && w.painter != null && w.painter.runtimeType.toString() == '_MenuRowPainter') {
    return (w.painter as dynamic).label == label;
  }
  return false;
}).last;

/// Closes the Games list a test shows inside the Servers window (the program has its own window): a click beside it.
Future<void> closeGames(WidgetTester t) async {
  if (find.byType(GamesWindow).evaluate().isEmpty) {
    return;
  }
  final box = t.getRect(key('games-window'));
  await t.tapAt(Offset(box.left - 40, box.center.dy));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  expect(find.byType(GamesWindow), findsNothing, reason: 'the Games list is closed');
}

/// Where the row of the game [title] is in the Games window: reHLSW keys its rows by title, the old looks their icons by
/// entry id.
Offset gameRowAt(WidgetTester t, AppLibrary lib, String title) {
  final row = key('game-row:$title');
  if (row.evaluate().isNotEmpty) {
    return t.getTopLeft(row.first) + const Offset(40, 8);
  }
  final rows = gameRows(lib, updates: lib.updateVersions);
  final id = <GameRow>[...rows.mine, ...rows.available].firstWhere((r) => r.title == title).id;
  return t.getCenter(key('game-icon:$id')) + const Offset(30, 0);
}

/// Where the row of the library entry [id] is in the Games window (two installs may share a title).
Offset gameRowOf(WidgetTester t, AppLibrary lib, String id) {
  final icon = key('game-icon:$id');
  if (icon.evaluate().isNotEmpty) {
    return t.getCenter(icon) + const Offset(30, 0);
  }
  final mine = gameRows(lib, updates: lib.updateVersions).mine;
  final r = mine.firstWhere((x) => x.id == id);
  final same = <GameRow>[for (final x in mine) if (x.title == r.title) x];
  return t.getTopLeft(key('game-row:${r.title}').at(same.indexOf(r))) + const Offset(40, 8);
}

/// What the text part keyed [k] shows, however the look draws it ('' when it is not there).
String shownText(WidgetTester t, String k) {
  final f = key(k);
  if (f.evaluate().isEmpty) {
    return '';
  }
  final Object w = t.widget(f.first);
  if (w is Text) {
    return w.data ?? w.textSpan?.toPlainText() ?? '';
  }
  if (w is Label) {
    return w.text;
  }
  final dynamic d = w;
  // ignore: avoid_dynamic_calls
  for (final String Function() read in <String Function()>[() => d.data as String, () => d.text as String, () => (d.sig as dynamic).$1 as String]) {
    try {
      return read();
    } on Object {
      continue;
    }
  }
  return '';
}

/// Whether the Games window shows a row of [title].
bool gameRowShown(WidgetTester t, AppLibrary lib, String title) {
  if (key('game-row:$title').evaluate().isNotEmpty) {
    return true;
  }
  final rows = gameRows(lib, updates: lib.updateVersions);
  final r = <GameRow>[...rows.mine, ...rows.available].where((r) => r.title == title).firstOrNull;
  return r != null && key('game-icon:${r.id}').evaluate().isNotEmpty;
}

/// Scrolls the Games window by mouse wheel until the row of [title] is built and inside the visible area.
Future<void> bringGameRow(WidgetTester t, AppLibrary lib, String title) async {
  final box = t.getRect(find.byType(GamesWindow));
  final mouse = TestPointer(1, PointerDeviceKind.mouse);
  await t.sendEventToBinding(mouse.hover(box.center));
  for (var i = 0; i < 60; i++) {
    final shown = gameRowShown(t, lib, title);
    final y = shown ? gameRowAt(t, lib, title).dy : box.bottom;
    if (shown && y > box.top + 120 && y < box.bottom - 80) {
      return;
    }
    await t.sendEventToBinding(mouse.scroll(Offset(0, y < box.center.dy ? -48 : 48)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// Right click on the game [title] of the Games window, then the menu entry [entry].
Future<void> gameMenuTap(WidgetTester t, AppLibrary lib, String title, String entry) async {
  await t.tapAt(gameRowAt(t, lib, title), buttons: kSecondaryButton);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  expect(key('games-menu:$entry'), findsOneWidget, reason: 'the menu of $title has $entry');
  await t.tap(key('games-menu:$entry'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Pumps real time until [done] (work on another isolate or the real clock), at most [tries] x 20 ms.
Future<void> pumpUntil(WidgetTester t, bool Function() done, {int tries = 150}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

/// The text of the field keyed [k].
String fieldText(WidgetTester t, String k) => (t.widget(find.descendant(of: key(k), matching: find.byType(EditableText))) as EditableText).controller.text;

/// The exceptions of the frames so far as one text ('' = none).
String takeErrors(WidgetTester t) {
  final out = <String>[];
  Object? e;
  while ((e = t.takeException()) != null) {
    out.add(e is FlutterError ? e.toStringDeep().split('\n').take(6).join(' | ') : '$e');
  }
  return out.join('\n');
}

/// The real network layer of the app on the core's fake network: nothing leaves the process.
({CoreNet net, FakeNetwork fake, FakeClock clock}) coreRig(Catalog catalog, {bool names = false}) {
  final clock = FakeClock();
  final fake = names ? AllNames(clock) : FakeNetwork(clock);
  return (net: CoreNet(QueryEnv(catalog: catalog, net: fake, clock: clock), lan: NoLan()), fake: fake, clock: clock);
}

/// A LAN search that finds nothing.
class NoLan implements LanSearchNet {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Every name resolves to its own documentation address where nothing answers (silent masters).
class AllNames extends FakeNetwork {
  AllNames(super.clock);
  final Map<String, String> _given = <String, String>{};

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    lookups.add(host);
    return _given.putIfAbsent(host, () => '203.0.113.${_given.length + 1}');
  }
}

/// Runs [body] on the fake clock until the model's scan ended.
Future<void> runScan(WidgetTester t, FakeClock clock, ServersModel m, void Function() body) => t.runAsync(
  () => clock.run(() async {
    body();
    await clock.delay(50);
    while (m.scanning) {
      await clock.delay(100);
    }
  }),
);

/// The hint the empty server list shows now.
String emptyHint(WidgetTester t) {
  final l = t.widget<ServerList>(find.byType(ServerList).first);
  return l.emptyOf?.call() ?? l.empty ?? '';
}
