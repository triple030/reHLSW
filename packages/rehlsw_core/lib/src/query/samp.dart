/// SA-MP / open.mp UDP query protocol (`SAMP` + IPv4 + port LE + opcode i/r/d/c).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/ip.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';

const int sampTimeoutMs = 2000;

/// Builds a 11-byte SA-MP query packet for [ip]:[port] with [opcode] ('i', 'r', 'd', 'c').
Uint8List sampPacket(String ip, int port, int opcode) {
  final addr = parseIPv4(ip) ?? const [0, 0, 0, 0];
  return Uint8List.fromList([
    0x53, 0x41, 0x4D, 0x50, // "SAMP"
    addr[0], addr[1], addr[2], addr[3],
    port & 0xFF, (port >> 8) & 0xFF,
    opcode & 0xFF,
  ]);
}

bool _isSampHeader(Uint8List r, int opcode) =>
    r.length >= 11 && r[0] == 0x53 && r[1] == 0x41 && r[2] == 0x4D && r[3] == 0x50 && r[10] == opcode;

String _readStr32(ByteReader rd, int maxLen) {
  if (rd.left < 4) return '';
  final n = rd.u32le();
  if (n > rd.left) return '';
  final b = rd.b.sublist(rd.pos, rd.pos + n);
  rd.skip(n);
  return TextSafe.clean(_decodeSamp(b), maxLen);
}

String _readStr8(ByteReader rd, int maxLen) {
  if (rd.left < 1) return '';
  final n = rd.u8();
  if (n > rd.left) return '';
  final b = rd.b.sublist(rd.pos, rd.pos + n);
  rd.skip(n);
  return TextSafe.clean(_decodeSamp(b), maxLen);
}

String _decodeSamp(List<int> b) {
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}

/// Parses a SA-MP info (`'i'`) packet into a [ServerRecord].
ServerRecord? parseSampInfo(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  if (!_isSampHeader(r, 0x69) || r.length < 16) return null;
  final rd = ByteReader(r)..skip(11);
  final pw = rd.u8() != 0;
  final players = rd.u16le();
  final max = rd.u16le();
  final host = _readStr32(rd, 128);
  final mode = _readStr32(rd, 64);
  final lang = _readStr32(rd, 64);
  return ServerRecord(
    name: host,
    game: d.name,
    players: players,
    max: max,
    map: lang,
    pingMs: pingMs,
    host: from.host,
    port: from.port,
    queryPort: from.port,
    password: pw,
    mode: mode,
  );
}

/// Parses a SA-MP rules (`'r'`) packet into (key, value) pairs.
List<(String, String)> parseSampRules(Uint8List r) {
  if (!_isSampHeader(r, 0x72) || r.length < 13) return const [];
  final rd = ByteReader(r)..skip(11);
  final count = rd.u16le().clamp(0, 256);
  final out = <(String, String)>[];
  for (var i = 0; i < count && rd.left >= 2; i++) {
    final k = _readStr8(rd, 64);
    final v = _readStr8(rd, 128);
    if (k.isNotEmpty) out.add((k, v));
  }
  return out;
}

/// Parses a SA-MP detailed (`'d'`) or basic (`'c'`) player list packet.
List<PlayerInfo> parseSampPlayers(Uint8List r) {
  if (r.length < 13) return const [];
  final detailed = _isSampHeader(r, 0x64);
  final basic = !detailed && _isSampHeader(r, 0x63);
  if (!detailed && !basic) return const [];
  final rd = ByteReader(r)..skip(11);
  final count = rd.u16le().clamp(0, 1000);
  final out = <PlayerInfo>[];
  for (var i = 0; i < count; i++) {
    if (detailed) {
      if (rd.left < 10) break;
      rd.u8(); // player id
      final name = _readStr8(rd, 64);
      if (rd.left < 8) break;
      final rawScore = rd.u32le();
      final score = rawScore >= 0x80000000 ? rawScore - 0x100000000 : rawScore;
      final ping = rd.u32le();
      out.add(PlayerInfo(name, score, '${ping}ms'));
    } else {
      if (rd.left < 5) break;
      final name = _readStr8(rd, 64);
      if (rd.left < 4) break;
      final rawScore = rd.u32le();
      final score = rawScore >= 0x80000000 ? rawScore - 0x100000000 : rawScore;
      out.add(PlayerInfo(name, score, ''));
    }
  }
  return out;
}

class SampFamily extends QueryFamily {
  @override
  String get name => 'samp';

  @override
  List<Uint8List> probes(GameDef d) => [sampPacket('0.0.0.0', 7777, 0x69)];

  @override
  List<Uint8List> probesFor(GameDef d, Endpoint ep) => [sampPacket(ep.host, ep.port, 0x69)];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseSampInfo(d, r, from, pingMs);

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final u = await env.net.udp(ep.host, ep.port);
    if (u == null) return null;
    try {
      final t0 = env.clock.nowMs();
      await u.send(sampPacket(ep.host, ep.port, 0x69));
      final p = await u.receive(sampTimeoutMs);
      if (p == null) return null;
      final ms = env.clock.nowMs() - t0;
      return parseSampInfo(d, p, ep, ms < 1 ? 1 : ms)?.cleaned();
    } finally {
      u.close();
    }
  }

  @override
  Future<void> live(LiveContext c) async {
    final ep = Endpoint(c.ip, c.qport);
    final u = c.udp;
    final t0 = c.env.clock.nowMs();
    await u.send(sampPacket(ep.host, ep.port, 0x69));
    final infoPkt = await u.receive(sampTimeoutMs);
    if (infoPkt == null) return;
    final ms = c.env.clock.nowMs() - t0;
    final parsed = parseSampInfo(c.d, infoPkt, ep, ms < 1 ? 1 : ms);
    if (parsed == null) return;
    var info = parsed;

    await u.send(sampPacket(ep.host, ep.port, 0x72));
    final rulesPkt = await u.receive(sampTimeoutMs);
    if (rulesPkt != null) {
      final rules = parseSampRules(rulesPkt);
      c.res.rules.addAll(rules);
      for (final (k, v) in rules) {
        if (k.toLowerCase() == 'version' && info.version.isEmpty) {
          info = info.copyWith(version: v);
        } else if (k.toLowerCase() == 'mapname' && v.isNotEmpty) {
          info = info.copyWith(map: v);
        }
      }
    }

    if (info.players > 0 && info.players <= 100) {
      await u.send(sampPacket(ep.host, ep.port, 0x64));
      final plPkt = await u.receive(sampTimeoutMs);
      if (plPkt != null) {
        c.res.players = parseSampPlayers(plPkt);
      }
    }
    c.res.info = info.cleaned();
  }
}
