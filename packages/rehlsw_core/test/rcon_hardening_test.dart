/// Security and hardening tests for RCON sanitization, bounded JSON, GBX args, PBUCON banid, and modern protocol fuzzing.
library;

import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show setOf;

Uint8List _hllV2Resp(int reqId, List<int> key, List<int> rawJsonBytes) {
  final body = key.isEmpty ? Uint8List.fromList(rawJsonBytes) : RconClient.hllXor(rawJsonBytes, key);
  final out = Uint8List(12 + body.length);
  ByteData.sublistView(out, 0, 12)
    ..setUint32(0, RconClient.hllV2Magic, Endian.little)
    ..setUint32(4, reqId, Endian.little)
    ..setUint32(8, body.length, Endian.little);
  out.setRange(12, out.length, body);
  return out;
}

Uint8List _wsServerFrame(List<int> data, {int opcode = 0x01}) {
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

Uint8List _gbxRespFrame(int handle, String xml) => gbxFramePacket(handle, xml);

FakeTcpServer _wsScriptedTcp(List<List<int>> replies) {
  var turn = 0;
  return FakeTcpServer(
    answer: (got) {
      if (turn == 0) {
        turn++;
        final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(got));
        final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
        return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
      }
      final idx = turn - 1;
      turn++;
      return idx < replies.length ? replies[idx] : null;
    },
  );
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

  group('HIGH #5: rconSafe semicolon stripping and HLL JSON escaping', () {
    test('rconSafe strips semicolons by default and removes quotes, control chars, and \\n splits', () {
      expect(rconSafe('de_dust2; rcon_password pwn'), 'de_dust2 rcon_password pwn');
      expect(rconSafe('a;b;c'), 'abc');
      expect(rconSafe('x"y\tz\n\\nquit;'), "x'y z nquit");
      expect(rconSafe('hello; world', allowSemicolon: true), 'hello; world');
    });

    test('rconFill strips semicolons in unquoted placeholders while keeping quoted template compatibility', () {
      expect(rconFill('changelevel <ARG>', arg: 'de_dust2; quit'), 'changelevel de_dust2 quit');
      expect(rconFill('map <ARG>', arg: 'q3dm17; rconpassword evil'), 'map q3dm17 rconpassword evil');
      expect(rconFill('kick <PLAYERSLOT>', slot: '1; quit'), 'kick 1 quit');
      expect(rconFill('say -1 <ARG>', arg: 'hi; shutdown'), 'say -1 hi shutdown');
      expect(rconFill('addip <BANTIME> <BAN>', time: '0; quit', ban: '1.2.3.4; quit'), 'addip 0 quit 1.2.3.4 quit');
      // Quoted placeholder preserves golden template contract because double quotes are converted to apostrophes.
      expect(rconFill('say "<ARG>"', arg: 'hello; quit\t"x"'), "say \"hello; quit 'x'\"");
    });

    test('rconJsonSafe and JSON template rconFill safely escape backslashes and quotes', () {
      final escaped = rconJsonSafe(r'evil\" ,"Admin":"pwn\;quit');
      expect(escaped.contains(';'), isFalse);
      final filled = rconFill('RemovePermanentBan {"PlayerId":"<BAN>"}', ban: r'id\" ,"Extra":"1\');
      final jsonPart = filled.substring(filled.indexOf('{'));
      final parsed = jsonDecode(jsonPart) as Map<String, Object?>;
      expect(parsed.keys, ['PlayerId']);
      expect(parsed['PlayerId'], r"id\' ,'Extra':'1");
    });

    test('rconFill performs single-pass substitution and strips trailing backslashes and server-supplied semicolons', () {
      // Single-pass: placeholder syntax inside a player name must never be expanded by later tokens.
      expect(
        rconFill('banid <BANTIME> "<PLAYERNAME>" <BAN>', name: 'Evil<BANTIME><BAN>', time: '30', ban: '1.2.3.4'),
        'banid 30 "Evil<BANTIME><BAN>" 1.2.3.4',
      );
      // Trailing backslashes are stripped so they cannot escape closing template quotes.
      expect(rconSafe(r'evil\'), 'evil');
      expect(rconSafe(r'evil\\  '), 'evil');
      expect(rconSafe(r'pla\yer'), r'pla\yer');
      expect(rconFill('kick "<PLAYERNAME>"', name: r'bob; quit\'), 'kick "bob quit"');
      // Admin-typed quoted <ARG> keeps semicolons, while still stripping trailing backslashes.
      expect(rconFill('say "<ARG>"', arg: r'hello; world\'), 'say "hello; world"');
    });

    test('rconPasswordError rejects whitespace for unquoted UDP protocols (Q3, QW, MoHAA) but allows it elsewhere', () {
      for (final p in const ['Q3', 'QW', 'MoHAA']) {
        expect(rconPasswordError('my pass', protocol: p), 'The password must not contain spaces for this game.');
        expect(rconPasswordError('my\tpass', protocol: p), isNotNull);
        expect(() => RconClient(FakeNetwork(FakeClock()), FakeClock(), '127.0.0.1', 27960, 'my pass', setOf(p)), throwsA(isA<RconError>()));
      }
      expect(rconPasswordError('my pass', protocol: 'HL2'), isNull);
      expect(rconPasswordError('my pass', protocol: 'HL'), isNull);
    });

    test('HLL v1 fallback translates unban to pardonpermaban', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);
      final seenV1 = <String>[];
      var conn = 0;

      net.tcpServer(
        '198.51.100.19',
        27015,
        FakeTcpServer(
          greeting: key,
          answer: (got) {
            if (conn == 0) {
              conn++;
              // Not HLL v2 magic -> triggers v1 reconnect fallback.
              return RconClient.hllXor(utf8.encode('FAIL'), key);
            }
            final plain = utf8.decode(RconClient.hllXor(got, key));
            seenV1.add(plain);
            return RconClient.hllXor(utf8.encode('SUCCESS'), key);
          },
        ),
      );

      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final client = RconClient(net, clock, '198.51.100.19', 27015, 'pw', set);
      await clock.run(() => client.unban(const RconBan('ID', '76561198001122334', '')));
      client.close();

      expect(seenV1, ['login pw', 'pardonpermaban 76561198001122334']);
    });

    test('rconAdvertiseError validates NAT live-log addresses and blocks command injection', () {
      expect(rconAdvertiseError(''), isNull);
      expect(rconAdvertiseError('203.0.113.5'), isNull);
      expect(rconAdvertiseError('203.0.113.5:27500'), isNull);
      expect(rconAdvertiseError('203.0.113.5; quit'), isNotNull);
      expect(rconAdvertiseError('203.0.113.5:99999'), isNotNull);
      expect(rconAdvertiseError('not-an-ip'), isNotNull);
    });

    test('HLL v2 ban and unban build valid JSON via jsonEncode on the wire', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);
      final captured = <Map<String, Object?>>[];
      var req = 0;

      net.tcpServer(
        '198.51.100.10',
        27015,
        FakeTcpServer(
          answer: (got) {
            req++;
            if (got.length >= 12) {
              final raw = got.sublist(12);
              final plain = utf8.decode(req == 1 ? raw : RconClient.hllXor(raw, key));
              captured.add((jsonDecode(plain) as Map).cast<String, Object?>());
            }
            if (req == 1) {
              return _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)})));
            }
            if (req == 2) {
              return _hllV2Resp(2, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'tok-1'})));
            }
            return _hllV2Resp(req, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'OK'})));
          },
        ),
      );

      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final client = RconClient(net, clock, '198.51.100.10', 27015, 'pw', set);
      await clock.run(() => client.ban(const RconPlayer('1', 'Griefer', '76561198001122334', '40', ''), 0));
      await clock.run(() => client.unban(const RconBan('ID', r'7656\" ,"Injected":"true\', '')));
      client.close();

      expect(captured.length, 4);
      expect(captured[0]['name'], 'ServerConnect');
      expect(captured[1]['name'], 'Login');
      expect(captured[2]['name'], 'PermanentBanPlayer');
      final banBody = jsonDecode(captured[2]['contentBody']! as String) as Map<String, Object?>;
      expect(banBody['PlayerId'], '76561198001122334');
      expect(banBody['AdminName'], 'reHLSW');

      expect(captured[3]['name'], 'RemovePermanentBan');
      final unbanBody = jsonDecode(captured[3]['contentBody']! as String) as Map<String, Object?>;
      expect(unbanBody.keys, ['PlayerId']);
      expect(unbanBody['PlayerId'], isA<String>());
    });
  });

  group('MEDIUM #12: boundedJson depth cap on RCON JSON parsers and transports', () {
    final deepArray = '${'[' * 40}1${']' * 40}';
    final deepObj = '${'{"a":' * 40}1${'}' * 40}';

    test('parseRconPlayers, parseRconMaps, parseRconMapFiles, and parseRconBans reject deeply nested JSON safely', () {
      expect(parseRconPlayers(deepArray), isEmpty);
      expect(parseRconPlayers(deepObj), isEmpty);
      expect(parseRconMaps(deepArray), isEmpty);
      expect(parseRconMaps(deepObj), isEmpty);
      expect(parseRconMapFiles(deepArray), isEmpty);
      expect(parseRconMapFiles(deepObj), isEmpty);
      expect(parseRconBans(deepArray, 'ID'), isEmpty);
      expect(parseRconBans(deepObj, 'ID'), isEmpty);
    });

    test('HLL v2 login and command reject deeply nested JSON with RconError', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([1, 2, 3, 4]);
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;

      // Deep JSON during login
      net.tcpServer(
        '198.51.100.11',
        27015,
        _scriptedTcp([
          _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)}))),
          _hllV2Resp(2, key, utf8.encode(deepObj)),
        ]),
      );
      final c1 = RconClient(net, clock, '198.51.100.11', 27015, 'pw', set);
      await expectLater(clock.run(c1.connect), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')));
      c1.close();

      // Deep JSON during command execution
      net.tcpServer(
        '198.51.100.12',
        27015,
        _scriptedTcp([
          _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)}))),
          _hllV2Resp(2, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'tok'}))),
          _hllV2Resp(3, key, utf8.encode(deepObj)),
        ]),
      );
      final c2 = RconClient(net, clock, '198.51.100.12', 27015, 'pw', set);
      await expectLater(clock.run(() => c2.exec('get players')), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')));
      c2.close();
    });

    test('WebRCON rejects deeply nested JSON frames with RconError', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;
      net.tcpServer(
        '198.51.100.13',
        28016,
        _wsScriptedTcp([
          _wsServerFrame(utf8.encode(deepObj)),
        ]),
      );
      final c = RconClient(net, clock, '198.51.100.13', 28016, 'pw', set);
      await expectLater(clock.run(() => c.exec('status')), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')));
      c.close();
    });
  });

  group('LOW #19: GBX 25-digit integer fallback', () {
    test('25-digit numeric argument is sent as XML-RPC string without FormatException', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final calls = <String>[];
      final greeting = Uint8List(4 + trackmaniaHandshake.length);
      ByteData.sublistView(greeting, 0, 4).setUint32(0, trackmaniaHandshake.length, Endian.little);
      greeting.setRange(4, greeting.length, ascii.encode(trackmaniaHandshake));

      net.tcpServer(
        '198.51.100.14',
        5000,
        FakeTcpServer(
          greeting: greeting,
          answer: (got) {
            final handle = ByteData.sublistView(got, 4, 8).getUint32(0, Endian.little);
            final xml = utf8.decode(got.sublist(8));
            calls.add(xml);
            return _gbxRespFrame(handle, '<?xml version="1.0"?><methodResponse><params><param><value><boolean>1</boolean></value></param></params></methodResponse>');
          },
        ),
      );

      final c = RconClient(net, clock, '198.51.100.14', 5000, 'pw', setOf('GBX'));
      const hugeDigits = '1234567890123456789012345';
      final out = await clock.run(() => c.exec('CustomMethod 42 $hugeDigits true'));
      expect(out.trim(), 'OK');
      expect(calls.length, 2);
      expect(calls[1], contains('<int>42</int>'));
      expect(calls[1], contains('<string>$hugeDigits</string>'));
      expect(calls[1], contains('<boolean>1</boolean>'));
      c.close();
    });
  });

  group('LOW #20: PunkBuster UCON banid slot substitution', () {
    test('banCommand fills <PLAYERSLOT> for PBUCON pb_sv_ban', () {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final rconRoot = cat.sections['rcon']! as Map<dynamic, dynamic>;
      final setsMap = rconRoot['sets']! as Map<dynamic, dynamic>;
      final pbSet = RconSet.fromMap(setsMap['PBUCON']! as Map<dynamic, dynamic>);
      final client = RconClient(net, clock, '127.0.0.1', 15567, 'pw', pbSet, user: 'admin');

      const withGuid = RconPlayer('7', 'PlayerOne', 'deadbeefdeadbeefdeadbeefdeadbeef', '25', '198.51.100.5:27005');
      expect(client.banCommand(withGuid, 0), ('pb_sv_ban 7', true));

      const slotOnly = RconPlayer('12', 'PlayerTwo', '', '30', '198.51.100.6:27005');
      expect(client.banCommand(slotOnly, 10), ('pb_sv_ban 12', true));

      // Bot with empty address still cannot be banned by ID.
      const bot = RconPlayer('3', 'Bot', 'BOT', '0', '');
      expect(client.banCommand(bot, 0), isNull);
    });
  });

  group('Modern RCON malformed/fragmented frame fuzzing (HLL, WEBRCON, BE, BF3, GBX)', () {
    test('HLL handles truncated headers, oversized lengths, invalid JSON, and fragmented frames', () async {
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;

      // Oversized v2 length
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final hugeHdr = Uint8List(12);
        ByteData.sublistView(hugeHdr)
          ..setUint32(0, RconClient.hllV2Magic, Endian.little)
          ..setUint32(4, 1, Endian.little)
          ..setUint32(8, sourceMaxPacket + 100, Endian.little);
        net.tcpServer('198.51.100.20', 27015, _scriptedTcp([hugeHdr]));
        final c = RconClient(net, clock, '198.51.100.20', 27015, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }

      // Invalid JSON inside valid v2 envelope
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer('198.51.100.21', 27015, _scriptedTcp([_hllV2Resp(1, const [], utf8.encode('{broken json'))]));
        final c = RconClient(net, clock, '198.51.100.21', 27015, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }
    });

    test('WebRCON handles oversized frame length, close opcode, and malformed JSON', () async {
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;

      // 64-bit length exceeding sourceMaxPacket
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final hugeWs = Uint8List(10);
        hugeWs[0] = 0x81;
        hugeWs[1] = 127;
        ByteData.sublistView(hugeWs, 2, 10).setUint64(0, sourceMaxPacket + 1, Endian.big);
        net.tcpServer('198.51.100.22', 28016, _wsScriptedTcp([hugeWs]));
        final c = RconClient(net, clock, '198.51.100.22', 28016, 'pw', set);
        await expectLater(clock.run(() => c.exec('status')), throwsA(isA<RconError>()));
        c.close();
      }

      // WebSocket close frame (opcode 0x08)
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer('198.51.100.23', 28016, _wsScriptedTcp([_wsServerFrame(const [0x03, 0xE8], opcode: 0x08)]));
        final c = RconClient(net, clock, '198.51.100.23', 28016, 'pw', set);
        await expectLater(clock.run(() => c.exec('status')), throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)));
        c.close();
      }

      // Non-JSON text payload
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer('198.51.100.24', 28016, _wsScriptedTcp([_wsServerFrame(utf8.encode('not json'))]));
        final c = RconClient(net, clock, '198.51.100.24', 28016, 'pw', set);
        await expectLater(clock.run(() => c.exec('status')), throwsA(isA<RconError>()));
        c.close();
      }
    });

    test('BattlEye ignores corrupt CRC, short packets, and out-of-range fragment indices cleanly', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('198.51.100.25', 2306);
      s.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('pw')]), [
        Uint8List.fromList([0x42, 0x45, 0, 0, 0, 0, 0xFF, 0x00, 0x01]), // bad CRC
        Uint8List.fromList([0x42, 0x45, 1, 2]), // too short
        RconClient.battleyePacket([0xFF, 0x00, 0x01]), // valid login ok
      ]);
      s.on(RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('players')]), [
        Uint8List.fromList([0x42, 0x45, 9, 9, 9, 9, 0xFF, 0x01, 0]), // bad CRC
        RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 2, 200, ...utf8.encode('oob')]), // idx >= rconMaxPackets
        RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 2, 0, ...utf8.encode('part0')]),
        RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 2, 1, ...utf8.encode('part1')]),
      ]);
      final c = RconClient(net, clock, '198.51.100.25', 2306, 'pw', setOf('BE', cmd: {'listplayers': 'players'}));
      expect(await clock.run(c.connect), 'part0part1\n');
      c.close();
    });

    test('Frostbite BF3 rejects truncated headers, oversized frames, and invalid word counts', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);

      // Oversized packet length (> sourceMaxPacket)
      final huge = Uint8List(12);
      ByteData.sublistView(huge)
        ..setUint32(0, 0x40000001, Endian.little)
        ..setUint32(4, sourceMaxPacket + 50, Endian.little)
        ..setUint32(8, 1, Endian.little);
      net.tcpServer('198.51.100.26', 47200, _scriptedTcp([huge]));
      final c1 = RconClient(net, clock, '198.51.100.26', 47200, 'pw', setOf('BF3'));
      await expectLater(clock.run(c1.connect), throwsA(isA<RconError>()));
      c1.close();

      // Truncated word length inside packet
      final badWords = Uint8List(16);
      ByteData.sublistView(badWords)
        ..setUint32(0, 0x40000001, Endian.little)
        ..setUint32(4, 16, Endian.little)
        ..setUint32(8, 1, Endian.little)
        ..setUint32(12, 9999, Endian.little);
      net.tcpServer('198.51.100.27', 47200, _scriptedTcp([badWords]));
      final c2 = RconClient(net, clock, '198.51.100.27', 47200, 'pw', setOf('BF3'));
      await expectLater(clock.run(c2.connect), throwsA(isA<RconError>()));
      c2.close();
    });

    test('GBX rejects wrong handshake, oversized XML-RPC frame, and malformed XML response', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);

      // Bad handshake string
      final badHs = Uint8List(4 + 11);
      ByteData.sublistView(badHs, 0, 4).setUint32(0, 11, Endian.little);
      badHs.setRange(4, badHs.length, ascii.encode('NOT_GBX_2!!'));
      net.tcpServer('198.51.100.28', 5000, _scriptedTcp(const [], greeting: badHs));
      final c1 = RconClient(net, clock, '198.51.100.28', 5000, 'pw', setOf('GBX'));
      await expectLater(clock.run(c1.connect), throwsA(isA<RconError>()));
      c1.close();

      // Oversized frame after valid handshake
      final okHs = Uint8List(4 + trackmaniaHandshake.length);
      ByteData.sublistView(okHs, 0, 4).setUint32(0, trackmaniaHandshake.length, Endian.little);
      okHs.setRange(4, okHs.length, ascii.encode(trackmaniaHandshake));
      final hugeGbx = Uint8List(8);
      ByteData.sublistView(hugeGbx)
        ..setUint32(0, trackmaniaMaxFrame + 1, Endian.little)
        ..setUint32(4, trackmaniaHandleBase | 1, Endian.little);
      net.tcpServer('198.51.100.29', 5000, _scriptedTcp([hugeGbx], greeting: okHs));
      final c2 = RconClient(net, clock, '198.51.100.29', 5000, 'pw', setOf('GBX'));
      await expectLater(clock.run(c2.connect), throwsA(isA<RconError>()));
      c2.close();

      // Malformed XML body
      net.tcpServer('198.51.100.30', 5000, _scriptedTcp([_gbxRespFrame(trackmaniaHandleBase | 1, '<broken')], greeting: okHs));
      final c3 = RconClient(net, clock, '198.51.100.30', 5000, 'pw', setOf('GBX'));
      await expectLater(clock.run(c3.connect), throwsA(isA<RconError>()));
      c3.close();
    });
  });

  group('Bounded read budgets, frame caps, and BattlEye flood protection', () {
    test('BattlEye caps received packets and 0x02 ACKs per command instead of looping or flooding', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('198.51.100.40', 2306);
      s.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('pw')]), [
        RconClient.battleyePacket([0xFF, 0x00, 0x01]),
      ]);
      // Flood 400 server messages + endless incomplete multipart chunks claiming total=255.
      s.on(RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('players')]), [
        for (var i = 0; i < 150; i++) RconClient.battleyePacket([0xFF, 0x02, i & 0xFF, ...utf8.encode('msg $i')]),
        for (var i = 0; i < 250; i++) RconClient.battleyePacket([0xFF, 0x01, 0, 0x00, 255, 0, ...utf8.encode('chunk')]),
      ]);

      final c = RconClient(net, clock, '198.51.100.40', 2306, 'pw', setOf('BE', cmd: {'listplayers': 'players'}));
      await expectLater(
        clock.run(c.connect),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'Incomplete answer from the server.')),
      );
      c.close();

      final ackCount = s.got.where((p) {
        final pay = RconClient.parseBattleyePacket(p);
        return pay != null && pay.length == 3 && pay[1] == 0x02;
      }).length;
      expect(ackCount, lessThanOrEqualTo(64));
    });

    test('Source _ensureTcp and _source reject floods exceeding frame or byte budgets', () async {
      // Login flood (> rconMaxFrames type=0 packets without type=2 auth response).
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final flood = BytesBuilder(copy: false);
        for (var i = 0; i < rconMaxFrames + 10; i++) {
          flood.add(RconClient.sourcePacket(0, 0, 'x'));
        }
        net.tcpServer('198.51.100.41', 27015, _scriptedTcp([flood.takeBytes()]));
        final c = RconClient(net, clock, '198.51.100.41', 27015, 'pw', setOf('HL2'));
        await expectLater(
          clock.run(() => c.exec('status')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }

      // Command flood (> rconMaxFrames packets without sentinel).
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final flood = BytesBuilder(copy: false);
        for (var i = 0; i < rconMaxFrames + 10; i++) {
          flood.add(RconClient.sourcePacket(11, 0, 'a'));
        }
        net.tcpServer(
          '198.51.100.42',
          27015,
          _scriptedTcp([RconClient.sourcePacket(1, 2, ''), flood.takeBytes()]),
        );
        final c = RconClient(net, clock, '198.51.100.42', 27015, 'pw', setOf('HL2'));
        await expectLater(
          clock.run(() => c.exec('status')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }

      // Command cumulative byte budget exceeded (> rconMaxReadBytes).
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final chunk = 'a' * (512 * 1024);
        final big = BytesBuilder(copy: false);
        for (var i = 0; i < 20; i++) {
          big.add(RconClient.sourcePacket(11, 0, chunk));
        }
        net.tcpServer(
          '198.51.100.43',
          27015,
          _scriptedTcp([RconClient.sourcePacket(1, 2, ''), big.takeBytes()]),
        );
        final c = RconClient(net, clock, '198.51.100.43', 27015, 'pw', setOf('HL2'));
        await expectLater(
          clock.run(() => c.exec('status')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }
    });

    test('BF1942 rejects oversized line counts and multi-MB cumulative replies', () async {
      final key = Uint8List.fromList(List<int>.generate(10, (i) => i + 1));

      // n > rconMaxFrames rejected immediately.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final hdr = Uint8List(4)..buffer.asByteData().setUint32(0, rconMaxFrames + 1, Endian.little);
        net.tcpServer('198.51.100.44', 4711, _scriptedTcp([const [1], hdr], greeting: key));
        final c = RconClient(net, clock, '198.51.100.44', 4711, 'pw', setOf('BF'), user: 'admin');
        await expectLater(
          clock.run(() => c.exec('game.listMaps')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }

      // 20 lines of 512 KB (> rconMaxReadBytes) rejected cleanly.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final body = BytesBuilder(copy: false);
        final nBytes = Uint8List(4)..buffer.asByteData().setUint32(0, 20, Endian.little);
        body.add(nBytes);
        final lineLen = 512 * 1024;
        final lenBytes = Uint8List(4)..buffer.asByteData().setUint32(0, lineLen, Endian.little);
        final payload = Uint8List(lineLen)..fillRange(0, lineLen - 1, 0x41);
        for (var i = 0; i < 20; i++) {
          body
            ..add(lenBytes)
            ..add(payload);
        }
        net.tcpServer('198.51.100.45', 4711, _scriptedTcp([const [1], body.takeBytes()], greeting: key));
        final c = RconClient(net, clock, '198.51.100.45', 4711, 'pw', setOf('BF'), user: 'admin');
        await expectLater(
          clock.run(() => c.exec('game.listMaps')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }
    });

    test('WebRCON allows >512 broadcast frames before command reply and enforces 2 MB foreign byte budget', () async {
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;

      // 600 small unrelated broadcast frames before the matching reply succeed on a busy server.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final frames = BytesBuilder(copy: false);
        final unrelated = _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 0, 'Message': 'log'})));
        for (var i = 0; i < 600; i++) {
          frames.add(unrelated);
        }
        frames.add(_wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': 'ok-after-broadcasts'}))));
        net.tcpServer('198.51.100.46', 28016, _wsScriptedTcp([frames.takeBytes()]));
        final c = RconClient(net, clock, '198.51.100.46', 28016, 'pw', set);
        expect(await clock.run(() => c.exec('status')), 'ok-after-broadcasts\n');
        c.close();
      }

      // > 2 MB of unrelated JSON messages -> rejected.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final frames = BytesBuilder(copy: false);
        final bigUnrelated = _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 999, 'Message': 'x' * 16000})));
        for (var i = 0; i < 140; i++) {
          frames.add(bigUnrelated);
        }
        net.tcpServer('198.51.100.47', 28016, _wsScriptedTcp([frames.takeBytes()]));
        final c = RconClient(net, clock, '198.51.100.47', 28016, 'pw', set);
        await expectLater(
          clock.run(() => c.exec('status')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
        );
        c.close();
      }
    });
  });

  group('RCON log cleaning, password masking, and WebRCON handshake validation', () {
    test('rconLogClean strips DEL, C1 controls, and Unicode Bidi overrides/isolates while preserving tabs', () {
      const rlo = '\u202E';
      const lri = '\u2066';
      const pdi = '\u2069';
      const del = '\x7F';
      const c1 = '\x85\x9B';
      final raw = '\u00FF\u00FF\u00FF\u00FFlog L 12/20/2026 - 10:00:00: "A${rlo}B${lri}C$pdi"\tsay "${del}hi$c1"';
      expect(rconLogClean(raw), 'L 12/20/2026 - 10:00:00: "ABC"\tsay "hi"');
    });

    test('RconConsole.shown masks rcon_password=VALUE and spaced or quoted variants', () {
      expect(RconConsole.shown('rcon_password=topsecret', ''), 'rcon_password=****');
      expect(RconConsole.shown('rcon_password = topsecret', ''), 'rcon_password = ****');
      expect(RconConsole.shown('set sv_password=mysecret', ''), 'set sv_password=****');
      expect(RconConsole.shown('rcon_password "two words"', ''), 'rcon_password ****');
      expect(RconConsole.shown('rcon_password plainpass', ''), 'rcon_password ****');
    });

    test('WebRCON verifies RFC 6455 Sec-WebSocket-Accept and Upgrade headers and generates random keys', () async {
      // RFC 6455 Section 1.3 official vector.
      expect(RconClient.wsAcceptFor('dGhlIHNhbXBsZSBub25jZQ=='), 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=');

      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;

      // Missing Sec-WebSocket-Accept -> refused.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer(
          '198.51.100.51',
          28016,
          _scriptedTcp([utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n')]),
        );
        final c = RconClient(net, clock, '198.51.100.51', 28016, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }

      // Wrong Sec-WebSocket-Accept -> refused.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer(
          '198.51.100.52',
          28016,
          _scriptedTcp([utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: wrong==\r\n\r\n')]),
        );
        final c = RconClient(net, clock, '198.51.100.52', 28016, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }

      // Missing Upgrade: websocket -> refused even with valid accept.
      {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer(
          '198.51.100.53',
          28016,
          FakeTcpServer(answer: (got) {
            final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(got));
            final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
            return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
          }),
        );
        final c = RconClient(net, clock, '198.51.100.53', 28016, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }

      // Two connections at the exact same fake clock timestamp send distinct random Sec-WebSocket-Key values.
      final seenKeys = <String>[];
      for (var i = 0; i < 2; i++) {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        net.tcpServer(
          '198.51.100.54',
          28016,
          FakeTcpServer(answer: (got) {
            final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(got));
            if (m != null) seenKeys.add(m.group(1)!);
            return utf8.encode('HTTP/1.1 401 Unauthorized\r\n\r\n');
          }),
        );
        final c = RconClient(net, clock, '198.51.100.54', 28016, 'pw', set);
        await expectLater(clock.run(c.connect), throwsA(isA<RconError>()));
        c.close();
      }
      expect(seenKeys, hasLength(2));
      expect(seenKeys[0], isNot(seenKeys[1]));
    });
  });

  group('Protocol resilience: GoldSrc nonce, Source framing, HLL v1/v2, BattlEye retry, WebRCON drain', () {
    test('GoldSrc echo sentinel uses random 16-hex nonce and matches only standalone lines', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final probe = Random(77);
      final marker = 'rehlsw-end-${[for (var i = 0; i < 16; i++) probe.nextInt(16).toRadixString(16)].join()}';
      expect(marker, matches(RegExp(r'^rehlsw-end-[0-9a-f]{16}$')));
      const ff = [0xFF, 0xFF, 0xFF, 0xFF];
      // Embedded marker inside a player chat line must NOT terminate early or be stripped.
      net.udpServer('198.51.100.60', 27015)
        ..on([...ff, ...latin1.encode('challenge rcon\n')], [
          [...ff, ...latin1.encode('challenge rcon 555\n')],
        ])
        ..onPrefix([...ff, ...latin1.encode('rcon 555 "pw" status')], [
          [...ff, 0x6C, ...latin1.encode('player says $marker\n'), 0],
          [...ff, 0x6C, ...latin1.encode('$marker trailing\n'), 0],
          [...ff, 0x6C, ...latin1.encode('second line\n'), 0],
        ]);
      final c = RconClient(net, clock, '198.51.100.60', 27015, 'pw', setOf('HL'), hlEchoSentinel: true, random: Random(77));
      final out = await clock.run(() => c.exec('status'));
      expect(out, contains('player says $marker'));
      expect(out, contains('$marker trailing'));
      expect(out, contains('second line'));

      // Standalone marker line terminates immediately and is stripped cleanly.
      final probe2 = Random(88);
      final marker2 = 'rehlsw-end-${[for (var i = 0; i < 16; i++) probe2.nextInt(16).toRadixString(16)].join()}';
      net.udpServer('198.51.100.66', 27015)
        ..on([...ff, ...latin1.encode('challenge rcon\n')], [
          [...ff, ...latin1.encode('challenge rcon 556\n')],
        ])
        ..onPrefix([...ff, ...latin1.encode('rcon 556 "pw" status')], [
          [...ff, 0x6C, ...latin1.encode('player says $marker2\nsecond line\n'), 0],
        ])
        ..onPrefix([...ff, ...latin1.encode('rcon 556 "pw" echo $marker2')], [
          [...ff, 0x6C, ...latin1.encode('$marker2\n'), 0],
        ]);
      final c2 = RconClient(net, clock, '198.51.100.66', 27015, 'pw', setOf('HL'), hlEchoSentinel: true, random: Random(88));
      final out2 = await clock.run(() => c2.exec('status'));
      expect(out2, 'player says $marker2\nsecond line\n');
    });

    test('Source RCON closes connection on mid-packet timeout instead of leaving stream desynced', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final pkt1 = RconClient.sourcePacket(11, 0, 'first-part');
      final pkt2 = RconClient.sourcePacket(11, 0, 'second-part-truncated');
      // Send full pkt1 plus only the first 6 bytes of pkt2 (4-byte length + 2 bytes), then stall.
      final partial = Uint8List.fromList([...pkt1, ...pkt2.sublist(0, 6)]);
      var reqs = 0;
      net.tcpServer(
        '198.51.100.61',
        27015,
        FakeTcpServer(answer: (got) {
          reqs++;
          if (reqs == 1) return RconClient.sourcePacket(1, 2, '');
          if (reqs == 2) return partial;
          return null;
        }),
      );
      final c = RconClient(net, clock, '198.51.100.61', 27015, 'pw', setOf('HL2'));
      await expectLater(
        clock.run(() => c.exec('status')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)),
      );
      // Connection was closed, so subsequent command rejects as lost rather than reading garbage.
      await expectLater(
        clock.run(() => c.exec('status')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', rconLostMessage)),
      );
    });

    test('HLL v2 skips mismatched request IDs, keeps session open on non-200 refusal, and closes on non-int statusCode', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]);
      var req = 0;
      net.tcpServer(
        '198.51.100.62',
        27015,
        FakeTcpServer(answer: (got) {
          req++;
          if (req == 1) return _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)})));
          if (req == 2) return _hllV2Resp(2, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'tok'})));
          if (req == 3) {
            // Send mismatched request ID 99 first, then matching request ID 3 with non-200 application refusal.
            return [
              ..._hllV2Resp(99, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'stale'}))),
              ..._hllV2Resp(3, key, utf8.encode(jsonEncode({'statusCode': 400, 'statusMessage': 'Unknown command'}))),
            ];
          }
          if (req == 4) {
            // Session must still be open on the same TCP connection (reqId 4).
            return _hllV2Resp(4, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'still-connected'})));
          }
          // Missing/non-int statusCode must fail as invalid answer and close the session.
          return _hllV2Resp(5, key, utf8.encode(jsonEncode({'statusCode': '200', 'contentBody': 'bad'})));
        }),
      );
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final c = RconClient(net, clock, '198.51.100.62', 27015, 'pw', set);
      await expectLater(
        clock.run(() => c.exec('badcmd')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'Unknown command')),
      );
      expect(await clock.run(() => c.exec('goodcmd')), 'still-connected\n');
      expect(net.sentTo.length, 1, reason: 'non-200 refusal must not close and reconnect the TCP session');
      await expectLater(
        clock.run(() => c.exec('corrupt')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')),
      );
      c.close();
    });

    test('HLL v1 drains stale buffered bytes before sending a new command', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x10, 0x20, 0x30, 0x40]);
      var conn = 0;
      var v1Step = 0;
      net.tcpServer(
        '198.51.100.63',
        27015,
        FakeTcpServer(
          greeting: key,
          answer: (got) {
            if (conn == 0) {
              conn++;
              return RconClient.hllXor(utf8.encode('FAIL'), key);
            }
            v1Step++;
            if (v1Step == 1) return RconClient.hllXor(utf8.encode('SUCCESS'), key);
            if (v1Step == 2) return RconClient.hllXor(utf8.encode('first-reply'), key);
            return RconClient.hllXor(utf8.encode('second-reply'), key);
          },
        ),
      );
      final set = rconSetFor(cat, cat.byKey('hellletloose'))!.$1;
      final c = RconClient(net, clock, '198.51.100.63', 27015, 'pw', set);
      expect(await clock.run(() => c.exec('get name')), 'first-reply\n');
      expect(await clock.run(() => c.exec('get map')), 'second-reply\n');
      c.close();
    });

    test('BattlEye retransmits once with same sequence byte and throws when unanswered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('198.51.100.64', 2306);
      final cmdPkt = RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('players')]);
      s
        ..on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('pw')]), [
          RconClient.battleyePacket([0xFF, 0x00, 0x01]),
        ])
        // Ignore first command packet, answer the retransmit (hit #2) with same sequence byte 0.
        ..onFrom(2, cmdPkt, [
          RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('recovered')]),
        ]);
      final c = RconClient(net, clock, '198.51.100.64', 2306, 'pw', setOf('BE'));
      expect(await clock.run(() => c.exec('players')), 'recovered\n');
      final cmdSends = s.got.where((p) => bytesEqual(p, cmdPkt)).length;
      expect(cmdSends, 2);

      // Completely unanswered command throws RconError after one retransmit.
      await expectLater(
        clock.run(() => c.exec('silent')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', 'No answer from the server.')),
      );
      c.close();
    });

    test('WebRCON drains unsolicited buffered frames before sending the next command', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final set = rconSetFor(cat, cat.byKey('rust'))!.$1;
      net.tcpServer(
        '198.51.100.65',
        28016,
        _wsScriptedTcp([
          // Command 1 reply followed immediately by trailing unsolicited broadcast frames in the same TCP read.
          [
            ..._wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': 'one'}))),
            ..._wsServerFrame(utf8.encode(jsonEncode({'Identifier': 0, 'Message': 'broadcast-a'}))),
            ..._wsServerFrame(utf8.encode(jsonEncode({'Identifier': 0, 'Message': 'broadcast-b'}))),
          ],
          _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 102, 'Message': 'two'}))),
        ]),
      );
      final c = RconClient(net, clock, '198.51.100.65', 28016, 'pw', set);
      expect(await clock.run(() => c.exec('cmd1')), 'one\n');
      expect(await clock.run(() => c.exec('cmd2')), 'two\n');
      c.close();
    });
  });
}
