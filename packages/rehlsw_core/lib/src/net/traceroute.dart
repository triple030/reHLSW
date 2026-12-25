/// The traceroute prober of the system: ICMP on Windows, tracepath/traceroute and ping elsewhere.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../common/ip.dart' show parseIPv4;
import '../lan/lan_net_io.dart' show winIcmpProbe;
import 'traceroute_models.dart';

export 'traceroute_models.dart';
export 'traceroute_session.dart';

/// Default OS prober: Windows iphlpapi.dll IcmpSendEcho (no admin rights), Linux/macOS tracepath/traceroute + ping.
/// Tracks all spawned Unix child processes and kills them immediately on timeout or [cancel].
class NativeTraceProber implements TraceProber, CancellableTraceProber {
  NativeTraceProber();

  static const String ipv6UnsupportedMessage = traceIpv6Unsupported;
  static const String unixToolMissingMessage = 'Neither tracepath nor traceroute is installed.';
  static const int _maxProcOutputBytes = 256 * 1024;

  final Set<Process> _activeProcesses = {};
  bool _cancelled = false;
  String? _lastError;

  @override
  String? get lastError => _lastError;

  @override
  bool get supportsPerHopRouteCheck => Platform.isWindows;

  @override
  void cancel() {
    _cancelled = true;
    for (final p in _activeProcesses.toList()) {
      try {
        p.kill();
      } on Object {
        // ignore kill errors on already exited processes
      }
    }
    _activeProcesses.clear();
  }

  void _resetForRun() {
    _cancelled = false;
    _lastError = null;
  }

  @override
  Future<String?> resolveHost(String host) async {
    _resetForRun();
    final clean = extractTraceHost(host);
    if (clean.isEmpty) return null;
    if (parseIPv4(clean) != null) return clean;
    final parsed = InternetAddress.tryParse(clean);
    if (parsed != null && parsed.type == InternetAddressType.IPv6) {
      _lastError = ipv6UnsupportedMessage;
      return null;
    }
    if (isIPv6Literal(clean)) {
      _lastError = ipv6UnsupportedMessage;
      return null;
    }
    try {
      final addrs = await InternetAddress.lookup(clean, type: InternetAddressType.any)
          .timeout(const Duration(seconds: 4));
      if (addrs.isEmpty) return null;
      for (final a in addrs) {
        if (a.type == InternetAddressType.IPv4) return a.address;
      }
      if (addrs.any((a) => a.type == InternetAddressType.IPv6)) {
        _lastError = ipv6UnsupportedMessage;
      }
      return null;
    } on Object {
      return null;
    }
  }

  Future<({int exitCode, String stdout, bool notFound})?> _runProcess(
    String executable,
    List<String> args,
    Duration timeout,
  ) async {
    if (_cancelled) return null;
    Process proc;
    try {
      proc = await Process.start(executable, args);
    } on ProcessException {
      return (exitCode: -1, stdout: '', notFound: true);
    } on Object {
      return null;
    }
    if (_cancelled) {
      try {
        proc.kill();
      } on Object {
        // ignore
      }
      return null;
    }
    _activeProcesses.add(proc);
    final outBuf = StringBuffer();
    var outBytes = 0;
    final outSub = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(
      (chunk) {
        if (outBytes < _maxProcOutputBytes) {
          outBuf.write(chunk);
          outBytes += chunk.length;
        }
      },
      onError: (Object _) {},
    );
    final errSub = proc.stderr.listen((_) {}, onError: (Object _) {});
    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      try {
        proc.kill();
      } on Object {
        // ignore
      }
    });
    try {
      final code = await proc.exitCode;
      await outSub.asFuture<void>().timeout(const Duration(milliseconds: 200), onTimeout: () {});
      if (timedOut || _cancelled) return null;
      return (exitCode: code, stdout: outBuf.toString(), notFound: false);
    } on Object {
      return null;
    } finally {
      timer.cancel();
      _activeProcesses.remove(proc);
      await outSub.cancel();
      await errSub.cancel();
    }
  }

  @override
  Future<List<TraceProbeResult>> discoverRoute(
    String targetIp, {
    required int maxHops,
    required int timeoutMs,
  }) async {
    if (_cancelled) return const [];
    final hops = maxHops.clamp(1, 64);
    final wait = timeoutMs.clamp(100, 15000);
    if (Platform.isWindows) {
      final probes = await Future.wait<TraceProbeResult>([
        for (var ttl = 1; ttl <= hops; ttl++) _winProbe(targetIp, ttl, wait),
      ]);
      return _cancelled ? const [] : trimDiscoveredRoute(probes, targetIp);
    }
    return _unixDiscoverRoute(targetIp, hops, wait);
  }

  Future<TraceProbeResult> _winProbe(String targetIp, int ttl, int timeoutMs) async {
    if (_cancelled) return TraceProbeResult(ttl: ttl);
    final r = await winIcmpProbe(targetIp, ttl: ttl, timeoutMs: timeoutMs);
    if (!r.responded) {
      return TraceProbeResult(ttl: ttl);
    }
    return TraceProbeResult(
      ttl: ttl,
      ip: r.responderIp,
      rttMs: r.rttMs,
      reachedTarget: r.reachedTarget || r.responderIp == targetIp,
    );
  }

  Future<List<TraceProbeResult>> _unixDiscoverRoute(String targetIp, int maxHops, int timeoutMs) async {
    final waitSec = (timeoutMs / 1000).ceil().clamp(1, 10);
    final budget = Duration(milliseconds: timeoutMs * maxHops + 3000);
    var tracepathMissing = !Platform.isLinux;
    if (Platform.isLinux) {
      final res = await _runProcess('tracepath', ['-n', '-m', '$maxHops', targetIp], budget);
      if (_cancelled) return const [];
      if (res != null) {
        if (res.notFound) {
          tracepathMissing = true;
        } else if (res.stdout.trim().isNotEmpty) {
          final parsed = parseTracepathOutput(res.stdout, targetIp: targetIp);
          if (parsed.isNotEmpty) return parsed;
        }
      }
    }
    final res = await _runProcess(
      'traceroute',
      ['-n', '-m', '$maxHops', '-w', '$waitSec', '-q', '1', targetIp],
      budget,
    );
    if (_cancelled) return const [];
    if (res != null) {
      if (res.notFound && tracepathMissing) {
        _lastError = unixToolMissingMessage;
      } else if (res.stdout.trim().isNotEmpty) {
        return parseTracerouteOutput(res.stdout, targetIp: targetIp);
      }
    }
    return const [];
  }

  @override
  Future<TraceProbeResult> probeHop(
    String targetIp,
    int ttl,
    String? expectedHopIp, {
    required int timeoutMs,
  }) async {
    if (_cancelled) return TraceProbeResult(ttl: ttl);
    final wait = timeoutMs.clamp(100, 15000);
    if (Platform.isWindows) {
      return _winProbe(targetIp, ttl, wait);
    }
    if (expectedHopIp == null) {
      return TraceProbeResult(ttl: ttl);
    }
    final args = Platform.isMacOS
        ? ['-c', '1', '-W', '$wait', expectedHopIp]
        : ['-c', '1', '-W', '${(wait / 1000).ceil().clamp(1, 10)}', expectedHopIp];
    final res = await _runProcess('ping', args, Duration(milliseconds: wait + 1500));
    if (res == null || res.notFound || res.exitCode != 0) {
      return TraceProbeResult(ttl: ttl);
    }
    final rtt = parsePingRttMs(res.stdout);
    if (rtt == null) return TraceProbeResult(ttl: ttl);
    return TraceProbeResult(
      ttl: ttl,
      ip: expectedHopIp,
      rttMs: rtt,
      reachedTarget: expectedHopIp == targetIp,
    );
  }
}
