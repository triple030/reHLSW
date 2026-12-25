// 16 X91a a pass socket that stops taking packets is bound again. Live without it: the Rust list (460 servers)
// sent 1 packet a second after its socket got stuck and had not ended after 15 minutes; with it: 8 s.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

/// A datagram socket of the test: [takes] false = every send stays busy (returns 0), as the stuck Windows socket did;
/// [icmp]: every send is taken and followed by an error event (an unreachable address); [throws]: every send throws.
class _Sock extends Stream<RawSocketEvent> implements RawDatagramSocket {
  _Sock(this.takes, {this.icmp = false, this.throws = false});
  final bool takes, icmp, throws;
  final List<(List<int>, InternetAddress, int)> sent = [];
  final StreamController<RawSocketEvent> _c = StreamController<RawSocketEvent>();
  final List<Datagram> _in = [];
  bool closed = false, receiveThrows = false;
  @override
  bool broadcastEnabled = false;

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    if (throws) throw const SocketException('closed');
    if (!takes) return 0;
    sent.add((buffer, address, port));
    if (icmp) scheduleMicrotask(() => _c.addError(const SocketException('unreachable', osError: OSError('', 1232))));
    return buffer.length;
  }

  /// An answer arrives at this socket.
  void deliver(List<int> b, String host, int port) {
    _in.add(Datagram(Uint8List.fromList(b), InternetAddress(host), port));
    _c.add(RawSocketEvent.read);
  }

  /// The system closes the socket (Windows after an unreachable address).
  void done() => unawaited(_c.close());

  @override
  Datagram? receive() {
    if (receiveThrows) throw const SocketException('unreachable', osError: OSError('', 1232));
    return _in.isEmpty ? null : _in.removeAt(0);
  }

  @override
  StreamSubscription<RawSocketEvent> listen(void Function(RawSocketEvent event)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  void close() => closed = true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A socket that takes packets while [takes] says so.
class _Toggle extends _Sock {
  _Toggle(this.on) : super(true);
  final bool Function() on;
  @override
  int send(List<int> buffer, InternetAddress address, int port) => on() ? buffer.length : 0;
}

void main() {
  test('a sender whose socket stays busy gives the packet up and says it is stuck', () async {
    final s = _Sock(false);
    final tx = DatagramSender(s, waitMs: 30);
    expect(await tx.send([1, 2, 3], InternetAddress.loopbackIPv4, 9), isFalse);
    expect(tx.stuck, isTrue);
    expect(tx.unsent, 1);
  });

  test('a stuck sender gives later packets one try each; a packet taken ends the stuck state (review 2026-12-02)', () async {
    var takes = false;
    final s = _Toggle(() => takes);
    final tx = DatagramSender(s, waitMs: 300);
    expect(await tx.send([1], InternetAddress.loopbackIPv4, 9), isFalse);
    final sw = Stopwatch()..start();
    expect(await tx.send([2], InternetAddress.loopbackIPv4, 9), isFalse);
    expect(sw.elapsedMilliseconds, lessThan(150));
    takes = true;
    expect(await tx.send([3], InternetAddress.loopbackIPv4, 9), isTrue);
    expect(tx.stuck, isFalse);
  });

  test('a pass socket that got stuck is bound again; the packet and the later ones go out', () async {
    final socks = <_Sock>[_Sock(false), _Sock(true)];
    var n = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => socks[n++]);
    final b = (await net.bulkUdp())!;
    final sw = Stopwatch()..start();
    await b.send(Uint8List.fromList([0xFF, 0x54]), const Endpoint('198.51.100.7', 27015));
    for (var i = 0; i < 50; i++) {
      await b.send(Uint8List.fromList([0xFF, 0x54]), Endpoint('198.51.100.${i + 10}', 27015));
    }
    expect(n, 2);
    expect(net.rebinds, 1);
    // the old socket is still read for answers to its packets until the pass ends
    expect(socks[0].closed, isFalse);
    expect(socks[1].sent.length, 51);
    expect(net.unsent, 0);
    // one wait of the sender, not one per packet
    expect(sw.elapsedMilliseconds, lessThan(3000));
    b.close();
    expect(socks.every((s) => s.closed), isTrue);
  });

  test('at most 8 binds: a network that never takes a packet ends with every packet given up', () async {
    var n = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async {
      n++;
      return _Sock(false);
    });
    final b = (await net.bulkUdp())!;
    for (var i = 0; i < 12; i++) {
      await b.send([1], Endpoint('198.51.100.${i + 1}', 27015));
    }
    expect(n, 9);
    expect(net.unsent, 12);
    b.close();
  }, timeout: const Timeout(Duration(seconds: 60)));

  // 16 X91b: the bind again made complete
  test('answers in flight to the old socket still arrive after the bind', () async {
    final socks = <_Sock>[_Sock(false), _Sock(true)];
    var n = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => socks[n++]);
    final b = (await net.bulkUdp())!;
    await b.send([0xFF, 0x54], const Endpoint('198.51.100.7', 27015));
    expect(n, 2);
    socks[0].deliver([0xFF, 0xFF, 0xFF, 0xFF, 0x49], '198.51.100.3', 27015);
    final m = await b.receive(500);
    expect(m?.$2, const Endpoint('198.51.100.3', 27015));
    b.close();
  });

  test('10,000 unreachable addresses: every packet goes out, at most 5 sockets open at once, all closed at the end, fast', () async {
    final socks = <_Sock>[];
    final net = IoNetwork(SystemClock(), bindUdp: () async {
      socks.add(_Sock(true, icmp: true));
      return socks.last;
    });
    final b = (await net.bulkUdp())!;
    final sw = Stopwatch()..start();
    var most = 0;
    for (var i = 0; i < 10000; i++) {
      await b.send([1], Endpoint('198.51.${100 + i ~/ 250}.${1 + i % 250}', 27015));
      final open = socks.where((s) => !s.closed).length;
      if (open > most) most = open;
    }
    expect(net.unsent, 0);
    expect(socks.fold<int>(0, (a, s) => a + s.sent.length), 10000);
    expect(most, lessThanOrEqualTo(5));
    expect(sw.elapsedMilliseconds, lessThan(20000));
    b.close();
    expect(socks.every((s) => s.closed), isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('a network that never takes a packet: 10,000 packets given up in seconds, not one second each', () async {
    final socks = <_Sock>[];
    final net = IoNetwork(SystemClock(), bindUdp: () async {
      socks.add(_Sock(false));
      return socks.last;
    });
    final b = (await net.bulkUdp())!;
    final sw = Stopwatch()..start();
    for (var i = 0; i < 10000; i++) {
      await b.send([1], Endpoint('198.51.${100 + i ~/ 250}.${1 + i % 250}', 27015));
    }
    expect(socks.length, 9);
    expect(net.unsent, 10000);
    expect(sw.elapsedMilliseconds, lessThan(30000));
    b.close();
    expect(socks.every((s) => s.closed), isTrue);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('a socket the system closed or whose send throws is bound again; the packet goes out', () async {
    final first = _Sock(true), second = _Sock(true, throws: true), third = _Sock(true);
    final socks = [first, second, third];
    var n = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async => socks[n++]);
    final b = (await net.bulkUdp())!;
    await b.send([1], const Endpoint('198.51.100.1', 27015));
    first.done();
    await Future<void>.delayed(Duration.zero);
    await b.send([2], const Endpoint('198.51.100.2', 27015));
    expect(n, 3);
    expect(third.sent.single.$1, [2]);
    expect(net.unsent, 0);
    b.close();
  });

  test('an IPv6 address on the pass socket is given up without a bind', () async {
    var n = 0;
    final net = IoNetwork(SystemClock(), bindUdp: () async {
      n++;
      return _Sock(true, throws: true);
    });
    final b = (await net.bulkUdp())!;
    await b.send([1], const Endpoint('2001:db8::1', 27015));
    expect(n, 1);
    expect(net.unsent, 1);
    b.close();
  });

  test('a receive that throws (ICMP error of an earlier send) is no answer and no error', () async {
    final s = _Sock(true)..receiveThrows = true;
    final net = IoNetwork(SystemClock(), bindUdp: () async => s);
    final b = (await net.bulkUdp())!;
    s.deliver([1], '198.51.100.1', 27015);
    expect(await b.receive(100), isNull);
    b.close();
  });

  test('the gates count a packet sent again after a bind once', () async {
    final socks = <_Sock>[_Sock(false), _Sock(true)];
    var n = 0;
    final clock = SystemClock();
    final env = QueryEnv(catalog: Rig.catalog, net: IoNetwork(clock, bindUdp: () async => socks[n++]), clock: clock);
    final b = (await env.net.bulkUdp())!;
    for (var i = 0; i < 20; i++) {
      await b.send([0xFF, 0x54], Endpoint('198.51.100.${i + 10}', 27015));
    }
    expect(socks[1].sent.length, 20);
    expect(env.traffic.packetsOut, 20);
    b.close();
  });
}
