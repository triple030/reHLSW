/// GoldSrc and Source servers: A2S_INFO, the old "details", players, rules, challenge, split answers (02-queries a2s-*).
library;

import 'dart:collection';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../catalog/rules.dart';
import 'arma3.dart';
import 'desc_mode.dart';
import '../common/bytes.dart';
import '../common/bzip2.dart';
import '../common/text.dart';
import 'family.dart';
import 'list_filter.dart' show listKeeps;
import 'record.dart';
import 'rehldswon.dart';
import 'transport.dart';

final RegExp _protoOnlyRx = RegExp(r'^P\d+$');
final RegExp _rehldsWonDescRx = RegExp(r'\brehldswon(?:\s+v?(\d+(?:\.\d+){0,2}))?\b', caseSensitive: false);
final RegExp _rehldsWonVerRx = RegExp(r'^v?(\d+(?:\.\d+){0,2})\b', caseSensitive: false);
final RegExp _rehldsWonTagRx = RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false);
final RegExp _protoTailRx = RegExp(r'\s*(\(P\d{1,9}\))$');

/// True when [desc] identifies a reHLDSWON server (e.g. default sv_won_gamedesc "reHLDSWON 1.0").
bool isRehldsWonDesc(String desc) => _rehldsWonDescRx.hasMatch(desc);

/// True when [version] already carries a reHLDSWON marker.
bool isRehldsWonVersion(String version) => _rehldsWonTagRx.hasMatch(version);

/// Removes any `(reHLDSWON ...)` marker from [version] while preserving the announced version and `(P<proto>)`.
String stripRehldsWonVersion(String version) {
  if (version.length < 11 || !version.contains('(')) return version;
  if (!_rehldsWonTagRx.hasMatch(version)) return version;
  return version.replaceAll(_rehldsWonTagRx, '').trim();
}

/// Extracts the short release number (e.g. "1.1" from "1.1 (143e6ae)" or "reHLDSWON 1.0").
String rehldsWonShortVersion(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  final dm = _rehldsWonDescRx.firstMatch(t);
  if (dm != null) return dm.group(1) ?? '';
  final vm = _rehldsWonVerRx.firstMatch(t);
  return vm?.group(1) ?? '';
}

/// Adds "(reHLDSWON)" before any trailing "(P<proto>)" marker (idempotent).
String markRehldsWonVersion(String version) {
  const tag = '(reHLDSWON)';
  final clean = version.replaceFirst(_rehldsWonTagRx, '').trim();
  final pm = _protoTailRx.firstMatch(clean);
  if (pm != null) {
    final head = clean.substring(0, pm.start).trim();
    return head.isEmpty ? '$tag ${pm.group(1)}' : '$head $tag ${pm.group(1)}';
  }
  return clean.isEmpty ? tag : '$clean $tag';
}

final Uint8List ff4 = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF]);
final Uint8List a2sInfoRequest = concatBytes([ff4, [0x54], latin1Bytes('Source Engine Query\x00')]);
final Uint8List a2sDetailsRequest = concatBytes([ff4, latin1Bytes('details\x00')]);
final Uint8List a2sPlayersOld = concatBytes([ff4, latin1Bytes('players\x00')]);
final Uint8List a2sRulesOld = concatBytes([ff4, latin1Bytes('rules\x00')]);

bool _ff(Uint8List b) => b.length > 5 && b[0] == 0xFF && b[1] == 0xFF && b[2] == 0xFF && b[3] == 0xFF;
bool _hasA2sInfo(List<Uint8List> pk) => pk.any((b) => _ff(b) && b[4] == 0x49);
bool _hasInfo(List<Uint8List> pk) => pk.any((b) => _ff(b) && (b[4] == 0x49 || b[4] == 0x6D));
bool _hasPlayers(List<Uint8List> pk) => pk.any((b) => _ff(b) && b.length > 5 && b[4] == 0x44);
bool _hasRules(List<Uint8List> pk) => pk.any((b) => _ff(b) && b.length > 7 && b[4] == 0x45);
bool _isChallenge(Uint8List b) => _ff(b) && b.length >= 9 && b[4] == 0x41;

/// A2S_INFO 0x49 (rule 13 to 18).
ServerRecord? parseSourceInfo(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  if (r.length < 6) return null;
  final rd = ByteReader(r, 6);
  final name = TextSafe.cleanName(rd.cstr(), TextLimits.name), map = rd.cstr(), folder = rd.cstr(), desc = rd.cstr();
  var p = rd.pos;
  if (p + 9 > r.length) return null;
  final p0 = p;
  final appid = r[p] | (r[p + 1] << 8);
  final players = r[p + 2], max = r[p + 3], bots = r[p + 4];
  final pw = r[p + 7] == 1;
  final vac = r[p + 8] == 1;
  p += 9;
  // The Ship (AppID 2400) inserts 3 extra bytes (mode, witnesses, duration) before version.
  if (appid == 2400 && p + 3 <= r.length) p += 3;
  rd.pos = p;
  final ver = p < r.length ? rd.cstr() : '';
  p = rd.pos;
  var real = appid;
  var gamePort = 0;
  var steamId = '';
  var tvPort = 0;
  var tvName = '';
  var keywords = '';
  final noExtra = p >= r.length;
  if (p < r.length) {
    final edf = r[p++];
    if (edf & 0x80 != 0) {
      if (p + 2 <= r.length) gamePort = r[p] | (r[p + 1] << 8);
      p += 2;
    }
    if (edf & 0x10 != 0) {
      if (p + 8 <= r.length) {
        rd.pos = p;
        steamId = rd.i64leText();
      }
      p += 8;
    }
    if (edf & 0x40 != 0) {
      if (p + 2 <= r.length) tvPort = r[p] | (r[p + 1] << 8);
      p += 2;
      rd.pos = p;
      tvName = rd.cstr();
      p = rd.pos;
    }
    if (edf & 0x20 != 0) {
      rd.pos = p;
      keywords = rd.cstr();
      p = rd.pos;
    }
    if (edf & 0x01 != 0 && p + 8 <= r.length) {
      rd.pos = p;
      // the app id is the low 24 bits, taken from the bytes: the whole 64 bit id is not exact on the web
      if (rd.i64le() > 0) real = r[p] | (r[p + 1] << 8) | (r[p + 2] << 16);
    }
  }
  final raw = ciMap<String>()
    ..['appid'] = '$real'
    ..['folder'] = folder
    ..['desc'] = desc
    ..['proto'] = '${r[5]}'
    ..['version'] = ver
    ..['name'] = name
    ..['vac'] = vac ? '1' : '0';
  if (gamePort > 0) raw['gameport'] = '$gamePort';
  if (steamId.isNotEmpty && steamId != '0') raw['steamid'] = steamId;
  if (tvPort > 0) raw['tvport'] = '$tvPort';
  if (tvName.isNotEmpty) raw['tvname'] = tvName;
  if (keywords.isNotEmpty) raw['keywords'] = keywords;
  return ServerRecord(
    name: name,
    game: d.name,
    players: players,
    max: max,
    map: map,
    pingMs: pingMs,
    host: from.host,
    port: from.port,
    password: pw,
    folder: folder,
    proto: r[5],
    version: ver.isNotEmpty ? '$ver (P${r[5]})' : 'P${r[5]}',
    desc: desc,
    appId: real,
    bots: bots,
    raw: raw,
    mode: d.match != null ? Rules.modeFrom(d.match, raw) ?? '' : '',
    noExtra: noExtra,
    tv: r[p0 + 5] == 0x70,
  );
}

/// The old 0x6D "details" answer (rule 20).
ServerRecord? parseDetails(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  final rd = ByteReader(r, 5);
  rd.cstr();
  final name = TextSafe.cleanName(rd.cstr(), TextLimits.name), map = rd.cstr(), folder = rd.cstr();
  final desc = rd.cstr();
  final p = rd.pos;
  if (p + 3 > r.length) return null;
  // after players, max, protocol, type, OS, password: mod flag; a mod block (link, download link, a zero byte, version int32,
  // size int32, type, dll); then secure and the bot count, each only when bytes remain
  var players = r[p], max = r[p + 1];
  var bots = -1;
  var vac = false;
  if (p + 6 < r.length) {
    try {
      rd.pos = p + 7;
      if (r[p + 6] == 1) {
        rd.cstr();
        rd.cstr();
        rd.pos += 11;
      }
      if (rd.pos < r.length) vac = r[rd.pos] == 1;
      if (max == 0xFF && rd.left >= 8) {
        players = r[r.length - 8] | (r[r.length - 7] << 8);
        max = r[r.length - 4] | (r[r.length - 3] << 8);
      }
      if (rd.pos + 1 < r.length) bots = r[rd.pos + 1];
    } on PacketError {
      // a cut tail: the record without a bot count
    }
  }
  return ServerRecord(
    name: name,
    game: d.name,
    players: players,
    max: max,
    map: map,
    pingMs: pingMs,
    host: from.host,
    port: from.port,
    password: p + 5 < r.length && r[p + 5] == 1,
    folder: folder,
    proto: p + 2 < r.length ? r[p + 2] : 0,
    version: p + 2 < r.length ? 'P${r[p + 2]}' : '',
    desc: desc,
    raw: ciMap<String>()..['vac'] = vac ? '1' : '0',
    noExtra: true,
    bots: bots > 0 ? bots : 0,
    botsByServer: bots > 0,
    tv: p + 3 < r.length && r[p + 3] == 0x70,
  );
}

const int _maxSplitPacketsPerId = 255;

/// Joins split answers FE FF FF FF (rules 27, 27a); incomplete ones and compressed ones that fail their size or CRC are
/// dropped.
List<Uint8List> reassemble(List<Uint8List> l) {
  final res = <Uint8List>[];
  final byId = <int, List<Uint8List>>{};
  final seenCompressed = <int, Set<int>>{};
  for (final b in l) {
    if (b.length < 10 || b[0] != 0xFE || b[1] != 0xFF || b[2] != 0xFF || b[3] != 0xFF) {
      res.add(b);
      continue;
    }
    final id = ByteReader(b, 4).i32le();
    if (byId.length >= 64 && !byId.containsKey(id)) continue;
    final list = byId[id];
    if (list != null && list.length >= _maxSplitPacketsPerId) continue;
    if (id < 0) {
      final total = b[8], numb = b[9];
      if (total == 0 || numb >= total) continue;
      if (!(seenCompressed[id] ??= <int>{}).add(numb)) continue;
    }
    (byId[id] ??= []).add(b);
  }
  byId.forEach((id, ps) {
    final j = id < 0 ? _joinCompressed(ps) : _join(ps);
    if (j != null) res.add(j);
  });
  return res;
}

/// [reassemble] one packet at a time: a packet joins only its own split answer again (a hostile server's 32 compressed
/// answers cost 32 unpacks a collect, not one per answer at every packet).
class _Joiner {
  _Joiner([Iterable<Uint8List> pk = const []]) {
    for (final b in pk) {
      _put(b);
    }
    _byId.forEach(_tryJoin);
  }
  final List<Uint8List> _plain = [];
  final Map<int, List<Uint8List>> _byId = {};
  final Map<int, Set<int>> _seenCompressed = {};
  final Map<int, Uint8List?> _joined = {};
  final Set<int> _doneIds = {};

  int? _put(Uint8List b) {
    if (b.length < 10 || b[0] != 0xFE || b[1] != 0xFF || b[2] != 0xFF || b[3] != 0xFF) {
      _plain.add(b);
      return null;
    }
    final id = ByteReader(b, 4).i32le();
    if (_doneIds.contains(id)) return null;
    if (_byId.length >= 64 && !_byId.containsKey(id)) return null;
    final list = _byId[id];
    if (list != null && list.length >= _maxSplitPacketsPerId) return null;
    if (id < 0) {
      final total = b[8], numb = b[9];
      if (total == 0 || numb >= total) return null;
      if (!(_seenCompressed[id] ??= <int>{}).add(numb)) return null;
    }
    (_byId[id] ??= []).add(b);
    return id;
  }

  void _tryJoin(int id, List<Uint8List> ps) {
    if (_doneIds.contains(id)) return;
    if (id < 0) {
      if (!_compressedReady(ps)) return;
      _doneIds.add(id);
      _joined[id] = _joinCompressed(ps);
    } else {
      final j = _join(ps);
      if (j != null) {
        _doneIds.add(id);
        _joined[id] = j;
      }
    }
  }

  void add(Uint8List b) {
    final id = _put(b);
    if (id != null) _tryJoin(id, _byId[id]!);
  }

  List<Uint8List> get all => [..._plain, for (final j in _joined.values) if (j != null) j];
}

bool _at(Uint8List b, int i, List<int> m) => b.length >= i + m.length && startsWithBytes(b, m, i);

bool _compressedReady(List<Uint8List> ps) {
  final first = ps.where((b) => b[9] == 0).firstOrNull;
  if (first == null) return false;
  const bz = [0x42, 0x5A, 0x68];
  final off = _at(first, 20, bz) ? 12 : _at(first, 18, bz) ? 10 : -1;
  if (off < 0) return false;
  final total = first[8];
  if (total == 0) return false;
  final seen = <int>{};
  for (final b in ps) {
    final from = b[9] == 0 ? off + 8 : off;
    if (b[8] != total || b[9] >= total || b.length <= from) continue;
    seen.add(b[9]);
  }
  return seen.length >= total;
}

Uint8List? _join(List<Uint8List> ps) {
  final d = <int, Uint8List>{};
  var total = 0;
  // rule 27a: an old Source engine (CS:S v34) sends the Source form without the size field
  final noSize = ps.any((b) => b[9] == 0 && b[8] >= 2 && _at(b, 10, ff4));
  for (final b in ps) {
    final sz = b.length > 11 ? b[10] | (b[11] << 8) : 0;
    final src = noSize || (b[9] < b[8] && sz >= 500 && sz <= 1500 && b.length - 12 <= sz);
    final numb = src ? b[9] : b[8] >> 4;
    final off = src ? (noSize ? 10 : 12) : 9;
    final t = src ? b[8] : b[8] & 15;
    if (t == 0 || numb < 0 || numb >= t || b.length <= off) continue;
    if (total == 0) {
      total = t;
    } else if (t != total) {
      continue;
    }
    if (d.containsKey(numb)) continue;
    d[numb] = Uint8List.sublistView(b, off);
  }
  if (total == 0 || d.length != total) return null;
  final keys = d.keys.toList()..sort();
  return concatBytes([for (final k in keys) d[k]!]);
}

/// Bzip2 unpacks of compressed split answers so far (a check bounds the work one hostile answer costs).
int splitUnpacks = 0;

/// Rule 27a: compressed Source answers (id high bit): number 0 carries the unpacked size and CRC-32 before the bzip2 data.
Uint8List? _joinCompressed(List<Uint8List> ps) {
  final first = ps.where((b) => b[9] == 0).firstOrNull;
  if (first == null) return null;
  const bz = [0x42, 0x5A, 0x68];
  final off = _at(first, 20, bz) ? 12 : _at(first, 18, bz) ? 10 : -1;
  if (off < 0) return null;
  final total = first[8];
  final d = <int, Uint8List>{};
  for (final b in ps) {
    // Packet 0 carries size and CRC before its payload (guard against a truncated duplicate packet 0 causing a range error)
    final from = b[9] == 0 ? off + 8 : off;
    if (b[8] != total || b[9] >= total || b.length <= from || d.containsKey(b[9])) continue;
    d[b[9]] = Uint8List.sublistView(b, from);
  }
  if (total == 0 || d.length != total) return null;
  final rd = ByteReader(first, off);
  final size = rd.i32le(), crc = rd.i32le() & 0xFFFFFFFF;
  if (size < 5 || size > 262144) return null;
  final keys = d.keys.toList()..sort();
  splitUnpacks++;
  try {
    final out = bunzip2(concatBytes([for (final k in keys) d[k]!]), maxOut: size);
    return out.length == size && crc32(out) == crc ? out : null;
  } on PacketError {
    return null;
  }
}

String _type(int c) => c == 0x64 ? 'Dedicated' : c == 0x6C ? 'Listen' : c == 0x70 ? 'HLTV' : '';

String _playTime(double t) {
  final s = t.isNaN || t < 0 ? 0 : (t > 1e9 ? 1e9 : t).floor();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h >= 1 ? '$h:${'$m'.padLeft(2, '0')}:${'$sec'.padLeft(2, '0')}' : '$m:${'$sec'.padLeft(2, '0')}';
}

/// Steam AppIDs of GoldSrc engine games that may still run A2S-silent legacy/crossplay servers (e.g. reHLDSWON)
/// needing legacy `details\x00` (0x6D) in `live()` or as a `lastProbes()` fallback.
const Set<int> _goldSrcLegacyAppIds = {10, 20, 30, 40, 50, 60, 70, 80, 100, 130, 225840};

/// Game keys that send legacy `details\x00` (0x6D) directly in `probes()` (WON, Xash3D, and Half-Life Steam umbrella).
const Set<String> _goldSrcDirectDetailsKeys = {
  'halflife_won',
  'halflife_xash3d',
  'halflife_steam',
};

/// True when [d] should send legacy `details\x00` (0x6D) in `probes()` immediately (WON, Xash3D, Half-Life Steam
/// umbrella, or unknown/custom GoldSrc-family targets with `steamApp == 0`). Steam CS 1.6 (`counterstrike16`,
/// AppID 10) and sibling Steam GoldSrc apps speak standard `0x49` `A2S_INFO` and avoid double-packet `details\x00`
/// overhead during bulk scans (keeping `details\x00` in `lastProbes()` as a legacy fallback).
bool usesLegacyGoldSrcDetails(GameDef d) {
  if (_goldSrcDirectDetailsKeys.contains(d.key)) return true;
  if (d.steamApp == 0) return true;
  if (d.maxProto > 0 && d.maxProto <= 46) return true;
  return false;
}

/// True when [d] may answer legacy `details\x00` (0x6D) in single-server `live()` or as a `lastProbes()` fallback.
bool _supportsGoldSrcDetailsFallback(GameDef d) {
  if (usesLegacyGoldSrcDetails(d)) return true;
  if (_goldSrcLegacyAppIds.contains(d.steamApp)) return true;
  if (d.maxProto > 0 && d.maxProto <= 49) return true;
  return false;
}

/// Cached A2S challenge token for a single server endpoint.
class A2sChallengeEntry {
  A2sChallengeEntry(Uint8List token, {required this.forInfo, required this.storedAtMs})
      : token = Uint8List.fromList(token);

  final Uint8List token;
  final bool forInfo;
  final int storedAtMs;
}

/// Per-endpoint LRU cache with TTL for Valve A2S challenge tokens (0x41).
/// Avoids spending 2 roundtrips per query during 1-second server tracking and
/// automatically invalidates and replaces tokens when a server issues a fresh 0x41 challenge.
class A2sChallengeCache {
  A2sChallengeCache({this.maxEntries = 512, this.ttlMs = 60000})
      : assert(maxEntries > 0),
        assert(ttlMs > 0);

  final int maxEntries;
  final int ttlMs;
  final LinkedHashMap<String, A2sChallengeEntry> _entries = LinkedHashMap<String, A2sChallengeEntry>();

  static String endpointKey(String host, int port) => '$host:$port';

  int get length => _entries.length;

  /// Returns a valid cached challenge entry for [host]:[port] at [nowMs], promoting it as MRU,
  /// or null if missing or expired.
  A2sChallengeEntry? get(String host, int port, int nowMs) {
    final key = endpointKey(host, port);
    final entry = _entries.remove(key);
    if (entry == null) return null;
    final age = nowMs - entry.storedAtMs;
    if (age < 0 || age > ttlMs) {
      return null;
    }
    _entries[key] = entry;
    return entry;
  }

  /// Stores a 4-byte [challenge] token for [host]:[port] at [nowMs], evicting the LRU entry when full.
  void put(String host, int port, List<int> challenge, int nowMs, {bool forInfo = false}) {
    if (challenge.length != 4) return;
    final key = endpointKey(host, port);
    _entries.remove(key);
    while (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = A2sChallengeEntry(Uint8List.fromList(challenge), forInfo: forInfo, storedAtMs: nowMs);
  }

  /// Inspects an incoming UDP [packet]: if it is an A2S challenge (0x41), invalidates any previous
  /// entry for [host]:[port], caches the new 4-byte token, and returns it; otherwise returns null.
  Uint8List? onPacket(String host, int port, Uint8List packet, int nowMs, {bool? forInfo}) {
    if (!_isChallenge(packet)) return null;
    final key = endpointKey(host, port);
    final prev = _entries.remove(key);
    final token = Uint8List.fromList(packet.sublist(5, 9));
    put(host, port, token, nowMs, forInfo: forInfo ?? prev?.forInfo ?? false);
    return token;
  }

  void invalidate(String host, int port) => _entries.remove(endpointKey(host, port));

  void clear() => _entries.clear();

  /// Removes all expired entries as of [nowMs] and returns how many were pruned.
  int prune(int nowMs) {
    final before = _entries.length;
    _entries.removeWhere((_, entry) {
      final age = nowMs - entry.storedAtMs;
      return age < 0 || age > ttlMs;
    });
    return before - _entries.length;
  }
}

/// Computes a safe polling interval in milliseconds respecting server-advertised
/// `sv_max_queries_sec` and `sv_max_queries_sec_global` cvars without going faster than [requestedMs].
int effectivePollIntervalMs(
  Map<String, String> rules,
  int requestedMs, {
  int queriesPerPoll = 3,
  int maxIntervalMs = 60000,
}) {
  final floorMs = requestedMs > 0 ? requestedMs : 1000;
  final packets = queriesPerPoll > 0 ? queriesPerPoll : 1;
  double? perIpQps;
  double? globalQps;
  rules.forEach((key, value) {
    final lower = key.trim().toLowerCase();
    if (lower == 'sv_max_queries_sec') {
      final parsed = double.tryParse(value.trim());
      if (parsed != null && parsed.isFinite && parsed > 0) {
        perIpQps = parsed;
      }
    } else if (lower == 'sv_max_queries_sec_global') {
      final parsed = double.tryParse(value.trim());
      if (parsed != null && parsed.isFinite && parsed > 0) {
        globalQps = parsed;
      }
    }
  });

  double? allowedQps = perIpQps;
  if (globalQps != null) {
    final politeGlobal = globalQps! * 0.5;
    if (allowedQps == null || politeGlobal < allowedQps) {
      allowedQps = politeGlobal;
    }
  }
  if (allowedQps == null || allowedQps <= 0) {
    return floorMs;
  }
  final requiredMs = ((packets * 1000.0) / allowedQps).ceil();
  final cap = floorMs > maxIntervalMs ? floorMs : maxIntervalMs;
  if (requiredMs <= floorMs) return floorMs;
  return requiredMs > cap ? cap : requiredMs;
}

class GoldsrcFamily extends QueryFamily {
  GoldsrcFamily({this.challengeCache});

  static const int oldGapMs = 15;

  /// Optional per-endpoint LRU+TTL challenge cache for 1-roundtrip A2S queries.
  final A2sChallengeCache? challengeCache;

  @override
  String get name => 'goldsrc';

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final cache = challengeCache;
    if (cache == null || d.key == 'halflife_won') {
      return super.probe(env, d, ep);
    }
    final cached = cache.get(ep.host, ep.port, env.clock.nowMs());
    final udp = await env.net.udp(ep.host, ep.port);
    if (udp == null) return null;
    try {
      final sw = Watch(env.clock);
      if (cached != null && cached.forInfo) {
        await udp.send(concatBytes([a2sInfoRequest, cached.token]));
      } else {
        for (final p in probesFor(d, ep)) {
          await udp.send(p);
        }
      }
      sw.restart();
      for (var i = 0; i < probeReads; i++) {
        final buf = await udp.receive(probeWaitMs);
        if (buf == null) {
          if (cached != null && i == 0) {
            cache.invalidate(ep.host, ep.port);
            for (final p in probesFor(d, ep)) {
              await udp.send(p);
            }
            sw.restart();
            continue;
          }
          break;
        }
        final newTok = cache.onPacket(ep.host, ep.port, buf, env.clock.nowMs(), forInfo: true);
        if (newTok != null) {
          await udp.send(concatBytes([a2sInfoRequest, newTok]));
          sw.restart();
          continue;
        }
        var f = parseSafe(this, d, buf, ep, sw.ms);
        if (f != null) {
          f = (await finish(env, d, f.copyWith(queryPort: ep.port), udp)).cleaned();
          if (listKeeps(env.catalog, d, f) && !isFallbackAnswer(d, f)) {
            return f;
          }
        }
      }
    } finally {
      udp.close();
    }
    return super.probe(env, d, ep);
  }
  @override
  List<Uint8List> probes(GameDef d) {
    if (d.key == 'halflife_won') return [a2sDetailsRequest];
    return usesLegacyGoldSrcDetails(d) ? [a2sDetailsRequest, a2sInfoRequest] : [a2sInfoRequest];
  }

  @override
  List<Uint8List> lastProbes(GameDef d) {
    if (d.key == 'halflife_won') return [a2sInfoRequest];
    if (!usesLegacyGoldSrcDetails(d) && _supportsGoldSrcDetailsFallback(d)) return [a2sDetailsRequest];
    return const [];
  }

  @override
  bool get mayChallenge => true;

  @override
  Uint8List? challengeFor(Uint8List a) =>
      _ff(a) && a.length >= 9 && a[4] == 0x41 ? concatBytes([a2sInfoRequest, a.sublist(5, 9)]) : null;

  @override
  bool isFallbackAnswer(GameDef d, ServerRecord f) =>
      f.proto == 0 && (f.raw == null || !f.raw!.containsKey('proto'));

  @override
  ServerRecord quickFinish(QueryEnv env, GameDef d, ServerRecord f) {
    if (f.raw != null && f.raw!.containsKey('proto')) {
      env.gate.clearLegacyGoldSrc(f.host, f.queryPort > 0 ? f.queryPort : f.port);
    }
    var ver = f.proto >= 35 && f.proto < 49 ? env.catalog.goldVersion(f.proto) : f.version;
    if (isRehldsWonDesc(f.desc)) {
      ver = markRehldsWonVersion(ver);
    }
    var port = f.port;
    var queryPort = f.queryPort;
    final gp = int.tryParse(f.raw?['gameport'] ?? '') ?? 0;
    if (gp > 0 && gp <= 65535 && gp != f.port && (f.queryPort == 0 || f.queryPort == f.port)) {
      port = gp;
      queryPort = f.port;
    }
    return f.copyWith(
      port: port,
      queryPort: queryPort,
      version: ver,
      mode: descMode(env.catalog, d, f), // rule 18a
    );
  }

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (!_ff(r)) return null;
    if (r[4] == 0x6D) return parseDetails(d, r, from, pingMs);
    if (r[4] == 0x49) return parseSourceInfo(d, r, from, pingMs);
    return null;
  }

  void _applyPackets(LiveContext c, List<Uint8List> pk, int ping, LiveResult res, {Uint8List? playersPkt}) {
    final d = c.d;
    final ip0 = _firstWhere(pk, (b) => _ff(b) && b.length > 8 && b[4] == 0x49);
    if (ip0 != null) {
      res.info ??= parseSafe(this, d, ip0, c.ep, ping);
    }
    for (final b in pk) {
      res.info ??= parseSafe(this, d, b, c.ep, ping);
    }
    if (ip0 != null) {
      try {
        final rd = ByteReader(ip0, 6);
        for (var i = 0; i < 4; i++) {
          rd.cstr();
        }
        final q = rd.pos;
        if (q + 9 <= ip0.length) {
          res.protocol = ip0[5];
          res.type = _type(ip0[q + 5]);
          final os = ip0[q + 6];
          res.os = os == 0x6C ? 'Linux' : os == 0x77 ? 'Windows' : (os == 0x6D || os == 0x6F) ? 'Mac' : '';
        }
      } on PacketError {
        // no type and OS
      }
    } else {
      final dt = _firstWhere(pk, (b) => _ff(b) && b.length > 8 && b[4] == 0x6D);
      if (dt != null) {
        try {
          final rd = ByteReader(dt, 5);
          for (var i = 0; i < 5; i++) {
            rd.cstr();
          }
          final q = rd.pos;
          if (q + 5 <= dt.length) {
            res.protocol = dt[q + 2];
            res.type = _type(dt[q + 3]);
            res.os = dt[q + 4] == 0x6C ? 'Linux' : dt[q + 4] == 0x77 ? 'Windows' : '';
          }
        } on PacketError {
          // no type and OS
        }
      }
    }
    final pl = playersPkt ?? _firstWhere(pk, (b) => b.length > 5 && b[4] == 0x44);
    if (pl != null) _players(pl, res);
    final ru = _firstWhere(pk, (b) => b.length > 7 && b[4] == 0x45);
    if (ru != null) _rules(ru, res);
    // rule 26: Arma 3's binary mod block shown as readable lines instead of the raw rules
    if (ru != null && d.key == 'arma3') {
      final block = arma3Block(ru);
      if (block != null) {
        final info = arma3Read(block);
        res.arma3 = info;
        res.rules.removeWhere((r) => r.$1.length < 3 || r.$1.codeUnits.any((ch) => ch < 0x20));
        res.rules.addAll(arma3Lines(info, have: arma3Have));
      }
    }
    if (res.info != null && res.rule('sv_password') == '1') res.info = res.info!.copyWith(password: true);
    // rule 28: an old answer without a version text gets the table version as in the list
    if (res.info != null && _protoOnlyRx.hasMatch(res.info!.version)) {
      res.info = quickFinish(c.env, d, res.info!);
    }
  }

  void _finishRehldsWon(LiveContext c, LiveResult res) {
    final d = c.d;
    var rwInfo = RehldsWonInfo.fromRuleLookup(res.rule);
    final isRwon = rwInfo != null || (res.info != null && isRehldsWonDesc(res.info!.desc));
    if (res.protocol == 0 || (res.info != null && res.info!.proto == 0)) {
      final svVer = res.rule('sv_version');
      final recovered = recoverRehldsWonProto(rwInfo, svVer != null ? {'sv_version': svVer} : const <String, String>{});
      if (recovered > 0) {
        if (res.protocol == 0) res.protocol = recovered;
        if (res.info != null && res.info!.proto == 0) {
          final ver = c.env.catalog.goldVersion(recovered);
          res.info = res.info!.copyWith(
            proto: recovered,
            version: isRwon ? markRehldsWonVersion(ver) : ver,
          );
        }
      }
    }
    final proto = res.protocol > 0 ? res.protocol : (res.info?.proto ?? 0);
    if (res.info != null && isRwon && rwInfo != null) {
      final highestWon = rwInfo.protocols.where((p) => p >= 31 && p <= 46).firstOrNull;
      if (highestWon != null && proto == 48 && res.wonProto == 0) {
        res.wonProto = highestWon;
      }
    }
    if (rwInfo != null && rwInfo.protocols.isEmpty) {
      final inferred = _inferCrossplayProtocols(proto, res.rule('sv_version') ?? '', res.wonProto);
      if (inferred.isNotEmpty) {
        rwInfo = RehldsWonInfo(
          engineVersion: rwInfo.engineVersion,
          protocols: inferred,
          clients: rwInfo.clients,
          baseVersion: rwInfo.baseVersion,
        );
      }
    }
    res.rehldsWon = rwInfo;
    if (res.info != null && isRwon) {
      res.info = res.info!.copyWith(
        version: markRehldsWonVersion(res.info!.version),
        rehldsWon: rwInfo,
      );
    }
    // rule 18a: the detail shows the mode of the list
    if (res.info != null) res.info = res.info!.copyWith(mode: descMode(c.env.catalog, d, res.info!));
  }

  @override
  Future<void> live(LiveContext c) async {
    final d = c.d, res = c.res, udp = c.udp, sw = c.sw;
    final clock = c.env.clock;
    final joiner = _Joiner();
    var emittedMask = 0;

    void emitPartial(List<Uint8List> joined, int pingMs) {
      final cb = c.onPartial;
      if (cb == null || c.isCancelled) return;
      if (!_hasInfo(joined)) return;
      final mask = 1 | (_hasPlayers(joined) ? 2 : 0) | (_hasRules(joined) ? 4 : 0) | (_hasA2sInfo(joined) ? 8 : 0);
      if ((mask & ~emittedMask) == 0) return;
      final snap = LiveResult();
      _applyPackets(c, joined, pingMs, snap);
      if (snap.info == null) return;
      _finishRehldsWon(c, snap);
      snap.clean();
      emittedMask |= mask;
      cb(snap);
    }

    Future<List<Uint8List>> old(bool info, bool players, List<int> fa, int sinceLastMs) async {
      final got = <Uint8List>[];
      final asks = <(Uint8List, int)>[
        if (info) (a2sDetailsRequest, 0x6D),
        if (players) (a2sPlayersOld, 0x44),
        if (c.rules) (a2sRulesOld, 0x45),
      ];
      final gap = Watch(clock);
      var wait = sinceLastMs;
      for (var i = 0; i < asks.length; i++) {
        if (c.isCancelled) break;
        final (req, expectType) = asks[i];
        var stepGot = const <Uint8List>[];
        for (var attempt = 0; attempt < 2; attempt++) {
          if (c.isCancelled) break;
          if (wait > 0) await delayCancellable(clock, wait, c.cancel);
          if (c.isCancelled) break;
          if (i == 0) sw.restart();
          gap.restart();
          await udp.send(req);
          final a = await collect(
            udp,
            250,
            firstMs: attempt == 0 ? 950 : 1800,
            sw: sw,
            first: i == 0 ? fa : null,
            cancel: c.cancel,
            isLast: (b) {
              joiner.add(b);
              final j = joiner.all;
              if (expectType == 0x6D) return j.any((x) => _ff(x) && x.length > 8 && x[4] == 0x6D);
              if (expectType == 0x44) return _hasPlayers(j);
              return _hasRules(j);
            },
          );
          if (a.isNotEmpty) {
            got.addAll(a);
            stepGot = a;
          }
          wait = oldGapMs - gap.ms;
          if (wait < 0) wait = 0;
          if (a.isNotEmpty) break;
        }
        if (c.isCancelled) break;
        if (c.onPartial != null && i < asks.length - 1 && stepGot.isNotEmpty) {
          emitPartial(joiner.all, fa[0]);
        }
      }
      return got;
    }

    List<Uint8List> pk;
    int ping;
    final legacyDetails = _supportsGoldSrcDetailsFallback(d);
    final legacyHint = legacyDetails && c.env.gate.isLegacyGoldSrc(c.ip, c.qport);
    if (d.key == 'halflife_won' || legacyHint) {
      final fw = [0];
      pk = await old(true, true, fw, 0);
      ping = fw[0];
      if (pk.isEmpty && legacyHint && !c.isCancelled) {
        c.env.gate.clearLegacyGoldSrc(c.ip, c.qport);
      }
    } else {
      final start = Watch(clock);
      final fa = [0];
      // 06 S13: the challenge of the last answer is used again; a fresh one only when the server sends one or stays silent
      final cache = challengeCache;
      final cachedEntry = cache?.get(c.ip, c.qport, clock.nowMs());
      final known = cache != null
          ? (cachedEntry != null ? (cachedEntry.token.toList(), cachedEntry.forInfo) : null)
          : c.env.gate.challengeOf(c.ip, c.qport);
      pk = <Uint8List>[];
      if (known != null && !c.isCancelled) {
        final (ch, forInfo) = known;
        await udp.send(forInfo ? concatBytes([a2sInfoRequest, ch]) : a2sInfoRequest);
        await udp.send(concatBytes([ff4, [0x55], ch]));
        if (c.rules) await udp.send(concatBytes([ff4, [0x56], ch]));
        final expected = c.rules ? 3 : 2;
        var challenges = 0;
        pk = await collect(
          udp,
          900,
          sw: sw,
          first: fa,
          cancel: c.cancel,
          isLast: (b) {
            joiner.add(b);
            if (_isChallenge(b)) challenges++;
            final j = joiner.all;
            final hasI = _hasA2sInfo(j);
            final done = (hasI && _hasPlayers(j) && (!c.rules || _hasRules(j))) ||
                challenges >= expected ||
                (hasI && challenges >= expected - 1);
            if (!done && hasI) emitPartial(j, fa[0]);
            return done;
          },
        );
        if (pk.isEmpty && !c.isCancelled) {
          cache?.invalidate(c.ip, c.qport);
          c.env.gate.forgetChallenge(c.ip, c.qport);
        }
      }
      if (pk.isEmpty && !c.isCancelled) {
        start.restart();
        await udp.send(a2sInfoRequest);
        await udp.send(concatBytes([ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]));
        if (legacyDetails) await udp.send(a2sDetailsRequest);
        var challenges = 0;
        pk = await collect(
          udp,
          250,
          sw: sw,
          first: fa,
          cancel: c.cancel,
          isLast: (b) {
            joiner.add(b);
            if (_isChallenge(b)) challenges++;
            final j = joiner.all;
            final hasA2s = _hasA2sInfo(j);
            final done = (hasA2s && _hasPlayers(j)) || challenges >= 2 || (hasA2s && challenges >= 1);
            if (!done && _hasInfo(j)) emitPartial(j, fa[0]);
            return done;
          },
        );
      }
      if (c.isCancelled) return;
      ping = fa[0];
      final hasChal = pk.any(_isChallenge);
      final j0 = joiner.all;
      final hasA2s0 = _hasA2sInfo(j0);
      if (hasChal || hasA2s0) {
        c.env.gate.clearLegacyGoldSrc(c.ip, c.qport);
      }
      if (!hasChal) {
        final oi = _hasInfo(j0);
        final op = _hasPlayers(j0);
        fa[0] = 0;
        if (!oi) {
          if (legacyDetails) {
            final w = oldGapMs - start.ms;
            pk.addAll(await old(true, !op, fa, w < 0 ? 0 : w));
            ping = fa[0];
          }
        } else {
          if (!hasA2s0) {
            c.env.gate.markLegacyGoldSrc(c.ip, c.qport);
          }
          final or = _hasRules(j0);
          if (!op || (c.rules && !or)) {
            emitPartial(j0, ping);
          }
          if (!op) await udp.send(a2sPlayersOld);
          if (c.rules && !or) await udp.send(a2sRulesOld);
          if (!op || (c.rules && !or)) {
            pk.addAll(await collect(
              udp,
              900,
              sw: sw,
              first: fa,
              cancel: c.cancel,
              isLast: (b) {
                joiner.add(b);
                final j = joiner.all;
                final done = _hasPlayers(j) && (!c.rules || _hasRules(j));
                if (!done && _hasPlayers(j)) emitPartial(j, ping == 0 ? fa[0] : ping);
                return done;
              },
            ));
          }
          if (ping == 0) ping = fa[0];
        }
      }
    }
    if (c.isCancelled) return;
    final ch0 = _firstWhere(pk, _isChallenge);
    if (ch0 != null) {
      c.env.gate.clearLegacyGoldSrc(c.ip, c.qport);
      final j0 = joiner.all;
      final hasInfo = _hasA2sInfo(j0);
      final hasPl = _hasPlayers(j0);
      final hasRu = !c.rules || _hasRules(j0);
      final chal = ch0.sublist(5, 9);
      final nextForInfo = !hasInfo || (c.env.gate.challengeOf(c.ip, c.qport)?.$2 ?? false);
      challengeCache?.onPacket(c.ip, c.qport, ch0, clock.nowMs(), forInfo: nextForInfo);
      c.env.gate.setChallenge(c.ip, c.qport, chal, nextForInfo);
      if (_hasInfo(j0) && (!hasPl || !hasRu)) {
        emitPartial(j0, ping);
      }
      if (!hasInfo) await udp.send(concatBytes([a2sInfoRequest, chal]));
      if (!hasPl) await udp.send(concatBytes([ff4, [0x55], chal]));
      if (!hasRu) await udp.send(concatBytes([ff4, [0x56], chal]));
      if (!hasInfo || !hasPl || !hasRu) {
        pk.addAll(await collect(
          udp,
          700,
          cancel: c.cancel,
          isLast: (b) {
            joiner.add(b);
            final j = joiner.all;
            final hasI = _hasA2sInfo(j);
            final done = hasI && _hasPlayers(j) && (!c.rules || _hasRules(j));
            if (!done && _hasInfo(j)) emitPartial(j, ping);
            return done;
          },
        ));
      }
    }
    if (c.isCancelled) return;
    pk = joiner.all;
    if (pk.any(_isChallenge) || _hasA2sInfo(pk)) {
      c.env.gate.clearLegacyGoldSrc(c.ip, c.qport);
    }
    var pl = _firstWhere(pk, (b) => b.length > 5 && b[4] == 0x44);
    if (pl == null) {
      final ch = _firstWhere(pk, _isChallenge);
      if (ch != null) {
        emitPartial(pk, ping);
        await udp.send(concatBytes([ff4, [0x55], ch.sublist(5, 9)]));
        final seen = _Joiner();
        final retried = reassemble(await collect(
          udp,
          600,
          cancel: c.cancel,
          isLast: (b) {
            seen.add(b);
            return _hasPlayers(seen.all);
          },
        ));
        pl = _firstWhere(retried, (b) => b.length > 5 && b[4] == 0x44);
      }
    }
    if (c.isCancelled) return;
    _applyPackets(c, pk, ping, res, playersPkt: pl);
    final dt = _firstWhere(pk, (b) => _ff(b) && b.length > 8 && b[4] == 0x6D);
    final rwCheck = RehldsWonInfo.fromRuleLookup(res.rule);
    final isRwon = rwCheck != null || (res.info != null && isRehldsWonDesc(res.info!.desc));
    final proto = res.protocol > 0 ? res.protocol : (res.info?.proto ?? 0);
    if (res.info != null && isRwon) {
      if (rwCheck != null) {
        final highestWon = rwCheck.protocols.where((p) => p >= 31 && p <= 46).firstOrNull;
        if (highestWon != null && proto == 48) {
          res.wonProto = highestWon;
        }
      }
      if (dt != null && res.wonProto == 0 && proto == 48) {
        try {
          final parsed = parseDetails(d, dt, c.ep, ping);
          if (parsed != null && parsed.proto >= 31 && parsed.proto <= 46) {
            res.wonProto = parsed.proto;
          }
        } on PacketError {
          // ignore truncated details reply so post-processing still runs
        }
      }
      // Crossplay fallback for older reHLDSWON builds without sv_won_protocols: probe details once
      // to discover the native WON protocol hosted by this reHLDSWON server (31..46).
      if (dt == null && res.wonProto == 0 && proto == 48) {
        emitPartial(pl != null && !_hasPlayers(pk) ? [...pk, pl] : pk, ping);
        await udp.send(a2sDetailsRequest);
        final extra = await collect(
          udp,
          250,
          cancel: c.cancel,
          isLast: (b) => _ff(b) && b.length > 8 && b[4] == 0x6D,
        );
        final dt2 = _firstWhere(extra, (b) => b.length > 8 && _ff(b) && b[4] == 0x6D);
        if (dt2 != null) {
          try {
            final parsed = parseDetails(d, dt2, c.ep, ping);
            if (parsed != null && parsed.proto >= 31 && parsed.proto <= 46) {
              res.wonProto = parsed.proto;
            }
          } on PacketError {
            // ignore truncated details reply so post-processing still runs
          }
        }
      }
    }
    _finishRehldsWon(c, res);
  }

  static void _players(Uint8List b, LiveResult res) {
    final n = b[5];
    final rd = ByteReader(b, 6);
    try {
      for (var i = 0; i < n && rd.pos < b.length && i < 256; i++) {
        rd.pos++;
        final name = rd.cstr();
        if (rd.pos + 8 > b.length) break;
        final score = rd.i32le();
        final t = rd.f32le();
        res.players.add(PlayerInfo(name, score, _playTime(t)));
      }
    } on PacketError {
      // the list ends at a cut
    }
  }

  static void _rules(Uint8List b, LiveResult res) {
    final rd = ByteReader(b, 7);
    try {
      while (rd.pos < b.length && res.rules.length < 4096) {
        final k = rd.cstr();
        if (rd.pos >= b.length + 1 || (k.isEmpty && rd.pos >= b.length)) break;
        final v = rd.cstr();
        res.rules.add((k, v));
      }
    } on PacketError {
      // the list ends at a cut
    }
  }
}

T? _firstWhere<T>(List<T> l, bool Function(T) f) {
  for (final x in l) {
    if (f(x)) return x;
  }
  return null;
}

const int playerCountWaitMs = 1500, playerCountTries = 3;

/// 04 F9: the entries of the A2S_PLAYER list (the count byte only; challenge first, 3 tries, 1.5 s each); -1 without an answer.
/// Queries A2S_PLAYER (0x55) with challenge handling and split/bzip2 reassembly; returns the raw 0x44 packet or null.
Future<Uint8List?> a2sPlayerPacket(
  QueryEnv env,
  String host,
  int port, {
  A2sChallengeCache? challengeCache,
}) async {
  final udp = await env.net.udp(host, port);
  if (udp == null) return null;
  try {
    final cached = challengeCache?.get(host, port, env.clock.nowMs());
    var usedCached = cached != null;
    var send = cached != null
        ? concatBytes([ff4, [0x55], cached.token])
        : concatBytes([ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]);
    for (var i = 0; i < playerCountTries; i++) {
      await udp.send(send);
      var b = await udp.receive(playerCountWaitMs);
      if (b == null) {
        if (usedCached) {
          usedCached = false;
          challengeCache?.invalidate(host, port);
          send = concatBytes([ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]);
          continue;
        }
        return null;
      }
      // Split or bzip2-compressed A2S_PLAYER answer: collect remaining fragments and reassemble cleanly.
      if (b.length >= 9 && b[0] == 0xFE && b[1] == 0xFF && b[2] == 0xFF && b[3] == 0xFF) {
        final frags = <Uint8List>[b];
        while (frags.length < 16) {
          final more = await udp.receive(250);
          if (more == null) break;
          frags.add(more);
        }
        final joined = reassemble(frags);
        final p = _firstWhere(joined, (x) => x.length > 5 && _ff(x) && x[4] == 0x44);
        if (p != null) return p;
        if (b.length >= 18) b = b.sublist(12);
      }
      if (!_ff(b)) return null;
      if (b[4] == 0x41 && b.length >= 9) {
        usedCached = false;
        final tok = challengeCache?.onPacket(host, port, b, env.clock.nowMs()) ?? b.sublist(5, 9);
        send = concatBytes([ff4, [0x55], tok]);
        continue;
      }
      return b[4] == 0x44 ? b : null;
    }
    return null;
  } finally {
    udp.close();
  }
}

List<int> _inferCrossplayProtocols(int serverProto, String svVersion, int wonProto) {
  if (serverProto >= 31 && serverProto <= 46 && svVersion.contains(',48,')) {
    return List<int>.unmodifiable(<int>[48, serverProto]);
  }
  if (serverProto == 48 && wonProto >= 31 && wonProto <= 46) {
    return List<int>.unmodifiable(<int>[48, wonProto]);
  }
  return const [];
}

/// Queries `rules` (legacy unchallenged `rules\x00`, with optional A2S_RULES `0x56` challenge fallback for Steam-only
/// servers) and parses `sv_rehldswon`, `sv_won_protocols`, and `sv_won_clients`.
Future<RehldsWonInfo?> a2sRehldsWonInfo(
  QueryEnv env,
  String host,
  int port, {
  bool tryA2s = false,
  int serverProto = 0,
  int timeoutMs = 1000,
  A2sChallengeCache? challengeCache,
}) async {
  final udp = await env.net.udp(host, port);
  if (udp == null) return null;
  try {
    Future<Uint8List?> readRulesPacket(Uint8List req) async {
      await udp.send(req);
      final first = await udp.receive(timeoutMs);
      if (first == null) return null;
      final pkts = <Uint8List>[first];
      if (first.length >= 10 && first[0] == 0xFE && first[1] == 0xFF && first[2] == 0xFF && first[3] == 0xFF) {
        while (pkts.length < 16) {
          final more = await udp.receive(200);
          if (more == null) break;
          pkts.add(more);
        }
      }
      final joined = reassemble(pkts);
      return _firstWhere(joined, (b) => _ff(b) && b.length > 7 && b[4] == 0x45);
    }

    var ru = await readRulesPacket(a2sRulesOld);
    if (ru == null && tryA2s) {
      final cached = challengeCache?.get(host, port, env.clock.nowMs());
      final initialReq = cached != null
          ? concatBytes([ff4, [0x56], cached.token])
          : concatBytes([ff4, [0x56, 0xFF, 0xFF, 0xFF, 0xFF]]);
      await udp.send(initialReq);
      var reply = await udp.receive(timeoutMs);
      if (reply == null && cached != null) {
        challengeCache?.invalidate(host, port);
        await udp.send(concatBytes([ff4, [0x56, 0xFF, 0xFF, 0xFF, 0xFF]]));
        reply = await udp.receive(timeoutMs);
      }
      if (reply != null && _ff(reply) && reply.length >= 9 && reply[4] == 0x41) {
        final tok = challengeCache?.onPacket(host, port, reply, env.clock.nowMs()) ?? reply.sublist(5, 9);
        ru = await readRulesPacket(concatBytes([ff4, [0x56], tok]));
      } else if (reply != null && _ff(reply) && reply.length > 7 && reply[4] == 0x45) {
        ru = reply;
      }
    }
    if (ru == null) return null;
    final res = LiveResult();
    GoldsrcFamily._rules(ru, res);
    var rw = RehldsWonInfo.fromRuleLookup(res.rule);
    if (rw != null && rw.protocols.isEmpty) {
      var wonProto = 0;
      if (serverProto == 48) {
        await udp.send(a2sDetailsRequest);
        final dt = await udp.receive(timeoutMs < 250 ? timeoutMs : 250);
        if (dt != null && dt.length > 8 && _ff(dt) && dt[4] == 0x6D) {
          final rd = ByteReader(dt, 5);
          try {
            for (var i = 0; i < 5; i++) {
              rd.cstr();
            }
            if (rd.pos + 3 <= dt.length) {
              final p = dt[rd.pos + 2];
              if (p >= 31 && p <= 46) wonProto = p;
            }
          } on PacketError {
            // ignore malformed details reply
          }
        }
      }
      final svVer = res.rule('sv_version') ?? '';
      var inferred = _inferCrossplayProtocols(serverProto, svVer, wonProto);
      if (inferred.isEmpty && serverProto == 0) {
        final recovered = recoverRehldsWonProto(rw, svVer.isNotEmpty ? {'sv_version': svVer} : const <String, String>{});
        if (recovered > 0) inferred = List<int>.unmodifiable(<int>[recovered]);
      }
      if (inferred.isNotEmpty) {
        rw = RehldsWonInfo(
          engineVersion: rw.engineVersion,
          protocols: inferred,
          clients: rw.clients,
          baseVersion: rw.baseVersion,
        );
      }
    }
    return rw;
  } finally {
    udp.close();
  }
}
