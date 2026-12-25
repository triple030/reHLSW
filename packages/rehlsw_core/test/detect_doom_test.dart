/// Add server by address of Doom servers (02 rules 79, 80): a Huffman coded Zandronum answer
/// whose bits fill the last byte starts with 0x00, the GameSpy 3 mark; it must still be read as Zandronum.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/zandronum.dart' show zanDecode, zanTree;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

/// The code of each byte of the fixed tree (bit 0 = branch a), as zanDecode reads it.
Map<int, List<int>> _codes() {
  final out = <int, List<int>>{};
  var pos = 0;
  void fill(List<int> path) {
    final desc = zanTree[pos++];
    for (var i = 0; i < 2; i++) {
      if ((desc >> i) & 1 != 0) {
        out[zanTree[pos++]] = [...path, i];
      } else {
        fill([...path, i]);
      }
    }
  }

  fill(const []);
  return out;
}

/// [plain] coded with the fixed tree: padding count byte, then bits from the lowest up.
Uint8List encodeForTest(List<int> plain) {
  final c = _codes();
  final bits = [for (final b in plain) ...c[b]!];
  final o = Uint8List((bits.length + 7) ~/ 8);
  for (var k = 0; k < bits.length; k++) {
    if (bits[k] == 1) o[k >> 3] |= 1 << (k & 7);
  }
  return Uint8List.fromList([o.length * 8 - bits.length, ...o]);
}

void main() {
  final cat = shippedCatalog();
  test('a coded Zandronum answer that starts with 0x00 is Zandronum, not a broken GameSpy 3 answer', () async {
    final plain = zanDecode(File('../../tests/golden/02-queries/zan-info-huffman/answer.bin').readAsBytesSync())!;
    // trailing bytes after the last field until the code fills whole bytes (padding 0)
    var p = <int>[...plain];
    var coded = encodeForTest(p);
    for (var x = 0; x < 256 && coded[0] != 0; x++) {
      p = [...plain, x];
      coded = encodeForTest(p);
    }
    expect(coded[0], 0);
    expect(zanDecode(coded), p);
    for (final port in [10666, 10700, 10777]) {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('203.0.113.12', port).onPrefix(const [0xFF, 0xC7, 0, 0, 0], [coded]);
      final f = await clock.run(() => Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock))).detect('203.0.113.12', port));
      expect(f, isNotNull, reason: 'port $port');
      expect(cat.byName(f!.game)?.key, 'zandronum', reason: 'port $port');
    }
  });
}
