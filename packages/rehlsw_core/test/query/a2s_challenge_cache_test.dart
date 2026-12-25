import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart'
    show A2sChallengeCache, GoldsrcFamily, a2sPlayerPacket, effectivePollIntervalMs, ff4;
import 'package:test/test.dart';

import '../budget_test.dart' show Rig;
import '../uncovered_paths_test.dart' show a2sInfo, infoReq, players;

Uint8List _chalPkt(List<int> token) => Uint8List.fromList([...ff4, 0x41, ...token]);

void main() {
  group('A2sChallengeCache', () {
    test('enforces LRU eviction and TTL expiration', () {
      final cache = A2sChallengeCache(maxEntries: 2, ttlMs: 60000);
      cache.put('1.1.1.1', 27015, [1, 2, 3, 4], 1000, forInfo: true);
      cache.put('2.2.2.2', 27015, [5, 6, 7, 8], 1000, forInfo: false);

      // Promote 1.1.1.1 to MRU.
      final hit = cache.get('1.1.1.1', 27015, 2000);
      expect(hit?.token, [1, 2, 3, 4]);
      expect(hit?.forInfo, isTrue);

      // Inserting 3.3.3.3 evicts 2.2.2.2 (LRU), keeping 1.1.1.1.
      cache.put('3.3.3.3', 27015, [9, 10, 11, 12], 3000);
      expect(cache.length, 2);
      expect(cache.get('2.2.2.2', 27015, 3000), isNull);
      expect(cache.get('1.1.1.1', 27015, 3000), isNotNull);

      // TTL expires after 60000 ms from storedAtMs (1000 -> expires past 61000).
      expect(cache.get('1.1.1.1', 27015, 61000), isNotNull);
      expect(cache.get('1.1.1.1', 27015, 61001), isNull);
      expect(cache.prune(63001), 1);
      expect(cache.length, 0);
    });

    test('onPacket invalidates previous token and stores new 0x41 challenge', () {
      final cache = A2sChallengeCache();
      cache.put('10.0.0.1', 27015, [1, 1, 1, 1], 1000, forInfo: true);

      // Non-challenge packet is ignored.
      expect(cache.onPacket('10.0.0.1', 27015, Uint8List.fromList([...ff4, 0x49, 0x30, 0x00]), 2000), isNull);
      expect(cache.get('10.0.0.1', 27015, 2000)?.token, [1, 1, 1, 1]);

      // New 0x41 packet replaces previous token and preserves forInfo when omitted.
      final next = cache.onPacket('10.0.0.1', 27015, _chalPkt([9, 8, 7, 6]), 3000);
      expect(next, [9, 8, 7, 6]);
      final entry = cache.get('10.0.0.1', 27015, 4000);
      expect(entry?.token, [9, 8, 7, 6]);
      expect(entry?.forInfo, isTrue);
    });
  });

  group('GoldsrcFamily challenge reuse', () {
    test('reuses cached challenge for 1-roundtrip live queries and refreshes on 0x41 rotation', () async {
      final r = Rig();
      final d = r.game('Counter-Strike 1.6');
      const ep = Endpoint('192.168.1.50', 27015);
      const chal1 = [0x11, 0x22, 0x33, 0x44];
      const chal2 = [0x55, 0x66, 0x77, 0x88];
      final cache = A2sChallengeCache(ttlMs: 60000);
      final fam = GoldsrcFamily(challengeCache: cache);

      final srv = r.fake.udpServer(ep.host, ep.port)
        ..on(infoReq, [_chalPkt(chal1)])
        ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [_chalPkt(chal1)])
        ..on([...infoReq, ...chal1], [a2sInfo('Cache Server', 'de_dust2', 2, 16, proto: 48)])
        ..on([...ff4, 0x55, ...chal1], [players([('Alice', 5, 120.0)])]);

      Future<LiveResult> runLive() async {
        final udp = (await r.env.net.udp(ep.host, ep.port))!;
        final ctx = LiveContext(r.env, d, ep.host, ep.host, ep.port, ep.port, 0)
          ..rules = false
          ..udp = udp
          ..sw = Watch(r.clock);
        try {
          await fam.live(ctx);
        } finally {
          udp.close();
        }
        return ctx.res;
      }

      // First tick: cold cache -> gets challenge and caches it.
      final res1 = await r.clock.run(runLive);
      expect(res1.info?.name, 'Cache Server');
      expect(res1.players.length, 1);
      expect(cache.get(ep.host, ep.port, r.clock.nowMs())?.token, chal1);
      final sentAfterFirst = r.env.traffic.packetsOut;

      // Second tick: warm cache -> sends only 2 packets (A2S_INFO+chal1, A2S_PLAYER+chal1), 1 roundtrip!
      final res2 = await r.clock.run(runLive);
      expect(res2.info?.name, 'Cache Server');
      expect(res2.players.length, 1);
      expect(r.env.traffic.packetsOut - sentAfterFirst, 2);

      // Rotate server challenge to chal2: old chal1 now returns 0x41 chal2.
      srv
        ..silence()
        ..on([...infoReq, ...chal1], [_chalPkt(chal2)])
        ..on([...ff4, 0x55, ...chal1], [_chalPkt(chal2)])
        ..on([...infoReq, ...chal2], [a2sInfo('Cache Server', 'de_inferno', 3, 16, proto: 48)])
        ..on([...ff4, 0x55, ...chal2], [players([('Bob', 9, 60.0)])]);

      final res3 = await r.clock.run(runLive);
      expect(res3.info?.map, 'de_inferno');
      expect(res3.players.first.name, 'Bob');
      expect(cache.get(ep.host, ep.port, r.clock.nowMs())?.token, chal2);
    });

    test('probe and a2sPlayerPacket reuse cached challenges in 1 roundtrip', () async {
      final r = Rig();
      final d = r.game('Counter-Strike 1.6');
      const ep = Endpoint('192.168.1.51', 27015);
      const chal = [0xAA, 0xBB, 0xCC, 0xDD];
      final cache = A2sChallengeCache(ttlMs: 60000);
      final fam = GoldsrcFamily(challengeCache: cache);

      r.fake.udpServer(ep.host, ep.port)
        ..on(infoReq, [_chalPkt(chal)])
        ..on([...infoReq, ...chal], [a2sInfo('Probe Cached', 'de_nuke', 4, 16, proto: 48)])
        ..on([...ff4, 0x55, ...chal], [players([('Player1', 3, 45.0)])]);

      final p1 = await r.clock.run(() => fam.probe(r.env, d, ep));
      expect(p1?.name, 'Probe Cached');
      expect(cache.get(ep.host, ep.port, r.clock.nowMs())?.token, chal);
      final sentBeforeCachedProbe = r.env.traffic.packetsOut;

      // Second probe sends only 1 packet directly with cached challenge.
      final p2 = await r.clock.run(() => fam.probe(r.env, d, ep));
      expect(p2?.name, 'Probe Cached');
      expect(r.env.traffic.packetsOut - sentBeforeCachedProbe, 1);

      // a2sPlayerPacket also succeeds in 1 packet using the same cached challenge.
      final sentBeforePlayers = r.env.traffic.packetsOut;
      final pkt = await r.clock.run(() => a2sPlayerPacket(r.env, ep.host, ep.port, challengeCache: cache));
      expect(pkt, isNotNull);
      expect(pkt![4], 0x44);
      expect(r.env.traffic.packetsOut - sentBeforePlayers, 1);
    });
  });

  group('effectivePollIntervalMs', () {
    test('respects sv_max_queries_sec and sv_max_queries_sec_global safely', () {
      expect(effectivePollIntervalMs(const {}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '3'}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '2'}, 1000), 1500);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '1'}, 1000), 3000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '0.5'}, 1000), 6000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '10'}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'SV_MAX_QUERIES_SEC': '1.5'}, 1000), 2000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '1'}, 5000), 5000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '0'}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '-2'}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': 'bad'}, 1000), 1000);
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec_global': '2'}, 1000), 3000);
      expect(
        effectivePollIntervalMs(const {'sv_max_queries_sec': '3', 'sv_max_queries_sec_global': '60'}, 1000),
        1000,
      );
      expect(effectivePollIntervalMs(const {'sv_max_queries_sec': '0.001'}, 1000), 60000);
    });
  });
}
