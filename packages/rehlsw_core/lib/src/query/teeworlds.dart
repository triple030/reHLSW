/// Teeworlds and DDNet, protocol 0.6 (02-queries rule 61c): ten bytes FF, "gie3" and a token byte; the answer ten bytes FF,
/// "inf3", then texts ended by 0: token, version, name, map, game type, flags (bit 0 password), players, max players,
/// clients, max clients, and per client name, clan, country, score, is player.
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
final Uint8List teeInfoRequest = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('gie3'), teeToken]);
final Uint8List _teeInfoHead = Uint8List.fromList([...List.filled(10, 0xFF), ...ascii.encode('inf3')]);
final RegExp _teeBotNameRx = RegExp(r'^Bot_\d+$');

/// The record and the clients of one answer; null when it is not one (wrong head or token, short, out of range).
(ServerRecord, List<PlayerInfo>)? parseTeeworldsFull(GameDef d, Uint8List raw, Endpoint from, int ping) {
  if (raw.length < 24 || raw.length > teeMaxPacket || !startsWithBytes(raw, _teeInfoHead)) return null;
  final parts = <String>[];
  var start = _teeInfoHead.length;
  for (var i = start; i < raw.length && parts.length < 10 + teeMaxClients * 5; i++) {
    if (raw[i] == 0) {
      parts.add(utf8.decode(raw.sublist(start, i), allowMalformed: true));
      start = i + 1;
    }
  }
  if (parts.length < 10 || parts[0] != '$teeToken') return null;
  int n(String s) => int.tryParse(s) ?? -1;
  final flags = n(parts[5]), clients = n(parts[8]), maxClients = n(parts[9]);
  if (clients < 0 || clients > 1024 || maxClients < 0 || maxClients > 1024 || flags < 0) return null;
  final list = <PlayerInfo>[];
  var botMatches = 0;
  for (var i = 10; i + 4 < parts.length && list.length < teeMaxClients; i += 5) {
    final name = TextSafe.clean(parts[i], 40);
    final clan = parts[i + 1].trim();
    final country = parts[i + 2].trim();
    final score = int.tryParse(parts[i + 3]) ?? 0;
    final isPlayer = parts[i + 4] != '0';
    list.add(PlayerInfo(name, score, '', team: isPlayer ? '' : 'Spectator'));
    if (isPlayer && clan.isEmpty && country == '0' && _teeBotNameRx.hasMatch(name)) {
      botMatches++;
    }
  }
  final top = maxClients > clients ? maxClients : clients;
  final playerCount = clients < top ? clients : top;
  final bots = botMatches >= 2 ? botMatches.clamp(0, playerCount) : 0;
  final botsByServer = bots > 0 && list.length == playerCount;
  final cleanMode = sanitizeMode(d, TextSafe.clean(parts[4], 64));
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
    raw: ciMap<String>()
      ..['version'] = TextSafe.clean(parts[1], 32)
      ..['gametype'] = TextSafe.clean(parts[4], 32),
  );
  return (f, list);
}

ServerRecord? parseTeeworlds(GameDef d, Uint8List raw, Endpoint from, int ping) => parseTeeworldsFull(d, raw, from, ping)?.$1;

class TeeworldsFamily extends QueryFamily {
  @override
  String get name => 'teeworlds';
  @override
  List<Uint8List> probes(GameDef d) => [teeInfoRequest];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseTeeworlds(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    await c.udp.send(teeInfoRequest);
    c.sw.restart();
    final info = await c.udp.receive(1200);
    if (info == null) return;
    final x = parseTeeworldsFull(c.d, info, c.ep, c.sw.ms);
    if (x == null) return;
    final f = x.$1.cleaned();
    c.res.info = f.copyWith(host: c.host, port: c.port, queryPort: c.qport);
    f.raw?.forEach((k, v) => c.res.rules.add((k, v)));
    c.res.players.addAll(x.$2);
    c.res.playersReceived = true;
  }
}
