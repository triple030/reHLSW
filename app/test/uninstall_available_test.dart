// 08 G3b: after Uninstall or Remove from library a game with a free client is under AVAILABLE GAMES again, every game
// and every client, in the Games window of every look; an entry that goes takes its pictures and redist.skip (G57a).
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/install.dart' show uninstalls;
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'add_game_flow_test.dart' show World;
import 'journey_support_b.dart';
import 'support.dart';

final List<ClientManifest> shippedClients = loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows');

AppLibrary freshLibrary(MemLibFs fs) => AppLibrary(catalog, Library(fs, '/user'), clients: shippedClients, fs: fs);

/// The entry and the folder a finished install of [m] leaves (08 G3: the marker, the program, the client's facts).
LibraryEntry installed(MemLibFs fs, String id, String key, ClientManifest m, {String? dir}) {
  final d = catalog.byKey(key)!;
  final at = dir ?? '/games/${key}_${m.name.replaceAll(RegExp('[^A-Za-z0-9]'), '')}';
  final exe = pjoin(at, m.exe.isEmpty ? 'game.exe' : m.exe);
  fs
    ..put(pjoin(at, gameMarker), utf8.encode(key))
    ..put(exe, <int>[0x4D, 0x5A, 0, 0])
    ..put(pjoin(at, 'data/pak0.pk3'), <int>[1, 2, 3]);
  return LibraryEntry(id: id)
    ..title = d.name
    ..gameKey = key
    ..path = at
    ..exePath = exe
    ..clientName = m.name
    ..clientSource = m.source
    ..clientRelease = '1.0';
}

/// A program Find installed games added (08 G9): no marker, not by hand, no client.
LibraryEntry found(MemLibFs fs, String id, String key, String exe) {
  fs.put(exe, <int>[0x4D, 0x5A, 0, 0]);
  return LibraryEntry(id: id)
    ..title = catalog.byKey(key)!.name
    ..gameKey = key
    ..path = pdir(exe)
    ..exePath = exe;
}

Set<String> availableKeys(AppLibrary lib) => {for (final r in gameRows(lib).available) r.gameKey};
Set<String> mineKeys(AppLibrary lib) => {for (final r in gameRows(lib).mine) r.gameKey};

ClientManifest clientNamed(String key, String name) => clientsFor(shippedClients, key).firstWhere((m) => m.name == name);

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  test('08 G3b: every game with a free client is under AVAILABLE GAMES again after Uninstall of each of its clients and after Remove from library of a found program', () async {
    final free = [
      for (final d in catalog.games)
        if (isListedGame(d) && freshLibrary(MemLibFs()).freeToGet(d.key)) d,
    ];
    expect(free.map((d) => d.key), containsAll(<String>['q3rally', 'openarena', 'doom', 'urbanterror', 'smokinguns', 'quakeworld']));
    expect(free.map((d) => d.key), isNot(contains('quake3')), reason: 'Quake 3 Arena requires original pak0.pk3');
    expect(free.map((d) => d.key), isNot(contains('quakelive')), reason: 'G24d, G25a: Quake Live is not free');
    var cases = 0;
    for (final d in free) {
      for (final m in clientsFor(shippedClients, d.key).where((m) => m.steamApp == 0)) {
        final fs = MemLibFs();
        final lib = freshLibrary(fs);
        final start = availableKeys(lib);
        expect(start, contains(d.key));
        final e = installed(fs, '0c0c0c0c-0000-4000-8000-00000000000c', d.key, m);
        lib.lib.add(e);
        final served = lib.served(e);
        expect(availableKeys(lib).intersection(served), isEmpty, reason: '${d.key} ${m.name}: installed, not available');
        expect(mineKeys(lib), contains(d.key));
        expect(uninstalls(lib.lib, e), isTrue, reason: '${d.key} ${m.name}: a folder reHLSW made');
        expect(await Uninstaller(lib.lib).uninstall(e.id), isNull);
        expect(lib.lib.entries, isEmpty);
        expect(fs.dirExists(e.path), isFalse);
        expect(availableKeys(lib), start, reason: '${d.key} ${m.name}: after Uninstall the game is under AVAILABLE GAMES again');
        cases++;
      }
      // a program Find installed games added: Remove from library only (G2), the game is available again
      final fs = MemLibFs();
      final lib = freshLibrary(fs);
      final start = availableKeys(lib);
      final f = found(fs, '0d0d0d0d-0000-4000-8000-00000000000d', d.key, '/found/${d.key}/game.exe');
      lib.lib.add(f);
      expect(availableKeys(lib), isNot(contains(d.key)));
      expect(uninstalls(lib.lib, f), isFalse);
      expect(lib.removeEntry(f.id), isTrue);
      expect(fs.exists(f.exePath), isTrue, reason: 'G2: no file goes');
      expect(availableKeys(lib), start, reason: '${d.key}: after Remove from library the game is under AVAILABLE GAMES again');
      cases++;
    }
    expect(cases, greaterThan(40));
  });

  test('08 G3b: a game another entry still serves stays under MY GAMES; the last one gone, it is available; a mod in the folder goes with it', () async {
    final fs = MemLibFs();
    final lib = freshLibrary(fs);
    const a = '0a0a0a0a-0000-4000-8000-00000000000a', b = '0b0b0b0b-0000-4000-8000-00000000000b', ta = '0e0e0e0e-0000-4000-8000-00000000000e';
    final q3e = installed(fs, a, 'quake3', clientNamed('quake3', 'Quake3e'));
    final odfe = installed(fs, b, 'quake3', clientNamed('quake3', 'oDFe'));
    final mod = LibraryEntry(id: ta)
      ..title = 'Team Arena'
      ..gameKey = 'quake3'
      ..path = pjoin(q3e.path, 'missionpack')
      ..exePath = q3e.exePath
      ..launchOptions = '+set fs_game missionpack';
    lib.lib.entries.addAll(<LibraryEntry>[q3e, odfe, mod]);
    expect(await Uninstaller(lib.lib).uninstall(a), isNull);
    expect(<String>[for (final e in lib.lib.entries) e.id], <String>[b], reason: 'the mod inside the removed folder goes with it');
    expect((mineKeys(lib).contains('quake3'), availableKeys(lib).contains('quake3')), (true, false), reason: 'oDFe still plays Quake 3');
    expect(await Uninstaller(lib.lib).uninstall(b), isNull);
    expect((mineKeys(lib).contains('quake3'), availableKeys(lib).contains('quake3')), (false, true));

    // Odamex serves Doom, Doom II and Odamex (07 J13): all of them come back together
    final doomStart = availableKeys(freshLibrary(MemLibFs()));
    final od = installed(fs, a, 'doom', clientNamed('doom', 'Odamex'));
    lib.lib.add(od);
    expect(availableKeys(lib).intersection(<String>{'doom', 'doom2'}), isEmpty);
    expect(await Uninstaller(lib.lib).uninstall(a), isNull);
    expect(availableKeys(lib), doomStart);
  });

  test('08 G3b G24d G25a G0c: ioquakezero uninstalled: Quake Live on Steam stays under MY GAMES with Install Client...; without it Quake Live is under AVAILABLE GAMES as needing the game', () async {
    final fs = MemLibFs();
    final lib = freshLibrary(fs);
    const steam = '0f0f0f0f-0000-4000-8000-00000000000f', zero = '0a0a0a0a-0000-4000-8000-00000000000a';
    final ql = LibraryEntry(id: steam)
      ..title = 'Quake Live'
      ..gameKey = 'quakelive'
      ..steamAppId = 282440;
    final io = installed(fs, zero, 'quakelive', clientNamed('quakelive', 'ioquakezero'));
    lib.lib.entries.addAll(<LibraryEntry>[ql, io]);
    expect(await Uninstaller(lib.lib).uninstall(zero), isNull);
    final rows = gameRows(lib);
    final row = rows.mine.singleWhere((r) => r.gameKey == 'quakelive');
    expect(row.id, steam);
    expect(gameMenu(row), contains('Install Client...'));
    expect(lib.clientsOf('quakelive').map((m) => m.name), contains('ioquakezero'));
    expect(availableKeys(lib), isNot(contains('quakelive')));
    // no Steam entry: the client file says available: no, so Quake Live is available without a note (G0c, G0h)
    lib.lib.entries.clear();
    lib.lib.add(installed(fs, zero, 'quakelive', clientNamed('quakelive', 'ioquakezero')));
    expect(availableKeys(lib), isNot(contains('quakelive')));
    expect(await Uninstaller(lib.lib).uninstall(zero), isNull);
    expect((mineKeys(lib).contains('quakelive'), availableKeys(lib).contains('quakelive')), (false, true));
    expect(gameRows(lib).available.singleWhere((r) => r.gameKey == 'quakelive').version, '');
  });

  for (final skin in <String>['reHLSW', '2003', 'Retro Dark']) {
    testWidgets('08 G3b G57a $skin: Uninstall and Remove from library in the Games window put the game under AVAILABLE GAMES at once; the entry leaves no picture or redist.skip', (t) async {
      const rally = '01010101-0000-4000-8000-000000000001', urt = '02020202-0000-4000-8000-000000000002', q3a = '03030303-0000-4000-8000-000000000003';
      final world = World();
      final rallyName = catalog.byKey('q3rally')!.name, urtName = catalog.byKey('urbanterror')!.name;
      final s = await pumpShell(
        t,
        skin,
        world: world,
        entries: <LibraryEntry>[
          installed(world.fs, rally, 'q3rally', clientNamed('q3rally', 'Q3Rally 0.9.1')),
          found(world.fs, urt, 'urbanterror', '/found/UrbanTerror43/Quake3-UrT.exe'),
          installed(world.fs, q3a, 'quake3', clientNamed('quake3', 'Quake3e')),
        ],
        before: (m) => m.settings
          ..set('redist.skip.$rally', 'vcredist')
          ..set('redist.skip.$urt', 'vcredist'),
      );
      for (final id in <String>[rally, urt]) {
        world.fs
          ..put('/user/icons/$id-32.png', <int>[1])
          ..put('/user/icons/$id-16.png', <int>[1]);
      }
      await openGames(t, skin);
      expect(availableKeys(s.w.lib).intersection(<String>{'q3rally', 'urbanterror', 'quake3'}), isEmpty);

      // Uninstall of a client reHLSW installed
      await t.tapAt(gameRowOf(t, s.w.lib, rally), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Remove from library'));
      await step(t);
      await t.tap(key('join-button:Uninstall'));
      await step(t);
      await pumpUntil(t, () => s.w.lib.lib.byId(rally) == null);
      expect(s.w.lib.lib.byId(rally), isNull);
      await t.tap(key('dialog-button:Close'));
      await step(t);
      expect(gameRows(s.w.lib).available.where((r) => r.gameKey == 'q3rally'), hasLength(1));
      expect(gameRowShown(t, s.w.lib, rallyName), isTrue, reason: '$skin: Q3Rally shows under AVAILABLE GAMES at once');
      expect(world.fs.exists('/user/icons/$rally-32.png') || world.fs.exists('/user/icons/$rally-16.png'), isFalse, reason: '$skin: G57a: the uninstalled entry takes its pictures');
      expect(s.m.settings.get('redist.skip.$rally'), '', reason: '$skin: G57a: the uninstalled entry takes redist.skip');

      // Remove from library of a found program: no file goes, the game is available again
      await t.tapAt(gameRowOf(t, s.w.lib, urt), buttons: kSecondaryButton);
      await step(t);
      await t.tap(key('games-menu:Remove from library'));
      await step(t);
      await t.tap(key('join-button:Remove'));
      await step(t);
      expect(s.w.lib.lib.byId(urt), isNull);
      expect(world.fs.exists('/found/UrbanTerror43/Quake3-UrT.exe'), isTrue);
      if (!gameRowShown(t, s.w.lib, urtName)) {
        for (final el in find.byType(Scrollable).evaluate()) {
          final st = (el as StatefulElement).state as ScrollableState;
          if (st.position.maxScrollExtent > 0) {
            st.position.jumpTo(st.position.maxScrollExtent);
          }
        }
        await t.pump();
      }
      expect(gameRowShown(t, s.w.lib, urtName), isTrue, reason: '$skin: Urban Terror shows under AVAILABLE GAMES at once');
      expect(gameRows(s.w.lib).available.where((r) => r.gameKey == 'urbanterror'), hasLength(1));
      expect((world.fs.exists('/user/icons/$urt-32.png'), s.m.settings.get('redist.skip.$urt')), (false, ''));

      // the other game stays mine
      expect(mineKeys(s.w.lib), <String>{'quake3'});
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }
}
