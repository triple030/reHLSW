/// List rules and list parsers of the masters (03-masters): targets, LAN hosts, kinds, Steam rows and farms, HTTPS list bodies, backend lists.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/bound_log.dart';
import '../common/ip.dart' show isOwnNetwork, parseIPv6;
import '../common/json_bounded.dart';
import '../common/text.dart';
import '../query/arma3.dart' show dayzQueueFromKeywords;
import '../query/desc_mode.dart';
import '../query/doom_wads.dart';
import '../query/goldsrc.dart' show rustCountsFromKeywords;
import '../query/hll.dart';
import '../query/l4d2.dart';
import '../query/record.dart';
import 'quake_masters.dart' show goldSrcEngineApps;
import 'udp_master.dart';

/// IPv4 text to 4 bytes; null when not a dotted quad.
List<int>? v4Bytes(String s) {
  final p = s.split('.');
  if (p.length != 4) return null;
  final b = <int>[];
  for (final x in p) {
    // "012" is 12 here and 10 (octal) for the system's resolver, and 81 spellings of one address would each
    // have their own 300 ports
    if (x.length > 1 && x.codeUnitAt(0) == 0x30) return null;
    final n = _digitsOf(x, 3);
    if (n < 0 || n > 255) return null;
    b.add(n);
  }
  return b;
}

/// One to [max] ASCII digits as a number, else -1 (a pattern per part was the cost of every list read).
int _digitsOf(String x, int max) {
  if (x.isEmpty || x.length > max) return -1;
  var n = 0;
  for (var i = 0; i < x.length; i++) {
    final d = x.codeUnitAt(i) - 0x30;
    if (d < 0 || d > 9) return -1;
    n = n * 10 + d;
  }
  return n;
}

/// "a.b.c.d:p" or "[v6]:p" to host and port; null otherwise.
(String, int)? splitAddr(String s) {
  final i = s.lastIndexOf(':');
  if (i <= 0) return null;
  final port = int.tryParse(s.substring(i + 1));
  if (port == null) return null;
  var h = s.substring(0, i);
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  return (h, port);
}

final RegExp _mappedV4Rx = RegExp(r'^::ffff:(\d{1,3}(?:\.\d{1,3}){3})$', caseSensitive: false);
final RegExp _nonHostRx = RegExp(r'[^A-Za-z0-9.\-]+');
final RegExp _asciiLetterRx = RegExp('[A-Za-z]');
final RegExp _trailingDigitRx = RegExp(r'\d$');
final RegExp _alnumOnlyRx = RegExp(r'^[A-Za-z0-9]+$');
final RegExp _goldVerRx = RegExp(r'^1\.1\.\d');
final RegExp _htmlEntityRx = RegExp(r'&(#\d{1,7}|#x[0-9A-Fa-f]{1,6}|amp|lt|gt|quot|apos|nbsp);');
final RegExp _digits9Rx = RegExp(r'^\d{1,9}$');
final RegExp _v6GroupRx = RegExp(r'^[0-9A-Fa-f]{1,4}$');

/// IPv4 mapped IPv6 (::ffff:a.b.c.d) as IPv4.
String unmap(String h) {
  if (!h.contains(':')) return h;
  final m = _mappedV4Rx.firstMatch(h);
  return m == null ? h : m.group(1)!;
}

/// Addresses a master may name (rule 56): public only (an Internet master), or private ones too when [publicOnly] is false.
bool targetOk(String host, int port, {bool publicOnly = true}) {
  if (port < 1 || port > 65535) return false;
  final raw = host.startsWith('[') && host.endsWith(']') ? host.substring(1, host.length - 1) : host;
  final a = unmap(raw);
  final b = v4Bytes(a);
  if (b == null) {
    if (!a.contains(':')) return false;
    final v6 = parseIPv6(a);
    if (v6 == null || (v6[0] & 0xE0) != 0x20) return false;
    // Reject 6to4 (2002::/16), Teredo (2001:0::/32), NAT64, and any own/reserved IPv6 ranges.
    if (isOwnNetwork(a)) return false;
    return true;
  }
  if (b[0] == 0 || b[0] == 127 || b[0] >= 224 || (b[0] == 169 && b[1] == 254)) return false;
  if ((b[0] == 192 && b[1] == 0 && (b[2] == 0 || b[2] == 2)) ||
      (b[0] == 198 && (b[1] == 18 || b[1] == 19)) ||
      (b[0] == 198 && b[1] == 51 && b[2] == 100) ||
      (b[0] == 203 && b[1] == 0 && b[2] == 113)) {
    return false;
  }
  final priv = b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  return !priv || !publicOnly;
}

/// Targets of a list (rule 58): checked, duplicates once, 300 ports per address, 150000 in all.
List<Endpoint> targets(Iterable<Endpoint> list, {bool publicOnly = true}) => TargetSet(publicOnly: publicOnly).add(list);

/// Targets of a list that arrives in parts (rule 58 over all parts): [add] gives the new targets of each part.
class TargetSet {
  TargetSet({this.publicOnly = true});
  final bool publicOnly;
  final Map<String, int> _per = {};
  final Set<Endpoint> _seen = {};
  int length = 0;

  List<Endpoint> add(Iterable<Endpoint> list) {
    final out = <Endpoint>[];
    for (final e in list) {
      if (length >= 150000) break;
      if (!targetOk(e.host, e.port, publicOnly: publicOnly)) continue;
      final n = _per[e.host] ?? 0;
      if (n >= 300) continue;
      if (!_seen.add(e)) continue;
      _per[e.host] = n + 1;
      length++;
      out.add(e);
    }
    return out;
  }
}

/// Ports of one address in the rows of a list page (16 X90c): a safety net far above any real host (61 in the largest
/// recorded list); a hit is logged.
const int masterRowsPerAddress = 1024;

/// Rows a master names (rule 59): game and query port (0 = game + 1) pass, one row per address and game port.
List<ServerRecord> masterRows(List<ServerRecord> rows, {bool publicOnly = true}) {
  final out = <ServerRecord>[];
  final seen = <String>{};
  final perHost = <String, int>{};
  var cut = 0;
  final cutHosts = <String>{};
  for (final f in rows) {
    final qp = f.queryPort != 0 ? f.queryPort : f.port + 1;
    if (f.port < 1 || f.port > 65535 || qp < 1 || qp > 65535) continue;
    if (!targetOk(f.host, f.port, publicOnly: publicOnly) || !targetOk(f.host, qp, publicOnly: publicOnly)) continue;
    if (!seen.add('${f.host}:${f.port}')) continue;
    // a list page names no end of ports of one address (16 X90c)
    final n = perHost[f.host] ?? 0;
    if (n >= masterRowsPerAddress) {
      cut++;
      if (cutHosts.length < 4) cutHosts.add(f.host);
      continue;
    }
    perHost[f.host] = n + 1;
    out.add(f);
  }
  if (cut > 0) {
    BoundLog.hit('$masterRowsPerAddress ports per address in the rows of a master', '$cut rows left out (${cutHosts.join(', ')})');
  }
  return out;
}

const List<String> _lanEndings = ['.lan', '.local', '.home', '.internal', '.localdomain', '.home.arpa', '.intranet', '.corp'];

/// The host-like words of a source text (16 at most).
List<String> sourceHosts(String source) {
  final out = <String>[];
  for (final t in source.split(_nonHostRx)) {
    if (t.length <= 2 || t.length > 253 || !t.contains('.') || t.startsWith('.') || t.endsWith('.')) continue;
    if (out.any((x) => x.toLowerCase() == t.toLowerCase())) continue;
    out.add(t);
    if (out.length >= 16) break;
  }
  return out;
}

final RegExp _nonCanonOctalHexIntRx = RegExp(r'^(?:0x[0-9a-f]+|\d+|(?:0[0-7]+|0x[0-9a-f]+|\d+)(?:\.(?:0[0-7]+|0x[0-9a-f]+|\d+)){1,3})$', caseSensitive: false);

/// true or false when the word alone tells; null = a public looking name (DNS decides).
bool? lanByText(String host) {
  final b = v4Bytes(host);
  if (b != null) {
    return b[0] == 0 ||
        b[0] == 127 ||
        b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
        b[0] >= 224;
  }
  if (isOwnNetwork(host)) return true;
  // Reject non-canonical loose IPv4 forms (hex, octal, single-integer) that resolvers may map to own ranges.
  if (_nonCanonOctalHexIntRx.hasMatch(host)) {
    final parts = host.split('.');
    final hasHexOrOctalOrInt = parts.length == 1 ||
        parts.any((p) =>
            (p.length > 2 && p.codeUnitAt(0) == 0x30 && (p.codeUnitAt(1) == 0x78 || p.codeUnitAt(1) == 0x58)) ||
            (p.length > 1 && p.codeUnitAt(0) == 0x30));
    if (hasHexOrOctalOrInt) return true;
  }
  final l = host.toLowerCase();
  if (_lanEndings.any(l.endsWith)) return true;
  if (!_asciiLetterRx.hasMatch(host) || _trailingDigitRx.hasMatch(host)) return false;
  return null;
}

/// The master kinds and their readers (rule 2).
const Map<String, String> masterKinds = {
  'won2': 'Won2Master', 'dpmaster': 'Quake3DefaultMaster', 'dp': 'DpMaster', 'qwm': 'QuakeWorldMaster',
  'q2m': 'Quake2Master', 'd3m': 'IdTech4Master', 'odamexm': 'OdamexMaster', 'zanm': 'ZandronumMaster',
  'cubem': 'CubeMaster', 'ottd': 'OpenTtdMaster', 'valve': 'ValveMaster', 'steam': 'SteamNoListMaster',
  'gs1': 'GamespyMaster', 'gsm': 'GamespyMaster', 'gs2': 'Gamespy2Master', '333': 'Networks333Master', 'ut2k4': 'Ut2004Master',
  'mta': 'MtaSaMaster', 'mta05': 'Mta05Master', 'nwnm': 'NwnMaster', 'plutonium': 'PlutoniumMaster',
  'openra': 'OpenRaMaster', 'xash': 'XashMaster', 'pws': 'PowerServerMaster', 'avp2m': 'Avp2Master',
  'w3d': 'W3dHubMaster', 't2m': 'Tribes2Master', 'crymp': 'CryMpMaster', 'ddnet': 'DdnetMaster', 'openmp': 'OpenMpMaster',
  'soldat': 'SoldatMaster', 'quakeone': 'QuakeOneMaster', 'swat4': 'Swat4Master', 'bflist': 'BflistMaster', 'iw4x': 'Iw4xMaster', 'wardogs': 'WardogsMaster', 'ss14': 'Ss14Master', 'luanti': 'LuantiMaster', 'openrct2': 'OpenRct2Master', 'tpl': 'TemplateMaster',
};

/// A generated name: 12 to 32 letters and digits, the kind switching at least every third character.
bool randomToken(String name) {
  final n = name.trim();
  if (n.length < 12 || n.length > 32 || !_alnumOnlyRx.hasMatch(n)) return false;
  int kind(int c) => c >= 48 && c <= 57 ? 0 : (c >= 65 && c <= 90 ? 1 : 2);
  var sw = 0;
  for (var i = 1; i < n.length; i++) {
    if (kind(n.codeUnitAt(i)) != kind(n.codeUnitAt(i - 1))) sw++;
  }
  return sw * 3 >= n.length;
}

/// Farm IPs of a fetch (rule 42): 64 or more rows, or 10 or more with half the names repeated or generated.
List<(String, int)> farmIps(List<ServerRecord> rows) {
  final by = <String, List<String>>{};
  for (final f in rows) {
    (by[f.host] ??= []).add(f.name.trim());
  }
  final out = <(String, int)>[];
  by.forEach((ip, names) {
    final n = names.length;
    if (n >= 64 || (n >= 10 && ((n - names.toSet().length) * 2 >= n || names.where(randomToken).length * 2 >= n))) {
      out.add((ip, n));
    }
  });
  return out;
}

String _s(Map<dynamic, dynamic> e, String k, int max) => e[k] is String ? TextSafe.clean(e[k] as String, max) : '';
int _n(Map<dynamic, dynamic> e, String k) => e[k] is int ? e[k] as int : 0;

/// One row of the Web API answer (rule 40); null when the address is no IPv4.
ServerRecord? steamRow(GameDef d, Object? e, String goldVersion) {
  if (e is! Map) return null;
  final a = splitAddr(e['addr'] is String ? e['addr'] as String : '');
  if (a == null || v4Bytes(a.$1) == null || a.$2 < 1 || a.$2 > 65535) return null;
  final gp = _n(e, 'gameport');
  final ver = _s(e, 'version', 40);
  // a Source or Unreal app with version 1.1.x is no GoldSrc server
  final app = _n(e, 'appid');
  final gold = d.family == 'goldsrc' && (app == 0 || goldSrcEngineApps.contains(app)) && _goldVerRx.hasMatch(ver);
  final port = gp > 0 ? gp : a.$2;
  final unityBare = isUnityRichTextGame(d.key, appId: app);
  final map = e['map'] is String ? TextSafe.clean(stripRichTextTags(e['map'] as String, unityBare: unityBare), 60) : '';
  final folder = _s(e, 'gamedir', 40);
  final gametype = _s(e, 'gametype', 256);
  var players = _n(e, 'players').clamp(0, 100000);
  var max = _n(e, 'max_players').clamp(0, 100000);
  var bots = _n(e, 'bots').clamp(0, 100000);
  var queue = (d.key == 'dayz' || app == 221100) && gametype.isNotEmpty ? dayzQueueFromKeywords(gametype) : 0;
  var region = '';
  var rustCounted = false;
  if ((d.key == 'rust' || app == 252490) && gametype.isNotEmpty) {
    final rc = rustCountsFromKeywords(gametype, players: players, max: max);
    players = rc.players;
    max = rc.max;
    queue = rc.queue;
    region = rc.region;
    rustCounted = true;
  }
  final isKf2 = d.key == 'killingfloor2' || app == 232090;
  final isSe = d.key == 'spaceengineers' || app == 244850;
  if (isKf2) {
    if (bots > players) players = bots;
    bots = 0;
  }
  if (isSe) {
    bots = 0;
  }
  var mode = isL4d2Server(game: d.key, folder: folder, appId: app) && gametype.isNotEmpty
      ? l4d2ModeFromKeywords(gametype)
      : '';
  if (mode.isEmpty) {
    if (isKf2) {
      mode = kf2ModeFromKeywords(gametype);
    } else if (isSe) {
      mode = spaceEngineersModeFromKeywords(gametype);
    } else if (d.key == 'left4dead' || app == 500) {
      mode = l4d1ModeFromKeywords(gametype);
    } else if (d.key == 'dinodday' || app == 70000) {
      mode = dinoDDayMode(d, '', gametype);
    } else if (d.key == 'unturned' || app == 304930) {
      mode = unturnedModeFromKeywords(gametype);
    } else if (map.isNotEmpty && isHllServer(d.key, gamedir: folder, appId: app)) {
      mode = hllModeFromMap(map);
    }
  }
  final raw = ciMap<String>();
  final secRaw = e['secure'];
  if (secRaw == true || secRaw == 1 || secRaw == '1' || secRaw == 'true') {
    raw['secure'] = '1';
  } else if (secRaw == false || secRaw == 0 || secRaw == '0' || secRaw == 'false') {
    raw['secure'] = '0';
  }
  final os = _s(e, 'os', 16);
  if (os.isNotEmpty) raw['os'] = os;
  if (gametype.isNotEmpty) raw['keywords'] = gametype;
  return ServerRecord(
    name: e['name'] is String ? TextSafe.cleanName(stripRichTextTags(e['name'] as String, unityBare: unityBare), 100) : '',
    game: d.name,
    players: players,
    max: max,
    map: map,
    pingMs: 0,
    host: a.$1,
    port: port,
    folder: folder,
    proto: gold ? 48 : 0,
    mode: mode,
    region: region,
    queue: queue,
    queryPort: a.$2 != port ? a.$2 : 0,
    bots: bots,
    playersExcludeBots: !rustCounted && !isKf2 && !isSe,
    version: gold ? '$ver (P48)' : ver,
    appId: app,
    raw: raw.isEmpty ? null : raw,
  );
}

/// OpenRA rows of one mod (rule 31).
List<ServerRecord> parseOpenRa(String json, String mod, String gameName, String gameKey) {
  final out = <ServerRecord>[];
  if (json.length > 2 * 1024 * 1024) return out;
  final doc = boundedJson(json, maxChars: 2 * 1024 * 1024, maxDepth: 8);
  if (doc is! List) return out;
  String str(Map<dynamic, dynamic> e, String k, int max) {
    final v = e[k];
    // the one display cleaner first (16 X10), then no control character at all
    final s = v is String ? TextSafe.clean(decodeHtmlEntities(v), TextSafe.maxIn) : (v is num || v is bool ? '$v' : '');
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

  int numOf(Map<dynamic, dynamic> e, String k, int lo, int hi) {
    final v = e[k];
    final n = v is int ? v : (v is String ? tryInt(v) ?? 0 : 0);
    return n < lo ? lo : (n > hi ? hi : n);
  }

  var seen = 0;
  for (final e in doc) {
    if (++seen > 5000) break;
    if (e is! Map) continue;
    final mods = str(e, 'mods', 80);
    final at = mods.indexOf('@');
    final m = at >= 0 ? mods.substring(0, at) : mods;
    if (m.toLowerCase() != mod.toLowerCase()) continue;
    final a = splitAddr(str(e, 'address', 64));
    if (a == null || v4Bytes(a.$1) == null || a.$2 < 1 || a.$2 > 65535 || !publicV4(a.$1)) continue;
    final state = numOf(e, 'state', 0, 9);
    final map = str(e, 'map', 80);
    out.add(ServerRecord(
      name: str(e, 'name', 80),
      game: gameName,
      players: numOf(e, 'players', 0, 1000),
      max: numOf(e, 'maxplayers', 0, 1000),
      map: map.length > 8 ? map.substring(0, 8) : map,
      pingMs: 0,
      host: a.$1,
      port: a.$2,
      password: str(e, 'protected', 8).toLowerCase() == 'true',
      folder: m,
      mode: switch (state) { 1 => 'Waiting', 2 => 'Playing', 3 => 'Over', _ => '' },
      gameKey: gameKey,
      version: at >= 0 ? mods.substring(at + 1) : '',
      bots: numOf(e, 'bots', 0, 1000),
      queryPort: a.$2,
    ));
  }
  return out;
}

class NwnEntry {
  NwnEntry(this.host, this.port, this.name, this.module, this.players, this.max, this.pw, this.build, this.gtype);
  final String host;
  final int port;
  final String name, module;
  final int players, max;
  final bool pw;
  final String build;
  final int gtype;
}

/// The Beamdog NWN EE list (rule 32).
List<NwnEntry> parseNwnList(String json) {
  final out = <NwnEntry>[];
  final doc = boundedJson(json, maxChars: 4 * 1024 * 1024, maxDepth: 8);
  if (doc is! List) return out;
  for (final e in doc) {
    if (out.length >= 5000) break;
    if (e is! Map || e['host'] is! String || e['port'] is! int) continue;
    final h = e['host'] as String, port = e['port'] as int;
    if (v4Bytes(h) == null || !publicV4(h) || port < 1 || port > 65535) continue;
    out.add(NwnEntry(h, port, _s(e, 'session_name', 120), _s(e, 'module_name', 64), _n(e, 'current_players'),
        _n(e, 'max_players'), e['passworded'] == true, _s(e, 'build', 20), e['game_type'] is int ? e['game_type'] as int : -1));
  }
  return out;
}

class MtaEntry {
  MtaEntry(this.host, this.port, this.name, this.players, this.max, this.version, this.password, [this.map = '']);
  final String host;
  final int port;
  final String name;
  final int players, max;
  final String version;
  final bool password;
  final String map;
}

/// The MTA:SA binary list, format 2 (rule 33).
List<MtaEntry> parseMtaList(List<int> b, {int limit = 20000}) {
  final res = <MtaEntry>[];
  if (b.length < 20 || b[0] != 0 || b[1] != 0 || b[2] != 0 || b[3] != 2) return res;
  var p = 12;
  while (p + 28 <= b.length && res.length < limit) {
    final len = (b[p + 4] << 8) | b[p + 5];
    if (len < 26 || p + len > b.length) break;
    final end = p + len;
    var q = p + 6;
    final ip = '${b[q + 3]}.${b[q + 2]}.${b[q + 1]}.${b[q]}';
    final port = (b[q + 4] << 8) | b[q + 5];
    final pl = (b[q + 6] << 8) | b[q + 7], mx = (b[q + 8] << 8) | b[q + 9];
    q += 10;
    if (q >= end) break;
    final n = b[q++];
    if (q + n >= end) break;
    final name = utf8.decode(b.sublist(q, q + n), allowMalformed: true);
    q += n;
    final vn = b[q++];
    if (q + vn > end) break;
    final ver = String.fromCharCodes(b.sublist(q, q + vn));
    q += vn;
    final pw = q < end && b[q] == 1;
    if (port > 0 && publicV4(ip)) {
      res.add(MtaEntry(ip, port, TextSafe.clean(name, 120), pl, mx, TextSafe.clean(ver, 20), pw));
    }
    p = end;
  }
  return res;
}

final RegExp _retroRow = RegExp(
    r'<tr>\s{0,40}<td>[^<]{0,600}(?:<span[^>]{0,100}>[^<]{0,100}</span>[^<]{0,300})?</td>\s{0,40}<td>([^<]{1,200})</td>\s{0,40}<td>(\d{1,3}(?:\.\d{1,3}){3}):(\d{1,5})</td>\s{0,40}<td>([^<]{0,100})</td>\s{0,40}<td>(\d{1,4})\s{0,5}/\s{0,5}(\d{1,4})</td>\s{0,40}</tr>');

String htmlDecode(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(_htmlEntityRx, (m) {
    final t = m.group(1)!;
    if (t.startsWith('#x')) return String.fromCharCode(int.parse(t.substring(2), radix: 16).clamp(0, 0x10FFFF));
    if (t.startsWith('#')) return String.fromCharCode(int.parse(t.substring(1)).clamp(0, 0x10FFFF));
    return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': '\u00a0'}[t]!;
  });
}

/// The MTA 0.5 HTML table (rule 34): bounded pattern, 400 KB, 2000 rows.
List<MtaEntry> parseMta05(String html, {int limit = 2000}) {
  final res = <MtaEntry>[];
  if (html.isEmpty || html.length > 400000) return res;
  for (final m in _retroRow.allMatches(html)) {
    if (res.length >= limit) break;
    final ip = m.group(2)!, port = int.parse(m.group(3)!);
    // public addresses only, as every other list (16 X90)
    if (v4Bytes(ip) == null || !publicV4(ip) || port < 1 || port > 65535) continue;
    res.add(MtaEntry(ip, port, TextSafe.clean(htmlDecode(m.group(1)!), 120), int.parse(m.group(5)!),
        int.parse(m.group(6)!), '0.5', false, TextSafe.clean(htmlDecode(m.group(4)!), 64)));
  }
  return res;
}

/// Sauerbraten master text (rule 21): "addserver IP PORT", public IPv4, the info port (port + 1); 5000 lines, 4000 servers.
List<Endpoint> parseCubeList(String text) {
  final res = <Endpoint>[];
  var lines = 0;
  for (final line in text.split('\n')) {
    if (++lines > 5000 || res.length >= 4000) break;
    final p = line.trim().split(' ').where((x) => x.isNotEmpty).toList();
    if (p.length < 3 || p[0] != 'addserver' || v4Bytes(p[1]) == null || !_digits9Rx.hasMatch(p[2])) continue;
    final port = int.parse(p[2]);
    if (port < 1 || port > 65534 || !publicV4(p[1])) continue;
    res.add(Endpoint(p[1], port + 1));
  }
  return res;
}

/// Doom and Doom II under the Odamex and Zandronum lists (rules 20, 20d): the IWAD the server names, else the map.
List<ServerRecord> doomShape(GameDef asking, String family, List<ServerRecord> rows) {
  if (asking.family == family) return rows;
  return [
    for (final f in rows)
      if (asking.key != 'doom' && asking.key != 'doom2' || _doomKey(f.map, f.raw?['iwad'] ?? '', noMap: 'doom2') == asking.key) f.copyWith(game: asking.name)
  ];
}

final RegExp _episodeMap = RegExp(r'^E\dM\d', caseSensitive: false);

/// "doom" or "doom2" of a carrier's row: its IWAD (rule 20d), else its map `ExMy` Doom (rule 20); without a map
/// [noMap] (a list row Doom II as the old app, a single answer not known yet Doom).
String _doomKey(String map, String iwad, {String noMap = 'doom'}) {
  final k = doomKeyOfIwad(iwad);
  if (k.isNotEmpty) return k;
  if (map.isEmpty) return noMap;
  return _episodeMap.hasMatch(map) ? 'doom' : 'doom2';
}

/// Odamex and Zandronum are the ways Doom servers are asked, not games of their own (rule 20a).
const Set<String> doomCarriers = {'odamex', 'zandronum'};

/// A game the user picks from a list: every game but the Doom carriers (rule 20a).
bool isListedGame(GameDef g) => !doomCarriers.contains(g.key);

/// The game name a row of [game] shows under (rules 20a, 20d): a carrier's row under Doom or Doom II by the [iwad] it
/// names, else by its map (`ExMy` or not known yet Doom); every other name stays.
String shownGameName(Catalog c, String game, String map, {String iwad = ''}) {
  final d = c.byName(game);
  if (d == null || isListedGame(d)) return game;
  return c.byKey(_doomKey(map, iwad))?.name ?? game;
}

/// The games whose query asks a server of [d] (rule 20a): Doom and Doom II through the carriers, every other game itself.
List<GameDef> askedAs(Catalog c, GameDef d) {
  if (d.family.isNotEmpty || (d.key != 'doom' && d.key != 'doom2')) return [d];
  final carriers = [for (final g in c.games) if (doomCarriers.contains(g.key)) g];
  return carriers.isEmpty ? [d] : carriers;
}

/// The game whose query asks the servers of a Doom master.
GameDef doomProbeDef(Catalog c, GameDef asking, String family) =>
    asking.family == family ? asking : (c.games.where((g) => g.family == family).firstOrNull ?? asking);

/// UT2004 master rows by game group (rule 29).
bool ut2004GroupKeeps(String source, String group) {
  final i = source.indexOf(':');
  final want = i >= 0 ? source.substring(i + 1) : '';
  final g = group.toLowerCase();
  if (want.isEmpty) return !(g.contains('kfgametype') || g.contains('roteamgame') || g.startsWith('kf'));
  final w = want.toLowerCase();
  return g.contains(w) || (w == 'kfgametype' && g.startsWith('kf'));
}

/// An address a backend list may hold (rule 50): a.b.c.d:p or [v6]:p.
Endpoint? serviceAddr(String s) {
  if (s.length < 9 || s.length > 64) return null;
  final i = s.lastIndexOf(':');
  if (i <= 0) return null;
  final port = _digitsOf(s.substring(i + 1), 5);
  if (port < 1 || port > 65535) return null;
  final h = s.substring(0, i);
  if (!h.startsWith('[')) return v4Bytes(h) == null ? null : Endpoint(h, port);
  if (!h.endsWith(']')) return null;
  final v6 = h.substring(1, h.length - 1);
  if (!v6IsValid(v6)) return null;
  return Endpoint('[${v6.toLowerCase()}]', port);
}

/// An IPv6 text: hex groups of 1 to 4 digits, at most one "::", 8 groups (an IPv4 tail counts 2).
bool v6IsValid(String v6) {
  if (v6.length < 2 || v6.length > 45 || !v6.contains(':')) return false;
  var t = v6;
  var groups = 0;
  final dot = t.lastIndexOf(':');
  if (t.substring(dot + 1).contains('.')) {
    if (v4Bytes(t.substring(dot + 1)) == null) return false;
    t = '${t.substring(0, dot + 1)}0:0';
  }
  final dbl = '::'.allMatches(t).length;
  if (dbl > 1 || t.contains(':::')) return false;
  for (final g in t.split(':')) {
    if (g.isEmpty) continue;
    if (!_v6GroupRx.hasMatch(g)) return false;
    groups++;
  }
  if ((t.startsWith(':') && !t.startsWith('::')) || (t.endsWith(':') && !t.endsWith('::'))) return false;
  return dbl == 1 ? groups < 8 : groups == 8;
}

class ServiceEntry {
  ServiceEntry(this.key, this.at, this.ok, this.addrs);
  final String key;
  final DateTime at;
  final bool ok;
  final List<Endpoint> addrs;
}

/// Backend merge of a fresh round (rule 52).
List<ServiceEntry> serviceMerge(List<ServiceEntry> old, Map<String, List<Endpoint>> fresh, DateTime now) {
  final res = <String, ServiceEntry>{};
  for (final o in old) {
    if (now.difference(o.at) < const Duration(days: 7)) res[o.key] = ServiceEntry(o.key, o.at, false, o.addrs);
  }
  fresh.forEach((k, got) {
    if (k.isEmpty || k.length > 200) return;
    final clean = <Endpoint>[];
    final seen = <Endpoint>{};
    for (final e in got) {
      if (targetOk(e.host, e.port) && seen.add(e) && clean.length < 100000) clean.add(e);
    }
    // rule 73a: an empty fresh list is an answer of no servers; a list whose every address was refused is no answer
    if (clean.isEmpty && got.isNotEmpty) return;
    final o = res[k];
    if (o != null && clean.length * 2 < o.addrs.length && now.difference(o.at) < const Duration(hours: 1)) {
      res[k] = ServiceEntry(k, o.at, false, {...o.addrs, ...clean}.take(100000).toList());
    } else if (o != null && clean.length > o.addrs.length * 4 && clean.length > o.addrs.length + 2000 && now.difference(o.at) < const Duration(hours: 1)) {
      // rule 52a: a sudden flood (a hostile or hijacked master) is held for the hour; the old list stays, not ok
      res[k] = ServiceEntry(k, o.at, false, o.addrs);
    } else {
      res[k] = ServiceEntry(k, now, true, clean);
    }
  });
  final keys = res.keys.toList()..sort();
  return [for (final k in keys.take(64)) res[k]!];
}

/// A game without a built-in source (or "steam") gets one from its own slot entries (rule 63).
String effectiveSource(GameDef d, List<String> entries, {String gameKey = ''}) {
  if (d.onlineSource.isNotEmpty && d.onlineSource != 'steam') return d.onlineSource;
  String withPort(String e, int p) => e.contains('/') ? e : '$e/$p';
  switch (d.family) {
    case 'q3':
      final dp = entries.where((e) => e.split('/').length == 3).toList();
      return dp.isEmpty ? '' : 'dp:${dp.join(',')}';
    case 'q2':
      return entries.isEmpty ? '' : 'q2m:${entries.map((e) => withPort(e, 27900)).join(',')}';
    case 'qw':
      return entries.isEmpty ? '' : 'qwm:${entries.map((e) => withPort(e, 27000)).join(',')}';
    case 'd3':
      return entries.isEmpty ? '' : 'd3m:${entries.map((e) => withPort(e, 27650)).join(',')}';
    case 'goldsrc':
      return 'won2';
    case 'gs1' || 'gs3':
      return gameKey.contains(':') ? 'gs1:$gameKey' : '';
  }
  return '';
}
