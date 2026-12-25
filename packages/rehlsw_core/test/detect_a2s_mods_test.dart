/// Add server by address of Source mods listed by their folder (`valve:mod=`; 02 rule 80; on public
/// servers: Dino D-Day, Nuclear Dawn, PVKII and Synergy are the mod, not their description shown as the game).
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
  for (final (file, key) in const [
    ('dinodday', 'dinodday'),
    ('nucleardawn', 'nucleardawn'),
    ('pvkii', 'piratesvikings'),
    ('synergy', 'synergy'),
  ]) {
    test('$file answer is $key', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('203.0.113.8', 27015).on([0xFF, 0xFF, 0xFF, 0xFF, ...'TSource Engine Query'.codeUnits, 0],
          [_hex(File('test/fixtures/live/a2s-public/$file.hex').readAsStringSync().trim())]);
      final f = await clock.run(() => Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock))).detect('203.0.113.8', 27015));
      expect(f, isNotNull);
      expect(cat.byName(f!.game)?.key, key);
    });
  }
}
