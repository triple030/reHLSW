/// Network and time as interfaces, so every query runs against a fake in tests (02-queries: timeouts and retries as pure logic).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'record.dart';

/// Time of the queries: a monotonic now and a delay.
abstract class Clock {
  int nowMs();
  Future<void> delay(int ms);
}

/// A clock whose delays can be called off (the timer of a timeout that lost the race is not left running).
abstract class CancellableClock {
  /// The delay and the function that calls it off (the future then never completes).
  (Future<void>, void Function()) delayCancellable(int ms);
}

/// Lightweight cancellation handle for in-flight queries and sleeps.
class CancelToken {
  bool _cancelled = false;
  List<void Function()>? _listeners;

  bool get isCancelled => _cancelled;

  /// Registers [fn] to run on cancel (or immediately if already cancelled); returns an unregister function.
  void Function() onCancel(void Function() fn) {
    if (_cancelled) {
      fn();
      return _noop;
    }
    final list = _listeners ??= <void Function()>[];
    list.add(fn);
    return () => list.remove(fn);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final list = _listeners;
    _listeners = null;
    if (list != null) {
      for (final fn in List<void Function()>.of(list)) {
        fn();
      }
    }
  }

  static void _noop() {}
}

/// Sleeps for [ms] on [clock], returning early when [cancel] fires.
Future<void> delayCancellable(Clock clock, int ms, [CancelToken? cancel]) async {
  if (ms <= 0 || (cancel?.isCancelled ?? false)) return;
  if (cancel == null) {
    await clock.delay(ms);
    return;
  }
  final done = Completer<void>();
  void Function()? cancelTimer;
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final unreg = cancel.onCancel(() {
    cancelTimer?.call();
    finish();
  });
  if (done.isCompleted) return;
  if (clock is CancellableClock) {
    final (f, stopTimer) = (clock as CancellableClock).delayCancellable(ms);
    cancelTimer = stopTimer;
    unawaited(f.then((_) => finish()));
  } else {
    unawaited(clock.delay(ms).then((_) => finish()));
  }
  await done.future;
  unreg();
}

/// A stopwatch on a clock.
class Watch {
  Watch(this.clock) : _start = clock.nowMs();
  final Clock clock;
  int _start;
  int get ms => clock.nowMs() - _start;
  void restart() => _start = clock.nowMs();
}

/// A UDP socket connected to one address: only packets from it are received.
abstract class UdpLink {
  Future<void> send(List<int> b);

  /// The next packet, or null when none came within [timeoutMs].
  Future<Uint8List?> receive(int timeoutMs);
  void close();
}

abstract class TcpLink {
  Future<void> write(List<int> b);

  /// Up to [max] bytes; null when nothing came within [timeoutMs], an empty list when the other side closed.
  Future<Uint8List?> read(int max, int timeoutMs);
  void close();
}

/// A UDP socket not connected: sends to any address, receives from any (list passes).
abstract class BulkUdp {
  Future<void> send(List<int> b, Endpoint to);

  /// The next packet and its sender, or null when none came within [timeoutMs].
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs);
  void close();
}

/// Optional [BulkUdp] capability that records arrival timestamps inside the socket listener so queue wait never inflates ping.
abstract class TimedBulkUdp {
  /// The next packet, its sender, and its arrival timestamp in clock ms; null on timeout.
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs);
}

class HttpAnswer {
  const HttpAnswer(this.status, this.body, {this.headers = const {}});
  final int status;
  final Uint8List body;

  /// Lower case header names (etag, retry-after ...).
  final Map<String, String> headers;
}

abstract class Network {
  /// An IPv4 address text for a host name (an address stays as it is); null when it does not resolve in time.
  Future<String?> resolve(String host, int timeoutMs);
  Future<UdpLink?> udp(String host, int port);
  Future<BulkUdp?> bulkUdp();

  /// null when the connection is refused or not made in time.
  Future<TcpLink?> tcp(String host, int port, int timeoutMs);

  /// GET of an http(s) address without redirects, the certificate checked normally, at most [maxBytes]; null on any failure.
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers});

  /// GET without redirects, at most [maxBytes]; null on any failure.
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs});
}

/// A network whose GET can be called off while it runs: a browser aborts the request. A network without it finishes the
/// request, and only the wait for it ends.
abstract class CancellableHttp {
  /// [Network.getUrl] that ends with null as soon as [cancel] is cancelled.
  Future<HttpAnswer?> getUrlCancellable(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
    CancelToken? cancel,
  });
}

/// GET of an https address whose certificate may also be accepted by a pin: a certificate that fails the normal check counts only
/// when its SHA-256 (DER, lower case hex) is [pinSha256] and it was sent by the host of [url]. Never an accept-all.
abstract class PinnedHttp {
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs});

  /// 03 rule 35: the SHA-256 of the certificate the host of [url] presents when it fails the normal check; null when it passes
  /// or nothing answers. Only a handshake: nothing is sent.
  Future<String?> badCertPin(String url, {required int timeoutMs});
}

/// 03 rule 35: the pins of [host] in the text of `trusted-certs.txt` (lines "host sha256 # note", colons and case ignored),
/// read up to 100 KB and 1000 lines.
List<String> trustedPinsOf(String text, String host) {
  final out = <String>[];
  final h = host.toLowerCase();
  final t = text.length > 100000 ? text.substring(0, 100000) : text;
  for (final raw in t.split('\n').take(1000)) {
    final i = raw.indexOf('#');
    final p = (i >= 0 ? raw.substring(0, i) : raw).trim().split(RegExp(r'[ \t]+'));
    if (p.length < 2 || p[0].toLowerCase() != h) continue;
    final fp = p[1].replaceAll(':', '').toLowerCase();
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(fp) && !out.contains(fp)) out.add(fp);
  }
  return out;
}

/// 03 rule 35: the note of a refused certificate, naming the line to add.
String untrustedCertNote(String host, String pin) =>
    'Its certificate is not valid and not trusted. To trust exactly this certificate, add the line "$host $pin" to trusted-certs.txt in the data folder.';

/// Races a future against a delay of the clock; null when the delay wins.
/// With a [CancellableClock] the timer is called off when [f] wins.
Future<T?> withTimeout<T>(Clock clock, Future<T> f, int ms) {
  final c = Completer<T?>();
  void Function()? cancel;
  f.then((v) {
    if (!c.isCompleted) c.complete(v);
    cancel?.call();
  }, onError: (Object e, StackTrace s) {
    if (!c.isCompleted) c.complete(null);
    cancel?.call();
  });
  if (c.isCompleted) return c.future;
  final Future<void> d;
  if (clock is CancellableClock) {
    final (dd, cc) = (clock as CancellableClock).delayCancellable(ms);
    d = dd;
    cancel = cc;
  } else {
    d = clock.delay(ms);
  }
  d.then((_) {
    if (!c.isCompleted) c.complete(null);
  });
  return c.future;
}

/// A bounded queue with a take that times out on the clock.
class ItemQueue<T> {
  ItemQueue(this.clock, {this.max = 2000});
  final Clock clock;
  final int max;
  // first in, first out in constant time (a list pass may hold thousands of answers)
  final ListQueue<T> _q = ListQueue<T>();
  Completer<void>? _wait;
  bool closed = false;

  int get length => _q.length;

  void add(T b) {
    if (closed || _q.length >= max) return;
    _q.add(b);
    final w = _wait;
    _wait = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<T?> take(int timeoutMs) async {
    if (_q.isNotEmpty) return _q.removeFirst();
    if (closed) return null;
    final until = clock.nowMs() + timeoutMs;
    final c = clock;
    while (_q.isEmpty && !closed) {
      final left = until - c.nowMs();
      if (left <= 0) return null;
      final w = _wait ??= Completer<void>();
      var timedOut = false;
      void onTimeout(void _) {
        timedOut = true;
        if (!w.isCompleted) w.complete();
      }
      if (c is CancellableClock) {
        // the timer of a wait that a packet ended is called off (no timer left per answer)
        final (d, cancel) = (c as CancellableClock).delayCancellable(left);
        unawaited(d.then(onTimeout));
        await w.future;
        cancel();
      } else {
        unawaited(c.delay(left).then(onTimeout));
        await w.future;
      }
      if (identical(_wait, w) && w.isCompleted) _wait = null;
      if (timedOut && _q.isEmpty) return null;
    }
    return _q.isEmpty ? null : _q.removeFirst();
  }

  void close() {
    closed = true;
    final w = _wait;
    _wait = null;
    if (w != null && !w.isCompleted) w.complete();
  }
}

/// A bounded queue of received packets.
class PacketQueue extends ItemQueue<Uint8List> {
  PacketQueue(super.clock, {super.max});
}
