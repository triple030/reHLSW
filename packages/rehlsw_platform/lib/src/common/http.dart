import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' as core_io;

import 'crypto.dart';
import 'log.dart';

/// One request. Headers as given (the transport adds nothing but Host and Content-Length).
class HttpReq {
  HttpReq(this.method, this.url, {Map<String, String>? headers, this.body}) : headers = headers ?? {};
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final List<int>? body;
}

/// One answer: status, headers (lower case names), the body as a stream (read it bounded with [readBounded]).
class HttpAns {
  HttpAns(this.status, Map<String, String> headers, this.body) : headers = {for (final e in headers.entries) e.key.toLowerCase(): e.value};
  HttpAns.bytes(int status, Map<String, String> headers, List<int> body)
      : this(status, headers, Stream<List<int>>.value(Uint8List.fromList(body)));
  final int status;
  final Map<String, String> headers;
  final Stream<List<int>> body;
  int? get contentLength => int.tryParse(headers['content-length'] ?? '');

  /// The body discarded (frees the connection), bounded in bytes and time so slow bodies cannot hang.
  Future<void> drain({int maxBytes = 64 * 1024, Duration timeout = const Duration(seconds: 2)}) {
    final done = Completer<void>();
    StreamSubscription<List<int>>? sub;
    Timer? timer;
    var seen = 0;
    void finish() {
      timer?.cancel();
      if (!done.isCompleted) done.complete();
    }

    try {
      sub = body.listen(
        (chunk) {
          seen += chunk.length;
          if (seen > maxBytes) {
            unawaited(sub?.cancel().catchError((Object _) {}));
            finish();
          }
        },
        onError: (Object _) => finish(),
        onDone: finish,
        cancelOnError: true,
      );
      timer = Timer(timeout, () {
        unawaited(sub?.cancel().catchError((Object _) {}));
        finish();
      });
    } on Object {
      finish();
    }
    return done.future;
  }
}

/// The network as the platform uses it, injectable for tests. Never follows a redirect by itself.
abstract class HttpTransport {
  Future<HttpAns> send(HttpReq req, {required Duration timeout});
  void close();
}

/// Reads at most [max] bytes; null when the stream has more (it stops reading there). Throws [TimeoutException] after [timeout].
Future<Uint8List?> readBounded(Stream<List<int>> s, int max, {Duration? timeout}) async {
  final out = BytesBuilder(copy: false);
  final done = Completer<Uint8List?>();
  late StreamSubscription<List<int>> sub;
  Timer? t;
  sub = s.listen((chunk) {
    if (out.length + chunk.length > max) {
      t?.cancel();
      unawaited(sub.cancel());
      if (!done.isCompleted) done.complete(null);
      return;
    }
    out.add(chunk);
  }, onError: (Object e, StackTrace st) {
    t?.cancel();
    if (!done.isCompleted) done.completeError(e, st);
  }, onDone: () {
    t?.cancel();
    if (!done.isCompleted) done.complete(out.takeBytes());
  }, cancelOnError: true);
  if (timeout != null) {
    t = Timer(timeout, () {
      unawaited(sub.cancel());
      if (!done.isCompleted) done.completeError(TimeoutException('read', timeout));
    });
  }
  return done.future;
}

/// A certificate pin: SHA-256 of the DER certificate as 64 lower hex, ignoring colons and case, or empty if invalid.
String pinOf(String? fp) {
  final p = (fp ?? '').replaceAll(':', '').trim().toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(p) ? p : '';
}

/// The real network: dart:io HttpClient, no automatic redirects, no automatic unpacking, connect timeout 10 s.
/// With a pin only the certificate with that SHA-256 is accepted, checked before anything is sent; without one the system check applies (16 X20).
class IoTransport implements HttpTransport {
  IoTransport({String pin = '', this.connectTimeout = const Duration(seconds: 10), this.log}) : pin = pinOf(pin) {
    _client = HttpClient()
      ..autoUncompress = false
      ..userAgent = null
      ..idleTimeout = const Duration(seconds: 15);
    // the system proxy (16 X98); a pinned backend connects directly (its own socket)
    if (this.pin.isNotEmpty) {
      _client.connectionFactory = _pinned;
    } else {
      _client.findProxy = core_io.systemProxy().find;
    }
    _client.connectionTimeout = connectTimeout;
  }

  final String pin;
  final Duration connectTimeout;
  final Log? log;
  late final HttpClient _client;

  Future<ConnectionTask<Socket>> _pinned(Uri uri, String? proxyHost, int? proxyPort) async {
    if (uri.scheme != 'https') throw const HandshakeException('A pinned connection is https only.');
    final task = await SecureSocket.startConnect(uri.host, uri.hasPort ? uri.port : 443,
        context: SecurityContext(withTrustedRoots: false), onBadCertificate: (c) => sha256Hex(c.der) == pin);
    var cancelled = false;
    final done = Completer<Socket>();
    Timer? timer;
    void cancel() {
      if (cancelled) return;
      cancelled = true;
      timer?.cancel();
      task.cancel();
    }

    timer = Timer(connectTimeout, () {
      cancel();
      if (!done.isCompleted) done.completeError(TimeoutException('connect', connectTimeout));
    });
    unawaited(task.socket.then((s) {
      timer?.cancel();
      if (cancelled || done.isCompleted) {
        s.destroy();
        return;
      }
      final cert = s.peerCertificate;
      if (cert == null || sha256Hex(cert.der) != pin) {
        s.destroy();
        done.completeError(const HandshakeException('The certificate does not match the pin.'));
        return;
      }
      done.complete(s);
    }, onError: (Object e, StackTrace st) {
      timer?.cancel();
      if (!done.isCompleted) done.completeError(e, st);
    }));
    return ConnectionTask.fromSocket(done.future, cancel);
  }

  @override
  Future<HttpAns> send(HttpReq req, {required Duration timeout}) async {
    final sw = Stopwatch()..start();
    HttpClientRequest? active;
    var timedOut = false;
    try {
      final r = await () async {
        final q = await _client.openUrl(req.method, req.url);
        if (timedOut) {
          q.abort();
          throw TimeoutException('connect', timeout);
        }
        active = q;
        q.followRedirects = false;
        q.persistentConnection = true;
        // dart:io asks for gzip by itself; this client never unpacks, so a caller that wants packed bytes says so itself
        q.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        req.headers.forEach(q.headers.set);
        final b = req.body;
        if (b != null) {
          q.contentLength = b.length;
          q.add(b);
        }
        return q.close();
      }().timeout(timeout);
      final h = <String, String>{};
      r.headers.forEach((k, v) => h[k] = v.join(', '));
      log?.detail('backend ${req.method} ${req.url.path}: ${r.statusCode}, ${sw.elapsedMilliseconds} ms, ${r.contentLength < 0 ? '?' : r.contentLength} bytes');
      return HttpAns(r.statusCode, h, r);
    } on TimeoutException catch (e) {
      timedOut = true;
      active?.abort();
      log?.detail('backend ${req.method} ${req.url.path}: ${e.runtimeType} after ${sw.elapsedMilliseconds} ms');
      rethrow;
    } on Object catch (e) {
      timedOut = true;
      active?.abort();
      log?.detail('backend ${req.method} ${req.url.path}: ${e.runtimeType} after ${sw.elapsedMilliseconds} ms');
      rethrow;
    }
  }

  @override
  void close() => _client.close(force: true);
}

/// A transport answered by a function (tests, the contract backend). Records every request.
class FakeTransport implements HttpTransport {
  FakeTransport(this.handler);
  final FutureOr<HttpAns> Function(HttpReq req) handler;
  final List<HttpReq> sent = [];

  @override
  Future<HttpAns> send(HttpReq req, {required Duration timeout}) async {
    sent.add(req);
    return handler(req);
  }

  @override
  void close() {}
}

/// JSON answer helper for fakes.
HttpAns jsonAns(int status, Object? body, {Map<String, String> headers = const {}}) =>
    HttpAns.bytes(status, {'content-type': 'application/json', ...headers}, utf8.encode(jsonEncode(body)));
