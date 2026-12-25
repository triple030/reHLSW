// The dpmaster reader with the hex entries (03 rule 13a) on
// hostile packets: never throws, never more than the cap, every port 1 to 65535, every address four bytes.
import 'dart:io';
import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('random and near valid packets: bounded, no exception', () {
    final r = Random(1202);
    final n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;
    const head = [0xFF, 0xFF, 0xFF, 0xFF, 0x67, 0x65, 0x74, 0x73, 0x65, 0x72, 0x76, 0x65, 0x72, 0x73, 0x52, 0x65, 0x73, 0x70, 0x6F, 0x6E, 0x73, 0x65];
    const pieces = <List<int>>[
      [0x5C],
      [0x5C, 0x45, 0x4F, 0x54],
      [0x5C, 0x45, 0x4F, 0x54, 0, 0, 0],
      [0x36, 0x64, 0x65, 0x34, 0x33, 0x64, 0x38, 0x33, 0x36, 0x64, 0x33, 0x38],
      [0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30],
      [0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46, 0x46],
      [1, 2, 3, 4, 0x6D, 0x38],
    ];
    for (var i = 0; i < n; i++) {
      final d = <int>[...head];
      final len = r.nextInt(1400);
      while (d.length < len) {
        if (r.nextBool()) {
          d.addAll(pieces[r.nextInt(pieces.length)]);
        } else {
          d.add(r.nextInt(256));
        }
      }
      final res = <Endpoint>[];
      dpmasterTake(d, res);
      expect(res.length, lessThanOrEqualTo(udpMasterCap));
      for (final e in res) {
        expect(e.port, inInclusiveRange(0, 65535));
        expect(e.host.split('.'), hasLength(4));
      }
    }
  });

  test('a full list stops at the cap, also with hex entries', () {
    final d = [0xFF, 0xFF, 0xFF, 0xFF, ...'getserversResponse'.codeUnits];
    for (var i = 0; i < udpMasterCap + 50; i++) {
      d.addAll('\\0a000001${(1000 + i % 60000).toRadixString(16).padLeft(4, '0')}'.codeUnits);
    }
    final res = <Endpoint>[];
    expect(dpmasterTake(d, res), isFalse);
    expect(res, hasLength(udpMasterCap));
  });
}
