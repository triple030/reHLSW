/// Tests for CS2 RCON terminator ID handling, adaptive Source sentinel learning, and connect() auth vs probe behavior.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

RconSet _hl2Set({Map<String, String>? cmd, bool? knowsStatus}) => RconSet(
      protocol: 'HL2',
      utf8: true,
      knowsStatus: knowsStatus,
      commands: cmd ?? const {'listplayers': 'status'},
    );

Uint8List _rawSourcePacket(int id, int type, List<int> rawBody) {
  final out = Uint8List(14 + rawBody.length);
  final bd = ByteData.sublistView(out);
  bd
    ..setInt32(0, 10 + rawBody.length, Endian.little)
    ..setInt32(4, id, Endian.little)
    ..setInt32(8, type, Endian.little);
  out.setRange(12, 12 + rawBody.length, rawBody);
  return out;
}

/// Minimal real loopback TCP Source/CS2 RCON server for protocol tests.
class _LoopbackSourceServer {
  _LoopbackSourceServer._(this._server);
  final ServerSocket _server;
  int get port => _server.port;

  static Future<_LoopbackSourceServer> start({
    required String password,
    required Future<void> Function(Socket sock, int id, int type, String body, int? lastSeenId) onPacket,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((sock) {
      final buf = <int>[];
      int? lastId;
      var chain = Future<void>.value();
      sock.listen((chunk) {
        buf.addAll(chunk);
        chain = chain.then((_) async {
          while (buf.length >= 4) {
            final size = ByteData.sublistView(Uint8List.fromList(buf.sublist(0, 4))).getInt32(0, Endian.little);
            if (buf.length < 4 + size) break;
            final frame = Uint8List.fromList(buf.sublist(4, 4 + size));
            buf.removeRange(0, 4 + size);
            final bd = ByteData.sublistView(frame);
            final id = bd.getInt32(0, Endian.little);
            final type = bd.getInt32(4, Endian.little);
            var end = frame.indexOf(0, 8);
            if (end < 0) end = frame.length;
            final body = utf8.decode(frame.sublist(8, end < 8 ? 8 : end), allowMalformed: true);
            if (type == 3) {
              final ok = body == password;
              sock.add(RconClient.sourcePacket(id, 0, ''));
              sock.add(RconClient.sourcePacket(ok ? id : -1, 2, ''));
              await sock.flush();
            } else {
              await onPacket(sock, id, type, body, lastId);
              lastId = id;
            }
          }
        });
      }, onError: (Object _) {});
    });
    return _LoopbackSourceServer._(server);
  }

  Future<void> close() => _server.close();
}

void main() {
  group('CS2 RCON terminator IDs and auth', () {
    test('collects CS2 non-empty payload packets stamped with terminator ID and ends cleanly on empty sentinel', () async {
      var pendingCmd = '';
      final srv = await _LoopbackSourceServer.start(
        password: 'cs2pw',
        onPacket: (sock, id, type, body, _) async {
          if (type == 2) {
            pendingCmd = body;
            return;
          }
          if (type == 0 && pendingCmd.isNotEmpty) {
            // CS2 stamps real reply packets with the latest received request ID (the sentinel's `id`).
            sock.add(RconClient.sourcePacket(id, 0, 'hostname: CS2 Dedicated\n'));
            sock.add(RconClient.sourcePacket(id, 0, 'map: de_mirage\n'));
            // Followed by Valve's empty endmarker and trailing [0, 1] packet.
            sock.add(RconClient.sourcePacket(id, 0, ''));
            sock.add(_rawSourcePacket(id, 0, const [0x00, 0x01]));
            await sock.flush();
            pendingCmd = '';
          }
        },
      );
      try {
        final clock = SystemClock();
        final cl = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'cs2pw', _hl2Set());
        final out = await cl.connect();
        expect(out, 'hostname: CS2 Dedicated\nmap: de_mirage\n');
        expect(cl.sourceEndsAnswers, isTrue);
        // Second command on the same connection verifies trailing [0, 1] sentinel was drained cleanly.
        final out2 = await cl.exec('status');
        expect(out2, 'hostname: CS2 Dedicated\nmap: de_mirage\n');
        cl.close();
      } finally {
        await srv.close();
      }
    });

    test('connect() succeeds on confirmed auth even when CS2 returns empty output for initial probe', () async {
      final srv = await _LoopbackSourceServer.start(
        password: 'cs2pw',
        onPacket: (sock, id, type, body, _) async {
          if (type == 0) {
            sock.add(RconClient.sourcePacket(id, 0, ''));
            await sock.flush();
          }
        },
      );
      try {
        final clock = SystemClock();
        final cl = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'cs2pw', _hl2Set());
        expect(await cl.connect(), '');
        cl.close();

        // Wrong password still fails immediately with Wrong Rcon password.
        final bad = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'wrong', _hl2Set());
        await expectLater(
          bad.connect(),
          throwsA(isA<RconError>().having((e) => e.message, 'message', 'Wrong Rcon password.')),
        );
        bad.close();
      } finally {
        await srv.close();
      }
    });

    test('Source auth rejects SERVERDATA_AUTH_RESPONSE with unexpected id != 1', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '127.0.0.1',
        27015,
        FakeTcpServer(answer: (pk) {
          final type = ByteData.sublistView(pk).getInt32(8, Endian.little);
          if (type == 3) return RconClient.sourcePacket(99, 2, '');
          return null;
        }),
      );
      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', _hl2Set());
      await expectLater(
        clock.run(cl.connect),
        throwsA(isA<RconError>().having((e) => e.message, 'message', 'Invalid answer from the server.')),
      );
      cl.close();
    });
  });

  group('Adaptive Source sentinel learning', () {
    test('SRCDS with >350 ms pause between chunks is NOT truncated before sentinel arrives', () async {
      final srv = await _LoopbackSourceServer.start(
        password: 'pw',
        onPacket: (sock, id, type, body, _) async {
          if (type == 2) {
            sock.add(RconClient.sourcePacket(id, 0, 'chunk1\n'));
            await sock.flush();
            await Future<void>.delayed(const Duration(milliseconds: 500));
            sock.add(RconClient.sourcePacket(id, 0, 'chunk2\n'));
            await sock.flush();
          } else if (type == 0) {
            // Delayed sentinel arrives right after chunk2.
            await Future<void>.delayed(const Duration(milliseconds: 550));
            sock.add(RconClient.sourcePacket(id, 0, ''));
            sock.add(_rawSourcePacket(id, 0, const [0x00, 0x01]));
            await sock.flush();
          }
        },
      );
      try {
        final clock = SystemClock();
        final cl = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'pw', _hl2Set());
        final out = await cl.exec('cvarlist');
        expect(out, 'chunk1\nchunk2\n');
        expect(cl.sourceEndsAnswers, isTrue);
        cl.close();
      } finally {
        await srv.close();
      }
    });

    test('non-Valve server without sentinel learns sourceEndsAnswers=false and uses 350 ms quiet timeout afterwards', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '127.0.0.1',
        25575,
        FakeTcpServer(answer: (pk) {
          final bd = ByteData.sublistView(pk);
          final id = bd.getInt32(4, Endian.little);
          final type = bd.getInt32(8, Endian.little);
          if (type == 3) return RconClient.sourcePacket(id, 2, '');
          if (type == 2) return RconClient.sourcePacket(id, 0, 'online: 3');
          return null; // never echoes sentinel
        }),
      );
      final cl = RconClient(net, clock, '127.0.0.1', 25575, 'pw', _hl2Set());
      final t0 = clock.nowMs();
      expect(await clock.run(() => cl.exec('list')), 'online: 3\n');
      final firstElapsed = clock.nowMs() - t0;
      expect(cl.sourceEndsAnswers, isFalse);
      expect(firstElapsed, greaterThanOrEqualTo(1500));

      final t1 = clock.nowMs();
      expect(await clock.run(() => cl.exec('list')), 'online: 3\n');
      final secondElapsed = clock.nowMs() - t1;
      expect(secondElapsed, lessThan(800));
      cl.close();
    });
  });
}
