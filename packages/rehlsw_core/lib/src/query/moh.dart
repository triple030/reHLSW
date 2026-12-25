/// Medal of Honor on its game port: the Quake 3 status with one more byte (02-queries rule 58).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'native.dart';
import 'record.dart';

final Uint8List mohRequest = concatBytes([
  [0xFF, 0xFF, 0xFF, 0xFF, 0x02],
  latin1Bytes('getstatus\n')
]);

bool isMohAnswer(int i, Uint8List b) =>
    b.length > 20 &&
    b[0] == 0xFF &&
    b[1] == 0xFF &&
    b[2] == 0xFF &&
    b[3] == 0xFF &&
    latin1Of(b, 5, 5 + 14) == 'statusResponse';

NativeAnswer? buildMoh(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final b = r[0]!;
  if (b.length < 25) return null;
  final lines = latin1Of(b, 5).split('\n');
  if (lines.length < 2 || !lines[0].startsWith('statusResponse')) return null;
  final kv = ciMap<String>();
  final parts = lines[1].split(r'\');
  for (var i = 1; i + 1 < parts.length; i += 2) {
    kv[parts[i]] = rawText(parts[i + 1], RawText.q3);
  }
  String v(String k) => kv[k] ?? '';
  final mx = tryInt(v('sv_maxclients')) ?? 0;
  final pl = <PlayerInfo>[];
  for (final l in lines.skip(2)) {
    if (l.isEmpty) continue;
    if (pl.length >= 256) break;
    final q = l.indexOf('"');
    pl.add(PlayerInfo(q >= 0 ? TextSafe.clean(rawText(trimEndChars(l.substring(q + 1), '"'), RawText.q3), 64) : l, 0,
        q > 0 ? l.substring(0, q).trim() : ''));
  }
  final mode = v('g_gametypestring').isNotEmpty ? v('g_gametypestring') : v('g_gametype');
  return NativeAnswer(
      nativeRecord(d, v('sv_hostname'), pl.length, mx, v('mapname'), ping, from,
          v('g_needpass') == '1' || v('pswrd') == '1', mode, v('version'), kv),
      pl,
      [for (final e in kv.entries) (e.key, e.value)]);
}
