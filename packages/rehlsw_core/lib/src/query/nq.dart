/// Classic NetQuake (Quake 1) UDP control protocol (CCREQ_SERVER_INFO, CCREQ_PLAYER_INFO, CCREQ_RULE_INFO)
/// with automatic DarkPlaces `getstatus` fallback so both classic NQ engines (QuakeSpasm, vkQuake, ProQuake,
/// FTEQW) and DarkPlaces servers are queried automatically.
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/text.dart';
import 'family.dart';
import 'q3.dart';
import 'record.dart';

/// NETFLAG_CTL (0x8000), length 12, CCREQ_SERVER_INFO (0x02), "QUAKE\0", NET_PROTOCOL_VERSION (3).
final Uint8List nqInfoReq = Uint8List.fromList(const [0x80, 0x00, 0x00, 0x0C, 0x02, 0x51, 0x55, 0x41, 0x4B, 0x45, 0x00, 0x03]);

/// CCREQ_PLAYER_INFO (0x03) for player index [index].
Uint8List nqPlayerReq(int index) => Uint8List.fromList([0x80, 0x00, 0x00, 0x06, 0x03, index & 0xFF]);

/// CCREQ_RULE_INFO (0x04) starting after [afterRule] (empty string asks for the first rule).
Uint8List nqRuleReq(String afterRule) {
  final name = <int>[for (final c in afterRule.codeUnits) if (c >= 0x20 && c < 0x7F) c];
  final len = 5 + name.length + 1;
  return Uint8List.fromList([0x80, 0x00, (len >> 8) & 0xFF, len & 0xFF, 0x04, ...name, 0x00]);
}

/// Decodes Quake 1 strings (high-bit 0x80..0xFF bronze/gold glyphs folded to ASCII).
String nqText(List<int> bytes, int maxLen) {
  final sb = StringBuffer();
  var n = 0;
  for (final raw in bytes) {
    if (n >= maxLen) break;
    final b = raw & 0x7F;
    if (b >= 0x20 && b < 0x7F) {
      sb.writeCharCode(b);
      n++;
    } else if (b == 0x10 || b == 0x11) {
      sb.write(b == 0x10 ? '[' : ']');
      n++;
    } else if (b >= 0x12 && b <= 0x1B) {
      sb.writeCharCode(0x30 + (b - 0x12)); // Quake gold digits
      n++;
    } else if (b == 0x09) {
      sb.write(' ');
      n++;
    }
  }
  return TextSafe.clean(sb.toString(), maxLen).trim();
}

(String, int)? _readZ(Uint8List b, int off, int maxLen) {
  if (off >= b.length) return null;
  var end = off;
  while (end < b.length && b[end] != 0) {
    end++;
  }
  if (end >= b.length) return null;
  return (nqText(b.sublist(off, end), maxLen), end + 1);
}

bool _isCtl(Uint8List b, int type) => b.length >= 6 && b[0] == 0x80 && b[1] == 0x00 && b[4] == type;

class NetQuakeFamily extends QueryFamily {
  final Quake3Family _dp = Quake3Family();

  @override
  String get name => 'nq';

  @override
  List<Uint8List> probes(GameDef d) => [nqInfoReq, ..._dp.probes(d)];

  @override
  ServerRecord? parse(GameDef d, Uint8List buf, Endpoint from, int pingMs) {
    final nq = parsePacket(d, buf, from, pingMs);
    if (nq != null) return nq;
    return _dp.parse(d, buf, from, pingMs);
  }

  /// Parses a classic NetQuake CCREP_SERVER_INFO packet; returns null for non-NQ packets.
  static ServerRecord? parsePacket(GameDef d, Uint8List buf, Endpoint from, int pingMs) {
    if (!_isCtl(buf, 0x83)) return null;
    return _parseInfo(d, buf, from, pingMs);
  }

  static ServerRecord? _parseInfo(GameDef d, Uint8List buf, Endpoint from, int pingMs) {
    final addr = _readZ(buf, 5, 64);
    if (addr == null) return null;
    final host = _readZ(buf, addr.$2, 128);
    if (host == null) return null;
    final map = _readZ(buf, host.$2, 64);
    if (map == null) return null;
    final pos = map.$2;
    if (pos + 3 > buf.length) return null;
    final players = buf[pos];
    final max = buf[pos + 1];
    final proto = buf[pos + 2];
    if (max == 0 && players == 0 && host.$1.isEmpty && map.$1.isEmpty) return null;
    return ServerRecord(
      name: host.$1.isNotEmpty ? host.$1 : '${from.host}:${from.port}',
      game: d.name,
      players: players,
      max: max,
      map: map.$1,
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      proto: proto,
      version: proto > 0 ? 'NQ $proto' : '',
      queryPort: from.port,
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    if (await liveClassic(c)) return;
    // the DarkPlaces ping counts from its own request, not from the silent NetQuake one
    c.sw.restart();
    await _dp.live(c);
  }

  /// Queries classic NetQuake CCREQ_SERVER_INFO / PLAYER_INFO / RULE_INFO; returns true if answered.
  static Future<bool> liveClassic(LiveContext c) async {
    final udp = c.udp;
    final w = c.sw;
    await udp.send(nqInfoReq);
    final info = await udp.receive(1500);
    if (info != null && _isCtl(info, 0x83)) {
      final ping = w.ms < 1 ? 1 : w.ms;
      final rec = _parseInfo(c.d, info, c.ep, ping);
      if (rec != null) {
        c.res.info = rec.copyWith(host: c.host, port: c.port);
        final want = rec.players > 32 ? 32 : rec.players;
        var playersComplete = true;
        for (var i = 0; i < want; i++) {
          await udp.send(nqPlayerReq(i));
          final pr = await udp.receive(400);
          if (pr == null || !_isCtl(pr, 0x84) || pr.length < 7) {
            playersComplete = false;
            break;
          }
          final nm = _readZ(pr, 6, 64);
          if (nm == null || nm.$2 + 12 > pr.length) {
            playersComplete = false;
            continue;
          }
          final bd = ByteData.sublistView(pr);
          final frags = bd.getInt32(nm.$2 + 4, Endian.little);
          final sec = bd.getInt32(nm.$2 + 8, Endian.little);
          final mins = sec >= 0 ? '${sec ~/ 60}m' : '';
          c.res.players.add(PlayerInfo(nm.$1, frags, mins));
        }
        if (playersComplete) {
          c.res.playersReceived = true;
        }
        var lastRule = '';
        for (var i = 0; i < 32; i++) {
          await udp.send(nqRuleReq(lastRule));
          final rr = await udp.receive(350);
          if (rr == null || !_isCtl(rr, 0x85) || rr.length <= 6) break;
          final rk = _readZ(rr, 5, 64);
          if (rk == null || rk.$1.isEmpty || rk.$1 == lastRule) break;
          final rv = _readZ(rr, rk.$2, 128);
          if (rv == null) break;
          c.res.rules.add((rk.$1, rv.$1));
          lastRule = rk.$1;
        }
        return true;
      }
    }
    return false;
  }
}
