/// Tests for `_rcon.yml` kick-by-userid and ban variants (HL/HL2), fixed log bind ports, and LAN vs internet log modes.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import '../golden/catalog_adapter.dart' show shippedCatalog;

class _MemStore implements ProtectedStore {
  final Map<String, String> m = {};
  @override
  String? read(String name) => m[name];
  @override
  bool write(String name, String value) {
    m[name] = value;
    return true;
  }

  @override
  void remove(String name) => m.remove(name);
}

class _StubLogSocket implements LogSocket {
  _StubLogSocket(this.address, this.port);
  @override
  final String address;
  @override
  final int port;
  bool closed = false;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return null;
  }

  @override
  void close() => closed = true;
}

void main() {
  group('_rcon.yml HL and HL2 kick-by-userid and ban variants', () {
    test('shipped catalog defines kick #<PLAYERSLOT> for HL and kickid <PLAYERSLOT> for HL2 plus kickreason/ban variants', () {
      final cat = shippedCatalog();
      final hl = rconSetFor(cat, cat.byKey('counterstrike16'))!.$1;
      final hl2 = rconSetFor(cat, cat.byKey('counterstrike2'))!.$1;

      expect(hl.cmd('kick'), 'kick #<PLAYERSLOT>');
      expect(hl.cmd('kickreason'), 'kick #<PLAYERSLOT> "<REASON>"');
      expect(hl.cmd('banid'), 'banid <BANTIME> <BAN>');
      expect(hl.cmd('banidkick'), 'banid <BANTIME> <BAN> kick');
      expect(hl.cmd('banip'), 'addip <BANTIME> <BAN>');
      expect(hl.cmd('banipkick'), r'addip <BANTIME> <BAN>\nkick #<PLAYERSLOT>');

      expect(hl2.cmd('kick'), 'kickid <PLAYERSLOT>');
      expect(hl2.cmd('kickreason'), 'kickid <PLAYERSLOT> "<REASON>"');
      expect(hl2.cmd('banid'), 'banid <BANTIME> <BAN>');
      expect(hl2.cmd('banidkick'), 'banid <BANTIME> <BAN> kick');
      expect(hl2.cmd('banip'), 'addip <BANTIME> <BAN>');
      expect(hl2.cmd('banipkick'), r'addip <BANTIME> <BAN>\nkickid <PLAYERSLOT>');
    });

    test('RconClient sends kick by userid (with/without reason) and ban ID/IP with/without kick on HL and HL2', () async {
      final cat = shippedCatalog();
      final hl = rconSetFor(cat, cat.byKey('counterstrike16'))!.$1;
      final hl2 = rconSetFor(cat, cat.byKey('counterstrike2'))!.$1;
      const player = RconPlayer('14', 'Evil "Name"; quit', 'STEAM_0:1:12345', '25', '203.0.113.9:27005');

      // HL commands
      final clockHl = FakeClock();
      final netHl = FakeNetwork(clockHl);
      final hlSrv = netHl.udpServer('127.0.0.1', 27015)
        ..on([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon\n')], [
          [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon 9\n')],
        ])
        ..onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('rcon ')], [
          [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...latin1.encode('ok\n'), 0],
        ]);
      final clHl = RconClient(netHl, clockHl, '127.0.0.1', 27015, 'pw', hl);
      await clockHl.run(() => clHl.kick(player));
      await clockHl.run(() => clHl.kick(player, reason: 'AFK; spam'));
      expect(clHl.banCommand(player, 30, kick: false), ('banid 30 STEAM_0:1:12345', true));
      expect(clHl.banCommand(player, 30, kick: true), ('banid 30 STEAM_0:1:12345 kick', true));
      expect(clHl.banCommand(player, 60, kick: false, forceIp: true), ('addip 60 203.0.113.9', false));
      expect(clHl.banCommand(player, 60, kick: true, forceIp: true), (r'addip 60 203.0.113.9\nkick #14', false));

      final sentHl = [
        for (final p in hlSrv.got)
          if (latin1.decode(p.sublist(4)).startsWith('rcon 9 "pw" '))
            latin1.decode(p.sublist(4 + 'rcon 9 "pw" '.length)).trim(),
      ];
      expect(sentHl, ['kick #14', 'kick #14 "AFK spam"']);

      // HL2 commands
      final clHl2 = RconClient(FakeNetwork(FakeClock()), FakeClock(), '127.0.0.1', 27015, 'pw', hl2);
      expect(clHl2.banCommand(player, 0, kick: false), ('banid 0 STEAM_0:1:12345', true));
      expect(clHl2.banCommand(player, 0, kick: true), ('banid 0 STEAM_0:1:12345 kick', true));
      expect(clHl2.banCommand(player, 15, kick: false, forceIp: true), ('addip 15 203.0.113.9', false));
      expect(clHl2.banCommand(player, 15, kick: true, forceIp: true), (r'addip 15 203.0.113.9\nkickid 14', false));
    });
  });

  group('Configurable log bind port and LAN vs internet mode', () {
    test('openLogSocket binds explicitly to a fixed user-selected port', () async {
      // Find a currently free ephemeral port first, release it, then bind openLogSocket explicitly to it.
      final probe = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final chosenPort = probe.port;
      probe.close();

      final sock = await openLogSocket('127.0.0.1', port: chosenPort);
      expect(sock, isNotNull);
      try {
        expect(sock!.port, chosenPort);
        expect(sock.address, '127.0.0.1');
      } finally {
        sock!.close();
      }
    });

    test('RconPasswords persists bindPort and logMode, and RconLiveLog validates internet mode', () async {
      final store = _MemStore();
      final prefs = RconPasswords(store);
      expect(prefs.logBindPort(), 0);
      expect(prefs.logMode(), RconLogAddressMode.lan);

      prefs.setLogBindPort(27099);
      prefs.setLogMode(RconLogAddressMode.internet);
      expect(prefs.logBindPort(), 27099);
      expect(prefs.logMode(), RconLogAddressMode.internet);

      prefs.setLogBindPort(0);
      expect(prefs.logBindPort(), 0);

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final cmds = <String>[];
      net.tcpServer(
        '192.0.2.10',
        27015,
        FakeTcpServer(answer: (pk) {
          final bd = ByteData.sublistView(pk);
          final sz = bd.getInt32(0, Endian.little);
          final id = bd.getInt32(4, Endian.little);
          final type = bd.getInt32(8, Endian.little);
          if (type == 3) return RconClient.sourcePacket(id, 2, '');
          if (type == 2) {
            cmds.add(utf8.decode(pk.sublist(12, 4 + sz - 2)));
            return RconClient.sourcePacket(id, 0, 'ok\n');
          }
          return RconClient.sourcePacket(id, 0, '');
        }),
      );
      final cl = RconClient(net, clock, '192.0.2.10', 27015, 'pw', const RconSet(protocol: 'HL2', utf8: true));

      // Internet mode without external IP is rejected cleanly.
      final badInternet = RconLiveLog(
        cl,
        _StubLogSocket('192.168.1.5', 27099),
        bindPort: 27099,
        addressMode: RconLogAddressMode.internet,
      );
      await expectLater(
        badInternet.start(serverIp: '192.0.2.10'),
        throwsA(isA<RconError>().having((e) => e.message, 'm', contains('external IP'))),
      );

      // Internet mode with external IP pairs with fixed bindPort 27099.
      final okInternet = RconLiveLog(
        cl,
        _StubLogSocket('192.168.1.5', 27099),
        bindPort: 27099,
        addressMode: RconLogAddressMode.internet,
        advertiseAddress: '198.51.100.42',
      );
      await clock.run(() => okInternet.start(serverIp: '192.0.2.10'));
      await clock.run(okInternet.stop);
      expect(cmds, ['logaddress_add 198.51.100.42:27099', 'log on', 'logaddress_del 198.51.100.42:27099']);
      cl.close();
    });
  });
}
