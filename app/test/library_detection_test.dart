import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart' show duplicateEntry;
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/launch.dart' show launchPlanOf;
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/io.dart' show DirCatalogFiles, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'install_test.dart' show FakeDl, makeZip, sha;

class _NeverDl implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) =>
      Completer<DownloadResponse?>().future;
}

void main() {
  final catalog = Catalog.build(DirCatalogFiles('../data'));
  final manifests = loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows');

  test('nested Quake 3 executable is resolved by addLost, repairEntries, and recoverInstalledExe', () {
    // 1. addLost finds C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe via nested findProgram.
    final fsLost = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\.rehlsw-game', utf8.encode('quake3'))
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libLost = Library(fsLost, '/user');
    final appLost = AppLibrary(catalog, libLost, clients: manifests, fs: fsLost, transport: _NeverDl());
    expect(appLost.addLost(r'C:\Games'), 1);
    final lostEntry = libLost.entries.single;
    expect(lostEntry.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(lostEntry.clientName, 'ioquake3');
    expect(lostEntry.path, r'C:\Games\Quake3Arena');

    // 2. repairEntries repairs an existing entry with empty exePath and empty clientName.
    final fsRepair = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libRepair = Library(fsRepair, '/user');
    final broken = LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Quake3Arena';
    libRepair.entries.add(broken);
    final appRepair = AppLibrary(catalog, libRepair, clients: manifests, fs: fsRepair, transport: _NeverDl());
    appRepair.repairEntries();
    expect(broken.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(broken.clientName, 'ioquake3');

    // 3. GamesFlows.recoverInstalledExe handles multi-client games when clientName is empty.
    final fsRecover = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libRecover = Library(fsRecover, '/user');
    final emptyEntry = LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Quake3Arena';
    libRecover.entries.add(emptyEntry);
    final appRecover = AppLibrary(catalog, libRecover, clients: manifests, fs: fsRecover, transport: _NeverDl());
    final flows = GamesFlows(appRecover, plat.Settings(), sys: GamesSys());
    expect(flows.manifestOfEntry(emptyEntry), isNull, reason: 'quake3 has multiple non-Steam clients');
    expect(flows.recoverInstalledExe(emptyEntry), isTrue);
    expect(emptyEntry.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(emptyEntry.clientName, 'ioquake3');
  });

  test('source-port clientName inference on addExe and repairEntries backfill, while stock quake3.exe shows 1.32', () {
    final fs = MemLibFs()
      ..put(r'C:\Games\Quake-3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36 win-x64'))
      ..put(r'C:\Games\Quake-3-Stock\quake3.exe', utf8.encode('MZ Q3 1.32 win-x86'))
      ..put(r'C:\Games\Legacy-Q3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36 win-x64'));
    final lib = Library(fs, '/user');
    final legacy = LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Legacy-Q3'
      ..exePath = r'C:\Games\Legacy-Q3\ioquake3.x86_64.exe'
      ..buildVersion = '1.36';
    lib.entries.add(legacy);

    final app = AppLibrary(catalog, lib, clients: manifests, fs: fs, transport: _NeverDl());
    final q3Def = catalog.byKey('quake3')!;

    // Backfill existing entry with empty clientName.
    app.repairEntries();
    expect(legacy.clientName, 'ioquake3');
    expect(lib.listRows().firstWhere((r) => r.entry.id == legacy.id).note, 'ioquake3');

    // Newly added ioquake3 binary gets ioquake3 clientName instead of showing 1.36, and colliding ioquake3 entries
    // disambiguate their displayed notes by folder name.
    final addedPort = app.addExe(q3Def, r'C:\Games\Quake-3\ioquake3.x86_64.exe')!;
    final portEntry = lib.byId(addedPort.id)!;
    expect(portEntry.clientName, 'ioquake3');
    expect(lib.listRows().firstWhere((r) => r.entry.id == portEntry.id).note, 'ioquake3 (Quake-3)');
    expect(lib.listRows().firstWhere((r) => r.entry.id == legacy.id).note, 'ioquake3 (Legacy-Q3)');

    // Stock quake3.exe leaves clientName empty and displays 1.32.
    final addedStock = app.addExe(q3Def, r'C:\Games\Quake-3-Stock\quake3.exe')!;
    final stockEntry = lib.byId(addedStock.id)!;
    expect(stockEntry.clientName, '');
    expect(stockEntry.buildVersion, '1.32');
    expect(lib.listRows().firstWhere((r) => r.entry.id == stockEntry.id).note, '1.32');
  });

  test('startup rescan adds newly installed Steam games while skipping user-removed entries', () async {
    String acf(int id, String name, String dir) =>
        '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"$name"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"$dir"\n}\n';
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steamapps\appmanifest_730.acf', utf8.encode(acf(730, 'Counter-Strike 2', 'Counter-Strike Global Offensive')))
      ..put(r'C:\Steam\steamapps\appmanifest_440.acf', utf8.encode(acf(440, 'Team Fortress 2', 'Team Fortress 2')))
      ..put(r'C:\Steam\steamapps\appmanifest_70.acf', utf8.encode(acf(70, 'Half-Life', 'Half-Life')))
      ..put(r'C:\Steam\steamapps\appmanifest_10.acf', utf8.encode(acf(10, 'Counter-Strike', 'Half-Life')))
      ..put(r'C:\Steam\steamapps\common\Half-Life\hl.exe', utf8.encode('MZ'))
      ..put(r'C:\Steam\steamapps\common\Half-Life\cstrike\liblist.gam', utf8.encode('game "Counter-Strike"'))
      ..put(r'C:\Games\Q3\Quake3.exe', utf8.encode('MZ Q3 1.32'));
    final reg = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam',
      r'HKEY_LOCAL_MACHINE\SOFTWARE\Id\Quake III Arena|INSTALLPATH': r'C:\Games\Q3',
    });

    // Initial discovery finds CS2, TF2, Half-Life (+ cstrike mod), and Quake 3.
    final lib1 = Library(fs, '/user')..load();
    final app1 = AppLibrary(catalog, lib1, registry: reg, fs: fs, transport: _NeverDl());
    expect(await app1.findInstalledAsync(), greaterThanOrEqualTo(4));
    expect(lib1.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib1.entries.where((e) => e.steamAppId == 440), hasLength(1));
    expect(lib1.entries.where((e) => e.gameKey == 'quake3'), hasLength(1));
    expect(lib1.entries.where((e) => e.gameKey == 'halflife_steam' && lib1.modOf(e) == 'cstrike'), hasLength(1));

    // User removes TF2, Quake 3, and the cstrike mod of Half-Life.
    final tf2Id = lib1.entries.singleWhere((e) => e.steamAppId == 440).id;
    final q3Id = lib1.entries.singleWhere((e) => e.gameKey == 'quake3').id;
    final csModId = lib1.entries.singleWhere((e) => e.gameKey == 'halflife_steam' && lib1.modOf(e) == 'cstrike').id;
    expect(app1.removeEntry(tf2Id), isTrue);
    expect(app1.removeEntry(q3Id), isTrue);
    expect(app1.removeEntry(csModId), isTrue);

    // User later installs Left 4 Dead 2 (app 550) on Steam and restarts the app.
    fs.put(r'C:\Steam\steamapps\appmanifest_550.acf', utf8.encode(acf(550, 'Left 4 Dead 2', 'Left 4 Dead 2')));
    final lib2 = Library(fs, '/user')..load();
    final app2 = AppLibrary(catalog, lib2, registry: reg, fs: fs, transport: _NeverDl());

    // Automatic startup rescan adds L4D2, skips removed TF2/Quake 3/cstrike, and creates no duplicates.
    expect(await app2.findInstalledAsync(respectDismissed: true), 1);
    expect(lib2.entries.where((e) => e.steamAppId == 550), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 440), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'quake3'), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'counterstrike16'), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'halflife_steam' && lib2.modOf(e) == 'cstrike'), isEmpty);

    // Running startup rescan again adds nothing.
    expect(await app2.findInstalledAsync(respectDismissed: true), 0);

    // Explicit manual "Find installed games" clears dismissals and restores TF2, Quake 3, and cstrike without duplicates.
    expect(await app2.findInstalledAsync(), greaterThanOrEqualTo(3));
    expect(lib2.entries.where((e) => e.steamAppId == 550), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 440), hasLength(1));
    expect(lib2.entries.where((e) => e.gameKey == 'quake3'), hasLength(1));
    expect(lib2.entries.where((e) => e.gameKey == 'halflife_steam' && lib2.modOf(e) == 'cstrike'), hasLength(1));
  });

  test('CS 1.6 Xash3D avoids duplicates across addExe, syncInstalledMods, repairEntries, exe recovery, and runInstall', () async {
    const dir = r'C:\Games\CounterStrike16';
    const exe = r'C:\Games\CounterStrike16\xash3d.exe';
    final fs = MemLibFs()
      ..put(exe, const <int>[0x4D, 0x5A, 0x90, 0x00])
      ..put('$dir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
      ..put('$dir\\cstrike\\cl_dlls\\client_amd64.dll', const <int>[0x4D, 0x5A, 0x00, 0x00]);

    // 1. Manually adding xash3d.exe with preset counterstrike16 produces one clean entry with Xash3D options.
    final libAdd = Library(fs, '/user-add');
    final appAdd = AppLibrary(catalog, libAdd, clients: manifests, fs: fs, transport: _NeverDl());
    appAdd.addExe(catalog.byKey('counterstrike16')!, exe);
    expect(libAdd.entries, hasLength(1));
    final added = libAdd.entries.single;
    expect(added.title, 'Counter-Strike 1.6');
    expect(added.gameKey, 'counterstrike16');
    expect(added.clientName, 'Xash3D FWGS');
    expect(added.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');
    expect(appAdd.syncInstalledMods(), 0);
    expect(libAdd.entries, hasLength(1));

    // GameOptions window sizing includes all 14 Xash3D checkboxes for CS 1.6 Xash3D.
    final csNoExe = LibraryEntry(id: '11111111-1111-4111-8111-000000000099')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = dir;
    expect(gameOptionsWindowSize(appAdd, added).height, greaterThan(gameOptionsWindowSize(appAdd, csNoExe).height));
    expect(oldOptionsHeight('2003', appAdd, added), greaterThan(oldOptionsHeight('2003', appAdd, csNoExe)));

    // 2. syncInstalledMods treats cstrike as covered even when a counterstrike16 Xash3D entry has empty launchOptions.
    final libEmptyOpts = Library(fs, '/user-empty');
    libEmptyOpts.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000001')
        ..title = 'Counter-Strike 1.6'
        ..gameKey = 'counterstrike16'
        ..path = dir
        ..exePath = exe
        ..clientName = 'Xash3D FWGS',
    );
    final appEmptyOpts = AppLibrary(catalog, libEmptyOpts, clients: manifests, fs: fs, transport: _NeverDl());
    expect(appEmptyOpts.syncInstalledMods(), 0);
    expect(libEmptyOpts.entries, hasLength(1));

    // 3. repairEntries normalizes CS16Client (Xash3D), clears stale Xash3D buildVersion, and deduplicates legacy pairs.
    final libRepair = Library(fs, '/user-repair');
    final legacyCs = LibraryEntry(id: '11111111-1111-4111-8111-000000000002')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = dir
      ..exePath = exe
      ..clientName = 'CS16Client (Xash3D)'
      ..buildVersion = '1.00';
    final dupMod = LibraryEntry(id: '11111111-1111-4111-8111-000000000003')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = dir
      ..exePath = exe
      ..launchOptions = '-game cstrike -nointro -console'
      ..clientName = 'CS16Client (Xash3D)'
      ..buildVersion = '1.00';
    libRepair.entries.addAll([legacyCs, dupMod]);
    final appRepair = AppLibrary(catalog, libRepair, clients: manifests, fs: fs, transport: _NeverDl());
    appRepair.repairEntries();
    expect(libRepair.entries, hasLength(1));
    final kept = libRepair.entries.single;
    expect(kept.id, legacyCs.id);
    expect(kept.gameKey, 'counterstrike16');
    expect(kept.clientName, 'Xash3D FWGS');
    expect(kept.buildVersion, '');
    expect(kept.launchOptions, '-game cstrike -nointro -console');

    // 4. addLost, repairEntries exe recovery, and recoverInstalledExe backfill launchOptions from manifest options.
    final fsLost = MemLibFs()
      ..put('$dir\\$gameMarker', utf8.encode('counterstrike16'))
      ..put(exe, const <int>[0x4D, 0x5A]);
    final libLost = Library(fsLost, '/user-lost');
    final appLost = AppLibrary(catalog, libLost, clients: manifests, fs: fsLost, transport: _NeverDl());
    expect(appLost.addLost(r'C:\Games'), 1);
    expect(libLost.entries.single.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');

    final libRec = Library(fsLost, '/user-rec');
    final recEntry = LibraryEntry(id: '11111111-1111-4111-8111-000000000004')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = dir;
    libRec.entries.add(recEntry);
    final appRec = AppLibrary(catalog, libRec, clients: manifests, fs: fsLost, transport: _NeverDl());
    final flows = GamesFlows(appRec, plat.Settings(), sys: GamesSys());
    expect(flows.recoverInstalledExe(recEntry), isTrue);
    expect(recEntry.exePath, exe);
    expect(recEntry.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');

    // 5. runInstall reuses an existing counterstrike16 Xash3D entry with -game cstrike instead of duplicating it.
    final xashZip = makeZip([
      ('xash3d.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
    ]);
    final ymlText = '''
game: counterstrike16
title: Counter-Strike 1.6
open-folder: yes
clients:
  - name: Xash3D FWGS
    game: counterstrike16
    exe: xash3d.exe
    options: -game cstrike -nointro -console +http_useragent Half-Life
    items:
      - name: Xash3D FWGS
        url: https://github.com/FWGS/xash3d-fwgs/releases/download/v1.0/xash3d.zip
        sha256: ${sha(xashZip)}
        required: yes
''';
    final installClients = parseManifests(ymlText, 'counterstrike16.yml', 'windows');
    final dl = FakeDl()..file('https://dl.example.test/xash3d.zip', xashZip);
    final fsInst = MemLibFs()..put('/games/cs16/xash3d.exe', const <int>[0x4D, 0x5A]);
    final libInst = Library(fsInst, '/user-inst');
    final existingCs = LibraryEntry(id: '11111111-1111-4111-8111-000000000005')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = '/games/cs16'
      ..exePath = '/games/cs16/xash3d.exe'
      ..clientName = 'Xash3D FWGS'
      ..launchOptions = '-game cstrike -nointro -console';
    libInst.entries.add(existingCs);
    var nextId = 10;
    final env = InstallEnv(
      fs: fsInst,
      library: libInst,
      downloader: Downloader(dl),
      resolve: (_) async => ReleaseAsset(
        url: 'https://dl.example.test/xash3d.zip',
        size: xashZip.length,
        sha256: sha(xashZip),
        release: 'v1.0',
        name: 'xash3d.zip',
      ),
      downloadDir: '/user-inst/downloads',
      inflate: lanInflate,
      newId: () => '11111111-1111-4111-8111-${(nextId++).toString().padLeft(12, '0')}',
    );
    final job = JobState();
    final res = await runInstall(InstallPlan(catalog.byKey('counterstrike16')!, installClients), '/games/cs16', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(res?.id, existingCs.id);
    expect(libInst.entries, hasLength(1));
    expect(existingCs.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');
  });

  test('repairEntries preserves duplicated CS 1.6 Xash3D copies and manual entries, and backfills manifest defaults', () {
    const dir = r'C:\Games\CounterStrike16';
    const exe = r'C:\Games\CounterStrike16\xash3d.exe';
    final fs = MemLibFs()..put(exe, const <int>[0x4D, 0x5A, 0x90, 0x00]);
    final lib = Library(fs, '/user-dup');
    final orig = LibraryEntry(id: '11111111-1111-4111-8111-000000000020')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = dir
      ..exePath = exe
      ..clientName = 'Xash3D FWGS'
      ..launchOptions = '-game cstrike -nointro -console +http_useragent Half-Life';
    lib.entries.add(orig);
    final copy = duplicateEntry(lib, orig, '11111111-1111-4111-8111-000000000021');
    expect(copy.title, 'Counter-Strike 1.6 (copy)');

    final manualMod = LibraryEntry(id: '11111111-1111-4111-8111-000000000022')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = dir
      ..exePath = exe
      ..launchOptions = '-game cstrike'
      ..manual = true;
    final iconMod = LibraryEntry(id: '11111111-1111-4111-8111-000000000023')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = dir
      ..exePath = exe
      ..launchOptions = '-game cstrike'
      ..iconFile = 'custom.png';
    final autoDupMod = LibraryEntry(id: '11111111-1111-4111-8111-000000000024')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = dir
      ..exePath = exe
      ..launchOptions = '-game cstrike -nointro -console';
    lib.entries.addAll([manualMod, iconMod, autoDupMod]);

    final app = AppLibrary(catalog, lib, clients: manifests, fs: fs, transport: _NeverDl());
    app.repairEntries();

    // Only the broken auto-generated halflife_xash3d -game cstrike duplicate is removed.
    expect(lib.byId(orig.id), isNotNull);
    expect(lib.byId(copy.id), isNotNull);
    expect(lib.byId(copy.id)!.title, 'Counter-Strike 1.6 (copy)');
    expect(lib.byId(manualMod.id), isNotNull);
    expect(lib.byId(iconMod.id), isNotNull);
    expect(lib.byId(autoDupMod.id), isNull);

    // When a legacy auto-generated duplicate is dropped and keep has empty launchOptions,
    // custom flags from the dropped entry are preserved.
    final libPreserve = Library(fs, '/user-preserve');
    final keepEmpty = LibraryEntry(id: '11111111-1111-4111-8111-000000000025')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = dir
      ..exePath = exe;
    final droppedWithFlags = LibraryEntry(id: '11111111-1111-4111-8111-000000000026')
      ..title = 'Counter-Strike 1.6 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = dir
      ..exePath = exe
      ..launchOptions = '-game cstrike -nointro -freq 144';
    libPreserve.entries.addAll([keepEmpty, droppedWithFlags]);
    AppLibrary(catalog, libPreserve, clients: manifests, fs: fs, transport: _NeverDl()).repairEntries();
    expect(libPreserve.entries, hasLength(1));
    expect(keepEmpty.launchOptions, '-game cstrike -nointro -freq 144');
  });

  test('syncInstalledMods does not mask cstrike when counterstrike16 explicitly runs another -game mod', () {
    const dir = r'C:\Games\CounterStrike16';
    const exe = r'C:\Games\CounterStrike16\xash3d.exe';
    final fs = MemLibFs()
      ..put(exe, const <int>[0x4D, 0x5A, 0x90, 0x00])
      ..put('$dir\\valve\\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
      ..put('$dir\\czero\\liblist.gam', utf8.encode('game "Condition Zero"\n'));
    final lib = Library(fs, '/user-mod');
    lib.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000030')
        ..title = 'Counter-Strike 1.6'
        ..gameKey = 'counterstrike16'
        ..path = dir
        ..exePath = exe
        ..launchOptions = '-game czero'
        ..clientName = 'Xash3D FWGS',
    );
    final app = AppLibrary(catalog, lib, clients: manifests, fs: fs, transport: _NeverDl());
    expect(app.syncInstalledMods(), 1);
    expect(lib.entries.any((e) => lib.modOf(e).toLowerCase() == 'cstrike'), isTrue);
  });

  test('runInstall prefers exact exe match over clientName-only reuse when another live exe exists', () async {
    final xashZip = makeZip([
      ('xash3d.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
    ]);
    final ymlText = '''
game: counterstrike16
title: Counter-Strike 1.6
open-folder: yes
clients:
  - name: Xash3D FWGS
    game: counterstrike16
    exe: xash3d.exe
    options: -game cstrike -nointro -console +http_useragent Half-Life
    items:
      - name: Xash3D FWGS
        url: https://github.com/FWGS/xash3d-fwgs/releases/download/v1.0/xash3d.zip
        sha256: ${sha(xashZip)}
        required: yes
''';
    final installClients = parseManifests(ymlText, 'counterstrike16.yml', 'windows');
    final dl = FakeDl()..file('https://dl.example.test/xash3d.zip', xashZip);
    final fsInst = MemLibFs()..put('/games/cs16/custom_wrapper.exe', const <int>[0x4D, 0x5A]);
    final libInst = Library(fsInst, '/user-inst2');
    final customLive = LibraryEntry(id: '11111111-1111-4111-8111-000000000040')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = '/games/cs16'
      ..exePath = '/games/cs16/custom_wrapper.exe'
      ..clientName = 'Xash3D FWGS'
      ..launchOptions = '-game cstrike';
    final emptyExe = LibraryEntry(id: '11111111-1111-4111-8111-000000000041')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..path = '/games/cs16'
      ..exePath = ''
      ..clientName = 'Xash3D FWGS'
      ..launchOptions = '-game cstrike';
    libInst.entries.addAll([customLive, emptyExe]);
    var nextId = 50;
    final env = InstallEnv(
      fs: fsInst,
      library: libInst,
      downloader: Downloader(dl),
      resolve: (_) async => ReleaseAsset(
        url: 'https://dl.example.test/xash3d.zip',
        size: xashZip.length,
        sha256: sha(xashZip),
        release: 'v1.0',
        name: 'xash3d.zip',
      ),
      downloadDir: '/user-inst2/downloads',
      inflate: lanInflate,
      newId: () => '11111111-1111-4111-8111-${(nextId++).toString().padLeft(12, '0')}',
    );
    final job = JobState();
    final res = await runInstall(InstallPlan(catalog.byKey('counterstrike16')!, installClients), '/games/cs16', env, job);
    expect(job.problem, isNull, reason: job.text);
    // Must reuse emptyExe rather than overwriting customLive which has a different live exe on disk.
    expect(res?.id, emptyExe.id);
    expect(customLive.exePath, '/games/cs16/custom_wrapper.exe');
    expect(emptyExe.exePath, '/games/cs16/xash3d.exe');
  });

  test('Project Zomboid Steam detection resolves ProjectZomboid64.exe on Windows, upgrades untouched stubs, and keeps Linux safe', () {
    const pzAcf = '"AppState"\n{\n\t"appid"\t\t"108600"\n\t"name"\t\t"Project Zomboid"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"ProjectZomboid"\n}\n';
    final reg = MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'});

    // 1. Fresh Windows install resolves ProjectZomboid64.exe with direct join (joinLauncher='') and Steam Launch.
    final fsWin = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steamapps\appmanifest_108600.acf', utf8.encode(pzAcf))
      ..put(r'C:\Steam\steamapps\common\ProjectZomboid\ProjectZomboid64.exe', const <int>[0x4D, 0x5A]);
    final libFresh = Library(fsWin, '/user-pz-fresh');
    final appFresh = AppLibrary(catalog, libFresh, registry: reg, fs: fsWin, transport: _NeverDl(), windows: true);
    expect(appFresh.findInstalled(), 1);
    final fresh = libFresh.entries.single;
    expect(fresh.gameKey, 'projectzomboid');
    expect(fresh.exePath, r'C:\Steam\steamapps\common\ProjectZomboid\ProjectZomboid64.exe');
    expect(fresh.steamAppId, 108600);
    expect(fresh.useSteam, isNull);
    expect(fresh.joinLauncher, '');
    expect(joinsUsingSteam(fresh), isFalse);
    expect(launchPlanOf(appFresh, fresh, windows: true).bySteam, isTrue);

    // 2. Existing untouched Steam stub upgrades in place (preserving ID) without inflating findInstalled() count.
    final libStub = Library(fsWin, '/user-pz-stub');
    const stubId = '11111111-1111-4111-8111-000000000108';
    libStub.entries.add(
      LibraryEntry(id: stubId)
        ..title = 'Project Zomboid'
        ..gameKey = 'projectzomboid'
        ..steamAppId = 108600,
    );
    final appStub = AppLibrary(catalog, libStub, registry: reg, fs: fsWin, transport: _NeverDl(), windows: true);
    expect(appStub.findInstalled(respectDismissed: true), 0);
    expect(libStub.entries, hasLength(1));
    expect(libStub.entries.single.id, stubId);
    expect(libStub.entries.single.exePath, r'C:\Steam\steamapps\common\ProjectZomboid\ProjectZomboid64.exe');
    expect(libStub.entries.single.useSteam, isNull);
    expect(libStub.entries.single.joinLauncher, '');
    expect(joinsUsingSteam(libStub.entries.single), isFalse);
    expect(launchPlanOf(appStub, libStub.entries.single, windows: true).bySteam, isTrue);

    // 3. Customized stub (explicit useSteam=true or launchOptions) is NOT overwritten.
    final libCustom = Library(fsWin, '/user-pz-custom');
    libCustom.entries.add(
      LibraryEntry(id: '11111111-1111-4111-8111-000000000109')
        ..title = 'Project Zomboid'
        ..gameKey = 'projectzomboid'
        ..steamAppId = 108600
        ..useSteam = true,
    );
    final appCustom = AppLibrary(catalog, libCustom, registry: reg, fs: fsWin, transport: _NeverDl(), windows: true);
    expect(appCustom.findInstalled(respectDismissed: true), 0);
    expect(libCustom.entries.single.exePath, isEmpty);
    expect(libCustom.entries.single.useSteam, isTrue);

    // 4. Linux install (even with a Proton ProjectZomboid64.exe present) stays on Steam stub and never binds .exe.
    final fsLin = MemLibFs()
      ..mkdirs('/home/u/.steam/steam/steamapps')
      ..put('/home/u/.steam/steam/steamapps/appmanifest_108600.acf', utf8.encode(pzAcf))
      ..put('/home/u/.steam/steam/steamapps/common/ProjectZomboid/ProjectZomboid64.exe', const <int>[0x4D, 0x5A])
      ..put('/home/u/.steam/steam/steamapps/common/ProjectZomboid/projectzomboid.sh', utf8.encode('#!/bin/sh\n'));
    final libLin = Library(fsLin, '/user-pz-lin');
    final appLin = AppLibrary(catalog, libLin, fs: fsLin, transport: _NeverDl(), windows: false, home: '/home/u');
    expect(appLin.findInstalled(), 1);
    expect(libLin.entries.single.gameKey, 'projectzomboid');
    expect(libLin.entries.single.exePath, isEmpty);
    expect(libLin.entries.single.steamAppId, 108600);
  });
}
