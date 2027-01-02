/// Rows of the server lists (05-server-lists L1 to L15): slots, ping, plain name, filters, players text, Game column, sorting.
library;

import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../catalog/rules.dart';
import '../common/text.dart';
import '../geo/offline_geoip.dart';
import '../join/join_templates.dart';
import '../masters/https_masters.dart'
    show
        formatWardogsRegion,
        isRegionBadgeCode,
        regionBadgeLabelOf,
        wardogsJoinCodeOf,
        wardogsModifiersFromMode,
        wardogsRegionFlagCode,
        wardogsRegionKeyOf,
        wardogsTierOf;
import '../query/goldsrc.dart' show stripRehldsWonVersion, stripStdioVersion;
import '../query/hll.dart';
import '../query/l4d2.dart';
import '../query/q2.dart' show cleanQ2Version;
import '../query/q3.dart';
import '../query/record.dart';
import '../query/rehldswon.dart';

final RegExp _slotsRx = RegExp(r'^\s*(-?\d+)(?:\s*\((\d+)\))?\s*/\s*(\d+)');
final RegExp _doom3MapPrefixRx = RegExp(r'^(?:maps/)?game/mp/', caseSensitive: false);
final RegExp _openRaHexHashRx = RegExp(r'^(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{40})$');

/// The players text as [playersText] writes it ("12 / 16", "10 (12) / 16"; at most 9 digits a number): the three numbers
/// (-1 for no total), else null and [_slotsRx] decides. Same numbers as the pattern, without its cost per row (05 L0).
(int, int, int)? _fastSlots(String s) {
  var i = 0;
  int number() {
    final start = i;
    var v = 0;
    while (i < s.length && i - start < 10) {
      final d = s.codeUnitAt(i) - 0x30;
      if (d < 0 || d > 9) break;
      v = v * 10 + d;
      i++;
    }
    return i == start || i - start > 9 ? -1 : v;
  }

  bool lit(String t) {
    if (!s.startsWith(t, i)) return false;
    i += t.length;
    return true;
  }

  final a = number();
  if (a < 0) return null;
  var b = -1;
  if (lit(' (')) {
    b = number();
    if (b < 0 || !lit(')')) return null;
  }
  if (!lit(' / ')) return null;
  final c = number();
  if (c < 0 || i < s.length && s.codeUnitAt(i) >= 0x30 && s.codeUnitAt(i) <= 0x39) return null;
  return (a, b, c);
}

/// One row of a list as the window holds it.
class ServerRow {
  ServerRow({
    required this.name,
    required this.game,
    this.players = '',
    this.map = '',
    this.latency = '',
    this.online = true,
    this.pending = false,
    this.host = '',
    this.port = 0,
    this.title = '',
    this.locked = false,
    this.mode = '',
    this.region = '',
    this.queue = 0,
    this.qport = 0,
    this.version = '',
    this.folder = '',
    this.proto = 0,
    this.invite = '',
    this.joinCode = '',
    this.no = 0,
    this.botsByServer = false,
    this.bots = 0,
    this.playerNames = const [],
    this.rehldsWon,
    this.countryCode = '',
    this.countryName = '',
    this.geoRegion = '',
    this.antiCheat = '',
    this.addons = '',
    this.limits = '',
    int? pingValue,
    int? slotsCur,
    int? slotsMax,
    int? humansValue,
  }) : _pingValue = pingValue,
       _slotsCur = slotsCur,
       _slotsMax = slotsMax,
       _humansValue = humansValue;

  /// Optional offline GeoIP resolver hooked by the app once the local RGEO database is loaded.
  static GeoLocation? Function(String ip)? _geoLookup;
  static int _geoLookupGen = 0;

  /// Registers or clears the global offline GeoIP lookup callback for rows without explicit geo fields.
  static void setGeoLookup(GeoLocation? Function(String ip)? lookup) {
    _geoLookup = lookup;
    _geoLookupGen++;
  }

  /// Monotonic generation bumped whenever [setGeoLookup] changes.
  static int get geoLookupGeneration => _geoLookupGen;

  final String name, game, players, map, latency;
  final bool online;

  /// True while listed during an active scan before a live probe answer arrived.
  final bool pending;
  final String host;
  final int port;
  final String title;
  final bool locked;
  final String mode;
  final String region;
  final int queue;
  final int qport;
  final String version, folder;
  final int proto;
  final String invite;
  final String joinCode;

  /// Arrival order (ties keep it).
  final int no;

  /// The bot count in [players] is the server's own ([botsCertain]): humans are the first number.
  final bool botsByServer;

  /// Number of bots reported on this server (0 when unknown/none).
  final int bots;

  /// Known connected player names (stripped of colour codes) for player/buddy filtering.
  final List<String> playerNames;

  /// reHLDSWON metadata from `A2S_RULES` / legacy `rules` when available.
  final RehldsWonInfo? rehldsWon;

  /// Optional explicit offline GeoIP & server metadata fields (empty when unresolved).
  final String countryCode;
  final String countryName;
  final String geoRegion;
  final String antiCheat;
  final String addons;
  final String limits;

  int _geoGen = -1;
  GeoLocation? _geoResolved;
  String? _countryFold;

  GeoLocation? _resolveGeo() {
    if (_geoGen != _geoLookupGen) {
      _geoGen = _geoLookupGen;
      _geoResolved = host.isEmpty ? null : _geoLookup?.call(host);
      _countryFold = null;
    }
    return _geoResolved;
  }

  /// Country flag or region badge code (ISO-3166-1 alpha-2, `REG:<code>` for WARDOGS, or resolved via offline GeoIP).
  String get effectiveCountryCode {
    if (countryCode.isNotEmpty) return countryCode;
    if (isWardogsRow && wardogsRegionKey.isNotEmpty) {
      return wardogsRegionFlagCode(wardogsRegionKey);
    }
    return _resolveGeo()?.countryCode ?? '';
  }

  /// Human-readable country name (explicit, WARDOGS region label, or resolved via offline GeoIP).
  String get effectiveCountryName {
    if (countryName.isNotEmpty) return countryName;
    if (isWardogsRow && effectiveWardogsRegion.isNotEmpty) {
      return effectiveWardogsRegion;
    }
    return _resolveGeo()?.countryName ?? '';
  }

  /// Geographic region label (e.g. `EU`, `North America`), explicit or resolved via offline GeoIP.
  String get effectiveGeoRegion => geoRegion.isNotEmpty ? geoRegion : (_resolveGeo()?.regionLabel ?? '');

  /// Normalized region bucket key (`eu`, `north_america`, ...), explicit or resolved via offline GeoIP.
  String get effectiveGeoRegionKey => geoRegion.isNotEmpty ? geoRegionKeyOf(geoRegion) : (_resolveGeo()?.regionKey ?? '');

  /// European sub-region label (e.g. `EU Central`) when applicable, explicit or resolved via offline GeoIP / ISO country code.
  String get effectiveGeoSubRegion {
    final explicit = euSubRegionLabelOf(geoRegion);
    if (explicit.isNotEmpty) return explicit;
    final resolved = _resolveGeo()?.subRegionLabel ?? '';
    if (resolved.isNotEmpty) return resolved;
    if (countryCode.length == 2) {
      return OfflineGeoIp.byCountryCode(countryCode)?.subRegionLabel ?? '';
    }
    return '';
  }

  /// Normalized European sub-region key (`eu_west`, `eu_central`, `eu_east`, `eu_north`, `eu_south`), or `''`.
  String get effectiveGeoSubRegionKey {
    final explicit = euSubRegionKeyOf(geoRegion);
    if (explicit.isNotEmpty) return explicit;
    final resolved = _resolveGeo()?.subRegionKey ?? '';
    if (resolved.isNotEmpty) return resolved;
    if (countryCode.length == 2) {
      return OfflineGeoIp.byCountryCode(countryCode)?.subRegionKey ?? '';
    }
    return '';
  }

  /// True when this row represents a WARDOGS server.
  bool get isWardogsRow =>
      gameLower == 'wardogs' || invite.contains('wardogs.game') || invite.contains('wardogserverlist.com');

  /// True when this row represents a Left 4 Dead 1 server.
  bool get isL4d1Row => isL4d1Server(game: game, folder: folder);

  /// True when this row represents a Left 4 Dead 2 server.
  bool get isL4d2Row => isL4d2Server(game: game, folder: folder);

  /// True when this row represents a Hell Let Loose server.
  bool get isHllRow => isHllServer(game, gamedir: folder);

  /// True when this row represents an OpenRA or OpenHV server.
  bool get isOpenRaRow => gameLower.startsWith('openra') || gameLower == 'openhv';

  /// True when this row represents a Doom 3 server.
  bool get isDoom3Row => gameLower == 'doom 3' || gameLower == 'doom3';

  /// True when this row represents a Project Zomboid server.
  bool get isProjectZomboidRow => isProjectZomboidServer(game: game, folder: folder);

  /// True when this row represents a Valheim server.
  bool get isValheimRow => isValheimServer(game: game, folder: folder);

  /// True when this row represents a Quake 2 server.
  bool get isQuake2Row => gameLower == 'quake 2' || gameLower == 'quake2';

  /// Formatted WARDOGS region label (`EU Central`, `NA East`, ...) or empty.
  String get effectiveWardogsRegion {
    if (region.isNotEmpty) return formatWardogsRegion(region);
    if (isWardogsRow && wardogsRegionKey.isNotEmpty) return formatWardogsRegion(wardogsRegionKey);
    return '';
  }

  /// Display players text with leading queue count when `queue > 0` (`(+7) 100 / 100`).
  String get playersWithQueue => playersWithQueueText(players, queue);

  /// Returns a copy of this row with updated optional GeoIP or metadata fields.
  ServerRow copyWithMeta({
    String? countryCode,
    String? countryName,
    String? geoRegion,
    String? antiCheat,
    String? addons,
    String? limits,
  }) => ServerRow(
    name: name,
    game: game,
    players: players,
    map: map,
    latency: latency,
    online: online,
    pending: pending,
    host: host,
    port: port,
    title: title,
    locked: locked,
    mode: mode,
    region: region,
    queue: queue,
    qport: qport,
    version: version,
    folder: folder,
    proto: proto,
    invite: invite,
    joinCode: joinCode,
    no: no,
    botsByServer: botsByServer,
    bots: bots,
    playerNames: playerNames,
    rehldsWon: rehldsWon,
    countryCode: countryCode ?? this.countryCode,
    countryName: countryName ?? this.countryName,
    geoRegion: geoRegion ?? this.geoRegion,
    antiCheat: antiCheat ?? this.antiCheat,
    addons: addons ?? this.addons,
    limits: limits ?? this.limits,
    pingValue: _pingValue,
    slotsCur: _slotsCur,
    slotsMax: _slotsMax,
    humansValue: _humansValue,
  );

  final int? _pingValue;
  final int? _slotsCur;
  final int? _slotsMax;
  final int? _humansValue;

  (int, int) _computeSlots() {
    final f = _fastSlots(players);
    if (f != null) return (f.$2 >= 0 ? f.$2 : f.$1, f.$3);
    final m = _slotsRx.firstMatch(players);
    if (m == null) return (0, 0);
    return (tryInt(m.group(2) ?? m.group(1)) ?? 0, tryInt(m.group(3)) ?? 0);
  }

  int _computeHumans() {
    final f = _fastSlots(players);
    if (f != null) {
      if (botsByServer) return f.$1;
      if (f.$2 >= 0 && f.$1 > 0) return f.$1;
      return slots.$1;
    }
    final m = _slotsRx.firstMatch(players);
    if (m == null) return botsByServer ? 0 : slots.$1;
    final first = tryInt(m.group(1)) ?? 0;
    if (botsByServer) return first;
    if (m.group(2) != null && first > 0) return first;
    return slots.$1;
  }

  /// "humans (total) / slots": current = total when given.
  late final (int, int) slots = _slotsCur != null && _slotsMax != null ? (_slotsCur, _slotsMax) : _computeSlots();

  /// Humans: the first number when the server reports its bots or mixes humans and bots, else the current count of [slots].
  late final int humans = _humansValue ?? _computeHumans();

  /// True when this row has a known player count (excludes unqueried `?`, empty/unparsable, and `0 / 0` placeholder rows).
  bool get playersKnown {
    if (players == '?') return false;
    if (players.isEmpty) return _humansValue != null;
    if (_humansValue == null && _fastSlots(players) == null && _slotsRx.firstMatch(players) == null) {
      return false;
    }
    final (cur, mx) = slots;
    if (cur == 0 && mx == 0 && humans == 0) return false;
    return true;
  }

  bool get full {
    final (c, mx) = slots;
    if (!online || mx <= 0 || c < mx) return false;
    final b = bots > 0 ? bots : (c > humans ? c - humans : 0);
    if (b > 0 && humans < mx && (c > mx || (humans == 0 && botsByServer))) return false;
    return true;
  }

  late final int ping = _pingValue ?? (tryInt(latency) ?? -1);

  /// Precomputed IPv4+port sort key, made once per row.
  late final int ipSortKey = _computeIpKey(host, port);

  /// The name without codes, made once per row (sorting and the Name filter ask it every pass, 05 L0).
  late final String plain = Q3Text.plain(name);

  /// Cached lowercase strings for filtering without per-row allocations.
  late final String plainLower = plain.toLowerCase();
  late final String searchHaystack = title.isEmpty ? plainLower : '$plainLower ${Q3Text.plain(title).toLowerCase()}';
  late final String mapLower = map.toLowerCase();

  /// User-facing map name (`Dark Carnival 1/5` for L4D2, `No Mercy 1/5` for L4D1, `Lake Balaton (Dawn)` for HLL,
  /// `d3dm3` for Doom 3 `game/mp/d3dm3`, hidden bare SHA-1 hashes for OpenRA, cleaned paths for Project Zomboid,
  /// hidden `<empty>` placeholders, and Workshop-stripped otherwise).
  late final String displayMap = _computeDisplayMap();

  String _computeDisplayMap() {
    if (isOpenRaRow && _openRaHexHashRx.hasMatch(map.trim())) return '';
    final cleaned = displayMapName(game, map, folder: folder, name: name);
    if (isDoom3Row && cleaned.isNotEmpty) {
      final stripped = cleaned.replaceFirst(_doom3MapPrefixRx, '');
      if (stripped.isNotEmpty) return stripped;
    }
    return cleaned;
  }

  /// Lowercase map search text covering both raw map code and user-facing label.
  late final String mapSearchHaystack = _computeMapSearchHaystack();

  String _computeMapSearchHaystack() {
    if (isL4d2Row || isL4d1Row) {
      final info = isL4d2Row ? l4d2MapInfo(map) : l4d1MapInfo(map);
      if (info == null) return mapLower;
      final labelLower = info.label.toLowerCase();
      final titleLower = info.chapterTitle.toLowerCase();
      final extra = info.total > 1
          ? 'chapter ${info.chapter} ch${info.chapter}${info.chapter == info.total ? ' finale' : ''}'
          : '';
      final tail = extra.isEmpty ? '' : ' $extra';
      if (mapLower.contains(titleLower)) return '$mapLower $labelLower$tail';
      return '$mapLower $labelLower $titleLower$tail';
    }
    if (isHllRow) {
      final info = hllMapInfo(map);
      if (info == null) return mapLower;
      final labelLower = info.label.toLowerCase();
      final modeLower = info.mode.toLowerCase();
      return modeLower.isNotEmpty ? '$mapLower $labelLower $modeLower' : '$mapLower $labelLower';
    }
    if (isProjectZomboidRow) {
      final cleanLower = displayMap.toLowerCase();
      if (cleanLower.isNotEmpty && !mapLower.contains(cleanLower)) {
        return '$mapLower $cleanLower';
      }
      return mapLower;
    }
    if (isValheimRow && displayMap.isEmpty) {
      return '';
    }
    return mapLower;
  }

  late final String modeTrimLower = mode.trim().toLowerCase();
  late final String gameLower = game.toLowerCase();
  late final String folderLower = folder.toLowerCase();
  late final String versionLower = version.toLowerCase();
  late final String wardogsTier = wardogsTierOf(version, invite);
  late final String wardogsRegionKey = region.isNotEmpty
      ? wardogsRegionKeyOf(region)
      : (isWardogsRow ? wardogsRegionKeyOf(mode) : '');
  late final String wardogsRegionFold = sortFold(effectiveWardogsRegion);
  late final Set<String> wardogsModifiers = isWardogsRow
      ? Set<String>.unmodifiable(wardogsModifiersFromMode(mode))
      : const <String>{};

  /// Copyable WARDOGS Join Code (empty for non-WARDOGS rows).
  late final String wardogsJoinCode = (isWardogsRow || validWardogsJoinUrl(invite))
      ? wardogsJoinCodeOf(joinCode, invite)
      : '';

  /// Folded WARDOGS Join Code for IP column sorting.
  late final String wardogsJoinCodeFold = sortFold(wardogsJoinCode);

  /// User-facing, copyable address: WARDOGS Join Code, OpenTTD invite code, or `host:port`.
  late final String displayAddress = (host.isEmpty && port == 0 && invite.isNotEmpty)
      ? (wardogsJoinCode.isNotEmpty ? wardogsJoinCode : invite)
      : '$host:$port';

  /// Cached folded sort keys for text columns.
  late final String plainFold = sortFold(plain);
  late final String mapFold = sortFold(displayMap);
  late final String modeFold = sortFold(mode);
  late final String versionFold = sortFold(
    isQuake2Row
        ? cleanQ2Version(stripStdioVersion(stripRehldsWonVersion(version)))
        : stripStdioVersion(stripRehldsWonVersion(version)),
  );
  late final String antiCheatFold = sortFold(antiCheat);
  late final String addonsFold = sortFold(addons);
  late final String limitsFold = sortFold(limits);

  /// Folded sort key for country (follows live GeoIP generation when countryName/Code were not passed explicitly).
  String get countryFold {
    _resolveGeo();
    return _countryFold ??= _computeCountryFold();
  }

  String _computeCountryFold() {
    final cn = effectiveCountryName;
    if (cn.isNotEmpty) return sortFold(cn);
    final cc = effectiveCountryCode;
    return sortFold(isRegionBadgeCode(cc) ? regionBadgeLabelOf(cc) : cc);
  }
}

/// Normalizes a geographic region label or slug (including legacy EU and WARDOGS sub-regions) to a canonical [GeoRegion.key].
String geoRegionKeyOf(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return '';
  final slug = s.replaceAll(RegExp(r'[\s\-/]+'), '_');
  for (final r in GeoRegion.values) {
    if (slug == r.key || s == r.label.toLowerCase()) {
      return r.key;
    }
  }
  if (slug == 'russia' || slug == 'russia_east' || slug == 'ru_east' || slug == 'cis') {
    return GeoRegion.russiaEast.key;
  }
  if (slug.startsWith('na_') || slug == 'na' || slug == 'north_america') return GeoRegion.northAmerica.key;
  if (slug.startsWith('sa_') || slug == 'south_america') return GeoRegion.southAmerica.key;
  if (slug.startsWith('asia')) return GeoRegion.asia.key;
  if (slug == 'eu' || slug == 'europe' || slug.startsWith('eu_')) return GeoRegion.eu.key;
  if (slug == 'south_africa' || slug.startsWith('africa') || slug.startsWith('za_')) return GeoRegion.africa.key;
  if (slug.startsWith('middle_east') || slug == 'me' || slug.startsWith('me_')) return GeoRegion.middleEast.key;
  if (slug.startsWith('oceania') || slug == 'au' || slug == 'nz' || slug == 'oc' || slug.startsWith('oc_')) {
    return GeoRegion.oceania.key;
  }
  return slug;
}

/// Maps a geographic region label or slug (including legacy EU or WARDOGS sub-regions) to a canonical [GeoRegion.label], or `''`.
String geoRegionLabelOf(String raw) {
  final key = geoRegionKeyOf(raw);
  if (key.isEmpty) return '';
  for (final r in GeoRegion.values) {
    if (r.key == key) return r.label;
  }
  return '';
}

/// Normalizes an EU sub-region label or slug (`EU West`, `eu-west`, `eu_west`, ...) to its [EuSubRegion.key], or `''`.
String euSubRegionKeyOf(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return '';
  final slug = s.replaceAll(RegExp(r'[\s\-]+'), '_');
  for (final r in EuSubRegion.values) {
    if (slug == r.key || s == r.label.toLowerCase()) {
      return r.key;
    }
  }
  return '';
}

/// Maps an EU sub-region label or slug to its canonical [EuSubRegion.label], or `''`.
String euSubRegionLabelOf(String raw) {
  final key = euSubRegionKeyOf(raw);
  if (key.isEmpty) return '';
  for (final r in EuSubRegion.values) {
    if (r.key == key) return r.label;
  }
  return '';
}

/// The server reported its bot count itself (A2S of a Steam app, the WON details tail): a certain count, not a ping guess.
bool botsCertain(ServerRecord f) => f.bots > 0 && (f.botsByServer || f.appId > 0);

/// Shared occupancy computation for raw `(players, bots, max)` counts.
/// When [playersExcludeBots] is true (Steam Web API or static feed rows where `players` counts humans only),
/// `humans` is `players` and `total` is `players + bots`.
/// Otherwise (`A2S_INFO` inclusive totals), when `bots > players`, `players` is treated as humans and `total` is
/// `players + bots`, and when `0 < bots < players` or (`bots == players` and [certainBots]), `humans` is
/// `players - bots`.
({int humans, int bots, int total, bool full}) computeOccupancy({
  required int players,
  required int bots,
  required int max,
  bool certainBots = false,
  bool playersExcludeBots = false,
  bool online = true,
}) {
  final p = players < 0 ? 0 : players;
  final bRaw = bots < 0 ? 0 : bots;
  final mx = max < 0 ? 0 : max;
  final int humans;
  final int botCount;
  final int total;
  final bool hasBots;
  if (bRaw > 0 && (playersExcludeBots || bRaw > p)) {
    humans = p;
    botCount = bRaw;
    total = p + bRaw;
    hasBots = true;
  } else if (bRaw > 0 && (bRaw < p || certainBots)) {
    humans = p - bRaw;
    botCount = bRaw;
    total = p;
    hasBots = true;
  } else {
    humans = p;
    botCount = 0;
    total = p;
    hasBots = false;
  }
  final full = online &&
      mx > 0 &&
      total >= mx &&
      !(hasBots && humans < mx && (total > mx || humans == 0));
  return (humans: humans, bots: botCount, total: total, full: full);
}

/// Canonical `(humans, bots, total, full)` occupancy derived from [f], matching [playersText] and [ServerRow].
({int humans, int bots, int total, bool full}) serverOccupancy(
  ServerRecord f, {
  bool online = true,
  bool playersExcludeBots = false,
}) =>
    computeOccupancy(
      players: f.players,
      bots: f.bots,
      max: f.max,
      certainBots: botsCertain(f),
      playersExcludeBots: playersExcludeBots || f.playersExcludeBots,
      online: online,
    );

/// The players text of an answer (L12).
String playersText(ServerRecord f, {bool playersExcludeBots = false}) {
  final o = serverOccupancy(f, playersExcludeBots: playersExcludeBots);
  final mx = f.max < 0 ? 0 : f.max;
  return o.bots > 0 ? '${o.humans} (${o.total}) / $mx' : '${o.humans} / $mx';
}

/// Formats players text with a leading queue prefix when [queue] > 0 (e.g. `(+7) 100 / 100`).
String playersWithQueueText(String players, int queue) => queue > 0 ? '(+$queue) $players' : players;

final RegExp _wsRx = RegExp(r'\s+');
final RegExp _protoEndRx = RegExp(r'\(P(\d{1,3})\)$', caseSensitive: false);
final String _clientFilterPrefixLower = clientFilterPrefix.toLowerCase();

class _CompiledTerms {
  const _CompiledTerms(this.plain, this.pos, this.neg);
  static const _CompiledTerms empty = _CompiledTerms('', <String>[], <String>[]);

  final String plain;
  final List<String> pos;
  final List<String> neg;

  static _CompiledTerms parse(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return empty;
    if (!q.contains('-')) return _CompiledTerms(q, const <String>[], const <String>[]);
    final tokens = q.split(_wsRx);
    var hasExcl = false;
    for (final t in tokens) {
      if (t.length >= 2 && t.startsWith('-')) {
        hasExcl = true;
        break;
      }
    }
    if (!hasExcl) return _CompiledTerms(q, const <String>[], const <String>[]);
    final pos = <String>[];
    final neg = <String>[];
    for (final t in tokens) {
      if (t.length >= 2 && t.startsWith('-')) {
        neg.add(t.substring(1));
      } else if (t.isNotEmpty) {
        pos.add(t);
      }
    }
    return _CompiledTerms('', pos, neg);
  }

  bool matches(String haystack) {
    if (plain.isNotEmpty) return haystack.contains(plain);
    for (var i = 0; i < neg.length; i++) {
      if (haystack.contains(neg[i])) return false;
    }
    for (var i = 0; i < pos.length; i++) {
      if (!haystack.contains(pos[i])) return false;
    }
    return true;
  }
}

/// The filter of a list (L2 to L11), extended with `-exclude` terms, `@player` / `player:` search, `geoRegion`, `geoCountry`, and `noBots`.
class ServerFilter {
  String game = '', name = '', map = '', mod = '', version = '', mode = '', player = '', geoRegion = '', geoCountry = '';
  String wardogsTier = '', wardogsRegion = '';
  int maxLatency = 0;
  int? minPlayers;
  int? maxPlayers;
  bool notFull = false, hasPlayers = false, noPassword = false, noBots = false, hideDead = false, noPingIsDead = false;
  bool wdLimitedGear = false, wdInfantryOnly = false, wdHardcore = false;
  bool l4d2OfficialOnly = false;
  Set<String> valveClusterIps = const <String>{};

  String? _gameSrc;
  String _gameLower = '';

  String? _modSrc;
  List<(String, bool)> _modParts = const <(String, bool)>[];

  String? _wardogsTierSrc;
  String _wardogsTierLower = '';

  String? _wardogsRegionSrc;
  String _wardogsRegionKey = '';

  String? _geoRegionSrc;
  String _geoRegionKey = '';
  String _geoRegionEuSubKey = '';
  String _geoRegionLower = '';
  String _geoRegionWardogsKey = '';
  bool _geoRegionIsBroad = false;

  String? _geoCountrySrc;
  String _geoCountryLower = '';

  String? _playerSrc;
  String _playerLower = '';

  String? _nameSrc;
  int _nameKind = 0; // 0 = empty, 1 = player query, 2 = terms
  String _namePlayerLower = '';
  _CompiledTerms _nameTerms = _CompiledTerms.empty;

  String? _mapSrc;
  _CompiledTerms _mapTerms = _CompiledTerms.empty;

  String? _verSrc;
  String _verLower = '';
  String _verQ2Lower = '';
  bool _verIsClient = false;
  String _verClientToken = '';
  int _verWantProto = 0;

  String? _modeSrc;
  String _modeTrimLower = '';

  bool get narrowing =>
      name.isNotEmpty ||
      map.isNotEmpty ||
      player.isNotEmpty ||
      version.isNotEmpty ||
      mode.isNotEmpty ||
      geoRegion.isNotEmpty ||
      geoCountry.isNotEmpty ||
      maxLatency > 0 ||
      minPlayers != null ||
      maxPlayers != null ||
      notFull ||
      hasPlayers ||
      noPassword ||
      noBots ||
      wdLimitedGear ||
      wdInfantryOnly ||
      wdHardcore ||
      l4d2OfficialOnly;
  bool get active => game.isNotEmpty || mod.isNotEmpty || wardogsTier.isNotEmpty || wardogsRegion.isNotEmpty || narrowing || hideDead;

  void _syncMod() {
    if (_modSrc == mod) return;
    _modSrc = mod;
    final parts = <(String, bool)>[];
    for (final part in mod.split('|')) {
      if (part.isEmpty) continue;
      final p = part.toLowerCase();
      if (p.endsWith('*')) {
        parts.add((p.substring(0, p.length - 1), true));
      } else {
        parts.add((p, false));
      }
    }
    _modParts = parts;
  }

  bool _matchMod(String folderLower) {
    _syncMod();
    for (var i = 0; i < _modParts.length; i++) {
      final (p, prefix) = _modParts[i];
      if (prefix ? folderLower.startsWith(p) : folderLower == p) return true;
    }
    return false;
  }

  static bool _hasPlayerLower(ServerRow r, String q) {
    if (q.isEmpty) return true;
    final names = r.playerNames;
    for (var i = 0; i < names.length; i++) {
      if (names[i].toLowerCase().contains(q)) return true;
    }
    return false;
  }

  void _syncName() {
    if (_nameSrc == name) return;
    _nameSrc = name;
    final nt = name.trim();
    if (nt.isEmpty) {
      _nameKind = 0;
      _namePlayerLower = '';
      _nameTerms = _CompiledTerms.empty;
      return;
    }
    final nl = nt.toLowerCase();
    if (nl.startsWith('player:') && nt.length > 7) {
      _nameKind = 1;
      _namePlayerLower = nt.substring(7).trim().toLowerCase();
    } else if (nt.startsWith('@') && nt.length > 1) {
      _nameKind = 1;
      _namePlayerLower = nt.substring(1).trim().toLowerCase();
    } else {
      _nameKind = 2;
      _nameTerms = _CompiledTerms.parse(name);
    }
  }

  void _syncVersion() {
    if (_verSrc == version) return;
    _verSrc = version;
    final cleaned = stripStdioVersion(stripRehldsWonVersion(version));
    _verLower = cleaned.toLowerCase();
    _verQ2Lower = cleanQ2Version(cleaned).toLowerCase();
    _verIsClient = _verLower.startsWith(_clientFilterPrefixLower);
    if (_verIsClient) {
      _verClientToken = wonClientTokenOfLabel(version.substring(clientFilterPrefix.length));
      _verWantProto = 0;
    } else {
      _verClientToken = '';
      final pm = _protoEndRx.firstMatch(cleaned.trim());
      _verWantProto = pm == null ? 0 : int.tryParse(pm.group(1)!) ?? 0;
    }
  }

  static bool _pendingHasFeedMeta(ServerRow r) =>
      r.map.isNotEmpty || (r.name.isNotEmpty && r.name != '${r.host}:${r.port}');

  bool match(ServerRow r, Catalog c, {bool pending = false}) {
    final isPending = pending || r.pending;
    if (hideDead) {
      if (!r.online) return false;
      if (noPingIsDead && r.ping <= 0 && r.invite.isEmpty && !(isPending && _pendingHasFeedMeta(r))) {
        return false;
      }
    }
    if (noPassword && r.locked) return false;
    if (noBots && !r.isL4d2Row && r.bots > 0) return false;
    if (maxLatency > 0 && !r.isWardogsRow && (r.ping < 0 || r.ping > maxLatency)) return false;
    if (notFull && r.full) return false;
    if (hasPlayers && r.humans <= 0) return false;
    if (minPlayers != null || maxPlayers != null) {
      if (!r.playersKnown) return false;
      final p = r.humans;
      if (minPlayers != null && p < minPlayers!) return false;
      if (maxPlayers != null && p > maxPlayers!) return false;
    }
    if (wdLimitedGear && !r.wardogsModifiers.contains('Limited Gear')) return false;
    if (wdInfantryOnly && !r.wardogsModifiers.contains('Infantry Only')) return false;
    if (wdHardcore && !r.wardogsModifiers.contains('Hardcore')) return false;
    if (l4d2OfficialOnly) {
      final answered = !isPending && r.players.isNotEmpty && r.players != '?';
      final ok = isL4d2OfficialServer(
        name: r.name,
        host: r.host,
        maxPlayers: r.slots.$2,
        answered: answered,
        valveIpClusterCount: valveClusterIps.contains(r.host) ? l4d2ValveClusterMinCount : 0,
      );
      if (!ok) return false;
    }
    if (game.isNotEmpty) {
      if (_gameSrc != game) {
        _gameSrc = game;
        _gameLower = game.toLowerCase();
      }
      if (r.gameLower != _gameLower) return false;
    }
    if (mod.isNotEmpty && !_matchMod(r.folderLower)) return false;
    if (wardogsTier.isNotEmpty) {
      if (_wardogsTierSrc != wardogsTier) {
        _wardogsTierSrc = wardogsTier;
        _wardogsTierLower = wardogsTier.trim().toLowerCase();
      }
      if (_wardogsTierLower.isEmpty || r.wardogsTier != _wardogsTierLower) return false;
    }
    if (wardogsRegion.isNotEmpty) {
      if (_wardogsRegionSrc != wardogsRegion) {
        _wardogsRegionSrc = wardogsRegion;
        _wardogsRegionKey = wardogsRegionKeyOf(wardogsRegion);
      }
      if (_wardogsRegionKey.isEmpty || r.wardogsRegionKey != _wardogsRegionKey) return false;
    }
    if (geoRegion.isNotEmpty) {
      if (_geoRegionSrc != geoRegion) {
        _geoRegionSrc = geoRegion;
        _geoRegionKey = geoRegionKeyOf(geoRegion);
        _geoRegionEuSubKey = euSubRegionKeyOf(geoRegion);
        _geoRegionLower = geoRegion.trim().toLowerCase();
        _geoRegionWardogsKey = wardogsRegionKeyOf(geoRegion);
        _geoRegionIsBroad = _geoRegionLower == 'europe' ||
            GeoRegion.values.any(
              (g) => g.label.toLowerCase() == _geoRegionLower || g.key == _geoRegionLower,
            );
      }
      final bool matchedGeo;
      if (_geoRegionEuSubKey.isNotEmpty) {
        matchedGeo = r.effectiveGeoSubRegionKey == _geoRegionEuSubKey;
      } else {
        final rowGeoKey = r.effectiveGeoRegionKey;
        final rowGeoLower = r.effectiveGeoRegion.trim().toLowerCase();
        matchedGeo =
            (_geoRegionKey.isNotEmpty && rowGeoKey == _geoRegionKey) ||
            (rowGeoLower.isNotEmpty && rowGeoLower == _geoRegionLower);
      }
      final bool matchedWardogs;
      if (matchedGeo || !r.isWardogsRow || r.wardogsRegionKey.isEmpty) {
        matchedWardogs = false;
      } else if (!_geoRegionIsBroad && _geoRegionWardogsKey.isNotEmpty) {
        matchedWardogs = r.wardogsRegionKey == _geoRegionWardogsKey;
      } else {
        matchedWardogs =
            (_geoRegionWardogsKey.isNotEmpty && r.wardogsRegionKey == _geoRegionWardogsKey) ||
            (_geoRegionKey.isNotEmpty && geoRegionKeyOf(r.wardogsRegionKey) == _geoRegionKey) ||
            r.effectiveWardogsRegion.toLowerCase() == _geoRegionLower;
      }
      if (!matchedGeo && !matchedWardogs) return false;
    }
    if (geoCountry.isNotEmpty) {
      if (_geoCountrySrc != geoCountry) {
        _geoCountrySrc = geoCountry;
        _geoCountryLower = geoCountry.trim().toLowerCase();
      }
      if (_geoCountryLower.isNotEmpty) {
        final cn = r.effectiveCountryName.trim().toLowerCase();
        final cc = r.effectiveCountryCode.trim().toLowerCase();
        var matched = cn == _geoCountryLower || (cc.isNotEmpty && cc == _geoCountryLower);
        if (!matched && cn.isEmpty && cc.length == 2) {
          final byCc = OfflineGeoIp.byCountryCode(cc)?.countryName.toLowerCase() ?? '';
          matched = byCc.isNotEmpty && byCc == _geoCountryLower;
        }
        if (!matched) return false;
      }
    }
    if (mode.isNotEmpty) {
      if (_modeSrc != mode) {
        _modeSrc = mode;
        _modeTrimLower = mode.trim().toLowerCase();
      }
      if (r.isWardogsRow) {
        final matched = switch (_modeTrimLower) {
          'standard' => r.wardogsModifiers.isEmpty,
          'limited gear' => r.wardogsModifiers.contains('Limited Gear'),
          'infantry only' => r.wardogsModifiers.contains('Infantry Only'),
          'hardcore' => r.wardogsModifiers.contains('Hardcore'),
          _ => r.modeTrimLower == _modeTrimLower,
        };
        if (!matched) return false;
      } else {
        // 05 L11b: blanks around a mode are no part of it (the list names it trimmed)
        if (r.modeTrimLower != _modeTrimLower) return false;
      }
    }
    if (map.isNotEmpty) {
      if (_mapSrc != map) {
        _mapSrc = map;
        _mapTerms = _CompiledTerms.parse(map);
      }
      if (!_mapTerms.matches(r.mapSearchHaystack)) return false;
    }
    if (player.isNotEmpty) {
      if (_playerSrc != player) {
        _playerSrc = player;
        _playerLower = player.trim().toLowerCase();
      }
      if (!_hasPlayerLower(r, _playerLower)) return false;
    }
    if (name.isNotEmpty) {
      _syncName();
      if (_nameKind == 1) {
        if (!_hasPlayerLower(r, _namePlayerLower)) return false;
      } else if (_nameKind == 2) {
        if (!_nameTerms.matches(r.searchHaystack)) return false;
      }
    }
    if (version.isNotEmpty) {
      _syncVersion();
      if (_verIsClient) {
        if (!serverAcceptsWonClient(token: _verClientToken, rehldsWon: r.rehldsWon, proto: r.proto, folder: r.folder)) return false;
      } else {
        final isQ2 = r.isQuake2Row;
        final ov = normalizeFilterVersion(r.version, c, game: isQ2 ? 'Quake 2' : '');
        final want = isQ2 ? _verQ2Lower : _verLower;
        final matched = identical(ov, r.version) ? r.versionLower == want : ov.toLowerCase() == want;
        if (!matched && !(_verWantProto > 0 && (r.rehldsWon?.protocols.contains(_verWantProto) ?? false))) {
          return false;
        }
      }
    }
    return true;
  }
}

final RegExp _dummyVerProtoTailRx = RegExp(r'\s*\(P\d{1,9}\)$');
final RegExp _bareProtoOnlyRx = RegExp(r'^P\d{1,9}$');
final RegExp _valheimKwGRx = RegExp(r'(?:^|,)g=([0-9]+\.[0-9]+(?:\.[0-9A-Za-z._-]+)?)');
final RegExp _valheimKwGameVerRx = RegExp(
  r'(?:^|,)\s*"?gameversion"?\s*=\s*"?([0-9]+\.[0-9]+(?:\.[0-9A-Za-z._-]+)?)"?',
  caseSensitive: false,
);
final RegExp _valheimKwBareRx = RegExp(r'^([0-9]+\.[0-9]+\.[0-9]+)(?:[@-]|$)');
final RegExp _pzKwVerRx = RegExp(r'(?:^|;)VERSION:([^;,\s]+)', caseSensitive: false);
final RegExp _ns2KwBuildRx = RegExp(r'^(\d{2,5})\|');
final RegExp _arkNameVerRx = RegExp(r'\(v(\d{3,4}\.\d{1,3}(?:\.\d{1,3})?)\)', caseSensitive: false);
final RegExp _synergyDescVerRx = RegExp(r'^synergy\s+v?(\d+(?:\.\d+)+(?:[.-][0-9A-Za-z]+)*)$', caseSensitive: false);

String _steamDummyGameKey(String gameKey, String game, int appId) {
  String canonical(String raw) => switch (raw.trim().toLowerCase()) {
    'valheim' => 'valheim',
    'projectzomboid' || 'project zomboid' => 'projectzomboid',
    'natselection2' || 'natural selection 2' => 'natselection2',
    'ark_evolved' || 'ark: survival evolved' => 'ark_evolved',
    'unturned' => 'unturned',
    'barotrauma' => 'barotrauma',
    'synergy' => 'synergy',
    'dinodday' || 'dino d-day' => 'dinodday',
    'vrising' || 'v rising' => 'vrising',
    'hellletloose' || 'hell let loose' => 'hellletloose',
    '7daystodie' || '7 days to die' => '7daystodie',
    _ => '',
  };
  final k = gameKey.trim();
  if (k.isNotEmpty) return canonical(k);
  final g = game.trim();
  if (g.isNotEmpty) return canonical(g);
  return switch (appId) {
    892970 => 'valheim',
    108600 => 'projectzomboid',
    4920 => 'natselection2',
    346110 => 'ark_evolved',
    304930 => 'unturned',
    602960 => 'barotrauma',
    17520 => 'synergy',
    70000 => 'dinodday',
    1604030 => 'vrising',
    686810 => 'hellletloose',
    251570 => '7daystodie',
    _ => '',
  };
}

final RegExp _pzRuleVerDigitRx = RegExp(r'\d');

/// Resolves real game versions for Steamworks titles that hardcode dummy A2S/Steam versions (`1.0.0.0`, V Rising `0.0.0.1`,
/// or Hell Let Loose `0.1.1.0`), returning the recovered bare version (capped to [TextLimits.version]), `''` when no real
/// version exists, or [version] unchanged for non-dummy versions and all other games.
String effectiveServerVersion(
  String gameKey,
  String version, {
  String game = '',
  int appId = 0,
  String keywords = '',
  String name = '',
  String desc = '',
  String ruleVersion = '',
}) {
  final target = _steamDummyGameKey(gameKey, game, appId);
  if (version.isEmpty) {
    if (target == 'projectzomboid') {
      final rv = ruleVersion.trim();
      if (rv.isNotEmpty && rv != '1.0.0.0' && _pzRuleVerDigitRx.hasMatch(rv)) {
        return TextSafe.clean(rv, TextLimits.version);
      }
    } else if (target == 'synergy' && desc.isNotEmpty) {
      final sv = _synergyDescVerRx.firstMatch(desc.trim())?.group(1);
      if (sv != null && sv.isNotEmpty) return TextSafe.clean(sv, TextLimits.version);
    }
    return '';
  }
  if (target.isEmpty) return version;
  final trimmed = version.trim();
  final bare = trimmed.endsWith(')') ? trimmed.replaceFirst(_dummyVerProtoTailRx, '').trim() : trimmed;
  if (target == 'vrising') {
    return bare == '0.0.0.1' ? '' : version;
  }
  if (target == 'hellletloose') {
    return bare == '0.1.1.0' ? '' : version;
  }
  if (target == 'synergy' && _bareProtoOnlyRx.hasMatch(bare)) {
    final sv = desc.isNotEmpty ? _synergyDescVerRx.firstMatch(desc.trim())?.group(1) : null;
    if (sv != null && sv.isNotEmpty) return TextSafe.clean(sv, TextLimits.version);
    return version;
  }
  if (bare != '1.0.0.0') return version;
  String? extracted;
  switch (target) {
    case 'valheim':
      if (keywords.isNotEmpty) {
        extracted = _valheimKwGRx.firstMatch(keywords)?.group(1) ??
            _valheimKwGameVerRx.firstMatch(keywords)?.group(1) ??
            _valheimKwBareRx.firstMatch(keywords.trim())?.group(1);
      }
    case 'projectzomboid':
      final kwVer = keywords.isNotEmpty ? (_pzKwVerRx.firstMatch(keywords)?.group(1)?.trim() ?? '') : '';
      final rawRv = ruleVersion.trim();
      final ruleVer = (rawRv.isNotEmpty && rawRv != '1.0.0.0' && _pzRuleVerDigitRx.hasMatch(rawRv)) ? rawRv : '';
      if (kwVer.isEmpty) {
        extracted = ruleVer;
      } else if (ruleVer.isNotEmpty &&
          ruleVer.length > kwVer.length &&
          ruleVer.toLowerCase().startsWith(kwVer.toLowerCase())) {
        extracted = ruleVer;
      } else {
        extracted = kwVer;
      }
    case 'natselection2':
      if (keywords.isNotEmpty) {
        extracted = _ns2KwBuildRx.firstMatch(keywords.trim())?.group(1);
      }
    case 'ark_evolved':
      if (name.isNotEmpty) {
        final matches = _arkNameVerRx.allMatches(name);
        if (matches.isNotEmpty) extracted = matches.last.group(1);
      }
    case 'synergy':
      if (desc.isNotEmpty) {
        extracted = _synergyDescVerRx.firstMatch(desc.trim())?.group(1);
      }
    default:
      return '';
  }
  if (extracted == null || extracted.isEmpty) return '';
  return TextSafe.clean(extracted, TextLimits.version);
}

/// True when [f] belongs to a Steamworks title whose real version is recovered from A2S/Steam `keywords`.
bool recordUsesKeywordsForVersion(ServerRecord f) {
  final target = _steamDummyGameKey(f.gameKey, f.game, f.appId);
  return target == 'valheim' || target == 'projectzomboid' || target == 'natselection2';
}

/// Resolves [effectiveServerVersion] from a [ServerRecord] without mutating raw [ServerRecord.version].
String effectiveRecordVersion(ServerRecord f, {String ruleVersion = ''}) => effectiveServerVersion(
  f.gameKey,
  f.version,
  game: f.game,
  appId: f.appId,
  keywords: f.raw?['keywords'] ?? '',
  name: f.name,
  desc: f.desc,
  ruleVersion: ruleVersion,
);

bool _isQuake2Game(String game) {
  final g = game.trim().toLowerCase();
  return g == 'quake 2' || g == 'quake2';
}

/// Normalizes [version] for filter choices and matching: resolves legacy protocol ranges, strips `(reHLDSWON)`
/// and GoldSrc `/Stdio`, and cleans recognized Quake 2 compiler banners when [game] is Quake 2.
String normalizeFilterVersion(String version, Catalog c, {String game = ''}) {
  var v = stripStdioVersion(stripRehldsWonVersion(oneVersion(version, c)));
  if (game.isNotEmpty && _isQuake2Game(game)) {
    v = cleanQ2Version(v);
  }
  return v;
}

/// "1.1.1.0 - 1.1.2.2 (P46)" of old stored rows: the one version of the protocol (L10).
String oneVersion(String v, Catalog c) {
  if (!v.endsWith(')') || !v.contains(' - ')) return v;
  final m = _rangeRx.firstMatch(v);
  return m == null ? v : c.goldVersion(int.parse(m.group(1)!));
}

final RegExp _rangeRx = RegExp(r'^[\d.]{1,20} - [\d.]{1,20} \(P(\d{1,3})\)$');

/// The versions the Version filter offers: those of the rows plus the chosen one, at most 200, sorted (ignoring case).
List<String> versionChoices(Iterable<String> vals, String cur) {
  final seenRaw = <String>{};
  final seen = <String>{};
  final out = <String>[];
  for (final v in vals) {
    if (v.isEmpty || !seenRaw.add(v)) continue;
    if (v.trim().isNotEmpty && seen.add(v.toLowerCase())) out.add(v);
  }
  if (cur.isNotEmpty && seen.add(cur.toLowerCase())) out.add(cur);
  out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  if (out.length > 200) {
    final low = cur.toLowerCase();
    final at = cur.isEmpty ? -1 : out.indexWhere((v) => v.toLowerCase() == low);
    // the chosen version stays in the list, as its last entry when it sorts past the end
    return ['All', ...out.take(at >= 200 ? 199 : 200), if (at >= 200) out[at]];
  }
  return ['All', ...out];
}

class _HlCellCache {
  _HlCellCache(this.generation);
  final int generation;
  final Map<int, Map<String, String>> byProto = <int, Map<String, String>>{};
}

final Expando<_HlCellCache> _hlCellCaches = Expando<_HlCellCache>();

/// The Game column (L13).
String gameCell(ServerRow r, Catalog c) {
  if (r.folder.isNotEmpty && r.game.startsWith('Half-Life (')) {
    final hl = c.byName('Half-Life (Steam)');
    final names = hl?.names;
    final needsName = names != null && Rules.folderNeedsName(names, r.folderLower, r.proto);
    if (!needsName) {
      var cache = _hlCellCaches[c];
      if (cache == null || cache.generation != c.generation) {
        cache = _hlCellCaches[c] = _HlCellCache(c.generation);
      }
      final byFolder = cache.byProto[r.proto] ??= <String, String>{};
      final hit = byFolder[r.folder];
      if (hit != null) return hit;
      final val = JoinTemplates(c).modDisplay(r.folder, proto: r.proto);
      if (byFolder.length < 512) byFolder[r.folder] = val;
      return val;
    }
    return JoinTemplates(c).modDisplay(r.folder, proto: r.proto, serverName: r.name);
  }
  final d = c.byName(r.game);
  final showModInGameCell = d != null &&
      (d.family == 'q3' ||
          d.family == 'q2' ||
          d.family == 'd3' ||
          d.family == 'qw' ||
          d.key == 'cs_source' ||
          const <String>{'battlefield1942', 'battlefield2', 'battlefield2142', 'bfvietnam'}.contains(d.key));
  if (showModInGameCell && r.folder.isNotEmpty) {
    final jt = JoinTemplates(c);
    if (!jt.isBaseFolder(d, r.folder)) {
      final sub = jt.modNameFor(d, r.folder);
      if (sub.isNotEmpty && !r.game.toLowerCase().contains(sub.toLowerCase())) {
        return '${r.game} - $sub';
      }
    }
  }
  if (d != null && d.family == 'ase' && d.names != null && (r.version.isNotEmpty || r.mode.isNotEmpty)) {
    return Rules.name(d.names, {'version': r.version, 'gametype': r.mode}) ?? r.game;
  }
  return r.game;
}

const Map<String, String> _romans = {'II': '2', 'III': '3', 'IV': '4', 'V': '5', 'VI': '6', 'VII': '7', 'VIII': '8', 'IX': '9', 'X': '10'};
// a numeral after a word only ("Quake II", not "V Rising")
final RegExp _romanRx = RegExp(r'(?<=\w )(II|III|IV|V|VI|VII|VIII|IX|X)\b');

/// The sort key of a game name (L14): roman numerals II to X as numbers, QuakeWorld as "Quake 1 QuakeWorld".
String gameSortKey(String name) {
  if (name.length == 10 && name.toLowerCase() == 'quakeworld') return 'Quake 1 QuakeWorld';
  if (!name.contains(' I') && !name.contains(' V') && !name.contains(' X')) return name;
  return name.replaceAllMapped(_romanRx, (m) => _romans[m.group(0)]!);
}

/// Two game names in list order: the L14 key, its letters folded (L15a); a total order.
int compareGameNames(String a, String b) {
  final k = compareNames(gameSortKey(a), gameSortKey(b));
  return k != 0 ? k : compareNames(a, b);
}

List<String> orderGames(Iterable<String> names) {
  final list = names.toList();
  if (list.length <= 1) return list;
  final n = list.length;
  final keyFold = List<String>.filled(n, '');
  final keyLower = List<String>.filled(n, '');
  final keyRaw = List<String>.filled(n, '');
  final rawFold = List<String>.filled(n, '');
  final rawLower = List<String>.filled(n, '');
  for (var i = 0; i < n; i++) {
    final s = list[i];
    final k = gameSortKey(s);
    keyRaw[i] = k;
    keyFold[i] = sortFold(k);
    keyLower[i] = k.toLowerCase();
    rawFold[i] = identical(k, s) ? keyFold[i] : sortFold(s);
    rawLower[i] = identical(k, s) ? keyLower[i] : s.toLowerCase();
  }
  final idx = List<int>.generate(n, (i) => i, growable: false);
  idx.sort((i, j) {
    var c = keyFold[i].compareTo(keyFold[j]);
    if (c != 0) return c;
    c = keyLower[i].compareTo(keyLower[j]);
    if (c != 0) return c;
    c = keyRaw[i].compareTo(keyRaw[j]);
    if (c != 0) return c;
    c = rawFold[i].compareTo(rawFold[j]);
    if (c != 0) return c;
    c = rawLower[i].compareTo(rawLower[j]);
    if (c != 0) return c;
    return list[i].compareTo(list[j]);
  });
  return List<String>.generate(n, (i) => list[idx[i]]);
}

/// The sort key of a host that is no IPv4 address: after every address with every port (48 bits).
const int ipKeyNoIPv4 = 0x1000000000000;

/// Zero-allocation IPv4 + port sort key (48 bits, exact in a JS number too); non-IPv4 hosts sort last.
int _computeIpKey(String host, int port) {
  final len = host.length;
  if (len < 7 || len > 15) return ipKeyNoIPv4;
  var i = 0;
  var out = 0;
  for (var part = 0; part < 4; part++) {
    if (part > 0) {
      if (i >= len || host.codeUnitAt(i) != 0x2E) return ipKeyNoIPv4;
      i++;
    }
    final start = i;
    var v = 0;
    while (i < len) {
      final c = host.codeUnitAt(i);
      if (c == 0x2E) break;
      final d = c - 0x30;
      if (d < 0 || d > 9) return ipKeyNoIPv4;
      v = v * 10 + d;
      i++;
      if (i - start > 3) return ipKeyNoIPv4;
    }
    if (i == start || v > 255) return ipKeyNoIPv4;
    out = out * 256 + v;
  }
  if (i != len) return ipKeyNoIPv4;
  return out * 65536 + port.clamp(0, 65535);
}

/// Before every arrival number.
const int _noFirst = -0x1FFFFFFFFFFFFF;

/// Order of two whole numbers kept in a [Float64List] (exact to 2^53, no NaN): quicker than [double.compareTo].
@pragma('vm:prefer-inline')
int _cmp(double a, double b) => a < b ? -1 : (a > b ? 1 : 0);

/// IPv4 as a number then the port; names and IPv6 last (L15).
int ipKey(ServerRow r) => r.ipSortKey;

/// Sorts [items] by [column] using each item's [ServerRow] directly without intermediate maps or row list copies.
List<T> sortByRows<T>(
  List<T> items,
  ServerRow Function(T) rowOf,
  String column,
  bool asc,
  Catalog c, {
  String Function(ServerRow r)? gameOf,
  String Function(ServerRow r)? countryOf,
  String Function(ServerRow r)? antiCheatOf,
  String Function(ServerRow r)? addonsOf,
  String Function(ServerRow r)? limitsOf,
}) {
  final n = items.length;
  if (n <= 1) return List<T>.of(items);
  final sign = asc ? 1 : -1;
  switch (column) {
    case 'latency':
      return _sortLatency<T>(items, rowOf, asc);
    case 'players':
      return _sortPlayers<T>(items, rowOf, asc);
    case 'ip':
      final no = Float64List(n);
      final k = Float64List(n);
      final wd = List<String>.filled(n, '', growable: false);
      for (var i = 0; i < n; i++) {
        final r = rowOf(items[i]);
        k[i] = r.ipSortKey.toDouble();
        wd[i] = r.wardogsJoinCodeFold;
        no[i] = r.no.toDouble();
      }
      final idx = List<int>.generate(n, (i) => i, growable: false);
      idx.sort((i, j) {
        final v = _cmp(k[i], k[j]) * sign;
        if (v != 0) return v;
        if (wd[i].isNotEmpty || wd[j].isNotEmpty) {
          final w = compareNatural(wd[i], wd[j]) * sign;
          if (w != 0) return w;
        }
        final t = _cmp(no[i], no[j]);
        return t != 0 ? t : i - j;
      });
      return List<T>.generate(n, (i) => items[idx[i]]);
    case 'mode':
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.modeFold);
    case 'map':
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.mapFold, natural: true);
    case 'version':
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.versionFold);
    case 'country':
      if (countryOf != null) {
        final foldCache = <String, String>{};
        return _sortTextColumn<T>(items, rowOf, asc, (r) {
          final v = countryOf(r);
          return foldCache[v] ??= sortFold(v);
        }, emptyLast: true);
      }
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.countryFold, emptyLast: true);
    case 'anticheat':
      if (antiCheatOf != null) {
        final foldCache = <String, String>{};
        return _sortTextColumn<T>(items, rowOf, asc, (r) {
          final v = antiCheatOf(r);
          return foldCache[v] ??= sortFold(v);
        }, emptyLast: true);
      }
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.antiCheatFold, emptyLast: true);
    case 'addons':
      if (addonsOf != null) {
        final foldCache = <String, String>{};
        return _sortTextColumn<T>(items, rowOf, asc, (r) {
          final v = addonsOf(r);
          return foldCache[v] ??= sortFold(v);
        }, emptyLast: true);
      }
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.addonsFold, emptyLast: true);
    case 'limits':
      if (limitsOf != null) {
        final foldCache = <String, String>{};
        return _sortTextColumn<T>(items, rowOf, asc, (r) {
          final v = limitsOf(r);
          return foldCache[v] ??= sortFold(v);
        }, emptyLast: true);
      }
      return _sortTextColumn<T>(items, rowOf, asc, (r) => r.limitsFold, emptyLast: true);
    case 'game':
      final foldCache = <String, String>{};
      return _sortTextColumn<T>(items, rowOf, asc, (r) {
        final g = gameOf != null ? gameOf(r) : gameCell(r, c);
        return foldCache[g] ??= sortFold(g);
      });
    default:
      final no = Float64List(n);
      final k = List<String>.filled(n, '', growable: false);
      for (var i = 0; i < n; i++) {
        final r = rowOf(items[i]);
        k[i] = r.plainFold;
        no[i] = r.no.toDouble();
      }
      final idx = List<int>.generate(n, (i) => i, growable: false);
      idx.sort((i, j) {
        final v = compareNatural(k[i], k[j]) * sign;
        if (v != 0) return v;
        final t = _cmp(no[i], no[j]);
        return t != 0 ? t : i - j;
      });
      return List<T>.generate(n, (i) => items[idx[i]]);
  }
}

void _sortBucketByNo(List<int> bucket, Float64List no) {
  final len = bucket.length;
  if (len <= 1) return;
  var ordered = true;
  var prev = no[bucket[0]];
  for (var i = 1; i < len; i++) {
    final cur = no[bucket[i]];
    if (cur < prev) {
      ordered = false;
      break;
    }
    prev = cur;
  }
  if (!ordered) {
    bucket.sort((i, j) {
      final t = _cmp(no[i], no[j]);
      return t != 0 ? t : i - j;
    });
  }
}

/// O(N) counting sort for latency (pings 0..2047) with exact tie preservation and fallback for high pings.
List<T> _sortLatency<T>(List<T> items, ServerRow Function(T) rowOf, bool asc) {
  const int maxFastPing = 2047;
  final n = items.length;
  final no = Float64List(n);
  final rank = Uint8List(n);
  final ping = Float64List(n);
  final counts = Int32List(maxFastPing + 1);
  var noOrdered = true;
  var prevNo = _noFirst;
  var highCount = 0;
  var silentCount = 0;
  var pendingCount = 0;
  for (var i = 0; i < n; i++) {
    final r = rowOf(items[i]);
    final p = r.ping;
    final rn = r.no;
    no[i] = rn.toDouble();
    if (rn < prevNo) noOrdered = false;
    prevNo = rn;
    ping[i] = p.toDouble();
    if (p >= 0) {
      rank[i] = 0;
      if (p <= maxFastPing) {
        counts[p]++;
      } else {
        highCount++;
      }
    } else if (r.online) {
      rank[i] = 2;
      pendingCount++;
    } else {
      rank[i] = 1;
      silentCount++;
    }
  }
  // Compute starting offsets for fast ping buckets.
  final offsets = Int32List(maxFastPing + 1);
  var pos = asc ? 0 : highCount;
  if (asc) {
    for (var p = 0; p <= maxFastPing; p++) {
      offsets[p] = pos;
      pos += counts[p];
    }
  } else {
    for (var p = maxFastPing; p >= 0; p--) {
      offsets[p] = pos;
      pos += counts[p];
    }
  }
  final fastEnd = pos;
  final highStart = asc ? fastEnd : 0;
  final silentStart = asc ? fastEnd + highCount : pos;
  final pendingStart = silentStart + silentCount;
  final outIdx = Int32List(n);
  final cur = Int32List.fromList(offsets);
  final high = highCount > 0 ? List<int>.filled(highCount, 0, growable: false) : const <int>[];
  var hiPos = 0;
  var silPos = silentStart;
  var penPos = pendingStart;
  for (var i = 0; i < n; i++) {
    final rk = rank[i];
    if (rk == 0) {
      final p = ping[i];
      if (p <= maxFastPing) {
        outIdx[cur[p.toInt()]++] = i;
      } else {
        high[hiPos++] = i;
      }
    } else if (rk == 1) {
      outIdx[silPos++] = i;
    } else {
      outIdx[penPos++] = i;
    }
  }
  if (!noOrdered) {
    for (var p = 0; p <= maxFastPing; p++) {
      final cnt = counts[p];
      if (cnt > 1) {
        final start = offsets[p];
        _sortIntRangeByNo(outIdx, start, start + cnt, no);
      }
    }
    if (silentCount > 1) {
      _sortIntRangeByNo(outIdx, silentStart, silentStart + silentCount, no);
    }
    if (pendingCount > 1) {
      _sortIntRangeByNo(outIdx, pendingStart, pendingStart + pendingCount, no);
    }
  }
  if (highCount > 0) {
    final sign = asc ? 1 : -1;
    high.sort((i, j) {
      final v = _cmp(ping[i], ping[j]) * sign;
      if (v != 0) return v;
      final t = _cmp(no[i], no[j]);
      return t != 0 ? t : i - j;
    });
    for (var i = 0; i < highCount; i++) {
      outIdx[highStart + i] = high[i];
    }
  }
  return List<T>.generate(n, (i) => items[outIdx[i]]);
}

/// Latency-ascending tie-breaker matching [_sortLatency]'s ping rank:
/// valid ping >= 0 ascending, then silent (!online), then pending (online && ping < 0).
@pragma('vm:prefer-inline')
int _comparePingAsc(ServerRow a, ServerRow b) {
  final pa = a.ping, pb = b.ping;
  final ra = pa >= 0 ? 0 : (a.online ? 2 : 1);
  final rb = pb >= 0 ? 0 : (b.online ? 2 : 1);
  if (ra != rb) return ra - rb;
  if (ra == 0 && pa != pb) return pa - pb;
  return 0;
}

/// O(N) counting sort for players (online first, then humans 0..255) with total-players, latency-ascending, and arrival tie-breakers.
List<T> _sortPlayers<T>(List<T> items, ServerRow Function(T) rowOf, bool asc) {
  const int maxFastPlayers = 255;
  const int bucketStride = maxFastPlayers + 1;
  final n = items.length;
  final sign = asc ? 1 : -1;
  final no = Float64List(n);
  final k = Float64List(n);
  final total = Float64List(n);
  final online = Uint8List(n);
  final pingRank = Uint8List(n);
  final ping = Float64List(n);
  final counts = Int32List(bucketStride * 2);
  var anyOutside = false;
  for (var i = 0; i < n; i++) {
    final r = rowOf(items[i]);
    final v = r.humans;
    final tot = r.slots.$1;
    final p = r.ping;
    final on = r.online;
    no[i] = r.no.toDouble();
    k[i] = v.toDouble();
    total[i] = tot.toDouble();
    online[i] = on ? 1 : 0;
    ping[i] = p.toDouble();
    pingRank[i] = p >= 0 ? 0 : (on ? 2 : 1);
    if (v >= 0 && v <= maxFastPlayers) {
      counts[(on ? 0 : bucketStride) + v]++;
    } else {
      anyOutside = true;
    }
  }
  int cmpTie(int i, int j) {
    final tv = _cmp(total[i], total[j]) * sign;
    if (tv != 0) return tv;
    final rk = pingRank[i] - pingRank[j];
    if (rk != 0) return rk;
    if (pingRank[i] == 0) {
      final pv = _cmp(ping[i], ping[j]);
      if (pv != 0) return pv;
    }
    final t = _cmp(no[i], no[j]);
    return t != 0 ? t : i - j;
  }

  if (anyOutside) {
    final idx = List<int>.generate(n, (i) => i, growable: false);
    idx.sort((i, j) {
      if (online[i] != online[j]) return online[i] > online[j] ? -1 : 1;
      final v = _cmp(k[i], k[j]) * sign;
      return v != 0 ? v : cmpTie(i, j);
    });
    return List<T>.generate(n, (i) => items[idx[i]]);
  }
  final offsets = Int32List(bucketStride * 2);
  var pos = 0;
  for (var group = 0; group < 2; group++) {
    final base = group * bucketStride;
    if (asc) {
      for (var v = 0; v <= maxFastPlayers; v++) {
        offsets[base + v] = pos;
        pos += counts[base + v];
      }
    } else {
      for (var v = maxFastPlayers; v >= 0; v--) {
        offsets[base + v] = pos;
        pos += counts[base + v];
      }
    }
  }
  final cur = Int32List.fromList(offsets);
  final outIdx = Int32List(n);
  for (var i = 0; i < n; i++) {
    final bucket = (online[i] == 1 ? 0 : bucketStride) + k[i].toInt();
    outIdx[cur[bucket]++] = i;
  }
  for (var b = 0; b < bucketStride * 2; b++) {
    final cnt = counts[b];
    if (cnt > 1) {
      final start = offsets[b];
      final end = start + cnt;
      var ordered = true;
      for (var i = start + 1; i < end; i++) {
        if (cmpTie(outIdx[i - 1], outIdx[i]) > 0) {
          ordered = false;
          break;
        }
      }
      if (!ordered) {
        final slice = List<int>.generate(cnt, (i) => outIdx[start + i], growable: false)..sort(cmpTie);
        for (var i = 0; i < cnt; i++) {
          outIdx[start + i] = slice[i];
        }
      }
    }
  }
  return List<T>.generate(n, (i) => items[outIdx[i]]);
}

void _sortIntRangeByNo(Int32List arr, int start, int end, Float64List no) {
  var ordered = true;
  var prev = no[arr[start]];
  for (var i = start + 1; i < end; i++) {
    final cur = no[arr[i]];
    if (cur < prev) {
      ordered = false;
      break;
    }
    prev = cur;
  }
  if (ordered) return;
  final slice = List<int>.generate(end - start, (i) => arr[start + i], growable: false);
  slice.sort((i, j) {
    final t = _cmp(no[i], no[j]);
    return t != 0 ? t : i - j;
  });
  for (var i = 0; i < slice.length; i++) {
    arr[start + i] = slice[i];
  }
}

int _compareEmptyLast(String a, String b, int sign) {
  final ae = a.isEmpty, be = b.isEmpty;
  if (ae != be) return ae ? 1 : -1;
  return a.compareTo(b) * sign;
}

/// Bucket sort for low-cardinality text columns (game, mode, map, version) with automatic fallback when > 256 keys.
List<T> _sortTextColumn<T>(
  List<T> items,
  ServerRow Function(T) rowOf,
  bool asc,
  String Function(ServerRow r) keyOf, {
  bool emptyLast = false,
  bool natural = false,
}) {
  final n = items.length;
  final no = Float64List(n);
  final buckets = <String, List<int>>{};
  var highCard = false;
  for (var i = 0; i < n; i++) {
    final r = rowOf(items[i]);
    no[i] = r.no.toDouble();
    if (!highCard) {
      final k = keyOf(r);
      var b = buckets[k];
      if (b == null) {
        if (buckets.length >= 256) {
          highCard = true;
          buckets.clear();
          continue;
        }
        b = <int>[];
        buckets[k] = b;
      }
      b.add(i);
    }
  }
  if (highCard) {
    final sign = asc ? 1 : -1;
    final k = List<String>.filled(n, '', growable: false);
    for (var i = 0; i < n; i++) {
      k[i] = keyOf(rowOf(items[i]));
    }
    final idx = List<int>.generate(n, (i) => i, growable: false);
    idx.sort((i, j) {
      final v = emptyLast
          ? _compareEmptyLast(k[i], k[j], sign)
          : (natural ? compareNatural(k[i], k[j]) : k[i].compareTo(k[j])) * sign;
      if (v != 0) return v;
      final t = _cmp(no[i], no[j]);
      return t != 0 ? t : i - j;
    });
    return List<T>.generate(n, (i) => items[idx[i]]);
  }
  final keys = buckets.keys.toList();
  if (keys.length > 1) {
    final sign = asc ? 1 : -1;
    if (emptyLast) {
      keys.sort((a, b) => _compareEmptyLast(a, b, sign));
    } else if (natural) {
      keys.sort((a, b) => compareNatural(a, b) * sign);
    } else {
      keys.sort(asc ? null : (a, b) => b.compareTo(a));
    }
  }
  final out = List<T>.filled(n, items[0]);
  var pos = 0;
  for (var ki = 0; ki < keys.length; ki++) {
    final b = buckets[keys[ki]]!;
    _sortBucketByNo(b, no);
    for (var j = 0; j < b.length; j++) {
      out[pos++] = items[b[j]];
    }
  }
  return out;
}

void _reverseRange<T>(List<T> list, int start, int end) {
  var l = start, r = end - 1;
  while (l < r) {
    final tmp = list[l];
    list[l] = list[r];
    list[r] = tmp;
    l++;
    r--;
  }
}

/// Flips the sort direction of [items] (already sorted by [column]) in O(N) while preserving ascending tie order.
List<T> reverseSortedByRows<T>(
  List<T> items,
  ServerRow Function(T) rowOf,
  String column,
  Catalog c, {
  String Function(ServerRow r)? gameOf,
  String Function(ServerRow r)? countryOf,
  String Function(ServerRow r)? antiCheatOf,
  String Function(ServerRow r)? addonsOf,
  String Function(ServerRow r)? limitsOf,
}) {
  final n = items.length;
  if (n <= 1) return List<T>.of(items);
  final out = List<T>.of(items);
  if (column == 'latency') {
    var end = 0;
    while (end < n && rowOf(out[end]).ping >= 0) {
      end++;
    }
    if (end <= 1) return out;
    _reverseRange(out, 0, end);
    var runStart = 0;
    var runPing = rowOf(out[0]).ping;
    for (var i = 1; i < end; i++) {
      final p = rowOf(out[i]).ping;
      if (p != runPing) {
        if (i - runStart > 1) _reverseRange(out, runStart, i);
        runStart = i;
        runPing = p;
      }
    }
    if (end - runStart > 1) _reverseRange(out, runStart, end);
    return out;
  }
  if (column == 'players') {
    void flipPlayersRange(int start, int end) {
      if (end - start <= 1) return;
      _reverseRange(out, start, end);
      var runStart = start;
      final r0 = rowOf(out[start]);
      var runHumans = r0.humans;
      var runTotal = r0.slots.$1;
      for (var i = start + 1; i < end; i++) {
        final ri = rowOf(out[i]);
        final h = ri.humans;
        final t = ri.slots.$1;
        if (h != runHumans || t != runTotal) {
          if (i - runStart > 1) _reverseRange(out, runStart, i);
          runStart = i;
          runHumans = h;
          runTotal = t;
        }
      }
      if (end - runStart > 1) _reverseRange(out, runStart, end);
    }

    var split = 0;
    while (split < n && rowOf(out[split]).online) {
      split++;
    }
    flipPlayersRange(0, split);
    flipPlayersRange(split, n);
    return out;
  }
  _reverseRange(out, 0, n);
  if (column == 'ip') {
    var runStart = 0;
    var runKey = rowOf(out[0]).ipSortKey;
    var runWd = rowOf(out[0]).wardogsJoinCodeFold;
    for (var i = 1; i < n; i++) {
      final r = rowOf(out[i]);
      final k = r.ipSortKey;
      final wd = r.wardogsJoinCodeFold;
      if (k != runKey || wd != runWd) {
        if (i - runStart > 1) _reverseRange(out, runStart, i);
        runStart = i;
        runKey = k;
        runWd = wd;
      }
    }
    if (n - runStart > 1) _reverseRange(out, runStart, n);
    return out;
  }
  final String Function(ServerRow) textKeyOf;
  var emptyLast = false;
  if (column == 'mode') {
    textKeyOf = (r) => r.modeFold;
  } else if (column == 'map') {
    textKeyOf = (r) => r.mapFold;
  } else if (column == 'version') {
    textKeyOf = (r) => r.versionFold;
  } else if (column == 'country') {
    emptyLast = true;
    if (countryOf != null) {
      final foldCache = <String, String>{};
      textKeyOf = (r) {
        final v = countryOf(r);
        return foldCache[v] ??= sortFold(v);
      };
    } else {
      textKeyOf = (r) => r.countryFold;
    }
  } else if (column == 'anticheat') {
    emptyLast = true;
    if (antiCheatOf != null) {
      final foldCache = <String, String>{};
      textKeyOf = (r) {
        final v = antiCheatOf(r);
        return foldCache[v] ??= sortFold(v);
      };
    } else {
      textKeyOf = (r) => r.antiCheatFold;
    }
  } else if (column == 'addons') {
    emptyLast = true;
    if (addonsOf != null) {
      final foldCache = <String, String>{};
      textKeyOf = (r) {
        final v = addonsOf(r);
        return foldCache[v] ??= sortFold(v);
      };
    } else {
      textKeyOf = (r) => r.addonsFold;
    }
  } else if (column == 'limits') {
    emptyLast = true;
    if (limitsOf != null) {
      final foldCache = <String, String>{};
      textKeyOf = (r) {
        final v = limitsOf(r);
        return foldCache[v] ??= sortFold(v);
      };
    } else {
      textKeyOf = (r) => r.limitsFold;
    }
  } else if (column == 'game') {
    final foldCache = <String, String>{};
    textKeyOf = (r) {
      final g = gameOf != null ? gameOf(r) : gameCell(r, c);
      return foldCache[g] ??= sortFold(g);
    };
  } else {
    textKeyOf = (r) => r.plainFold;
  }
  if (emptyLast) {
    // Undo the full-range reverse above so empty rows remain at the end in ascending arrival order.
    _reverseRange(out, 0, n);
    var end = 0;
    while (end < n && textKeyOf(rowOf(out[end])).isNotEmpty) {
      end++;
    }
    if (end <= 1) return out;
    _reverseRange(out, 0, end);
    var runStart = 0;
    var runKey = textKeyOf(rowOf(out[0]));
    for (var i = 1; i < end; i++) {
      final k = textKeyOf(rowOf(out[i]));
      if (k != runKey) {
        if (i - runStart > 1) _reverseRange(out, runStart, i);
        runStart = i;
        runKey = k;
      }
    }
    if (end - runStart > 1) _reverseRange(out, runStart, end);
    return out;
  }
  var runStart = 0;
  var runKey = textKeyOf(rowOf(out[0]));
  for (var i = 1; i < n; i++) {
    final k = textKeyOf(rowOf(out[i]));
    if (k != runKey) {
      if (i - runStart > 1) _reverseRange(out, runStart, i);
      runStart = i;
      runKey = k;
    }
  }
  if (n - runStart > 1) _reverseRange(out, runStart, n);
  return out;
}

/// Sorting (L15): columns servers, mode, game, players, map, latency, version, ip; ties keep the arrival order.
/// The keys are made once per row before sorting (05 L0: 10,000 streaming rows are sorted every 250 ms).
/// [gameOf] gives the Game column of a row when the caller keeps it (else [gameCell]).
List<ServerRow> sortRows(List<ServerRow> rows, String column, bool asc, Catalog c, {String Function(ServerRow r)? gameOf}) =>
    sortByRows<ServerRow>(rows, _identityRow, column, asc, c, gameOf: gameOf);

ServerRow _identityRow(ServerRow r) => r;

/// Builds a specialized comparator for [column] and [asc] so repeated comparisons avoid per-call switch dispatch.
int Function(ServerRow a, ServerRow b) rowComparator(
  String column,
  bool asc,
  Catalog c, {
  String Function(ServerRow r)? gameOf,
  String Function(ServerRow r)? countryOf,
  String Function(ServerRow r)? antiCheatOf,
  String Function(ServerRow r)? addonsOf,
  String Function(ServerRow r)? limitsOf,
}) {
  final sign = asc ? 1 : -1;
  switch (column) {
    case 'latency':
      return (a, b) {
        final pa = a.ping, pb = b.ping;
        final ra = pa >= 0 ? 0 : (a.online ? 2 : 1);
        final rb = pb >= 0 ? 0 : (b.online ? 2 : 1);
        final v = ra != rb ? ra - rb : (ra == 0 ? (pa - pb) * sign : 0);
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'players':
      return (a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        final hv = a.humans.compareTo(b.humans) * sign;
        if (hv != 0) return hv;
        final tv = a.slots.$1.compareTo(b.slots.$1) * sign;
        if (tv != 0) return tv;
        final pv = _comparePingAsc(a, b);
        return pv != 0 ? pv : a.no.compareTo(b.no);
      };
    case 'ip':
      return (a, b) {
        final v = a.ipSortKey.compareTo(b.ipSortKey) * sign;
        if (v != 0) return v;
        if (a.wardogsJoinCodeFold.isNotEmpty || b.wardogsJoinCodeFold.isNotEmpty) {
          final w = compareNatural(a.wardogsJoinCodeFold, b.wardogsJoinCodeFold) * sign;
          if (w != 0) return w;
        }
        return a.no.compareTo(b.no);
      };
    case 'mode':
      return (a, b) {
        final v = a.modeFold.compareTo(b.modeFold) * sign;
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'map':
      return (a, b) {
        final v = compareNatural(a.mapFold, b.mapFold) * sign;
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'version':
      return (a, b) {
        final v = a.versionFold.compareTo(b.versionFold) * sign;
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'country':
      if (countryOf != null) {
        final foldCache = <String, String>{};
        String keyOf(ServerRow r) => foldCache[countryOf(r)] ??= sortFold(countryOf(r));
        return (a, b) {
          final v = _compareEmptyLast(keyOf(a), keyOf(b), sign);
          return v != 0 ? v : a.no.compareTo(b.no);
        };
      }
      return (a, b) {
        final v = _compareEmptyLast(a.countryFold, b.countryFold, sign);
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'anticheat':
      if (antiCheatOf != null) {
        final foldCache = <String, String>{};
        String keyOf(ServerRow r) => foldCache[antiCheatOf(r)] ??= sortFold(antiCheatOf(r));
        return (a, b) {
          final v = _compareEmptyLast(keyOf(a), keyOf(b), sign);
          return v != 0 ? v : a.no.compareTo(b.no);
        };
      }
      return (a, b) {
        final v = _compareEmptyLast(a.antiCheatFold, b.antiCheatFold, sign);
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'addons':
      if (addonsOf != null) {
        final foldCache = <String, String>{};
        String keyOf(ServerRow r) => foldCache[addonsOf(r)] ??= sortFold(addonsOf(r));
        return (a, b) {
          final v = _compareEmptyLast(keyOf(a), keyOf(b), sign);
          return v != 0 ? v : a.no.compareTo(b.no);
        };
      }
      return (a, b) {
        final v = _compareEmptyLast(a.addonsFold, b.addonsFold, sign);
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'limits':
      if (limitsOf != null) {
        final foldCache = <String, String>{};
        String keyOf(ServerRow r) => foldCache[limitsOf(r)] ??= sortFold(limitsOf(r));
        return (a, b) {
          final v = _compareEmptyLast(keyOf(a), keyOf(b), sign);
          return v != 0 ? v : a.no.compareTo(b.no);
        };
      }
      return (a, b) {
        final v = _compareEmptyLast(a.limitsFold, b.limitsFold, sign);
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    case 'game':
      final foldCache = <String, String>{};
      String keyOf(ServerRow r) {
        final g = gameOf != null ? gameOf(r) : gameCell(r, c);
        return foldCache[g] ??= sortFold(g);
      }
      return (a, b) {
        final v = keyOf(a).compareTo(keyOf(b)) * sign;
        return v != 0 ? v : a.no.compareTo(b.no);
      };
    default:
      return (a, b) {
        final v = compareNatural(a.plainFold, b.plainFold) * sign;
        return v != 0 ? v : a.no.compareTo(b.no);
      };
  }
}

/// One comparison of [sortRows] with the same keys, ties by arrival ([ServerRow.no]): rows merged into a sorted list
/// (05 L0, a stream flush) come out where a whole sort puts them when the arrival numbers differ.
int compareRows(
  ServerRow a,
  ServerRow b,
  String column,
  bool asc,
  Catalog c, {
  String Function(ServerRow r)? gameOf,
  String Function(ServerRow r)? countryOf,
  String Function(ServerRow r)? antiCheatOf,
  String Function(ServerRow r)? addonsOf,
  String Function(ServerRow r)? limitsOf,
}) {
  final sign = asc ? 1 : -1;
  final int v;
  switch (column) {
    case 'latency':
      final pa = a.ping, pb = b.ping;
      final ra = pa >= 0 ? 0 : (a.online ? 2 : 1);
      final rb = pb >= 0 ? 0 : (b.online ? 2 : 1);
      v = ra != rb ? ra - rb : (ra == 0 ? (pa - pb) * sign : 0);
    case 'players':
      if (a.online != b.online) {
        v = a.online ? -1 : 1;
      } else {
        final hv = a.humans.compareTo(b.humans) * sign;
        if (hv != 0) {
          v = hv;
        } else {
          final tv = a.slots.$1.compareTo(b.slots.$1) * sign;
          v = tv != 0 ? tv : _comparePingAsc(a, b);
        }
      }
    case 'ip':
      final ipCmp = a.ipSortKey.compareTo(b.ipSortKey) * sign;
      v = ipCmp != 0
          ? ipCmp
          : ((a.wardogsJoinCodeFold.isNotEmpty || b.wardogsJoinCodeFold.isNotEmpty)
              ? compareNatural(a.wardogsJoinCodeFold, b.wardogsJoinCodeFold) * sign
              : 0);
    case 'mode':
      v = a.modeFold.compareTo(b.modeFold) * sign;
    case 'map':
      v = compareNatural(a.mapFold, b.mapFold) * sign;
    case 'version':
      v = a.versionFold.compareTo(b.versionFold) * sign;
    case 'country':
      v = _compareEmptyLast(countryOf != null ? sortFold(countryOf(a)) : a.countryFold, countryOf != null ? sortFold(countryOf(b)) : b.countryFold, sign);
    case 'anticheat':
      v = _compareEmptyLast(antiCheatOf != null ? sortFold(antiCheatOf(a)) : a.antiCheatFold, antiCheatOf != null ? sortFold(antiCheatOf(b)) : b.antiCheatFold, sign);
    case 'addons':
      v = _compareEmptyLast(addonsOf != null ? sortFold(addonsOf(a)) : a.addonsFold, addonsOf != null ? sortFold(addonsOf(b)) : b.addonsFold, sign);
    case 'limits':
      v = _compareEmptyLast(limitsOf != null ? sortFold(limitsOf(a)) : a.limitsFold, limitsOf != null ? sortFold(limitsOf(b)) : b.limitsFold, sign);
    case 'game':
      v = sortFold(gameOf != null ? gameOf(a) : gameCell(a, c)).compareTo(sortFold(gameOf != null ? gameOf(b) : gameCell(b, c))) * sign;
    default:
      v = compareNatural(a.plainFold, b.plainFold) * sign;
  }
  return v != 0 ? v : a.no.compareTo(b.no);
}
