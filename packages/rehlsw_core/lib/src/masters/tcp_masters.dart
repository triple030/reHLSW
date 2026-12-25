/// TCP master readers and the Zandronum master (03-masters): Cube, GameSpy 1, UT2004, Zandronum.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/bytes.dart';
import '../common/text.dart';
import '../query/family.dart';
import '../query/record.dart';
import 'master_cache.dart' show noteMasterAnswered;
import '../query/transport.dart';
import '../query/ut2004.dart';
import '../query/zandronum.dart';
import 'lists.dart';
import 'udp_master.dart';

/// Reads until [endMarker] is seen at the tail, the other side closes, [max] bytes or the time ends.
Future<Uint8List> _readAll(TcpLink t, Clock clock, int until, int max, {List<int>? endMarker}) async {
  final b = BytesBuilder(copy: false);
  final tail = endMarker == null ? null : Uint8List(endMarker.length);
  var tailLen = 0;
  bool endsWithMarker() {
    if (endMarker == null || tailLen < endMarker.length) return false;
    for (var i = 0; i < endMarker.length; i++) {
      if (tail![i] != endMarker[i]) return false;
    }
    return true;
  }

  while (b.length < max) {
    final left = until - clock.nowMs();
    if (left <= 0) break;
    final rem = max - b.length;
    final n = await t.read(rem < 8192 ? rem : 8192, left);
    if (n == null || n.isEmpty) break;
    final take = n.length > rem ? Uint8List.sublistView(n, 0, rem) : n;
    b.add(take);
    if (tail != null) {
      final m = tail.length;
      if (take.length >= m) {
        tail.setRange(0, m, take, take.length - m);
        tailLen = m;
      } else {
        final keep = (tailLen + take.length > m) ? m - take.length : tailLen;
        if (keep > 0 && tailLen > keep) {
          tail.setRange(0, keep, tail, tailLen - keep);
        }
        tail.setRange(keep, keep + take.length, take);
        tailLen = keep + take.length;
      }
      if (endsWithMarker()) break;
    }
  }
  return b.takeBytes();
}

/// Sauerbraten master: "list\n", 256 KB, 8 s.
Future<List<Endpoint>> cubeList(QueryEnv env, String host, int port) async {
  final ip = await env.masters.open(env.net, host, port);
  final until = env.clock.nowMs() + 8000;
  if (ip == null) return [];
  final t = await env.net.tcp(ip, port, 8000);
  if (t == null) return [];
  try {
    await t.write(ascii.encode('list\n'));
    final b = await _readAll(t, env.clock, until, 256 * 1024);
    final l = parseCubeList(latin1Of(b));
    // rule 73a (S-35): a list with a server line is the master's answer; other bytes are none
    if (l.isNotEmpty) noteMasterAnswered();
    return l;
  } finally {
    t.close();
  }
}

String _gsVal(int r) => String.fromCharCode(r < 26 ? r + 65 : r < 52 ? r + 71 : r < 62 ? r - 4 : r == 62 ? 43 : 47);

/// The challenge after `\secure\` up to the next backslash, 1 to 64 printable characters (rule 24a), else null.
String? gsChallenge(String hello) => RegExp(r'\\secure\\([!-\[\]-~]{1,64})(?:\\|$)').firstMatch(hello)?.group(1);

/// The \validate\ answer to a \secure\ challenge (gsmsalg, enctype 0); [xorKey]: enctype 2 and 3 (rule 27a).
String gsValidate(String secure, String key, {bool xorKey = false}) {
  final src = latin1Bytes(secure), k = latin1Bytes(key);
  if (k.isEmpty) return '';
  final t = List<int>.generate(256, (i) => i);
  var a = 0;
  for (var i = 0; i < 256; i++) {
    a = (a + t[i] + k[i % k.length]) & 0xFF;
    final x = t[i];
    t[i] = t[a];
    t[a] = x;
  }
  a = 0;
  var b = 0;
  final tmp = List<int>.filled(src.length, 0);
  for (var i = 0; i < src.length; i++) {
    a = (a + src[i] + 1) & 0xFF;
    final x = t[a];
    b = (b + x) & 0xFF;
    final y = t[b];
    t[b] = x;
    t[a] = y;
    tmp[i] = src[i] ^ t[(x + y) & 0xFF];
    if (xorKey) tmp[i] ^= k[i % k.length];
  }
  final o = StringBuffer();
  for (var i = 0; i < tmp.length;) {
    final x = tmp[i++];
    final y = i < tmp.length ? tmp[i++] : 0;
    final z = i < tmp.length ? tmp[i++] : 0;
    o
      ..write(_gsVal(x >> 2))
      ..write(_gsVal(((x & 3) << 4) | (y >> 4)))
      ..write(_gsVal(((y & 15) << 2) | (z >> 6)))
      ..write(_gsVal(z & 63));
  }
  return o.toString();
}

/// Like [gamespyList], also reporting whether the master answered cleanly (ended with `\final\`).
Future<({List<Endpoint> servers, bool answered})> gamespyQuery(QueryEnv env, String hostPort, String game, String key) async {
  final (host, port) = splitHostPort(hostPort, 28900);
  final ip = await env.masters.open(env.net, host, port);
  final until = env.clock.nowMs() + 20000;
  if (ip == null) return (servers: const <Endpoint>[], answered: false);
  final t = await env.net.tcp(ip, port, 20000);
  if (t == null) return (servers: const <Endpoint>[], answered: false);
  try {
    final hello = await t.read(65536, until - env.clock.nowMs());
    if (hello == null || hello.isEmpty) return (servers: const <Endpoint>[], answered: false);
    final sec = gsChallenge(latin1Of(hello));
    if (sec == null) return (servers: const <Endpoint>[], answered: false);
    await t.write(latin1Bytes('\\gamename\\$game\\gamever\\0\\location\\0\\validate\\${gsValidate(sec, key)}'
        '\\final\\\\list\\\\gamename\\$game\\final\\'));
    final body = await _readAll(t, env.clock, until, 4000000, endMarker: latin1Bytes(r'\final\'));
    final text = latin1Of(body);
    final servers = <Endpoint>[];
    for (final e in RegExp(r'\\ip\\(\d+\.\d+\.\d+\.\d+):(\d+)').allMatches(text)) {
      final host = e.group(1)!;
      final port = int.tryParse(e.group(2)!);
      if (v4Bytes(host) != null && port != null && port >= 1 && port <= 65535) {
        servers.add(Endpoint(host, port));
      }
    }
    final answered = servers.isNotEmpty || (text.contains('\\final\\') && !text.contains('\\error\\'));
    if (answered) noteMasterAnswered();
    return (servers: servers, answered: answered);
  } finally {
    t.close();
  }
}

/// GameSpy 1 master: hello \secure\X, the validated list request, \ip\A:P entries to \final\; 4 MB, 20 s.
Future<List<Endpoint>> gamespyList(QueryEnv env, String hostPort, String game, String key) async =>
    (await gamespyQuery(env, hostPort, game, key)).servers;

class UtRecord {
  UtRecord(this.ip, this.port, this.queryPort, this.name, this.level, this.group, this.players, this.max, this.flags, this.bots);
  final String ip;
  final int port, queryPort;
  final String name, level, group;
  final int players, max, flags;
  final String bots;
  Map<String, Object?> toJson() => {
        'Ip': ip, 'Port': port, 'QueryPort': queryPort, 'Name': name, 'Level': level, 'Group': group,
        'Players': players, 'Max': max, 'Flags': flags, 'Bots': bots,
      };
}

Uint8List _fs(String s) => concatBytes([[s.length + 1], latin1Bytes(s), [0]]);

/// Like [ut2004List], also reporting whether the master completed the handshake and sent a valid header.
Future<({List<UtRecord> servers, bool answered})> ut2004Query(QueryEnv env, String host, int port, {int version = 3369}) async {
  final res = <UtRecord>[];
  final ip = await env.masters.open(env.net, host, port);
  final until = env.clock.nowMs() + 25000;
  if (ip == null) return (servers: res, answered: false);
  final t = await env.net.tcp(ip, port, 25000);
  if (t == null) return (servers: res, answered: false);
  final buf = <int>[];
  var totalRead = 0;
  const maxTotalBytes = 16 << 20;
  Future<Uint8List?> packet() async {
    Future<bool> fill(int n) async {
      while (buf.length < n) {
        final left = until - env.clock.nowMs();
        if (left <= 0 || totalRead >= maxTotalBytes) return false;
        final d = await t.read(65536, left);
        if (d == null || d.isEmpty) return false;
        totalRead += d.length;
        if (totalRead > maxTotalBytes) return false;
        buf.addAll(d);
      }
      return true;
    }

    if (!await fill(4)) return null;
    final len = ByteReader(buf).i32le();
    if (len < 0 || len > 1 << 20) return null;
    if (!await fill(4 + len)) return null;
    final p = Uint8List.fromList(buf.sublist(4, 4 + len));
    buf.removeRange(0, 4 + len);
    return p;
  }

  Future<void> send(List<int> body) => t.write(concatBytes([le32(body.length), body]));
  var answered = false;
  try {
    if (await packet() == null) return (servers: res, answered: false);
    await send(concatBytes([_fs(''), _fs(''), _fs('UT2K4CLIENT'), le32(version), [3], _fs('int'), Uint8List(13)]));
    var r = await packet();
    if (r == null || utString(ByteReader(r)) != 'APPROVED') return (servers: res, answered: false);
    await send(const [0]);
    r = await packet();
    if (r == null || utString(ByteReader(r)) != 'VERIFIED') return (servers: res, answered: false);
    await send(const [0, 0]);
    final hdr = await packet();
    if (hdr == null || hdr.length < 4) return (servers: res, answered: false);
    final count = ByteReader(hdr).i32le();
    if (count < 0) return (servers: res, answered: false);
    // the handshake and a count: the master's own answer (rule 73a, S-35)
    noteMasterAnswered();
    if (count == 0) answered = true;
    for (var i = 0; i < count && i < 20000; i++) {
      final d = await packet();
      if (d == null) break;
      try {
        final rd = ByteReader(d);
        rd.need(8);
        final addr = ipv4Of(d, 0);
        final gp = d[4] | (d[5] << 8), qp = d[6] | (d[7] << 8);
        rd.pos = 8;
        // the colour codes (0x1B and 3 colour bytes) go before the cleaning, which drops 0x1B alone (02 rule 37a)
        final name = _clean(cleanUtName(utString(rd)), 120), level = _clean(cleanUtName(utString(rd)), 64), group = _clean(utString(rd), 64);
        final np = rd.u8(), mp = rd.u8();
        var flags = 0;
        var bots = '';
        if (rd.pos + 4 <= d.length) {
          flags = rd.i32le();
          if (rd.pos < d.length) bots = _clean(utString(rd), 64);
        }
        res.add(UtRecord(addr, gp, qp, name, level, group, np, mp, flags, bots));
        answered = true;
      } on PacketError {
        break;
      }
    }
  } on PacketError {
    return (servers: res, answered: false);
  } finally {
    t.close();
  }
  return (servers: res, answered: answered);
}

/// UT2004 master (rule 28): length prefixed packets, the handshake, then one packet per server; 20000, 1 MB, 25 s.
Future<List<UtRecord>> ut2004List(QueryEnv env, String host, int port, {int version = 3369}) async =>
    (await ut2004Query(env, host, port, version: version)).servers;

String _clean(String s, int max) => TextSafe.clean(s, max);

/// Zandronum master (rule 19): parts of int32 6, each once; blocks of count + IPv4 + ports; int32 4 ends; Huffman allowed.
Future<List<Endpoint>> zandronumList(QueryEnv env, String host, int port) async {
  final res = <Endpoint>[];
  final seen = <int>{};
  var parts = 0;
  await udpMasterRead(env, host, port, concatBytes([[0xFF], le32(5660028), le16(2)]), (raw) {
    if (++parts > 64 || res.length >= 4000) return false;
    final x = zanDecode(raw);
    if (x == null || x.length < 4) return true;
    final code = ByteReader(x).i32le();
    if (code == 4) {
      noteMasterAnswered();
      return false;
    }
    if (code != 6 || x.length < 7 || !seen.add(x[4]) || x[5] != 8) return true;
    noteMasterAnswered();
    var p = 6;
    while (p < x.length && res.length < 4000) {
      final n = x[p++];
      if (n == 0 || p + 4 + 2 * n > x.length) break;
      final a = ipv4Of(x, p);
      p += 4;
      for (var i = 0; i < n; i++, p += 2) {
        final pt = x[p] | (x[p + 1] << 8);
        if (pt > 0 && publicV4(a)) res.add(Endpoint(a, pt));
      }
    }
    return true;
  });
  return res;
}

// OpenTTD Game Coordinator (rules 22, 23).

const int ottdMaxBytes = 4 << 20, ottdMaxPackets = 3000, ottdMaxServers = 3000;
const List<String> _ottdLands = ['Temperate', 'Arctic', 'Tropic', 'Toyland'];

class OttdListing {
  OttdListing(this.direct, this.inviteOnly, this.invites);
  final List<Endpoint> direct;
  final int inviteOnly;
  final List<ServerRecord> invites;
}

/// "+" and 1 to 32 letters or digits.
bool validInvite(String s) => RegExp(r'^\+[A-Za-z0-9]{1,32}$').hasMatch(s);

/// CLIENT_LISTING: type 4, protocol 6, game info 4, our name, cursor 0.
Uint8List ottdListingRequest() {
  final b = <int>[0, 0, 4, 6, 4, ...ascii.encode('reHLSW'), 0, 0, 0, 0, 0];
  b[0] = b.length;
  return Uint8List.fromList(b);
}

String _ottdStr(ByteReader r, [int max = 80]) {
  final start = r.pos;
  while (r.u8() != 0) {
    if (r.pos - start > max) throw const PacketError('openttd string');
  }
  return TextSafe.clean(utf8Of(r.b, start, r.pos - 1), max);
}

/// One listing packet (type 5): direct addresses added, invite rows kept; the count of the packet, -1 = bad packet.
int parseOttdListing(Uint8List pk, List<Endpoint> direct, List<ServerRecord> invites, void Function() invite) {
  if (pk.length < 3 || (pk[0] | (pk[1] << 8)) != pk.length || pk[2] != 5) return -1;
  try {
    final r = ByteReader(pk, 3);
    final count = r.u16le();
    for (var i = 0; i < count; i++) {
      final cs = _ottdStr(r, 100);
      final v = r.u8();
      if (v < 1 || v > 4) return -1;
      if (v >= 4) r.skip(r.u8() * 20);
      if (v >= 3) r.skip(8);
      if (v >= 2) r.skip(3);
      final name = _ottdStr(r);
      final rev = _ottdStr(r, 33);
      r.u8();
      final pw = r.u8() != 0;
      final max = r.u8(), on = r.u8();
      r.u8();
      if (v < 3) r.skip(4);
      final map = _ottdStr(r);
      final w = r.u16le(), h = r.u16le(), land = r.u8();
      r.u8();
      if (cs.startsWith('+')) {
        invite();
        if (invites.length < ottdMaxServers && name.isNotEmpty && validInvite(cs) && !invites.any((x) => x.invite == cs)) {
          invites.add(ServerRecord(
              name: TextSafe.clean(name, 80), game: '', players: on, max: max, map: map.isNotEmpty ? map : '${w}x$h',
              pingMs: 0, host: '', port: 0, password: pw, mode: land < _ottdLands.length ? _ottdLands[land] : '',
              invite: cs, version: rev));
        }
      } else {
        final a = splitAddr(cs);
        if (a != null && v4Bytes(a.$1) != null && publicV4(a.$1) && RegExp(r'^\d{1,5}$').hasMatch(cs.substring(cs.lastIndexOf(':') + 1)) &&
            a.$2 >= 1 && a.$2 <= 65535) {
          final ep = Endpoint(a.$1, a.$2);
          if (direct.length < ottdMaxServers && !direct.contains(ep)) direct.add(ep);
        }
      }
    }
    return count;
  } on PacketError {
    return -1;
  }
}

/// Reads the listing of one coordinator: 4 MB, 3000 packets, 3000 servers, 15 s.
Future<OttdListing> openTtdCoordinator(QueryEnv env, String host, int port) async {
  final direct = <Endpoint>[];
  final invites = <ServerRecord>[];
  var inviteOnly = 0;
  final ip = await env.masters.open(env.net, host, port);
  final until = env.clock.nowMs() + 15000;
  if (ip == null) return OttdListing(direct, 0, invites);
  final t = await env.net.tcp(ip, port, 15000);
  if (t == null) return OttdListing(direct, 0, invites);
  try {
    await t.write(ottdListingRequest());
    final buf = <int>[];
    var total = 0, packets = 0;
    var end = false;
    while (!end && total < ottdMaxBytes && packets < ottdMaxPackets && direct.length + invites.length < ottdMaxServers) {
      final left = until - env.clock.nowMs();
      if (left <= 0) break;
      final n = await t.read(8192, left);
      if (n == null || n.isEmpty) break;
      buf.addAll(n);
      total += n.length;
      var pos = 0;
      while (buf.length - pos >= 2 && !end) {
        final size = buf[pos] | (buf[pos + 1] << 8);
        if (size < 3) return OttdListing(direct, inviteOnly, invites);
        if (buf.length - pos < size) break;
        final pk = Uint8List.fromList(buf.sublist(pos, pos + size));
        pos += size;
        packets++;
        if (pk[2] == 5 && parseOttdListing(pk, direct, invites, () => inviteOnly++) == 0) end = true;
      }
      buf.removeRange(0, pos);
    }
  } finally {
    t.close();
  }
  return OttdListing(direct, inviteOnly, invites);
}
