/// Web API rows of a client with its own key keep only public addresses, as the backend's rows (03 rules 10, 72): a client with
/// the key and a client with the backend's file see the same servers (TF2: 242 of 2119 rows at 169.254.x.x).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  test('own key: link-local, private and documentation rows of the Web API are left out', () async {
    final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
    final tf2 = cat.byKey('teamfortress2')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    Map<String, Object> row(String addr, int gp) =>
        {'addr': addr, 'gameport': gp, 'name': 'S $addr', 'map': 'ctf_2fort', 'gamedir': 'tf', 'appid': 440, 'players': 1, 'max_players': 24};
    net.webAll = (url, _) => url.startsWith(steamApiUrl)
        ? HttpAnswer(
            200,
            Uint8List.fromList(utf8.encode(jsonEncode({
              'response': {
                'servers': [
                  row('8.8.4.1:27015', 27015),
                  row('169.254.10.20:27015', 27015),
                  row('10.0.0.5:27015', 27015),
                  row('192.0.2.7:27015', 27015),
                  row('8.8.4.2:27016', 0),
                ],
              },
            }))))
        : null;
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env, steamKey: '0123456789abcdef0123456789abcdef', steam: SteamApi(env)).list(tf2), limitMs: 3600000);
    expect([for (final f in r.rows) '${f.host}:${f.port}']..sort(), ['8.8.4.1:27015', '8.8.4.2:27016']);
    expect(r.sources.firstWhere((s) => s.name == 'Steam').count, 2);
  });
}
