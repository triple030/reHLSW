/// Tests for RCON protocol fixes and additions (QW, BattlEye, Frostbite BF3, PunkBuster UCON wiring, Source live log, parsers).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show b, ff, setOf;

class _FakeLogSock implements LogSocket {
  final List<(Uint8List, Endpoint)> q = [];
  bool closed = false;
  @override
  String get address => '192.168.1.10';
  @override
  int get port => 40000;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(Duration.zero);
    return q.isEmpty ? null : q.removeAt(0);
  }

  @override
  void close() => closed = true;
}

class _FakeUconSock implements UconSocket {
  _FakeUconSock(this.clock, this.onSend) : q = ItemQueue<(Uint8List, Endpoint)>(clock);
  final FakeClock clock;
  final void Function(Uint8List b, _FakeUconSock s) onSend;
  final ItemQueue<(Uint8List, Endpoint)> q;
  @override
  String get address => '192.168.1.10';
  @override
  int get port => 40000;
  void reply(Uint8List b, String from, {int port = 15567}) => unawaited(clock.delay(1).then((_) => q.add((b, Endpoint(from, port)))));
  @override
  Future<void> send(List<int> b, Endpoint to) async => onSend(Uint8List.fromList(b), this);
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => q.take(timeoutMs);
  @override
  void close() => q.closed = true;
}

void main() {
  group('rconSetFor catalog mappings (12 R1)', () {
    test('CS2, CS1.6, Sven Co-op, Source mods, Arma 3, QuakeWorld, Q2, non-Source opt-outs', () {
      final cat = shippedCatalog();
      expect(rconSetFor(cat, cat.byKey('counterstrike2'))?.$2, 'HL2');
      expect(rconSetFor(cat, cat.byKey('counterstrike16'))?.$2, 'HL');
      expect(rconSetFor(cat, cat.byKey('svencoop'))?.$2, 'HL');
      expect(rconSetFor(cat, cat.byKey('halflife_xash3d'))?.$2, 'HL');
      expect(rconSetFor(cat, cat.byKey('ageofchivalry'))?.$2, 'HL2');
      expect(rconSetFor(cat, cat.byKey('dystopia'))?.$2, 'HL2');
      expect(rconSetFor(cat, cat.byKey('nmrih'))?.$2, 'HL2');
      expect(rconSetFor(cat, cat.byKey('quakeworld'))?.$2, 'QW');
      expect(rconSetFor(cat, cat.byKey('quake2'))?.$2, 'Q2');
      expect(rconSetFor(cat, cat.byKey('arma3'))?.$2, 'BE');
      expect(rconSetFor(cat, cat.byKey('arma2'))?.$2, 'BE');
      expect(rconSetFor(cat, cat.byKey('projectzomboid'))?.$1.extraPort, isTrue);
      expect(rconSetFor(cat, cat.byKey('openarena'))?.$2, 'Q3');
      expect(rconSetFor(cat, cat.byKey('xonotic'))?.$2, 'Q3');
      // Non-Source Steam games must NOT falsely get HL2
      expect(rconSetFor(cat, cat.byKey('quakelive')), isNull);
      expect(rconSetFor(cat, cat.byKey('killingfloor2')), isNull);
      expect(rconSetFor(cat, cat.byKey('risingstorm2')), isNull);
      expect(rconSetFor(cat, cat.byKey('natselection2')), isNull);
      expect(rconSetFor(cat, cat.byKey('automobilista2')), isNull);
      expect(rconSetFor(cat, cat.byKey('moh_airborne')), isNull);
      // 7 Days to Die uses Telnet on 8081, not binary Source RCON; Valheim, Unturned, Barotrauma, Space Engineers do not use Source RCON
      expect(rconSetFor(cat, cat.byKey('7daystodie')), isNull);
      expect(rconGameDefaultPorts.containsKey('7daystodie'), isFalse);
      expect(rconSetFor(cat, cat.byKey('valheim')), isNull);
      expect(rconSetFor(cat, cat.byKey('unturned')), isNull);
      expect(rconSetFor(cat, cat.byKey('barotrauma')), isNull);
      expect(rconSetFor(cat, cat.byKey('spaceengineers')), isNull);
      expect(rconGameDefaultPorts.containsKey('spaceengineers'), isFalse);
      // Arbitrary non-Source valve:appid= game must NOT inherit HL2 fallback
      expect(
        rconSetFor(cat, const GameDef(key: 'custom_non_source', name: 'Custom Non-Source', onlineSource: 'valve:appid=999999')),
        isNull,
      );
      // Genuine Source valve:appid= games remain explicitly mapped to HL2
      for (final k in const ['blackmesa', 'dod_source', 'fistfulfrags', 'halflife2dm', 'insurgency', 'nmrih', 'zombiepanic']) {
        expect(rconSetFor(cat, cat.byKey(k))?.$2, 'HL2', reason: k);
      }
    });

    test('non-Source Source-wire RCON games use SOURCE_RCON_CONSOLE without HL2 commands', () {
      final cat = shippedCatalog();
      const consoleGames = <String, int>{
        'minecraft': 25575,
        'ark_evolved': 27020,
        'projectzomboid': 27015,
        'postscriptum': 21114,
        'mordhau': 27015,
        'vrising': 25575,
      };
      for (final e in consoleGames.entries) {
        final d = cat.byKey(e.key) ?? GameDef(key: e.key, name: e.key);
        final pair = rconSetFor(cat, d);
        expect(pair, isNotNull, reason: e.key);
        expect(pair!.$2, 'SOURCE_RCON_CONSOLE', reason: e.key);
        expect(pair.$1.protocol, 'HL2', reason: e.key);
        expect(pair.$1.extraPort, isTrue, reason: e.key);
        expect(pair.$1.knowsStatus, isFalse, reason: e.key);
        expect(pair.$1.cmd('listplayers'), isEmpty, reason: e.key);
        expect(pair.$1.cmd('listmaps'), isEmpty, reason: e.key);
        expect(pair.$1.cmd('changemap'), isEmpty, reason: e.key);
        expect(pair.$1.cmd('kick'), isEmpty, reason: e.key);
        expect(rconDefaultPortFor(e.key, pair.$1), e.value, reason: e.key);
      }
      expect(notSupportedPanel('UNKNOWN'), contains('TrackMania (GBX)'));
    });
  });

  group('QuakeWorld RCON (12 R2)', () {
    test('sends rcon packet and parses 0x6E reply, handles wrong password', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27500).onPrefix([...ff, ...b('rcon pw ')], [
        [...ff, 0x6E, ...b('hostname: QW LAN\n')]
      ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27500, 'pw', setOf('QW', cmd: {'listplayers': 'status'}));
      expect(await clock.run(cl.connect), 'hostname: QW LAN\n');

      net.udpServer('127.0.0.1', 27501).onPrefix([...ff, ...b('rcon bad ')], [
        [...ff, 0x6E, ...b('Bad rcon_password.\n')]
      ]);
      final bad = RconClient(net, clock, '127.0.0.1', 27501, 'bad', setOf('QW'));
      await expectLater(clock.run(() => bad.exec('status')), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Wrong Rcon password.')));
    });
  });

  group('Frostbite BF3 RCON (12 R2)', () {
    test('hashed MD5 login, commands, and wrong password', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      const saltHex = '00112233445566778899AABBCCDDEEFF';
      final saltBytes = [for (var i = 0; i < saltHex.length; i += 2) int.parse(saltHex.substring(i, i + 2), radix: 16)];
      final expectedHash = hexOf(md5([...saltBytes, ...utf8.encode('secret')])).toUpperCase();
      net.tcpServer(
          '127.0.0.1',
          47200,
          FakeTcpServer(answer: (pk) {
            final bd = ByteData.sublistView(pk);
            final seq = bd.getUint32(0, Endian.little) & 0x3FFFFFFF;
            final count = bd.getUint32(8, Endian.little);
            final words = <String>[];
            var off = 12;
            for (var i = 0; i < count; i++) {
              final len = bd.getUint32(off, Endian.little);
              off += 4;
              words.add(utf8.decode(pk.sublist(off, off + len)));
              off += len + 1;
            }
            if (words.length == 1 && words[0] == 'login.hashed') return RconClient.frostbitePacket(seq, ['OK', saltHex], response: true);
            if (words.length == 2 && words[0] == 'login.hashed') {
              return RconClient.frostbitePacket(seq, [words[1] == expectedHash ? 'OK' : 'InvalidPasswordHash'], response: true);
            }
            if (words.isNotEmpty && words[0] == 'serverInfo') return RconClient.frostbitePacket(seq, ['OK', 'BF3 Server', '10', '64'], response: true);
            return RconClient.frostbitePacket(seq, ['OK'], response: true);
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 47200, 'secret', setOf('BF3', cmd: {'listplayers': 'serverInfo'}));
      expect(await clock.run(cl.connect), 'BF3 Server\n10\n64\n');
      cl.close();

      final bad = RconClient(net, clock, '127.0.0.1', 47200, 'wrong', setOf('BF3'));
      await expectLater(clock.run(bad.connect), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Wrong Rcon password.')));
    });
  });

  group('BattlEye RCON (12 R2)', () {
    test('login, single & multi-packet command, server message ack, bad password', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('127.0.0.1', 2306);
      s.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('secret')]), [
        RconClient.battleyePacket([0xFF, 0x00, 0x01]),
      ]);
      s.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('wrong')]), [
        RconClient.battleyePacket([0xFF, 0x00, 0x00]),
      ]);
      s.on(RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('players')]), [
        RconClient.battleyePacket([0xFF, 0x02, 7, ...utf8.encode('Player joined')]),
        RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 2, 0, ...utf8.encode('Players on server:\n')]),
        RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 2, 1, ...utf8.encode('0 10.0.0.2:2304 42 abcdef0123456789abcdef0123456789(OK) Alice\n')]),
      ]);
      final cl = RconClient(net, clock, '127.0.0.1', 2306, 'secret', setOf('BE', cmd: {'listplayers': 'players'}));
      final out = await clock.run(cl.connect);
      expect(out, contains('Alice'));
      // Verify server message seq 7 was acknowledged
      final ack = RconClient.battleyePacket([0xFF, 0x02, 7]);
      expect(s.got.any((p) => p.length == ack.length && List.generate(p.length, (i) => p[i] == ack[i]).every((x) => x)), isTrue);
      cl.close();

      final bad = RconClient(net, clock, '127.0.0.1', 2306, 'wrong', setOf('BE'));
      await expectLater(clock.run(bad.connect), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Wrong Rcon password.')));
    });
  });

  group('PunkBuster UCON wired into RconClient (12 R14c)', () {
    test('connects and runs command through RconClient', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final ks = pbKeystream(latin1.encode('testpw'));
      final sock = _FakeUconSock(clock, (pkt, s) {
        final cid = ByteData.sublistView(pkt, 8, 12).getUint32(0, Endian.little);
        final sid = pkt.sublist(12, 16);
        final out = BytesBuilder()
          ..add((ByteData(4)..setUint32(0, cid, Endian.little)).buffer.asUint8List())
          ..add([0xAA, 0xBB, 0xCC, 0xDD]);
        if (sid.every((x) => x == 0)) {
          out.add(pbCrypt([0], ks));
        } else {
          out.add(pbCrypt([...latin1.encode('PBSV: OK'), 0], ks));
        }
        s.reply(out.takeBytes(), '127.0.0.1');
      });
      final cl = RconClient(
        net,
        clock,
        '127.0.0.1',
        15567,
        'testpw',
        setOf('PBUCON', cmd: {'listplayers': 'pb_sv_ver'}),
        user: 'admin',
        openUcon: (_) async => sock,
      );
      expect(await clock.run(cl.connect), 'PBSV: OK\n');
      cl.close();
    });

    test('PbUcon drops packets from the server host arriving on the wrong UDP source port', () async {
      final clock = FakeClock();
      final ks = pbKeystream(latin1.encode('testpw'));
      Uint8List makeReply(int cid, List<int> sid, List<int> payload) => (BytesBuilder()
            ..add((ByteData(4)..setUint32(0, cid, Endian.little)).buffer.asUint8List())
            ..add(sid)
            ..add(pbCrypt(payload, ks)))
          .takeBytes();

      final sock = _FakeUconSock(clock, (pkt, s) {
        final cid = ByteData.sublistView(pkt, 8, 12).getUint32(0, Endian.little);
        final sid = pkt.sublist(12, 16);
        if (sid.every((x) => x == 0)) {
          // Spoofed wrong-port handshake packet claiming wrong password must be ignored.
          s.reply(makeReply(cid, [0x11, 0x22, 0x33, 0x44], [1]), '127.0.0.1', port: 15568);
          // Genuine handshake from expected server port succeeds.
          s.reply(makeReply(cid, [0xAA, 0xBB, 0xCC, 0xDD], [0]), '127.0.0.1', port: 15567);
        } else {
          // Spoofed wrong-port command reply must be ignored.
          s.reply(makeReply(cid, sid, [...latin1.encode('SPOOFED'), 0]), '127.0.0.1', port: 15568);
          s.reply(makeReply(cid, sid, [...latin1.encode('PBSV: REAL'), 0]), '127.0.0.1', port: 15567);
        }
      });

      final pb = PbUcon(sock, clock, const Endpoint('127.0.0.1', 15567), 'admin', 'testpw');
      final out = await clock.run(() => pb.exec('pb_sv_ver'));
      expect(out, 'PBSV: REAL');
      pb.close();
    });
  });

  group('Source TCP RCON non-Valve & Doom 3 8-byte offset & Live Log', () {
    test('Source RCON returns cleanly when server does not echo empty sentinel (Minecraft/Palworld)', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
          '127.0.0.1',
          25575,
          FakeTcpServer(answer: (pk) {
            final bd = ByteData.sublistView(pk);
            final id = bd.getInt32(4, Endian.little), type = bd.getInt32(8, Endian.little);
            if (type == 3) return RconClient.sourcePacket(id, 2, '');
            if (type == 2) return RconClient.sourcePacket(id, 0, 'There are 2 of a max of 20 players online');
            return null; // ignores empty sentinel
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 25575, 'pw', setOf('HL2', utf8: true), gameKey: 'minecraft');
      expect(await clock.run(() => cl.exec('list')), 'There are 2 of a max of 20 players online\n');
      cl.close();
    });

    test('Minecraft RCON does not coalesce empty end-marker packet with command write (MC-87863)', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final writes = <List<int>>[];
      net.tcpServer(
          '127.0.0.1',
          25576,
          FakeTcpServer(answer: (pk) {
            writes.add(pk);
            // Parse frames inside single TCP write: MC-87863 disconnects if two frames arrive in one write.
            final bd = ByteData.sublistView(pk);
            final firstLen = bd.getInt32(0, Endian.little);
            if (4 + firstLen != pk.length) return const <int>[]; // simulated Minecraft disconnect on coalesced write
            final id = bd.getInt32(4, Endian.little), type = bd.getInt32(8, Endian.little);
            if (type == 3) return RconClient.sourcePacket(id, 2, '');
            if (type == 2) return RconClient.sourcePacket(id, 0, 'Saved the game');
            return null;
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 25576, 'pw', setOf('HL2', utf8: true), gameKey: 'minecraft');
      expect(await clock.run(() => cl.exec('save-all')), 'Saved the game\n');
      expect(writes.length, greaterThanOrEqualTo(2));
      cl.close();
    });

    test('Doom 3 8-byte print header does not chop first 4 chars', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27666).onPrefix([0xFF, 0xFF], [
        [0xFF, 0xFF, ...b('print'), 0, ...utf8.encode('map: d3dm1'), 0]
      ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27666, 'pw', setOf('D3'));
      expect(await clock.run(() => cl.exec('status')), 'map: d3dm1\n');
    });

    test('Source live log uses colon IP:PORT and supports NAT advertiseAddress', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final cmds = <String>[];
      net.tcpServer(
          '192.0.2.9',
          27015,
          FakeTcpServer(answer: (pk) {
            final bd = ByteData.sublistView(pk);
            final size = bd.getInt32(0, Endian.little);
            final id = bd.getInt32(4, Endian.little), type = bd.getInt32(8, Endian.little);
            if (type == 3) return RconClient.sourcePacket(id, 2, '');
            if (type == 2) {
              cmds.add(utf8.decode(pk.sublist(12, 4 + size - 2)));
              return RconClient.sourcePacket(id, 0, 'ok\n');
            }
            return RconClient.sourcePacket(id, 0, '');
          }));
      final cl = RconClient(net, clock, '192.0.2.9', 27015, 'pw', setOf('HL2', utf8: true));
      final log = RconLiveLog(cl, _FakeLogSock(), advertiseAddress: '203.0.113.5:27500');
      await clock.run(() => log.start(serverIp: '192.0.2.9'));
      await clock.run(log.stop);
      expect(cmds, ['logaddress_add 203.0.113.5:27500', 'log on', 'logaddress_del 203.0.113.5:27500']);
    });
  });

  group('RCON parsers (players, maps, bans, match stats)', () {
    test('CoD4 9-column GUID, BF2, BattlEye, Source bots, Doom 3, Q2, QW players', () {
      const sample = '''
# 5 "BotJoe" BOT active
  0 10 35 1234567890abcdef1234567890abcdef ^1Alice^7 0 192.168.1.5:28960 1234 25000
Id: 2 - Bob is remote ip: 192.168.1.6:16567
hash: deadbeefdeadbeefdeadbeefdeadbeef
0 10.0.0.2:2304 42 abcdef0123456789abcdef0123456789(OK) Charlie
1 5 25 192.168.1.8:27666 Dana
3 12 40 q2player 0 192.168.1.9:27901 999
''';
      final ps = parseRconPlayers(sample);
      expect(ps.map((p) => '${p.slot}:${p.name}:${p.id}').toList(), [
        '5:BotJoe:BOT',
        '0:Alice:1234567890abcdef1234567890abcdef',
        '2:Bob:deadbeefdeadbeefdeadbeefdeadbeef',
        '0:Charlie:abcdef0123456789abcdef0123456789',
        '1:Dana:',
        '3:q2player:',
      ]);
    });

    test('mapFiles supports BF1942, BF2, CoD4 sv_maprotation, ETQW entities', () {
      expect(parseRconMapFiles("Map:0 'wake' Mod:bf1942 GPM:cq").map((x) => x.$2), ['wake']);
      expect(parseRconMapFiles('0: "strike_at_karkand" gpm_cq 32').map((x) => x.$2), ['strike_at_karkand']);
      expect(parseRconMapFiles('"sv_maprotation" is: "gametype dm map mp_crash map mp_backlot"').map((x) => x.$2), ['mp_backlot', 'mp_crash']);
      expect(parseRconMapFiles('area22.entities').map((x) => x.$2), ['area22']);
    });

    test('32-hex CD-key/GUID bans and MatchesFormat non-HL state + flash-assist', () {
      final bans = parseRconBans('deadbeefdeadbeefdeadbeefdeadbeef Perm', 'ID');
      expect(bans.single.value, 'deadbeefdeadbeefdeadbeefdeadbeef');
      expect(rconBannableId('deadbeefdeadbeefdeadbeefdeadbeef'), isTrue);
      expect(MatchesFormat.state('BF2', true, false), contains('no live stats'));
      expect(MatchesFormat.state('BE', true, false), contains('no live stats'));
      final m = MatchLog()
        ..feed('L 11/24/2026 - 20:00:00: Started map "de_mirage" (CRC "1")')
        ..feed('L 11/24/2026 - 20:00:05: "A<1><STEAM_0:0:1><CT>" flash-assisted killing "B<2><STEAM_0:0:2><TERRORIST>"')
        ..feed('L 11/24/2026 - 20:00:06: "A<1><STEAM_0:0:1><CT>" killed "B<2><STEAM_0:0:2><TERRORIST>" with "custom rifle"');
      expect(m.current!.players.first.assists, 1);
      expect(m.current!.players.first.kills, 1);
    });
  });
}
