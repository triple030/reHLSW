// 08 G0c, G0a, G0h, G3b, G25a: a game whose client files all say available: no (Quake 2, Quake Live with ioquakezero) is under
// AVAILABLE GAMES without a note (G0h) when no entry serves it, in the Games window of every look; its row opens
// the install window of its client, whose notes say what the client needs.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show NeverDl, library;
import 'journey_support_b.dart';
import 'skins_support.dart';
import 'support.dart';

/// 08 G0h: no note in the version column (the owner: nothing like "needs the game" anywhere as a version).
const String needs = '';

GameRow? availableRow(AppLibrary lib, String key) => gameRows(lib).available.where((r) => r.gameKey == key).firstOrNull;

/// The games of the shipped client files whose download clients all say `available: no`.
Set<String> notFreeGames(AppLibrary lib) => {
  for (final m in lib.clients)
    for (final k in <String>{m.game, ...m.games})
      if (k.isNotEmpty && lib.clientsOf(k).any((c) => c.steamApp == 0) && !lib.freeToGet(k)) k,
};

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The Games list turned by the wheel until the row of [title] lies inside it: a row outside is not built or takes no click.
Future<void> bringRow(WidgetTester t, AppLibrary lib, String title) async {
  final box = t.getRect(find.byType(GamesWindow));
  final mouse = TestPointer(1, PointerDeviceKind.mouse);
  await t.sendEventToBinding(mouse.hover(box.center));
  for (var i = 0; i < 40; i++) {
    final shown = gameRowShown(t, lib, title);
    final y = shown ? gameRowAt(t, lib, title).dy : box.bottom;
    if (shown && y > box.top + 120 && y < box.bottom - 80) {
      return;
    }
    await t.sendEventToBinding(mouse.scroll(Offset(0, y < box.center.dy ? -48 : 48)));
    await step(t);
  }
}

void main() {
  test('08 G0c G0a G25a: Quake Live and Quake 2 without entries are under AVAILABLE GAMES without a note (G0h), sorted by title among the free games, never free', () {
    final lib = library();
    for (final k in <String>['quakelive', 'quake2']) {
      final r = availableRow(lib, k);
      expect(r, isNotNull, reason: '$k: under AVAILABLE GAMES');
      expect((r!.version, r.available, r.title, r.entry), (needs, true, catalog.byKey(k)!.name, null), reason: k);
      expect(lib.needsGame(k), isTrue, reason: k);
      expect(lib.freeToGet(k), isFalse, reason: '$k: G25a not free');
      expect(lib.freeClients, isNot(contains(catalog.byKey(k)!.name)), reason: '$k: no " free" mark (05 L29)');
    }
    expect(lib.needsGame('xonotic'), isFalse, reason: 'a free game is not flagged as needing the bought game');
    expect(availableRow(lib, 'xonotic')!.version, '');
    final titles = [for (final r in gameRows(lib).available) r.title];
    expect(titles, [...titles]..sort(compareGameNames), reason: 'one order for free games and games that need their files');
    expect(titles.where((x) => x == 'Quake Live' || x == 'Quake 2'), hasLength(2));
    // a game without a download client is not under AVAILABLE GAMES
    expect(availableRow(lib, 'stalker'), isNull);
    expect(gameMenu(availableRow(lib, 'quakelive')!), <String>['Download...', GameAct.findServers]);
  });

  test('08 G0c: every game of a client file with available: no is under AVAILABLE GAMES while no entry serves it, under MY GAMES when one does', () {
    final keys = notFreeGames(library());
    expect(
      keys,
      <String>{
        'counterstrike16',
        'crysis',
        'doom3',
        'eliteforce',
        'halflife_xash3d',
        'jediacademy',
        'jediknight2',
        'moh_allied',
        'multitheftauto',
        'openrct2',
        'quake2',
        'quake3',
        'quakelive',
        'rtcw',
        'samp',
        'serioussam',
      },
      reason: 'the shipped client files with available: no',
    );
    for (final k in keys) {
      final m = library().clientsOf(k).firstWhere((c) => c.steamApp == 0);
      final lib = library(entries: <LibraryEntry>[
        LibraryEntry(id: '0a0a0a0a-0000-4000-8000-00000000000a')
          ..title = catalog.byKey(k)!.name
          ..gameKey = k
          ..path = '/games/$k'
          ..exePath = '/games/$k/${m.exe}'
          ..clientName = m.name,
      ]);
      expect(availableRow(lib, k), isNull, reason: '$k: an entry serves it');
      expect(gameRows(lib).mine.where((r) => r.gameKey == k), hasLength(1), reason: k);
      expect(lib.needsGame(k), isTrue, reason: '$k: the game still needs its files; only the list follows the entries');
    }
  });

  test('08 G3b G24d: Quake Live on Steam stays under MY GAMES with Install Client...; gone, Quake Live is available without a note', () {
    final ql = LibraryEntry(id: '0f0f0f0f-0000-4000-8000-00000000000f')
      ..title = 'Quake Live'
      ..gameKey = 'quakelive'
      ..steamAppId = 282440;
    final lib = library(entries: <LibraryEntry>[ql]);
    final row = gameRows(lib).mine.singleWhere((r) => r.gameKey == 'quakelive');
    expect(gameMenu(row), contains(GameAct.install));
    expect(availableRow(lib, 'quakelive'), isNull);
    expect(lib.removeEntry(ql.id), isTrue);
    expect(availableRow(lib, 'quakelive')?.version, needs);
  });

  test('Linux manifests expose all shipped Proton/Wine and native games under AVAILABLE GAMES', () {
    final fs = MemLibFs();
    final lib = AppLibrary(
      catalog,
      Library(fs, '/user'),
      clients: loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'linux'),
      fs: fs,
      transport: NeverDl(),
    );
    expect(
      notFreeGames(lib),
      <String>{
        'counterstrike16',
        'crysis',
        'doom3',
        'eliteforce',
        'halflife_xash3d',
        'jediacademy',
        'jediknight2',
        'moh_allied',
        'multitheftauto',
        'openrct2',
        'quake2',
        'quake3',
        'quakelive',
        'rtcw',
        'samp',
        'serioussam',
      },
    );
    for (final k in const <String>[
      'jediknight2',
      'quake2',
      'crysis',
      'openttd',
      'smokinguns',
      'redeclipse',
      'samp',
      'doom',
      'ut99',
      'ut2004',
      'unreal',
      'assaultcube',
      'sauerbraten',
      'multitheftauto',
    ]) {
      expect(availableRow(lib, k), isNotNull, reason: 'Linux AVAILABLE GAMES must include $k');
    }
  });

  for (final skin in everySkin) {
    testWidgets('08 G0c G0a $skin: Quake Live and Quake 2 show under AVAILABLE GAMES without a note (G0h); a double click and Download... open the install window of the client with its notes', (t) async {
      final lib = library();
      final s = await pumpShell(t, skin, library: lib);
      final asked = Lang.debugAsked = <String>[];
      addTearDown(() => Lang.debugAsked = null);
      await openGames(t, skin);
      await bringRow(t, lib, 'Quake 2');
      expect(gameRowShown(t, lib, 'Quake 2'), isTrue, reason: '$skin: Quake 2 under AVAILABLE GAMES');
      await bringRow(t, lib, 'Quake Live');
      expect(gameRowShown(t, lib, 'Quake Live'), isTrue, reason: '$skin: Quake Live under AVAILABLE GAMES');
      expect(asked, isNot(contains('needs the game')), reason: '$skin: no remark in the version column (G0h)');

      // a double click on Quake Live: the install window of ioquakezero, its notes say what it needs
      asked.clear();
      final at = gameRowAt(t, lib, 'Quake Live');
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(at);
      await step(t);
      expect(key('dialog:official'), findsOneWidget, reason: '$skin: the install window of ioquakezero');
      expect(asked.where((x) => x.contains('Needs Quake Live on Steam')), isNotEmpty, reason: '$skin: the window says what the client needs');
      await t.tap(key('dialog-button:Cancel'));
      await step(t);
      expect(key('dialog:official'), findsNothing);

      // Download... of Quake 2: the install window of its clients, the note on pak0.pak
      asked.clear();
      await bringRow(t, lib, 'Quake 2');
      await gameMenuTap(t, lib, 'Quake 2', 'Download...');
      expect(key('dialog:official'), findsOneWidget, reason: '$skin: the install window of Quake 2');
      expect(asked.where((x) => x.contains('pak0.pak')), isNotEmpty, reason: '$skin: the window says which file the client needs');
      await t.tap(key('dialog-button:Cancel'));
      await step(t);
      expect(lib.lib.entries, isEmpty, reason: 'nothing installed before Install');
      expect(s.launcher.started, isEmpty);
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }
}
