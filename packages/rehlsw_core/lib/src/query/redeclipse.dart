/// Red Eclipse 2 on game port + 1 (02-queries rule 61b): the ping int 1 echoed, players, the count of numbers, the
/// numbers (game version, mode, mutators, seconds left, max players, master mode, 2 more, version major, minor, patch, ...),
/// map, description, branch, then the player names; Cube compressed ints and strings.
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'cube.dart';
import 'family.dart';
import 'record.dart';

final Uint8List reclRequest = Uint8List.fromList([0x01]);

const List<String> _reModes = ['Demo', 'Editing', 'Deathmatch', 'Capture the Flag', 'Defend and Control', 'Bomber Ball', 'Speedrun'];

/// The record and the player names of one answer; null when it is not one.
(ServerRecord, List<String>)? parseRedEclipseFull(GameDef d, Uint8List raw, Endpoint from, int ping) {
  if (raw.length < 8 || raw.length > cubeMaxPacket || raw[0] != 0x01 || from.port < 2) return null;
  final r = CubeReader(raw, 1);
  final players = r.readInt(), n = r.readInt();
  if (players < 0 || players > 1024 || n < 6 || n > 32) return null;
  final a = [for (var i = 0; i < n; i++) r.readInt()];
  final map = r.readStr(64), desc = r.readStr(cubeMaxText);
  final branch = r.more ? r.readStr(32) : '';
  final names = <String>[];
  for (var i = 0; i < players && i < cubeMaxPlayers && r.more; i++) {
    names.add(TextSafe.clean(r.readStr(40), 40));
  }
  final gameVersion = a[0], mode = a[1], max = a[4], mm = a[5];
  if (gameVersion < 1 || gameVersion > 100000 || max < 0 || max > 1024) return null;
  final version = n >= 11 ? '${a[8]}.${a[9]}.${a[10]}' : '';
  final top = max > players ? max : players;
  final f = ServerRecord(
    name: TextSafe.clean(desc, 120),
    game: d.name,
    players: players < top ? players : top,
    max: max,
    map: TextSafe.clean(map, 64),
    pingMs: ping,
    host: from.host,
    port: from.port - 1,
    password: mm == 4,
    proto: gameVersion,
    mode: mode >= 0 && mode < _reModes.length ? _reModes[mode] : '',
    version: version.isEmpty ? 'P$gameVersion' : '$version (P$gameVersion)',
    queryPort: from.port,
    raw: ciMap<String>()
      ..['protocol'] = '$gameVersion'
      ..['mastermode'] = cubeMasterMode(mm)
      ..['branch'] = TextSafe.clean(branch, 32),
  );
  return (f, names);
}

ServerRecord? parseRedEclipse(GameDef d, Uint8List raw, Endpoint from, int ping) => parseRedEclipseFull(d, raw, from, ping)?.$1;

class RedEclipseFamily extends QueryFamily {
  @override
  String get name => 'recl';
  @override
  List<Uint8List> probes(GameDef d) => [reclRequest];
  @override
  int queryPort(GameDef d, int gamePort) => gamePort + 1;
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseRedEclipse(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    await c.udp.send(reclRequest);
    c.sw.restart();
    final info = await c.udp.receive(1200);
    if (info == null) return;
    (ServerRecord, List<String>)? x;
    try {
      x = parseRedEclipseFull(c.d, info, c.ep, c.sw.ms);
    } on PacketError {
      return;
    }
    if (x == null) return;
    final f = x.$1.cleaned();
    c.res.info = f.copyWith(host: c.host, port: c.port, queryPort: c.qport);
    c.res.protocol = f.proto;
    f.raw?.forEach((k, v) => c.res.rules.add((k, v)));
    for (final n in x.$2) {
      c.res.players.add(PlayerInfo(n, 0, ''));
    }
    c.res.playersReceived = true;
  }
}
