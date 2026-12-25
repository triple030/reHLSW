/// Frostbite players and login, Rust ban list, WebRCON fragments (12 R2, R37, R40).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show setOf;

List<String> _fbWords(Uint8List pk) {
  final bd = ByteData.sublistView(pk);
  final count = bd.getUint32(8, Endian.little);
  final words = <String>[];
  var off = 12;
  for (var i = 0; i < count; i++) {
    final len = bd.getUint32(off, Endian.little);
    off += 4;
    words.add(utf8.decode(pk.sublist(off, off + len)));
    off += len + 1;
  }
  return words;
}

int _fbSeq(Uint8List pk) => ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;

const String _guidA = 'EA_0123456789ABCDEF0123456789ABCDEF';

FakeTcpServer _bf3Server({required List<String> Function(List<String> words) reply, List<List<String>>? seen}) => FakeTcpServer(answer: (pk) {
      final words = _fbWords(pk);
      seen?.add(words);
      return RconClient.frostbitePacket(_fbSeq(pk), reply(words), response: true);
    });

Uint8List _wsFrame(List<int> data, {int opcode = 0x01, bool fin = true}) {
  final out = BytesBuilder(copy: false)..addByte((fin ? 0x80 : 0) | opcode);
  if (data.length < 126) {
    out.addByte(data.length);
  } else if (data.length < 65536) {
    out
      ..addByte(126)
      ..addByte((data.length >> 8) & 0xFF)
      ..addByte(data.length & 0xFF);
  } else {
    final ext = ByteData(8)..setUint64(0, data.length, Endian.big);
    out
      ..addByte(127)
      ..add(ext.buffer.asUint8List());
  }
  out.add(data);
  return out.takeBytes();
}

/// The Identifier of the client's masked text frame.
int _wsIdOf(Uint8List f) {
  var len = f[1] & 0x7F, off = 2;
  if (len == 126) {
    len = (f[2] << 8) | f[3];
    off = 4;
  }
  final mask = f.sublist(off, off + 4);
  final body = [for (var i = 0; i < len; i++) f[off + 4 + i] ^ mask[i & 3]];
  return (jsonDecode(utf8.decode(body)) as Map)['Identifier'] as int;
}

List<int> _wsHandshakeFor(Uint8List req) {
  final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(req));
  final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
  return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
}

void main() {
  group('12 R37 Frostbite admin.listPlayers', () {
    test('12 R37 a Battlefield 3 player answer gives players with name and guid', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
          '127.0.0.1',
          47200,
          _bf3Server(reply: (w) {
            if (w.length == 1 && w[0] == 'login.hashed') return ['OK', '00112233'];
            if (w.isNotEmpty && w[0] == 'login.hashed') return ['OK'];
            if (w.length == 2 && w[0] == 'admin.listPlayers') {
              return [
                'OK', '9', 'name', 'guid', 'teamId', 'squadId', 'kills', 'deaths', 'score', 'rank', 'ping', '2', //
                'Alpha', _guidA, '1', '1', '10', '2', '300', '12', '45', //
                'Bravo', '', '2', '0', '0', '0', '0', '0', '80',
              ];
            }
            return ['OK'];
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 47200, 'pw', setOf('BF3', cmd: {'listplayers': 'admin.listPlayers all'}));
      final ps = await clock.run(cl.players);
      cl.close();
      expect(ps.map((p) => p.name).toList(), ['Alpha', 'Bravo']);
      expect(ps.map((p) => p.id).toList(), [_guidA, '']);
      expect(ps.map((p) => p.ping).toList(), ['45', '80']);
    });

    test('12 R37 a Bad Company 2 answer with the clan tag first reads by the field names', () {
      final text = ['6', 'clanTag', 'name', 'guid', 'teamId', 'squadId', 'ping', '1', 'TAG', 'Charlie', _guidA, '1', '0', '60', ''].join('\n');
      final ps = parseRconPlayers(text);
      expect(ps.map((p) => p.name).toList(), ['Charlie']);
      expect(ps.single.id, _guidA);
      expect(ps.single.ping, '60');
    });

    test('12 R37 a player count beyond the words reads only the players that are there', () {
      final text = ['2', 'name', 'guid', '9999', 'A', 'g1', 'B', 'g2', 'C'].join('\n');
      expect(parseRconPlayers(text).map((p) => p.name).toList(), ['A', 'B']);
    });
  });

  group('12 R2 Frostbite login', () {
    test('12 R2 an unknown answer to login.hashed never sends the password in plain text', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final seen = <List<String>>[];
      net.tcpServer('127.0.0.1', 47200, _bf3Server(seen: seen, reply: (w) => w[0] == 'login.hashed' ? ['InvalidArguments'] : ['OK']));
      final cl = RconClient(net, clock, '127.0.0.1', 47200, 'secret', setOf('BF3'));
      await expectLater(clock.run(cl.connect), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')));
      cl.close();
      expect(seen.any((w) => w.isNotEmpty && w[0] == 'login.plainText'), isFalse);
      expect(seen.any((w) => w.contains('secret')), isFalse);
    });

    test('12 R2 a server that does not know login.hashed gets the plain text login', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final seen = <List<String>>[];
      net.tcpServer(
          '127.0.0.1',
          47200,
          _bf3Server(
              seen: seen,
              reply: (w) => switch (w[0]) {
                    'login.hashed' => ['UnknownCommand'],
                    'login.plainText' => [w.length == 2 && w[1] == 'secret' ? 'OK' : 'InvalidPassword'],
                    _ => ['OK', 'up'],
                  }));
      final cl = RconClient(net, clock, '127.0.0.1', 47200, 'secret', setOf('BF3', cmd: {'listplayers': 'serverInfo'}));
      expect(await clock.run(cl.connect), 'up\n');
      cl.close();
      expect(seen.any((w) => w.isNotEmpty && w[0] == 'login.plainText'), isTrue);
    });
  });

  group('12 R40 Rust banlistex', () {
    test('12 R40 SteamID64 lines are bans, other ban lists read as before', () {
      final bans = parseRconBans('1 76561198000000000 "Some One" "cheating" -1\n2 76561198000000001 "Other" "" -1\n', 'ID');
      expect(bans.map((x) => x.value).toList(), ['76561198000000000', '76561198000000001']);
      expect(bans.first.info, '"Some One" "cheating" -1');
      final hl = parseRconBans('ID filter list: 2 entries\n1 STEAM_0:1:123 : permanent\n2 [U:1:456] : 10.000 min\n', 'ID');
      expect(hl.map((x) => x.value).toList(), ['STEAM_0:1:123', '[U:1:456]']);
      expect(parseRconBans('12345678901234567890123\n', 'ID'), isEmpty);
    });
  });

  group('12 R2 WebRCON fragments', () {
    final set = rconSetFor(shippedCatalog(), shippedCatalog().byKey('rust'))!.$1;

    test('12 R2 a message in fragments with a ping between them is one answer', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var n = 0;
      net.tcpServer(
          '127.0.0.1',
          28016,
          FakeTcpServer(answer: (got) {
            n++;
            if (n == 1) return _wsHandshakeFor(got);
            if (n == 2) {
              final msg = utf8.encode(jsonEncode({'Identifier': _wsIdOf(got), 'Message': 'hostname: Rust LAN', 'Type': 'Generic'}));
              final cut = msg.length ~/ 2;
              return [
                ..._wsFrame(msg.sublist(0, cut), fin: false),
                ..._wsFrame(utf8.encode('hb'), opcode: 0x09),
                ..._wsFrame(msg.sublist(cut), opcode: 0x00),
              ];
            }
            return null;
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 28016, 'pw', set);
      expect(await clock.run(() => cl.exec('status')), startsWith('hostname: Rust LAN'));
      cl.close();
    });

    test('12 R2 fragments over 1 MB together are refused before the message ends', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var n = 0;
      net.tcpServer(
          '127.0.0.1',
          28016,
          FakeTcpServer(answer: (got) {
            n++;
            if (n == 1) return _wsHandshakeFor(got);
            if (n == 2) {
              final part = List<int>.filled(600 * 1024, 0x20);
              return [..._wsFrame(part, fin: false), ..._wsFrame(part, opcode: 0x00, fin: false)];
            }
            return null;
          }));
      final cl = RconClient(net, clock, '127.0.0.1', 28016, 'pw', set);
      await expectLater(clock.run(() => cl.exec('status')), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Invalid answer from the server.')));
      cl.close();
    });
  });
}
