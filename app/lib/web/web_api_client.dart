import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';

import '../core/desktop_platform.dart' show isSafeHttpsUrl;

/// Raw answer returned by a browser fetch transport.
typedef WebTransportAnswer = ({int status, Map<String, String> headers, Uint8List body});

/// Low-level browser fetch transport used by [WebApiClient].
typedef WebTransportFn = Future<WebTransportAnswer?> Function(
  String url, {
  String method,
  Map<String, String> headers,
  required int maxBytes,
  int timeoutMs,
  String mode,
  String credentials,
  String redirect,
  String referrerPolicy,
  CancelToken? cancel,
});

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

int _effectivePort(Uri uri) {
  if (uri.hasPort) return uri.port;
  return switch (uri.scheme.toLowerCase()) {
    'https' => 443,
    'http' => 80,
    _ => 0,
  };
}

bool _matchesOrigin(Uri target, Uri base) {
  if (target.scheme.isEmpty || base.scheme.isEmpty || target.host.isEmpty || base.host.isEmpty) {
    return false;
  }
  if (target.userInfo.isNotEmpty || base.userInfo.isNotEmpty) {
    return false;
  }
  return target.scheme.toLowerCase() == base.scheme.toLowerCase() &&
      target.host.toLowerCase() == base.host.toLowerCase() &&
      _effectivePort(target) == _effectivePort(base);
}

/// True only when [url] strictly matches [baseUri] origin and targets `/api/v1/*` or `/api/session`.
bool isSameOriginApiUrl(String url, {Uri? baseUri}) {
  final target = Uri.tryParse(url);
  final base = baseUri ?? Uri.base;
  if (target == null || !_matchesOrigin(target, base)) {
    return false;
  }
  return target.path.startsWith('/api/v1/') || target.path == '/api/session';
}

/// True only when [url] strictly matches [baseUri] origin and targets `/api/v1/*`.
bool isSameOriginFeedApiUrl(String url, {Uri? baseUri}) {
  final target = Uri.tryParse(url);
  final base = baseUri ?? Uri.base;
  if (target == null || !_matchesOrigin(target, base)) {
    return false;
  }
  return target.path.startsWith('/api/v1/');
}

bool _isSessionExpired(Map<String, String> headers) {
  for (final e in headers.entries) {
    if (e.key.toLowerCase() == 'x-rehlsw-session') {
      return e.value.trim().toLowerCase() == 'expired';
    }
  }
  return false;
}

/// Browser HTTP client enforcing strict same-origin `/api/v1/*` scoping and coalesced 401 session renewal.
class WebApiClient {
  WebApiClient(
    this._transport, {
    Uri Function()? baseUri,
    int Function()? nowMs,
  })  : _baseUri = baseUri ?? (() => Uri.base),
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const Map<String, String> _apiHeaders = <String, String>{'X-Rehlsw-Web': '1'};
  static const int _sessionTimeoutMs = 10000;
  static const int _sessionMaxBytes = 4096;

  final WebTransportFn _transport;
  final Uri Function() _baseUri;
  final int Function() _nowMs;

  Future<bool>? _renewing;
  String _renewingOrigin = '';

  Future<bool> _renewSession(String origin, int timeoutMs) {
    final pending = _renewing;
    if (pending != null && _renewingOrigin == origin) {
      return pending;
    }
    final t = timeoutMs < _sessionTimeoutMs ? timeoutMs : _sessionTimeoutMs;
    late final Future<bool> run;
    run = () async {
      try {
        final ans = await _transport(
          '$origin/api/session',
          method: 'POST',
          headers: _apiHeaders,
          maxBytes: _sessionMaxBytes,
          timeoutMs: t > 0 ? t : 1,
          mode: 'same-origin',
          credentials: 'same-origin',
          redirect: 'error',
          referrerPolicy: 'same-origin',
        );
        return ans != null && (ans.status == 204 || ans.status == 200);
      } on Object {
        return false;
      } finally {
        if (identical(_renewing, run)) {
          _renewing = null;
          _renewingOrigin = '';
        }
      }
    }();
    _renewing = run;
    _renewingOrigin = origin;
    return run;
  }

  Future<HttpAnswer?> getUrl(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    CancelToken? cancel,
  }) async {
    if (!isSafeWebFetchUrl(url)) {
      return null;
    }
    final base = _baseUri();
    final sameOriginApi = isSameOriginApiUrl(url, baseUri: base);
    if (!sameOriginApi) {
      final a = await _transport(
        url,
        method: 'GET',
        headers: const <String, String>{},
        maxBytes: maxBytes,
        timeoutMs: timeoutMs,
        mode: 'cors',
        credentials: 'omit',
        redirect: 'error',
        referrerPolicy: 'no-referrer',
        cancel: cancel,
      );
      return a == null ? null : HttpAnswer(a.status, a.body, headers: a.headers);
    }

    final startMs = _nowMs();
    final first = await _transport(
      url,
      method: 'GET',
      headers: _apiHeaders,
      maxBytes: maxBytes,
      timeoutMs: timeoutMs,
      mode: 'same-origin',
      credentials: 'same-origin',
      redirect: 'error',
      referrerPolicy: 'no-referrer',
      cancel: cancel,
    );
    if (first == null) {
      return null;
    }
    if (first.status != 401 ||
        !isSameOriginFeedApiUrl(url, baseUri: base) ||
        !_isSessionExpired(first.headers) ||
        (cancel?.isCancelled ?? false)) {
      return HttpAnswer(first.status, first.body, headers: first.headers);
    }

    final targetUri = Uri.parse(url);
    final elapsedBeforeRenew = _nowMs() - startMs;
    final budgetForRenew = timeoutMs - (elapsedBeforeRenew > 0 ? elapsedBeforeRenew : 0);
    if (budgetForRenew <= 0) {
      return HttpAnswer(first.status, first.body, headers: first.headers);
    }
    final renewed = await _renewSession(targetUri.origin, budgetForRenew);
    if (cancel?.isCancelled ?? false) {
      return null;
    }
    if (!renewed) {
      return HttpAnswer(first.status, first.body, headers: first.headers);
    }

    final elapsedAfterRenew = _nowMs() - startMs;
    final remainingMs = timeoutMs - (elapsedAfterRenew > 0 ? elapsedAfterRenew : 0);
    if (remainingMs <= 0) {
      return null;
    }
    final retry = await _transport(
      url,
      method: 'GET',
      headers: _apiHeaders,
      maxBytes: maxBytes,
      timeoutMs: remainingMs,
      mode: 'same-origin',
      credentials: 'same-origin',
      redirect: 'error',
      referrerPolicy: 'no-referrer',
      cancel: cancel,
    );
    return retry == null ? null : HttpAnswer(retry.status, retry.body, headers: retry.headers);
  }
}
