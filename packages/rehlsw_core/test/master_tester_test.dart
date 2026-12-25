/// Tests for live master server and Steam Web API key probing (Settings > Master Servers).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

Catalog _cat() => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _masters.yml\n',
      'games/_masters.yml': 'master-lists:\n  dpmaster:\n    - master.quake3arena.com\n  gamespy:\n    - master.333networks.com\n',
    }));

void main() {
  final cat = _cat();

  group('testSteamApiKey', () {
    test('rejects invalid key format without hitting the network', () async {
      final clock = FakeClock();
      final env = QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock);
      final r = await clock.run(() => testSteamApiKey(env, 'short'));
      expect(r.ok, isFalse);
      expect(r.note, contains('32 hexadecimal'));
    });

    test('reports accepted (200) and rejected (403) with resolved IP and ms', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..names['api.steampowered.com'] = '23.51.14.12';
      const key = '0123456789ABCDEF0123456789ABCDEF';
      final url = '$steamApiUrl?key=$key&limit=1&filter=%5Cappid%5C730';
      net.web[url] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('{"response":{"servers":[]}}')));

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ok = await clock.run(() => testSteamApiKey(env, key));
      expect(ok.ok, isTrue);
      expect(ok.ip, '23.51.14.12');
      expect(ok.formatLine(), contains('[OK]'));
      expect(ok.formatLine(), contains('23.51.14.12:443'));
      expect(ok.formatLine(), contains('Key accepted by Steam'));

      net.web[url] = (_, _) => HttpAnswer(403, Uint8List(0));
      final bad = await clock.run(() => testSteamApiKey(env, key));
      expect(bad.ok, isFalse);
      expect(bad.formatLine(), contains('[FAIL]'));
      expect(bad.formatLine(), contains('403'));
    });

    test('redacts query key and bare 32-hex key if transport throws', () async {
      final clock = FakeClock();
      const key = 'A1B2C3D4E5F60718293A4B5C6D7E8F90';
      final net = _ThrowingGetUrlNet(clock, 'GET $steamApiUrl?key=$key failed for bare $key');
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      final res = await clock.run(() => testSteamApiKey(env, key));
      expect(res.ok, isFalse);
      expect(res.note, isNot(contains(key)));
      expect(res.note.toLowerCase(), isNot(contains(key.toLowerCase())));
      expect(res.formatLine(), isNot(contains(key)));
      expect(res.note, contains('****'));
    });
  });

  group('testMasterEntry', () {
    test('probes UDP dpmaster live and reports resolved IP, server count and true RTT without MasterGate delay', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 37)..names['master.quake3arena.com'] = '192.246.40.56';
      // dpmaster response: FF FF FF FF "getserversResponse\" + 6-byte IPv4:port + "\" + "EOT" + 3 zeros
      final resp = concatBytes([
        const [0xFF, 0xFF, 0xFF, 0xFF],
        latin1Bytes(r'getserversResponse\'),
        const [198, 51, 100, 1, 0x6D, 0x38], // 198.51.100.1:27960
        latin1Bytes(r'\'),
        const [198, 51, 100, 2, 0x6D, 0x39], // 198.51.100.2:27961
        latin1Bytes(r'\EOT'),
        const [0, 0, 0], // dpmaster's end mark (rule 13b; a bare EOT waits for the quiet gap)
      ]);
      net.udpServer('192.246.40.56', 27950).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF], [resp]);

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final q3 = GameDef(key: 'quake3', name: 'Quake 3 Arena', family: 'q3', onlineSource: 'dpmaster:q3');
      final slot = slotFor(cat, q3)!;

      final r = await clock.run(() => testMasterEntry(env, q3, slot, 'master.quake3arena.com'));
      expect(r.ok, isTrue);
      expect(r.ip, '192.246.40.56');
      expect(r.count, 2);
      expect(r.ms, 37);
      expect(clock.nowMs(), lessThan(500));
      expect(r.formatLine(), contains('[OK]'));
      expect(r.formatLine(), contains('192.246.40.56:27950'));
      expect(r.formatLine(), contains('2 servers'));
      expect(r.formatLine(), contains('37 ms'));
    });

    test('reports DNS lookup failed clearly', () async {
      final clock = FakeClock();
      final env = QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock);
      final q3 = GameDef(key: 'quake3', name: 'Quake 3 Arena', family: 'q3', onlineSource: 'dpmaster:q3');
      final slot = slotFor(cat, q3)!;

      final r = await clock.run(() => testMasterEntry(env, q3, slot, 'no-such-master.invalid'));
      expect(r.ok, isFalse);
      expect(r.ip, isEmpty);
      expect(r.formatLine(), contains('[FAIL]'));
      expect(r.formatLine(), contains('DNS lookup failed'));
    });

    test('distinguishes reachable TCP master with 0 servers from unreachable TCP master', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)
        ..names['master.333networks.com'] = '198.51.100.10'
        ..names['dead.example.com'] = '198.51.100.99';
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\final\'), closeAfterAnswer: true),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final gs = GameDef(key: 'armedassault', name: 'Armed Assault', family: 'gs1', onlineSource: 'gs1:armedass:peprUy');
      final slot = slotFor(cat, gs)!;

      final ok = await clock.run(() => testMasterEntry(env, gs, slot, 'master.333networks.com'));
      expect(ok.ok, isTrue);
      expect(ok.count, 0);
      expect(ok.formatLine(), contains('[OK]'));
      expect(ok.formatLine(), contains('198.51.100.10:28900'));

      final dead = await clock.run(() => testMasterEntry(env, gs, slot, 'dead.example.com'));
      expect(dead.ok, isFalse);
      expect(dead.formatLine(), contains('[FAIL]'));
      expect(dead.formatLine(), contains('not reachable (TCP 28900)'));
    });
  });

  group('testStaticFeed', () {
    test('probes HTTPS index.json.gz without socket DNS lookup and reports game count and latency', () async {
      final clock = FakeClock();
      // Intentionally do NOT register master.rehlsw.workers.dev in net.names (mirrors browser WebNetwork.resolve returning null).
      final net = _DelayedGetUrlNet(clock, 28);
      final indexJson = jsonEncode(<String, Object?>{
        'v': staticFeedSchemaVersion,
        'games': <String, Object?>{
          'counterstrike16': <String, Object?>{'servers': 1000},
          'tf2': <String, Object?>{'servers': 500},
          'quake3': <String, Object?>{'servers': 200},
        },
      });
      net.web['$defaultSteamFeedUrl/index.json.gz'] = (_, _) => HttpAnswer(200, gzipJsonBytes(indexJson));

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ok = await clock.run(() => testStaticFeed(env, defaultSteamFeedUrl));
      expect(ok.ok, isTrue);
      expect(ok.count, 3);
      expect(ok.ms, 28);
      expect(ok.formatLine(), '[OK]    master.rehlsw.workers.dev: 3 games, 28 ms');

      net.web['$defaultSteamFeedUrl/index.json.gz'] = (_, _) => HttpAnswer(503, Uint8List(0));
      final err = await clock.run(() => testStaticFeed(env, defaultSteamFeedUrl));
      expect(err.ok, isFalse);
      expect(err.formatLine(), contains('[FAIL]'));
      expect(err.formatLine(), contains('HTTP 503'));
    });

    test('reports clear error when feed does not respond or URL is invalid', () async {
      final clock = FakeClock();
      final env = QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock);

      final badUrl = await clock.run(() => testStaticFeed(env, 'http://example.org/v1'));
      expect(badUrl.ok, isFalse);
      expect(badUrl.note, contains('https://'));

      final timeout = await clock.run(() => testStaticFeed(env, defaultSteamFeedUrl));
      expect(timeout.ok, isFalse);
      expect(timeout.note, 'No response from feed');
      expect(timeout.formatLine(), isNot(contains('DNS lookup failed')));
    });
  });
}

class _ThrowingGetUrlNet extends FakeNetwork {
  _ThrowingGetUrlNet(super.clock, this.message) {
    names['api.steampowered.com'] = '23.51.14.12';
  }
  final String message;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) {
    throw StateError(message);
  }
}

class _DelayedGetUrlNet extends FakeNetwork {
  _DelayedGetUrlNet(this._clock, this._delayMs) : super(_clock);
  final FakeClock _clock;
  final int _delayMs;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    await _clock.delay(_delayMs);
    return super.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  }
}
