/// Starsiege Tribes: 62 00 00, answer 63 00 00 62 and Pascal strings (02-queries rule 56).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'native.dart';
import 'record.dart';

final Uint8List tribesRequest = Uint8List.fromList([0x62, 0x00, 0x00]);

/// A string with a length byte that does not count itself.
String pascal(ByteReader rd) {
  final n = rd.u8();
  rd.need(n);
  final s = rawText(latin1Of(rd.b, rd.pos, rd.pos + n), RawText.latin1);
  rd.pos += n;
  return s;
}

NativeAnswer? buildTribes(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final rd = ByteReader(r[0]!, 4);
  final game = pascal(rd), ver = pascal(rd), name = pascal(rd);
  rd.u8();
  final pw = rd.u8(), np = rd.u8(), mx = rd.u8();
  rd.advance(2);
  final mod = pascal(rd), type = pascal(rd), map = pascal(rd);
  final raw = ciMap<String>()
    ..['game'] = game
    ..['mod'] = mod;
  return NativeAnswer(
      nativeRecord(d, name, np, mx, map, ping, from, pw != 0, type, ver, raw), [], [('mod', mod), ('version', ver)]);
}
