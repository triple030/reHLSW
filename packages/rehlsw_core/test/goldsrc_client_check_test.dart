import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

Uint8List _encryptedClientBlob() {
  final b = Uint8List(128);
  // Bytes 0x00..0x3B are 0x00; uint32 LE at 0x3C = 0x40; uint32 LE at 0x40 = 0x12345678.
  b[0x3C] = 0x40;
  b[0x40] = 0x78;
  b[0x41] = 0x56;
  b[0x42] = 0x34;
  b[0x43] = 0x12;
  return b;
}

Uint8List _plainPeDll() {
  final b = Uint8List(128);
  b[0] = 0x4D; // M
  b[1] = 0x5A; // Z
  b[0x3C] = 0x40;
  b[0x40] = 0x50; // P
  b[0x41] = 0x45; // E
  return b;
}

void main() {
  late Catalog catalog;
  late GameDef xash;
  late GameDef steam;
  late GameDef won;

  setUpAll(() {
    catalog = Catalog.build(DirCatalogFiles('../../data'));
    xash = catalog.byKey('halflife_xash3d')!;
    steam = catalog.byKey('halflife_steam')!;
    won = catalog.byKey('halflife_won')!;
  });

  group('isValveEncryptedClientDll', () {
    test('detects valid Valve 0x12345678 encrypted client blob header', () {
      expect(isValveEncryptedClientDll(_encryptedClientBlob()), isTrue);
      expect(isValveEncryptedClientDll(_encryptedClientBlob().sublist(0, 68)), isTrue);
    });

    test('rejects standard MZ PE DLLs, short buffers, and random/corrupted headers', () {
      expect(isValveEncryptedClientDll(_plainPeDll()), isFalse);

      // Even if 0x3C == 0x40 and 0x40 == 0x12345678, MZ header is not an encrypted blob.
      final mzMagic = _encryptedClientBlob()
        ..[0] = 0x4D
        ..[1] = 0x5A;
      expect(isValveEncryptedClientDll(mzMagic), isFalse);

      // Short buffers.
      expect(isValveEncryptedClientDll(const <int>[]), isFalse);
      expect(isValveEncryptedClientDll(const <int>[0, 0, 0, 0]), isFalse);
      expect(isValveEncryptedClientDll(_encryptedClientBlob().sublist(0, 67)), isFalse);

      // Wrong lfanew at 0x3C.
      final badLfanew = _encryptedClientBlob()..[0x3C] = 0x80;
      expect(isValveEncryptedClientDll(badLfanew), isFalse);

      // Wrong magic at 0x40.
      final badMagic = _encryptedClientBlob()..[0x40] = 0x79;
      expect(isValveEncryptedClientDll(badMagic), isFalse);
    });
  });

  group('goldModTitle and readLiblistTitle on cstrike', () {
    test('Xash3D cstrike with encrypted CS 1.5, PODBot liblist.gam (1.1), and csold.gam (1.5)', () {
      const dir = r'C:\Games\HalfLifeXash3D';
      final fs = MemLibFs()
        ..put('$dir\\xash3d.exe', _plainPeDll())
        ..put(
          '$dir\\cstrike\\liblist.gam',
          utf8.encode('game "Counter-Strike"\nversion "1.1"\nhlversion "1104"\ngamedll "podbot\\podbot.dll"\n'),
        )
        ..put(
          '$dir\\cstrike\\csold.gam',
          utf8.encode('game "Counter-Strike"\nversion "1.5"\nhlversion "1110"\nsecure "1"\ngamedll "dlls\\mp.dll"\n'),
        )
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());

      final finder = GameFinder(catalog, fs);
      expect(finder.readLiblistTitle('$dir\\cstrike\\liblist.gam'), 'Counter-Strike 1.5');
      expect(finder.goldModTitle('cstrike', xash, '', hlDir: dir), 'Counter-Strike 1.5 (Xash3D)');
    });

    test('Xash3D cstrike with encrypted CS 1.5 without csold.gam resolves via de_piranesi.wad or maps/de_piranesi.bsp', () {
      const dir = r'C:\Games\XashNoBackup';
      final fs = MemLibFs()
        ..put('$dir\\xash3d.exe', _plainPeDll())
        ..put(
          '$dir\\cstrike\\liblist.gam',
          utf8.encode('game "Counter-Strike"\nversion "1.1"\ngamedll "podbot\\podbot.dll"\n'),
        )
        ..put('$dir\\cstrike\\de_piranesi.wad', const <int>[1, 2, 3])
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());

      final finder = GameFinder(catalog, fs);
      expect(finder.goldModTitle('cstrike', xash, '', hlDir: dir), 'Counter-Strike 1.5 (Xash3D)');

      final fsBsp = MemLibFs()
        ..put('$dir\\xash3d.exe', _plainPeDll())
        ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
        ..put('$dir\\cstrike\\maps\\de_piranesi.bsp', const <int>[1, 2, 3])
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());
      expect(GameFinder(catalog, fsBsp).goldModTitle('cstrike', xash, '', hlDir: dir), 'Counter-Strike 1.5 (Xash3D)');
    });

    test('Xash3D cstrike with encrypted CS 1.4 resolves via liblist.gam or readme.txt', () {
      const dir = r'C:\Games\XashCS14';
      final fs = MemLibFs()
        ..put('$dir\\xash3d.exe', _plainPeDll())
        ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.4"\n'))
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());
      expect(GameFinder(catalog, fs).goldModTitle('cstrike', xash, '', hlDir: dir), 'Counter-Strike 1.4 (Xash3D)');

      final fsReadme = MemLibFs()
        ..put('$dir\\xash3d.exe', _plainPeDll())
        ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
        ..put('$dir\\cstrike\\readme.txt', utf8.encode('Counter-Strike Mod for Half-Life\nv1.4 Release Documentation\n'))
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());
      expect(GameFinder(catalog, fsReadme).goldModTitle('cstrike', xash, '', hlDir: dir), 'Counter-Strike 1.4 (Xash3D)');
    });

    test('Xash3D cstrike with unencrypted CS 1.3, 1.1, 1.0, and CS Beta resolves true version from liblist.gam', () {
      const dir = r'C:\Games\XashMods';
      for (final (ver, expected) in const <(String, String)>[
        ('1.3', 'Counter-Strike 1.3 (Xash3D)'),
        ('1.1', 'Counter-Strike 1.1 (Xash3D)'),
        ('1.0', 'Counter-Strike 1.0 (Xash3D)'),
        ('Beta 6.1', 'Counter-Strike Beta 6.1 (Xash3D)'),
        ('Beta 7.1', 'Counter-Strike Beta 7.1 (Xash3D)'),
      ]) {
        final fs = MemLibFs()
          ..put('$dir\\xash3d.exe', _plainPeDll())
          ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "$ver"\n'))
          ..put('$dir\\cstrike\\cl_dlls\\client.dll', _plainPeDll());
        expect(GameFinder(catalog, fs).goldModTitle('cstrike', xash, '', hlDir: dir), expected, reason: ver);
      }
    });

    test('Xash3D cstrike with CS16Client native DLL resolves to Counter-Strike 1.6 (Xash3D)', () {
      const dir = r'C:\Games\XashCS16';
      for (final libName in const <String>['client_amd64.dll', 'client_amd64.so', 'client.so']) {
        final fs = MemLibFs()
          ..put('$dir\\xash3d.exe', _plainPeDll())
          ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\n'))
          ..put('$dir\\cstrike\\cl_dlls\\$libName', _plainPeDll());
        expect(
          GameFinder(catalog, fs).goldModTitle('cstrike', xash, '', hlDir: dir),
          'Counter-Strike 1.6 (Xash3D)',
          reason: libName,
        );
      }
    });

    test('Steam Half-Life cstrike keeps CS 1.6 for stock install and detects encrypted CS 1.5 mod', () {
      const steamDir = r'C:\Steam\steamapps\common\Half-Life';
      final stockFs = MemLibFs()
        ..put('$steamDir\\hl.exe', _plainPeDll())
        ..put('$steamDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nhlversion "1111"\n'))
        ..put('$steamDir\\cstrike\\cl_dlls\\client.dll', _plainPeDll());
      expect(GameFinder(catalog, stockFs).goldModTitle('cstrike', steam, '', hlDir: steamDir), 'Counter-Strike 1.6 (Steam)');

      final cs15Fs = MemLibFs()
        ..put('$steamDir\\hl.exe', _plainPeDll())
        ..put('$steamDir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'))
        ..put('$steamDir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());
      expect(GameFinder(catalog, cs15Fs).goldModTitle('cstrike', steam, '', hlDir: steamDir), 'Counter-Strike 1.5 (Steam)');
    });
  });

  group('goldSrcModIncompatReason and join filtering', () {
    test('flags encrypted client.dll on Xash3D and Steam, allows WON 1.1.1.0 and unencrypted CS 1.3', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\Xash\xash3d.exe', _plainPeDll())
        ..put(r'C:\Games\Xash\cstrike\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\Xash\cstrike13\cl_dlls\client.dll', _plainPeDll())
        ..put(r'C:\Games\XashCS16\xash3d.exe', _plainPeDll())
        ..put(r'C:\Games\XashCS16\cstrike\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\XashCS16\cstrike\cl_dlls\client_amd64.dll', _plainPeDll())
        ..put(r'C:\Steam\steamapps\common\Half-Life\hl.exe', _plainPeDll())
        ..put(r'C:\Steam\steamapps\common\Half-Life\cstrike\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\WON\hl.exe', _plainPeDll())
        ..put(r'C:\Games\WON\cstrike\cl_dlls\client.dll', _encryptedClientBlob());

      expect(
        goldSrcModIncompat(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'cstrike'),
        GoldSrcModIncompat.encryptedClientDllXash3d,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'cstrike'),
        encryptedClientDllXash3dReason,
      );

      expect(
        goldSrcModIncompat(fs, gameKey: 'halflife_steam', exePath: r'C:\Steam\steamapps\common\Half-Life\hl.exe', modFolder: 'cstrike'),
        GoldSrcModIncompat.encryptedClientDllSteam,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_steam', exePath: r'C:\Steam\steamapps\common\Half-Life\hl.exe', modFolder: 'cstrike'),
        encryptedClientDllSteamReason,
      );

      // WON 1.1.1.0 natively loads Valve encrypted client blobs.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_won', exePath: r'C:\Games\WON\hl.exe', modFolder: 'cstrike'),
        isNull,
      );

      // Unencrypted CS 1.3 PE DLL on Xash3D is compatible.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'cstrike13'),
        isNull,
      );

      // Xash3D with native client_amd64.dll (CS16Client) is compatible.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\XashCS16\xash3d.exe', modFolder: 'cstrike'),
        isNull,
      );

      // UNC path is never probed.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'\\server\share\xash3d.exe', modFolder: 'cstrike'),
        isNull,
      );
    });

    test('libraryJoinEntries preserves incompatible reason while compatible-only filters exclude and picker includes them', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\Xash\xash3d.exe', _plainPeDll())
        ..put(r'C:\Games\Xash\cstrike\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\Xash\cstrike13\cl_dlls\client.dll', _plainPeDll())
        ..put(r'C:\Games\WON\hl.exe', _plainPeDll())
        ..put(r'C:\Games\WON\cstrike\cl_dlls\client.dll', _encryptedClientBlob());

      final lib = Library(fs, '/user')
        ..entries.addAll([
          LibraryEntry(id: '11111111-1111-4111-8111-000000000001')
            ..title = 'Counter-Strike 1.5 (Xash3D)'
            ..gameKey = 'halflife_xash3d'
            ..exePath = r'C:\Games\Xash\xash3d.exe'
            ..launchOptions = '-game cstrike',
          LibraryEntry(id: '11111111-1111-4111-8111-000000000002')
            ..title = 'Counter-Strike 1.3 (Xash3D)'
            ..gameKey = 'halflife_xash3d'
            ..exePath = r'C:\Games\Xash\xash3d.exe'
            ..launchOptions = '-game cstrike13',
          LibraryEntry(id: '11111111-1111-4111-8111-000000000003')
            ..title = 'Counter-Strike 1.5 (WON 1.1.1.0)'
            ..gameKey = 'halflife_won'
            ..exePath = r'C:\Games\WON\hl.exe'
            ..goldVersion = '1.1.1.0'
            ..launchOptions = '-game cstrike',
        ]);

      final joinEntries = libraryJoinEntries(lib);
      final badEntry = joinEntries.firstWhere((e) => e.id == '11111111-1111-4111-8111-000000000001');
      expect(badEntry.incompatible, isTrue);
      expect(badEntry.incompatReason, encryptedClientDllXash3dReason);
      expect(
        joinEntries.where((e) => !e.incompatible).map((e) => e.id),
        containsAll(['11111111-1111-4111-8111-000000000002', '11111111-1111-4111-8111-000000000003']),
      );

      // Direct JoinEntry with incompatible: true is rejected by default halfLifeClientChoices and entryCompatibleWithRehldsWon,
      // and placed at the bottom when includeIncompatible: true.
      const badXash = JoinEntry(
        id: 'bad-xash-cs15',
        title: 'Counter-Strike 1.5',
        exe: r'C:\Games\Xash\xash3d.exe',
        gameKey: 'halflife_xash3d',
        launchOptions: '-game cstrike',
        incompatReason: encryptedClientDllXash3dReason,
      );
      const goodWon = JoinEntry(
        id: 'good-won-cs15',
        title: 'Counter-Strike 1.5',
        exe: r'C:\Games\WON\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.1.1.0',
        launchOptions: '-game cstrike',
      );
      const rw = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']);
      expect(badXash.incompatible, isTrue);
      expect(entryCompatibleWithRehldsWon(catalog, badXash, rehldsWon: rw, serverProto: 46, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(catalog, goodWon, rehldsWon: rw, serverProto: 46, serverFolder: 'cstrike'), isTrue);

      final choices = halfLifeClientChoices(
        const [badXash, goodWon],
        won,
        folder: 'cstrike',
        catalog: catalog,
        rehldsWon: rw,
        serverProto: 46,
      );
      expect(choices.map((e) => e.id), ['good-won-cs15']);

      final pickerChoices = halfLifeClientChoices(
        const [badXash, goodWon],
        won,
        folder: 'cstrike',
        catalog: catalog,
        rehldsWon: rw,
        serverProto: 46,
        includeIncompatible: true,
      );
      expect(pickerChoices.map((e) => e.id), ['good-won-cs15', 'bad-xash-cs15']);
    });

    test('JoinFlow appends matching incompatible entries at picker bottom, auto-launches single compatible, and shows picker for 0-compatible + 1-incompatible', () async {
      const wonCs15 = JoinEntry(
        id: 'won-cs15',
        title: 'Counter-Strike 1.5',
        exe: r'C:\Games\WON\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.1.1.0',
        launchOptions: '-game cstrike',
      );
      const steamCs16 = JoinEntry(
        id: 'steam-cs16',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game cstrike',
      );
      const badXashCs15 = JoinEntry(
        id: 'xash-cs15',
        title: 'Counter-Strike 1.5',
        exe: r'C:\Games\Xash\xash3d.exe',
        gameKey: 'halflife_xash3d',
        launchOptions: '-game cstrike',
        incompatReason: encryptedClientDllXash3dReason,
      );
      const badXashDod = JoinEntry(
        id: 'xash-dod',
        title: 'Day of Defeat',
        exe: r'C:\Games\Xash\xash3d.exe',
        gameKey: 'halflife_xash3d',
        launchOptions: '-game dod',
        incompatReason: encryptedClientDllDodXash3dReason,
      );
      const cross4846 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']);

      // 1. Crossplay with 2 compatible + 1 matching incompatible + 1 unrelated incompatible:
      // picker shows [wonCs15, steamCs16, badXashCs15] (unrelated DoD omitted).
      final pickedRows = <List<JoinEntry?>>[];
      final launcher1 = _CapLauncher();
      final flow1 = JoinFlow(
        catalog: catalog,
        clock: FakeClock(),
        ui: _ScriptedUi(onChoose: (rows) {
          pickedRows.add(rows);
          return (rows.first!, false);
        }),
        launcher: launcher1,
        passwords: SavedPasswords(_MemStore()),
        settings: {},
        history: History(),
        log: JoinLog(),
        entries: const [wonCs15, steamCs16, badXashCs15, badXashDod],
      );
      final out1 = await flow1.connect(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 46, rehldsWon: cross4846),
        password: '',
        asked: true,
      );
      expect(out1.kind, 'started');
      expect(pickedRows.single.map((e) => e?.id).toList(), ['won-cs15', 'steam-cs16', 'xash-cs15']);

      // 2. 1 compatible + 1 matching incompatible: auto-launches the working install without popping picker.
      final pickedRows2 = <List<JoinEntry?>>[];
      final launcher2 = _CapLauncher();
      final flow2 = JoinFlow(
        catalog: catalog,
        clock: FakeClock(),
        ui: _ScriptedUi(onChoose: (rows) {
          pickedRows2.add(rows);
          return null;
        }),
        launcher: launcher2,
        passwords: SavedPasswords(_MemStore()),
        settings: {},
        history: History(),
        log: JoinLog(),
        entries: const [wonCs15, badXashCs15],
      );
      final out2 = await flow2.connect(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 46),
        password: '',
        asked: true,
      );
      expect(out2.kind, 'started');
      expect(pickedRows2, isEmpty);
      expect(launcher2.started.single.file, wonCs15.exe);

      // 3. 0 compatible + 1 matching incompatible: shows picker with the incompatible entry instead of 'missing',
      // and refuses to launch even if UI returns the incompatible entry.
      final pickedRows3 = <List<JoinEntry?>>[];
      final launcher3 = _CapLauncher();
      final flow3 = JoinFlow(
        catalog: catalog,
        clock: FakeClock(),
        ui: _ScriptedUi(onChoose: (rows) {
          pickedRows3.add(rows);
          return (rows.first!, false);
        }),
        launcher: launcher3,
        passwords: SavedPasswords(_MemStore()),
        settings: {},
        history: History(),
        log: JoinLog(),
        entries: const [badXashCs15, badXashDod],
      );
      final out3 = await flow3.connect(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 46),
        password: '',
        asked: true,
      );
      expect(out3.kind, 'cancel');
      expect(pickedRows3.single.map((e) => e?.id).toList(), ['xash-cs15']);
      expect(launcher3.started, isEmpty);
    });

    test('GameFinder.foundTitle names retail cstrike.exe as Counter-Strike retail even when goldVersion is empty', () {
      const dir = r'C:\Games\Counter-Strike Retail German';
      final fs = MemLibFs()
        ..put('$dir\\cstrike.exe', _plainPeDll())
        ..put('$dir\\cstrike\\liblist.gam', utf8.encode('game "Counter-Strike"\nversion "1.5"\n'))
        ..put('$dir\\cstrike\\cl_dlls\\client.dll', _encryptedClientBlob());
      final finder = GameFinder(catalog, fs);
      expect(finder.foundTitle(FoundGame(won, '$dir\\cstrike.exe')), 'Counter-Strike 1.5 retail (WON)');

      const dirBare = r'C:\Games\cs-retail-unknown';
      final fsBare = MemLibFs()..put('$dirBare\\cstrike.exe', _plainPeDll());
      expect(GameFinder(catalog, fsBare).foundTitle(FoundGame(won, '$dirBare\\cstrike.exe')), 'Counter-Strike 1.5 retail (WON)');
    });

    test('branches encrypted client.dll reason by mod folder and resolves default mod for cs_cz, dod_13, tfc', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\Xash\xash3d.exe', _plainPeDll())
        ..put(r'C:\Games\Xash\dod\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\Xash\dod_beta31\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Games\Xash\tfc\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Steam\steamapps\common\Half-Life\hl.exe', _plainPeDll())
        ..put(r'C:\Steam\steamapps\common\Half-Life\dod\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Steam\steamapps\common\Half-Life\czero\cl_dlls\client.dll', _encryptedClientBlob())
        ..put(r'C:\Steam\steamapps\common\Half-Life\tfc\cl_dlls\client.dll', _encryptedClientBlob());

      // Day of Defeat on Xash3D and Steam gets DoD-specific wording, never CS 1.5.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'dod'),
        encryptedClientDllDodXash3dReason,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'dod_beta31'),
        encryptedClientDllDodXash3dReason,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'dod_13', exePath: r'C:\Steam\steamapps\common\Half-Life\hl.exe', modFolder: ''),
        encryptedClientDllDodSteamReason,
      );

      // Other mods (tfc, czero) resolve default modFolder and use the neutral message without assuming CS 1.5.
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'halflife_xash3d', exePath: r'C:\Games\Xash\xash3d.exe', modFolder: 'tfc'),
        encryptedClientDllGenericXash3dReason,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'tfc', exePath: r'C:\Steam\steamapps\common\Half-Life\hl.exe', modFolder: ''),
        encryptedClientDllGenericSteamReason,
      );
      expect(
        goldSrcModIncompatReason(fs, gameKey: 'cs_cz', exePath: r'C:\Steam\steamapps\common\Half-Life\hl.exe', modFolder: ''),
        encryptedClientDllGenericSteamReason,
      );
      expect(encryptedClientDllDodXash3dReason, isNot(contains('Counter-Strike')));
      expect(encryptedClientDllGenericXash3dReason, isNot(contains('Counter-Strike')));
      expect(encryptedClientDllGenericSteamReason, isNot(contains('Counter-Strike')));
    });
  });

  test('08 G42c: a library of an installed Xash3D-FWGS that is gone is named, in its marked folder only', () {
    final pe = _plainPeDll();
    final fs = MemLibFs()
      ..put(r'C:\Games\HalfLifeXash3D\xash3d.exe', pe)
      ..put(r'C:\Games\HalfLifeXash3D\xash.dll', pe)
      ..put(r'C:\Games\HalfLifeXash3D\filesystem_stdio.dll', pe)
      ..put('C:\\Games\\HalfLifeXash3D\\$gameMarker', utf8.encode('halflife_xash3d'));
    const exe = r'C:\Games\HalfLifeXash3D\xash3d.exe';
    expect(xash3dMissingLibrary(fs, exe), isNull);

    fs.fileData.remove(fs.fileData.keys.firstWhere((k) => k.toLowerCase().endsWith('filesystem_stdio.dll')));
    expect(xash3dMissingLibrary(fs, exe), 'filesystem_stdio.dll');
    expect(
      missingLibraryReason('filesystem_stdio.dll', r'C:\Games\HalfLifeXash3D'),
      r'filesystem_stdio.dll is missing in C:\Games\HalfLifeXash3D. An antivirus program may have removed it. Use Install Client... to get it back.',
    );

    // a folder of the user's own (no marker), another game's marker, another program, a network path: never judged
    final own = MemLibFs()..put(r'D:\xash\xash3d.exe', pe);
    expect(xash3dMissingLibrary(own, r'D:\xash\xash3d.exe'), isNull);
    final other = MemLibFs()
      ..put(r'D:\q3\xash3d.exe', pe)
      ..put('D:\\q3\\$gameMarker', utf8.encode('quake3'));
    expect(xash3dMissingLibrary(other, r'D:\q3\xash3d.exe'), isNull);
    expect(xash3dMissingLibrary(fs, r'C:\Games\HalfLifeXash3D\hl.exe'), isNull);
    expect(xash3dMissingLibrary(fs, r'\\host\share\xash3d.exe'), isNull);
    expect(xash3dMissingLibrary(fs, ''), isNull);
    // the program itself gone: the start says so, not this check
    expect(xash3dMissingLibrary(MemLibFs()..put('C:\\x\\$gameMarker', utf8.encode('halflife_xash3d')), r'C:\x\xash3d.exe'), isNull);
  });
}

class _CapLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }

  @override
  Future<String?> open(String url) async => null;
}

class _MemStore implements ProtectedStore {
  final Map<String, String> _m = {};
  @override
  String? read(String name) => _m[name];
  @override
  bool write(String name, String value) {
    _m[name] = value;
    return true;
  }

  @override
  void remove(String name) => _m.remove(name);
}

class _ScriptedUi implements JoinUi {
  _ScriptedUi({this.onChoose});
  final (JoinEntry, bool)? Function(List<JoinEntry?> rows)? onChoose;
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => onChoose?.call(rows);
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);
  @override
  void clipboard(String text) {}
}
