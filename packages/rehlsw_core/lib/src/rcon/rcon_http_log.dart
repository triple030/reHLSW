/// Strictly bounded HTTP/1.1 receiver for CS2 `logaddress_add_http` streams.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'rcon_session.dart';

/// Constant-time string comparison for bearer/path tokens (always inspects every unit, no early exit).
bool constantTimeEquals(String a, String b) {
  final au = a.codeUnits;
  final bu = b.codeUnits;
  var diff = au.length ^ bu.length;
  final len = au.length < bu.length ? au.length : bu.length;
  for (var i = 0; i < len; i++) {
    diff |= au[i] ^ bu[i];
  }
  return diff == 0;
}

/// Generates a cryptographically random 32-character lowercase hexadecimal token (128 bits).
String generateHttpLogToken([Random? random]) {
  final rng = random ?? Random.secure();
  final sb = StringBuffer();
  for (var i = 0; i < 16; i++) {
    sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _sanitizeServerId(String raw) {
  final clean = raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
  if (clean.isEmpty) return 'srv';
  return clean.length > 64 ? clean.substring(0, 64) : clean;
}

/// Strictly bounded HTTP/1.1 server for CS2 `logaddress_add_http`.
///
/// Enforces max 1 MB body, max 64 headers, max 32 concurrent connections, 60 s request deadline,
/// chunked transfer decoding, HTTP/1.1 keep-alive, and constant-time 32-hex token validation at `/log/<token>/<serverId>`.
class RconHttpLogServer implements HttpLogReceiver {
  RconHttpLogServer._(
    this._server,
    this.address,
    this.token,
    this.serverId, {
    this.allowedHost = '',
    this.maxBodyBytes = defaultMaxBodyBytes,
    this.maxHeaders = defaultMaxHeaders,
    this.maxHeaderBytes = defaultMaxHeaderBytes,
    this.maxConnections = defaultMaxConnections,
    this.maxConnectionsPerIp = defaultMaxConnectionsPerIp,
    this.requestTimeout = defaultRequestTimeout,
    this.headerTimeout = defaultHeaderTimeout,
    this.maxChunks = defaultMaxChunks,
    this.flushTimeout = defaultFlushTimeout,
  }) {
    _acceptSub = _server.listen(_onSocket, onError: (Object _) {});
  }

  static const int defaultMaxBodyBytes = 1024 * 1024;
  static const int defaultMaxHeaders = 64;
  static const int defaultMaxHeaderBytes = 16 * 1024;
  static const int defaultMaxConnections = 32;
  static const int defaultMaxConnectionsPerIp = 8;
  static const int defaultMaxChunks = 4096;
  static const Duration defaultRequestTimeout = Duration(seconds: 60);
  static const Duration defaultHeaderTimeout = Duration(seconds: 5);
  static const Duration defaultFlushTimeout = Duration(seconds: 5);

  final ServerSocket _server;
  late final StreamSubscription<Socket> _acceptSub;
  final Set<Socket> _activeSockets = {};
  final Map<String, int> _connsByIp = {};
  final StreamController<String> _lines = StreamController<String>.broadcast();
  bool _closed = false;
  int _dropped = 0;

  @override
  final String address;
  @override
  int get port => _server.port;
  @override
  final String token;
  @override
  final String serverId;
  final String allowedHost;
  final int maxBodyBytes;
  final int maxHeaders;
  final int maxHeaderBytes;
  final int maxConnections;
  final int maxConnectionsPerIp;
  final int maxChunks;
  final Duration requestTimeout;
  final Duration headerTimeout;
  final Duration flushTimeout;

  @override
  int get dropped => _dropped;

  @override
  Stream<String> get lines => _lines.stream;

  /// Binds a new CS2 HTTP log receiver on [bindAddress]:[port] (0 = OS-assigned port).
  static Future<RconHttpLogServer> bind({
    required String advertiseHost,
    InternetAddress? bindAddress,
    int port = 0,
    String serverId = 'srv',
    String allowedHost = '',
    String? token,
    int maxBodyBytes = defaultMaxBodyBytes,
    int maxHeaders = defaultMaxHeaders,
    int maxHeaderBytes = defaultMaxHeaderBytes,
    int maxConnections = defaultMaxConnections,
    int maxConnectionsPerIp = defaultMaxConnectionsPerIp,
    int maxChunks = defaultMaxChunks,
    Duration requestTimeout = defaultRequestTimeout,
    Duration headerTimeout = defaultHeaderTimeout,
    Duration flushTimeout = defaultFlushTimeout,
  }) async {
    final srv = await ServerSocket.bind(bindAddress ?? InternetAddress.anyIPv4, port);
    return RconHttpLogServer._(
      srv,
      advertiseHost,
      token ?? generateHttpLogToken(),
      _sanitizeServerId(serverId),
      allowedHost: allowedHost.trim(),
      maxBodyBytes: maxBodyBytes,
      maxHeaders: maxHeaders,
      maxHeaderBytes: maxHeaderBytes,
      maxConnections: maxConnections,
      maxConnectionsPerIp: maxConnectionsPerIp,
      maxChunks: maxChunks,
      requestTimeout: requestTimeout,
      headerTimeout: headerTimeout,
      flushTimeout: flushTimeout,
    );
  }

  @override
  String urlFor({String? host, int? port}) => 'http://${host ?? address}:${port ?? this.port}/log/$token/$serverId';

  void _onSocket(Socket socket) {
    if (_closed || _activeSockets.length >= maxConnections) {
      _dropped++;
      unawaited(_rejectAndClose(socket, 503, 'Service Unavailable'));
      return;
    }
    final remoteIp = socket.remoteAddress.address;
    if (allowedHost.isNotEmpty && remoteIp != allowedHost) {
      _dropped++;
      unawaited(_rejectAndClose(socket, 403, 'Forbidden'));
      return;
    }
    final perIp = _connsByIp[remoteIp] ?? 0;
    if (perIp >= maxConnectionsPerIp) {
      _dropped++;
      unawaited(_rejectAndClose(socket, 429, 'Too Many Requests'));
      return;
    }
    _connsByIp[remoteIp] = perIp + 1;
    _activeSockets.add(socket);
    unawaited(_serveConnection(socket, remoteIp));
  }

  Future<void> _rejectAndClose(Socket socket, int code, String reason) async {
    try {
      socket.add(ascii.encode('HTTP/1.1 $code $reason\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'));
      await socket.flush().timeout(flushTimeout);
    } on Object {
      // ignore socket or timeout errors during rejection
    } finally {
      socket.destroy();
    }
  }

  Future<void> _serveConnection(Socket socket, String remoteIp) async {
    final reader = _SocketReader(
      socket,
      maxBufferedBytes: maxBodyBytes + maxHeaderBytes,
      minHighWater: maxHeaderBytes + _crlf2.length,
    );
    try {
      var requests = 0;
      while (!_closed && requests < 1000) {
        requests++;
        final now = DateTime.now();
        final hdrDeadline = now.add(requests == 1 ? headerTimeout : requestTimeout);
        final headerBytes = await reader.readUntil(_crlf2, maxHeaderBytes, hdrDeadline);
        if (headerBytes == null) break; // clean EOF or timeout before next request

        final bodyDeadline = DateTime.now().add(requestTimeout);
        final outcome = await _handleRequest(socket, reader, headerBytes, bodyDeadline);
        if (!outcome) break;
      }
    } on _HttpStatusError catch (e) {
      _dropped++;
      try {
        await _writeResponse(socket, e.code, e.reason, keepAlive: false);
      } on Object {
        // ignore socket errors while sending error response
      }
    } on Object {
      // peer closed, timed out, or malformed stream
    } finally {
      reader.dispose();
      _activeSockets.remove(socket);
      final left = (_connsByIp[remoteIp] ?? 1) - 1;
      if (left <= 0) {
        _connsByIp.remove(remoteIp);
      } else {
        _connsByIp[remoteIp] = left;
      }
      socket.destroy();
    }
  }

  Future<bool> _handleRequest(Socket socket, _SocketReader reader, Uint8List headerBytes, DateTime deadline) async {
    final headerText = latin1.decode(headerBytes);
    final lines = headerText.split('\r\n');
    if (lines.isEmpty) throw const _HttpStatusError(400, 'Bad Request');
    final reqParts = lines.first.split(' ');
    if (reqParts.length != 3) throw const _HttpStatusError(400, 'Bad Request');
    final method = reqParts[0].toUpperCase();
    final target = reqParts[1];
    final version = reqParts[2].toUpperCase();
    if (version != 'HTTP/1.1' && version != 'HTTP/1.0') {
      throw const _HttpStatusError(505, 'HTTP Version Not Supported');
    }

    final headerCount = lines.length - 1;
    if (headerCount > maxHeaders) throw const _HttpStatusError(431, 'Request Header Fields Too Large');
    final headers = <String, String>{};
    int? contentLength;
    var chunked = false;
    for (var i = 1; i < lines.length; i++) {
      final ln = lines[i];
      if (ln.isEmpty) continue;
      final sep = ln.indexOf(':');
      if (sep <= 0) throw const _HttpStatusError(400, 'Bad Request');
      final k = ln.substring(0, sep).trim().toLowerCase();
      final v = ln.substring(sep + 1).trim();
      if (k == 'content-length') {
        final parsed = int.tryParse(v);
        if (parsed == null || parsed < 0) throw const _HttpStatusError(400, 'Bad Request');
        if (contentLength != null && contentLength != parsed) throw const _HttpStatusError(400, 'Bad Request');
        contentLength = parsed;
      } else if (k == 'transfer-encoding') {
        if (v.toLowerCase().contains('chunked')) chunked = true;
      } else {
        headers[k] = v;
      }
    }

    final conn = (headers['connection'] ?? '').toLowerCase();
    final keepAlive = version == 'HTTP/1.1' ? !conn.contains('close') : conn.contains('keep-alive');

    if (method != 'POST') {
      _dropped++;
      await _writeResponse(socket, 405, 'Method Not Allowed', keepAlive: false);
      return false;
    }

    // Validate `/log/<token>/<serverId>` with constant-time token compare before touching log stream.
    final pathCheck = _validatePath(target);
    if (pathCheck != 200) {
      _dropped++;
      await _writeResponse(socket, pathCheck, pathCheck == 403 ? 'Forbidden' : 'Not Found', keepAlive: false);
      return false;
    }

    if (chunked && contentLength != null) throw const _HttpStatusError(400, 'Bad Request');

    final Uint8List body;
    if (chunked) {
      body = await _readChunkedBody(reader, deadline);
    } else {
      final len = contentLength ?? 0;
      if (len > maxBodyBytes) throw const _HttpStatusError(413, 'Payload Too Large');
      body = len == 0 ? Uint8List(0) : await reader.readExact(len, deadline);
    }

    _deliverBody(body);
    final ok = await _writeResponse(socket, 200, 'OK', keepAlive: keepAlive);
    return keepAlive && ok;
  }

  int _validatePath(String target) {
    if (!target.startsWith('/log/') || target.contains('?') || target.contains('#')) return 404;
    final parts = target.substring(5).split('/');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) return 404;
    if (!constantTimeEquals(parts[0], token)) return 403;
    if (!constantTimeEquals(parts[1], serverId)) return 404;
    return 200;
  }

  Future<Uint8List> _readChunkedBody(_SocketReader reader, DateTime deadline) async {
    final out = BytesBuilder(copy: false);
    var total = 0;
    var chunks = 0;
    while (true) {
      final sizeLineBytes = await reader.readUntil(_crlf, 128, deadline);
      if (sizeLineBytes == null) throw const _HttpStatusError(400, 'Bad Request');
      final sizeLine = latin1.decode(sizeLineBytes).trim();
      final semi = sizeLine.indexOf(';');
      final hexPart = (semi < 0 ? sizeLine : sizeLine.substring(0, semi)).trim();
      if (hexPart.isEmpty || hexPart.length > 8) throw const _HttpStatusError(400, 'Bad Request');
      final chunkSize = int.tryParse(hexPart, radix: 16);
      if (chunkSize == null || chunkSize < 0) throw const _HttpStatusError(400, 'Bad Request');
      if (chunkSize == 0) {
        // Consume optional trailers until empty CRLF line.
        var ended = false;
        for (var t = 0; t <= maxHeaders; t++) {
          final trailer = await reader.readUntil(_crlf, 1024, deadline);
          if (trailer == null) throw const _HttpStatusError(400, 'Bad Request');
          if (trailer.isEmpty) {
            ended = true;
            break;
          }
        }
        if (!ended) throw const _HttpStatusError(431, 'Request Header Fields Too Large');
        return out.takeBytes();
      }
      chunks++;
      if (chunks > maxChunks) throw const _HttpStatusError(413, 'Payload Too Large');
      if (total + chunkSize > maxBodyBytes) throw const _HttpStatusError(413, 'Payload Too Large');
      final data = await reader.readExact(chunkSize, deadline);
      final crlf = await reader.readExact(2, deadline);
      if (crlf[0] != 13 || crlf[1] != 10) throw const _HttpStatusError(400, 'Bad Request');
      out.add(data);
      total += chunkSize;
    }
  }

  void _deliverBody(Uint8List body) {
    if (body.isEmpty || _closed || _lines.isClosed) return;
    final text = utf8.decode(body, allowMalformed: true);
    for (final rawLine in text.split('\n')) {
      final line = rawLine.endsWith('\r') ? rawLine.substring(0, rawLine.length - 1) : rawLine;
      if (line.trim().isNotEmpty && !_lines.isClosed) {
        _lines.add(line);
      }
    }
  }

  Future<bool> _writeResponse(Socket socket, int code, String reason, {required bool keepAlive}) async {
    final conn = keepAlive ? 'keep-alive' : 'close';
    try {
      socket.add(ascii.encode('HTTP/1.1 $code $reason\r\nContent-Length: 0\r\nConnection: $conn\r\n\r\n'));
      await socket.flush().timeout(flushTimeout);
      return true;
    } on Object {
      socket.destroy();
      return false;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _acceptSub.cancel();
    for (final s in _activeSockets.toList()) {
      s.destroy();
    }
    _activeSockets.clear();
    await _server.close();
    if (!_lines.isClosed) await _lines.close();
  }
}

const List<int> _crlf = [13, 10];
const List<int> _crlf2 = [13, 10, 13, 10];

class _HttpStatusError implements Exception {
  const _HttpStatusError(this.code, this.reason);
  final int code;
  final String reason;
}

class _SocketReader {
  _SocketReader(
    Socket socket, {
    required this.maxBufferedBytes,
    int minHighWater = 65536,
  }) {
    final wantHigh = minHighWater > _defaultHighWater ? minHighWater : _defaultHighWater;
    _highWater = wantHigh > maxBufferedBytes ? maxBufferedBytes : wantHigh;
    _lowWater = _highWater ~/ 2;
    _sub = socket.listen(
      _onData,
      onDone: () {
        _eof = true;
        _wakeWaiter();
      },
      onError: (Object _) {
        _eof = true;
        _wakeWaiter();
      },
    );
  }

  static const int _defaultHighWater = 64 * 1024;
  static const int _compactThreshold = 4096;

  final int maxBufferedBytes;
  late final int _highWater;
  late final int _lowWater;
  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buf = [];
  int _pos = 0;
  Completer<void>? _wake;
  bool _eof = false;
  bool _paused = false;
  bool _overflow = false;

  int get _available => _buf.length - _pos;

  void _wakeWaiter() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
    _wake = null;
  }

  void _onData(Uint8List chunk) {
    if (_overflow || _eof || chunk.isEmpty) return;
    if (_available + chunk.length > maxBufferedBytes) {
      _overflow = true;
      _paused = true;
      unawaited(_sub.cancel());
      _wakeWaiter();
      return;
    }
    _buf.addAll(chunk);
    if (!_paused && _available >= _highWater) {
      _paused = true;
      _sub.pause();
    }
    _wakeWaiter();
  }

  void _consume(int count) {
    _pos += count;
    if (_pos >= _buf.length) {
      _buf.clear();
      _pos = 0;
    } else if (_pos >= _compactThreshold && _pos >= _buf.length ~/ 2) {
      _buf.removeRange(0, _pos);
      _pos = 0;
    }
    if (_paused && !_eof && !_overflow && _available <= _lowWater) {
      _paused = false;
      _sub.resume();
    }
  }

  Future<bool> _waitMore(DateTime deadline) async {
    if (_overflow) throw const _HttpStatusError(413, 'Payload Too Large');
    if (_eof) return false;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) throw TimeoutException('request deadline');
    final w = _wake ??= Completer<void>();
    try {
      await w.future.timeout(left);
      return true;
    } on TimeoutException {
      throw TimeoutException('request deadline');
    }
  }

  Future<Uint8List?> readUntil(List<int> delim, int maxBytes, DateTime deadline) async {
    var scanned = 0;
    while (true) {
      if (_overflow) throw const _HttpStatusError(413, 'Payload Too Large');
      final overlap = scanned > delim.length - 1 ? scanned - delim.length + 1 : 0;
      final idx = _indexOf(_buf, delim, _pos + overlap);
      if (idx >= 0) {
        final rel = idx - _pos;
        if (rel > maxBytes) throw const _HttpStatusError(431, 'Request Header Fields Too Large');
        final out = Uint8List.fromList(_buf.sublist(_pos, idx));
        _consume(rel + delim.length);
        return out;
      }
      scanned = _available;
      if (scanned > maxBytes) throw const _HttpStatusError(431, 'Request Header Fields Too Large');
      if (_eof) return null;
      await _waitMore(deadline);
    }
  }

  Future<Uint8List> readExact(int count, DateTime deadline) async {
    if (count == 0) return Uint8List(0);
    final out = Uint8List(count);
    var written = 0;
    while (written < count) {
      if (_overflow) throw const _HttpStatusError(413, 'Payload Too Large');
      if (_available > 0) {
        final need = count - written;
        final take = _available < need ? _available : need;
        out.setRange(written, written + take, _buf, _pos);
        written += take;
        _consume(take);
        continue;
      }
      if (_eof) throw const _HttpStatusError(400, 'Bad Request');
      await _waitMore(deadline);
    }
    return out;
  }

  static int _indexOf(List<int> haystack, List<int> needle, int start) {
    final limit = haystack.length - needle.length;
    outer:
    for (var i = start; i <= limit; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  void dispose() {
    _buf.clear();
    _pos = 0;
    unawaited(_sub.cancel());
  }
}
