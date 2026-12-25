/// Pure traceroute models, prober interfaces, ring buffer, route change detection, and Unix tool parsers (zero dart:io).
library;

import 'dart:collection';

import '../common/ip.dart' show parseIPv4;

/// Single probe result for one TTL hop.
class TraceProbeResult {
  const TraceProbeResult({
    required this.ttl,
    this.ip,
    this.rttMs,
    this.reachedTarget = false,
  });

  final int ttl;
  final String? ip;
  final int? rttMs;
  final bool reachedTarget;

  bool get responded => ip != null && rttMs != null;

  @override
  String toString() => 'TraceProbeResult(ttl: $ttl, ip: $ip, rttMs: $rttMs, reachedTarget: $reachedTarget)';
}

/// Why an IPv6 target gives no route.
const String traceIpv6Unsupported = 'IPv6 targets are not supported yet (IPv4 only).';

/// Optional cancellation and error-reporting hook for stateful [TraceProber] implementations.
abstract interface class CancellableTraceProber implements TraceProber {
  void cancel();
  String? get lastError;
}

/// Platform backend interface for traceroute probing (injectable for deterministic tests).
abstract class TraceProber {
  /// Resolves [host] to an IPv4 address string, or null on failure.
  Future<String?> resolveHost(String host);

  /// Probes TTLs 1..[maxHops] in parallel (or via native tool) to discover the initial route.
  Future<List<TraceProbeResult>> discoverRoute(
    String targetIp, {
    required int maxHops,
    required int timeoutMs,
  });

  /// Probes one hop at [ttl]. On Windows this sends an ICMP echo with [ttl] to [targetIp],
  /// returning both RTT and the current responder IP. On Unix this pings [expectedHopIp].
  Future<TraceProbeResult> probeHop(
    String targetIp,
    int ttl,
    String? expectedHopIp, {
    required int timeoutMs,
  });

  /// True when [probeHop] returns the actual router IP at [ttl] (Windows ICMP TTL probing).
  bool get supportsPerHopRouteCheck => true;
}

/// Fixed-capacity ring buffer of nullable ping samples (null = packet loss / timeout).
class HopRingBuffer {
  HopRingBuffer({this.capacity = 120}) : assert(capacity > 0);

  final int capacity;
  final ListQueue<int?> _samples = ListQueue<int?>();

  void add(int? pingMs) {
    if (_samples.length >= capacity) {
      _samples.removeFirst();
    }
    _samples.addLast(pingMs);
  }

  int get length => _samples.length;
  bool get isEmpty => _samples.isEmpty;

  int? get last => _samples.isEmpty ? null : _samples.last;

  List<int?> toList() => List<int?>.unmodifiable(_samples);

  int get receivedCount {
    var count = 0;
    for (final s in _samples) {
      if (s != null) count++;
    }
    return count;
  }

  int get lostCount => _samples.length - receivedCount;

  double get lossPercent => _samples.isEmpty ? 0.0 : (lostCount * 100.0) / _samples.length;

  int? get min {
    int? best;
    for (final s in _samples) {
      if (s != null && (best == null || s < best)) best = s;
    }
    return best;
  }

  int? get max {
    int? best;
    for (final s in _samples) {
      if (s != null && (best == null || s > best)) best = s;
    }
    return best;
  }

  double? get avg {
    var sum = 0;
    var count = 0;
    for (final s in _samples) {
      if (s != null) {
        sum += s;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
  }
}

/// Immutable snapshot of one traceroute hop.
class TraceHop {
  const TraceHop({
    required this.ttl,
    this.ip,
    this.hostname,
    this.reachedTarget = false,
    this.sent = 0,
    this.received = 0,
    this.lastPingMs,
    this.minPingMs,
    this.maxPingMs,
    this.avgPingMs,
    this.lossPercent = 0.0,
    this.samples = const [],
  });

  final int ttl;
  final String? ip;
  final String? hostname;
  final bool reachedTarget;
  final int sent;
  final int received;
  final int? lastPingMs;
  final int? minPingMs;
  final int? maxPingMs;
  final double? avgPingMs;
  final double lossPercent;
  final List<int?> samples;

  Map<String, Object?> toJson() => <String, Object?>{
        'ttl': ttl,
        'ip': ip,
        'hostname': hostname,
        'reachedTarget': reachedTarget,
        'sent': sent,
        'received': received,
        'lastPingMs': lastPingMs,
        'minPingMs': minPingMs,
        'maxPingMs': maxPingMs,
        'avgPingMs': avgPingMs == null ? null : double.parse(avgPingMs!.toStringAsFixed(2)),
        'lossPercent': double.parse(lossPercent.toStringAsFixed(2)),
        'samples': samples,
      };
}

/// Extracts the host part from `<host>`, `<host>:<port>`, `[<ipv6>]`, or `[<ipv6>]:<port>`.
String extractTraceHost(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  if (t.startsWith('[')) {
    final close = t.indexOf(']');
    if (close > 1) return t.substring(1, close).trim();
    return t;
  }
  final firstColon = t.indexOf(':');
  final lastColon = t.lastIndexOf(':');
  // Multiple colons => bare IPv6 literal (do not split).
  if (firstColon >= 0 && firstColon != lastColon) return t;
  if (firstColon > 0) {
    final portPart = t.substring(firstColon + 1).trim();
    if (RegExp(r'^\d{1,5}$').hasMatch(portPart)) {
      return t.substring(0, firstColon).trim();
    }
  }
  return t;
}

/// True when [host] (after bracket stripping) looks like an IPv6 literal (contains at least two colons).
bool isIPv6Literal(String host) {
  final h = extractTraceHost(host);
  if (h.isEmpty) return false;
  final first = h.indexOf(':');
  return first >= 0 && first != h.lastIndexOf(':');
}

/// Immutable snapshot of a full traceroute session.
class TraceSnapshot {
  const TraceSnapshot({
    required this.targetHost,
    this.targetIp,
    this.hops = const [],
    this.discovered = false,
    this.reached = false,
    this.routeChanged = false,
    this.initialRoute = const [],
    this.round = 0,
    this.error,
  });

  final String targetHost;
  final String? targetIp;
  final List<TraceHop> hops;
  final bool discovered;
  final bool reached;
  final bool routeChanged;
  final List<String?> initialRoute;
  final int round;
  final String? error;

  Map<String, Object?> toJson() => <String, Object?>{
        'targetHost': targetHost,
        'targetIp': targetIp,
        'discovered': discovered,
        'reached': reached,
        'routeChanged': routeChanged,
        'round': round,
        if (error != null) 'error': error,
        'hops': [for (final h in hops) h.toJson()],
      };
}

/// Returns true when [currentRoute] differs in hop count or any resolved hop IP from [initialRoute].
/// Transient timeouts (null) on a previously known hop count as packet loss, not a route change.
bool hasRouteChanged(List<String?> initialRoute, List<String?> currentRoute) {
  if (initialRoute.isEmpty) return false;
  if (currentRoute.length != initialRoute.length) return true;
  for (var i = 0; i < initialRoute.length; i++) {
    final initIp = initialRoute[i];
    final currIp = currentRoute[i];
    if (initIp != null && currIp != null && initIp != currIp) {
      return true;
    }
  }
  return false;
}

/// Sorts raw parallel TTL probe results, stops at the first hop reaching [targetIp],
/// and trims trailing silent hops when the target was not reached.
List<TraceProbeResult> trimDiscoveredRoute(List<TraceProbeResult> raw, String targetIp) {
  if (raw.isEmpty) return const [];
  final byTtl = <int, TraceProbeResult>{};
  for (final r in raw) {
    if (r.ttl < 1) continue;
    final prev = byTtl[r.ttl];
    if (prev == null || (!prev.responded && r.responded) || (!prev.reachedTarget && r.reachedTarget)) {
      byTtl[r.ttl] = r;
    }
  }
  if (byTtl.isEmpty) return const [];
  final maxTtl = byTtl.keys.reduce((a, b) => a > b ? a : b);
  final ordered = <TraceProbeResult>[];
  var reachedAt = -1;
  var lastResponding = -1;
  for (var ttl = 1; ttl <= maxTtl; ttl++) {
    final probe = byTtl[ttl] ?? TraceProbeResult(ttl: ttl);
    final isTarget = probe.reachedTarget || (probe.ip != null && probe.ip == targetIp);
    final normalized = isTarget && !probe.reachedTarget
        ? TraceProbeResult(ttl: ttl, ip: probe.ip, rttMs: probe.rttMs, reachedTarget: true)
        : probe;
    ordered.add(normalized);
    if (normalized.ip != null) lastResponding = ordered.length - 1;
    if (isTarget) {
      reachedAt = ordered.length - 1;
      break;
    }
  }
  if (reachedAt >= 0) {
    return ordered;
  }
  if (lastResponding < 0) {
    return const [];
  }
  return ordered.sublist(0, lastResponding + 1);
}

final RegExp _tracepathLineRx = RegExp(r'^\s*(\d+)\??:\s+(.+)$');
final RegExp _tracerouteLineRx = RegExp(r'^\s*(\d+)\s+(.+)$');
final RegExp _msValueRx = RegExp(r'(\d+(?:\.\d+)?)\s*ms\b', caseSensitive: false);
final RegExp _lessThanMsRx = RegExp(r'<\s*1\s*ms\b', caseSensitive: false);
final RegExp _pingRttRx = RegExp(r'(?:time|zeit)\s*([=<])\s*(\d+(?:\.\d+)?)\s*ms\b', caseSensitive: false);

/// Parses `tracepath -n` output into ordered hop results.
List<TraceProbeResult> parseTracepathOutput(String output, {String? targetIp}) {
  final byTtl = <int, TraceProbeResult>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trimRight();
    final m = _tracepathLineRx.firstMatch(line);
    if (m == null) continue;
    final ttl = int.tryParse(m.group(1)!);
    if (ttl == null || ttl < 1) continue;
    final rest = m.group(2)!.trim();
    if (rest.startsWith('[LOCALHOST]')) continue;
    if (rest.toLowerCase().startsWith('no reply')) {
      byTtl.putIfAbsent(ttl, () => TraceProbeResult(ttl: ttl));
      continue;
    }
    final tokens = rest.split(RegExp(r'\s+'));
    if (tokens.isEmpty) continue;
    final ip = parseIPv4(tokens.first) != null ? tokens.first : null;
    if (ip == null) {
      byTtl.putIfAbsent(ttl, () => TraceProbeResult(ttl: ttl));
      continue;
    }
    final rtt = _extractMs(rest);
    final reached = rest.toLowerCase().contains('reached') || (targetIp != null && ip == targetIp);
    byTtl[ttl] = TraceProbeResult(ttl: ttl, ip: ip, rttMs: rtt, reachedTarget: reached);
  }
  final list = byTtl.values.toList()..sort((a, b) => a.ttl.compareTo(b.ttl));
  return targetIp == null ? list : trimDiscoveredRoute(list, targetIp);
}

/// Parses `traceroute -n` output into ordered hop results.
List<TraceProbeResult> parseTracerouteOutput(String output, {String? targetIp}) {
  final byTtl = <int, TraceProbeResult>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trimRight();
    if (line.isEmpty || line.toLowerCase().startsWith('traceroute')) continue;
    final m = _tracerouteLineRx.firstMatch(line);
    if (m == null) continue;
    final ttl = int.tryParse(m.group(1)!);
    if (ttl == null || ttl < 1) continue;
    final rest = m.group(2)!.trim();
    final tokens = rest.split(RegExp(r'\s+'));
    String? ip;
    for (final tok in tokens) {
      if (parseIPv4(tok) != null) {
        ip = tok;
        break;
      }
    }
    if (ip == null) {
      byTtl.putIfAbsent(ttl, () => TraceProbeResult(ttl: ttl));
      continue;
    }
    final rtt = _extractMs(rest);
    final reached = targetIp != null && ip == targetIp;
    byTtl[ttl] = TraceProbeResult(ttl: ttl, ip: ip, rttMs: rtt, reachedTarget: reached);
  }
  final list = byTtl.values.toList()..sort((a, b) => a.ttl.compareTo(b.ttl));
  return targetIp == null ? list : trimDiscoveredRoute(list, targetIp);
}

int? _extractMs(String text) {
  final msMatch = _msValueRx.firstMatch(text);
  if (msMatch != null) {
    final v = double.tryParse(msMatch.group(1)!);
    if (v != null) return v.round();
  }
  if (_lessThanMsRx.hasMatch(text)) return 0;
  return null;
}

/// Parses round-trip time in milliseconds from a single `ping` command output.
int? parsePingRttMs(String output) {
  final m = _pingRttRx.firstMatch(output);
  if (m == null) return null;
  if (m.group(1) == '<') return 0;
  final v = double.tryParse(m.group(2)!);
  return v?.round();
}
