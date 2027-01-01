/// Unit tests for HLL RCON v2/v1, Rust WebRCON, SA-MP/open.mp, FiveM, Frostbite query, and EAC launcher joins.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

Uint8List _wsServerFrame(String text, {int opcode = 0x01}) {
  final data = utf8.encode(text);
  final out = BytesBuilder(copy: false)..addByte(0x80 | opcode);
  if (data.length < 126) {
    out.addByte(data.length);
  } else {
    out
      ..addByte(126)
      ..addByte((data.length >> 8) & 0xFF)
      ..addByte(data.length & 0xFF);
  }
  out.add(data);
  return out.takeBytes();
}

Uint8List _hllV2Resp(int reqId, List<int> key, Map<String, Object?> payload) {
  final raw = utf8.encode(jsonEncode(payload));
  final body = key.isEmpty ? Uint8List.fromList(raw) : RconClient.hllXor(raw, key);
  final out = Uint8List(12 + body.length);
  ByteData.sublistView(out, 0, 12)
    ..setUint32(0, RconClient.hllV2Magic, Endian.little)
    ..setUint32(4, reqId, Endian.little)
    ..setUint32(8, body.length, Endian.little);
  out.setRange(12, out.length, body);
  return out;
}

Uint8List _sampStr32(String s) {
  final b = utf8.encode(s);
  final out = Uint8List(4 + b.length);
  ByteData.sublistView(out, 0, 4).setUint32(0, b.length, Endian.little);
  out.setRange(4, out.length, b);
  return out;
}

Uint8List _sampStr8(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([b.length, ...b]);
}

FakeTcpServer _scriptedTcp(List<List<int>> replies, {List<int>? greeting}) {
  var i = 0;
  return FakeTcpServer(
    greeting: greeting,
    answer: (_) => i < replies.length ? replies[i++] : null,
  );
}

void main() {
  final cat = shippedCatalog();

  group('RCON mappings and default ports for modern games', () {
    test('HLL, Rust, DayZ, Minecraft, ARK, BF3, BF1942 have extraPort and accurate default ports', () {
      final cases = <String, (String, int)>{
        'hellletloose': ('HLL', 27015),
        'rust': ('WEBRCON', 28016),
        'dayz': ('BE', 2306),
        'arma3': ('BE', 2306),
        'minecraft': ('HL2', 25575),
        'ark_evolved': ('HL2', 27020),
        'battlefield3': ('BF3', 47200),
        'battlefield1942': ('BF', 4711),
      };
      for (final e in cases.entries) {
        final d = cat.byKey(e.key)!;
        final pair = rconSetFor(cat, d);
        expect(pair, isNotNull, reason: e.key);
        expect(pair!.$1.protocol, e.value.$1, reason: e.key);
        expect(pair.$1.extraPort, isTrue, reason: e.key);
        expect(rconDefaultPortFor(d.key, pair.$1), e.value.$2, reason: e.key);
      }
      expect(rconSetFor(cat, cat.byKey('7daystodie')), isNull, reason: '7daystodie uses Telnet, not Source RCON');
    });
  });

  group('Hell Let Loose RCON (v2 JSON + v1 fallback)', () {
    test('HLL v2 XOR login, players, maps, bans, kick with reason, and broadcast', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x12, 0x34, 0x56, 0x78]);
      final playersJson = {
        'players': [
          {'name': 'SgtMiller', 'playerId': '76561198001122334'},
          {'name': 'CplBaker', 'playerId': '76561198005566778'},
        ],
      };
      final mapsJson = {
        'mAPS': [
          {'iD': 'carentan_warfare'},
          {'iD': 'omahabeach_offensive_us'},
        ],
      };
      final bansJson = {
        'banList': [
          {'userId': '76561198009999999', 'userName': 'Griefer', 'reason': 'TK'},
        ],
      };

      final sent = <Map<String, Object?>>[];
      var step = 0;
      net.tcpServer(
        '198.51.100.50',
        27015,
        FakeTcpServer(
          answer: (got) {
            step++;
            final body = got.sublist(12);
            final decoded = jsonDecode(utf8.decode(step == 1 ? body : RconClient.hllXor(body, key))) as Map<String, Object?>;
            sent.add(decoded);
            if (step == 1) return _hllV2Resp(1, const [], {'statusCode': 200, 'statusMessage': 'OK', 'contentBody': base64Encode(key)});
            if (step == 2) return _hllV2Resp(2, key, {'statusCode': 200, 'statusMessage': 'OK', 'contentBody': 'tok-abc'});
            if (step == 3) return _hllV2Resp(3, key, {'statusCode': 200, 'contentBody': jsonEncode(playersJson)});
            if (step == 4) return _hllV2Resp(4, key, {'statusCode': 200, 'contentBody': jsonEncode(mapsJson)});
            if (step == 5) return _hllV2Resp(5, key, {'statusCode': 200, 'contentBody': jsonEncode(bansJson)});
            if (step == 6) return _hllV2Resp(6, key, {'statusCode': 200, 'statusMessage': 'OK', 'contentBody': 'Kicked'});
            return _hllV2Resp(7, key, {'statusCode': 200, 'statusMessage': 'OK', 'contentBody': 'Sent'});
          },
        ),
      );

      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final client = RconClient(net, clock, '198.51.100.50', 27015, 'hllpw', set);
      final initial = await clock.run(client.connect);
      final players = parseRconPlayers(initial);
      expect(players, hasLength(2));
      expect(players[0].name, 'SgtMiller');
      expect(players[0].id, '76561198001122334');

      final maps = await clock.run(client.mapFiles);
      expect(maps.map((m) => m.$2), ['carentan_warfare', 'omahabeach_offensive_us']);

      final bans = await clock.run(client.bans);
      expect(bans, hasLength(1));
      expect(bans[0].value, '76561198009999999');

      final kickResp = await clock.run(() => client.kick(players[0], reason: 'Teamkill'));
      expect(kickResp, contains('Kicked'));
      final sayResp = await clock.run(() => client.say('Welcome to HLL'));
      expect(sayResp, contains('Sent'));
      expect(sent[0]['name'], 'ServerConnect');
      expect(sent[1]['name'], 'Login');
      expect(sent[2]['name'], 'GetServerInformation');
      expect(jsonDecode(sent[2]['contentBody']! as String), {'Name': 'players', 'Value': ''});
      expect(sent[6]['name'], 'ServerBroadcast');
      client.close();
    });

    test('HLL v2 wrong password throws RconError', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]);
      net.tcpServer(
        '198.51.100.51',
        27015,
        _scriptedTcp([
          _hllV2Resp(1, const [], {'statusCode': 200, 'statusMessage': 'OK', 'contentBody': base64Encode(key)}),
          _hllV2Resp(2, key, {'statusCode': 401, 'statusMessage': 'Unauthorized'}),
        ]),
      );
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final client = RconClient(net, clock, '198.51.100.51', 27015, 'badpw', set);
      await expectLater(clock.run(client.connect), throwsA(isA<RconError>()));
      client.close();
    });

    test('HLL v1 plain-text XOR fallback uses get playerids, kicks by player name, and rejects FAIL', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x21, 0x43, 0x65, 0x87]);
      final seenCmds = <String>[];
      // First write is v2 binary packet -> v1 server replies FAIL; second connect sends v1 `login v1pw` -> SUCCESS, then `get playerids`.
      net.tcpServer(
        '198.51.100.52',
        27015,
        FakeTcpServer(
          greeting: key,
          answer: (got) {
            if (got.length >= 4 && ByteData.sublistView(got, 0, 4).getUint32(0, Endian.little) == RconClient.hllV2Magic) {
              return RconClient.hllXor(utf8.encode('FAIL'), key);
            }
            final cmd = utf8.decode(RconClient.hllXor(got, key), allowMalformed: true);
            seenCmds.add(cmd);
            if (cmd == 'login v1pw') return RconClient.hllXor(utf8.encode('SUCCESS'), key);
            if (cmd == 'get playerids') {
              return RconClient.hllXor(utf8.encode('2\tHans Mueller : 76561198000000001\tFritz : 76561198000000002'), key);
            }
            if (cmd == 'kick "Hans Mueller" "Teamkill"') return RconClient.hllXor(utf8.encode('SUCCESS'), key);
            if (cmd == 'kick "Fritz" "Kicked by admin"') return RconClient.hllXor(utf8.encode('FAIL'), key);
            return RconClient.hllXor(utf8.encode('FAIL'), key);
          },
        ),
      );
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final client = RconClient(net, clock, '198.51.100.52', 27015, 'v1pw', set);
      final out = await clock.run(client.connect);
      final players = parseRconPlayers(out, protocol: 'HLL');
      expect(players, hasLength(2));
      expect(players[0].name, 'Hans Mueller');
      expect(players[0].id, '76561198000000001');
      expect(players[1].name, 'Fritz');
      expect(seenCmds, contains('get playerids'));

      await clock.run(() => client.kick(players[0], reason: 'Teamkill'));
      expect(seenCmds.last, 'kick "Hans Mueller" "Teamkill"');

      await expectLater(
        clock.run(() => client.kick(players[1])),
        throwsA(isA<RconError>().having((e) => e.message, 'm', contains('FAIL'))),
      );
      // Player literally named like another player's SteamID must NOT be remapped to the other player.
      final numericName = const RconPlayer('76561198000000099', '76561198000000002', '76561198000000099', '', '');
      seenCmds.clear();
      await expectLater(clock.run(() => client.kick(numericName)), throwsA(isA<RconError>()));
      expect(seenCmds.last, 'kick "76561198000000002" "Kicked by admin"');

      // Player name with unsupported characters (semicolon) is rejected instead of silently mutating into another name.
      await expectLater(
        clock.run(() => client.kick(const RconPlayer('76561198000000088', 'A;B', '76561198000000088', '', ''))),
        throwsA(isA<RconError>()),
      );
      client.close();

      // 100-player tab-delimited HLL v1 response (>2048 chars) parses all 100 entries.
      final bigLine = '100\t${[for (var i = 0; i < 100; i++) 'Soldier_$i : 76561198000000${i.toString().padLeft(3, '0')}'].join('\t')}';
      expect(bigLine.length, greaterThan(2048));
      final parsed100 = parseRconPlayers(bigLine, protocol: 'HLL');
      expect(parsed100, hasLength(100));
      expect(parsed100.last.name, 'Soldier_99');

      // Incomplete/truncated HLL v1 mutation reply ('FA') is rejected and closes connection.
      var truncTurns = 0;
      net.tcpServer(
        '198.51.100.53',
        27015,
        FakeTcpServer(
          greeting: key,
          answer: (got) {
            if (got.length >= 4 && ByteData.sublistView(got, 0, 4).getUint32(0, Endian.little) == RconClient.hllV2Magic) {
              return RconClient.hllXor(utf8.encode('FAIL'), key);
            }
            truncTurns++;
            final cmd = utf8.decode(RconClient.hllXor(got, key), allowMalformed: true);
            if (cmd == 'login v1pw') return RconClient.hllXor(utf8.encode('SUCCESS'), key);
            if (cmd == 'get playerids') return RconClient.hllXor(utf8.encode('1\tHans : 76561198000000001'), key);
            return RconClient.hllXor(utf8.encode('FA'), key);
          },
        ),
      );
      final truncCl = RconClient(net, clock, '198.51.100.53', 27015, 'v1pw', set);
      await clock.run(truncCl.connect);
      await expectLater(
        clock.run(() => truncCl.kick(const RconPlayer('76561198000000001', 'Hans', '76561198000000001', '', ''))),
        throwsA(isA<RconError>()),
      );
      expect(truncTurns, 3);
      // Connection was closed on unrecognized truncated framing.
      await expectLater(
        clock.run(() => truncCl.exec('get playerids')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)),
      );
    });
  });

  group('Rust WebRCON (RFC 6455 WebSocket)', () {
    test('connects via HTTP 101 Upgrade, answers ping, and parses JSON playerlist', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final plJson = jsonEncode([
        {'SteamID': '76561198012345678', 'DisplayName': 'Rusty', 'Ping': 34, 'Address': '203.0.113.5:51234'},
      ]);
      var turn = 0;
      net.tcpServer(
        '198.51.100.60',
        28016,
        FakeTcpServer(
          answer: (got) {
            if (turn == 0) {
              turn++;
              final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(got));
              final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
              return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
            }
            if (turn == 1) {
              turn++;
              return [..._wsServerFrame('hi', opcode: 0x09), ..._wsServerFrame(jsonEncode({'Identifier': 101, 'Message': plJson, 'Type': 'Generic'}))];
            }
            // Pong frame from client arrives next (opcode 0x0A): ignore without sending extra frame.
            if (got.isNotEmpty && (got[0] & 0x0F) == 0x0A) return null;
            return _wsServerFrame(jsonEncode({'Identifier': 102, 'Message': 'Server Say: Wipe Friday', 'Type': 'Generic'}));
          },
        ),
      );
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;
      final client = RconClient(net, clock, '198.51.100.60', 28016, 'rustpw', set);
      final raw = await clock.run(client.connect);
      final players = parseRconPlayers(raw);
      expect(players, hasLength(1));
      expect(players[0].name, 'Rusty');
      expect(players[0].id, '76561198012345678');
      expect(players[0].ping, '34');
      expect(players[0].address, '203.0.113.5:51234');

      final said = await clock.run(() => client.say('Wipe Friday'));
      expect(said, contains('Wipe Friday'));
      client.close();
    });

    test('wrong WebRCON password (HTTP 401) throws RconError', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.61',
        28016,
        _scriptedTcp([utf8.encode('HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n')]),
      );
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;
      final client = RconClient(net, clock, '198.51.100.61', 28016, 'wrong', set);
      await expectLater(clock.run(client.connect), throwsA(isA<RconError>()));
      client.close();
    });
  });

  group('SA-MP / open.mp query and master', () {
    test('SampFamily probes info, rules, and detailed players', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.byKey('samp')!;
      const ip = '198.51.100.70';
      const port = 7777;

      final infoPkt = BytesBuilder()
        ..add(sampPacket(ip, port, 0x69))
        ..addByte(0)
        ..add([2, 0])
        ..add([100, 0])
        ..add(_sampStr32('Los Santos Roleplay'))
        ..add(_sampStr32('LS-RP v3'))
        ..add(_sampStr32('English'));
      final rulesPkt = BytesBuilder()
        ..add(sampPacket(ip, port, 0x72))
        ..add([2, 0])
        ..add(_sampStr8('version'))
        ..add(_sampStr8('open.mp 1.2'))
        ..add(_sampStr8('mapname'))
        ..add(_sampStr8('San Andreas'));
      final plPkt = BytesBuilder()
        ..add(sampPacket(ip, port, 0x64))
        ..add([1, 0])
        ..addByte(0)
        ..add(_sampStr8('CJ'))
        ..add([42, 0, 0, 0])
        ..add([28, 0, 0, 0]);

      net.udpServer(ip, port)
        ..on(sampPacket(ip, port, 0x69), [infoPkt.takeBytes()])
        ..on(sampPacket(ip, port, 0x72), [rulesPkt.takeBytes()])
        ..on(sampPacket(ip, port, 0x64), [plPkt.takeBytes()]);

      final q = Queries(env);
      final probed = await clock.run(() => q.probe(d, const Endpoint(ip, port)));
      expect(probed, isNotNull);
      expect(probed!.name, 'Los Santos Roleplay');
      expect(probed.players, 2);
      expect(probed.max, 100);
      expect(probed.mode, 'LS-RP v3');
      expect(probed.map, isEmpty);

      final live = await clock.run(() => q.live(d, ip, port));
      expect(live.info?.version, 'open.mp 1.2');
      expect(live.info?.map, 'San Andreas');
      expect(live.players, hasLength(1));
      expect(live.players[0].name, 'CJ');
      expect(live.players[0].score, 42);
    });

    test('parseOpenMp parses nested core and flat JSON rows', () {
      final json = jsonEncode([
        {
          'core': {'ip': '193.26.217.10:7777', 'hn': 'OpenMP Server', 'pc': 14, 'pm': 50, 'gm': 'Freeroam', 'la': 'DE', 'pa': false, 'vn': '1.2'},
        },
        {'ip': '193.26.217.11:7778', 'hn': 'Flat Server', 'pc': 5, 'pm': 32, 'gm': 'DM', 'la': 'EN', 'pa': true, 'vn': '0.3.7'},
        {'ip': '127.0.0.1:7777', 'hn': 'Private Ignored', 'pc': 1, 'pm': 10},
      ]);
      final rows = parseOpenMp(json, 'San Andreas Multiplayer (SA-MP)');
      expect(rows, hasLength(2));
      expect(rows[0].name, 'OpenMP Server');
      expect(rows[0].host, '193.26.217.10');
      expect(rows[0].port, 7777);
      expect(rows[1].password, isTrue);
    });
  });

  group('FiveM HTTP JSON query and join URL', () {
    test('FiveMFamily queries /dynamic.json, /info.json, /players.json and builds fivem:// URL', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.byKey('fivem')!;
      const ip = '198.51.100.80';
      const port = 30120;

      net.web['http://$ip:$port/dynamic.json'] = (_, _) =>
          HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'hostname': '^1German ^7RP City', 'clients': 45, 'sv_maxclients': 128, 'mapname': 'Los Santos', 'gametype': 'Roleplay', 'iv': '1234'}))));
      net.web['http://$ip:$port/info.json'] = (_, _) =>
          HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'version': 'FXServer 7290', 'resources': ['esx', 'ox'], 'vars': {'sv_projectName': 'RP City'}}))));
      net.web['http://$ip:$port/players.json'] = (_, _) =>
          HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode([{'name': 'Max', 'ping': 22, 'id': 1}]))));

      final q = Queries(env);
      final live = await clock.run(() => q.live(d, ip, port));
      expect(live.info, isNotNull);
      expect(live.info!.name, 'German RP City');
      expect(live.info!.players, 45);
      expect(live.info!.max, 128);
      expect(live.info!.version, 'FXServer 7290');
      expect(live.players, hasLength(1));
      expect(live.players[0].name, 'Max');
      expect(live.rules.any((r) => r.$1 == 'sv_projectName' && r.$2 == 'RP City'), isTrue);

      expect(gameUrl(d.joinArgs, ip, port), 'fivem://connect/$ip:$port');
    });
  });

  group('Frostbite TCP query (BF3 / BC2)', () {
    test('FrostbiteFamily parses serverInfo and listPlayers all', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.byKey('battlefield3')!;
      const ip = '198.51.100.90';
      const port = 47200;

      final infoWords = ['OK', 'BF3 Metro 24/7', '48', '64', 'ConquestLarge0', 'MP_Subway', '0', '1', '2', '350', '420', '1000', '', 'true', 'true', 'false', '3600', '900', '198.51.100.90:25200', 'v1.89', 'true', 'EU', '0', '1149977'];
      final plWords = ['OK', '4', 'name', 'score', 'kills', 'ping', '2', 'Alpha', '4200', '18', '24', 'Bravo', '3100', '11', '39'];

      net.tcpServer(
        ip,
        port,
        _scriptedTcp([
          RconClient.frostbitePacket(1 | 0x40000000, infoWords),
          RconClient.frostbitePacket(2 | 0x40000000, plWords),
        ]),
      );

      final q = Queries(env);
      final live = await clock.run(() => q.live(d, ip, port));
      expect(live.info, isNotNull);
      expect(live.info!.name, 'BF3 Metro 24/7');
      expect(live.info!.players, 48);
      expect(live.info!.max, 64);
      expect(live.info!.map, 'MP_Subway');
      expect(live.info!.mode, 'Conquest Large');
      expect(live.info!.password, isFalse);
      expect(live.info!.version, '1149977');
      expect(live.info!.port, 25200);
      expect(live.info!.queryPort, 47200);
      expect(live.players, hasLength(2));
      expect(live.players[0].name, 'Alpha');
      expect(live.players[0].score, 4200);
    });

    test('Frostbite live and probeServer preserve game port instead of overwriting with query port', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final q = Queries(env);

      // BC2: game port 19567, query/RCON port 48888, no gameIpAndPort field in serverInfo.
      final bc2 = cat.byKey('battlefield_bc2')!;
      const bc2Ip = '198.51.100.91';
      final bc2Info = ['OK', 'BC2 Valparaiso', '18', '32', 'CONQUEST', 'Levels/MP_005', '0', '1', '2', '100', '120', '200', '', 'true', 'true', 'false', '1200', '300'];
      final bc2Players = ['OK', '2', 'name', 'score', '1', 'Sarge', '900'];

      net.tcpServer(
        bc2Ip,
        48888,
        FakeTcpServer(
          answer: (got) {
            final text = latin1.decode(got, allowInvalid: true);
            if (text.contains('listPlayers')) {
              return RconClient.frostbitePacket(2 | 0x40000000, bc2Players);
            }
            return RconClient.frostbitePacket(1 | 0x40000000, bc2Info);
          },
        ),
      );

      final probed = await clock.run(() => q.probeServer(bc2, bc2Ip, 19567));
      expect(probed, isNotNull);
      expect(probed!.port, 19567);
      expect(probed.queryPort, 48888);

      final live = await clock.run(() => q.live(bc2, bc2Ip, 19567));
      expect(live.info, isNotNull);
      expect(live.info!.port, 19567);
      expect(live.info!.queryPort, 48888);
      expect(live.players.single.name, 'Sarge');
    });
  });

  group('EAC direct Steam joins (HLL)', () {
    test('hellletloose routes via Steam -applaunch 686810 +connect <ip>:<gamePort> and falls back to steam://run', () async {
      final d = cat.byKey('hellletloose')!;
      expect(isLauncherGame(d), isFalse);
      expect(d.steamRun, isTrue);
      expect(d.antiCheat, isTrue);
      expect(d.passwordMode, 'none');
      expect(steamUrl(d, d.name, '198.51.100.1', 7777), isNull);

      const hllEntry = JoinEntry(
        id: 'hll-steam',
        title: 'Hell Let Loose',
        exe: r'D:\SteamLibrary\steamapps\common\Hell Let Loose\HLL.exe',
        gameKey: 'hellletloose',
        steamAppId: 686810,
        useSteam: true,
      );

      final clock1 = FakeClock();
      final ui1 = ScriptUi();
      final launcher1 = FakeLauncher();
      final flow1 = JoinFlow(
        catalog: cat,
        clock: clock1,
        ui: ui1,
        launcher: launcher1,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [hllEntry],
        resolve: (h, ms) async => '198.51.100.1',
        findSteamExe: () => r'C:\Steam\steam.exe',
      );
      final out1 = await clock1.run(() => flow1.connect(JoinRow(host: '198.51.100.1', port: 7777, qport: 27015, game: d.name), force: true, asked: true));
      expect(out1.kind, 'steam');
      expect(launcher1.opened, isEmpty);
      expect(launcher1.started.single.file, r'C:\Steam\steam.exe');
      expect(launcher1.started.single.args, ['-applaunch', '686810', '+connect', '198.51.100.1:7777']);

      final clock2 = FakeClock();
      final launcher2 = FakeLauncher();
      final flow2 = JoinFlow(
        catalog: cat,
        clock: clock2,
        ui: ScriptUi(),
        launcher: launcher2,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [hllEntry],
        resolve: (h, ms) async => '198.51.100.1',
      );
      final out2 = await clock2.run(() => flow2.connect(JoinRow(host: '198.51.100.1', port: 7777, qport: 27015, game: d.name), force: true, asked: true));
      expect(out2.kind, 'steam');
      expect(launcher2.started, isEmpty);
      expect(launcher2.opened, ['steam://run/686810//%2Bconnect%20198.51.100.1%3A7777/']);
    });
  });
}
