/// The real dart:io network and clock against small servers on 127.0.0.1 (no outside traffic).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/http_pin_io.dart' show connectPinned, interleaveAddresses, stripHostBrackets;
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];

void main() {
  // 09 N51b: ping programs started on the search's isolate stalled it up to 115 ms (live), LAN pings read high
  // No wall clock (a 35 ms stall bound fails on a busy computer): a timer queued before the 64 pings runs
  // before any of them answers, which a ping that blocks this isolate could not allow.
  test('64 pings of 127.0.0.1 keep this isolate free', () async {
    final lan = IoLanSearchNet(IoNetwork(SystemClock()));
    var ticked = false, answeredBeforeTick = 0;
    Timer.run(() => ticked = true);
    final ok = await Future.wait([
      for (var i = 0; i < 64; i++)
        lan.ping('127.0.0.1', 5000).then((v) {
          if (!ticked) answeredBeforeTick++;
          return v;
        }),
    ]);
    lan.close();
    expect(ok.every((x) => x), isTrue);
    expect(answeredBeforeTick, 0, reason: 'a ping answered before a queued timer ran: it blocked the isolate');
    expect(await lan.ping('example.org', 350), isFalse, reason: 'addresses only');
  });

  // 09 N51b: Windows pings through the ICMP API, no ping program per address (scanners flag that)
  test('Windows: pings go through the ICMP API; a silent address is false after its timeout', () async {
    final lan = IoLanSearchNet(IoNetwork(SystemClock()));
    final ok = await Future.wait([for (var i = 0; i < 32; i++) lan.ping('127.0.0.1', 350)]);
    expect(ok.every((x) => x), isTrue);
    final sw = Stopwatch()..start();
    // TEST-NET-1 (RFC 5737): nobody answers
    expect(await lan.ping('192.0.2.1', 300), isFalse);
    expect(sw.elapsedMilliseconds, lessThan(2500));
    lan.close();
    expect(lan.viaIcmp, Platform.isWindows ? 33 : 0);
  });

  // 09 N51b: immediate ICMP send errors fail fast without waiting for the unsignalled deadline
  test('Windows: immediate ICMP send error finishes fast and close cancels pending pings', () async {
    final lan = IoLanSearchNet(IoNetwork(SystemClock()));
    // Warm up the helper isolate first
    expect(await lan.ping('127.0.0.1', 350), isTrue);
    final sw = Stopwatch()..start();
    expect(await lan.ping('0.0.0.0', 300), isFalse);
    if (Platform.isWindows) {
      expect(sw.elapsedMilliseconds, lessThan(600), reason: 'immediate IcmpSendEcho2 error must not wait timeout + 1000 ms');
    }
    expect(await lan.ping('+1.2.3.4', 300), isFalse);
    // Pending silent ping cancelled cleanly on close
    final pending = lan.ping('192.0.2.1', 5000);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    lan.close();
    expect(await pending, isFalse);
  }, skip: !Platform.isWindows ? 'Windows-only ICMP test' : null);

  test('UDP detail of a Quake 3 server', () async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final answer = latin1Bytes('\xFF\xFF\xFF\xFFstatusResponse\n\\sv_hostname\\Io Test\\mapname\\q3dm1\\sv_maxclients\\8\n'
        '5 40 "Player"\n');
    s.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = s.receive();
      if (d != null && latin1Of(d.data).contains('getstatus')) s.send(answer, d.address, d.port);
    });
    final clock = SystemClock();
    final q = Queries(QueryEnv(catalog: shippedCatalog(), net: IoNetwork(clock), clock: clock));
    final r = await q.live(shippedCatalog().byKey('quake3')!, '127.0.0.1', s.port);
    s.close();
    expect(r.info?.name, 'Io Test');
    expect(r.players.single.name, 'Player');
  });

  test('UDP probe gets no answer from a silent port and gives up after two waits', () async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final clock = SystemClock();
    final q = Queries(QueryEnv(catalog: shippedCatalog(), net: IoNetwork(clock), clock: clock));
    final t0 = clock.nowMs();
    final f = await q.probe(shippedCatalog().byKey('quake3')!, Endpoint('127.0.0.1', s.port));
    s.close();
    expect(f, isNull);
    expect(clock.nowMs() - t0, greaterThanOrEqualTo(2900));
  });

  test('TCP status of a Minecraft server', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    const json = '{"version":{"name":"Io","protocol":765},"players":{"max":5,"online":1},"description":"Io MC"}';
    server.listen((c) {
      c.listen((_) {
        final body = BytesBuilder()
          ..addByte(0)
          ..addByte(json.length)
          ..add(json.codeUnits);
        final b = body.takeBytes();
        c.add(Uint8List.fromList([b.length, ...b]));
        unawaited(c.flush().then((_) => c.close()));
      });
    });
    final clock = SystemClock();
    final q = Queries(QueryEnv(catalog: shippedCatalog(), net: IoNetwork(clock), clock: clock));
    final r = await q.live(const GameDef(key: 'minecraft', name: 'Minecraft', family: 'mc'), '127.0.0.1', server.port);
    await server.close();
    expect(r.info?.name, 'Io MC');
    expect(r.info?.version, 'Io (P765)');
  });

  // on Windows a datagram socket takes one send while the last is still pending: send() returns 0 and the packet never
  // leaves (a WON2 list came back short and growing across scans); the network must not ignore that and lose probes silently.
  test('UDP sends in a burst all leave the socket (bulk and single link)', () async {
    final rx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    var got = 0;
    void drain() {
      while (rx.receive() != null) {
        got++;
      }
    }

    rx.listen((ev) {
      if (ev == RawSocketEvent.read) drain();
    });
    final clock = SystemClock();
    final net = IoNetwork(clock);
    final bulk = (await net.bulkUdp())!;
    final link = (await net.udp('127.0.0.1', rx.port))!;
    final b = Uint8List(150);
    for (var i = 0; i < 300; i++) {
      await bulk.send(b, Endpoint('127.0.0.1', rx.port));
      if ((i & 31) == 31) drain();
    }
    for (var i = 0; i < 100; i++) {
      await link.send(b);
      if ((i & 31) == 31) drain();
    }
    for (var w = 0; w < 50 && got < 400; w++) {
      drain();
      if (got >= 400) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    bulk.close();
    link.close();
    rx.close();
    expect(got, 400);
    expect(net.unsent, 0);
  });

  test('WON list of 120 servers on 30 addresses: every server in each of three scans', () async {
    final servers = <RawDatagramSocket>[];
    final eps = <Endpoint>[];
    Future<void> reply(RawDatagramSocket s, List<int> b, Datagram d) async {
      for (var i = 0; i < 1000 && s.send(b, d.address, d.port) == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    for (var a = 1; a <= 30; a++) {
      for (var k = 0; k < 4; k++) {
        final s = await RawDatagramSocket.bind(InternetAddress('127.0.0.$a'), 0);
        final name = 'WON $a.$k';
        final ans = concatBytes([
          ff4,
          [0x6D],
          latin1Bytes('127.0.0.$a:${s.port}\x00$name\x00crossfire\x00valve\x00Half-Life\x00'),
          [2, 16, 46, 0x64, 0x6C, 0, 0, 0, 0],
        ]);
        s.listen((ev) {
          if (ev != RawSocketEvent.read) return;
          final d = s.receive();
          if (d != null && latin1Of(d.data).contains('details')) unawaited(reply(s, ans, d));
        });
        servers.add(s);
        eps.add(Endpoint('127.0.0.$a', s.port));
      }
    }
    final master = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final page = concatBytes([
      ff4,
      [0x66, 0x0A, 0, 0, 0, 0],
      for (final e in eps) [...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF],
    ]);
    master.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = master.receive();
      if (d != null && d.data.isNotEmpty && d.data[0] == 0x65) unawaited(reply(master, page, d));
    });
    final clock = SystemClock();
    final catalog = shippedCatalog();
    final env = QueryEnv(catalog: catalog, net: IoNetwork(clock), clock: clock);
    final won = catalog.byKey('halflife_won')!;
    final counts = <int>[];
    for (var run = 0; run < 3; run++) {
      final listed = await wonList(env, '127.0.0.1:${master.port}');
      final rows = await probeList(Queries(env), won, listed);
      counts.add(rows.length);
    }
    master.close();
    for (final s in servers) {
      s.close();
    }
    expect(counts, [120, 120, 120]);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('DatagramSender: 400 packets sent without waiting all leave, in order', () async {
    final rx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final got = <int>[];
    void drain() {
      while (true) {
        final d = rx.receive();
        if (d == null) break;
        got.add(d.data[0] | (d.data[1] << 8));
      }
    }

    rx.listen((ev) {
      if (ev == RawSocketEvent.read) drain();
    });
    final tx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final s = DatagramSender(tx);
    final sent = <Future<bool>>[];
    for (var i = 0; i < 400; i++) {
      sent.add(s.send(Uint8List.fromList([i & 0xFF, i >> 8, ...List<int>.filled(148, 0)]), InternetAddress.loopbackIPv4, rx.port));
      if ((i & 31) == 31) drain();
    }
    final ok = await Future.wait(sent);
    for (var w = 0; w < 50 && got.length < 400; w++) {
      drain();
      if (got.length >= 400) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    tx.close();
    rx.close();
    expect(ok.every((x) => x), isTrue);
    expect(s.unsent, 0);
    expect(got, List<int>.generate(400, (i) => i));
  });
  test('a single query whose socket the system closes (unreachable) ends at once: no wait for the answer', () async {
    final sock = _Closing();
    final clock = SystemClock();
    final net = IoNetwork(clock, bindUdp: () async => sock);
    final link = (await net.udp('169.254.1.1', 27015))!;
    await link.send([1]);
    sock.fail();
    final t0 = clock.nowMs();
    expect(await link.receive(3000), isNull);
    expect(clock.nowMs() - t0, lessThan(500));
    await link.send([2]);
    expect(net.unsent, 1);
    link.close();
  });

  test('a list socket that takes no packet any more (no close event) is replaced; the packet goes on the new one', () async {
    // measured: a Rust pass sent 1 packet a second (each waited 1 s on a dead socket), 0 answers
    final second = _Echo();
    var binds = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => ++binds == 1 ? (_Closing()..stuck = true) : second);
    final bulk = (await net.bulkUdp())!;
    await bulk.send([7], const Endpoint('203.0.113.9', 27015));
    expect((await bulk.receive(1000))?.$1, [7]);
    expect([binds, net.unsent], [2, 0]);
    bulk.close();
  });

  test('a list socket that Windows closes after an unreachable address is reopened: later packets leave and answers come', () async {
    // measured: one link-local address in a CS 1.6 sample closed the socket (errno 1231); 0 of 129 answered, 109 after
    final first = _Closing(), second = _Echo();
    var binds = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => ++binds == 1 ? first : second);
    final bulk = (await net.bulkUdp())!;
    await bulk.send([1], const Endpoint('169.254.1.1', 27015));
    first.fail();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await bulk.send([7], const Endpoint('203.0.113.9', 27015));
    expect((await bulk.receive(1000))?.$1, [7]);
    expect(binds, 2);
    expect(net.unsent, 0);
    bulk.close();
  });

  test('review 2026-12-02: an answer to a packet of the replaced socket still comes (the old one is read on)', () async {
    final first = _Late(), second = _Echo();
    var binds = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => ++binds == 1 ? first : second);
    final bulk = (await net.bulkUdp())!;
    await bulk.send([1], const Endpoint('203.0.113.8', 27015));
    first.stuck = true;
    await bulk.send([7], const Endpoint('203.0.113.9', 27015));
    expect((await bulk.receive(1000))?.$1, [7]);
    first.answer([1], '203.0.113.8', 27015);
    expect((await bulk.receive(1000))?.$1, [1], reason: 'the late answer to the first socket');
    expect(binds, 2);
    bulk.close();
    expect(first.closed, isTrue);
  });

  test('review 2026-12-02: 10,000 unreachable addresses between real ones: every real packet leaves, sockets stay few and all close', () async {
    // Windows closes a list socket after each unreachable address (errno 1231); a pass must go on to the end
    final made = <_Mortal>[];
    var most = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async {
      final s = _Mortal();
      made.add(s);
      final open = made.where((x) => !x.closed).length;
      if (open > most) most = open;
      return s;
    });
    final bulk = (await net.bulkUdp())!;
    var answers = 0;
    for (var i = 0; i < 10000; i++) {
      await bulk.send([1], Endpoint('169.254.${i >> 8 & 255}.${i & 255}', 27015));
      await bulk.send([2], const Endpoint('203.0.113.9', 27015));
      while (await bulk.receive(0) != null) {
        answers++;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    while (await bulk.receive(0) != null) {
      answers++;
    }
    expect(net.unsent, 0, reason: 'no real packet lost');
    expect(answers, 10000);
    expect(most, lessThanOrEqualTo(6), reason: 'open sockets at once');
    bulk.close();
    expect(made.where((x) => !x.closed), isEmpty, reason: 'no socket left open');
  });

  test('a socket error on receive does not end the program: dropped, the next packet still comes (errno 1232)', () async {
    // measured: Windows reports an ICMP "network unreachable" of an earlier send on the next receive; a list pass died of it
    for (final bulkSide in [true, false]) {
      final sock = _ThrowOnce();
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final net = IoNetwork(SystemClock(), bindUdp: () async => sock);
        if (bulkSide) {
          final bulk = (await net.bulkUdp())!;
          sock.fire();
          expect((await bulk.receive(1000))?.$1, [7]);
          bulk.close();
        } else {
          final link = (await net.udp('203.0.113.9', 27015))!;
          sock.fire();
          expect(await link.receive(1000), [7]);
          link.close();
        }
      }, (e, _) => errors.add(e));
      expect(errors, isEmpty);
    }
  });

  test('getUrl requests gzip by default, decompresses valid gzip, rejects bombs, and honors caller accept-encoding', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    final seenAcceptEncoding = <String?>[];
    final plainBytes = latin1Bytes('{"ok":true,"servers":[]}');
    final gzOk = gzip.encode(plainBytes);
    final gzBomb = gzip.encode(List<int>.filled(32 * 1024, 0x42));
    srv.listen((req) {
      seenAcceptEncoding.add(req.headers.value(HttpHeaders.acceptEncodingHeader));
      if (req.uri.path == '/ok') {
        req.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.response.add(gzOk);
      } else if (req.uri.path == '/bomb') {
        req.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.response.add(gzBomb);
      } else {
        req.response.add(plainBytes);
      }
      req.response.close();
    });

    final net = IoNetwork(SystemClock());
    addTearDown(() => net.close(force: true));

    // Default call sends accept-encoding: gzip and transparently gunzips response.
    final ok = await net.getUrl('http://127.0.0.1:${srv.port}/ok', maxBytes: 4096, timeoutMs: 3000);
    expect(ok, isNotNull);
    expect(ok!.body, plainBytes);
    expect(ok.headers.containsKey('content-encoding'), isFalse);
    expect(seenAcceptEncoding.last, 'gzip');

    // Gzip bomb exceeding maxBytes returns null.
    final bomb = await net.getUrl('http://127.0.0.1:${srv.port}/bomb', maxBytes: 2048, timeoutMs: 3000);
    expect(bomb, isNull);

    // Caller-specified accept-encoding: gzip leaves body compressed for caller-side bounded gunzip.
    final raw = await net.getUrl(
      'http://127.0.0.1:${srv.port}/ok',
      maxBytes: 4096,
      timeoutMs: 3000,
      headers: const {'accept-encoding': 'gzip'},
    );
    expect(raw, isNotNull);
    expect(raw!.body, gzOk);
    expect(raw.headers['content-encoding'], 'gzip');
  });

  test('DNS allow verdict in _httpHostAllowed is cached for 60 s and re-checked after expiry', () async {
    var lookups = 0;
    final clock = _StepClock();
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    srv.listen((req) {
      req.response.write('ok');
      req.response.close();
    });
    // Return a public IP in DNS lookup so _httpHostAllowed caches allow; connection fails or is rejected on remote IP,
    // which still exercises the DNS lookup cache without making external traffic.
    final net = IoNetwork(
      clock,
      lookup: (host) async {
        lookups++;
        return [InternetAddress('198.51.100.1')];
      },
    );
    addTearDown(() => net.close(force: true));

    // Call twice within 60 s against closed local port? Use a refused/fast-timeout call or unreachable test-net with 50 ms timeout.
    await net.getUrl('http://cache-test.invalid:1/a', maxBytes: 1024, timeoutMs: 50);
    await net.getUrl('http://cache-test.invalid:1/b', maxBytes: 1024, timeoutMs: 50);
    expect(lookups, 1, reason: 'second request within 60 s reuses cached DNS allow verdict');

    clock.ms += 61000;
    await net.getUrl('http://cache-test.invalid:1/c', maxBytes: 1024, timeoutMs: 50);
    expect(lookups, 2, reason: 'expired DNS allow verdict re-queries DNS after 60 s');
  });

  test('badCertPin blocks own-network hosts and private DNS resolutions before connecting', () async {
    var accepted = 0;
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close());
    srv.listen((s) {
      accepted++;
      s.destroy();
    });

    final clock = SystemClock();
    final blockedOwn = IoNetwork(clock, allowOwnHttp: false);
    addTearDown(() => blockedOwn.close(force: true));
    expect(await blockedOwn.badCertPin('https://127.0.0.1:${srv.port}/', timeoutMs: 1000), isNull);

    var lookups = 0;
    final blockedDns = IoNetwork(
      clock,
      allowOwnHttp: true,
      lookup: (host) async {
        lookups++;
        return [InternetAddress('127.0.0.1')];
      },
    );
    addTearDown(() => blockedDns.close(force: true));
    expect(await blockedDns.badCertPin('https://private-target.invalid:${srv.port}/', timeoutMs: 1000), isNull);
    expect(lookups, 1);
    expect(accepted, 0, reason: 'no TCP connection is opened to blocked own-network targets');
  });

  test('connectPinned dials pinned InternetAddress directly without re-resolving hostname', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    String? seenHost;
    srv.listen((req) {
      seenHost = req.headers.value(HttpHeaders.hostHeader);
      req.response.write('pinned-ok');
      req.response.close();
    });

    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, proxyHost, proxyPort) => connectPinned(uri, [InternetAddress.loopbackIPv4]);
    addTearDown(() => client.close(force: true));

    // Unresolvable .invalid host succeeds because connectionFactory dials the pinned IP directly.
    final req = await client.getUrl(Uri.parse('http://pinned-host.invalid:${srv.port}/check'));
    final res = await req.close();
    final body = await res.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
    expect(res.statusCode, 200);
    expect(String.fromCharCodes(body), 'pinned-ok');
    expect(seenHost, 'pinned-host.invalid:${srv.port}');
  });

  test('IoNetwork blocks rebound own-network DNS after cache expiry without opening a socket', () async {
    var accepted = 0;
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(srv.close);
    srv.listen((s) {
      accepted++;
      s.destroy();
    });

    final clock = _StepClock();
    var calls = 0;
    final net = IoNetwork(
      clock,
      lookup: (_) async {
        calls++;
        return calls == 1 ? [InternetAddress('198.51.100.1')] : [InternetAddress.loopbackIPv4];
      },
    );
    addTearDown(() => net.close(force: true));

    await net.getUrl('http://rebind-cache.invalid:${srv.port}/a', maxBytes: 1024, timeoutMs: 50);
    expect(calls, 1);
    expect(accepted, 0);

    clock.ms += 61000;
    final ans = await net.getUrl('http://rebind-cache.invalid:${srv.port}/b', maxBytes: 1024, timeoutMs: 200);
    expect(ans, isNull);
    expect(calls, 2);
    expect(accepted, 0, reason: 'rebound loopback IP is rejected before connecting');
  });

  test('interleaveAddresses alternates IPv6 and IPv4 and stripHostBrackets strips IPv6 brackets', () {
    final v6a = InternetAddress('2001:db8::1');
    final v6b = InternetAddress('2001:db8::2');
    final v4a = InternetAddress('198.51.100.1');
    final v4b = InternetAddress('198.51.100.2');
    expect(interleaveAddresses([v6a, v6b, v4a, v4b]), [v6a, v4a, v6b, v4b]);
    expect(interleaveAddresses([v4a, v4b, v6a]), [v4a, v6a, v4b]);
    expect(interleaveAddresses([v4a, v4b]), [v4a, v4b]);
    expect(stripHostBrackets('[::1]'), '::1');
    expect(stripHostBrackets('example.org'), 'example.org');
  });

  test('connectPinned uses Happy Eyeballs stagger and cancels cleanly without unhandled errors', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    srv.listen((req) {
      req.response.write('eyeballs-ok');
      req.response.close();
    });

    final errors = <Object>[];
    await runZonedGuarded(() async {
      // Unreachable TEST-NET-1 first, reachable loopback second: stagger connects second quickly.
      final sw = Stopwatch()..start();
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) => connectPinned(
              uri,
              [InternetAddress('192.0.2.1'), InternetAddress.loopbackIPv4],
              stagger: const Duration(milliseconds: 50),
            );
      addTearDown(() => client.close(force: true));

      final req = await client.getUrl(Uri.parse('http://eyeballs.invalid:${srv.port}/ok'));
      final res = await req.close();
      final body = await res.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
      sw.stop();
      expect(res.statusCode, 200);
      expect(String.fromCharCodes(body), 'eyeballs-ok');
      expect(sw.elapsedMilliseconds, lessThan(2000));

      // Cancelling an in-flight dial never emits an unhandled async SocketException.
      final task = await connectPinned(
        Uri.parse('https://cancel.invalid:443/'),
        [InternetAddress('192.0.2.1'), InternetAddress('198.51.100.1')],
        stagger: const Duration(milliseconds: 20),
      );
      final caught = expectLater(task.socket, throwsA(isA<SocketException>()));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      task.cancel();
      await caught;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }, (e, _) => errors.add(e));
    expect(errors, isEmpty);
  });

  test('badCertPin bounds total wait to one deadline and closes raw socket on stalled TLS handshake', () async {
    final peerClosed = Completer<void>();
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(srv.close);
    srv.listen((sock) {
      // Accept TCP and stall TLS forever without sending ServerHello.
      sock.listen((_) {}, onDone: () {
        if (!peerClosed.isCompleted) peerClosed.complete();
      }, onError: (_) {
        if (!peerClosed.isCompleted) peerClosed.complete();
      });
    });

    final errors = <Object>[];
    await runZonedGuarded(() async {
      final net = IoNetwork(SystemClock());
      addTearDown(() => net.close(force: true));
      final sw = Stopwatch()..start();
      final pin = await net.badCertPin('https://127.0.0.1:${srv.port}/', timeoutMs: 250);
      sw.stop();
      expect(pin, isNull);
      expect(sw.elapsedMilliseconds, lessThan(1500));
      // Underlying TCP descriptor is closed promptly on TLS timeout.
      await peerClosed.future.timeout(const Duration(seconds: 2));

      // Multiple dead addresses share a single deadline instead of multiplying timeoutMs.
      final multiNet = IoNetwork(
        SystemClock(),
        lookup: (_) async => [
          InternetAddress('192.0.2.1'),
          InternetAddress('192.0.2.2'),
          InternetAddress('192.0.2.3'),
        ],
      );
      addTearDown(() => multiNet.close(force: true));
      final sw2 = Stopwatch()..start();
      expect(await multiNet.badCertPin('https://multi-dead.invalid:443/', timeoutMs: 250), isNull);
      sw2.stop();
      expect(sw2.elapsedMilliseconds, lessThan(1200));
    }, (e, _) => errors.add(e));
    expect(errors, isEmpty);
  });
}

class _StepClock implements Clock {
  int ms = 1000;
  @override
  int nowMs() => ms;
  @override
  Future<void> delay(int d) => Future<void>.delayed(Duration(milliseconds: d < 0 ? 0 : d));
}

/// A socket whose first receive throws as Windows does after an ICMP error; the second gives one packet from 203.0.113.9:27015.
class _ThrowOnce extends Stream<RawSocketEvent> implements RawDatagramSocket {
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  int _n = 0;
  void fire() {
    _c.add(RawSocketEvent.read);
    _c.add(RawSocketEvent.read);
  }

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Datagram? receive() {
    if (_n++ == 0) throw const SocketException('unreachable', osError: OSError('network unreachable', 1232));
    return Datagram(Uint8List.fromList([7]), InternetAddress('203.0.113.9'), 27015);
  }

  @override
  int send(List<int> buffer, InternetAddress address, int port) => buffer.length;

  @override
  void close() => _c.close();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A socket that reports an unreachable address and closes, as Windows does.
class _Closing extends Stream<RawSocketEvent> implements RawDatagramSocket {
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  bool _gone = false;

  /// Takes no packet from the start, without any event.
  bool stuck = false;
  void fail() {
    _c.addError(const SocketException('unreachable', osError: OSError('network unreachable', 1231)));
    _gone = true;
    _c.close();
  }

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Datagram? receive() => null;

  @override
  int send(List<int> buffer, InternetAddress address, int port) => _gone || stuck ? 0 : buffer.length;

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A socket that answers every packet with the same bytes from the address it went to.
class _Echo extends Stream<RawSocketEvent> implements RawDatagramSocket {
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  final List<Datagram> _in = [];

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Datagram? receive() => _in.isEmpty ? null : _in.removeAt(0);

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    _in.add(Datagram(Uint8List.fromList(buffer), address, port));
    _c.add(RawSocketEvent.read);
    return buffer.length;
  }

  @override
  void close() => _c.close();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A socket that takes packets until [stuck]; [answer] brings a late datagram as a read event.
class _Late extends Stream<RawSocketEvent> implements RawDatagramSocket {
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  final List<Datagram> _in = [];
  bool stuck = false, closed = false;

  void answer(List<int> b, String host, int port) {
    if (closed) return;
    _in.add(Datagram(Uint8List.fromList(b), InternetAddress(host), port));
    _c.add(RawSocketEvent.read);
  }

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Datagram? receive() => _in.isEmpty ? null : _in.removeAt(0);

  @override
  int send(List<int> buffer, InternetAddress address, int port) => stuck || closed ? 0 : buffer.length;

  @override
  void close() {
    if (!closed) unawaited(_c.close());
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A socket as Windows keeps one: a send to a link-local address takes the packet, then the socket reports the error and
/// closes (a send on it throws then); a send to any other address is answered with the same bytes.
class _Mortal extends Stream<RawSocketEvent> implements RawDatagramSocket {
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  final List<Datagram> _in = [];
  bool _dead = false, closed = false;

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Datagram? receive() => _in.isEmpty ? null : _in.removeAt(0);

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    if (_dead || closed) throw const SocketException('Socket has been closed');
    if (address.address.startsWith('169.254.')) {
      scheduleMicrotask(() {
        if (closed || _dead) return;
        _dead = true;
        _c.addError(const SocketException('unreachable', osError: OSError('network unreachable', 1231)));
        unawaited(_c.close());
      });
      return buffer.length;
    }
    _in.add(Datagram(Uint8List.fromList(buffer), address, port));
    _c.add(RawSocketEvent.read);
    return buffer.length;
  }

  @override
  void close() {
    if (!closed && !_c.isClosed) unawaited(_c.close());
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
