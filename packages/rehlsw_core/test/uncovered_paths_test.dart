/// Hand cases with fakes for paths the golden data does not reach: the observer's network part (obsLook, obsRoster),
/// the 333networks ping (pingRows), the full Hidden servers report, the Steam farm IPs kept across a restart.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/gs1.dart' show gs1Info;
import 'package:rehlsw_core/src/query/moh.dart' show mohRequest;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final List<int> infoReq = [...ff4, 0x54, ...latin1.encode('Source Engine Query'), 0];

List<int> a2sInfo(String name, String map, int players, int max, {int bots = 0, String type = 'd', int proto = 48}) =>
    [...ff4, 0x49, proto, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, players, max, bots, type.codeUnitAt(0), 0x6C, 0, 0];

List<int> players(List<(String, int, double)> l) {
  final b = BytesBuilder()..add([...ff4, 0x44, l.length]);
  for (var i = 0; i < l.length; i++) {
    final (n, score, t) = l[i];
    final bd = ByteData(8)
      ..setInt32(0, score, Endian.little)
      ..setFloat32(4, t, Endian.little);
    b
      ..add([i])
      ..add(utf8.encode('$n\x00'))
      ..add(bd.buffer.asUint8List());
  }
  return b.takeBytes();
}

/// A GoldSrc server that asks a challenge for every query.
FakeUdpServer challengedServer(FakeNetwork net, String host, int port, {int rules = 3}) {
  const c1 = [1, 2, 3, 4], c2 = [5, 6, 7, 8], c3 = [9, 9, 9, 9];
  return net.udpServer(host, port)
    ..on(infoReq, [
      [...ff4, 0x41, ...c1]
    ])
    ..on([...infoReq, ...c1], [a2sInfo('Big Server', 'de_dust2', 31, 32)])
    ..on([...ff4, 0x56, ...ff4], [
      [...ff4, 0x41, ...c2]
    ])
    ..on([...ff4, 0x56, ...c2], [
      [...ff4, 0x45, rules, 0]
    ])
    ..on([...ff4, 0x55, ...ff4], [
      [...ff4, 0x41, ...c3]
    ])
    ..on([...ff4, 0x55, ...c3], [
      players([('alice', 12, 300.5), ('bob', -1, 61.0)])
    ]);
}

void main() {
  group('observer network part', () {
    test('obsLook: three answers 4 s apart, challenges answered, rules and players read', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = challengedServer(net, '203.0.113.50', 27015);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final look = (await clock.run(() => obsLook(env, const Endpoint('203.0.113.50', 27015))))!;
      expect(look.ban, isNull);
      expect(look.clean, isTrue);
      expect(look.answers, 3);
      expect(look.rules, 3);
      expect(look.listed, 2);
      expect(look.evidence, '3/3 answers; names Big Server; maps de_dust2; 31/32 bots 0 type d proto 48; rules 3; listed 2');
      expect(look.last!.name, 'Big Server');
      expect(look.players!.minScore, -1);
      expect(look.players!.minSeconds, 61);
      // 3 x (info, info with challenge), rules twice, players twice
      expect(s.got.length, 10);
      expect(s.times.first, 0);
      expect(s.times.where((t) => t >= 8000).isNotEmpty, isTrue, reason: 'the third info goes 8 s after the first');
      expect(clock.nowMs() < 8000 + 3 * obsTimeoutMs, isTrue);
    });

    test('obsLook: a silent server returns after round 1 with no verdict and no ban', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final look = (await clock.run(() => obsLook(env, const Endpoint('203.0.113.51', 27015))))!;
      expect(look.ban, isNull);
      expect(look.clean, isFalse);
      expect(look.answers, 0);
      expect(look.evidence, 'no answer');
      expect(look.rules, -1);
      expect(look.listed, -1);
      expect(net.sentTo.length, 3, reason: 'only round 1 retries are sent for a silent host');
      expect(clock.nowMs(), 3 * obsTimeoutMs);
    });

    test('obsLook: rules hidden (0) is not clean', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      challengedServer(net, '203.0.113.52', 27015, rules: 0);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final look = (await clock.run(() => obsLook(env, const Endpoint('203.0.113.52', 27015))))!;
      expect(look.clean, isFalse);
      expect(look.rules, 0);
    });

    test('obsRoster: info and named players with score and seconds', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      challengedServer(net, '203.0.113.53', 27016);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final at = DateTime.utc(2026, 11, 27, 12);
      final seen = (await clock.run(() => obsRoster(env, const Endpoint('203.0.113.53', 27016), () => at)))!;
      expect(seen.host, '203.0.113.53');
      expect(seen.port, 27016);
      expect(seen.at, at);
      expect(seen.info!.players, 31);
      expect([for (final p in seen.players) '${p.name} ${p.score} ${p.seconds}'], ['alice 12 300', 'bob -1 61']);
      final none = await clock.run(() => obsRoster(env, const Endpoint('203.0.113.54', 27016), () => at));
      expect(none, isNull);
    });
  });

  group('333networks ping', () {
    test('pingRows: \\info\\ on the query port, 64 at a time, 1.2 s each; bad hosts and ports skipped', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.1', 7778).on(latin1.encode(r'\info\'), [latin1.encode(r'\hostname\A\final\')]);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      ServerRecord row(String host, int port, {int qp = 0}) =>
          ServerRecord(name: host, game: 'Unreal Tournament', players: 0, max: 16, map: '', pingMs: 0, host: host, port: port, queryPort: qp);
      final rows = [
        row('198.51.100.1', 7777),
        row('198.51.100.2', 7777, qp: 7787),
        row('name.example', 7777),
        row('198.51.100.3', 65535),
        for (var i = 0; i < 100; i++) row('203.0.113.${i + 1}', 7777),
      ];
      final out = await clock.run(() => pingRows(env, rows));
      expect(out.length, rows.length);
      expect(out[0].pingMs, 1, reason: 'the answer came after the fake reply delay');
      expect([for (final f in out.skip(1)) f.pingMs].every((p) => p == 0), isTrue);
      expect(net.sentTo.contains(const Endpoint('198.51.100.2', 7787)), isTrue, reason: 'the query port is used');
      expect(net.sentTo.any((e) => e.host == 'name.example' || e.port > 65535), isFalse);
      // 101 silent rows on 64 workers: two waves of 1.2 s
      expect(clock.nowMs(), inInclusiveRange(2400, 2500));
    });
  });

  group('Hidden servers report', () {
    test('counts per kind, worst address first, names cleaned, reasons kept', () {
      FakeEntry e(String host, int port, String name, int p, int m, String reason) => FakeEntry(FakeItem(host, port, name, p, m, 0, true, false), reason);
      final log = [
        e('203.0.113.7', 27017, 'Farm ^1C', 0, 32, 'farm: 40 servers on 203.0.113.7'),
        e('203.0.113.7', 27015, 'Farm ^2A', 0, 32, 'farm: 40 servers on 203.0.113.7'),
        e('198.51.100.9', 27015, 'Full\u202Ename', 5, 4, '5 players on 4 slots'),
        e('198.51.100.2', 27015, 'Clone', 1, 16, 'same name 12 times on 198.51.100.2'),
        e('203.0.113.7', 27016, 'Farm ^3B', 0, 32, 'farm: 40 servers on 203.0.113.7'),
      ];
      final (title, text) = hiddenReport(5, log, 'Counter-Strike');
      expect(title, 'Hidden servers');
      expect(
          text,
          '5 servers hidden in Counter-Strike\n'
          '3  farm (too many servers on one address)\n'
          '1  more players than slots\n'
          '1  same name many times on one address\n'
          '203.0.113.7:27015\t0/32\tFarm A\tfarm: 40 servers on 203.0.113.7\n'
          '203.0.113.7:27016\t0/32\tFarm B\tfarm: 40 servers on 203.0.113.7\n'
          '203.0.113.7:27017\t0/32\tFarm C\tfarm: 40 servers on 203.0.113.7\n'
          '198.51.100.2:27015\t1/16\tClone\tsame name 12 times on 198.51.100.2\n'
          '198.51.100.9:27015\t5/4\tFullname\t5 players on 4 slots\n');
      final (_, cached) = hiddenReport(7, null, 'Counter-Strike');
      expect(cached, startsWith('7 servers were left out of this list.'));
    });

    test('at most 5000 rows with 6 top kinds, other reasons sum and cap note', () {
      final log = [
        for (var i = 0; i < 6000; i++) FakeEntry(FakeItem('203.0.113.${i % 250}', 1000 + i, 'x', 0, 32, 0, true, false), 'reason ${i % 9}')
      ];
      final (_, text) = hiddenReport(6000, log, 'G');
      final lines = text.trimRight().split('\n');
      expect(lines.length, 1 + 6 + 1 + 1 + 5000);
      expect(lines.skip(1).take(6).every((l) => RegExp(r'^\d+  reason \d$').hasMatch(l)), isTrue);
      expect(lines[7], endsWith('  other reasons'));
      expect(lines[8], 'Showing first 5000 of 6000 servers');
      final kindSum = lines.skip(1).take(7).fold<int>(0, (acc, l) => acc + int.parse(l.split('  ').first));
      expect(kindSum, 6000);
    });
  });

  group('Steam farm IPs across a restart', () {
    const key = '0123456789abcdef0123456789abcdef';
    String row(String ip, int port, String name) =>
        '{"addr":"$ip:$port","gameport":$port,"name":"$name","appid":10,"gamedir":"cstrike","map":"de_dust2","players":0,"max_players":32}';
    final farm = [for (var i = 0; i < 9950; i++) row('198.51.100.${190 + i ~/ 2000}', 27000 + i % 2000, 'Farm ${i % 7}')];
    final real = [for (var i = 0; i < 40; i++) row('203.0.113.${i + 1}', 27015, 'Real $i')];

    (FakeClock, QueryEnv, List<String>) setup() {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final calls = <String>[];
      net.webAll = (url, _) {
        final f = Uri.parse(url).queryParameters['filter'] ?? '';
        calls.add(f);
        final rows = f.contains(r'\nor\') ? real : (f.contains(r'\appid\730') ? [row('203.0.113.200', 27015, 'control')] : farm);
        return HttpAnswer(200, utf8.encode('{"response":{"servers":[${rows.join(',')}]}}'));
      };
      return (clock, QueryEnv(catalog: shippedCatalog(), net: net, clock: clock), calls);
    }

    test('does not persist unverified multi-port hosts across restarts, only pre-excludes priorityExcluded bans', () async {
      final saved = <String, String>{};
      final wall = DateTime.utc(2026, 11, 20, 10);
      final (c1, e1, calls1) = setup();
      final a = SteamApi(e1, wallNow: () => wall)..saveFarms = (f, t) => saved[f] = t;
      final d = shippedCatalog().byKey('halflife_steam')!;
      final rows1 = await c1.run(() => a.fetch(key, r'\appid\10', steamMaker(d)));
      expect(calls1.first.contains(r'\nor\'), isFalse, reason: 'round 0 starts bare');
      expect(calls1[1], contains(r'\nor\5'));
      expect(rows1!.length, 9990);
      expect(saved, isEmpty, reason: 'unverified multi-port hosts must never be persisted as round 0 seeds');

      // restart with stale disk farm seed text: round 0 must ignore it and retain all multi-port rows
      final (c2, e2, calls2) = setup();
      final b = SteamApi(e2, wallNow: () => wall)
        ..loadFarms = (f) => '${wall.toIso8601String()}\n198.51.100.190\n198.51.100.191';
      final rows2 = await c2.run(() => b.fetch(key, r'\appid\10', steamMaker(d)));
      expect(calls2.first.contains(r'\nor\'), isFalse);
      expect(rows2!.length, 9990);

      // confirmed bans passed via priorityExcluded ARE pre-excluded before round 0
      final (c3, e3, calls3) = setup();
      final c = SteamApi(e3, wallNow: () => wall);
      final rows3 = await c3.run(
        () => c.fetch(
          key,
          r'\appid\10',
          steamMaker(d),
          priorityExcluded: const [
            '198.51.100.190',
            '198.51.100.191',
            '198.51.100.192',
            '198.51.100.193',
            '198.51.100.194',
          ],
        ),
      );
      expect(calls3.first, contains(r'\nor\5'));
      expect(calls3.first, contains(r'\gameaddr\198.51.100.190'));
      expect(rows3!.length, 40);
    });
  });
  group('probe of a list row', () {
    // 02 rule 46a: a Medal of Honor: Allied Assault row without a query port; the status bytes of a real 1.11 server
    final status = File('../../tests/golden/02-queries/live-moh-gameport/status.bin').readAsBytesSync();
    final moh = shippedCatalog().byKey('moh_allied')!;
    for (final qp in [0, 12203]) {
      test('probe-moh-gameport: query port $qp asks the moh status on the game port', () async {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final srv = net.udpServer('198.51.100.7', 12203)..on(mohRequest, [status]);
        final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
        final f = await clock.run(() => Queries(env).probeServer(moh, '198.51.100.7', 12203, queryPort: qp));
        expect(f, isNotNull, reason: 'the row answers');
        expect(f!.port, 12203);
        expect(f.queryPort, 12203, reason: 'the row keeps the game port as its query port');
        expect(srv.got.length, 1);
        expect(net.sentTo.any((e) => e.port == 12204), isFalse, reason: 'GameSpy on game port + 1 is never asked');
      });
    }

    test('probe-moh-gameport: a given GameSpy port is asked with GameSpy', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.7', 12300).on(gs1Info, [latin1.encode(r'\hostname\M\hostport\12203\mapname\dm/mohdm1\numplayers\0\maxplayers\14\final\')]);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final f = await clock.run(() => Queries(env).probeServer(moh, '198.51.100.7', 12203, queryPort: 12300));
      expect(f?.queryPort, 12300);
      expect(net.sentTo.any((e) => e.port == 12203), isFalse);
    });

    // 02 rule 44 (live): Medal of Honor sends gamever only in \basic\ and \status\
    test('probe-gs1-version: the version from the status answer when the info answer had none', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.7', 12300)
        ..on(latin1.encode(r'\info\'), [latin1.encode(r'\gamemode\openplaying\maxplayers\14\numplayers\0\gametype\Round-Based-Match\mapname\dm/mohdm1\hostport\12203\hostname\LinuxGSM\final\queryid\17.1')])
        ..on(latin1.encode(r'\status\'), [latin1.encode(r'\location\1\gamever\1.11\gamename\mohaa\gamemode\openplaying\maxplayers\14\numplayers\0\gametype\Round-Based-Match\mapname\dm/mohdm1\hostport\12203\hostname\LinuxGSM\rankedserver\0\fraglimit\0\timelimit\10\final\queryid\19.1')]);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final f = await clock.run(() => Queries(env).probeServer(moh, '198.51.100.7', 12203, queryPort: 12300));
      expect(f?.version, '1.11');
    });

    test('a game without a rule of its own asks the family port', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final f = await clock.run(() => Queries(env).probeServer(shippedCatalog().byKey('ut99')!, '198.51.100.8', 7777));
      expect(f, isNull);
      expect(net.sentTo.every((e) => e.port == 7778), isTrue, reason: 'gs1: game port + 1');
    });
  });

  group('live 2026-11-30 (own LinuxGSM servers)', () {
    // 02 rule 35a: an iortcw 1.51c server (its real statusResponse); the list dropped it, the mode said One Flag CTF
    test('rtcw-iortcw: kept by its rules, mode Objective', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.10', 27960).on([...ff4, ...latin1.encode('getstatus\n')], [
        [
          ...ff4,
          ...latin1.encode('statusResponse\n'
              r'\timelimit\8\sv_hostname\LinuxGSM\sv_maxclients\32\g_friendlyFire\1\version\iortcw 1.51c-MP linux-x86_64 Mar 16 2019'
              r'\com_gamename\wolfmp\com_protocol\61\g_gametype\5\mapname\mp_beach\gamename\main'
              '\n')
        ]
      ]);
      final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
      final f = await clock.run(() => Queries(env).probeServer(shippedCatalog().byKey('rtcw')!, '198.51.100.10', 27960));
      expect(f?.name, 'LinuxGSM');
      expect(f?.mode, 'Objective');
    });

    // QuakeWorld live mode comes strictly from `mode` (never duplicating *gamedir) and preserves *version
    for (final (line, want) in [(r'\mode\2on2\*gamedir\qw\map\dm4\*version\MVDSV 0.36', '2on2'), (r'\*gamedir\ktx\map\dm4\*version\MVDSV 0.36', '')]) {
      test('qw-detail-mode: ${want.isEmpty ? "empty" : want}', () async {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.udpServer('198.51.100.11', 27500).on([...ff4, ...latin1.encode('status 23\n')], [
          [...ff4, 0x6E, ...latin1.encode(r'\hostname\LinuxGSM\maxclients\4' '$line\n')]
        ]);
        final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
        final r = await clock.run(() => Queries(env).live(shippedCatalog().byKey('quakeworld')!, '198.51.100.11', 27500));
        expect(r.info?.mode, want);
        expect(r.info?.version, 'MVDSV 0.36');
      });
    }

    // 02 rule 35b: Call of Duty 1.5 sends a word; with a table a word not in it stays, a number not in it gives none
    test('cod-modes: the table names the word, a mod word stays', () {
      final cat = shippedCatalog();
      final q = Queries(QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock()));
      String? mode(String key, String gt) => q
          .parse(
              cat.byKey(key)!,
              Uint8List.fromList([...ff4, ...latin1.encode('statusResponse\n' r'\sv_hostname\S\gamename\Call of Duty\g_gametype\' '$gt\n')]),
              const Endpoint('198.51.100.12', 28960),
              1)
          ?.mode;
      expect(mode('callofduty', 'dm'), 'Deathmatch');
      expect(mode('callofduty', 'sd'), 'Search and Destroy');
      expect(mode('callofduty', 'zom'), 'zom', reason: 'a word not in the table stays');
      expect(mode('callofduty2', 'dm'), 'Deathmatch');
      expect(mode('callofduty2', 'hq'), 'Headquarters');
      expect(mode('urbanterror', '99'), '', reason: 'a number not in the table gives none');
    });
  });

  group('GameSpy modes table', () {
    // 02 rule 51a: gametype through the game's modes table, case blind; others as sent
    Uint8List gs3(String type) => Uint8List.fromList([0, 1, 2, 3, 4, ...latin1.encode('hostname\x00S\x00gametype\x00$type\x00\x00')]);
    final cat = shippedCatalog();
    final from = const Endpoint('198.51.100.9', 29900);
    test('gs-mode-table: Battlefield 2 and Vietnam by the table, a value not in it as sent', () {
      final q = Queries(QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock()));
      expect(q.parse(cat.byKey('battlefield2')!, gs3('gpm_cq'), from, 1)?.mode, 'Conquest');
      expect(q.parse(cat.byKey('battlefield2')!, gs3('GPM_COOP'), from, 1)?.mode, 'Co-op');
      expect(q.parse(cat.byKey('battlefield2')!, gs3('gpm_custom'), from, 1)?.mode, 'gpm_custom');
      expect(q.parse(cat.byKey('bfvietnam')!, gs3('conquest'), from, 1)?.mode, 'Conquest');
      expect(q.parse(cat.byKey('crysis')!, gs3('PowerStruggle'), from, 1)?.mode, 'PowerStruggle', reason: 'no table');
      final gs1 = latin1.encode(r'\hostname\S\gametype\ctf\hostport\14567\final\');
      expect(q.parse(cat.byKey('battlefield1942')!, Uint8List.fromList(gs1), from, 1)?.mode, 'Capture the Flag');
    });
  });
}
