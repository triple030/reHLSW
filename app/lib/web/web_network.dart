import 'dart:async';

import 'package:rehlsw_core/rehlsw_core.dart';

import '../core/desktop_platform.dart' show isSafeHttpsUrl;
import 'web_fetch.dart';

/// True when [url] is a safe public HTTPS URL (no userinfo, no control chars, no loopback or private network host).
bool isSafeWebFetchUrl(String url) {
  if (!isSafeHttpsUrl(url)) {
    return false;
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.userInfo.isNotEmpty) {
    return false;
  }
  final host = uri.host.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  if (host.isEmpty ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      isOwnNetwork(host)) {
    return false;
  }
  return true;
}

/// Running time and timers of the tab.
class WebClock implements Clock, CancellableClock {
  final Stopwatch _run = Stopwatch()..start();

  @override
  int nowMs() => _run.elapsedMilliseconds;

  @override
  Future<void> delay(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  @override
  (Future<void>, void Function()) delayCancellable(int ms) {
    final done = Completer<void>();
    final timer = Timer(Duration(milliseconds: ms), done.complete);
    return (done.future, timer.cancel);
  }
}

/// The network a page has: https by fetch. No sockets, no name lookups.
class WebNetwork implements Network, CancellableHttp {
  const WebNetwork();

  @override
  Future<String?> resolve(String host, int timeoutMs) async => parseIPv4(host) == null ? null : host;

  @override
  Future<UdpLink?> udp(String host, int port) async => null;

  @override
  Future<BulkUdp?> bulkUdp() async => null;

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => null;

  /// [headers] stay here: the browser keeps the ETags of its cache by itself, and any header of ours would cost a question
  /// (OPTIONS) before every request.
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      getUrlCancellable(url, maxBytes: maxBytes, timeoutMs: timeoutMs);

  @override
  Future<HttpAnswer?> getUrlCancellable(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
    CancelToken? cancel,
  }) async {
    if (!isSafeWebFetchUrl(url)) {
      return null;
    }
    final a = await webFetch(url, maxBytes: maxBytes, timeoutMs: timeoutMs, cancel: cancel);
    return a == null ? null : HttpAnswer(a.status, a.body, headers: a.headers);
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async => null;
}
