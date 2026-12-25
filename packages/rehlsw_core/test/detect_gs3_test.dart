/// Add server by address of GameSpy 3 games that send no gamename (02 rule 80; on public servers:
/// Star Wars: Battlefront, Battlefront II and F.E.A.R. all would read as Armed Assault, the first GameSpy 3 game).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _hex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

void main() {
  final cat = shippedCatalog();
  final hints = detectTable(File('../../data/port-hints.json').readAsStringSync());
  for (final (file, port, key) in const [('swbf', 3658, 'battlefront'), ('swbf2', 3660, 'battlefront2'), ('swbf2pc', 3659, 'battlefront2'), ('fear', 27895, 'fear'), ('painkiller', 3455, 'painkiller')]) {
    test('$file answer on $port is $key', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('203.0.113.7', port).on(const [0xFE, 0xFD, 0, 0, 0, 0, 0, 0xFF, 0, 0, 0],
          [_hex(File('test/fixtures/live/gs3-public/$file.hex').readAsStringSync().trim())]);
      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)), portHints: hints);
      final f = await clock.run(() => det.detect('203.0.113.7', port));
      expect(f, isNotNull);
      expect(cat.byName(f!.game)?.key, key);
    });
  }

  test('an answer without rules or name: the game of its LAN port, else no game (never the first GameSpy 3 game)', () async {
    // a SWAT 4 style answer: hostname, numbers, nothing that names the game
    final ans = [0, 0, 0, 0, 0, for (final s in ['hostname', 'QA', 'numplayers', '0', 'maxplayers', '10', 'mapname', 'x', '']) ...[...s.codeUnits, 0]];
    Future<String?> at(int port) async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('203.0.113.7', port).on(const [0xFE, 0xFD, 0, 0, 0, 0, 0, 0xFF, 0, 0, 0], [ans]);
      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)), portHints: hints);
      return (await clock.run(() => det.detect('203.0.113.7', port)))?.game;
    }

    expect(await at(2303), 'Armed Assault');
    // master 09 N49a gave SWAT 4 its LAN port 10481: its unnamed answers are SWAT 4 there
    expect(await at(10481), 'SWAT 4');
    expect(await at(10999), 'GameSpy 3 game');
    // UT3 uses LAN port 6500; Tribes Vengeance uniquely uses 7778
    expect(await at(6500), 'Unreal Tournament 3');
    expect(await at(7778), 'Tribes Vengeance');
    // a port two GameSpy 3 games share (BF2 and BF2142 on 29900) names neither
    expect(cat.games.where((g) => g.family == 'gs3' && g.lanPorts.contains(29900)).length, greaterThan(1));
    expect(await at(29900), 'GameSpy 3 game');
  });
}
