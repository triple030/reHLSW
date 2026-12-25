/// Tribes 2: info 0E and status 12 (02-queries rule 57).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'native.dart';
import 'record.dart';
import 'tribes.dart' show pascal;

final List<Uint8List> tribes2Requests = [
  Uint8List.fromList([0x0E, 0x02, 0x01, 0x02, 0x03, 0x04]),
  Uint8List.fromList([0x12, 0x02, 0x01, 0x02, 0x03, 0x04]),
];

NativeAnswer? buildTribes2(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final rd = ByteReader(r[0]!, 6);
  final qv = pascal(rd);
  rd.advance(12);
  final name = pascal(rd);
  var mod = '', type = '', map = '';
  var flags = 0, np = 0, mx = 0;
  if (r.length > 1 && r[1] != null) {
    final b = ByteReader(r[1]!, 6);
    mod = pascal(b);
    type = pascal(b);
    map = pascal(b);
    flags = b.u8();
    np = b.u8();
    mx = b.u8();
  }
  final raw = ciMap<String>()..['mod'] = mod;
  return NativeAnswer(nativeRecord(d, name, np, mx, map, ping, from, flags & 2 != 0, type, qv, raw), [],
      [('mod', mod), ('query version', qv)]);
}
