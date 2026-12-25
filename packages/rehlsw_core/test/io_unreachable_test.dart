/// A socket error event (ICMP unreachable: Windows 10054, 1232) never escapes the network as an uncaught error
/// (a list run died with "SocketException: network address not reachable, errno 1232").
library;

import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Endpoint;
import 'package:test/test.dart';

void main() {
  test('UDP to a closed port of 127.0.0.1: no uncaught error, the receive just times out', () async {
    final errors = <Object>[];
    await runZonedGuarded(() async {
      final probe = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closed = probe.port;
      probe.close();
      final net = IoNetwork(SystemClock());
      for (final l in [await net.udp('127.0.0.1', closed), await net.udp('127.0.0.1', closed)]) {
        await l!.send([0xFF, 0xFF, 0xFF, 0xFF, 0x54]);
        await l.send([0xFF, 0xFF, 0xFF, 0xFF, 0x54]);
        expect(await l.receive(400), isNull);
        l.close();
      }
      final b = await net.bulkUdp();
      await b!.send([1, 2, 3], Endpoint('127.0.0.1', closed));
      await b.send([1, 2, 3], Endpoint('127.0.0.1', closed));
      expect(await b.receive(400), isNull);
      b.close();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }, (e, s) => errors.add(e));
    expect(errors, isEmpty);
  });

  test('every UDP socket event stream of the core has an error handler (the 1232 error cannot be made on loopback)', () {
    for (final f in ['lib/src/query/io_network.dart', 'lib/src/rcon/rcon_io.dart']) {
      final t = File(f).readAsStringSync();
      final listens = RegExp(r'\b_?s\.listen\(').allMatches(t).length;
      final handled = RegExp(r'onError: \(Object _\)').allMatches(t).length;
      expect(handled, greaterThanOrEqualTo(listens), reason: f);
    }
  });
}
