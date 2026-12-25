/// FiveM list row parsing (02 fivem).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  test('02 fivem the info counter iv of dynamic.json is no server version in the list row', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final d = cat.byKey('fivem')!;
    net.web['http://198.51.100.80:30120/dynamic.json'] = (_, _) => HttpAnswer(
        200, Uint8List.fromList(utf8.encode(jsonEncode({'hostname': 'x', 'clients': 3, 'sv_maxclients': '48', 'iv': '1721399483'}))));
    final f = await clock.run(() => Queries(env).probe(d, const Endpoint('198.51.100.80', 30120)));
    expect(f, isNotNull);
    expect(f!.players, 3);
    expect(f.version, isEmpty);
  });
}
