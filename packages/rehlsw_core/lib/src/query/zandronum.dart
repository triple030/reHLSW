/// Zandronum: server query, Huffman coded answers with the fixed tree (02-queries zandronum).
///
/// The fixed Huffman tree ([zanTree]) and bit decoding layout derive from the
/// Zandronum source (`huffman.cpp`, `huffcodec.cpp`), Copyright (c) 2009
/// Timothy Landers, licensed under the MIT License (see `LICENSES/MIT.txt`).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'doom_wads.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const int _serverChallenge = 5660023, zanMaxOut = 8192;

/// A Zandronum server answers one query per address in this time (sv_queryignoretime 10; seen live).
const int zanQuietMs = 10000;
const int _flags = 0x1 | 0x8 | 0x10 | 0x20 | 0x40 | 0x80 | 0x200 | 0x400 | 0x80000;
const int _liveFlags = _flags | 0x100000; // SQF_PLAYERDATA
const List<String> _modes = [
  'Cooperative', 'Survival', 'Invasion', 'Deathmatch', 'Team DM', 'Duel', 'Terminator', 'Last man standing',
  'Team LMS', 'Possession', 'Team possession', 'Team game', 'CTF', 'One flag CTF', 'Skulltag', 'Domination',
];

/// Game types with GMF_PLAYERSONTEAMS: their player records carry a team byte.
const Set<int> _teamModes = {4, 8, 10, 11, 12, 13, 14, 15};

const List<int> zanTree = [
  0, 0, 0, 1, 128, 0, 0, 0, 3, 38, 34, 2, 1, 80, 3, 110, 144, 67, 0, 2, 1, 74, 3, 243, //
  142, 37, 2, 3, 124, 58, 182, 0, 0, 1, 36, 0, 3, 221, 131, 3, 245, 163, 1, 35, 3, 113, 85, 0,
  1, 41, 1, 77, 3, 199, 130, 0, 1, 206, 3, 185, 153, 3, 70, 118, 0, 3, 3, 5, 0, 0, 1, 24,
  0, 2, 3, 198, 190, 63, 2, 3, 139, 186, 75, 0, 1, 44, 2, 3, 240, 218, 56, 3, 40, 39, 0, 0,
  2, 2, 3, 244, 247, 81, 65, 0, 3, 9, 125, 3, 68, 60, 0, 0, 1, 25, 3, 191, 138, 3, 86, 17,
  0, 1, 23, 3, 220, 178, 2, 3, 165, 194, 14, 1, 0, 2, 2, 0, 0, 2, 1, 208, 3, 150, 157, 181,
  1, 222, 2, 3, 216, 230, 211, 0, 2, 2, 3, 252, 141, 10, 42, 0, 2, 3, 134, 135, 104, 1, 103, 3,
  187, 225, 95, 32, 0, 0, 0, 0, 0, 0, 1, 57, 1, 61, 3, 183, 237, 0, 0, 3, 233, 234, 3, 246,
  203, 2, 3, 250, 147, 79, 1, 129, 0, 1, 7, 3, 143, 136, 1, 20, 3, 179, 148, 0, 0, 0, 3, 28,
  106, 3, 101, 87, 1, 66, 0, 3, 180, 219, 3, 227, 241, 0, 1, 26, 1, 251, 3, 229, 214, 3, 54, 69,
  0, 0, 0, 0, 0, 3, 231, 212, 3, 156, 176, 3, 93, 83, 0, 3, 96, 253, 3, 30, 13, 0, 0, 2,
  3, 175, 254, 94, 3, 159, 27, 2, 1, 8, 3, 204, 226, 78, 0, 0, 0, 3, 107, 88, 1, 31, 3, 137,
  169, 2, 2, 3, 215, 145, 6, 4, 1, 127, 0, 1, 99, 3, 209, 217, 0, 3, 213, 238, 3, 177, 170, 1,
  132, 0, 0, 0, 2, 3, 22, 12, 114, 2, 2, 3, 158, 197, 97, 45, 0, 1, 46, 1, 112, 3, 174, 249,
  0, 3, 224, 102, 2, 3, 171, 151, 193, 0, 0, 0, 3, 15, 16, 3, 2, 168, 1, 49, 3, 91, 146, 0,
  1, 48, 3, 173, 29, 0, 3, 19, 126, 3, 92, 242, 0, 0, 0, 0, 0, 0, 3, 205, 192, 2, 3, 235,
  149, 255, 2, 3, 223, 184, 248, 0, 0, 3, 108, 236, 3, 111, 90, 2, 3, 117, 115, 71, 0, 0, 3, 11,
  50, 0, 3, 188, 119, 1, 122, 3, 167, 162, 1, 160, 1, 133, 3, 123, 21, 0, 0, 2, 1, 59, 2, 3,
  155, 154, 98, 43, 0, 3, 76, 51, 2, 3, 201, 116, 72, 2, 0, 2, 3, 109, 100, 121, 2, 3, 195, 232,
  18, 1, 0, 2, 0, 1, 164, 2, 3, 120, 189, 73, 0, 1, 196, 3, 239, 210, 3, 64, 62, 89, 0, 0,
  1, 33, 2, 3, 228, 161, 55, 2, 3, 84, 152, 47, 0, 0, 2, 3, 207, 172, 140, 3, 82, 166, 0, 3,
  53, 105, 1, 52, 3, 202, 200,
];

class _Node {
  _Node? a, b;
  int value = -1;
}

final _Node _root = () {
  var pos = 0;
  void fill(_Node n) {
    final desc = zanTree[pos++];
    for (var i = 0; i < 2; i++) {
      final c = _Node();
      if ((desc >> i) & 1 != 0) {
        c.value = zanTree[pos++];
      } else {
        fill(c);
      }
      if (i == 0) {
        n.a = c;
      } else {
        n.b = c;
      }
    }
  }

  final r = _Node();
  fill(r);
  return r;
}();

/// The first byte is the padding bit count (0xFF = not coded, over 7 refused); bits from the lowest up; at most 8192 out.
Uint8List? zanDecode(Uint8List d) {
  if (d.length < 2) return null;
  if (d[0] == 0xFF) return d.length - 1 > zanMaxOut ? null : Uint8List.sublistView(d, 1);
  if (d[0] > 7) return null;
  final bits = (d.length - 1) * 8 - d[0];
  final o = BytesBuilder(copy: false);
  var n = _root;
  var k = 0;
  for (var i = 1; i < d.length && k < bits; i++) {
    for (var j = 0; j < 8 && k < bits; j++, k++) {
      n = ((d[i] >> j) & 1) == 0 ? n.a! : n.b!;
      if (n.a == null) {
        if (o.length >= zanMaxOut) return null;
        o.addByte(n.value);
        n = _root;
      }
    }
  }
  return o.takeBytes();
}

/// The query: 0xFF (not coded), int32 199, flags, time.
Uint8List zanRequest(int timeMs, {bool withPlayers = false}) => concatBytes([
      [0xFF],
      le32(199),
      le32(withPlayers ? _liveFlags : _flags),
      le32(timeMs & 0xFFFFFFFF),
    ]);

String _cs(ByteReader rd) {
  final e = indexOfByte(rd.b, 0, rd.pos);
  if (e < 0 || e - rd.pos > 300) throw const PacketError('zan string');
  final t = rawText(latin1Of(rd.b, rd.pos, e), RawText.latin1);
  rd.pos = e + 1;
  return t;
}

(ServerRecord, List<PlayerInfo>, List<String>, bool)? _parseZanDetailed(GameDef d, Uint8List raw, Endpoint from, int ping) {
  final x = zanDecode(raw);
  if (x == null || x.length < 12) return null;
  final rd = ByteReader(x);
  if (rd.i32le() != _serverChallenge) return null;
  rd.pos = 8;
  var ver = _cs(rd);
  if (rd.pos + 4 > x.length) return null;
  final fl = rd.u32le();
  var name = '', map = '', mode = '', iwad = '';
  final pwads = <String>[];
  final players = <PlayerInfo>[];
  var mc = 0, mp = 0, np = 0, gt = -1;
  var pw = false;
  if (fl & 0x1 != 0) name = _cs(rd);
  if (fl & 0x8 != 0) map = _cs(rd);
  if (fl & 0x10 != 0) mc = rd.u8();
  if (fl & 0x20 != 0) mp = rd.u8();
  if (fl & 0x40 != 0) {
    final n = rd.u8();
    for (var i = 0; i < n; i++) {
      final w = TextSafe.clean(_cs(rd), 64);
      if (w.isNotEmpty && pwads.length < 32) pwads.add(w);
    }
  }
  if (fl & 0x80 != 0) {
    gt = rd.u8();
    rd.u8();
    rd.u8();
  }
  if (fl & 0x200 != 0) iwad = TextSafe.clean(_cs(rd), 64);
  if (fl & 0x400 != 0) pw = rd.u8() != 0;
  if (fl & 0x80000 != 0) np = rd.u8();
  if (fl & 0x100000 != 0) {
    try {
      for (var i = 0; i < np && i < 64 && rd.pos < x.length; i++) {
        final pname = TextSafe.clean(_cs(rd), 64);
        final rawScore = rd.u16le();
        final score = rawScore >= 0x8000 ? rawScore - 0x10000 : rawScore;
        final pingVal = rd.u16le();
        final spec = rd.u8() != 0;
        final bot = rd.u8() != 0;
        // a team byte only in team modes, then the minutes on the server
        if (_teamModes.contains(gt)) rd.u8();
        rd.u8();
        if (pname.isNotEmpty) {
          players.add(PlayerInfo(pname, score, '$pingVal', team: spec ? 'Spectator' : (bot ? 'Bot' : '')));
        }
      }
    } on PacketError {
      // players up to packet end
    }
  }
  if (gt >= 0 && gt < _modes.length) mode = _modes[gt];
  final cut = ver.indexOf(' on ');
  if (cut > 0) ver = ver.substring(0, cut);
  final max = mc > 0 ? mc : mp;
  final top = max > np ? max : np;
  final rawMap = ciMap<String>();
  if (iwad.isNotEmpty) rawMap['iwad'] = iwad;
  final rec = ServerRecord(
    name: TextSafe.clean(name, 120),
    game: d.name,
    players: np < top ? np : top,
    max: max,
    map: TextSafe.clean(map, 64),
    pingMs: ping,
    host: from.host,
    port: from.port,
    password: pw,
    mode: mode,
    gameKey: d.key,
    queryPort: from.port,
    version: TextSafe.clean(ver, 40),
    // the IWAD decides Doom or Doom II; another one is the mod (03 rule 20d)
    folder: doomConversionOf(iwad),
    raw: rawMap.isEmpty ? null : rawMap,
  );
  return (rec, players, pwads, (fl & 0x100000 != 0) || np == 0);
}

(ServerRecord, List<PlayerInfo>, List<String>)? parseZanFull(GameDef d, Uint8List raw, Endpoint from, int ping) {
  final r = _parseZanDetailed(d, raw, from, ping);
  return r == null ? null : (r.$1, r.$2, r.$3);
}

ServerRecord? parseZan(GameDef d, Uint8List raw, Endpoint from, int ping) => parseZanFull(d, raw, from, ping)?.$1;

class ZandronumFamily extends QueryFamily {
  ZandronumFamily(this.clock);
  final Clock? clock;
  @override
  String get name => 'zandronum';
  @override
  List<Uint8List> probes(GameDef d) => [zanRequest(clock?.nowMs() ?? 0)];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseZan(d, r, from, pingMs);

  /// Rule 74: the detail asks the server query with player flags enabled, falling back to basic flags if silent.
  @override
  Future<void> live(LiveContext c) async {
    for (final withPlayers in const [true, false]) {
      if (c.isCancelled) return;
      await c.udp.send(zanRequest(c.env.clock.nowMs(), withPlayers: withPlayers));
      final fa = [0];
      (ServerRecord, List<PlayerInfo>, List<String>, bool)? hit;
      await collect(
        c.udp,
        500,
        sw: c.sw,
        first: fa,
        cancel: c.cancel,
        isLast: (b) {
          try {
            final parsed = _parseZanDetailed(c.d, b, c.ep, fa[0]);
            if (parsed != null) {
              hit = parsed;
              return true;
            }
          } on PacketError {
            // keep waiting for a valid reply
          }
          return false;
        },
      );
      if (hit != null) {
        c.res.info = hit!.$1.cleaned().copyWith(queryPort: c.qport);
        hit!.$1.raw?.forEach((k, v) => c.res.rules.add((k, v)));
        if (hit!.$3.isNotEmpty) c.res.rules.add(('pwads', hit!.$3.join(', ')));
        c.res.players.addAll(hit!.$2);
        c.res.playersReceived = hit!.$4;
        return;
      }
    }
  }
}
