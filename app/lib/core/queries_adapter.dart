import 'dart:async';

import 'package:rehlsw_core/rehlsw_core.dart';
// ignore: implementation_imports
import 'package:rehlsw_core/src/query/goldsrc.dart' show GoldsrcFamily;

import 'server_net.dart';

/// Shared GoldSrc/Source query adapter enabling A2S challenge reuse and `sv_max_queries_sec` rate-limit pacing.
class GoldsrcQueryAdapter {
  GoldsrcQueryAdapter({A2sChallengeCache? challengeCache})
    : challengeCache = challengeCache ?? A2sChallengeCache() {
    goldsrcFamily = GoldsrcFamily(challengeCache: this.challengeCache);
  }

  /// Shared per-endpoint A2S challenge token cache reused across 1-second tracking ticks.
  final A2sChallengeCache challengeCache;

  /// GoldSrc/Source query family wired with [challengeCache].
  late final GoldsrcFamily goldsrcFamily;

  /// Computes the effective single-server poll interval honoring `sv_max_queries_sec` in [rules].
  int pollIntervalMs(List<(String, String)> rules, {int requestedMs = 1000}) {
    final map = <String, String>{for (final (k, v) in rules) k.toLowerCase(): v};
    return effectivePollIntervalMs(map, requestedMs);
  }

  /// Queries live info/players/rules for a GoldSrc/Source server using the shared [challengeCache].
  Future<LiveResult> queryLive(
    QueryEnv env,
    GameDef d,
    String host,
    int port, {
    int queryPort = 0,
    bool rules = true,
    void Function(LiveResult partial)? onPartial,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) {
      return LiveResult();
    }
    final ip = await env.net.resolve(host, 4000);
    if (ip == null || (cancel?.isCancelled ?? false)) {
      return LiveResult();
    }
    final qport = queryPort > 0 ? queryPort : goldsrcFamily.queryPort(d, port);
    final c = LiveContext(env, d, host, ip, port, qport, queryPort, onPartial: onPartial, cancel: cancel)..rules = rules;
    c.sw = Watch(env.clock);
    try {
      final udp = await env.net.udp(ip, qport);
      if (udp != null) {
        c.udp = udp;
        final unreg = cancel?.onCancel(udp.close);
        try {
          if (!c.isCancelled) {
            await goldsrcFamily.live(c);
          }
        } finally {
          unreg?.call();
          udp.close();
        }
      }
    } on PacketError {
      // Partial answers kept.
    }
    if (c.isCancelled) {
      return LiveResult();
    }
    c.res.clean();
    return c.res;
  }

  /// Queries reHLDSWON rules metadata using the shared [challengeCache].
  Future<RehldsWonInfo?> queryRehldsWon(
    QueryEnv env,
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) => a2sRehldsWonInfo(
    env,
    host,
    port,
    tryA2s: tryA2s,
    serverProto: serverProto,
    timeoutMs: timeoutMs,
    challengeCache: challengeCache,
  );
}

/// Single-server tracker for GoldSrc/Source that reuses A2S challenges and respects `sv_max_queries_sec`.
class AdaptiveGoldsrcTracker extends ServerTracker {
  AdaptiveGoldsrcTracker(
    super.q,
    super.d,
    super.host,
    super.port, {
    required this.adapter,
    super.queryPort = 0,
    super.onAnswer,
    super.onPartial,
    this.isPaused,
  });

  final GoldsrcQueryAdapter adapter;
  final bool Function()? isPaused;

  bool _running = false;
  int? _rulesAt;
  Endpoint? _ep;
  Completer<void>? _wake;
  void Function()? _cancelDelay;
  CancelToken? _tickCancel;
  int _lastPollMs = 1000;

  /// Effective poll interval (ms) calculated from the last received server rules.
  int get currentPollIntervalMs => _lastPollMs;

  @override
  bool get on => _running;

  Clock get _clock => q.env.clock;

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    _running = true;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_running) {
      _running = false;
      return;
    }
    _ep = ep;
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true);
    unawaited(_loop());
  }

  @override
  void stop() {
    _running = false;
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
    final ep = _ep;
    _ep = null;
    if (ep != null) {
      q.env.gate.untrack(ep.host, ep.port);
      q.env.wire.track(ep.host, ep.port, false);
    }
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  @override
  void now() {
    _rulesAt = null;
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  Future<void> _loop() async {
    while (_running) {
      if (isPaused?.call() == true) {
        await _sleep(1000);
        continue;
      }
      final at = _clock.nowMs();
      final rules = trackRulesDue(_rulesAt, at);
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final targetHost = _ep?.host ?? host;
      LiveResult res;
      try {
        res = await adapter.queryLive(
          q.env,
          d,
          targetHost,
          port,
          queryPort: queryPort,
          rules: rules,
          cancel: tickCancel,
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_running || tickCancel.isCancelled) return;
                  final cb = onPartial;
                  if (cb == null) return;
                  if (partial.rules.isEmpty && last != null && last!.rules.isNotEmpty) {
                    partial.rules = last!.rules;
                  }
                  if (partial.players.isNotEmpty) {
                    times.see(partial.players);
                  }
                  cb(partial);
                },
        );
      } on Object {
        res = LiveResult();
      }
      if (identical(_tickCancel, tickCancel)) {
        _tickCancel = null;
      }
      if (!_running || tickCancel.isCancelled) {
        return;
      }
      final ep = _ep;
      if (ep != null) {
        q.env.gate.tracking(ep.host, ep.port, _clock.nowMs(), res);
      }
      ticks++;
      final ok = res.info != null;
      if (ok) {
        silentInRow = 0;
        if (rules) {
          _rulesAt = at;
        } else if (res.rules.isEmpty && last != null) {
          res.rules = last!.rules;
        }
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
      }
      final baseWait = trackWaitMs(silentInRow);
      final activeRules = res.rules.isNotEmpty ? res.rules : (last?.rules ?? const <(String, String)>[]);
      _lastPollMs = adapter.pollIntervalMs(activeRules, requestedMs: baseWait);
      onAnswer?.call(res, ok);
      await _sleep(_lastPollMs);
    }
  }

  Future<void> _sleep(int ms) async {
    final w = _wake = Completer<void>();
    final c = _clock;
    if (c is CancellableClock) {
      final (f, cancel) = (c as CancellableClock).delayCancellable(ms);
      _cancelDelay = cancel;
      unawaited(f.then((_) {
        if (!w.isCompleted) w.complete();
      }));
    } else {
      unawaited(c.delay(ms).then((_) {
        if (!w.isCompleted) w.complete();
      }));
    }
    await w.future;
    _cancelDelay = null;
  }
}

/// Single-server tracker for non-GoldSrc game families that honors [isPaused] (e.g. Minimize no traffic / in-game pause).
class PausableServerTracker extends ServerTracker {
  PausableServerTracker(
    super.q,
    super.d,
    super.host,
    super.port, {
    super.queryPort = 0,
    super.onAnswer,
    super.onPartial,
    this.isPaused,
  });

  final bool Function()? isPaused;

  bool _running = false;
  int? _rulesAt;
  Endpoint? _ep;
  Completer<void>? _wake;
  void Function()? _cancelDelay;
  CancelToken? _tickCancel;

  @override
  bool get on => _running;

  Clock get _clock => q.env.clock;

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    _running = true;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_running) {
      _running = false;
      return;
    }
    _ep = ep;
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true);
    unawaited(_loop());
  }

  @override
  void stop() {
    _running = false;
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
    final ep = _ep;
    _ep = null;
    if (ep != null) {
      q.env.gate.untrack(ep.host, ep.port);
      q.env.wire.track(ep.host, ep.port, false);
    }
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  @override
  void now() {
    _rulesAt = null;
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  Future<void> _loop() async {
    while (_running) {
      if (isPaused?.call() == true) {
        await _sleep(1000);
        continue;
      }
      final at = _clock.nowMs();
      final rules = trackRulesDue(_rulesAt, at);
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final targetHost = _ep?.host ?? host;
      LiveResult res;
      try {
        res = await q.track(
          d,
          targetHost,
          port,
          queryPort: queryPort,
          rules: rules,
          cancel: tickCancel,
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_running || tickCancel.isCancelled) return;
                  final cb = onPartial;
                  if (cb == null) return;
                  if (partial.rules.isEmpty && last != null && last!.rules.isNotEmpty) {
                    partial.rules = last!.rules;
                  }
                  if (partial.players.isNotEmpty) {
                    times.see(partial.players);
                  }
                  cb(partial);
                },
        );
      } on Object {
        res = LiveResult();
      }
      if (identical(_tickCancel, tickCancel)) {
        _tickCancel = null;
      }
      if (!_running || tickCancel.isCancelled) {
        return;
      }
      ticks++;
      final ok = res.info != null;
      if (ok) {
        silentInRow = 0;
        if (rules) {
          _rulesAt = at;
        } else if (res.rules.isEmpty && last != null) {
          res.rules = last!.rules;
        }
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
      }
      onAnswer?.call(res, ok);
      await _sleep(trackWaitMs(silentInRow));
    }
  }

  Future<void> _sleep(int ms) async {
    final w = _wake = Completer<void>();
    final c = _clock;
    if (c is CancellableClock) {
      final (f, cancel) = (c as CancellableClock).delayCancellable(ms);
      _cancelDelay = cancel;
      unawaited(f.then((_) {
        if (!w.isCompleted) w.complete();
      }));
    } else {
      unawaited(c.delay(ms).then((_) {
        if (!w.isCompleted) w.complete();
      }));
    }
    await w.future;
    _cancelDelay = null;
  }
}

/// Wraps a [ServerNet] so GoldSrc/Source live queries and tracking reuse A2S challenges and honor `sv_max_queries_sec`.
class ChallengeReusingServerNet implements ServerNet {
  ChallengeReusingServerNet(
    this.inner, {
    GoldsrcQueryAdapter? adapter,
    this.isTrafficPaused,
  }) : adapter = adapter ?? GoldsrcQueryAdapter();

  final ServerNet inner;
  final GoldsrcQueryAdapter adapter;
  final bool Function()? isTrafficPaused;

  @override
  String carrierOf(String host, int port) => inner.carrierOf(host, port);

  @override
  bool canAsk(GameDef? d) => inner.canAsk(d);

  @override
  bool desktopOnly(GameDef? d) => inner.desktopOnly(d);

  @override
  Queries? get queries => inner.queries;

  @override
  BanList? get bans => inner.bans;

  @override
  void clearMasters() => inner.clearMasters();

  @override
  bool hasSource(GameDef d) => inner.hasSource(d);

  @override
  (String, String) get lanKnown => inner.lanKnown;

  @override
  bool get lanNetworkDown => inner.lanNetworkDown;

  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
  }) => inner.lanSearch(games, status: status, found: found, cancelled: cancelled);

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) {
    final env = inner.queryEnv;
    if (env != null && d.family == 'goldsrc') {
      return adapter.queryLive(env, d, host, port, queryPort: qport);
    }
    return inner.live(d, host, port, qport);
  }

  @override
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) => inner.observe(
    rows,
    game: game,
    playerSnaps: playerSnaps,
    steamPlayers: steamPlayers,
    cancelled: cancelled,
    onUpdated: onUpdated,
  );

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) => inner.probe(d, host, port, qport);

  @override
  QueryEnv? get queryEnv => inner.queryEnv;

  @override
  Future<bool> refreshRemoteBanlist({bool force = false}) => inner.refreshRemoteBanlist(force: force);

  @override
  Future<bool> refreshFeedIndex({bool force = false}) => inner.refreshFeedIndex(force: force);

  @override
  bool hasFeedGame(String gameKey) => inner.hasFeedGame(gameKey);

  @override
  Future<RehldsWonInfo?> rehldsWonInfo(
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) {
    final env = inner.queryEnv;
    if (env != null) {
      return adapter.queryRehldsWon(env, host, port, tryA2s: tryA2s, serverProto: serverProto, timeoutMs: timeoutMs);
    }
    return inner.rehldsWonInfo(host, port, tryA2s: tryA2s, serverProto: serverProto, timeoutMs: timeoutMs);
  }

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    bool Function()? cancelled,
  }) => inner.requery(d, eps, progress: progress, cancelled: cancelled);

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
  }) => inner.scan(
    d,
    status: status,
    progress: progress,
    off: off,
    listed: listed,
    found: found,
    sources: sources,
    dropFakes: dropFakes,
    cancelled: cancelled,
  );

  @override
  void setRemoteBanlistEnabled(bool enabled) => inner.setRemoteBanlistEnabled(enabled);

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
  }) {
    final base = inner.tracker(d, host, port, qport, onPartial: onPartial);
    if (base == null) {
      return null;
    }
    final queries = inner.queries;
    if (queries != null) {
      final effective = base.d;
      if (effective.family == 'goldsrc') {
        return AdaptiveGoldsrcTracker(
          queries,
          effective,
          host,
          port,
          adapter: adapter,
          queryPort: qport,
          onPartial: onPartial,
          isPaused: isTrafficPaused,
        );
      }
      return PausableServerTracker(
        queries,
        effective,
        host,
        port,
        queryPort: qport,
        onPartial: onPartial,
        isPaused: isTrafficPaused,
      );
    }
    return base;
  }

  @override
  Traffic? get traffic => inner.traffic;

  @override
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
  }) => inner.wardogsDetail(d, serverKey, forceRefresh: forceRefresh, onStatus: onStatus);
}
