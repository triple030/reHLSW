/// Minecraft Bedrock: RakNet unconnected ping and pong (02-queries mcpe).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'family.dart';
import 'mc.dart' show mcPlain;
import 'record.dart';
import 'transport.dart';

final Uint8List rakMagic = hexBytes('00ffff00fefefefefdfdfdfd12345678');

/// 0x01, time (8 bytes big endian), the magic, client id 0.
Uint8List bedrockPing(int timeMs) {
  final b = Uint8List(33);
  b[0] = 0x01;
  final t = timeMs & 0xFFFFFFFF;
  for (var i = 0; i < 8; i++) {
    b[1 + i] = i < 4 ? 0 : (t >> (8 * (7 - i))) & 0xFF;
  }
  b.setRange(9, 25, rakMagic);
  return b;
}

List<String>? _fields(Uint8List r) {
  if (r.length < 40 || r[0] != 0x1C) return null;
  var n = (r[33] << 8) | r[34];
  if (35 + n > r.length) n = r.length - 35;
  return utf8Of(r, 35, 35 + n).split(';');
}

ServerRecord? parseBedrock(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  final p = _fields(r);
  if (p == null || p.length < 6 || (p[0] != 'MCPE' && p[0] != 'MCEE')) return null;
  final on = tryInt(p[4]) ?? 0, mx = tryInt(p[5]) ?? 0, proto = tryInt(p[2]) ?? 0;
  return ServerRecord(
    name: mcPlain(p[1]),
    game: d.name,
    players: on,
    max: mx,
    map: p.length > 7 ? mcPlain(p[7]) : '',
    pingMs: pingMs,
    host: from.host,
    port: from.port,
    proto: proto,
    mode: p.length > 8 ? p[8] : '',
    queryPort: from.port,
    version: p[3] + (proto > 0 ? ' (P$proto)' : ''),
  );
}

const List<String> _ruleNames = [
  'edition', 'motd', 'protocol', 'version', 'online', 'max', 'server id', 'level name', 'game mode',
  'game mode id', 'port IPv4', 'port IPv6',
];

List<(String, String)> bedrockRules(Uint8List r) {
  final p = _fields(r);
  if (p == null) return [];
  return [for (var i = 0; i < p.length && i < _ruleNames.length; i++) (_ruleNames[i], p[i])];
}

class MinecraftBedrockFamily extends QueryFamily {
  MinecraftBedrockFamily(this.clock);
  final Clock? clock;
  @override
  String get name => 'mcpe';
  @override
  List<Uint8List> probes(GameDef d) => [bedrockPing(clock?.nowMs() ?? 0)];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseBedrock(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    await c.udp.send(bedrockPing(c.env.clock.nowMs()));
    final fa = [0];
    final pk = await collect(c.udp, 300, sw: c.sw, first: fa);
    for (final b in pk) {
      if (b.length > 40 && b[0] == 0x1C) {
        c.res.info = parseSafe(this, c.d, b, c.ep, fa[0]);
        c.res.rules.addAll(bedrockRules(b));
        return;
      }
    }
  }
}
