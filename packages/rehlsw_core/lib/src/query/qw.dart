/// QuakeWorld: "status 23" (02-queries qw).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'goldsrc.dart' show ff4;
import 'record.dart';

final Uint8List qwStatus = concatBytes([ff4, latin1Bytes('status 23\n')]);
final RegExp _playerLine = RegExp(r'^(\d+) (-?\d+) (\d+) (\d+) "(.*?)"');

String _qwText(String s) => decodeQuakeCharset(rawText(s, RawText.quake));
Map<String, String> _qwKeyVals(String s) => keyVals(s)..updateAll((_, v) => _qwText(v));

bool _isQwBotName(String name) {
  final t = name.trim().toUpperCase();
  return t.startsWith('BOT:') || t.startsWith('[BOT]');
}

({List<PlayerInfo> players, int bots, bool botsByServer}) _parseQwPlayers(
  Iterable<String> lines, {
  required int pingMs,
  required String host,
}) {
  final players = <PlayerInfo>[];
  var bots = 0;
  var namedBots = 0;
  for (final ln in lines.take(1024)) {
    final m = _playerLine.firstMatch(ln);
    if (m == null) continue;
    final name = _qwText(m.group(5)!);
    final score = TextSafe.toInt(m.group(2));
    final ping = m.group(4)!;
    players.add(PlayerInfo(name, score, ping));
    final isNamedBot = _isQwBotName(name);
    if (ping == '0' || isNamedBot) {
      bots++;
      if (isNamedBot) namedBots++;
    }
  }
  final remote = pingMs > 0 && host != '127.0.0.1' && host != '::1';
  final botsByServer = bots > 0 && (namedBots == bots || (bots == players.length && remote));
  return (players: players, bots: bots, botsByServer: botsByServer);
}

class QuakeWorldFamily extends QueryFamily {
  @override
  String get name => 'qw';
  @override
  List<Uint8List> probes(GameDef d) => [qwStatus];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length < 8 || r[4] != 0x6E) return null;
    final ls = latin1Of(r, 5).split('\n');
    final kq = _qwKeyVals(ls[0]);
    final parsed = _parseQwPlayers(ls.skip(1), pingMs: pingMs, host: from.host);
    return ServerRecord(
      name: sOf(kq, 'hostname'),
      game: d.name,
      players: parsed.players.length,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'map'),
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      password: iOf(kq, 'needpass') > 0,
      folder: sOf(kq, '*gamedir'),
      mode: sOf(kq, 'mode'),
      bots: parsed.bots,
      botsByServer: parsed.botsByServer,
      version: sOf(kq, '*version'),
      desc: sOf(kq, '*gamedir'),
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    await c.udp.send(qwStatus);
    final fa = [0];
    final pk = await collect(
      c.udp,
      400,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (x) => x.length > 8 && x[4] == 0x6E,
    );
    Uint8List? t;
    for (final x in pk) {
      if (x.length > 8 && x[4] == 0x6E) {
        t = x;
        break;
      }
    }
    if (t == null) return;
    final ls = latin1Of(t, 5).split('\n');
    final kq = _qwKeyVals(ls[0]);
    for (final (k, v) in keyValPairs(ls[0])) {
      res.rules.add((k, _qwText(v)));
    }
    final parsed = _parseQwPlayers(ls.skip(1), pingMs: fa[0], host: c.ip);
    res.players.addAll(parsed.players);
    res.playersReceived = true;
    res.info = ServerRecord(
      name: sOf(kq, 'hostname'),
      game: c.d.name,
      players: parsed.players.length,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'map'),
      pingMs: fa[0],
      host: c.host,
      port: c.port,
      password: iOf(kq, 'needpass') > 0,
      folder: sOf(kq, '*gamedir'),
      // rule 38: `mode` as in the list, else the folder
      mode: sOf(kq, 'mode').isNotEmpty ? sOf(kq, 'mode') : sOf(kq, '*gamedir'),
      bots: parsed.bots,
      botsByServer: parsed.botsByServer,
      queryPort: c.qport,
    );
  }
}
