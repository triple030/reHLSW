import 'package:rehlsw_core/io.dart' show IoLanSearchNet, IoNetwork;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'ban_store.dart';
import 'server_net.dart';

export 'server_net.dart';

/// The real network through rehlsw_core.
class CoreNet implements ServerNet {
  CoreNet(
    this.env, {
    this.blacklists,
    this.bans,
    this.remoteBanStore,
    this.remoteBanlistEnabled,
    this.farmStore,
    LanSearchNet? lan,
    LanKnown? known,
    this.steamKey,
    this.feedUrl,
    this.portHints = const {},
    this.gameSpyNames = const {},
    DateTime Function()? wallNow,
  }) : cache = MasterCache(env.clock),
       queries = Queries(env),
       _wallNow = wallNow ?? (() => DateTime.now().toUtc()),
       _lan = lan ?? (env.raw is IoNetwork ? IoLanSearchNet(env.raw as IoNetwork) : null),
       _known = known ?? LanKnown() {
    final meta = remoteBanStore?.loadMeta();
    if (meta != null) {
      _lastRemoteBanUrl = meta.url;
      _lastRemoteBanCheckedUtc = meta.checkedAtUtc;
      _lastRemoteBanEtag = meta.etag;
    }
    if (bans != null && (remoteBanlistEnabled?.call() ?? true)) {
      final cached = remoteBanStore?.load();
      if (cached != null && cached.isNotEmpty) {
        bans!.loadRemoteText(cached);
        _lastRemoteBanText = cached;
        _remoteBanLoaded = true;
        if (meta != null && meta.url.isNotEmpty && meta.etag.isNotEmpty) {
          staticFeed.seedBanListCache(meta.url, etag: meta.etag, text: cached);
        }
      }
    }
  }

  /// Minimum interval between remote banlist HTTP checks (15 minutes).
  static const int remoteBanRefreshIntervalMs = 15 * 60 * 1000;

  /// Minimum interval between static feed index HTTP checks (5 minutes).
  static const int feedIndexRefreshIntervalMs = 5 * 60 * 1000;

  final QueryEnv env;
  final DateTime Function() _wallNow;
  final Blacklists? blacklists;
  @override
  final BanList? bans;
  final RemoteBanStore? remoteBanStore;
  final bool Function()? remoteBanlistEnabled;
  final SteamFarmStore? farmStore;
  int _lastRemoteBanRefreshMs = -1;
  DateTime? _lastRemoteBanCheckedUtc;
  bool _refreshingRemoteBans = false;
  bool _remoteBanLoaded = false;
  int _emptyRemoteStreak = 0;
  String _lastRemoteBanText = '';
  String _lastRemoteBanUrl = '';
  String _lastRemoteBanEtag = '';
  Set<String> _feedGames = const <String>{};
  String _feedIndexUrl = '';
  int _lastFeedIndexRefreshMs = -1;
  bool _refreshingFeedIndex = false;

  /// The saved key (protected store, or REHLSW_STEAM_KEY), read at each scan: a key set in Settings counts at once.
  String Function()? steamKey;

  /// Optional static CDN server list feed URL (REHLSW_STEAM_FEED_URL, saved setting, or defaultSteamFeedUrl).
  String Function()? feedUrl;

  /// Master answers shared by every scan (03 rule 54).
  final MasterCache cache;

  /// One Web API state (pace, brake, budget) for every scan, with local farm-IP persistence.
  late final SteamApi steam = SteamApi(env, wallNow: _wallNow, timeoutMs: 30000)
    ..loadFarms = farmStore?.load
    ..saveFarms = farmStore?.save;
  late final StaticFeed staticFeed = StaticFeed(env, wallNow: _wallNow);
  late final InternetLists internet = InternetLists(env, cache: cache, blacklists: blacklists, bans: bans);
  late final ClientObserver? _observer = bans == null ? null : ClientObserver(env, bans!);
  @override
  final Queries queries;
  @override
  bool canAsk(GameDef? d) => true;

  @override
  bool desktopOnly(GameDef? d) => false;
  final LanSearchNet? _lan;
  final LanKnown _known;
  /// Detection tables of the shipped data (02 rules 79, 80).
  final Map<String, String> portHints, gameSpyNames;
  late final Detector _detector = Detector(queries, portHints: portHints, gameSpyDisplay: gameSpyNames);
  late final LanSearch? _search = _lan == null ? null : LanSearch(env, _lan, known: _known);

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function()? cancelled,
  }) async {
    final key = steamKeyOf(steamKey?.call());
    final feed = feedUrlOf(feedUrl?.call());
    final lists = key.isEmpty && feed.isEmpty && dropFakes
        ? internet
        : InternetLists(
            env,
            cache: cache,
            blacklists: blacklists,
            bans: bans,
            dropFakes: dropFakes,
            steamKey: key,
            steam: steam,
            feedUrl: feed,
            feed: staticFeed,
            feedGames: feed == _feedIndexUrl ? _feedGames : const <String>{},
          );
    return lists.list(d, status: status, progress: progress, off: off, listed: listed, found: found, sources: sources, cancelled: cancelled);
  }

  @override
  bool hasFeedGame(String gameKey) {
    final feed = feedUrlOf(feedUrl?.call());
    if (feed.isEmpty || feed != _feedIndexUrl) return false;
    return _feedGames.contains(gameKey.trim().toLowerCase());
  }

  @override
  Future<bool> refreshFeedIndex({bool force = false}) async {
    final feed = feedUrlOf(feedUrl?.call());
    if (feed.isEmpty) {
      final changed = _feedGames.isNotEmpty || _feedIndexUrl.isNotEmpty;
      _feedGames = const <String>{};
      _feedIndexUrl = '';
      _lastFeedIndexRefreshMs = -1;
      return changed;
    }
    final nowMs = env.clock.nowMs();
    if (!force &&
        _feedIndexUrl == feed &&
        _lastFeedIndexRefreshMs >= 0 &&
        nowMs - _lastFeedIndexRefreshMs < feedIndexRefreshIntervalMs) {
      return false;
    }
    if (_refreshingFeedIndex) return false;
    _refreshingFeedIndex = true;
    try {
      final got = await staticFeed.fetchIndex(feed, forceRefresh: force);
      final currentFeed = feedUrlOf(feedUrl?.call());
      if (currentFeed != feed) {
        if (currentFeed.isEmpty) {
          final had = _feedGames.isNotEmpty || _feedIndexUrl.isNotEmpty;
          _feedGames = const <String>{};
          _feedIndexUrl = '';
          _lastFeedIndexRefreshMs = -1;
          return had;
        }
        return false;
      }
      _lastFeedIndexRefreshMs = env.clock.nowMs();
      if (got == null) return false;
      final next = Set<String>.unmodifiable(got);
      final changed = _feedIndexUrl != feed || _feedGames.length != next.length || !_feedGames.containsAll(next);
      _feedIndexUrl = feed;
      _feedGames = next;
      return changed;
    } on Object {
      return false;
    } finally {
      _refreshingFeedIndex = false;
    }
  }

  @override
  void setRemoteBanlistEnabled(bool enabled) {
    final b = bans;
    if (b == null) return;
    if (!enabled) {
      b.clearRemote();
      _remoteBanLoaded = false;
      _emptyRemoteStreak = 0;
      return;
    }
    if (!_remoteBanLoaded || b.remoteCount == 0) {
      final cached = remoteBanStore?.load();
      if (cached != null && cached.isNotEmpty) {
        b.loadRemoteText(cached);
        _lastRemoteBanText = cached;
        _remoteBanLoaded = true;
        if (_lastRemoteBanUrl.isNotEmpty && _lastRemoteBanEtag.isNotEmpty) {
          staticFeed.seedBanListCache(_lastRemoteBanUrl, etag: _lastRemoteBanEtag, text: cached);
        }
      }
    }
  }

  @override
  Future<bool> refreshRemoteBanlist({bool force = false}) async {
    final b = bans;
    if (b == null) return false;
    if (!(remoteBanlistEnabled?.call() ?? true)) {
      final had = b.remoteCount > 0;
      b.clearRemote();
      _remoteBanLoaded = false;
      return had;
    }
    final feed = feedUrlOf(feedUrl?.call());
    if (feed.isEmpty) {
      final had = b.remoteCount > 0;
      b.clearRemote();
      _remoteBanLoaded = false;
      return had;
    }
    final nowMs = env.clock.nowMs();
    final nowUtc = _wallNow().toUtc();
    if (!force && _lastRemoteBanUrl == feed) {
      if (_lastRemoteBanRefreshMs >= 0 && nowMs - _lastRemoteBanRefreshMs < remoteBanRefreshIntervalMs) {
        return false;
      }
      final lastUtc = _lastRemoteBanCheckedUtc;
      if (lastUtc != null) {
        final elapsedMs = nowUtc.difference(lastUtc).inMilliseconds;
        if (elapsedMs >= 0 && elapsedMs < remoteBanRefreshIntervalMs) {
          return false;
        }
      }
    }
    if (_refreshingRemoteBans) return false;
    _refreshingRemoteBans = true;
    try {
      if (staticFeed.banListEtag(feed) == null &&
          _lastRemoteBanUrl == feed &&
          _lastRemoteBanEtag.isNotEmpty &&
          _lastRemoteBanText.isNotEmpty) {
        staticFeed.seedBanListCache(feed, etag: _lastRemoteBanEtag, text: _lastRemoteBanText);
      }
      final text = await staticFeed.fetchBanList(feed);
      final checkedUtc = _wallNow().toUtc();
      _lastRemoteBanRefreshMs = env.clock.nowMs();
      _lastRemoteBanUrl = feed;
      if (text == null) return false;
      final etag = staticFeed.banListEtag(feed) ?? '';
      if (text == _lastRemoteBanText && _remoteBanLoaded) {
        _emptyRemoteStreak = 0;
        _lastRemoteBanCheckedUtc = checkedUtc;
        _lastRemoteBanEtag = etag;
        remoteBanStore?.saveMeta(RemoteBanMeta(url: feed, etag: etag, checkedAtUtc: checkedUtc));
        return false;
      }
      final before = b.remoteCount;
      if (before > 0) {
        final incoming = BanList(null, now: b.now).loadRemoteText(text);
        if (incoming == 0) {
          _emptyRemoteStreak++;
          if (_emptyRemoteStreak < 2) {
            return false;
          }
        }
      }
      _emptyRemoteStreak = 0;
      _lastRemoteBanCheckedUtc = checkedUtc;
      _lastRemoteBanEtag = etag;
      remoteBanStore?.saveMeta(RemoteBanMeta(url: feed, etag: etag, checkedAtUtc: checkedUtc));
      final after = b.loadRemoteText(text);
      _lastRemoteBanText = text;
      _remoteBanLoaded = true;
      remoteBanStore?.save(text);
      return after != before || after > 0;
    } on Object {
      return false;
    } finally {
      _refreshingRemoteBans = false;
    }
  }

  @override
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) async {
    final obs = _observer;
    if (obs == null) return null;
    return obs.run(rows, game: game, playerSnaps: playerSnaps, steamPlayers: steamPlayers, cancelled: cancelled, onUpdated: onUpdated);
  }

  @override
  Future<List<ServerRecord>> requery(GameDef d, List<Endpoint> eps, {ProbeProgress? progress, bool Function()? cancelled}) =>
      internet.requery(d, eps, progress: progress, cancelled: cancelled);

  /// Add a game (08 G53, 02 rule 80a): every answer of the one address with its family.
  Future<List<(ServerRecord, String)>> detectAll(String host, int port) => _detector.detectAll(host, port);

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) async {
    if (d == null) {
      return _detector.detect(host, port, queryPort: qport);
    }
    final as = _askedAs(d, host, port);
    if (as.length == 1) {
      return queries.probeServer(as.first, host, port, queryPort: qport);
    }
    // not known yet which carrier this Doom server speaks: both are asked, the one that answers is kept
    final got = await Future.wait([for (final c in as) queries.probeServer(c, host, port, queryPort: qport)]);
    for (var i = 0; i < got.length; i++) {
      if (got[i] != null) {
        _carrier(host, port, as[i].key);
        return got[i];
      }
    }
    return null;
  }

  // Doom and Doom II are asked through Odamex or Zandronum (03 rule 20a): the carrier that answered an address
  final Map<String, String> _carrierOf = <String, String>{};

  /// The Doom carrier that answered an address, '' when not known (07 J13b).
  @override
  String carrierOf(String host, int port) => _carrierOf['${host.toLowerCase()}:$port'] ?? '';

  void _carrier(String host, int port, String key) {
    if (_carrierOf.length >= 4000) {
      _carrierOf.remove(_carrierOf.keys.first);
    }
    _carrierOf['${host.toLowerCase()}:$port'] = key;
  }

  /// The games to ask a server of [d] as: the carrier known for the address alone, else every candidate.
  List<GameDef> _askedAs(GameDef d, String host, int port) {
    final as = askedAs(env.catalog, d);
    if (as.length < 2) {
      return as;
    }
    final known = _carrierOf['${host.toLowerCase()}:$port'];
    final one = as.where((g) => g.key == known).firstOrNull;
    return one == null ? as : [one];
  }

  /// The one game to ask a server of [d] as; a Doom server not asked before is probed once to learn its carrier.
  Future<GameDef> _askedAsOne(GameDef d, String host, int port, int qport) async {
    var as = _askedAs(d, host, port);
    if (as.length > 1) {
      await probe(d, host, port, qport);
      as = _askedAs(d, host, port);
    }
    return as.first;
  }

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async => queries.live(await _askedAsOne(d, host, port, qport), host, port, queryPort: qport);

  @override
  ServerTracker? tracker(GameDef d, String host, int port, int qport, {void Function(LiveResult partial)? onPartial}) =>
      ServerTracker(queries, _askedAs(d, host, port).first, host, port, queryPort: qport, onPartial: onPartial);

  @override
  void clearMasters() => internet.clearMasters();

  @override
  Traffic? get traffic => env.traffic;

  @override
  QueryEnv get queryEnv => env;

  @override
  Future<RehldsWonInfo?> rehldsWonInfo(
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) => a2sRehldsWonInfo(env, host, port, tryA2s: tryA2s, serverProto: serverProto, timeoutMs: timeoutMs);

  @override
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
  }) => wardogsServerDetail(env, serverKey, gameName: d.name, forceRefresh: forceRefresh, onStatus: onStatus);

  @override
  bool hasSource(GameDef d) => hasScanSource(env.catalog, d);

  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
  }) async {
    final s = _search;
    if (s == null) {
      return const [];
    }
    // the own networks and masks are read before each search: without them no sweep and no subnet broadcast would run
    final l = _lan;
    if (l is IoLanSearchNet) {
      await l.refresh();
    }
    if (cancelled?.call() ?? false) {
      return const [];
    }
    final got = await s.search(
      games,
      status: status,
      cancelled: cancelled,
      found: (row) {
        _learn(row);
        found?.call(row);
      },
    );
    got.forEach(_learn);
    // the rows of this search only: the search's table keeps every row ever found, a server gone would stay (05 L24)
    return got;
  }

  /// A LAN answer of a Doom carrier: later single queries of that address go the same way.
  void _learn(ServerRecord row) {
    final d = env.catalog.byName(row.game);
    if (d != null && doomCarriers.contains(d.key)) {
      _carrier(row.host, row.port, d.key);
    }
  }

  @override
  (String, String) get lanKnown => (_known.hostsSetting, _known.serversSetting);

  @override
  bool get lanNetworkDown => _lan != null && _lan.networks().isEmpty;
}
