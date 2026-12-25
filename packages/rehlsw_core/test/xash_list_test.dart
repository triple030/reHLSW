// The Xash3D list (FWGS server-list) also holds GoldSrc servers a Xash3D client can join. 15
// live servers: the protocol 48 ones are Steam HLDS (version 1.1.2.7/Stdio, AppID 10 or 70) and none answers the Xash3D
// "info 49" query but one hybrid (H-HLDS); the Xash3D ones answer protocol 49, version 0.21, and their own query. So
// a protocol 48 answer is Half-Life (Steam) on the LAN and in add by address, protocol 49 Half-Life (Xash3D).
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show parseSourceInfo;
import 'package:test/test.dart';

void main() {
  final c = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));

  test('Xash3D list servers: protocol 48 is Steam HLDS, protocol 49 Xash3D, on the LAN and by address', () {
    final lines = File('${Directory.current.path}/test/fixtures/assign/xash-list-2026-12-02.jsonl').readAsLinesSync();
    expect(lines.length, 15);
    var xash = 0, steam = 0;
    for (final l in lines) {
      final j = jsonDecode(l) as Map<String, Object?>;
      final f = parseSourceInfo(c.games.first, base64Decode(j['a2s']! as String), Endpoint('192.168.1.20', j['port']! as int), 5)!;
      final info = utf8.decode(base64Decode(j['info49']! as String), allowMalformed: true);
      final want = f.proto == 49 ? 'halflife_xash3d' : 'halflife_steam';
      if (f.proto == 49) {
        xash++;
        expect(f.version, startsWith('0.21'));
        expect(info, contains(r'\p\49'), reason: 'a Xash3D server answers its own query');
      } else {
        steam++;
        expect(f.proto, 48);
        expect(f.version, startsWith('1.1.2.7'));
        expect(f.appId, anyOf(10, 70));
        expect(info.contains(r'\p\49'), isFalse);
      }
      // add by address: the detection; the LAN: the owner among the GoldSrc games
      expect(sourceDef(c, f)?.key, want, reason: '${f.name} p${f.proto}');
      final (o, sure) = lanOwnerSure(c, lanFamily(c, 'goldsrc'), f);
      expect(o?.key, want);
      expect(sure, isTrue);
    }
    expect(xash, greaterThan(4));
    expect(steam, greaterThan(4));
  });
}
