import 'dart:convert';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const List<int> _ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> _l1(String s) => latin1.encode(s);

void _dpm(FakeNetwork net, String host, List<Endpoint> eps) {
  final out = <int>[..._ff4, ..._l1('getserversResponse')];
  for (final e in eps) {
    final b = e.host.split('.').map(int.parse).toList();
    out.addAll([0x5C, b[0], b[1], b[2], b[3], e.port >> 8, e.port & 0xFF]);
  }
  out.addAll([0x5C, 0x45, 0x4F, 0x54, 0, 0, 0]);
  net.udpServer(host, 27950)
    ..silence()
    ..onPrefix([..._ff4, ..._l1('getservers')], [out]);
}

void _q3(FakeNetwork net, String host, int port, {String name = 'Red Rail'}) {
  net.udpServer(host, port)
    ..silence()
    ..onPrefix([..._ff4, ..._l1('getstatus')], [
      [..._ff4, ..._l1('statusResponse\n\\sv_hostname\\$name\\mapname\\q3dm6\\sv_maxclients\\16\\protocol\\68\n')],
    ])
    ..onPrefix([..._ff4, ..._l1('getinfo')], [
      [..._ff4, ..._l1('infoResponse\n\\hostname\\$name\\mapname\\q3dm6\\clients\\0\\sv_maxclients\\16\\protocol\\68')],
    ]);
}

void main() {
  final catalog = Catalog.build(DirCatalogFiles('../../data'));

  test('InternetLists.clearMasters evicts cached master lists even within 60s', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    final wire = CountingNetwork(fake, clock);
    final env = QueryEnv(catalog: catalog, net: wire, clock: clock);
    const master = Endpoint('198.51.100.1', 27950);
    const srvA = Endpoint('9.9.9.10', 27960);
    const srvB = Endpoint('9.9.9.11', 27960);
    fake.names['master.example.org'] = master.host;
    _dpm(fake, master.host, [srvA]);
    _q3(fake, srvA.host, srvA.port, name: 'Old Server');
    final d = catalog.byName('Quake 3 Arena')!.copyWith(onlineSource: 'dp:master.example.org/27950/68');
    final lists = InternetLists(env);

    final first = await clock.run(() => lists.list(d));
    expect(first.rows.map((r) => r.name), ['Old Server']);
    expect(wire.to(master).length, 1);

    // Master list changes 10 seconds later; clearMasters forces a fresh fetch.
    await clock.run(() => clock.delay(10000));
    _dpm(fake, master.host, [srvB]);
    _q3(fake, srvB.host, srvB.port, name: 'Fresh Server');
    lists.clearMasters();
    final second = await clock.run(() => lists.list(d));
    expect(wire.to(master).length, 2);
    expect(second.rows.map((r) => r.name), ['Fresh Server']);
  });

  test('probeList stops promptly when cancelled is set during a bulk pass', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    final wire = CountingNetwork(fake, clock);
    final env = QueryEnv(catalog: catalog, net: wire, clock: clock);
    final d = catalog.byName('Quake 3 Arena')!;
    final eps = [for (var i = 0; i < 80; i++) Endpoint('198.51.100.20', 27960 + i)];
    for (final e in eps.take(10)) {
      _q3(fake, e.host, e.port, name: 'Srv ${e.port}');
    }
    var stop = false;
    var received = 0;
    final rows = await clock.run(
      () => probeList(
        Queries(env),
        d,
        eps,
        found: (_) {
          received++;
          if (received >= 4) {
            stop = true;
          }
        },
        cancelled: () => stop,
      ),
    );
    expect(stop, isTrue);
    expect(rows.length, greaterThanOrEqualTo(4));
    expect(wire.sent.length, lessThan(eps.length));
  });

  test('InternetLists.list skips follow-ups when cancelled', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    final wire = CountingNetwork(fake, clock);
    final env = QueryEnv(catalog: catalog, net: wire, clock: clock);
    const master = Endpoint('198.51.100.1', 27950);
    const srv = Endpoint('198.51.100.10', 27960);
    fake.names['master.example.org'] = master.host;
    _dpm(fake, master.host, [srv]);
    _q3(fake, srv.host, srv.port);
    final d = catalog.byName('Quake 3 Arena')!.copyWith(onlineSource: 'dp:master.example.org/27950/68');
    final res = await clock.run(() => InternetLists(env).list(d, cancelled: () => true));
    expect(res.later, isNull);
    expect(res.rows, isEmpty);
  });
}
