import 'dart:async';
import 'dart:convert';

import 'package:rehlsw_core/io.dart' show IoLanSearchNet, IoNetwork;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'ban_store.dart';
import 'feed_auth.dart';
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
    FeedAuth? feedAuth,
    this.portHints = const {},
    this.gameSpyNames = const {},
    DateTime Function()? wallNow,
  }) : cache = MasterCache(env.clock),
       queries = Queries(env),
       _feedAuth = feedAuth ?? appFeedAuth,
       _wallNow = wallNow ?? (() => DateTime.now().toUtc()),
       _lan = lan ?? (env.raw is IoNetwork ? IoLanSearchNet(env.raw as IoNetwork) : null),
       _known = known ?? LanKnown() {
    final meta = remoteBanStore?.loadMeta();
    if (bans != null && (remoteBanlistEnabled?.call() ?? true)) {
      final cached = remoteBanStore?.load();
      if (cached != null && cached.isNotEmpty) {
        final cachedSha = sha256Hex(utf8.encode(cached));
        final metaValid = meta != null && meta.sha256.isNotEmpty && meta.sha256 == cachedSha;
        if (metaValid) {
          _lastRemoteBanUrl = meta.url;
          _lastRemoteBanCheckedUtc = meta.checkedAtUtc;
          _lastRemoteBanEtag = meta.etag;
        }
        bans!.loadRemoteText(cached);
        _lastRemoteBanText = cached;
        _remoteBanLoaded = true;
        _remoteBanPersisted = metaValid;
        if (metaValid && meta.url.isNotEmpty && meta.etag.isNotEmpty) {
          _persistedRemoteBanUrl = meta.url;
          _persistedRemoteBanEtag = meta.etag;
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
  final FeedAuth _feedAuth;
  final DateTime Function() _wallNow;
  final Blacklists? blacklists;
  @override
  final BanList? bans;
  final RemoteBanStore? remoteBanStore;
  final bool Function()? remoteBanlistEnabled;
  final SteamFarmStore? farmStore;
  int _lastRemoteBanRefreshMs = -1;
  bool _remoteBanPersisted = false;
  String _persistedRemoteBanUrl = '';
  String _persistedRemoteBanEtag = '';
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
  Future<bool>? _feedIndexRefreshFuture;
  String _feedIndexRefreshUrl = '';
  bool _feedIndexRefreshForce = false;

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
  late final StaticFeed staticFeed = StaticFeed(env, wallNow: _wallNow, auth: _feedAuth);
  late final InternetLists internet = InternetLists(
    env,
    cache: cache,
    blacklists: blacklists,
    bans: bans,
    feedUrl: '',
    wallNow: _wallNow,
  );

  /// Optional shared A2S challenge cache (wired by ChallengeReusingServerNet for bulk and viewport requeries).
  A2sChallengeCache? challengeCache;

  @override
  void attachChallengeCache(A2sChallengeCache cache) {
    challengeCache = cache;
  }
  late final ClientObserver? _observer = bans == null ? null : ClientObserver(env, bans!, wallNow: _wallNow);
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

  bool _isUnsignedOfficialFeed(String url) =>
      url.isNotEmpty && !_feedAuth.isConfigured && _feedAuth.isOfficialFeedUrl(url);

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
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    final key = steamKeyOf(steamKey?.call());
    final rawFeed = feedUrlOf(feedUrl?.call());
    final feed = _isUnsignedOfficialFeed(rawFeed) ? '' : rawFeed;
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
            wallNow: _wallNow,
          );
    void recordCarrier(ServerRecord f) {
      if (doomCarriers.contains(f.gameKey)) {
        _carrier(f.host, f.port, f.gameKey);
        if (f.queryPort > 0 && f.queryPort != f.port) {
          _carrier(f.host, f.queryPort, f.gameKey);
        }
      }
    }

    final res = await lists.list(
      d,
      status: status,
      progress: progress,
      off: off,
      listed: listed,
      found: found == null
          ? recordCarrier
          : (f) {
              recordCarrier(f);
              found(f);
            },
      sources: sources,
      probeHost: probeHost,
      cancelled: cancelled,
    );
    for (final f in res.rows) {
      recordCarrier(f);
    }
    return res;
  }

  @override
  bool hasFeedGame(String gameKey) {
    final feed = feedUrlOf(feedUrl?.call());
    if (feed.isEmpty || _isUnsignedOfficialFeed(feed) || feed != _feedIndexUrl) return false;
    return _feedGames.contains(gameKey.trim().toLowerCase());
  }

  @override
  DateTime? feedSnapshotUpdated(GameDef d) {
    if (d.onlineSource.contains('valve:') && steamKeyOf(steamKey?.call()).isNotEmpty) {
      return null;
    }
    final feed = feedUrlOf(feedUrl?.call());
    if (feed.isEmpty || _isUnsignedOfficialFeed(feed)) return null;
    return staticFeed.snapshotUpdated(feed, d);
  }

  @override
  Future<bool> refreshFeedIndex({bool force = false}) {
    final feed = feedUrlOf(feedUrl?.call());
    if (_isUnsignedOfficialFeed(feed)) {
      return Future<bool>.value(false);
    }
    if (feed.isEmpty) {
      final changed = _feedGames.isNotEmpty || _feedIndexUrl.isNotEmpty;
      _feedGames = const <String>{};
      _feedIndexUrl = '';
      _lastFeedIndexRefreshMs = -1;
      _feedIndexRefreshFuture = null;
      _feedIndexRefreshUrl = '';
      _feedIndexRefreshForce = false;
      return Future<bool>.value(changed);
    }
    final nowMs = env.clock.nowMs();
    if (!force &&
        _feedIndexUrl == feed &&
        _lastFeedIndexRefreshMs >= 0 &&
        nowMs - _lastFeedIndexRefreshMs < feedIndexRefreshIntervalMs) {
      return Future<bool>.value(false);
    }
    final pending = _feedIndexRefreshFuture;
    if (pending != null && _feedIndexRefreshUrl == feed && (!force || _feedIndexRefreshForce)) {
      return pending;
    }
    late final Future<bool> run;
    run = () async {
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
        if (identical(_feedIndexRefreshFuture, run)) {
          _feedIndexRefreshFuture = null;
          _feedIndexRefreshUrl = '';
          _feedIndexRefreshForce = false;
        }
      }
    }();
    _feedIndexRefreshFuture = run;
    _feedIndexRefreshUrl = feed;
    _feedIndexRefreshForce = force;
    return run;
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
        final meta = remoteBanStore?.loadMeta();
        final cachedSha = sha256Hex(utf8.encode(cached));
        final metaValid = meta != null && meta.sha256.isNotEmpty && meta.sha256 == cachedSha;
        b.loadRemoteText(cached);
        _lastRemoteBanText = cached;
        _remoteBanLoaded = true;
        _remoteBanPersisted = metaValid;
        if (metaValid && meta.url.isNotEmpty && meta.etag.isNotEmpty) {
          _persistedRemoteBanUrl = meta.url;
          _persistedRemoteBanEtag = meta.etag;
          _lastRemoteBanUrl = meta.url;
          _lastRemoteBanCheckedUtc = meta.checkedAtUtc;
          _lastRemoteBanEtag = meta.etag;
          staticFeed.seedBanListCache(meta.url, etag: meta.etag, text: cached);
        } else if (_persistedRemoteBanUrl.isNotEmpty && _persistedRemoteBanEtag.isNotEmpty && metaValid) {
          staticFeed.seedBanListCache(_persistedRemoteBanUrl, etag: _persistedRemoteBanEtag, text: cached);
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
    if (_isUnsignedOfficialFeed(feed)) {
      return false;
    }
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
        final store = remoteBanStore;
        if (store != null && (_remoteBanPersisted || store.save(text))) {
          final metaOk = store.saveMeta(RemoteBanMeta(
            url: feed,
            etag: etag,
            checkedAtUtc: checkedUtc,
            sha256: sha256Hex(utf8.encode(text)),
          ));
          _remoteBanPersisted = metaOk;
          if (metaOk) {
            _persistedRemoteBanUrl = feed;
            _persistedRemoteBanEtag = etag;
          } else {
            _persistedRemoteBanUrl = '';
            _persistedRemoteBanEtag = '';
          }
        }
        return false;
      }
      final parsed = b.parseRemoteText(text);
      final before = b.remoteCount;
      if (before > 0) {
        final incoming = parsed?.count ?? 0;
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
      final after = b.applyParsedRemote(parsed);
      _lastRemoteBanText = text;
      _remoteBanLoaded = true;
      final store = remoteBanStore;
      if (store != null && store.save(text)) {
        final metaOk = store.saveMeta(RemoteBanMeta(
          url: feed,
          etag: etag,
          checkedAtUtc: checkedUtc,
          sha256: sha256Hex(utf8.encode(text)),
        ));
        _remoteBanPersisted = metaOk;
        if (metaOk) {
          _persistedRemoteBanUrl = feed;
          _persistedRemoteBanEtag = etag;
        } else {
          _persistedRemoteBanUrl = '';
          _persistedRemoteBanEtag = '';
        }
      } else {
        _remoteBanPersisted = false;
      }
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
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    if (d.family.isNotEmpty) {
      return internet.requery(
        d,
        eps,
        progress: progress,
        found: found,
        cancelled: cancelled,
        challengeCache: challengeCache,
      );
    }
    final carriers = <GameDef>[
      for (final c in askedAs(env.catalog, d))
        if (c.family.isNotEmpty) c,
    ];
    if (carriers.isEmpty) {
      return internet.requery(
        d,
        eps,
        progress: progress,
        found: found,
        cancelled: cancelled,
        challengeCache: challengeCache,
      );
    }
    final limited = eps.take(5000).toList();
    if (limited.isEmpty || (cancelled?.call() ?? false)) {
      return const <ServerRecord>[];
    }
    final carrierByKey = <String, GameDef>{for (final c in carriers) c.key: c};
    final knownByCarrier = <String, List<Endpoint>>{};
    final unknown = <Endpoint>[];
    for (final ep in limited) {
      final ck = _carrierOf['${ep.host.toLowerCase()}:${ep.port}'];
      if (ck != null && carrierByKey.containsKey(ck)) {
        (knownByCarrier[ck] ??= <Endpoint>[]).add(ep);
      } else {
        unknown.add(ep);
      }
    }
    final out = <ServerRecord>[];
    final answered = <Endpoint>{};
    var askedDone = 0;

    void takeAnswer(GameDef carrier, ServerRecord f) {
      final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
      _carrier(f.host, f.port, carrier.key);
      if (ep.port != f.port) {
        _carrier(ep.host, ep.port, carrier.key);
      }
      if (answered.add(ep)) {
        final shaped = f.copyWith(game: d.name);
        out.add(shaped);
        found?.call(shaped);
      }
    }

    for (final entry in knownByCarrier.entries) {
      if (cancelled?.call() ?? false) break;
      final carrier = carrierByKey[entry.key]!;
      final batch = entry.value;
      final baseAsked = askedDone;
      final got = await internet.requery(
        carrier,
        batch,
        progress: progress == null ? null : (a, n) => progress(baseAsked + a, answered.length),
        found: (f) => takeAnswer(carrier, f),
        cancelled: cancelled,
        challengeCache: challengeCache,
      );
      for (final f in got) {
        takeAnswer(carrier, f);
      }
      askedDone += batch.length;
    }

    var remaining = unknown;
    for (final carrier in carriers) {
      if (remaining.isEmpty || (cancelled?.call() ?? false)) break;
      final baseAsked = askedDone;
      final got = await internet.requery(
        carrier,
        remaining,
        progress: progress == null ? null : (a, n) => progress((baseAsked + a).clamp(0, limited.length), answered.length),
        found: (f) => takeAnswer(carrier, f),
        cancelled: cancelled,
        challengeCache: challengeCache,
      );
      for (final f in got) {
        takeAnswer(carrier, f);
      }
      remaining = <Endpoint>[for (final ep in remaining) if (!answered.contains(ep)) ep];
    }
    return out;
  }

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    if (d.family.isNotEmpty) {
      return internet.viewportRequery(
        d,
        eps,
        found: found,
        cancelled: cancelled,
        challengeCache: challengeCache,
      );
    }
    final udpCarriers = <GameDef>[
      for (final c in askedAs(env.catalog, d))
        if (c.family.isNotEmpty && (queries.families.of(c)?.usesUdp ?? false) && quickFamily(c.family)) c,
    ];
    if (udpCarriers.isEmpty || eps.isEmpty || (cancelled?.call() ?? false)) {
      return const <ServerRecord>[];
    }
    final carrier = udpCarriers.first;
    final eligible = <Endpoint>[
      for (final ep in eps)
        if ((_carrierOf['${ep.host.toLowerCase()}:${ep.port}'] ?? carrier.key) == carrier.key) ep,
    ];
    if (eligible.isEmpty) {
      return const <ServerRecord>[];
    }
    final out = <ServerRecord>[];
    final answered = <Endpoint>{};
    void take(ServerRecord f) {
      final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
      _carrier(f.host, f.port, carrier.key);
      if (ep.port != f.port) {
        _carrier(ep.host, ep.port, carrier.key);
      }
      if (answered.add(ep)) {
        final shaped = f.copyWith(game: d.name);
        out.add(shaped);
        found?.call(shaped);
      }
    }

    final got = await internet.viewportRequery(
      carrier,
      eligible,
      found: take,
      cancelled: cancelled,
      challengeCache: challengeCache,
    );
    for (final f in got) {
      take(f);
    }
    return out;
  }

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
    // Not known yet which carrier this Doom server speaks: probe each candidate in parallel without
    // QueryGate.share collapsing the second carrier into the first, returning as soon as one answers.
    final ip = await env.net.resolve(host, 4000);
    if (ip == null) {
      return null;
    }
    final qp = qport > 0 ? qport : port;
    final ep = Endpoint(ip, qp);
    await env.gate.enter(ep.host, ep.port);
    final done = Completer<ServerRecord?>();
    var remaining = as.length;
    for (final c in as) {
      unawaited(() async {
        ServerRecord? got;
        try {
          final fam = queries.families.of(c);
          if (fam != null) {
            final f = await fam.probe(env, c, ep);
            got = f?.copyWith(port: port, queryPort: qp, gameKey: c.key);
          }
        } on Object {
          got = null;
        }
        if (got != null && !done.isCompleted) {
          _carrier(host, port, c.key);
          if (qport > 0 && qport != port) {
            _carrier(host, qport, c.key);
          }
          done.complete(got);
        } else if (--remaining == 0 && !done.isCompleted) {
          done.complete(null);
        }
      }());
    }
    return done.future;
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
  List<GameDef> _askedAs(GameDef d, String host, int port, {String carrierHint = ''}) {
    final as = askedAs(env.catalog, d);
    if (as.length < 2) {
      if (doomCarriers.contains(d.key)) {
        _carrier(host, port, d.key);
      }
      return as;
    }
    final hint = carrierHint.trim().toLowerCase();
    if (doomCarriers.contains(hint)) {
      _carrier(host, port, hint);
    }
    final known = _carrierOf['${host.toLowerCase()}:$port'];
    final one = as.where((g) => g.key == known).firstOrNull;
    return one == null ? as : [one];
  }

  /// The one game to ask a server of [d] as: a Doom server not asked before is probed once to learn its carrier.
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
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => ServerTracker(
    queries,
    _askedAs(d, host, port, carrierHint: carrierHint).first,
    host,
    port,
    queryPort: qport,
    onPartial: onPartial,
  );

  @override
  void clearMasters() {
    internet.clearMasters();
    staticFeed.clearCache();
  }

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
    void Function(int seconds)? onRetryAfter,
  }) => wardogsServerDetail(
    env,
    serverKey,
    gameName: d.name,
    forceRefresh: forceRefresh,
    onStatus: onStatus,
    onRetryAfter: onRetryAfter,
    wallNow: _wallNow,
  );

  @override
  void evictWardogsDetail(String serverKey) => evictWardogsDetailCache(env, serverKey);

  @override
  bool hasSource(GameDef d) => hasScanSource(env.catalog, d);

  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
    bool includePingSweep = true,
    bool forcePingSweep = false,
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
      includePingSweep: includePingSweep,
      forcePingSweep: forcePingSweep,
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

  @override
  int get lanNetworkEpoch => _search?.networkEpoch ?? 0;
}
