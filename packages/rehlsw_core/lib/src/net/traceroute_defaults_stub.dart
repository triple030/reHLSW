/// What a traceroute uses when nothing else is given, in a browser: a page can send no ICMP and look up no names.
library;

import 'traceroute_models.dart';

TraceProber defaultTraceProber() => _NoTraceProber();

Future<String?> defaultReverseDns(String ip) async => null;

class _NoTraceProber implements CancellableTraceProber {
  @override
  String get lastError => 'A traceroute is not possible in the browser.';

  @override
  bool get supportsPerHopRouteCheck => false;

  @override
  void cancel() {}

  @override
  Future<String?> resolveHost(String host) async => null;

  @override
  Future<List<TraceProbeResult>> discoverRoute(String targetIp, {required int maxHops, required int timeoutMs}) async => const [];

  @override
  Future<TraceProbeResult> probeHop(String targetIp, int ttl, String? expectedHopIp, {required int timeoutMs}) async =>
      TraceProbeResult(ttl: ttl);
}
