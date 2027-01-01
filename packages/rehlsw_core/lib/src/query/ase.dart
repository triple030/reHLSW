/// All-Seeing Eye: "s" to game port + 123, answer EYE1 and length prefixed strings (02-queries ase).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'desc_mode.dart' show sanitizeMode;
import 'native.dart';
import 'record.dart';

final Uint8List aseRequest = Uint8List.fromList([0x73]);
const int aseMaxRules = 500, aseMaxPlayers = 256;

class AseAnswer {
  AseAnswer(this.facts, this.rules, this.players);
  final Map<String, String> facts;
  final List<(String, String)> rules;
  final List<PlayerInfo> players;
}

/// A string whose length byte counts itself; null = the packet ended (the reader is then at the end).
String? _str(ByteReader rd) {
  if (rd.pos >= rd.length) return null;
  final len = rd.b[rd.pos];
  if (len < 1 || rd.pos + len > rd.length) {
    rd.pos = rd.length;
    return null;
  }
  final s = utf8Of(rd.b, rd.pos + 1, rd.pos + len);
  rd.pos += len;
  return s;
}

int _num(String s) => tryInt(s) ?? 0;

String _noColour(String game, String s) =>
    game.toLowerCase() == 'farcry' ? s.replaceAll(RegExp(r'\$[0-9A-Za-z]'), '').trim() : s;

AseAnswer? readAse(Uint8List r) {
  if (r.length < 12 || !startsWithBytes(r, const [0x45, 0x59, 0x45, 0x31])) return null;
  final rd = ByteReader(r, 4);
  const names = ['game', 'port', 'name', 'gametype', 'map', 'version', 'password', 'players', 'max'];
  final facts = ciMap<String>();
  for (final n in names) {
    final s = _str(rd);
    if (s == null) return null;
    facts[n] = s;
  }
  final rules = <(String, String)>[];
  while (rules.length < aseMaxRules) {
    final k = _str(rd);
    if (k == null || k.isEmpty) break;
    final v = _str(rd);
    if (v == null) break;
    rules.add((k, v));
    facts.putIfAbsent(k, () => v);
  }
  final pl = <PlayerInfo>[];
  var np = _num(facts['players']!);
  if (np > aseMaxPlayers) np = aseMaxPlayers;
  for (var i = 0; i < np && rd.pos < r.length; i++) {
    final flags = r[rd.pos++];
    String? f(int bit) => flags & bit != 0 ? (_str(rd) ?? '') : null;
    final name = f(1) ?? '';
    final team = f(2) ?? ''; // 02 rule 53: kept
    f(4);
    final score = f(8) ?? '';
    final ping = f(16) ?? '';
    f(32);
    f(64);
    f(128);
    pl.add(PlayerInfo(TextSafe.clean(_noColour(facts['game']!, name), 64), _num(score), ping, team: TextSafe.clean(_noColour(facts['game']!, team), 32)));
  }
  return AseAnswer(facts, rules, pl);
}

ServerRecord? parseAse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  final a = readAse(r);
  if (a == null) return null;
  final f = a.facts;
  final gp = _num(f['port']!);
  final pw = f['password']!;
  final isMta = d.key == 'multitheftauto' || f['game']!.trim().toLowerCase() == 'mta';
  var map = TextSafe.clean(f['map'], 64);
  if (isMta && map.trim().toLowerCase() == 'none') map = '';
  var mode = sanitizeMode(d, TextSafe.clean(f['gametype'], 128));
  if (isMta && const {'mta', 'mta:sa', 'multi theft auto'}.contains(mode.trim().toLowerCase())) {
    mode = '';
  }
  return ServerRecord(
    name: TextSafe.clean(_noColour(f['game']!, f['name']!), 120),
    game: d.name,
    players: _num(f['players']!),
    max: _num(f['max']!),
    map: map,
    pingMs: pingMs,
    host: from.host,
    port: gp > 0 && gp <= 65535 ? gp : (from.port > 123 ? from.port - 123 : from.port),
    password: pw == '1' || pw == 'true' || pw == 'True',
    mode: mode,
    queryPort: from.port,
    version: TextSafe.clean(f['version'], 40),
    desc: f['game']!,
    raw: f,
  );
}

NativeAnswer? buildAse(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final a = readAse(r[0]!);
  if (a == null) return null;
  return NativeAnswer(parseAse(d, r[0]!, from, ping), a.players, a.rules);
}
