import 'dart:async';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'web_api_client.dart';
import 'web_fetch.dart';

export 'web_api_client.dart' show WebApiClient, isSafeWebFetchUrl, isSameOriginApiUrl, isSameOriginFeedApiUrl;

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
  const WebNetwork({this.apiClient});

  static final WebApiClient _sharedApiClient = WebApiClient(webFetch);

  final WebApiClient? apiClient;

  @override
  Future<String?> resolve(String host, int timeoutMs) async => parseIPv4(host) == null ? null : host;

  @override
  Future<UdpLink?> udp(String host, int port) async => null;

  @override
  Future<BulkUdp?> bulkUdp() async => null;

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => null;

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
  }) =>
      (apiClient ?? _sharedApiClient).getUrl(
        url,
        maxBytes: maxBytes,
        timeoutMs: timeoutMs,
        cancel: cancel,
      );

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async => null;
}
