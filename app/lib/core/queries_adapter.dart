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
    UdpLink? udp,
    String? resolvedIp,
    void Function(LiveResult partial)? onPartial,
    void Function(LiveDiag diag)? onDiag,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) {
      return LiveResult();
    }
    final ip = (resolvedIp != null && resolvedIp.isNotEmpty) ? resolvedIp : await env.net.resolve(host, 4000);
    if (ip == null || (cancel?.isCancelled ?? false)) {
      if (ip == null && !(cancel?.isCancelled ?? false) && DebugLog.enabled) {
        final diag = LiveDiag(
          game: d.key,
          host: host,
          port: port,
          ok: false,
          rttMs: 0,
          reportedPingMs: 0,
        );
        if (onDiag != null) {
          onDiag(diag);
        } else {
          DebugLog.log('live', 'game=${d.key} $host:$port miss ping=0ms info=no players=0 rules=0 chal=none burstPkts=0 rtt=0ms reason=resolve');
        }
      }
      return LiveResult();
    }
    final qport = queryPort > 0 ? queryPort : goldsrcFamily.queryPort(d, port);
    if (DebugLog.enabled) {
      env.wire.noteGame(ip, qport, d.key);
    }
    final c = LiveContext(env, d, host, ip, port, qport, queryPort, onPartial: onPartial, onDiag: onDiag, cancel: cancel)..rules = rules;
    c.sw = Watch(env.clock);
    try {
      final owned = udp == null;
      final link = udp ?? await env.net.udp(ip, qport);
      if (link != null) {
        c.udp = link;
        c.sw.restart();
        final unreg = cancel?.onCancel(link.close);
        try {
          if (!c.isCancelled) {
            await goldsrcFamily.live(c);
          }
        } finally {
          unreg?.call();
          if (owned) {
            link.close();
          }
        }
      } else if (DebugLog.enabled) {
        final diag = LiveDiag(
          game: d.key,
          host: host,
          port: port,
          ok: false,
          rttMs: 0,
          reportedPingMs: 0,
        );
        if (onDiag != null) {
          onDiag(diag);
        } else {
          DebugLog.log('live', 'game=${d.key} $host:$port miss ping=0ms info=no players=0 rules=0 chal=none burstPkts=0 rtt=0ms reason=udp_null');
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

/// Compact delta + 30 s summary logger for active 1-second server trackers.
class _LiveLogTracker {
  _LiveLogTracker(this.game, this.host, this.port, {required this.goldsrc});

  static const int summaryIntervalMs = 30000;
  static const int _rollingCap = 16;
  static const int _winRttCap = 64;

  final String game;
  final String host;
  final int port;
  final bool goldsrc;

  int _ticks = 0;
  int _ok = 0;
  int _miss = 0;
  int _winStartMs = -1;
  int _winTicks = 0;
  int _winOk = 0;
  int _winMiss = 0;
  final List<int> _winRtts = <int>[];
  final List<int> _rollingRtts = <int>[];
  bool? _lastOk;
  String _lastChal = '';
  int _lastPlayers = -1;
  int _lastBots = -1;
  String _lastMap = '';

  static int _medianOf(List<int> values) {
    if (values.isEmpty) return 0;
    final copy = List<int>.of(values)..sort();
    return copy[copy.length >> 1];
  }

  void record(LiveDiag d, int nowMs) {
    if (!DebugLog.enabled) return;
    _ticks++;
    _winTicks++;
    if (_winStartMs < 0) _winStartMs = nowMs;
    if (d.ok) {
      _ok++;
      _winOk++;
      if (_winRtts.length < _winRttCap) {
        _winRtts.add(d.rttMs);
      }
    } else {
      _miss++;
      _winMiss++;
    }
    final rollingMed = _rollingRtts.length >= 3 ? _medianOf(_rollingRtts) : 0;
    final chalTrigger = goldsrc
        ? (d.chal == 'fresh' || d.chal == 'rotated' || (_lastChal.isNotEmpty && d.chal != _lastChal))
        : false;
    final rttSpike = d.ok && (d.rttMs >= 500 || (rollingMed > 0 && d.rttMs >= rollingMed * 3));
    final stateFlip = _lastOk != null && _lastOk != d.ok;
    final contentChanged = d.ok && (d.players != _lastPlayers || d.bots != _lastBots || d.rawMap != _lastMap);
    final shouldLog = _ticks == 1 || stateFlip || chalTrigger || contentChanged || d.partialWithoutInfo || rttSpike;

    if (shouldLog) {
      DebugLog.log('live', d.format(includeGoldsrcFields: goldsrc));
    }

    if (d.ok) {
      if (_rollingRtts.length >= _rollingCap) {
        _rollingRtts.removeAt(0);
      }
      _rollingRtts.add(d.rttMs);
      _lastPlayers = d.players;
      _lastBots = d.bots;
      _lastMap = d.rawMap;
    }
    _lastOk = d.ok;
    _lastChal = d.chal;

    if (_winTicks > 0 && nowMs - _winStartMs >= summaryIntervalMs) {
      _emitSummary();
      _winStartMs = nowMs;
      _winTicks = 0;
      _winOk = 0;
      _winMiss = 0;
      _winRtts.clear();
    }
  }

  void _emitSummary() {
    var rttMin = 0;
    var rttMax = 0;
    final rttMed = _medianOf(_winRtts);
    if (_winRtts.isNotEmpty) {
      rttMin = _winRtts.first;
      rttMax = _winRtts.first;
      for (final v in _winRtts) {
        if (v < rttMin) rttMin = v;
        if (v > rttMax) rttMax = v;
      }
    }
    DebugLog.log(
      'live',
      'summary game=$game $host:$port ticks=$_winTicks ok=$_winOk miss=$_winMiss '
      'rttMin=${rttMin}ms rttMed=${rttMed}ms rttMax=${rttMax}ms',
    );
  }

  void stop() {
    if (!DebugLog.enabled) return;
    DebugLog.log('live', 'stop game=$game $host:$port ticks=$_ticks ok=$_ok miss=$_miss');
  }
}

int _trackerWaitMs(int silentInRow) => trackWaitMs(silentInRow);

final RegExp _bareProtoVersionRx = RegExp(r'^\(?P\d+\)?$');

List<(String, String)> _mergeTrackerRules(
  List<(String, String)> prev,
  List<(String, String)> updates,
) {
  if (prev.isEmpty) return updates;
  if (updates.isEmpty) return prev;
  final byLower = <String, (String, String)>{
    for (final (k, v) in updates) k.toLowerCase(): (k, v),
  };
  final seen = <String>{};
  final merged = <(String, String)>[];
  for (final (k, v) in prev) {
    final kl = k.toLowerCase();
    final upd = byLower[kl];
    if (upd != null) {
      merged.add((k, upd.$2));
      seen.add(kl);
    } else {
      merged.add((k, v));
    }
  }
  for (final (k, v) in updates) {
    if (seen.add(k.toLowerCase())) {
      merged.add((k, v));
    }
  }
  return merged;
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

  /// Minimum poll interval (ms) for HTTPS-only live trackers (above core's 8000 ms cache TTL).
  static const int httpsLiveMinWaitMs = 10000;

  /// Minimum quiet gap (ms) between consecutive GoldSrc live bursts to respect ReHLDS sv_max_queries_sec.
  static const int minLiveBurstGapMs = 700;

  bool _running = false;
  int _gen = 0;
  int _tickSeq = 0;
  bool _rebindUdp = false;
  int? _rulesAt;
  int? _nextRulesDueMs;
  int _rulesMissStreak = 0;
  Endpoint? _ep;
  UdpLink? _udp;
  _LiveLogTracker? _liveLog;
  Completer<void>? _wake;
  void Function()? _cancelDelay;
  CancelToken? _tickCancel;
  int _lastPollMs = 1000;

  /// Effective poll interval (ms) calculated from the last received server rules.
  int get currentPollIntervalMs => _lastPollMs;

  @override
  bool get on => _running;

  Clock get _clock => q.env.clock;

  void _closeUdp() {
    final u = _udp;
    _udp = null;
    u?.close();
  }

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    _running = true;
    final gen = ++_gen;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_running || gen != _gen) {
      if (gen == _gen) {
        _running = false;
      }
      return;
    }
    _ep = ep;
    _rulesAt = null;
    _nextRulesDueMs = null;
    _rulesMissStreak = 0;
    resetPlayerCarry();
    _liveLog = _LiveLogTracker(d.key, ep.host, port, goldsrc: true);
    if (DebugLog.enabled) {
      DebugLog.log('live', 'start ${ep.host}:$port qport=${ep.port} game=${d.key}');
    }
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true, game: d.key);
    unawaited(_loop(gen));
  }

  @override
  void stop() {
    _running = false;
    _gen++;
    _rebindUdp = false;
    resetPlayerCarry();
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
    _closeUdp();
    final ep = _ep;
    _ep = null;
    final ll = _liveLog;
    _liveLog = null;
    if (ep != null) {
      ll?.stop();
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
    _nextRulesDueMs = null;
    _rulesMissStreak = 0;
    if (_tickCancel == null) {
      _closeUdp();
    } else {
      _rebindUdp = true;
    }
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  Future<UdpLink?> _prepareUdp(int gen) async {
    if (!_running || gen != _gen) {
      return null;
    }
    final fam = q.families.of(d);
    final ep = _ep;
    if (fam == null || !fam.usesUdp || ep == null) {
      return null;
    }
    if (_rebindUdp) {
      _rebindUdp = false;
      _closeUdp();
    }
    var u = _udp;
    if (u != null) {
      if (u is ReusableUdpLink) {
        final ru = u as ReusableUdpLink;
        if (!ru.isAlive) {
          u.close();
          _udp = null;
          u = null;
        } else {
          ru.drain();
        }
      }
    }
    if (u == null && _running && gen == _gen) {
      u = await q.env.net.udp(ep.host, ep.port);
      if (!_running || gen != _gen) {
        u?.close();
        return null;
      }
      _udp = u;
    }
    return u;
  }

  Future<void> _loop(int gen) async {
    while (_running && gen == _gen) {
      if (isPaused?.call() == true) {
        await _sleep(1000);
        continue;
      }
      final at = _clock.nowMs();
      final tickSeq = ++_tickSeq;
      final rules = _rulesAt == null ||
          (_nextRulesDueMs != null ? at >= _nextRulesDueMs! : trackRulesDue(_rulesAt, at));
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final udp = await _prepareUdp(gen);
      if (!_running || gen != _gen || tickCancel.isCancelled) {
        return;
      }
      final targetHost = _ep?.host ?? host;
      LiveResult res;
      try {
        res = await adapter.queryLive(
          q.env,
          d,
          host,
          port,
          queryPort: queryPort,
          rules: rules,
          udp: udp,
          resolvedIp: _ep?.host,
          cancel: tickCancel,
          onDiag: (diag) {
            if (_running && gen == _gen && !tickCancel.isCancelled) {
              _liveLog?.record(diag, _clock.nowMs());
            }
          },
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_running || gen != _gen || tickCancel.isCancelled) return;
                  final cb = onPartial;
                  if (cb == null) return;
                  partial
                    ..liveTrackerGen = gen
                    ..liveTickSeq = tickSeq;
                  if (partial.rules.isEmpty && last != null && last!.rules.isNotEmpty) {
                    partial.rules = last!.rules;
                  }
                  applyPartialPlayerCarry(partial, at);
                  if (partial.players.isNotEmpty) {
                    times.see(partial.players);
                  }
                  cb(partial);
                },
        );
      } on Object catch (e) {
        if (DebugLog.enabled) {
          DebugLog.log('live', 'game=${d.key} $targetHost:$port miss rttMs=${_clock.nowMs() - at} info=no players=0/0 cvars=0 chal=none err=$e');
        }
        res = LiveResult();
      }
      if (identical(_tickCancel, tickCancel)) {
        _tickCancel = null;
      }
      if (!_running || gen != _gen || tickCancel.isCancelled) {
        return;
      }
      res
        ..liveTrackerGen = gen
        ..liveTickSeq = tickSeq;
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
          if (res.rules.isNotEmpty) {
            _rulesMissStreak = 0;
            _nextRulesDueMs = at + trackRulesEveryMs;
          } else {
            if (last != null && last!.rules.isNotEmpty) {
              res.rules = last!.rules;
            }
            _rulesMissStreak++;
            final backoffMs = _rulesMissStreak == 1
                ? 60000
                : (_rulesMissStreak == 2 ? 120000 : 240000);
            _nextRulesDueMs = at + backoffMs;
          }
        } else if (res.rules.isEmpty && last != null) {
          res.rules = last!.rules;
        }
        applyPlayerCarry(res, at);
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
        _closeUdp();
      }
      final baseWait = _trackerWaitMs(silentInRow);
      final activeRules = res.rules.isNotEmpty ? res.rules : (last?.rules ?? const <(String, String)>[]);
      _lastPollMs = adapter.pollIntervalMs(activeRules, requestedMs: baseWait);
      onAnswer?.call(res, ok);
      if (!_running || gen != _gen) {
        return;
      }
      final elapsed = _clock.nowMs() - at;
      final elapsedPos = elapsed > 0 ? elapsed : 0;
      final remaining = _lastPollMs - elapsedPos;
      final minGap = elapsedPos >= minLiveBurstGapMs ? 250 : (minLiveBurstGapMs - elapsedPos);
      final sleepMs = ok ? (remaining < minGap ? minGap : remaining) : _lastPollMs;
      await _sleep(sleepMs);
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

  /// Minimum poll interval (ms) for HTTPS-only live trackers (above core's 8000 ms cache TTL).
  static const int httpsLiveMinWaitMs = 10000;

  bool _running = false;
  int _gen = 0;
  bool _rebindUdp = false;
  int? _rulesAt;
  Endpoint? _ep;
  UdpLink? _udp;
  bool _q3BackedOff = false;
  int _q3CleanStreak = 0;
  _LiveLogTracker? _liveLog;
  Completer<void>? _wake;
  void Function()? _cancelDelay;
  CancelToken? _tickCancel;

  @override
  bool get on => _running;

  Clock get _clock => q.env.clock;

  void _closeUdp() {
    final u = _udp;
    _udp = null;
    u?.close();
  }

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    _running = true;
    final gen = ++_gen;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_running || gen != _gen) {
      if (gen == _gen) {
        _running = false;
      }
      return;
    }
    _ep = ep;
    resetQ3InfoCache();
    resetPlayerCarry();
    _liveLog = _LiveLogTracker(d.key, ep.host, port, goldsrc: false);
    if (DebugLog.enabled) {
      DebugLog.log('live', 'start ${ep.host}:$port qport=${ep.port} game=${d.key}');
    }
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true, game: d.key);
    unawaited(_loop(gen));
  }

  @override
  void stop() {
    _running = false;
    _gen++;
    _rebindUdp = false;
    _q3BackedOff = false;
    _q3CleanStreak = 0;
    resetQ3InfoCache();
    resetPlayerCarry();
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
    _closeUdp();
    final ep = _ep;
    _ep = null;
    final ll = _liveLog;
    _liveLog = null;
    if (ep != null) {
      ll?.stop();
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
    resetQ3InfoCache();
    if (_tickCancel == null) {
      _closeUdp();
    } else {
      _rebindUdp = true;
    }
    _cancelDelay?.call();
    _cancelDelay = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
  }

  Future<UdpLink?> _prepareUdp(int gen) async {
    if (!_running || gen != _gen) {
      return null;
    }
    final fam = q.families.of(d);
    final ep = _ep;
    if (fam == null || !fam.usesUdp || ep == null) {
      return null;
    }
    if (_rebindUdp) {
      _rebindUdp = false;
      _closeUdp();
    }
    var u = _udp;
    if (u != null) {
      if (u is ReusableUdpLink) {
        final ru = u as ReusableUdpLink;
        if (!ru.isAlive) {
          u.close();
          _udp = null;
          u = null;
        } else {
          ru.drain();
        }
      }
    }
    if (u == null && _running && gen == _gen) {
      u = await q.env.net.udp(ep.host, ep.port);
      if (!_running || gen != _gen) {
        u?.close();
        return null;
      }
      _udp = u;
    }
    return u;
  }

  Future<void> _loop(int gen) async {
    while (_running && gen == _gen) {
      if (isPaused?.call() == true) {
        await _sleep(1000);
        continue;
      }
      final at = _clock.nowMs();
      final rules = cod4RulesDue(_rulesAt, at);
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final udp = await _prepareUdp(gen);
      if (!_running || gen != _gen || tickCancel.isCancelled) {
        return;
      }
      final resolvedIp = _ep?.host;
      final targetHost = resolvedIp ?? host;
      LiveResult res;
      try {
        res = await q.track(
          d,
          host,
          port,
          queryPort: queryPort,
          rules: rules,
          udp: udp,
          resolvedIp: resolvedIp,
          cancel: tickCancel,
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_running || gen != _gen || tickCancel.isCancelled) return;
                  final cb = onPartial;
                  if (cb == null) return;
                  if (partial.rules.isEmpty && last != null && last!.rules.isNotEmpty) {
                    partial.rules = last!.rules;
                  }
                  applyPartialPlayerCarry(partial, at);
                  if (partial.players.isNotEmpty) {
                    times.see(partial.players);
                  }
                  cb(partial);
                },
        );
      } on Object catch (e) {
        if (DebugLog.enabled) {
          DebugLog.log('live', 'game=${d.key} $targetHost:$port miss rttMs=${_clock.nowMs() - at} info=no players=0/0 cvars=0 chal=none err=$e');
        }
        res = LiveResult();
      }
      if (identical(_tickCancel, tickCancel)) {
        _tickCancel = null;
      }
      if (!_running || gen != _gen || tickCancel.isCancelled) {
        return;
      }
      ticks++;
      final ok = res.info != null;
      if (DebugLog.enabled) {
        final info = res.info;
        final nowMs = _clock.nowMs();
        var namedPlayers = 0;
        var blankPlayers = 0;
        for (final p in res.players) {
          if (p.name.trim().isEmpty) {
            blankPlayers++;
          } else {
            namedPlayers++;
          }
        }
        _liveLog?.record(
          LiveDiag(
            game: d.key,
            host: targetHost,
            port: port,
            ok: ok,
            rttMs: nowMs - at,
            reportedPingMs: info?.pingMs ?? 0,
            players: info?.players ?? 0,
            maxPlayers: info?.max ?? 0,
            bots: info?.bots ?? 0,
            namedPlayers: namedPlayers,
            blankPlayers: blankPlayers,
            cvars: res.rules.length,
            rawMap: info?.map ?? '',
            mode: info?.mode ?? '',
            partialWithoutInfo: !ok && (res.players.isNotEmpty || res.rules.isNotEmpty),
          ),
          nowMs,
        );
      }
      if (ok) {
        silentInRow = 0;
        if (d.family == 'q3' && res.infoOnlyFallback) {
          _q3BackedOff = true;
          _q3CleanStreak = 0;
          final incomingRules = res.rules;
          final prev = last;
          if (prev != null && (prev.playersReceived || prev.players.isNotEmpty)) {
            final prevInfo = prev.info;
            final curInfo = res.info!;
            final sameMap = ServerTracker.sameTrackMap(prevInfo, curInfo);
            final carriedPlayers = applyPlayerCarry(res, at);
            if (prev.rules.isNotEmpty) {
              res.rules = _mergeTrackerRules(prev.rules, incomingRules);
            }
            if (prevInfo != null) {
              final newVer = curInfo.version.trim();
              final keepPrevVer = prevInfo.version.isNotEmpty &&
                  (newVer.isEmpty || _bareProtoVersionRx.hasMatch(newVer));
              final hasHumanPlayers = (curInfo.raw?.containsKey('g_humanplayers') ?? false) ||
                  incomingRules.any((kv) => kv.$1.toLowerCase() == 'g_humanplayers');
              final keepPrevBots = sameMap &&
                  (carriedPlayers || prev.players.isEmpty) &&
                  !hasHumanPlayers &&
                  curInfo.bots == 0 &&
                  !curInfo.botsByServer &&
                  prevInfo.bots > 0;
              final maxBots = curInfo.players < 0 ? 0 : curInfo.players;
              final nextBots = keepPrevBots ? prevInfo.bots.clamp(0, maxBots) : curInfo.bots;
              final nextExtraBots = keepPrevBots
                  ? prevInfo.extraBots.clamp(0, nextBots)
                  : curInfo.extraBots.clamp(0, nextBots);
              res.info = curInfo.copyWith(
                version: keepPrevVer ? prevInfo.version : curInfo.version,
                bots: nextBots,
                extraBots: nextExtraBots,
                botsByServer: keepPrevBots ? (nextBots > 0 && prevInfo.botsByServer) : curInfo.botsByServer,
                rosterHash: sameMap && curInfo.rosterHash.isEmpty ? prevInfo.rosterHash : curInfo.rosterHash,
              );
            }
          } else if (prev != null && prev.rules.isNotEmpty) {
            res.rules = _mergeTrackerRules(prev.rules, incomingRules);
          }
        } else {
          if (rules) {
            _rulesAt = at;
          } else if (res.rules.isEmpty && last != null) {
            res.rules = last!.rules;
          }
          applyQ3StatusInfo(res, resolvedHost: targetHost, rulesRequested: rules, atMs: at);
          if (d.family == 'q3' && _q3BackedOff) {
            _q3CleanStreak++;
            if (_q3CleanStreak >= 3) {
              _q3BackedOff = false;
              _q3CleanStreak = 0;
            }
          }
          applyPlayerCarry(res, at);
        }
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
        _closeUdp();
        if (d.family == 'q3') {
          _q3BackedOff = true;
          _q3CleanStreak = 0;
        }
      }
      onAnswer?.call(res, ok);
      if (!_running || gen != _gen) {
        return;
      }
      var wait = _trackerWaitMs(silentInRow);
      if (d.key == 'callofduty4' && wait < cod4TrackMinWaitMs) {
        wait = cod4TrackMinWaitMs;
      }
      if (d.family == 'q3' && _q3BackedOff && wait < 4500) {
        wait = 4500;
      }
      if (d.family.isEmpty && hasHttpsLiveFallback(d) && wait < httpsLiveMinWaitMs) {
        wait = httpsLiveMinWaitMs;
      }
      await _sleep(wait);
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
  }) : adapter = adapter ?? GoldsrcQueryAdapter() {
    inner.attachChallengeCache(this.adapter.challengeCache);
  }

  @override
  void attachChallengeCache(A2sChallengeCache cache) => inner.attachChallengeCache(cache);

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
  int get lanNetworkEpoch => inner.lanNetworkEpoch;

  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  }) => inner.lanSearch(
    games,
    status: status,
    found: found,
    cancelled: cancelled,
    includePingSweep: includePingSweep,
    forcePingSweep: forcePingSweep,
  );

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
  DateTime? feedSnapshotUpdated(GameDef d) => inner.feedSnapshotUpdated(d);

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
    RowSink? found,
    bool Function()? cancelled,
  }) => inner.requery(d, eps, progress: progress, found: found, cancelled: cancelled);

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) => inner.viewportRequery(d, eps, found: found, cancelled: cancelled);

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
  }) => inner.scan(
    d,
    status: status,
    progress: progress,
    off: off,
    listed: listed,
    found: found,
    sources: sources,
    dropFakes: dropFakes,
    probeHost: probeHost,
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
    String carrierHint = '',
  }) {
    final base = inner.tracker(
      d,
      host,
      port,
      qport,
      onPartial: onPartial,
      carrierHint: carrierHint,
    );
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
    void Function(int seconds)? onRetryAfter,
  }) => inner.wardogsDetail(
    d,
    serverKey,
    forceRefresh: forceRefresh,
    onStatus: onStatus,
    onRetryAfter: onRetryAfter,
  );

  @override
  void evictWardogsDetail(String serverKey) => inner.evictWardogsDetail(serverKey);
}
