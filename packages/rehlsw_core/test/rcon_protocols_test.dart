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

    test('console-only Source-wire games stay on SOURCE_RCON_CONSOLE while MINECRAFT, ARK, ZOMBOID use structured sets', () {
      final cat = shippedCatalog();
      const consoleGames = <String, int>{
        'postscriptum': 21114,
        'mordhau': 27015,
        'vrising': 25575,
        'squad': 21114,
        'sandstorm': 27015,
        'conanexiles': 25575,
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

      final mc = rconSetFor(cat, cat.byKey('minecraft'))!;
      expect(mc.$2, 'MINECRAFT');
      expect(mc.$1.protocol, 'HL2');
      expect(mc.$1.knowsStatus, isFalse);
      expect(mc.$1.banTime, isFalse);
      expect(mc.$1.banId, isTrue);
      expect(mc.$1.banIp, isTrue);
      expect(mc.$1.banTarget, 'minecraft_name');
      expect(mc.$1.cmd('listplayers'), 'list');
      expect(mc.$1.cmd('saveworld'), 'save-all');
      expect(rconDefaultPortFor('minecraft', mc.$1), 25575);

      for (final arkKey in const ['ark', 'ark_evolved']) {
        final ark = rconSetFor(cat, cat.byKey(arkKey) ?? GameDef(key: arkKey, name: arkKey))!;
        expect(ark.$2, 'ARK', reason: arkKey);
        expect(ark.$1.protocol, 'HL2');
        expect(ark.$1.knowsStatus, isFalse);
        expect(ark.$1.banTime, isFalse);
        expect(ark.$1.banId, isTrue);
        expect(ark.$1.banIp, isFalse);
        expect(ark.$1.cmd('listplayers'), 'ListPlayers');
        expect(ark.$1.cmd('kick'), 'KickPlayer <PLAYERSLOT>');
        expect(ark.$1.cmd('saveworld'), 'SaveWorld');
        expect(rconDefaultPortFor(arkKey, ark.$1), 27020);
      }

      final pz = rconSetFor(cat, cat.byKey('projectzomboid'))!;
      expect(pz.$2, 'ZOMBOID');
      expect(pz.$1.protocol, 'HL2');
      expect(pz.$1.knowsStatus, isFalse);
      expect(pz.$1.banTime, isFalse);
      expect(pz.$1.banId, isTrue);
      expect(pz.$1.banIp, isFalse);
      expect(pz.$1.banTarget, 'zomboid_name');
      expect(pz.$1.cmd('kickreason'), 'kickuser "<PLAYERNAME>" -r "<REASON>"');
      expect(pz.$1.cmd('saveworld'), 'save');
      expect(rconDefaultPortFor('projectzomboid', pz.$1), 27015);

      final rust = rconSetFor(cat, cat.byKey('rust'))!;
      expect(rust.$1.cmd('saveworld'), 'server.save');

      final gbx = rconSetFor(cat, cat.byKey('trackmania_nf'))!;
      expect(gbx.$1.banTarget, 'gbx_login');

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

    test('BattlEye bans parse GUID+IP with removeKey index 0, unban never retries on timeout, unquoted kick reason, default addBan reason', () async {
      const sample = '''
GUID Bans:
[#] [GUID] [Minutes left] [Reason]
----------------------------------------
0  abcdef0123456789abcdef0123456789 perm Aimbot
1  11111111111111111111111111111111 30 Teamkill

IP Bans:
[#] [IP Address] [Minutes left] [Reason]
----------------------------------------
2  203.0.113.55 perm Griefing
''';
      final bans = parseRconBans(sample, 'ID', protocol: 'BE');
      expect(bans.length, 3);
      expect(bans[0].kind, 'ID');
      expect(bans[0].value, 'abcdef0123456789abcdef0123456789');
      expect(bans[0].removeKey, '0');
      expect(bans[0].unbanTarget, '0');
      expect(bans[0].toJson()['removeKey'], '0');
      expect(const RconBan('ID', 'STEAM_0:1:1', '').toJson().containsKey('removeKey'), isFalse);
      expect(bans[2].kind, 'IP');
      expect(bans[2].value, '203.0.113.55');
      expect(bans[2].removeKey, '2');

      // Duplicate indices are rejected as ambiguous (including 0 vs 00); text without section headers yields empty.
      expect(parseRconBans('0 abcdef0123456789abcdef0123456789 perm X', 'ID', protocol: 'BE'), isEmpty);
      const dupSample = 'GUID Bans:\n0 abcdef0123456789abcdef0123456789 perm A\n00 11111111111111111111111111111111 perm B\n';
      expect(parseRconBans(dupSample, 'ID', protocol: 'BE'), isEmpty);

      final cat = shippedCatalog();
      final beSet = rconSetFor(cat, cat.byKey('arma3'))!.$1;
      // Missing removeKey refuses to fall back to GUID/IP.
      expect(planRconUnban(beSet, const RconBan('ID', 'abcdef0123456789abcdef0123456789', 'perm')), isNull);
      final unbanPlan = planRconUnban(beSet, bans[0])!;
      expect(unbanPlan.wireCommands, ['removeBan 0']);
      expect(unbanPlan.allowRetry, isFalse);

      // Kick reason is unquoted for BE; addBan gets default reason when omitted.
      final p = const RconPlayer('0', 'Alice', 'abcdef0123456789abcdef0123456789', '40', '203.0.113.10:2304');
      expect(planRconKick(beSet, p, reason: 'Teamkill')!.wireCommands, ['kick 0 Teamkill']);
      expect(planRconBan(beSet, p, 30)!. $1.wireCommands, ['addBan abcdef0123456789abcdef0123456789 30 Banned via reHLSW']);
      expect(planRconManualBan(beSet, '203.0.113.55', 0, byIp: true)!.wireCommands, ['addBan 203.0.113.55 0 Banned via reHLSW']);

      // UDP timeout on removeBan must send EXACTLY ONCE (no retransmit).
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = net.udpServer('127.0.0.1', 2309);
      srv.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('secret')]), [
        RconClient.battleyePacket([0xFF, 0x00, 0x01]),
      ]);
      // Intentionally do NOT answer `removeBan 0`.
      final cl = RconClient(net, clock, '127.0.0.1', 2309, 'secret', beSet);
      await expectLater(
        clock.run(() => cl.unban(bans[0])),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'No answer from the server.')),
      );
      final removePkts = srv.got.where((pkt) => utf8.decode(pkt.sublist(6), allowMalformed: true).contains('removeBan 0')).length;
      expect(removePkts, 1);
      cl.close();
    });

    test('CoD/CoD2/CoD4/Q3 use clientkick with numeric slots and guarded kickname fallback', () {
      final cat = shippedCatalog();
      for (final key in const ['callofduty', 'callofduty2', 'callofduty4', 'quake3']) {
        final pair = rconSetFor(cat, cat.byKey(key))!;
        final s = pair.$1;
        expect(s.cmd('kick'), 'clientkick <PLAYERSLOT>', reason: key);
        // Slot 0 works.
        expect(planRconKick(s, const RconPlayer('0', 'Alice', '', '20', '203.0.113.1:28960'))!.wireCommands, ['clientkick 0']);
        // Malformed non-numeric slot is refused (never falls back to name).
        expect(planRconKick(s, const RconPlayer('abc', 'Alice', '', '20', '203.0.113.1:28960')), isNull);
        // Empty slot falls back to set-specific kickname (onlykick on CoD2/CoD4, kick on CoD/Q3).
        final expectedFallback = (pair.$2 == 'CoD2' || pair.$2 == 'CoD4') ? 'onlykick "Alice"' : 'kick "Alice"';
        expect(planRconKick(s, const RconPlayer('', 'Alice', '', '20', '203.0.113.1:28960'))!.wireCommands, [expectedFallback]);
        // Reserved mass-kick names are refused even when slot is empty.
        for (final bad in const ['all', 'ALL', 'allbots', 'allplayers']) {
          expect(planRconKick(s, RconPlayer('', bad, '', '20', '203.0.113.1:28960')), isNull, reason: '$key/$bad');
        }
      }
    });

    test('CS2 _cs2Line detects group-2 BOT and scopes userid banid strictly to counterstrike2 human slots < 65535', () {
      const cs2Out = '''
  id     time ping loss      state   rate adr name
   0    01:23   35    0     active 786432 203.0.113.40:27005 'Alice'
   1      BOT    0    0     active      0 127.0.0.1:27005 'BotWithAddr'
   2      BOT    0    0     active      0 'BotNoAddr'
65535   00:00    0    0 challenging      0 0.0.0.0:0 'Ghost'
''';
      final ps = parseRconPlayers(cs2Out);
      expect(ps.length, 3);
      expect(ps[0].name, 'Alice');
      expect(ps[0].id, '');
      expect(ps[1].name, 'BotWithAddr');
      expect(ps[1].id, 'BOT');
      expect(ps[2].name, 'BotNoAddr');
      expect(ps[2].id, 'BOT');

      final cat = shippedCatalog();
      final hl2 = rconSetFor(cat, cat.byKey('counterstrike2'))!.$1;
      // CS2 human without SteamID can be banned by userid (with writeid).
      final cs2Plan = planRconBan(hl2, ps[0], 30, kick: true, gameKey: 'counterstrike2');
      expect(cs2Plan, isNotNull);
      expect(cs2Plan!.$2, isTrue);
      expect(cs2Plan.$1.wireCommands, ['banid 30 0 kick', 'writeid']);
      // CS2 bot with address cannot be banned by ID.
      expect(planRconBan(hl2, ps[1], 30, forceIp: false, gameKey: 'counterstrike2'), isNull);
      // Ghost slot 65535 rejected.
      expect(planRconBan(hl2, const RconPlayer('65535', 'Ghost', '', '0', ''), 0, forceIp: false, gameKey: 'counterstrike2'), isNull);
      // Non-CS2 HL2 game does NOT allow empty-ID userid ban.
      expect(planRconBan(hl2, ps[0], 30, forceIp: false, gameKey: 'cs_source'), isNull);
    });

    test('MINECRAFT, ARK, ZOMBOID isolated parsers, ARK no quoted kick reason, and RconCompleter setKey isolation', () {
      // Minecraft players (modern + legacy 1.12 next-line + rejects selector @a)
      final mcPlayers = parseRconPlayers('There are 2 of a max of 20 players online: Steve, Alex, @a', setKey: 'MINECRAFT');
      expect(mcPlayers.map((p) => '${p.slot}:${p.name}:${p.id}'), ['Steve:Steve:Steve', 'Alex:Alex:Alex']);
      final mcLegacy = parseRconPlayers('There are 1/20 players online:\nNotch', setKey: 'MINECRAFT');
      expect(mcLegacy.map((p) => p.name), ['Notch']);
      // Not parsed on generic sets.
      expect(parseRconPlayers('There are 2 of a max of 20 players online: Steve, Alex'), isEmpty);

      // Minecraft bans
      final mcIdBans = parseRconBans('There are 1 bans:\nGriefer was banned by Server: TNT', 'ID', setKey: 'MINECRAFT');
      expect(mcIdBans.single.value, 'Griefer');
      expect(mcIdBans.single.info, 'Server: TNT');
      final mcIpBans = parseRconBans('IP 203.0.113.99 was banned by Admin: Spam', 'IP', setKey: 'MINECRAFT');
      expect(mcIpBans.single.value, '203.0.113.99');

      // ARK players (including a player literally named "No Players Connected")
      expect(parseRconPlayers('No Players Connected\n', setKey: 'ARK'), isEmpty);
      final arkPlayers = parseRconPlayers('0. Survivor One, 76561198012345678\n1. No Players Connected, 76561198087654321\n', setKey: 'ARK');
      expect(arkPlayers.map((p) => '${p.slot}:${p.name}:${p.id}'), [
        '76561198012345678:Survivor One:76561198012345678',
        '76561198087654321:No Players Connected:76561198087654321',
      ]);

      // Zomboid players
      final pzPlayers = parseRconPlayers('Players connected (2):\n-SurvivorA\n-SurvivorB\n', setKey: 'ZOMBOID');
      expect(pzPlayers.map((p) => p.name), ['SurvivorA', 'SurvivorB']);

      // ARK kick never appends a broken quoted reason.
      final cat = shippedCatalog();
      final arkSet = rconSetFor(cat, cat.byKey('ark_evolved'))!.$1;
      expect(planRconKick(arkSet, arkPlayers.first, reason: 'AFK')!.wireCommands, ['KickPlayer 76561198012345678']);

      // RconCompleter uses set-specific commands and does not leak HL2 cvars to MINECRAFT/ARK/ZOMBOID/SOURCE_RCON_CONSOLE.
      expect(RconCompleter(protocol: 'HL2', setKey: 'MINECRAFT').complete('sav').candidates, ['save-all', 'save-off', 'save-on']);
      expect(RconCompleter(protocol: 'HL2', setKey: 'ARK').complete('Save').candidates, ['SaveWorld']);
      expect(RconCompleter(protocol: 'HL2', setKey: 'ZOMBOID').complete('kick').candidates, ['kickuser']);
      expect(RconCompleter(protocol: 'HL2', setKey: 'SOURCE_RCON_CONSOLE').complete('mp_').candidates, isEmpty);
    });

    test('RconCommandPlan builds verified quick actions and server password plans across games', () {
      final cat = shippedCatalog();
      final hl = rconSetFor(cat, cat.byKey('counterstrike16'))!.$1;
      final cs2 = rconSetFor(cat, cat.byKey('counterstrike2'))!.$1;
      final tf2 = rconSetFor(cat, cat.byKey('teamfortress2'))!.$1;
      final cod4 = rconSetFor(cat, cat.byKey('callofduty4'))!.$1;
      final bf3 = rconSetFor(cat, cat.byKey('battlefield3'))!.$1;
      final d3 = rconSetFor(cat, cat.byKey('doom3'))!.$1;
      final gbx = rconSetFor(cat, cat.byKey('trackmania_nf'))!.$1;
      final mc = rconSetFor(cat, cat.byKey('minecraft'))!.$1;
      final rust = rconSetFor(cat, cat.byKey('rust'))!.$1;

      expect(planRconQuickAction(hl, RconQuickAction.restartRound, gameKey: 'counterstrike16')!.wireCommands, ['sv_restart 1']);
      expect(planRconQuickAction(cs2, RconQuickAction.restartRound, gameKey: 'counterstrike2')!.wireCommands, ['mp_restartgame 1']);
      expect(planRconQuickAction(bf3, RconQuickAction.restartRound, gameKey: 'battlefield3')!.wireCommands, ['mapList.restartRound']);
      expect(planRconQuickAction(cs2, RconQuickAction.restartMap, gameKey: 'counterstrike2', currentMap: 'de_mirage')!.wireCommands, ['changelevel de_mirage']);
      expect(planRconQuickAction(cs2, RconQuickAction.restartMap, gameKey: 'counterstrike2', currentMap: '<empty>'), isNull);
      expect(planRconQuickAction(cod4, RconQuickAction.restartMap, gameKey: 'callofduty4', setKey: 'CoD4')!.wireCommands, ['map_restart']);
      expect(planRconQuickAction(gbx, RconQuickAction.restartMap, gameKey: 'trackmania_nf', setKey: 'GBX')!.wireCommands, ['restart']);
      expect(planRconQuickAction(cod4, RconQuickAction.friendlyFireOn, gameKey: 'callofduty4', setKey: 'CoD4')!.wireCommands, ['scr_team_fftype 1']);
      final cod1 = rconSetFor(cat, cat.byKey('callofduty'))!;
      final codUo = rconSetFor(cat, cat.byKey('callofduty_uo'))!;
      final cod2 = rconSetFor(cat, cat.byKey('callofduty2'))!;
      expect(rconFriendlyFireRuleKey(cod1.$1, gameKey: 'callofduty', setKey: cod1.$2), 'scr_friendlyfire');
      expect(rconFriendlyFireRuleKey(codUo.$1, gameKey: 'callofduty_uo', setKey: codUo.$2), 'scr_friendlyfire');
      expect(rconFriendlyFireRuleKey(cod2.$1, gameKey: 'callofduty2', setKey: cod2.$2), 'scr_friendlyfire');
      expect(planRconQuickAction(cod1.$1, RconQuickAction.friendlyFireOn, gameKey: 'callofduty', setKey: cod1.$2)!.wireCommands, ['scr_friendlyfire 1']);
      expect(planRconQuickAction(cod2.$1, RconQuickAction.friendlyFireOff, gameKey: 'callofduty2', setKey: cod2.$2)!.wireCommands, ['scr_friendlyfire 0']);
      expect(planRconQuickAction(bf3, RconQuickAction.friendlyFireOff, gameKey: 'battlefield3')!.wireCommands, ['vars.friendlyFire false']);
      expect(planRconQuickAction(cs2, RconQuickAction.kickAllBots, gameKey: 'counterstrike2')!.wireCommands, ['bot_kick']);
      expect(planRconQuickAction(tf2, RconQuickAction.kickAllBots, gameKey: 'teamfortress2')!.wireCommands, ['tf_bot_kick all']);
      expect(planRconQuickAction(mc, RconQuickAction.saveWorld)!.wireCommands, ['save-all']);
      expect(planRconQuickAction(rust, RconQuickAction.saveWorld)!.wireCommands, ['server.save']);

      // Server password plan masks preview and preserves multi-command D3 templates.
      final pwPlan = planRconServerPassword(d3, 'match123')!;
      expect(pwPlan.sensitive, isTrue);
      expect(pwPlan.wireCommands, ['g_password  "match123"', 'si_usepass 1']);
      expect(pwPlan.displayPreview, 'g_password  "****"; si_usepass 1');
      final clearPlan = planRconServerPassword(d3, null)!;
      expect(clearPlan.wireCommands, ['g_password  ""', 'si_usepass 0']);

      // CoD fast_restart, CS2/CS:GO mp_warmup_end, BFBC2 admin.restartRound, and MoHAA restart / g_teamdamage.
      final bc2 = rconSetFor(cat, cat.byKey('battlefield_bc2'))!;
      expect(bc2.$2, 'BFBC2');
      expect(bc2.$1.defaultPort, 48888);
      expect(bc2.$1.cmd('test'), 'serverInfo');
      expect(bc2.$1.cmd('changemap'), r'mapList.nextLevelIndex <ARG>\nadmin.runNextRound');
      expect(bc2.$1.cmd('rconpassword:get'), 'vars.adminPassword');
      expect(planRconQuickAction(bc2.$1, RconQuickAction.restartRound, gameKey: 'battlefield_bc2', setKey: 'BFBC2')!.wireCommands, ['admin.restartRound']);
      expect(planRconQuickAction(cod4, RconQuickAction.restartRound, gameKey: 'callofduty4', setKey: 'CoD4')!.wireCommands, ['fast_restart']);
      expect(planRconQuickAction(cs2, RconQuickAction.endWarmup, gameKey: 'counterstrike2')!.wireCommands, ['mp_warmup_end']);
      expect(planRconQuickAction(hl, RconQuickAction.endWarmup, gameKey: 'counterstrike16'), isNull);
      final mohaa = rconSetFor(cat, cat.byKey('moh_allied'))!.$1;
      expect(planRconQuickAction(mohaa, RconQuickAction.restartMap, gameKey: 'moh_allied')!.wireCommands, ['restart']);
      expect(planRconQuickAction(mohaa, RconQuickAction.friendlyFireOn, gameKey: 'moh_allied')!.wireCommands, ['g_teamdamage 1']);
      expect(planRconServerPassword(gbx, 'tm123')!.wireCommands, ['SetServerPassword "tm123"']);
      expect(planRconServerPassword(gbx, null)!.wireCommands, ['SetServerPassword ""']);
    });

    test('CS:S and CS2 stock map separation, ARK EOS IDs, HLL/Frostbite ban reasons, Minecraft auto-kick, and Q2/GBX completion', () {
      // RCON-1: explicit game key aliases separate CS:S from CS 1.6 and CS2 from CS:GO.
      expect(hasStockMapsForKey('cs_source'), isTrue);
      expect(hasStockMapsForKey('counterstrike_go'), isTrue);
      expect(stockMapsForGame('cs_source'), contains('de_port'));
      expect(stockMapsForGame('cs_source'), isNot(contains('as_oilrig')));
      expect(stockMapsForGame('counterstrike2'), contains('ar_pool_day'));
      expect(stockMapsForGame('counterstrike2'), isNot(contains('de_cache')));
      expect(stockMapsForGame('counterstrike_go', appId: 4465480), contains('de_cache'));

      // RCON-6: ARK accepts 32-hex Epic/EOS IDs alongside SteamID64.
      final arkMixed = parseRconPlayers(
        '0. SteamPlayer, 76561198012345678\n1. EpicPlayer, 0002a1b2c3d4e5f60123456789abcdef\n',
        setKey: 'ARK',
      );
      expect(arkMixed.map((p) => '${p.name}:${p.id}'), [
        'SteamPlayer:76561198012345678',
        'EpicPlayer:0002a1b2c3d4e5f60123456789abcdef',
      ]);

      final cat = shippedCatalog();
      // RCON-7: Minecraft auto-kick suppresses redundant separate kick command.
      final mc = rconSetFor(cat, cat.byKey('minecraft'))!.$1;
      expect(planRconBan(mc, const RconPlayer('Steve', 'Steve', 'Steve', '', ''), 0, kick: true)!.$1.wireCommands, ['ban Steve']);

      // RCON-8: HLL and Frostbite forward optional ban reason; Frostbite omits empty reason.
      final hll = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      expect(
        planRconBan(hll, const RconPlayer('76561198000000001', 'Hans', '76561198000000001', '', ''), 0, reason: 'TK')!.$1.wireCommands,
        ['permaban 76561198000000001 TK'],
      );
      final bf3 = rconSetFor(cat, cat.byKey('battlefield3'))!.$1;
      const guid = 'EA_0123456789ABCDEF0123456789ABCDEF';
      expect(
        planRconBan(bf3, const RconPlayer('', 'Alpha', guid, '30', ''), 60, reason: 'Team killing')!.$1.wireCommands,
        ['banList.add guid "$guid" seconds 3600 "Team killing"', 'banList.save'],
      );
      expect(
        planRconBan(bf3, const RconPlayer('', 'Alpha', guid, '30', ''), 0)!.$1.wireCommands,
        ['banList.add guid "$guid" perm', 'banList.save'],
      );

      // RCON-9: Q2 does not suggest Q3-only commands; GBX has built-in commands; map arg commands include #mission/spawnserver/si_map/changemap.
      final q2Comp = RconCompleter(protocol: 'Q3', setKey: 'Q2');
      expect(q2Comp.complete('sv ').candidates, ['sv addip', 'sv listip', 'sv removeip']);
      expect(q2Comp.complete('clientkick').candidates, isEmpty);
      final gbxComp = RconCompleter(protocol: 'GBX', setKey: 'GBX', maps: ['A01-Race']);
      expect(gbxComp.complete('change').candidates, ['changemap']);
      expect(gbxComp.complete('changemap A0').candidates, ['changemap A01-Race']);
      expect(RconCompleter(protocol: 'BE', maps: ['altis_life']).complete('#mission alt').candidates, ['#mission altis_life']);
      expect(RconCompleter(protocol: 'D3', maps: ['valley']).complete('spawnserver val').candidates, ['spawnserver valley']);
      expect(RconCompleter(protocol: 'D3', maps: ['q4dm1']).complete('si_map q4').candidates, ['si_map q4dm1']);

      // RCON-2: GBX map parser preserves FileName and disambiguates duplicate display names.
      final gbxMaps = parseRconMapFiles(
        jsonEncode([
          {'file': r'Challenges\A01.Challenge.Gbx', 'name': 'A01-Race'},
          {'file': r'Challenges\new\A01_alt.Challenge.Gbx', 'name': 'A01-Race'},
        ]),
        protocol: 'GBX',
      );
      expect(gbxMaps, [
        (r'Challenges\A01.Challenge.Gbx', r'A01-Race (Challenges\A01.Challenge.Gbx)'),
        (r'Challenges\new\A01_alt.Challenge.Gbx', r'A01-Race (Challenges\new\A01_alt.Challenge.Gbx)'),
      ]);
    });

    test('GBX changeLevel selects track by FileName and aborts NextChallenge on failure', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final called = <String>[];
      var chooseOk = true;
      Uint8List gbxFrame(int handle, String xml) {
        final body = utf8.encode(xml);
        final out = Uint8List(8 + body.length);
        ByteData.sublistView(out)
          ..setUint32(0, body.length, Endian.little)
          ..setUint32(4, handle, Endian.little);
        out.setRange(8, out.length, body);
        return out;
      }
      final greet = BytesBuilder()
        ..add((Uint8List(4)..buffer.asByteData().setUint32(0, trackmaniaHandshake.length, Endian.little)))
        ..add(ascii.encode(trackmaniaHandshake));
      net.tcpServer(
        '127.0.0.1',
        5000,
        FakeTcpServer(
          greeting: greet.takeBytes(),
          answer: (pk) {
            final handle = ByteData.sublistView(pk, 4, 8).getUint32(0, Endian.little);
            final xml = utf8.decode(pk.sublist(8));
            final m = RegExp(r'<methodName>([^<]+)</methodName>').firstMatch(xml)?.group(1) ?? '';
            called.add(m);
            if (m == 'Authenticate') {
              return gbxFrame(handle, '<?xml version="1.0"?><methodResponse><params><param><value><boolean>1</boolean></value></param></params></methodResponse>');
            }
            if (m == 'ChooseNextChallenge') {
              expect(xml, contains(r'Challenges\new track.Challenge.Gbx'));
              return gbxFrame(
                handle,
                '<?xml version="1.0"?><methodResponse><params><param><value><boolean>${chooseOk ? 1 : 0}</boolean></value></param></params></methodResponse>',
              );
            }
            if (m == 'NextChallenge') {
              return gbxFrame(handle, '<?xml version="1.0"?><methodResponse><params><param><value><boolean>1</boolean></value></param></params></methodResponse>');
            }
            return gbxFrame(handle, '<?xml version="1.0"?><methodResponse><params><param><value><string>OK</string></value></param></params></methodResponse>');
          },
        ),
      );
      final gbxSet = rconSetFor(shippedCatalog(), shippedCatalog().byKey('trackmania_nf'))!.$1;
      final cl = RconClient(net, clock, '127.0.0.1', 5000, 'pw', gbxSet);
      await clock.run(() => cl.changeLevel(r'Challenges\new track.Challenge.Gbx'));
      expect(called, ['Authenticate', 'ChooseNextChallenge', 'NextChallenge']);

      called.clear();
      chooseOk = false;
      await expectLater(
        clock.run(() => cl.changeLevel(r'Challenges\new track.Challenge.Gbx')),
        throwsA(isA<RconError>()),
      );
      expect(called, ['ChooseNextChallenge']);

      // Logical XML-RPC fault/false keeps the TCP session open (no re-Authenticate on next command).
      called.clear();
      chooseOk = true;
      await clock.run(() => cl.changeLevel(r'Challenges\new track.Challenge.Gbx'));
      expect(called, ['ChooseNextChallenge', 'NextChallenge']);

      // Closed GBX client refuses changeLevel through exec() without reconnecting.
      cl.close();
      called.clear();
      await expectLater(
        clock.run(() => cl.changeLevel(r'Challenges\new track.Challenge.Gbx')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)),
      );
      expect(called, isEmpty);
    });

    test('GBX admin mutations reject XML-RPC faults and false replies while keeping healthy session open', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var authCount = 0;
      final greet = BytesBuilder()
        ..add((Uint8List(4)..buffer.asByteData().setUint32(0, trackmaniaHandshake.length, Endian.little)))
        ..add(ascii.encode(trackmaniaHandshake));
      net.tcpServer(
        '127.0.0.1',
        5001,
        FakeTcpServer(
          greeting: greet.takeBytes(),
          answer: (pk) {
            final handle = ByteData.sublistView(pk, 4, 8).getUint32(0, Endian.little);
            final xml = utf8.decode(pk.sublist(8));
            final m = RegExp(r'<methodName>([^<]+)</methodName>').firstMatch(xml)?.group(1) ?? '';
            if (m == 'Authenticate') {
              authCount++;
              return gbxFramePacket(handle, gbxEncodeResponse(true));
            }
            if (m == 'Kick') return gbxFramePacket(handle, gbxEncodeResponse(false));
            if (m == 'Ban') return gbxFramePacket(handle, gbxEncodeFault(-1000, 'Login unknown'));
            if (m == 'UnBan') return gbxFramePacket(handle, gbxEncodeResponse(false));
            if (m == 'SetServerPassword') return gbxFramePacket(handle, gbxEncodeResponse(false));
            return gbxFramePacket(handle, gbxEncodeResponse(true));
          },
        ),
      );
      final gbxSet = rconSetFor(shippedCatalog(), shippedCatalog().byKey('trackmania_nf'))!.$1;
      final cl = RconClient(net, clock, '127.0.0.1', 5001, 'pw', gbxSet);
      const p = RconPlayer('racer1', 'Racer', 'racer1', '', '');

      await expectLater(clock.run(() => cl.kick(p)), throwsA(isA<RconError>()));
      await expectLater(clock.run(() => cl.ban(p, 0)), throwsA(isA<RconError>().having((e) => e.message, 'm', contains('Login unknown'))));
      await expectLater(clock.run(() => cl.unban(const RconBan('ID', 'racer1', ''))), throwsA(isA<RconError>()));
      final pwPlan = planRconServerPassword(gbxSet, 'newpass')!;
      await expectLater(clock.run(() => cl.execPlan(pwPlan)), throwsA(isA<RconError>()));
      expect(authCount, 1, reason: 'logical GBX rejections must keep TCP connection open');
      cl.close();
    });

    test('RconClient.copyWith preserves openUcon and updates gameKey/setKey', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var uconOpened = false;
      final uconSet = setOf('PBUCON', cmd: {'listplayers': 'pb_sv_plist'});
      final orig = RconClient(
        net,
        clock,
        '127.0.0.1',
        27960,
        'pw',
        uconSet,
        user: 'admin',
        openUcon: (_) async {
          uconOpened = true;
          return null;
        },
      );
      final copy = orig.copyWith(gameKey: 'battlefield_bc2', setKey: 'BFBC2');
      expect(copy.gameKey, 'battlefield_bc2');
      expect(copy.setKey, 'BFBC2');
      expect(copy.port, 27960);
      await expectLater(clock.run(copy.connect), throwsA(isA<RconError>()));
      expect(uconOpened, isTrue);
    });
  });
}
