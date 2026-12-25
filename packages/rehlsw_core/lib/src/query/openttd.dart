/// OpenTTD: TCP game info (type 7 asks, type 6 answers), UDP find as fallback (02-queries openttd).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const int openTtdPort = 3979, openTtdMaxPacket = 16384, _maxName = 80;
const int openTtdTypeServerInfo = 6, openTtdTypeClientInfo = 7;
final Uint8List openTtdInfoRequest = Uint8List.fromList([3, 0, openTtdTypeClientInfo]);
final Uint8List openTtdFindRequest = Uint8List.fromList([3, 0, 0]);
const List<String> _landscapes = ['Temperate', 'Arctic', 'Tropic', 'Toyland'];

class OpenTtdInfo {
  const OpenTtdInfo(this.name, this.revision, this.password, this.clientsOn, this.clientsMax, this.spectators,
      this.companiesOn, this.companiesMax, this.width, this.height, this.landscape, this.dedicated, this.version,
      this.grfs, this.script);
  final String name, revision;
  final bool password;
  final int clientsOn, clientsMax, spectators, companiesOn, companiesMax, width, height;
  final String landscape;
  final bool dedicated;
  final int version, grfs;
  final String script;

  Map<String, Object?> toJson() => {
        'Name': name, 'Revision': revision, 'Password': password, 'ClientsOn': clientsOn,
        'ClientsMax': clientsMax, 'Spectators': spectators, 'CompaniesOn': companiesOn,
        'CompaniesMax': companiesMax, 'Width': width, 'Height': height, 'Landscape': landscape,
        'Dedicated': dedicated, 'Version': version, 'Grfs': grfs, 'Script': script,
      };
}

String _str(ByteReader r, [int max = _maxName]) {
  final start = r.pos;
  while (r.u8() != 0) {
    if (r.pos - start > max) throw const PacketError('openttd string');
  }
  return TextSafe.clean(utf8Of(r.b, start, r.pos - 1), max);
}

/// The game info of an answer of [len] bytes (type 6, versions 1 to 7); null when not plausible.
OpenTtdInfo? parseOpenTtdInfo(Uint8List raw, int len) {
  if (len < 3 || len > openTtdMaxPacket || raw.length < len) return null;
  if ((raw[0] | (raw[1] << 8)) != len || raw[2] != openTtdTypeServerInfo) return null;
  try {
    final r = ByteReader(Uint8List.sublistView(raw, 0, len), 3);
    final v = r.u8();
    var grfs = 0, ser = 0, companiesOn = 0, companiesMax = 0;
    if (v < 1 || v > 7) return null;
    var script = '';
    if (v >= 7) r.skip(8);
    if (v >= 6) {
      ser = r.u8();
      if (ser > 2) return null;
    }
    if (v >= 5) {
      r.skip(4);
      script = _str(r);
    }
    if (v >= 4) {
      grfs = r.u8();
      for (var i = 0; i < grfs; i++) {
        if (ser == 2) {
          r.skip(4);
        } else {
          r.skip(20);
          if (ser == 1) _str(r);
        }
      }
    }
    if (v >= 3) r.skip(8);
    if (v >= 2) {
      companiesMax = r.u8();
      companiesOn = r.u8();
      r.u8();
    }
    final name = _str(r);
    final rev = _str(r, 33);
    if (v < 6) r.u8();
    final pw = r.u8() != 0;
    final max = r.u8(), on = r.u8(), spec = r.u8();
    if (v < 3) r.skip(4);
    if (v < 6) _str(r);
    final w = r.u16le(), h = r.u16le(), land = r.u8();
    final ded = r.u8() != 0;
    if (name.isEmpty) return null;
    return OpenTtdInfo(name, rev, pw, on, max, spec, companiesOn, companiesMax, w, h,
        land < _landscapes.length ? _landscapes[land] : '', ded, v, grfs, script);
  } on PacketError {
    return null;
  }
}

ServerRecord openTtdRecord(GameDef d, OpenTtdInfo i, String ip, int port, int ping) {
  final raws = ciMap<String>()
    ..['companies'] = '${i.companiesOn}/${i.companiesMax}'
    ..['spectators'] = '${i.spectators}'
    ..['dedicated'] = i.dedicated ? 'yes' : 'no'
    ..['newgrf'] = '${i.grfs}'
    ..['game info'] = '${i.version}';
  if (i.script.isNotEmpty) raws['game script'] = i.script;
  return ServerRecord(
    name: TextSafe.clean(i.name, 80),
    game: d.name,
    players: i.clientsOn,
    max: i.clientsMax,
    map: '${i.width}x${i.height}',
    pingMs: ping,
    host: ip,
    port: port,
    password: i.password,
    mode: i.landscape,
    queryPort: port,
    version: i.revision,
    raw: raws,
  );
}

/// TCP first (4 s, 16 KB), then the UDP find packet (2 s).
Future<ServerRecord?> openTtdQuery(QueryEnv env, GameDef d, String ip, int port) async {
  if (port < 1 || port > 65535) return null;
  return await _tcp(env, d, ip, port) ?? await _udp(env, d, ip, port);
}

Future<ServerRecord?> _tcp(QueryEnv env, GameDef d, String ip, int port) async {
  final until = env.clock.nowMs() + 4000;
  final t = await env.net.tcp(ip, port, 4000);
  if (t == null) return null;
  try {
    await t.write(openTtdInfoRequest);
    final sw = Watch(env.clock);
    final buf = BytesBuilder();
    var need = 0;
    while (need == 0 || buf.length < need) {
      final left = until - env.clock.nowMs();
      if (left <= 0) return null;
      final n = await t.read(8192, left);
      if (n == null) return null;
      if (n.isEmpty) break;
      buf.add(n);
      if (buf.length > openTtdMaxPacket) return null;
      if (need == 0 && buf.length >= 2) {
        final head = buf.toBytes();
        need = head[0] | (head[1] << 8);
        if (need < 3 || need > openTtdMaxPacket) return null;
        buf
          ..clear()
          ..add(head);
      }
    }
    if (need < 3) return null;
    final ping = sw.ms < 1 ? 1 : sw.ms;
    final b = buf.toBytes();
    if (b.length < need) return null;
    final info = parseOpenTtdInfo(b, need);
    return info == null ? null : openTtdRecord(d, info, ip, port, ping);
  } finally {
    t.close();
  }
}

Future<ServerRecord?> _udp(QueryEnv env, GameDef d, String ip, int port) async {
  final u = await env.net.udp(ip, port);
  if (u == null) return null;
  try {
    final until = env.clock.nowMs() + 2000;
    final sw = Watch(env.clock);
    await u.send(openTtdFindRequest);
    var reads = 0;
    while (reads++ < 64) {
      final left = until - env.clock.nowMs();
      if (left <= 0) return null;
      final b = await u.receive(left);
      if (b == null) return null;
      if (b.length < 4 || b.length > openTtdMaxPacket || b[2] != 1) continue;
      final c = Uint8List.fromList(b)..[2] = openTtdTypeServerInfo;
      final info = parseOpenTtdInfo(c, c.length);
      return info == null ? null : openTtdRecord(d, info, ip, port, sw.ms < 1 ? 1 : sw.ms);
    }
    return null;
  } finally {
    u.close();
  }
}

class OpenTtdFamily extends QueryFamily {
  @override
  String get name => 'openttd';
  @override
  bool get usesUdp => false;
  @override
  List<Uint8List> probes(GameDef d) => [openTtdFindRequest];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length < 4 || r.length > openTtdMaxPacket || r[2] != 1) return null;
    final c = Uint8List.fromList(r)..[2] = openTtdTypeServerInfo;
    final info = parseOpenTtdInfo(c, c.length);
    return info == null ? null : openTtdRecord(d, info, from.host, from.port, pingMs);
  }
  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async =>
      (await openTtdQuery(env, d, ep.host, ep.port))?.cleaned();
  @override
  Future<void> live(LiveContext c) async {
    final f = await openTtdQuery(c.env, c.d, c.ip, c.qport);
    if (f == null) return;
    c.res.info = f.copyWith(host: c.host, port: c.port);
    f.raw?.forEach((k, v) => c.res.rules.add((k, v)));
  }
}
