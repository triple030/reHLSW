/// Static CDN server list feed reader and v1 compact snapshot codec (Cloudflare R2 / HTTPS).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/debug_log.dart';
import '../common/ip.dart' show isOwnNetwork;
import '../common/json_bounded.dart';
import '../common/text.dart';
import '../filter/ban_list.dart' show banListV3Version, banListVersion;
import '../query/arma3.dart' show dayzQueueFromKeywords;
import '../query/desc_mode.dart';
import '../query/fake_net.dart' show FakeClock;
import '../query/family.dart';
import '../query/goldsrc.dart' show rustCountsFromKeywords;
import '../query/hll.dart';
import '../query/l4d2.dart';
import '../query/record.dart';
import '../query/transport.dart' show CancelToken, CancellableClock, CancellableHttp, HttpAnswer;
import 'feed_auth.dart';
import 'lists.dart';
import 'quake_masters.dart' show goldSrcEngineApps;
import 'static_feed_web.dart' if (dart.library.io) 'static_feed_io.dart';

/// Default read-only static feed base URL (including `/v1`).
const String defaultSteamFeedUrl = 'https://master.rehlsw.workers.dev/v1';

/// Compact static feed schema version.
const int staticFeedSchemaVersion = 1;

/// Maximum compressed HTTP response body accepted for a single game feed (12 MB).
const int staticFeedMaxCompressedBytes = 12 * 1024 * 1024;

/// Maximum decompressed JSON size accepted after gunzip (48 MB, stops gzip bombs).
const int staticFeedMaxDecompressedBytes = 48 * 1024 * 1024;

/// Uncompressed feed payloads larger than 256 KB are JSON-decoded in a background isolate.
const int staticFeedIsolateThresholdBytes = 256 * 1024;

/// Compressed gzip feed payloads larger than 32 KB are decompressed and JSON-decoded in a background isolate.
const int staticFeedGzipIsolateThresholdBytes = 32 * 1024;

/// Maximum compressed HTTP response body accepted for the shared banlist (1 MB).
const int staticFeedBanListMaxCompressedBytes = 1024 * 1024;

/// Maximum decompressed TSV size accepted for the shared banlist (4 MB).
const int staticFeedBanListMaxDecompressedBytes = 4 * 1024 * 1024;

/// Maximum compressed HTTP response body accepted for the feed index (256 KB).
const int staticFeedIndexMaxCompressedBytes = 256 * 1024;

/// Maximum decompressed JSON size accepted for the feed index (4 MB).
const int staticFeedIndexMaxDecompressedBytes = 4 * 1024 * 1024;

/// Local freshness TTL during which [StaticFeed.fetchIndex] serves cached game keys without an HTTP request.
const Duration staticFeedIndexFreshTtl = Duration(minutes: 5);

/// HTTP fetch timeout for static feed snapshots.
const int staticFeedTimeoutMs = 15000;

/// Maximum server rows accepted from one game snapshot.
const int staticFeedMaxRows = 200000;

/// Maximum snapshot age before it is treated as stale and rejected.
const Duration staticFeedMaxAge = Duration(hours: 24);

/// Local freshness TTL during which [StaticFeed.fetch] serves cached rows without an HTTP request.
const Duration staticFeedFreshTtl = Duration(minutes: 3);

/// Maximum forward horizon accepted for feed verdict expiry (`vx`, 45 minutes) against skewed client clocks.
const int staticFeedMaxVerdictHorizonSec = 45 * 60;

/// Default host circuit-breaker backoff after HTTP 429/5xx or network timeout.
const Duration staticFeedBackoffDefault = Duration(minutes: 5);

/// Host circuit-breaker backoff after a persistent HTTP 403 on the official signed feed.
const Duration staticFeedAuthBackoff = Duration(minutes: 45);

/// Backoff after a feed request without any answer in a browser. A page sees a refused, blocked or called off request all
/// the same way, so one of them says little about the host.
const Duration staticFeedBackoffBrowser = Duration(seconds: 10);

/// Minimum and maximum Retry-After backoff clamp in seconds.
const int staticFeedRetryAfterMinSec = 60;
const int staticFeedRetryAfterMaxSec = 3600;

/// Per-URL cooldown after rejecting a stale (>24h) feed snapshot.
const Duration staticFeedStaleCooldown = Duration(minutes: 5);

final RegExp _gameKeyRx = RegExp(r'^[a-z0-9][a-z0-9_.-]{0,62}[a-z0-9]$|^[a-z0-9]$');
final RegExp _goldVerRx = RegExp(r'^1\.1\.\d');
final RegExp _whitespaceOrCtrlRx = RegExp(r'[\x00-\x20\x7f]');
final RegExp _retryAfterDigitsRx = RegExp(r'^\d{1,6}$');

/// Validates and normalizes a static feed base URL (e.g. `https://lists.example.org/v1`).
/// Rejects non-HTTPS schemes, userinfo, query/fragment, and private/loopback/local hosts unless [allowLocal] is true.
/// Returns null when empty or invalid.
String? normalizeFeedUrl(String raw, {bool allowLocal = false}) {
  final t = raw.trim();
  if (t.isEmpty || t.length > 512 || _whitespaceOrCtrlRx.hasMatch(t)) return null;
  final uri = Uri.tryParse(t);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) return null;
  if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) return null;
  if (!allowLocal) {
    var h = uri.host.toLowerCase();
    while (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    if (h.isEmpty || h == 'localhost' || h.endsWith('.localhost')) return null;
    if (isOwnNetwork(h) || lanByText(h) == true) return null;
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final norm = uri.replace(path: path, query: null, fragment: null).toString();
  return norm.endsWith('/') ? norm.substring(0, norm.length - 1) : norm;
}

/// Builds the canonical snapshot URL `<baseUrl>/<gameKey>.json.gz`, or null if either part is invalid.
String? feedGameUrl(String baseUrl, String gameKey, {bool allowLocal = false}) {
  final base = normalizeFeedUrl(baseUrl, allowLocal: allowLocal);
  if (base == null) return null;
  final key = gameKey.trim().toLowerCase();
  if (key.isEmpty || key.contains('..') || !_gameKeyRx.hasMatch(key)) return null;
  return '$base/$key.json.gz';
}

/// Builds the canonical shared banlist URL `<baseUrl>/banlist.tsv.gz`, or null if [baseUrl] is invalid.
String? feedBanListUrl(String baseUrl, {bool allowLocal = false}) {
  final base = normalizeFeedUrl(baseUrl, allowLocal: allowLocal);
  if (base == null) return null;
  return '$base/banlist.tsv.gz';
}

/// Builds the canonical feed index URL `<baseUrl>/index.json.gz`, or null if [baseUrl] is invalid.
String? feedIndexUrl(String baseUrl, {bool allowLocal = false}) {
  final base = normalizeFeedUrl(baseUrl, allowLocal: allowLocal);
  if (base == null) return null;
  return '$base/index.json.gz';
}

/// Decompresses gzip bytes with a hard output cap of [maxBytes] to defeat gzip bombs.
/// Returns null on corrupt data, non-gzip input, or if decompressed output exceeds [maxBytes]; always null on the web.
Uint8List? boundedGunzip(Uint8List packed, {int maxBytes = staticFeedMaxDecompressedBytes}) {
  if (packed.length < 18 || !_looksGzip(packed) || maxBytes <= 0) return null;
  return gunzipBounded(packed, maxBytes);
}

/// Gzip by its first bytes only. The content-encoding header proves nothing: a browser unpacks the body and leaves the
/// header as it was.
bool _looksGzip(Uint8List body) => body.length >= 2 && body[0] == 0x1f && body[1] == 0x8b;

/// Compresses UTF-8 JSON bytes with maximum gzip compression (level 9). Throws [UnsupportedError] on the web.
Uint8List gzipJsonBytes(String jsonText) => gzipBytes(utf8.encode(jsonText), 9);

String _cleanField(Object? v, int max) => v is String ? TextSafe.clean(v, max) : '';

int _clampInt(Object? v, int lo, int hi) {
  final n = v is int ? v : 0;
  return n < lo ? lo : (n > hi ? hi : n);
}

String _isoUtc(DateTime dt) {
  final u = dt.toUtc();
  String p2(int n) => n.toString().padLeft(2, '0');
  final y = u.year.toString().padLeft(4, '0');
  return '$y-${p2(u.month)}-${p2(u.day)}T${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}Z';
}

/// Encodes one [ServerRecord] to the compact v1 row map, omitting default zero/empty fields.
/// Returns null if the row address or port is not a valid public target.
Map<String, Object?>? encodeFeedRow(ServerRecord r) {
  final qp = r.queryPort > 0 && r.queryPort != r.port ? r.queryPort : 0;
  if (!targetOk(r.host, r.port) || (qp > 0 && !targetOk(r.host, qp))) return null;
  var ver = r.version;
  if (ver.endsWith(' (P48)')) {
    ver = ver.substring(0, ver.length - 6);
  }
  final raw = r.raw;
  final secure = raw != null && (raw['secure'] == '1' || raw['secure'] == 'true' || raw['vac'] == '1' || raw['eac'] == '1');
  final os = raw?['os'] ?? '';
  final keywords = raw?['keywords'] ?? '';
  final extra = r.bots > 0 ? r.extraBots.clamp(0, r.bots) : 0;
  final vx = r.verdictExpiresAt != null && r.verdictExpiresAt! > 0 ? r.verdictExpiresAt : null;
  final h = vx != null && r.verifiedHumans != null && r.verifiedHumans! >= 0 ? r.verifiedHumans : null;
  final vm = vx != null && r.verifiedMap.isNotEmpty && r.verifiedMap != r.map ? r.verifiedMap : '';
  final rawSf = r.spoofFlags & 0x7;
  final sf = (rawSf & SpoofFlags.mapSpoofed) != 0 ? (rawSf | SpoofFlags.spoofer) : rawSf;
  return <String, Object?>{
    'a': '${r.host}:${r.port}',
    if (qp > 0) 'q': qp,
    if (r.name.isNotEmpty) 'n': r.name,
    if (r.map.isNotEmpty) 'm': r.map,
    if (r.players != 0) 'p': r.players,
    if (r.max != 0) 'x': r.max,
    if (r.bots != 0) 'b': r.bots,
    if (extra > 0) 'f': extra,
    if (h != null) 'h': h,
    if (vm.isNotEmpty) 'vm': vm,
    if (sf > 0) 'sf': sf,
    if (vx != null && (h != null || vm.isNotEmpty)) 'vx': vx,
    if (r.folder.isNotEmpty) 'g': r.folder,
    if (r.appId != 0) 'i': r.appId,
    if (ver.isNotEmpty) 'v': ver,
    if (r.mode.isNotEmpty) 't': r.mode,
    if (secure) 's': 1,
    if (os.isNotEmpty) 'o': os,
    if (keywords.isNotEmpty) 'k': keywords,
    if (r.password) 'w': 1,
  };
}

/// Encodes a game's server rows into the compact v1 static feed JSON string.
String encodeStaticFeedJson({
  required String gameKey,
  required Iterable<ServerRecord> rows,
  required DateTime updated,
}) {
  final seen = <String>{};
  final servers = <Map<String, Object?>>[];
  for (final r in rows) {
    final m = encodeFeedRow(r);
    if (m == null) continue;
    final k = '${r.host}:${r.queryPort > 0 ? r.queryPort : r.port}';
    if (!seen.add(k)) continue;
    servers.add(m);
  }
  return jsonEncode(<String, Object?>{
    'v': staticFeedSchemaVersion,
    'game': gameKey,
    'updated': _isoUtc(updated),
    'servers': servers,
  });
}

/// Thrown when streaming feed serialization exceeds an explicit decompressed UTF-8 byte limit.
class StaticFeedTooLargeException implements Exception {
  const StaticFeedTooLargeException(this.bytes, this.limit);
  final int bytes;
  final int limit;
  @override
  String toString() => 'StaticFeedTooLargeException: $bytes bytes exceeded limit $limit';
}

class _BytesBuilderSink implements Sink<List<int>> {
  _BytesBuilderSink(this.out);
  final BytesBuilder out;
  @override
  void add(List<int> data) => out.add(data);
  @override
  void close() {}
}

class _CountingByteSink implements Sink<List<int>> {
  _CountingByteSink(this.inner, this.maxBytes);
  final Sink<List<int>> inner;
  final int maxBytes;
  int total = 0;

  @override
  void add(List<int> data) {
    total += data.length;
    if (total > maxBytes) {
      throw StaticFeedTooLargeException(total, maxBytes);
    }
    inner.add(data);
  }

  @override
  void close() => inner.close();
}

void _writeJsonString(StringBuffer sb, String s) {
  sb.write('"');
  var start = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0x20 && c != 0x22 && c != 0x5c) continue;
    if (i > start) sb.write(s.substring(start, i));
    switch (c) {
      case 0x22:
        sb.write(r'\"');
      case 0x5c:
        sb.write(r'\\');
      case 0x08:
        sb.write(r'\b');
      case 0x09:
        sb.write(r'\t');
      case 0x0a:
        sb.write(r'\n');
      case 0x0c:
        sb.write(r'\f');
      case 0x0d:
        sb.write(r'\r');
      default:
        sb.write(r'\u00');
        sb.write(c.toRadixString(16).padLeft(2, '0'));
    }
    start = i + 1;
  }
  if (start == 0) {
    sb.write(s);
  } else if (start < s.length) {
    sb.write(s.substring(start));
  }
  sb.write('"');
}

/// Streams a game's server rows as compact v1 JSON directly through UTF-8 and gzip encoders.
/// Avoids allocating intermediate row maps or a full JSON string in memory. Throws [UnsupportedError] on the web,
/// and [StaticFeedTooLargeException] if [maxDecompressedBytes] is set and exact UTF-8 output exceeds it.
Uint8List encodeStaticFeedGzipBytes({
  required String gameKey,
  required Iterable<ServerRecord> rows,
  required DateTime updated,
  int level = 6,
  int? maxDecompressedBytes,
}) {
  final out = BytesBuilder(copy: false);
  final utf8Sink = const Utf8Encoder().startChunkedConversion(
    maxDecompressedBytes != null
        ? _CountingByteSink(gzipSink(_BytesBuilderSink(out), level), maxDecompressedBytes)
        : gzipSink(_BytesBuilderSink(out), level),
  );
  final buf = StringBuffer();
  const flushThreshold = 16384;

  void flushIfNeeded() {
    if (buf.length >= flushThreshold) {
      utf8Sink.add(buf.toString());
      buf.clear();
    }
  }

  buf.write('{"v":');
  buf.write(staticFeedSchemaVersion);
  buf.write(',"game":');
  _writeJsonString(buf, gameKey);
  buf.write(',"updated":');
  _writeJsonString(buf, _isoUtc(updated));
  buf.write(',"servers":[');

  final seen = <String>{};
  var first = true;
  for (final r in rows) {
    final qp = r.queryPort > 0 && r.queryPort != r.port ? r.queryPort : 0;
    if (!targetOk(r.host, r.port) || (qp > 0 && !targetOk(r.host, qp))) continue;
    final k = '${r.host}:${r.queryPort > 0 ? r.queryPort : r.port}';
    if (!seen.add(k)) continue;

    var ver = r.version;
    if (ver.endsWith(' (P48)')) {
      ver = ver.substring(0, ver.length - 6);
    }
    final raw = r.raw;
    final secure = raw != null && (raw['secure'] == '1' || raw['secure'] == 'true' || raw['vac'] == '1' || raw['eac'] == '1');
    final os = raw?['os'] ?? '';
    final keywords = raw?['keywords'] ?? '';

    if (!first) buf.write(',');
    first = false;
    buf.write('{"a":');
    _writeJsonString(buf, '${r.host}:${r.port}');
    if (qp > 0) {
      buf.write(',"q":');
      buf.write(qp);
    }
    if (r.name.isNotEmpty) {
      buf.write(',"n":');
      _writeJsonString(buf, r.name);
    }
    if (r.map.isNotEmpty) {
      buf.write(',"m":');
      _writeJsonString(buf, r.map);
    }
    if (r.players != 0) {
      buf.write(',"p":');
      buf.write(r.players);
    }
    if (r.max != 0) {
      buf.write(',"x":');
      buf.write(r.max);
    }
    if (r.bots != 0) {
      buf.write(',"b":');
      buf.write(r.bots);
    }
    final extra = r.bots > 0 ? r.extraBots.clamp(0, r.bots) : 0;
    if (extra > 0) {
      buf.write(',"f":');
      buf.write(extra);
    }
    final vx = r.verdictExpiresAt != null && r.verdictExpiresAt! > 0 ? r.verdictExpiresAt : null;
    final h = vx != null && r.verifiedHumans != null && r.verifiedHumans! >= 0 ? r.verifiedHumans : null;
    final vm = vx != null && r.verifiedMap.isNotEmpty && r.verifiedMap != r.map ? r.verifiedMap : '';
    final rawSf = r.spoofFlags & 0x7;
    final sf = (rawSf & SpoofFlags.mapSpoofed) != 0 ? (rawSf | SpoofFlags.spoofer) : rawSf;
    if (h != null) {
      buf.write(',"h":');
      buf.write(h);
    }
    if (vm.isNotEmpty) {
      buf.write(',"vm":');
      _writeJsonString(buf, vm);
    }
    if (sf > 0) {
      buf.write(',"sf":');
      buf.write(sf);
    }
    if (vx != null && (h != null || vm.isNotEmpty)) {
      buf.write(',"vx":');
      buf.write(vx);
    }
    if (r.folder.isNotEmpty) {
      buf.write(',"g":');
      _writeJsonString(buf, r.folder);
    }
    if (r.appId != 0) {
      buf.write(',"i":');
      buf.write(r.appId);
    }
    if (ver.isNotEmpty) {
      buf.write(',"v":');
      _writeJsonString(buf, ver);
    }
    if (r.mode.isNotEmpty) {
      buf.write(',"t":');
      _writeJsonString(buf, r.mode);
    }
    if (secure) {
      buf.write(',"s":1');
    }
    if (os.isNotEmpty) {
      buf.write(',"o":');
      _writeJsonString(buf, os);
    }
    if (keywords.isNotEmpty) {
      buf.write(',"k":');
      _writeJsonString(buf, keywords);
    }
    if (r.password) {
      buf.write(',"w":1');
    }
    buf.write('}');
    flushIfNeeded();
  }

  buf.write(']}');
  utf8Sink.add(buf.toString());
  buf.clear();
  utf8Sink.close();
  return out.takeBytes();
}

final RegExp _feedProtoTailRx = RegExp(r'(?:^|\s)\(?P(\d{1,2})\)?$');

/// Decodes one compact v1 row into a [ServerRecord], strictly validating IP and port via [targetOk].
ServerRecord? decodeFeedRow(GameDef d, Object? rawRow, {DateTime? now}) {
  if (rawRow is! Map) return null;
  final addr = rawRow['a'];
  if (addr is! String || addr.isEmpty || addr.length >= 64) return null;
  final parsed = splitAddr(addr);
  if (parsed == null) return null;
  final host = parsed.$1;
  final port = parsed.$2;
  if (v4Bytes(host) == null || !targetOk(host, port)) return null;
  var queryPort = 0;
  final qRaw = rawRow['q'];
  if (qRaw != null) {
    if (qRaw is! int) return null;
    if (qRaw != 0) {
      if (!targetOk(host, qRaw)) return null;
      if (qRaw != port) queryPort = qRaw;
    }
  }
  final app = _clampInt(rawRow['i'], 0, 100000000);
  final rawVer = _cleanField(rawRow['v'], 40);
  var ver = rawVer;
  var proto = 0;
  if (d.family == 'goldsrc') {
    if (d.key != 'halflife_won' &&
        d.key != 'halflife_xash3d' &&
        (app == 0 || goldSrcEngineApps.contains(app))) {
      if (ver.endsWith(' (P48)')) {
        proto = 48;
      } else if (_goldVerRx.hasMatch(ver)) {
        proto = 48;
        ver = '$ver (P48)';
      }
    }
    if (proto == 0 && ver.isNotEmpty) {
      final pm = _feedProtoTailRx.firstMatch(ver);
      if (pm != null) {
        final p = int.tryParse(pm.group(1)!) ?? 0;
        if (p >= 1 && p <= 99) proto = p;
      }
    }
  }
  final unityBare = isUnityRichTextGame(d.key, appId: app);
  String cleanRich(Object? v, int max) =>
      v is String ? TextSafe.clean(stripRichTextTags(v, unityBare: unityBare), max) : '';
  final map = cleanRich(rawRow['m'], 60);
  final folder = _cleanField(rawRow['g'], 40);
  final desc = cleanRich(rawRow['d'], 100);
  var mode = _cleanField(rawRow['t'], 60);
  final sRaw = rawRow['s'];
  final secure = sRaw == 1 || sRaw == true || sRaw == '1' || sRaw == 'true';
  final os = _cleanField(rawRow['o'], 16);
  final keywords = _cleanField(rawRow['k'], 256);
  var players = _clampInt(rawRow['p'], 0, 10000);
  var max = _clampInt(rawRow['x'], 0, 10000);
  var bots = _clampInt(rawRow['b'], 0, 10000);
  var extraBots = _clampInt(rawRow['f'], 0, 10000);
  if (extraBots > bots) extraBots = bots;
  var queue = (d.key == 'dayz' || app == 221100) && keywords.isNotEmpty ? dayzQueueFromKeywords(keywords) : 0;
  var region = '';
  var rustCounted = false;
  if ((d.key == 'rust' || app == 252490) && keywords.isNotEmpty) {
    final rc = rustCountsFromKeywords(keywords, players: players, max: max);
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
    extraBots = 0;
  }
  if (isSe) {
    bots = 0;
    extraBots = 0;
  }
  if (isL4d2Server(game: d.key, folder: folder, appId: app)) {
    if (mode.isNotEmpty) {
      final canon = l4d2CanonicalMode(mode);
      if (canon.isNotEmpty) {
        mode = canon;
      } else {
        final kwMode = keywords.isNotEmpty ? l4d2ModeFromKeywords(keywords) : '';
        if (kwMode.isNotEmpty) {
          mode = kwMode;
        } else if (mode.codeUnits.any((c) => c > 0x7E)) {
          mode = '';
        }
      }
    } else if (keywords.isNotEmpty) {
      mode = l4d2ModeFromKeywords(keywords);
    }
  } else if (d.key == 'killingfloor2' || app == 232090) {
    final kwMode = kf2ModeFromKeywords(keywords);
    mode = kwMode;
  } else if (d.key == 'nmrih' || app == 224260) {
    mode = nmrihMode(mode: mode, desc: desc, keywords: keywords);
  } else if (d.key == 'insurgency' || app == 222880) {
    if (mode.isEmpty) {
      mode = insurgencyModeFromKeywords(keywords);
    } else {
      mode = sanitizeMode(d, mode);
    }
  } else if (d.key == 'spaceengineers' || app == 244850) {
    if (mode.isEmpty) mode = spaceEngineersModeFromKeywords(keywords);
  } else if (d.key == 'left4dead' || app == 500) {
    if (mode.isEmpty) mode = l4d1ModeFromKeywords(keywords);
  } else if (d.key == 'dinodday' || app == 70000) {
    mode = dinoDDayMode(d, mode.isNotEmpty ? mode : desc, keywords);
  } else if (d.key == 'risingstorm2' || app == 418460) {
    mode = risingStorm2Mode(mode.isNotEmpty ? mode : desc);
  } else if (d.key == 'blackmesa' || app == 362890) {
    mode = blackMesaMode(mode.isNotEmpty ? mode : desc);
  } else if (d.key == 'unturned' || app == 304930) {
    final kwMode = unturnedModeFromKeywords(keywords);
    mode = kwMode.isNotEmpty ? kwMode : sanitizeMode(d, mode);
  } else if (mode.isEmpty && map.isNotEmpty && isHllServer(d.key, gamedir: folder, appId: app)) {
    mode = hllModeFromMap(map);
  } else if (mode.isNotEmpty) {
    mode = sanitizeMode(d, mode);
  }
  final raw = ciMap<String>()
    ..['appid'] = '$app'
    ..['folder'] = folder
    ..['desc'] = desc
    ..['version'] = rawVer;
  if (secure) {
    raw['secure'] = '1';
  } else if (sRaw != null) {
    raw['secure'] = '0';
  }
  if (os.isNotEmpty) raw['os'] = os;
  if (keywords.isNotEmpty) raw['keywords'] = keywords;
  final isSteamFeed = d.family == 'goldsrc' && d.key != 'halflife_won' && d.key != 'halflife_xash3d';
  final pw = rawRow['w'] == 1 || rawRow['w'] == true;
  final rawSf = rawRow['sf'] is int ? ((rawRow['sf'] as int) & 0x7) : 0;
  final sf = (rawSf & SpoofFlags.mapSpoofed) != 0 ? (rawSf | SpoofFlags.spoofer) : rawSf;
  int? vx;
  final vxRaw = rawRow['vx'];
  if (vxRaw is int && vxRaw > 0) {
    vx = vxRaw;
    if (now != null) {
      final maxVx = now.toUtc().millisecondsSinceEpoch ~/ 1000 + staticFeedMaxVerdictHorizonSec;
      if (vx > maxVx) vx = maxVx;
    }
  }
  int? verifiedHumans;
  var verifiedMap = '';
  if (vx != null) {
    final hRaw = rawRow['h'];
    if (hRaw is int && hRaw >= 0) {
      final declaredBots = (bots - extraBots).clamp(0, bots);
      final maxCap = max > 0 ? (max - declaredBots).clamp(0, max) : 10000;
      verifiedHumans = hRaw.clamp(0, maxCap);
    }
    final vmRaw = cleanRich(rawRow['vm'], 60);
    if (vmRaw.isNotEmpty && vmRaw != map) {
      verifiedMap = vmRaw;
    }
    if (verifiedHumans == null && verifiedMap.isEmpty) {
      vx = null;
    }
  }
  return ServerRecord(
    name: rawRow['n'] is String ? TextSafe.cleanName(stripRichTextTags(rawRow['n'] as String, unityBare: unityBare), 100) : '',
    game: d.name,
    players: players,
    max: max,
    map: map,
    pingMs: 0,
    host: host,
    port: port,
    password: pw,
    folder: folder,
    proto: proto,
    mode: mode,
    region: region,
    queue: queue,
    queryPort: queryPort,
    bots: bots,
    extraBots: extraBots,
    playersExcludeBots: (isSteamFeed || app > 0) && !rustCounted && !isKf2 && !isSe,
    version: ver,
    desc: desc,
    appId: app,
    raw: raw,
    verifiedHumans: verifiedHumans,
    verifiedMap: verifiedMap,
    spoofFlags: sf,
    verdictExpiresAt: vx,
  );
}

/// Parsed snapshot from a static feed JSON document.
class StaticFeedSnapshot {
  const StaticFeedSnapshot({
    required this.game,
    required this.updated,
    required this.rows,
    required this.stale,
    this.droppedInvalid = 0,
  });

  final String game;
  final DateTime updated;
  final List<ServerRecord> rows;
  final bool stale;
  final int droppedInvalid;
}

StaticFeedSnapshot? _decodeStaticFeedDoc(
  Object? doc,
  GameDef d, {
  DateTime? now,
  Duration maxAge = staticFeedMaxAge,
  int maxRows = staticFeedMaxRows,
}) {
  if (doc is! Map) return null;
  if (doc['v'] != staticFeedSchemaVersion) return null;
  final game = doc['game'];
  if (game is! String || game.isEmpty || game.toLowerCase() != d.key.toLowerCase()) return null;
  final updatedRaw = doc['updated'];
  if (updatedRaw is! String) return null;
  final updated = DateTime.tryParse(updatedRaw)?.toUtc();
  if (updated == null) return null;
  final arr = doc['servers'];
  if (arr is! List) return null;
  if (now != null) {
    final age = now.toUtc().difference(updated);
    if (age > maxAge || age < const Duration(hours: -1)) {
      return StaticFeedSnapshot(
        game: game,
        updated: updated,
        rows: const [],
        stale: true,
      );
    }
  }
  final rows = <ServerRecord>[];
  final seen = <String>{};
  var dropped = 0;
  for (final item in arr) {
    if (rows.length >= maxRows) break;
    final rec = decodeFeedRow(d, item, now: now);
    if (rec == null) {
      dropped++;
      continue;
    }
    final k = '${rec.host}:${rec.queryPort > 0 ? rec.queryPort : rec.port}';
    if (!seen.add(k)) continue;
    rows.add(rec);
  }
  return StaticFeedSnapshot(
    game: game,
    updated: updated,
    rows: rows,
    stale: false,
    droppedInvalid: dropped,
  );
}

/// Decodes and validates a v1 static feed JSON text.
/// Returns null if the JSON is malformed, wrong schema version, wrong game key, or missing timestamp.
StaticFeedSnapshot? decodeStaticFeedJson(
  String jsonText,
  GameDef d, {
  DateTime? now,
  Duration maxAge = staticFeedMaxAge,
  int maxRows = staticFeedMaxRows,
}) {
  if (jsonText.isEmpty || jsonText.length > staticFeedMaxDecompressedBytes) return null;
  final doc = boundedJson(jsonText, maxChars: staticFeedMaxDecompressedBytes, maxDepth: 12);
  return _decodeStaticFeedDoc(doc, d, now: now, maxAge: maxAge, maxRows: maxRows);
}

/// Decodes and validates a v1 static feed directly from UTF-8 JSON bytes without an intermediate string copy.
StaticFeedSnapshot? decodeStaticFeedBytes(
  Uint8List rawJson,
  GameDef d, {
  int maxBytes = staticFeedMaxDecompressedBytes,
  DateTime? now,
  Duration maxAge = staticFeedMaxAge,
  int maxRows = staticFeedMaxRows,
}) {
  if (rawJson.isEmpty || rawJson.length > maxBytes) return null;
  final doc = boundedJsonBytes(rawJson, maxBytes: maxBytes, maxDepth: 12);
  return _decodeStaticFeedDoc(doc, d, now: now, maxAge: maxAge, maxRows: maxRows);
}

class _CachedFeed {
  _CachedFeed(this.etag, this.updated, this.fetchedAt, this.rows);
  final String etag;
  final DateTime updated;
  final DateTime fetchedAt;
  final List<ServerRecord> rows;
}

class _CachedBanList {
  _CachedBanList(this.etag, this.text);
  final String etag;
  final String text;
}

class _CachedIndex {
  _CachedIndex(this.etag, this.fetchedAt, this.games, this.webGames);
  final String etag;
  final DateTime fetchedAt;
  final Set<String> games;
  final Set<String> webGames;

  Set<String> keys({required bool includeWebGames}) =>
      includeWebGames ? <String>{...games, ...webGames} : Set<String>.of(games);
}

/// Pure top-level helper, safe to run in another isolate: gunzips (if needed) and parses a static feed directly from bytes.
(StaticFeedSnapshot?, String) _unpackAndDecodeFeed(
  Uint8List body, {
  required bool isGzip,
  required int maxDecompressedBytes,
  required String gameKey,
  required String gameName,
  required String gameFamily,
  required String gameOnlineSource,
  required int gameSteamApp,
  required Map<String, String>? gameModes,
  required DateTime now,
  required Duration maxAge,
  required int maxRows,
}) {
  final Uint8List rawJson;
  if (isGzip) {
    final unpacked = boundedGunzip(body, maxBytes: maxDecompressedBytes);
    if (unpacked == null) {
      return (null, 'invalid or oversized gzip payload');
    }
    rawJson = unpacked;
  } else {
    rawJson = body;
  }
  final minimalDef = GameDef(
    key: gameKey,
    name: gameName,
    family: gameFamily,
    onlineSource: gameOnlineSource,
    steamApp: gameSteamApp,
    modes: gameModes,
  );
  final snap = decodeStaticFeedBytes(
    rawJson,
    minimalDef,
    maxBytes: maxDecompressedBytes,
    now: now,
    maxAge: maxAge,
    maxRows: maxRows,
  );
  if (snap == null) {
    return (null, 'invalid feed JSON');
  }
  return (snap, '');
}

/// Async in-place decoder for web / non-isolate paths: yields every 512 rows so large feeds never freeze paint.
Future<(StaticFeedSnapshot?, String)> _unpackAndDecodeFeedAsync(
  Uint8List body, {
  required bool isGzip,
  required int maxDecompressedBytes,
  required String gameKey,
  required String gameName,
  required String gameFamily,
  required String gameOnlineSource,
  required int gameSteamApp,
  required Map<String, String>? gameModes,
  required DateTime now,
  required Duration maxAge,
  required int maxRows,
  bool Function()? cancelled,
}) async {
  final Uint8List rawJson;
  if (isGzip) {
    final unpacked = boundedGunzip(body, maxBytes: maxDecompressedBytes);
    if (unpacked == null) {
      return (null, 'invalid or oversized gzip payload');
    }
    rawJson = unpacked;
  } else {
    rawJson = body;
  }
  if (rawJson.isEmpty || rawJson.length > maxDecompressedBytes) {
    return (null, 'invalid feed JSON');
  }
  final doc = boundedJsonBytes(rawJson, maxBytes: maxDecompressedBytes, maxDepth: 12);
  if (doc is! Map || doc['v'] != staticFeedSchemaVersion) return (null, 'invalid feed JSON');
  final game = doc['game'];
  if (game is! String || game.isEmpty || game.toLowerCase() != gameKey.toLowerCase()) {
    return (null, 'invalid feed JSON');
  }
  final updatedRaw = doc['updated'];
  if (updatedRaw is! String) return (null, 'invalid feed JSON');
  final updated = DateTime.tryParse(updatedRaw)?.toUtc();
  if (updated == null) return (null, 'invalid feed JSON');
  final arr = doc['servers'];
  if (arr is! List) return (null, 'invalid feed JSON');
  final age = now.toUtc().difference(updated);
  if (age > maxAge || age < const Duration(hours: -1)) {
    return (
      StaticFeedSnapshot(game: game, updated: updated, rows: const [], stale: true),
      '',
    );
  }
  final minimalDef = GameDef(
    key: gameKey,
    name: gameName,
    family: gameFamily,
    onlineSource: gameOnlineSource,
    steamApp: gameSteamApp,
    modes: gameModes,
  );
  final rows = <ServerRecord>[];
  final seen = <String>{};
  var dropped = 0;
  for (var i = 0; i < arr.length; i++) {
    if (rows.length >= maxRows) break;
    if (i > 0 && (i & 511) == 0) {
      await Future<void>.delayed(Duration.zero);
      if (cancelled?.call() ?? false) return (null, 'cancelled');
    }
    final rec = decodeFeedRow(minimalDef, arr[i], now: now);
    if (rec == null) {
      dropped++;
      continue;
    }
    final k = '${rec.host}:${rec.queryPort > 0 ? rec.queryPort : rec.port}';
    if (!seen.add(k)) continue;
    rows.add(rec);
  }
  return (
    StaticFeedSnapshot(game: game, updated: updated, rows: rows, stale: false, droppedInvalid: dropped),
    '',
  );
}

/// [_unpackAndDecodeFeed] in a background isolate (in place on the web). A function of its own, so that the closure
/// carries these arguments only and never the feed with its network.
Future<(StaticFeedSnapshot?, String)> _unpackAndDecodeFeedAway(
  Uint8List body, {
  required bool isGzip,
  required int maxDecompressedBytes,
  required String gameKey,
  required String gameName,
  required String gameFamily,
  required String gameOnlineSource,
  required int gameSteamApp,
  required Map<String, String>? gameModes,
  required DateTime now,
  required Duration maxAge,
  required int maxRows,
}) =>
    runFeedDecode(
      () => _unpackAndDecodeFeed(
        body,
        isGzip: isGzip,
        maxDecompressedBytes: maxDecompressedBytes,
        gameKey: gameKey,
        gameName: gameName,
        gameFamily: gameFamily,
        gameOnlineSource: gameOnlineSource,
        gameSteamApp: gameSteamApp,
        gameModes: gameModes,
        now: now,
        maxAge: maxAge,
        maxRows: maxRows,
      ),
    );

/// Read-only static CDN server list feed client with ETag caching, bounded gunzip, and strict IP validation.
class StaticFeed {
  StaticFeed(
    this.env, {
    DateTime Function()? wallNow,
    this.auth,
    this.allowLocal = false,
    bool? useIsolate,
    this.transportUnpacks = transportUnpacksGzip,
    this.maxCompressedBytes = staticFeedMaxCompressedBytes,
    this.maxDecompressedBytes = staticFeedMaxDecompressedBytes,
    this.timeoutMs = staticFeedTimeoutMs,
    this.maxAge = staticFeedMaxAge,
    this.freshTtl = staticFeedFreshTtl,
    this.maxRows = staticFeedMaxRows,
  })  : wallNow = wallNow ?? (() => DateTime.now().toUtc()),
        useIsolate = useIsolate ?? env.clock is! FakeClock;

  final QueryEnv env;
  final DateTime Function() wallNow;

  /// Optional official-host HMAC auth and session clock-skew state.
  final FeedAuth? auth;

  /// Test-only escape hatch allowing localhost/private feed URLs during unit tests.
  final bool allowLocal;

  /// Offload gunzip + JSON decode for payloads > [staticFeedIsolateThresholdBytes] to a background isolate.
  final bool useIsolate;

  /// The transport hands over gzip answers already unpacked and sets accept-encoding itself: true in a browser.
  final bool transportUnpacks;
  final int maxCompressedBytes;
  final int maxDecompressedBytes;
  final int timeoutMs;
  final Duration maxAge;
  final Duration freshTtl;
  final int maxRows;

  /// Why the last fetch failed (empty after success).
  String lastStop = '';

  static const int _maxCacheEntries = 8;
  static const int _maxBanCacheEntries = 4;
  static const int _maxIndexCacheEntries = 4;
  final Map<String, _CachedFeed> _cache = <String, _CachedFeed>{};
  final Map<String, _CachedBanList> _banCache = <String, _CachedBanList>{};
  final Map<String, _CachedIndex> _indexCache = <String, _CachedIndex>{};
  final Map<String, int> _hostBackoffUntilMs = <String, int>{};
  final Map<String, int> _hostBackoffSetAtMs = <String, int>{};
  final Map<String, int> _staleUntilMs = <String, int>{};
  final Map<String, int> _staleSetAtMs = <String, int>{};

  /// Counts the requests, and by cache key the request whose answer is in the cache.
  int _requests = 0;
  final Map<String, int> _keptOf = <String, int>{};

  /// The last request before [clearCache]: its answer and those of the ones before it are not kept.
  int _clearedAt = 0;

  /// The answer of [request] for [key] may go into the cache: nothing newer is there, nothing was cleared meanwhile.
  bool _keeps(String key, int request) {
    if (request <= _clearedAt || request < (_keptOf[key] ?? 0)) return false;
    _keptOf[key] = request;
    return true;
  }

  /// Forgets every answer, also those still on their way. A host that asked to be left alone (429, 5xx) still is.
  void clearCache() {
    _clearedAt = _requests;
    _keptOf.clear();
    _cache.clear();
    _banCache.clear();
    _indexCache.clear();
    _staleUntilMs.clear();
    _staleSetAtMs.clear();
  }

  static String _hostKey(String url) => (Uri.tryParse(url)?.host ?? '').toLowerCase();

  bool _isHostBackedOff(String host, int nowMs) {
    final until = _hostBackoffUntilMs[host];
    if (until == null) return false;
    final setAt = _hostBackoffSetAtMs[host] ?? 0;
    if (nowMs < setAt || nowMs >= until) {
      _hostBackoffUntilMs.remove(host);
      _hostBackoffSetAtMs.remove(host);
      return false;
    }
    return true;
  }

  void _recordHostBackoff(
    String host,
    int nowMs, {
    String? retryAfter,
    bool noAnswer = false,
    Duration? duration,
  }) {
    if (host.isEmpty) return;
    var durationMs = duration?.inMilliseconds ??
        (noAnswer && transportUnpacks ? staticFeedBackoffBrowser : staticFeedBackoffDefault).inMilliseconds;
    final trimmed = retryAfter?.trim() ?? '';
    if (duration == null && _retryAfterDigitsRx.hasMatch(trimmed)) {
      final parsed = int.tryParse(trimmed);
      if (parsed != null) {
        final clamped = parsed < staticFeedRetryAfterMinSec
            ? staticFeedRetryAfterMinSec
            : (parsed > staticFeedRetryAfterMaxSec ? staticFeedRetryAfterMaxSec : parsed);
        durationMs = clamped * 1000;
      }
    }
    _hostBackoffSetAtMs[host] = nowMs;
    _hostBackoffUntilMs[host] = nowMs + durationMs;
  }

  bool _isUnsignedOfficial(String url) =>
      auth != null && !auth!.isConfigured && auth!.isOfficialFeedUrl(url);

  bool _isSignedOfficial(String url) =>
      auth != null && auth!.isConfigured && auth!.isOfficialFeedUrl(url);

  DateTime _snapNow(DateTime localUtc, String url) =>
      auth != null && auth!.isOfficialFeedUrl(url) ? auth!.adjustedUtc(localUtc) : localUtc;

  static String? _headerCI(Map<String, String> headers, String lowerName) {
    final direct = headers[lowerName];
    if (direct != null) return direct;
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == lowerName) return e.value;
    }
    return null;
  }

  Future<(HttpAnswer?, bool)> _getWithAuth(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    required Map<String, String> baseHeaders,
    bool Function()? cancelled,
  }) async {
    final a = auth;
    final signedOfficial = a != null && a.isConfigured && a.isOfficialFeedUrl(url);
    final reqStartMs = env.clock.nowMs();
    Map<String, String> makeHeaders({int? clockOffsetSec}) {
      if (!signedOfficial) return baseHeaders;
      final localSec = wallNow().toUtc().millisecondsSinceEpoch ~/ 1000;
      final signed = a.signHeaders(
        url: url,
        method: 'GET',
        nowSec: localSec,
        clockOffsetSec: clockOffsetSec,
      );
      return <String, String>{...baseHeaders, ...signed};
    }

    final (ans, wasCancelled) = await _getUrlCancellable(
      url,
      maxBytes: maxBytes,
      timeoutMs: timeoutMs,
      headers: makeHeaders(),
      cancelled: cancelled,
    );
    if (wasCancelled || (cancelled?.call() ?? false) || !signedOfficial || ans == null || ans.status != 403) {
      return (ans, wasCancelled);
    }

    final localSec = wallNow().toUtc().millisecondsSinceEpoch ~/ 1000;
    final candidateOffset = a.candidateClockOffsetSec(
      dateHeader: _headerCI(ans.headers, 'date'),
      localSec: localSec,
    );
    if (candidateOffset == null) {
      return (ans, false);
    }
    final elapsedMs = env.clock.nowMs() - reqStartMs;
    final remainingMs = timeoutMs - (elapsedMs > 0 ? elapsedMs : 0);
    if (remainingMs <= 0 || (cancelled?.call() ?? false)) {
      return (ans, false);
    }
    final (retryAns, retryCancelled) = await _getUrlCancellable(
      url,
      maxBytes: maxBytes,
      timeoutMs: remainingMs,
      headers: makeHeaders(clockOffsetSec: candidateOffset),
      cancelled: cancelled,
    );
    if (retryCancelled || (cancelled?.call() ?? false)) {
      return (null, true);
    }
    if (retryAns == null) {
      return (null, false);
    }
    if (retryAns.status == 200 || retryAns.status == 304 || retryAns.status == 404) {
      a.commitClockOffsetSec(candidateOffset);
    }
    return (retryAns, false);
  }

  void _clearHostBackoff(String host) {
    _hostBackoffUntilMs.remove(host);
    _hostBackoffSetAtMs.remove(host);
  }

  bool _isStaleCoolingDown(String url, int nowMs) {
    final until = _staleUntilMs[url];
    if (until == null) return false;
    final setAt = _staleSetAtMs[url] ?? 0;
    if (nowMs < setAt || nowMs >= until) {
      _staleUntilMs.remove(url);
      _staleSetAtMs.remove(url);
      return false;
    }
    return true;
  }

  void _recordStaleCooldown(String url, int nowMs) {
    _staleSetAtMs[url] = nowMs;
    _staleUntilMs[url] = nowMs + staticFeedStaleCooldown.inMilliseconds;
  }

  void _clearStaleCooldown(String url) {
    _staleUntilMs.remove(url);
    _staleSetAtMs.remove(url);
  }

  /// Seeds the in-memory banlist ETag cache from persisted storage so restarts can send If-None-Match.
  void seedBanListCache(String feedUrl, {required String etag, required String text}) {
    final url = feedBanListUrl(feedUrl, allowLocal: allowLocal);
    final cleanTag = etag.trim();
    if (url == null || cleanTag.isEmpty || text.isEmpty) return;
    _banCache.remove(url);
    while (_banCache.length >= _maxBanCacheEntries) {
      _banCache.remove(_banCache.keys.first);
    }
    _banCache[url] = _CachedBanList(cleanTag, text);
  }

  /// Returns the cached ETag for `<feedUrl>/banlist.tsv.gz`, or null if none is cached.
  String? banListEtag(String feedUrl) {
    final url = feedBanListUrl(feedUrl, allowLocal: allowLocal);
    if (url == null) return null;
    final tag = _banCache[url]?.etag ?? '';
    return tag.isEmpty ? null : tag;
  }

  /// Returns the cached snapshot `updated` UTC timestamp for `<feedUrl>/<d.key>.json.gz`, or null if uncached.
  DateTime? snapshotUpdated(String feedUrl, GameDef d) {
    final url = feedGameUrl(feedUrl, d.key, allowLocal: allowLocal);
    if (url == null) return null;
    return _cache['$url|${d.key}']?.updated;
  }

  Future<(HttpAnswer?, bool)> _getUrlCancellable(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
    bool Function()? cancelled,
  }) async {
    if (cancelled == null) {
      return (await env.net.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers), false);
    }
    if (cancelled()) return (null, true);
    final done = Completer<(HttpAnswer?, bool)>();
    final net = env.net;
    final token = CancelToken();
    final asked = net is CancellableHttp
        ? (net as CancellableHttp).getUrlCancellable(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers, cancel: token)
        : net.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
    unawaited(
      asked.then(
        (ans) {
          if (!done.isCompleted) done.complete((ans, false));
        },
        onError: (Object e, StackTrace st) {
          if (!done.isCompleted) done.completeError(e, st);
        },
      ),
    );
    void Function()? cancelDelay;
    unawaited(() async {
      while (!done.isCompleted) {
        if (cancelled()) {
          if (!done.isCompleted) done.complete((null, true));
          token.cancel();
          return;
        }
        final c = env.clock;
        if (c is CancellableClock) {
          final (f, stop) = (c as CancellableClock).delayCancellable(150);
          cancelDelay = stop;
          await f;
          cancelDelay = null;
        } else {
          await c.delay(150);
        }
      }
    }());
    try {
      return await done.future;
    } finally {
      cancelDelay?.call();
    }
  }

  /// Fetches `<feedUrl>/<game.key>.json.gz` and returns validated [ServerRecord] rows, or null on failure/stale.
  /// Serves cached rows without an HTTP request while within [freshTtl], unless [forceRefresh] is true.
  Future<List<ServerRecord>?> fetch(
    String feedUrl,
    GameDef d, {
    bool forceRefresh = false,
    bool Function()? cancelled,
  }) async {
    final startMs = env.clock.nowMs();
    void logFeed({required String status, int bytes = 0, bool cached = false, int rows = 0, String err = ''}) {
      if (!DebugLog.enabled) return;
      final ms = env.clock.nowMs() - startMs;
      final errPart = err.isEmpty ? '' : ' err=$err';
      DebugLog.log(
        'feed',
        'fetch game=${d.key} status=$status bytes=$bytes cached=$cached rows=$rows ms=$ms$errPart',
      );
    }

    if (cancelled?.call() ?? false) {
      lastStop = 'cancelled';
      return null;
    }
    final url = feedGameUrl(feedUrl, d.key, allowLocal: allowLocal);
    if (url == null) {
      lastStop = 'invalid feed URL';
      logFeed(status: 'invalid', err: lastStop);
      return null;
    }
    if (_isUnsignedOfficial(url)) {
      lastStop = 'feed credentials not configured';
      logFeed(status: 'unsigned', err: lastStop);
      return null;
    }
    final cacheKey = '$url|${d.key}';
    final cached = _cache[cacheKey];
    final beforeNow = wallNow().toUtc();
    final beforeSnapNow = _snapNow(beforeNow, url);
    final beforeNowMs = beforeNow.millisecondsSinceEpoch;
    if (!forceRefresh && cached != null && freshTtl > Duration.zero) {
      final sinceFetch = beforeNow.difference(cached.fetchedAt);
      final snapAge = beforeSnapNow.difference(cached.updated);
      if (sinceFetch >= Duration.zero &&
          sinceFetch < freshTtl &&
          snapAge <= maxAge &&
          snapAge >= const Duration(hours: -1)) {
        _cache.remove(cacheKey);
        _cache[cacheKey] = cached;
        lastStop = '';
        logFeed(status: 'fresh', cached: true, rows: cached.rows.length);
        return [for (final r in cached.rows) r.game == d.name ? r : r.copyWith(game: d.name)];
      }
    }
    final host = _hostKey(url);
    if (_isHostBackedOff(host, beforeNowMs)) {
      // a browser keeps showing the rows it has while the host rests
      if (transportUnpacks && cached != null) {
        final age = beforeSnapNow.difference(cached.updated);
        if (age <= maxAge && age >= const Duration(hours: -1)) {
          lastStop = '';
          logFeed(status: 'backoff_cache', cached: true, rows: cached.rows.length);
          return [for (final r in cached.rows) r.game == d.name ? r : r.copyWith(game: d.name)];
        }
      }
      lastStop = 'feed temporarily unavailable';
      logFeed(status: 'backoff', err: lastStop);
      return null;
    }
    if (_isStaleCoolingDown(url, beforeNowMs)) {
      lastStop = 'feed snapshot is stale';
      logFeed(status: 'stale_cooldown', err: lastStop);
      return null;
    }
    final headers = <String, String>{
      if (!transportUnpacks) 'accept-encoding': 'gzip',
      if (cached != null && cached.etag.isNotEmpty) 'if-none-match': cached.etag,
    };
    final request = ++_requests;
    final HttpAnswer? ans;
    final bool wasCancelled;
    try {
      (ans, wasCancelled) = await _getWithAuth(
        url,
        maxBytes: transportUnpacks ? maxDecompressedBytes : maxCompressedBytes,
        timeoutMs: timeoutMs,
        baseHeaders: headers,
        cancelled: cancelled,
      );
    } on Object catch (e) {
      if (cancelled?.call() ?? false) {
        lastStop = 'cancelled';
        return null;
      }
      _recordHostBackoff(host, wallNow().toUtc().millisecondsSinceEpoch, noAnswer: true);
      lastStop = 'no answer';
      logFeed(status: 'err', err: '$e');
      return null;
    }
    if (wasCancelled || (cancelled?.call() ?? false)) {
      lastStop = 'cancelled';
      return null;
    }
    final now = wallNow().toUtc();
    final snapNow = _snapNow(now, url);
    final nowMs = now.millisecondsSinceEpoch;
    if (ans == null) {
      _recordHostBackoff(host, nowMs, noAnswer: true);
      lastStop = 'no answer';
      logFeed(status: 'no_answer', err: lastStop);
      return null;
    }
    if (ans.status == 304) {
      _clearHostBackoff(host);
      if (cached != null) {
        final age = snapNow.difference(cached.updated);
        if (age <= maxAge && age >= const Duration(hours: -1)) {
          _clearStaleCooldown(url);
          final nextTag = (ans.headers['etag'] ?? '').trim();
          if (_keeps(cacheKey, request)) {
            _cache.remove(cacheKey);
            _cache[cacheKey] = _CachedFeed(nextTag.isNotEmpty ? nextTag : cached.etag, cached.updated, now, cached.rows);
          }
          lastStop = '';
          logFeed(status: '304', cached: true, rows: cached.rows.length);
          return [for (final r in cached.rows) r.game == d.name ? r : r.copyWith(game: d.name)];
        }
        if (_keeps(cacheKey, request)) {
          _cache.remove(cacheKey);
          _recordStaleCooldown(url, nowMs);
        }
        lastStop = 'feed snapshot is stale';
        logFeed(status: '304', err: lastStop);
        return null;
      }
      lastStop = 'unexpected 304';
      logFeed(status: '304', err: lastStop);
      return null;
    }
    if (ans.status == 403 && _isSignedOfficial(url)) {
      _recordHostBackoff(host, nowMs, duration: staticFeedAuthBackoff);
      lastStop = 'HTTP 403';
      logFeed(status: '403', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 404) {
      lastStop = 'not found (404)';
      logFeed(status: '404', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 429 || ans.status >= 500) {
      _recordHostBackoff(host, nowMs, retryAfter: ans.headers['retry-after']);
      lastStop = 'HTTP ${ans.status}';
      logFeed(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status < 200 || ans.status > 299) {
      lastStop = 'HTTP ${ans.status}';
      logFeed(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    _clearHostBackoff(host);
    final body = ans.body;
    final isGzip = _looksGzip(body);
    if (body.isEmpty || body.length > (isGzip ? maxCompressedBytes : maxDecompressedBytes)) {
      lastStop = 'empty or oversized feed';
      logFeed(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    if (!isGzip && body[0] != 0x7b) {
      lastStop = 'unsupported feed encoding';
      logFeed(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    final isolateThreshold = isGzip ? staticFeedGzipIsolateThresholdBytes : staticFeedIsolateThresholdBytes;
    final (snap, stop) = useIsolate && !transportUnpacks && body.length > isolateThreshold
        ? await _unpackAndDecodeFeedAway(
            body,
            isGzip: isGzip,
            maxDecompressedBytes: maxDecompressedBytes,
            gameKey: d.key,
            gameName: d.name,
            gameFamily: d.family,
            gameOnlineSource: d.onlineSource,
            gameSteamApp: d.steamApp,
            gameModes: d.modes,
            now: snapNow,
            maxAge: maxAge,
            maxRows: maxRows,
          )
        : await _unpackAndDecodeFeedAsync(
            body,
            isGzip: isGzip,
            maxDecompressedBytes: maxDecompressedBytes,
            gameKey: d.key,
            gameName: d.name,
            gameFamily: d.family,
            gameOnlineSource: d.onlineSource,
            gameSteamApp: d.steamApp,
            gameModes: d.modes,
            now: snapNow,
            maxAge: maxAge,
            maxRows: maxRows,
            cancelled: cancelled,
          );
    if (cancelled?.call() ?? false) {
      lastStop = 'cancelled';
      return null;
    }
    if (snap == null) {
      lastStop = stop;
      logFeed(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    if (snap.stale) {
      if (request > _clearedAt) _recordStaleCooldown(url, nowMs);
      lastStop = 'feed snapshot is stale';
      logFeed(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    _clearStaleCooldown(url);
    final etag = (ans.headers['etag'] ?? '').trim();
    if (_keeps(cacheKey, request)) {
      _cache.remove(cacheKey);
      while (_cache.length >= _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[cacheKey] = _CachedFeed(etag, snap.updated, now, snap.rows);
    }
    lastStop = '';
    logFeed(status: '${ans.status}', bytes: body.length, cached: false, rows: snap.rows.length);
    return List.of(snap.rows);
  }

  /// Fetches `<feedUrl>/banlist.tsv.gz` with ETag/304 caching and bounded gunzip, returning raw BanList v2 or v3 TSV text or null.
  Future<String?> fetchBanList(String feedUrl) async {
    final startMs = env.clock.nowMs();
    void logBan({required String status, int bytes = 0, bool cached = false, String err = ''}) {
      if (!DebugLog.enabled) return;
      final errPart = err.isEmpty ? '' : ' err=$err';
      DebugLog.log('feed', 'banlist status=$status bytes=$bytes cached=$cached ms=${env.clock.nowMs() - startMs}$errPart');
    }

    final url = feedBanListUrl(feedUrl, allowLocal: allowLocal);
    if (url == null) {
      lastStop = 'invalid feed URL';
      logBan(status: 'invalid', err: lastStop);
      return null;
    }
    if (_isUnsignedOfficial(url)) {
      lastStop = 'feed credentials not configured';
      logBan(status: 'unsigned', err: lastStop);
      return null;
    }
    final host = _hostKey(url);
    if (_isHostBackedOff(host, wallNow().toUtc().millisecondsSinceEpoch)) {
      lastStop = 'feed temporarily unavailable';
      logBan(status: 'backoff', err: lastStop);
      return null;
    }
    final cached = _banCache[url];
    final headers = <String, String>{
      if (!transportUnpacks) 'accept-encoding': 'gzip',
      if (cached != null && cached.etag.isNotEmpty) 'if-none-match': cached.etag,
    };
    final request = ++_requests;
    final HttpAnswer? ans;
    try {
      (ans, _) = await _getWithAuth(
        url,
        maxBytes: transportUnpacks ? staticFeedBanListMaxDecompressedBytes : staticFeedBanListMaxCompressedBytes,
        timeoutMs: timeoutMs,
        baseHeaders: headers,
      );
    } on Object catch (e) {
      // in a browser the ban list never stops the game lists of the same host
      if (!transportUnpacks) _recordHostBackoff(host, wallNow().toUtc().millisecondsSinceEpoch);
      lastStop = 'no answer';
      logBan(status: 'err', err: '$e');
      return null;
    }
    final nowMs = wallNow().toUtc().millisecondsSinceEpoch;
    if (ans == null) {
      if (!transportUnpacks) _recordHostBackoff(host, nowMs);
      lastStop = 'no answer';
      logBan(status: 'no_answer', err: lastStop);
      return null;
    }
    if (ans.status == 304) {
      _clearHostBackoff(host);
      if (cached != null) {
        final nextTag = (ans.headers['etag'] ?? '').trim();
        if (nextTag.isNotEmpty && nextTag != cached.etag && _keeps(url, request)) {
          _banCache[url] = _CachedBanList(nextTag, cached.text);
        }
        lastStop = '';
        logBan(status: '304', cached: true);
        return cached.text;
      }
      lastStop = 'unexpected 304';
      logBan(status: '304', err: lastStop);
      return null;
    }
    if (ans.status == 403 && _isSignedOfficial(url)) {
      _recordHostBackoff(host, nowMs, duration: staticFeedAuthBackoff);
      lastStop = 'HTTP 403';
      logBan(status: '403', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 404) {
      lastStop = 'not found (404)';
      logBan(status: '404', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 429 || ans.status >= 500) {
      _recordHostBackoff(host, nowMs, retryAfter: ans.headers['retry-after']);
      lastStop = 'HTTP ${ans.status}';
      logBan(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status < 200 || ans.status > 299) {
      lastStop = 'HTTP ${ans.status}';
      logBan(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    _clearHostBackoff(host);
    final body = ans.body;
    final isGzip = _looksGzip(body);
    if (body.isEmpty || body.length > (isGzip ? staticFeedBanListMaxCompressedBytes : staticFeedBanListMaxDecompressedBytes)) {
      lastStop = 'empty or oversized banlist';
      logBan(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    final Uint8List rawBytes;
    if (isGzip) {
      final unpacked = boundedGunzip(body, maxBytes: staticFeedBanListMaxDecompressedBytes);
      if (unpacked == null) {
        lastStop = 'invalid or oversized gzip payload';
        logBan(status: '${ans.status}', bytes: body.length, err: lastStop);
        return null;
      }
      rawBytes = unpacked;
    } else {
      rawBytes = body;
    }
    var text = utf8.decode(rawBytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }
    final nl = text.indexOf('\n');
    final firstLine = (nl < 0 ? text : text.substring(0, nl)).trimRight();
    if (firstLine != banListVersion && firstLine != banListV3Version) {
      lastStop = 'invalid banlist header';
      logBan(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    final etag = (ans.headers['etag'] ?? '').trim();
    if (_keeps(url, request)) {
      if (_banCache.length >= _maxBanCacheEntries && !_banCache.containsKey(url)) {
        _banCache.remove(_banCache.keys.first);
      }
      _banCache[url] = _CachedBanList(etag, text);
    }
    lastStop = '';
    logBan(status: '${ans.status}', bytes: body.length, cached: false);
    return text;
  }

  /// Fetches `<feedUrl>/index.json.gz` with ETag/304 caching and bounded gunzip, returning valid lowercase game keys or null.
  /// When [includeWebGames] is true (Web Lite), merges optional `web_games` entries alongside `games`.
  Future<Set<String>?> fetchIndex(
    String feedUrl, {
    bool forceRefresh = false,
    bool includeWebGames = false,
  }) async {
    final startMs = env.clock.nowMs();
    void logIdx({required String status, int bytes = 0, bool cached = false, int games = 0, String err = ''}) {
      if (!DebugLog.enabled) return;
      final errPart = err.isEmpty ? '' : ' err=$err';
      DebugLog.log('feed', 'index status=$status bytes=$bytes cached=$cached games=$games ms=${env.clock.nowMs() - startMs}$errPart');
    }

    final url = feedIndexUrl(feedUrl, allowLocal: allowLocal);
    if (url == null) {
      lastStop = 'invalid feed URL';
      logIdx(status: 'invalid', err: lastStop);
      return null;
    }
    if (_isUnsignedOfficial(url)) {
      lastStop = 'feed credentials not configured';
      logIdx(status: 'unsigned', err: lastStop);
      return null;
    }
    final cached = _indexCache[url];
    final beforeNow = wallNow().toUtc();
    final beforeNowMs = beforeNow.millisecondsSinceEpoch;
    if (!forceRefresh && cached != null && staticFeedIndexFreshTtl > Duration.zero) {
      final sinceFetch = beforeNow.difference(cached.fetchedAt);
      if (sinceFetch >= Duration.zero && sinceFetch < staticFeedIndexFreshTtl) {
        _indexCache.remove(url);
        _indexCache[url] = cached;
        lastStop = '';
        final out = cached.keys(includeWebGames: includeWebGames);
        logIdx(status: 'fresh', cached: true, games: out.length);
        return out;
      }
    }
    final host = _hostKey(url);
    if (_isHostBackedOff(host, beforeNowMs)) {
      if (transportUnpacks && cached != null) {
        lastStop = '';
        final out = cached.keys(includeWebGames: includeWebGames);
        logIdx(status: 'backoff_cache', cached: true, games: out.length);
        return out;
      }
      lastStop = 'feed temporarily unavailable';
      logIdx(status: 'backoff', err: lastStop);
      return null;
    }
    final headers = <String, String>{
      if (!transportUnpacks) 'accept-encoding': 'gzip',
      if (cached != null && cached.etag.isNotEmpty) 'if-none-match': cached.etag,
    };
    final request = ++_requests;
    final HttpAnswer? ans;
    try {
      (ans, _) = await _getWithAuth(
        url,
        maxBytes: transportUnpacks ? staticFeedIndexMaxDecompressedBytes : staticFeedIndexMaxCompressedBytes,
        timeoutMs: timeoutMs,
        baseHeaders: headers,
      );
    } on Object catch (e) {
      // In a browser a failed index check never blocks game feeds on the same host.
      if (!transportUnpacks) _recordHostBackoff(host, wallNow().toUtc().millisecondsSinceEpoch);
      lastStop = 'no answer';
      logIdx(status: 'err', err: '$e');
      return null;
    }
    final now = wallNow().toUtc();
    final nowMs = now.millisecondsSinceEpoch;
    if (ans == null) {
      if (!transportUnpacks) _recordHostBackoff(host, nowMs);
      lastStop = 'no answer';
      logIdx(status: 'no_answer', err: lastStop);
      return null;
    }
    if (ans.status == 304) {
      _clearHostBackoff(host);
      if (cached != null) {
        final nextTag = (ans.headers['etag'] ?? '').trim();
        if (_keeps(url, request)) {
          _indexCache.remove(url);
          _indexCache[url] = _CachedIndex(
            nextTag.isNotEmpty ? nextTag : cached.etag,
            now,
            cached.games,
            cached.webGames,
          );
        }
        lastStop = '';
        final out = cached.keys(includeWebGames: includeWebGames);
        logIdx(status: '304', cached: true, games: out.length);
        return out;
      }
      lastStop = 'unexpected 304';
      logIdx(status: '304', err: lastStop);
      return null;
    }
    if (ans.status == 403 && _isSignedOfficial(url)) {
      _recordHostBackoff(host, nowMs, duration: staticFeedAuthBackoff);
      lastStop = 'HTTP 403';
      logIdx(status: '403', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 404) {
      lastStop = 'not found (404)';
      logIdx(status: '404', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status == 429 || ans.status >= 500) {
      _recordHostBackoff(host, nowMs, retryAfter: ans.headers['retry-after']);
      lastStop = 'HTTP ${ans.status}';
      logIdx(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    if (ans.status < 200 || ans.status > 299) {
      lastStop = 'HTTP ${ans.status}';
      logIdx(status: '${ans.status}', bytes: ans.body.length, err: lastStop);
      return null;
    }
    _clearHostBackoff(host);
    final body = ans.body;
    final isGzip = _looksGzip(body);
    if (body.isEmpty || body.length > (isGzip ? staticFeedIndexMaxCompressedBytes : staticFeedIndexMaxDecompressedBytes)) {
      lastStop = 'empty or oversized index';
      logIdx(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    final Uint8List rawBytes;
    if (isGzip) {
      final unpacked = boundedGunzip(body, maxBytes: staticFeedIndexMaxDecompressedBytes);
      if (unpacked == null) {
        lastStop = 'invalid or oversized gzip payload';
        logIdx(status: '${ans.status}', bytes: body.length, err: lastStop);
        return null;
      }
      rawBytes = unpacked;
    } else {
      if (body[0] != 0x7b) {
        lastStop = 'unsupported index encoding';
        logIdx(status: '${ans.status}', bytes: body.length, err: lastStop);
        return null;
      }
      rawBytes = body;
    }
    final doc = boundedJsonBytes(rawBytes, maxBytes: staticFeedIndexMaxDecompressedBytes, maxDepth: 12);
    if (doc is! Map || doc['v'] != staticFeedSchemaVersion || doc['games'] is! Map) {
      lastStop = 'invalid index JSON';
      logIdx(status: '${ans.status}', bytes: body.length, err: lastStop);
      return null;
    }
    Set<String> extractKeys(Object? rawMap) {
      final out = <String>{};
      if (rawMap is! Map) return out;
      for (final entry in rawMap.entries) {
        final k = entry.key;
        if (k is! String || entry.value is! Map) continue;
        final key = k.trim().toLowerCase();
        if (key.isEmpty || key.contains('..') || !_gameKeyRx.hasMatch(key)) continue;
        out.add(key);
      }
      return out;
    }
    final games = extractKeys(doc['games']);
    final webGames = extractKeys(doc['web_games']);
    final entry = _CachedIndex((ans.headers['etag'] ?? '').trim(), now, games, webGames);
    if (_keeps(url, request)) {
      _indexCache.remove(url);
      while (_indexCache.length >= _maxIndexCacheEntries) {
        _indexCache.remove(_indexCache.keys.first);
      }
      _indexCache[url] = entry;
    }
    lastStop = '';
    final out = entry.keys(includeWebGames: includeWebGames);
    logIdx(status: '${ans.status}', bytes: body.length, cached: false, games: out.length);
    return out;
  }
}
