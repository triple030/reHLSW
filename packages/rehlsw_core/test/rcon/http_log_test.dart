/// Tests for CS2 bounded HTTP/1.1 log receiver: chunked transfer, keep-alive, token rejection, size/header limits, and RconLiveLog integration.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Future<String> _sendRawHttp(int port, String rawRequest) async {
  final sock = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    sock.add(utf8.encode(rawRequest));
    await sock.flush();
    final resp = BytesBuilder(copy: false);
    await for (final chunk in sock.timeout(const Duration(seconds: 3))) {
      resp.add(chunk);
      if (utf8.decode(resp.toBytes(), allowMalformed: true).contains('\r\n\r\n')) {
        break;
      }
    }
    return utf8.decode(resp.takeBytes(), allowMalformed: true);
  } finally {
    sock.destroy();
  }
}

void main() {
  group('RconHttpLogServer HTTP/1.1 compliance and security limits', () {
    test('token generation is 32 lowercase hex chars and constantTimeEquals validates accurately', () {
      final tok = generateHttpLogToken();
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(tok), isTrue);
      expect(constantTimeEquals(tok, tok), isTrue);
      expect(constantTimeEquals(tok, '${tok.substring(0, 31)}z'), isFalse);
      expect(constantTimeEquals(tok, tok.substring(0, 10)), isFalse);
    });

    test('handles chunked transfer encoding and HTTP/1.1 keep-alive over a single TCP connection', () async {
      final srv = await RconHttpLogServer.bind(
        advertiseHost: '127.0.0.1',
        bindAddress: InternetAddress.loopbackIPv4,
        serverId: 'cs2main',
      );
      final received = <String>[];
      final sub = srv.lines.listen(received.add);
      try {
        final path = '/log/${srv.token}/${srv.serverId}';
        final sock = await Socket.connect(InternetAddress.loopbackIPv4, srv.port);
        try {
          // Request 1: chunked transfer encoding with Keep-Alive
          const line1 = 'L 11/24/2026 - 20:00:01: Started map "de_mirage" (CRC "1")\n';
          const line2 = 'L 11/24/2026 - 20:00:02: "Alice<1><[U:1:100]><CT>" say "glhf"\n';
          final req1 = 'POST $path HTTP/1.1\r\n'
              'Host: 127.0.0.1\r\n'
              'Transfer-Encoding: chunked\r\n'
              'Connection: keep-alive\r\n\r\n'
              '${line1.length.toRadixString(16)}\r\n$line1\r\n'
              '${line2.length.toRadixString(16)}\r\n$line2\r\n'
              '0\r\n\r\n';
          // Request 2 on the SAME keep-alive connection with Content-Length
          const line3 = 'L 11/24/2026 - 20:00:05: "Bob<2><[U:1:200]><TERRORIST>" say_team "rush b"\n';
          final req2 = 'POST $path HTTP/1.1\r\n'
              'Host: 127.0.0.1\r\n'
              'Content-Length: ${line3.length}\r\n'
              'Connection: close\r\n\r\n'
              '$line3';

          sock.add(utf8.encode(req1 + req2));
          await sock.flush();
          final allResp = await sock.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(const Duration(seconds: 3));
          final respText = ascii.decode(allResp);
          expect('HTTP/1.1 200 OK'.allMatches(respText).length, 2);
        } finally {
          sock.destroy();
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(received.length, 3);
        expect(received[0], contains('Started map "de_mirage"'));
        expect(received[1], contains('glhf'));
        expect(received[2], contains('rush b'));
      } finally {
        await sub.cancel();
        await srv.close();
      }
    });

    test('rejects invalid paths (404), wrong tokens (403), wrong methods (405), >1 MB bodies (413), and >64 headers (431) without log injection', () async {
      final srv = await RconHttpLogServer.bind(
        advertiseHost: '127.0.0.1',
        bindAddress: InternetAddress.loopbackIPv4,
        serverId: 'cs2test',
      );
      final received = <String>[];
      final sub = srv.lines.listen(received.add);
      try {
        final badPath = await _sendRawHttp(
          srv.port,
          'POST /wrong/path HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 9\r\nConnection: close\r\n\r\ninjected1',
        );
        expect(badPath, startsWith('HTTP/1.1 404'));

        final badToken = await _sendRawHttp(
          srv.port,
          'POST /log/${'0' * 32}/cs2test HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 9\r\nConnection: close\r\n\r\ninjected2',
        );
        expect(badToken, startsWith('HTTP/1.1 403'));

        final badMethod = await _sendRawHttp(
          srv.port,
          'GET /log/${srv.token}/cs2test HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n',
        );
        expect(badMethod, startsWith('HTTP/1.1 405'));

        final tooBig = await _sendRawHttp(
          srv.port,
          'POST /log/${srv.token}/cs2test HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: ${1024 * 1024 + 1}\r\nConnection: close\r\n\r\n',
        );
        expect(tooBig, startsWith('HTTP/1.1 413'));

        final manyHeaders = StringBuffer('POST /log/${srv.token}/cs2test HTTP/1.1\r\nHost: 127.0.0.1\r\n');
        for (var i = 0; i < 66; i++) {
          manyHeaders.write('X-H-$i: v\r\n');
        }
        manyHeaders.write('Connection: close\r\n\r\n');
        final tooManyHeaders = await _sendRawHttp(srv.port, manyHeaders.toString());
        expect(tooManyHeaders, startsWith('HTTP/1.1 431'));

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(received, isEmpty, reason: 'no rejected request may inject lines');
        expect(srv.dropped, greaterThanOrEqualTo(5));
      } finally {
        await sub.cancel();
        await srv.close();
      }
    });

    test('caps chunk count, rejects excessive chunk trailers with 431, handles large chunked bodies, and survives peer reset on error', () async {
      final srv = await RconHttpLogServer.bind(
        advertiseHost: '127.0.0.1',
        bindAddress: InternetAddress.loopbackIPv4,
        serverId: 'cs2limits',
        maxHeaders: 4,
        maxChunks: 8,
      );
      final received = <String>[];
      final sub = srv.lines.listen(received.add);
      try {
        final path = '/log/${srv.token}/${srv.serverId}';

        // Too many chunks (> maxChunks = 8) returns 413 without injecting lines.
        final manyChunks = StringBuffer(
          'POST $path HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n',
        );
        for (var i = 0; i < 9; i++) {
          manyChunks.write('1\r\na\r\n');
        }
        manyChunks.write('0\r\n\r\n');
        final chunkResp = await _sendRawHttp(srv.port, manyChunks.toString());
        expect(chunkResp, startsWith('HTTP/1.1 413'));

        // Too many chunked trailer lines (> maxHeaders = 4) returns 431 and closes connection.
        final manyTrailers = StringBuffer(
          'POST $path HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\nConnection: keep-alive\r\n\r\n'
          '4\r\ntest\r\n0\r\n',
        );
        for (var i = 0; i < 6; i++) {
          manyTrailers.write('X-Tr-$i: val\r\n');
        }
        manyTrailers.write('\r\n');
        final trailerResp = await _sendRawHttp(srv.port, manyTrailers.toString());
        expect(trailerResp, startsWith('HTTP/1.1 431'));

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(received, isEmpty);

        // Large body (> 64 KB) exercises backpressure pause/resume and cursor compaction on keep-alive.
        final bigPayload = '${'L 11/24/2026 - 20:00:01: ${'x' * 100}\n' * 700}';
        const followLine = 'L 11/24/2026 - 20:00:02: follow-up\n';
        final sock = await Socket.connect(InternetAddress.loopbackIPv4, srv.port);
        try {
          sock.add(utf8.encode(
            'POST $path HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: ${bigPayload.length}\r\nConnection: keep-alive\r\n\r\n$bigPayload'
            'POST $path HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: ${followLine.length}\r\nConnection: close\r\n\r\n$followLine',
          ));
          await sock.flush();
          final allResp = await sock.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(const Duration(seconds: 5));
          expect('HTTP/1.1 200 OK'.allMatches(ascii.decode(allResp)).length, 2);
        } finally {
          sock.destroy();
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(received.length, 701);
        expect(received.last, contains('follow-up'));

        // Peer reset immediately after sending an invalid request does not throw an unhandled async error.
        final uncaught = <Object>[];
        await runZonedGuarded(() async {
          final rs = await Socket.connect(InternetAddress.loopbackIPv4, srv.port);
          rs.add(ascii.encode(
            'POST $path HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: ${1024 * 1024 + 5}\r\nConnection: close\r\n\r\n',
          ));
          await rs.flush();
          rs.destroy();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }, (e, _) => uncaught.add(e));
        expect(uncaught, isEmpty);
      } finally {
        await sub.cancel();
        await srv.close();
      }
    });
  });

  group('RconLiveLog CS2 HTTP integration', () {
    test('detects CS2 by gameId, appId 730, or explicit useHttpLog and sends logaddress_add_http / logaddress_del_http', () async {
      expect(RconLiveLog.shouldUseHttpLog(gameId: 'cs2'), isTrue);
      expect(RconLiveLog.shouldUseHttpLog(gameId: 'counterstrike2'), isTrue);
      expect(RconLiveLog.shouldUseHttpLog(appId: 730), isTrue);
      expect(RconLiveLog.shouldUseHttpLog(gameId: 'cstrike', appId: 10), isFalse);
      expect(RconLiveLog.shouldUseHttpLog(gameId: 'cstrike', useHttpLog: true), isTrue);

      final sentCmds = <String>[];
      final rconSrv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      rconSrv.listen((sock) {
        final buf = <int>[];
        // no await in here: a packet that comes during a flush could not be answered ("StreamSink is bound to a stream")
        sock.listen((chunk) {
          buf.addAll(chunk);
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
              sock.add(RconClient.sourcePacket(id, 2, ''));
            } else if (type == 2) {
              sentCmds.add(body);
              sock.add(RconClient.sourcePacket(id, 0, 'ok\n'));
            } else if (type == 0) {
              sock.add(RconClient.sourcePacket(id, 0, ''));
            }
          }
        }, onError: (Object _) {});
      });

      final httpSrv = await RconHttpLogServer.bind(
        advertiseHost: '127.0.0.1',
        bindAddress: InternetAddress.loopbackIPv4,
        serverId: 'srv1',
      );
      final clock = SystemClock();
      final client = RconClient(IoNetwork(clock), clock, '127.0.0.1', rconSrv.port, 'pw', const RconSet(protocol: 'HL2', utf8: true));
      final live = RconLiveLog.http(client, httpSrv);
      final gotLines = <String>[];
      final streamLines = <String>[];
      live.onLine = gotLines.add;
      final streamSub = live.lineStream.listen(streamLines.add);

      try {
        await live.start(serverIp: '127.0.0.1');
        final expectedUrl = httpSrv.urlFor();
        expect(sentCmds, ['logaddress_add_http "$expectedUrl"', 'log on']);

        const body = 'L 11/24/2026 - 20:10:00: Started map "de_anubis" (CRC "1")\n'
            'L 11/24/2026 - 20:10:05: "A<1><[U:1:1]><CT>" killed "B<2><[U:1:2]><TERRORIST>" with "ak47" (headshot)\n'
            'L 11/24/2026 - 20:10:06: "A<1><[U:1:1]><CT>" say "nice round"\n';
        final resp = await _sendRawHttp(
          httpSrv.port,
          'POST /log/${httpSrv.token}/${httpSrv.serverId} HTTP/1.1\r\n'
          'Host: 127.0.0.1\r\n'
          'Content-Length: ${body.length}\r\n'
          'Connection: close\r\n\r\n$body',
        );
        expect(resp, startsWith('HTTP/1.1 200 OK'));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(gotLines.length, 3);
        expect(streamLines.length, 3);
        expect(live.matches.current?.map, 'de_anubis');
        expect(live.matches.current?.players.first.headshots, 1);
        expect(parseRconChatLine(gotLines.last)?.text, 'nice round');

        await streamSub.cancel();
        await live.stop();
        expect(sentCmds.last, 'logaddress_del_http "$expectedUrl"');
      } finally {
        client.close();
        await rconSrv.close();
      }
    });
  });
}
