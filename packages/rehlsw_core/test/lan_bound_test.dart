import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

/// One LAN computer that answers from thousands of source ports: every answer is queued at once.
class _FloodUdp implements BulkUdp {
  _FloodUdp(this.clock, this.queue);
  final FakeClock clock;
  final List<(Uint8List, Endpoint)> queue;

  @override
  Future<void> send(List<int> data, Endpoint to) async {}

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (queue.isNotEmpty) return queue.removeAt(0);
    await clock.delay(timeoutMs);
    return null;
  }

  @override
  void close() {}
}

class _Lan implements LanSearchNet {
  _Lan(this.udp);
  final BulkUdp udp;
  @override
  List<(String, String)> networks() => const [('192.168.1.50', '255.255.255.0')];
  @override
  Future<bool> ping(String ip, int timeoutMs) async => false;
  @override
  Future<BulkUdp?> broadcastUdp() async => udp;
}

class _CountingKnown extends LanKnown {
  int remembered = 0;
  @override
  void rememberServers(Iterable<(String, String, int)> found) {
    remembered = found.length;
    super.rememberServers(found);
  }
}

Uint8List _status(int i) => Uint8List.fromList([
      0xFF, 0xFF, 0xFF, 0xFF,
      ...'statusResponse\n\\sv_hostname\\Flood $i\\sv_maxclients\\16\\version\\ioq3 1.36\\protocol\\68\\g_gametype\\0\\mapname\\q3dm17\n'
          .codeUnits,
    ]);

void main() {
  test('16 X90c answers of one LAN computer are kept up to the rows bound of one computer', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final env = QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock);
    const n = 3000;
    final udp = _FloodUdp(clock, [for (var i = 0; i < n; i++) (_status(i), Endpoint('192.168.1.60', 30000 + i))]);
    final known = _CountingKnown();
    final rows = await clock.run(() => LanSearch(env, _Lan(udp), known: known, listenMs: 50).search([cat.byKey('quake3')!]));
    expect(udp.queue, isEmpty);
    expect(rows.length, LanRows.maxPerHost);
    expect(known.remembered, lessThanOrEqualTo(LanRows.maxPerHost));
  });
}
