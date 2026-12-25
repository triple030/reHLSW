/// A network that counts what goes out: every UDP packet, TCP connect and write, per target and time (packet budget checks).
library;

import 'dart:typed_data';

import 'record.dart';
import 'transport.dart';

/// One thing sent: time, target, bytes and the path (udp, bulk, tcp).
class SentPacket {
  SentPacket(this.at, this.to, this.bytes, this.via);
  final int at;
  final Endpoint to;
  final Uint8List bytes;
  final String via;
  String get kind => packetKind(bytes, via);
}

/// A short name of a request: "getstatus", "A2S_INFO", "\info\", "rcon" ...
String packetKind(List<int> b, [String via = 'udp']) {
  if (via == 'tcp-connect') return 'tcp connect';
  int start;
  if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xFF && b[2] == 0xFF && b[3] == 0xFF) {
    start = 4;
    if (b.length > 4) {
      switch (b[4]) {
        case 0x54:
          return 'A2S_INFO';
        case 0x55:
          return 'A2S_PLAYER';
        case 0x56:
          return 'A2S_RULES';
        case 0x57:
          return 'A2S_GETCHALLENGE';
      }
    }
  } else if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFF) {
    start = 2;
  } else if (b.isNotEmpty && b[0] == 0x5C) {
    final end = b.indexOf(0x5C, 1);
    return end < 0 ? r'\?' : String.fromCharCodes(b.sublist(0, end + 1));
  } else {
    return via == 'tcp' ? 'tcp data' : 'bytes ${b.isEmpty ? '' : b[0].toRadixString(16).padLeft(2, '0')}';
  }
  final w = <int>[];
  for (var i = start; i < b.length && w.length < 24; i++) {
    final c = b[i];
    if (c <= 0x20 || c > 0x7E) break;
    w.add(c);
  }
  return w.isEmpty ? 'oob' : String.fromCharCodes(w);
}

/// Wraps a network and records every send; answers pass through unchanged.
class CountingNetwork implements Network, PinnedHttp, CancellableHttp {
  CountingNetwork(this.inner, this.clock);
  final Network inner;
  final Clock clock;
  final List<SentPacket> sent = [];

  void _add(Endpoint to, List<int> b, String via) => sent.add(SentPacket(clock.nowMs(), to, Uint8List.fromList(b), via));

  void clear() => sent.clear();

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) async {
    final l = await inner.udp(host, port);
    return l == null ? null : _CountUdp(this, l, Endpoint(host, port));
  }

  @override
  Future<BulkUdp?> bulkUdp() async {
    final b = await inner.bulkUdp();
    return b == null ? null : _CountBulk(this, b);
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    final to = Endpoint(host, port);
    _add(to, const [], 'tcp-connect');
    final t = await inner.tcp(host, port, timeoutMs);
    return t == null ? null : _CountTcp(this, t, to);
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);

  @override
  Future<HttpAnswer?> getUrlCancellable(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
    CancelToken? cancel,
  }) {
    final n = inner;
    return n is CancellableHttp
        ? (n as CancellableHttp).getUrlCancellable(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers, cancel: cancel)
        : n.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) {
    _add(Endpoint(host, port), const [], 'http');
    return inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
  }

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    final n = inner;
    return n is PinnedHttp
        ? (n as PinnedHttp).getPinned(url, pinSha256, maxBytes: maxBytes, timeoutMs: timeoutMs)
        : n.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs);
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    final n = inner;
    return n is PinnedHttp ? (n as PinnedHttp).badCertPin(url, timeoutMs: timeoutMs) : null;
  }

  /// The packets to [to] (any port of the host when [anyPort]), in time order; [from] and [until] bound the time.
  List<SentPacket> to(Endpoint to, {bool anyPort = false, int from = 0, int? until}) => [
        for (final p in sent)
          if ((anyPort ? p.to.host == to.host : p.to == to) && p.at >= from && (until == null || p.at < until) && p.via != 'tcp-connect') p,
      ];

  /// The most packets to one target inside any window of [windowMs].
  int maxIn(Endpoint ep, int windowMs, {bool anyPort = false, int from = 0}) {
    final l = to(ep, anyPort: anyPort, from: from);
    var best = 0, j = 0;
    for (var i = 0; i < l.length; i++) {
      while (l[i].at - l[j].at >= windowMs) {
        j++;
      }
      final n = i - j + 1;
      if (n > best) best = n;
    }
    return best;
  }

  /// Packets per kind to [ep].
  Map<String, int> kinds(Endpoint ep, {bool anyPort = false, int from = 0}) {
    final m = <String, int>{};
    for (final p in to(ep, anyPort: anyPort, from: from)) {
      m[p.kind] = (m[p.kind] ?? 0) + 1;
    }
    return m;
  }

  /// One line per target: total, per minute, the most in 1 s and in 10 s, the kinds.
  String report({int from = 0}) {
    final eps = <Endpoint>{for (final p in sent) if (p.at >= from) p.to};
    final out = <String>[];
    for (final ep in eps) {
      final l = to(ep, from: from);
      if (l.isEmpty) continue;
      final span = l.last.at - l.first.at;
      out.add('${ep.host}:${ep.port}  ${l.length} packets in ${(span / 1000).toStringAsFixed(1)} s, '
          'max ${maxIn(ep, 1000, from: from)}/1s, ${maxIn(ep, 10000, from: from)}/10s, ${maxIn(ep, 60000, from: from)}/60s  ${kinds(ep, from: from)}');
    }
    return out.join('\n');
  }
}

class _CountUdp implements UdpLink {
  _CountUdp(this.n, this.l, this.ep);
  final CountingNetwork n;
  final UdpLink l;
  final Endpoint ep;
  @override
  Future<void> send(List<int> b) {
    n._add(ep, b, 'udp');
    return l.send(b);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) => l.receive(timeoutMs);
  @override
  void close() => l.close();
}

class _CountBulk implements BulkUdp, TimedBulkUdp {
  _CountBulk(this.n, this.l);
  final CountingNetwork n;
  final BulkUdp l;
  @override
  Future<void> send(List<int> b, Endpoint to) {
    n._add(to, b, 'bulk');
    return l.send(b, to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => l.receive(timeoutMs);

  @override
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs) async {
    final inner = l;
    if (inner is TimedBulkUdp) return (inner as TimedBulkUdp).receiveTimed(timeoutMs);
    final m = await l.receive(timeoutMs);
    return m == null ? null : (m.$1, m.$2, n.clock.nowMs());
  }

  @override
  void close() => l.close();
}

class _CountTcp implements TcpLink {
  _CountTcp(this.n, this.l, this.ep);
  final CountingNetwork n;
  final TcpLink l;
  final Endpoint ep;
  @override
  Future<void> write(List<int> b) {
    n._add(ep, b, 'tcp');
    return l.write(b);
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) => l.read(max, timeoutMs);
  @override
  void close() => l.close();
}
