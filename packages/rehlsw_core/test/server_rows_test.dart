import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

void main() {
  group('computeOccupancy, serverOccupancy and playersText unification', () {
    test('bots > players treats players as humans and total as players + bots', () {
      final occ = computeOccupancy(players: 8, bots: 9, max: 32);
      expect((occ.humans, occ.bots, occ.total, occ.full), (8, 9, 17, false));

      const rec = ServerRecord(
        name: 'CS 1.6',
        game: 'Counter-Strike 1.6',
        players: 8,
        bots: 9,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '198.51.100.10',
        port: 27015,
        appId: 10,
      );
      expect(serverOccupancy(rec), occ);
      expect(playersText(rec), '8 (17) / 32');
      expect(fakeItemOf(rec).humanPlayers, 8);
    });

    test('playersExcludeBots preserves human count even when 0 < bots <= players', () {
      final occ = computeOccupancy(players: 20, bots: 5, max: 32, playersExcludeBots: true);
      expect((occ.humans, occ.bots, occ.total, occ.full), (20, 5, 25, false));

      const rec = ServerRecord(
        name: 'Feed Server',
        game: 'Counter-Strike 1.6',
        players: 20,
        bots: 5,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '198.51.100.11',
        port: 27015,
        appId: 10,
      );
      expect(serverOccupancy(rec, playersExcludeBots: true), occ);
      expect(playersText(rec, playersExcludeBots: true), '20 (25) / 32');
      expect(fakeItemOf(rec, playersExcludeBots: true).humanPlayers, 20);
    });

    test('A2S inclusive totals subtract bots when 0 < bots < players or certainBots is true', () {
      expect(computeOccupancy(players: 20, bots: 5, max: 32), (humans: 15, bots: 5, total: 20, full: false));
      expect(
        computeOccupancy(players: 16, bots: 16, max: 16, certainBots: true),
        (humans: 0, bots: 16, total: 16, full: false),
      );
      expect(
        computeOccupancy(players: 16, bots: 16, max: 16, certainBots: false),
        (humans: 16, bots: 0, total: 16, full: true),
      );
    });

    test('negative counts clamp safely to zero', () {
      expect(computeOccupancy(players: -5, bots: -2, max: -32), (humans: 0, bots: 0, total: 0, full: false));
    });
  });

  group('players sort ranks online rows ahead of offline rows', () {
    test('unresponsive rows with stale humans or bots never mix into live servers across all 4 sort paths', () {
      final catalog = Rig.catalog;
      final rows = <ServerRow>[
        ServerRow(name: 'SE_OfflineStale', game: 'Space Engineers', players: '10 / 16', latency: '', online: false, no: 1),
        ServerRow(name: 'DoDS_OfflineBots', game: 'Day of Defeat: Source', players: '0 (32) / 32', latency: '', bots: 32, botsByServer: true, online: false, no: 2),
        ServerRow(name: 'LiveHigh', game: 'Space Engineers', players: '12 / 16', latency: '25', online: true, no: 3),
        ServerRow(name: 'LiveLow', game: 'Space Engineers', players: '2 / 16', latency: '40', online: true, no: 4),
        ServerRow(name: 'LiveEmpty', game: 'Space Engineers', players: '0 / 16', latency: '15', online: true, no: 5),
        ServerRow(name: 'OfflineEmpty', game: 'Space Engineers', players: '0 / 16', latency: '', online: false, no: 6),
      ];

      final desc = sortRows(rows, 'players', false, catalog);
      expect(desc.map((r) => r.name).toList(), <String>[
        'LiveHigh',
        'LiveLow',
        'LiveEmpty',
        'SE_OfflineStale',
        'DoDS_OfflineBots',
        'OfflineEmpty',
      ]);

      final asc = sortRows(rows, 'players', true, catalog);
      expect(asc.map((r) => r.name).toList(), <String>[
        'LiveEmpty',
        'LiveLow',
        'LiveHigh',
        'OfflineEmpty',
        'DoDS_OfflineBots',
        'SE_OfflineStale',
      ]);

      expect(reverseSortedByRows(desc, (r) => r, 'players', catalog).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
      expect(reverseSortedByRows(asc, (r) => r, 'players', catalog).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort(rowComparator('players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort(rowComparator('players', true, catalog))).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
      expect((List.of(rows)..sort((a, b) => compareRows(a, b, 'players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort((a, b) => compareRows(a, b, 'players', true, catalog))).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
    });

    test('online-first ordering holds on the >255 players fallback path', () {
      final catalog = Rig.catalog;
      final rows = <ServerRow>[
        ServerRow(name: 'OfflineMega', game: 'Rust', players: '320 / 400', latency: '', online: false, no: 1),
        ServerRow(name: 'OnlineSmall', game: 'Rust', players: '5 / 400', latency: '30', online: true, no: 2),
        ServerRow(name: 'OnlineMega', game: 'Rust', players: '300 / 400', latency: '45', online: true, no: 3),
      ];
      final desc = sortRows(rows, 'players', false, catalog);
      expect(desc.map((r) => r.name).toList(), <String>['OnlineMega', 'OnlineSmall', 'OfflineMega']);
      expect((List.of(rows)..sort(rowComparator('players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
    });
  });

  group('effectiveServerVersion and effectiveRecordVersion', () {
    test('recovers real versions for Valheim, Project Zomboid, Natural Selection 2, and ARK', () {
      // Valheim: g=, legacy "gameversion"=, bare legacy tags, and blank fallback.
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: 'g=1.0.32,n=42,m=0'), '1.0.32');
      expect(effectiveServerVersion('valheim', '1.0.0.0 (P17)', keywords: 'n=42,g=0.219.16'), '0.219.16');
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: '"gameversion"="0.215.2","networkversion"="1"'), '0.215.2');
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: '0.147.3'), '0.147.3');
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: '0.146.11@0.9'), '0.146.11');
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: '0.209.10-ServerCharacters'), '0.209.10');
      expect(effectiveServerVersion('valheim', '1.0.0.0', keywords: 'n=42'), '');
      expect(effectiveServerVersion('valheim', '1.0.0.0'), '');

      // Project Zomboid: VERSION:<ver> case-insensitive.
      expect(effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';VERSION:42.23.0;pvp'), '42.23.0');
      expect(effectiveServerVersion('projectzomboid', '1.0.0.0 (P17)', keywords: 'version:42.23.0-RC4;modded'), '42.23.0-RC4');
      expect(effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: 'hidden;hosted'), '');

      // Natural Selection 2: leading pipe-delimited numeric build.
      expect(effectiveServerVersion('natselection2', '1.0.0.0', keywords: '347|ns2|R|1|0'), '347');
      expect(effectiveServerVersion('natselection2', '1.0.0.0 (P17)', keywords: '345|ns2|R'), '345');
      expect(effectiveServerVersion('natselection2', '1.0.0.0', keywords: 'ns2|R'), '');

      // ARK: Survival Evolved: trailing (vX.Y) / (vX.Y.Z) with realistic 3-4 digit major.
      expect(effectiveServerVersion('ark_evolved', '1.0.0.0', name: 'EU-PvP-TheIsland - (v361.7)'), '361.7');
      expect(effectiveServerVersion('ark_evolved', '1.0.0.0 (P17)', name: 'Cluster (v358.24) - (v361.7.1)'), '361.7.1');
      expect(effectiveServerVersion('ark_evolved', '1.0.0.0', name: 'My Cluster (v2.0) PvE'), '');
      expect(effectiveServerVersion('ark_evolved', '1.0.0.0', name: 'My Cluster (vanilla) PvE'), '');
      expect(effectiveServerVersion('ark_evolved', '1.0.0.0', name: 'Truncated Server Name - (v361.'), '');
      // Non-dummy ARK farm spoofed version passes through untouched.
      expect(effectiveServerVersion('ark_evolved', '361.7 (P17)', name: 'Spoofed - (v358.24)'), '361.7 (P17)');
    });

    test('suppresses pure dummy versions on allowlisted games only and keeps unrelated games untouched', () {
      for (final g in const ['unturned', 'barotrauma', 'synergy', 'dinodday', '7daystodie']) {
        expect(effectiveServerVersion(g, '1.0.0.0'), '', reason: g);
        expect(effectiveServerVersion(g, '1.0.0.0 (P17)'), '', reason: g);
        expect(effectiveServerVersion(g, '0.0.0.1'), '0.0.0.1', reason: g);
        expect(effectiveServerVersion(g, '3.24.0.0'), '3.24.0.0', reason: g);
      }
      // 7 Days to Die keeps real version strings intact while blanking dummy 1.0.0.0.
      expect(effectiveServerVersion('7daystodie', '01.03.50'), '01.03.50');
      expect(effectiveServerVersion('7daystodie', 'V 2.1 (b14)'), 'V 2.1 (b14)');
      expect(effectiveServerVersion('', '1.0.0.0', game: '7 Days to Die'), '');
      expect(effectiveServerVersion('', '1.0.0.0', appId: 251570), '');
      expect(effectiveServerVersion('halflife_won', '1.0.0.0', appId: 251570), '1.0.0.0');

      // V Rising suppresses only 0.0.0.1, never 1.0.0.0 or real versions.
      expect(effectiveServerVersion('vrising', '0.0.0.1'), '');
      expect(effectiveServerVersion('vrising', '0.0.0.1 (P17)'), '');
      expect(effectiveServerVersion('vrising', '0.1.1.0'), '0.1.1.0');
      expect(effectiveServerVersion('vrising', '1.0.0.0'), '1.0.0.0');
      expect(effectiveServerVersion('vrising', '1.1.0.0'), '1.1.0.0');

      // Hell Let Loose suppresses only dummy Unreal Engine 0.1.1.0, never 1.0.0.0 or real versions.
      expect(effectiveServerVersion('hellletloose', '0.1.1.0'), '');
      expect(effectiveServerVersion('hellletloose', '0.1.1.0 (P17)'), '');
      expect(effectiveServerVersion('hellletloose', '1.0.0.0'), '1.0.0.0');
      expect(effectiveServerVersion('hellletloose', '15.2.0'), '15.2.0');

      // Title and appId matching (appId only used when gameKey and game are empty).
      expect(effectiveServerVersion('', '1.0.0.0', game: 'Dino D-Day'), '');
      expect(effectiveServerVersion('', '0.0.0.1', game: 'V Rising'), '');
      expect(effectiveServerVersion('', '0.1.1.0', game: 'Hell Let Loose'), '');
      expect(effectiveServerVersion('', '0.1.1.0', appId: 686810), '');
      expect(effectiveServerVersion('', '1.0.0.0', appId: 892970, keywords: 'g=1.0.32'), '1.0.32');
      // Explicit other game must never be overridden by a colliding appId.
      expect(effectiveServerVersion('halflife_won', '1.0.0.0', appId: 4920), '1.0.0.0');
      expect(effectiveServerVersion('halflife_won', '0.1.1.0', appId: 686810), '0.1.1.0');
      expect(effectiveServerVersion('', '1.0.0.0', game: 'Half-Life (WON)', appId: 4920), '1.0.0.0');

      // Untouched games: Half-Life (WON), Jedi Academy / Q3.
      expect(effectiveServerVersion('halflife_won', '1.0.0.0'), '1.0.0.0');
      expect(effectiveServerVersion('halflife_won', '0.1.1.0'), '0.1.1.0');
      expect(effectiveServerVersion('halflife_won', '1.0.0.0 (P31)'), '1.0.0.0 (P31)');
      expect(effectiveServerVersion('jediacademy', '1.0.0.0 (P25)'), '1.0.0.0 (P25)');
      expect(effectiveServerVersion('quake3', '1.0.0.0'), '1.0.0.0');
    });

    test('caps extracted version length and preserves raw ServerRecord.version for farm detection', () {
      final longVer = '42.${'9' * 80}';
      final got = effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';VERSION:$longVer');
      expect(got.length, TextLimits.version);

      const arkRec = ServerRecord(
        name: 'Real ARK Cluster - (v361.7)',
        game: 'ARK: Survival Evolved',
        players: 10,
        max: 70,
        map: 'TheIsland',
        pingMs: 25,
        host: '198.51.100.55',
        port: 27015,
        appId: 346110,
        version: '1.0.0.0',
      );
      expect(effectiveRecordVersion(arkRec), '361.7');
      expect(arkRec.version, '1.0.0.0');

      const hllRec = ServerRecord(
        name: 'HLL EU Official',
        game: 'Hell Let Loose',
        players: 98,
        max: 100,
        map: 'DEV_R_Dawn',
        pingMs: 25,
        host: '198.51.100.56',
        port: 27015,
        appId: 686810,
        version: '0.1.1.0',
      );
      expect(effectiveRecordVersion(hllRec), '');
      expect(hllRec.version, '0.1.1.0');
      expect(recordUsesKeywordsForVersion(hllRec), isFalse);

      // toCacheJson persists keywords only for keyword-version dummy games (Valheim, PZ, NS2).
      const pzRec = ServerRecord(
        name: 'PZ Server',
        game: 'Project Zomboid',
        players: 4,
        max: 32,
        map: 'Muldraugh, KY',
        pingMs: 20,
        host: '198.51.100.56',
        port: 16261,
        appId: 108600,
        version: '1.0.0.0',
        raw: {'keywords': ';VERSION:42.23.0;pvp'},
      );
      expect(pzRec.toCacheJson()['keywords'], ';VERSION:42.23.0;pvp');
      expect(pzRec.toCacheJson()['version'], '1.0.0.0');

      const rustRec = ServerRecord(
        name: 'Rust Server',
        game: 'Rust',
        players: 50,
        max: 100,
        map: 'Procedural Map',
        pingMs: 20,
        host: '198.51.100.57',
        port: 28015,
        appId: 252490,
        version: '2595',
        raw: {'keywords': 'mp100,cp50'},
      );
      expect(rustRec.toCacheJson().containsKey('keywords'), isFalse);

      // Project Zomboid falls back to A2S_RULES.version when keywords omit or truncate VERSION:.
      expect(
        effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';modded;pvp', ruleVersion: '42.23.0'),
        '42.23.0',
      );
      expect(
        effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';modded;VERSION:42.', ruleVersion: '42.23.0'),
        '42.23.0',
      );
      expect(
        effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';modded;VERSION:42.23.0', ruleVersion: '1.0.0.0'),
        '42.23.0',
      );
      expect(
        effectiveServerVersion('projectzomboid', '1.0.0.0', keywords: ';modded', ruleVersion: '1.0.0.0'),
        '',
      );
      expect(
        effectiveServerVersion('projectzomboid', '', ruleVersion: '42.23.0'),
        '42.23.0',
      );
      const pzNoKwVer = ServerRecord(
        name: 'PZ Truncated Keywords',
        game: 'Project Zomboid',
        players: 5,
        max: 64,
        map: 'Muldraugh, KY',
        pingMs: 22,
        host: '198.51.100.58',
        port: 16261,
        appId: 108600,
        version: '1.0.0.0',
        raw: {'keywords': ';modded;pvp'},
      );
      expect(effectiveRecordVersion(pzNoKwVer, ruleVersion: '42.23.0'), '42.23.0');
      expect(pzNoKwVer.version, '1.0.0.0');

      // Synergy recovers real version from desc ("Synergy 26.12.2") when A2S version is dummy 1.0.0.0, empty, or bare P17.
      expect(effectiveServerVersion('synergy', '1.0.0.0 (P17)', desc: 'Synergy 26.12.2'), '26.12.2');
      expect(effectiveServerVersion('synergy', 'P17', desc: 'Synergy 26.12.2'), '26.12.2');
      expect(effectiveServerVersion('synergy', '', desc: 'Synergy 24.12.1'), '24.12.1');
      expect(effectiveServerVersion('synergy', '1.0.0.0', desc: 'Half-Life 2 Coop'), '');
      const synRec = ServerRecord(
        name: 'Synergy Coop',
        game: 'Synergy',
        players: 4,
        max: 16,
        map: 'd1_trainstation_01',
        pingMs: 25,
        host: '198.51.100.59',
        port: 27015,
        appId: 17520,
        version: '1.0.0.0 (P17)',
        desc: 'Synergy 26.12.2',
      );
      expect(effectiveRecordVersion(synRec), '26.12.2');
      expect(effectiveRecordVersion(synRec.copyWith(version: 'P17')), '26.12.2');
    });
  });

  group('ServerFilter minPlayers / maxPlayers and ServerRow.playersKnown', () {
    test('playersKnown excludes unqueried, blank, unparsable, and 0 / 0 placeholder rows', () {
      expect(ServerRow(name: 'Unasked', game: 'Quake 3 Arena', players: '?', humansValue: 0).playersKnown, isFalse);
      expect(ServerRow(name: 'Blank', game: 'Quake 3 Arena', players: '').playersKnown, isFalse);
      expect(ServerRow(name: 'Malformed', game: 'Quake 3 Arena', players: 'n/a').playersKnown, isFalse);
      expect(ServerRow(name: 'Placeholder', game: 'Quake 3 Arena', players: '0 / 0', slotsCur: 0, slotsMax: 0, humansValue: 0).playersKnown, isFalse);
      expect(ServerRow(name: 'Empty', game: 'Quake 3 Arena', players: '0 / 16').playersKnown, isTrue);
      expect(ServerRow(name: 'ExplicitZero', game: 'Quake 3 Arena', players: '', humansValue: 0).playersKnown, isTrue);
      expect(ServerRow(name: 'Active', game: 'Quake 3 Arena', players: '8 / 16').playersKnown, isTrue);
      expect(ServerRow(name: 'BotsOnly', game: 'Counter-Strike 1.6', players: '0 (16) / 32', bots: 16, botsByServer: true).playersKnown, isTrue);
    });

    test('matches min, max, inclusive range, zero max, inverted bounds, and excludes unknown rows', () {
      final catalog = Rig.catalog;
      final rUnknown = ServerRow(name: 'Unknown', game: 'Quake 3 Arena', players: '?', humansValue: 0);
      final rZeroZero = ServerRow(name: 'Unprobed', game: 'Quake 3 Arena', players: '0 / 0', slotsCur: 0, slotsMax: 0, humansValue: 0);
      final rEmpty = ServerRow(name: 'Empty', game: 'Quake 3 Arena', players: '0 / 16');
      final rBotsOnly = ServerRow(name: 'BotsOnly', game: 'Counter-Strike 1.6', players: '0 (16) / 32', bots: 16, botsByServer: true);
      final rSmall = ServerRow(name: 'Small', game: 'Quake 3 Arena', players: '4 / 16');
      final rMid = ServerRow(name: 'Mid', game: 'Quake 3 Arena', players: '12 / 24');
      final rLarge = ServerRow(name: 'Large', game: 'Quake 3 Arena', players: '32 / 32');
      final all = <ServerRow>[rUnknown, rZeroZero, rEmpty, rBotsOnly, rSmall, rMid, rLarge];

      List<String> matching(ServerFilter f) => [for (final r in all) if (f.match(r, catalog)) r.name];

      final fNone = ServerFilter();
      expect(fNone.narrowing, isFalse);
      expect(matching(fNone), hasLength(all.length));

      final fMin4 = ServerFilter()..minPlayers = 4;
      expect(fMin4.narrowing, isTrue);
      expect(matching(fMin4), <String>['Small', 'Mid', 'Large']);

      final fMax16 = ServerFilter()..maxPlayers = 16;
      expect(fMax16.narrowing, isTrue);
      expect(matching(fMax16), <String>['Empty', 'BotsOnly', 'Small', 'Mid']);

      final fRange = ServerFilter()
        ..minPlayers = 4
        ..maxPlayers = 24;
      expect(matching(fRange), <String>['Small', 'Mid']);

      final fZeroMax = ServerFilter()..maxPlayers = 0;
      expect(matching(fZeroMax), <String>['Empty', 'BotsOnly']);

      final fZeroMin = ServerFilter()..minPlayers = 0;
      expect(matching(fZeroMin), <String>['Empty', 'BotsOnly', 'Small', 'Mid', 'Large']);

      final fInverted = ServerFilter()
        ..minPlayers = 20
        ..maxPlayers = 10;
      expect(matching(fInverted), isEmpty);
    });
  });
}
