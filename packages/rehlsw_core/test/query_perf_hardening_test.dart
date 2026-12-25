/// Wave 2C performance and hardening tests for QueryGate, WireGate, GoldsrcFamily,
/// filter/catalog helpers, IoNetwork HTTP client pooling, Plutonium parsing, and modern parsers.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/desc_mode.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show a2sDetailsRequest, a2sInfoRequest, ff4;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

String? _refPlainV4(String s) {
  final p = s.split('.');
  if (p.length != 4) return null;
  final out = <int>[];
  for (final x in p) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(x)) return null;
    final n = int.parse(x);
    if (n > 255) return null;
    out.add(n);
  }
  return out.join('.');
}

String _refUnmap(String h) {
  final m = RegExp(r'^::ffff:(\d{1,3}(\.\d{1,3}){3})$', caseSensitive: false).firstMatch(h);
  return m == null ? h : m.group(1)!;
}

bool _refWireGated(String host) {
  if (isOwnNetwork(host)) return false;
  final b = v4OfAny(host);
  if (b == null) return true;
  return !(b[0] == 0 || b[0] >= 224);
}

Uint8List _a2sInfoBytes({
  required int proto,
  required String name,
  required String map,
  required String folder,
  required String desc,
  int appId = 10,
  int players = 4,
  int max = 16,
  String version = '1.1.2.7/Stdio',
}) {
  return concatBytes([
    ff4,
    [0x49, proto],
    latin1Bytes('$name\x00$map\x00$folder\x00$desc\x00'),
    [appId & 0xFF, (appId >> 8) & 0xFF, players, max, 0, 0x64, 0x6C, 0, 1],
    latin1Bytes('$version\x00'),
  ]);
}

Uint8List _a2sRulesBytes(List<(String, String)> rules) {
  final parts = <List<int>>[
    ff4,
    [0x45, rules.length & 0xFF, (rules.length >> 8) & 0xFF],
  ];
  for (final (k, v) in rules) {
    parts.add(latin1Bytes('$k\x00$v\x00'));
  }
  return concatBytes(parts);
}

Uint8List _randBytes(Random rng, int maxLen) {
  final len = rng.nextInt(maxLen + 1);
  final b = Uint8List(len);
  for (var i = 0; i < len; i++) {
    b[i] = rng.nextInt(256);
  }
  return b;
}

String _randAscii(Random rng, String alphabet, int maxLen) {
  final len = rng.nextInt(maxLen + 1);
  return String.fromCharCodes([
    for (var i = 0; i < len; i++) alphabet.codeUnitAt(rng.nextInt(alphabet.length)),
  ]);
}

void main() {
  final cat = shippedCatalog();

  group('QueryGate adaptive pruning', () {
    test('15,000 distinct hosts via note() complete in O(N) time (<500 ms) and prune after expiry', () async {
      final clock = FakeClock();
      final gate = QueryGate(clock, gapMs: 2500);

      final sw = Stopwatch()..start();
      for (var i = 0; i < 15000; i++) {
        final a = (i >> 8) & 0xFF;
        final b = i & 0xFF;
        gate.note('198.51.$a.$b', 27015, 1000);
      }
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(500), reason: '15,000 distinct note() calls took ${sw.elapsedMilliseconds} ms');

      // Advance time past gapMs so all 15,000 entries expire, then trigger pruning.
      await clock.run(() async {
        await clock.delay(5000);
        // Existing host should no longer wait since its entry expired.
        final t0 = clock.nowMs();
        await gate.enter('198.51.0.1', 27015);
        expect(clock.nowMs() - t0, 0);
        // Active host noted at now must still enforce the gap.
        gate.note('203.0.113.10', 27015, clock.nowMs());
        final t1 = clock.nowMs();
        await gate.enter('203.0.113.10', 27015);
        expect(clock.nowMs() - t1, 2500);
      });

      // Trigger another wave after expiry to verify adaptive threshold shrinks and stays O(N).
      final sw2 = Stopwatch()..start();
      for (var i = 0; i < 20000; i++) {
        gate.note('203.0.${(i >> 8) & 0xFF}.${i & 0xFF}', 27016, 10000);
      }
      sw2.stop();
      expect(sw2.elapsedMilliseconds, lessThan(500), reason: 'second wave took ${sw2.elapsedMilliseconds} ms');
    });
  });

  group('GoldsrcFamily truncated 0x6D details fallback', () {
    test('truncated 0x6D reply still runs rehldsWon, markRehldsWonVersion, and descMode post-processing', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.byKey('counterstrike16')!;
      const ip = '198.51.100.77';
      const port = 27015;
      const chal = [0x11, 0x22, 0x33, 0x44];

      // Server answers A2S_INFO (proto 48, custom desc for descMode) + A2S_RULES with sv_rehldswon
      // (without sv_won_protocols, triggering the 0x6D crossplay details fallback), and sends a truncated
      // 0x6D packet (no null terminators, > 8 bytes so dt2 matches, causing parseDetails to throw PacketError).
      final infoPkt = _a2sInfoBytes(
        proto: 48,
        name: 'Crossplay Arena',
        map: 'de_dust2',
        folder: 'cstrike',
        desc: 'Zombie Plague Classic',
        appId: 10,
        version: '1.1.2.7/Stdio',
      );
      final rulesPkt = _a2sRulesBytes([
        ('sv_rehldswon', '1.1'),
        ('sv_won_clients', 'cs16,cs15'),
      ]);
      final truncatedDetails = Uint8List.fromList([
        0xFF, 0xFF, 0xFF, 0xFF, 0x6D,
        0x31, 0x39, 0x38, 0x2E, 0x35, 0x31, 0x2E, 0x31, // unterminated cstr -> PacketError in parseDetails
      ]);

      net.udpServer(ip, port)
        ..on(a2sInfoRequest, [infoPkt])
        ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
          [...ff4, 0x41, ...chal],
        ])
        ..on([...ff4, 0x55, ...chal], [
          [...ff4, 0x44, 0],
        ])
        ..on([...ff4, 0x56, ...chal], [rulesPkt])
        ..on(a2sDetailsRequest, [truncatedDetails]);

      final res = await clock.run(() => Queries(env).live(d, ip, port));
      expect(res.info, isNotNull);
      expect(res.rehldsWon, isNotNull, reason: 'res.rehldsWon must still be populated after truncated 0x6D');
      expect(res.rehldsWon!.engineVersion, '1.1');
      expect(res.info!.rehldsWon, isNotNull);
      expect(res.info!.version, contains('(reHLDSWON)'));
      expect(res.info!.mode, 'Zombie Plague Classic', reason: 'descMode must still run after truncated 0x6D');
      expect(res.wonProto, 0, reason: 'truncated 0x6D yields no wonProto');
    });
  });

  group('Equivalence and caching edge cases', () {
    test('plainV4 matches reference implementation across edge cases and fuzz inputs', () {
      const edges = [
        '',
        '0.0.0.0',
        '1.2.3.4',
        '001.002.003.004',
        '00.00.00.00',
        '010.020.030.040',
        '255.255.255.255',
        '256.0.0.1',
        '1.2.3.256',
        '1.2.3',
        '1.2.3.4.5',
        '1.2.3.4.',
        '.1.2.3.4',
        '1..3.4',
        '1.2.3.0004',
        ' 1.2.3.4',
        '1.2.3.4 ',
        '+1.2.3.4',
        '-1.2.3.4',
        'a.b.c.d',
        '::ffff:1.2.3.4',
        '1.2.3.\u0664',
      ];
      for (final s in edges) {
        expect(plainV4(s), _refPlainV4(s), reason: 'edge: "$s"');
      }
      final rng = Random(77);
      for (var i = 0; i < 10000; i++) {
        final s = _randAscii(rng, '0123456789.a +-', 18);
        expect(plainV4(s), _refPlainV4(s), reason: 'fuzz: "$s"');
      }
    });

    test('unmap matches reference across IPv4, mapped IPv6, and malformed forms', () {
      const cases = [
        '',
        '198.51.100.1',
        '0.0.0.0',
        '::ffff:198.51.100.1',
        '::FFFF:10.0.0.1',
        '::FfFf:255.255.255.255',
        '::ffff:1.2.3',
        '::ffff:1.2.3.4.5',
        '::ffff:1.2.3.4:27015',
        '0:0:0:0:0:ffff:198.51.100.1',
        '::1',
        '2001:db8::1',
        'example.org',
      ];
      for (final s in cases) {
        expect(unmap(s), _refUnmap(s), reason: 'unmap: "$s"');
      }
    });

    test('WireGate.gated matches reference across IPv4, private, loopback, multicast, IPv6, and hostnames', () {
      const cases = [
        '198.51.100.1',
        '8.8.8.8',
        '0.0.0.0',
        '0.1.2.3',
        '10.0.0.1',
        '127.0.0.1',
        '127.255.255.254',
        '169.254.1.1',
        '172.15.255.255',
        '172.16.0.1',
        '172.31.255.254',
        '172.32.0.1',
        '192.168.0.1',
        '192.167.255.255',
        '223.255.255.255',
        '224.0.0.1',
        '255.255.255.255',
        '010.0.0.1',
        '::1',
        'fc00::1',
        'fd12:3456::1',
        'fe80::1',
        '2001:db8::1',
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '::ffff:198.51.100.5',
        '::ffff:224.0.0.1',
        'master.example.org',
        '',
      ];
      for (final h in cases) {
        expect(WireGate.gated(h), _refWireGated(h), reason: 'gated: "$h"');
      }
    });

    test('descMode handles edge cases consistently', () {
      final cs = cat.byKey('counterstrike16')!;
      final hl = cat.byKey('halflife_steam')!;
      ServerRecord rec(GameDef d, String desc, {String folder = 'cstrike', String mode = '', String? game}) => ServerRecord(
            name: 's',
            game: game ?? d.name,
            players: 1,
            max: 16,
            map: 'de_dust2',
            pingMs: 20,
            host: '198.51.100.1',
            port: 27015,
            folder: folder,
            desc: desc,
            mode: mode,
          );

      expect(descMode(cat, cs, rec(cs, 'Counter-Strike')), '');
      expect(descMode(cat, cs, rec(cs, 'Counter - Strike')), '');
      expect(descMode(cat, cs, rec(cs, 'reHLDSWON 1.1')), '');
      expect(descMode(cat, cs, rec(cs, 'reHLDSWON')), '');
      expect(descMode(cat, cs, rec(cs, 'cstrike')), '');
      expect(descMode(cat, cs, rec(cs, 'Zombie Biohazard')), 'Zombie Biohazard');
      expect(descMode(cat, cs, rec(cs, 'Counter-Strike 1.6', game: 'Half-Life (Steam)')), '');
      expect(descMode(cat, hl, rec(hl, 'Half-Life', folder: 'valve')), '');
      expect(descMode(cat, hl, rec(hl, 'Half-LifeX', folder: 'valve')), 'Half-LifeX');
      expect(descMode(cat, hl, rec(hl, '\u0001  Custom   Mode  ', folder: 'valve')), 'Custom   Mode');
      expect(descMode(cat, hl, rec(hl, 'Ignored', mode: 'AlreadySet')), 'AlreadySet');
    });

    test('Catalog.goldVersion caches per protocol and invalidates on reload', () {
      // Test on shipped catalog first (read-only).
      final p48a = cat.goldVersion(48);
      final p48b = cat.goldVersion(48);
      expect(p48a, p48b);
      expect(p48a, contains('(P48)'));
      expect(cat.goldVersion(46), contains('(P46)'));
      expect(cat.goldVersion(999), 'P999');

      // Test cache invalidation on an isolated Catalog instance so shippedCatalog() is not mutated.
      final isolated = Catalog.build(MapCatalogFiles({
        'games/index.yml': 'files:\n  - hl.yml\n',
        'games/hl.yml': '''
games:
  halflife_steam:
    title: Half-Life (Steam)
    query:
      family: goldsrc
    versions:
      48: 1.1.2.7
    builds:
      1.1.0.8: 45
      1.1.1.0: 46
''',
      }));
      expect(isolated.goldVersion(48), '1.1.2.7 (P48)');
      expect(isolated.goldVersion(46), '1.1.1.0 (P46)');
      expect(isolated.goldVersion(45), '1.1.0.8 (P45)');
      expect(isolated.goldVersion(44), 'P44');

      final updated = Catalog.build(MapCatalogFiles({
        'games/index.yml': 'files:\n  - hl.yml\n',
        'games/hl.yml': '''
games:
  halflife_steam:
    title: Half-Life (Steam)
    query:
      family: goldsrc
    versions:
      48: 9.9.9.9
''',
      }));
      isolated.reload(updated);
      expect(isolated.goldVersion(48), '9.9.9.9 (P48)');
      expect(isolated.goldVersion(46), 'P46');
    });
  });

  group('IoNetwork shared HttpClient and Plutonium single-parse', () {
    test('IoNetwork reuses HttpClient cleanly, handles oversize bodies, and closes cleanly', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var hits = 0;
      server.listen((req) async {
        hits++;
        if (req.uri.path == '/big') {
          req.response
            ..statusCode = 200
            ..write('x' * 4096);
        } else {
          req.response
            ..statusCode = 200
            ..headers.set('etag', '"v$hits"')
            ..write('ok:$hits');
        }
        await req.response.close();
      });

      final net = IoNetwork(SystemClock());
      try {
        final a1 = await net.getUrl('http://127.0.0.1:${server.port}/a', maxBytes: 1024, timeoutMs: 3000);
        expect(a1, isNotNull);
        expect(a1!.status, 200);
        expect(utf8.decode(a1.body), 'ok:1');
        expect(a1.headers['etag'], '"v1"');

        final big = await net.getUrl('http://127.0.0.1:${server.port}/big', maxBytes: 128, timeoutMs: 3000);
        expect(big, isNull, reason: 'oversize body rejected');

        // Shared client must remain healthy after an aborted oversize response.
        final a2 = await net.httpGet('127.0.0.1', server.port, '/b', maxBytes: 1024, timeoutMs: 3000);
        expect(a2, isNotNull);
        expect(a2!.status, 200);
        expect(utf8.decode(a2.body), 'ok:3');
      } finally {
        net.close(force: true);
        await server.close(force: true);
      }
    });

    test('plutoniumMaster parses JSON list once, respects limit, and rejects malformed JSON', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = const GameDef(key: 'cod_bo2', name: 'Call of Duty: Black Ops II', family: 'q3', onlineSource: 'plutonium:t6mp');

      final body = jsonEncode([
        {'game': 't6mp', 'ip': '198.51.100.1', 'port': 4976, 'hostname': '^1Server One', 'map': 'mp_nuketown_2020', 'maxplayers': 18, 'players': <Object?>[]},
        {'game': 't6mp', 'ip': '198.51.100.2', 'port': 4977, 'hostname': 'Server Two', 'map': 'mp_raid', 'maxplayers': 18, 'players': <Object?>[]},
        {'game': 't6mp', 'ip': '198.51.100.1', 'port': 4976, 'hostname': 'Duplicate', 'map': 'mp_raid', 'maxplayers': 18, 'players': <Object?>[]},
        {'game': 'iw5mp', 'ip': '198.51.100.3', 'port': 27016, 'hostname': 'Other Game', 'map': 'mp_dome', 'maxplayers': 18, 'players': <Object?>[]},
      ]);
      net.web[plutoniumUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));

      final res = await clock.run(() => plutoniumMaster(env, d, 'plutonium:t6mp', const MasterRun(collect: true, limit: 1)));
      expect(res.rows, hasLength(1));
      expect(res.rows.first.name, 'Server One');
      expect(res.rows.first.host, '198.51.100.1');

      net.web[plutoniumUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('{"not":"a list"}')));
      final bad = await clock.run(() => plutoniumMaster(env, d, 'plutonium:t6mp', const MasterRun(collect: true)));
      expect(bad.rows, isEmpty);
      expect(bad.note, contains('could not be read'));
    });
  });

  group('Fuzz and malformed-packet hardening for modern query parsers', () {
    const ep = Endpoint('198.51.100.99', 7777);

    test('SA-MP parsers never throw on random, truncated, or oversized-length packets', () {
      final d = cat.byKey('samp')!;
      final fam = SampFamily();
      final rng = Random(101);
      final crafted = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList([0x53, 0x41, 0x4D, 0x50]),
        // Valid header + huge u32 string lengths
        Uint8List.fromList([0x53, 0x41, 0x4D, 0x50, 1, 2, 3, 4, 0x61, 0x1E, 0x69, 1, 5, 0, 10, 0, 0xFF, 0xFF, 0xFF, 0x7F]),
        // Rules with count 65535 and truncated entries
        Uint8List.fromList([0x53, 0x41, 0x4D, 0x50, 1, 2, 3, 4, 0x61, 0x1E, 0x72, 0xFF, 0xFF, 0xFF, 0x41]),
        // Detailed players with count 65535 and truncated payload
        Uint8List.fromList([0x53, 0x41, 0x4D, 0x50, 1, 2, 3, 4, 0x61, 0x1E, 0x64, 0xFF, 0xFF, 0, 0xFF, 0x41]),
        // Basic players with count 65535 and truncated payload
        Uint8List.fromList([0x53, 0x41, 0x4D, 0x50, 1, 2, 3, 4, 0x61, 0x1E, 0x63, 0xFF, 0xFF, 0xFF]),
      ];
      for (final p in crafted) {
        parseSampInfo(d, p, ep, 10);
        parseSampRules(p);
        parseSampPlayers(p);
        parseSafe(fam, d, p, ep, 10);
      }
      for (var i = 0; i < 600; i++) {
        final raw = _randBytes(rng, 160);
        // Half with SAMP magic prefix to exercise deep parsing branches
        if (i.isEven && raw.length >= 11) {
          raw[0] = 0x53;
          raw[1] = 0x41;
          raw[2] = 0x4D;
          raw[3] = 0x50;
          raw[10] = const [0x69, 0x72, 0x64, 0x63][i % 4];
        }
        parseSampInfo(d, raw, ep, 10);
        parseSampRules(raw);
        parseSampPlayers(raw);
        parseSafe(fam, d, raw, ep, 10);
      }
    });

    test('FiveM parsers never throw on malformed, deeply nested, or wrong-typed JSON', () {
      final d = cat.byKey('fivem')!;
      final fam = FiveMFamily();
      final rng = Random(202);
      final crafted = <String>[
        '',
        'null',
        '[]',
        '{}',
        '{broken',
        '${'[' * 64}${']' * 64}',
        jsonEncode({'hostname': 123, 'clients': 'not-an-int', 'sv_maxclients': <Object?>[], 'mapname': <String, Object?>{}, 'gametype': true, 'iv': null}),
        jsonEncode({'version': [1, 2], 'resources': 'none', 'vars': {'banner_connecting': 'http://x', 'iconVersion': 1, 'k': null}}),
        jsonEncode([1, 'bad', {'name': 42, 'ping': 'high'}, {'name': '^1A\x00B', 'ping': -5}]),
      ];
      for (final s in crafted) {
        parseFiveMDynamic(d, s, ep, 10);
        parseFiveMPlayers(s);
        parseFiveMInfo(s);
        parseSafe(fam, d, Uint8List.fromList(utf8.encode(s)), ep, 10);
      }
      for (var i = 0; i < 400; i++) {
        final s = _randAscii(rng, '{}[]":,0123456789abcdefnulltrue \\^', 120);
        parseFiveMDynamic(d, s, ep, 10);
        parseFiveMPlayers(s);
        parseFiveMInfo(s);
      }
    });

    test('Frostbite parsers and TCP framing reject malformed words and truncated/oversized frames', () async {
      final d = cat.byKey('battlefield3')!;
      final rng = Random(303);
      final craftedWords = <List<String>>[
        const [],
        const ['ERR'],
        const ['OK'],
        const ['OK', 'Name', 'notInt', 'notInt', 'Mode', 'Map', '0', '1', '99999'],
        const ['OK', 'Name', '-5', '999999', 'Mode', 'Map', '0', '1', '-1'],
        const ['OK', '0'],
        const ['OK', '33', 'name'],
        const ['OK', '2', 'name', 'score', '99999', 'OnlyOneWord'],
        const ['OK', '2', 'score', 'ping', '1', '100', '50'],
      ];
      for (final w in craftedWords) {
        parseFrostbiteServerInfo(d, w, ep, 10);
        parseFrostbitePlayers(w);
      }
      for (var i = 0; i < 400; i++) {
        final words = [
          if (rng.nextBool()) 'OK',
          for (var j = 0, n = rng.nextInt(20); j < n; j++) _randAscii(rng, 'OKname0123456789-true ', 12),
        ];
        parseFrostbiteServerInfo(d, words, ep, 10);
        parseFrostbitePlayers(words);
      }

      // Malformed TCP frames via FrostbiteFamily.live: bogus size > frostbiteMaxPacket, truncated word, etc.
      final badFrames = <List<int>>[
        Uint8List(0),
        [1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x7F, 1, 0, 0, 0], // huge total
        [1, 0, 0, 0, 12, 0, 0, 0, 50, 0, 0, 0], // count=50 in 0-byte body
        [1, 0, 0, 0, 20, 0, 0, 0, 1, 0, 0, 0, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0], // word len > body
      ];
      for (var idx = 0; idx < badFrames.length; idx++) {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer('198.51.100.${10 + idx}', 47200, FakeTcpServer(answer: (_) => badFrames[idx], closeAfterAnswer: true));
        final res = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(d, '198.51.100.${10 + idx}', 47200));
        expect(res.info, isNull);
      }
    });

    test('TrackMania XML-RPC decoder and GBXRemote framing survive malformed XML and fuzz inputs', () async {
      final rng = Random(404);
      final craftedXml = <String>[
        '',
        'not xml at all',
        '<methodResponse><params><param><value><unterminated',
        '<methodResponse><params><param><value><unknownType>1</unknownType></value></param></params></methodResponse>',
        // Deep nesting beyond trackmaniaMaxXmlDepth
        '<methodResponse><params><param>${'<value><array><data>' * 30}${'</data></array></value>' * 30}</param></params></methodResponse>',
        '<methodResponse><fault><value><struct><member><name>faultCode</name><value><int>bad</int></value></member></struct></value></fault></methodResponse>',
        '<methodResponse><params><param><value><string>&amp;&#999999999;&#xD800;&lt;</string></value></param></params></methodResponse>',
        '<!-- unterminated comment',
        '<?xml unterminated',
        '<>',
      ];
      for (final xml in craftedXml) {
        gbxDecodeResponse(xml);
        stripTrackmaniaCodes(xml);
      }
      for (var i = 0; i < 400; i++) {
        final s = _randAscii(rng, '<>/methodRsponsValuStcInt01&;#x \$[]fF', 140);
        gbxDecodeResponse(s);
        stripTrackmaniaCodes(s);
      }

      // Malformed TCP handshake & frame via trackmaniaQuery
      final d = const GameDef(key: 'trackmania', name: 'TrackMania', family: 'trackmania');
      final badTcp = <List<int>>[
        Uint8List(0),
        [0xFF, 0xFF, 0xFF, 0x7F], // huge handshake length
        [0x03, 0x00, 0x00, 0x00, 0x42, 0x41, 0x44], // wrong handshake string
      ];
      for (var idx = 0; idx < badTcp.length; idx++) {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer('198.51.100.${30 + idx}', 5000, FakeTcpServer(greeting: badTcp[idx], answer: (_) => null, closeAfterAnswer: true));
        final res = await clock.run(() => trackmaniaQuery(QueryEnv(catalog: cat, net: net, clock: clock), d, '198.51.100.${30 + idx}', 5000));
        expect(res, isNull);
      }
    });

    test('NetQuake parsers and live path survive random, truncated, and high-bit malformed packets', () async {
      final d = const GameDef(key: 'quake1', name: 'Quake', family: 'nq');
      final fam = NetQuakeFamily();
      final rng = Random(505);
      final crafted = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList([0x80, 0x00, 0x00, 0x05, 0x83]),
        Uint8List.fromList([0x80, 0x00, 0x00, 0x0A, 0x83, 0, 0, 0, 0, 0]), // empty host/map + 0/0 players
        Uint8List.fromList([0x80, 0x00, 0x00, 0x0C, 0x83, 0x41, 0x42, 0x43, 0x44]), // missing null terminators
        Uint8List.fromList([0x80, 0x00, 0x00, 0x0C, 0x83, 0, 0xC1, 0xC2, 0, 0x65, 0x31, 0x6D, 0x31, 0, 5]), // truncated tail (<3 bytes)
      ];
      for (final p in crafted) {
        NetQuakeFamily.parsePacket(d, p, ep, 10);
        parseSafe(fam, d, p, ep, 10);
        nqText(p, 64);
      }
      for (var i = 0; i < 600; i++) {
        final raw = _randBytes(rng, 160);
        if (i.isEven && raw.length >= 6) {
          raw[0] = 0x80;
          raw[1] = 0x00;
          raw[4] = const [0x83, 0x84, 0x85][i % 3];
        }
        NetQuakeFamily.parsePacket(d, raw, ep, 10);
        parseSafe(fam, d, raw, ep, 10);
        nqText(raw, 64);
      }

      // Malformed player/rule replies during NetQuakeFamily.live
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final validInfo = Uint8List.fromList([
        0x80, 0x00, 0x00, 0x20, 0x83,
        ...latin1Bytes('198.51.100.40:26000\x00QuakeBox\x00dm4\x00'),
        3, 16, 3,
      ]);
      net.udpServer('198.51.100.40', 26000)
        ..on(nqInfoReq, [validInfo])
        ..onPrefix(const [0x80, 0x00, 0x00, 0x06, 0x03], [
          [0x80, 0x00, 0x00, 0x09, 0x84, 0, 0x41, 0x42, 0], // truncated player (no frags/sec)
        ])
        ..onPrefix(const [0x80, 0x00], [
          [0x80, 0x00, 0x00, 0x08, 0x85, 0x6B, 0x00], // rule without value terminator
        ]);
      final res = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(d, '198.51.100.40', 26000));
      expect(res.info, isNotNull);
      expect(res.info!.name, 'QuakeBox');
      expect(res.info!.map, 'dm4');
    });

    test('latencyShown computes rolling min of last 3 positive answers and carries forward across gaps', () {
      expect(latencyShown(const []), isEmpty);
      expect(latencyShown(const [0, 0]), const [-1, -1]);
      expect(latencyShown(const [50, 30, 0, 0, 0, 40, 20, 60]), const [50, 30, 30, 30, 30, 40, 20, 20]);
      expect(latencyShown(const [0, 80, 0, 70]), const [-1, 80, 80, 70]);
    });
  });
}
