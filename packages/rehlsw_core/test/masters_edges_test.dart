// Master reader edges the goldens left open (mutation checks: these mutations survived).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> _ep(String ip, int port) => [...ip.split('.').map(int.parse), port >> 8, port & 255];

void main() {
  test('03 rule 7: only 0.0.0.0:0 ends a Valve page; 0.0.0.0 with a port is an entry and the page goes on', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('127.0.0.1', 27010).onPrefix(const [0x31, 0xFF], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, ..._ep('1.1.1.1', 27015), ..._ep('0.0.0.0', 27015), ..._ep('2.2.2.2', 27015)]
    ]);
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    late List<Endpoint> got;
    await clock.run(() async => got = await valveList(env, '127.0.0.1', 27010, r'\gamedir\cstrike'), limitMs: 60000);
    expect(got.map((e) => '$e'), containsAll(['1.1.1.1:27015', '2.2.2.2:27015']));
  });

  test('03 rule 13a: a hex entry with port 0 is no server', () {
    final res = <Endpoint>[];
    final p = [0xFF, 0xFF, 0xFF, 0xFF, ...'getserversResponse '.codeUnits, ...r'\010203040000\6de43d836d38\EOT'.codeUnits];
    dpmasterTake(p, res);
    expect(res.map((e) => '$e'), ['109.228.61.131:27960']);
  });

  test('03 rule 7: a community entry on 27010 only is not asked with an appid filter; its gamedir port otherwise', () {
    expect(valvePortFor('hl1master.example/27010', r'\appid\10'), isNull);
    expect(valvePortFor('hl1master.example/27010', r'\gamedir\cstrike'), 27010);
    expect(valvePortFor('hl1master.example/27011+27012', r'\appid\10'), 27012);
    expect(valvePortFor('hl1master.example', r'\gamedir\cstrike'), 27011);
  });

  test('03 rule 7: the HTTPS list of a big gamedir page keeps only real ports', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('127.0.0.1', 27010).onPrefix(const [0x31, 0xFF], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, for (var i = 0; i < 200; i++) ..._ep('10.1.${i ~/ 250}.${i % 250 + 1}', 27015)]
    ]);
    net.webAll = (url, h) => HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode([
          {'address': '3.3.3.3:0'},
          {'address': '4.4.4.4:27015'},
          {'address': '5.5.5.5:70000'},
        ]))));
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    late List<Endpoint> got;
    await clock.run(() async => got = await valveList(env, '127.0.0.1', 27010, r'\gamedir\cstrike'), limitMs: 60000);
    final s = got.map((e) => '$e').toSet();
    expect(s, contains('4.4.4.4:27015'));
    expect(s.where((x) => x.startsWith('3.3.3.3') || x.startsWith('5.5.5.5')), isEmpty);
  });
}
