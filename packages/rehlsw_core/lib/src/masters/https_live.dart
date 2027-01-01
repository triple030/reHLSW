/// HTTPS live-detail and snapshot fallbacks for masters whose JSON already holds full live status,
/// players and rules (W3D Hub / C&C Renegade, CryMP / Crysis, Plutonium / CoD BO1/BO2/MW3/WaW, OpenRA).
library;

import 'dart:async';
import 'dart:convert';

import '../catalog/game_def.dart';
import '../common/json_bounded.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import '../query/family.dart';
import '../query/q3.dart';
import '../query/record.dart';
import 'https_masters.dart';
import 'lists.dart';
import 'old_masters.dart';
import 'udp_master.dart';

const int _httpsCacheTtlMs = 8000;

class _HttpsCacheEntry {
  _HttpsCacheEntry(this.at, this.body);
  final int at;
  final String body;
  Map<String, Object?>? index;
  String indexKind = '';
}

final Expando<Map<String, _HttpsCacheEntry>> _httpsCache = Expando<Map<String, _HttpsCacheEntry>>('httpsLiveCache');
final Expando<Map<String, Completer<_HttpsCacheEntry?>>> _httpsInFlight =
    Expando<Map<String, Completer<_HttpsCacheEntry?>>>('httpsLiveInFlight');

String _cleanStr(Object? v, int max) {
  final s = v is String ? TextSafe.clean(v, TextSafe.maxIn) : (v is num || v is bool ? '$v' : '');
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

int _clampInt(Object? v, int lo, int hi) {
  final n = v is int ? v : (v is String ? tryInt(v) ?? 0 : 0);
  return n < lo ? lo : (n > hi ? hi : n);
}

String _httpsPart(GameDef d) {
  for (final p in d.onlineSource.split(';')) {
    final t = p.trim();
    if (t.startsWith('w3d:') || t.startsWith('crymp') || t.startsWith('plutonium:') || t.startsWith('openra:') || t.startsWith('soldat') || t.startsWith('swat4') || t.startsWith('bflist:') || t.startsWith('iw4x') || t.startsWith('ss14') || t.startsWith('luanti') || t.startsWith('openrct2')) {
      return t;
    }
  }
  return '';
}

/// True when [d] has an HTTPS master source that carries live server details/players.
bool hasHttpsLiveFallback(GameDef d) => _httpsPart(d).isNotEmpty;

String _configuredUrl(QueryEnv env, String listKey, String fallback) {
  for (final u in env.catalog.masterLists[listKey] ?? const <String>[]) {
    if (u.startsWith('https://')) return u;
  }
  return fallback;
}

Future<_HttpsCacheEntry?> _fetchCachedEntry(QueryEnv env, String url, int maxBytes, {Map<String, String>? headers}) async {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty || isOwnMasterHost(uri.host)) return null;
  final now = env.clock.nowMs();
  final bag = _httpsCache[env] ??= <String, _HttpsCacheEntry>{};
  final hit = bag[url];
  if (hit != null && now - hit.at >= 0 && now - hit.at < _httpsCacheTtlMs) {
    return hit;
  }
  final inflight = _httpsInFlight[env] ??= <String, Completer<_HttpsCacheEntry?>>{};
  final pending = inflight[url];
  if (pending != null) return await pending.future;
  final done = Completer<_HttpsCacheEntry?>();
  inflight[url] = done;
  _HttpsCacheEntry? result;
  try {
    final ans = await env.net.getUrl(url, maxBytes: maxBytes, timeoutMs: 12000, headers: headers);
    if (ans != null && ans.status >= 200 && ans.status <= 299) {
      final body = utf8.decode(ans.body, allowMalformed: true);
      if (bag.length >= 16) bag.clear();
      result = _HttpsCacheEntry(env.clock.nowMs(), body);
      bag[url] = result;
    }
    return result;
  } finally {
    inflight.remove(url);
    if (!done.isCompleted) done.complete(result);
  }
}

Future<String?> _fetchCached(QueryEnv env, String url, int maxBytes, {Map<String, String>? headers}) async =>
    (await _fetchCachedEntry(env, url, maxBytes, headers: headers))?.body;

Map<String, Object?> _indexed(_HttpsCacheEntry entry, String kind, Map<String, Object?> Function(String body) build) {
  final hit = entry.index;
  if (hit != null && entry.indexKind == kind) return hit;
  final idx = build(entry.body);
  entry.index = idx;
  entry.indexKind = kind;
  return idx;
}

/// Splits a Plutonium source argument into normalized game slugs (e.g. `t6mp,t6zm` -> `{'t6mp', 't6zm'}`).
Set<String> plutoniumGameSlugs(String game) => {
      for (final s in game.split(','))
        if (s.trim().isNotEmpty) s.trim(),
    };

/// Parses one Plutonium JSON entry into a [ServerRecord]; null if invalid or for another game.
ServerRecord? parsePlutoniumEntry(Map<dynamic, dynamic> e, String game, GameDef d, {Set<String>? games}) {
  final allowed = games ?? plutoniumGameSlugs(game);
  if (!allowed.contains(e['game'])) return null;
  final ip = e['ip'], port = e['port'];
  if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) return null;
  final rawName = e['hostname'] is String ? Q3Text.strip(rawText(e['hostname'] as String, RawText.q3)) : '';
  final name = _cleanStr(rawName, 120);
  final humans = e['players'] is List ? (e['players'] as List).length : 0;
  final max = _clampInt(e['maxplayers'], 0, 1000);
  final bots = _clampInt(e['bots'], 0, 1000);
  final total = (humans + bots).clamp(0, 1000);
  final map = _cleanStr(e['map'], 64);
  final gt = _cleanStr(e['gametype'], 32);
  final mode = gt.isEmpty ? '' : tableMode(d, gt);
  final rev = e['revision'];
  final ver = rev is int && rev > 0 ? 'r$rev' : _cleanStr(rev, 24);
  return ServerRecord(
    name: name.isNotEmpty ? name : '$ip:$port',
    game: d.name,
    players: total,
    max: max,
    map: map,
    pingMs: 0,
    host: ip,
    port: port,
    password: e['password'] == true,
    mode: mode,
    bots: bots,
    botsByServer: true,
    version: ver,
    queryPort: port,
  );
}

/// Parses all Plutonium rows of [game] (single or comma-separated slugs) from the `/api/servers` JSON list.
List<ServerRecord> parsePlutoniumRows(String json, String game, GameDef d) {
  final out = <ServerRecord>[];
  if (json.length > 8000000) return out;
  final doc = boundedJson(json, maxChars: 8000000, maxDepth: 16);
  if (doc is! List) return out;
  final games = plutoniumGameSlugs(game);
  final seen = <String>{};
  for (final e in doc.take(20000)) {
    if (e is! Map) continue;
    final rec = parsePlutoniumEntry(e, game, d, games: games);
    if (rec != null && seen.add('${rec.host}:${rec.port}')) out.add(rec);
  }
  return out;
}

LiveResult _w3dEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final st = e['status'] is Map ? e['status'] as Map : const <Object?, Object?>{};
  var map = _cleanStr(st['map'], 64);
  final mapLower = map.toLowerCase();
  if (mapLower.endsWith('.mix') || mapLower.endsWith('.lsd')) map = map.substring(0, map.length - 4);
  final pl = st['players'];
  final ver = _cleanStr(st['version'] ?? e['version'], 32);
  final res = LiveResult()
    ..info = ServerRecord(
      name: _cleanStr(st['name'], 120),
      game: d.name,
      players: st['numplayers'] is int ? _clampInt(st['numplayers'], 0, 1000) : (pl is List ? _clampInt(pl.length, 0, 1000) : 0),
      max: _clampInt(st['maxplayers'], 0, 1000),
      map: map,
      pingMs: 0,
      host: host,
      port: port,
      password: st['password'] == true,
      version: ver,
      queryPort: port,
    );
  final teamNames = <int, String>{};
  if (st['teams'] is List) {
    for (final tm in (st['teams'] as List).take(8)) {
      if (tm is! Map) continue;
      final id = tm['id'];
      final tname = _cleanStr(tm['name'], 32);
      if (id is int && tname.isNotEmpty) {
        teamNames[id] = tname;
        final sc = _clampInt(tm['score'], -999999, 999999);
        res.rules.add(('team_${tname.toLowerCase()}_score', '$sc'));
      }
    }
  }
  if (pl is List) {
    for (final p in pl.take(256)) {
      if (p is! Map) continue;
      final nick = _cleanStr(p['nick'], 64);
      if (nick.isEmpty) continue;
      final tid = p['team'];
      final team = tid is int ? (teamNames[tid] ?? '$tid') : _cleanStr(tid, 24);
      final score = p['score'] is int ? p['score'] as int : _clampInt(p['kills'], -99999, 99999);
      final deaths = p['deaths'] is int ? p['deaths'] as int : null;
      res.players.add(PlayerInfo(nick, score, '', team: team, deaths: deaths));
    }
  }
  res.rules.add(('source', 'W3D Hub (HTTPS)'));
  final region = _cleanStr(e['region'], 40);
  if (region.isNotEmpty) res.rules.add(('region', region));
  final channel = _cleanStr(e['channel'], 40);
  if (channel.isNotEmpty) res.rules.add(('channel', channel));
  final rem = _cleanStr(st['remaining'], 32);
  if (rem.isNotEmpty) res.rules.add(('remaining', rem));
  final started = _cleanStr(st['started'], 40);
  if (started.isNotEmpty) res.rules.add(('started', started));
  res.clean();
  return res;
}

Map<String, Object?> _indexW3d(String json) {
  final idx = <String, Object?>{};
  if (json.length > w3dMax) return idx;
  final doc = boundedJson(json, maxChars: w3dMax, maxDepth: 8);
  if (doc is! List) return idx;
  for (final e in doc.take(w3dEntries)) {
    if (e is! Map) continue;
    final g = e['game'], addr = e['address'], p = e['port'];
    if (g is String && addr is String && p is int) {
      idx.putIfAbsent('$g\u0000$addr:$p', () => e);
    }
  }
  return idx;
}

/// Parses a single W3D Hub live detail entry for [ip]:[port] (C&C Renegade etc.).
LiveResult? parseW3dLive(String json, String game, GameDef d, String host, String ip, int port) {
  final e = _indexW3d(json)['$game\u0000$ip:$port'];
  return e is Map ? _w3dEntryToLive(e, d, host, port) : null;
}

LiveResult _crympEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final map = _cleanStr(e['mapnm'], 64);
  final ver = e['ver'];
  final mode = _cleanStr(e['rules'], 48);
  final res = LiveResult()
    ..info = ServerRecord(
      name: _cleanStr(e['name'], 120),
      game: d.name,
      players: _clampInt(e['numpl'], 0, 1000),
      max: _clampInt(e['maxpl'], 0, 1000),
      map: map.isNotEmpty ? map : _cleanStr(e['map'], 64),
      pingMs: 0,
      host: host,
      port: port,
      password: e['pass'] == '1' || e['pass'] == true,
      mode: mode,
      queryPort: port,
      version: ver is int && ver > 0 && ver < 1000000 ? '$ver' : '',
    );
  if (e['players'] is List) {
    for (final p in (e['players'] as List).take(256)) {
      if (p is! Map) continue;
      final name = _cleanStr(p['name'], 64);
      if (name.isEmpty) continue;
      final kills = p['kills'] is int ? p['kills'] as int : 0;
      final deaths = p['deaths'] is int ? p['deaths'] as int : null;
      final tid = p['team'];
      final team = tid == 1 ? 'NK' : (tid == 2 ? 'US' : (tid is int && tid > 0 ? '$tid' : ''));
      res.players.add(PlayerInfo(name, kills, '', team: team, deaths: deaths));
    }
  }
  res.rules.add(('source', 'CryMP (HTTPS)'));
  if (mode.isNotEmpty) res.rules.add(('gametype', mode));
  final timel = _cleanStr(e['timel'], 32);
  if (timel.isNotEmpty) res.rules.add(('timeleft', timel));
  if (e['dx10'] is bool) res.rules.add(('dx10', '${e['dx10']}'));
  if (e['friendlyfire'] is bool) res.rules.add(('friendlyfire', '${e['friendlyfire']}'));
  if (e['anticheat'] is bool) res.rules.add(('anticheat', '${e['anticheat']}'));
  if (e['ranked'] != null) res.rules.add(('ranked', _cleanStr(e['ranked'], 16)));
  final pak = _cleanStr(e['pak'], 160);
  if (pak.isNotEmpty) res.rules.add(('pak', pak));
  final desc = _cleanStr(e['desc'], 200);
  if (desc.isNotEmpty) res.rules.add(('description', desc));
  res.clean();
  return res;
}

Map<String, Object?> _indexCrymp(String json) {
  final idx = <String, Object?>{};
  if (json.length > crympMax) return idx;
  final doc = boundedJson(json, maxChars: crympMax, maxDepth: 8);
  if (doc is! List) return idx;
  for (final e in doc.take(crympEntries)) {
    if (e is! Map) continue;
    final ips = <String>{
      if (e['ip'] is String) e['ip'] as String,
      if (e['public_ip'] is String) e['public_ip'] as String,
    };
    final ports = <int>{
      if (e['port'] is int) e['port'] as int,
      if (e['public_port'] is int) e['public_port'] as int,
    };
    for (final i in ips) {
      for (final p in ports) {
        idx.putIfAbsent('$i:$p', () => e);
      }
    }
  }
  return idx;
}

/// Parses a single CryMP live detail entry for [ip]:[port] (Crysis).
LiveResult? parseCrympLive(String json, GameDef d, String host, String ip, int port) {
  final e = _indexCrymp(json)['$ip:$port'];
  return e is Map ? _crympEntryToLive(e, d, host, port) : null;
}

LiveResult? _plutoniumEntryToLive(Map<dynamic, dynamic> e, String game, Set<String> games, GameDef d, String host) {
  final rec = parsePlutoniumEntry(e, game, d, games: games);
  if (rec == null) return null;
  final res = LiveResult()..info = rec.copyWith(host: host);
  if (e['players'] is List) {
    for (final p in (e['players'] as List).take(256)) {
      if (p is! Map) continue;
      final rawUser = p['username'] is String ? Q3Text.strip(rawText(p['username'] as String, RawText.q3)) : '';
      final name = _cleanStr(rawUser, 64);
      if (name.isEmpty) continue;
      final ping = p['ping'] is int ? '${p['ping']}' : '';
      res.players.add(PlayerInfo(name, 0, ping));
    }
  }
  res.rules.add(('source', 'Plutonium (HTTPS)'));
  final gt = _cleanStr(e['gametype'], 32);
  if (gt.isNotEmpty) res.rules.add(('gametype', gt));
  if (e['hardcore'] is bool) res.rules.add(('hardcore', '${e['hardcore']}'));
  res.rules.add(('bots', '${_clampInt(e['bots'], 0, 1000)}'));
  if (e['voice'] != null) res.rules.add(('voice', _cleanStr(e['voice'], 16)));
  if (e['revision'] != null) res.rules.add(('revision', _cleanStr(e['revision'], 24)));
  final desc = _cleanStr(e['description'], 200);
  if (desc.isNotEmpty) res.rules.add(('description', desc));
  final codInfo = e['codInfo'];
  if (codInfo is String && codInfo.isNotEmpty) {
    final normalized = codInfo.startsWith(r'\') ? codInfo : '\\$codInfo';
    for (final (rawK, rawV) in keyValPairs(normalized)) {
      final k = _cleanStr(rawK, 40);
      final v = _cleanStr(rawV, 120);
      if (k.isNotEmpty && v.isNotEmpty) res.rules.add((k, v));
    }
  }
  res.clean();
  return res;
}

Map<String, Object?> _indexPlutonium(String json) {
  final idx = <String, Object?>{};
  if (json.length > 8000000) return idx;
  final doc = boundedJson(json, maxChars: 8000000, maxDepth: 16);
  if (doc is! List) return idx;
  for (final e in doc.take(20000)) {
    if (e is! Map) continue;
    final g = e['game'], ip = e['ip'], p = e['port'];
    if (g is String && ip is String && p is int) {
      idx.putIfAbsent('$g\u0000$ip:$p', () => e);
    }
  }
  return idx;
}

/// Parses a single Plutonium live detail entry for [ip]:[port] (CoD BO1, BO2, MW3, WaW).
LiveResult? parsePlutoniumLive(String json, String game, GameDef d, String host, String ip, int port) {
  final idx = _indexPlutonium(json);
  final games = plutoniumGameSlugs(game);
  for (final slug in games) {
    final e = idx['$slug\u0000$ip:$port'];
    if (e is Map) return _plutoniumEntryToLive(e, game, games, d, host);
  }
  return null;
}

LiveResult _openRaEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  String cleanHtml(Object? v, int max) => _cleanStr(v is String ? decodeHtmlEntities(v) : v, max);
  final mods = cleanHtml(e['mods'], 80);
  final at = mods.indexOf('@');
  final m = at >= 0 ? mods.substring(0, at) : mods;
  final state = _clampInt(e['state'], 0, 9);
  final map = _cleanStr(e['map'], 80);
  final mode = switch (state) { 1 => 'Waiting', 2 => 'Playing', 3 => 'Over', _ => '' };
  final res = LiveResult()
    ..info = ServerRecord(
      name: cleanHtml(e['name'], 80),
      game: d.name,
      players: _clampInt(e['players'], 0, 1000),
      max: _clampInt(e['maxplayers'], 0, 1000),
      map: map.length > 8 ? map.substring(0, 8) : map,
      pingMs: 0,
      host: host,
      port: port,
      password: _cleanStr(e['protected'], 8).toLowerCase() == 'true',
      folder: m,
      mode: mode,
      gameKey: d.key,
      version: at >= 0 ? mods.substring(at + 1) : '',
      bots: _clampInt(e['bots'], 0, 1000),
      queryPort: port,
    );
  res.rules.add(('source', 'OpenRA Master (HTTPS)'));
  if (mods.isNotEmpty) res.rules.add(('mods', mods));
  if (mode.isNotEmpty) res.rules.add(('state', mode));
  final loc = cleanHtml(e['location'], 64);
  if (loc.isNotEmpty) res.rules.add(('location', loc));
  res.rules.add(('spectators', '${_clampInt(e['spectators'], 0, 1000)}'));
  res.rules.add(('bots', '${_clampInt(e['bots'], 0, 1000)}'));
  final started = _cleanStr(e['started'], 40);
  if (started.isNotEmpty) res.rules.add(('started', started));
  res.clean();
  return res;
}

Map<String, Object?> _indexOpenRa(String json) {
  final idx = <String, Object?>{};
  if (json.length > 2 * 1024 * 1024) return idx;
  final doc = boundedJson(json, maxChars: 2 * 1024 * 1024, maxDepth: 8);
  if (doc is! List) return idx;
  for (final e in doc.take(5000)) {
    if (e is! Map) continue;
    final mods = _cleanStr(e['mods'], 80);
    final at = mods.indexOf('@');
    final m = (at >= 0 ? mods.substring(0, at) : mods).toLowerCase();
    final addr = _cleanStr(e['address'], 64);
    if (m.isNotEmpty && addr.isNotEmpty) {
      idx.putIfAbsent('$m\u0000$addr', () => e);
    }
  }
  return idx;
}

/// Parses a single OpenRA live detail entry for [ip]:[port].
LiveResult? parseOpenRaLive(String json, String mod, GameDef d, String host, String ip, int port) {
  final e = _indexOpenRa(json)['${mod.toLowerCase()}\u0000$ip:$port'];
  return e is Map ? _openRaEntryToLive(e, d, host, port) : null;
}

LiveResult _soldatEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final name = _cleanStr(e['Name'], 128);
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$host:$port',
      game: d.name,
      players: _clampInt(e['NumPlayers'], 0, 1000),
      max: _clampInt(e['MaxPlayers'], 0, 1000),
      bots: _clampInt(e['NumBots'], 0, 1000),
      botsByServer: true,
      map: _cleanStr(e['CurrentMap'], 64),
      pingMs: 0,
      host: host,
      port: port,
      password: e['Private'] == true,
      mode: _cleanStr(e['GameStyle'], 32),
      version: _cleanStr(e['Version'], 24),
      queryPort: port,
    );
  res.rules.add(('source', 'Soldat Lobby (HTTPS)'));
  for (final (k, field) in const [
    ('country', 'Country'),
    ('os', 'OS'),
    ('info', 'Info'),
    ('realistic', 'Realistic'),
    ('survival', 'Survival'),
    ('anticheat', 'AC'),
  ]) {
    final v = _cleanStr(e[field], 128);
    if (v.isNotEmpty) res.rules.add((k, v));
  }
  res.clean();
  return res;
}

Map<String, Object?> _indexSoldat(String json) {
  final idx = <String, Object?>{};
  if (json.length > soldatMax) return idx;
  final doc = boundedJson(json, maxChars: soldatMax, maxDepth: 8);
  if (doc is! Map || doc['Servers'] is! List) return idx;
  for (final e in (doc['Servers'] as List).take(soldatEntries)) {
    if (e is! Map) continue;
    final sip = e['IP'], sport = e['Port'];
    if (sip is String && sport is int) {
      idx.putIfAbsent('$sip:$sport', () => e);
    }
  }
  return idx;
}

/// Parses live detail for one Soldat server from the `/v0/servers` JSON object.
LiveResult? parseSoldatLive(String json, GameDef d, String host, String ip, int port) {
  final idx = _indexSoldat(json);
  final e = idx['$ip:$port'] ?? idx['$host:$port'];
  return e is Map ? _soldatEntryToLive(e, d, host, port) : null;
}

LiveResult _swat4EntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final st = e['status'] is Map ? e['status'] as Map : const <Object?, Object?>{};
  final name = _cleanStr(st['hostname_clean'] ?? e['name_clean'] ?? st['hostname'] ?? e['hostname'], 128);
  final gn = _cleanStr(st['gamename'], 24);
  final gv = _cleanStr(st['gamever'], 24);
  final gnl = gn.toLowerCase();
  final ver = (gnl == 'swat 4' || gnl == 'swat4')
      ? gv
      : (gn.isNotEmpty && gv.isNotEmpty ? '$gn $gv' : (gv.isNotEmpty ? gv : gn));
  final sport = e['port'];
  final p = sport is int ? sport : port;
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$host:$p',
      game: d.name,
      players: _clampInt(st['player_num'], 0, 256),
      max: _clampInt(st['player_max'], 0, 256),
      map: _cleanStr(st['mapname'], 64),
      pingMs: 0,
      host: host,
      port: p,
      password: st['passworded'] == true,
      mode: _cleanStr(st['gametype'], 32),
      version: ver,
      queryPort: p < 65535 ? p + 1 : p,
    );
  res.rules.add(('source', 'swat4stats.com (HTTPS)'));
  final country = _cleanStr(e['country_human'] ?? e['country'], 48);
  if (country.isNotEmpty) res.rules.add(('country', country));
  if (gn.isNotEmpty) res.rules.add(('gamename', gn));
  if (gv.isNotEmpty) res.rules.add(('gamever', gv));
  final rnum = st['round_num'], rmax = st['round_max'];
  if (rnum is int && rmax is int && rmax > 0) res.rules.add(('round', '$rnum/$rmax'));
  res.clean();
  return res;
}

Map<String, Object?> _indexSwat4(String json) {
  final idx = <String, Object?>{};
  if (json.length > swat4Max) return idx;
  final doc = boundedJson(json, maxChars: swat4Max, maxDepth: 8);
  if (doc is! List) return idx;
  for (final e in doc.take(swat4Entries)) {
    if (e is! Map) continue;
    final sip = e['ip'], sport = e['port'];
    if (sip is String && sport is int) {
      idx.putIfAbsent('$sip:$sport', () => e);
      if (sport < 65535) idx.putIfAbsent('$sip:${sport + 1}', () => e);
    }
  }
  return idx;
}

/// Parses a single SWAT 4 Stats live detail entry for [ip]:[port].
LiveResult? parseSwat4Live(String json, GameDef d, String host, String ip, int port) {
  final idx = _indexSwat4(json);
  final e = idx['$ip:$port'] ?? idx['$host:$port'];
  return e is Map ? _swat4EntryToLive(e, d, host, port) : null;
}

LiveResult _bflistEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, String ip, int port) {
  final ep = e['port'];
  final qp = e['queryPort'];
  final gamePort = ep is int && ep >= 1 && ep <= 65535 ? ep : port;
  final queryPort = qp is int && qp >= 1 && qp <= 65535 ? qp : gamePort;
  final name = _cleanStr(e['name'], 120);
  final gt = _cleanStr(e['gameType'], 32);
  final mode = gt.isEmpty ? '' : tableMode(d, gt);
  var bots = 0;
  final players = <PlayerInfo>[];
  final pl = e['players'];
  if (pl is List) {
    for (final p in pl.take(256)) {
      if (p is! Map) continue;
      final pn = _cleanStr(p['name'], 64);
      final tag = _cleanStr(p['tag'], 32);
      if (p['aibot'] == true || tag.toUpperCase().startsWith('BOT')) bots++;
      final full = tag.isEmpty ? pn : (pn.isEmpty ? tag : '$tag $pn');
      if (full.isEmpty) continue;
      final deaths = p['deaths'] is int ? p['deaths'] as int : null;
      final pingVal = _clampInt(p['ping'], 0, 9999);
      players.add(PlayerInfo(
        full,
        _clampInt(p['score'], -999999, 999999),
        pingVal > 0 ? '$pingVal' : '',
        team: _cleanStr(p['teamLabel'], 32),
        deaths: deaths,
      ));
    }
  }
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$gamePort',
      game: d.name,
      players: _clampInt(e['numPlayers'], 0, 1000),
      max: _clampInt(e['maxPlayers'], 0, 1000),
      bots: bots.clamp(0, 1000),
      map: _cleanStr(e['mapName'], 64),
      mode: mode,
      password: e['password'] == true,
      version: _cleanStr(e['gameVersion'], 24),
      pingMs: 0,
      host: host,
      port: gamePort,
      queryPort: queryPort,
    );
  res.players.addAll(players);
  void addRule(String k, Object? v) {
    final s = _cleanStr(v, 80);
    if (s.isNotEmpty) res.rules.add((k, s));
  }
  addRule('gamevariant', e['gameVariant'] ?? e['gameId']);
  addRule('gametype', gt);
  addRule('mapsize', e['mapSize']);
  addRule('ranked', e['ranked']);
  addRule('anticheat', e['anticheat']);
  addRule('friendlyfire', e['friendlyfire']);
  addRule('timelimit', e['timelimit']);
  addRule('roundspermap', e['roundsPerMap']);
  addRule('ticketratio', e['ticketratio']);
  res.rules.add(('source', 'bflist.io (HTTPS)'));
  res.clean();
  return res;
}

Map<String, Object?> _indexBflist(String json) {
  final idx = <String, Object?>{};
  if (json.length > bflistMax) return idx;
  final doc = boundedJson(json, maxChars: bflistMax, maxDepth: 12);
  if (doc is! Map || doc['servers'] is! List) return idx;
  for (final e in (doc['servers'] as List).take(bflistEntries)) {
    if (e is! Map) continue;
    final eip = e['ip'], ep = e['port'], qp = e['queryPort'];
    if (eip is! String) continue;
    if (ep is int) idx.putIfAbsent('$eip:$ep', () => e);
    if (qp is int) idx.putIfAbsent('$eip:$qp', () => e);
  }
  return idx;
}

/// Parses a single bflist.io live detail entry for [ip]:[port].
LiveResult? parseBflistLive(String json, GameDef d, String host, String ip, int port) {
  final e = _indexBflist(json)['$ip:$port'];
  return e is Map ? _bflistEntryToLive(e, d, host, ip, port) : null;
}

LiveResult _iw4xEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final rawHost = e['hostname'] is String ? Q3Text.strip(rawText(e['hostname'] as String, RawText.q3)) : '';
  final name = _cleanStr(rawHost, 128);
  final gt = _cleanStr(e['gametype'], 32);
  final gtDisplay = _cleanStr(e['gametype_display'], 48);
  final mapped = gt.isNotEmpty && d.modes != null ? tableMode(d, gt) : '';
  final mode = (mapped.isNotEmpty && mapped != gt) ? mapped : (gtDisplay.isNotEmpty ? gtDisplay : gt);
  final protoRaw = e['protocol'];
  final proto = protoRaw is int && protoRaw > 0 && protoRaw < 100000 ? protoRaw : 0;
  final ver = _cleanStr(e['version'], 24);
  final priv = e['isPrivate'];
  final locked = priv == 1 || priv == true || e['password'] == true;
  final rawBots = e['bots'];
  final parsedBots = rawBots is int ? rawBots : (rawBots is String ? tryInt(rawBots.trim()) : null);
  final hasBots = parsedBots != null && parsedBots >= 0 && parsedBots <= 1000;
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$host:$port',
      game: d.name,
      players: _clampInt(e['clients'], 0, 1000),
      max: _clampInt(e['sv_maxclients'], 0, 1000),
      bots: hasBots ? parsedBots : 0,
      botsByServer: hasBots,
      playersExcludeBots: true,
      map: _cleanStr(e['mapname'], 64),
      folder: _cleanStr(e['fs_game'], 64),
      mode: mode,
      password: locked,
      proto: proto,
      version: ver.isNotEmpty ? ver : (proto > 0 ? 'P$proto' : ''),
      desc: _cleanStr(e['gamename'], 32),
      pingMs: 0,
      host: host,
      port: port,
      queryPort: port,
    );
  res.rules.add(('source', 'IW4x Master (HTTPS)'));
  void addRule(String k, Object? v) {
    final s = _cleanStr(v, 80);
    if (s.isNotEmpty) res.rules.add((k, s));
  }
  addRule('gamename', e['gamename']);
  addRule('gametype', gt);
  addRule('version', e['version']);
  if (proto > 0) res.rules.add(('protocol', '$proto'));
  if (e['fs_game'] is String) addRule('fs_game', e['fs_game']);
  res.rules.add(('bots', '${_clampInt(e['bots'], 0, 1000)}'));
  if (e['aimAssist'] != null) addRule('aimAssist', e['aimAssist']);
  if (e['securityLevel'] != null) addRule('securityLevel', e['securityLevel']);
  if (e['ranked'] != null) addRule('ranked', e['ranked']);
  res.clean();
  return res;
}

Map<String, Object?> _indexIw4x(String json) {
  final idx = <String, Object?>{};
  if (json.length > iw4xMax) return idx;
  final doc = boundedJson(json, maxChars: iw4xMax, maxDepth: 16);
  if (doc is! Map || doc['servers'] is! List) return idx;
  for (final e in (doc['servers'] as List).take(iw4xEntries)) {
    if (e is! Map) continue;
    final eip = e['ip'], ep = e['port'];
    if (eip is String && v4Bytes(eip) != null && publicV4(eip) && ep is int && ep >= 1 && ep <= 65535) {
      idx.putIfAbsent('$eip:$ep', () => e);
    }
  }
  return idx;
}

/// Parses a single IW4x live detail entry for [ip]:[port] (Call of Duty: MW2).
LiveResult? parseIw4xLive(String json, GameDef d, String host, String ip, int port) {
  final idx = _indexIw4x(json);
  final e = idx['$ip:$port'] ?? idx['$host:$port'];
  return e is Map ? _iw4xEntryToLive(e, d, host, port) : null;
}

LiveResult _luantiEntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final name = _cleanStr(e['name'], 120);
  final gameId = _cleanStr(e['gameid'], 64);
  final gameIdLow = gameId.toLowerCase();
  final mode = (gameIdLow == 'luanti' || gameIdLow == 'minetest') ? '' : gameId;
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$host:$port',
      game: d.name,
      gameKey: 'luanti',
      players: _clampInt(e['clients'], 0, 10000),
      max: _clampInt(e['clients_max'], 0, 10000),
      map: _cleanStr(e['mapgen'], 64),
      mode: mode,
      password: e['password'] == true,
      version: _cleanStr(e['version'], 40),
      desc: _cleanStr(e['description'], 200),
      pingMs: 0,
      host: host,
      port: port,
      queryPort: port,
    );
  if (e['clients_list'] is List) {
    for (final p in (e['clients_list'] as List).take(256)) {
      if (p is! String) continue;
      final pn = _cleanStr(p, 64);
      if (pn.isNotEmpty) res.players.add(PlayerInfo(pn, 0, ''));
    }
  }
  res.rules.add(('source', 'Luanti Server List (HTTPS)'));
  for (final (k, field) in const [
    ('gameid', 'gameid'),
    ('version', 'version'),
    ('mapgen', 'mapgen'),
    ('pvp', 'pvp'),
    ('creative', 'creative'),
    ('damage', 'damage'),
    ('url', 'url'),
    ('continent', 'geo_continent'),
    ('description', 'description'),
  ]) {
    final v = _cleanStr(e[field], 200);
    if (v.isNotEmpty) res.rules.add((k, v));
  }
  res.clean();
  return res;
}

Map<String, Object?> _indexLuanti(String json) {
  final idx = <String, Object?>{};
  if (json.length > luantiMax) return idx;
  final doc = boundedJson(json, maxChars: luantiMax, maxDepth: 10);
  if (doc is! Map || doc['list'] is! List) return idx;
  for (final e in (doc['list'] as List).take(luantiEntries)) {
    if (e is! Map) continue;
    final rawAddr = e['address'], ep = e['port'];
    if (rawAddr is String && ep is int) {
      idx.putIfAbsent('${rawAddr.trim().toLowerCase()}:$ep', () => e);
    }
  }
  return idx;
}

/// Parses a single Luanti live detail entry for [host]/[ip]:[port] including `clients_list`.
LiveResult? parseLuantiLive(String json, GameDef d, String host, String ip, int port) {
  final idx = _indexLuanti(json);
  final e = idx['${host.toLowerCase()}:$port'] ?? idx['${ip.toLowerCase()}:$port'];
  return e is Map ? _luantiEntryToLive(e, d, host, port) : null;
}

LiveResult _openRct2EntryToLive(Map<dynamic, dynamic> e, GameDef d, String host, int port) {
  final name = _cleanStr(stripOpenRct2Format(e['name'] is String ? e['name'] as String : ''), 120);
  final desc = _cleanStr(stripOpenRct2Format(e['description'] is String ? e['description'] as String : ''), 200);
  var map = '';
  final gi = e['gameInfo'];
  if (gi is Map && gi['mapSize'] is Map) {
    final ms = gi['mapSize'] as Map;
    final mx = ms['x'], my = ms['y'];
    if (mx is int && my is int && mx > 0 && my > 0 && mx <= 9999 && my <= 9999) {
      map = '${mx}x$my';
    }
  }
  final res = LiveResult()
    ..info = ServerRecord(
      name: name.isNotEmpty ? name : '$host:$port',
      game: d.name,
      gameKey: 'openrct2',
      players: _clampInt(e['players'], 0, 1000),
      max: _clampInt(e['maxPlayers'], 0, 1000),
      map: map,
      password: e['requiresPassword'] == true,
      version: _cleanStr(e['version'], 40),
      desc: desc,
      pingMs: 0,
      host: host,
      port: port,
      queryPort: port,
    );
  res.rules.add(('source', 'OpenRCT2 Master (HTTPS)'));
  final ver = _cleanStr(e['version'], 40);
  if (ver.isNotEmpty) res.rules.add(('version', ver));
  if (map.isNotEmpty) res.rules.add(('map_size', map));
  if (gi is Map) {
    if (gi['guests'] is int) res.rules.add(('guests', '${gi['guests']}'));
    if (gi['parkValue'] is int) res.rules.add(('park_value', '${gi['parkValue']}'));
    if (gi['cash'] is int) res.rules.add(('cash', '${gi['cash']}'));
  }
  final prov = e['provider'];
  if (prov is Map) {
    final pn = _cleanStr(stripOpenRct2Format(prov['name'] is String ? prov['name'] as String : ''), 64);
    final pw = _cleanStr(stripOpenRct2Format(prov['website'] is String ? prov['website'] as String : ''), 128);
    if (pn.isNotEmpty) res.rules.add(('provider', pn));
    if (pw.isNotEmpty) res.rules.add(('website', pw));
  }
  if (desc.isNotEmpty) res.rules.add(('description', desc));
  res.clean();
  return res;
}

Map<String, Object?> _indexOpenRct2(String json) {
  final idx = <String, Object?>{};
  if (json.length > openRct2Max) return idx;
  final doc = boundedJson(json, maxChars: openRct2Max, maxDepth: 10);
  if (doc is! Map || doc['servers'] is! List) return idx;
  for (final e in (doc['servers'] as List).take(openRct2Entries)) {
    if (e is! Map) continue;
    final p = e['port'];
    if (p is! int) continue;
    final ipObj = e['ip'];
    final v4 = ipObj is Map && ipObj['v4'] is List ? ipObj['v4'] as List : const <Object?>[];
    for (final x in v4) {
      if (x is String) idx.putIfAbsent('$x:$p', () => e);
    }
  }
  return idx;
}

/// Parses a single OpenRCT2 live detail entry for [host]/[ip]:[port].
LiveResult? parseOpenRct2Live(String json, GameDef d, String host, String ip, int port) {
  final idx = _indexOpenRct2(json);
  final e = idx['$ip:$port'] ?? idx['$host:$port'];
  return e is Map ? _openRct2EntryToLive(e, d, host, port) : null;
}

String _normSs14Addr(String raw) => raw.trim().toLowerCase().replaceFirst(RegExp(r'/$'), '');

LiveResult _ss14RecordToLive(ServerRecord rec) {
  final res = LiveResult()..info = rec;
  final raw = rec.raw;
  if (raw != null) {
    for (final kv in raw.entries) {
      if (kv.value.isNotEmpty) res.rules.add((kv.key, kv.value));
    }
  } else {
    res.rules.add(('source', 'SS14 Hub (HTTPS)'));
    if (rec.invite.isNotEmpty) res.rules.add(('address', rec.invite));
  }
  if (rec.region.isNotEmpty) res.rules.add(('region', rec.region));
  if (rec.queue > 0) res.rules.add(('queue', '${rec.queue}'));
  res.clean();
  return res;
}

Map<String, Object?> _indexSs14(String json, String gameName) {
  final idx = <String, Object?>{};
  for (final rec in parseSs14(json, gameName)) {
    final norm = _normSs14Addr(rec.invite);
    if (norm.isEmpty) continue;
    idx.putIfAbsent(norm, () => rec);
    final uri = Uri.tryParse(rec.invite);
    if (uri == null || uri.host.isEmpty) continue;
    final h = uri.host.toLowerCase();
    final scheme = uri.scheme.toLowerCase();
    final p = uri.hasPort ? uri.port : (scheme == 'ss14' ? 1212 : 0);
    idx.putIfAbsent('$h:$p', () => rec);
    if (!uri.hasPort) {
      idx.putIfAbsent('$h:0', () => rec);
      if (scheme == 'ss14s') idx.putIfAbsent('$h:443', () => rec);
    }
    if (uri.path.isEmpty || uri.path == '/') {
      idx.putIfAbsent('$scheme://$h:$p', () => rec);
    }
  }
  return idx;
}

ServerRecord? _lookupSs14(Map<String, Object?> idx, String host, String ip, int port) {
  ServerRecord? hit(String key) {
    final v = idx[key];
    return v is ServerRecord ? v : null;
  }

  final rawHost = host.trim();
  if (rawHost.isNotEmpty) {
    final norm = _normSs14Addr(rawHost);
    final exact = hit(norm);
    if (exact != null) return exact;
    if (norm.startsWith('ss14://') || norm.startsWith('ss14s://')) {
      final uri = Uri.tryParse(norm);
      if (uri != null && uri.host.isNotEmpty && (uri.path.isEmpty || uri.path == '/')) {
        final h = uri.host.toLowerCase();
        final p = uri.hasPort ? uri.port : (port > 0 ? port : (uri.scheme == 'ss14' ? 1212 : 0));
        final byHp = hit('$h:$p');
        if (byHp != null) return byHp;
      }
      return null;
    }
    final byHost = hit('${rawHost.toLowerCase()}:$port');
    if (byHost != null) return byHost;
  }
  final rawIp = ip.trim();
  if (rawIp.isNotEmpty) {
    final byIp = hit('${rawIp.toLowerCase()}:$port');
    if (byIp != null) return byIp;
  }
  return null;
}

/// Parses a single Space Station 14 live detail entry by host:port or normalized `ss14://`/`ss14s://` address.
LiveResult? parseSs14Live(String json, GameDef d, String host, String ip, int port) {
  final rec = _lookupSs14(_indexSs14(json, d.name), host, ip, port);
  return rec == null ? null : _ss14RecordToLive(rec);
}

Future<List<_HttpsCacheEntry>> _fetchBflistEntries(QueryEnv env, String baseUrl, GameDef d) async {
  final entries = <_HttpsCacheEntry>[];
  var url = baseUrl;
  for (var page = 0; page < bflistPages; page++) {
    final entry = await _fetchCachedEntry(env, url, bflistMax);
    if (entry == null) break;
    entries.add(entry);
    final parsed = parseBflistPage(entry.body, d);
    if (!parsed.hasMore || parsed.cursor.isEmpty || parsed.cursor.length > 512 || parsed.lastKey.isEmpty || parsed.servers.isEmpty) break;
    final sep = baseUrl.contains('?') ? '&' : '?';
    url = '$baseUrl${sep}cursor=${Uri.encodeQueryComponent(parsed.cursor)}&after=${Uri.encodeQueryComponent(parsed.lastKey)}';
  }
  return entries;
}

Future<List<String>> _fetchBflistBodies(QueryEnv env, String baseUrl, GameDef d) async =>
    [for (final e in await _fetchBflistEntries(env, baseUrl, d)) e.body];

/// Fetches a live detail fallback from the game's HTTPS master JSON (cached and indexed per [env]).
Future<LiveResult?> httpsLiveFallback(QueryEnv env, GameDef d, String host, String ip, int port) async {
  final part = _httpsPart(d);
  if (part.isEmpty) return null;
  if (part.startsWith('bflist:')) {
    final baseUrl = bflistUrlFor(sourceArg(part));
    if (baseUrl.isEmpty) return null;
    for (final entry in await _fetchBflistEntries(env, baseUrl, d)) {
      final hit = _indexed(entry, 'bflist', _indexBflist)['$ip:$port'];
      if (hit is Map) return _bflistEntryToLive(hit, d, host, ip, port);
    }
    return null;
  }
  if (part.startsWith('iw4x')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'iw4x', iw4xUrl);
    final entry = await _fetchCachedEntry(env, url, iw4xMax);
    if (entry == null) return null;
    final idx = _indexed(entry, 'iw4x', _indexIw4x);
    final e = idx['$ip:$port'] ?? idx['$host:$port'];
    return e is Map ? _iw4xEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('swat4')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'swat4', swat4Url);
    final entry = await _fetchCachedEntry(env, url, swat4Max);
    if (entry == null) return null;
    final idx = _indexed(entry, 'swat4', _indexSwat4);
    final e = idx['$ip:$port'] ?? idx['$host:$port'];
    return e is Map ? _swat4EntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('soldat')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'soldat', soldatUrl);
    final entry = await _fetchCachedEntry(env, url, soldatMax);
    if (entry == null) return null;
    final idx = _indexed(entry, 'soldat', _indexSoldat);
    final e = idx['$ip:$port'] ?? idx['$host:$port'];
    return e is Map ? _soldatEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('w3d:')) {
    final game = sourceArg(part);
    final entry = await _fetchCachedEntry(env, _configuredUrl(env, 'w3dhub', w3dUrl), w3dMax);
    if (entry == null) return null;
    final e = _indexed(entry, 'w3d', _indexW3d)['$game\u0000$ip:$port'];
    return e is Map ? _w3dEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('crymp')) {
    final entry = await _fetchCachedEntry(env, _configuredUrl(env, 'crymp', crympUrl), crympMax);
    if (entry == null) return null;
    final e = _indexed(entry, 'crymp', _indexCrymp)['$ip:$port'];
    return e is Map ? _crympEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('plutonium:')) {
    final game = sourceArg(part);
    final entry = await _fetchCachedEntry(env, _configuredUrl(env, 'plutonium', plutoniumUrl), 8000000);
    if (entry == null) return null;
    final idx = _indexed(entry, 'plutonium', _indexPlutonium);
    final games = plutoniumGameSlugs(game);
    for (final slug in games) {
      final e = idx['$slug\u0000$ip:$port'];
      if (e is Map) return _plutoniumEntryToLive(e, game, games, d, host);
    }
    return null;
  }
  if (part.startsWith('openra:')) {
    final mod = sourceArg(part);
    final lists = env.catalog.masterLists['openra'] ?? const <String>[];
    var url = lists.isNotEmpty ? lists.first : openRaUrl;
    if (!url.contains('/')) url = 'https://$url/games?type=json';
    final entry = await _fetchCachedEntry(env, url, 2000000);
    if (entry == null) return null;
    final e = _indexed(entry, 'openra', _indexOpenRa)['${mod.toLowerCase()}\u0000$ip:$port'];
    return e is Map ? _openRaEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('luanti')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'luanti', luantiUrl);
    final entry = await _fetchCachedEntry(env, url, luantiMax);
    if (entry == null) return null;
    final idx = _indexed(entry, 'luanti', _indexLuanti);
    final e = idx['${host.toLowerCase()}:$port'] ?? idx['${ip.toLowerCase()}:$port'];
    return e is Map ? _luantiEntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('openrct2')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'openrct2', openRct2Url);
    final entry = await _fetchCachedEntry(env, url, openRct2Max, headers: const {'accept': 'application/json'});
    if (entry == null) return null;
    final idx = _indexed(entry, 'openrct2', _indexOpenRct2);
    final e = idx['$ip:$port'] ?? idx['$host:$port'];
    return e is Map ? _openRct2EntryToLive(e, d, host, port) : null;
  }
  if (part.startsWith('ss14')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'ss14', ss14Url);
    final entry = await _fetchCachedEntry(env, url, ss14Max);
    if (entry == null) return null;
    final idx = _indexed(entry, 'ss14:${d.name}', (body) => _indexSs14(body, d.name));
    final rec = _lookupSs14(idx, host, ip, port);
    return rec == null ? null : _ss14RecordToLive(rec);
  }
  return null;
}

/// Fetches a fresh HTTPS snapshot for [eps] during Quick Refresh (`requery`) on HTTPS-backed games.
Future<List<ServerRecord>?> httpsRequerySnapshot(QueryEnv env, GameDef d, List<Endpoint> eps) async {
  final part = _httpsPart(d);
  if (part.isEmpty) return null;
  if (part.startsWith('ss14')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'ss14', ss14Url);
    final entry = await _fetchCachedEntry(env, url, ss14Max);
    if (entry == null) return null;
    final idx = _indexed(entry, 'ss14:${d.name}', (body) => _indexSs14(body, d.name));
    final out = <ServerRecord>[];
    final seen = <String>{};
    for (final e in eps) {
      final rec = _lookupSs14(idx, e.host, e.host, e.port);
      if (rec != null && seen.add(_normSs14Addr(rec.invite))) out.add(rec);
    }
    return out;
  }
  final want = {for (final e in eps) '${e.host.toLowerCase()}:${e.port}'};
  List<ServerRecord> all;
  if (part.startsWith('w3d:')) {
    final body = await _fetchCached(env, _configuredUrl(env, 'w3dhub', w3dUrl), w3dMax);
    if (body == null) return null;
    all = parseW3d(body, sourceArg(part), d.name);
  } else if (part.startsWith('crymp')) {
    final body = await _fetchCached(env, _configuredUrl(env, 'crymp', crympUrl), crympMax);
    if (body == null) return null;
    all = parseCrymp(body, d.name);
  } else if (part.startsWith('plutonium:')) {
    final body = await _fetchCached(env, _configuredUrl(env, 'plutonium', plutoniumUrl), 8000000);
    if (body == null) return null;
    all = parsePlutoniumRows(body, sourceArg(part), d);
  } else if (part.startsWith('openra:')) {
    final lists = env.catalog.masterLists['openra'] ?? const <String>[];
    var url = lists.isNotEmpty ? lists.first : openRaUrl;
    if (!url.contains('/')) url = 'https://$url/games?type=json';
    final body = await _fetchCached(env, url, 2000000);
    if (body == null) return null;
    all = parseOpenRa(body, sourceArg(part), d.name, d.key);
  } else if (part.startsWith('soldat')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'soldat', soldatUrl);
    final body = await _fetchCached(env, url, soldatMax);
    if (body == null) return null;
    all = parseSoldat(body, d.name);
  } else if (part.startsWith('bflist:')) {
    final baseUrl = bflistUrlFor(sourceArg(part));
    if (baseUrl.isEmpty) return null;
    final bodies = await _fetchBflistBodies(env, baseUrl, d);
    if (bodies.isEmpty) return null;
    final seen = <String>{};
    all = [
      for (final body in bodies)
        for (final r in parseBflist(body, d))
          if (seen.add('${r.host}:${r.port}')) r,
    ];
  } else if (part.startsWith('iw4x')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'iw4x', iw4xUrl);
    final body = await _fetchCached(env, url, iw4xMax);
    if (body == null) return null;
    all = parseIw4x(body, d);
  } else if (part.startsWith('swat4')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'swat4', swat4Url);
    final body = await _fetchCached(env, url, swat4Max);
    if (body == null) return null;
    all = parseSwat4(body, d.name);
  } else if (part.startsWith('luanti')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'luanti', luantiUrl);
    final body = await _fetchCached(env, url, luantiMax);
    if (body == null) return null;
    all = parseLuanti(body, d.name);
  } else if (part.startsWith('openrct2')) {
    final arg = sourceArg(part).trim();
    final url = arg.startsWith('https://') ? arg : _configuredUrl(env, 'openrct2', openRct2Url);
    final body = await _fetchCached(env, url, openRct2Max, headers: const {'accept': 'application/json'});
    if (body == null) return null;
    all = parseOpenRct2(body, d.name);
  } else {
    return null;
  }
  return [for (final r in all) if (want.contains('${r.host.toLowerCase()}:${r.port}')) r];
}
