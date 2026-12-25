// 03 rules 27g and 37a: the CryMP list (Crysis) and the TribesNext list (Tribes 2). Real answers recorded.
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final crymp = File('test/fixtures/masters/crymp-servers.json').readAsBytesSync();
  final t2 = File('test/fixtures/masters/tribesnext-list.txt').readAsBytesSync();

  test('CryMP: 14 Crysis servers, unqueried rows', () {
    final rows = parseCrymp(String.fromCharCodes(crymp), 'Crysis');
    expect(rows.length, 14);
    final r = rows[1];
    expect('${r.host}:${r.port} ${r.name} | ${r.map} ${r.players}/${r.max} ${r.password} ${r.version}',
        '94.16.110.182:64089 Fun and jump (ranked) | Steel Mill 0/32 false 6156');
  });

  test('CryMP: bounded and strict (no list, private address, wrong types)', () {
    expect(parseCrymp('{"a":1}', 'Crysis'), isEmpty);
    expect(parseCrymp('[{"ip":"10.0.0.1","port":64087},{"ip":"1.2.3.4","port":"64087"},{"ip":"1.2.3.4","port":70000}]', 'Crysis'), isEmpty);
    expect(parseCrymp('[${List.filled(2100, '{"ip":"1.2.3.4","port":64087}').join(',')}]', 'Crysis').length, crympEntries);
  });

  test('Crysis lists through crymp', () async {
    expect(cat.byKey('crysis')!.onlineSource, 'crymp');
    final clock = FakeClock();
    final net = FakeNetwork(clock)..web[crympUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(crymp));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env).list(cat.byKey('crysis')!));
    expect(r.rows.length, 14);
    expect(r.rows.every((f) => f.game == 'Crysis'), isTrue);
  });

  test('TribesNext: one ip:port a line, public IPv4 only, bounded', () {
    final eps = parseTribesNext(String.fromCharCodes(t2));
    expect(eps.length, 24);
    expect('${eps.first}', '108.61.242.226:28000');
    expect(parseTribesNext('10.0.0.1:28000\n1.2.3.4:0\n1.2.3.4\nx:1\n5.6.7.8:28001\r\n'), [const Endpoint('5.6.7.8', 28001)]);
    expect(parseTribesNext(List.filled(3000, '5.6.7.8:28000').join('\n')).length, tribesNextLines);
  });

  test('Tribes 2 lists through t2m: the listed servers are asked', () async {
    expect(cat.byKey('tribes2')!.onlineSource, 't2m:master.tribesnext.com');
    final clock = FakeClock();
    final net = FakeNetwork(clock)..web['https://master.tribesnext.com/list'] = (_, _) => HttpAnswer(200, Uint8List.fromList(t2));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env).list(cat.byKey('tribes2')!));
    expect(r.rows, isEmpty);
    expect(r.note, 'The list named servers but none answered.');
    expect(net.sentTo.toSet().length, 24);
  });

  // 02 rule 57a: a real Tribes 2 answer pair (golden real-tribes2): the list row has players, max and map
  test('Tribes 2 list probe asks info and status', () async {
    final dir = '../../tests/golden/02-queries/real-tribes2';
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('198.51.100.50', 28000)
      ..on([0x0E, 0x02, 0x01, 0x02, 0x03, 0x04], [File('$dir/answer0.bin').readAsBytesSync()])
      ..on([0x12, 0x02, 0x01, 0x02, 0x03, 0x04], [File('$dir/answer1.bin').readAsBytesSync()]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rows = await clock.run(() => probeList(Queries(env), cat.byKey('tribes2')!, [const Endpoint('198.51.100.50', 28000)]));
    expect([for (final f in rows) '${f.players}/${f.max} ${f.map} ${f.mode}'], ['1/30 DMP_Cinerarium CTF']);
  });
}
