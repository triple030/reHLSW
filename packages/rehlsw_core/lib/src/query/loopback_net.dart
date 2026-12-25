/// The network of a check run (16-security X100): the own computer only.
library;

import 'dart:typed_data';

import '../common/ip.dart';
import 'record.dart';
import 'transport.dart';

/// Lets through what goes to the loopback (127.0.0.0/8, `::1`, `localhost`) and nothing else: a name is not looked
/// up, a packet to another address is not sent, a connection is not made, an HTTP request is not written. What it
/// held back is counted in [refused]. Answers from other senders are dropped too.
class LoopbackNetwork implements Network, PinnedHttp {
  LoopbackNetwork(this.inner);

  final Network inner;

  /// Requests held back.
  int refused = 0;

  static bool isLoopback(String host) {
    final h = host.trim().toLowerCase();
    if (h == 'localhost' || h == '::1' || h == '[::1]') return true;
    final v4 = parseIPv4(h);
    return v4 != null && v4[0] == 127;
  }

  bool _ok(String host) {
    if (isLoopback(host)) return true;
    refused++;
    return false;
  }

  bool _okUrl(String url) {
    final u = Uri.tryParse(url);
    if (u != null && isLoopback(u.host)) return true;
    refused++;
    return false;
  }

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    if (!_ok(host)) return null;
    return host.trim().toLowerCase() == 'localhost' ? '127.0.0.1' : inner.resolve(host, timeoutMs);
  }

  @override
  Future<UdpLink?> udp(String host, int port) async => _ok(host) ? inner.udp(host, port) : null;

  @override
  Future<BulkUdp?> bulkUdp() async {
    final b = await inner.bulkUdp();
    return b == null ? null : _LoopbackBulk(b, this);
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => _ok(host) ? inner.tcp(host, port, timeoutMs) : null;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async =>
      _okUrl(url) ? inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers) : null;

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async =>
      _ok(host) ? inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs) : null;

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    final n = inner;
    return _okUrl(url) && n is PinnedHttp ? (n as PinnedHttp).getPinned(url, pinSha256, maxBytes: maxBytes, timeoutMs: timeoutMs) : null;
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    final n = inner;
    return _okUrl(url) && n is PinnedHttp ? (n as PinnedHttp).badCertPin(url, timeoutMs: timeoutMs) : null;
  }
}

class _LoopbackBulk implements BulkUdp {
  _LoopbackBulk(this._inner, this._net);
  final BulkUdp _inner;
  final LoopbackNetwork _net;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    if (_net._ok(to.host)) await _inner.send(b, to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    final sw = Stopwatch()..start();
    while (true) {
      final left = timeoutMs - sw.elapsedMilliseconds;
      if (left <= 0) return null;
      final r = await _inner.receive(left);
      // a packet of another sender (a broadcast of the LAN) is not an answer of this run
      if (r == null || LoopbackNetwork.isLoopback(r.$2.host)) return r;
    }
  }

  @override
  void close() => _inner.close();
}
