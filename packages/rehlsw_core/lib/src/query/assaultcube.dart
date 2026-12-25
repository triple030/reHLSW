/// AssaultCube on game port + 1 (02-queries rule 61a): the ping int 1 echoed, then protocol, mode, players, minutes left,
/// map, description, max players, pong flags (bit 0 password); Cube compressed ints, strings one int a character.
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'cube.dart';
import 'family.dart';
import 'record.dart';

final Uint8List acubeRequest = Uint8List.fromList([0x01]);

const List<String> _acModes = [
  'Team Deathmatch', 'Coop Edit', 'Deathmatch', 'Survivor', 'Team Survivor', 'Capture the Flag', 'Pistol Frenzy',
  'Bot Team Deathmatch', 'Bot Deathmatch', 'Last Swiss Standing', 'One Shot One Kill', 'Team One Shot One Kill',
  'Bot One Shot One Kill', 'Hunt the Flag', 'Team Keep the Flag', 'Keep the Flag', 'Team Pistol Frenzy',
  'Team Last Swiss Standing', 'Bot Pistol Frenzy', 'Bot Last Swiss Standing', 'Bot Team Survivor', 'Bot Team One Shot One Kill',
];

/// A string of one int per character up to 0; the colour code 12 and the character after it dropped; [max] characters.
String acubeString(CubeReader r, int max) {
  final sb = StringBuffer();
  var n = 0, skip = false;
  while (true) {
    final v = r.readInt();
    if (v == 0) return sb.toString();
    if (++n > max) throw const PacketError('assaultcube string');
    if (skip) {
      skip = false;
    } else if (v == 12) {
      skip = true;
    } else if (v >= 32 && v < 256 && v != 127) {
      sb.writeCharCode(v);
    }
  }
}

ServerRecord? parseAssaultCube(GameDef d, Uint8List raw, Endpoint from, int ping) {
  if (raw.length < 8 || raw.length > cubeMaxPacket || raw[0] != 0x01 || from.port < 2) return null;
  final r = CubeReader(raw, 1);
  final proto = r.readInt(), mode = r.readInt(), players = r.readInt(), minutes = r.readInt();
  if (proto < 1000 || proto > 100000 || players < 0 || players > 1024) return null;
  final map = acubeString(r, 64), desc = acubeString(r, cubeMaxText);
  final max = r.readInt(), flags = r.readInt();
  if (max < 0 || max > 1024) return null;
  final top = max > players ? max : players;
  return ServerRecord(
    name: TextSafe.clean(desc, 120),
    game: d.name,
    players: players < top ? players : top,
    max: max,
    map: TextSafe.clean(map, 64),
    pingMs: ping,
    host: from.host,
    port: from.port - 1,
    password: flags & 1 != 0,
    proto: proto,
    mode: mode >= 0 && mode < _acModes.length ? _acModes[mode] : '',
    version: '${proto ~/ 1000}.${(proto % 1000) ~/ 100} (P$proto)',
    queryPort: from.port,
    raw: ciMap<String>()
      ..['protocol'] = '$proto'
      ..['minutes left'] = '$minutes',
  );
}

class AssaultCubeFamily extends QueryFamily {
  @override
  String get name => 'acube';
  @override
  List<Uint8List> probes(GameDef d) => [acubeRequest];
  @override
  int queryPort(GameDef d, int gamePort) => gamePort + 1;
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseAssaultCube(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    await c.udp.send(acubeRequest);
    c.sw.restart();
    final info = await c.udp.receive(1200);
    if (info == null) return;
    final f = parseSafe(this, c.d, info, c.ep, c.sw.ms);
    if (f == null) return;
    c.res.info = f.copyWith(host: c.host, port: c.port, queryPort: c.qport);
    c.res.protocol = f.proto;
    f.raw?.forEach((k, v) => c.res.rules.add((k, v)));
  }
}
