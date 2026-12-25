// 02 rule 62a Sauerbraten colour codes ("\f" and one character) in names and descriptions go. Live: the
// server 172.104.59.182:28786 ("\f7! melon\f0PROP\f1HUNT \f7!") showed " 7! melon 0PROP 1HUNT  7!".
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  test('recorded Sauerbraten info answer: colour codes gone', () {
    final d = Rig.catalog.byKey('sauerbraten')!;
    final f = Rig().q.parse(d, hex('80424c00058004010a804d020e0072756279000c3721206d656c6f6e0c3050524f500c3148554e54200c372100'),
        const Endpoint('172.104.59.182', 28786), 30)!;
    expect(f.name, '! melonPROPHUNT !');
    expect(f.map, 'ruby');
  });

  // 02 rule 62b: Cube 2 sends a name's characters as signed chars; 0x98 is -104, Cube character 152
  // ('ø'). Live 152.53.160.233:28786 "økoyono" read "?koyono" without it.
  test('recorded Sauerbraten info answer: a high character sent as a signed char', () {
    final d = Rig.catalog.byKey('sauerbraten')!;
    final f = Rig().q.parse(d, hex('80424c00058004010c80c10108006265726c696e5f77616c6c00986b6f796f6e6f00'),
        const Endpoint('152.53.160.233', 28786), 30)!;
    expect(f.name, 'økoyono');
    expect(f.map, 'berlin_wall');
  });
}
