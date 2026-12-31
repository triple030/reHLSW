/// Minecraft Java Edition: status over TCP (02-queries mc).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/int_math.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const int mcMaxJson = 1 << 20, mcTimeoutMs = 3000, mcProtocol = 765;

final RegExp _mcCodeRx = RegExp('\u00a7.');

String mcPlain(String? s) => (s ?? '').replaceAll(_mcCodeRx, '').trim();

void _varInt(BytesBuilder l, int v) {
  var u = v & 0xFFFFFFFF;
  while (u >= 0x80) {
    l.addByte((u & 0x7F) | 0x80);
    u >>= 7;
  }
  l.addByte(u);
}

/// Handshake (protocol 765, host, port, next state 1) and the status request.
Uint8List mcRequest(String host, int port) {
  final hs = BytesBuilder();
  _varInt(hs, 0);
  _varInt(hs, mcProtocol);
  final hb = utf8.encode(host);
  _varInt(hs, hb.length);
  hs.add(hb);
  hs.addByte((port >> 8) & 0xFF);
  hs.addByte(port & 0xFF);
  _varInt(hs, 1);
  final pk = BytesBuilder();
  _varInt(pk, hs.length);
  pk.add(hs.takeBytes());
  pk.addByte(1);
  pk.addByte(0);
  return pk.takeBytes();
}

/// The description joined first, colour codes removed after (rule 69).
String mcFlatten(Object? e, [int depth = 0]) {
  if (depth > 16) return '';
  if (e is String) return e;
  if (e is List) {
    final sb = StringBuffer();
    for (final c in e.take(256)) {
      sb.write(mcFlatten(c, depth + 1));
    }
    return sb.toString();
  }
  if (e is! Map) return '';
  final sb = StringBuffer();
  final t = e['text'];
  if (t is String) {
    sb.write(t);
  } else if (e['translate'] is String) {
    sb.write(e['translate']);
  }
  final x = e['extra'];
  if (x is List) {
    for (final c in x.take(256)) {
      sb.write(mcFlatten(c, depth + 1));
    }
  }
  return sb.toString();
}

/// The motd: colour codes removed, split into lines, the first two joined with two spaces.
String mcMotd(Object? description) {
  final plain = mcFlatten(description).replaceAll(_mcCodeRx, '');
  final lines = plain.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).take(2);
  return lines.join('  ');
}

/// Reads varints and bounded payloads incrementally from a TCP stream without up-front allocation.
class _Stream {
  _Stream(this.t, this.clock, this.until);
  final TcpLink t;
  final Clock clock;
  final int until;
  Uint8List _chunk = Uint8List(0);
  int _p = 0;
  int total = 0;
  int consumed = 0;

  Future<bool> _fill(int want) async {
    final left = until - clock.nowMs();
    if (left <= 0) return false;
    final cap = want > 65536 ? 65536 : (want < 1 ? 1 : want);
    final n = await t.read(cap, left);
    if (n == null || n.isEmpty) return false;
    total += n.length;
    if (total > mcMaxJson + 64) return false;
    _chunk = n;
    _p = 0;
    return true;
  }

  Future<int?> byte() async {
    while (_p >= _chunk.length) {
      if (!await _fill(4096)) return null;
    }
    consumed++;
    return _chunk[_p++];
  }

  Future<int?> varInt() async {
    var n = 0;
    for (var i = 0; i < 5; i++) {
      final b = await byte();
      if (b == null) return null;
      n = addBits7(n, b, 7 * i);
      if (b & 0x80 == 0) return n;
    }
    return null;
  }

  Future<Uint8List?> bytes(int n) async {
    final out = BytesBuilder(copy: false);
    var rem = n;
    while (rem > 0) {
      if (_p >= _chunk.length) {
        if (!await _fill(rem)) return null;
      }
      final avail = _chunk.length - _p;
      final take = avail < rem ? avail : rem;
      out.add(Uint8List.sublistView(_chunk, _p, _p + take));
      _p += take;
      rem -= take;
    }
    return out.takeBytes();
  }
}

/// The status; null = no answer. Player names from the sample list and whether a complete roster/sample arrived.
Future<(ServerRecord, List<String>, bool)?> _mcJavaDetailed(QueryEnv env, GameDef d, String ip, int port, String hostName,
    {int timeoutMs = mcTimeoutMs}) async {
  final until = env.clock.nowMs() + timeoutMs;
  final t = await env.net.tcp(ip, port, timeoutMs);
  if (t == null) return null;
  try {
    final sw = Watch(env.clock);
    await t.write(mcRequest(hostName.isNotEmpty ? hostName : ip, port));
    final s = _Stream(t, env.clock, until);
    final len = await s.varInt();
    final frameStart = s.consumed;
    final id = await s.varInt();
    final jl = await s.varInt();
    final headerBytes = s.consumed - frameStart;
    final ping = sw.ms < 1 ? 1 : sw.ms;
    if (len == null ||
        len <= 0 ||
        len > mcMaxJson + 16 ||
        id != 0 ||
        jl == null ||
        jl <= 0 ||
        jl > mcMaxJson ||
        headerBytes + jl > len) {
      return null;
    }
    final buf = await s.bytes(jl);
    if (buf == null) return null;
    final r = boundedJson(utf8.decode(buf, allowMalformed: true), maxChars: mcMaxJson);
    if (r is! Map) return null;
    final motd = mcMotd(r['description']);
    var on = 0, mx = 0;
    var samplePresent = false;
    final names = <String>[];
    final pl = r['players'];
    if (pl is Map) {
      if (pl['online'] is int) on = pl['online'] as int;
      if (pl['max'] is int) mx = pl['max'] as int;
      final sm = pl['sample'];
      if (sm is List) {
        samplePresent = true;
        for (final x in sm.take(256)) {
          if (x is Map && x['name'] is String) names.add(mcPlain(x['name'] as String));
        }
      }
    }
    var ver = '', proto = '';
    final v = r['version'];
    if (v is Map) {
      if (v['name'] is String) ver = TextSafe.clean(mcPlain(v['name'] as String), 64);
      if (v['protocol'] is num) proto = '${v['protocol']}';
    }
    final pi = tryInt(proto) ?? 0;
    final f = ServerRecord(
      name: TextSafe.clean(motd, 200),
      game: d.name,
      players: on,
      max: mx,
      map: '',
      pingMs: ping,
      host: ip,
      port: port,
      proto: pi,
      queryPort: port,
      version: proto.isNotEmpty ? '$ver (P$proto)' : ver,
    );
    return (f, names, on == 0 || samplePresent);
  } finally {
    t.close();
  }
}

/// Queries a Minecraft Java server and returns its server record and optional player sample names.
Future<(ServerRecord, List<String>)?> mcJava(
  QueryEnv env,
  GameDef d,
  String ip,
  int port,
  String host, {
  int timeoutMs = mcTimeoutMs,
}) async {
  final r = await _mcJavaDetailed(env, d, ip, port, host, timeoutMs: timeoutMs);
  return r == null ? null : (r.$1, r.$2);
}

class MinecraftJavaFamily extends QueryFamily {
  @override
  String get name => 'mc';
  @override
  bool get usesUdp => false;
  @override
  List<Uint8List> probes(GameDef d) => const [];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => null;
  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async =>
      (await _mcJavaDetailed(env, d, ep.host, ep.port, ''))?.$1.cleaned();
  @override
  Future<void> live(LiveContext c) async {
    final r = await _mcJavaDetailed(c.env, c.d, c.ip, c.port, c.host);
    if (r == null) return;
    final (mf, names, playersReceived) = r;
    c.res.info = mf;
    c.res.players = [for (final n in names) PlayerInfo(n, 0, '')];
    c.res.playersReceived = playersReceived;
    c.res.rules.addAll([
      ('version', mf.version),
      ('motd', mf.name),
      ('online', '${mf.players}'),
      ('max players', '${mf.max}'),
    ]);
  }
}
