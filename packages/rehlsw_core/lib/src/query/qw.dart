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
final RegExp _countLine = RegExp(r'^\d+ -?\d+ \d+ \d+ "');
final RegExp _playerLine = RegExp(r'^(\d+) (-?\d+) (\d+) (\d+) "(.*?)"');

class QuakeWorldFamily extends QueryFamily {
  @override
  String get name => 'qw';
  @override
  List<Uint8List> probes(GameDef d) => [qwStatus];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length < 8 || r[4] != 0x6E) return null;
    final ls = latin1Of(r, 5).split('\n');
    final kq = rawKeyVals(ls[0], RawText.quake);
    var np = 0;
    for (final ln in ls.skip(1).take(1024)) {
      if (_countLine.hasMatch(ln)) np++;
    }
    return ServerRecord(
      name: sOf(kq, 'hostname'),
      game: d.name,
      players: np,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'map'),
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      password: iOf(kq, 'needpass') > 0,
      mode: sOf(kq, 'mode'),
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
    final kq = rawKeyVals(ls[0], RawText.quake);
    final parts = ls[0].split(r'\');
    for (var i = 1; i + 1 < parts.length; i += 2) {
      res.rules.add((parts[i], rawText(parts[i + 1], RawText.quake)));
    }
    for (final ln in ls.skip(1).take(1024)) {
      final m = _playerLine.firstMatch(ln);
      if (m != null) res.players.add(PlayerInfo(rawText(m.group(5)!, RawText.quake), TextSafe.toInt(m.group(2)), m.group(4)!));
    }
    res.info = ServerRecord(
      name: sOf(kq, 'hostname'),
      game: c.d.name,
      players: res.players.length,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'map'),
      pingMs: fa[0],
      host: c.host,
      port: c.port,
      password: iOf(kq, 'needpass') > 0,
      // rule 38: `mode` as in the list, else the folder
      mode: sOf(kq, 'mode').isNotEmpty ? sOf(kq, 'mode') : sOf(kq, '*gamedir'),
      queryPort: c.qport,
    );
  }
}
