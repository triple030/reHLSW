/// Teeworlds and DDNet, protocol 0.6 (02-queries rule 61c):
/// - Legacy vanilla request: ten bytes FF, "gie3" and a token byte; answer ten bytes FF, "inf3", then 0-terminated
///   fields (token, version, name, map, game type, flags, players, max players, clients, max clients, and 5 strings per client).
/// - DDNet extended request: "xe", 2 extra token bytes, 2 zero bytes, four bytes FF, "gie3", token byte;
///   answer ten bytes FF, "iext" (header + mapCrc + mapSize + extra + 6 strings per client) plus optional "iex+" chunks.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'desc_mode.dart' show sanitizeMode;
import 'family.dart';
import 'record.dart';

const int teeToken = 0x2A, teeMaxPacket = 4096, teeMaxClients = 128;
const int _teeExtExtra0 = 0x01, _teeExtExtra1 = 0x02;
const int teeExtToken = (_teeExtExtra0 << 16) | (_teeExtExtra1 << 8) | teeToken;
final Uint8List teeInfoRequest = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('gie3'), teeToken]);
final Uint8List teeInfoExtRequest = Uint8List.fromList([
  0x78,
  0x65,
  _teeExtExtra0,
  _teeExtExtra1,
  0x00,
  0x00,
  0xFF,
  0xFF,
  0xFF,
  0xFF,
  ...ascii.encode('gie3'),
  teeToken,
]);
final Uint8List _teeInfoHead = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('inf3')]);
final Uint8List _teeExtHead = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('iext')]);
final Uint8List _teeExtMoreHead = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('iex+')]);
final RegExp _teeBotNameRx = RegExp(r'^Bot_\d+$');

List<String> _splitTeeStrings(Uint8List raw, int startOffset, int maxParts) {
  final parts = <String>[];
  var start = startOffset;
  for (var i = start; i < raw.length && parts.length < maxParts; i++) {
    if (raw[i] == 0) {
      parts.add(utf8.decode(raw.sublist(start, i), allowMalformed: true));
      start = i + 1;
    }
  }
  return parts;
}

({List<PlayerInfo> players, List<bool> botFlags}) _parseTeeClients(
  List<String> parts,
  int startIdx,
  int stride, {
  int maxCount = teeMaxClients,
}) {
  final list = <PlayerInfo>[];
  final botFlags = <bool>[];
  for (var i = startIdx; i + stride - 1 < parts.length && list.length < maxCount; i += stride) {
    final name = TextSafe.clean(parts[i], 40);
    final clan = parts[i + 1].trim();
    final country = parts[i + 2].trim();
    final score = int.tryParse(parts[i + 3]) ?? 0;
    final isPlayer = parts[i + 4] != '0';
    list.add(PlayerInfo(name, score, '', team: isPlayer ? '' : 'Spectator'));
    botFlags.add(isPlayer && clan.isEmpty && country == '0' && _teeBotNameRx.hasMatch(name));
  }
  return (players: list, botFlags: botFlags);
}

({ServerRecord record, List<PlayerInfo> players, int botMatches, bool extended})? _parseTeeworldsDetailed(
  GameDef d,
  Uint8List raw,
  Endpoint from,
  int ping,
) {
  if (raw.length < 24 || raw.length > teeMaxPacket) return null;
  final isExt = startsWithBytes(raw, _teeExtHead);
  if (!isExt && !startsWithBytes(raw, _teeInfoHead)) return null;
  final headerCount = isExt ? 13 : 10;
  final stride = isExt ? 6 : 5;
  final parts = _splitTeeStrings(raw, _teeInfoHead.length, headerCount + teeMaxClients * stride);
  if (parts.length < headerCount) return null;
  final wantToken = isExt ? '$teeExtToken' : '$teeToken';
  if (parts[0] != wantToken) return null;
  int n(String s) => int.tryParse(s) ?? -1;
  final gameTypeIdx = isExt ? 6 : 4;
  final flagsIdx = isExt ? 7 : 5;
  final clientsIdx = isExt ? 10 : 8;
  final maxClientsIdx = isExt ? 11 : 9;
  final flags = n(parts[flagsIdx]), clients = n(parts[clientsIdx]), maxClients = n(parts[maxClientsIdx]);
  if (clients < 0 || clients > 1024 || maxClients < 0 || maxClients > 1024 || flags < 0) return null;
  final top = maxClients > clients ? maxClients : clients;
  final playerCount = clients < top ? clients : top;
  final playerCap = playerCount < teeMaxClients ? playerCount : teeMaxClients;
  final parsedClients = _parseTeeClients(parts, headerCount, stride, maxCount: playerCap);
  final botMatches = parsedClients.botFlags.where((b) => b).length;
  final bots = botMatches >= 2 ? botMatches.clamp(0, playerCount) : 0;
  final botsByServer = bots > 0 && parsedClients.players.length == playerCount;
  final cleanMode = sanitizeMode(d, TextSafe.clean(parts[gameTypeIdx], 64));
  final modeText = cleanMode.runes.length > 32 ? String.fromCharCodes(cleanMode.runes.take(32)) : cleanMode;
  final f = ServerRecord(
    name: TextSafe.clean(parts[2], 120),
    game: d.name,
    players: playerCount,
    max: maxClients,
    map: TextSafe.clean(parts[3], 64),
    pingMs: ping,
    host: from.host,
    port: from.port,
    password: flags & 1 != 0,
    mode: modeText,
    version: TextSafe.clean(parts[1], 32),
    queryPort: from.port,
    bots: bots,
    botsByServer: botsByServer,
    noExtra: !isExt,
    raw: ciMap<String>()
      ..['version'] = TextSafe.clean(parts[1], 32)
      ..['gametype'] = TextSafe.clean(parts[gameTypeIdx], 32),
  );
  return (record: f, players: parsedClients.players, botMatches: botMatches, extended: isExt);
}

({int packetNo, List<PlayerInfo> players, List<bool> botFlags})? _parseTeeworldsExtMore(Uint8List raw) {
  if (raw.length < 18 || raw.length > teeMaxPacket || !startsWithBytes(raw, _teeExtMoreHead)) return null;
  final parts = _splitTeeStrings(raw, _teeExtMoreHead.length, 3 + teeMaxClients * 6);
  if (parts.length < 3 || parts[0] != '$teeExtToken') return null;
  final packetNo = int.tryParse(parts[1]) ?? -1;
  if (packetNo < 1 || packetNo >= 64) return null;
  final parsed = _parseTeeClients(parts, 3, 6);
  return (packetNo: packetNo, players: parsed.players, botFlags: parsed.botFlags);
}

/// The record and the clients of one answer (`inf3` or DDNet `iext`); null when it is not one (wrong head or token, short, out of range).
(ServerRecord, List<PlayerInfo>)? parseTeeworldsFull(GameDef d, Uint8List raw, Endpoint from, int ping) {
  final parsed = _parseTeeworldsDetailed(d, raw, from, ping);
  return parsed == null ? null : (parsed.record, parsed.players);
}

ServerRecord? parseTeeworlds(GameDef d, Uint8List raw, Endpoint from, int ping) => parseTeeworldsFull(d, raw, from, ping)?.$1;

class TeeworldsFamily extends QueryFamily {
  @override
  String get name => 'teeworlds';
  @override
  List<Uint8List> probes(GameDef d) => [teeInfoExtRequest];
  @override
  List<Uint8List> lastProbes(GameDef d) => [teeInfoRequest];
  @override
  bool isFallbackAnswer(GameDef d, ServerRecord f) => f.noExtra;
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseTeeworlds(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    await c.udp.send(teeInfoExtRequest);
    c.sw.restart();
    ({ServerRecord record, List<PlayerInfo> players, int botMatches, bool extended})? base;
    final chunks = <int, ({List<PlayerInfo> players, List<bool> botFlags})>{};
    for (var i = 0; i < 4; i++) {
      if (c.cancel?.isCancelled ?? false) return;
      final pkt = await c.udp.receive(i == 0 ? 600 : 200);
      if (pkt == null) break;
      final parsed = _parseTeeworldsDetailed(c.d, pkt, c.ep, c.sw.ms);
      if (parsed != null) {
        base = parsed;
        break;
      }
      final early = _parseTeeworldsExtMore(pkt);
      if (early != null) {
        chunks.putIfAbsent(early.packetNo, () => (players: early.players, botFlags: early.botFlags));
      }
    }
    if (base == null) {
      if (c.cancel?.isCancelled ?? false) return;
      await c.udp.send(teeInfoRequest);
      c.sw.restart();
      final info = await c.udp.receive(1200);
      if (info == null) return;
      base = _parseTeeworldsDetailed(c.d, info, c.ep, c.sw.ms);
      if (base == null) return;
    }
    var record = base.record;
    final players = <PlayerInfo>[...base.players];
    var totalBots = base.botMatches;
    if (base.extended) {
      int collected() {
        var n = base!.players.length;
        for (final ch in chunks.values) {
          n += ch.players.length;
        }
        return n;
      }

      final playerCap = record.players < teeMaxClients ? record.players : teeMaxClients;
      for (var i = 0; i < 16 && collected() < playerCap; i++) {
        if (c.cancel?.isCancelled ?? false) break;
        final more = await c.udp.receive(200);
        if (more == null) break;
        final chunk = _parseTeeworldsExtMore(more);
        if (chunk == null) continue;
        chunks.putIfAbsent(chunk.packetNo, () => (players: chunk.players, botFlags: chunk.botFlags));
      }
      if (chunks.isNotEmpty) {
        final order = chunks.keys.toList()..sort();
        for (final k in order) {
          final ch = chunks[k]!;
          final room = playerCap - players.length;
          if (room <= 0) break;
          final take = ch.players.length <= room ? ch.players.length : room;
          for (var idx = 0; idx < take; idx++) {
            players.add(ch.players[idx]);
            if (ch.botFlags[idx]) totalBots++;
          }
          if (take < ch.players.length) break;
        }
        final bots = totalBots >= 2 ? totalBots.clamp(0, record.players) : 0;
        final botsByServer = bots > 0 && players.length == record.players;
        record = record.copyWith(bots: bots, botsByServer: botsByServer);
      }
    }
    final f = record.cleaned();
    c.res.info = f.copyWith(host: c.host, port: c.port, queryPort: c.qport);
    f.raw?.forEach((k, v) => c.res.rules.add((k, v)));
    c.res.players.addAll(players);
    c.res.playersReceived = true;
    c.res.playersTruncated = players.length < f.players;
  }
}
