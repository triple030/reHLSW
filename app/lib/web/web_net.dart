import 'package:rehlsw_core/rehlsw_core.dart';

import '../core/host_caps.dart' show needsDesktopNote;
import '../core/server_net.dart';
import 'web_links.dart' show hasSteamFeed, hasWebFeed, webClassicFeeds;

/// The rows of one feed file and when they came. The query port of one server can be the game port of the next one on the
/// same host, so each kind of port has its own map.
class _Snapshot {
  _Snapshot(this.at, Iterable<ServerRecord> rows) {
    for (final f in rows) {
      byGame.putIfAbsent('${f.host}:${f.port}', () => f);
      byQuery.putIfAbsent('${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}', () => f);
    }
  }

  final int at;
  final Map<String, ServerRecord> byGame = <String, ServerRecord>{};
  final Map<String, ServerRecord> byQuery = <String, ServerRecord>{};
}

/// One running request of a feed file and who waits for it. A waiter without a function never gives up.
class _Asking {
  final List<bool Function()?> waiters = <bool Function()?>[];
  late final Future<_Snapshot?> answer;

  bool get abandoned => waiters.every((w) => w != null && w());
}

/// The network of the web version: Steam games out of the static feed, WARDOGS from its own service. A page sends no UDP, so
/// no server is asked itself: a single server is looked up in the feed of its game.
class WebNet extends ServerNet {
  WebNet(this.env, {this.blacklists, this.bans, required this.feedUrl, required this.remoteBanlistEnabled, StaticFeed? feed})
    : _feed = feed ?? StaticFeed(env),
      _cache = MasterCache(env.clock);

  static const int remoteBanRefreshIntervalMs = 15 * 60 * 1000;
  static const int feedIndexRefreshIntervalMs = 5 * 60 * 1000;

  /// How long single lookups use a feed file before it is asked for again.
  static const int lookupMs = 2 * 60 * 1000;

  /// How long they go on with it when a newer one cannot be had.
  static const int staleMs = 10 * 60 * 1000;

  final QueryEnv env;
  final Blacklists? blacklists;

  @override
  BanList? bans;

  /// Replaces the in-memory ban list and discards any in-flight remote ban list request.
  void resetBans(BanList? next) {
    _banGeneration++;
    bans = next;
    _bansAt = -1;
    _bansFrom = '';
    _banUrl = '';
  }

  /// The feed address in use; '' when it is switched off.
  final String Function() feedUrl;
  final bool Function() remoteBanlistEnabled;
  final StaticFeed _feed;
  final MasterCache _cache;

  /// By feed address and game key.
  final Map<(String, String), _Snapshot> _snapshots = <(String, String), _Snapshot>{};
  final Map<(String, String), _Asking> _asking = <(String, String), _Asking>{};

  /// Grows with [clearMasters]: an answer asked for before it is not kept.
  int _generation = 0;
  int _bansAt = -1;
  String _bansFrom = '';

  /// Grows when the shared ban list is switched off or its address changes: an answer asked for before it is not used.
  int _banGeneration = 0;
  String _banUrl = '';

  /// The [_banGeneration] of the running ban list request; -1 when none runs.
  int _askingBans = -1;

  /// Dynamically discovered feed game keys from `index.json.gz`; null before first successful load.
  Set<String>? _feedGames;
  String _indexFrom = '';
  int _indexAt = -1;
  int _indexGen = 0;
  int _askingIndex = -1;

  Set<String>? get _activeFeedGames => _feedGames != null && _indexFrom == feedUrl() ? _feedGames : null;

  @override
  bool canAsk(GameDef? d) => hasWebFeed(d, feedGames: _activeFeedGames) && feedUrl().isNotEmpty;

  @override
  bool desktopOnly(GameDef? d) => d != null && d.key != 'wardogs' && !hasWebFeed(d, feedGames: _activeFeedGames);

  @override
  bool hasFeedGame(String gameKey) {
    if (feedUrl().isEmpty) {
      return false;
    }
    return (_activeFeedGames ?? webClassicFeeds).contains(gameKey.trim().toLowerCase());
  }

  @override
  DateTime? feedSnapshotUpdated(GameDef d) {
    final url = feedUrl();
    if (url.isEmpty) {
      return null;
    }
    return _feed.snapshotUpdated(url, d);
  }

  @override
  Future<bool> refreshFeedIndex({bool force = false}) async {
    final url = feedUrl();
    if (url.isEmpty) {
      _indexGen++;
      final had = _feedGames != null;
      _feedGames = null;
      _indexFrom = '';
      _indexAt = -1;
      return had;
    }
    if (url != _indexFrom) {
      _indexGen++;
    }
    if (_askingIndex == _indexGen) {
      return false;
    }
    final now = env.clock.nowMs();
    if (!force && _indexAt >= 0 && _indexFrom == url && now - _indexAt < feedIndexRefreshIntervalMs) {
      return false;
    }
    final generation = _askingIndex = _indexGen;
    try {
      final got = await _feed.fetchIndex(url, forceRefresh: force, includeWebGames: true);
      if (got == null || generation != _indexGen || url != feedUrl()) {
        return false;
      }
      final prev = _feedGames;
      final next = Set<String>.unmodifiable(got);
      final changed = prev == null || _indexFrom != url || prev.length != next.length || !prev.containsAll(next);
      _indexAt = env.clock.nowMs();
      _indexFrom = url;
      _feedGames = next;
      return changed;
    } finally {
      if (_askingIndex == generation) {
        _askingIndex = -1;
      }
    }
  }

  bool _rowAllowed(GameDef d, ServerRecord f) {
    if (listKeeps(env.catalog, d, f)) {
      return true;
    }
    // Compact static-feed rows omit UDP rule keys (e.g. gamename/protocol) used by Q3/NetQuake matching.
    if (!hasSteamFeed(d) && (d.family == 'nq' || d.family == 'q3') && f.raw != null) {
      final best = env.catalog.byRules(f.raw);
      return best == null || best.key == d.key;
    }
    return false;
  }

  /// The rows of [got] this game shows, and the blacklisted ones among them. With [dropFakes] those leave the rows.
  ({List<ServerRecord> rows, List<FakeEntry> fakes}) acceptedRows(GameDef d, List<ServerRecord> got, {required bool dropFakes}) {
    final seen = <String>{};
    final rows = <ServerRecord>[];
    final fakes = <FakeEntry>[];
    for (final f in got) {
      if (!targetOk(f.host, f.port) || (f.queryPort > 0 && !targetOk(f.host, f.queryPort)) || !_rowAllowed(d, f) || !seen.add('${f.host}:${f.port}')) {
        continue;
      }
      final why = bans?.isAllowed(f.host, f.port) == true ? null : blacklists?.whyRecord(f.appId, f);
      if (why != null) {
        fakes.add(FakeEntry(fakeItemOf(f, family: d.family), why));
      }
      if (why == null || !dropFakes) {
        rows.add(f);
      }
    }
    return (rows: rows, fakes: fakes);
  }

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
    if (d.key == 'wardogs') {
      return InternetLists(env, cache: _cache, blacklists: blacklists, bans: bans, dropFakes: dropFakes, feedUrl: '')
          .list(d, status: status, progress: progress, off: off, listed: listed, found: found, sources: sources, cancelled: cancelled);
    }
    if (desktopOnly(d)) {
      return InternetResult(const [], note: needsDesktopNote);
    }
    final sourceName = hasSteamFeed(d) ? 'Steam' : 'reHLSW Master';
    if (off.any((s) => s.toLowerCase() == sourceName.toLowerCase())) {
      return InternetResult(const [], sources: <SourceSeen>[SourceSeen(sourceName, 0, 'off')]);
    }
    final url = feedUrl();
    if (url.isEmpty) {
      return InternetResult(const [], note: 'Built-in feed disabled. Clear to restore default.');
    }
    sources?.call(<SourceSeen>[SourceSeen(sourceName, 0, 'querying')]);
    final generation = _generation;
    final got = await _feed.fetch(url, d, forceRefresh: true, cancelled: cancelled);
    if (cancelled?.call() ?? false) {
      return InternetResult(const []);
    }
    if (got == null) {
      if (_feed.lastStop.startsWith('not found')) {
        return InternetResult(const [], note: needsDesktopNote);
      }
      throw StateError('Feed: ${_feed.lastStop}');
    }
    final (:rows, :fakes) = acceptedRows(d, got, dropFakes: dropFakes);
    if (generation == _generation) {
      _snapshots[(url, d.key)] = _Snapshot(env.clock.nowMs(), rows);
    }
    return InternetResult(
      rows,
      leftOut: dropFakes ? fakes.length : 0,
      fakeLog: dropFakes ? fakes : const <FakeEntry>[],
      sources: [SourceSeen(sourceName, rows.length + (dropFakes ? fakes.length : 0), 'backend', fakes.length)],
    );
  }

  /// The feed file of [d], one request for every lookup of the next minutes; null when it cannot be had. The request is
  /// called off when everybody who waits for it is [cancelled].
  Future<_Snapshot?> _snapshot(GameDef d, {bool Function()? cancelled}) {
    final url = feedUrl();
    final key = (url, d.key);
    final have = _snapshots[key];
    if (have != null && env.clock.nowMs() - have.at < lookupMs) {
      return Future<_Snapshot?>.value(have);
    }
    final running = _asking[key];
    if (running != null && !running.abandoned) {
      running.waiters.add(cancelled);
      return running.answer;
    }
    final a = _asking[key] = _Asking()..waiters.add(cancelled);
    return a.answer = _ask(a, key, d, have);
  }

  Future<_Snapshot?> _ask(_Asking a, (String, String) key, GameDef d, _Snapshot? have) async {
    final generation = _generation;
    try {
      final got = await _feed.fetch(key.$1, d, forceRefresh: true, cancelled: () => a.abandoned);
      if (generation != _generation) {
        // cleared meanwhile: this answer is of before
        return a.abandoned ? null : await _snapshot(d, cancelled: () => a.abandoned);
      }
      if (got != null) {
        return _snapshots[key] = _Snapshot(env.clock.nowMs(), acceptedRows(d, got, dropFakes: false).rows);
      }
      return have != null && env.clock.nowMs() - have.at < staleMs ? have : null;
    } finally {
      if (identical(_asking[key], a)) {
        // ignore: unawaited_futures
        _asking.remove(key);
      }
    }
  }

  Future<ServerRecord?> _lookUp(GameDef? d, String host, int port, int qport) async {
    if (d == null || !canAsk(d)) {
      return null;
    }
    if (v4Bytes(host) == null) {
      // the feed has addresses only, and a page cannot look a name up: nothing is known about this server
      throw StateError('No address for $host');
    }
    final s = await _snapshot(d);
    if (s == null) {
      throw StateError('Feed: ${_feed.lastStop}');
    }
    return s.byGame['$host:$port'] ?? (qport > 0 ? s.byQuery['$host:$qport'] : null) ?? s.byQuery['$host:$port'];
  }

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) => _lookUp(d, host, port, qport);

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async => LiveResult()..info = await _lookUp(d, host, port, qport);

  /// The rows at [eps] (query addresses) out of one snapshot. Where a port is the query port of one server and the game
  /// port of another, both are given: the caller knows its rows by their game port.
  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    if (!canAsk(d)) {
      throw StateError(needsDesktopNote);
    }
    if (cancelled?.call() ?? false) {
      return const <ServerRecord>[];
    }
    final s = await _snapshot(d, cancelled: cancelled);
    if (cancelled?.call() ?? false) {
      return const <ServerRecord>[];
    }
    if (s == null) {
      throw StateError('Feed: ${_feed.lastStop}');
    }
    final out = Set<ServerRecord>.identity();
    var answered = 0;
    for (final e in eps) {
      final key = '${e.host}:${e.port}';
      final q = s.byQuery[key], g = s.byGame[key];
      if (q != null && out.add(q)) {
        found?.call(q);
      }
      if (g != null && out.add(g)) {
        found?.call(g);
      }
      if (q != null || g != null) {
        answered++;
      }
    }
    progress?.call(eps.length, answered);
    return out.toList();
  }

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) async => const <ServerRecord>[];

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => null;

  @override
  void clearMasters() {
    _generation++;
    _feed.clearCache();
    _cache.clear();
    _snapshots.clear();
    _asking.clear();
  }

  @override
  void setRemoteBanlistEnabled(bool enabled) {
    if (!enabled) {
      _banGeneration++;
      bans?.clearRemote();
      _bansAt = -1;
    }
  }

  @override
  Future<bool> refreshRemoteBanlist({bool force = false}) async {
    final b = bans;
    if (b == null) {
      return false;
    }
    final url = feedUrl();
    if (url != _banUrl) {
      _banUrl = url;
      _banGeneration++;
    }
    if (url.isEmpty || !remoteBanlistEnabled()) {
      _banGeneration++;
      final had = b.remoteCount > 0;
      b.clearRemote();
      _bansAt = -1;
      return had;
    }
    if (_askingBans == _banGeneration) {
      return false;
    }
    final now = env.clock.nowMs();
    if (!force && _bansAt >= 0 && _bansFrom == url && now - _bansAt < remoteBanRefreshIntervalMs) {
      return false;
    }
    final generation = _askingBans = _banGeneration;
    try {
      final text = await _feed.fetchBanList(url);
      if (text == null || generation != _banGeneration || url != feedUrl() || !remoteBanlistEnabled()) {
        return false;
      }
      _bansAt = env.clock.nowMs();
      _bansFrom = url;
      final before = b.remoteCount;
      return b.loadRemoteText(text) > 0 || before > 0;
    } finally {
      if (_askingBans == generation) {
        _askingBans = -1;
      }
    }
  }

  @override
  Traffic? get traffic => env.traffic;

  @override
  QueryEnv? get queryEnv => env;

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
  }) async => const <ServerRecord>[];

  @override
  (String, String) get lanKnown => ('', '');

  @override
  bool get lanNetworkDown => false;
}
