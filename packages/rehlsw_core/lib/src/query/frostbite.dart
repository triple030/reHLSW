/// Frostbite TCP query protocol (Battlefield 3, Battlefield: Bad Company 2) via unauthenticated `serverInfo` and `listPlayers all`.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/ip.dart' show parseIPv4;
import '../common/text.dart';
import '../rcon/rcon_client.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const int frostbiteQueryTimeoutMs = 3000, frostbiteMaxPacket = 512 * 1024;

Future<List<String>?> _frostbiteAsk(TcpLink t, Clock clock, int seq, List<String> words, List<int> buf) async {
  await t.write(RconClient.frostbitePacket(seq, words));
  final until = clock.nowMs() + frostbiteQueryTimeoutMs;
  Future<Uint8List?> readExact(int n) async {
    while (buf.length < n) {
      final left = until - clock.nowMs();
      if (left <= 0) return null;
      final chunk = await t.read(4096, left);
      if (chunk == null || chunk.isEmpty) return null;
      buf.addAll(chunk);
      if (buf.length > frostbiteMaxPacket) return null;
    }
    final out = Uint8List.fromList(buf.sublist(0, n));
    buf.removeRange(0, n);
    return out;
  }

  final hdrBytes = await readExact(12);
  if (hdrBytes == null) return null;
  final hdr = ByteData.sublistView(hdrBytes);
  final total = hdr.getUint32(4, Endian.little);
  final count = hdr.getUint32(8, Endian.little);
  if (total < 12 || total > frostbiteMaxPacket || count > 4096) return null;
  final body = await readExact(total - 12);
  if (body == null) return null;
  final out = <String>[];
  var off = 0;
  for (var i = 0; i < count; i++) {
    if (off + 4 > body.length) return null;
    final len = ByteData.sublistView(body, off, off + 4).getUint32(0, Endian.little);
    off += 4;
    if (len > body.length - off) return null;
    out.add(utf8.decode(Uint8List.sublistView(body, off, off + len), allowMalformed: true));
    off += len + 1;
  }
  return out;
}

/// Parses Frostbite `serverInfo` response words into a [ServerRecord] and rules.
(ServerRecord, List<(String, String)>)? parseFrostbiteServerInfo(
  GameDef d,
  List<String> words,
  Endpoint from,
  int pingMs, {
  int? gamePort,
  int? queryPort,
}) {
  if (words.length < 6 || words[0] != 'OK') return null;
  final name = TextSafe.clean(words[1], 128);
  final players = (tryInt(words[2]) ?? 0).clamp(0, 10000);
  final max = (tryInt(words[3]) ?? 0).clamp(0, 10000);
  final mode = tableMode(d, TextSafe.clean(words[4], 64));
  final map = TextSafe.clean(words[5], 64);
  final rules = <(String, String)>[];
  var pw = false;
  var version = '';
  if (words.length >= 8) {
    rules
      ..add(('roundsPlayed', words[6]))
      ..add(('roundsTotal', words[7]));
  }
  // Skip variable team-score count block (index 8: numTeams, then numTeams scores, then targetScore).
  var idx = 8;
  if (idx < words.length) {
    final teamCount = tryInt(words[idx]);
    if (teamCount != null && teamCount >= 0 && teamCount <= 16 && idx + 1 + teamCount + 1 <= words.length) {
      idx += 1 + teamCount + 1;
    }
  }
  // Remaining tail fields (BF3/BC2): onlineState, ranked, punkBuster, hasGamePassword, serverUpTime, roundTime, ...
  if (idx < words.length) rules.add(('onlineState', words[idx++]));
  if (idx < words.length) rules.add(('ranked', words[idx++]));
  if (idx < words.length) rules.add(('punkbuster', words[idx++]));
  if (idx < words.length) {
    final hp = words[idx++];
    pw = hp.toLowerCase() == 'true' || hp == '1';
    rules.add(('password', hp));
  }
  if (idx < words.length) rules.add(('uptime', words[idx++]));
  if (idx < words.length) rules.add(('roundTime', words[idx++]));
  // BF3 includes gameIpAndPort and punkBusterVersion/joinQueue/region/version later in tail.
  int? parsedGamePort;
  for (final w in words.skip(idx)) {
    if (parsedGamePort == null) {
      final colon = w.lastIndexOf(':');
      if (colon >= 0) {
        final h = w.substring(0, colon);
        final p = tryInt(w.substring(colon + 1));
        if (p != null && p >= 1 && p <= 65535 && (h.isEmpty || parseIPv4(h) != null)) {
          parsedGamePort = p;
        }
      }
    }
    if (RegExp(r'^\d{5,8}$').hasMatch(w) && version.isEmpty) {
      version = w;
    }
  }
  final resolvedPort = parsedGamePort ?? gamePort ?? from.port;
  final resolvedQueryPort = queryPort ?? from.port;
  return (
    ServerRecord(
      name: name,
      game: d.name,
      players: players,
      max: max,
      map: map,
      mode: mode,
      password: pw,
      version: version,
      pingMs: pingMs,
      host: from.host,
      port: resolvedPort,
      queryPort: resolvedQueryPort,
    ),
    rules,
  );
}

List<PlayerInfo>? _parseFrostbitePlayersOrNull(List<String> words) {
  if (words.length < 3 || words[0] != 'OK') return null;
  final nCols = tryInt(words[1]) ?? 0;
  if (nCols <= 0 || nCols > 32 || 2 + nCols >= words.length) return null;
  final cols = [for (var i = 0; i < nCols; i++) words[2 + i].toLowerCase()];
  final nPlayers = tryInt(words[2 + nCols]);
  if (nPlayers == null || nPlayers < 0 || nPlayers > 1024 || 3 + nCols + nPlayers * nCols > words.length) {
    return null;
  }
  var off = 3 + nCols;
  final nameCol = cols.indexOf('name');
  final scoreCol = cols.indexOf('score');
  final killsCol = cols.indexOf('kills');
  final pingCol = cols.indexOf('ping');
  if (nameCol < 0) return null;
  final out = <PlayerInfo>[];
  for (var p = 0; p < nPlayers; p++) {
    final name = TextSafe.clean(words[off + nameCol], 64);
    final score = scoreCol >= 0 ? (tryInt(words[off + scoreCol]) ?? 0) : (killsCol >= 0 ? (tryInt(words[off + killsCol]) ?? 0) : 0);
    final ping = pingCol >= 0 ? '${words[off + pingCol]}ms' : '';
    if (name.isNotEmpty) out.add(PlayerInfo(name, score, ping));
    off += nCols;
  }
  return out;
}

/// Parses Frostbite `listPlayers all` response words into [PlayerInfo] rows.
List<PlayerInfo> parseFrostbitePlayers(List<String> words) => _parseFrostbitePlayersOrNull(words) ?? const [];

class FrostbiteFamily extends QueryFamily {
  @override
  String get name => 'frostbite';

  @override
  bool get usesUdp => false;

  @override
  int queryPort(GameDef d, int gamePort) => switch (d.key) {
        'battlefield_bc2' when gamePort == 19567 => 48888,
        'battlefield3' || 'battlefield4' when gamePort == 25200 => 47200,
        _ => gamePort,
      };

  @override
  List<Uint8List> probes(GameDef d) => const [];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => null;

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final t0 = env.clock.nowMs();
    final t = await env.net.tcp(ep.host, ep.port, frostbiteQueryTimeoutMs);
    if (t == null) return null;
    try {
      final buf = <int>[];
      final words = await _frostbiteAsk(t, env.clock, 1, const ['serverInfo'], buf);
      if (words == null) return null;
      final ms = env.clock.nowMs() - t0;
      return parseFrostbiteServerInfo(d, words, ep, ms < 1 ? 1 : ms)?.$1.cleaned();
    } finally {
      t.close();
    }
  }

  @override
  Future<void> live(LiveContext c) async {
    final t0 = c.env.clock.nowMs();
    final t = await c.env.net.tcp(c.ip, c.qport, frostbiteQueryTimeoutMs);
    if (t == null) return;
    try {
      final buf = <int>[];
      final words = await _frostbiteAsk(t, c.env.clock, 1, const ['serverInfo'], buf);
      if (words == null) return;
      final ms = c.env.clock.nowMs() - t0;
      final parsed = parseFrostbiteServerInfo(
        c.d,
        words,
        c.ep,
        ms < 1 ? 1 : ms,
        gamePort: c.port,
        queryPort: c.qport,
      );
      if (parsed == null) return;
      c.res.info = parsed.$1.cleaned();
      c.res.rules.addAll(parsed.$2);
      final plWords = await _frostbiteAsk(t, c.env.clock, 2, const ['listPlayers', 'all'], buf);
      final parsedPlayers = plWords == null ? null : _parseFrostbitePlayersOrNull(plWords);
      if (parsedPlayers != null) {
        c.res.players = parsedPlayers;
        c.res.playersReceived = true;
      } else if (parsed.$1.players == 0) {
        c.res.playersReceived = true;
      }
    } finally {
      t.close();
    }
  }
}
