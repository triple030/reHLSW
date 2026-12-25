// 08 G4: lost list. Every folder of the install folder with the marker that no entry names is added again at start.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  final clients = loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows');

  test('08 G4: an installed client the list lost comes back with its program; others stay out', () {
    final fs = MemLibFs()
      ..put('/games/ETLegacy/$gameMarker', utf8.encode('wolfenstein_et\n'))
      ..put('/games/ETLegacy/etl.exe', <int>[1])
      ..put('/games/Plain/game.exe', <int>[1])
      ..put('/games/Unknown/$gameMarker', utf8.encode('nosuchgame'))
      ..put('/games/Hostile/$gameMarker', utf8.encode('../../x'))
      ..put('/games/Kept/$gameMarker', utf8.encode('quake3'));
    final lib = Library(fs, '/user')
      ..entries.add(LibraryEntry(id: 'k')
        ..title = 'Quake III Arena'
        ..gameKey = 'quake3'
        ..path = '/games/Kept');
    final app = AppLibrary(catalog, lib, fs: fs, clients: clients);
    expect(app.addLost('/games'), 1);
    final e = app.lib.entries.firstWhere((x) => x.path == '/games/ETLegacy');
    expect(e.gameKey, 'wolfenstein_et');
    expect(e.title, catalog.byKey('wolfenstein_et')!.name);
    expect(e.exePath, '/games/ETLegacy/etl.exe');
    expect(e.clientName, isNotEmpty);
    expect(app.lib.entries.length, 2);
    // saved: a new load has it
    expect((Library(fs, '/user')..load()).entries.map((x) => x.path), contains('/games/ETLegacy'));
    // once only
    expect(app.addLost('/games'), 0);
    expect(app.addLost('/nowhere'), 0);
  });

  test('addLost skips empty marker-only folders and repairEntries purges stale incomplete entries without an exe', () {
    final fs = MemLibFs()
      ..put('/games/EmptyQL/$gameMarker', utf8.encode('quakelive'))
      ..put('/games/GhostQL/$gameMarker', utf8.encode('quakelive'))
      ..put('/games/RealQ3/$gameMarker', utf8.encode('quake3'))
      ..put('/games/RealQ3/quake3.exe', <int>[0x4D, 0x5A]);
    final lib = Library(fs, '/user')
      ..entries.addAll([
        LibraryEntry(id: '00000000-0000-4000-8000-000000000001')
          ..title = 'Quake Live'
          ..gameKey = 'quakelive'
          ..path = '/games/GhostQL'
          ..exePath = '/games/GhostQL/bin/ioquakelive.x86_64.exe'
          ..incomplete = true,
        LibraryEntry(id: '00000000-0000-4000-8000-000000000002')
          ..title = 'Quake 3 Arena'
          ..gameKey = 'quake3'
          ..path = '/games/RealQ3'
          ..exePath = '/games/RealQ3/quake3.exe'
          ..incomplete = false,
      ]);
    final app = AppLibrary(catalog, lib, fs: fs, clients: clients);
    // addLost must ignore EmptyQL because it has only the marker file
    expect(app.addLost('/games'), 0);
    // repairEntries removes GhostQL (incomplete + missing exe) and deletes its empty marker folder
    app.repairEntries();
    expect(app.lib.entries.map((e) => e.gameKey), ['quake3']);
    expect(fs.dirExists('/games/GhostQL'), isFalse);
    // Still nothing resurrected by addLost after repair
    expect(app.addLost('/games'), 0);
  });

  test('08 G4: the install folder is the one of the last install, else the default', () {
    final s = plat.Settings();
    expect(installRootOf(s, windows: true), r'C:\Games');
    s.set('games.installRoot', r'D:\Play');
    expect(installRootOf(s, windows: true), r'D:\Play');
  });
}
