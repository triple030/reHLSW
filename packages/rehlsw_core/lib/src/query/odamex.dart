/// Odamex (Doom): int32 777123, answer int32 5560020 (02-queries rule 60).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'doom_wads.dart';
import 'native.dart';
import 'record.dart';

final Uint8List odamexRequest = Uint8List.fromList([0xA3, 0xDB, 0x0B, 0x00]);
const int odamexMaxWads = 32;

String _cs(ByteReader rd, int max) {
  final e = indexOfByte(rd.b, 0, rd.pos);
  if (e < 0 || e - rd.pos > max) throw const PacketError('odamex string');
  final t = rawText(latin1Of(rd.b, rd.pos, e), RawText.latin1);
  rd.pos = e + 1;
  return t;
}

NativeAnswer? buildOdamex(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final rd = ByteReader(r[0]!, 8);
  final name = _cs(rd, 200);
  final np = rd.u8(), mx = rd.u8();
  final map = _cs(rd, 200);
  final nw = rd.u8();
  final wads = <String>[];
  for (var i = 0; i < nw && i < odamexMaxWads; i++) {
    wads.add(_cs(rd, 200));
  }
  final rules = <(String, String)>[if (wads.isNotEmpty) ('wads', TextSafe.clean(wads.join(', '), 200))];
  // the first wad after odamex.wad is the IWAD: it decides Doom or Doom II, another one is the mod (03 rule 20d)
  final iwad = TextSafe.clean(wads.where((w) => w.toLowerCase() != 'odamex.wad').firstOrNull ?? '', 64);
  final f = nativeRecord(d, name, np < mx ? np : mx, mx, map, ping, from, false, '', '', iwad.isEmpty ? null : (ciMap<String>()..['iwad'] = iwad));
  return NativeAnswer(f.copyWith(folder: doomConversionOf(iwad)), [], rules);
}
