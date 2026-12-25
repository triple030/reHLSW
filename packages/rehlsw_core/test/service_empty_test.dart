/// Direct empty master answers: 0 from the master, not No answer; a silent one reads No answer.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final q3 = cat.byKey('quake3')!;
  final at = DateTime.utc(2026, 12, 2);

  test('a master asked directly that answers no servers reads 0 from the master, not No answer; a silent one No answer', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.names['master.ioquake3.org'] = '198.51.100.10';
    net.names['dpmaster.deathmask.net'] = '198.51.100.11';
    final empty = [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getserversResponse\EOT'), 0, 0, 0];
    for (final p in dpmasterProtocols) {
      net.udpServer('198.51.100.10', 27950).on([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers $p empty full\n')], [empty]);
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env, wallNow: () => at).list(q3), limitMs: 3600000);
    final by = {for (final s in r.sources) s.name: (s.count, s.provider)};
    expect(by['master.ioquake3.org'], (0, 'direct'));
    expect(by['dpmaster.deathmask.net'], (0, 'no answer'));
  });
}
