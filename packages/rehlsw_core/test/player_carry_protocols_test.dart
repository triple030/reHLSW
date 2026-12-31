import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:test/test.dart';

import 'budget_test.dart' show ff4;

Uint8List _sampInfo(String host, int port, {int players = 2, int max = 200, String mode = 'Freeroam'}) {
  final ip = host.split('.').map(int.parse).toList();
  final name = latin1.encode('SA-MP Test');
  final gm = latin1.encode(mode);
  final lang = latin1.encode('English');
  final b = BytesBuilder()
    ..add(latin1.encode('SAMP'))
    ..add(ip)
    ..addByte(port & 0xFF)
    ..addByte((port >> 8) & 0xFF)
    ..addByte(0x69)
    ..addByte(0)
    ..addByte(players & 0xFF)
    ..addByte((players >> 8) & 0xFF)
    ..addByte(max & 0xFF)
    ..addByte((max >> 8) & 0xFF)
    ..add(le32(name.length))
    ..add(name)
    ..add(le32(gm.length))
    ..add(gm)
    ..add(le32(lang.length))
    ..add(lang);
  return b.takeBytes();
}

Uint8List _sampPlayers(String host, int port, List<String> names) {
  final ip = host.split('.').map(int.parse).toList();
  final b = BytesBuilder()
    ..add(latin1.encode('SAMP'))
    ..add(ip)
    ..addByte(port & 0xFF)
    ..addByte((port >> 8) & 0xFF)
    ..addByte(0x64)
    ..addByte(names.length & 0xFF)
    ..addByte((names.length >> 8) & 0xFF);
  for (var i = 0; i < names.length; i++) {
    final nm = latin1.encode(names[i]);
    b
      ..addByte(i)
      ..addByte(nm.length)
      ..add(nm)
      ..add(le32(10 + i))
      ..add(le32(40));
  }
  return b.takeBytes();
}

Uint8List _mcVarInt(int v) {
  final out = <int>[];
  var x = v;
  do {
    var b = x & 0x7F;
    x >>>= 7;
    if (x != 0) b |= 0x80;
    out.add(b);
  } while (x != 0);
  return Uint8List.fromList(out);
}

Uint8List _mcStatusPacket(Map<String, Object?> doc) {
  final jsonBytes = utf8.encode(jsonEncode(doc));
  final payload = BytesBuilder()
    ..addByte(0x00)
    ..add(_mcVarInt(jsonBytes.length))
    ..add(jsonBytes);
  final body = payload.takeBytes();
  return Uint8List.fromList([..._mcVarInt(body.length), ...body]);
}

class _OneShotTcp extends TcpLink {
  _OneShotTcp(this._data);
  final Uint8List _data;
  var _sent = false;
  var _closed = false;

  @override
  Future<void> write(List<int> data) async {}

  @override
  Future<Uint8List?> read(int maxBytes, int timeoutMs) async {
    if (_closed || _sent) return null;
    _sent = true;
    return _data;
  }

  @override
  void close() => _closed = true;
}

class _McTcpNet extends FakeNetwork {
  _McTcpNet(super.clock, this._nextPacket);
  final Uint8List Function() _nextPacket;

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => _OneShotTcp(_nextPacket());
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));

  test('SA-MP sets playersReceived for empty and <=100 lists, and ServerTracker expires stale players when >100', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    final samp = cat.byKey('samp') ?? const GameDef(key: 'samp', name: 'SA-MP', family: 'samp');
    const host = '198.51.100.80';
    const port = 7777;

    final emptyNet = FakeNetwork(clock, replyDelayMs: 10);
    emptyNet.udpServer(host, port).onPrefix(sampPacket(host, port, 0x69), [_sampInfo(host, port, players: 0)]);
    final emptyRes = await clock.run(() => Queries(QueryEnv(catalog: cat, net: emptyNet, clock: clock)).live(samp, host, port));
    expect(emptyRes.playersReceived, isTrue);
    expect(emptyRes.players, isEmpty);

    // Tick 1: 2 players (playersReceived = true). Ticks 2-5: 105 players (SA-MP omits opcode d, playersReceived = false).
    net.udpServer(host, port)
      ..onTurns(sampPacket(host, port, 0x69), [
        _sampInfo(host, port, players: 2),
        _sampInfo(host, port, players: 105),
        _sampInfo(host, port, players: 105),
        _sampInfo(host, port, players: 105),
        _sampInfo(host, port, players: 105),
      ])
      ..onPrefix(sampPacket(host, port, 0x64), [_sampPlayers(host, port, ['CJ', 'Sweet'])]);

    final seen = <LiveResult>[];
    final tracker = ServerTracker(
      Queries(QueryEnv(catalog: cat, net: net, clock: clock)),
      samp,
      host,
      port,
      onAnswer: (res, ok) {
        if (ok) seen.add(res);
      },
    );
    await clock.run(() async {
      await tracker.start();
      await clock.delay(14000);
      tracker.stop();
    });

    expect(seen.length, greaterThanOrEqualTo(4));
    expect(seen[0].playersReceived, isTrue);
    expect(seen[0].players.map((p) => p.name), ['CJ', 'Sweet']);
    // Ticks 2 and 3 carry within maxPlayerCarryTicks (2), then tick 4 clears stale roster.
    expect(seen[1].playersReceived, isFalse);
    expect(seen[1].players.map((p) => p.name), ['CJ', 'Sweet']);
    expect(seen[2].players.map((p) => p.name), ['CJ', 'Sweet']);
    expect(seen[3].players, isEmpty, reason: 'SA-MP >100 players must not perpetuate stale roster indefinitely');
  });

  test('ServerTracker drops carried players immediately on SA-MP mode change', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    final samp = cat.byKey('samp') ?? const GameDef(key: 'samp', name: 'SA-MP', family: 'samp');
    const host = '198.51.100.81';
    const port = 7777;

    net.udpServer(host, port)
      ..onTurns(sampPacket(host, port, 0x69), [
        _sampInfo(host, port, players: 2, mode: 'Roleplay'),
        _sampInfo(host, port, players: 120, mode: 'DM Arena'),
      ])
      ..onPrefix(sampPacket(host, port, 0x64), [_sampPlayers(host, port, ['Alpha', 'Beta'])]);

    final seen = <LiveResult>[];
    final tracker = ServerTracker(
      Queries(QueryEnv(catalog: cat, net: net, clock: clock)),
      samp,
      host,
      port,
      onAnswer: (res, ok) {
        if (ok) seen.add(res);
      },
    );
    await clock.run(() async {
      await tracker.start();
      await clock.delay(9000);
      tracker.stop();
    });

    expect(seen.length, greaterThanOrEqualTo(2));
    expect(seen[0].players, hasLength(2));
    expect(seen[1].players, isEmpty, reason: 'mode change must clear carried players immediately');
  });

  test('Minecraft Java sets playersReceived on empty server and sample present, false when sample omitted with online > 0', () async {
    final clock = FakeClock();
    final mc = cat.byKey('minecraft')!;
    var step = 0;
    final packets = <Uint8List>[
      _mcStatusPacket({'description': 'Empty MC', 'players': {'online': 0, 'max': 20}, 'version': {'name': '1.21', 'protocol': 767}}),
      _mcStatusPacket({
        'description': 'Sample MC',
        'players': {'online': 1, 'max': 20, 'sample': [{'name': 'Steve', 'id': '1'}]},
        'version': {'name': '1.21', 'protocol': 767},
      }),
      _mcStatusPacket({'description': 'Hidden MC', 'players': {'online': 5, 'max': 20}, 'version': {'name': '1.21', 'protocol': 767}}),
    ];
    final net = _McTcpNet(clock, () => packets[step++]);
    final q = Queries(QueryEnv(catalog: cat, net: net, clock: clock));

    final rEmpty = await clock.run(() => q.live(mc, '198.51.100.82', 25565));
    expect(rEmpty.playersReceived, isTrue);
    expect(rEmpty.players, isEmpty);

    final rSample = await clock.run(() => q.live(mc, '198.51.100.82', 25565));
    expect(rSample.playersReceived, isTrue);
    expect(rSample.players.map((p) => p.name), ['Steve']);

    final rHidden = await clock.run(() => q.live(mc, '198.51.100.82', 25565));
    expect(rHidden.playersReceived, isFalse);
    expect(rHidden.players, isEmpty);
  });

  test('Q2, Teeworlds, and FiveM live() set playersReceived = true', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);

    // Quake 2
    final q2 = cat.byKey('quake2')!;
    net.udpServer('198.51.100.83', 27910).onPrefix([...ff4, ...latin1.encode('status')], [
      Uint8List.fromList([
        ...ff4,
        ...latin1.encode('print\n\\hostname\\Q2 Live\\mapname\\q2dm1\\maxclients\\16\n10 35 "Ranger"\n'),
      ]),
    ]);
    final q2Res = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(q2, '198.51.100.83', 27910));
    expect(q2Res.playersReceived, isTrue);
    expect(q2Res.players.map((p) => p.name), ['Ranger']);

    // Teeworlds
    final tee = cat.byKey('teeworlds')!;
    final teeBody = BytesBuilder()
      ..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
      ..add(latin1.encode('inf3'))
      ..add(utf8.encode('42\x000.7.5\x00Tee Arena\x00dm1\x00DM\x000\x001\x0016\x001\x0016\x00Nameless\x00Clan\x000\x005\x001\x00'));
    net.udpServer('198.51.100.84', 8303).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], [teeBody.takeBytes()]);
    final teeRes = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(tee, '198.51.100.84', 8303));
    expect(teeRes.playersReceived, isTrue);
    expect(teeRes.players.map((p) => p.name), ['Nameless']);

    // FiveM
    final fivem = cat.byKey('fivem') ?? const GameDef(key: 'fivem', name: 'FiveM', family: 'fivem');
    net.web['http://198.51.100.85:30120/dynamic.json'] = (_, _) => HttpAnswer(
          200,
          utf8.encode(jsonEncode({'hostname': 'RP City', 'gametype': 'RP', 'mapname': 'los_santos', 'clients': 1, 'sv_maxclients': '64'})),
        );
    net.web['http://198.51.100.85:30120/info.json'] = (_, _) =>
        HttpAnswer(200, utf8.encode(jsonEncode(<String, Object?>{'version': '1.0', 'vars': <String, Object?>{}})));
    net.web['http://198.51.100.85:30120/players.json'] = (_, _) =>
        HttpAnswer(200, utf8.encode(jsonEncode([{'name': 'Driver', 'ping': 32}])));
    final fmRes = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(fivem, '198.51.100.85', 30120));
    expect(fmRes.playersReceived, isTrue);
    expect(fmRes.players.map((p) => p.name), ['Driver']);
  });

  test('ServerTracker carry-over rejects restart without fresh roster and empty intermediate map changes', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final q3 = cat.byKey('quake3')!;
    final tracker = ServerTracker(Queries(QueryEnv(catalog: cat, net: net, clock: clock)), q3, '198.51.100.86', 27960);

    LiveResult tick(String map, int count, {List<PlayerInfo> players = const [], bool received = false}) => LiveResult()
      ..info = ServerRecord(name: 'Srv', game: q3.name, players: count, max: 16, map: map, pingMs: 20, host: '198.51.100.86', port: 27960)
      ..players = List<PlayerInfo>.of(players)
      ..playersReceived = received;

    // Tick 1: fresh roster on mapA.
    final t1 = tick('mapA', 1, players: const [PlayerInfo('Alice', 10, '30')], received: true);
    expect(tracker.applyPlayerCarry(t1, 1000), isTrue);
    tracker.last = t1;

    // Tick 2: empty intermediate map still carries mapA players.
    final t2 = tick('', 1);
    expect(tracker.applyPlayerCarry(t2, 3000), isTrue);
    expect(t2.players.map((p) => p.name), ['Alice']);
    tracker.last = t2;

    // Tick 3: mapB must NOT inherit mapA's players even though Tick 2 had an empty map.
    final t3 = tick('mapB', 1);
    expect(tracker.applyPlayerCarry(t3, 5000), isFalse);
    expect(t3.players, isEmpty);

    // Restarting resets fresh timestamp; old last must NOT carry over without a fresh roster first.
    tracker.last = t1;
    tracker.resetPlayerCarry();
    final afterRestart = tick('mapA', 1);
    expect(tracker.applyPlayerCarry(afterRestart, 999999), isFalse);
    expect(afterRestart.players, isEmpty);
  });

  test('truncated SA-MP and Frostbite player packets do not set playersReceived = true', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    final samp = cat.byKey('samp') ?? const GameDef(key: 'samp', name: 'SA-MP', family: 'samp');
    const host = '198.51.100.87';
    const port = 7777;
    // Valid 'd' header claiming 2 players but truncated with 0 bytes of player payload.
    final truncSamp = Uint8List.fromList([...sampPacket(host, port, 0x64), 2, 0]);
    net.udpServer(host, port)
      ..onPrefix(sampPacket(host, port, 0x69), [_sampInfo(host, port, players: 2)])
      ..onPrefix(sampPacket(host, port, 0x64), [truncSamp]);
    final sampRes = await clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).live(samp, host, port));
    expect(sampRes.playersReceived, isFalse);
    expect(sampRes.players, isEmpty);

    // Frostbite malformed/truncated listPlayers count.
    expect(parseFrostbitePlayers(const ['OK', '2', 'name', 'score', 'notanumber']), isEmpty);
    expect(parseFrostbitePlayers(const ['OK', '2', 'name', 'score', '2', 'Alice', '10']), isEmpty);
  });
}
