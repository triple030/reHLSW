import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List _q3Packet(String body) => Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode(body)]);

ServerRecord _q3Status({
  required String host,
  required int port,
  required String name,
  required String map,
  int max = 64,
  int protocol = 68,
  String version = 'Q3 1.32e linux-x86_64 Dec 14 2026',
  List<String> players = const [],
}) {
  final d = Rig.catalog.byKey('quake3')!;
  final sb = StringBuffer('statusResponse\n\\sv_hostname\\$name\\mapname\\$map\\sv_maxclients\\$max\\protocol\\$protocol');
  if (version.isNotEmpty) sb.write('\\version\\$version');
  sb.write('\n');
  for (final p in players) {
    sb.writeln(p);
  }
  return Rig().q.parse(d, _q3Packet(sb.toString()), Endpoint(host, port), 35)!;
}

ServerRecord _q3Info({
  required String host,
  required int port,
  required String name,
  required String map,
  required int clients,
  int max = 64,
  String version = '',
}) {
  final d = Rig.catalog.byKey('quake3')!;
  final sb = StringBuffer('infoResponse\n\\hostname\\$name\\mapname\\$map\\clients\\$clients\\sv_maxclients\\$max\\protocol\\68');
  if (version.isNotEmpty) sb.write('\\version\\$version');
  return Rig().q.parse(d, _q3Packet(sb.toString()), Endpoint(host, port), 35)!;
}

void main() {
  group('Q3 parsing and FakeItem normalization', () {
    test('fakeItemOf and fakeItemOfRow normalize Q3 colour codes consistently', () {
      final rec = ServerRecord(
        name: '^1*A51* ^^27FFA',
        game: 'Quake 3 Arena',
        players: 12,
        max: 64,
        map: ' Q3DM17 ',
        pingMs: 30,
        host: '198.51.100.10',
        port: 27960,
        version: 'P68',
      );
      final fromRec = fakeItemOf(rec);
      final fromRow = fakeItemOfRow(
        host: '198.51.100.10',
        port: 27960,
        name: '^1*A51* ^^27FFA',
        game: 'Quake 3 Arena',
        players: '12 / 64',
        version: 'P68',
        map: ' Q3DM17 ',
      );
      expect(fromRec.name, fromRow.name);
      expect(fromRec.name, '*A51* FFA');
      expect(fromRec.map, 'q3dm17');
      expect(fromRow.map, 'q3dm17');
      expect(fromRec.infoOnly, isTrue);
      expect(fromRow.infoOnly, isTrue);
    });

    test('q3 statusResponse sets rosterHash when >= 2 players and ignores volatile scores', () {
      final a = _q3Status(
        host: '198.51.100.20',
        port: 27960,
        name: '^1Mirror A',
        map: 'mjkq3adm1',
        players: ['10 25 "^1Alpha"', '5 40 "Bravo"', '0 15 "Charlie"'],
      );
      // Same players in a different order, with different pings, colour codes, and casing produce the same hash.
      final b = _q3Status(
        host: '198.51.100.20',
        port: 27961,
        name: '^2Mirror B',
        map: 'mjkq3adm1',
        players: ['0 18 " charlie "', '10 22 "^4ALPHA"', '5 38 "^^77Bravo"'],
      );
      // Changed scores between probes 30s apart still produce the exact same hash.
      final scoreDrift = _q3Status(
        host: '198.51.100.20',
        port: 27962,
        name: 'Mirror C',
        map: 'mjkq3adm1',
        players: ['42 25 "Alpha"', '19 40 "Bravo"', '7 15 "Charlie"'],
      );
      // Different player name produces a different hash.
      final distinct = _q3Status(
        host: '198.51.100.20',
        port: 27963,
        name: 'Distinct',
        map: 'mjkq3adm1',
        players: ['10 25 "Alpha"', '5 40 "Bravo"', '0 15 "Delta"'],
      );
      // 2 players produce a deterministic rosterHash; fewer than 2 named players give an empty rosterHash.
      final two = _q3Status(
        host: '198.51.100.20',
        port: 27964,
        name: 'Duel',
        map: 'pro-q3dm6',
        players: ['10 20 "Alpha"', '8 25 "Bravo"'],
      );
      final single = _q3Status(
        host: '198.51.100.20',
        port: 27965,
        name: 'Solo',
        map: 'pro-q3dm6',
        players: ['10 20 "Alpha"'],
      );
      expect(a.infoOnly, isFalse);
      expect(a.rosterHash, isNotEmpty);
      expect(b.rosterHash, a.rosterHash);
      expect(scoreDrift.rosterHash, a.rosterHash);
      expect(distinct.rosterHash, isNot(a.rosterHash));
      expect(two.rosterHash, isNotEmpty);
      expect(single.rosterHash, isEmpty);
      expect(q3RosterHash([(5, 'Alpha'), (1, '^1   ')]), isEmpty);
    });

    test('Rule 1: empty a51_page continuation returns null in parse and empty ghost is flagged fake', () {
      final d = Rig.catalog.byKey('quake3')!;
      final a51Page1 = _q3Packet('statusResponse\n\\a51_page\\1 1 h 1\\a51x\\Fy7UZ4W\n');
      expect(Rig().q.parse(d, a51Page1, const Endpoint('172.104.253.108', 20009), 28), isNull);

      final staleGhost = fakeItemOf(const ServerRecord(
        name: '',
        game: 'Quake 3 Arena',
        players: 0,
        max: 0,
        map: '',
        pingMs: 28,
        host: '172.104.253.108',
        port: 20009,
      ));
      expect(judgeSingleFake(staleGhost), emptyResponseReason);
      expect(judgeFakes([staleGhost]), [emptyResponseReason]);

      // An unanswered server (pingMs == 0) listed by a master sent no response and must not be flagged fake.
      final unanswered = fakeItemOf(const ServerRecord(
        name: '',
        game: 'Quake 3 Arena',
        players: 0,
        max: 0,
        map: '',
        pingMs: 0,
        host: '198.51.100.52',
        port: 27960,
      ));
      expect(judgeSingleFake(unanswered), isNull);
      expect(judgeFakes([unanswered]), [isNull]);
    });

    test('ServerRecord.toJson serializes infoOnly and rosterHash only when set', () {
      final infoRec = _q3Info(host: '172.233.19.61', port: 20002, name: 'A51|FFA BR', map: 'vdamaged', clients: 26);
      final statusRec = _q3Status(
        host: '172.233.19.61',
        port: 20000,
        name: '*A51* FFA',
        map: 'vdamaged',
        players: ['10 20 "Alpha"', '8 25 "Bravo"', '3 30 "Charlie"'],
      );
      final emptyRec = _q3Status(host: '172.233.19.61', port: 20001, name: 'Empty', map: 'q3dm17');

      final infoJson = infoRec.toJson();
      expect(infoJson['infoOnly'], isTrue);
      expect(infoJson.containsKey('rosterHash'), isFalse);

      final statusJson = statusRec.toJson();
      expect(statusJson.containsKey('infoOnly'), isFalse);
      expect(statusJson['rosterHash'], statusRec.rosterHash);
      expect(statusJson['rosterHash'], isNotEmpty);

      final emptyJson = emptyRec.toJson();
      expect(emptyJson.containsKey('infoOnly'), isFalse);
      expect(emptyJson.containsKey('rosterHash'), isFalse);
    });

    test('q3 infoResponse without version marks infoOnly true; with version marks false', () {
      final bare = _q3Info(host: '172.233.19.61', port: 20002, name: 'A51|FFA BR', map: 'vdamaged', clients: 63);
      final withVer = _q3Info(
        host: '172.233.19.61',
        port: 20003,
        name: 'CoD4X',
        map: 'mp_crash',
        clients: 18,
        version: 'CoD4 X 1.8',
      );
      final customStatus = _q3Status(
        host: '135.125.234.220',
        port: 27960,
        name: 'Retro FFA',
        map: 'q3dm17',
        version: 'Custom build without dotted number',
      );
      expect(bare.infoOnly, isTrue);
      expect(fakeItemOf(bare).infoOnly, isTrue);
      expect(withVer.infoOnly, isFalse);
      expect(fakeItemOf(withVer).infoOnly, isFalse);
      // statusResponse with a non-dotted version string still produces version "P68", but raw has version so infoOnly stays false.
      expect(customStatus.version, 'P68');
      expect(customStatus.infoOnly, isFalse);
      expect(fakeItemOf(customStatus).infoOnly, isFalse);
    });

    test('cached Half-Life P0 is not treated as Q3 infoOnly', () {
      final hl = ServerRecord(
        name: 'HL',
        game: 'Half-Life (Steam)',
        players: 10,
        max: 32,
        map: 'de_dust2',
        pingMs: 30,
        host: '198.51.100.30',
        port: 27015,
        version: 'P0',
      );
      expect(fakeItemOf(hl).noEngine, isTrue);
      expect(fakeItemOf(hl).infoOnly, isFalse);
    });
  });

  group('Layer 1: same-IP occupied clone-flood', () {
    test('keeps 1 canonical row (preferring !infoOnly, then 27960, then lowest port) when count >= 6', () {
      final items = [
        for (final port in [2020, 2021, 2022, 2023, 2024, 2025, 27960, 27964])
          fakeItemOf(_q3Status(
            host: '198.74.54.53',
            port: port,
            name: port == 2021 ? '^1Q3RETRO.COM|CTF' : 'Q3RETRO.COM|CTF',
            map: 'q3wcp17',
            max: 64,
            players: [for (var i = 0; i < 15; i++) '$i 20 "Player$i"'],
          )),
      ];
      final why = judgeFakes(items);
      for (var i = 0; i < items.length; i++) {
        if (items[i].port == 27960) {
          expect(why[i], isNull, reason: 'canonical port 27960 stays visible');
        } else {
          expect(why[i], 'clone flood: 8 identical servers on one address');
        }
      }
    });

    test('prefers !infoOnly over infoOnly and lowest port when 27960 is absent', () {
      final items = [
        for (var p = 20000; p < 20005; p++)
          fakeItemOf(_q3Info(host: '172.233.19.61', port: p, name: '*A51* FFA', map: 'vdamaged', clients: 26, max: 64)),
        fakeItemOf(_q3Status(
          host: '172.233.19.61',
          port: 20010,
          name: '*A51* FFA',
          map: 'vdamaged',
          max: 64,
          players: [for (var i = 0; i < 26; i++) '$i 15 "P$i"'],
        )),
      ];
      final why = judgeFakes(items);
      expect(why[5], isNull, reason: 'truthful statusResponse row wins over lower infoOnly ports');
      for (var i = 0; i < 5; i++) {
        expect(why[i], 'clone flood: 6 identical servers on one address');
      }
    });

    test('catches player-count drift (21/64 vs 22/64) and smaller >= 3 groups on flood IPs', () {
      final items = <FakeItem>[
        // 6 ports of *A51* FFA whose player count drifts across a 60s scan (21 -> 22 -> 23).
        for (var i = 0; i < 6; i++)
          FakeItem('66.228.62.158', 20000 + i, '*A51* FFA', 21 + (i % 3), 64, 0, false, false, map: 'vdamaged'),
        // Smaller 3-port identical occupied group on the same flood IP (ipCount == 9 >= 6).
        for (var i = 0; i < 3; i++)
          FakeItem('66.228.62.158', 20100 + i, '*A51* CTF', 12 + i, 32, 0, false, false, map: 'q3ctf1'),
      ];
      final why = judgeFakes(items);
      expect(why[0], isNull);
      for (var i = 1; i < 6; i++) {
        expect(why[i], 'clone flood: 6 identical servers on one address');
      }
      expect(why[6], isNull);
      expect(why[7], 'clone flood: 3 identical servers on one address');
      expect(why[8], 'clone flood: 3 identical servers on one address');
    });

    test('5 identical occupied servers or empty servers or farm:false are not hidden by Layer 1', () {
      final five = [
        for (var p = 27960; p < 27965; p++)
          FakeItem('198.51.100.40', p, 'Clan Server', 1, 16, 0, false, false, map: 'q3dm6'),
      ];
      expect(judgeFakes(five), everyElement(isNull));

      final empty = [
        for (var p = 27960; p < 27970; p++)
          FakeItem('198.51.100.41', p, 'Empty Server', 0, 16, 0, false, false, map: 'q3dm6'),
      ];
      expect(judgeFakes(empty), everyElement(isNull));

      final flood = [
        for (var p = 27960; p < 27968; p++)
          FakeItem('198.51.100.42', p, 'Doom Host', 4, 16, 0, false, false, map: 'map01'),
      ];
      expect(judgeFakes(flood, farm: false), everyElement(isNull));
    });
  });

  group('Layer 2: spoofed infoOnly clone twin alongside truthful statusResponse', () {
    test('hides all infoOnly clone ports when same IP has a truthful statusResponse on same (map, max)', () {
      final items = <FakeItem>[
        for (var p = 20000; p < 20010; p++)
          fakeItemOf(_q3Status(
            host: '172.233.19.61',
            port: p,
            name: '*A51* FFA',
            map: 'vdamaged',
            max: 64,
            players: [for (var i = 0; i < 26; i++) '$i 15 "Player$i"'],
          )),
        for (var p = 20010; p < 20050; p++)
          fakeItemOf(_q3Info(
            host: '172.233.19.61',
            port: p,
            name: 'A51|FFA BR',
            map: 'vdamaged',
            clients: 63,
            max: 64,
          )),
      ];
      final why = judgeFakes(items);
      // Only port 20000 (*A51* FFA, statusResponse) survives.
      expect(why[0], isNull);
      for (var i = 1; i < 10; i++) {
        expect(why[i], 'clone flood: 10 identical servers on one address');
      }
      for (var i = 10; i < 50; i++) {
        expect(why[i], 'clone flood: 40 duplicate info-only ports on one address');
      }
    });

    test('hides even a single infoOnly straggler port on a flood IP alongside truthful statusResponse', () {
      final items = <FakeItem>[
        for (var p = 20000; p < 20006; p++)
          fakeItemOf(_q3Status(
            host: '66.228.62.158',
            port: p,
            name: '*A51* FFA',
            map: 'vdamaged',
            max: 64,
            players: [for (var i = 0; i < 21; i++) '$i 20 "Player$i"'],
          )),
        // Single straggler infoOnly port with a different hostname and player count (like 66.228.62.158:20022).
        fakeItemOf(_q3Info(
          host: '66.228.62.158',
          port: 20022,
          name: 'A51|FFA US',
          map: 'vdamaged',
          clients: 63,
          max: 64,
        )),
      ];
      final why = judgeFakes(items);
      expect(why[0], isNull);
      for (var i = 1; i < 6; i++) {
        expect(why[i], 'clone flood: 6 identical servers on one address');
      }
      expect(why[6], 'clone flood: duplicate info-only port on one address');
    });

    test('Rule 2: hides all ports of >= 6 allInfoOnly clone flood even without truthful twin', () {
      final items = [
        for (var p = 20000; p < 20010; p++)
          fakeItemOf(_q3Info(host: '172.233.19.61', port: p, name: 'A51|FFA BR', map: 'vdamaged', clients: 63, max: 64)),
      ];
      final why = judgeFakes(items);
      expect(why, everyElement('clone flood: 10 duplicate info-only ports on one address'));

      // Smaller 3-port infoOnly group without a truthful twin keeps 1 canonical row.
      final smallInfoOnly = [
        for (var p = 20000; p < 20003; p++)
          fakeItemOf(_q3Info(host: '172.233.19.62', port: p, name: 'Small Info', map: 'q3dm17', clients: 12, max: 32)),
        for (var p = 20100; p < 20103; p++)
          fakeItemOf(_q3Status(host: '172.233.19.62', port: p, name: 'Other $p', map: 'q3dm$p', max: 16)),
      ];
      final smallWhy = judgeFakes(smallInfoOnly);
      expect(smallWhy[0], isNull);
      expect(smallWhy[1], 'clone flood: 3 identical servers on one address');
      expect(smallWhy[2], 'clone flood: 3 identical servers on one address');

      // CoD4X infoResponse carries shortversion so infoOnly is false.
      final cod4x = [
        for (var p = 28960; p < 28966; p++)
          fakeItemOf(_q3Info(
            host: '198.51.100.70',
            port: p,
            name: 'CoD4X Server $p',
            map: 'mp_crash',
            clients: 10,
            max: 32,
            version: 'CoD4 X 1.8',
          )),
      ];
      expect(judgeFakes(cod4x), everyElement(isNull));
    });
  });

  group('Layer 3: zero-packet same-IP and cross-IP exact-roster deduplication', () {
    test('deduplicates 92.38.139.65 multi-port mirrors while keeping 27960, lowest port, and distinct servers', () {
      final freePlayers = ['0 11 "^1mmmmmmmmmmm"', '0 4 "nobody"', '6 73 "ANNA"', '16 17 "TT"'];
      final freezePlayers = ['25 25 "Sirius"', '34 22 "ion care"', '31 39 "BugsBunny"'];
      final duelPlayers = ['0 18 "LAMBADA"', '0 20 "zoom"', '0 12 "zloDey"'];

      final items = <FakeItem>[
        for (final p in [2026, 7700, 7707, 7770, 27960])
          fakeItemOf(_q3Status(host: '92.38.139.65', port: p, name: '***2026 FREE', map: 'mjkq3adm1', max: 64, players: freePlayers)),
        for (final p in [7790, 7997, 27977])
          fakeItemOf(_q3Status(host: '92.38.139.65', port: p, name: 'Q3MSK FREEZE', map: 'uberkill', max: 44, players: freezePlayers)),
        fakeItemOf(_q3Status(host: '92.38.139.65', port: 27961, name: 'Q3MSK 1v1', map: 'ztn3tourney1', max: 15, players: duelPlayers)),
      ];
      final why = judgeFakes(items);
      // 2026, 7700, 7707, 7770 hidden; 27960 kept.
      expect(why[0], 'clone flood: 5 identical servers on one address');
      expect(why[1], 'clone flood: 5 identical servers on one address');
      expect(why[2], 'clone flood: 5 identical servers on one address');
      expect(why[3], 'clone flood: 5 identical servers on one address');
      expect(why[4], isNull);
      // 7790 kept (lowest port, no 27960); 7997 and 27977 hidden.
      expect(why[5], isNull);
      expect(why[6], 'clone flood: 3 identical servers on one address');
      expect(why[7], 'clone flood: 3 identical servers on one address');
      // Distinct 1v1 server stays visible.
      expect(why[8], isNull);
    });

    test('Layer 3a catches 2-port same-IP mirrors and mirrors with different names or score drift', () {
      final playersEarly = ['10 15 "^1Alpha"', '5 20 "Bravo"', '2 25 "Charlie"'];
      final playersLater = ['18 16 "^2Alpha"', '9 21 "Bravo"', '4 24 "Charlie"'];
      final items = <FakeItem>[
        fakeItemOf(_q3Status(host: '92.38.139.66', port: 7700, name: 'Mirror West', map: 'q3dm17', max: 32, players: playersEarly)),
        fakeItemOf(_q3Status(host: '92.38.139.66', port: 27960, name: 'Mirror Main', map: 'q3dm17', max: 32, players: playersLater)),
      ];
      final why = judgeFakes(items);
      expect(why[0], 'duplicate mirror on same address');
      expect(why[1], isNull);
    });

    test('Layer 3b deduplicates cross-IP regional mirrors (>= 5 players) keeping lowest ping', () {
      final rosterA = ['10 20 "Alpha"', '8 25 "Bravo"', '6 30 "Charlie"', '4 35 "Delta"', '2 40 "Echo"'];
      final rosterB = ['15 22 "Echo"', '12 24 "Delta"', '9 28 "Charlie"', '7 31 "Bravo"', '5 39 "Alpha"'];
      final items = <FakeItem>[
        fakeItemOf(_q3Status(host: '66.228.62.158', port: 20000, name: '*A51* FFA', map: 'vdamaged', max: 64, players: rosterA).copyWith(pingMs: 140)),
        fakeItemOf(_q3Status(host: '172.233.19.61', port: 20000, name: '^1*A51* FFA', map: 'vdamaged', max: 64, players: rosterB).copyWith(pingMs: 32)),
        fakeItemOf(_q3Status(host: '139.162.100.5', port: 27960, name: '*A51* FFA', map: 'vdamaged', max: 64, players: rosterA).copyWith(pingMs: 85)),
        fakeItemOf(_q3Status(host: '45.79.10.2', port: 20000, name: '*A51* FFA', map: 'vdamaged', max: 64, players: rosterA).copyWith(pingMs: 0)),
      ];
      final why = judgeFakes(items);
      expect(why[0], 'duplicate mirror on another address');
      expect(why[1], isNull, reason: 'lowest positive ping (32 ms) stays canonical');
      expect(why[2], 'duplicate mirror on another address');
      expect(why[3], 'duplicate mirror on another address');
    });

    test('Layer 3b tie-breaks equal ping by !infoOnly, port 27960, lowest port, then host sort', () {
      final roster = ['1 10 "P1"', '2 10 "P2"', '3 10 "P3"', '4 10 "P4"', '5 10 "P5"'];
      final hash = q3RosterHash([(1, 'P1'), (2, 'P2'), (3, 'P3'), (4, 'P4'), (5, 'P5')]);
      // Port 27960 wins over lower port when pings tie.
      final tiePort = <FakeItem>[
        fakeItemOf(_q3Status(host: '10.0.0.1', port: 20000, name: '*A51* FFA', map: 'vdamaged', max: 64, players: roster).copyWith(pingMs: 40)),
        fakeItemOf(_q3Status(host: '10.0.0.2', port: 27960, name: '*A51* FFA', map: 'vdamaged', max: 64, players: roster).copyWith(pingMs: 40)),
      ];
      expect(judgeFakes(tiePort), ['duplicate mirror on another address', isNull]);

      // Host sort breaks complete ties deterministically.
      final tieHost = <FakeItem>[
        FakeItem('10.0.0.9', 27960, '*A51* FFA', 5, 64, 0, false, false, map: 'vdamaged', rosterHash: hash, pingMs: 40),
        FakeItem('10.0.0.2', 27960, '*A51* FFA', 5, 64, 0, false, false, map: 'vdamaged', rosterHash: hash, pingMs: 40),
      ];
      expect(judgeFakes(tieHost), ['duplicate mirror on another address', isNull]);
    });

    test('Rule 3: collapses 2-bot same-IP clones, ephemeral 3-port mirrors, and preserves dual-protocol Sufni.eu', () {
      // 2-bot Artifex FFA 3-port clones on 185.150.190.21 -> keeps 27960 only.
      final twoBots = ['5 0 "Ranger"', '3 0 "Sarge"'];
      final artifexFfa = [
        for (final p in [27960, 27961, 55801])
          fakeItemOf(_q3Status(host: '185.150.190.21', port: p, name: 'Artifex {FFA}', map: 'q3dm17', max: 32, players: twoBots)),
      ];
      expect(judgeFakes(artifexFfa), [isNull, 'duplicate mirror on same address', 'duplicate mirror on same address']);

      // Empty 3-port ephemeral mirror (Artifex Defrag on 185.150.190.25) -> keeps 27960 only.
      final artifexDefrag = [
        for (final p in [27960, 27961, 55892])
          fakeItemOf(_q3Status(host: '185.150.190.25', port: p, name: 'Artifex {Defrag}', map: 'df_map', max: 16)),
      ];
      expect(judgeFakes(artifexDefrag), [isNull, 'duplicate mirror on same address', 'duplicate mirror on same address']);

      // Dual-protocol non-flood server Sufni.eu (1.16n P43 + 1.32c P68) -> keeps BOTH ports.
      final bots4 = ['0 0 "Hossman"', '0 0 "Bitterman"', '0 0 "Hossman"', '0 0 "Uriel"'];
      final sufni = [
        fakeItemOf(_q3Status(
          host: '79.172.212.116',
          port: 27960,
          name: 'Sufni.eu',
          map: 'q3dm5',
          max: 16,
          protocol: 43,
          version: 'Q3 1.16n dual-protocol build 49',
          players: bots4,
        )),
        fakeItemOf(_q3Status(
          host: '79.172.212.116',
          port: 27961,
          name: 'Sufni.eu',
          map: 'q3dm5',
          max: 16,
          protocol: 68,
          version: 'Q3 1.32c dual-protocol build 49',
          players: bots4,
        )),
      ];
      expect(judgeFakes(sufni), [isNull, isNull]);

      // PlayGround.ru standard-port empty servers with shared names -> all preserved.
      final pg = [
        for (var p = 27963; p <= 27966; p++)
          fakeItemOf(_q3Status(host: '212.42.38.88', port: p, name: 'PlayGround.ru 1v1 Server', map: 'ztn3tourney1', max: 16)),
        for (var p = 27961; p <= 27962; p++)
          fakeItemOf(_q3Status(host: '212.42.38.88', port: p, name: 'PlayGround.ru TeamPlay 4vs4', map: 'ospdm5', max: 16)),
      ];
      expect(judgeFakes(pg), everyElement(isNull));
    });

    test('Rule 4: cross-IP deduplicates fpsclasico (.de/.eu) and BY/** mirrors keeping lowest ping', () {
      final threePlayers = ['10 20 "Alpha"', '8 25 "Bravo"', '6 30 "Charlie"'];
      final fourHumans = [...threePlayers, '4 35 "Delta"'];
      final fps = [
        fakeItemOf(_q3Status(host: '213.202.230.213', port: 27961, name: '! UnFreeZe.fpsclasico.de (Dec 19, 14:58)', map: 'q3dm6', max: 22, players: fourHumans).copyWith(pingMs: 25)),
        fakeItemOf(_q3Status(host: '51.75.145.153', port: 27961, name: '! UnFreeZe.fpsclasico.eu (Dec 19, 14:58)', map: 'q3dm6', max: 22, players: fourHumans).copyWith(pingMs: 15)),
        fakeItemOf(_q3Status(host: '213.202.230.213', port: 27963, name: '! glacius.fpsclasico.de (Dec 19, 14:58)', map: 'q3dm17', max: 22, players: threePlayers).copyWith(pingMs: 16)),
        fakeItemOf(_q3Status(host: '51.75.145.153', port: 27963, name: '! glacius.fpsclasico.eu (Dec 19, 14:58)', map: 'q3dm17', max: 22, players: threePlayers).copyWith(pingMs: 30)),
      ];
      expect(judgeFakes(fps), ['duplicate mirror on another address', isNull, isNull, 'duplicate mirror on another address']);

      // BY vs ** cross-IP mirror with 4+ humans (or alike names) keeps lowest ping.
      final byMirror = [
        fakeItemOf(_q3Status(host: '155.212.244.120', port: 27970, name: '! BY FreezePlus', map: 'q3dm6', max: 15, players: fourHumans).copyWith(pingMs: 48)),
        fakeItemOf(_q3Status(host: '78.141.222.40', port: 27970, name: '! **FreezePlus', map: 'q3dm6', max: 15, players: fourHumans).copyWith(pingMs: 16)),
        // Even completely different names cluster when >= 4 non-bot players share exact (map, max, rosterHash).
        fakeItemOf(_q3Status(host: '198.51.100.11', port: 27960, name: 'Regional Mirror East', map: 'pro-q3dm6', max: 20, players: fourHumans).copyWith(pingMs: 55)),
        fakeItemOf(_q3Status(host: '198.51.100.12', port: 27960, name: 'Completely Different Label', map: 'pro-q3dm6', max: 20, players: fourHumans).copyWith(pingMs: 22)),
      ];
      expect(judgeFakes(byMirror), ['duplicate mirror on another address', isNull, 'duplicate mirror on another address', isNull]);
    });

    test('Layer 3b has zero false positives when < 3 players, unrelated bot-only servers, or different maps/max', () {
      final twoPlayers = ['10 20 "Alpha"', '8 25 "Bravo"'];
      final threeBots = ['10 0 "Sarge"', '8 0 "Visor"', '6 0 "Ranger"'];
      final items = <FakeItem>[
        // Only 2 players -> never cross-IP deduped even with identical name/map/max/roster.
        fakeItemOf(_q3Status(host: '198.51.100.1', port: 27960, name: 'Same Name', map: 'q3dm6', max: 24, players: twoPlayers).copyWith(pingMs: 20)),
        fakeItemOf(_q3Status(host: '198.51.100.2', port: 27960, name: 'Same Name', map: 'q3dm6', max: 24, players: twoPlayers).copyWith(pingMs: 60)),
        // 3 default bots (< 4 humans) on unrelated server names -> never cross-IP deduped.
        fakeItemOf(_q3Status(host: '198.51.100.3', port: 27960, name: 'Alpha Quake Arena', map: 'q3dm17', max: 16, players: threeBots).copyWith(pingMs: 20)),
        fakeItemOf(_q3Status(host: '198.51.100.4', port: 27960, name: 'Zephyr Frag House', map: 'q3dm17', max: 16, players: threeBots).copyWith(pingMs: 45)),
        // Different max slots -> never cross-IP deduped.
        fakeItemOf(_q3Status(host: '198.51.100.5', port: 27960, name: 'Same Name', map: 'q3dm6', max: 16, players: threeBots).copyWith(pingMs: 20)),
        fakeItemOf(_q3Status(host: '198.51.100.6', port: 27960, name: 'Same Name', map: 'q3dm6', max: 32, players: threeBots).copyWith(pingMs: 45)),
      ];
      expect(judgeFakes(items), everyElement(isNull));
    });

    test('zero false positives on legitimate multi-port hosts (sid@contabo, GOS.ST, ftwgl)', () {
      final items = <FakeItem>[
        // Same-IP host with same name across different maps (sid@contabo@corkscrew): never hidden.
        for (var i = 0; i < 8; i++)
          fakeItemOf(_q3Status(
            host: '167.86.109.18',
            port: 27960 + i,
            name: 'sid@contabo@corkscrew',
            map: 'map_$i',
            max: 10,
            players: ['${20 + i} 0 "Ranger"', '5 0 "Klesk"', '7 0 "Cadavre"', '5 0 "Uriel"'],
          )),
        // Same-IP multi-server host (Nightfall / GOS.ST / PlayGround.ru) with distinct names and rosters.
        for (var i = 0; i < 10; i++)
          fakeItemOf(_q3Status(
            host: '152.53.120.228',
            port: 27960 + i,
            name: 'GOS.ST CTF ${i + 1}',
            map: 'q3wcp9',
            max: 16,
            players: ['${10 + i} 20 "PlayerA$i"', '${8 + i} 22 "PlayerB$i"', '${5 + i} 25 "PlayerC$i"'],
          )),
        // Empty multi-port host with identical name/map on standard ports (ftwgl.net): never hidden.
        for (var i = 0; i < 8; i++)
          fakeItemOf(_q3Status(
            host: '107.173.71.76',
            port: 27960 + i,
            name: 'www.ftwgl.net',
            map: 'ut4_prominence',
            max: 30,
          )),
      ];
      expect(judgeFakes(items), everyElement(isNull));
    });
  });

  test('persistFarms: false evaluates farm verdicts without mutating FarmNotes', () {
    final items = <FakeItem>[
      // Small legitimate host holding a name that the farm copies.
      const FakeItem('198.51.100.1', 27015, 'Real Community Pub', 12, 32, 0, true, false, answered: true, map: 'de_dust2'),
      // 65 answered ports on one IP copying that name -> farm verdict fires.
      for (var i = 0; i < 65; i++)
        FakeItem('203.0.113.77', 27000 + i, 'Real Community Pub', 10, 32, 0, true, false, answered: true, map: 'de_dust2'),
    ];
    final farms = FarmNotes();
    final dry = judgeFakes(items, farms: farms, persistFarms: false);
    expect(dry.first, isNull);
    expect(dry.skip(1), everyElement('farm (sample: copies of servers on other addresses): 65 servers on one address'));
    expect(farms.length, 0);
    expect(farms.of('203.0.113.77'), isNull);

    final persisted = judgeFakes(items, farms: farms, persistFarms: true);
    expect(persisted.skip(1), everyElement('farm (sample: copies of servers on other addresses): 65 servers on one address'));
    expect(farms.length, 1);
    expect(farms.of('203.0.113.77'), isNotEmpty);
  });

  test('hiddenReport groups clone flood reasons into one summary kind', () {
    final item = FakeItem('172.233.19.61', 20002, 'A51|FFA BR', 63, 64, 0, false, false, map: 'vdamaged', infoOnly: true);
    final (_, text) = hiddenReport(
      2,
      [
        FakeEntry(item, 'clone flood: 40 duplicate info-only ports on one address'),
        FakeEntry(item, 'clone flood: 10 identical servers on one address'),
      ],
      'Quake 3 Arena',
    );
    expect(text, contains('2  clone flood (duplicate servers on one address)'));
  });

  group('GoldSrc visible slots and same-name canonical port preservation', () {
    test('small-IP GoldSrc servers with sv_visiblemaxplayers 33..100 and players <= 32 stay visible', () {
      for (final max in const [33, 34, 64, 100]) {
        final legit = FakeItem('198.51.100.20', 27015, 'Real CS 1.6 Pub', 24, max, 0, true, false, answered: true, map: 'de_dust2');
        expect(judgeSingleFake(legit), isNull, reason: 'max=$max players=24 should pass judgeSingleFake');
        expect(judgeFakes([legit]), [isNull], reason: 'max=$max players=24 on small IP should pass judgeFakes');
      }

      // 255-slot (or > 100) mirror is always flagged.
      const mirror255 = FakeItem('198.51.100.21', 27015, 'Mirror 255', 0, 255, 0, true, false);
      expect(judgeSingleFake(mirror255), '255 slots (more than GoldSrc can have)');
      expect(judgeFakes([mirror255]), ['255 slots (more than GoldSrc can have)']);

      // GoldSrc hard engine cap: > 32 players on non-TV GoldSrc is always impossible.
      const over32 = FakeItem('198.51.100.22', 27015, 'Impossible 33/32 HLDS', 33, 32, 0, true, false);
      expect(judgeSingleFake(over32), '33 players (more than GoldSrc can have)');
      expect(judgeFakes([over32]), ['33 players (more than GoldSrc can have)']);

      const over36 = FakeItem('198.51.100.22', 27015, 'Fake 38 Players', 38, 64, 0, true, false);
      expect(judgeSingleFake(over36), '64 slots (more than GoldSrc can have)');
      expect(judgeFakes([over36]), ['64 slots (more than GoldSrc can have)']);

      // Multi-port flood IP (n >= 6) with max = 64 is still flagged.
      final flood = [
        for (var i = 0; i < 6; i++) FakeItem('198.51.100.23', 27015 + i, 'Flood $i', 10, 64, 0, true, false),
      ];
      expect(judgeFakes(flood), everyElement('64 slots (more than GoldSrc can have)'));

      // Confirmed farm IP with max = 64 is flagged.
      final farms = FarmNotes()..set('198.51.100.24', 'sample: farm');
      final farmItems = [
        for (var i = 0; i < 31; i++) FakeItem('198.51.100.24', 27015 + i, 'Farm $i', 20, 64, 0, true, false),
      ];
      expect(judgeFakes(farmItems, farms: farms), everyElement(isNotNull));
    });

    test('same name >= 20 preserves real :27015 server on non-farm IP while hiding ghost ports', () {
      final items = <FakeItem>[
        for (var p = 27000; p < 27015; p++)
          FakeItem('37.230.210.253', p, 'Public CS 1.6', 0, 32, 0, true, false, map: 'de_dust2'),
        const FakeItem('37.230.210.253', 27015, 'Public CS 1.6', 18, 32, 0, true, false, answered: true, map: 'de_dust2'),
        for (var p = 27016; p < 27026; p++)
          FakeItem('37.230.210.253', p, 'Public CS 1.6', 0, 32, 0, true, false, map: 'de_dust2'),
      ];
      final why = judgeFakes(items);
      for (var i = 0; i < items.length; i++) {
        if (items[i].port == 27015) {
          expect(why[i], isNull, reason: 'real occupied :27015 server stays visible');
        } else {
          expect(why[i], 'same name 26 times on one address, mostly empty');
        }
      }

      // On a confirmed farm IP, all ports are hidden (none preserved).
      final farmItems = <FakeItem>[
        for (var i = 0; i < 61; i++)
          FakeItem('198.51.100.25', 27015 + i, 'Farm Twin', i == 0 ? 12 : 0, 32, 0, true, false),
      ];
      final farms = FarmNotes()..set('198.51.100.25', 'sample: farm');
      expect(judgeFakes(farmItems, farms: farms), everyElement(isNotNull));
    });

    test('F6 synchronous random-token detection flags only randomToken rows on IP with >= 20 rows and >= 50% randomToken', () {
      String token(int i) => 'aB${i % 10}dE${(i + 3) % 10}gH${(i + 7) % 10}jK${(i + 5) % 10}mN';
      // 20 unanswered rows: 10 randomToken (50%) + 10 normal -> only the 10 randomToken rows are flagged (0% FP on normal rows).
      final atThreshold = <FakeItem>[
        for (var i = 0; i < 10; i++) FakeItem('198.51.100.60', 27000 + i, token(i), 20, 32, 0, true, false),
        for (var i = 10; i < 20; i++) FakeItem('198.51.100.60', 27000 + i, 'Normal Server $i', 20, 32, 0, true, false),
      ];
      final judged = judgeFakes(atThreshold);
      expect(judged.sublist(0, 10), everyElement('farm: random names (20 servers on one address)'));
      expect(judged.sublist(10), everyElement(isNull));
      // Skipped when farm rules are disabled (e.g. Doom lists).
      expect(judgeFakes(atThreshold, farm: false), everyElement(isNull));

      // 20 rows with only 9 randomToken (45% < 50%) -> not flagged.
      final belowRatio = <FakeItem>[
        for (var i = 0; i < 9; i++) FakeItem('198.51.100.61', 27000 + i, token(i), 10, 32, 0, true, false),
        for (var i = 9; i < 20; i++) FakeItem('198.51.100.61', 27000 + i, 'Normal Server $i', 10, 32, 0, true, false),
      ];
      expect(judgeFakes(belowRatio), everyElement(isNull));

      // 19 rows with 100% randomToken (< 20 rows) -> not flagged by F6 count threshold.
      final belowCount = <FakeItem>[
        for (var i = 0; i < 19; i++) FakeItem('198.51.100.62', 27000 + i, token(i), 10, 32, 0, true, false),
      ];
      expect(judgeFakes(belowCount), everyElement(isNull));
    });

    test('Source/CS2 impossible slots (>=128 or players>65), spoofed 9.99.9.9, GoldSrc >32 players, DayZ 255 bot farm with 0% FP controls', () {
      // CS:S / CS:GO / CS2 non-TV max >= 128 or players > 65 -> flagged immediately.
      final css255 = fakeItemOf(const ServerRecord(
        name: 'SGaming.RU DUST2',
        game: 'Counter-Strike: Source',
        players: 1,
        max: 255,
        map: 'de_dust2',
        pingMs: 0,
        host: '91.219.149.43',
        port: 10001,
        appId: 240,
        version: '11345315',
      ));
      expect(judgeSingleFake(css255), '255 slots (more than Source/CS2 can have)');
      expect(judgeFakes([css255]), ['255 slots (more than Source/CS2 can have)']);

      final csgo128 = fakeItemOf(const ServerRecord(
        name: 'Fake 128',
        game: 'Counter-Strike: Global Offensive',
        players: 40,
        max: 128,
        map: 'de_mirage',
        pingMs: 0,
        host: '91.227.18.103',
        port: 27015,
        appId: 4465480,
        version: '1.38.8.1',
      ));
      expect(judgeSingleFake(csgo128), '128 slots (more than Source/CS2 can have)');

      // CS2 / CS:GO spoofed version 9.99.9.9 -> flagged immediately.
      final cs2SpoofVer = fakeItemOf(const ServerRecord(
        name: 'STALNOY.PRO AWP',
        game: 'Counter-Strike 2',
        players: 0,
        max: 24,
        map: 'de_mirage',
        pingMs: 0,
        host: '94.247.214.248',
        port: 27017,
        appId: 730,
        version: '9.99.9.9',
      ));
      expect(judgeSingleFake(cs2SpoofVer), 'spoofed server version (9.99.9.9)');
      expect(judgeFakes([cs2SpoofVer]), ['spoofed server version (9.99.9.9)']);

      // GoldSrc >32 players on non-TV server -> impossible, always flagged.
      const gs33of32 = FakeItem('198.51.100.71', 27015, 'Impossible 33/32', 33, 32, 0, true, false);
      expect(judgeSingleFake(gs33of32), '33 players (more than GoldSrc can have)');
      const gs37of32 = FakeItem('198.51.100.71', 27015, 'Over36 Fake', 37, 32, 0, true, false);
      expect(judgeSingleFake(gs37of32), '37 players (more than GoldSrc can have)');

      // Source/CS2 human players (players - bots) > 65 is flagged, while 60 humans + 10 bots on 70 slots stays visible.
      final cs2Humans66 = fakeItemOf(const ServerRecord(
        name: 'Impossible 66 Humans',
        game: 'Counter-Strike 2',
        players: 66,
        max: 66,
        bots: 0,
        map: 'de_mirage',
        pingMs: 20,
        host: '198.51.100.72',
        port: 27015,
        appId: 730,
        version: '1.42.0.2',
      ));
      expect(judgeSingleFake(cs2Humans66), '66 players (more than Source/CS2 can have)');
      final cs2BotsOk = fakeItemOf(const ServerRecord(
        name: 'Community 60 + 10 Bots',
        game: 'Counter-Strike 2',
        players: 70,
        max: 70,
        bots: 10,
        map: 'de_mirage',
        pingMs: 20,
        host: '198.51.100.73',
        port: 27015,
        appId: 730,
        version: '1.42.0.2',
      ));
      expect(judgeSingleFake(cs2BotsOk), isNull);

      // Spoofed versions: CS2 major >= 9 (30.00.0.0) and CS:GO Legacy running CS2 versions (1.42.0.2).
      expect(isCs2SpoofedVersion('9.99.9.9'), isTrue);
      expect(isCs2SpoofedVersion('30.00.0.0'), isTrue);
      expect(isCs2SpoofedVersion('1.42.0.2'), isFalse);
      expect(isCs2SpoofedVersion('1.99.9.9'), isFalse);
      expect(isCsgoSpoofedVersion('1.42.0.2'), isTrue);
      expect(isCsgoSpoofedVersion('2.0.0.0'), isTrue);
      expect(isCsgoSpoofedVersion('1.38.8.1'), isFalse);
      expect(isCsgoSpoofedVersion('1.99.9.9'), isFalse);
      final cs2Major30 = fakeItemOf(const ServerRecord(
        name: 'Spoofed CS2 30.00',
        game: 'Counter-Strike 2',
        players: 0,
        max: 24,
        map: 'de_mirage',
        pingMs: 0,
        host: '198.51.100.74',
        port: 27015,
        appId: 730,
        version: '30.00.0.0',
      ));
      expect(judgeSingleFake(cs2Major30), 'spoofed server version (30.00.0.0)');
      final csgoAsCs2 = fakeItemOf(const ServerRecord(
        name: 'Fake CSGO on CS2 Ver',
        game: 'Counter-Strike: Global Offensive',
        players: 0,
        max: 24,
        map: 'de_mirage',
        pingMs: 0,
        host: '198.51.100.75',
        port: 27015,
        appId: 4465480,
        version: '1.42.0.2',
      ));
      expect(judgeSingleFake(csgoAsCs2), 'spoofed server version (1.42.0.2)');

      // Exact-50-port and exact-60-port cloud churn farms are caught (fakeFarmSize = 49 -> >= 50).
      final fiftyFarm = [
        for (var i = 0; i < 50; i++) FakeItem('198.51.100.76', 27015 + i, 'Churn $i', 2, 32, 0, true, false),
      ];
      expect(farmSuspects(fiftyFarm), {'198.51.100.76'});
      final fortyNine = [
        for (var i = 0; i < 49; i++) FakeItem('198.51.100.77', 27015 + i, 'NotFarm $i', 2, 32, 0, true, false),
      ];
      expect(farmSuspects(fortyNine), isEmpty);

      // DayZ 255-slot bot farm -> flagged; Rearmed EU4 209/210 (bots=0) -> 0% FP!
      final dzBot255 = fakeItemOf(const ServerRecord(
        name: 'Hrevidale PvE',
        game: 'DayZ',
        players: 0,
        max: 255,
        bots: 253,
        map: 'chernarusplus',
        pingMs: 0,
        host: '103.102.230.134',
        port: 27775,
        appId: 221100,
        version: '1.30.164484',
      ));
      expect(judgeSingleFake(dzBot255), 'fake DayZ bot farm (253 bots on 255 slots)');

      // 0% FP controls: Rearmed 209/210, Net4ALL.RU CS2 27/65, CYBERSHOKE 16/64, GOTV 0/255, ClassicCounter 1.35.3.104, NoLobbyReservation 1.99.9.9.
      final controls = <FakeItem>[
        fakeItemOf(const ServerRecord(
          name: 'Rearmed EU4 | Solo Duo Trio',
          game: 'DayZ',
          players: 209,
          max: 210,
          bots: 0,
          map: 'chernarusplus',
          pingMs: 25,
          host: '193.25.252.22',
          port: 2302,
          appId: 221100,
          version: '1.30.164484',
        )),
        fakeItemOf(const ServerRecord(
          name: 'Zombie::[Net4ALL.RU]::Workshop|SSD [CS 2]',
          game: 'Counter-Strike 2',
          players: 27,
          max: 65,
          map: 'ze_map',
          pingMs: 30,
          host: '46.174.53.69',
          port: 27019,
          appId: 730,
          version: '1.42.0.2',
        )),
        fakeItemOf(const ServerRecord(
          name: 'CS2 DM | FFA #1 [DE] - CYBERSHOKE.NET',
          game: 'Counter-Strike 2',
          players: 16,
          max: 24,
          map: 'de_mirage',
          pingMs: 18,
          host: '51.68.170.125',
          port: 27015,
          appId: 730,
          version: '1.42.0.2',
        )),
        fakeItemOf(const ServerRecord(
          name: 'SourceTV Relay',
          game: 'Counter-Strike: Source',
          players: 5,
          max: 255,
          tv: true,
          map: 'de_dust2',
          pingMs: 20,
          host: '135.125.189.112',
          port: 27020,
          appId: 240,
          version: '11345315',
        )),
        fakeItemOf(const ServerRecord(
          name: 'EU | ClassicCounter | PUG',
          game: 'Counter-Strike 2',
          players: 10,
          max: 10,
          map: 'de_dust2',
          pingMs: 22,
          host: '152.53.253.249',
          port: 27016,
          appId: 730,
          version: '1.35.3.104',
        )),
        fakeItemOf(const ServerRecord(
          name: 'GameTime - MM HvH [2018 CSGO]',
          game: 'Counter-Strike: Global Offensive',
          players: 4,
          max: 40,
          map: 'de_mirage',
          pingMs: 28,
          host: '147.135.70.115',
          port: 27015,
          appId: 4465480,
          version: '1.99.9.9',
        )),
      ];
      for (final ctrl in controls) {
        expect(judgeSingleFake(ctrl), isNull, reason: 'control server ${ctrl.name} must stay visible');
      }
      expect(judgeFakes(controls), everyElement(isNull));
    });
  });

  group('bot farms, zero slots, TV relays and slots on a busy address', () {
    // the single judge and the list judge must agree
    void both(FakeItem it, Object? want) {
      expect(judgeSingleFake(it), want, reason: '${it.name} ${it.players}/${it.max} b=${it.bots} (single)');
      expect(judgeFakes([it]).single, want, reason: '${it.name} ${it.players}/${it.max} b=${it.bots} (list)');
    }

    FakeItem dayzLive(int players, int max, int bots) => fakeItemOf(ServerRecord(
          name: 'DayZ $players of $max',
          game: 'DayZ',
          players: players,
          max: max,
          bots: bots,
          map: 'chernarusplus',
          pingMs: 30,
          host: '198.51.100.90',
          port: 2302,
          appId: 221100,
          version: '1.30.164484',
        ));

    test('DayZ: only bots or more than 240 players is fake, as a feed row and as a live answer', () {
      final dayz = Rig.catalog.byKey('dayz')!;
      final feedRow = decodeFeedRow(dayz, {'a': '9.9.8.1:2302', 'n': 'Bots only', 'm': 'chernarusplus', 'p': 0, 'x': 127, 'b': 40, 'i': 221100})!;
      expect((feedRow.players, feedRow.max, feedRow.bots), (0, 127, 40));
      both(fakeItemOf(feedRow), 'fake DayZ bot farm (40 bots on 127 slots)');
      both(dayzLive(91, 127, 91), 'fake DayZ bot farm (91 bots on 127 slots)');
      both(dayzLive(255, 255, 255), 'fake DayZ bot farm (255 bots on 255 slots)');
      both(dayzLive(241, 250, 0), '241 players (more than DayZ can have)');

      both(dayzLive(230, 230, 0), isNull);
      both(dayzLive(240, 240, 0), isNull);
      both(dayzLive(0, 10, 0), isNull);
      both(dayzLive(20, 60, 5), isNull);
      final feedReal = decodeFeedRow(dayz, {'a': '9.9.8.1:2402', 'n': 'PvE with AI', 'm': 'chernarusplus', 'p': 20, 'x': 60, 'b': 5, 'i': 221100})!;
      both(fakeItemOf(feedReal), isNull);
    });

    test('players on zero slots are fake for GoldSrc, Source CS and DayZ only', () {
      both(const FakeItem('198.51.100.91', 27015, 'Answers 1 of 0', 1, 0, 0, true, false, answered: true, map: 'de_dust2'),
          '1 players on 0 slots');
      both(const FakeItem('198.51.100.91', 27016, 'CS2 1 of 0', 1, 0, 0, false, false, sourceCs: true, cs2: true), '1 players on 0 slots');
      both(dayzLive(3, 0, 0), '3 players on 0 slots');
      // a row not asked yet
      both(const FakeItem('198.51.100.91', 27017, 'Pending', 0, 0, 0, true, false), isNull);
      both(const FakeItem('198.51.100.91', 27960, 'Other engine', 1, 0, 0, false, false, map: 'q3dm17'), isNull);
      both(fakeItemOfRow(host: '198.51.100.91', port: 27961, name: 'Other engine row', game: 'Quake 3 Arena', players: '1 / 0'), isNull);
      expect(hiddenReport(1, [const FakeEntry(FakeItem('198.51.100.91', 27015, 'x', 1, 0, 0, true, false), '1 players on 0 slots')], 'Half-Life').$2,
          contains('1  more players than slots'));
    });

    test('an AGTV proxy with 127 slots in the feed is a TV relay', () {
      final hl = Rig.catalog.byKey('halflife_steam')!;
      Map<String, Object> row(String name, int port) => {'a': '9.9.8.2:$port', 'n': name, 'm': 'boot_camp', 'x': 127, 'v': '1.1.2.6'};
      final agtv = decodeFeedRow(hl, row('AGTV Proxy', 27020))!;
      expect((agtv.proto, agtv.tv, agtv.max), (48, false, 127));
      both(fakeItemOf(agtv), isNull);
      both(fakeItemOf(decodeFeedRow(hl, row('agtv proxy 2', 27021))!), isNull);
      // the name alone decides: the same row under another name goes
      both(fakeItemOf(decodeFeedRow(hl, row('AG Proxy', 27022))!), '127 slots (more than GoldSrc can have)');
      both(fakeItemOf(decodeFeedRow(hl, row('MAGTV1 Pub', 27023))!), '127 slots (more than GoldSrc can have)');
    });

    test('33 to 100 GoldSrc slots on a busy address: one such row stays, a majority goes', () {
      final hoster = [
        for (var i = 0; i < 8; i++) FakeItem('198.51.100.92', 27015 + i, 'Hoster $i', 6, 32, 0, true, false, map: 'map$i'),
        const FakeItem('198.51.100.92', 27030, 'OpFor 48', 9, 48, 0, true, false, map: 'op4_bootcamp'),
      ];
      expect(judgeFakes(hoster), everyElement(isNull));

      // 2 of 6 over 32 is under the 3 rows, 3 of 7 is under half
      for (final (over, all) in const [(2, 6), (3, 7)]) {
        final few = [
          for (var i = 0; i < all; i++) FakeItem('198.51.100.93', 27015 + i, 'Few $i', 6, i < over ? 50 : 32, 0, true, false, map: 'map$i'),
        ];
        expect(judgeFakes(few), everyElement(isNull), reason: '$over of $all');
      }
      // TV relays do not count as rows over 32
      final withTv = [
        for (var i = 0; i < 3; i++) FakeItem('198.51.100.94', 27020 + i, 'HLTV $i', 0, 127, 0, true, false, tv: true),
        const FakeItem('198.51.100.94', 27015, 'HLDM 48', 9, 48, 0, true, false, map: 'crossfire'),
        for (var i = 0; i < 2; i++) FakeItem('198.51.100.94', 27016 + i, 'Pub $i', 6, 32, 0, true, false, map: 'map$i'),
      ];
      expect(judgeFakes(withTv), everyElement(isNull));

      final farm = [
        for (var i = 0; i < 19; i++) FakeItem('198.51.100.95', 27015 + i, 'Row $i', 6, i < 17 ? 64 : 32, 0, true, false, map: 'map$i'),
      ];
      final why = judgeFakes(farm);
      expect(why.sublist(0, 17), everyElement('64 slots (more than GoldSrc can have)'));
      expect(why.sublist(17), everyElement(isNull));
    });

    test('a CS 1.6 feed row with protocol 0 or 48 trips no rule', () {
      final cs16 = Rig.catalog.byKey('counterstrike16')!;
      final p48 = decodeFeedRow(cs16, {'a': '9.9.8.3:27015', 'n': 'CS Pub', 'm': 'de_dust2', 'p': 12, 'x': 32, 'i': 10, 'v': '1.1.2.7/Stdio'})!;
      final p0 = decodeFeedRow(cs16, {'a': '9.9.8.3:27016', 'n': 'CS Pub 2', 'm': 'de_inferno', 'p': 31, 'x': 32, 'b': 2})!;
      expect((p48.proto, p0.proto), (48, 0));
      both(fakeItemOf(p48), isNull);
      both(fakeItemOf(p0), isNull);
      expect(judgeFakes([fakeItemOf(p48), fakeItemOf(p0)]), everyElement(isNull));
    });

    test('GoldSrc proto 40-48 slot caps never fire on non-GoldSrc games like Minecraft Java 1.8 (proto 47, 40/100)', () {
      const mc18 = ServerRecord(
        name: 'Survival 1.8.9',
        game: 'Minecraft',
        players: 40,
        max: 100,
        map: '',
        pingMs: 25,
        host: '198.51.100.88',
        port: 25565,
        proto: 47,
        version: '1.8.9',
      );
      expect(fakeItemOf(mc18, family: 'mc').goldSrc, isFalse);
      both(fakeItemOf(mc18, family: 'mc'), isNull);
      // Even without explicit family, Minecraft game title must not be misclassified as GoldSrc.
      expect(fakeItemOf(mc18).goldSrc, isFalse);
      both(fakeItemOf(mc18), isNull);
      expect(
        fakeItemOfRow(
          host: '198.51.100.88',
          port: 25565,
          name: 'Survival 1.8.9',
          game: 'Minecraft',
          players: '40 / 100',
          version: '1.8.9 (P47)',
          family: 'mc',
        ).goldSrc,
        isFalse,
      );

      // Actual GoldSrc proto 47 with 40/100 players is still caught.
      const goldFake = ServerRecord(
        name: 'Fake CS',
        game: 'Counter-Strike 1.6',
        players: 40,
        max: 100,
        map: 'de_dust2',
        pingMs: 25,
        host: '198.51.100.89',
        port: 27015,
        proto: 47,
        version: '1.1.2.6 (P47)',
      );
      expect(fakeItemOf(goldFake, family: 'goldsrc').goldSrc, isTrue);
      both(fakeItemOf(goldFake, family: 'goldsrc'), '100 slots (more than GoldSrc can have)');
      both(fakeItemOf(goldFake.copyWith(max: 32), family: 'goldsrc'), '40 players (more than GoldSrc can have)');
    });

    test('HL and OpFor 48/50-slot GoldSrc mods pass while CS 1.6 and >100-slot HL fakes stay caught', () {
      const hl48 = ServerRecord(
        name: 'Half-Life Crossfire 48',
        game: 'Half-Life (Steam)',
        players: 42,
        max: 48,
        map: 'crossfire',
        folder: 'valve',
        appId: 70,
        proto: 48,
        pingMs: 25,
        host: '198.51.100.120',
        port: 27015,
      );
      const opfor50 = ServerRecord(
        name: 'Opposing Force 50',
        game: 'Half-Life: Opposing Force',
        players: 46,
        max: 50,
        map: 'op4_bootcamp',
        folder: 'gearbox',
        appId: 50,
        proto: 48,
        pingMs: 30,
        host: '198.51.100.120',
        port: 27016,
      );
      expect(fakeItemOf(hl48, family: 'goldsrc').hlMod, isTrue);
      expect(fakeItemOf(opfor50, family: 'goldsrc').hlMod, isTrue);
      both(fakeItemOf(hl48, family: 'goldsrc'), isNull);
      both(fakeItemOf(opfor50, family: 'goldsrc'), isNull);

      // Multi-port HL/OpFor hoster running 6 48-slot servers must not trigger manyOver32.
      final hlHoster = [
        for (var i = 0; i < 6; i++)
          fakeItemOf(hl48.copyWith(name: 'HLDM $i', port: 27015 + i, map: 'map_$i'), family: 'goldsrc'),
      ];
      expect(judgeFakes(hlHoster), everyElement(isNull));

      // CS 1.6 (cstrike / appId 10) stays strictly capped at 32.
      const cs48 = ServerRecord(
        name: 'Fake CS 48',
        game: 'Half-Life (Steam)',
        players: 40,
        max: 48,
        map: 'de_dust2',
        folder: 'cstrike',
        appId: 10,
        proto: 48,
        pingMs: 25,
        host: '198.51.100.121',
        port: 27015,
      );
      expect(fakeItemOf(cs48, family: 'goldsrc').hlMod, isFalse);
      both(fakeItemOf(cs48, family: 'goldsrc'), '48 slots (more than GoldSrc can have)');

      // HL fake claiming >100 slots (e.g. 128) is still caught.
      both(fakeItemOf(hl48.copyWith(max: 128), family: 'goldsrc'), '128 slots (more than GoldSrc can have)');
    });

    test('Space Station 14 softMax allows players above soft_max_players', () {
      const ss14Rec = ServerRecord(
        name: 'WizDen Lizard',
        game: 'Space Station 14',
        gameKey: 'ss14',
        players: 95,
        max: 80,
        map: 'Saltern',
        pingMs: 0,
        host: '',
        port: 0,
        invite: 'ss14://5.196.40.85:1212',
      );
      expect(fakeItemOf(ss14Rec).softMax, isTrue);
      both(fakeItemOf(ss14Rec), isNull);
      final ss14Row = fakeItemOfRow(
        host: '',
        port: 0,
        name: 'WizDen Lizard',
        game: 'Space Station 14',
        players: '95 / 80',
      );
      expect(ss14Row.softMax, isTrue);
      both(ss14Row, isNull);

      // Non-SS14 games still reject players > max + 4.
      const regularOver = ServerRecord(
        name: 'Regular Over',
        game: 'Quake 3 Arena',
        players: 95,
        max: 80,
        map: 'q3dm17',
        pingMs: 20,
        host: '198.51.100.122',
        port: 27960,
      );
      expect(fakeItemOf(regularOver).softMax, isFalse);
      both(fakeItemOf(regularOver), '95 players on 80 slots');
    });

    test('TV name spoof on answered non-TV server is rejected while real tv:true and unanswered feed TV pass', () {
      // Answered A2S server (type != 'p', so tv == false) putting HLTV in its name cannot dodge slot caps.
      const spoofGoldSrc = FakeItem('198.51.100.130', 27015, 'Fake HLTV 255', 10, 255, 0, true, false, answered: true, tv: false);
      both(spoofGoldSrc, '255 slots (more than GoldSrc can have)');
      const spoofSource = FakeItem('198.51.100.130', 27016, 'Fake SourceTV 255', 10, 255, 0, false, false,
          answered: true, tv: false, sourceCs: true, cs2: true);
      both(spoofSource, '255 slots (more than Source/CS2 can have)');

      // Real answered TV relay (type == 'p', tv == true) passes.
      const realTv = FakeItem('198.51.100.130', 27020, 'Match Relay', 0, 255, 0, true, false, answered: true, tv: true);
      both(realTv, isNull);

      // Unanswered feed row matching TV name pattern still passes (feed has no A2S server type).
      const feedTv = FakeItem('198.51.100.130', 27021, 'HLTV Proxy', 0, 255, 0, true, false, answered: false, tv: false);
      both(feedTv, isNull);
    });

    test('same-name rule skips default names held by > 3 other hosts and skips hosts with stored clean verdict', () {
      // 4 other small hosts share the default name "Left 4 Dead 2" -> host with 22 empty instances is skipped.
      final defaultNameList = <FakeItem>[
        for (var h = 1; h <= 4; h++)
          FakeItem('198.51.100.$h', 27015, 'Left 4 Dead 2', 4, 8, 0, false, false, map: 'c1m1'),
        for (var p = 0; p < 22; p++)
          FakeItem('198.51.100.200', 27015 + p, 'Left 4 Dead 2', 0, 8, 0, false, false, map: 'c1m1'),
      ];
      expect(judgeFakes(defaultNameList), everyElement(isNull));

      // Host with stored clean verdict '' in FarmNotes is skipped by same-name rule even without other hosts.
      final cleanHoster = <FakeItem>[
        for (var p = 0; p < 22; p++)
          FakeItem('198.51.100.201', 27015 + p, 'Official Hoster Grid', 0, 32, 0, false, false, map: 'grid_$p'),
      ];
      final farms = FarmNotes()..set('198.51.100.201', '');
      expect(judgeFakes(cleanHoster, farms: farms), everyElement(isNull));
    });

    test('answered non-infoOnly clone rules allow differing player/bot counts and catch identical counts or rosters', () {
      // 6 live answered non-infoOnly servers on one IP with same (name, map, max) but differing player counts pass.
      final liveHost = <FakeItem>[
        for (var i = 0; i < 6; i++)
          FakeItem('198.51.100.140', 27015 + i, 'Community Dust2', 4 + i * 3, 32, i % 2, false, false,
              answered: true, map: 'de_dust2'),
      ];
      expect(judgeFakes(liveHost), everyElement(isNull));

      // 3 live answered non-infoOnly ephemeral-port servers with differing player counts pass Layer 3a.
      final liveEphemeral = <FakeItem>[
        for (var i = 0; i < 3; i++)
          FakeItem('198.51.100.141', 50000 + i, 'Community Arena', 2 + i * 4, 16, 0, false, false,
              answered: true, map: 'q3dm17'),
      ];
      expect(judgeFakes(liveEphemeral), everyElement(isNull));

      // 4 clones with identical (players, bots) on a 6-port IP are still caught while 2 distinct servers stay visible.
      final mixed = <FakeItem>[
        for (var i = 0; i < 4; i++)
          FakeItem('198.51.100.142', 27015 + i, 'Clone Pub', 14, 32, 0, false, false, answered: true, map: 'de_dust2'),
        const FakeItem('198.51.100.142', 27050, 'Clone Pub', 5, 32, 0, false, false, answered: true, map: 'de_dust2'),
        const FakeItem('198.51.100.142', 27051, 'Clone Pub', 21, 32, 0, false, false, answered: true, map: 'de_dust2'),
      ];
      final mixedWhy = judgeFakes(mixed);
      expect(mixedWhy[0], isNull);
      expect(mixedWhy.sublist(1, 4), everyElement('clone flood: 4 identical servers on one address'));
      expect(mixedWhy[4], isNull);
      expect(mixedWhy[5], isNull);
    });

    test('cross-IP mirror BFS handles large connected mirror clusters cleanly keeping lowest ping', () {
      final hash = q3RosterHash([(10, 'Alpha'), (8, 'Bravo'), (6, 'Charlie'), (4, 'Delta')]);
      final cluster = <FakeItem>[
        for (var i = 0; i < 40; i++)
          FakeItem('198.51.101.${i + 1}', 27960, 'Regional Mirror #$i', 4, 32, 0, false, false,
              answered: true, map: 'q3dm17', rosterHash: hash, pingMs: i == 17 ? 12 : 40 + i),
      ];
      final why = judgeFakes(cluster);
      for (var i = 0; i < cluster.length; i++) {
        expect(why[i], i == 17 ? isNull : 'duplicate mirror on another address');
      }
    });

    test('fakeItemOfRow maps GoldSrc folder into hlMod consistently with fakeItemOf', () {
      final hlModRow = fakeItemOfRow(
        host: '198.51.100.150',
        port: 27015,
        name: 'Half-Life 64-Slot Mod',
        game: 'Half-Life (Steam)',
        players: '40 / 64',
        proto: 48,
        folder: 'valve',
      );
      expect(hlModRow.goldSrc, isTrue);
      expect(hlModRow.hlMod, isTrue);
      expect(judgeSingleFake(hlModRow), isNull);

      final csRow = fakeItemOfRow(
        host: '198.51.100.151',
        port: 27015,
        name: 'Fake CS 40 Players',
        game: 'Half-Life (Steam)',
        players: '40 / 64',
        proto: 48,
        folder: 'cstrike',
      );
      expect(csRow.goldSrc, isTrue);
      expect(csRow.hlMod, isFalse);
      expect(judgeSingleFake(csRow), '64 slots (more than GoldSrc can have)');
    });

    test('JK2 dual-protocol P15 and P16 entrypoints on >= 6 port IP stay visible in Layer 3a', () {
      final roster = ['10 20 "Luke"', '8 25 "Kyle"', '6 30 "Desann"'];
      final items = <FakeItem>[
        // 6+ ports on the same IP hosting distinct P15 (1.02) and P16 (1.04) servers with shared roster.
        fakeItemOf(_q3Status(host: '198.51.100.160', port: 28070, name: 'JK2 Duel 1.02', map: 'ffa_bespin', max: 16, protocol: 15, version: 'JK2MP: v1.02', players: roster)),
        fakeItemOf(_q3Status(host: '198.51.100.160', port: 28071, name: 'JK2 Duel 1.04', map: 'ffa_bespin', max: 16, protocol: 16, version: 'JK2MP: v1.04', players: roster)),
        for (var i = 0; i < 5; i++)
          fakeItemOf(_q3Status(host: '198.51.100.160', port: 28072 + i, name: 'JK2 Other $i', map: 'ffa_ns_streets$i', max: 16, protocol: 16, version: 'JK2MP: v1.04')),
      ];
      final why = judgeFakes(items);
      expect(why[0], isNull, reason: 'P15 entrypoint must not be collapsed into P16');
      expect(why[1], isNull, reason: 'P16 entrypoint must remain visible');
      expect(why.sublist(2), everyElement(isNull));
    });

    test('KF2 MaxPlayersMutator allows up to 64 players on 6 slots and still flags > 64', () {
      final legit17 = fakeItemOf(const ServerRecord(
        name: "[BR] Dooner's Domain",
        game: 'Killing Floor 2',
        gameKey: 'killingfloor2',
        players: 17,
        max: 6,
        map: 'KF-BioticsLab',
        pingMs: 45,
        host: '198.51.100.161',
        port: 7777,
        appId: 232090,
      ));
      expect(legit17.kf2, isTrue);
      expect(judgeSingleFake(legit17), isNull);
      expect(judgeFakes([legit17]), [isNull]);

      final legit64Row = fakeItemOfRow(
        host: '198.51.100.162',
        port: 7777,
        name: 'KF2 64p Mutator',
        game: 'Killing Floor 2',
        players: '64 / 6',
      );
      expect(legit64Row.kf2, isTrue);
      expect(judgeSingleFake(legit64Row), isNull);

      final fake99 = fakeItemOf(const ServerRecord(
        name: 'KF2 Fake 99',
        game: 'Killing Floor 2',
        players: 99,
        max: 6,
        map: 'KF-BioticsLab',
        pingMs: 45,
        host: '198.51.100.163',
        port: 7777,
        appId: 232090,
      ));
      expect(judgeSingleFake(fake99), '99 players on 6 slots');
      expect(judgeFakes([fake99]), ['99 players on 6 slots']);
    });

    test('RtCW stock limit flags > 64 slots or players while allowing 64/64 and TV', () {
      final boring = fakeItemOf(const ServerRecord(
        name: 'The Boring Server',
        game: 'Return to Castle Wolfenstein',
        gameKey: 'rtcw',
        players: 198,
        max: 256,
        map: 'mp_beach',
        pingMs: 30,
        host: '198.51.100.164',
        port: 27960,
      ));
      expect(boring.rtcw, isTrue);
      expect(judgeSingleFake(boring), '256 slots (more than RtCW can have)');
      expect(judgeFakes([boring]), ['256 slots (more than RtCW can have)']);

      final over64Players = fakeItemOfRow(
        host: '198.51.100.165',
        port: 27960,
        name: 'RtCW 65p',
        game: 'Return to Castle Wolfenstein',
        players: '65 / 64',
      );
      expect(judgeSingleFake(over64Players), '65 players (more than RtCW can have)');

      final legit64 = fakeItemOf(const ServerRecord(
        name: 'RtCW Full 64',
        game: 'Return to Castle Wolfenstein',
        players: 64,
        max: 64,
        map: 'mp_beach',
        pingMs: 30,
        host: '198.51.100.166',
        port: 27960,
      ));
      expect(judgeSingleFake(legit64), isNull);
      expect(judgeFakes([legit64]), [isNull]);

      final tv256 = fakeItemOf(const ServerRecord(
        name: 'RtCW TV',
        game: 'Return to Castle Wolfenstein',
        players: 198,
        max: 256,
        map: 'mp_beach',
        pingMs: 30,
        host: '198.51.100.167',
        port: 27960,
        tv: true,
      ));
      expect(judgeSingleFake(tv256), isNull);
      expect(judgeFakes([tv256]), [isNull]);
    });
  });

  group('I2 hardening, occupancy unification, frozen bot rosters and hiddenReport', () {
    test('Item 2.5: unequal non-empty rosterHash never merges as live clone despite identical counts', () {
      final items = <FakeItem>[
        for (var i = 0; i < 6; i++)
          FakeItem(
            '198.51.100.180',
            27015 + i,
            'Same Name Pub',
            12,
            32,
            0,
            false,
            false,
            answered: true,
            map: 'de_dust2',
            rosterHash: 'roster_$i',
          ),
      ];
      expect(judgeFakes(items), everyElement(isNull));

      // Equal non-empty rosterHash on >= 3 ports still collapses clones on a flood IP.
      final cloned = <FakeItem>[
        for (var i = 0; i < 6; i++)
          FakeItem(
            '198.51.100.181',
            27015 + i,
            'Clone Pub',
            12,
            32,
            0,
            false,
            false,
            answered: true,
            map: 'de_dust2',
            rosterHash: i < 3 ? 'same_roster' : 'distinct_$i',
          ),
      ];
      final why = judgeFakes(cloned);
      expect(why[0], isNull);
      expect(why[1], 'clone flood: 3 identical servers on one address');
      expect(why[2], 'clone flood: 3 identical servers on one address');
      expect(why.sublist(3), everyElement(isNull));

      // An empty-roster live row must never bridge two distinct non-empty rosterHashes ('A', '', 'B').
      for (final hashes in const [
        ['A', '', 'B'],
        ['', 'A', 'B'],
        ['B', 'A', ''],
      ]) {
        final bridged = <FakeItem>[
          for (var i = 0; i < hashes.length; i++)
            FakeItem(
              '198.51.100.185',
              27960 + i,
              'Multi Pub',
              8,
              32,
              0,
              false,
              false,
              answered: true,
              map: 'q3dm17',
              rosterHash: hashes[i],
            ),
        ];
        expect(judgeFakes(bridged), everyElement(isNull), reason: 'hashes=$hashes must stay separate');
      }
    });

    test('Item 2.5: judgeFakes fallback does not persist clean verdict from live-only looks lacking feed metadata', () {
      final items = <FakeItem>[
        for (var i = 0; i < 55; i++)
          FakeItem(
            '198.51.100.182',
            27015 + i,
            'Legit Hoster #$i',
            8,
            32,
            0,
            false,
            false,
            answered: true,
            map: 'de_dust2',
          ),
      ];
      final farms = FarmNotes();
      final why = judgeFakes(items, farms: farms, persistFarms: true, gameKey: 'counterstrike2');
      expect(why, everyElement(isNull));
      expect(farms.of('198.51.100.182', gameKey: 'counterstrike2'), isNull);
      expect(farms.length, 0);
    });

    test('Item 2.5: spoofed CS2 version check is gated to cs2 only, not CS:S', () {
      final cssItem = fakeItemOf(const ServerRecord(
        name: 'CS:S Server',
        game: 'Counter-Strike: Source',
        players: 10,
        max: 32,
        map: 'de_dust2',
        pingMs: 25,
        host: '198.51.100.183',
        port: 27015,
        appId: 240,
        version: '9.99.9.9',
      ));
      expect(cssItem.sourceCs, isTrue);
      expect(cssItem.cs2, isFalse);
      expect(cssItem.csgo, isFalse);
      expect(judgeSingleFake(cssItem), isNull);
      expect(judgeFakes([cssItem]), [isNull]);

      final cs2Item = fakeItemOf(const ServerRecord(
        name: 'CS2 Spoof',
        game: 'Counter-Strike 2',
        players: 10,
        max: 32,
        map: 'de_mirage',
        pingMs: 25,
        host: '198.51.100.183',
        port: 27016,
        appId: 730,
        version: '9.99.9.9',
      ));
      expect(judgeSingleFake(cs2Item), 'spoofed server version (9.99.9.9)');
    });

    test('Item 2.5: fakeItemOfRow sets answered from pingMs and livePlayerRosterFakeReason gates on playersReceived', () {
      final answered = fakeItemOfRow(
        host: '198.51.100.184',
        port: 27015,
        name: 'Live Row',
        game: 'Counter-Strike 1.6',
        players: '10 / 32',
        pingMs: 22,
      );
      final pending = fakeItemOfRow(
        host: '198.51.100.184',
        port: 27016,
        name: 'Pending Row',
        game: 'Counter-Strike 1.6',
        players: '10 / 32',
        pingMs: 0,
      );
      expect(answered.answered, isTrue);
      expect(pending.answered, isFalse);

      final synth = [for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '1:05:00')];
      expect(livePlayerRosterFakeReason(12, synth, playersReceived: false), isNull);
      expect(livePlayerRosterFakeReason(12, synth, playersReceived: true), syntheticRosterReason);
    });

    test('Item 2.5: MirrorNotes expires stale mirror verdicts after 30 minutes', () async {
      final clock = FakeClock();
      final notes = MirrorNotes(clock);
      notes.markMirror('198.51.100.185', 27015, 'A', 'de_dust2');
      expect(notes.hasAny, isTrue);
      expect(notes.mirrors('198.51.100.185', 27015), isTrue);

      await clock.run(() => clock.delay(mirrorVerdictTtlMs - 1), limitMs: mirrorVerdictTtlMs + 1000);
      expect(notes.mirrors('198.51.100.185', 27015), isTrue);

      await clock.run(() => clock.delay(1), limitMs: mirrorVerdictTtlMs + 1000);
      expect(notes.mirrors('198.51.100.185', 27015), isFalse);
      expect(notes.hasAny, isFalse);
    });

    test('Item 2.6: unified humanPlayers handles bots > players across fakeItemOf, fakeItemOfRow, DayZ, F2 and Source CS', () {
      const rec = ServerRecord(
        name: 'CS 1.6 With Bots',
        game: 'Counter-Strike 1.6',
        players: 8,
        bots: 9,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '198.51.100.186',
        port: 27015,
        appId: 10,
      );
      final fromRec = fakeItemOf(rec);
      final fromRow = fakeItemOfRow(
        host: rec.host,
        port: rec.port,
        name: rec.name,
        game: rec.game,
        players: playersText(rec),
      );
      expect(playersText(rec), '8 (17) / 32');
      expect(fromRec.humanPlayers, 8);
      expect(fromRow.humanPlayers, 8);
      expect(serverOccupancy(rec).humans, 8);

      // DayZ with 20 humans and 25 bots (bots > players) is NOT a bot farm.
      final dayzMixed = fakeItemOf(const ServerRecord(
        name: 'DayZ PvE With AI',
        game: 'DayZ',
        players: 20,
        bots: 25,
        max: 60,
        map: 'chernarusplus',
        pingMs: 0,
        host: '198.51.100.187',
        port: 2302,
        appId: 221100,
      ));
      expect(dayzMixed.humanPlayers, 20);
      expect(judgeSingleFake(dayzMixed), isNull);
      expect(judgeFakes([dayzMixed]), [isNull]);

      // DayZ feed 0/255 with 253 bots and live 255/255 with 255 bots ARE bot farms.
      final dayzFeedFarm = fakeItemOf(const ServerRecord(
        name: 'DayZ Feed Bot Farm',
        game: 'DayZ',
        players: 0,
        bots: 253,
        max: 255,
        map: 'chernarusplus',
        pingMs: 0,
        host: '198.51.100.187',
        port: 2303,
        appId: 221100,
      ));
      final dayzLiveFarm = fakeItemOf(const ServerRecord(
        name: 'DayZ Live Bot Farm',
        game: 'DayZ',
        players: 255,
        bots: 255,
        max: 255,
        map: 'chernarusplus',
        pingMs: 25,
        host: '198.51.100.187',
        port: 2304,
        appId: 221100,
      ));
      expect(judgeSingleFake(dayzFeedFarm), 'fake DayZ bot farm (253 bots on 255 slots)');
      expect(judgeSingleFake(dayzLiveFarm), 'fake DayZ bot farm (255 bots on 255 slots)');

      // Bots outside max slots (p=10, b=30, max=32) do NOT trip overSlots.
      const extraBots = FakeItem('198.51.100.188', 27015, 'Space Bots', 10, 32, 30, false, false);
      expect(extraBots.humanPlayers, 10);
      expect(judgeSingleFake(extraBots), isNull);

      // F2 farmSuspects counts humanPlayers when bots > players (31 ports * 20 humans >= 31 * 20).
      final f2Items = [
        for (var i = 0; i < 31; i++) FakeItem('198.51.100.189', 27015 + i, 'Busy $i', 20, 32, 25, false, false),
      ];
      expect(farmSuspects(f2Items), {'198.51.100.189'});
      final f2Notes = FarmNotes()..set('198.51.100.189', 'sample: copies of servers on other addresses');
      expect(
        judgeFakes(f2Items, farms: f2Notes),
        everyElement('farm (sample: copies of servers on other addresses): 31 servers with 620 players on one address'),
      );

      // Source CS cap uses humanPlayers when bots > players (66 humans + 70 bots is over 65).
      const cs2Over = FakeItem('198.51.100.190', 27015, 'Over 65', 66, 70, 70, false, false, sourceCs: true, cs2: true);
      expect(cs2Over.humanPlayers, 66);
      expect(judgeSingleFake(cs2Over), '66 players (more than Source/CS2 can have)');
      expect(judgeFakes([cs2Over]), ['66 players (more than Source/CS2 can have)']);

      // playersExcludeBots: true preserves all humans even when 0 < bots <= players.
      const feedExact = FakeItem('198.51.100.191', 27015, 'Feed Exact', 20, 32, 5, false, false, playersExcludeBots: true);
      expect(feedExact.humanPlayers, 20);
    });

    test('Item 2.7: frozen zero-score bot rosters (botmix_verify and DEATHMATCH DRIVE) are caught safely', () {
      // botmix_verify: 40 named players, all score 0, all 7:00:03.
      final botmix = [
        for (var i = 0; i < 40; i++) PlayerInfo('User_$i', 0, '7:00:03'),
      ];
      expect(hasSyntheticPlayerRoster(botmix), isTrue);
      expect(livePlayerRosterFakeReason(64, botmix, playersReceived: true), syntheticRosterReason);

      // DEATHMATCH DRIVE: 24 named players, all score 0, 26:06:54..26:06:55.
      final dmDrive = [
        for (var i = 0; i < 24; i++) PlayerInfo('Fighter_$i', 0, i.isEven ? '26:06:54' : '26:06:55'),
      ];
      expect(hasSyntheticPlayerRoster(dmDrive), isTrue);

      // 18 frozen zero-score bots + 2 real staggered players (90% threshold) -> flagged.
      final ninetyPct = [
        for (var i = 0; i < 18; i++) PlayerInfo('Frozen_$i', 0, '4:00:00'),
        const PlayerInfo('RealA', 12, '15:20'),
        const PlayerInfo('RealB', 8, '8:10'),
      ];
      expect(hasSyntheticPlayerRoster(ninetyPct), isTrue);

      // I2 controls: map change (5:00), < 16 players, < 3h duration, non-zero score in cluster, bots > 0, tv == true.
      final mapChange20 = [for (var i = 0; i < 20; i++) PlayerInfo('Real_$i', 0, '5:00')];
      expect(hasSyntheticPlayerRoster(mapChange20), isFalse);

      final fifteenAt4h = [for (var i = 0; i < 15; i++) PlayerInfo('Idle_$i', 0, '4:00:00')];
      expect(hasSyntheticPlayerRoster(fifteenAt4h), isFalse);

      final under3h = [for (var i = 0; i < 20; i++) PlayerInfo('Idle_$i', 0, '2:59:59')];
      expect(hasSyntheticPlayerRoster(under3h), isFalse);

      final oneScorer = [
        for (var i = 0; i < 19; i++) PlayerInfo('Idle_$i', 0, '4:00:00'),
        const PlayerInfo('Scorer', 1, '4:00:00'),
      ];
      expect(hasSyntheticPlayerRoster(oneScorer), isFalse);

      expect(hasSyntheticPlayerRoster(botmix, bots: 40), isFalse);
      expect(hasSyntheticPlayerRoster(botmix, tv: true), isFalse);
      expect(livePlayerRosterFakeReason(64, botmix, playersReceived: false), isNull);
      expect(livePlayerRosterFakeReason(64, botmix, playersReceived: true, checkSynthetic: false), isNull);
    });

    test('Item 2.8: hiddenReport buckets reasons and reconciles sum with other reasons and 5000-row cap note', () {
      FakeEntry mk(int port, String reason) =>
          FakeEntry(FakeItem('198.51.100.195', port, 'Srv $port', 10, 32, 0, true, false), reason);
      final log = <FakeEntry>[
        for (var i = 0; i < 40; i++) mk(1000 + i, 'farm (sample: generated names): 40 servers on one address'),
        for (var i = 0; i < 20; i++) mk(2000 + i, 'clone flood: 20 identical servers on one address'),
        for (var i = 0; i < 15; i++) mk(3000 + i, '64 slots (more than GoldSrc can have)'),
        for (var i = 0; i < 10; i++) mk(3100 + i, '128 slots (more than Source/CS2 can have)'),
        for (var i = 0; i < 12; i++) mk(4000 + i, 'claims 30 players, player list has 2'),
        for (var i = 0; i < 11; i++) mk(5000 + i, 'duplicate mirror on same address'),
        for (var i = 0; i < 9; i++) mk(5100 + i, 'duplicate mirror on another address'),
        for (var i = 0; i < 8; i++) mk(6000 + i, 'spoofed server version (9.99.9.9)'),
        for (var i = 0; i < 6; i++) mk(7000 + i, 'fake DayZ bot farm (253 bots on 255 slots)'),
        for (var i = 0; i < 5; i++) mk(8000 + i, 'custom reason alpha'),
        for (var i = 0; i < 4; i++) mk(9000 + i, 'custom reason beta'),
      ];
      expect(log.length, 140);
      final (_, text) = hiddenReport(140, log, 'Counter-Strike 2');
      final lines = text.trimRight().split('\n');
      expect(lines.first, '140 servers hidden in Counter-Strike 2');
      expect(text, contains('40  farm (too many servers on one address)'));
      expect(text, contains('25  impossible slot count'));
      expect(text, contains('20  clone flood (duplicate servers on one address)'));
      expect(text, contains('20  duplicate mirror'));
      expect(text, contains('12  player count mismatch'));
      expect(text, contains('8  spoofed server version'));
      expect(text, contains('15  other reasons'));

      // Sum of all category breakdown lines must equal log.length exactly.
      final summaryLines = lines.skip(1).takeWhile((l) => !l.contains('\t')).toList();
      final total = summaryLines.fold<int>(0, (acc, l) => acc + int.parse(l.split('  ').first));
      expect(total, 140);
    });

    test('multi-version CoD2/Q3 host on 6+ ports preserves distinct protocols in cloneGroups', () {
      final sharedRoster = <String>[
        for (var i = 0; i < 6; i++) '${10 + i} ${40 + i} "Player$i"',
      ];
      final items = <FakeItem>[
        // Three v1.0 (P115) clone ports: should collapse to lowest P115 port (20000).
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20000, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20001, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20002, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        // Single v1.2 (P117) and single v1.3 (P118) entrypoints on the same IP: MUST stay visible!
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20003, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 117, version: '1.2', players: sharedRoster)),
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20004, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 118, version: '1.3', players: sharedRoster)),
        // Another distinct match on the same IP so ipCount >= 6 triggers cloneGroups.
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20005, name: 'CoD2 TDM', map: 'mp_toujane', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20006, name: 'CoD2 TDM', map: 'mp_toujane', max: 40, protocol: 117, version: '1.2', players: sharedRoster)),
        fakeItemOf(_q3Status(host: '27.123.244.244', port: 20007, name: 'CoD2 TDM', map: 'mp_toujane', max: 40, protocol: 118, version: '1.3', players: sharedRoster)),
      ];
      final why = judgeFakes(items);
      expect(why[0], isNull, reason: 'canonical P115 port kept');
      expect(why[1], 'clone flood: 3 identical servers on one address');
      expect(why[2], 'clone flood: 3 identical servers on one address');
      expect(why[3], isNull, reason: 'distinct P117 entrypoint must not be swallowed by P115');
      expect(why[4], isNull, reason: 'distinct P118 entrypoint must not be swallowed by P115');
      expect(why[5], isNull);
      expect(why[6], isNull);
      expect(why[7], isNull);
    });

    test('secondary infoOnly cleanup and ephemeral byHost mirror guard never cross protocol boundaries regardless of row order', () {
      final sharedRoster = <String>[
        for (var i = 0; i < 6; i++) '${10 + i} ${40 + i} "Player$i"',
      ];
      // 3 P115 clones + 3 more P115 servers (6+ ports on IP) + 1 P118 infoOnly port on same map/max:
      // P115 clone group must NOT swallow the distinct P118 infoOnly port.
      final crossProto = <FakeItem>[
        for (var p = 20000; p < 20003; p++)
          fakeItemOf(_q3Status(host: '27.123.244.245', port: p, name: 'CoD2 CTF', map: 'mp_burgundy', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        for (var p = 20010; p < 20013; p++)
          fakeItemOf(_q3Status(host: '27.123.244.245', port: p, name: 'CoD2 Other $p', map: 'mp_carentan$p', max: 40, protocol: 115, version: '1.0', players: sharedRoster)),
        const FakeItem('27.123.244.245', 20020, 'CoD2 CTF', 10, 40, 0, false, false, answered: true, infoOnly: true, map: 'mp_burgundy', protocol: '118'),
      ];
      final crossWhy = judgeFakes(crossProto);
      expect(crossWhy[0], isNull);
      expect(crossWhy[1], 'clone flood: 3 identical servers on one address');
      expect(crossWhy[2], 'clone flood: 3 identical servers on one address');
      expect(crossWhy[6], isNull, reason: 'P118 infoOnly must not be removed by P115 clone group');

      // Ephemeral byHost guard must preserve distinct truthful protocols even when row 0 is infoOnly.
      final mixedOrder = <FakeItem>[
        const FakeItem('198.51.100.199', 51000, 'CoD2 Match', 0, 32, 0, false, false, infoOnly: true, map: 'mp_toujane', protocol: '115'),
        const FakeItem('198.51.100.199', 28960, 'CoD2 Match', 0, 32, 0, false, false, answered: true, map: 'mp_toujane', protocol: '117'),
        const FakeItem('198.51.100.199', 28961, 'CoD2 Match', 0, 32, 0, false, false, answered: true, map: 'mp_toujane', protocol: '118'),
      ];
      expect(judgeFakes(mixedOrder), everyElement(isNull));
      expect(judgeFakes(mixedOrder.reversed.toList()), everyElement(isNull));
    });
  });
}
