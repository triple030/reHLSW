/// Cube engine (Sauerbraten) on game port + 1: compressed ints, info and extinfo (02-queries cube).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';

final Uint8List cubeInfoRequest = Uint8List.fromList([0x80, 0x42, 0x4C]);
final Uint8List cubeExtRequest = Uint8List.fromList([0x00, 0x01, 0xFF]);
const int cubeMaxText = 128, cubeMaxPlayers = 64, cubeMaxPacket = 1400;

const List<String> _modes = [
  'FFA', 'Coop edit', 'Teamplay', 'Instagib', 'Insta team', 'Efficiency', 'Effic team', 'Tactics',
  'Tactics team', 'Capture', 'Regen capture', 'CTF', 'Insta CTF', 'Protect', 'Insta protect', 'Hold',
  'Insta hold', 'Effic CTF', 'Effic protect', 'Effic hold', 'Collect', 'Insta collect', 'Effic collect',
];
const List<String> _masterModes = ['open', 'veto', 'locked', 'private', 'password'];

String cubeModeName(int m) => m >= 0 && m < _modes.length ? _modes[m] : '';
String cubeMasterMode(int m) => m == -1 ? 'auth' : (m >= 0 && m < _masterModes.length ? _masterModes[m] : '');

const List<int> _charCodes = [
  0, 192, 193, 194, 195, 196, 197, 198, 199, 9, 10, 11, 12, 13, 200, 201, //
  202, 203, 204, 205, 206, 207, 209, 210, 211, 212, 213, 214, 216, 217, 218, 219,
  32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47,
  48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63,
  64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79,
  80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95,
  96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111,
  112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 220,
  221, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237,
  238, 239, 241, 242, 243, 244, 245, 246, 248, 249, 250, 251, 252, 253, 255, 0x104,
  0x105, 0x106, 0x107, 0x10C, 0x10D, 0x10E, 0x10F, 0x118, 0x119, 0x11A, 0x11B, 0x11E, 0x11F, 0x130, 0x131, 0x141,
  0x142, 0x143, 0x144, 0x147, 0x148, 0x150, 0x151, 0x152, 0x153, 0x158, 0x159, 0x15A, 0x15B, 0x15E, 0x15F, 0x160,
  0x161, 0x164, 0x165, 0x16E, 0x16F, 0x170, 0x171, 0x178, 0x179, 0x17A, 0x17B, 0x17C, 0x17D, 0x17E, 0x404, 0x411,
  0x413, 0x414, 0x416, 0x417, 0x418, 0x419, 0x41B, 0x41F, 0x423, 0x424, 0x426, 0x427, 0x428, 0x429, 0x42A, 0x42B,
  0x42C, 0x42D, 0x42E, 0x42F, 0x431, 0x432, 0x433, 0x434, 0x436, 0x437, 0x438, 0x439, 0x43A, 0x43B, 0x43C, 0x43D,
  0x43F, 0x442, 0x444, 0x446, 0x447, 0x448, 0x449, 0x44A, 0x44B, 0x44C, 0x44D, 0x44E, 0x44F, 0x454, 0x490, 0x491,
];

/// Reads compressed ints and Cube strings; every read checks the end.
class CubeReader {
  CubeReader(Uint8List b, int pos) : _r = ByteReader(b, pos);
  final ByteReader _r;
  bool get more => _r.more;

  int readInt() {
    final c = _r.s8();
    if (c == -128) {
      final v = _r.u16le();
      return v >= 0x8000 ? v - 0x10000 : v;
    }
    if (c == -127) return _r.i32le();
    return c;
  }

  String readStr([int max = cubeMaxText]) {
    final sb = StringBuffer();
    var n = 0;
    while (true) {
      final v = readInt();
      if (v == 0) return sb.toString();
      if (n >= max) throw const PacketError('cube string');
      // rule 62a: a colour code "\f" and one character
      if (v == 12) {
        if (readInt() == 0) return sb.toString();
        n++;
        continue;
      }
      // rule 62b: a signed char (-128 to -1) is the character + 256
      final c = v < 0 && v >= -128 ? v + 256 : v;
      final code = c > 0 && c < 256 ? _charCodes[c] : 0x3F;
      sb.writeCharCode(code >= 9 && code <= 13 ? 0x20 : code);
      n++;
    }
  }
}

/// Formats a Cube 2 protocol number into a display version string.
String cubeVersionFor(int proto) => switch (proto) {
      259 => '2013 (P259)',
      260 => '2020 (P260)',
      _ => 'P$proto',
    };

ServerRecord? parseCube(GameDef d, Uint8List raw, Endpoint from, int ping) {
  if (raw.length < 8 || raw.length > cubeMaxPacket || !startsWithBytes(raw, cubeInfoRequest)) return null;
  final r = CubeReader(raw, 3);
  final players = r.readInt(), n = r.readInt();
  if (n < 5 || n > 16 || players < 0 || players > 1024) return null;
  final a = [for (var i = 0; i < n; i++) r.readInt()];
  final map = r.readStr(64);
  final desc = r.readStr();
  final proto = a[0], mode = a[1], max = a[3], mm = a[4];
  if (proto < 1 || proto > 100000 || max < 0 || max > 1024 || from.port < 2) return null;
  final raws = ciMap<String>()
    ..['mastermode'] = cubeMasterMode(mm)
    ..['minutes left'] = '${a[2]}'
    ..['protocol'] = '$proto';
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
    password: mm == 4,
    proto: proto,
    mode: cubeModeName(mode),
    version: cubeVersionFor(proto),
    queryPort: from.port,
    raw: raws,
  );
}

/// One extinfo packet: the ids packet gives the count, a stats packet one player; null = neither.
(int, PlayerInfo?)? parseCubeExt(Uint8List raw) {
  if (raw.length < 8 || raw.length > cubeMaxPacket || !startsWithBytes(raw, cubeExtRequest)) return null;
  try {
    final r = CubeReader(raw, 3);
    if (r.readInt() != -1) return null;
    r.readInt();
    if (r.readInt() != 0) return null;
    final type = r.readInt();
    if (type == -10) {
      var ids = 0;
      while (r.more && ids <= cubeMaxPlayers) {
        r.readInt();
        ids++;
      }
      return (ids < cubeMaxPlayers ? ids : cubeMaxPlayers, null);
    }
    if (type != -11) return null;
    r.readInt();
    final ping = r.readInt();
    final name = r.readStr(40);
    r.readStr(40);
    final frags = r.readInt();
    final pc = ping < 0 ? 0 : (ping > 9999 ? 9999 : ping);
    return (0, PlayerInfo(TextSafe.clean(name, 40), frags, '$pc'));
  } on PacketError {
    return null;
  }
}

class CubeFamily extends QueryFamily {
  @override
  String get name => 'cube';
  @override
  List<Uint8List> probes(GameDef d) => [cubeInfoRequest];
  @override
  int queryPort(GameDef d, int gamePort) => gamePort + 1;
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => parseCube(d, r, from, pingMs);

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    await c.udp.send(cubeInfoRequest);
    c.sw.restart();
    final info = await c.udp.receive(1200);
    if (info == null) return;
    final f = parseSafe(this, c.d, info, c.ep, c.sw.ms);
    if (f == null) return;
    res.info = f.copyWith(host: c.host, port: c.port, queryPort: c.qport);
    res.protocol = f.proto;
    f.raw?.forEach((k, v) => res.rules.add((k, v)));
    if (f.players <= 0) {
      res.playersReceived = true;
      return;
    }
    await c.udp.send(cubeExtRequest);
    final want = f.players < cubeMaxPlayers ? f.players : cubeMaxPlayers;
    var gotRoster = false;
    for (var i = 0; i < want + 1 && res.players.length < want; i++) {
      final pk = await c.udp.receive(800);
      if (pk == null) break;
      final e = parseCubeExt(pk);
      if (e != null) {
        if (e.$2 != null) {
          res.players.add(e.$2!);
          gotRoster = true;
        } else if (e.$1 == 0) {
          gotRoster = true;
        }
      }
    }
    if (gotRoster) res.playersReceived = true;
  }
}
