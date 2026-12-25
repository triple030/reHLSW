// 02 rules 61a to 61c and 03 rule 37b: AssaultCube, Red Eclipse and Teeworlds (0.6) answers, the DDNet list.
// Fixtures: real answers (4 byte length, then the packet); Teeworlds client names replaced.
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

List<Uint8List> packets(String path) {
  final b = File(path).readAsBytesSync();
  final out = <Uint8List>[];
  for (var o = 0; o + 4 <= b.length;) {
    final n = (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
    out.add(Uint8List.sublistView(b, o + 4, o + 4 + n));
    o += 4 + n;
  }
  return out;
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final fams = Families();
  ServerRecord? parse(String family, String game, Uint8List p, Endpoint from) => fams.byName(family)!.parse(cat.byKey(game)!, p, from, 5);

  test('AssaultCube: protocol, mode, map, description without colour codes, max, password bit', () {
    final pk = packets('test/fixtures/queries/assaultcube-info.bin');
    expect(pk.length, 4);
    final f = parse('acube', 'assaultcube', pk[0], const Endpoint('87.230.27.132', 58778))!;
    expect('${f.name} | ${f.port} q${f.queryPort} ${f.players}/${f.max} ${f.mode} ${f.version} ${f.password}',
        '{mY}MoonstoneBay:PUBLIC#6(24/7)!! | 58777 q58778 0/2 Team Deathmatch 1.2 (P1201) false');
    for (final p in pk) {
      expect(parse('acube', 'assaultcube', p, const Endpoint('87.230.27.132', 58778)), isNotNull);
    }
  });

  test('Red Eclipse: version, mode, map, description, max', () {
    final pk = packets('test/fixtures/queries/redeclipse-info.bin');
    expect(pk.length, 13);
    final f = parse('recl', 'redeclipse', pk[0], const Endpoint('157.90.7.176', 28802))!;
    expect('${f.name} | ${f.map} ${f.port} ${f.players}/${f.max} ${f.mode} ${f.version} ${f.password}',
        'Official Server (play.redeclipse.net) | echo 28801 0/16 Deathmatch 2.0.9 (P298) false');
    expect(pk.where((p) => parse('recl', 'redeclipse', p, const Endpoint('198.51.100.9', 28802)) != null).length, 13);
  });

  test('Teeworlds 0.6: version, name, map, game type, clients and their names', () async {
    final pk = packets('test/fixtures/queries/teeworlds-info.bin');
    expect(pk.length, 4);
    final f = parse('teeworlds', 'teeworlds', pk[1], const Endpoint('5.188.138.176', 8310))!;
    expect('${f.map} | ${f.mode} ${f.players}/${f.max} ${f.version} ${f.port}', 'Copy Love Box Mega | GameUp 8/16 0.6.4, 19.7 8310');
    expect(f.name, startsWith('GameUp | Block |'));
    final full = parseTeeworldsFull(cat.byKey('teeworlds')!, pk[1], const Endpoint('5.188.138.176', 8310), 5)!;
    expect([for (final p in full.$2) p.name], [for (var i = 1; i <= 8; i++) 'Player$i']);
    // another token is not our answer
    final other = Uint8List.fromList(pk[1])..[14] = 0x39;
    expect(parseTeeworlds(cat.byKey('teeworlds')!, other, const Endpoint('5.188.138.176', 8310), 5), isNull);
  });

  test('bounded: cut, empty and foreign packets give no record', () {
    for (final (fam, game, file) in [
      ('acube', 'assaultcube', 'assaultcube-info.bin'),
      ('recl', 'redeclipse', 'redeclipse-info.bin'),
      ('teeworlds', 'teeworlds', 'teeworlds-info.bin'),
    ]) {
      final p = packets('test/fixtures/queries/$file').first;
      for (var n = 0; n < p.length; n++) {
        expect(() => parseSafe(fams.byName(fam)!, cat.byKey(game)!, Uint8List.sublistView(p, 0, n), const Endpoint('198.51.100.9', 8303), 1),
            returnsNormally);
      }
      expect(parseSafe(fams.byName(fam)!, cat.byKey(game)!, Uint8List(2000), const Endpoint('198.51.100.9', 8303), 1), isNull);
    }
  });

  test('DDNet list: 0.6 addresses asked, 0.7 only and silent ones shown from the list', () async {
    final json = File('test/fixtures/masters/ddnet-servers.json').readAsStringSync();
    final list = parseDdnet(json, 'Teeworlds');
    expect(list.length, 40);
    expect(list.where((x) => x.query).length, 37);
    final clock = FakeClock();
    final net = FakeNetwork(clock)..web[ddnetUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(json.codeUnits));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env).list(cat.byKey('teeworlds')!));
    expect(r.rows.length, 40);
    expect(net.sentTo.toSet().length, 37);
  });

  // 04 F11: the DDNet RUS host runs 161 real servers; Teeworlds is a light list (no farm rule)
  test('Teeworlds skips the farm rules', () {
    expect(isDoomList('Teeworlds'), isTrue);
    final rows = [
      for (var i = 0; i < 161; i++)
        ServerRecord(name: 'DDNet RUS $i', game: 'Teeworlds', players: 3, max: 64, map: 'm', pingMs: 1, host: '46.174.54.240', port: 8100 + i),
    ];
    expect(judgeFakes([for (final f in rows) fakeItemOf(f)], farm: !isDoomList('Teeworlds')).whereType<String>(), isEmpty);
  });

  // 04 F11: official DDNet hosts run many empty instances of one server name (68 "DDNet RUS - Novice" on one address)
  test('a light list skips the same name rule too', () {
    final rows = [
      for (var i = 0; i < 68; i++)
        ServerRecord(name: 'DDNet RUS - Novice', game: 'Teeworlds', players: 0, max: 127, map: 'm', pingMs: 1, host: '46.174.54.240', port: 8300 + i),
    ];
    expect(judgeFakes([for (final f in rows) fakeItemOf(f)], farm: false).whereType<String>(), isEmpty);
    expect(judgeFakes([for (final f in rows) fakeItemOf(f)]).whereType<String>().length, 67);
  });
}
