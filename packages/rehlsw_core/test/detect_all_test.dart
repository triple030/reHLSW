/// 02 rule 80a, 08 G53: Add a game asks one typed address with the detection's one pass and keeps every readable answer,
/// one per family, each with its family; nothing goes to any other address and the packets stay those of rule 78.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show a2sInfoRequest;
import 'package:rehlsw_core/src/query/q3.dart' show q3GetStatus;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> q3Status(String vars) => [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('statusResponse\n$vars\n0 50 "player"\n')];

void main() {
  final cat = shippedCatalog();
  const ip = '203.0.113.20';

  Future<(List<(ServerRecord, String)>, CountingNetwork)> ask(void Function(FakeNetwork n) setup, int port) async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    setup(fake);
    final net = CountingNetwork(fake, clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final got = await clock.run(() => Detector(Queries(env)).detectAll(ip, port));
    return (got, net);
  }

  test('02 rule 80a: an unknown Quake 3 engine game on a port of its own is found as q3', () async {
    final (got, net) = await ask(
      (n) => n.udpServer(ip, 29070).onPrefix(q3GetStatus, [q3Status(r'\sv_hostname\Hut Server\mapname\hut1\sv_maxclients\16\gamename\hutfab\protocol\71')]),
      29070,
    );
    expect(got.length, 1);
    expect(got.single.$2, 'q3');
    expect(got.single.$1.name, 'Hut Server');
    expect(got.single.$1.map, 'hut1');
    expect(cat.byName(got.single.$1.game), isNull, reason: 'no game of the catalog claims it');
    expect({for (final p in net.sent) p.to.host}, {ip}, reason: 'only the typed address');
    expect(net.sent.length, lessThanOrEqualTo(40), reason: 'the packets of one detection pass (rule 78)');
  });

  test('02 rule 80a: two families answer, both are kept with their family', () async {
    final a2s = File('../../tests/golden/02-queries/a2s-info-cs16/answer.bin').readAsBytesSync();
    final (got, net) = await ask(
      (n) => n.udpServer(ip, 27015)
        ..onPrefix(a2sInfoRequest, [a2s])
        ..onPrefix(q3GetStatus, [q3Status(r'\sv_hostname\Twin\mapname\x\sv_maxclients\8')]),
      27015,
    );
    expect([for (final g in got) g.$2]..sort(), ['goldsrc', 'q3']);
    final gold = got.firstWhere((g) => g.$2 == 'goldsrc').$1;
    expect(cat.byName(gold.game), isNotNull, reason: 'a known game claims the A2S answer');
    expect({for (final p in net.sent) p.to.host}, {ip});
  });

  test('02 rule 80a: a silent address gives nothing after the one pass; packets bounded, one address', () async {
    final (got, net) = await ask((_) {}, 27500);
    expect(got, isEmpty);
    expect({for (final p in net.sent) p.to.host}, {ip});
    expect(net.sent.length, lessThanOrEqualTo(40));
    expect(net.sent.length, greaterThan(5), reason: 'every family was asked');
  });

  test('02 rule 80: detect keeps the first readable answer only', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    fake.udpServer(ip, 29070).onPrefix(q3GetStatus, [q3Status(r'\sv_hostname\Hut Server\mapname\hut1\sv_maxclients\16')]);
    final f = await clock.run(() => Detector(Queries(QueryEnv(catalog: cat, net: fake, clock: clock))).detect(ip, 29070));
    expect(f?.name, 'Hut Server');
  });
}
