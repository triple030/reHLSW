// The pictures of one install (08 G7a, G19d, G19e) and the Options window of a renamed entry (13 S52k): every place
// that lists installs shows each entry's own picture, a copy keeps its picture, the program icon follows the program.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/games/games_window.dart' show gameIconOf;
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import '../../packages/rehlsw_core/test/golden/pe_build.dart' show buildPe;
import 'journey_support_b.dart';
import 'library_test.dart' show library;
import 'skins_support.dart';
import 'support.dart';

const String q3 = 'Quake 3 Arena';
const String idA = '0a0a0a0a-0000-4000-8000-00000000000a';
const String idB = '0b0b0b0b-0000-4000-8000-00000000000b';

/// A real picture in [dir] as `NAME-16.png` and `NAME-32.png` (the engine decodes it in the frames).
String picture(Directory dir, String name) {
  final png = File('../assets/icons/games/quake3.png').readAsBytesSync();
  File('${dir.path}/$name-16.png').writeAsBytesSync(png);
  File('${dir.path}/$name-32.png').writeAsBytesSync(png);
  return '${dir.path}/$name-32.png';
}

String iconIn(WidgetTester t, Finder f) => t.widget<GameIcon>(find.descendant(of: f, matching: find.byType(GameIcon)).first).name;

/// The picture the Games window shows for entry [id].
String gamesIcon(WidgetTester t, AppLibrary lib, String id) {
  final icon = key('game-icon:$id');
  if (icon.evaluate().isNotEmpty) {
    return iconIn(t, icon);
  }
  final mine = gameRows(lib, updates: lib.updateVersions).mine;
  final r = mine.firstWhere((x) => x.id == id);
  final same = <GameRow>[for (final x in mine) if (x.title == r.title) x];
  return iconIn(t, key('game-row:${r.title}').at(same.indexOf(r)));
}

void main() {
  late Directory tmp;
  bool Function(String)? exists;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('rehlsw-entry-icons-');
    exists = ServersModel.iconExists;
    GameIcon.dir = '../assets/icons/games';
    ServersModel.iconExists = GameIcon.exists;
  });
  tearDown(() {
    ServersModel.iconExists = exists;
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // the engine may still hold a picture it drew
    }
  });

  for (final skin in <String>['reHLSW', '2003', 'Retro Dark']) {
    testWidgets('08 G19e $skin: two installs of one game, one with a picture of its own: the Games window, Choose a version and Game Options show each its own', (t) async {
      final own = picture(tmp, idA);
      final s = await pumpShell(
        t,
        skin,
        game: q3,
        entries: <LibraryEntry>[
          entry(idA, 'quake3', q3, exe: '/games/q3a/quake3.exe', version: '1.32c')..iconFile = own,
          entry(idB, 'quake3', q3, exe: '/games/q3b/quake3.exe', version: '1.16n'),
        ],
        before: (m) => m.settings.set('games.pinned', 'quake3'),
      );
      putExe(s.w, '/games/q3a/quake3.exe');
      putExe(s.w, '/games/q3b/quake3.exe');
      final mine = 'file:${tmp.path}/$idA';
      final shipped = gameIconOf(s.m.catalog, (String n, [String f = '', String e = '']) => GameIcons(s.m.catalog).of(n, f), 'quake3');
      expect(shipped, isNot(startsWith('file:')));
      // the game's lists keep the game's picture (G19)
      expect(s.m.iconOf(q3), mine);

      await openGames(t, skin);
      expect((gamesIcon(t, s.w.lib, idA), gamesIcon(t, s.w.lib, idB)), (mine, shipped), reason: '$skin: Games window');

      await t.tapAt(gameRowOf(t, s.w.lib, idB), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Options...'));
      await step(t);
      final options = find.descendant(of: key('game-options'), matching: find.byWidgetPredicate((w) => w is GameIcon && w.size == 32));
      expect(t.widget<GameIcon>(options.first).name, shipped, reason: '$skin: Game Options of the install without a picture');
      await t.ensureVisible(key('options:cancel'));
      await t.tap(key('options:cancel'));
      await step(t);
      await closeGames(t);

      await openChoose(t, skin, s);
      expect((iconIn(t, key('choose:$idA')), iconIn(t, key('choose:$idB'))), (mine, shipped), reason: '$skin: Choose a version');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }

  test('08 G19e: a program icon belongs to its install; the game lists show the base entry\'s', () {
    final lib = library(entries: <LibraryEntry>[
      entry(idA, 'smokinguns', 'Smokin\' Guns', exe: r'C:\a\sg.exe'),
      entry(idB, 'smokinguns', 'Smokin\' Guns', exe: r'C:\b\sg.exe'),
    ]);
    lib.programIcons[idB] = 'file:/icons/exe-b';
    final m = model();
    m
      ..programIconOf = ((g, e) => lib.programIcon(g, entry: e))
      ..userIconOf = ((g, f, b, e) => lib.userIcon(g, f, base: b, entry: e));
    final old = ServersModel.iconExists;
    ServersModel.iconExists = (n) => n.startsWith('file:') || n == 'quake3';
    addTearDown(() => ServersModel.iconExists = old);
    final name = catalog.byKey('smokinguns')!.name;
    expect(m.iconOf(name), 'file:/icons/exe-b', reason: 'the game shows the program icon there is');
    expect(m.iconOf(name, '', idB), 'file:/icons/exe-b');
    expect(m.iconOf(name, '', idA), 'quake3', reason: 'the install without a program icon shows the parent, not the other program\'s icon');
    // pictures of the user's: the other install's never, the base entry's for its mod (one program)
    lib.lib.byId(idB)!.iconFile = '/icons/b-32.png';
    const mod = '0c0c0c0c-0000-4000-8000-00000000000c';
    lib.lib.add(entry(mod, 'smokinguns', 'Smokin\' Guns mod', exe: r'C:\b\sg.exe', options: '+set fs_game sgmod'));
    expect((m.iconOf(name, '', idA), m.iconOf(name, '', idB), m.iconOf(name, '', mod)), ('quake3', 'file:/icons/b', 'file:/icons/b'));
    m.dispose();
  });

  testWidgets('08 G7a: Duplicate copies the picture; Remove from library of the original leaves the copy its picture', (t) async {
    final fs = MemLibFs()
      ..put('/user/icons/$idA-32.png', <int>[1, 2])
      ..put('/user/icons/$idA-16.png', <int>[3]);
    final lib = AppLibrary(catalog, Library(fs, '/user'), fs: fs);
    final a = entry(idA, 'quake3', q3, exe: '/games/q3/quake3.exe')..iconFile = '/user/icons/$idA-32.png';
    lib.lib.add(a);
    final c = GamesFlows(lib, plat.Settings()).duplicate(a);
    expect(c.iconFile, '/user/icons/${c.id}-32.png');
    expect(fs.read('/user/icons/${c.id}-32.png', max: 64), <int>[1, 2]);
    expect(fs.read('/user/icons/${c.id}-16.png', max: 64), <int>[3]);
    expect(lib.removeEntry(idA), isTrue);
    expect(fs.exists('/user/icons/$idA-32.png'), isFalse);
    expect(fs.exists('/user/icons/${c.id}-32.png') && fs.exists('/user/icons/${c.id}-16.png'), isTrue, reason: 'the copy keeps its picture');
    // an entry without a picture of the user's gives its copy none
    final b = entry(idB, 'quake3', q3, exe: '/games/q3b/quake3.exe');
    lib.lib.add(b);
    expect(GamesFlows(lib, plat.Settings()).duplicate(b).iconFile, '');
  });

  test('08 G19d: a program changed to one without an icon, or gone, shows no program icon any more', () async {
    final exe = '${tmp.path}/sg.exe', plain = '${tmp.path}/plain.exe';
    File(exe).writeAsBytesSync(buildPe(File('../packages/rehlsw_core/test/fixtures/iconexe/big-first.ico').readAsBytesSync()));
    File(plain).writeAsBytesSync(buildPe(null));
    final e = entry(idA, 'smokinguns', 'Smokin\' Guns', exe: exe);
    final lib = library(entries: <LibraryEntry>[e]);
    Future<RgbaImage?> decode(Uint8List png) async => png.length > 8 && png[1] == 0x50 ? RgbaImage(2, 2, Uint8List(16)..fillRange(0, 16, 200)) : null;
    final dir = '${tmp.path}/icons';
    expect(await lib.readProgramIcons(dir, (_) => false, decode: decode), 1);
    expect(lib.programIcons[idA], isNotNull);
    e.exePath = plain;
    var told = lib.changed.value;
    await lib.readProgramIcons(dir, (_) => false, decode: decode);
    expect(lib.programIcons[idA], isNull, reason: 'the icon of the program it had before');
    expect(lib.changed.value, greaterThan(told), reason: 'the windows redraw without it');
    e.exePath = exe;
    expect(await lib.readProgramIcons(dir, (_) => false, decode: decode), 0, reason: 'the kept pictures are taken again');
    expect(lib.programIcons[idA], isNotNull);
    File(exe).deleteSync();
    told = lib.changed.value;
    await lib.readProgramIcons(dir, (_) => false, decode: decode);
    expect(lib.programIcons[idA], isNull, reason: 'a program that is gone');
    expect(lib.changed.value, greaterThan(told));
    // a game that ships its own picture now
    File(exe).writeAsBytesSync(buildPe(File('../packages/rehlsw_core/test/fixtures/iconexe/big-first.ico').readAsBytesSync()));
    await lib.readProgramIcons(dir, (_) => false, decode: decode);
    expect(lib.programIcons[idA], isNotNull);
    await lib.readProgramIcons(dir, (_) => true, decode: decode);
    expect(lib.programIcons[idA], isNull);
  });

  for (final skin in <String>['reHLSW', '2003', 'Retro Dark']) {
    testWidgets('13 S52k $skin: an entry renamed while its Options window is open: the window reads the new title at once', (t) async {
      final s = await pumpShell(t, skin, entries: <LibraryEntry>[entry(idA, 'quake3', q3, exe: '/games/q3a/quake3.exe')]);
      putExe(s.w, '/games/q3a/quake3.exe');
      await openGames(t, skin);
      await t.tapAt(gameRowOf(t, s.w.lib, idA), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Options...'));
      await step(t);
      String title() => t.widget<TitleBar>(find.descendant(of: key('game-options'), matching: find.byType(TitleBar))).title;
      expect(title(), 'Options - $q3');
      // Rename... of another window (the Games window of the program is a window of its own)
      s.w.lib.lib.rename(idA, 'Q3 for the LAN');
      s.w.lib.touched();
      await step(t);
      expect(title(), 'Options - Q3 for the LAN', reason: '$skin: the Options window keeps the old name');
      await t.ensureVisible(key('options:cancel'));
      await t.tap(key('options:cancel'));
      await step(t);
      expect(s.w.lib.lib.shownTitle(s.w.lib.lib.byId(idA)!), 'Q3 for the LAN', reason: 'Cancel leaves the new name');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }

  for (final skin in <String>['reHLSW', '2003']) {
    testWidgets('$skin: Choose a version shows mod/retail icons (HL, CS 1.5, CS Beta) and full 580px width', (t) async {
      const idHl = '1a1a1a1a-0000-4000-8000-000000000001';
      const idCs15 = '2b2b2b2b-0000-4000-8000-000000000002';
      const idBeta = '3c3c3c3c-0000-4000-8000-000000000003';
      const hlWon = 'Half-Life (WON)';
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          hlWon: <ServerRecord>[rec('WON Server', '198.51.100.20', 27015, game: hlWon).copyWith(proto: 46)],
        },
      );
      final s = await pumpShell(
        t,
        skin,
        net: net,
        game: hlWon,
        entries: <LibraryEntry>[
          entry(idHl, 'halflife_won', 'Half-Life (WON 1.0.1.6)', exe: r'C:\Games\SIERRA\hl.exe'),
          entry(idCs15, 'halflife_won', 'Counter-Strike 1.5 retail (WON 1.1.1.0)', exe: r'C:\Games\Counter-Strike\cstrike.exe'),
          entry(idBeta, 'halflife_won', 'Counter-Strike Beta 5.2 (WON 1.0.1.6)', exe: r'C:\Games\SIERRA\hl.exe')..launchOptions = '-game cstrk52 -console',
        ],
        before: (m) => m.settings.set('games.pinned', 'halflife_won'),
      );
      putExe(s.w, r'C:\Games\SIERRA\hl.exe');
      putExe(s.w, r'C:\Games\Counter-Strike\cstrike.exe');
      await step(t);

      // Open "Connect using other client..." via context menu on the server row
      final listRect = t.getRect(find.byType(ServerList).first);
      final g = await t.startGesture(Offset(listRect.left + 120, listRect.top + 32), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await g.up();
      await step(t);
      await t.tap(key('row-menu:other-client'));
      await step(t);

      final dlg = key('join-dialog:Choose a version');
      expect(dlg, findsOneWidget);
      expect(t.getSize(dlg).width, greaterThanOrEqualTo(580), reason: '$skin: Choose a version must not be clamped to 380px');
      expect(iconIn(t, key('choose:$idHl')), 'hl');
      expect(iconIn(t, key('choose:$idCs15')), 'hl_cs');
      expect(iconIn(t, key('choose:$idBeta')), 'hl_csbeta');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }
}

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Choose version... of the game menu, the look's way: the sidebar row (reHLSW), else the Game box.
Future<void> openChoose(WidgetTester t, String skin, Shell s) async {
  if (isClassic(skin) && !s.ui.filters) {
    s.ui.setFilters(true);
    await step(t);
  }
  final at = skin == 'reHLSW' ? key('game:$q3') : key('filter:game');
  final g = await t.startGesture(t.getCenter(at), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await step(t);
  await t.tap(key('game-menu:Choose version...'));
  await step(t);
  expect(key('choose:$idA'), findsOneWidget, reason: '$skin: Choose a version is open');
}
