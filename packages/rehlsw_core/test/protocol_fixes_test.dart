/// Unit tests for Query, Masters, LAN/VPN, and Fake-Filter protocol fixes.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/gs1.dart';
import 'package:rehlsw_core/src/query/gs3.dart';
import 'package:rehlsw_core/src/query/mc.dart';
import 'package:rehlsw_core/src/query/mcpe.dart';
import 'package:rehlsw_core/src/query/openttd.dart';
import 'package:rehlsw_core/src/query/savage.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

class _FakeLanNet implements LanSearchNet {
  _FakeLanNet(this.net, this.nets);
  final FakeNetwork net;
  final List<(String, String)> nets;
  @override
  List<(String, String)> networks() => nets;
  @override
  Future<bool> ping(String ip, int timeoutMs) async => ip == '100.64.1.5';
  @override
  Future<BulkUdp?> broadcastUdp() => net.bulkUdp();
}

void main() {
  group('LAN and VPN discovery fixes (09 N49-N54)', () {
    test('lanAdapterSkipped allows VPN adapters when includeVpn is true, still skips VM/Docker', () {
      expect(lanAdapterSkipped('Tailscale'), isTrue);
      expect(lanAdapterSkipped('Tailscale', includeVpn: true), isFalse);
      expect(lanAdapterSkipped('ZeroTier One', includeVpn: true), isFalse);
      expect(lanAdapterSkipped('Radmin VPN', includeVpn: true), isFalse);
      expect(lanAdapterSkipped('Hamachi', includeVpn: true), isFalse);
      expect(lanAdapterSkipped('vEthernet (WSL)', includeVpn: true), isTrue);
      expect(lanAdapterSkipped('DockerNAT', includeVpn: true), isTrue);
    });

    test('lanReachableV4 accepts RFC 1918, Tailscale 100.64/10, Hamachi 25/8, Radmin 26/8, link-local, loopback', () {
      expect(lanReachableV4('192.168.1.5'), '192.168.1.5');
      expect(lanReachableV4('100.100.5.10'), '100.100.5.10');
      expect(lanReachableV4('25.12.34.56'), '25.12.34.56');
      expect(lanReachableV4('26.44.55.66'), '26.44.55.66');
      expect(lanReachableV4('169.254.1.2'), '169.254.1.2');
      expect(lanReachableV4('127.0.0.1'), '127.0.0.1');
      expect(lanReachableV4('8.8.8.8'), isNull);
      expect(lanReachableV4('100.100.5.10', includeVpn: false), isNull);
    });

    test('2nd LAN search clears previous LanRows and returns live answers again', () async {
      final cat = shippedCatalog();
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final q3 = cat.byKey('quake3')!;
      net.udpServer('100.64.1.5', 27960).onPrefix([0xFF, 0xFF, 0xFF, 0xFF], [
        [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('statusResponse\n\\sv_hostname\\Tailscale Q3\\mapname\\q3dm17\\protocol\\68\\sv_maxclients\\16\n')]
      ]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final lan = LanSearch(env, _FakeLanNet(net, [('100.64.1.2', '255.255.255.0')]), listenMs: 200);
      lan.known.rememberServers([('q3', '100.64.1.5', 27960)]);
      // Manually register known host via 255.255.255.255 broadcast reply on 100.64.1.5
      net.udpServer('255.255.255.255', 27960).onPrefix([0xFF, 0xFF, 0xFF, 0xFF], []);
      final first = await clock.run(() => lan.search([q3]));
      final second = await clock.run(() => lan.search([q3]));
      // Both runs must find the Tailscale server (neither dropped by VPN filter nor skipped by stale LanRows)
      expect(first.length, 1);
      expect(second.length, 1);
      expect(second.single.name, 'Tailscale Q3');
    });

    test('OpenTTD provides UDP LAN probe and parses UDP find response', () {
      final cat = shippedCatalog();
      final ottd = cat.byKey('openttd')!;
      final fam = OpenTtdFamily();
      expect(fam.probes(ottd), isNotEmpty);
      // Build a minimal v1 UDP find reply (type 1)
      final b = BytesBuilder()
        ..add([0, 0, 1, 1]) // len placeholder, type 1 (UDP find reply), info version 1
        ..add(utf8.encode('LAN Trains'))
        ..addByte(0)
        ..add(utf8.encode('14.0'))
        ..addByte(0)
        ..addByte(0) // language
        ..addByte(0) // password
        ..addByte(16) // max clients
        ..addByte(3) // on
        ..addByte(0) // spec
        ..add([0, 0, 0, 0]) // start date
        ..add(utf8.encode('Map'))
        ..addByte(0)
        ..add([0, 1, 0, 1]) // 256x256
        ..addByte(0) // landscape
        ..addByte(1); // dedicated
      final pkt = b.takeBytes();
      pkt[0] = pkt.length & 0xFF;
      pkt[1] = (pkt.length >> 8) & 0xFF;
      final rec = fam.parse(ottd, pkt, const Endpoint('192.168.1.9', 3979), 5);
      expect(rec, isNotNull);
      expect(rec!.name, 'LAN Trains');
      expect(rec.players, 3);
    });
  });

  group('Query protocol fixes (GS3 challenge, GS1 ports/kills, MC arrays, MCPE MCEE, Savage players)', () {
    test('GS3 challengeFor responds to 0x09 challenge and accepts password true', () {
      final fam = Gamespy3Family();
      final chReply = Uint8List.fromList([0x09, 1, 2, 3, 4, ...ascii.encode('123456'), 0]);
      final follow = fam.challengeFor(chReply);
      expect(follow, isNotNull);
      expect(follow!.sublist(0, 3), [0xFE, 0xFD, 0x00]);
      final cat = shippedCatalog();
      final bf2 = cat.byKey('battlefield2')!;
      final pkt = Uint8List.fromList([0, 1, 2, 3, 4, ...ascii.encode('hostname\x00Locked\x00mapname\x00karkand\x00numplayers\x002\x00maxplayers\x0032\x00password\x00true\x00\x00')]);
      final r = fam.parse(bf2, pkt, const Endpoint('1.2.3.4', 29900), 20);
      expect(r?.password, isTrue);
    });

    test('GS1 queryPort for BF1942, Halo, Vietcong', () {
      final cat = shippedCatalog();
      final fam = Gamespy1Family();
      expect(fam.queryPort(cat.byKey('battlefield1942')!, 14567), 23000);
      expect(fam.queryPort(cat.byKey('halo')!, 2302), 2302);
      expect(fam.queryPort(cat.byKey('vietcong')!, 5425), 15425);
      expect(fam.queryPort(cat.byKey('ut99')!, 7777), 7778);
    });

    test('Minecraft mcFlatten handles List descriptions and translate fallback', () {
      expect(mcFlatten(['Hello ', {'text': 'World'}, {'translate': '!'}]), 'Hello World!');
    });

    test('Minecraft Bedrock accepts MCEE and advertised IPv4 port', () {
      final msg = utf8.encode('MCEE;Edu Server;671;1.21.0;4;30;123;World;Survival;1;19135;19136');
      final pkt = Uint8List(35 + msg.length);
      pkt[0] = 0x1C;
      pkt[33] = (msg.length >> 8) & 0xFF;
      pkt[34] = msg.length & 0xFF;
      pkt.setRange(35, pkt.length, msg);
      final rec = parseBedrock(const GameDef(key: 'minecraft_be', name: 'Minecraft Bedrock', family: 'mcpe'), pkt, const Endpoint('1.2.3.4', 19132), 15);
      expect(rec, isNotNull);
      expect(rec!.port, 19132);
      expect(rec.name, 'Edu Server');
    });

    test('Savage parses players list', () {
      final cat = shippedCatalog();
      final sav = cat.byKey('savage')!;
      final b = BytesBuilder()
        ..add(savageAnswerHead)
        ..add([1, 2, 3, 4])
        ..addByte(0xFF)
        ..add(ascii.encode('name'))
        ..addByte(0xFE)
        ..add(ascii.encode('Savage Server'))
        ..addByte(0xFF)
        ..add(ascii.encode('cnum'))
        ..addByte(0xFE)
        ..add(ascii.encode('2'))
        ..addByte(0xFF)
        ..add(ascii.encode('cmax'))
        ..addByte(0xFE)
        ..add(ascii.encode('32'))
        ..addByte(0xFF)
        ..add(ascii.encode('players'))
        ..addByte(0xFE)
        ..add(ascii.encode('Alice,^900Bob'))
        ..addByte(0);
      final ans = buildSavage(sav, [b.takeBytes()], const Endpoint('1.2.3.4', 11235), 25);
      expect(ans?.players.map((p) => p.name).toList(), ['Alice', 'Bob']);
    });
  });
}
