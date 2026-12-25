// No network at all. Every lookup, socket and HTTP call fails, once as the Network contract
// says (null) and once by throwing as dart:io does without an adapter (SocketException). The Internet list of every game
// with a source and a probe of a server end on the fake clock with a result: no exception, no endless wait.
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

/// Every call answers "nothing" ([throws]: or throws as dart:io does with no adapter).
class _Down implements Network {
  _Down({required this.throws});
  final bool throws;
  int calls = 0;

  Future<T?> _no<T>() async {
    calls++;
    if (throws) {
      throw const SocketException('Network is unreachable', osError: OSError('Network is unreachable', 10051));
    }
    return null;
  }

  @override
  Future<String?> resolve(String host, int timeoutMs) => _no();
  @override
  Future<UdpLink?> udp(String host, int port) => _no();
  @override
  Future<BulkUdp?> bulkUdp() => _no();
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => _no();
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) => _no();
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) => _no();
}

void main() {
  for (final throws in const [false, true]) {
    test('no network (${throws ? 'calls throw' : 'calls give null'}): every game with a source lists nothing and ends', () async {
      final r = Rig();
      final down = _Down(throws: throws);
      final env = QueryEnv(catalog: Rig.catalog, net: down, clock: r.clock);
      final failures = <String>[];
      var games = 0;
      for (final d in Rig.catalog.games.where((g) => g.onlineSource.isNotEmpty)) {
        games++;
        try {
          final res = await r.clock.run(() => internetList(env, d));
          if (res.rows.isNotEmpty) {
            failures.add('${d.name}: rows without a network');
          }
        } on Object catch (e) {
          failures.add('${d.name}: threw $e');
        }
      }
      expect(games, greaterThan(50));
      expect(down.calls, greaterThan(0));
      expect(failures, isEmpty, reason: failures.take(20).join('\n'));
    });

    // the probe keeps the contract of Network (null on failure, as IoNetwork does); a throwing network is checked for lists only
    if (throws) {
      continue;
    }
    test('no network (calls give null): a server probe gives no answer and ends', () async {
      final r = Rig();
      final env = QueryEnv(catalog: Rig.catalog, net: _Down(throws: throws), clock: r.clock);
      final q = Queries(env);
      for (final name in const ['Quake 3 Arena', 'Unreal Tournament', 'Counter-Strike 2', 'Half-Life (WON)', 'Battlefield 1942']) {
        final d = Rig.catalog.byName(name);
        if (d == null) {
          continue;
        }
        Object? err;
        try {
          expect(await r.clock.run(() => q.probe(d, const Endpoint('203.0.113.5', 27960))), isNull);
        } on Object catch (e) {
          err = e;
        }
        expect(err, isNull, reason: name);
      }
    });
  }

  test('the real dart:io network on closed loopback ports and a name that does not exist: null, never an exception', () async {
    final clock = SystemClock();
    final net = IoNetwork(clock);
    expect(await net.resolve('no-such-host.invalid', 3000), isNull);
    expect(await net.tcp('127.0.0.1', 1, 2000), isNull);
    expect(await net.getUrl('https://127.0.0.1:1/', maxBytes: 1000, timeoutMs: 2000), isNull);
    expect(await net.httpGet('127.0.0.1', 1, '/', maxBytes: 1000, timeoutMs: 2000), isNull);
    final u = await net.udp('127.0.0.1', 9);
    expect(u, isNotNull);
    await u!.send(const [0xFF, 0xFF, 0xFF, 0xFF, 0x67]);
    expect(await u.receive(500), isNull);
    u.close();
  });
}
