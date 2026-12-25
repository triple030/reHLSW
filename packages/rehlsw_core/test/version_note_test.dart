/// The note behind a shown game name: a Steam install says Steam (08 G6d), a shown version typed in Game Options wins
/// (08 G23f), its bounds and the library.json field (08 G45).
library;

import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

var _n = 0;
LibraryEntry _e(String title, {String key = '', String exe = '', int app = 0, String? build, String custom = ''}) =>
    LibraryEntry(id: '00000000-0000-0000-0000-${(++_n).toString().padLeft(12, '0')}')
      ..title = title
      ..gameKey = key
      ..exePath = exe
      ..steamAppId = app
      ..buildVersion = build
      ..customVersion = custom;

const _steamSven = 'C:/Program Files (x86)/Steam/steamapps/common/Sven Co-op/svencoop.exe';

void main() {
  group('08 G6d a Steam install says Steam', () {
    test('08 G6d Sven Co-op of Steam with a read version beside the WON mod: Steam, never 5.0.1.8', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final steam = _e('Sven Co-op', key: 'svencoop', exe: _steamSven, app: 225840, build: '5.0.1.8');
      final won = _e('Sven Co-op (WON 1.1.1.0)', key: 'halflife_won', exe: 'C:/Games/HL/hl.exe');
      lib.entries.addAll([steam, won]);
      expect(lib.versionNote(steam, lib.entries), 'Steam');
      expect(lib.versionNote(won, lib.entries), 'WON 1.1.1.0');
    });

    test('08 G6d a lone Steam install shows no note, with Show version in name Steam', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final steam = _e('Sven Co-op', key: 'svencoop', exe: _steamSven, build: '5.0.1.8');
      lib.entries.add(steam);
      expect(lib.versionNote(steam, lib.entries), '');
      steam.showVersion = true;
      expect(lib.versionNote(steam, lib.entries), 'Steam');
    });

    test('08 G6d a Steam app without a program says Steam when two share a name', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final app = _e('Arma 3', key: 'arma3', app: 107410);
      final other = _e('Arma 3', key: 'arma3', exe: 'D:/Games/Arma 3/arma3_x64.exe', build: '2.22');
      lib.entries.addAll([app, other]);
      expect(lib.versionNote(app, lib.entries), 'Steam');
      expect(lib.versionNote(other, lib.entries), '2.22');
    });

    test('08 G6d a program outside Steam keeps its read version, alone too', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final ut = _e('Unreal Tournament 2004', key: 'ut2004', exe: 'C:/Games/UT2004/System/UT2004.exe', build: '3369');
      lib.entries.add(ut);
      expect(lib.versionNote(ut, lib.entries), '3369');
    });

    test('08 G6d a Steam app id but a program outside Steam is no Steam install', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final g = _e('Sven Co-op', key: 'svencoop', exe: 'D:/Copy/Sven Co-op/svencoop.exe', app: 225840, build: '5.0.1.8');
      lib.entries.add(g);
      expect(isSteamInstall(g), isFalse);
      expect(lib.versionNote(g, lib.entries), '5.0.1.8');
    });

    test('08 G6d Choose a version names a Steam install Steam; a Half-Life version set by hand comes first', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final steam = _e('Sven Co-op', key: 'svencoop', exe: _steamSven, app: 225840, build: '5.0.1.8');
      final ut = _e('Unreal Tournament 2004', key: 'ut2004', exe: 'C:/Games/UT2004/System/UT2004.exe', build: '3369');
      lib.entries.addAll([steam, ut]);
      expect(lib.versionOf(steam, exeVersion: (_) => '5.0.1.8'), 'Steam');
      expect(lib.versionOf(ut), '3369');
      steam.goldVersion = '1.1.2.2';
      expect(lib.versionOf(steam), '1.1.2.2');
    });
  });

  group('08 G6e the client name cleaned in the core', () {
    String choose(Library lib, LibraryEntry g) => libraryJoinEntries(lib).firstWhere((x) => x.id == g.id).note;
    String note(Library lib, LibraryEntry g) => lib.listRows().firstWhere((r) => r.entry.id == g.id).note;

    test('08 G6e Choose a version shows the note of the Games list: no repeated title, no bit tail, no installer wrapper', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final wsw = _e('Warsow', key: 'warsow', exe: 'C:/Games/Warsow/warsow_x64.exe')..clientName = 'Warsow 2.1.2';
      final jk2 = _e('Jedi Knight 2', key: 'jediknight2', exe: 'C:/Games/JK2/jk2mvmp.exe')..clientName = 'JK2MV (64 bit)';
      final et = _e('Wolfenstein - Enemy Territory', key: 'et', exe: 'C:/Games/ET/etl.exe', build: '2.83.2')..clientName = 'ET: Legacy';
      final ut99 = _e('Unreal Tournament', key: 'ut99', exe: 'C:/Games/UT/System/UnrealTournament.exe')..clientName = 'UT99 GOTY (OldUnreal)';
      final ut04 = _e('Unreal Tournament 2004', key: 'ut2004', exe: 'C:/Games/UT2004/System/UT2004.exe', build: '3369')..clientName = 'UT2004 (OldUnreal)';
      lib.entries.addAll([wsw, jk2, et, ut99, ut04]);
      for (final (g, want) in [(wsw, '2.1.2'), (jk2, 'JK2MV'), (et, 'ET: Legacy'), (ut99, ''), (ut04, '3369')]) {
        expect(note(lib, g), want, reason: 'Games list: ${g.title}');
        expect(choose(lib, g), want, reason: 'Choose a version: ${g.title}');
      }
    });

    test('08 G6e two installs that would read the same keep their client names, in the list and in Choose a version', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final a = _e('Jedi Knight 2', key: 'jediknight2', exe: 'C:/Games/JK2 64/jk2mvmp_x86_64.exe')..clientName = 'JK2MV (64 bit)';
      final b = _e('Jedi Knight 2', key: 'jediknight2', exe: 'C:/Games/JK2 32/jk2mvmp.exe')..clientName = 'JK2MV (32 bit)';
      lib.entries.addAll([a, b]);
      expect([note(lib, a), note(lib, b)], ['JK2MV (64 bit)', 'JK2MV (32 bit)']);
      expect([choose(lib, a), choose(lib, b)], ['JK2MV (64 bit)', 'JK2MV (32 bit)']);
    });
  });

  group('08 G23f a shown version of the options', () {
    test('08 G23f a shown version wins over the client, the read version, Steam, the tail and a renamed entry', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final steam = _e('Half-Life (Steam)', key: 'halflife_steam', exe: 'C:/S/steamapps/common/Half-Life/hl.exe', custom: 'my build');
      final client = _e('Quake 3', key: 'quake3', exe: 'C:/G/q3/ioquake3.exe', build: '1.36', custom: 'LAN 2026')..clientName = 'ioquake3';
      lib.entries.addAll([steam, client]);
      expect(lib.versionNote(steam, lib.entries), 'my build');
      expect(lib.versionNote(client, lib.entries), 'LAN 2026');
      expect(lib.versionOf(steam), 'my build');
      expect(lib.versionOf(client), 'LAN 2026');
      lib.aliases[steam.id] = 'My HL';
      expect(lib.versionNote(steam, lib.entries), 'my build');
      final row = lib.listRows().firstWhere((r) => r.entry.id == client.id);
      expect(row.note, 'LAN 2026');
    });

    test('08 G23f empty is automatic; Show version in name unticked hides it from the list', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final ut = _e('Unreal Tournament 2004', key: 'ut2004', exe: 'C:/Games/UT2004/System/UT2004.exe', build: '3369');
      lib.entries.add(ut);
      expect(lib.versionNote(ut, lib.entries), '3369');
      ut.customVersion = 'ECE';
      expect(lib.versionNote(ut, lib.entries), 'ECE');
      ut.showVersion = false;
      expect(lib.versionNote(ut, lib.entries), '');
      expect(lib.versionOf(ut), 'ECE');
    });

    test('08 G23f bounds: 40 characters, blanks cut, control and format characters refused', () {
      expect(shownVersionOk('  1.6 LAN  '), '1.6 LAN');
      expect(shownVersionOk(''), '');
      expect(shownVersionOk('x' * 40), 'x' * 40);
      expect(shownVersionOk('x' * 41), isNull);
      for (final c in [0x00, 0x09, 0x0A, 0x1B, 0x7F, 0x85, 0x9F, 0x200E, 0x202E, 0x2066, 0xFEFF]) {
        expect(shownVersionOk('1.${String.fromCharCode(c)}6'), isNull, reason: 'U+${c.toRadixString(16)}');
      }
      final letters = 'Version 1.6 (${String.fromCharCodes([0xDC, 0x6E, 0xEF])})';
      expect(shownVersionOk(letters), letters);
    });

    test('08 G45 CustomVersion is written only when set and read back bounded', () {
      final e = _e('Quake II', key: 'quake2');
      expect(e.toJson().containsKey('CustomVersion'), isFalse);
      e.customVersion = '3.20 LAN';
      final back = LibraryEntry.fromJson(jsonDecode(jsonEncode(e.toJson())))!;
      expect(back.customVersion, '3.20 LAN');
      final old = e.toJson()..remove('CustomVersion');
      expect(LibraryEntry.fromJson(old)!.customVersion, '');
      for (final bad in ['x' * 41, 'a${String.fromCharCode(0x202E)}b', 'a${String.fromCharCode(10)}b', 5]) {
        expect(LibraryEntry.fromJson(e.toJson()..['CustomVersion'] = bad)!.customVersion, '', reason: '$bad');
      }
    });

    test('08 G23f OK of the options saves the typed version; a refused one keeps the old; Cancel changes nothing', () {
      final fs = MemLibFs();
      final lib = Library(fs, 'C:/d');
      final ut = _e('Unreal Tournament 2004', key: 'ut2004', exe: 'C:/Games/UT2004/System/UT2004.exe', build: '3369');
      lib.entries.add(ut);
      final o = GameOptions(shippedCatalog(), fs, ut);
      final d = OptionsDraft(o, lib);
      expect(d.customVersion, '');
      expect(d.showVersion, isTrue);
      d.customVersion = '  ECE 3369  ';
      d.apply();
      expect(ut.customVersion, 'ECE 3369');
      expect(ut.showVersion, isNull);
      expect(lib.listRows().single.note, 'ECE 3369');
      final d2 = OptionsDraft(o, lib)..customVersion = 'bad${String.fromCharCode(7)}';
      d2.apply();
      expect(ut.customVersion, 'ECE 3369');
      // Cancel: a draft never applied leaves the entry
      OptionsDraft(o, lib).customVersion = 'other';
      expect(ut.customVersion, 'ECE 3369');
      final d3 = OptionsDraft(o, lib)..customVersion = '';
      d3.apply();
      expect(ut.customVersion, '');
      expect(lib.listRows().single.note, '3369');
    });

    test('08 G23f a typed version ticks Show version in name while it was never set; a click still unticks it', () {
      final fs = MemLibFs();
      final lib = Library(fs, 'C:/d');
      final q = _e('Quake 3 Arena', key: 'quake3', exe: 'C:/G/q3/quake3.exe');
      lib.entries.add(q);
      final d = OptionsDraft(GameOptions(shippedCatalog(), fs, q), lib);
      expect(d.showVersion, isFalse);
      d.customVersion = '1.32c';
      expect(d.showVersion, isTrue);
      d.showVersion = false;
      expect(d.showVersion, isFalse);
      d.apply();
      expect(q.showVersion, isFalse);
      expect(lib.listRows().single.note, '');
    });

    test('Show version in name matches shown list rows when a hidden Steam app duplicate exists', () {
      final fs = MemLibFs();
      final lib = Library(fs, 'C:/d');
      final hlExe = _e('Half-Life (Steam)', key: 'halflife_steam', exe: 'C:/Steam/steamapps/common/Half-Life/hl.exe');
      final hlApp = _e('Half-Life (Steam)', key: 'halflife_steam', app: 70);
      lib.entries.addAll([hlExe, hlApp]);
      expect(lib.listRows().length, 1);
      expect(lib.listRows().single.note, '');
      final o = GameOptions(shippedCatalog(), fs, hlExe);
      final d = OptionsDraft(o, lib);
      expect(d.showVersion, isFalse);
      d.showVersion = true;
      d.apply();
      expect(hlExe.showVersion, isTrue);
      expect(lib.listRows().single.note, 'Steam');
      final d2 = OptionsDraft(o, lib);
      expect(d2.showVersion, isTrue);
      d2.showVersion = false;
      d2.apply();
      expect(lib.listRows().single.note, '');
    });

    test('Show version in name falls back when cleaned clientName is empty', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final ut = _e('Unreal Tournament', key: 'ut99', exe: 'C:/Games/UT/System/UnrealTournament.exe')
        ..clientName = 'UT99 GOTY (OldUnreal)'
        ..clientRelease = '469d';
      lib.entries.add(ut);
      expect(lib.listRows().single.note, '');
      ut.showVersion = true;
      expect(lib.listRows().single.note, '469d');
      ut.clientRelease = '';
      expect(lib.listRows().single.note, 'UnrealTournament.exe');
      ut.exePath = '';
      expect(lib.listRows().single.note, 'UT99 GOTY (OldUnreal)');
    });

    test('Show version in name uses explicit Half-Life goldVersion over bare WON tail and stale buildVersion', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final hl = _e('Half-Life (WON)', key: 'halflife_won', exe: 'C:/Games/HL/hl.exe')
        ..goldVersion = '1.1.0.8'
        ..showVersion = true;
      lib.entries.add(hl);
      expect(lib.listRows().single.note, 'WON 1.1.0.8');
      hl.buildVersion = '1.1.1.0';
      expect(lib.listRows().single.note, 'WON 1.1.0.8');
    });

    test('Show version in name falls back to non-Steam launcher label when no exe is set', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final gog = _e('Quake', key: 'quakeworld')
        ..launcher = 'gog'
        ..showVersion = true;
      lib.entries.add(gog);
      expect(lib.listRows().single.note, 'GOG');
    });

    test('Half-Life (Xash3D) strips (Xash3D) tail in Games list rows while catalog keeps Half-Life (Xash3D)', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final xash = _e('Half-Life (Xash3D)', key: 'halflife_xash3d', exe: 'C:/Games/HalfLifeXash3D/xash3d.exe')
        ..clientName = 'Xash3D FWGS';
      lib.entries.add(xash);
      expect(lib.shownTitle(xash), 'Half-Life');
      final row = lib.listRows().single;
      expect((row.title, row.note), ('Half-Life', 'Xash3D FWGS'));

      // Alongside Half-Life (Steam) and a manual Xash3D entry without clientName.
      final steam = _e('Half-Life (Steam)', key: 'halflife_steam', exe: 'C:/Steam/steamapps/common/Half-Life/hl.exe');
      final manualXash = _e('Half-Life (Xash3D)', key: 'halflife_xash3d', exe: 'D:/Xash/xash3d.exe');
      lib.entries.addAll([steam, manualXash]);
      final rows = {for (final r in lib.listRows()) r.entry.id: (r.title, r.note)};
      expect(rows[xash.id], ('Half-Life', 'Xash3D FWGS'));
      expect(rows[steam.id], ('Half-Life', 'Steam'));
      expect(rows[manualXash.id], ('Half-Life', 'Xash3D'));
      // Servers browser catalog keeps distinct names.
      expect(shippedCatalog().byKey('halflife_xash3d')!.name, 'Half-Life (Xash3D)');
      expect(shippedCatalog().byKey('halflife_steam')!.name, 'Half-Life (Steam)');
      expect(shippedCatalog().byKey('halflife_won')!.name, 'Half-Life (WON)');
    });

    test('Xash3D mods show Xash3D FWGS and never repeat trailing mod versions like 6.6 or 1.3', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final xashBase = _e('Half-Life (Xash3D)', key: 'halflife_xash3d', exe: 'C:/Games/HalfLifeXash3D/xash3d.exe')
        ..clientName = 'Xash3D FWGS'
        ..buildVersion = '1.00';
      final ag = _e('Adrenaline Gamer 6.6', key: 'halflife_xash3d', exe: 'C:/Games/HalfLifeXash3D/xash3d.exe', build: '1.00', custom: '6.6')
        ..launchOptions = '-game ag'
        ..clientRelease = '6.6';
      final cs13 = _e('Counter-Strike 1.3', key: 'halflife_xash3d', exe: 'C:/Games/HalfLifeXash3D/xash3d.exe', build: '1.3', custom: '1.3')
        ..launchOptions = '-game cstrike'
        ..clientRelease = '1.3';
      lib.entries.addAll([xashBase, ag, cs13]);

      final rows = {for (final r in lib.listRows()) r.entry.id: (r.title, r.note)};
      expect(rows[ag.id], ('Adrenaline Gamer 6.6', 'Xash3D FWGS'));
      expect(rows[cs13.id], ('Counter-Strike 1.3', 'Xash3D FWGS'));
      expect(lib.versionNote(ag, lib.entries), 'Xash3D FWGS');
      expect(lib.versionNote(cs13, lib.entries), 'Xash3D FWGS');
    });

    test('redundant trailing version notes are suppressed on Counter-Strike 1.3 and WON mods', () {
      final lib = Library(MemLibFs(), 'C:/d');
      final cs13Standalone = _e('Counter-Strike 1.3', key: 'halflife_won', exe: 'C:/Games/CS13/cstrike.exe', build: '1.3');
      final cs13Steam = _e('Counter-Strike 1.3', key: 'halflife_steam', exe: 'C:/Steam/steamapps/common/Half-Life/hl.exe', build: '1.3', custom: '1.3')
        ..launchOptions = '-game cstrike13';
      lib.entries.add(cs13Standalone);
      expect(lib.listRows().single.note, '');

      // Adding a Steam duplicate falls through to distinct engine labels instead of 1.3.
      lib.entries.add(cs13Steam);
      final dupRows = {for (final r in lib.listRows()) r.entry.id: (r.title, r.note)};
      expect(dupRows[cs13Standalone.id], ('Counter-Strike 1.3', 'WON'));
      expect(dupRows[cs13Steam.id], ('Counter-Strike 1.3', 'Steam'));

      // WON mod entry with host goldVersion displays WON 1.1.1.0, never 6.6.
      final wonAg = _e('Adrenaline Gamer 6.6', key: 'halflife_won', exe: 'C:/Games/HLWON/hl.exe', custom: '6.6')
        ..launchOptions = '-game ag'
        ..goldVersion = '1.1.1.0'
        ..showVersion = true;
      lib.entries.add(wonAg);
      final agRow = lib.listRows().firstWhere((r) => r.entry.id == wonAg.id);
      expect((agRow.title, agRow.note), ('Adrenaline Gamer 6.6', 'WON 1.1.1.0'));
    });
  });
}
