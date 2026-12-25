import 'dart:io';

import 'package:rehlsw_core/src/lan/lan_net_io.dart' show icmpStatusSuccess, winIcmpProbeSync;
import 'package:rehlsw_core/src/net/traceroute.dart';
import 'package:test/test.dart';

class _FakeTraceProber implements TraceProber {
  _FakeTraceProber({
    required this.resolvedIp,
    required this.initialHops,
    Map<int, List<TraceProbeResult>>? hopResponses,
    this.supportsPerHop = true,
  }) : _hopResponses = hopResponses ?? {};

  final String? resolvedIp;
  final List<TraceProbeResult> initialHops;
  final Map<int, List<TraceProbeResult>> _hopResponses;
  final bool supportsPerHop;
  final Map<int, int> _hopCalls = {};
  int discoverCalls = 0;

  @override
  bool get supportsPerHopRouteCheck => supportsPerHop;

  @override
  Future<String?> resolveHost(String host) async => resolvedIp;

  @override
  Future<List<TraceProbeResult>> discoverRoute(
    String targetIp, {
    required int maxHops,
    required int timeoutMs,
  }) async {
    discoverCalls++;
    return trimDiscoveredRoute(initialHops, targetIp);
  }

  @override
  Future<TraceProbeResult> probeHop(
    String targetIp,
    int ttl,
    String? expectedHopIp, {
    required int timeoutMs,
  }) async {
    final idx = _hopCalls[ttl] ?? 0;
    _hopCalls[ttl] = idx + 1;
    final list = _hopResponses[ttl];
    if (list == null || list.isEmpty) {
      return TraceProbeResult(ttl: ttl, ip: expectedHopIp, rttMs: 10, reachedTarget: expectedHopIp == targetIp);
    }
    return idx < list.length ? list[idx] : list.last;
  }
}

void main() {
  group('HopRingBuffer', () {
    test('computes min, max, avg, last, and lossPercent accurately', () {
      final buf = HopRingBuffer(capacity: 120);
      expect(buf.isEmpty, isTrue);
      expect(buf.lossPercent, 0.0);
      expect(buf.avg, isNull);

      buf
        ..add(10)
        ..add(20)
        ..add(null)
        ..add(30);

      expect(buf.length, 4);
      expect(buf.receivedCount, 3);
      expect(buf.lostCount, 1);
      expect(buf.lossPercent, 25.0);
      expect(buf.min, 10);
      expect(buf.max, 30);
      expect(buf.avg, 20.0);
      expect(buf.last, 30);
      expect(buf.toList(), [10, 20, null, 30]);
    });

    test('caps stored samples at capacity (120) keeping newest entries', () {
      final buf = HopRingBuffer(capacity: 120);
      for (var i = 1; i <= 150; i++) {
        buf.add(i);
      }
      expect(buf.length, 120);
      expect(buf.min, 31);
      expect(buf.max, 150);
      expect(buf.last, 150);
      expect(buf.toList().first, 31);
      expect(buf.toList().last, 150);
    });

    test('handles 100% packet loss cleanly', () {
      final buf = HopRingBuffer(capacity: 10);
      buf
        ..add(null)
        ..add(null);
      expect(buf.receivedCount, 0);
      expect(buf.lostCount, 2);
      expect(buf.lossPercent, 100.0);
      expect(buf.min, isNull);
      expect(buf.max, isNull);
      expect(buf.avg, isNull);
    });
  });

  group('route trimming and change detection', () {
    test('trimDiscoveredRoute stops at target IP and preserves intermediate silent hops', () {
      const target = '1.1.1.1';
      final raw = [
        const TraceProbeResult(ttl: 4, ip: '1.1.1.1', rttMs: 12, reachedTarget: true),
        const TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 1),
        const TraceProbeResult(ttl: 2),
        const TraceProbeResult(ttl: 3, ip: '10.0.0.1', rttMs: 7),
        const TraceProbeResult(ttl: 5, ip: '1.1.1.1', rttMs: 13, reachedTarget: true),
        const TraceProbeResult(ttl: 6),
      ];
      final trimmed = trimDiscoveredRoute(raw, target);
      expect(trimmed.length, 4);
      expect([for (final h in trimmed) h.ttl], [1, 2, 3, 4]);
      expect(trimmed[1].ip, isNull);
      expect(trimmed[3].reachedTarget, isTrue);
    });

    test('trimDiscoveredRoute removes trailing timeouts when target is unreachable', () {
      final raw = [
        const TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 1),
        const TraceProbeResult(ttl: 2, ip: '10.0.0.1', rttMs: 5),
        const TraceProbeResult(ttl: 3),
        const TraceProbeResult(ttl: 4),
      ];
      final trimmed = trimDiscoveredRoute(raw, '203.0.113.10');
      expect(trimmed.length, 2);
      expect(trimmed.last.ip, '10.0.0.1');
    });

    test('hasRouteChanged ignores transient nulls and detects IP or length changes', () {
      const initial = ['192.168.1.1', '10.0.0.1', '1.1.1.1'];
      expect(hasRouteChanged(initial, ['192.168.1.1', '10.0.0.1', '1.1.1.1']), isFalse);
      expect(hasRouteChanged(initial, ['192.168.1.1', null, '1.1.1.1']), isFalse);
      expect(hasRouteChanged(initial, ['192.168.1.1', '10.0.0.2', '1.1.1.1']), isTrue);
      expect(hasRouteChanged(initial, ['192.168.1.1', '1.1.1.1']), isTrue);
    });
  });

  group('Unix command parsers', () {
    test('parseTracepathOutput parses hops, no reply, localhost, and reached target', () {
      const sample = '''
 1?: [LOCALHOST]                        0.024ms pmtu 1500
 1:  192.168.1.1                        0.412ms
 2:  no reply
 3:  10.20.30.40                        8.600ms asymm  4
 4:  1.1.1.1                           14.512ms reached
     Resume: pmtu 1500 hops 4 back 4
''';
      final hops = parseTracepathOutput(sample, targetIp: '1.1.1.1');
      expect(hops.length, 4);
      expect(hops[0].ip, '192.168.1.1');
      expect(hops[0].rttMs, 0);
      expect(hops[1].ip, isNull);
      expect(hops[2].ip, '10.20.30.40');
      expect(hops[2].rttMs, 9);
      expect(hops[3].ip, '1.1.1.1');
      expect(hops[3].rttMs, 15);
      expect(hops[3].reachedTarget, isTrue);
    });

    test('parseTracerouteOutput parses numeric traceroute output', () {
      const sample = '''
traceroute to 8.8.8.8 (8.8.8.8), 30 hops max, 60 byte packets
 1  192.168.0.1  0.612 ms  0.580 ms  0.540 ms
 2  * * *
 3  172.16.0.1  9.420 ms  *  9.510 ms
 4  8.8.8.8  18.210 ms  18.100 ms  18.300 ms
''';
      final hops = parseTracerouteOutput(sample, targetIp: '8.8.8.8');
      expect(hops.length, 4);
      expect(hops[0].ip, '192.168.0.1');
      expect(hops[0].rttMs, 1);
      expect(hops[1].ip, isNull);
      expect(hops[2].ip, '172.16.0.1');
      expect(hops[2].rttMs, 9);
      expect(hops[3].ip, '8.8.8.8');
      expect(hops[3].rttMs, 18);
      expect(hops[3].reachedTarget, isTrue);
    });

    test('parsePingRttMs supports Linux, macOS, and Windows (EN/DE) ping outputs', () {
      expect(parsePingRttMs('64 bytes from 1.1.1.1: icmp_seq=1 ttl=57 time=14.6 ms'), 15);
      expect(parsePingRttMs('64 bytes from 192.168.1.1: icmp_seq=1 ttl=64 time=0.312 ms'), 0);
      expect(parsePingRttMs('Reply from 127.0.0.1: bytes=32 time<1ms TTL=128'), 0);
      expect(parsePingRttMs('Antwort von 1.1.1.1: Bytes=32 Zeit=12ms TTL=57'), 12);
      expect(parsePingRttMs('Antwort von 127.0.0.1: Bytes=32 Zeit<1ms TTL=128'), 0);
      expect(parsePingRttMs('Request timed out.'), isNull);
    });
  });

  group('TracerouteSession', () {
    test('discovers hops, pings continuously, caches reverse DNS, and detects route change', () async {
      var dnsLookups = 0;
      final prober = _FakeTraceProber(
        resolvedIp: '1.1.1.1',
        initialHops: const [
          TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 1),
          TraceProbeResult(ttl: 2, ip: '10.0.0.1', rttMs: 8),
          TraceProbeResult(ttl: 3, ip: '1.1.1.1', rttMs: 15, reachedTarget: true),
        ],
        hopResponses: {
          1: const [
            TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 2),
            TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 3),
          ],
          2: const [
            TraceProbeResult(ttl: 2), // transient timeout
            TraceProbeResult(ttl: 2, ip: '10.0.0.2', rttMs: 12), // route changed
          ],
          3: const [
            TraceProbeResult(ttl: 3, ip: '1.1.1.1', rttMs: 16, reachedTarget: true),
            TraceProbeResult(ttl: 3, ip: '1.1.1.1', rttMs: 19, reachedTarget: true),
          ],
        },
      );

      final session = TracerouteSession(
        'one.one.one.one',
        prober: prober,
        reverseDns: (ip) async {
          dnsLookups++;
          return switch (ip) {
            '192.168.1.1' => 'router.lan',
            '1.1.1.1' => 'one.one.one.one',
            _ => null,
          };
        },
      );

      final snapshots = <TraceSnapshot>[];
      final sub = session.updates.listen(snapshots.add);

      final d = await session.discover();
      expect(d.discovered, isTrue);
      expect(d.reached, isTrue);
      expect(d.routeChanged, isFalse);
      expect(d.hops.length, 3);
      expect(d.initialRoute, ['192.168.1.1', '10.0.0.1', '1.1.1.1']);

      // Allow async reverse DNS microtasks to settle.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.snapshot.hops[0].hostname, 'router.lan');
      expect(session.snapshot.hops[2].hostname, 'one.one.one.one');
      expect(dnsLookups, 3);

      // Round 2: hop 2 times out (loss, not a route change).
      final r2 = await session.pingOnce();
      expect(r2.routeChanged, isFalse);
      expect(r2.hops[1].lossPercent, 50.0);
      expect(r2.hops[1].samples, [8, null]);
      expect(r2.hops[0].minPingMs, 1);
      expect(r2.hops[0].maxPingMs, 2);
      expect(dnsLookups, 3); // Cached, no duplicate DNS lookups.

      // Round 3: hop 2 changes IP to 10.0.0.2 -> routeChanged becomes true.
      final r3 = await session.pingOnce();
      expect(r3.routeChanged, isTrue);
      expect(r3.hops[1].ip, '10.0.0.2');
      expect(r3.hops[2].samples, [15, 16, 19]);
      expect(r3.toJson()['routeChanged'], isTrue);

      await sub.cancel();
      await session.close();
      expect(snapshots.isNotEmpty, isTrue);
    });

    test('handles unresolvable host gracefully', () async {
      final prober = _FakeTraceProber(resolvedIp: null, initialHops: const []);
      final session = TracerouteSession('invalid.example', prober: prober, resolveHostnames: false);
      final snap = await session.discover();
      expect(snap.discovered, isTrue);
      expect(snap.targetIp, isNull);
      expect(snap.hops, isEmpty);
      expect(snap.reached, isFalse);
      await session.close();
    });

    test('triggers periodic route re-discovery on Unix-style probers without per-hop TTL', () async {
      final prober = _FakeTraceProber(
        resolvedIp: '1.1.1.1',
        supportsPerHop: false,
        initialHops: const [
          TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 1),
          TraceProbeResult(ttl: 2, ip: '1.1.1.1', rttMs: 12, reachedTarget: true),
        ],
      );
      final session = TracerouteSession(
        '1.1.1.1',
        prober: prober,
        resolveHostnames: false,
        redetectEveryRounds: 2,
      );
      await session.discover();
      expect(prober.discoverCalls, 1);
      await session.pingOnce();
      expect(prober.discoverCalls, 2);
      await session.close();
    });

    test('extractTraceHost and TracerouteSession handle IPv6 literals cleanly with a clear error', () async {
      expect(extractTraceHost('[2001:db8::1]:27015'), '2001:db8::1');
      expect(extractTraceHost('2001:db8::1'), '2001:db8::1');
      expect(extractTraceHost('1.2.3.4:27015'), '1.2.3.4');
      expect(isIPv6Literal('[2001:db8::1]:27015'), isTrue);
      expect(isIPv6Literal('1.2.3.4:27015'), isFalse);

      final session = TracerouteSession('[2001:db8::1]:27015', resolveHostnames: false);
      final snap = await session.discover();
      expect(snap.discovered, isTrue);
      expect(snap.targetIp, isNull);
      expect(snap.error, contains('IPv6'));
      expect(snap.toJson()['error'], contains('IPv6'));
      await session.close();
    });

    test('waitForReverseDns populates hostnames before session close', () async {
      final prober = _FakeTraceProber(
        resolvedIp: '1.1.1.1',
        initialHops: const [
          TraceProbeResult(ttl: 1, ip: '1.1.1.1', rttMs: 10, reachedTarget: true),
        ],
      );
      final session = TracerouteSession(
        '1.1.1.1',
        prober: prober,
        reverseDns: (ip) async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          return 'one.one.one.one';
        },
      );
      await session.discover();
      await session.waitForReverseDns(timeout: const Duration(seconds: 1));
      expect(session.snapshot.hops.single.hostname, 'one.one.one.one');
      await session.close();
    });
  });

  if (Platform.isWindows) {
    test('Windows FFI winIcmpProbeSync reaches 127.0.0.1 with TTL=1 without admin rights', () {
      final res = winIcmpProbeSync('127.0.0.1', ttl: 1, timeoutMs: 1000);
      expect(res.status, icmpStatusSuccess);
      expect(res.reachedTarget, isTrue);
      expect(res.responderIp, '127.0.0.1');
      expect(res.rttMs, isNotNull);
    });
  }
}
