/// Tests for GoldSrc RCON echo endmarker, >200 ms pauses, >64 packets, 0xFEFFFFFF split reassembly, and TCP->UDP fallback.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const List<int> _ff = [0xFF, 0xFF, 0xFF, 0xFF];

RconSet _hlSet() => const RconSet(
      protocol: 'HL',
      banIp: true,
      banId: true,
      banSave: true,
      permBanTime: '0',
      commands: {'listplayers': 'status', 'listmaps': 'maps *'},
    );

RconSet _hl2Set() => const RconSet(
      protocol: 'HL2',
      utf8: true,
      commands: {'listplayers': 'status'},
    );

/// Builds a GoldSrc UDP split packet (`0xFEFFFFFF` + int32 id + 4-bit index/total + payload).
Uint8List _hlSplitPacket(int splitId, int index, int total, List<int> payload) {
  final out = Uint8List(9 + payload.length);
  out[0] = 0xFE;
  out[1] = 0xFF;
  out[2] = 0xFF;
  out[3] = 0xFF;
  ByteData.sublistView(out, 4, 8).setInt32(0, splitId, Endian.little);
  out[8] = ((index & 0x0F) << 4) | (total & 0x0F);
  out.setRange(9, out.length, payload);
  return out;
}

void main() {
  group('GoldSrc echo endmarker and >200 ms pause', () {
    test('collects full output across a 450 ms pause and strips the echo marker cleanly', () async {
      final srv = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final receivedCmds = <String>[];
      srv.listen((ev) async {
        if (ev != RawSocketEvent.read) return;
        final d = srv.receive();
        if (d == null) return;
        final text = latin1.decode(d.data.sublist(4)).trim();
        if (text == 'challenge rcon') {
          srv.send([..._ff, ...latin1.encode('challenge rcon 777\n')], d.address, d.port);
          return;
        }
        final m = RegExp(r'^rcon 777 "pw" (.+)$').firstMatch(text);
        if (m == null) return;
        final cmd = m.group(1)!;
        receivedCmds.add(cmd);
        if (cmd == 'maps *') {
          srv.send([..._ff, 0x6C, ...latin1.encode('de_dust2.bsp\n'), 0], d.address, d.port);
          await Future<void>.delayed(const Duration(milliseconds: 450));
          srv.send([..._ff, 0x6C, ...latin1.encode('de_inferno.bsp\n'), 0], d.address, d.port);
        } else if (cmd.startsWith('echo ')) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          srv.send([..._ff, 0x6C, ...latin1.encode('${cmd.substring(5)}\n'), 0], d.address, d.port);
        }
      });
      try {
        final clock = SystemClock();
        final cl = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'pw', _hlSet(), hlEchoSentinel: true);
        final out = await cl.exec('maps *');
        expect(out, 'de_dust2.bsp\nde_inferno.bsp\n');
        expect(out.contains('rehlsw-end-'), isFalse);
        expect(receivedCmds.length, 2);
        expect(receivedCmds[1], startsWith('echo rehlsw-end-'));
      } finally {
        srv.close();
      }
    });

    test('skips echo endmarker for protected commands (quit, exit, _restart, changelevel, map)', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = net.udpServer('127.0.0.1', 27015)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 12\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon ')], [
          [..._ff, 0x6C, ...latin1.encode('ok\n'), 0],
        ]);

      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', _hlSet(), hlEchoSentinel: true);
      for (final cmd in ['quit', 'exit', '_restart', 'changelevel de_dust2', 'map de_nuke']) {
        await clock.run(() => cl.exec(cmd));
      }
      final rconSent = [
        for (final p in srv.got)
          if (latin1.decode(p.sublist(4)).startsWith('rcon ')) latin1.decode(p.sublist(4)),
      ];
      expect(rconSent.any((s) => s.contains('echo rehlsw-end-')), isFalse);
      expect(rconSent.length, 5);
    });
  });

  group('GoldSrc >64 packets and 0xFEFFFFFF split reassembly', () {
    test('receives 100 GoldSrc packets without truncating at 64', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27015)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 55\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 55 "pw" maps *')], [
          for (var i = 0; i < 100; i++) [..._ff, 0x6C, ...latin1.encode('map_$i.bsp\n'), 0],
        ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', _hlSet());
      final out = await clock.run(() => cl.exec('maps *'));
      final lines = out.trim().split('\n');
      expect(lines.length, 100);
      expect(lines.first, 'map_0.bsp');
      expect(lines.last, 'map_99.bsp');
    });

    test('reassembles out-of-order GoldSrc 0xFEFFFFFF split packets and ignores malformed split headers', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final fullPayload = Uint8List.fromList([
        ..._ff,
        0x6C,
        ...latin1.encode('hostname: Split GoldSrc\n'),
        ...latin1.encode('# 1 "Alice" 2 STEAM_0:0:42 0 01:00 10 0 127.0.0.1:27005\n'),
        0,
      ]);
      final cut1 = fullPayload.length ~/ 3;
      final cut2 = (fullPayload.length * 2) ~/ 3;
      final frag0 = _hlSplitPacket(0x11223344, 0, 3, fullPayload.sublist(0, cut1));
      final frag1 = _hlSplitPacket(0x11223344, 1, 3, fullPayload.sublist(cut1, cut2));
      final frag2 = _hlSplitPacket(0x11223344, 2, 3, fullPayload.sublist(cut2));
      final badTotalZero = _hlSplitPacket(0x55555555, 0, 0, [1, 2, 3]);
      final badIndexOob = _hlSplitPacket(0x66666666, 5, 2, [1, 2, 3]);

      net.udpServer('127.0.0.1', 27015)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 88\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 88 "pw" status')], [
          badTotalZero,
          badIndexOob,
          frag2,
          frag0,
          frag1,
        ]);

      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', _hlSet());
      final out = await clock.run(cl.connect);
      expect(out, contains('hostname: Split GoldSrc'));
      expect(out, contains('Alice'));
    });
  });

  group('HL2 TCP to GoldSrc UDP fallback', () {
    test('falls back cleanly to GoldSrc UDP when HL2 TCP connection is refused', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // No TCP server on 127.0.0.1:27015, only a GoldSrc UDP server.
      net.udpServer('127.0.0.1', 27015)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 321\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 321 "pw" status')], [
          [..._ff, 0x6C, ...latin1.encode('hostname: GoldSrc Fallback\n'), 0],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 321 "pw" version')], [
          [..._ff, 0x6C, ...latin1.encode('Exe version 1.1.2.7/Stdio (cstrike)\n'), 0],
        ]);

      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', _hl2Set(), goldsrcFallback: true);
      final out = await clock.run(cl.connect);
      expect(out, 'hostname: GoldSrc Fallback\n');
      expect(cl.fellBackToGoldSrc, isTrue);
      expect(cl.protocol, 'HL');
      // Subsequent commands stay on GoldSrc UDP without retrying TCP.
      expect(await clock.run(cl.version), '1.1.2.7/Stdio (cstrike)');
      cl.close();
      expect(cl.fellBackToGoldSrc, isFalse);
    });

    test('fallback reports Wrong Rcon password on bad UDP password and TCP refused when server is unreachable', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27016)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 321\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 321 "bad" status')], [
          [..._ff, 0x6C, ...latin1.encode('Bad rcon_password.\n'), 0],
        ]);

      final bad = RconClient(net, clock, '127.0.0.1', 27016, 'bad', _hl2Set(), goldsrcFallback: true);
      await expectLater(
        clock.run(bad.connect),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'Wrong Rcon password.')),
      );
      expect(bad.fellBackToGoldSrc, isFalse);

      final offline = RconClient(net, clock, '127.0.0.1', 27017, 'pw', _hl2Set(), goldsrcFallback: true);
      await expectLater(
        clock.run(offline.connect),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'The server does not accept a rcon connection on this port.')),
      );
    });
  });

  group('GoldSrc status parser, auth false-trigger, timeout, and close guards', () {
    test('parseRconPlayers extracts true GoldSrc userid and parses two-digit #10..#12 rows', () {
      const status = '''
hostname:  LAN 32-Slot
version :  48/1.1.2.7/Stdio 8684 secure
map     :  de_dust2 at: 0 x, 0 y, 0 z
players :  12 active (32 max)

#      name userid uniqueid frag time ping loss adr
# 1 "Alpha" 101 STEAM_0:0:1001 5 10:00 20 0 10.0.0.1:27005
# 2 "Bravo" 102 STEAM_0:0:1002 3 09:00 22 0 10.0.0.2:27005
# 9 "India" 109 STEAM_0:0:1009 1 02:00 35 0 10.0.0.9:27005
#10 "Juliet" 110 STEAM_0:0:1010 4 01:30 40 0 10.0.0.10:27005
#11 "Kilo" 111 BOT 0 01:00 0 0
#12 "Lima" 112 STEAM_0:1:1012 8 00:45 18 0 10.0.0.12:27005
12 users
''';
      final ps = parseRconPlayers(status);
      expect(ps.length, 6);
      expect(ps[0].slot, '101');
      expect(ps[0].name, 'Alpha');
      expect(ps[3].slot, '110');
      expect(ps[3].name, 'Juliet');
      expect(ps[3].id, 'STEAM_0:0:1010');
      expect(ps[3].address, '10.0.0.10:27005');
      expect(ps[4].slot, '111');
      expect(ps[4].name, 'Kilo');
      expect(ps[4].id, 'BOT');
      expect(ps[4].address, '');
      expect(ps[5].slot, '112');
      expect(ps[5].name, 'Lima');
    });

    test('player named "wrong pass" or "Bad rcon" never triggers Wrong Rcon password on HL or HL2', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27020)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 555\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 555 "pw" status')], [
          [
            ..._ff,
            0x6C,
            ...latin1.encode(
              'hostname: Public\n'
              '# 1 "wrong pass" 7 STEAM_0:0:1 0 01:00 20 0 192.0.2.1:27005\n'
              '# 2 "bad rcon password" 8 STEAM_0:0:2 0 01:00 25 0 192.0.2.2:27005\n',
            ),
            0,
          ],
        ]);
      final hl = RconClient(net, clock, '127.0.0.1', 27020, 'pw', _hlSet());
      final hlOut = await clock.run(hl.connect);
      expect(hlOut, contains('wrong pass'));

      net.tcpServer(
        '127.0.0.1',
        27021,
        FakeTcpServer(answer: (pk) {
          final bd = ByteData.sublistView(pk);
          final id = bd.getInt32(4, Endian.little);
          final type = bd.getInt32(8, Endian.little);
          if (type == 3) return RconClient.sourcePacket(id, 2, '');
          if (type == 2) {
            return RconClient.sourcePacket(id, 0, '# 2 "wrong password" [U:1:99] 05:12 40 0 active 80000 192.0.2.3:27005\n');
          }
          return RconClient.sourcePacket(id, 0, '');
        }),
      );
      final hl2 = RconClient(net, clock, '127.0.0.1', 27021, 'pw', _hl2Set());
      final hl2Out = await clock.run(hl2.connect);
      expect(hl2Out, contains('wrong password'));

      // After close(), exec() fails immediately instead of opening a new TCP connection.
      hl2.close();
      await expectLater(
        clock.run(() => hl2.exec('status')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)),
      );
    });

    test('GoldSrc cached-challenge hard timeout throws RconError instead of returning empty success', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final probeRng = Random(42);
      final expectedMarker = 'rehlsw-end-${[for (var i = 0; i < 16; i++) probeRng.nextInt(16).toRadixString(16)].join()}';
      net.udpServer('127.0.0.1', 27022)
        ..on([..._ff, ...latin1.encode('challenge rcon\n')], [
          [..._ff, ...latin1.encode('challenge rcon 999\n')],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 999 "pw" status')], [
          [..._ff, 0x6C, ...latin1.encode('hostname: Alive\n'), 0],
        ])
        ..onPrefix([..._ff, ...latin1.encode('rcon 999 "pw" echo $expectedMarker')], [
          [..._ff, 0x6C, ...latin1.encode('$expectedMarker\n'), 0],
        ]);

      final cl = RconClient(net, clock, '127.0.0.1', 27022, 'pw', _hlSet(), hlEchoSentinel: true, random: Random(42));
      expect(await clock.run(() => cl.exec('status')), 'hostname: Alive\n');

      // Server stops answering subsequent commands (kick + echo sentinel get 0 packets).
      await expectLater(
        clock.run(() => cl.exec('kick #5')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', contains('No answer from the server'))),
      );
    });
  });
}
