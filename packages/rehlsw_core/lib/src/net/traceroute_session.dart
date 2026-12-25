/// Traceroute session: parallel TTL discovery, 1-second continuous hop pinging,
/// 120-sample ring buffers, cached async reverse DNS, and route-change detection.
library;

import 'dart:async';

import 'traceroute_defaults_stub.dart' if (dart.library.io) 'traceroute_defaults_io.dart';
import 'traceroute_models.dart';

class _HopState {
  _HopState({
    required this.ttl,
    required int maxSamples,
    this.ip,
    this.reachedTarget = false,
  }) : buffer = HopRingBuffer(capacity: maxSamples);

  final int ttl;
  String? ip;
  bool reachedTarget;
  int sent = 0;
  int received = 0;
  final HopRingBuffer buffer;

  void record(int? rttMs) {
    sent++;
    if (rttMs != null) received++;
    buffer.add(rttMs);
  }
}

/// Manages route discovery and continuous 1-second hop pinging for a target host.
class TracerouteSession {
  TracerouteSession(
    this.targetHost, {
    this.maxHops = 30,
    this.timeoutMs = 1000,
    this.pingInterval = const Duration(seconds: 1),
    this.maxSamples = 120,
    this.resolveHostnames = true,
    this.redetectEveryRounds = 10,
    TraceProber? prober,
    Future<String?> Function(String ip)? reverseDns,
  })  : _prober = prober ?? defaultTraceProber(),
        _reverseDns = reverseDns ?? defaultReverseDns {
    _snapshot = TraceSnapshot(targetHost: targetHost);
  }

  final String targetHost;
  final int maxHops;
  final int timeoutMs;
  final Duration pingInterval;
  final int maxSamples;
  final bool resolveHostnames;
  final int redetectEveryRounds;
  final TraceProber _prober;
  final Future<String?> Function(String ip) _reverseDns;

  final StreamController<TraceSnapshot> _controller = StreamController<TraceSnapshot>.broadcast();
  final List<_HopState> _hops = [];
  final Map<String, String?> _dnsCache = {};
  final Set<String> _dnsInFlight = {};
  final List<Future<void>> _dnsFutures = [];

  String? _targetIp;
  String? _error;
  List<String?> _initialRoute = const [];
  bool _discovered = false;
  bool _reached = false;
  bool _routeChanged = false;
  int _round = 0;
  Timer? _timer;
  bool _running = false;
  bool _closed = false;
  bool _pingInFlight = false;
  bool _redetectInFlight = false;
  late TraceSnapshot _snapshot;

  Stream<TraceSnapshot> get updates => _controller.stream;
  TraceSnapshot get snapshot => _snapshot;
  bool get isRunning => _running;
  bool get isClosed => _closed;

  /// Resolves [targetHost] and discovers the route across TTLs 1..[maxHops].
  Future<TraceSnapshot> discover() async {
    if (_closed) return _snapshot;
    final cleanHost = extractTraceHost(targetHost);
    _error = null;
    if (isIPv6Literal(cleanHost)) {
      _targetIp = null;
      _hops.clear();
      _initialRoute = const [];
      _reached = false;
      _routeChanged = false;
      _round = 0;
      _discovered = true;
      _error = traceIpv6Unsupported;
      return _emit();
    }
    final ip = await _prober.resolveHost(cleanHost);
    if (_closed) return _snapshot;
    _targetIp = ip;
    _hops.clear();
    _initialRoute = const [];
    _reached = false;
    _routeChanged = false;
    _round = 0;

    if (ip == null) {
      _discovered = true;
      final p = _prober;
      _error = p is CancellableTraceProber ? p.lastError : null;
      return _emit();
    }

    final discovered = await _prober.discoverRoute(ip, maxHops: maxHops, timeoutMs: timeoutMs);
    if (_closed) return _snapshot;
    if (discovered.isEmpty) {
      final p = _prober;
      if (p is CancellableTraceProber) _error = p.lastError;
    }

    for (final p in discovered) {
      final state = _HopState(
        ttl: p.ttl,
        maxSamples: maxSamples,
        ip: p.ip,
        reachedTarget: p.reachedTarget || (p.ip != null && p.ip == ip),
      );
      state.record(p.rttMs);
      _hops.add(state);
      if (state.reachedTarget) _reached = true;
    }

    _initialRoute = List<String?>.unmodifiable([for (final h in _hops) h.ip]);
    _discovered = true;
    _round = 1;
    final snap = _emit();

    if (resolveHostnames) {
      for (final h in _hops) {
        if (h.ip != null) _kickReverseDns(h.ip!);
      }
    }
    return snap;
  }

  /// Waits for all in-flight reverse DNS lookups to finish (bounded by [timeout]) so callers get hostnames.
  Future<void> waitForReverseDns({Duration timeout = const Duration(seconds: 2)}) async {
    if (_dnsFutures.isEmpty || _closed) return;
    try {
      await Future.wait(_dnsFutures.toList()).timeout(timeout);
    } on Object {
      // Timeout or lookup error; snapshot retains whatever resolved so far.
    }
  }

  void _kickRedetect(String targetIp) {
    if (_redetectInFlight || _closed) return;
    _redetectInFlight = true;
    unawaited(_prober.discoverRoute(targetIp, maxHops: maxHops, timeoutMs: timeoutMs).then((redetected) {
      _redetectInFlight = false;
      if (_closed || redetected.isEmpty) return;
      final currentIps = [for (final r in redetected) r.ip];
      final changed = hasRouteChanged(_initialRoute, currentIps);
      if (changed != _routeChanged) {
        _routeChanged = changed;
        _emit();
      }
    }, onError: (Object _) {
      _redetectInFlight = false;
    }));
  }

  /// Runs one ping round across all discovered hops, updating statistics and route-change state.
  Future<TraceSnapshot> pingOnce() async {
    if (_closed || !_discovered || _targetIp == null || _hops.isEmpty) {
      return _snapshot;
    }
    if (_pingInFlight) return _snapshot;
    _pingInFlight = true;
    try {
      final targetIp = _targetIp!;
      final nextRound = _round + 1;

      if (!_prober.supportsPerHopRouteCheck &&
          redetectEveryRounds > 0 &&
          nextRound % redetectEveryRounds == 0) {
        _kickRedetect(targetIp);
      }

      final results = await Future.wait<TraceProbeResult>([
        for (final h in _hops) _prober.probeHop(targetIp, h.ttl, h.ip, timeoutMs: timeoutMs),
      ]);
      if (_closed) return _snapshot;

      final currentIps = <String?>[];
      for (var i = 0; i < _hops.length; i++) {
        final hop = _hops[i];
        final res = results[i];
        if (res.ip != null) {
          hop.ip = res.ip;
          if (resolveHostnames) _kickReverseDns(res.ip!);
        }
        if (res.reachedTarget || (res.ip != null && res.ip == targetIp)) {
          hop.reachedTarget = true;
          _reached = true;
        }
        hop.record(res.rttMs);
        currentIps.add(res.ip ?? hop.ip);
      }

      if (_prober.supportsPerHopRouteCheck) {
        _routeChanged = hasRouteChanged(_initialRoute, currentIps);
      } else if (hasRouteChanged(_initialRoute, currentIps)) {
        _routeChanged = true;
      }

      _round = nextRound;
      return _emit();
    } finally {
      _pingInFlight = false;
    }
  }

  /// Discovers the route and begins periodic hop pinging every [pingInterval].
  Future<void> start() async {
    if (_closed || _running) return;
    _running = true;
    await discover();
    if (!_running || _closed || _targetIp == null || _hops.isEmpty) {
      _running = false;
      return;
    }
    _timer = Timer.periodic(pingInterval, (_) {
      if (_running && !_closed) {
        unawaited(pingOnce());
      }
    });
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
    final p = _prober;
    if (p is CancellableTraceProber) {
      p.cancel();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    stop();
    await _controller.close();
  }

  void _kickReverseDns(String ip) {
    if (_dnsCache.containsKey(ip) || _dnsInFlight.contains(ip)) return;
    _dnsInFlight.add(ip);
    late final Future<void> fut;
    fut = _reverseDns(ip).then((name) {
      _dnsInFlight.remove(ip);
      _dnsFutures.remove(fut);
      _dnsCache[ip] = name;
      if (!_closed && name != null) {
        _emit();
      }
    }, onError: (Object _) {
      _dnsInFlight.remove(ip);
      _dnsFutures.remove(fut);
      _dnsCache[ip] = null;
    });
    _dnsFutures.add(fut);
    unawaited(fut);
  }

  TraceSnapshot _emit() {
    final hops = List<TraceHop>.unmodifiable([
      for (final h in _hops)
        TraceHop(
          ttl: h.ttl,
          ip: h.ip,
          hostname: h.ip == null ? null : _dnsCache[h.ip!],
          reachedTarget: h.reachedTarget,
          sent: h.sent,
          received: h.received,
          lastPingMs: h.buffer.last,
          minPingMs: h.buffer.min,
          maxPingMs: h.buffer.max,
          avgPingMs: h.buffer.avg,
          lossPercent: h.buffer.lossPercent,
          samples: h.buffer.toList(),
        ),
    ]);
    _snapshot = TraceSnapshot(
      targetHost: targetHost,
      targetIp: _targetIp,
      hops: hops,
      discovered: _discovered,
      reached: _reached,
      routeChanged: _routeChanged,
      initialRoute: _initialRoute,
      round: _round,
      error: _error,
    );
    if (!_closed && !_controller.isClosed) {
      _controller.add(_snapshot);
    }
    return _snapshot;
  }
}
