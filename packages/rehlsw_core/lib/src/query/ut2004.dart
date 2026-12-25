/// UT2004 native query helpers: compact strings, the rules answer, colour markers (02-queries ut2004).
library;

import 'dart:typed_data';

import '../common/bytes.dart';
import '../common/int_math.dart';
import '../common/legacy_text.dart';

final Uint8List utInfoRequest = Uint8List.fromList([0x79, 0, 0, 0, 0]);
final Uint8List utRulesRequest = Uint8List.fromList([0x79, 0, 0, 0, 1]);
final Uint8List utPlayersRequest = Uint8List.fromList([0x79, 0, 0, 0, 2]);
const int utMaxPlayers = 256;

/// The players of one answer packet (0x80, answer number 2): id, name, ping, score, stats id each. A cut packet gives
/// the whole players before the cut. (name, score, ping)
List<(String, int, int)> parseUtPlayers(Uint8List d) {
  final out = <(String, int, int)>[];
  if (d.length < 6 || d[0] != 0x80 || d[4] != 2) return out;
  final rd = ByteReader(d, 5);
  try {
    while (rd.left > 0 && out.length < utMaxPlayers) {
      final pid = rd.i32le();
      final name = utString(rd);
      final ping = rd.i32le(), score = rd.i32le();
      rd.i32le();
      // pid == 0 is a team score entry (e.g. Red Team / Blue Team), not a player.
      if (pid != 0 && name.isNotEmpty) out.add((cleanUtName(name), score, ping));
    }
  } on PacketError {
    // the players before the cut stand
  }
  return out;
}
const int utMaxRules = 400;

/// A compact string: length byte (low 6 bits, 0x40 = more length bytes of 7 bits, 0x80 = negative / UTF-16LE), counts its NUL.
String utString(ByteReader rd) {
  final b0 = rd.u8();
  var len = b0 & 0x3F;
  final neg = b0 & 0x80 != 0;
  if (b0 & 0x40 != 0) {
    var shift = 6;
    int b;
    do {
      b = rd.u8();
      len = addBits7(len, b, shift);
      shift += 7;
    } while (b & 0x80 != 0 && shift < 28);
  }
  if (len <= 0) return '';
  if (neg) {
    final byteLen = len * 2;
    final take = byteLen < rd.left ? byteLen : rd.left;
    if (take < 0) throw const PacketError('ut string');
    final units = <int>[
      for (var o = 0; o + 1 < take; o += 2) rd.b[rd.pos + o] | (rd.b[rd.pos + o + 1] << 8),
    ];
    while (units.isNotEmpty && units.last == 0) {
      units.removeLast();
    }
    rd.advance(byteLen);
    return String.fromCharCodes(units);
  }
  final take = len < rd.left ? len : rd.left;
  if (take < 0) throw const PacketError('ut string');
  // Trim trailing NULs in one pass instead of copying the string per NUL
  var end = rd.pos + take;
  while (end > rd.pos && rd.b[end - 1] == 0) {
    end--;
  }
  final s = latin1Of(rd.b, rd.pos, end);
  rd.advance(len);
  return rawText(s, RawText.latin1);
}

/// The rules answer (80 00 00 00 01): pairs of compact strings.
List<(String, String)> parseUtRules(Uint8List d) {
  final l = <(String, String)>[];
  if (d.length < 7 || d[0] != 0x80) return l;
  final rd = ByteReader(d, 5);
  try {
    while (rd.pos < d.length - 1 && l.length < utMaxRules) {
      final k = utString(rd);
      if (rd.pos >= d.length) break;
      final v = utString(rd);
      if (k.isEmpty && v.isEmpty) break;
      l.add((k, v));
    }
  } on PacketError {
    // pairs up to the cut
  }
  return l;
}

/// Removes the colour marker 0x1B and its 3 bytes.
String cleanUtName(String n) {
  final sb = StringBuffer();
  for (var i = 0; i < n.length; i++) {
    if (n.codeUnitAt(i) == 0x1B && i + 3 < n.length) {
      i += 3;
      continue;
    }
    sb.write(n[i]);
  }
  return sb.toString();
}
