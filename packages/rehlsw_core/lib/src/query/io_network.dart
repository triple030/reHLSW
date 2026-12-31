/// The real network and clock on dart:io.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../common/bytes.dart' show hexOf;
import '../common/datagram_sender.dart';
import '../common/debug_log.dart';
import '../common/gzip_io.dart' show gunzipBounded;
import '../common/http_pin_io.dart' show connectPinned, connectRawPinned, stripHostBrackets;
import '../common/ip.dart' show isOwnNetwork;
import '../common/proxy_io.dart';
import '../common/sha256.dart';
import 'bulk.dart' show BulkUdpRebinds;
import 'record.dart';
import 'transport.dart';

final RegExp _sha256HexRx = RegExp(r'^[0-9a-f]{64}$');

class SystemClock implements Clock, CancellableClock {
  final Stopwatch _sw = Stopwatch()..start();
  @override
  (Future<void>, void Function()) delayCancellable(int ms) {
    final c = Completer<void>();
    final t = Timer(ms <= 0 ? Duration.zero : Duration(milliseconds: ms), c.complete);
    return (c.future, t.cancel);
  }

  @override
  int nowMs() => _sw.elapsedMilliseconds;
  @override
  Future<void> delay(int ms) => Future<void>.delayed(ms <= 0 ? Duration.zero : Duration(milliseconds: ms));
}

class IoNetwork implements Network, PinnedHttp, UdpHealthMetrics {
  IoNetwork(
    this.clock, {
    Future<RawDatagramSocket> Function()? bindUdp,
    Future<List<InternetAddress>> Function(String host)? lookup,
    this.allowOwnHttp = true,
  })  : _bind = bindUdp ?? (() => RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)),
        _lookup = lookup;
  final Clock clock;

  /// The UDP socket maker (tests give a stand in).
  final Future<RawDatagramSocket> Function() _bind;

  /// Optional DNS lookup override (tests).
  final Future<List<InternetAddress>> Function(String host)? _lookup;

  /// When false, HTTP requests refuse literal loopback/private/own-network hosts too.
  /// DNS resolution of non-own hostnames into own-network IPs is always blocked.
  final bool allowOwnHttp;

  static bool _isOwnHost(String host) {
    var h = host.toLowerCase();
    while (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    return h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || isOwnNetwork(h);
  }

  static const int _dnsAllowCacheTtlMs = 60000;
  static const int _dnsAllowCacheMax = 512;
  static const int _bulkRcvBufBytes = 4 << 20;
  final Map<String, ({int atMs, List<InternetAddress> addrs})> _dnsAllowCache = {};
  final Map<String, ({int count, List<InternetAddress> addrs})> _activePins = {};

  void _pinEnter(String key, List<InternetAddress> addrs) {
    final prev = _activePins[key];
    _activePins[key] = (count: (prev?.count ?? 0) + 1, addrs: addrs);
  }

  void _pinLeave(String key) {
    final prev = _activePins[key];
    if (prev == null) return;
    if (prev.count <= 1) {
      _activePins.remove(key);
    } else {
      _activePins[key] = (count: prev.count - 1, addrs: prev.addrs);
    }
  }

  static void _setRcvBuf(RawDatagramSocket s, int bytes) {
    try {
      final int level;
      final int option;
      if (Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
        level = 0xFFFF;
        option = 0x1002;
      } else if (Platform.isLinux || Platform.isAndroid) {
        level = 1;
        option = 8;
      } else {
        return;
      }
      s.setRawOption(RawSocketOption.fromInt(level, option, bytes));
    } on Object {
      // OS cap or unsupported socket implementation (e.g. test fakes).
    }
  }

  Future<({bool ok, bool checkRemote, List<InternetAddress>? addrs})> _resolveHttpHost(
    Uri u,
    int timeoutMs, {
    bool ignoreProxy = false,
  }) async {
    final host = u.host;
    if (host.isEmpty) return (ok: false, checkRemote: false, addrs: null);
    if (_isOwnHost(host)) {
      if (!allowOwnHttp) return (ok: false, checkRemote: false, addrs: null);
      final literal = InternetAddress.tryParse(host);
      return (ok: true, checkRemote: false, addrs: literal == null ? null : <InternetAddress>[literal]);
    }
    if (!ignoreProxy) {
      final direct = systemProxy().find(u) == 'DIRECT';
      if (!direct && _lookup == null) return (ok: true, checkRemote: false, addrs: null);
    }
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      if (isOwnNetwork(literal.address)) return (ok: false, checkRemote: true, addrs: null);
      return (ok: true, checkRemote: true, addrs: <InternetAddress>[literal]);
    }
    final key = host.toLowerCase();
    final now = clock.nowMs();
    final cached = _dnsAllowCache[key];
    if (cached != null) {
      final age = now - cached.atMs;
      if (age >= 0 && age < _dnsAllowCacheTtlMs) {
        return (ok: true, checkRemote: true, addrs: cached.addrs);
      }
      _dnsAllowCache.remove(key);
    }
    final List<InternetAddress>? addrs;
    try {
      addrs = await withTimeout(clock, (_lookup ?? InternetAddress.lookup)(host), timeoutMs);
      if (addrs == null || addrs.isEmpty) return (ok: false, checkRemote: true, addrs: null);
      for (final addr in addrs) {
        if (isOwnNetwork(addr.address)) return (ok: false, checkRemote: true, addrs: null);
      }
    } on Object {
      return (ok: false, checkRemote: true, addrs: null);
    }
    final pinned = List<InternetAddress>.unmodifiable(addrs);
    if (_dnsAllowCache.length >= _dnsAllowCacheMax && !_dnsAllowCache.containsKey(key)) {
      _dnsAllowCache.remove(_dnsAllowCache.keys.first);
    }
    _dnsAllowCache[key] = (atMs: clock.nowMs(), addrs: pinned);
    return (ok: true, checkRemote: true, addrs: pinned);
  }

  Future<ConnectionTask<Socket>> _httpConnectionFactory(Uri uri, String? proxyHost, int? proxyPort) async {
    if (proxyHost != null && proxyPort != null) {
      return Socket.startConnect(proxyHost, proxyPort);
    }
    final host = uri.host;
    if (host.isEmpty) {
      throw const SocketException('Empty host');
    }
    final isSecure = uri.isScheme('https');
    final port = uri.port != 0 ? uri.port : (isSecure ? HttpClient.defaultHttpsPort : HttpClient.defaultHttpPort);
    if (_isOwnHost(host)) {
      if (!allowOwnHttp) {
        throw SocketException('Own network blocked: $host');
      }
      final literal = InternetAddress.tryParse(host);
      if (literal != null) return connectPinned(uri, <InternetAddress>[literal]);
      return isSecure ? SecureSocket.startConnect(host, port) : Socket.startConnect(host, port);
    }
    final key = host.toLowerCase();
    final active = _activePins[key];
    if (active != null) {
      return connectPinned(uri, active.addrs);
    }
    final cached = _dnsAllowCache[key];
    if (cached != null) {
      final age = clock.nowMs() - cached.atMs;
      if (age >= 0 && age < _dnsAllowCacheTtlMs) {
        return connectPinned(uri, cached.addrs);
      }
    }
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      if (isOwnNetwork(literal.address)) {
        throw SocketException('Own network blocked: $host');
      }
      return connectPinned(uri, <InternetAddress>[literal]);
    }
    // Proxy fallback to DIRECT or evicted cache: resolve and validate before dialing.
    final resolved = await _resolveHttpHost(uri, 15000, ignoreProxy: true);
    if (!resolved.ok || resolved.addrs == null || resolved.addrs!.isEmpty) {
      throw SocketException('Refused host: $host');
    }
    return connectPinned(uri, resolved.addrs!);
  }

  /// UDP packets the system never took (checks; [DatagramSender] waits for a busy socket first).
  @override
  int unsent = 0;

  /// Pass sockets bound again after a send stayed busy or an error event (checks, 16 X91a).
  @override
  int rebinds = 0;

  HttpClient? _http;
  bool _closed = false;
  final Set<_IoUdp> _activeUdp = <_IoUdp>{};
  final Set<_IoBulk> _activeBulk = <_IoBulk>{};
  final Set<_IoTcp> _activeTcp = <_IoTcp>{};

  HttpClient _sharedHttp() => _http ??= (HttpClient()
    ..findProxy = ((uri) => systemProxy().find(uri))
    ..connectionFactory = _httpConnectionFactory
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 10)
    ..connectionTimeout = const Duration(seconds: 15));

  /// Closes the shared HTTP client, idle pooled connections, and all active UDP/TCP sockets,
  /// refusing further binds or HTTP requests.
  void close({bool force = false}) {
    _closed = true;
    _http?.close(force: force);
    _http = null;
    for (final u in _activeUdp.toList()) {
      u.close();
    }
    _activeUdp.clear();
    for (final b in _activeBulk.toList()) {
      b.close();
    }
    _activeBulk.clear();
    for (final t in _activeTcp.toList()) {
      t.close();
    }
    _activeTcp.clear();
  }

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    if (_closed) return null;
    final ip = InternetAddress.tryParse(host);
    if (ip != null) return ip.type == InternetAddressType.IPv4 ? ip.address : null;
    final r = await withTimeout(clock, InternetAddress.lookup(host, type: InternetAddressType.IPv4), timeoutMs);
    if (_closed || r == null || r.isEmpty) return null;
    return r.first.address;
  }

  @override
  Future<UdpLink?> udp(String host, int port) async {
    if (_closed) return null;
    final ip = InternetAddress.tryParse(host);
    // queries are IPv4 (02 rule 93a): an IPv6 address is no answer, never a send error
    if (ip == null || ip.type != InternetAddressType.IPv4 || port < 1 || port > 65535) return null;
    try {
      final s = await _bind();
      if (_closed) {
        s.close();
        return null;
      }
      final link = _IoUdp(s, ip, port, clock, this);
      _activeUdp.add(link);
      return link;
    } on SocketException {
      return null;
    }
  }

  /// A socket that may send to broadcast addresses (LAN search, 09 N49).
  Future<BulkUdp?> broadcastUdp() async {
    if (_closed) return null;
    RawDatagramSocket? s;
    try {
      s = await _bind();
      if (_closed) {
        s.close();
        return null;
      }
      s.broadcastEnabled = true;
      final link = _IoBulk(s, clock, this, broadcast: true);
      _activeBulk.add(link);
      return link;
    } on Object {
      s?.close();
      return null;
    }
  }

  @override
  Future<BulkUdp?> bulkUdp() async {
    if (_closed) return null;
    try {
      final s = await _bind();
      if (_closed) {
        s.close();
        return null;
      }
      _setRcvBuf(s, _bulkRcvBufBytes);
      final link = _IoBulk(s, clock, this);
      _activeBulk.add(link);
      return link;
    } on SocketException {
      return null;
    }
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    if (_closed) return null;
    // a port past the range (a template's port offset) is no answer, not a throw (dart:io throws ArgumentError)
    if (port < 1 || port > 65535) return null;
    try {
      final s = await Socket.connect(host, port, timeout: Duration(milliseconds: timeoutMs)); // ignore: close_sinks
      if (_closed) {
        s.destroy();
        return null;
      }
      try {
        s.setOption(SocketOption.tcpNoDelay, true);
      } on Object {
        s.destroy();
        return null;
      }
      final link = _IoTcp(s, clock, this);
      _activeTcp.add(link);
      return link;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    if (_closed) return null;
    final u = Uri.tryParse(url);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return null;
    final startMs = clock.nowMs();
    final resolved = await _resolveHttpHost(u, timeoutMs);
    if (_closed || !resolved.ok) return null;
    final checkRemote = resolved.checkRemote;
    final pinKey = resolved.addrs != null && !_isOwnHost(u.host) ? u.host.toLowerCase() : null;
    final elapsedMs = clock.nowMs() - startMs;
    final minHttpMs = timeoutMs < 1000 ? timeoutMs : 1000;
    final remainingMs = timeoutMs - (elapsedMs > 0 ? elapsedMs : 0);
    final httpTimeoutMs = remainingMs < minHttpMs ? minHttpMs : remainingMs;
    final client = _sharedHttp();
    HttpClientRequest? req;
    var done = false;
    var timedOut = false;
    if (pinKey != null) _pinEnter(pinKey, resolved.addrs!);
    try {
      final f = () async {
        HttpAnswer? none;
        final rq = await client.getUrl(u);
        if (timedOut) {
          rq.abort();
          return none;
        }
        req = rq;
        rq.followRedirects = false;
        final callerSetsEncoding =
            headers?.keys.any((k) => k.toLowerCase() == HttpHeaders.acceptEncodingHeader) ?? false;
        rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        if (!callerSetsEncoding) {
          rq.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
        }
        headers?.forEach(rq.headers.set);
        final rs = await rq.close();
        if (timedOut) {
          rq.abort();
          return none;
        }
        final remote = rs.connectionInfo?.remoteAddress.address;
        if (checkRemote && remote != null && isOwnNetwork(remote)) {
          rq.abort();
          return none;
        }
        if (rs.contentLength > maxBytes) {
          final sub = rs.listen(null);
          unawaited(sub.cancel());
          return none;
        }
        final b = BytesBuilder(copy: false);
        await for (final chunk in rs) {
          b.add(chunk);
          if (b.length > maxBytes) return none;
        }
        // a header sent twice: the first value (HttpHeaders.value throws on more than one)
        final resHeaders = <String, String>{
          for (final h in ['etag', 'retry-after', 'content-encoding', 'date'])
            if (rs.headers[h]?.firstOrNull case final v?) h: v
        };
        var body = b.takeBytes();
        if (!callerSetsEncoding &&
            (resHeaders['content-encoding']?.trim().toLowerCase() == 'gzip') &&
            body.isNotEmpty) {
          final unpacked = gunzipBounded(body, maxBytes);
          if (unpacked == null) return none;
          body = unpacked;
          resHeaders.remove('content-encoding');
        }
        return HttpAnswer(rs.statusCode, body, headers: resHeaders);
      }();
      final ans = await withTimeout<HttpAnswer?>(clock, f, httpTimeoutMs);
      done = true;
      if (ans == null) {
        timedOut = true;
        req?.abort();
      }
      return ans;
    } on Object {
      timedOut = true;
      if (!done) req?.abort();
      return null;
    } finally {
      if (pinKey != null) _pinLeave(pinKey);
    }
  }

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    if (_closed) return null;
    final u = Uri.tryParse(url);
    final pin = pinSha256.toLowerCase();
    if (u == null || u.scheme != 'https' || !_sha256HexRx.hasMatch(pin)) return null;
    final resolved = await _resolveHttpHost(u, timeoutMs);
    if (_closed || !resolved.ok) return null;
    final checkRemote = resolved.checkRemote;
    bool certMatchesPin(X509Certificate cert, String host, int port) =>
        host.toLowerCase() == u.host.toLowerCase() && port == u.port && hexOf(sha256(cert.der)) == pin;
    final client = HttpClient()
      ..findProxy = systemProxy().find
      ..autoUncompress = false
      ..connectionTimeout = Duration(milliseconds: timeoutMs)
      ..badCertificateCallback = certMatchesPin
      ..connectionFactory = (uri, proxyHost, proxyPort) async {
        if (proxyHost != null && proxyPort != null) {
          return Socket.startConnect(proxyHost, proxyPort);
        }
        final port = uri.port != 0 ? uri.port : HttpClient.defaultHttpsPort;
        bool onBadCert(X509Certificate cert) => certMatchesPin(cert, uri.host, port);
        if (resolved.addrs != null && resolved.addrs!.isNotEmpty) {
          return connectPinned(uri, resolved.addrs!, onBadCertificate: onBadCert);
        }
        if (_isOwnHost(uri.host)) {
          if (!allowOwnHttp) throw SocketException('Own network blocked: ${uri.host}');
          return SecureSocket.startConnect(uri.host, port, onBadCertificate: onBadCert);
        }
        // Proxy fallback to DIRECT: resolve and validate before connecting.
        final directRes = await _resolveHttpHost(uri, timeoutMs, ignoreProxy: true);
        if (!directRes.ok || directRes.addrs == null || directRes.addrs!.isEmpty) {
          throw SocketException('Refused host: ${uri.host}');
        }
        return connectPinned(uri, directRes.addrs!, onBadCertificate: onBadCert);
      };
    try {
      final f = () async {
        HttpAnswer? none;
        final rq = await client.getUrl(u);
        rq.followRedirects = false;
        rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        final rs = await rq.close();
        final remote = rs.connectionInfo?.remoteAddress.address;
        if (checkRemote && remote != null && isOwnNetwork(remote)) {
          rq.abort();
          return none;
        }
        if (rs.contentLength > maxBytes) return none;
        final b = BytesBuilder(copy: false);
        await for (final chunk in rs) {
          b.add(chunk);
          if (b.length > maxBytes) return none;
        }
        return HttpAnswer(rs.statusCode, b.takeBytes());
      }();
      return await withTimeout<HttpAnswer?>(clock, f, timeoutMs);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    final u = Uri.tryParse(url);
    if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
    final until = clock.nowMs() + timeoutMs;
    final resolved = await _resolveHttpHost(u, timeoutMs, ignoreProxy: true);
    if (!resolved.ok) return null;
    String? presented;
    RawSocket? raw;
    RawSecureSocket? secure;
    try {
      final connectLeft = until - clock.nowMs();
      if (connectLeft <= 0) return null;
      final port = u.port != 0 ? u.port : HttpClient.defaultHttpsPort;
      final addrs = resolved.addrs;
      if (addrs != null && addrs.isNotEmpty) {
        raw = await connectRawPinned(addrs, port, timeoutMs: connectLeft);
      } else {
        raw = await RawSocket.connect(u.host, port, timeout: Duration(milliseconds: connectLeft));
      }
      if (resolved.checkRemote && isOwnNetwork(raw.remoteAddress.address)) return null;
      final tlsLeft = until - clock.nowMs();
      if (tlsLeft <= 0) return null;
      final sniHost = stripHostBrackets(u.host);
      // never accepts: only the presented pin is noted
      final secFuture = RawSecureSocket.secure(
        raw,
        host: sniHost,
        onBadCertificate: (c) {
          presented = hexOf(sha256(c.der));
          return false;
        },
      );
      secure = await secFuture.timeout(
        Duration(milliseconds: tlsLeft),
        onTimeout: () {
          unawaited(secFuture.then((s) => s.close(), onError: (Object _) {}));
          throw TimeoutException('TLS handshake timed out', Duration(milliseconds: tlsLeft));
        },
      );
    } on Object {
      // refused or no answer
    } finally {
      try {
        if (secure != null) {
          unawaited(secure.close().then<void>((_) {}, onError: (Object _) {}));
        }
      } on Object {
        // ignore close errors
      }
      try {
        if (raw != null) {
          unawaited(raw.close().then<void>((_) {}, onError: (Object _) {}));
        }
      } on Object {
        // ignore close errors
      }
    }
    return presented;
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    if (_closed) return null;
    if (port < 1 || port > 65535 || host.isEmpty) return null;
    final Uri u;
    try {
      u = Uri(scheme: 'http', host: host, port: port, path: path.isEmpty ? '/' : path);
    } on FormatException {
      return null;
    }
    final resolved = await _resolveHttpHost(u, timeoutMs);
    if (_closed || !resolved.ok) return null;
    final checkRemote = resolved.checkRemote;
    final pinKey = resolved.addrs != null && !_isOwnHost(u.host) ? u.host.toLowerCase() : null;
    final client = _sharedHttp();
    HttpClientRequest? req;
    var done = false;
    var timedOut = false;
    if (pinKey != null) _pinEnter(pinKey, resolved.addrs!);
    try {
      final f = () async {
        HttpAnswer? none;
        final rq = await client.get(host, port, path);
        if (timedOut) {
          rq.abort();
          return none;
        }
        req = rq;
        rq.followRedirects = false;
        rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        final rs = await rq.close();
        if (timedOut) {
          rq.abort();
          return none;
        }
        final remote = rs.connectionInfo?.remoteAddress.address;
        if (checkRemote && remote != null && isOwnNetwork(remote)) {
          rq.abort();
          return none;
        }
        if (rs.contentLength > maxBytes) {
          final sub = rs.listen(null);
          unawaited(sub.cancel());
          return none;
        }
        final b = BytesBuilder(copy: false);
        await for (final chunk in rs) {
          b.add(chunk);
          if (b.length > maxBytes) return none;
        }
        return HttpAnswer(rs.statusCode, b.takeBytes());
      }();
      final ans = await withTimeout<HttpAnswer?>(clock, f, timeoutMs);
      done = true;
      if (ans == null) {
        timedOut = true;
        req?.abort();
      }
      return ans;
    } on Object {
      timedOut = true;
      if (!done) req?.abort();
      return null;
    } finally {
      if (pinKey != null) _pinLeave(pinKey);
    }
  }
}

class _IoUdp implements UdpLink, LocalPortUdp, TimedUdpLink, ReusableUdpLink {
  _IoUdp(this._s, this._ip, this._port, this._clock, this._net)
      : _q = ItemQueue<(Uint8List, int)>(_clock, max: 2000),
        _tx = DatagramSender(_s) {
    _sub = _s.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final rxAt = _clock.nowMs();
      for (var n = 0; n < 64; n++) {
        final d = safeReceive(_s);
        if (d == null) break;
        if (d.address.address != _ip.address || d.port != _port) continue;   // strangers are dropped
        _q.add((d.data, rxAt));
      }
    }, onError: (Object _) { // a socket error is no answer (02 rule 93b)
      _dead = true;
      _q.close();
    }, onDone: () {
      // the system closed the socket (the address is unreachable): no wait for an answer, no send loop on a dead socket
      _dead = true;
      _q.close();
    });
  }
  bool _dead = false;
  final RawDatagramSocket _s;
  final InternetAddress _ip;
  final int _port;
  final Clock _clock;
  final IoNetwork _net;
  final DatagramSender _tx;
  final ItemQueue<(Uint8List, int)> _q;
  late final StreamSubscription<RawSocketEvent> _sub;

  @override
  int get localPort => _s.port;

  @override
  bool get isAlive => !_dead && !_tx.stuck && !_tx.failed;

  @override
  void drain() => _q.clear();

  @override
  Future<void> send(List<int> b) async {
    if (_dead || !await _tx.send(b, _ip, _port)) _net.unsent++;
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    final m = await _q.take(timeoutMs);
    return m?.$1;
  }

  @override
  Future<(Uint8List, int)?> receiveTimed(int timeoutMs) => _q.take(timeoutMs);

  @override
  void close() {
    _dead = true;
    _net._activeUdp.remove(this);
    _q.close();
    unawaited(_sub.cancel());
    _s.close();
  }
}

/// 16 X91b: on Windows a datagram socket can stop taking packets: every send stays busy (measured on a Rust list after an
/// unreachable server: 1 packet a second, over 15 minutes for 460 servers), or the system closes it. A pass socket whose
/// send stayed busy for the sender's whole wait, that raised an error event or was closed is bound again and the packet
/// sent once more. The old socket is still read (answers to its packets come there) until [keepOld] newer ones exist or
/// the pass ends; at most [maxFruitless] binds in a row without a packet taken.
class _IoBulk implements BulkUdp, TimedBulkUdp, ClosableBulkUdp, BulkUdpRebinds {
  _IoBulk(RawDatagramSocket s, this._clock, this._net, {this.broadcast = false})
      : _q = ItemQueue<(Uint8List, Endpoint, int)>(_clock, max: 65536) {
    _use(s);
  }
  static const int maxFruitless = 8;
  static const int keepOld = 4;
  static const int _addrCacheMax = 8192;
  final bool broadcast;
  final Clock _clock;
  final Map<String, InternetAddress> _addrCache = {};
  late RawDatagramSocket _s;
  final IoNetwork _net;
  late DatagramSender _tx;
  final ItemQueue<(Uint8List, Endpoint, int)> _q;
  StreamSubscription<RawSocketEvent>? _sub;
  final List<(RawDatagramSocket, StreamSubscription<RawSocketEvent>?)> _old = [];
  bool _broken = false, _closed = false, _reboundPending = false;
  String _brokenReason = '';
  @override
  int rebinds = 0;
  int _fruitless = 0;
  Future<void>? _rebinding;

  @override
  bool get isClosed => _closed;

  /// Sockets of this pass still open (checks).
  int get openSockets => _closed ? 0 : 1 + _old.length;

  /// Non-fatal Windows ICMP errors on an unconnected bulk UDP socket:
  /// 10054 (WSAECONNRESET) and 1232 (ERROR_NETWORK_UNREACHABLE).
  static bool _isNonFatalUdpError(Object err) {
    if (err is! SocketException) return false;
    final code = err.osError?.errorCode;
    return code == 10054 || code == 1232;
  }

  void _use(RawDatagramSocket s) {
    _s = s;
    _tx = DatagramSender(s);
    _broken = false;
    _brokenReason = '';
    _sub = s.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final rxAt = _clock.nowMs();
      for (var n = 0; n < 64; n++) {
        final d = safeReceive(s);
        if (d == null) break;
        _q.add((d.data, Endpoint(d.address.address, d.port), rxAt));
      }
    }, onError: (Object err) {
      if (_isNonFatalUdpError(err)) return;
      if (identical(s, _s)) {
        _broken = true;
        final code = err is SocketException ? err.osError?.errorCode : null;
        _brokenReason = code != null ? 'err=$code' : 'err=${DebugLog.safeVal('err', '$err', maxLen: 48)}';
      }
    }, onDone: () {
      if (identical(s, _s)) {
        _broken = true;
        if (_brokenReason.isEmpty) _brokenReason = 'done';
      }
    });
  }

  static void _shut(RawDatagramSocket s, StreamSubscription<RawSocketEvent>? sub) {
    unawaited(sub?.cancel());
    try {
      s.close();
    } on Object {
      // a broken socket may refuse its close
    }
  }

  Future<void> _rebind(String reason) async {
    if (_closed || _net._closed) return;
    final old = _s, prevTx = _tx, sub = _sub;
    RawDatagramSocket? s;
    try {
      s = await _net._bind();
      // the flag of the old socket is not read: a broken socket throws on it
      if (broadcast) s.broadcastEnabled = true;
      IoNetwork._setRcvBuf(s, IoNetwork._bulkRcvBufBytes);
      if (_closed || _net._closed) {
        s.close();
        return;
      }
      _use(s);
      rebinds++;
      _net.rebinds++;
      _reboundPending = true;
    } on Object catch (e) {
      if (identical(_s, s)) {
        _s = old;
        _tx = prevTx;
        _sub = sub;
      }
      try {
        s?.close();
      } on Object {
        // ignore close failure on broken socket
      }
      _fruitless++;
      // keep the old socket: sends fail one by one
      if (DebugLog.enabled) {
        DebugLog.log(
          'net',
          'udp_rebind failed reason=$reason fruitless=$_fruitless err=${DebugLog.safeVal('err', '$e', maxLen: 96)}',
        );
      }
      return;
    }
    _old.add((old, sub));
    while (_old.length > keepOld) {
      final (o, os) = _old.removeAt(0);
      _shut(o, os);
    }
    if (DebugLog.enabled) {
      DebugLog.log(
        'net',
        'udp_rebind reason=$reason rebinds=$rebinds totalRebinds=${_net.rebinds} fruitless=$_fruitless openSockets=$openSockets broadcast=$broadcast',
      );
    }
  }

  InternetAddress? _parseAddr(String host) {
    final cached = _addrCache[host];
    if (cached != null) return cached;
    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      if (_addrCache.length >= _addrCacheMax) _addrCache.clear();
      _addrCache[host] = ip;
    }
    return ip;
  }

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    if (_closed) return;
    final ip = _parseAddr(to.host);
    if (ip == null) return;
    if (ip.type != InternetAddressType.IPv4) {
      _net.unsent++; // an IPv4 socket (02 rule 93a)
      return;
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_closed) return;
      if ((_broken || _tx.stuck) && !_closed && _fruitless < maxFruitless) {
        final reason = _broken
            ? (_brokenReason.isNotEmpty ? _brokenReason : 'broken')
            : (_tx.stuck ? 'stuck' : 'failed');
        await (_rebinding ??= _rebind(reason).whenComplete(() => _rebinding = null));
      }
      if (_closed) return;
      final tx = _tx;
      if (await tx.send(b, ip, to.port)) {
        if (identical(tx, _tx)) {
          _fruitless = 0;
          _reboundPending = false;
        }
        return;
      }
      if (identical(tx, _tx) && _reboundPending) {
        _reboundPending = false;
        _fruitless++;
      }
      // a socket that stayed busy or was closed is bound again and the packet sent once more
      if (!tx.stuck && !_broken && !tx.failed) break;
      if (tx.failed && !tx.stuck) {
        _broken = true;
        if (_brokenReason.isEmpty) _brokenReason = 'send_failed';
      }
      if (_closed || _fruitless >= maxFruitless) break;
    }
    if (!_closed) _net.unsent++;
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    final m = await _q.take(timeoutMs);
    return m == null ? null : (m.$1, m.$2);
  }

  @override
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs) => _q.take(timeoutMs);

  @override
  void close() {
    _closed = true;
    _net._activeBulk.remove(this);
    _addrCache.clear();
    _q.close();
    for (final (o, os) in _old) {
      _shut(o, os);
    }
    _old.clear();
    unawaited(_sub?.cancel());
    _shut(_s, null);
  }
}

/// One datagram, or null: Windows reports an ICMP error of an earlier send here (16 X91a, errno 1232); never thrown.
Datagram? safeReceive(RawDatagramSocket s) {
  try {
    return s.receive();
  } on SocketException {
    return null;
  }
}

class _IoTcp implements TcpLink {
  static const int _highWaterBytes = 2 * 1024 * 1024;
  static const int _lowWaterBytes = 512 * 1024;
  static const int _highWaterChunks = 4096;
  static const int _lowWaterChunks = 1024;

  _IoTcp(this._s, Clock clock, this._net) : _q = PacketQueue(clock, max: 1 << 30) {
    _sub = _s.listen(_onData, onDone: () {
      _done = true;
      _q.close();
    }, onError: (Object _) {
      _done = true;
      _q.close();
    });
  }
  final Socket _s;
  final IoNetwork _net;
  final PacketQueue _q;
  late final StreamSubscription<Uint8List> _sub;
  bool _done = false;
  bool _paused = false;
  int _queuedBytes = 0;
  Uint8List? _rest;

  void _onData(Uint8List chunk) {
    if (chunk.isEmpty) return;
    _queuedBytes += chunk.length;
    _q.add(chunk);
    if (!_paused && (_queuedBytes >= _highWaterBytes || _q.length >= _highWaterChunks)) {
      _paused = true;
      _sub.pause();
    }
  }

  @override
  Future<void> write(List<int> b) async {
    try {
      _s.add(b);
      await _s.flush();
    } on Object {
      // a write error ends the conversation; the next read sees the close
    }
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    var chunk = _rest;
    _rest = null;
    chunk ??= await _q.take(timeoutMs);
    if (chunk == null) return _done ? Uint8List(0) : null;
    final Uint8List out;
    if (chunk.length > max) {
      _rest = Uint8List.sublistView(chunk, max);
      out = Uint8List.sublistView(chunk, 0, max);
    } else {
      out = chunk;
    }
    _queuedBytes -= out.length;
    if (_queuedBytes < 0) _queuedBytes = 0;
    if (_paused && !_done && _queuedBytes <= _lowWaterBytes && _q.length <= _lowWaterChunks) {
      _paused = false;
      _sub.resume();
    }
    return out;
  }

  @override
  void close() {
    _done = true;
    _net._activeTcp.remove(this);
    _q.close();
    unawaited(_sub.cancel());
    _s.destroy();
  }
}
