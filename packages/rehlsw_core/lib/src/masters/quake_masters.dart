/// UDP master readers of the id and Half-Life games: WON, Valve 0x31, dpmaster, QuakeWorld, Quake 2, Doom 3, Odamex (03-masters).
library;

import 'dart:convert';

import '../common/bytes.dart';
import '../common/json_bounded.dart';
import '../query/family.dart';
import '../query/record.dart';
import 'lists.dart' show v4Bytes;
import 'master_cache.dart' show noteMasterAnswered;
import 'udp_master.dart';

final RegExp _gamedirRx = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');
final RegExp _portSepRx = RegExp('[+,]');

bool _ff4(List<int> d) => d.length >= 4 && d[0] == 0xFF && d[1] == 0xFF && d[2] == 0xFF && d[3] == 0xFF;

/// WON: "e" + token; FF FF FF FF 66 0A|0D + next token + 6 byte entries; token 0 ends; 100 pages, past 3000 stops.
Future<List<Endpoint>> wonList(QueryEnv env, String hostPort) async {
  final (host, port) = splitHostPort(hostPort, 27010);
  final res = <Endpoint>[];
  await udpMasterPages(env, host, port, const [0x65, 0, 0, 0, 0], 100, 3000, (d) {
    if (d.length < 10 || !_ff4(d) || d[4] != 0x66 || (d[5] != 0x0A && d[5] != 0x0D)) return null;
    noteMasterAnswered();
    final tok = d.sublist(6, 10);
    for (var o = 10; o + 6 <= d.length; o += 6) {
      res.add(ep4(d, o, (d[o + 4] << 8) | d[o + 5]));
    }
    if (tok.every((b) => b == 0) || res.length > 3000) return null;
    return [0x65, ...tok];
  });
  return res;
}

/// Valve 0x31: paged by the last address; 0.0.0.0:0 or a page that does not move ends; 200 pages, [max] entries.
/// A gamedir page of 200 or more from an hlmaster-node master: its HTTPS list is read too. [answered] hears each valid page.
Future<List<Endpoint>> valveList(
  QueryEnv env,
  String host,
  int port,
  String filter, {
  int max = udpMasterCap,
  void Function()? answered,
  bool Function()? cancelled,
}) async {
  final res = <Endpoint>[];
  final seen = <Endpoint>{};
  var last = '0.0.0.0:0';
  List<int> req(String l) => [0x31, 0xFF, ...latin1Bytes('$l\x00$filter\x00')];
  await udpMasterPages(
    env,
    host,
    port,
    req(last),
    200,
    3000,
    (d) {
      if (d.length < 12 || !_ff4(d) || d[4] != 0x66 || d[5] != 0x0A) return null;
      noteMasterAnswered();
      answered?.call();
      var end = false;
      var lastAddr = last;
      for (var o = 6; o + 6 <= d.length; o += 6) {
        final ep = ep4(d, o, (d[o + 4] << 8) | d[o + 5]);
        if (ep.host == '0.0.0.0' && ep.port == 0) {
          end = true;
          break;
        }
        if (seen.add(ep)) res.add(ep);
        lastAddr = ep.toString();
      }
      if (end || lastAddr == last || res.length >= max) return null;
      last = lastAddr;
      return req(last);
    },
    cancelled: cancelled,
  );
  if (cancelled?.call() ?? false) return res;
  if (res.length >= 200 && filter.startsWith(r'\gamedir\') && _gamedirRx.hasMatch(filter.substring(9))) {
    final a = await env.net.getUrl('https://$host:8443/api/servers?gamedir=${filter.substring(9)}',
        maxBytes: 8000000, timeoutMs: 10000);
    if (a != null && a.status == 200) {
      final doc = boundedJson(utf8.decode(a.body, allowMalformed: true), maxChars: 8000000, maxDepth: 16);
      if (doc is List) {
        for (final sv in doc.take(max)) {
          final s = sv is Map && sv['address'] is String ? sv['address'] as String : '';
          final i = s.lastIndexOf(':');
          if (i <= 0) continue;
          final ip = s.substring(0, i), pt = int.tryParse(s.substring(i + 1));
          if (pt == null || pt < 1 || pt > 65535 || v4Bytes(ip) == null) continue;
          final ep = Endpoint(ip, pt);
          if (seen.add(ep)) res.add(ep);
        }
      }
    }
  }
  return res;
}

/// The Web API knows GoldSrc games by their app: a GoldSrc gamedir filter gets \appid\N in front.
const Map<String, int> goldSrcAppOf = {
  r'\gamedir\valve': 70, r'\gamedir\cstrike': 10, r'\gamedir\tfc': 20, r'\gamedir\dod': 30, r'\gamedir\dmc': 40,
  r'\gamedir\gearbox': 50, r'\gamedir\ricochet': 60, r'\gamedir\czero': 80,
};
String apiFilter(String filter) =>
    _hlAll.contains(filter) ? r'\appid\70' : (goldSrcAppOf.containsKey(filter) ? '\\appid\\${goldSrcAppOf[filter]}$filter' : filter);

/// Filters the Web API answers through app 70 (every Half-Life mod; measured: `\gamedir\ns` alone gives no row;
/// the old Sven Co-op mod runs on app 70, Sven Co-op 5 is its own game, app 225840).
const Set<String> _hlAll = {r'\gamedir\valve', r'\gamedir\ns', r'\gamedir\svencoop', ''};

/// The Steam apps of the GoldSrc engine games (Half-Life and its Valve mods, Condition Zero Deleted Scenes, Blue Shift).
const Set<int> goldSrcEngineApps = {10, 20, 30, 40, 50, 60, 70, 80, 100, 130};

/// The Web API filters of a source, each once.
List<String> apiFilters(List<String> filters) => {for (final f in filters) apiFilter(f)}.toList();

/// The port of a community entry host/A[+B] for a filter: gamedir filters A, appid filters B; null = not asked (27010 only, appid).
int? valvePortFor(String entry, String filter) {
  final pp = entry.split('/');
  final ports = pp.length > 1 ? pp[1].split(_portSepRx) : const <String>[];
  final appid = filter.startsWith(r'\appid\');
  if (appid && ports.length == 1 && ports[0] == '27010') return null;
  final s = ports.length > 1 && appid ? ports[1] : (ports.isNotEmpty ? ports[0] : '');
  return int.tryParse(s) ?? 27011;
}

/// dpmaster: "getservers PROTO empty full"; getserversResponse + "\" + 6 bytes; ends at \EOT with 3 zero bytes or the packet end
/// (rule 13: an address starting E O T is a server; rule 13b: id and Activision masters end every packet with EOT). Rule 13a: an entry of 12 hex digits is the address as text
/// (the first Quake 3 master format, still spoken by the Elite Force masters): 8 digits IPv4, 4 digits port.
Future<List<Endpoint>> dpmasterList(QueryEnv env, String hostPort, String protocol, {int port = 27950}) async {
  final (host, hp) = splitHostPort(hostPort, port);
  final res = <Endpoint>[];
  final req = concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes('getservers $protocol empty full\n')]);
  await udpMasterRead(env, host, hp, req, (d) {
    if (d.length >= 22 && _ff4(d) && latin1Of(d, 4, 22) == 'getserversResponse') noteMasterAnswered();
    return dpmasterTake(d, res);
  });
  return res;
}

int _hexOf(int c) => c >= 0x30 && c <= 0x39 ? c - 0x30 : (c >= 0x61 && c <= 0x66 ? c - 0x57 : (c >= 0x41 && c <= 0x46 ? c - 0x37 : -1));

/// The entries of one master packet added to [res]; false: the list ended (or is full).
bool dpmasterTake(List<int> d, List<Endpoint> res) {
  if (!latin1Of(d).contains('getserversResponse')) return true;
  var p = 4 + 'getserversResponse'.length;
  while (p < d.length) {
    if (d[p] == 0x5C && p + 4 <= d.length && d[p + 1] == 0x45 && d[p + 2] == 0x4F && (d[p + 3] == 0x54 || d[p + 3] == 0x46)) {
      final atEnd = p + 4 == d.length;
      final zeros = p + 7 <= d.length && d[p + 4] == 0 && d[p + 5] == 0 && d[p + 6] == 0;
      // rule 13b: EOF or EOT with three zeros ends the list; a bare EOT at the packet end ends this packet only
      if (zeros || (atEnd && d[p + 3] == 0x46)) return false;
      if (atEnd) return true;
    }
    // 12 hex digits up to the next "\" or the packet end: the address as text
    if (d[p] == 0x5C && p + 13 <= d.length && (p + 13 == d.length || d[p + 13] == 0x5C)) {
      var hex = true;
      final v = List<int>.filled(6, 0);
      for (var k = 0; k < 12 && hex; k++) {
        final h = _hexOf(d[p + 1 + k]);
        if (h < 0) {
          hex = false;
        } else {
          v[k >> 1] = (v[k >> 1] << 4) | h;
        }
      }
      if (hex) {
        if (res.length >= udpMasterCap) return false;
        final port = (v[4] << 8) | v[5];
        if (port > 0) res.add(Endpoint('${v[0]}.${v[1]}.${v[2]}.${v[3]}', port));
        p += 13;
        continue;
      }
    }
    // rule 13c: an IPv6 entry ("/", 16 bytes, port) is skipped whole, no IPv4 address out of its bytes
    if (d[p] == 0x2F && p + 19 <= d.length) {
      p += 19;
      continue;
    }
    if (d[p] == 0x5C && p + 7 <= d.length) {
      if (res.length >= udpMasterCap) return false;
      res.add(ep4(d, p + 1, (d[p + 5] << 8) | d[p + 6]));
      p += 7;
    } else {
      p++;
    }
  }
  return true;
}

/// QuakeWorld master: "c\n\0"; FF FF FF FF 64 0A + 6 byte entries.
Future<List<Endpoint>> qwList(QueryEnv env, String host, int port) async {
  final res = <Endpoint>[];
  await udpMasterRead(env, host, port, const [0x63, 10, 0], (d) {
    // Verify the header so stray packets are not parsed as server lists or counted as answers
    if (d.length < 6 || !_ff4(d) || d[4] != 0x64) return true;
    noteMasterAnswered();
    for (var o = 6; o + 6 <= d.length && res.length < udpMasterCap; o += 6) {
      res.add(ep4(d, o, (d[o + 4] << 8) | d[o + 5]));
    }
    return res.length < udpMasterCap;
  });
  return res;
}

/// Quake 2 master: "query\n"; FF FF FF FF "servers" + 1 byte + 6 byte entries.
Future<List<Endpoint>> q2List(QueryEnv env, String host, int port) async {
  final res = <Endpoint>[];
  await udpMasterRead(env, host, port, latin1Bytes('query\n'), (d) {
    if (d.length < 12 || !_ff4(d) || d[4] != 0x73) return true;
    noteMasterAnswered();
    for (var o = 12; o + 6 <= d.length && res.length < udpMasterCap; o += 6) {
      res.add(ep4(d, o, (d[o + 4] << 8) | d[o + 5]));
    }
    return res.length < udpMasterCap;
  });
  return res;
}

/// Doom 3 master: FF FF "getServers" 00 + int 0 + 2 zero bytes; FF FF "servers" 00 + entries, port little endian.
Future<List<Endpoint>> d3List(QueryEnv env, String host, int port) async {
  final res = <Endpoint>[];
  final req = concatBytes([const [0xFF, 0xFF], latin1Bytes('getServers\x00'), const [0, 0, 0, 0, 0, 0]]);
  await udpMasterRead(env, host, port, req, (d) {
    if (d.length < 10 || d[0] != 0xFF || d[1] != 0xFF || d[2] != 0x73 || d[3] != 0x65) return true;
    noteMasterAnswered();
    for (var o = 10; o + 6 <= d.length && res.length < udpMasterCap; o += 6) {
      res.add(ep4(d, o, d[o + 4] | (d[o + 5] << 8)));
    }
    return res.length < udpMasterCap;
  });
  return res;
}

/// Odamex master: int32 777123; the same int, count, entries (port little endian); public IPv4, port 0 dropped; 4000.
Future<List<Endpoint>> odamexList(QueryEnv env, String host, int port) async {
  final res = <Endpoint>[];
  await udpMasterRead(env, host, port, le32(777123), (d) {
    if (d.length < 6 || ByteReader(d).i32le() != 777123) return false;
    noteMasterAnswered();
    var n = d[4] | (d[5] << 8);
    if (n > 4000) n = 4000;
    for (var i = 0, o = 6; i < n && o + 6 <= d.length; i++, o += 6) {
      final pt = d[o + 4] | (d[o + 5] << 8);
      final ep = ep4(d, o, pt);
      if (pt > 0 && publicV4(ep.host)) res.add(ep);
    }
    return false;
  });
  return res;
}
