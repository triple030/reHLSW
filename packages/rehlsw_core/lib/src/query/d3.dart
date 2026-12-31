/// id Tech 4 (Doom 3, Quake 4, Prey, Quake Wars, Wolfenstein 2009): getInfo (02-queries d3).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'family.dart';
import 'q3.dart' show Q3Text;
import 'record.dart';

final Uint8List d3GetInfo = concatBytes([[0xFF, 0xFF], latin1Bytes('getInfo\x00PiNGPoNG\x00')]);
final Uint8List d3GetInfoEx = concatBytes([[0xFF, 0xFF], latin1Bytes('getInfoEx\x00PiNGPoNG\x00')]);
const int d3MaxPlayers = 64, d3MaxKeys = 400;

final RegExp _d3VersionRx = RegExp(r'\bV?(\d+(?:\.\d+)+)');

String d3Version(String si, int major, int minor) {
  final m = _d3VersionRx.firstMatch(si);
  return m != null ? '${m.group(1)} (P$major.$minor)' : 'P$major.$minor';
}

/// The fixed head and the key/value pairs; null when not an infoResponse or infoExResponse.
(int minor, int major, bool ex, Map<String, String> kv, List<(String, String)> pairs, int pos)? _head(Uint8List r) {
  if (r.length < 16 || r[0] != 0xFF || r[1] != 0xFF) return null;
  final rd = ByteReader(r, 2);
  final cmd = rd.cstr();
  final ex = cmd == 'infoExResponse';
  if (!ex && cmd != 'infoResponse') return null;
  final skip = ex ? 16 : 8;
  if (rd.pos + skip > r.length) return null;
  final p = rd.pos + (ex ? 8 : 0);
  final minor = r[p + 4] | (r[p + 5] << 8), major = r[p + 6] | (r[p + 7] << 8);
  rd.pos = p + 8;
  final kv = ciMap<String>();
  final pairs = <(String, String)>[];
  while (rd.pos < r.length && pairs.length < d3MaxKeys) {
    final k = rd.cstr();
    final v = rd.cstr();
    if (k.isEmpty && v.isEmpty) break;
    kv[k] = v;
    pairs.add((k, v));
  }
  return (minor, major, ex, kv, pairs, rd.pos);
}

List<PlayerInfo> _parseD3Players(Uint8List b, int pos, String version, bool ex) {
  final out = <PlayerInfo>[];
  final q4 = !ex && (version.contains('Quake4') || version.contains('Q4'));
  final rd = ByteReader(b, pos);
  try {
    while (rd.pos < b.length && out.length < d3MaxPlayers) {
      final pid = b[rd.pos];
      if (pid >= 32) break;
      if (ex) {
        if (rd.pos + 3 > b.length) break;
        final ping = b[rd.pos + 1] | (b[rd.pos + 2] << 8);
        rd.pos += 3;
        final name = rd.cstr();
        if (rd.pos < b.length) rd.pos++; // clan tag pos
        if (rd.pos < b.length) rd.cstr(); // clan tag
        if (rd.pos < b.length) rd.pos++; // bot flag
        out.add(PlayerInfo(name, 0, '$ping'));
      } else {
        if (rd.pos + 7 > b.length) break;
        final ping = b[rd.pos + 1] | (b[rd.pos + 2] << 8);
        rd.pos += 7;
        final name = rd.cstr();
        if (q4 && rd.pos < b.length) rd.cstr(); // Quake 4 clan string
        out.add(PlayerInfo(name, 0, '$ping'));
      }
    }
  } on PacketError {
    // players up to the cut
  }
  return out;
}

class IdTech4Family extends QueryFamily {
  @override
  String get name => 'd3';
  @override
  List<Uint8List> probes(GameDef d) => d.key == 'quakewars' ? [d3GetInfoEx, d3GetInfo] : [d3GetInfo];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    final h = _head(r);
    if (h == null) return null;
    final (minor, major, ex, kv, _, pos) = h;
    final si = sOf(kv, 'si_version');
    final players = _parseD3Players(r, pos, si, ex);
    return ServerRecord(
      name: sOf(kv, 'si_name'),
      game: d.name,
      players: players.length,
      max: iOf(kv, 'si_maxPlayers'),
      map: sOf(kv, 'si_map'),
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      password: iOf(kv, 'si_usepass') > 0 || iOf(kv, 'si_needPass') > 0,
      folder: sOf(kv, 'fs_game'),
      proto: minor,
      mode: tableMode(d, Q3Text.plain(sOf(kv, 'si_gameType')).trim()),
      version: d3Version(si, major, minor),
      raw: kv,
      desc: si,
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    final isQw = c.d.key == 'quakewars';
    if (isQw) {
      await c.udp.send(d3GetInfoEx);
    }
    await c.udp.send(d3GetInfo);
    final fa = [0];
    final pk = await collect(
      c.udp,
      500,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (x) {
        if (x.length <= 16 || x[0] != 0xFF || x[1] != 0xFF || x[2] != 0x69) return false;
        if (!isQw) return true;
        return x.length > 20 && latin1Of(x, 2, 16) == 'infoExResponse';
      },
    );
    Uint8List? b;
    for (final x in pk) {
      if (x.length > 16 && x[0] == 0xFF && x[1] == 0xFF && x[2] == 0x69) {
        final isEx = x.length > 20 && latin1Of(x, 2, 16) == 'infoExResponse';
        if (b == null || isEx) b = x;
        if (isEx) break;
      }
    }
    if (b == null) return;
    try {
      final h = _head(b);
      if (h == null) return;
      final (_, _, ex, kv, pairs, pos) = h;
      res.rules.addAll(pairs);
      res.players.addAll(_parseD3Players(b, pos, sOf(kv, 'si_version'), ex));
      res.playersReceived = true;
    } on PacketError {
      // rules and players up to the cut
    }
    final d3i = parseSafe(this, c.d, b, c.ep, fa[0]);
    res.info = d3i?.copyWith(players: res.players.length, queryPort: c.qport);
  }
}
