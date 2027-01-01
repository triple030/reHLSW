// RconController UI/state and error-path tests for modern protocols (HLL, WEBRCON, BE, BF3, GBX).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

ListRow _row(String name, String host, int port, String game) =>
    ListRow(rec(name, host, port, game: game), query: Endpoint(host, port));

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

List<int> _wsAcceptHandshake(Uint8List req) {
  final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(latin1.decode(req));
  final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
  return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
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

Uint8List _gbxGreeting() {
  final out = Uint8List(4 + trackmaniaHandshake.length);
  ByteData.sublistView(out, 0, 4).setUint32(0, trackmaniaHandshake.length, Endian.little);
  out.setRange(4, out.length, ascii.encode(trackmaniaHandshake));
  return out;
}

int _gbxHandleOf(Uint8List pkt) => ByteData.sublistView(pkt, 4, 8).getUint32(0, Endian.little);

int _bf3SeqOf(Uint8List pkt) => ByteData.sublistView(pkt, 0, 4).getUint32(0, Endian.little) & 0x3FFFFFFF;

List<String> _bf3WordsOf(Uint8List pkt) {
  final bd = ByteData.sublistView(pkt);
  final count = bd.getUint32(8, Endian.little);
  final words = <String>[];
  var off = 12;
  for (var i = 0; i < count; i++) {
    final len = bd.getUint32(off, Endian.little);
    off += 4;
    words.add(utf8.decode(pkt.sublist(off, off + len)));
    off += len + 1;
  }
  return words;
}

/// A controllable fake RconLink for deterministic mid-handshake cancellation tests.
class _HeldLink implements RconLink {
  _HeldLink(this.protocol);
  @override
  final String protocol;
  @override
  bool get hasKickChange => false;
  @override
  bool get canLog => false;
  @override
  void Function(String dir, String text)? traffic;

  final Completer<String> connectCompleter = Completer<String>();
  bool closed = false;

  @override
  Future<String> connect() => connectCompleter.future;
  @override
  Future<String> exec(String command) async => 'OK';
  @override
  Future<String> version() async => '';
  @override
  Future<List<RconPlayer>> players() async => const [];
  @override
  Future<List<(String, String)>> mapFiles() async => const [];
  @override
  Future<List<RconBan>> bans() async => const [];
  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) async => '';
  @override
  Future<String> say(String text) async => '';
  @override
  Future<String> ban(RconPlayer p, int minutes) async => '';
  @override
  Future<String> unban(RconBan b) async => '';
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) async => '';
  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async => '';
  @override
  Future<void> stopLog() async {}
  @override
  void close() => closed = true;
}

/// Network wrapper that can inject a transport error on a specific UDP send count (for BE connection loss).
class _DroppingUdpNet implements Network {
  _DroppingUdpNet(this.inner, {required this.failAfterSends});
  final FakeNetwork inner;
  final int failAfterSends;
  int _sends = 0;

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => inner.tcp(host, port, timeoutMs);
  @override
  Future<BulkUdp?> bulkUdp() => inner.bulkUdp();
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) async {
    final u = await inner.udp(host, port);
    return u == null ? null : _DroppingUdpLink(u, this);
  }
}

class _DroppingUdpLink implements UdpLink {
  _DroppingUdpLink(this.inner, this.owner);
  final UdpLink inner;
  final _DroppingUdpNet owner;

  @override
  Future<void> send(List<int> b) async {
    owner._sends++;
    if (owner._sends > owner.failAfterSends) {
      throw StateError('udp socket dropped');
    }
    return inner.send(b);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) => inner.receive(timeoutMs);

  @override
  void close() => inner.close();
}

void main() {
  group('Default extra-port prefill, validation, and persistence per modern protocol', () {
    test('prefills protocol default port, validates bad ports, and persists custom port per server for HLL, WEBRCON, BE, BF3, GBX', () async {
      final store = MemStore();
      final opened = <String>[];
      final c = RconController(
        catalog: catalog,
        store: store,
        open: (host, port, pw, set, {user = ''}) {
          opened.add('${set.protocol}:$host:$port');
          return _HeldLink(set.protocol)..connectCompleter.complete('');
        },
      );
      addTearDown(c.dispose);

      const cases = <(String, String, int, int, String)>[
        ('Hell Let Loose', 'HLL', 7777, 27015, '27025'),
        ('Rust', 'WEBRCON', 28015, 28016, '28099'),
        ('Arma 3', 'BE', 2302, 2306, '2316'),
        ('Battlefield 3', 'BF3', 25200, 47200, '47210'),
        ('Battlefield: Bad Company 2', 'BF3', 19567, 48888, '48899'),
        ('TrackMania Nations Forever', 'GBX', 2350, 5000, '5005'),
      ];

      // 1. Follow each game: verify default extra port, needsPort, needsUser, and custom port persistence.
      for (var i = 0; i < cases.length; i++) {
        final (game, proto, gamePort, defPort, customPort) = cases[i];
        final host = '198.51.100.${i + 1}';
        c.follow(_row(game, host, gamePort, game));
        expect(c.protocol, proto, reason: game);
        expect(c.needsPort, isTrue, reason: game);
        expect(c.needsUser, isFalse, reason: game);
        expect(c.rconPort, '$defPort', reason: game);

        // Invalid ports are rejected without calling open().
        c.password = 'secret';
        for (final bad in const ['0', '65536', 'abc', '']) {
          c.rconPort = bad;
          final before = opened.length;
          await c.connect();
          expect(c.state, RconState.off, reason: '$game bad port $bad');
          expect(c.status, 'Rcon port: a number from 1 to 65535.', reason: '$game bad port $bad');
          expect(c.statusBad, isTrue, reason: '$game bad port $bad');
          expect(opened.length, before, reason: '$game bad port $bad');
        }

        // Valid custom port connects and persists under rconport.<host>_<gamePort>.
        c.rconPort = customPort;
        await c.connect();
        expect(c.state, RconState.connected, reason: game);
        expect(opened.last, '$proto:$host:$customPort', reason: game);
        expect(store.data['rconport.${host}_$gamePort'], customPort, reason: game);
        c.disconnect();
      }

      // 2. Switching to a brand-new server resets to that protocol's default port; switching back restores persisted custom ports.
      c.follow(_row('Fresh Rust', '203.0.113.99', 28015, 'Rust'));
      expect(c.rconPort, '28016');

      for (var i = 0; i < cases.length; i++) {
        final (game, _, gamePort, _, customPort) = cases[i];
        final host = '198.51.100.${i + 1}';
        c.follow(_row(game, host, gamePort, game));
        expect(c.rconPort, customPort, reason: 'persisted port restored for $game');
      }
    });
  });

  group('Disconnect, server switch, and dispose mid-handshake', () {
    test('disconnect() while connecting cancels handshake cleanly and ignores late success or error for all 5 modern protocols', () async {
      const games = <(String, String)>[
        ('Hell Let Loose', 'HLL'),
        ('Rust', 'WEBRCON'),
        ('Arma 3', 'BE'),
        ('Battlefield 3', 'BF3'),
        ('TrackMania Nations Forever', 'GBX'),
      ];

      for (final (game, proto) in games) {
        final store = MemStore();
        final created = <_HeldLink>[];
        final c = RconController(
          catalog: catalog,
          store: store,
          open: (host, port, pw, set, {user = ''}) {
            final l = _HeldLink(set.protocol);
            created.add(l);
            return l;
          },
        );
        c.follow(_row(game, '198.51.100.10', 27000, game));
        c
          ..password = 'secret'
          ..remember = true;

        // 1. Late success after disconnect() must be dropped.
        final pending1 = c.connect();
        expect(c.state, RconState.connecting, reason: proto);
        expect(c.busy, isTrue, reason: proto);
        expect(c.status, 'Connecting ...', reason: proto);

        c.disconnect();
        expect(c.state, RconState.off, reason: proto);
        expect(c.busy, isFalse, reason: proto);
        expect(c.status, '', reason: proto);
        expect(c.statusBad, isFalse, reason: proto);
        expect(created.last.closed, isTrue, reason: proto);

        created.last.connectCompleter.complete('late player output');
        await pending1;
        expect(c.state, RconState.off, reason: proto);
        expect(c.busy, isFalse, reason: proto);
        expect(c.status, '', reason: proto);
        expect(store.data, isEmpty, reason: 'cancelled handshake must not persist credentials for $proto');

        // 2. Late error after disconnect() must not overwrite clean idle status.
        final pending2 = c.connect();
        expect(c.state, RconState.connecting, reason: proto);
        c.disconnect();
        created.last.connectCompleter.completeError(const RconError('Wrong Rcon password.'));
        await pending2;
        expect(c.state, RconState.off, reason: proto);
        expect(c.busy, isFalse, reason: proto);
        expect(c.status, '', reason: proto);
        expect(c.statusBad, isFalse, reason: proto);

        // 3. Switching server via follow() mid-handshake aborts first attempt cleanly.
        final pending3 = c.connect();
        final link3 = created.last;
        c.follow(_row('Other', '198.51.100.11', 27001, 'Rust'));
        expect(link3.closed, isTrue, reason: proto);
        expect(c.state, RconState.off, reason: proto);
        expect(c.rconPort, '28016', reason: proto);
        link3.connectCompleter.complete('ignored');
        await pending3;
        expect(c.state, RconState.off, reason: proto);

        // 4. dispose() mid-handshake closes link cleanly without throwing when completer finishes later.
        c.password = 'secret';
        final pending4 = c.connect();
        final link4 = created.last;
        c.dispose();
        expect(link4.closed, isTrue, reason: proto);
        link4.connectCompleter.complete('after dispose');
        await pending4;
      }
    });
  });

  group('Mid-command connection loss surfaced cleanly to UI status', () {
    test('HLL v2 TCP EOF mid-command disconnects and surfaces rconLostMessage', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);
      var req = 0;
      net.tcpServer(
        '198.51.100.20',
        27015,
        FakeTcpServer(
          answer: (_) {
            req++;
            if (req == 1) return _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)})));
            if (req == 2) return _hllV2Resp(2, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'tok'})));
            if (req == 3) return _hllV2Resp(3, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': '[]'})));
            return const <int>[]; // EOF mid-command
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('HLL', '198.51.100.20', 7777, 'Hell Let Loose'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);

      await clock.run(() => c.send('broadcast hello'));
      expect(c.state, RconState.off);
      expect(c.busy, isFalse);
      expect(c.status, rconLostMessage);
      expect(c.statusBad, isTrue);
      expect(c.console.lines, contains(rconLostMessage));
    });

    test('WEBRCON WebSocket close frame mid-command disconnects and surfaces rconLostMessage', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var req = 0;
      net.tcpServer(
        '198.51.100.21',
        28016,
        FakeTcpServer(
          answer: (got) {
            req++;
            if (req == 1) {
              return _wsAcceptHandshake(got);
            }
            if (req == 2) {
              return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '[]'})));
            }
            return _wsServerFrame(const <int>[0x03, 0xE8], opcode: 0x08);
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('Rust', '198.51.100.21', 28015, 'Rust'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);

      await clock.run(() => c.send('status'));
      expect(c.state, RconState.off);
      expect(c.busy, isFalse);
      expect(c.status, rconLostMessage);
      expect(c.statusBad, isTrue);
      expect(c.console.lines, contains(rconLostMessage));
    });

    test('BattlEye UDP transport error mid-command disconnects and surfaces rconLostMessage', () async {
      final clock = FakeClock();
      final fake = FakeNetwork(clock);
      final s = fake.udpServer('198.51.100.22', 2306);
      s.on(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode('pw')]), [
        RconClient.battleyePacket([0xFF, 0x00, 0x01]),
      ]);
      s.on(RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('players')]), [
        RconClient.battleyePacket([0xFF, 0x01, 0, ...utf8.encode('Players on server:\n')]),
      ]);
      final dropNet = _DroppingUdpNet(fake, failAfterSends: 2);
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(dropNet, clock, host, port, pw, set)),
      )..follow(_row('Arma', '198.51.100.22', 2302, 'Arma 3'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);

      await clock.run(() => c.send('admins'));
      expect(c.state, RconState.off);
      expect(c.busy, isFalse);
      expect(c.status, rconLostMessage);
      expect(c.statusBad, isTrue);
      expect(c.console.lines, contains(rconLostMessage));
    });

    test('BF3 Frostbite TCP EOF mid-command disconnects and surfaces rconLostMessage', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      const saltHex = '00112233445566778899AABBCCDDEEFF';
      final saltBytes = [for (var i = 0; i < saltHex.length; i += 2) int.parse(saltHex.substring(i, i + 2), radix: 16)];
      final expectedHash = hexOf(md5([...saltBytes, ...utf8.encode('pw')])).toUpperCase();

      var serverDead = false;
      net.tcpServer(
        '198.51.100.23',
        47200,
        FakeTcpServer(
          answer: (pkt) {
            if (serverDead) return const <int>[];
            final seq = _bf3SeqOf(pkt);
            final words = _bf3WordsOf(pkt);
            if (words.length == 1 && words[0] == 'login.hashed') return RconClient.frostbitePacket(seq, ['OK', saltHex], response: true);
            if (words.length == 2 && words[0] == 'login.hashed') {
              return RconClient.frostbitePacket(seq, [words[1] == expectedHash ? 'OK' : 'InvalidPasswordHash'], response: true);
            }
            if (words.isNotEmpty && words[0] == 'admin.listPlayers') {
              return RconClient.frostbitePacket(seq, ['OK', '0'], response: true);
            }
            serverDead = true;
            return const <int>[]; // EOF on next command and reconnect attempt
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('BF3', '198.51.100.23', 25200, 'Battlefield 3'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);

      await clock.run(() => c.send('serverInfo'));
      expect(c.state, RconState.off);
      expect(c.busy, isFalse);
      expect(c.status, rconLostMessage);
      expect(c.statusBad, isTrue);
      expect(c.console.lines, contains(rconLostMessage));
    });

    test('GBX TCP EOF mid-command disconnects and surfaces rconLostMessage', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var req = 0;
      net.tcpServer(
        '198.51.100.24',
        5000,
        FakeTcpServer(
          greeting: _gbxGreeting(),
          answer: (pkt) {
            req++;
            final handle = _gbxHandleOf(pkt);
            if (req == 1) {
              return gbxFramePacket(
                handle,
                '<?xml version="1.0"?><methodResponse><params><param><value><boolean>1</boolean></value></param></params></methodResponse>',
              );
            }
            if (req == 2) {
              return gbxFramePacket(
                handle,
                '<?xml version="1.0"?><methodResponse><params><param><value><array><data></data></array></value></param></params></methodResponse>',
              );
            }
            return const <int>[]; // EOF mid-command
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('TMNF', '198.51.100.24', 2350, 'TrackMania Nations Forever'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);

      await clock.run(() => c.send('GetStatus'));
      expect(c.state, RconState.off);
      expect(c.busy, isFalse);
      expect(c.status, rconLostMessage);
      expect(c.statusBad, isTrue);
      expect(c.console.lines, contains(rconLostMessage));
    });
  });

  group('Malformed JSON/XML and framed replies handled without uncaught exceptions', () {
    test('HLL malformed JSON on login, mid-command, and malformed result payload are handled safely', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final key = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]);

      // 1. Malformed JSON on login.
      net.tcpServer(
        '198.51.100.30',
        27015,
        FakeTcpServer(answer: (_) => _hllV2Resp(1, const [], utf8.encode('{broken json'))),
      );
      final c1 = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('HLL BadLogin', '198.51.100.30', 7777, 'Hell Let Loose'));
      addTearDown(c1.dispose);
      c1.password = 'pw';
      await clock.run(c1.connect);
      expect(c1.state, RconState.off);
      expect(c1.busy, isFalse);
      expect(c1.status, 'Invalid answer from the server.');
      expect(c1.statusBad, isTrue);

      // 2. Valid login + malformed result body for players/maps/bans + malformed JSON envelope mid-command.
      var req = 0;
      net.tcpServer(
        '198.51.100.31',
        27015,
        FakeTcpServer(
          answer: (_) {
            req++;
            if (req == 1) return _hllV2Resp(1, const [], utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': base64Encode(key)})));
            if (req == 2) return _hllV2Resp(2, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': 'tok'})));
            if (req == 3) return _hllV2Resp(3, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': '{not-valid-players-json'})));
            if (req == 4) return _hllV2Resp(4, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': '[broken-maps'})));
            if (req == 5) return _hllV2Resp(5, key, utf8.encode(jsonEncode({'statusCode': 200, 'contentBody': '{broken-bans'})));
            return _hllV2Resp(req, key, utf8.encode('[1, 2, 3]')); // non-object JSON envelope
          },
        ),
      );
      final c2 = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('HLL BadCmd', '198.51.100.31', 7777, 'Hell Let Loose'));
      addTearDown(c2.dispose);
      c2.password = 'pw';
      await clock.run(c2.connect);
      expect(c2.state, RconState.connected);
      expect(c2.players, isEmpty);

      await clock.run(c2.loadMaps);
      expect(c2.maps, isEmpty);
      expect(c2.mapsHint, noMapsText);

      await clock.run(c2.loadBans);
      expect(c2.bans, isEmpty);
      expect(c2.bansHint, noBansText);

      await clock.run(() => c2.send('get status'));
      expect(c2.busy, isFalse);
      expect(c2.status, 'Invalid answer from the server.');
      expect(c2.statusBad, isTrue);
    });

    test('WEBRCON malformed JSON frames and malformed Message payloads do not throw', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var req = 0;
      net.tcpServer(
        '198.51.100.32',
        28016,
        FakeTcpServer(
          answer: (got) {
            req++;
            if (req == 1) {
              return _wsAcceptHandshake(got);
            }
            if (req == 2) {
              // Valid WebRCON JSON frame, but Message contains broken JSON for playerlist.
              return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '{broken_player_json'})));
            }
            if (req == 3) {
              // Malformed JSON at frame level.
              return _wsServerFrame(utf8.encode('{not valid json'));
            }
            return _wsServerFrame(utf8.encode('42'));
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('Rust Malformed', '198.51.100.32', 28015, 'Rust'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);
      expect(c.players, isEmpty);

      await clock.run(() => c.send('status'));
      expect(c.busy, isFalse);
      expect(c.status, 'Invalid answer from the server.');
      expect(c.statusBad, isTrue);
    });

    test('GBX malformed XML-RPC replies and fault responses do not throw', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);

      // 1. Malformed XML during Authenticate login.
      net.tcpServer(
        '198.51.100.33',
        5000,
        FakeTcpServer(
          greeting: _gbxGreeting(),
          answer: (pkt) => gbxFramePacket(_gbxHandleOf(pkt), '<methodResponse><broken'),
        ),
      );
      final c1 = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('TMNF BadXmlLogin', '198.51.100.33', 2350, 'TrackMania Nations Forever'));
      addTearDown(c1.dispose);
      c1.password = 'pw';
      await clock.run(c1.connect);
      expect(c1.state, RconState.off);
      expect(c1.busy, isFalse);
      expect(c1.status, 'Invalid answer from the server.');
      expect(c1.statusBad, isTrue);

      // 2. Valid login, then XML-RPC <fault> followed by broken XML mid-command.
      var req = 0;
      net.tcpServer(
        '198.51.100.34',
        5000,
        FakeTcpServer(
          greeting: _gbxGreeting(),
          answer: (pkt) {
            req++;
            final h = _gbxHandleOf(pkt);
            if (req == 1) {
              return gbxFramePacket(
                h,
                '<?xml version="1.0"?><methodResponse><params><param><value><boolean>1</boolean></value></param></params></methodResponse>',
              );
            }
            if (req == 2) {
              return gbxFramePacket(
                h,
                '<?xml version="1.0"?><methodResponse><params><param><value><array><data></data></array></value></param></params></methodResponse>',
              );
            }
            if (req == 3) {
              return gbxFramePacket(
                h,
                '<?xml version="1.0"?><methodResponse><fault><value><struct>'
                '<member><name>faultCode</name><value><int>-506</int></value></member>'
                '<member><name>faultString</name><value><string>Unknown method</string></value></member>'
                '</struct></value></fault></methodResponse>',
              );
            }
            return gbxFramePacket(h, '<<<not xml at all>>>');
          },
        ),
      );
      final c2 = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('TMNF FaultAndBadXml', '198.51.100.34', 2350, 'TrackMania Nations Forever'));
      addTearDown(c2.dispose);
      c2.password = 'pw';
      await clock.run(c2.connect);
      expect(c2.state, RconState.connected);

      await clock.run(() => c2.send('NoSuchMethod'));
      expect(c2.state, RconState.connected);
      expect(c2.console.lines.any((l) => l.contains('Unknown method')), isTrue);

      await clock.run(() => c2.send('GetStatus'));
      expect(c2.busy, isFalse);
      expect(c2.status, 'Invalid answer from the server.');
      expect(c2.statusBad, isTrue);
    });

    test('BF3 malformed Frostbite frame and BE corrupted UDP packets surface clean status without throwing', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);

      // 1. BF3 invalid frame header (total < 12) on login.
      final badBf3Hdr = Uint8List(12);
      ByteData.sublistView(badBf3Hdr)
        ..setUint32(0, 0x40000001, Endian.little)
        ..setUint32(4, 4, Endian.little)
        ..setUint32(8, 0, Endian.little);
      net.tcpServer('198.51.100.35', 47200, FakeTcpServer(answer: (_) => badBf3Hdr));
      final cBf3 = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('BF3 BadFrame', '198.51.100.35', 25200, 'Battlefield 3'));
      addTearDown(cBf3.dispose);
      cBf3.password = 'pw';
      await clock.run(cBf3.connect);
      expect(cBf3.state, RconState.off);
      expect(cBf3.busy, isFalse);
      expect(cBf3.status, 'Invalid answer from the server.');
      expect(cBf3.statusBad, isTrue);

      // 2. BattlEye corrupted CRC32 / truncated UDP reply on login -> times out cleanly without uncaught exception.
      final badBe = Uint8List.fromList([0x42, 0x45, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x01]);
      net.udpServer('198.51.100.36', 2306).onPrefix([0x42, 0x45], [badBe, [0x42, 0x45]]);
      final cBe = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('BE BadCrc', '198.51.100.36', 2302, 'Arma 3'));
      addTearDown(cBe.dispose);
      cBe.password = 'pw';
      await clock.run(cBe.connect);
      expect(cBe.state, RconState.off);
      expect(cBe.busy, isFalse);
      expect(cBe.status, 'The server did not answer the login.');
      expect(cBe.statusBad, isTrue);
    });
  });

  group('Auto-reconnect on dropped TCP/WebSocket RCON connection', () {
    test('WEBRCON auto-reconnects once on dropped socket, retries command, and stays connected', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var req = 0;
      net.tcpServer(
        '198.51.100.40',
        28016,
        FakeTcpServer(
          answer: (got) {
            req++;
            // Connection 1: HTTP upgrade, playerlist, then close frame on first `say hello`.
            if (req == 1) {
              return _wsAcceptHandshake(got);
            }
            if (req == 2) {
              return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '[]'})));
            }
            if (req == 3) {
              return _wsServerFrame(const <int>[0x03, 0xE8], opcode: 0x08);
            }
            // Connection 2 (auto-reconnect): HTTP upgrade, connect playerlist, then retried `say hello` succeeds!
            if (req == 4) {
              return _wsAcceptHandshake(got);
            }
            if (req == 5) {
              return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '[]'})));
            }
            return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 102, 'Message': '[]'})));
          },
        ),
      );
      var opens = 0;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) {
          opens++;
          return CoreRconLink(RconClient(net, clock, host, port, pw, set));
        },
      )..follow(_row('Rust', '198.51.100.40', 28015, 'Rust'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);
      expect(opens, 1);

      await clock.run(c.loadPlayers);
      expect(opens, 2, reason: 'auto-reconnected exactly once on idempotent read');
      expect(c.state, RconState.connected);
      expect(c.busy, isFalse);
      expect(c.statusBad, isFalse);
      expect(c.console.lines, contains('Connection lost, reconnecting ...'));
      expect(c.console.lines, contains('Reconnected.'));
    });

    test('WEBRCON auto-reconnects on dropped mutating command without blind-retrying it', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var req = 0;
      net.tcpServer(
        '198.51.100.40',
        28016,
        FakeTcpServer(
          answer: (got) {
            req++;
            if (req == 1) {
              return _wsAcceptHandshake(got);
            }
            if (req == 2) {
              return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '[]'})));
            }
            if (req == 3) {
              return _wsServerFrame(const <int>[0x03, 0xE8], opcode: 0x08);
            }
            if (req == 4) {
              return _wsAcceptHandshake(got);
            }
            return _wsServerFrame(utf8.encode(jsonEncode({'Identifier': 101, 'Message': '[]'})));
          },
        ),
      );
      var opens = 0;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) {
          opens++;
          return CoreRconLink(RconClient(net, clock, host, port, pw, set));
        },
      )..follow(_row('Rust', '198.51.100.40', 28015, 'Rust'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);
      expect(opens, 1);

      await clock.run(() => c.send('say hello'));
      expect(opens, 2, reason: 'auto-reconnected once');
      expect(c.state, RconState.connected);
      expect(c.busy, isFalse);
      expect(c.statusBad, isTrue);
      expect(c.status, 'Connection lost, reconnected. Command may have already run.');
      expect(req, 5, reason: 'mutating command was not blindly re-sent after reconnect');
    });

    test('Source TCP auto-reconnect does not retry on wrong-password auth failure and caps retries at 1', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var authCalls = 0;
      net.tcpServer(
        '198.51.100.41',
        27015,
        FakeTcpServer(
          answer: (pk) {
            final bd = ByteData.sublistView(pk);
            final id = bd.getInt32(4, Endian.little);
            final type = bd.getInt32(8, Endian.little);
            if (type == 3) {
              authCalls++;
              // First login succeeds; after drop, server password changed -> reject with -1.
              return RconClient.sourcePacket(authCalls == 1 ? id : -1, 2, '');
            }
            if (type == 2) {
              final cmd = utf8.decode(pk.sublist(12, pk.length - 2));
              if (cmd == 'status' || cmd == 'version') {
                return [...RconClient.sourcePacket(id, 0, 'hostname: Src\n'), ...RconClient.sourcePacket(id + 1, 0, '')];
              }
              return const <int>[]; // Drop connection on next command.
            }
            return null;
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('CS2', '198.51.100.41', 27015, 'Counter-Strike 2'));
      addTearDown(c.dispose);
      c.password = 'pw';

      await clock.run(c.connect);
      expect(c.state, RconState.connected);
      expect(authCalls, 1);

      await clock.run(() => c.send('say hi'));
      expect(authCalls, 2, reason: 'tried reconnect once and stopped on auth failure');
      expect(c.state, RconState.off);
      expect(c.status, 'Wrong Rcon password.');
      expect(c.statusBad, isTrue);
    });

    test('H1: Frostbite controller reports error when banList.add or mapList.runNextRound is rejected', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final seen = <List<String>>[];
      const eaGuid = 'EA_0123456789ABCDEF0123456789ABCDEF';
      net.tcpServer(
        '198.51.100.42',
        47200,
        FakeTcpServer(
          answer: (pk) {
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
            seen.add(words);
            if (words[0] == 'login.hashed' && words.length == 1) {
              return RconClient.frostbitePacket(seq, ['OK', '0011'], response: true);
            }
            if (words[0] == 'admin.listPlayers') {
              return RconClient.frostbitePacket(
                seq,
                ['OK', '3', 'name', 'guid', 'ping', '1', 'Alpha', eaGuid, '30'],
                response: true,
              );
            }
            if (words[0] == 'banList.add') {
              return RconClient.frostbitePacket(seq, ['InvalidArguments'], response: true);
            }
            if (words[0] == 'mapList.runNextRound') {
              return RconClient.frostbitePacket(seq, ['CommandIsReadOnly'], response: true);
            }
            return RconClient.frostbitePacket(seq, ['OK'], response: true);
          },
        ),
      );
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set)),
      )..follow(_row('BF3', '198.51.100.42', 25200, 'Battlefield 3'));
      addTearDown(c.dispose);
      c.password = 'pw';
      await clock.run(c.connect);
      expect(c.players, hasLength(1));

      await clock.run(() => c.banPlayers(c.players, 60, byIp: false, kick: true));
      expect(c.statusBad, isTrue);
      expect(c.status, contains('InvalidArguments'));
      expect(seen.where((w) => w[0] == 'admin.kickPlayer'), isEmpty);
      expect(c.console.lines.any((l) => l.contains('Banned Alpha')), isFalse);

      await clock.run(() => c.changeLevel('0'));
      expect(c.statusBad, isTrue);
      expect(c.status, contains('CommandIsReadOnly'));
      expect(c.status, isNot(contains('Level changed')));
    });
  });
}
