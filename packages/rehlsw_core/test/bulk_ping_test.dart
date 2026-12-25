// 02 rule 9a a list pass reads answers between its sends. Measured on 385 live ET servers: without it
// the answers waited behind the burst of sends and their pings read 42 ms against 25 ms of a single probe.
import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

class _Bulk implements BulkUdp {
  final ItemQueue<(Uint8List, Endpoint)> q = ItemQueue(SystemClock(), max: 10000);
  int sends = 0, turns = 0, maxLag = 0;
  @override
  Future<void> send(List<int> b, Endpoint to) async {
    final lag = sends - turns;
    if (lag > maxLag) maxLag = lag;
    sends++;
    Timer.run(() {
      turns++;
      q.add((Uint8List.fromList('\xff\xff\xff\xffstatusResponse\n\\sv_hostname\\x\\mapname\\m\\sv_maxclients\\8\n'.codeUnits), to));
    });
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => q.take(timeoutMs);
  @override
  void close() => q.close();
}

class _Net implements Network {
  final _Bulk bulk = _Bulk();
  @override
  Future<BulkUdp?> bulkUdp() async => bulk;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('the list pass lets answers in between its sends', () async {
    final net = _Net();
    final clock = SystemClock();
    final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
    final d = Rig.catalog.byName('Quake 3 Arena')!;
    final eps = [for (var i = 0; i < 90; i++) Endpoint('203.0.113.${i + 1}', 27960)];
    final r = await bulkProbe(env, Queries(env).families.of(d)!, d, eps);
    expect(r.found.length, 90);
    expect(net.bulk.sends, 90);
    expect(net.bulk.maxLag, lessThanOrEqualTo(16));
  });
}
