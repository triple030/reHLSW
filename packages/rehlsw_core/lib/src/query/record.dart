/// One server record and the detail result (02-queries record).
library;

import '../common/text.dart';
import 'arma3.dart';
import 'rehldswon.dart';

const Object _unset = Object();

/// Compact spoof flag bitmask carried in static feed `sf` and client verdicts.
abstract final class SpoofFlags {
  /// Server is a known spoofer (persists up to 72h even after numerical `h` expires).
  static const int spoofer = 1;

  /// Advertised map is spoofed (implies [spoofer]).
  static const int mapSpoofed = 2;

  /// Non-A2S proof (P48/Q128) that client A2S live-clean cannot refute.
  static const int nonA2sProof = 4;
}

/// Field limits of display texts (02-queries rule 84).
abstract final class TextLimits {
  static const int name = 120, map = 64, mode = 64, version = 40, folder = 64, desc = 200, raw = 500;
  static const int player = 120, ruleKey = 120, ruleValue = 500;
}

class ServerRecord {
  const ServerRecord({
    required this.name,
    required this.game,
    required this.players,
    required this.max,
    required this.map,
    required this.pingMs,
    required this.host,
    required this.port,
    this.password = false,
    this.folder = '',
    this.proto = 0,
    this.mode = '',
    this.region = '',
    this.queue = 0,
    this.invite = '',
    this.joinCode = '',
    this.gameKey = '',
    this.queryPort = 0,
    this.bots = 0,
    this.extraBots = 0,
    this.botsByServer = false,
    this.playersExcludeBots = false,
    this.version = '',
    this.desc = '',
    this.appId = 0,
    this.raw,
    this.noExtra = false,
    this.listed = -1,
    this.tv = false,
    this.infoOnly = false,
    this.rosterHash = '',
    this.rehldsWon,
    this.verifiedHumans,
    this.verifiedMap = '',
    this.spoofFlags = 0,
    this.verdictExpiresAt,
    this.punkBuster,
  });

  final String name, game;
  final int players, max;
  final String map;
  final int pingMs;
  final String host;
  final int port;
  final bool password;
  final String folder;
  final int proto;
  final String mode, region, invite, joinCode, gameKey;
  final int queryPort, bots, extraBots, queue;

  /// The server itself reported [bots] (the old details answer): a certain count, not a guess from pings.
  final bool botsByServer;

  /// True when [players] counts humans only (excludes [bots]), such as Steam Web API or static feed rows.
  final bool playersExcludeBots;
  final String version, desc;
  final int appId;

  /// The values the server sent: the facts of the rules (case blind keys).
  final Map<String, String>? raw;
  final bool noExtra;
  final int listed;

  /// An HLTV or SourceTV relay by its server type (A2S type 'p'): a spectator relay, many slots are real (04 F3a).
  final bool tv;

  /// True when a Quake 3 family server answered only via getinfo without an engine version cvar.
  final bool infoOnly;

  /// Deterministic hash of sorted normalized player names from a Quake 3 statusResponse when at least 3 players exist.
  final String rosterHash;

  /// reHLDSWON metadata from `A2S_RULES` / legacy `rules` (`sv_rehldswon`, `sv_won_protocols`, `sv_won_clients`).
  final RehldsWonInfo? rehldsWon;

  /// Optional backend-verified absolute human count (`h` in static feed v1, including explicit `0`).
  final int? verifiedHumans;

  /// Optional backend-verified real map (`vm` in static feed v1, emitted only when different from advertised [map]).
  final String verifiedMap;

  /// Compact backend spoof flags bitmask (`sf` in static feed v1: [SpoofFlags]).
  final int spoofFlags;

  /// Hard Unix-second expiry timestamp (`vx` in static feed v1) for [verifiedHumans] and [verifiedMap].
  final int? verdictExpiresAt;

  /// Explicit PunkBuster state reported by Q3/CoD `sv_punkbuster` (`true` = enabled, `false` = disabled, `null` = unknown).
  final bool? punkBuster;

  ServerRecord copyWith({
    String? name,
    String? game,
    int? players,
    int? max,
    String? map,
    int? pingMs,
    String? host,
    int? port,
    bool? password,
    String? folder,
    int? proto,
    String? mode,
    String? region,
    int? queue,
    String? invite,
    String? joinCode,
    String? gameKey,
    int? queryPort,
    int? bots,
    int? extraBots,
    bool? botsByServer,
    bool? playersExcludeBots,
    String? version,
    String? desc,
    int? appId,
    Object? raw = _unset,
    bool? noExtra,
    int? listed,
    bool? tv,
    bool? infoOnly,
    String? rosterHash,
    Object? rehldsWon = _unset,
    Object? verifiedHumans = _unset,
    String? verifiedMap,
    int? spoofFlags,
    Object? verdictExpiresAt = _unset,
    Object? punkBuster = _unset,
  }) =>
      ServerRecord(
        name: name ?? this.name,
        game: game ?? this.game,
        players: players ?? this.players,
        max: max ?? this.max,
        map: map ?? this.map,
        pingMs: pingMs ?? this.pingMs,
        host: host ?? this.host,
        port: port ?? this.port,
        password: password ?? this.password,
        folder: folder ?? this.folder,
        proto: proto ?? this.proto,
        mode: mode ?? this.mode,
        region: region ?? this.region,
        queue: queue ?? this.queue,
        invite: invite ?? this.invite,
        joinCode: joinCode ?? this.joinCode,
        gameKey: gameKey ?? this.gameKey,
        queryPort: queryPort ?? this.queryPort,
        bots: bots ?? this.bots,
        extraBots: extraBots ?? this.extraBots,
        botsByServer: botsByServer ?? this.botsByServer,
        playersExcludeBots: playersExcludeBots ?? this.playersExcludeBots,
        version: version ?? this.version,
        desc: desc ?? this.desc,
        appId: appId ?? this.appId,
        raw: identical(raw, _unset) ? this.raw : raw as Map<String, String>?,
        noExtra: noExtra ?? this.noExtra,
        listed: listed ?? this.listed,
        tv: tv ?? this.tv,
        infoOnly: infoOnly ?? this.infoOnly,
        rosterHash: rosterHash ?? this.rosterHash,
        rehldsWon: identical(rehldsWon, _unset) ? this.rehldsWon : rehldsWon as RehldsWonInfo?,
        verifiedHumans: identical(verifiedHumans, _unset) ? this.verifiedHumans : verifiedHumans as int?,
        verifiedMap: verifiedMap ?? this.verifiedMap,
        spoofFlags: spoofFlags ?? this.spoofFlags,
        verdictExpiresAt: identical(verdictExpiresAt, _unset) ? this.verdictExpiresAt : verdictExpiresAt as int?,
        punkBuster: identical(punkBuster, _unset) ? this.punkBuster : punkBuster as bool?,
      );

  /// Every text cleaned and cut to its field (02-queries rule 84).
  ServerRecord cleaned() {
    Map<String, String>? r;
    if (raw != null) {
      r = ciMap<String>();
      raw!.forEach((k, v) => r![TextSafe.clean(k, TextLimits.ruleKey)] = TextSafe.clean(v, TextLimits.raw));
    }
    final cleanBots = bots.clamp(0, 100000);
    return copyWith(
      // Game text can come directly from an unknown server, and ports come from the packet
      game: TextSafe.clean(game, TextLimits.name),
      players: players.clamp(0, 100000),
      max: max.clamp(0, 100000),
      bots: cleanBots,
      extraBots: extraBots.clamp(0, cleanBots),
      port: port < 0 || port > 65535 ? 0 : port,
      queryPort: queryPort < 0 || queryPort > 65535 ? 0 : queryPort,
      name: TextSafe.cleanName(name, TextLimits.name),
      map: TextSafe.clean(map, TextLimits.map),
      mode: TextSafe.clean(mode, TextLimits.mode),
      region: TextSafe.clean(region, 48),
      queue: queue.clamp(0, 10000),
      joinCode: TextSafe.clean(joinCode, 128),
      version: TextSafe.clean(version, TextLimits.version),
      folder: TextSafe.clean(folder, TextLimits.folder),
      desc: TextSafe.clean(desc, TextLimits.desc),
      gameKey: TextSafe.clean(gameKey, TextLimits.folder),
      raw: r,
      rehldsWon: rehldsWon?.cleaned(),
      verifiedHumans: verifiedHumans?.clamp(0, 100000),
      verifiedMap: TextSafe.clean(verifiedMap, TextLimits.map),
      spoofFlags: (spoofFlags & 0x7) | ((spoofFlags & SpoofFlags.mapSpoofed) != 0 ? SpoofFlags.spoofer : 0),
      verdictExpiresAt: verdictExpiresAt != null && verdictExpiresAt! > 0 ? verdictExpiresAt : null,
    );
  }

  /// The record as the golden cases write it (sorted keys; ping only when asked).
  Map<String, Object?> toJson({bool ping = true}) {
    final d = <String, Object?>{
      'name': name, 'game': game, 'players': players, 'max': max, 'map': map, 'host': host, 'port': port,
      'password': password, 'folder': folder, 'proto': proto, 'mode': mode, 'queryPort': queryPort, 'bots': bots,
      'version': version, 'desc': desc, 'appId': appId, 'noExtra': noExtra,
    };
    if (ping) d['pingMs'] = pingMs;
    if (botsByServer) d['botsByServer'] = true;
    if (extraBots > 0) d['extraBots'] = extraBots;
    if (playersExcludeBots && bots > 0) d['playersExcludeBots'] = true;
    if (tv) d['tv'] = true;
    if (infoOnly) d['infoOnly'] = true;
    if (rosterHash.isNotEmpty) d['rosterHash'] = rosterHash;
    if (gameKey.isNotEmpty) d['gameKey'] = gameKey;
    if (region.isNotEmpty) d['region'] = region;
    if (queue > 0) d['queue'] = queue;
    if (invite.isNotEmpty) d['invite'] = invite;
    if (joinCode.isNotEmpty) d['joinCode'] = joinCode;
    if (listed >= 0) d['listed'] = listed;
    if (rehldsWon != null && rehldsWon!.isNotEmpty) d['rehldsWon'] = rehldsWon!.toJson();
    if (verifiedHumans != null) d['verifiedHumans'] = verifiedHumans;
    if (verifiedMap.isNotEmpty) d['verifiedMap'] = verifiedMap;
    if (spoofFlags > 0) d['spoofFlags'] = spoofFlags;
    if (verdictExpiresAt != null && verdictExpiresAt! > 0) d['verdictExpiresAt'] = verdictExpiresAt;
    if (raw != null) d['raw'] = {for (final k in (raw!.keys.toList()..sort())) k: raw![k]};
    return d;
  }

  static bool _shouldCacheKeywords(String gameKey, String game, int appId, String version) {
    final v = version.trim();
    if (v != '1.0.0.0' && !v.startsWith('1.0.0.0 (P')) return false;
    final k = gameKey.trim().toLowerCase();
    if (k.isNotEmpty) return k == 'valheim' || k == 'projectzomboid' || k == 'natselection2';
    final g = game.trim().toLowerCase();
    if (g.isNotEmpty) return g == 'valheim' || g == 'project zomboid' || g == 'natural selection 2';
    return appId == 892970 || appId == 108600 || appId == 4920;
  }

  /// Compact JSON for servers.cache.json (omits redundant game and default fields).
  Map<String, Object?> toCacheJson() {
    final kw = _shouldCacheKeywords(gameKey, game, appId, version) ? (raw?['keywords'] ?? '') : '';
    return <String, Object?>{
      'host': host,
      'port': port,
      if (name.isNotEmpty) 'name': name,
      if (players != 0) 'players': players,
      if (max != 0) 'max': max,
      if (map.isNotEmpty) 'map': map,
      if (pingMs != 0) 'pingMs': pingMs,
      if (password) 'password': true,
      if (folder.isNotEmpty) 'folder': folder,
      if (proto != 0) 'proto': proto,
      if (mode.isNotEmpty) 'mode': mode,
      if (region.isNotEmpty) 'region': region,
      if (queue > 0) 'queue': queue,
      if (queryPort > 0 && queryPort != port) 'queryPort': queryPort,
      if (bots != 0) 'bots': bots,
      if (extraBots > 0) 'extraBots': extraBots,
      if (botsByServer) 'botsByServer': true,
      if (playersExcludeBots && bots > 0) 'playersExcludeBots': true,
      if (version.isNotEmpty) 'version': version,
      if (kw.isNotEmpty) 'keywords': kw,
      if (appId != 0) 'appId': appId,
      if (invite.isNotEmpty) 'invite': invite,
      if (joinCode.isNotEmpty) 'joinCode': joinCode,
      if (gameKey.isNotEmpty) 'gameKey': gameKey,
      if (listed >= 0) 'listed': listed,
      if (tv) 'tv': true,
      if (infoOnly) 'infoOnly': true,
      if (rosterHash.isNotEmpty) 'rosterHash': rosterHash,
      if (rehldsWon != null && rehldsWon!.isNotEmpty) 'rehldsWon': rehldsWon!.toJson(),
      if (verifiedHumans != null) 'verifiedHumans': verifiedHumans,
      if (verifiedMap.isNotEmpty) 'verifiedMap': verifiedMap,
      if (spoofFlags > 0) 'spoofFlags': spoofFlags,
      if (verdictExpiresAt != null && verdictExpiresAt! > 0) 'verdictExpiresAt': verdictExpiresAt,
      if (punkBuster != null) 'punkBuster': punkBuster,
    };
  }
}

/// Classification of one player row in a live server roster.
enum PlayerKind { human, bot, connecting }

class PlayerInfo {
  const PlayerInfo(
    this.name,
    this.score,
    this.ping, {
    this.team = '',
    this.deaths,
    this.kind = PlayerKind.human,
    this.durationSec,
  });
  final String name;
  final int score;

  /// Third column: ping, or play time for A2S.
  final String ping;

  /// Team as the server names it (gs1 `team_N`, gs3 teams section, ase), empty when not sent (02 rules 45, 52, 53).
  final String team;

  /// Deaths when the server sends them (gs1 `deaths_N`, gs3 `deaths_`).
  final int? deaths;

  /// Classified player kind (defaults to [PlayerKind.human]).
  final PlayerKind kind;

  /// Raw wire duration in seconds for A2S players (`double.nan` when wire float is invalid; null when unavailable).
  final double? durationSec;

  PlayerInfo copyWith({
    String? name,
    int? score,
    String? ping,
    String? team,
    int? deaths,
    PlayerKind? kind,
    double? durationSec,
  }) =>
      PlayerInfo(
        name ?? this.name,
        score ?? this.score,
        ping ?? this.ping,
        team: team ?? this.team,
        deaths: deaths ?? this.deaths,
        kind: kind ?? this.kind,
        durationSec: durationSec ?? this.durationSec,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'score': score,
        'ping': ping,
        if (team.isNotEmpty) 'team': team,
        if (deaths != null) 'deaths': deaths,
      };
}

class LiveResult {
  ServerRecord? info;
  List<PlayerInfo> players = [];
  List<(String, String)> rules = [];

  /// Arma 3: the required mods of the rules (02 rule 26); null for other games.
  Arma3Info? arma3;
  String os = '', type = '';
  int protocol = 0;

  /// Native WON protocol reported by `details` (0x6D) on a Steam+WON crossplay server (0 if not crossplay).
  int wonProto = 0;

  /// reHLDSWON metadata parsed from `A2S_RULES` / legacy `rules`.
  RehldsWonInfo? rehldsWon;

  /// True when a player-list reply was actually received during this live query.
  bool playersReceived = false;

  /// True when an A2S_PLAYER packet ended early (PacketError or fewer parsed entries than header count).
  bool playersTruncated = false;

  /// True when a Quake 3 family live query fell back to `getinfo` because `getstatus` did not answer.
  bool infoOnlyFallback = false;

  /// Optional companion `getinfo` key-values fetched alongside Q3 `getstatus` (not serialized).
  Map<String, String>? q3InfoKv;

  /// Live tracker generation and per-tick sequence number (0 when untagged; not serialized).
  int liveTrackerGen = 0;
  int liveTickSeq = 0;

  Map<String, String>? _ruleIndex;
  int _ruleIndexLen = -1;
  List<(String, String)>? _ruleIndexList;

  String? rule(String k) {
    final r = rules;
    if (r.isEmpty) return null;
    if (!identical(_ruleIndexList, r) || _ruleIndexLen != r.length) {
      final m = <String, String>{};
      for (var i = 0; i < r.length; i++) {
        m.putIfAbsent(r[i].$1.toLowerCase(), () => r[i].$2);
      }
      _ruleIndex = m;
      _ruleIndexLen = r.length;
      _ruleIndexList = r;
    }
    return _ruleIndex![k.toLowerCase()];
  }

  /// Texts cleaned and cut (02-queries rule 84).
  void clean() {
    info = info?.cleaned();
    players = [
      for (final p in players)
        PlayerInfo(
          TextSafe.clean(p.name, TextLimits.player),
          p.score,
          TextSafe.clean(p.ping, 40),
          team: TextSafe.clean(p.team, 32),
          deaths: p.deaths,
          kind: p.kind,
          durationSec: p.durationSec,
        ),
    ];
    rules = [for (final r in rules) (TextSafe.clean(r.$1, TextLimits.ruleKey), TextSafe.clean(r.$2, TextLimits.ruleValue))];
    _ruleIndex = null;
    _ruleIndexLen = -1;
    _ruleIndexList = null;
    rehldsWon = rehldsWon?.cleaned();
  }

  Map<String, Object?> toJson() => {
        'info': info?.toJson(ping: false),
        'players': [for (final p in players) p.toJson()],
        'rules': [for (final r in rules) [r.$1, r.$2]],
        'os': os,
        'type': type,
        'protocol': protocol,
      };
}

/// An address and port. Hosts are kept as given (an IPv4 text after resolving).
class Endpoint {
  const Endpoint(this.host, this.port);
  final String host;
  final int port;
  @override
  bool operator ==(Object other) => other is Endpoint && other.host == host && other.port == port;
  @override
  int get hashCode => Object.hash(host, port);
  @override
  String toString() => '$host:$port';
}
