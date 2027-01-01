/// Neverwinter Nights 1.69, Enhanced Edition and 2: BNXI, BNES, BNDS (02-queries rule 59).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'native.dart';
import 'record.dart';

final List<Uint8List> nwnRequests = [
  Uint8List.fromList([0x42, 0x4E, 0x58, 0x49, 0, 0]),
  Uint8List.fromList([0x42, 0x4E, 0x45, 0x53, 0, 0, 0]),
  Uint8List.fromList([0x42, 0x4E, 0x44, 0x53, 0, 0]),
];

const List<String> nwnTypes = [
  'Action', 'Story', 'Story Lite', 'Role Play', 'Team', 'Melee', 'Arena', 'Social', 'Alternative', 'PW Action',
  'PW Story', 'Solo', 'Tech Support',
];

String _word(ByteReader rd, bool wide) {
  final n = wide ? rd.i32le() : rd.u8();
  if (n < 0 || n > 2000) throw const PacketError('nwn length');
  rd.need(n);
  final s = rawText(latin1Of(rd.b, rd.pos, rd.pos + n), RawText.latin1);
  rd.pos += n;
  return s;
}

String _textAfter(Uint8List b, int p) {
  try {
    final rd = ByteReader(b, p + 2);
    return _word(rd, false);
  } on PacketError {
    return '';
  }
}

NativeAnswer? buildNwn(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final b = r[0];
  if (b == null || b.length < 20) return null;
  final rd = ByteReader(b, 19);
  final module = _word(rd, false);
  final p = rd.pos;
  final tail = latin1Of(b, p);
  final ver = RegExp(r'\d{4,5}\.\d{1,3}\.\d{1,3}').firstMatch(tail);
  final game = b[6] == 0xFC ? 'neverwinter2' : (tail.isNotEmpty ? 'neverwinter_ee' : 'neverwinter');
  var name = '';
  final e = r.length > 1 ? r[1] : null;
  if (e != null && e.length > 9 && e[4] == 0x55) name = _word(ByteReader(e, 8), false);
  var desc = '';
  var build = ver?.group(0) ?? '';
  var gtype = -1;
  final n = r.length > 2 ? r[2] : null;
  if (n != null && n.length > 6 && n[0] == 0x42) {
    final q = ByteReader(n, 6);
    _word(q, true);
    desc = _word(q, true);
    final bs = _word(q, true);
    if (build.isEmpty) build = bs;
    if (q.pos + 2 <= n.length) gtype = n[q.pos] | (n[q.pos + 1] << 8);
  }
  final x = b[18];
  final raw = <String, String>{
    'game': game,
    'module': TextSafe.clean(module, 64),
    'pvp': switch (b[13]) { 0 => 'none', 1 => 'party', 2 => 'full', _ => '' },
    'levels': '${b[8]} - ${b[9]}',
    'description': TextSafe.clean(
      desc.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll(RegExp(r' {2,}'), ' ').trim(),
      300,
    ),
    'expansions': x & 1 != 0 ? (x & 2 != 0 ? 'XP1, XP2' : 'XP1') : (x & 2 != 0 ? 'XP2' : ''),
    'elc': b[16] != 0 ? 'yes' : 'no',
    'pause allowed': b[14] != 0 ? 'yes' : 'no',
  };
  if (b.length > p) raw['nwsync'] = TextSafe.clean(_textAfter(b, p), 120);
  final ci = ciMap<String>()..addAll(raw);
  final f = nativeRecord(d, name.isNotEmpty ? name : module, b[10], b[11], module, ping, from, b[7] != 0,
      gtype >= 0 && gtype < nwnTypes.length ? nwnTypes[gtype] : '', build, ci);
  return NativeAnswer(f, [], [for (final kv in raw.entries) if (kv.value.isNotEmpty) (kv.key, kv.value)]);
}
