import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('ListRow.answer does not overwrite a real version with degraded P0 or marker-only reHLDSWON', () {
    final row = ListRow(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 5,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
      query: const Endpoint('192.168.0.101', 27015),
    );

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 1,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 0,
        version: 'P0',
      ),
    );

    expect(row.rec.version, '1.1.2.x (P48)');
    expect(row.rec.proto, 48);
    expect(row.rec.players, 1);

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 2,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '(reHLDSWON)',
      ),
    );
    expect(row.rec.version, '1.1.2.x (P48)');

    // An empty version still accepts P0, and a subsequent real version upgrades P0.
    final emptyRow = ListRow(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: '',
        pingMs: 0,
        host: '192.168.0.101',
        port: 27016,
      ),
      query: const Endpoint('192.168.0.101', 27016),
    );
    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(emptyRow.rec.version, 'P0');

    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
    );
    expect(emptyRow.rec.version, '1.1.2.x (P48)');
    expect(emptyRow.rec.proto, 48);
  });

  test('listVersionFor always shows announced version, adds (WON/Steam) only on crossplay, and never shows reHLDSWON', () {
    const berlinCs13Won = ServerRecord(
      name: 'Berlin CS 1.3',
      game: 'Half-Life (WON)',
      players: 2,
      max: 16,
      map: 'de_dust',
      pingMs: 12,
      host: '198.51.100.10',
      port: 27013,
      folder: 'cstrike',
      proto: 45,
      version: '1.1.0.8 (reHLDSWON) (P45)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[45],
        clients: <String>['cs13'],
        baseVersion: 'Counter-Strike 1.3',
      ),
    );
    const berlinBeta61Won = ServerRecord(
      name: 'Berlin CS Beta 6.1',
      game: 'Half-Life (WON)',
      players: 4,
      max: 16,
      map: 'cs_militia',
      pingMs: 14,
      host: '198.51.100.10',
      port: 27016,
      folder: 'cstrk61',
      proto: 40,
      version: '1.0.1.6 (reHLDSWON) (P40)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[40, 39, 38],
        clients: <String>['b61'],
        baseVersion: 'Counter-Strike Beta 6.1',
      ),
    );
    const berlinCs15CrossWon = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (WON)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const berlinCs15CrossSteam = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (Steam)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const steamOnlyRehldsWon = ServerRecord(
      name: 'Steam Only reHLDSWON',
      game: 'Half-Life (Steam)',
      players: 0,
      max: 16,
      map: 'de_nuke',
      pingMs: 15,
      host: '198.51.100.10',
      port: 27021,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0',
        protocols: <int>[48],
        clients: <String>['cs16'],
        baseVersion: 'Counter-Strike 1.6',
      ),
    );
    const rulesTimedOut = ServerRecord(
      name: 'No Rules Yet',
      game: 'Half-Life (WON)',
      players: 0,
      max: 16,
      map: 'de_inferno',
      pingMs: 18,
      host: '198.51.100.10',
      port: 27022,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
    );

    expect(listVersionFor(berlinCs13Won), '1.1.0.8');
    expect(listVersionFor(berlinBeta61Won), '1.0.1.6');
    expect(listVersionFor(berlinCs15CrossWon), '1.1.1.0 (WON/Steam)');
    expect(listVersionFor(berlinCs15CrossSteam), '1.1.2.x (WON/Steam)');
    expect(listVersionFor(steamOnlyRehldsWon), '1.1.2.x');
    expect(listVersionFor(rulesTimedOut), '1.1.1.0');

    for (final rec in const <ServerRecord>[
      berlinCs13Won,
      berlinBeta61Won,
      berlinCs15CrossWon,
      berlinCs15CrossSteam,
      steamOnlyRehldsWon,
      rulesTimedOut,
    ]) {
      final shown = listVersionFor(rec);
      expect(shown.toLowerCase(), isNot(contains('rehldswon')), reason: '${rec.name} showed "$shown"');
    }

    // Display-only P0 suppression: non-crossplay bare P0 or (P0) renders blank while rec.version stays intact.
    const bareP0 = ServerRecord(
      name: 'WON Zero Proto',
      game: 'Half-Life (WON)',
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 12,
      host: '198.51.100.10',
      port: 27023,
      proto: 0,
      version: 'P0',
    );
    expect(bareP0.version, 'P0');
    expect(listVersionFor(bareP0), '');
    expect(listVersionFor(bareP0.copyWith(version: '(P0)')), '');
    expect(listVersionFor(bareP0.copyWith(version: 'P0 (reHLDSWON)')), '');
  });

  test('recordFromJson sanitizes junk modes and ListRow.answer clears sticky junk while keeping valid modes', () {
    final vrising = recordFromJson(<String, Object?>{
      'name': 'V Rising Server',
      'game': 'V Rising',
      'gameKey': 'vrising',
      'appId': 1604030,
      'host': '198.51.100.40',
      'port': 9876,
      'mode': '55860c17-3acd-4040-ae0b-4e82c12b97b2',
    });
    expect(vrising, isNotNull);
    expect(vrising!.mode, '');

    final dayzSpam = recordFromJson(<String, Object?>{
      'name': 'DayZ Box',
      'game': 'DayZ',
      'host': '198.51.100.41',
      'port': 2302,
      'mode': 'WIPE TODAY 10x LOOT discord.gg/abc',
    });
    expect(dayzSpam, isNotNull);
    expect(dayzSpam!.mode, '');

    final dayzValid = recordFromJson(<String, Object?>{
      'name': 'DayZ Vanilla',
      'game': 'DayZ',
      'host': '198.51.100.42',
      'port': 2302,
      'mode': 'Vanilla+',
    });
    expect(dayzValid!.mode, 'Vanilla+');

    final arma = recordFromJson(<String, Object?>{
      'name': 'Arma 3 Box',
      'game': 'Arma 3',
      'gameKey': 'arma3',
      'host': '198.51.100.43',
      'port': 2302,
      'mode': 'CTI%2034%20KP%20Liberation',
    });
    expect(arma!.mode, 'CTI 34 KP Liberation');

    final digits = recordFromJson(<String, Object?>{
      'name': 'TW Box',
      'game': 'Teeworlds',
      'host': '198.51.100.44',
      'port': 8303,
      'mode': '2026',
    });
    expect(digits!.mode, '');

    // Sticky junk mode on an existing ListRow is cleared when a sanitized live answer has empty mode.
    final junkRow = ListRow(
      const ServerRecord(
        name: 'Spam Box',
        game: 'DayZ',
        gameKey: 'dayz',
        players: 4,
        max: 60,
        map: 'chernarusplus',
        pingMs: 25,
        host: '198.51.100.45',
        port: 2302,
        mode: 'discord.gg/fakespam',
      ),
      query: const Endpoint('198.51.100.45', 2302),
    );
    junkRow.answer(
      const ServerRecord(
        name: 'Spam Box',
        game: 'DayZ',
        gameKey: 'dayz',
        players: 5,
        max: 60,
        map: 'chernarusplus',
        pingMs: 22,
        host: '198.51.100.45',
        port: 2302,
        mode: '',
      ),
    );
    expect(junkRow.rec.mode, '');

    // Valid mode on an existing ListRow stays when a live answer omits mode.
    final validRow = ListRow(
      const ServerRecord(
        name: 'CTF Box',
        game: 'Quake 3 Arena',
        gameKey: 'quake3',
        players: 6,
        max: 16,
        map: 'q3ctf1',
        pingMs: 20,
        host: '198.51.100.46',
        port: 27960,
        mode: 'Capture the Flag',
      ),
      query: const Endpoint('198.51.100.46', 27960),
    );
    validRow.answer(
      const ServerRecord(
        name: 'CTF Box',
        game: 'Quake 3 Arena',
        gameKey: 'quake3',
        players: 7,
        max: 16,
        map: 'q3ctf1',
        pingMs: 19,
        host: '198.51.100.46',
        port: 27960,
        mode: '',
      ),
    );
    expect(validRow.rec.mode, 'Capture the Flag');
  });

  test('ListRow.answer preserves proto, version, rehldsWon, appId, and desc across proto=0 viewport fallback updates', () {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46, 45, 43, 42, 41],
      clients: <String>['cs16', 'cs15', 'cs13'],
      baseVersion: 'Counter-Strike 1.5',
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        players: 2,
        max: 20,
        map: 'de_dust2',
        pingMs: 22,
        host: '198.51.100.234',
        port: 27020,
        folder: 'cstrike',
        desc: 'Counter-Strike 1.5',
        appId: 10,
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: rw,
      ),
      query: const Endpoint('198.51.100.234', 27020),
    );
    row.viewportMiss();
    expect(row.consecutiveSilent, 1);

    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        players: 5,
        max: 20,
        map: 'fy_snow4',
        pingMs: 23,
        host: '198.51.100.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0 (reHLDSWON)',
      ),
    );

    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.players, 5);
    expect(row.rec.map, 'fy_snow4');
    expect(row.rec.proto, 46);
    expect(row.rec.version, '1.1.1.0 (reHLDSWON) (P46)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.appId, 10);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(listVersionFor(row.rec), '1.1.1.0 (WON/Steam)');

    // Switching to a different mod folder on the same address drops stale appId when the new reply has appId 0.
    row.answer(
      const ServerRecord(
        name: 'Berlin HLDM',
        game: 'Half-Life (WON)',
        players: 3,
        max: 20,
        map: 'crossfire',
        pingMs: 22,
        host: '198.51.100.234',
        port: 27020,
        folder: 'valve',
        desc: 'Half-Life',
        appId: 0,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(row.rec.folder, 'valve');
    expect(row.rec.appId, 0);
  });

  test('P48 crossplay halflife_won row keeps 1.1.2.x (WON/Steam) and metadata across two consecutive proto=0 viewport updates', () {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46, 45, 43, 42, 41],
      clients: <String>['cs16', 'cs15', 'cs13'],
      baseVersion: 'Counter-Strike 1.5',
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 2,
        max: 20,
        map: 'de_dust2',
        pingMs: 21,
        host: '198.51.100.234',
        port: 27020,
        folder: 'cstrike',
        desc: 'Counter-Strike 1.5',
        appId: 10,
        proto: 48,
        version: '1.1.2.x (reHLDSWON) (P48)',
        rehldsWon: rw,
      ),
      query: const Endpoint('198.51.100.234', 27020),
    );
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');

    // First consecutive 0x6D details (proto=0) viewport update.
    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 6,
        max: 20,
        map: 'de_inferno',
        pingMs: 22,
        host: '198.51.100.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.map, 'de_inferno');
    expect(row.rec.players, 6);
    expect(row.rec.proto, 48);
    expect(row.rec.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(row.rec.appId, 10);

    // Second consecutive 0x6D details (proto=0) viewport update.
    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 9,
        max: 20,
        map: 'de_nuke',
        pingMs: 20,
        host: '198.51.100.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0 (reHLDSWON)',
      ),
    );
    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.map, 'de_nuke');
    expect(row.rec.players, 9);
    expect(row.rec.proto, 48);
    expect(row.rec.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(row.rec.appId, 10);
  });

  test('listVersionFor, _versionChoices, gameCellOf, and modsOf handle /Stdio, Q2 banners/mods, and CS:S csso', () async {
    const hlStdio = ServerRecord(
      name: 'HL Steam Pub',
      game: 'Half-Life (Steam)',
      gameKey: 'halflife_steam',
      players: 8,
      max: 16,
      map: 'crossfire',
      pingMs: 20,
      host: '198.51.100.10',
      port: 27015,
      folder: 'valve',
      proto: 48,
      version: '1.1.2.7/Stdio (P48)',
    );
    expect(listVersionFor(hlStdio), '1.1.2.7');
    expect(hlStdio.version, '1.1.2.7/Stdio (P48)');
    expect(listVersionFor(hlStdio.copyWith(version: '1.0.0.3/Stdio')), '1.0.0.3');

    const q2Server = ServerRecord(
      name: 'Q2PRO DM',
      game: 'Quake 2',
      gameKey: 'quake2',
      players: 4,
      max: 16,
      map: 'q2dm1',
      pingMs: 25,
      host: '198.51.100.20',
      port: 27910,
      folder: 'openffa',
      version: 'q2proded r1~6ac4e22 Dec 12 2026 Linux ar',
    );
    expect(listVersionFor(q2Server), 'Q2PRO r1~6ac4e22');
    expect(listVersionFor(q2Server.copyWith(version: 'R1Q2 b8012 x86 Sep 13 2011 Win32 RELEASE')), 'R1Q2 b8012');
    expect(listVersionFor(q2Server.copyWith(version: '3.21+r0.16 i386 Nov 6 2005 Linux')), '3.21+r0.16');
    expect(q2Server.version, 'q2proded r1~6ac4e22 Dec 12 2026 Linux ar');
    // Unrelated game must not run Q2 banner cleaning.
    expect(listVersionFor(hlStdio.copyWith(version: '3.21+r0.16 i386 Nov 6 2005 Linux')), '3.21+r0.16 i386 Nov 6 2005 Linux');

    final cssName = catalog.byKey('cs_source')!.name;
    final csgoName = catalog.byKey('counterstrike_go')!.name;
    final gmodName = catalog.byKey('garrysmod')!.name;
    final cssoRec = rec('CS:SO Live', '198.51.100.30', 27015, game: cssName).copyWith(folder: 'csso');
    final cssBaseRows = [
      for (var i = 0; i < 60; i++)
        rec('CS:S #$i', '198.51.101.${i + 1}', 27015, game: cssName).copyWith(folder: 'cstrike'),
      cssoRec,
    ];
    final csgoRows = [
      for (var i = 0; i < 60; i++)
        rec('CSGO #$i', '198.51.102.${i + 1}', 27015, game: csgoName).copyWith(folder: 'csgo'),
      rec('CSGO Stray CSSO', '198.51.102.200', 27015, game: csgoName).copyWith(folder: 'csso'),
      rec('CSGO Stray TF', '198.51.102.201', 27015, game: csgoName).copyWith(folder: 'tf'),
    ];
    final gmodRows = [
      for (var i = 0; i < 60; i++)
        rec('GMod #$i', '198.51.103.${i + 1}', 27015, game: gmodName).copyWith(folder: 'garrysmod'),
      rec('GMod Stray CSS', '198.51.103.200', 27015, game: gmodName).copyWith(folder: 'cstrike'),
      rec('GMod Stray CSSO', '198.51.103.201', 27015, game: gmodName).copyWith(folder: 'csso'),
    ];
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        'Half-Life (Steam)': <ServerRecord>[hlStdio],
        'Quake 2': <ServerRecord>[q2Server],
        cssName: cssBaseRows,
        csgoName: csgoRows,
        gmodName: gmodRows,
      },
    );
    final m = model(net: net)..setTab(ServersTab.internet);
    addTearDown(m.dispose);

    m.chooseGame('Half-Life (Steam)');
    await pumpEventQueue();
    expect(m.versions, <String>['All', '1.1.2.7 (P48)']);
    // Legacy /Stdio selection does not produce a duplicate dropdown entry and still matches the row.
    m.setFilters(version: '1.1.2.7/Stdio (P48)');
    expect(m.versions, <String>['All', '1.1.2.7 (P48)']);
    expect(m.view.length, 1);

    m.setFilters(version: '');
    m.chooseGame('Quake 2');
    await pumpEventQueue();
    expect(m.versions, <String>['All', 'Q2PRO r1~6ac4e22']);
    expect(m.gameCellOf(m.view.single), 'Quake 2 - OpenFFA');
    m.setFilters(version: 'Q2PRO r1~6ac4e22');
    expect(m.view.length, 1);

    m.setFilters(version: '');
    m.chooseGame(cssName);
    await pumpEventQueue();
    expect(m.modsOf(cssName), <String>['$cssName${ServersModel.modSep}csso']);
    final cssoListRow = m.view.firstWhere((r) => r.rec.folder == 'csso');
    expect(m.gameCellOf(cssoListRow), 'Counter-Strike: Source - Counter-Strike: Source Offensive');

    // Standalone Steam mod guard must not leak HL2 umbrella mods into CS:GO or Garry's Mod.
    m.chooseGame(csgoName);
    await pumpEventQueue();
    expect(m.modsOf(csgoName), isEmpty);
    m.chooseGame(gmodName);
    await pumpEventQueue();
    expect(m.modsOf(gmodName), isEmpty);

    // Mixed-tab _versionChoices: selecting a non-Q2 version matching Q2 classic banner shape
    // must not inject a phantom Q2-cleaned choice when Quake 2 rows are also present,
    // while a legacy raw Q2 banner still deduplicates against the live Q2 row.
    m.lan.rows.addAll(<ListRow>[
      ListRow(q2Server, query: const Endpoint('198.51.100.20', 27910)),
      ListRow(
        rec('Q3 Linux', '198.51.100.40', 27960, game: 'Quake 3 Arena').copyWith(version: '1.32b Linux'),
        query: const Endpoint('198.51.100.40', 27960),
      ),
    ]);
    m.lan.bump();
    m.setTab(ServersTab.lan);
    m.setFilters(version: '1.32b Linux');
    expect(m.versions, <String>['All', '1.32b Linux', 'Q2PRO r1~6ac4e22']);
    m.setFilters(version: 'q2proded r1~6ac4e22 Dec 12 2026 Linux ar');
    expect(m.versions, <String>['All', '1.32b Linux', 'Q2PRO r1~6ac4e22']);
  });

  test('Steamworks dummy 1.0.0.0 / 0.0.0.1 recovery stays consistent across display, filter, cache, details, and refresh', () async {
    const valheimRec = ServerRecord(
      name: 'Valheim EU',
      game: 'Valheim',
      players: 5,
      max: 10,
      map: 'Valheim',
      pingMs: 25,
      host: '198.51.100.60',
      port: 2456,
      appId: 892970,
      version: '1.0.0.0',
      raw: <String, String>{'keywords': 'g=1.0.32,n=42'},
    );
    const pzRec = ServerRecord(
      name: 'Zomboid RP',
      game: 'Project Zomboid',
      players: 12,
      max: 32,
      map: 'Muldraugh, KY',
      pingMs: 30,
      host: '198.51.100.61',
      port: 16261,
      appId: 108600,
      version: '1.0.0.0 (P17)',
      raw: <String, String>{'keywords': ';VERSION:42.23.0;pvp'},
    );
    const arkRec = ServerRecord(
      name: 'EU-PvP-TheIsland - (v361.7)',
      game: 'ARK: Survival Evolved',
      players: 18,
      max: 70,
      map: 'TheIsland',
      pingMs: 35,
      host: '198.51.100.62',
      port: 7777,
      appId: 346110,
      version: '1.0.0.0',
    );
    const arkTruncRec = ServerRecord(
      name: 'EU-PvP-TheIsland Very Long Truncated Hostname Without Suffix',
      game: 'ARK: Survival Evolved',
      players: 4,
      max: 70,
      map: 'TheIsland',
      pingMs: 40,
      host: '198.51.100.63',
      port: 7777,
      appId: 346110,
      version: '1.0.0.0',
    );
    const unturnedRec = ServerRecord(
      name: 'Unturned Vanilla',
      game: 'Unturned',
      players: 8,
      max: 24,
      map: 'PEI',
      pingMs: 22,
      host: '198.51.100.64',
      port: 27015,
      appId: 304930,
      version: '1.0.0.0',
    );
    const vrisingRec = ServerRecord(
      name: 'V Rising Official',
      game: 'V Rising',
      players: 20,
      max: 40,
      map: 'world',
      pingMs: 28,
      host: '198.51.100.65',
      port: 9876,
      appId: 1604030,
      version: '0.0.0.1',
    );
    const hllRec = ServerRecord(
      name: 'HLL Official EU',
      game: 'Hell Let Loose',
      players: 96,
      max: 100,
      map: 'DEV_R_Dawn',
      pingMs: 31,
      host: '198.51.100.67',
      port: 27015,
      appId: 686810,
      version: '0.1.1.0',
    );

    expect(listVersionFor(valheimRec), '1.0.32');
    expect(listVersionFor(pzRec), '42.23.0');
    expect(listVersionFor(arkRec), '361.7');
    expect(listVersionFor(arkTruncRec), '');
    expect(listVersionFor(unturnedRec), '');
    expect(listVersionFor(vrisingRec), '');
    expect(listVersionFor(hllRec), '');

    // Raw version stays intact on every record.
    expect(arkRec.version, '1.0.0.0');
    expect(valheimRec.version, '1.0.0.0');
    expect(vrisingRec.version, '0.0.0.1');
    expect(hllRec.version, '0.1.1.0');

    // Baseline details never leak dummy 1.0.0.0, 0.0.0.1, or 0.1.1.0 on feed rows (proto=0).
    expect(
      baselineDetailLines(catalog, catalog.byKey('valheim'), valheimRec).where((x) => x.$1 == 'Version').map((x) => x.$2).single,
      '1.0.32',
    );
    expect(
      baselineDetailLines(catalog, catalog.byKey('unturned'), unturnedRec).where((x) => x.$1 == 'Version'),
      isEmpty,
    );
    expect(
      baselineDetailLines(catalog, catalog.byKey('vrising'), vrisingRec).where((x) => x.$1 == 'Version'),
      isEmpty,
    );
    expect(
      baselineDetailLines(catalog, catalog.byKey('hellletloose'), hllRec).where((x) => x.$1 == 'Version'),
      isEmpty,
    );

    // Cache round-trip preserves recovered version via keywords for Valheim / PZ while keeping raw version 1.0.0.0.
    final cachedPz = recordFromJson(<String, Object?>{...pzRec.toCacheJson(), 'game': pzRec.game});
    expect(cachedPz, isNotNull);
    expect(cachedPz!.version, '1.0.0.0 (P17)');
    expect(effectiveRecordVersion(cachedPz), '42.23.0');

    // ListRow.answer preserves prior keywords on keyword-version games only, not on unrelated games like DayZ.
    final valheimRow = ListRow(valheimRec, query: const Endpoint('198.51.100.60', 2457));
    expect(valheimRow.row.version, '1.0.32');
    valheimRow.answer(
      valheimRec.copyWith(players: 6, pingMs: 21, version: '1.0.0.0 (P17)', raw: const <String, String>{'version': '1.0.0.0'}),
    );
    expect(valheimRow.rec.version, '1.0.0.0 (P17)');
    expect(valheimRow.row.version, '1.0.32');
    expect(listVersionFor(valheimRow.rec), '1.0.32');

    const dayzRec = ServerRecord(
      name: 'DayZ BE',
      game: 'DayZ',
      players: 20,
      max: 60,
      map: 'chernarusplus',
      pingMs: 30,
      host: '198.51.100.66',
      port: 2302,
      appId: 221100,
      version: '1.26',
      raw: <String, String>{'keywords': 'battleye'},
    );
    final dayzRow = ListRow(dayzRec, query: const Endpoint('198.51.100.66', 27016));
    dayzRow.answer(dayzRec.copyWith(players: 21, raw: const <String, String>{'version': '1.26'}));
    expect(dayzRow.rec.raw?['keywords'], isNull);

    // Model version dropdown, filtering, and rowTouched invalidation.
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        'ARK: Survival Evolved': <ServerRecord>[arkRec, arkTruncRec],
        'Project Zomboid': <ServerRecord>[pzRec],
        'Unturned': <ServerRecord>[unturnedRec],
      },
    );
    final savedSettings = plat.Settings()
      ..set('srv.game.${ServersTab.internet.id}', 'Project Zomboid')
      ..set('srv.f.version', '1.0.0.0 (P17)')
      ..setBool('srv.hideDead', false);
    final m = model(net: net, settings: savedSettings)..setTab(ServersTab.internet);
    addTearDown(m.dispose);
    // Stale saved dummy filter 1.0.0.0 (P17) is cleared automatically on load.
    expect(m.fVersion, '');

    m.chooseGame('Project Zomboid');
    await pumpEventQueue();
    expect(m.versions, <String>['All', '42.23.0']);
    m.setFilters(version: '42.23.0');
    expect(m.view.length, 1);

    // While a version filter is active, rowTouched keeps the visible row in place for selection stability,
    // invalidates versions, and notifies listeners; re-filtering reconciles membership cleanly.
    var notified = 0;
    m.addListener(() => notified++);
    final pzRow = m.view.single;
    pzRow.answer(pzRec.copyWith(raw: const <String, String>{'keywords': ';VERSION:42.24.0;pvp'}));
    m.rowTouched(pzRow);
    expect(notified, greaterThan(0));
    expect(m.view.length, 1);
    expect(m.versions, <String>['All', '42.23.0', '42.24.0']);
    m.setFilters(version: '42.24.0');
    expect(m.view.length, 1);
    expect(m.versions, <String>['All', '42.24.0']);

    m.setFilters(version: '');
    m.chooseGame('ARK: Survival Evolved');
    await pumpEventQueue();
    expect(m.versions, <String>['All', '361.7']);
    m.setFilters(version: '361.7');
    expect(m.view.length, 1);
    expect(m.view.single.rec.host, '198.51.100.62');

    m.setFilters(version: '');
    m.chooseGame('Unturned');
    await pumpEventQueue();
    expect(m.versions, <String>['All']);
  });

  test('ListRow.answer clears MTA None/MTA:SA transitions and cache load drops legacy SA-MP language maps', () async {
    const mtaInitial = ServerRecord(
      name: 'MTA Race',
      game: 'Multi Theft Auto',
      gameKey: 'multitheftauto',
      players: 12,
      max: 64,
      map: 'race-foo',
      mode: 'Race',
      pingMs: 25,
      host: '198.51.100.70',
      port: 22003,
    );
    final mtaRow = ListRow(mtaInitial, query: const Endpoint('198.51.100.70', 22126));
    expect(mtaRow.rec.map, 'race-foo');
    expect(mtaRow.rec.mode, 'Race');
    mtaRow.answer(
      const ServerRecord(
        name: 'MTA Race',
        game: 'Multi Theft Auto',
        gameKey: 'multitheftauto',
        players: 8,
        max: 64,
        map: '',
        mode: '',
        pingMs: 20,
        host: '198.51.100.70',
        port: 22003,
        raw: <String, String>{'game': 'mta', 'map': 'None', 'gametype': 'MTA:SA'},
      ),
    );
    expect(mtaRow.rec.map, '');
    expect(mtaRow.rec.mode, '');
    expect(mtaRow.row.displayMap, '');

    // Legacy cached SA-MP rows with language stored in `map` clear `map` on cache load.
    const sampTitle = 'San Andreas Multiplayer (SA-MP)';
    final fs = plat.MemFs();
    final cacheJson = jsonEncode(<String, Object?>{
      'Schema': 2,
      'Lists': <Object?>[
        <String, Object?>{
          'Game': sampTitle,
          'At': '2027-01-01T12:00:00Z',
          'LeftOut': 0,
          'Rows': <Object?>[
            <String, Object?>{
              'host': '198.51.100.10',
              'port': 7777,
              'name': 'Legacy Cached SAMP',
              'game': sampTitle,
              'gameKey': 'samp',
              'players': 20,
              'max': 100,
              'map': 'Russian',
              'mode': 'Roleplay',
              'pingMs': 30,
            },
          ],
        },
      ],
    });
    fs.files['/user/servers.cache.json'] = Uint8List.fromList(utf8.encode(cacheJson));
    final m = model(fs: fs, net: FakeNet());
    m.chooseGame(sampTitle);
    await pumpEventQueue();
    expect(m.view, hasLength(1));
    expect(m.view.single.rec.map, '');
  });
}
