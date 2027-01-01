/// Community masters of old games after GameSpy (03-masters rules 27a to 27f): PowerServer (Operation Flashpoint),
/// the AvP2 Master Server Patch, the W3D Hub list (C&C Renegade). Every reader and parser is bounded.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import '../query/family.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'https_masters.dart';
import 'lists.dart' show v4Bytes;
import 'tcp_masters.dart';
import 'udp_master.dart';

/// Reads until [done], the other side closes, [max] bytes or the time ends.
/// [done] inspects only the prefix [head] (at most [headCap] bytes) and total byte count so each chunk is O(1).
Future<Uint8List> _readUntil(
  TcpLink t,
  Clock clock,
  int until,
  int max,
  bool Function(Uint8List head, int total) done, {
  int headCap = 264,
  bool Function()? cancelled,
}) async {
  final b = BytesBuilder(copy: false);
  final head = Uint8List(headCap);
  var headLen = 0;
  while (b.length < max && !(cancelled?.call() ?? false)) {
    final left = until - clock.nowMs();
    if (left <= 0) break;
    final rem = max - b.length;
    final n = await t.read(rem < 8192 ? rem : 8192, left);
    if (n == null || n.isEmpty || (cancelled?.call() ?? false)) break;
    final take = n.length > rem ? Uint8List.sublistView(n, 0, rem) : n;
    b.add(take);
    if (headLen < headCap) {
      final copy = take.length < headCap - headLen ? take.length : headCap - headLen;
      head.setRange(headLen, headLen + copy, take);
      headLen += copy;
    }
    if (done(Uint8List.sublistView(head, 0, headLen), b.length)) break;
  }
  return b.takeBytes();
}

int _be32(List<int> b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
int _le32(List<int> b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

// PowerServer (rules 27a, 27b).

const int powerServerMax = 65536, powerServerEntries = 10000, powerServerMs = 10000;

/// The enctype 3 answer: FF FF FF FF, IPv4 bytes, IPv6 bytes (int32 BE), then the entries; null = refused.
List<Endpoint>? parsePowerServerList(List<int> b) {
  if (b.length < 12 || b.length > powerServerMax || !startsWithBytes(b, const [0xFF, 0xFF, 0xFF, 0xFF])) return null;
  final n4 = _be32(b, 4), n6 = _be32(b, 8);
  if (n4 < 0 || n6 < 0 || n4 % 6 != 0 || n6 % 18 != 0 || 12 + n4 + n6 > b.length) return null;
  final out = <Endpoint>[];
  for (var o = 12; o < 12 + n4 && out.length < powerServerEntries; o += 6) {
    final port = (b[o + 4] << 8) | b[o + 5];
    if (port > 0) out.add(Endpoint(ipv4Of(b, o), port));
  }
  return out;
}

/// The list request of one GameSpy name (rule 27a).
Uint8List powerServerRequest(String challenge, String game, String key) =>
    latin1Bytes('\\gamename\\$game\\gamever\\1.99\\location\\0\\validate\\${gsValidate(challenge, key, xorKey: true)}'
        '\\enctype\\3\\final\\\\queryid\\1.1\\\\list\\cmp\\gamename\\$game\\final\\');

/// One PowerServer master: the servers of [game] and whether it answered with a valid list.
Future<({List<Endpoint> servers, bool answered})> powerServerQuery(
  QueryEnv env,
  String hostPort,
  String game,
  String key, {
  bool Function()? cancelled,
}) async {
  const none = (servers: <Endpoint>[], answered: false);
  if (cancelled?.call() ?? false) return none;
  final (host, port) = splitHostPort(hostPort, 28900);
  final ip = await env.masters.open(env.net, host, port, cancelled: cancelled);
  if (ip == null || (cancelled?.call() ?? false)) return none;
  final until = env.clock.nowMs() + powerServerMs;
  final t = await env.net.tcp(ip, port, tcpMasterConnectMs);
  if (t == null) return none;
  try {
    if (cancelled?.call() ?? false) return none;
    final leftHello = until - env.clock.nowMs();
    final helloWait = leftHello < gamespyHelloMs ? leftHello : gamespyHelloMs;
    if (helloWait <= 0) return none;
    final hello = await t.read(4096, helloWait);
    if (hello == null || hello.isEmpty || (cancelled?.call() ?? false)) return none;
    final sec = gsChallenge(latin1Of(hello));
    if (sec == null) return none;
    await t.write(powerServerRequest(sec, game, key));
    final body = await _readUntil(t, env.clock, until, powerServerMax, (head, total) {
      if (head.length < 12) return false;
      if (!startsWithBytes(head, const [0xFF, 0xFF, 0xFF, 0xFF])) return true;
      final n4 = _be32(head, 4), n6 = _be32(head, 8);
      if (n4 > powerServerMax || n6 > powerServerMax || n4 % 6 != 0 || n6 % 18 != 0) return true;
      return total >= 12 + n4 + n6;
    }, headCap: 12, cancelled: cancelled);
    if (cancelled?.call() ?? false) return none;
    final l = parsePowerServerList(body);
    return l == null ? none : (servers: l, answered: true);
  } finally {
    t.close();
  }
}

// AvP2 Master Server Patch (rules 27c, 27d).

const int avp2BannerMax = 256, avp2BodyMax = 65536, avp2Lines = 5000, avp2Ms = 10000;

/// The fixed key of the client shell (four int32 little endian).
final Uint8List avp2Key = concatBytes([le32(0xCB3C6), le32(0x388B9), le32(0x1B66D89), le32(0x9E2B7F)]);

/// The request: "002" 01 and the 16 random bytes.
Uint8List avp2Request(List<int> nonce) => Uint8List.fromList([0x30, 0x30, 0x32, 0x01, ...nonce]);

/// Banner, length and body are all there (or the answer can never be read).
bool _avp2Done(Uint8List head, int total) {
  final e = indexOfByte(head, 0x02, 0);
  if (e < 0) return total > avp2BannerMax;
  if (head.length < e + 5) return false;
  final n = _le32(head, e + 1);
  return n < 17 || n > avp2BodyMax || total >= e + 5 + n;
}

/// The servers of a whole answer (banner, length, body) for [nonce]; null = refused.
List<Endpoint>? decodeAvp2(List<int> raw, List<int> nonce) {
  if (nonce.length != 16) return null;
  final e = indexOfByte(raw, 0x02, 0);
  if (e < 0 || e >= avp2BannerMax || raw.length < e + 5) return null;
  final n = _le32(raw, e + 1);
  if (n < 17 || n > avp2BodyMax || raw.length < e + 5 + n) return null;
  final b = Uint8List.fromList(raw.sublist(e + 5, e + 5 + n));
  final len = n - 17;
  void xor(List<int> key) {
    final k = List<int>.of(key);
    for (var i = 0; i < len; i++) {
      b[8 + i] ^= k[i % k.length];
    }
  }

  xor(avp2Key);
  xor(nonce.sublist(0, 8));
  xor(b.sublist(0, 8));
  xor(nonce.sublist(8, 16));
  xor(b.sublist(n - 8, n));
  final text = latin1Of(b, 8, 8 + len);
  final end = text.indexOf('\x02');
  final body = end >= 0 ? text.substring(0, end) : text;
  final s = body.indexOf('\x01');
  if (s < 0 || !RegExp(r'^\d{1,5}$').hasMatch(body.substring(0, s))) return null;
  final out = <Endpoint>[];
  final rx = RegExp(r'^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):(\d{1,5})$');
  for (final line in body.substring(s + 1).split('\n').take(avp2Lines)) {
    final m = rx.firstMatch(line.trim());
    if (m == null || v4Bytes(m.group(1)!) == null) continue;
    final port = int.parse(m.group(2)!);
    if (port > 0 && port < 65536) out.add(Endpoint(m.group(1)!, port));
  }
  return out;
}

final Random _avp2Random = Random.secure();

/// The AvP2 community master: the listed servers and whether it answered with a valid list.
Future<({List<Endpoint> servers, bool answered})> avp2Query(
  QueryEnv env,
  String host,
  int port, {
  List<int>? nonce,
  bool Function()? cancelled,
}) async {
  const none = (servers: <Endpoint>[], answered: false);
  if (cancelled?.call() ?? false) return none;
  final nc = nonce ?? [for (var i = 0; i < 16; i++) _avp2Random.nextInt(256)];
  final ip = await env.masters.open(env.net, host, port, cancelled: cancelled);
  if (ip == null || (cancelled?.call() ?? false)) return none;
  final until = env.clock.nowMs() + avp2Ms;
  final t = await env.net.tcp(ip, port, tcpMasterConnectMs);
  if (t == null) return none;
  try {
    if (cancelled?.call() ?? false) return none;
    await t.write(avp2Request(nc));
    final raw = await _readUntil(t, env.clock, until, avp2BannerMax + 4 + avp2BodyMax, _avp2Done, cancelled: cancelled);
    if (cancelled?.call() ?? false) return none;
    final l = decodeAvp2(raw, nc);
    return l == null ? none : (servers: l, answered: true);
  } finally {
    t.close();
  }
}

// W3D Hub (rules 27e, 27f).

const String w3dUrl = 'https://gsh.w3dhub.com/listings/getAll/v2?statusLevel=2';
const int w3dMax = 2000000, w3dEntries = 2000;
final RegExp _w3dGame = RegExp(r'^[a-z0-9]{1,16}$');

/// The one display cleaner (16 X10), then no control character at all, at most [max] characters.
String _clean(Object? v, int max) {
  final s = v is String ? TextSafe.clean(v, TextSafe.maxIn) : '';
  final sb = StringBuffer();
  var n = 0;
  for (final c in s.runes) {
    if (n >= max) break;
    if (c < 0x20 || (c >= 0x7F && c <= 0x9F)) continue;
    sb.writeCharCode(c);
    n++;
  }
  return sb.toString().trim();
}

int _num(Object? v, int hi) {
  final n = v is int ? v : 0;
  return n < 0 ? 0 : (n > hi ? hi : n);
}

/// The rows of one W3D Hub game (rule 27e); anything else in the list is skipped.
List<ServerRecord> parseW3d(String json, String game, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > w3dMax) return out;
  final doc = boundedJson(json, maxChars: w3dMax, maxDepth: 8);
  if (doc is! List) return out;
  var seen = 0;
  for (final e in doc) {
    if (++seen > w3dEntries) break;
    if (e is! Map || e['game'] != game) continue;
    final ip = e['address'], port = e['port'];
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    final st = e['status'] is Map ? e['status'] as Map : const <Object?, Object?>{};
    var map = _clean(st['map'], 64);
    final mapLower = map.toLowerCase();
    if (mapLower.endsWith('.mix') || mapLower.endsWith('.lsd')) map = map.substring(0, map.length - 4);
    final pl = st['players'];
    final ver = _clean(st['version'] ?? e['version'], 32);
    out.add(ServerRecord(
      name: _clean(st['name'], 120),
      game: gameName,
      players: st['numplayers'] is int ? _num(st['numplayers'], 1000) : (pl is List ? _num(pl.length, 1000) : 0),
      max: _num(st['maxplayers'], 1000),
      map: map,
      pingMs: 0,
      host: ip,
      port: port,
      password: st['password'] == true,
      version: ver,
      queryPort: port,
    ));
  }
  return out;
}

/// The W3D Hub list of `w3d:GAME`: rows as listed, unqueried (rule 27f).
Future<MasterResult> w3dMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final game = sourceArg(source);
  if (!_w3dGame.hasMatch(game)) return const MasterResult([], 'The W3D Hub list needs a game (w3d:ren).');
  var url = w3dUrl;
  for (final u in env.catalog.masterLists['w3dhub'] ?? const <String>[]) {
    if (u.startsWith('https://')) {
      url = u;
      break;
    }
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty || isOwnMasterHost(uri.host)) {
    return const MasterResult([], 'The W3D Hub list address must be https.');
  }
  final a = await env.net.getUrl(url, maxBytes: w3dMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The W3D Hub list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The W3D Hub list answered ${a.status}.');
  final rows = parseW3d(utf8.decode(a.body, allowMalformed: true), game, d.name).take(run.limit).toList();
  return MasterResult(rows, rows.isEmpty ? 'The W3D Hub list has no servers of this game right now.' : '');
}

// CryMP (Crysis, rule 27g).

const String crympUrl = 'https://crymp.org/api/servers';
const int crympMax = 2000000, crympEntries = 2000;

/// The Crysis servers of the CryMP list: ip (public IPv4), port; name, map, players, max, password, version; unqueried.
List<ServerRecord> parseCrymp(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > crympMax) return out;
  final doc = boundedJson(json, maxChars: crympMax, maxDepth: 8);
  if (doc is! List) return out;
  var seen = 0;
  for (final e in doc) {
    if (++seen > crympEntries) break;
    if (e is! Map) continue;
    final ip = e['ip'], port = e['port'];
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    final ver = e['ver'];
    final map = _clean(e['mapnm'], 64);
    final mode = _clean(e['rules'], 48);
    out.add(ServerRecord(
      name: _clean(e['name'], 120),
      game: gameName,
      players: _num(e['numpl'], 1000),
      max: _num(e['maxpl'], 1000),
      map: map.isNotEmpty ? map : _clean(e['map'], 64),
      pingMs: 0,
      host: ip,
      port: port,
      password: e['pass'] == '1' || e['pass'] == true,
      mode: mode,
      queryPort: port,
      version: ver is int && ver > 0 && ver < 1000000 ? '$ver' : '',
    ));
  }
  return out;
}

/// The CryMP list of `crymp:`: rows as listed, unqueried (rule 27g).
Future<MasterResult> crympMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  var url = crympUrl;
  for (final u in env.catalog.masterLists['crymp'] ?? const <String>[]) {
    if (u.startsWith('https://')) {
      url = u;
      break;
    }
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty || isOwnMasterHost(uri.host)) {
    return const MasterResult([], 'The CryMP list address must be https.');
  }
  final a = await env.net.getUrl(url, maxBytes: crympMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The CryMP list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The CryMP list answered ${a.status}.');
  final rows = parseCrymp(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  return MasterResult(rows, rows.isEmpty ? 'The CryMP list has no servers right now.' : '');
}
