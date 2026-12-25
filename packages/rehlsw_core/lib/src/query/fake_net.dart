/// A fake clock and network for tests: virtual time, fake servers that answer requests by their bytes.
library;

import 'dart:async';
import 'dart:typed_data';

import '../common/bytes.dart';
import 'record.dart';
import 'transport.dart';

class _Timer {
  _Timer(this.due, this.seq);
  final int due, seq;
  final Completer<void> done = Completer<void>();
}

/// Virtual time: [delay] waits until [run] moves the time to it.
class FakeClock implements Clock, CancellableClock {
  int _now = 0, _seq = 0;
  final List<_Timer> _timers = [];
  @override
  int nowMs() => _now;

  /// Timers not yet due.
  int get pending => _timers.length;

  @override
  (Future<void>, void Function()) delayCancellable(int ms) {
    final t = _Timer(_now + (ms < 0 ? 0 : ms), _seq++);
    _timers.add(t);
    return (t.done.future, () => _timers.remove(t));
  }
  @override
  Future<void> delay(int ms) {
    final t = _Timer(_now + (ms < 0 ? 0 : ms), _seq++);
    _timers.add(t);
    return t.done.future;
  }

  /// Runs [body] to its end, moving the time to the next timer whenever everything waits.
  Future<T> run<T>(Future<T> Function() body, {int limitMs = 600000}) async {
    var finished = false;
    late T result;
    Object? error;
    StackTrace? stack;
    unawaited(body().then((v) {
      result = v;
      finished = true;
    }, onError: (Object e, StackTrace s) {
      error = e;
      stack = s;
      finished = true;
    }));
    while (true) {
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      if (finished) break;
      if (_timers.isEmpty) throw StateError('fake clock: nothing to wait for (deadlock)');
      _timers.sort((a, b) => a.due != b.due ? a.due.compareTo(b.due) : a.seq.compareTo(b.seq));
      final t = _timers.removeAt(0);
      if (t.due > _now) _now = t.due;
      if (_now > limitMs) throw StateError('fake clock: over $limitMs ms');
      t.done.complete();
    }
    if (error != null) Error.throwWithStackTrace(error!, stack!);
    return result;
  }
}

/// One rule of a fake UDP server: a request (exact or prefix) and the replies; [from]: answer only from the n-th hit on.
class _Rule {
  _Rule(this.req, this.prefix, this.replies, this.from, {this.turns = false});
  final List<int> req;
  final bool prefix;
  final List<Uint8List> replies;
  final int from;

  /// One reply per hit in turn (the last one stays).
  final bool turns;
  int hits = 0;
}

class FakeUdpServer {
  final List<Uint8List> got = [];

  /// Fake clock time of each request.
  final List<int> times = [];
  final List<_Rule> _rules = [];
  FakeUdpServer on(List<int> req, List<List<int>> replies) =>
      this.._rules.add(_Rule(req, false, [for (final r in replies) Uint8List.fromList(r)], 1));
  FakeUdpServer onPrefix(List<int> req, List<List<int>> replies) =>
      this.._rules.add(_Rule(req, true, [for (final r in replies) Uint8List.fromList(r)], 1));
  FakeUdpServer onFrom(int n, List<int> req, List<List<int>> replies) =>
      this.._rules.add(_Rule(req, false, [for (final r in replies) Uint8List.fromList(r)], n));

  /// The server goes silent (stopped or gone).
  void silence() => _rules.clear();

  /// A request starting with [req] gets the next of [replies] at each hit (a server that answers as others).
  FakeUdpServer onTurns(List<int> req, List<List<int>> replies) =>
      this.._rules.add(_Rule(req, true, [for (final r in replies) Uint8List.fromList(r)], 1, turns: true));

  List<Uint8List> _answer(Uint8List b, int now) {
    got.add(b);
    times.add(now);
    for (final r in _rules) {
      final hit = r.prefix ? startsWithBytes(b, r.req) : bytesEqual(b, r.req);
      if (!hit) continue;
      r.hits++;
      if (r.turns) return [r.replies[r.hits <= r.replies.length ? r.hits - 1 : r.replies.length - 1]];
      return r.hits >= r.from ? r.replies : const [];
    }
    return const [];
  }

  /// The requests as hex; the time bytes of a RakNet ping and of the Zandronum query are shown as x.
  List<String> requests() => [for (final b in got) maskedHex(b)];
}

String maskedHex(Uint8List b) {
  if (b.length == 33 && b[0] == 0x01) return '01${'x' * 16}${hexOf(b.sublist(9))}';
  if (b.length == 13 && startsWithBytes(b, const [0xFF, 0xC7, 0, 0, 0])) return '${hexOf(b.sublist(0, 9))}${'x' * 8}';
  return hexOf(b);
}

/// A fake TCP server for one or more connections: [greeting] on connect, then [answer] per read chunk.
class FakeTcpServer {
  FakeTcpServer({this.greeting, required this.answer, this.closeAfterAnswer = false});
  final List<int>? greeting;
  final List<int>? Function(Uint8List got) answer;
  final bool closeAfterAnswer;
  final List<Uint8List> got = [];
}

/// Fake servers on any [Clock] (a [FakeClock] in pure tests, the test binding's clock in widget tests).
class FakeNetwork implements Network {
  FakeNetwork(this.clock, {this.replyDelayMs = 1, this.gapMs = 5});
  final Clock clock;
  final int replyDelayMs, gapMs;
  final Map<String, FakeUdpServer> _udp = {};
  final Map<String, FakeTcpServer> _tcp = {};
  final Map<String, String> names = {};

  /// Every address a packet or a connection went to (servers or not), in order.
  final List<Endpoint> sentTo = [];

  FakeUdpServer udpServer(String host, int port) => _udp.putIfAbsent('$host:$port', FakeUdpServer.new);
  void tcpServer(String host, int port, FakeTcpServer s) => _tcp['$host:$port'] = s;
  FakeUdpServer? udpAt(String host, int port) => _udp['$host:$port'];

  /// Every name looked up, in order.
  final List<String> lookups = [];

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return host;
    lookups.add(host);
    return names[host];
  }

  @override
  Future<UdpLink?> udp(String host, int port) async => _FakeUdp(this, host, port);

  @override
  Future<BulkUdp?> bulkUdp() async => _FakeBulk(this);

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    sentTo.add(Endpoint(host, port));
    final s = _tcp['$host:$port'];
    if (s == null) return null;
    final l = _FakeTcp(this, s);
    if (s.greeting != null) l._deliver(Uint8List.fromList(s.greeting!));
    return l;
  }

  /// Fake web: url to an answer (or null = failure); every asked url is logged.
  final Map<String, HttpAnswer? Function(String url, Map<String, String> headers)> web = {};
  final List<String> asked = [];
  HttpAnswer? Function(String url, Map<String, String> headers)? webAll;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    asked.add(url);
    final h = web[url] ?? webAll;
    final a = h?.call(url, headers ?? const {});
    if (a == null || a.body.length > maxBytes) return null;
    return a;
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    httpSent.add(Endpoint(host, port));
    sentTo.add(Endpoint(host, port));
    final url = 'http://$host:$port$path';
    final h = web[url];
    if (h == null) return null;
    final a = h(url, const {});
    if (a == null || a.body.length > maxBytes) return null;
    return a;
  }

  /// Every plain http GET (template queries), in order; nothing answers them.
  final List<Endpoint> httpSent = [];
}

class _FakeUdp implements UdpLink {
  _FakeUdp(this.net, this.host, this.port) : q = PacketQueue(net.clock);
  final FakeNetwork net;
  final String host;
  final int port;
  final PacketQueue q;

  @override
  Future<void> send(List<int> b) async {
    net.sentTo.add(Endpoint(host, port));
    final s = net._udp['$host:$port'];
    if (s == null) return;
    final replies = s._answer(Uint8List.fromList(b), net.clock.nowMs());
    var at = net.replyDelayMs;
    for (final r in replies) {
      final d = at;
      unawaited(net.clock.delay(d).then((_) => q.add(r)));
      at += net.gapMs;
    }
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) => q.take(timeoutMs);
  @override
  void close() => q.close();
}

class _FakeTcp implements TcpLink {
  _FakeTcp(this.net, this.s) : q = PacketQueue(net.clock, max: 4096);
  final FakeNetwork net;
  final FakeTcpServer s;
  final PacketQueue q;
  bool _closed = false;
  Uint8List? _rest;

  void _deliver(Uint8List b) => unawaited(net.clock.delay(net.replyDelayMs).then((_) => q.add(b)));

  @override
  Future<void> write(List<int> b) async {
    final got = Uint8List.fromList(b);
    s.got.add(got);
    final a = s.answer(got);
    if (a != null) _deliver(Uint8List.fromList(a));
    if (s.closeAfterAnswer) {
      unawaited(net.clock.delay(net.replyDelayMs + 1).then((_) {
        _closed = true;
        q.close();
      }));
    }
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    var chunk = _rest;
    _rest = null;
    chunk ??= await q.take(timeoutMs);
    if (chunk == null) return _closed ? Uint8List(0) : null;
    if (chunk.length > max) {
      _rest = Uint8List.sublistView(chunk, max);
      return Uint8List.sublistView(chunk, 0, max);
    }
    return chunk;
  }

  @override
  void close() {
    _closed = true;
    q.close();
  }
}

class _FakeBulk implements BulkUdp, TimedBulkUdp {
  _FakeBulk(this.net) : q = ItemQueue<(Uint8List, Endpoint, int)>(net.clock, max: 65536);
  final FakeNetwork net;
  final ItemQueue<(Uint8List, Endpoint, int)> q;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    net.sentTo.add(to);
    final s = net._udp['${to.host}:${to.port}'];
    if (s == null) return;
    final replies = s._answer(Uint8List.fromList(b), net.clock.nowMs());
    var at = net.replyDelayMs;
    for (final r in replies) {
      final d = at;
      unawaited(net.clock.delay(d).then((_) => q.add((r, to, net.clock.nowMs()))));
      at += net.gapMs;
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    final m = await q.take(timeoutMs);
    return m == null ? null : (m.$1, m.$2);
  }

  @override
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs) => q.take(timeoutMs);

  @override
  void close() => q.close();
}
