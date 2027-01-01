/// Unit tests for ServerInfo detailLines, cvarRows, AutoRetry, JoinTemplates.isBaseFolder, and game YAML metadata.
library;

import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

String? _line(List<(String, String)> lines, String label) {
  for (final (k, v) in lines) {
    if (k == label) return v;
  }
  return null;
}

void main() {
  final cat = shippedCatalog();
  final jt = JoinTemplates(cat);

  group('detailLines fixes', () {
    test('Q3 strips color codes from Mod, hides capturelimit in FFA, and uses g_match_time for Warfork', () {
      final jk2 = cat.byKey('jediknight2')!;
      final ffa = LiveResult()
        ..info = const ServerRecord(
          name: 'JK2 FFA',
          game: 'Jedi Knight 2',
          players: 4,
          max: 16,
          map: 'ffa_bespin',
          pingMs: 25,
          host: '198.51.100.1',
          port: 28070,
          mode: 'Free For All',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('fraglimit', '30'),
          ('capturelimit', '8'),
          ('g_gametype', '0'),
          ('fs_game', '^1JK2^7MV'),
        ];
      final ffaLines = detailLines(cat, jk2, ffa);
      expect(_line(ffaLines, 'Limits'), '20 min, 30 frags');
      expect(_line(ffaLines, 'Mod'), 'JK2MV');

      final ctf = LiveResult()
        ..info = const ServerRecord(
          name: 'JK2 CTF',
          game: 'Jedi Knight 2',
          players: 6,
          max: 16,
          map: 'ctf_ns_streets',
          pingMs: 25,
          host: '198.51.100.2',
          port: 28070,
          mode: 'Capture the Flag',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('capturelimit', '5'),
          ('g_gametype', '7'),
          ('gamename', '^2basejk'),
        ];
      final ctfLines = detailLines(cat, jk2, ctf);
      expect(_line(ctfLines, 'Limits'), '20 min, 5 caps');
      expect(_line(ctfLines, 'Mod'), 'basejk');

      final wf = cat.byKey('warfork')!;
      final wfLive = LiveResult()
        ..rules = const [
          ('g_match_time', '05:30 / 10:00'),
          ('fraglimit', '25'),
        ];
      expect(_line(detailLines(cat, wf, wfLive), 'Limits'), '05:30 / 10:00, 25 frags');
    });

    test('Quake Live and Arma 2 goldsrc limits', () {
      final ql = cat.byKey('quakelive')!;
      final qlFfa = LiveResult()
        ..info = const ServerRecord(
          name: 'QL FFA',
          game: 'Quake Live',
          players: 6,
          max: 16,
          map: 'campgrounds',
          pingMs: 20,
          host: '198.51.100.3',
          port: 27960,
          mode: 'Free For All',
        )
        ..rules = const [
          ('timelimit', '15'),
          ('fraglimit', '50'),
          ('capturelimit', '8'),
          ('g_gametype', '0'),
        ];
      expect(_line(detailLines(cat, ql, qlFfa), 'Limits'), '15 min, 50 frags');

      final qlCtf = LiveResult()
        ..info = const ServerRecord(
          name: 'QL CTF',
          game: 'Quake Live',
          players: 8,
          max: 16,
          map: 'ironworks',
          pingMs: 20,
          host: '198.51.100.4',
          port: 27960,
          mode: 'Capture the Flag',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('capturelimit', '8'),
          ('g_gametype', '4'),
        ];
      expect(_line(detailLines(cat, ql, qlCtf), 'Limits'), '20 min, 8 caps');

      final arma2 = cat.byKey('arma2')!;
      final armaLive = LiveResult()..rules = const [('timeleft', '42')];
      expect(_line(detailLines(cat, arma2, armaLive), 'Limits'), '42 min left');
    });

    test('BF2 singular round/map vs plural rounds/map', () {
      final bf2 = cat.byKey('battlefield2')!;
      final oneRound = LiveResult()
        ..rules = const [
          ('timelimit', '1800'),
          ('roundtime', '1'),
          ('gametype', 'gpm_aas'),
        ];
      final oneLines = detailLines(cat, bf2, oneRound);
      expect(_line(oneLines, 'Limits'), '30 min, 1 round/map');
      expect(_line(oneLines, 'Mode'), 'Advance and Secure');

      final threeRounds = LiveResult()
        ..rules = const [
          ('roundtime', '3'),
        ];
      expect(_line(detailLines(cat, bf2, threeRounds), 'Limits'), '3 rounds/map');
    });

    test('GS1 scorelimit fallback, CTF captures, opflashpoint timeleft, and digit-only v-prefix', () {
      final halo = cat.byKey('halo')!;
      final haloCtf = LiveResult()
        ..rules = const [
          ('gametype', 'Capture the Flag'),
          ('scorelimit', '3'),
          ('gamever', '01.00.10.0621'),
        ];
      final haloLines = detailLines(cat, halo, haloCtf);
      expect(_line(haloLines, 'Limits'), '3 captures');
      expect(_line(haloLines, 'Version'), 'v01.00.10.0621');

      final haloSlayer = LiveResult()
        ..rules = const [
          ('gametype', 'Slayer'),
          ('scorelimit', '25'),
        ];
      expect(_line(detailLines(cat, halo, haloSlayer), 'Limits'), '25 frags');

      final igi2 = cat.byKey('projectigi2')!;
      final igiLive = LiveResult()..rules = const [('gamever', 'STR-1.6')];
      expect(_line(detailLines(cat, igi2, igiLive), 'Version'), 'STR-1.6');

      final ofp = cat.byKey('opflashpoint')!;
      final ofpLive = LiveResult()..rules = const [('timeleft', '18')];
      expect(_line(detailLines(cat, ofp, ofpLive), 'Limits'), '18 min left');
    });

    test('AssaultCube includes positive minutes left in Limits', () {
      final ac = cat.byKey('assaultcube')!;
      final live = LiveResult()
        ..info = const ServerRecord(
          name: 'AC Pub',
          game: 'AssaultCube',
          players: 8,
          max: 16,
          map: 'ac_desert',
          pingMs: 30,
          host: '198.51.100.9',
          port: 28763,
          version: '1.3 (P1202)',
          mode: 'Team Deathmatch',
        )
        ..rules = const [('minutes left', '11')];
      expect(_line(detailLines(cat, ac, live), 'Limits'), '11 min left');
    });

    test('Black Mesa converts mp_timelimit seconds to minutes', () {
      final bms = cat.byKey('blackmesa')!;
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '1200')]), 'Limits'), '20 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '900')]), 'Limits'), '15 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '1800')]), 'Limits'), '30 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '90')]), 'Limits'), '1.5 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '0')]), 'Limits'), 'None');
    });

    test('HLL and EAC games report Easy Anti-Cheat instead of Valve Anti-Cheat', () {
      for (final key in const ['hellletloose', 'rust', '7daystodie', 'risingstorm2', 'squad', 'postscriptum', 'sandstorm']) {
        final d = cat.byKey(key)!;
        final fromEacRaw = LiveResult()
          ..info = ServerRecord(
            name: 'EAC Server',
            game: d.name,
            players: 10,
            max: 100,
            map: 'Foy',
            pingMs: 25,
            host: '198.51.100.10',
            port: 7777,
            appId: d.steamApp,
            raw: const {'eac': '1'},
          );
        expect(_line(detailLines(cat, d, fromEacRaw), 'Anticheat'), 'Easy Anti-Cheat', reason: '$key raw eac');

        final fromVacRaw = LiveResult()
          ..info = ServerRecord(
            name: 'Legacy VAC Flag',
            game: d.name,
            players: 10,
            max: 100,
            map: 'Foy',
            pingMs: 25,
            host: '198.51.100.11',
            port: 7777,
            appId: d.steamApp,
            raw: const {'vac': '1', 'secure': '1'},
          )
          ..rules = const [('secure', '1')];
        expect(_line(detailLines(cat, d, fromVacRaw), 'Anticheat'), 'Easy Anti-Cheat', reason: '$key never VAC');
      }
    });

    test('KF2, RO2, and NS2 dedicated servers reporting serverType Listen display Dedicated across OSes', () {
      final kf2 = cat.byKey('killingfloor2')!;
      final linuxLive = LiveResult()
        ..info = const ServerRecord(
          name: 'Tripwire Official',
          game: 'Killing Floor 2',
          players: 4,
          max: 6,
          map: 'KF-BioticsLab',
          pingMs: 22,
          host: '198.51.100.20',
          port: 7777,
          appId: 232090,
          proto: 17,
          version: '1140 (P17)',
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Listen';
      expect(_line(detailLines(cat, kf2, linuxLive), 'Version'), '1140 (Linux, Dedicated, Protocol 17)');

      final winListen = LiveResult()
        ..info = linuxLive.info
        ..protocol = 17
        ..os = 'Windows'
        ..type = 'Listen';
      expect(_line(detailLines(cat, kf2, winListen), 'Version'), '1140 (Windows, Dedicated, Protocol 17)');

      final ro2 = cat.byKey('redorchestra2')!;
      final ro2Win = LiveResult()
        ..info = const ServerRecord(
          name: 'RO2 Server',
          game: 'Red Orchestra 2',
          players: 13,
          max: 64,
          map: 'TE-Apartments',
          pingMs: 30,
          host: '198.51.100.21',
          port: 7777,
          appId: 35450,
          proto: 17,
          version: '2.0.0.20 (P17)',
        )
        ..protocol = 17
        ..os = 'Windows'
        ..type = 'Listen';
      expect(_line(detailLines(cat, ro2, ro2Win), 'Version'), '2.0.0.20 (Windows, Dedicated, Protocol 17)');

      final ns2 = cat.byKey('natselection2')!;
      final ns2Linux = LiveResult()
        ..info = const ServerRecord(
          name: 'NS2 Server',
          game: 'Natural Selection 2',
          players: 20,
          max: 20,
          map: 'ns2_veil',
          pingMs: 25,
          host: '198.51.100.22',
          port: 27019,
          appId: 4920,
          proto: 17,
          version: '1.0.0.0 (P17)',
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Listen';
      final ns2Lines = detailLines(cat, ns2, ns2Linux);
      expect(_line(ns2Lines, 'Version'), 'Linux, Dedicated, Protocol 17');
      expect(_line(ns2Lines, 'Server version'), isNull);

      final ns2WithKeywords = LiveResult()
        ..info = ns2Linux.info!.copyWith(raw: const {'keywords': '347|ns2|R|1|0'})
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Listen';
      final ns2KwLines = detailLines(cat, ns2, ns2WithKeywords);
      expect(_line(ns2KwLines, 'Version'), '347 (Linux, Dedicated, Protocol 17)');
      expect(_line(ns2KwLines, 'Server version'), isNull);

      // Suppressed Steamworks dummy with protocol >= 35 must not fall back to a GoldSrc Half-Life version.
      final ark = cat.byKey('ark_evolved')!;
      final arkProto48 = LiveResult()
        ..info = const ServerRecord(
          name: 'Truncated ARK Cluster Name Without Version Suffix',
          game: 'ARK: Survival Evolved',
          players: 10,
          max: 70,
          map: 'TheIsland',
          pingMs: 30,
          host: '198.51.100.29',
          port: 27015,
          appId: 346110,
          proto: 48,
          version: '1.0.0.0 (P48)',
        )
        ..protocol = 48
        ..os = 'Linux'
        ..type = 'Dedicated';
      expect(_line(detailLines(cat, ark, arkProto48), 'Version'), 'Linux, Dedicated, Protocol 48');

      // Genuine GoldSrc/Source Listen and HLTV types remain unchanged.
      final cs16 = cat.byKey('counterstrike16')!;
      final csListen = LiveResult()
        ..info = const ServerRecord(
          name: 'Home Listen',
          game: 'Counter-Strike 1.6',
          players: 2,
          max: 8,
          map: 'de_dust2',
          pingMs: 12,
          host: '198.51.100.23',
          port: 27015,
          appId: 10,
          proto: 48,
          version: '1.1.2.7 (P48)',
        )
        ..protocol = 48
        ..os = 'Windows'
        ..type = 'Listen';
      expect(_line(detailLines(cat, cs16, csListen), 'Version'), '1.1.2.7 (Windows, Listen, Protocol 48)');

      final kf2Tv = LiveResult()
        ..info = linuxLive.info
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'HLTV';
      expect(_line(detailLines(cat, kf2, kf2Tv), 'Version'), '1140 (Linux, HLTV, Protocol 17)');
    });

    test('Protocol 17 and legacy protocols do not duplicate Server version when Version carries it', () {
      // Valheim (1.0.32 / P17)
      final valheim = cat.byKey('valheim')!;
      final valheimLive = LiveResult()
        ..info = const ServerRecord(
          name: 'Valheim Server',
          game: 'Valheim',
          players: 11,
          max: 50,
          map: 'Valheim',
          pingMs: 30,
          host: '198.51.100.30',
          port: 2456,
          appId: 892970,
          proto: 17,
          version: '1.0.0.0 (P17)',
          raw: {'keywords': 'g=1.0.32,n=42,m='},
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Dedicated';
      final valheimLines = detailLines(cat, valheim, valheimLive);
      expect(_line(valheimLines, 'Version'), '1.0.32 (Linux, Dedicated, Protocol 17)');
      expect(_line(valheimLines, 'Server version'), isNull);

      // Project Zomboid (42.23.0 / P17)
      final pz = cat.byKey('projectzomboid')!;
      final pzLive = LiveResult()
        ..info = const ServerRecord(
          name: 'PZ Server',
          game: 'Project Zomboid',
          players: 24,
          max: 120,
          map: 'Muldraugh, KY',
          pingMs: 35,
          host: '198.51.100.31',
          port: 16261,
          appId: 108600,
          proto: 17,
          version: '1.0.0.0 (P17)',
          raw: {'keywords': ';vanilla;pvp;VERSION:42.23.0'},
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Dedicated';
      final pzLines = detailLines(cat, pz, pzLive);
      expect(_line(pzLines, 'Version'), '42.23.0 (Linux, Dedicated, Protocol 17)');
      expect(_line(pzLines, 'Server version'), isNull);

      // Natural Selection 2 (347 / P17) and distinct RCON override substring check (1347 vs 347)
      final ns2 = cat.byKey('natselection2')!;
      final ns2Live = LiveResult()
        ..info = const ServerRecord(
          name: 'NS2 Server',
          game: 'Natural Selection 2',
          players: 12,
          max: 20,
          map: 'ns2_veil',
          pingMs: 25,
          host: '198.51.100.32',
          port: 27015,
          appId: 4920,
          proto: 17,
          version: '1.0.0.0 (P17)',
          raw: {'keywords': '347|ns2|R|1|0'},
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Dedicated';
      final ns2Lines = detailLines(cat, ns2, ns2Live);
      expect(_line(ns2Lines, 'Version'), '347 (Linux, Dedicated, Protocol 17)');
      expect(_line(ns2Lines, 'Server version'), isNull);

      final ns2RconLines = detailLines(cat, ns2, ns2Live, rconVersion: '1347');
      expect(_line(ns2RconLines, 'Version'), '1347 (Linux, Dedicated, Protocol 17)');
      expect(_line(ns2RconLines, 'Server version'), '347');

      // Hell Let Loose (0.1.1.0 blanked / P17)
      final hll = cat.byKey('hellletloose')!;
      final hllLive = LiveResult()
        ..info = const ServerRecord(
          name: 'HLL Server',
          game: 'Hell Let Loose',
          players: 98,
          max: 100,
          map: 'DEV_R',
          pingMs: 28,
          host: '198.51.100.33',
          port: 8888,
          appId: 686810,
          proto: 17,
          version: '0.1.1.0 (P17)',
        )
        ..protocol = 17
        ..os = 'Windows'
        ..type = 'Dedicated';
      final hllLines = detailLines(cat, hll, hllLive);
      expect(_line(hllLines, 'Version'), 'Windows, Dedicated, Protocol 17');
      expect(_line(hllLines, 'Server version'), isNull);

      // Legacy GoldSrc WON P37 and reHLDSWON below P40 must not duplicate Server version
      final hl = cat.byKey('halflife_won')!;
      final won37 = LiveResult()
        ..info = const ServerRecord(
          name: 'HL WON 1.0.0.9',
          game: 'Half-Life',
          players: 4,
          max: 16,
          map: 'crossfire',
          pingMs: 20,
          host: '198.51.100.34',
          port: 27015,
          proto: 37,
          version: '1.0.0.9 (P37)',
        )
        ..protocol = 37
        ..os = 'Windows'
        ..type = 'Dedicated';
      final won37Lines = detailLines(cat, hl, won37);
      expect(_line(won37Lines, 'Version'), '1.0.0.9 (Windows, Dedicated, Protocol 37)');
      expect(_line(won37Lines, 'Server version'), isNull);

      final rwon37 = LiveResult()
        ..info = const ServerRecord(
          name: 'reHLDSWON P37',
          game: 'Half-Life',
          players: 4,
          max: 16,
          map: 'crossfire',
          pingMs: 20,
          host: '198.51.100.35',
          port: 27015,
          proto: 37,
          version: '1.1.1.0 (reHLDSWON) (P37)',
        )
        ..protocol = 37
        ..os = 'Linux'
        ..type = 'Dedicated';
      final rwon37Lines = detailLines(cat, hl, rwon37);
      expect(_line(rwon37Lines, 'Version'), 'reHLDSWON, 1.1.1.0 (Linux, Dedicated, Protocol 37)');
      expect(_line(rwon37Lines, 'Server version'), isNull);

      // When both reHLDSWON and ReHLDS are present below P40, Version omits the A2S build so Server version stays.
      final rwonRehlds37 = LiveResult()
        ..info = rwon37.info
        ..rules = const [('rehlds_version', '3.14.0')]
        ..protocol = 37
        ..os = 'Linux'
        ..type = 'Dedicated';
      final rwonRehlds37Lines = detailLines(cat, hl, rwonRehlds37);
      expect(_line(rwonRehlds37Lines, 'Version'), 'reHLDSWON / ReHLDS 3.14.0 (Linux, Dedicated, Protocol 37)');
      expect(_line(rwonRehlds37Lines, 'Server version'), '1.1.1.0 (reHLDSWON) (P37)');

      // GoldSrc P48 and Quake 3 remain unaffected
      final cs16 = cat.byKey('counterstrike16')!;
      final cs48 = LiveResult()
        ..info = const ServerRecord(
          name: 'CS 1.6',
          game: 'Counter-Strike 1.6',
          players: 10,
          max: 32,
          map: 'de_dust2',
          pingMs: 18,
          host: '198.51.100.36',
          port: 27015,
          appId: 10,
          proto: 48,
          version: '1.1.2.7 (P48)',
        )
        ..protocol = 48
        ..os = 'Linux'
        ..type = 'Dedicated';
      final cs48Lines = detailLines(cat, cs16, cs48);
      expect(_line(cs48Lines, 'Version'), '1.1.2.7 (Linux, Dedicated, Protocol 48)');
      expect(_line(cs48Lines, 'Server version'), isNull);

      final q3 = cat.byKey('quake3')!;
      final q3Live = LiveResult()
        ..rules = const [('version', 'Q3 1.32c linux-i386'), ('protocol', '68')];
      final q3Lines = detailLines(cat, q3, q3Live);
      expect(_line(q3Lines, 'Version'), 'Q3 1.32c linux-i386');
      expect(_line(q3Lines, 'Server version'), isNull);
    });

    test('SteamSecurePolicy and antiCheatOf classify BattlEye, dual VAC, ignoreSecure, and generic anticheat', () {
      final dayz = cat.byKey('dayz')!;
      expect(steamSecurePolicy(dayz), SteamSecurePolicy.battleye);
      final dayzBe = const ServerRecord(
        name: 'DayZ BE',
        game: 'DayZ',
        players: 40,
        max: 60,
        map: 'chernarusplus',
        pingMs: 30,
        host: '198.51.100.40',
        port: 2302,
        appId: 221100,
        raw: {'secure': '1', 'vac': '1', 'keywords': 'battleye,lqs0'},
      );
      expect(antiCheatOf(dayz, info: dayzBe), 'BattlEye');
      expect(_line(detailLines(cat, dayz, LiveResult()..info = dayzBe..rules = const [('secure', '1')]), 'Anticheat'), 'BattlEye');

      final dayzNoBe = const ServerRecord(
        name: 'DayZ NoBE',
        game: 'DayZ',
        players: 10,
        max: 60,
        map: 'chernarusplus',
        pingMs: 30,
        host: '198.51.100.41',
        port: 2302,
        appId: 221100,
        raw: {'secure': '1'},
      );
      expect(antiCheatOf(dayz, info: dayzNoBe), isEmpty);
      expect(_line(detailLines(cat, dayz, LiveResult()..info = dayzNoBe), 'Anticheat'), 'None');

      final ark = cat.byKey('ark_evolved')!;
      expect(steamSecurePolicy(ark), SteamSecurePolicy.battleye);
      expect(antiCheatOf(ark, rules: const {'BATTLEYE_i': '1'}, info: const ServerRecord(name: 'ARK', game: 'ARK', players: 1, max: 70, map: 'TheIsland', pingMs: 20, host: '198.51.100.42', port: 7777, appId: 346110, raw: {'secure': '1'})), 'BattlEye');
      expect(antiCheatOf(ark, rules: const {'BATTLEYE_i': '0'}, info: const ServerRecord(name: 'ARK', game: 'ARK', players: 1, max: 70, map: 'TheIsland', pingMs: 20, host: '198.51.100.42', port: 7777, appId: 346110, raw: {'secure': '1'})), 'None');

      final arma3 = cat.byKey('arma3')!;
      expect(antiCheatOf(arma3, info: const ServerRecord(name: 'A3', game: 'Arma 3', players: 10, max: 60, map: 'Altis', pingMs: 25, host: '198.51.100.43', port: 2302, appId: 107410, raw: {'secure': '1', 'keywords': 'bt,r120'})), 'BattlEye');
      expect(antiCheatOf(arma3, info: const ServerRecord(name: 'A3', game: 'Arma 3', players: 10, max: 60, map: 'Altis', pingMs: 25, host: '198.51.100.44', port: 2302, appId: 107410, raw: {'secure': '1', 'keywords': 'bf,r120'})), 'None');

      // Dual VAC + BattlEye / PunkBuster preserved.
      final ins = cat.byKey('insurgency')!;
      expect(steamSecurePolicy(ins), SteamSecurePolicy.vac);
      final insLive = LiveResult()
        ..info = const ServerRecord(name: 'Ins', game: 'Insurgency', players: 8, max: 32, map: 'sinjar', pingMs: 20, host: '198.51.100.45', port: 27015, appId: 222880, raw: {'secure': '1'})
        ..rules = const [('sv_battleye', '1')];
      expect(_line(detailLines(cat, ins, insLive), 'Anticheat'), 'Valve Anti-Cheat, BattlEye');

      final ro2 = cat.byKey('redorchestra2')!;
      final ro2Live = LiveResult()
        ..info = const ServerRecord(name: 'RO2', game: 'Red Orchestra 2', players: 8, max: 64, map: 'TE-Apartments', pingMs: 20, host: '198.51.100.46', port: 7777, appId: 35450, raw: {'secure': '1'})
        ..rules = const [('PunkBusterLevel', '2')];
      expect(_line(detailLines(cat, ro2, ro2Live), 'Anticheat'), 'Valve Anti-Cheat, PunkBuster');

      // ignoreSecure games never label bare secure=1 as VAC.
      for (final key in const ['killingfloor2', 'projectzomboid', 'spaceengineers', 'vrising', 'valheim', 'barotrauma', 'automobilista2', 'theforest', 'mordhau']) {
        final d = cat.byKey(key)!;
        expect(steamSecurePolicy(d), SteamSecurePolicy.ignoreSecure, reason: key);
        final rec = ServerRecord(name: 'S', game: d.name, players: 2, max: 16, map: 'm', pingMs: 20, host: '198.51.100.47', port: 7777, appId: d.steamApp, raw: const {'secure': '1', 'vac': '1'});
        expect(antiCheatOf(d, info: rec), isEmpty, reason: key);
        expect(_line(detailLines(cat, d, LiveResult()..info = rec..rules = const [('secure', '1')]), 'Anticheat'), 'None', reason: key);
      }

      // Generic boolean anticheat works for Soldat, bflist BF2, and CryMP.
      final soldat = cat.byKey('soldat')!;
      expect(_line(detailLines(cat, soldat, LiveResult()..rules = const [('anticheat', 'true')]), 'Anticheat'), 'Yes');
      expect(_line(detailLines(cat, soldat, LiveResult()..rules = const [('anticheat', 'false')]), 'Anticheat'), 'None');

      final bf2 = cat.byKey('battlefield2')!;
      expect(_line(detailLines(cat, bf2, LiveResult()..rules = const [('anticheat', 'true')]), 'Anticheat'), 'Yes');
    });

    test('Version fallbacks for Q3/UrT/Xonotic/Plutonium/QW/GS3/GS1', () {
      final urt = cat.byKey('urbanterror')!;
      expect(
        _line(detailLines(cat, urt, LiveResult()..rules = const [('version', '^6S^7U.net 4.3.4')]), 'Version'),
        'SU.net 4.3.4',
      );

      final xon = cat.byKey('xonotic')!;
      final xonLive = LiveResult()
        ..info = const ServerRecord(name: 'Xon', game: 'Xonotic', players: 4, max: 16, map: 'dance', pingMs: 20, host: '198.51.100.50', port: 26000, version: '0.8.6 (P3)')
        ..rules = const [('gameversion', '806'), ('protocol', '3')];
      expect(_line(detailLines(cat, xon, xonLive), 'Version'), '0.8.6 (P3)');
      expect(_line(detailLines(cat, xon, LiveResult()..rules = const [('gameversion', '806'), ('protocol', '3')]), 'Version'), '806 (Protocol 3)');
      final xonBareProto = LiveResult()
        ..info = const ServerRecord(name: 'Xon Bare', game: 'Xonotic', players: 4, max: 16, map: 'dance', pingMs: 20, host: '198.51.100.50', port: 26000, version: 'P3')
        ..rules = const [('gameversion', '806'), ('protocol', '3')];
      expect(_line(detailLines(cat, xon, xonBareProto), 'Version'), '806 (Protocol 3)');
      final xonBareProtoNoGameVer = LiveResult()
        ..info = const ServerRecord(name: 'Xon Bare', game: 'Xonotic', players: 4, max: 16, map: 'dance', pingMs: 20, host: '198.51.100.50', port: 26000, version: 'P3');
      expect(_line(detailLines(cat, xon, xonBareProtoNoGameVer), 'Version'), 'P3');

      final bo2 = cat.byKey('callofduty_bo2')!;
      expect(_line(detailLines(cat, bo2, LiveResult()..rules = const [('revision', '5354')]), 'Version'), 'r5354');
      expect(_line(detailLines(cat, bo2, LiveResult()..rules = const [('protocol', '142')]), 'Version'), 'Protocol 142');

      final qw = cat.byKey('quakeworld')!;
      expect(_line(detailLines(cat, qw, LiveResult()..rules = const [('version', 'MVDSV 0.36')]), 'Version'), 'MVDSV 0.36');

      final crysis = cat.byKey('crysis')!;
      expect(
        _line(
          detailLines(
            cat,
            crysis,
            LiveResult()
              ..info = const ServerRecord(name: 'Cry', game: 'Crysis', players: 2, max: 32, map: 'Mesa', pingMs: 20, host: '198.51.100.51', port: 64087, version: '6156'),
          ),
          'Version',
        ),
        '6156',
      );

      final ren = cat.byKey('renegade')!;
      expect(
        _line(
          detailLines(
            cat,
            ren,
            LiveResult()
              ..info = const ServerRecord(name: 'Ren', game: 'C&C: Renegade', players: 2, max: 40, map: 'Islands', pingMs: 20, host: '198.51.100.52', port: 4848, version: '4.8'),
          ),
          'Version',
        ),
        '4.8',
      );
    });

    test('AddOns fixes: ParamRule zero guard, Zomboid mods, Unreal mutators, Alien Arena mods, CS 1.6 AMX fallback', () {
      final cs16 = cat.byKey('counterstrike16')!;
      // Disabled ParamRule ('0' / 'false') is ignored.
      expect(
        _line(detailLines(cat, cs16, LiveResult()..rules = const [('amxmodx_version', '0'), ('metamod_version', 'false')]), 'AddOns'),
        'None',
      );
      // Hidden amxmodx_version falls back to AMX Mod X when amx_nextmap is present.
      expect(
        _line(detailLines(cat, cs16, LiveResult()..rules = const [('amx_nextmap', 'de_inferno')]), 'AddOns'),
        'AMX Mod X',
      );

      final pz = cat.byKey('projectzomboid')!;
      expect(
        _line(detailLines(cat, pz, LiveResult()..rules = const [('mods', 'damnlib;storm-core;tsarslib;britta')]), 'AddOns'),
        'damnlib, storm-core, tsarslib (+1 more)',
      );
      expect(_line(detailLines(cat, pz, LiveResult()..rules = const [('mods', 'damnlib;storm-core')]), 'AddOns'), 'damnlib, storm-core');

      final aa = cat.byKey('alienarena')!;
      expect(_line(detailLines(cat, aa, LiveResult()..rules = const [('mods', '%quickweap %ctf')]), 'AddOns'), 'quickweap, ctf');

      final unreal = cat.byKey('unreal')!;
      final unrealLines = detailLines(
        cat,
        unreal,
        LiveResult()..rules = const [('Mutator', 'LowGrav'), ('Mutator', 'InstaGib')],
      );
      expect(_line(unrealLines, 'AddOns'), 'LowGrav, InstaGib');
      expect(_line(unrealLines, 'Mutators'), isNull);
    });

    test('Limits singular/plural grammar and shared baselineLimitsOf helper', () {
      final tf2 = cat.byKey('teamfortress2')!;
      expect(
        _line(
          detailLines(
            cat,
            tf2,
            LiveResult()..rules = const [('mp_timelimit', '30'), ('mp_maxrounds', '1'), ('mp_winlimit', '1'), ('mp_fraglimit', '1')],
          ),
          'Limits',
        ),
        '30 min, 1 frag, 1 win, 1 round',
      );
      expect(
        _line(
          detailLines(
            cat,
            tf2,
            LiveResult()..rules = const [('mp_maxrounds', '2'), ('mp_winlimit', '3'), ('mp_fraglimit', '20')],
          ),
          'Limits',
        ),
        '20 frags, 3 wins, 2 rounds',
      );

      final halo = cat.byKey('halo')!;
      expect(
        _line(detailLines(cat, halo, LiveResult()..rules = const [('gametype', 'CTF'), ('scorelimit', '1')]), 'Limits'),
        '1 capture',
      );

      final bf2 = cat.byKey('battlefield2')!;
      expect(
        baselineLimitsOf(
          bf2,
          const ServerRecord(
            name: 'BF2',
            game: 'Battlefield 2',
            players: 10,
            max: 64,
            map: 'karkand',
            pingMs: 25,
            host: '198.51.100.60',
            port: 16567,
            raw: {'timelimit': '1800', 'roundtime': '1'},
          ),
        ),
        '30 min, 1 round/map',
      );

      final bms = cat.byKey('blackmesa')!;
      expect(
        baselineLimitsOf(
          bms,
          const ServerRecord(
            name: 'BMS',
            game: 'Black Mesa',
            players: 4,
            max: 16,
            map: 'dm_crossfire',
            pingMs: 20,
            host: '198.51.100.61',
            port: 27015,
            raw: {'mp_timelimit': '1200', 'mp_maxrounds': '1', 'mp_fraglimit': '25'},
          ),
        ),
        '20 min, 1 round, 25 frags',
      );
    });

    test('Space Engineers and ARK report active mods in AddOns instead of None', () {
      final se = cat.byKey('spaceengineers')!;
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '17')]), 'AddOns'), '17 mods');
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '1')]), 'AddOns'), '1 mod');
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '0')]), 'AddOns'), 'None');
      final seKw = LiveResult()
        ..info = const ServerRecord(
          name: 'SE Pub',
          game: 'Space Engineers',
          players: 3,
          max: 16,
          map: 'Star System',
          pingMs: 30,
          host: '198.51.100.30',
          port: 27016,
          appId: 244850,
          raw: {'keywords': 'gamemodeS,mods:4'},
        );
      expect(_line(detailLines(cat, se, seKw), 'AddOns'), '4 mods');

      final ark = cat.byKey('ark_evolved')!;
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('HASACTIVEMODS_i', '1')]), 'AddOns'), 'Active mods');
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('HASMODS_i', '1')]), 'AddOns'), 'Active mods');
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('ModId_l', '731604991')]), 'AddOns'), 'Active mods');
      expect(
        _line(
          detailLines(cat, ark, LiveResult()..rules = const [('HASACTIVEMODS_i', '0'), ('HASMODS_i', '0'), ('ModId_l', '0')]),
          'AddOns',
        ),
        'None',
      );
    });
  });

  group('cvarRows natural sort and noise filtering', () {
    test('GoldSrc sorts keys naturally and drops empty Rust description_XX cvars', () {
      final rows = cvarRows('goldsrc', const [
        ('sc10', 'a'),
        ('sc2', 'b'),
        ('sc0', 'c'),
        ('sc1', 'd'),
        ('description_00', 'Hello Rust'),
        ('description_01', ''),
        ('description_02', '   '),
      ]);
      expect(rows.map((r) => r[1]).toList(), ['description_00', 'sc0', 'sc1', 'sc2', 'sc10']);
    });

    test('Q3 drops empty challenge cvar while keeping non-empty challenge', () {
      final rows = cvarRows('q3', const [
        ('sv_hostname', 'Arena'),
        ('challenge', ''),
        ('Challenge', '   '),
        ('mapname', 'q3dm17'),
      ]);
      expect(rows.map((r) => r[1]).toList(), ['sv_hostname', 'mapname']);

      final kept = cvarRows('q3', const [
        ('challenge', 'abc123'),
      ]);
      expect(kept.map((r) => r[1]).toList(), ['challenge']);
    });
  });

  group('AutoRetry capacity and bot-slot safety', () {
    test('never joins on 0 / 0 unknown capacity', () {
      final ar = AutoRetry();
      expect(ar.tick('0 / 0'), isFalse);
      expect(ar.on, isTrue);
    });

    test('joins on Space Engineers 0 (39) / 30 and 12 (51) / 30, waits on 30 (69) / 30 and 8 (16) / 16', () {
      final ar1 = AutoRetry();
      expect(ar1.tick('8 (16) / 16'), isFalse);
      expect(ar1.tick('30 (69) / 30'), isFalse);
      expect(ar1.on, isTrue);
      expect(ar1.tick('0 (39) / 30'), isTrue);
      expect(ar1.on, isFalse);

      final ar2 = AutoRetry();
      expect(ar2.tick('12 (51) / 30'), isTrue);
      expect(ar2.on, isFalse);
    });
  });

  group('JoinTemplates.isBaseFolder and game YAML metadata', () {
    test('recognizes declared d.folders and expanded Q3/GoldSrc base folders', () {
      const expectedTrue = <(String, String)>[
        ('counterstrike_go', 'csgo'),
        ('blackmesa', 'bms'),
        ('garrysmod', 'garrysmod'),
        ('killingfloor2', 'kf2'),
        ('nmrih', 'nmrih'),
        ('left4dead', 'left4dead'),
        ('left4dead2', 'left4dead2'),
        ('dinodday', 'dinodday'),
        ('risingstorm2', 'rs2'),
        ('quakelive', 'baseq3'),
        ('spaceengineers', 'Space Engineers'),
        ('spaceengineers', 'spaceengineers'),
        ('jediknight2', 'base'),
        ('jediknight2', 'basejk'),
        ('jediknight2', 'basemv'),
        ('eliteforce', 'baseef'),
        ('eliteforce2', 'base'),
        ('rtcw', 'main'),
        ('wolfenstein_et', 'etmain'),
        ('warsow', 'basewsw'),
        ('warfork', 'basewf'),
        ('openarena', 'baseoa'),
        ('padman', 'wop'),
        ('smokinguns', 'smokinguns'),
        ('rust', 'rust'),
        ('dayz', 'dayz'),
        ('arma3', 'Arma3'),
        ('vrising', 'V Rising'),
        ('barotrauma', 'Barotrauma'),
        ('hellletloose', 'hlldir'),
        ('arma2', 'arma2arrowpc'),
        ('mordhau', 'mordhau'),
        ('natselection2', 'Natural Selection 2'),
        ('redorchestra2', 'ro2'),
      ];
      for (final (key, folder) in expectedTrue) {
        final d = cat.byKey(key)!;
        expect(jt.isBaseFolder(d, folder), isTrue, reason: '$key / $folder');
        expect(jt.isBaseFolder(d, 'custom_mod_xyz'), isFalse, reason: '$key / custom_mod_xyz');
      }
      expect(jt.isBaseFolder(cat.byKey('jediknight2'), 'japlus'), isFalse);
      expect(jt.isBaseFolder(cat.byKey('quake3'), 'osp'), isFalse);
      expect(jt.isBaseFolder(cat.byKey('halflife_steam'), 'cstrike'), isFalse);
    });

    test('Halo: Combat Evolved metadata, template key, and icon lookup', () {
      final halo = cat.byKey('halo')!;
      expect(halo.name, 'Halo: Combat Evolved');
      expect(halo.titles, containsAll(<String>['halo', 'halo combat evolved', 'halo 1']));
      expect(halo.templateKey, 'HALO');
      expect(jt.keyFor(halo).$1, 'HALO');
      final icons = GameIcons(cat);
      expect(icons.of('Halo: Combat Evolved'), 'halo');
    });

    test('BF2 mod names and new game YAML mode tables', () {
      final bf2 = cat.byKey('battlefield2')!;
      expect(jt.modNameFor(bf2, 'aix2'), 'Allied Intent Extended');
      expect(jt.modNameFor(bf2, 'aix'), 'Allied Intent Extended');
      expect(jt.modNameFor(bf2, 'bf2all64'), 'BF2 All64');
      expect(jt.modNameFor(bf2, 'bf2rw'), 'BF2 Real War');
      expect(jt.modNameFor(bf2, 'bf2sf64'), 'Special Forces 64');
      expect(jt.modNameFor(bf2, 'naw'), 'Nations at War');
      expect(jt.modNameFor(bf2, 'ap'), 'Alpha Project');
      expect(jt.modNameFor(bf2, 'bf2ram'), 'BF2 RAM');
      expect(jt.modNameFor(bf2, '64coop20ya'), '64-Player Coop 20th Anniversary');

      expect(cat.byKey('jediknight2')!.modes?['8'], 'Capture the Ysalamiri');
      expect(cat.byKey('jediacademy')!.modes?['7'], 'Siege');
      expect(cat.byKey('openarena')!.modes?['11'], 'Double Domination');
      expect(cat.byKey('openarena')!.modes?['13'], 'Possession');
      expect(cat.byKey('padman')!.modes?['6'], 'Capture the Lolly');
      expect(cat.byKey('smokinguns')!.modes?['5'], 'Bank Robbery');
      expect(cat.byKey('q3rally')!.modes?['0'], 'Racing');
      expect(cat.byKey('eliteforce2')!.modes?['0'], 'Holomatch');
      expect(cat.byKey('warfork')!.modes?['ca'], 'Clan Arena');
      expect(cat.byKey('warfork')!.modes?['duel_ranked'], 'Ranked Duel');
      expect(cat.byKey('dinodday')!.modes?['koth'], 'King of the Hill');
      expect(cat.byKey('battlefield2')!.modes?['gpm_aas'], 'Advance and Secure');
      expect(cat.byKey('battlefield2')!.modes?['gpm_cnc'], 'Command & Control');

      final cod4 = cat.byKey('callofduty4')!;
      for (final (slug, want) in const [
        ('surv', 'Survival'),
        ('SURV', 'Survival'),
        ('cj', 'CodJumper'),
        ('ftag', 'Freeze Tag'),
        ('deathrun', 'Deathrun'),
        ('hns', 'Hide and Seek'),
        ('sr', 'Speedrun'),
        ('oitc', 'One in the Chamber'),
        ('gg', 'Gun Game'),
      ]) {
        expect(tableMode(cod4, slug), want, reason: 'cod4 mode=$slug');
      }

      final ut99 = cat.byKey('ut99')!;
      expect(tableMode(ut99, 'NewCTF'), 'Capture The Flag');
      expect(tableMode(ut99, 'AssignedTeamsNewCTF'), 'Capture The Flag');
      expect(tableMode(ut99, 'NewTDM'), 'Team Deathmatch');
      expect(tableMode(ut99, 'AssignedTeamsNewTDM'), 'Team Deathmatch');
    });

    test('stripStdioVersion, Q3 Quake3Arena, Q2 mods/banners, and CS:S csso presentation', () {
      expect(stripStdioVersion('1.1.2.7/Stdio'), '1.1.2.7');
      expect(stripStdioVersion('1.1.2.7/Stdio (P48)'), '1.1.2.7 (P48)');
      expect(stripStdioVersion('1.1.2.2/Stdio'), '1.1.2.2');
      expect(stripStdioVersion('1.0.0.3/Stdio'), '1.0.0.3');
      expect(stripStdioVersion('1.1.2.7/stdio (reHLDSWON) (P48)'), '1.1.2.7 (reHLDSWON) (P48)');
      expect(stripStdioVersion('1.1.2.7/StdioExtra'), '1.1.2.7/StdioExtra');

      final stdioRow = ServerRow(name: 'CS Pub', game: 'Counter-Strike 1.6', version: '1.1.2.7/Stdio (P48)', folder: 'cstrike');
      final plainRow = ServerRow(name: 'CS Plain', game: 'Counter-Strike 1.6', version: '1.1.2.7 (P48)', folder: 'cstrike');
      expect(stdioRow.versionFold, plainRow.versionFold);
      expect((ServerFilter()..version = '1.1.2.7 (P48)').match(stdioRow, cat), isTrue);
      expect((ServerFilter()..version = '1.1.2.7/Stdio (P48)').match(stdioRow, cat), isTrue);
      expect((ServerFilter()..version = '1.1.2.7/Stdio (P48)').match(plainRow, cat), isTrue);

      final q3 = cat.byKey('quake3')!;
      expect(jt.isBaseFolder(q3, 'Quake3Arena'), isTrue);
      expect(jt.isBaseFolder(q3, 'baseq3'), isTrue);
      expect(
        gameCell(ServerRow(name: 'Q3 Stock', game: 'Quake 3 Arena', folder: 'Quake3Arena'), cat),
        'Quake 3 Arena',
      );

      expect(cleanQ2Version('q2proded r1~6ac4e22 Dec 12 2026 Linux ar'), 'Q2PRO r1~6ac4e22');
      expect(cleanQ2Version('q2proded v1.14.0 Dec 31 2026 Linux x86_6'), 'Q2PRO v1.14.0');
      expect(cleanQ2Version('q2pro r3845 x86_64 Linux'), 'Q2PRO r3845');
      expect(cleanQ2Version('Q2DOS 3.24 x64 May  6 2026 Win32 DEBUG'), 'Q2DOS 3.24');
      expect(cleanQ2Version('R1Q2 b8012 x86 Sep 13 2011 Win32 RELEASE'), 'R1Q2 b8012');
      expect(cleanQ2Version('Yamagi Quake II v8.41 amd64 Linux'), 'Yamagi Q2 v8.41');
      expect(cleanQ2Version('3.21+r0.16 i386 Nov 6 2005 Linux'), '3.21+r0.16');
      expect(cleanQ2Version('custom-q2-build'), 'custom-q2-build');

      for (final (folder, want) in const [
        ('action', 'Quake 2 - Action'),
        ('dday', 'Quake 2 - D-Day: Normandy'),
        ('gloom', 'Quake 2 - Gloom'),
        ('opentdm', 'Quake 2 - OpenTDM'),
        ('openffa', 'Quake 2 - OpenFFA'),
        ('chaos', 'Quake 2 - Chaos DM'),
        ('lox', 'Quake 2 - LOX'),
        ('weapons', 'Quake 2 - Weapons Factory'),
        ('xatrix', 'Quake 2 - The Reckoning'),
        ('baseq2', 'Quake 2'),
      ]) {
        expect(
          gameCell(ServerRow(name: 'Q2', game: 'Quake 2', folder: folder), cat),
          want,
          reason: 'Q2 folder=$folder',
        );
      }
      for (final (folder, want) in const [
        ('q3ut4', 'Quake 3 Arena - Urban Terror'),
        ('truecombat', 'Quake 3 Arena - True Combat'),
        ('westernq3', 'Quake 3 Arena - Western Quake 3'),
        ('wfa', 'Quake 3 Arena - Weapons Factory Arena'),
      ]) {
        expect(
          gameCell(ServerRow(name: 'Q3', game: 'Quake 3 Arena', folder: folder), cat),
          want,
          reason: 'Q3 folder=$folder',
        );
      }
      final hlSteam = cat.byKey('halflife_steam')!;
      expect(jt.modNameFor(hlSteam, 'rewolf'), 'Gunman Chronicles');
      expect(jt.modNameFor(hlSteam, 'zp'), 'Zombie Panic');
      expect(jt.modNameFor(hlSteam, 'csv15'), 'Counter-Strike 1.5');
      expect(jt.modNameFor(cat.byKey('halflife_won')!, 'rewolf'), 'Gunman Chronicles');
      expect(jt.modNameFor(cat.byKey('halflife_won')!, 'zp'), 'Zombie Panic');
      expect(jt.modNameFor(cat.byKey('halflife_won')!, 'csv15'), 'Counter-Strike 1.5');
      final q2Row = ServerRow(name: 'Q2 Pro', game: 'Quake 2', version: 'q2proded r1~6ac4e22 Dec 12 2026 Linux ar');
      expect(q2Row.versionFold, sortFold('Q2PRO r1~6ac4e22'));
      expect((ServerFilter()..version = 'Q2PRO r1~6ac4e22').match(q2Row, cat), isTrue);
      expect((ServerFilter()..version = 'q2proded r1~6ac4e22 Dec 12 2026 Linux ar').match(q2Row, cat), isTrue);

      final css = cat.byKey('cs_source')!;
      expect(jt.isBaseFolder(css, 'cstrike'), isTrue);
      expect(jt.isBaseFolder(css, 'csso'), isFalse);
      expect(jt.isBaseFolder(css, 'cspromod'), isFalse);
      expect(jt.modNameFor(css, 'csso'), 'Counter-Strike: Source Offensive');
      expect(jt.modNameFor(css, 'cspromod'), 'CSPromod');
      expect(
        gameCell(ServerRow(name: 'CS:SO', game: 'Counter-Strike: Source', folder: 'csso'), cat),
        'Counter-Strike: Source - Counter-Strike: Source Offensive',
      );
      expect(
        gameCell(ServerRow(name: 'CSPromod', game: 'Counter-Strike: Source', folder: 'cspromod'), cat),
        'Counter-Strike: Source - CSPromod',
      );
      expect(
        gameCell(ServerRow(name: 'CS:S', game: 'Counter-Strike: Source', folder: 'cstrike'), cat),
        'Counter-Strike: Source',
      );

      // GAME-1/2: mode tables for KF1, BF3/BF4/BC2, UT3, UT2003, Warsow, MoHAA, MoHPA.
      expect(tableMode(cat.byKey('killingfloor')!, 'KFGameType'), 'Survival');
      expect(tableMode(cat.byKey('battlefield3')!, 'ConquestLarge0'), 'Conquest Large');
      expect(tableMode(cat.byKey('battlefield4')!, 'Elimination0'), 'Defuse');
      expect(tableMode(cat.byKey('battlefield_bc2')!, 'SQDM'), 'Squad Deathmatch');
      expect(tableMode(cat.byKey('ut3')!, 'UTGameContent.UTVehicleCTFGame_Content'), 'Vehicle CTF');
      expect(tableMode(cat.byKey('ut2003')!, 'xDoubleDom'), 'Double Domination');
      expect(tableMode(cat.byKey('warsow')!, 'ca'), 'Clan Arena');
      expect(tableMode(cat.byKey('moh_allied')!, '4'), 'Objective');
      expect(tableMode(cat.byKey('moh_pacific')!, '6'), 'Invader');

      // GAME-3: gameCell uses mod tables for BF1942/BF2/BF2142/BFV, Doom 3, Q4, ETQW, QW and suppresses vanilla base folders.
      expect(gameCell(ServerRow(name: 'BF2', game: 'Battlefield 2', folder: 'fh2'), cat), 'Battlefield 2 - Forgotten Hope 2');
      expect(gameCell(ServerRow(name: 'BF2', game: 'Battlefield 2', folder: 'bf2'), cat), 'Battlefield 2');
      expect(gameCell(ServerRow(name: 'BF1942', game: 'Battlefield 1942', folder: 'dc_final'), cat), 'Battlefield 1942 - Desert Combat (Final)');
      expect(gameCell(ServerRow(name: 'BF1942', game: 'Battlefield 1942', folder: 'bf1942'), cat), 'Battlefield 1942');
      expect(gameCell(ServerRow(name: 'Q4', game: 'Quake 4', folder: 'q4max'), cat), 'Quake 4 - Q4MAX');
      expect(gameCell(ServerRow(name: 'Q4', game: 'Quake 4', folder: 'q4base'), cat), 'Quake 4');
      expect(gameCell(ServerRow(name: 'QW', game: 'QuakeWorld', folder: 'fortress'), cat), 'QuakeWorld - Fortress');
      expect(gameCell(ServerRow(name: 'QW', game: 'QuakeWorld', folder: 'qw'), cat), 'QuakeWorld');

      // GAME-5: steamUrl supports bracketed IPv6 and rejects malformed IPv6/zone IDs.
      final cs16 = cat.byKey('counterstrike16')!;
      expect(steamUrl(cs16, cs16.name, '2001:db8::1', 27015), 'steam://connect/[2001:db8::1]:27015');
      expect(steamUrl(cs16, cs16.name, '2001:db8::1%eth0', 27015), isNull);
      expect(steamUrlRx.hasMatch('steam://connect/[2001:db8::1]:27015/pw1'), isTrue);

      // GAME-6: Wolf:ET, Jedi Academy, and CoD4 live mod display names.
      expect(jt.modNameFor(cat.byKey('wolfenstein_et')!, 'silent'), 'silEnT Mod');
      expect(jt.modNameFor(cat.byKey('wolfenstein_et')!, 'nitmod'), 'N!tmod');
      expect(jt.modNameFor(cat.byKey('wolfenstein_et')!, 'legacy'), 'ET: Legacy');
      expect(jt.modNameFor(cat.byKey('jediacademy')!, 'mbii'), 'Movie Battles II');
      expect(jt.modNameFor(cat.byKey('jediacademy')!, 'japlus'), 'JA+');
      expect(jt.modNameFor(cat.byKey('jediacademy')!, 'japro'), 'JAPro');
      expect(jt.modNameFor(cat.byKey('callofduty4')!, 'mods/codjumper'), 'CodJumper');
      expect(jt.modNameFor(cat.byKey('callofduty4')!, 'mods/rotu'), 'Reign of the Undead');

      // GAME-7: no duplicate keywords across cleaned pairs, and moh_airborne uses UE3 URL fallback join arg.
      expect(cat.byKey('doom')!.titles, isNot(contains('odamex')));
      expect(cat.byKey('doom')!.titles, isNot(contains('zandronum')));
      expect(cat.byKey('quakeworld')!.titles, isNot(contains('quake 1')));
      expect(cat.byKey('redm')!.titles, isNot(contains('cfx')));
      expect(cat.byKey('moh_airborne')!.joinArgs, ['<ADDRPORT>']);
    });

    test('Project Zomboid B42 AddOns, PvP/Whitelist/Last wipe, version fallback, and chunked description cleanup', () {
      final pz = cat.byKey('projectzomboid')!;

      // Build 42 leading backslashes, workshop prefixes, dedupe, and true modCount.
      final moddedLive = LiveResult()
        ..info = const ServerRecord(
          name: 'PZ Modded',
          game: 'Project Zomboid',
          players: 34,
          max: 124,
          map: 'Schniedelville MP;Schniedelvill',
          pingMs: 30,
          host: '198.51.100.70',
          port: 16261,
          appId: 108600,
          proto: 17,
          version: '1.0.0.0 (P17)',
          raw: {'keywords': ';modded;pvp;closed'},
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Dedicated'
        ..rules = const [
          ('mods', r'storm-core-b42;\StarlitLibrary;12345\BF_Monitor;\starlitlibrary;99999;\TryhonestyTiles'),
          ('modCount', '69'),
          ('pvp', '1'),
          ('open', '0'),
          ('lastWipe', '1797264129'),
          ('version', '42.23.0'),
        ];
      final lines = detailLines(cat, pz, moddedLive);
      expect(_line(lines, 'Friendly Fire'), isNull);
      expect(_line(lines, 'PvP'), 'Yes');
      expect(_line(lines, 'Whitelist'), 'Yes');
      expect(_line(lines, 'Last wipe'), '2026-12-14');
      expect(_line(lines, 'AddOns'), 'storm-core-b42, StarlitLibrary, BF_Monitor (+66 more)');
      expect(_line(lines, 'Version'), '42.23.0 (Linux, Dedicated, Protocol 17)');

      // Fewer than 3 preview items with larger modCount still computes overflow from displayed count.
      expect(
        _line(
          detailLines(
            cat,
            pz,
            LiveResult()..rules = const [('mods', r'\StarlitLibrary;12345\Foo'), ('modCount', '218')],
          ),
          'AddOns',
        ),
        'StarlitLibrary, Foo (+216 more)',
      );

      // Empty preview with positive modCount, zero modCount, and keyword-only modded fallback.
      expect(_line(detailLines(cat, pz, LiveResult()..rules = const [('modCount', '1')]), 'AddOns'), '1 mod');
      expect(_line(detailLines(cat, pz, LiveResult()..rules = const [('modCount', '42')]), 'AddOns'), '42 mods');
      expect(
        _line(
          detailLines(
            cat,
            pz,
            LiveResult()
              ..info = const ServerRecord(
                name: 'PZ Vanilla',
                game: 'Project Zomboid',
                players: 10,
                max: 50,
                map: 'Muldraugh, KY',
                pingMs: 25,
                host: '198.51.100.71',
                port: 16261,
                appId: 108600,
                raw: {'keywords': ';modded'},
              )
              ..rules = const [('modCount', '0'), ('pvp', '0'), ('open', '1'), ('lastWipe', '0')],
          ),
          'AddOns',
        ),
        'None',
      );
      final kwOnlyLive = LiveResult()
        ..info = const ServerRecord(
          name: 'PZ Baseline',
          game: 'Project Zomboid',
          players: 10,
          max: 50,
          map: 'Muldraugh, KY',
          pingMs: 25,
          host: '198.51.100.72',
          port: 16261,
          appId: 108600,
          raw: {'keywords': ';modded;pvp;closed'},
        );
      final kwLines = detailLines(cat, pz, kwOnlyLive);
      expect(_line(kwLines, 'AddOns'), 'Active mods');
      expect(_line(kwLines, 'PvP'), 'Yes');
      expect(_line(kwLines, 'Whitelist'), 'Yes');
      expect(_line(kwLines, 'Last wipe'), isNull);

      // Invalid/out-of-range lastWipe is hidden; open=1 hides Whitelist; pvp=0 shows No.
      final pveLines = detailLines(
        cat,
        pz,
        LiveResult()..rules = const [('pvp', '0'), ('open', '1'), ('lastWipe', '9999999999999')],
      );
      expect(_line(pveLines, 'PvP'), 'No');
      expect(_line(pveLines, 'Whitelist'), isNull);
      expect(_line(pveLines, 'Last wipe'), isNull);

      // Chunked description:1/10..10/10 sorted numerically (10 after 9, not before 2) and rich-text cleaned.
      final chunkedRules = <(String, String)>[
        ('description:10/10', ' <3 tail'),
        ('description:2/10', 'B<LINE><RGB:1,0.5,0>World'),
        ('description:1/10', '<H1><CENTRE>Hello '),
        for (var i = 3; i <= 9; i++) ('description:$i/10', ' c$i'),
        ('pvp', '1'),
      ];
      final pzCvars = cvarRows('goldsrc', chunkedRules, gameKey: 'projectzomboid');
      expect(pzCvars.map((r) => r[1]).toList(), ['description', 'pvp']);
      expect(pzCvars.first[2], 'Hello B World c3 c4 c5 c6 c7 c8 c9 <3 tail');

      // Tag and literal \n straddling chunk boundary, plus missing chunk ellipsis.
      final partialRules = <(String, String)>[
        ('description:1/3', r'<SIZE:small>Alpha\'),
        ('description:2/3', 'nBeta<BR><IMAGE:media/ui/x.png>Gamma'),
      ];
      final partialCvars = cvarRows('goldsrc', partialRules, gameKey: 'projectzomboid');
      expect(partialCvars.single[1], 'description');
      expect(partialCvars.single[2], 'Alpha Beta Gamma ...');

      // Partial description near max length never splits a UTF-16 surrogate pair.
      final surrogateChunk = '${'a' * 996}\u{1F525}';
      final surrCvars = cvarRows('goldsrc', [('description:1/2', surrogateChunk)], gameKey: 'projectzomboid');
      expect(surrCvars.single[2], '${'a' * 996}...');

      // Non-PZ games keep raw description chunks untouched.
      final otherCvars = cvarRows('goldsrc', partialRules, gameKey: 'counterstrike16');
      expect(otherCvars.map((r) => r[1]).toList(), ['description:1/3', 'description:2/3']);
    });

    test('Unturned BattlEye BEy/BEn detection and Unity/base64 cvar cleanup', () {
      final ut = cat.byKey('unturned')!;
      ServerRecord utRec(String kw) => ServerRecord(
        name: 'Unturned Pub',
        game: 'Unturned',
        players: 12,
        max: 24,
        map: 'PEI',
        pingMs: 25,
        host: '198.51.100.80',
        port: 27015,
        appId: 304930,
        raw: {'secure': '1', 'keywords': kw},
      );

      expect(antiCheatOf(ut, info: utRec('PVE,CHn,NRM,2Pp,WSy,F2P,BEy')), 'BattlEye');
      expect(antiCheatOf(ut, info: utRec('PVP,CHy,EZY,2Pp,BEn')), 'None');
      expect(antiCheatOf(ut, info: utRec('PVE,BEyond,unbey')), isEmpty);
      expect(antiCheatOf(ut, info: utRec('PVE,Custom bey word,BEn')), 'None');
      expect(antiCheatOf(ut, info: utRec('PVE,CHn')), isEmpty);
      expect(antiCheatOf(ut, rules: const {'keywords': ''}, info: utRec('PVP,BEy')), 'BattlEye');
      expect(
        _line(detailLines(cat, ut, LiveResult()..info = utRec('PVP,BEy')), 'Anticheat'),
        'BattlEye',
      );
      expect(_line(detailLines(cat, ut, LiveResult()..info = utRec('PVP,BEy')), 'Friendly Fire'), isNull);

      // Continuous base64 split across chunks + Unity markup in Browser_Desc_Hint.
      const fullText = '<color=#FFFFFF><b>Welcome</b></color><br>Line Two \u4E2D\u6587';
      final b64 = base64.encode(utf8.encode(fullText));
      final splitAt = b64.length ~/ 2;
      final utCvars = cvarRows(
        'goldsrc',
        [
          ('Browser_Desc_Hint', '<mark=#33CC33><color=#FFFFFF><size=18><b>Hint Text</b></si'),
          ('Browser_Desc_Full_Count', '2'),
          ('Browser_Desc_Full_Line_1', b64.substring(splitAt)),
          ('Browser_Desc_Full_Line_0', b64.substring(0, splitAt)),
          ('rocketplugins', 'Kits'),
        ],
        gameKey: 'unturned',
      );
      expect(utCvars.map((r) => r[1]).toList(), ['Browser_Desc_Full', 'Browser_Desc_Hint', 'rocketplugins']);
      expect(utCvars[0][2], 'Welcome Line Two \u4E2D\u6587');
      expect(utCvars[1][2], 'Hint Text');

      // Independently padded base64 chunks also decode cleanly.
      final part0 = base64.encode(utf8.encode('<b>Part1'));
      final part1 = base64.encode(utf8.encode('</b><br>Part2'));
      final paddedCvars = cvarRows(
        'goldsrc',
        [
          ('Browser_Desc_Full_Line_0', part0),
          ('Browser_Desc_Full_Line_1', part1),
        ],
        gameKey: 'unturned',
      );
      expect(paddedCvars.single[1], 'Browser_Desc_Full');
      expect(paddedCvars.single[2], 'Part1 Part2');

      // Continuous base64 split right before trailing '=' padding ('SGk' + '=').
      final padSplitCvars = cvarRows(
        'goldsrc',
        const [
          ('Browser_Desc_Full_Count', '2'),
          ('Browser_Desc_Full_Line_0', 'SGk'),
          ('Browser_Desc_Full_Line_1', '='),
        ],
        gameKey: 'unturned',
      );
      expect(padSplitCvars.single[1], 'Browser_Desc_Full');
      expect(padSplitCvars.single[2], 'Hi');

      // Independently tested binary NUL rejection, invalid UTF-8 rejection, and out-of-range index omission.
      final binaryB64 = base64.encode(const [0x00, 0x01, 0x02, 0x41]);
      final badUtf8B64 = base64.encode(const [0xFF, 0xFE, 0xFD]);
      expect(
        cvarRows('goldsrc', [('Browser_Desc_Full_Count', '1'), ('Browser_Desc_Full_Line_0', binaryB64), ('ok', '1')], gameKey: 'unturned')
            .map((r) => r[1])
            .toList(),
        ['ok'],
      );
      expect(
        cvarRows('goldsrc', [('Browser_Desc_Full_Count', '1'), ('Browser_Desc_Full_Line_0', badUtf8B64), ('ok', '1')], gameKey: 'unturned')
            .map((r) => r[1])
            .toList(),
        ['ok'],
      );
      expect(
        cvarRows('goldsrc', [('Browser_Desc_Full_Line_9999', '!!!'), ('ok', '1')], gameKey: 'unturned')
            .map((r) => r[1])
            .toList(),
        ['ok'],
      );
      // Duplicate standalone Browser_Desc_Full rows collapse cleanly.
      final dupUtStandalone = cvarRows(
        'goldsrc',
        const [
          ('Browser_Desc_Full', '<b>First</b>'),
          ('Browser_Desc_Full', '<color=#ff0000>Second</color>'),
        ],
        gameKey: 'unturned',
      );
      expect(dupUtStandalone.length, 1);
      expect(dupUtStandalone.single[2], 'First');
    });

    test('Barotrauma friendlyfireenabled and contentpackage/packagecount AddOns', () {
      final baro = cat.byKey('barotrauma')!;
      const h = '0123456789ABCDEF0123456789ABCDEF';
      final moddedLive = LiveResult()
        ..info = const ServerRecord(
          name: 'Baro Modded',
          game: 'Barotrauma',
          players: 6,
          max: 16,
          map: 'Campaign',
          pingMs: 25,
          host: '198.51.100.81',
          port: 27015,
          appId: 602960,
        )
        ..rules = const [
          ('friendlyfireenabled', 'True'),
          ('packagecount', '34'),
          ('contentpackage0', 'Vanilla,$h,0'),
          ('contentpackage1', 'LuaCsForBarotrauma,$h,2559634234'),
          ('contentpackage2', 'Barotrauma, Enhanced,$h,123456'),
          ('contentpackage3', 'Neurotrauma,$h,2776270649'),
          ('contentpackage4', 'ExtraMod,$h,999999'),
        ];
      final moddedLines = detailLines(cat, baro, moddedLive);
      expect(_line(moddedLines, 'Friendly Fire'), 'Yes');
      expect(
        _line(moddedLines, 'AddOns'),
        'LuaCsForBarotrauma, Barotrauma, Enhanced, Neurotrauma (+30 more)',
      );

      // False FF and Vanilla-only packagecount=1 report Friendly Fire: No and AddOns: None.
      final vanillaLive = LiveResult()
        ..rules = const [
          ('friendlyfireenabled', 'False'),
          ('packagecount', '1'),
          ('contentpackage0', 'Vanilla,$h,0'),
        ];
      final vanillaLines = detailLines(cat, baro, vanillaLive);
      expect(_line(vanillaLines, 'Friendly Fire'), 'No');
      expect(_line(vanillaLines, 'AddOns'), 'None');

      // Missing friendlyfireenabled omits Friendly Fire; custom core package is preserved.
      final customCore = LiveResult()
        ..rules = const [
          ('packagecount', '4'),
          ('contentpackage0', 'CustomCore,$h,100'),
          ('contentpackage1', 'Vanilla Plus,$h,101'),
          ('contentpackage2', 'ModB,$h,102'),
          ('contentpackage3', 'ModC,$h,103'),
        ];
      final customLines = detailLines(cat, baro, customCore);
      expect(_line(customLines, 'Friendly Fire'), isNull);
      expect(_line(customLines, 'AddOns'), 'CustomCore, Vanilla Plus, ModB (+1 more)');

      // Count-only fallback: packagecount=13 shows neutral "13 packages", packagecount=1 stays None.
      expect(_line(detailLines(cat, baro, LiveResult()..rules = const [('packagecount', '13')]), 'AddOns'), '13 packages');
      expect(_line(detailLines(cat, baro, LiveResult()..rules = const [('packagecount', '1')]), 'AddOns'), 'None');
    });

    test('Friendly Fire Not set omitted on non-Source Steamworks games and CS2, preserved on GoldSrc/Source', () {
      for (final key in const [
        'hellletloose',
        'counterstrike2',
        'dayz',
        'rust',
        'arma3',
        'unturned',
        'vrising',
        '7daystodie',
        'valheim',
        'barotrauma',
      ]) {
        final d = cat.byKey(key)!;
        expect(_line(detailLines(cat, d, LiveResult()), 'Friendly Fire'), isNull, reason: key);
      }

      // Classic GoldSrc/Source keep Not set when rules omit mp_friendlyfire and show Yes/No when sent.
      for (final key in const ['counterstrike16', 'halflife_steam', 'teamfortress2', 'cs_source', 'left4dead2']) {
        final d = cat.byKey(key)!;
        expect(_line(detailLines(cat, d, LiveResult()), 'Friendly Fire'), 'Not set', reason: '$key missing');
        expect(
          _line(detailLines(cat, d, LiveResult()..rules = const [('mp_friendlyfire', '0')]), 'Friendly Fire'),
          'No',
          reason: '$key off',
        );
      }
    });

    test('Rust and V Rising cvarRows reassemble descriptions cleanly and hide V Rising settings blobs', () {
      // Empty single-digit description_0 dropped even without gameKey.
      final genericRows = cvarRows('goldsrc', const [
        ('description_0', ''),
        ('description_00', 'KeepMe'),
        ('description_01', ''),
      ]);
      expect(genericRows.map((r) => r[1]).toList(), ['description_00']);

      // Rust reassembles description_0..N in numeric order, unescapes \n and \t, drops empty chunks.
      final rustRows = cvarRows(
        'goldsrc',
        const [
          ('description_10', r'!\tEnd'),
          ('description_2', r'ld\nLine2'),
          ('description_00', 'Hel'),
          ('description_01', 'lo Wor'),
          ('description_03', ''),
          ('description_04', ''),
          ('description_05', ''),
          ('description_06', ''),
          ('description_07', ''),
          ('description_08', ''),
          ('description_09', ''),
          ('world.seed', '12345'),
        ],
        gameKey: 'rust',
      );
      expect(rustRows.map((r) => r[1]).toList(), ['description', 'world.seed']);
      expect(rustRows.first[2], 'Hello World Line2! End');

      // Rust missing interior chunk appends ellipsis without losing text.
      final rustPartial = cvarRows(
        'goldsrc',
        const [
          ('description_00', 'Alpha'),
          ('description_02', 'Gamma'),
        ],
        gameKey: 'rust',
      );
      expect(rustPartial.single[1], 'description');
      expect(rustPartial.single[2], 'AlphaGamma ...');

      // Rust whitespace-only interior chunk preserves word boundary, and duplicate standalone descriptions collapse.
      final rustSpaceChunk = cvarRows(
        'goldsrc',
        const [
          ('description_00', 'Hello'),
          ('description_01', ' '),
          ('description_02', 'World'),
        ],
        gameKey: 'rust',
      );
      expect(rustSpaceChunk.single[2], 'Hello World');

      final rustDupStandalone = cvarRows(
        'goldsrc',
        const [
          ('description', r'First\nLine'),
          ('description', r'Raw\tDuplicate'),
        ],
        gameKey: 'rust',
      );
      expect(rustDupStandalone.length, 1);
      expect(rustDupStandalone.single[2], 'First Line');

      // V Rising reassembles desc0..N, strips Unity markup, hides settings0..N blobs, keeps real settings keys.
      final vrRows = cvarRows(
        'goldsrc',
        const [
          ('settings0', 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'),
          ('settings11', 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'),
          ('settingsVersion', '3'),
          ('blood-bound-enabled', '1'),
          ('desc2', '</b> Server'),
          ('desc0', '<color=#FFFFFF><b>Vam'),
          ('desc1', 'pire'),
        ],
        gameKey: 'vrising',
      );
      expect(vrRows.map((r) => r[1]).toList(), ['blood-bound-enabled', 'description', 'settingsVersion']);
      expect(vrRows[1][2], 'Vampire Server');

      // V Rising whitespace-only interior chunk preserves word boundary, and duplicate desc/description collapse cleanly.
      final vrSpaceChunk = cvarRows(
        'goldsrc',
        const [
          ('desc0', 'Blood'),
          ('desc1', ' '),
          ('desc2', 'Moon'),
        ],
        gameKey: 'vrising',
      );
      expect(vrSpaceChunk.single[2], 'Blood Moon');

      final vrDupStandalone = cvarRows(
        'goldsrc',
        const [
          ('desc', '<b>Primary</b>'),
          ('description', '<color=#ff0000>Secondary</color>'),
        ],
        gameKey: 'vrising',
      );
      expect(vrDupStandalone.length, 1);
      expect(vrDupStandalone.single[2], 'Primary');
    });

    test('Classic/Source/Indie detailLines: QW mode, Q2 gamedir, QL Clan Arena roundlimit, NMRiH/Sven/Q3/Renegade FF, Arma 3 AddOns, CS2 noMod', () {
      // QuakeWorld prefers mode rule over deathmatch fallback.
      final qw = cat.byKey('quakeworld')!;
      final qwFfa = LiveResult()
        ..rules = const [('*version', 'MVDSV HBE 1.2.1'), ('mode', 'ffa'), ('deathmatch', '3')];
      expect(_line(detailLines(cat, qw, qwFfa), 'Mode'), 'ffa');
      final qwDm = LiveResult()..rules = const [('deathmatch', '3')];
      expect(_line(detailLines(cat, qw, qwDm), 'Mode'), 'Deathmatch 3');

      // Quake 2 prefers gamedir over version-like gamename (e.g. Rocket Arena 2), and falls back to game when gamedir is blank.
      final q2 = cat.byKey('quake2')!;
      final q2Ra2 = LiveResult()
        ..rules = const [('gamedir', 'arena'), ('gamename', 'v2.210')];
      expect(_line(detailLines(cat, q2, q2Ra2), 'Mod'), 'Arena');
      final q2BlankDir = LiveResult()
        ..rules = const [('gamedir', '  '), ('game', 'arena'), ('gamename', 'v2.210')];
      expect(_line(detailLines(cat, q2, q2BlankDir), 'Mod'), 'Arena');
      final q2VerOnly = LiveResult()..rules = const [('gamename', 'v2.210')];
      expect(_line(detailLines(cat, q2, q2VerOnly), 'Mod'), isNull);

      // Quake Live Clan Arena and Attack and Defend use roundlimit instead of stale fraglimit/capturelimit.
      final ql = cat.byKey('quakelive')!;
      final qlCa = LiveResult()
        ..info = const ServerRecord(
          name: 'QL CA',
          game: 'Quake Live',
          players: 8,
          max: 16,
          map: 'campgrounds',
          pingMs: 20,
          host: '198.51.100.60',
          port: 27961,
          raw: {'g_gametype': '4', 'g_factory': 'ca', 'roundlimit': '10', 'fraglimit': '50', 'capturelimit': '8'},
        )
        ..rules = const [
          ('g_gametype', '4'),
          ('g_factory', 'ca'),
          ('roundlimit', '10'),
          ('fraglimit', '50'),
          ('capturelimit', '8'),
          ('timelimit', '0'),
        ];
      expect(_line(detailLines(cat, ql, qlCa), 'Limits'), '10 rounds');
      expect(baselineLimitsOf(ql, qlCa.info!), '10 rounds');
      final qlAd = LiveResult()
        ..info = const ServerRecord(
          name: 'QL AD',
          game: 'Quake Live',
          players: 6,
          max: 16,
          map: 'ironworks',
          pingMs: 20,
          host: '198.51.100.62',
          port: 27961,
          mode: 'Attack and Defend',
          raw: {'roundlimit': '8', 'fraglimit': '50', 'capturelimit': '8'},
        )
        ..rules = const [('roundlimit', '8'), ('fraglimit', '50'), ('capturelimit', '8')];
      expect(_line(detailLines(cat, ql, qlAd), 'Limits'), '8 rounds');
      expect(baselineLimitsOf(ql, qlAd.info!), '8 rounds');

      // NMRiH falls back to keywords ff:on/ff:off for Friendly Fire.
      final nmrih = cat.byKey('nmrih')!;
      final nmrihOff = LiveResult()
        ..info = const ServerRecord(
          name: 'NMRiH Off',
          game: 'No More Room in Hell',
          players: 4,
          max: 8,
          map: 'nmo_broadway',
          pingMs: 20,
          host: '198.51.100.61',
          port: 27015,
          appId: 224260,
          raw: {'keywords': 'objective,classic,ff:off'},
        );
      expect(_line(detailLines(cat, nmrih, nmrihOff), 'Friendly Fire'), 'No');
      final nmrihOn = LiveResult()
        ..info = nmrihOff.info!.copyWith(raw: const {'keywords': 'survival,ff:on'});
      expect(_line(detailLines(cat, nmrih, nmrihOn), 'Friendly Fire'), 'Yes');

      // Sven Co-op, Quake 3, and Renegade omit Friendly Fire: Not set when rule is absent.
      final sven = cat.byKey('svencoop')!;
      expect(_line(detailLines(cat, sven, LiveResult()), 'Friendly Fire'), isNull);
      expect(_line(detailLines(cat, sven, LiveResult()..rules = const [('mp_friendlyfire', '1')]), 'Friendly Fire'), 'Yes');

      final q3 = cat.byKey('quake3')!;
      expect(_line(detailLines(cat, q3, LiveResult()..rules = const [('g_gametype', '0')]), 'Friendly Fire'), isNull);
      expect(_line(detailLines(cat, q3, LiveResult()..rules = const [('g_friendlyFire', '1')]), 'Friendly Fire'), 'Yes');

      final ren = cat.byKey('renegade')!;
      expect(_line(detailLines(cat, ren, LiveResult()..rules = const [('source', 'W3D Hub (HTTPS)')]), 'Friendly Fire'), isNull);
      expect(_line(detailLines(cat, ren, LiveResult()..rules = const [('friendlyfire', '1')]), 'Friendly Fire'), 'Yes');

      // Arma 3 AddOns parses mod 0 / mod 1..N / dlc 1..N rules.
      final arma3 = cat.byKey('arma3')!;
      final a3Modded = LiveResult()
        ..rules = const [
          ('mod 0', '4 required, 1 missing'),
          ('mod 1 (installed)', '@CBA_A3'),
          ('mod 2 (missing)', '@ace'),
          ('mod 3 (installed)', '@TFAR'),
          ('dlc 4', 'Global Mobilization'),
        ];
      expect(_line(detailLines(cat, arma3, a3Modded), 'AddOns'), '@CBA_A3, @ace, @TFAR (+1 more)');
      final a3None = LiveResult()..rules = const [('mod 0', 'none required')];
      expect(_line(detailLines(cat, arma3, a3None), 'AddOns'), 'None');

      // CS2 direct join omits -game csgo because noMod is csgo.
      final cs2 = cat.byKey('counterstrike2')!;
      expect(jt.build(cs2, '198.51.100.139', 27035, mod: 'csgo'), ['+connect', '198.51.100.139:27035']);
      expect(
        jt.build(cs2, '198.51.100.139', 27035, mod: 'csgo', password: 'pw'),
        ['+password', 'pw', '+connect', '198.51.100.139:27035'],
      );
    });
  });
}
