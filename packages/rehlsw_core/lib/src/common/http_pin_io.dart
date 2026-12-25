/// Pinned-IP socket connector for HttpClient.connectionFactory to close DNS rebinding TOCTOU.
library;

import 'dart:async';
import 'dart:io';

/// Strips surrounding IPv6 brackets from [host] if present.
String stripHostBrackets(String host) {
  if (host.length >= 2 && host.startsWith('[') && host.endsWith(']')) {
    return host.substring(1, host.length - 1);
  }
  return host;
}

/// Interleaves IPv6 and IPv4 addresses (RFC 8305 style) when both families are present.
List<InternetAddress> interleaveAddresses(List<InternetAddress> addrs) {
  if (addrs.length <= 1) return addrs;
  final v6 = <InternetAddress>[];
  final v4 = <InternetAddress>[];
  for (final a in addrs) {
    if (a.type == InternetAddressType.IPv6) {
      v6.add(a);
    } else {
      v4.add(a);
    }
  }
  if (v6.isEmpty || v4.isEmpty) return addrs;
  final firstV6 = addrs.first.type == InternetAddressType.IPv6;
  final primary = firstV6 ? v6 : v4;
  final secondary = firstV6 ? v4 : v6;
  final out = <InternetAddress>[];
  var i = 0;
  while (i < primary.length || i < secondary.length) {
    if (i < primary.length) out.add(primary[i]);
    if (i < secondary.length) out.add(secondary[i]);
    i++;
  }
  return out;
}

void _cancelSocketTask(ConnectionTask<Socket> task) {
  unawaited(task.socket.then((s) => s.destroy(), onError: (Object _) {}));
  task.cancel();
}

void _cancelRawTask(ConnectionTask<RawSocket> task) {
  unawaited(task.socket.then((s) => s.close(), onError: (Object _) {}));
  task.cancel();
}

/// Connects directly to one of the already-validated [addrs] using Happy Eyeballs staggered dialing,
/// wrapping HTTPS with TLS using [uri.host] for SNI and certificate checks.
Future<ConnectionTask<Socket>> connectPinned(
  Uri uri,
  List<InternetAddress> addrs, {
  bool Function(X509Certificate cert)? onBadCertificate,
  Duration stagger = const Duration(milliseconds: 250),
}) async {
  if (addrs.isEmpty) {
    throw SocketException('No validated addresses for ${uri.host}');
  }
  final isSecure = uri.isScheme('https');
  final port = uri.port != 0
      ? uri.port
      : (isSecure ? HttpClient.defaultHttpsPort : HttpClient.defaultHttpPort);
  final ordered = interleaveAddresses(addrs);
  final sniHost = stripHostBrackets(uri.host);

  var cancelled = false;
  var settled = false;
  final activeTasks = <ConnectionTask<Socket>>{};
  Socket? rawSocket;
  Timer? staggerTimer;
  final rawCompleter = Completer<Socket>();
  var nextIdx = 0;
  var inFlight = 0;
  Object? lastErr;

  void cancelAllActive({ConnectionTask<Socket>? except}) {
    staggerTimer?.cancel();
    staggerTimer = null;
    final toCancel = activeTasks.where((t) => !identical(t, except)).toList();
    for (final t in toCancel) {
      activeTasks.remove(t);
      _cancelSocketTask(t);
    }
  }

  void finishWithError(Object err) {
    if (settled) return;
    settled = true;
    cancelAllActive();
    if (!rawCompleter.isCompleted) {
      rawCompleter.completeError(err);
    }
  }

  void launchNext() {
    staggerTimer?.cancel();
    staggerTimer = null;
    if (settled || cancelled || nextIdx >= ordered.length) return;
    final addr = ordered[nextIdx++];
    inFlight++;
    if (nextIdx < ordered.length) {
      staggerTimer = Timer(stagger, launchNext);
    }
    Future<ConnectionTask<Socket>>.sync(() => Socket.startConnect(addr, port)).then((task) {
      if (settled || cancelled) {
        _cancelSocketTask(task);
        inFlight--;
        return;
      }
      activeTasks.add(task);
      task.socket.then((sock) {
        activeTasks.remove(task);
        inFlight--;
        if (settled || cancelled) {
          sock.destroy();
          return;
        }
        settled = true;
        cancelAllActive(except: task);
        rawCompleter.complete(sock);
      }, onError: (Object e) {
        activeTasks.remove(task);
        inFlight--;
        if (settled || cancelled) return;
        lastErr = e;
        if (nextIdx < ordered.length) {
          launchNext();
        } else if (inFlight == 0) {
          finishWithError(lastErr ?? SocketException('Failed to connect to ${uri.host}:$port'));
        }
      });
    }, onError: (Object e) {
      inFlight--;
      if (settled || cancelled) return;
      lastErr = e;
      if (nextIdx < ordered.length) {
        launchNext();
      } else if (inFlight == 0) {
        finishWithError(lastErr ?? SocketException('Failed to connect to ${uri.host}:$port'));
      }
    });
  }

  Future<Socket> open() async {
    if (cancelled) throw const SocketException('Connection cancelled');
    launchNext();
    final raw = await rawCompleter.future;
    if (cancelled) {
      raw.destroy();
      throw const SocketException('Connection cancelled');
    }
    if (!isSecure) return raw;
    rawSocket = raw;
    try {
      final secure = await SecureSocket.secure(
        raw,
        host: sniHost,
        onBadCertificate: onBadCertificate,
      );
      rawSocket = null;
      if (cancelled) {
        secure.destroy();
        throw const SocketException('Connection cancelled');
      }
      return secure;
    } on Object {
      rawSocket = null;
      raw.destroy();
      rethrow;
    }
  }

  return ConnectionTask.fromSocket(open(), () {
    cancelled = true;
    finishWithError(const SocketException('Connection cancelled'));
    rawSocket?.destroy();
  });
}

/// Connects a [RawSocket] to one of [addrs] using Happy Eyeballs staggered dialing within [timeoutMs].
Future<RawSocket> connectRawPinned(
  List<InternetAddress> addrs,
  int port, {
  required int timeoutMs,
  Duration stagger = const Duration(milliseconds: 250),
}) async {
  if (addrs.isEmpty) {
    throw const SocketException('No validated addresses');
  }
  final budget = timeoutMs <= 0 ? const Duration(milliseconds: 1) : Duration(milliseconds: timeoutMs);
  if (addrs.length == 1) {
    return RawSocket.connect(addrs.first, port, timeout: budget);
  }
  final ordered = interleaveAddresses(addrs);
  var settled = false;
  final activeTasks = <ConnectionTask<RawSocket>>{};
  Timer? staggerTimer;
  Timer? deadlineTimer;
  final completer = Completer<RawSocket>();
  var nextIdx = 0;
  var inFlight = 0;
  Object? lastErr;

  void cancelAllActive({ConnectionTask<RawSocket>? except}) {
    staggerTimer?.cancel();
    staggerTimer = null;
    deadlineTimer?.cancel();
    deadlineTimer = null;
    final toCancel = activeTasks.where((t) => !identical(t, except)).toList();
    for (final t in toCancel) {
      activeTasks.remove(t);
      _cancelRawTask(t);
    }
  }

  void finishWithError(Object err) {
    if (settled) return;
    settled = true;
    cancelAllActive();
    if (!completer.isCompleted) {
      completer.completeError(err);
    }
  }

  void launchNext() {
    staggerTimer?.cancel();
    staggerTimer = null;
    if (settled || nextIdx >= ordered.length) return;
    final addr = ordered[nextIdx++];
    inFlight++;
    if (nextIdx < ordered.length) {
      staggerTimer = Timer(stagger, launchNext);
    }
    Future<ConnectionTask<RawSocket>>.sync(() => RawSocket.startConnect(addr, port)).then((task) {
      if (settled) {
        _cancelRawTask(task);
        inFlight--;
        return;
      }
      activeTasks.add(task);
      task.socket.then((sock) {
        activeTasks.remove(task);
        inFlight--;
        if (settled) {
          unawaited(sock.close().then<void>((_) {}, onError: (Object _) {}));
          return;
        }
        settled = true;
        cancelAllActive(except: task);
        completer.complete(sock);
      }, onError: (Object e) {
        activeTasks.remove(task);
        inFlight--;
        if (settled) return;
        lastErr = e;
        if (nextIdx < ordered.length) {
          launchNext();
        } else if (inFlight == 0) {
          finishWithError(lastErr ?? SocketException('Failed to connect on port $port'));
        }
      });
    }, onError: (Object e) {
      inFlight--;
      if (settled) return;
      lastErr = e;
      if (nextIdx < ordered.length) {
        launchNext();
      } else if (inFlight == 0) {
        finishWithError(lastErr ?? SocketException('Failed to connect on port $port'));
      }
    });
  }

  deadlineTimer = Timer(budget, () {
    finishWithError(TimeoutException('Connection timed out', budget));
  });
  launchNext();
  return completer.future;
}
