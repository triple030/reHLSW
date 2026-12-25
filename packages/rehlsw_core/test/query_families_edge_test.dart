// Query families: Zandronum player records, NetQuake requests and ping, GoldSrc split answers, HTTP headers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show GoldsrcFamily, a2sInfoRequest, splitUnpacks;
import 'package:rehlsw_core/src/query/gs1.dart' show Gamespy1Family;
import 'package:rehlsw_core/src/query/gs3.dart' show Gamespy3Family, gs3Challenge, gs3Probe;
import 'package:rehlsw_core/src/query/zandronum.dart' show parseZanFull;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;
import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> _z(String s) => [...latin1.encode(s), 0];
List<int> _s16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

/// A plain (not coded) Zandronum answer: name, map, game type, player count and player data.
Uint8List _zanAnswer(int gameType, List<List<int>> players) => Uint8List.fromList([
      0xFF,
      ...le32(5660023),
      ...le32(0),
      ..._z('3.1'),
      ...le32(0x1 | 0x8 | 0x80 | 0x80000 | 0x100000),
      ..._z('Zan Srv'),
      ..._z('MAP01'),
      gameType, 0, 0,
      players.length,
      for (final p in players) ...p,
    ]);

/// One player record: name, score, ping, spectating, bot, the team byte when given, minutes.
List<int> _zanPlayer(String name, int score, int ping, {bool bot = false, int? team, int minutes = 0}) =>
    [..._z(name), ..._s16(score), ..._s16(ping), 0, bot ? 1 : 0, if (team != null) team, minutes];

void main() {
  final cat = shippedCatalog();
  const ep = Endpoint('203.0.113.10', 10666);

  group('02 rule 72: Zandronum SQF_PLAYERDATA records', () {
    test('02 rule 72: a mode without teams: every record ends with its minutes byte', () {
      final d = cat.byKey('zandronum')!;
      final raw = _zanAnswer(3, [
        _zanPlayer('Alpha', 10, 50, minutes: 0x41),
        _zanPlayer('Bravo', -2, 80, bot: true, minutes: 0x42),
        _zanPlayer('Charlie', 4, 30, minutes: 0x43),
      ]);
      final (rec, players, _) = parseZanFull(d, raw, ep, 25)!;
      expect(rec.mode, 'Deathmatch');
      expect([for (final p in players) p.name], ['Alpha', 'Bravo', 'Charlie']);
      expect([for (final p in players) p.score], [10, -2, 4]);
      expect([for (final p in players) p.ping], ['50', '80', '30']);
      expect(players[1].team, 'Bot');
    });

    test('02 rule 72: a team mode: the team byte stands before the minutes', () {
      final d = cat.byKey('zandronum')!;
      final raw = _zanAnswer(12, [
        _zanPlayer('Alpha', 3, 50, team: 0, minutes: 0x41),
        _zanPlayer('Bravo', 1, 80, team: 1, minutes: 0x42),
        _zanPlayer('Charlie', 0, 30, team: 255, minutes: 0x43),
      ]);
      final (rec, players, _) = parseZanFull(d, raw, ep, 25)!;
      expect(rec.mode, 'CTF');
      expect([for (final p in players) p.name], ['Alpha', 'Bravo', 'Charlie']);
      expect([for (final p in players) p.score], [3, 1, 0]);
      expect([for (final p in players) p.ping], ['50', '80', '30']);
    });
  });

  group('02 NetQuake with the DarkPlaces fallback', () {
    test('02 rule 5: the probe sends the NetQuake request once', () {
      final d = cat.byKey('netquake')!;
      final ps = NetQuakeFamily().probes(d);
      expect(ps.where((p) => bytesEqual(p, nqInfoReq)).length, 1);
      expect(ps.length, 2);
    });

    test('06 S13: a DarkPlaces server: one NetQuake request, the ping counts from the getstatus send', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.byKey('netquake')!;
      const host = '203.0.113.30';
      final s = net.udpServer(host, 26000)
        ..onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getstatus')], [
          [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('statusResponse\n\\sv_hostname\\DP Box\\mapname\\e1m1\\sv_maxclients\\8\\gamename\\DarkPlaces-Quake\n')],
        ]);
      final res = await clock.run(() => Queries(env).live(d, host, 26000));
      expect(res.info, isNotNull);
      expect(res.info!.name, 'DP Box');
      expect(s.got.where((p) => bytesEqual(p, nqInfoReq)).length, 1, reason: 'each request goes out once');
      expect(res.info!.pingMs, lessThan(100), reason: 'the ping is measured from its own send');
    });
  });

  group('02 rule 27a: compressed split answers', () {
    test('02 rule 27a: 32 complete compressed answers with a wrong CRC are unpacked a bounded number of times', () async {
      final fx = (jsonDecode(File('test/fixtures/a2s_bzip2_rules.json').readAsStringSync()) as Map<String, dynamic>).cast<String, Map<String, dynamic>>();
      final p0 = (fx.values.first['packets'] as List).first as String;
      final base = Uint8List.fromList([for (var i = 0; i < p0.length; i += 2) int.parse(p0.substring(i, i + 2), radix: 16)]);
      expect(base[8], 1, reason: 'one packet answer');
      final hostile = [
        for (var k = 0; k < 32; k++)
          Uint8List.fromList(base)
            ..[4] = k
            ..[14] ^= 1,
      ];
      final r = Rig();
      const host = '203.0.113.40';
      r.fake.udpServer(host, 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], hostile);
      final before = splitUnpacks;
      final res = await r.clock.run(() => r.q.live(Rig.catalog.byKey('cs_source')!, host, 27015));
      expect(res.info, isNull);
      expect(splitUnpacks - before, lessThanOrEqualTo(3 * 32));
    });
  });

  group('16 X90: HTTP answers', () {
    test('16 X90: a header sent twice keeps the answer and takes the first value', () async {
      final crlf = String.fromCharCodes(const [13, 10]);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) {
        s.listen((_) {
          s.add(latin1.encode([
            'HTTP/1.1 200 OK',
            'ETag: "one"',
            'ETag: "two"',
            'Retry-After: 5',
            'Retry-After: 9',
            'Content-Length: 2',
            'Connection: close',
            '',
            'ok',
          ].join(crlf)));
          s.close();
        });
      });
      final net = IoNetwork(SystemClock());
      try {
        final a = await net.getUrl('http://127.0.0.1:${server.port}/list', maxBytes: 1024, timeoutMs: 5000);
        expect(a, isNotNull);
        expect(a!.status, 200);
        expect(utf8.decode(a.body), 'ok');
        expect(a.headers['etag'], '"one"');
        expect(a.headers['retry-after'], '5');
      } finally {
        net.close(force: true);
        await server.close();
      }
    });
  });

  group('A2S EDF gamePort promotion (quickFinish, Detector, LanSearch)', () {
    Uint8List a2sWithGamePort(int gamePort) => Uint8List.fromList([
          0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17,
          ...utf8.encode('EDF Port Server\x00de_dust2\x00cstrike\x00Counter-Strike: Source\x00'),
          240, 0,
          4, 16, 0, 0x64, 0x6C, 0, 1,
          ...utf8.encode('1.0.0.1\x00'),
          0x80, // EDF: game port present
          gamePort & 0xFF, (gamePort >> 8) & 0xFF,
        ]);

    test('GoldsrcFamily.quickFinish promotes EDF gameport when queryPort matches queried port', () {
      final fam = GoldsrcFamily();
      final css = cat.byKey('cs_source')!;
      final parsed = fam.parse(css, a2sWithGamePort(7777), const Endpoint('198.51.100.50', 27015), 20)!;
      final env = QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock());
      final finished = fam.quickFinish(env, css, parsed);
      expect(finished.port, 7777);
      expect(finished.queryPort, 27015);
    });

    test('Detector.detect promotes EDF gameport on direct favorite query', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.51', 27015).on(a2sInfoRequest, [a2sWithGamePort(7777)]);
      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)));
      final got = await clock.run(() => det.detect('198.51.100.51', 27015));
      expect(got, isNotNull);
      expect(got!.port, 7777);
      expect(got.queryPort, 27015);
    });
  });

  group('GS1 and GS3 query port offsets, lan-ports, GS3 challenge fallback, and UT3 keys', () {
    test('GS1 queryPort offsets, inverse ports, and shipped lan-ports', () {
      final gs1 = Gamespy1Family();
      expect(gs1.queryPort(cat.byKey('kingpin')!, 31510), 31500);
      expect(gs1.queryPort(cat.byKey('moh_pacific')!, 13203), 13300);
      expect(gs1.queryPort(cat.byKey('moh_airborne')!, 12300), 12397);
      expect(gs1.queryPort(cat.byKey('ravenshield')!, 7777), 8777);

      // Inverse port calculation when hostport is absent in reply.
      const reply = r'\hostname\Test\mapname\dm1\numplayers\2\maxplayers\16\final\';
      expect(gs1.parse(cat.byKey('kingpin')!, latin1Bytes(reply), const Endpoint('198.51.100.1', 31500), 10)!.port, 31510);
      expect(gs1.parse(cat.byKey('moh_pacific')!, latin1Bytes(reply), const Endpoint('198.51.100.1', 13300), 10)!.port, 13203);
      expect(gs1.parse(cat.byKey('ravenshield')!, latin1Bytes(reply), const Endpoint('198.51.100.1', 8777), 10)!.port, 7777);

      expect(cat.byKey('kingpin')!.lanPorts, [31500]);
      expect(cat.byKey('moh_pacific')!.lanPorts, [13300]);
      expect(cat.byKey('serioussam')!.lanPorts, [25601]);
      expect(cat.byKey('postal2')!.lanPorts, [7778]);
      expect(cat.byKey('ut3')!.lanPorts, [6500]);
    });

    test('GS3 lastProbes sends gs3Challenge fallback, UT3 maps 7777->6500 and reads p1073741825/s32779', () async {
      final gs3 = Gamespy3Family();
      final ut3 = cat.byKey('ut3')!;
      expect(gs3.queryPort(ut3, 7777), 6500);
      expect(gs3.lastProbes(ut3), [gs3Challenge]);

      // UT3 status packet using p1073741825 (map) and s32779 (mode) instead of mapname/gametype.
      final ut3Reply = Uint8List.fromList([
        0, 0x10, 0x20, 0x30, 0x40,
        for (final s in [
          'hostname', 'UT3 Deck 24/7',
          'p1073741825', 'DM-Deck',
          's32779', 'Deathmatch',
          'numplayers', '6',
          'maxplayers', '16',
          'hostport', '7777',
          '',
        ]) ...[...s.codeUnits, 0],
      ]);

      final parsed = gs3.parse(ut3, ut3Reply, const Endpoint('198.51.100.60', 6500), 15);
      expect(parsed, isNotNull);
      expect(parsed!.name, 'UT3 Deck 24/7');
      expect(parsed.map, 'DM-Deck');
      expect(parsed.mode, 'Deathmatch');
      expect(parsed.port, 7777);

      // Challenge-requiring GS3 server ignores gs3Probe and replies to gs3Challenge with token -> follow-up succeeds.
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = net.udpServer('198.51.100.61', 6500);
      srv.on(gs3Challenge, [
        Uint8List.fromList([0x09, 0x10, 0x20, 0x30, 0x40, ...latin1.encode('123456'), 0]),
      ]);
      // Follow-up packet begins with 0xFE 0xFD 0x00 + 4-byte session + 4-byte big-endian token (123456 = 0x0001E240)
      srv.onPrefix(const [0xFE, 0xFD, 0x00, 0x10, 0x20, 0x30, 0x40, 0x00, 0x01, 0xE2, 0x40], [ut3Reply]);

      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)));
      final detected = await clock.run(() => det.detect('198.51.100.61', 6500));
      expect(detected, isNotNull);
      expect(detected!.name, 'UT3 Deck 24/7');
      expect(srv.got.any((p) => bytesEqual(p, gs3Probe)), isTrue);
      expect(srv.got.any((p) => bytesEqual(p, gs3Challenge)), isTrue);

      final live = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(ut3, '198.51.100.61', 7777, queryPort: 6500));
      expect(live.info?.map, 'DM-Deck');
      expect(live.info?.mode, 'Deathmatch');
    });
  });
}
