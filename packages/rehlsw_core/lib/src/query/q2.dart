/// Quake 2: "status" (02-queries q2).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'goldsrc.dart' show ff4;
import 'record.dart';

final Uint8List q2Status = concatBytes([ff4, latin1Bytes('status\n')]);
final RegExp _playerLine = RegExp(r'^(-?\d+) (-?\d+) "(.*)"');
final RegExp _q2VersionLikeRx = RegExp(r'^v?\d+\.\d+', caseSensitive: false);
final RegExp _q2ProVerRx = RegExp(r'^q2pro(?:ded)?\s+(r[\w~.+\-]+|v\d+\.\d+[\w~.+\-]*)(?=\s|$)', caseSensitive: false);
final RegExp _q2DosVerRx = RegExp(r'^q2dos\s+(\d+\.\d+[\w~.+\-]*)(?=\s|$)', caseSensitive: false);
final RegExp _q2R1VerRx = RegExp(r'^R1Q2\s+(b\d+[\w.+\-]*)(?=\s|$)', caseSensitive: false);
final RegExp _q2YamagiVerRx = RegExp(r'^Yamagi Quake II\s+(v?[\d.]+[\w.+\-]*)(?=\s|$)', caseSensitive: false);
final RegExp _q2ClassicVerRx = RegExp(
  r'^(\d+\.\d+[\w.+\-]*)\s+(?:i386|x86|x86_64|amd64|arm\w*|Win32|Linux)(?=\s|$)',
  caseSensitive: false,
);

/// Cleans recognized Quake 2 engine compiler banners for list and filter display
/// while preserving version suffixes (`~6ac4e22`, `+r0.16`). Unrecognized strings stay untouched.
String cleanQ2Version(String version) {
  final v = version.trim();
  if (v.isEmpty) return version;
  final mPro = _q2ProVerRx.firstMatch(v);
  if (mPro != null) return 'Q2PRO ${mPro.group(1)}';
  final mDos = _q2DosVerRx.firstMatch(v);
  if (mDos != null) return 'Q2DOS ${mDos.group(1)}';
  final mR1 = _q2R1VerRx.firstMatch(v);
  if (mR1 != null) return 'R1Q2 ${mR1.group(1)}';
  final mYam = _q2YamagiVerRx.firstMatch(v);
  if (mYam != null) return 'Yamagi Q2 ${mYam.group(1)}';
  final mClassic = _q2ClassicVerRx.firstMatch(v);
  if (mClassic != null) return mClassic.group(1)!;
  return version;
}

String _q2Text(String s) => decodeQuakeCharset(rawText(s, RawText.quake));
Map<String, String> _q2KeyVals(String s) => keyVals(s)..updateAll((_, v) => _q2Text(v));

String _q2Mode(GameDef d, Map<String, String> kq) {
  final gn = sOf(kq, 'gamename').trim();
  if (gn.isEmpty) return '';
  final gd = sOf(kq, 'gamedir').trim();
  if (gd.isNotEmpty && gn.toLowerCase() == gd.toLowerCase()) return '';
  if (_q2VersionLikeRx.hasMatch(gn)) return '';
  if (gn.toLowerCase() == 'baseq2') return '';
  return tableMode(d, gn);
}

class Quake2Family extends QueryFamily {
  @override
  String get name => 'q2';
  @override
  List<Uint8List> probes(GameDef d) => [q2Status];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length < 12 || r[4] != 0x70) return null;
    final ls = latin1Of(r, 4).split('\n');
    if (ls.length < 2 || ls[0] != 'print') return null;
    final kq = _q2KeyVals(ls[1]);
    final np = ls.skip(2).where((l) => l.contains('"')).length;
    return ServerRecord(
      name: sOf(kq, 'hostname'),
      game: d.name,
      players: np,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'mapname'),
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      password: iOf(kq, 'needpass') > 0,
      folder: sOf(kq, 'gamedir'),
      proto: iOf(kq, 'protocol'),
      mode: _q2Mode(d, kq),
      version: sOf(kq, 'version'),
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    await c.udp.send(q2Status);
    final fa = [0];
    final pk = await collect(
      c.udp,
      500,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (x) => x.length > 8 && x[4] == 0x70,
    );
    Uint8List? b;
    for (final x in pk) {
      if (x.length > 8 && x[4] == 0x70) {
        b = x;
        break;
      }
    }
    if (b == null) return;
    final ls = latin1Of(b, 4).split('\n');
    if (ls.length < 2) return;
    for (final (k, v) in keyValPairs(ls[1])) {
      res.rules.add((k, _q2Text(v)));
    }
    for (final ln in ls.skip(2).take(1024)) {
      final m = _playerLine.firstMatch(ln);
      if (m != null) res.players.add(PlayerInfo(_q2Text(m.group(3)!), TextSafe.toInt(m.group(1)), m.group(2)!));
    }
    res.playersReceived = true;
    final q2i = parseSafe(this, c.d, b, c.ep, fa[0]);
    res.info = q2i?.copyWith(players: res.players.length, queryPort: c.qport);
  }
}
