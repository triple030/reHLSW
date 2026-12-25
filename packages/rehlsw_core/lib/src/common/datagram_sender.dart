/// Sends on one datagram socket, in order, without losing packets to a busy socket.
library;

import 'dart:async';
import 'dart:io';

/// Windows takes one send while the last is still in flight: `RawDatagramSocket.send` gives 0 and the packet never leaves.
/// Such a packet waits its turn (event loop turns, [waitMs] at most), later packets queue behind it; nothing is dropped silently.
class DatagramSender {
  DatagramSender(this.socket, {this.waitMs = 1000});
  final RawDatagramSocket socket;
  final int waitMs;

  /// Packets given up (still busy after [waitMs], or a send error such as a closed socket).
  int unsent = 0;

  /// A packet stayed busy for the whole [waitMs]: the socket takes no more (16 X91a); later packets get one try each
  /// until one is taken (long lived sockets recover).
  bool stuck = false;

  /// The last packet given up was a send error (a closed socket), not a busy one.
  bool failed = false;

  int _waiting = 0;
  Future<void> _tail = Future<void>.value();

  /// 1 sent, 0 busy, -1 error.
  int _try(List<int> b, InternetAddress ip, int port) {
    try {
      return socket.send(b, ip, port) > 0 ? 1 : 0;
    } on Object {
      return -1;
    }
  }

  /// True when the packet left the socket.
  Future<bool> send(List<int> b, InternetAddress ip, int port) {
    if (_waiting == 0) {
      final r = _try(b, ip, port);
      if (r == 1) {
        stuck = false;
        return Future<bool>.value(true);
      }
      if (r < 0 || stuck) {
        // a stuck socket gets no second wait: 10,000 packets on it must not take 10,000 s
        failed = r < 0;
        unsent++;
        return Future<bool>.value(false);
      }
    }
    _waiting++;
    final done = Completer<bool>();
    _tail = _tail.then((_) async {
      final sw = Stopwatch()..start();
      var ok = false;
      while (true) {
        final r = _try(b, ip, port);
        if (r == 1) {
          ok = true;
          stuck = false;
          break;
        }
        if (r < 0) {
          failed = true;
          break;
        }
        if (stuck || sw.elapsedMilliseconds >= waitMs) {
          stuck = true;
          failed = false;
          break;
        }
        await Future<void>.delayed(Duration.zero);
      }
      if (!ok) unsent++;
      _waiting--;
      done.complete(ok);
    });
    return done.future;
  }
}
