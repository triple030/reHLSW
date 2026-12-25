// UT2004 engine games in the list (live: 714 listed servers, 2 shown): the masters list the native query port,
// where only the engine's own query answers. The list probe asks it and reads its answer.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/gs1.dart';
import 'package:rehlsw_core/src/query/ut2004.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

List<int> utStr(String s) => [s.length + 1, ...s.codeUnits, 0];

Uint8List nativeInfo({int players = 5, int max = 16}) {
  final b = BytesBuilder()
    ..add([0x80, 0, 0, 0, 0]) // answer, number 0
    ..add(List<int>.filled(13, 0)) // server id, address, ports
    ..add(utStr('Berlin Onslaught'))
    ..add(utStr('ONS-Torlan'))
    ..add(utStr('ONSOnslaughtGame'));
  final n = ByteData(8)
    ..setInt32(0, players, Endian.little)
    ..setInt32(4, max, Endian.little);
  b
    ..add(n.buffer.asUint8List())
    ..add(List<int>.filled(12, 0));
  return b.takeBytes();
}

void main() {
  final ut = GameDef(key: 'ut2004', name: 'Unreal Tournament 2004', family: 'gs1', onlineSource: 'ut2k4');
  final ut99 = GameDef(key: 'ut99', name: 'Unreal Tournament', family: 'gs1', onlineSource: 'gs1:ut');
  final f = Gamespy1Family();

  test('the probes of a UT2004 engine game start with the native request; other GameSpy games keep theirs', () {
    expect(f.probes(ut).first, utInfoRequest);
    expect(f.probes(ut).length, 3);
    expect(f.probes(ut99), isNot(contains(utInfoRequest)));
  });

  test('the native players answer (recorded 2026-11-28): name, score, ping; a cut packet keeps the whole players', () {
    final p = Uint8List.fromList([
      0x80, 0, 0, 0, 2,
      0x1a, 0, 0, 0, 0x0c, ..."Rick O'Shea".codeUnits, 0, 0x37, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0,
      0x19, 0, 0, 0, 0x0b, ...'Pat Mycock'.codeUnits, 0, 0x37, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0,
    ]);
    expect(parseUtPlayers(p), [("Rick O'Shea", 3, 55), ('Pat Mycock', 2, 55)]);
    expect(parseUtPlayers(p.sublist(0, p.length - 6)), [("Rick O'Shea", 3, 55)]);
    expect(parseUtPlayers(Uint8List.fromList([0x80, 0, 0, 0, 1, 9, 9])), isEmpty);
    // Team score entries have pid == 0 and must not appear as players
    final teams = Uint8List.fromList([
      0x80, 0, 0, 0, 2,
      0, 0, 0, 0, 0x09, ...'Red Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, 0, 0x0a, ...'Blue Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ]);
    expect(parseUtPlayers(teams), isEmpty);
  });

  test('UT2004 live query reads all rules packets, cleans map colour bytes, and merges mutators into AddOns + GoalScore into Limits', () async {
    Uint8List rulesPkt(List<(String, String)> pairs) {
      final b = BytesBuilder()..add([0x80, 0, 0, 0, 1]);
      for (final (k, v) in pairs) {
        b..add(utStr(k))..add(utStr(v));
      }
      return b.takeBytes();
    }

    final mapWithColor = String.fromCharCodes([0x1B, 0x40, 0xF8, 0x40, ...'DM-FST-Sacrifice]['.codeUnits]);
    final infoPkt = () {
      final b = BytesBuilder()
        ..add([0x80, 0, 0, 0, 0])
        ..add(List<int>.filled(13, 0))
        ..add(utStr('HoC Community Freon'))
        ..add(utStr(mapWithColor))
        ..add(utStr('Freon'));
      final n = ByteData(8)..setInt32(0, 0, Endian.little)..setInt32(4, 20, Endian.little);
      b..add(n.buffer.asUint8List())..add(List<int>.filled(12, 0));
      return b.takeBytes();
    }();

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('74.91.115.167', 7778)
      ..on(utInfoRequest, [infoPkt])
      ..on(utRulesRequest, [
        rulesPkt([('ServerVersion', '3369'), ('ServerMode', 'dedicated'), ('GameSpeed', '1.08'), ('Mutator', 'MutWeaponConfigV5'), ('Mutator', 'MutSoLToolz')]),
        rulesPkt([('Mutator', 'MutVendetta'), ('TimeLimit', '45'), ('GoalScore', '10')]),
      ])
      ..on(utPlayersRequest, [
        Uint8List.fromList([0x80, 0, 0, 0, 2, 0, 0, 0, 0, 0x09, ...'Red Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
      ]);

    final cat = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _addons.yml\n',
      'games/_addons.yml': 'addons:\n  UT2:\n    - Type: Plugin\n      Name: GameSpeed\n      LongName: GameSpeed\n      ParamRule: GameSpeed\n      Mutator: MutGameSpeed\n',
    }));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final res = await clock.run(() => Queries(env).live(ut, '74.91.115.167', 7777, queryPort: 7778));
    expect(res.info?.map, 'DM-FST-Sacrifice][');
    expect(res.info?.mode, 'Freon');
    expect(res.players, isEmpty);
    final lines = {for (final (k, v) in detailLines(cat, ut, res)) k: v};
    expect(lines['Limits'], '45 min, 10 frags');
    expect(lines['Mode'], 'Freon');
    expect(lines['AddOns'], 'GameSpeed v1.08, MutWeaponConfigV5, MutSoLToolz, MutVendetta');
  });

  test('a native answer on the listed query port becomes a row with the game port', () {
    final r = f.parse(ut, nativeInfo(), const Endpoint('203.0.113.9', 7778), 41)!;
    expect((r.name, r.map, r.mode, r.players, r.max, r.port, r.queryPort, r.pingMs),
        ('Berlin Onslaught', 'ONS-Torlan', 'ONSOnslaughtGame', 5, 16, 7777, 7778, 41));
    // only for these games, and never from a cut or wild packet
    expect(f.parse(ut99, nativeInfo(), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, nativeInfo().sublist(0, 25), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, nativeInfo(players: -3), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, Uint8List.fromList([0x80, ...List<int>.filled(60, 0xFF)]), const Endpoint('203.0.113.9', 7778), 41), isNull);
  });

  test('UT2004 list probe fetches native rules for ServerVersion and GamePassword', () async {
    final rules = BytesBuilder()
      ..add([0x80, 0, 0, 0, 1])
      ..add(utStr('ServerVersion'))..add(utStr('3369'))
      ..add(utStr('GamePassword'))..add(utStr('True'));
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('203.0.113.9', 7778)
      ..on(utInfoRequest, [nativeInfo()])
      ..on(utRulesRequest, [rules.takeBytes()]);
    final cat = Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'}));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rec = await clock.run(() => f.probe(env, ut, const Endpoint('203.0.113.9', 7778)));
    expect(rec, isNotNull);
    expect(rec!.version, '3369');
    expect(rec.password, isTrue);
    expect(rec.port, 7777);
  });
}
