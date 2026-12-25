import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _NeverDl implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) =>
      Completer<DownloadResponse?>().future;
}

AppLibrary _makeAppLibrary(MemLibFs fs, {String userDir = '/user'}) {
  final lib = Library(fs, userDir)..load();
  return AppLibrary(catalog, lib, fs: fs, transport: _NeverDl());
}

void main() {
  const hlDir = r'C:\Games\SIERRA (HALF LIFE 1016)';
  const hlExe = '$hlDir\\hl.exe';

  void seedHlInstall(MemLibFs fs) {
    fs.put(hlExe, utf8.encode('MZ'));
    fs.put('$hlDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'));
  }

  test('syncInstalledMods discovers a newly dropped GoldSrc mod folder', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    final app = _makeAppLibrary(fs);
    final hlDef = catalog.byKey('halflife_won')!;
    app.addExe(hlDef, hlExe);
    expect(app.lib.entries.length, 1);

    // Drop a valid cstrk50 mod folder after initial registration.
    fs.put(
      '$hlDir\\cstrk50\\liblist.gam',
      utf8.encode('game "Counter-Strike"\nversion "Beta 5.0"\n'),
    );

    final changesBefore = app.changed.value;
    final added = app.syncInstalledMods();
    expect(added, 1);
    expect(app.changed.value, changesBefore + 1);

    final modEntry = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50').single;
    expect(app.lib.shownTitle(modEntry), 'Counter-Strike Beta 5.0');
    expect(modEntry.launchOptions, contains('-game cstrk50'));
    expect(modEntry.manual, isTrue);

    // A second sync is a no-op and does not create duplicates.
    expect(app.syncInstalledMods(), 0);
    expect(app.lib.entries.length, 2);
  });

  test('removing a mod via removeEntry persists dismissal and prevents startup resurrection', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    fs.put(
      '$hlDir\\cstrk50\\liblist.gam',
      utf8.encode('game "Counter-Strike"\nversion "Beta 5.0"\n'),
    );
    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_won')!, hlExe);
    final modEntry = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50').single;

    expect(app.removeEntry(modEntry.id), isTrue);
    expect(app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50'), isEmpty);

    // In-memory startup sync does not resurrect the dismissed mod.
    expect(app.syncInstalledMods(respectDismissed: true), 0);
    expect(app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50'), isEmpty);

    // Reloading a fresh AppLibrary from the same userDir still respects the persisted dismissal.
    final reloaded = _makeAppLibrary(fs);
    expect(reloaded.syncInstalledMods(respectDismissed: true), 0);
    expect(reloaded.lib.entries.where((e) => reloaded.lib.modOf(e).toLowerCase() == 'cstrk50'), isEmpty);
  });

  test('addExe on an already-registered executable clears dismissal and rediscovers mods', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    fs.put(
      '$hlDir\\cstrk50\\liblist.gam',
      utf8.encode('game "Counter-Strike"\nversion "Beta 5.0"\n'),
    );
    final app = _makeAppLibrary(fs);
    final hlDef = catalog.byKey('halflife_won')!;
    app.addExe(hlDef, hlExe);

    final modEntry = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50').single;
    expect(app.removeEntry(modEntry.id), isTrue);
    expect(app.syncInstalledMods(respectDismissed: true), 0);

    // Re-adding the existing hl.exe via Add a game rediscovers the mod.
    final res = app.addExe(hlDef, hlExe);
    expect(res, isNotNull);
    final restored = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50');
    expect(restored.length, 1);
    expect(app.lib.shownTitle(restored.single), 'Counter-Strike Beta 5.0');
  });

  test('syncInstalledMods(respectDismissed: false) and findInstalled rediscover dismissed mods', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    fs.put(
      '$hlDir\\cstrk50\\liblist.gam',
      utf8.encode('game "Counter-Strike"\nversion "Beta 5.0"\n'),
    );
    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_won')!, hlExe);

    var modEntry = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50').single;
    expect(app.removeEntry(modEntry.id), isTrue);
    expect(app.syncInstalledMods(respectDismissed: true), 0);

    // Explicit sync with respectDismissed: false rediscovers it.
    expect(app.syncInstalledMods(respectDismissed: false), 1);
    modEntry = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50').single;

    // Dismiss again, then run Find installed games on a freshly loaded AppLibrary.
    expect(app.removeEntry(modEntry.id), isTrue);
    final reloaded = _makeAppLibrary(fs);
    expect(reloaded.syncInstalledMods(respectDismissed: true), 0);
    expect(reloaded.findInstalled(), 1);
    final restored = reloaded.lib.entries.where((e) => reloaded.lib.modOf(e).toLowerCase() == 'cstrk50');
    expect(restored.length, 1);
    expect(reloaded.lib.shownTitle(restored.single), 'Counter-Strike Beta 5.0');
  });

  test('folder without liblist.gam is skipped cleanly', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_won')!, hlExe);

    // Bare cstrike folder without liblist.gam must not be registered.
    fs.mkdirs('$hlDir\\cstrike');
    fs.put('$hlDir\\cstrike\\readme.txt', utf8.encode('no liblist here'));

    expect(app.syncInstalledMods(), 0);
    expect(app.syncInstalledMods(respectDismissed: false), 0);
    expect(app.lib.entries.length, 1);
  });

  test('Quake 3 mod discovery respects dismissal and rediscovers on findInstalled', () {
    const q3Dir = r'C:\Games\Quake3';
    const q3Exe = '$q3Dir\\quake3.exe';
    final fs = MemLibFs();
    fs.put(q3Exe, utf8.encode('MZ'));
    fs.put('$q3Dir\\baseq3\\pak0.pk3', utf8.encode('PK'));

    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('quake3')!, q3Exe);
    expect(app.lib.entries.length, 1);

    // Drop a valid OSP mod folder.
    fs.put('$q3Dir\\osp\\zz-osp-pak0.pk3', utf8.encode('PK'));
    expect(app.syncInstalledMods(), 1);

    final osp = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'osp').single;
    expect(osp.launchOptions, contains('+set fs_game osp'));

    // Dismissing skips it on startup sync, while findInstalled restores it.
    expect(app.removeEntry(osp.id), isTrue);
    expect(app.syncInstalledMods(respectDismissed: true), 0);
    expect(app.findInstalled(), 1);
    expect(app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'osp').length, 1);
  });

  test('UNC paths and incomplete entries are skipped during mod sync', () {
    const uncExe = r'\\fileserver\games\hl\hl.exe';
    final fs = MemLibFs();
    fs.put(uncExe, utf8.encode('MZ'));
    fs.put(r'\\fileserver\games\hl\cstrk50\liblist.gam', utf8.encode('game "Counter-Strike"\n'));
    seedHlInstall(fs);
    fs.put('$hlDir\\cstrk50\\liblist.gam', utf8.encode('game "Counter-Strike"\n'));

    final app = _makeAppLibrary(fs);
    app.lib.entries.addAll([
      LibraryEntry(id: '11111111-1111-4111-8111-000000000001')
        ..title = 'Half-Life (WON)'
        ..exePath = uncExe
        ..gameKey = 'halflife_won',
      LibraryEntry(id: '11111111-1111-4111-8111-000000000002')
        ..title = 'Half-Life (WON)'
        ..exePath = hlExe
        ..gameKey = 'halflife_won'
        ..incomplete = true,
    ]);

    expect(app.syncInstalledMods(respectDismissed: false), 0);
    expect(app.lib.entries.length, 2);
  });

  Uint8List encryptedClientBlob() {
    final b = Uint8List(128);
    b[0x3C] = 0x40;
    b[0x40] = 0x78;
    b[0x41] = 0x56;
    b[0x42] = 0x34;
    b[0x43] = 0x12;
    return b;
  }

  Uint8List plainPeDll() {
    final b = Uint8List(128);
    b[0] = 0x4D;
    b[1] = 0x5A;
    b[0x3C] = 0x40;
    b[0x40] = 0x50;
    b[0x41] = 0x45;
    return b;
  }

  test('syncInstalledMods on Xash3D inherits -rodir, detects CS 1.5 accurately, marks it incompatible, and filters it from join', () {
    const xashDir = r'C:\Games\HalfLifeXash3D';
    const xashExe = '$xashDir\\xash3d.exe';
    final fs = MemLibFs()
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put(
        '$xashDir\\cstrike\\liblist.gam',
        utf8.encode('game "Counter-Strike"\nversion "1.1"\ngamedll "podbot\\podbot.dll"\n'),
      )
      ..put(
        '$xashDir\\cstrike\\csold.gam',
        utf8.encode('game "Counter-Strike"\nversion "1.5"\nhlversion "1110"\ngamedll "dlls\\mp.dll"\n'),
      )
      ..put('$xashDir\\cstrike\\cl_dlls\\client.dll', encryptedClientBlob())
      ..put(
        '$xashDir\\cstrike13\\liblist.gam',
        utf8.encode('game "Counter-Strike"\nversion "1.3"\nhlversion "1108"\n'),
      )
      ..put('$xashDir\\cstrike13\\cl_dlls\\client.dll', plainPeDll());

    final app = _makeAppLibrary(fs);
    app.lib.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000010')
        ..title = 'Half-Life (Xash3D)'
        ..gameKey = 'halflife_xash3d'
        ..exePath = xashExe
        ..path = xashDir
        ..clientName = 'Xash3D FWGS'
        ..launchOptions = '-rodir "C:\\Games\\Half-Life Won" -nointro -console'
        ..manual = false,
    );

    final added = app.syncInstalledMods();
    expect(added, 2);

    final cs15 = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike').single;
    final cs13 = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike13').single;

    expect(cs15.title, 'Counter-Strike 1.5 (Xash3D)');
    expect(app.lib.shownTitle(cs15), 'Counter-Strike 1.5');
    expect(cs15.launchOptions, contains('-game cstrike'));
    expect(cs15.launchOptions, contains('-rodir "C:\\Games\\Half-Life Won"'));

    expect(cs13.title, 'Counter-Strike 1.3 (Xash3D)');
    expect(app.lib.shownTitle(cs13), 'Counter-Strike 1.3');
    expect(cs13.launchOptions, contains('-game cstrike13'));
    expect(cs13.launchOptions, contains('-rodir "C:\\Games\\Half-Life Won"'));

    // MY GAMES marks CS 1.5 incompatible and leaves CS 1.3 compatible.
    final rows = gameRows(app).mine;
    final cs15Row = rows.where((r) => r.id == cs15.id).single;
    final cs13Row = rows.where((r) => r.id == cs13.id).single;
    expect(cs15Row.incompatible, isTrue);
    expect(cs15Row.version, contains('(incompatible)'));
    expect(cs15Row.incompatReason, encryptedClientDllXash3dReason);
    expect(cs13Row.incompatible, isFalse);
    expect(cs13Row.version, isNot(contains('(incompatible)')));

    // Join entries carry incompatible CS 1.5 with its reason while default choices and executableVersionsFor exclude it.
    final cs15Join = app.joinEntries.firstWhere((e) => e.id == cs15.id);
    expect(cs15Join.incompatible, isTrue);
    expect(cs15Join.incompatReason, encryptedClientDllXash3dReason);
    final cs13Join = app.joinEntries.firstWhere((e) => e.id == cs13.id);
    expect(cs13Join.incompatible, isFalse);
    final choices = halfLifeClientChoices(app.joinEntries, catalog.byKey('halflife_xash3d')!, folder: 'cstrike');
    expect(choices.map((e) => e.id), isNot(contains(cs15.id)));
    expect(choices.map((e) => e.id), contains(cs13.id));
    final pickerChoices = halfLifeClientChoices(
      app.joinEntries,
      catalog.byKey('halflife_xash3d')!,
      folder: 'cstrike',
      includeIncompatible: true,
    );
    expect(pickerChoices.map((e) => e.id), contains(cs15.id));
    expect(pickerChoices.indexOf(cs13Join) < pickerChoices.indexOf(cs15Join), isTrue);
  });

  test('repairEntries self-heals stale non-manual Xash3D cstrike title from 1.6 to 1.5 without touching renamed or manual entries', () {
    const xashDir = r'C:\Games\HalfLifeXash3D';
    const xashExe = '$xashDir\\xash3d.exe';
    final fs = MemLibFs()
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.1"\ngamedll "podbot\\podbot.dll"\n'))
      ..put('$xashDir\\cstrike\\csold.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'))
      ..put('$xashDir\\cstrike\\cl_dlls\\client.dll', encryptedClientBlob());

    final app = _makeAppLibrary(fs);
    final stale = LibraryEntry(id: '11111111-1111-4111-8111-000000000021')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = xashExe
      ..launchOptions = '-game cstrike'
      ..manual = false;
    final manualEntry = LibraryEntry(id: '11111111-1111-4111-8111-000000000022')
      ..title = 'My Custom CS (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = xashExe
      ..launchOptions = '-game cstrike'
      ..manual = true;
    app.lib.entries.addAll([stale, manualEntry]);

    app.repairEntries();

    expect(stale.title, 'Counter-Strike 1.5 (Xash3D)');
    expect(manualEntry.title, 'My Custom CS (Xash3D)');
  });

  test('syncInstalledMods discovers mods and inherits -rodir for counterstrike16 running on Xash3D', () {
    const cs16Dir = r'C:\Games\CS16Client';
    const xashExe = '$cs16Dir\\xash3d.exe';
    final fs = MemLibFs()
      ..put(xashExe, plainPeDll())
      ..put('$cs16Dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
      ..put('$cs16Dir\\cstrike\\cl_dlls\\client_amd64.dll', plainPeDll())
      ..put('$cs16Dir\\cstrike13\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.3"\n'))
      ..put('$cs16Dir\\cstrike13\\cl_dlls\\client.dll', plainPeDll());

    final app = _makeAppLibrary(fs);
    app.lib.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000031')
        ..title = 'Counter-Strike 1.6 (CS16Client)'
        ..gameKey = 'counterstrike16'
        ..exePath = xashExe
        ..path = cs16Dir
        ..clientName = 'CS16Client (Xash3D)'
        ..launchOptions = '-game cstrike -rodir "C:\\Games\\Half-Life Won" -nointro -console',
    );

    final added = app.syncInstalledMods();
    expect(added, 1);
    final cs13 = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike13').single;
    expect(cs13.gameKey, 'halflife_xash3d');
    expect(cs13.title, 'Counter-Strike 1.3 (Xash3D)');
    expect(cs13.launchOptions, contains('-game cstrike13'));
    expect(cs13.launchOptions, contains('-rodir "C:\\Games\\Half-Life Won"'));
    // Existing cstrike mod is not duplicated.
    expect(app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike').length, 1);
  });

  test('AppLibrary.joinEntries caches derived list and invalidates on touched, removeEntry, and entriesGone', () {
    final fs = MemLibFs();
    seedHlInstall(fs);
    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_won')!, hlExe);

    final first = app.joinEntries;
    final second = app.joinEntries;
    expect(identical(first, second), isTrue);

    app.touched();
    final afterTouch = app.joinEntries;
    expect(identical(first, afterTouch), isFalse);

    final id = app.lib.entries.single.id;
    expect(app.removeEntry(id), isTrue);
    expect(app.joinEntries, isEmpty);
  });

  test('removing a mod preserves other dismissed mods while removing the last entry for an exe clears its dismissed_mods only', () {
    const xashDir = r'C:\Games\HalfLifeXash3D';
    const xashExe = '$xashDir\\xash3d.exe';
    final fs = MemLibFs()
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put('$xashDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'))
      ..put('$xashDir\\cstrike13\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.3"\n'));
    seedHlInstall(fs);
    fs.put('$hlDir\\cstrk50\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "Beta 5.0"\n'));

    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_xash3d')!, xashExe);
    app.addExe(catalog.byKey('halflife_won')!, hlExe);

    final cs15 = app.lib.entries.where((e) => pnorm(e.exePath) == pnorm(xashExe) && app.lib.modOf(e).toLowerCase() == 'cstrike').single;
    final cs13 = app.lib.entries.where((e) => pnorm(e.exePath) == pnorm(xashExe) && app.lib.modOf(e).toLowerCase() == 'cstrike13').single;
    final xashBase = app.lib.entries.where((e) => pnorm(e.exePath) == pnorm(xashExe) && app.lib.modOf(e).isEmpty).single;
    final cstrk50 = app.lib.entries.where((e) => pnorm(e.exePath) == pnorm(hlExe) && app.lib.modOf(e).toLowerCase() == 'cstrk50').single;

    // Removing one mod records it in dismissed_mods.json and keeps it hidden.
    expect(app.removeEntry(cs15.id), isTrue);
    expect(app.removeEntry(cstrk50.id), isTrue);
    // Removing a second mod adds it without clearing the first dismissed mod.
    expect(app.removeEntry(cs13.id), isTrue);

    Map<String, dynamic> readDismissed() {
      final raw = fs.read('/user/dismissed_mods.json', max: 65536);
      expect(raw, isNotNull);
      return jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
    }

    final beforeBaseRemove = readDismissed();
    expect(beforeBaseRemove[pnorm(xashExe)], <String>['cstrike', 'cstrike13']);
    expect(beforeBaseRemove[pnorm(hlExe)], <String>['cstrk50']);
    expect(app.syncInstalledMods(respectDismissed: true), 0);

    // Removing the base xash3d.exe entry leaves no entries for xash3d.exe, clearing its dismissed mods
    // while keeping hl.exe's dismissed mods intact.
    expect(app.removeEntry(xashBase.id), isTrue);
    final afterBaseRemove = readDismissed();
    expect(afterBaseRemove.containsKey(pnorm(xashExe)), isFalse);
    expect(afterBaseRemove[pnorm(hlExe)], <String>['cstrk50']);

    // Re-adding xash3d.exe as a fresh base entry (without running addExe mod scan) and syncing discovers cstrike again.
    final reloaded = _makeAppLibrary(fs);
    reloaded.lib.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000041')
        ..title = 'Half-Life (Xash3D)'
        ..gameKey = 'halflife_xash3d'
        ..exePath = xashExe
        ..path = xashDir
        ..clientName = 'Xash3D FWGS',
    );
    expect(reloaded.syncInstalledMods(respectDismissed: true), 2);
    expect(reloaded.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike'), hasLength(1));
    expect(reloaded.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike13'), hasLength(1));
    expect(reloaded.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrk50'), isEmpty);
  });

  test('uninstalling a base game via entriesGone clears dismissed_mods so a fresh reinstall detects copied mods', () async {
    const xashDir = r'C:\Games\HalfLifeXash3D';
    const xashExe = '$xashDir\\xash3d.exe';
    final fs = MemLibFs()
      ..put('$xashDir\\$gameMarker', utf8.encode('halflife_xash3d'))
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put('$xashDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'));

    final app = _makeAppLibrary(fs);
    final base = LibraryEntry(id: '11111111-1111-4111-8111-000000000051')
      ..title = 'Half-Life (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = xashExe
      ..path = xashDir
      ..clientName = 'Xash3D FWGS'
      ..manual = false;
    app.lib.add(base);
    expect(app.syncInstalledMods(), 1);

    final cs15 = app.lib.entries.where((e) => app.lib.modOf(e).toLowerCase() == 'cstrike').single;
    expect(app.removeEntry(cs15.id), isTrue);
    expect(fs.exists('/user/dismissed_mods.json'), isTrue);
    expect(app.syncInstalledMods(respectDismissed: true), 0);

    // Uninstall Half-Life (Xash3D) using Uninstaller + entriesGone (same path as GamesFlows.uninstall).
    final before = [for (final x in app.lib.entries) x.id];
    final err = await Uninstaller(app.lib).uninstall(base.id);
    expect(err, isNull);
    final left = {for (final x in app.lib.entries) x.id};
    app.entriesGone([for (final id in before) if (!left.contains(id)) id]);

    expect(fs.exists('/user/dismissed_mods.json'), isFalse);

    // Freshly reinstall Half-Life (Xash3D) into the same folder, then manually copy CS 1.5 into cstrike.
    fs
      ..put('$xashDir\\$gameMarker', utf8.encode('halflife_xash3d'))
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'));
    final freshBase = LibraryEntry(id: '11111111-1111-4111-8111-000000000052')
      ..title = 'Half-Life (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = xashExe
      ..path = xashDir
      ..clientName = 'Xash3D FWGS'
      ..manual = false;
    app.lib.add(freshBase);
    fs.put('$xashDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'));

    final reloaded = _makeAppLibrary(fs);
    expect(reloaded.syncInstalledMods(respectDismissed: true), 1);
    final restored = reloaded.lib.entries.where((e) => reloaded.lib.modOf(e).toLowerCase() == 'cstrike');
    expect(restored, hasLength(1));
  });

  test('freshly adding or installing a base exe clears pre-existing stale dismissed_mods from disk', () {
    const xashDir = r'C:\Games\HalfLifeXash3D';
    const xashExe = '$xashDir\\xash3d.exe';
    final fs = MemLibFs()
      ..put(xashExe, plainPeDll())
      ..put('$xashDir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put(
        '/user/dismissed_mods.json',
        utf8.encode(jsonEncode(<String, List<String>>{pnorm(xashExe): <String>['cstrike']})),
      );

    // Adding the base exe manually clears stale dismissed_mods for that exe even when cstrike is copied later.
    final app = _makeAppLibrary(fs);
    app.addExe(catalog.byKey('halflife_xash3d')!, xashExe);
    expect(fs.exists('/user/dismissed_mods.json'), isFalse);

    fs.put('$xashDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'));
    final reloaded = _makeAppLibrary(fs);
    expect(reloaded.syncInstalledMods(respectDismissed: true), 1);
    expect(reloaded.lib.entries.where((e) => reloaded.lib.modOf(e).toLowerCase() == 'cstrike'), hasLength(1));

    // Also verify clearDismissedModsForExe (called by fresh GamesFlows.install) clears stale entries in memory and on disk.
    fs.put(
      '/user/dismissed_mods.json',
      utf8.encode(jsonEncode(<String, List<String>>{pnorm(xashExe): <String>['cstrike']})),
    );
    final fresh = _makeAppLibrary(fs);
    fresh.clearDismissedModsForExe(xashExe);
    expect(fs.exists('/user/dismissed_mods.json'), isFalse);
  });

  test('retail cstrike.exe gets Counter-Strike retail title in addExe and repairEntries without touching custom or renamed titles', () {
    const dirDe = r'C:\Games\Counter-Strike Retail German';
    const exeDe = '$dirDe\\cstrike.exe';
    const dirCustom = r'C:\Games\cs-retail-custom';
    const exeCustom = '$dirCustom\\cstrike.exe';
    const dirRenamed = r'C:\Games\cs-retail-renamed';
    const exeRenamed = '$dirRenamed\\cstrike.exe';

    final fs = MemLibFs()
      ..put(exeDe, plainPeDll())
      ..put('$dirDe\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'))
      ..put('$dirDe\\cstrike\\cl_dlls\\client.dll', encryptedClientBlob())
      ..put(exeCustom, plainPeDll())
      ..put(exeRenamed, plainPeDll());

    final wonDef = catalog.byKey('halflife_won')!;
    final app = _makeAppLibrary(fs);

    // Manually adding cstrike.exe with default or empty title resolves to Counter-Strike retail.
    app.addExe(wonDef, exeDe);
    final addedDe = app.lib.entries.firstWhere((e) => pnorm(e.exePath) == pnorm(exeDe));
    expect(addedDe.title, 'Counter-Strike 1.5 retail (WON)');
    expect(app.lib.shownTitle(addedDe), 'Counter-Strike 1.5');

    // Manually adding cstrike.exe with an explicit custom title preserves it.
    app.addExe(wonDef, exeCustom, title: 'My Retail CS');
    final addedCustom = app.lib.entries.firstWhere((e) => pnorm(e.exePath) == pnorm(exeCustom));
    expect(addedCustom.title, 'My Retail CS');

    // Existing non-renamed cstrike.exe entries titled Half-Life (WON) migrate in repairEntries,
    // while user-renamed entries keep their alias.
    final stale = LibraryEntry(id: '11111111-1111-4111-8111-000000000091')
      ..title = 'Half-Life (WON)'
      ..gameKey = 'halflife_won'
      ..exePath = r'C:\Games\cs-retail-1.0.0.5\cstrike.exe'
      ..manual = true;
    final renamed = LibraryEntry(id: '11111111-1111-4111-8111-000000000092')
      ..title = 'Half-Life (WON)'
      ..gameKey = 'halflife_won'
      ..exePath = exeRenamed
      ..manual = true;
    app.lib.entries.addAll([stale, renamed]);
    app.lib.aliases[renamed.id] = 'German CS Box';

    app.repairEntries();

    expect(stale.title, 'Counter-Strike 1.5 retail (WON)');
    expect(renamed.title, 'Half-Life (WON)');
    expect(app.lib.shownTitle(renamed), 'German CS Box');
    expect(addedCustom.title, 'My Retail CS');
  });

  test('repairEntries migrates Ricochet 1 and bare Team Fortress Classic without touching manual or renamed entries', () {
    const dir1110 = r'C:\Games\HL1110';
    const exe1110 = '$dir1110\\hl.exe';
    const dir1016 = r'C:\Games\HL1016';
    const exe1016 = '$dir1016\\hl.exe';
    const dirSteam = r'C:\Steam\Half-Life';
    const exeSteam = '$dirSteam\\hl.exe';

    final fs = MemLibFs()
      ..put(exe1110, plainPeDll())
      ..put('$dir1110\\ricochet\\liblist.gam', utf8.encode('game "Ricochet"\nversion "1"\n'))
      ..put('$dir1110\\tfc\\liblist.gam', utf8.encode('game "Team Fortress"\nversion "1.5"\n'))
      ..put(exe1016, plainPeDll())
      ..put('$dir1016\\tfc\\liblist.gam', utf8.encode('game "Team Fortress"\nversion "1"\n'))
      ..put(exeSteam, plainPeDll())
      ..put('$dirSteam\\ricochet\\liblist.gam', utf8.encode('game "Ricochet"\nversion "1"\n'));

    final app = _makeAppLibrary(fs);
    final ricWon = LibraryEntry(id: '11111111-1111-4111-8111-000000000101')
      ..title = 'Ricochet 1 (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = exe1110
      ..launchOptions = '-game ricochet'
      ..manual = false;
    final ricSteam = LibraryEntry(id: '11111111-1111-4111-8111-000000000102')
      ..title = 'Ricochet 1 (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = exeSteam
      ..launchOptions = '-game ricochet'
      ..manual = false;
    final ricManual = LibraryEntry(id: '11111111-1111-4111-8111-000000000103')
      ..title = 'Ricochet 1 (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = exe1110
      ..launchOptions = '-game ricochet'
      ..manual = true;
    final tfc15 = LibraryEntry(id: '11111111-1111-4111-8111-000000000104')
      ..title = 'Team Fortress Classic (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = exe1110
      ..launchOptions = '-game tfc'
      ..manual = false;
    final tfc10 = LibraryEntry(id: '11111111-1111-4111-8111-000000000105')
      ..title = 'Team Fortress Classic (WON 1.0.1.6)'
      ..gameKey = 'halflife_won'
      ..exePath = exe1016
      ..launchOptions = '-game tfc'
      ..manual = false;
    final tfcRenamed = LibraryEntry(id: '11111111-1111-4111-8111-000000000106')
      ..title = 'Team Fortress Classic (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = exe1110
      ..launchOptions = '-game tfc'
      ..manual = false;
    app.lib.entries.addAll([ricWon, ricSteam, ricManual, tfc15, tfc10, tfcRenamed]);
    app.lib.aliases[tfcRenamed.id] = 'My TFC';

    app.repairEntries();

    expect(ricWon.title, 'Ricochet (WON 1.1.1.0)');
    expect(ricSteam.title, 'Ricochet (Steam)');
    expect(ricManual.title, 'Ricochet 1 (WON 1.1.1.0)');
    expect(tfc15.title, 'Team Fortress Classic 1.5 (WON 1.1.1.0)');
    expect(tfc10.title, 'Team Fortress Classic 1.0 (WON 1.0.1.6)');
    expect(tfcRenamed.title, 'Team Fortress Classic (WON 1.1.1.0)');
  });
}
