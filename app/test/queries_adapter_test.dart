import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

class _NullTrackerNet extends FakeNet {
  _NullTrackerNet(this._queries);
  final Queries _queries;

  @override
  Queries? get queries => _queries;

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => null;
}

class _CountingUdpLink implements UdpLink, ReusableUdpLink {
  _CountingUdpLink(this.inner);
  final UdpLink inner;
  bool alive = true;
  int drains = 0;
  int closes = 0;

  @override
  bool get isAlive => alive;

  @override
  void drain() {
    drains++;
    if (inner is ReusableUdpLink) {
      (inner as ReusableUdpLink).drain();
    }
  }

  @override
  Future<void> send(List<int> b) => inner.send(b);

  @override
  Future<Uint8List?> receive(int timeoutMs) => inner.receive(timeoutMs);

  @override
  void close() {
    alive = false;
    closes++;
    inner.close();
  }
}

class _CountingUdpNetwork extends FakeNetwork {
  _CountingUdpNetwork(super.clock);
  int udpBinds = 0;
  final List<_CountingUdpLink> links = <_CountingUdpLink>[];

  @override
  Future<UdpLink?> udp(String host, int port) async {
    udpBinds++;
    final raw = await super.udp(host, port);
    if (raw == null) return null;
    final wrapped = _CountingUdpLink(raw);
    links.add(wrapped);
    return wrapped;
  }
}

Uint8List _q3Pkt(String body) => Uint8List.fromList(<int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode(body)]);

Uint8List _a2sInfoPkt({required String name, required String map, required int players, required int max, int bots = 0}) {
  final b = BytesBuilder()
    ..add(const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48])
    ..add(utf8.encode(name))
    ..addByte(0)
    ..add(utf8.encode(map))
    ..addByte(0)
    ..add(utf8.encode('cstrike'))
    ..addByte(0)
    ..add(utf8.encode('Counter-Strike'))
    ..addByte(0)
    ..add(const <int>[10, 0])
    ..addByte(players)
    ..addByte(max)
    ..addByte(bots)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(1)
    ..add(utf8.encode('1.1.2.7/Stdio'))
    ..addByte(0);
  return b.takeBytes();
}

Uint8List _a2sPlayersPkt(List<(String, int, double)> players) {
  final b = BytesBuilder()
    ..add(const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x44])
    ..addByte(players.length);
  final bd = ByteData(8);
  for (var i = 0; i < players.length; i++) {
    final (name, score, secs) = players[i];
    b
      ..addByte(i)
      ..add(utf8.encode(name))
      ..addByte(0);
    bd.setInt32(0, score, Endian.little);
    bd.setFloat32(4, secs, Endian.little);
    b.add(bd.buffer.asUint8List());
  }
  return b.takeBytes();
}

void main() {
  test('CoreNet.tracker and ChallengeReusingServerNet.tracker route Doom carriers via carrierHint and scan records', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(env);
    final wrapped = ChallengeReusingServerNet(coreNet);

    final doom = catalog.byKey('doom')!;
    final tracker = wrapped.tracker(doom, '198.51.100.40', 10666, 10666);
    expect(tracker, isNotNull);
    expect(doomCarriers, contains(tracker!.d.key), reason: 'must track using resolved carrier, not meta doom entry');

    final zanTracker = wrapped.tracker(doom, '148.72.141.8', 10671, 10671, carrierHint: 'zandronum');
    expect(zanTracker, isNotNull);
    expect(zanTracker!.d.key, 'zandronum');
    expect(coreNet.carrierOf('148.72.141.8', 10671), 'zandronum');
    // Subsequent call without carrierHint remembers the recorded carrier.
    expect(wrapped.tracker(doom, '148.72.141.8', 10671, 10671)!.d.key, 'zandronum');

    final odaTracker = wrapped.tracker(doom, '198.51.100.45', 10666, 10666, carrierHint: 'odamex');
    expect(odaTracker, isNotNull);
    expect(odaTracker!.d.key, 'odamex');
    expect(coreNet.carrierOf('198.51.100.45', 10666), 'odamex');
  });

  test('ChallengeReusingServerNet.tracker returns null when inner.tracker returns null', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final wrapped = ChallengeReusingServerNet(_NullTrackerNet(Queries(env)));

    final q3 = catalog.byKey('quake3')!;
    expect(wrapped.tracker(q3, '198.51.100.41', 27960, 27960), isNull);
  });

  test('AdaptiveGoldsrcTracker reuses one persistent UDP socket, preserves players on player drop, and closes on stop', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final adapter = GoldsrcQueryAdapter();
    final queries = Queries(env, challengeCache: adapter.challengeCache);
    final cs = catalog.byKey('halflife_steam')!;
    const infoReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54, ...[83, 111, 117, 114, 99, 101, 32, 69, 110, 103, 105, 110, 101, 32, 81, 117, 101, 114, 121, 0]];
    const playerReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 0xFF, 0xFF, 0xFF, 0xFF];
    const rulesReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x56, 0xFF, 0xFF, 0xFF, 0xFF];
    const chalPkt = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x41, 1, 2, 3, 4];
    const playerChalReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 1, 2, 3, 4];
    const rulesChalReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x56, 1, 2, 3, 4];
    final rulesPkt = Uint8List.fromList(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0x45, 1, 0, ...utf8.encode('mp_timelimit'), 0, ...utf8.encode('20'), 0]);

    final srv = net.udpServer('198.51.100.50', 27015)
      ..on(infoReq, [_a2sInfoPkt(name: 'CS Pub', map: 'de_dust2', players: 2, max: 16)])
      ..on(playerReq, [chalPkt])
      ..on(playerChalReq, [_a2sPlayersPkt(<(String, int, double)>[('Alice', 10, 120.0), ('Bob', 5, 60.0)])])
      ..on(rulesReq, [chalPkt])
      ..on(rulesChalReq, [rulesPkt]);

    final seen = <LiveResult>[];
    final tracker = AdaptiveGoldsrcTracker(
      queries,
      cs,
      '198.51.100.50',
      27015,
      adapter: adapter,
      onAnswer: (res, ok) {
        if (ok) seen.add(res);
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(2200);
      expect(seen.length, greaterThanOrEqualTo(2));
      expect(seen.first.players.map((p) => p.name).toList(), <String>['Alice', 'Bob']);
      // One persistent UDP socket reused across ticks and drained before tick 2.
      expect(net.udpBinds, 1);
      expect(net.links.single.drains, greaterThanOrEqualTo(1));

      // Drop A2S_PLAYER answers while A2S_INFO still reports 2 players: previous roster must be preserved.
      srv
        ..silence()
        ..on(infoReq, [_a2sInfoPkt(name: 'CS Pub', map: 'de_dust2', players: 2, max: 16)]);
      final beforeDrop = seen.length;
      await clock.delay(2500);
      expect(seen.length, greaterThan(beforeDrop));
      expect(seen.last.players.map((p) => p.name).toList(), <String>['Alice', 'Bob']);

      // Simulating a dead socket forces a clean rebind on the next tick.
      net.links.single.alive = false;
      await clock.delay(2500);
      expect(net.udpBinds, 2);

      tracker.stop();
      expect(net.links.last.closes, greaterThanOrEqualTo(1));
    });
  });

  test('PausableServerTracker Q3 getinfo fallback preserves players/rules/version/bots, backs off, and recovers after 3 clean ticks', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final oa = catalog.byKey('openarena')!;
    final getstatus = _q3Pkt('getstatus\n');
    final getinfo = _q3Pkt('getinfo xxx');
    final statusReply = _q3Pkt(
      'statusResponse\n'
      '\\sv_hostname\\OA Arena\\mapname\\oa_dm1\\sv_maxclients\\16\\version\\ioq3 1.36 linux\\protocol\\71\\g_gametype\\0\\timelimit\\20\n'
      '12 40 "Alice"\n'
      '4 0 "BotSarge"\n',
    );
    final infoReply = _q3Pkt(
      'infoResponse\n'
      '\\hostname\\OA Arena\\mapname\\oa_dm1\\clients\\2\\sv_maxclients\\18\\protocol\\71\\gametype\\0\n',
    );

    final srv = net.udpServer('198.51.100.60', 27960)
      ..on(getstatus, [statusReply]);

    final tickTimes = <int>[];
    final results = <LiveResult>[];
    final tracker = PausableServerTracker(
      queries,
      oa,
      '198.51.100.60',
      27960,
      onAnswer: (res, ok) {
        if (ok) {
          tickTimes.add(clock.nowMs());
          results.add(res);
        }
      },
    );

    await clock.run(() async {
      await tracker.start();
      // Tick 1: clean getstatus reply.
      await clock.delay(500);
      expect(results.length, 1);
      expect(results.first.players.map((p) => p.name).toList(), <String>['Alice', 'BotSarge']);
      expect(results.first.info!.version, contains('1.36'));
      expect(results.first.info!.bots, 1);

      // Tick 2: getstatus rate-limited -> getinfo fallback.
      srv
        ..silence()
        ..on(getinfo, [infoReply]);
      await clock.delay(4500);
      expect(results.length, 2);
      final fb = results[1];
      expect(fb.infoOnlyFallback, isTrue);
      expect(fb.playersReceived, isFalse, reason: 'cached fallback rows must not claim fresh playersReceived');
      expect(fb.players.map((p) => p.name).toList(), <String>['Alice', 'BotSarge']);
      expect(fb.info!.map, 'oa_dm1');
      expect(fb.info!.max, 18, reason: 'updated getinfo maxclients must apply');
      expect(fb.info!.version, contains('1.36'), reason: 'real version must not degrade to bare P71');
      expect(fb.info!.bots, 1, reason: 'bot count preserved when getinfo omits g_humanplayers on same map');
      expect(fb.rule('timelimit'), '20', reason: 'prior cvars preserved across getinfo fallback');
      expect(fb.rule('sv_maxclients'), '18', reason: 'getinfo keys merged over prior cvars');
      expect(net.udpBinds, 1, reason: 'persistent UDP socket reused across Q3 ticks');

      // Restore getstatus: backed off at ~4500 ms until 3 clean replies, then recovers to ~1000 ms.
      srv
        ..silence()
        ..on(getstatus, [statusReply]);
      await clock.delay(20000);
      tracker.stop();
      expect(net.links.single.closes, 1);

      // Verify backoff gap right after fallback (>= 4000 ms) and recovery gap after 3 clean replies (< 2000 ms).
      expect(results.length, greaterThanOrEqualTo(6));
      final gapAfterFallback = tickTimes[2] - tickTimes[1];
      final gapAfterRecovery = tickTimes[5] - tickTimes[4];
      expect(gapAfterFallback, greaterThanOrEqualTo(4000));
      expect(gapAfterRecovery, lessThan(2000));
    });
  });

  test('PausableServerTracker enforces >= 10 s poll floor for HTTPS-only live games and keeps 1 s tick-1 miss retry', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    net.names['play.example.org'] = '198.51.100.77';
    net.web['https://servers.luanti.org/list'] = (_, _) => HttpAnswer(
      200,
      Uint8List.fromList(
        utf8.encode(
          '{"list":[{"address":"play.example.org","port":30000,"name":"Domain Luanti","clients":3,"clients_max":20,"version":"5.9.0","gameid":"minetest"}]}',
        ),
      ),
    );
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final luanti = catalog.byKey('luanti')!;
    final got = <LiveResult>[];
    final tickTimes = <int>[];
    final tracker = PausableServerTracker(
      queries,
      luanti,
      'play.example.org',
      30000,
      onAnswer: (res, ok) {
        if (ok) {
          got.add(res);
          tickTimes.add(clock.nowMs());
        }
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(25000);
      tracker.stop();
    });
    expect(got.length, greaterThanOrEqualTo(2));
    expect(got.first.info!.name, 'Domain Luanti');
    expect(net.udpBinds, 0, reason: 'non-UDP HTTPS tracker must not bind UDP sockets');
    expect(tickTimes[1] - tickTimes[0], greaterThanOrEqualTo(10000), reason: 'HTTPS-only live tracker must poll at >= 10 s');

    // OpenRA and Soldat also enforce the 10 s HTTPS poll floor.
    for (final (key, url, body, host, port) in const <(String, String, String, String, int)>[
      (
        'openra_ra',
        'https://master.openra.net/games?type=json',
        '[{"name":"OpenRA RA","address":"71.187.161.39:1234","mods":"ra@release-20250330","map":"abc12345","state":1,"players":2,"maxplayers":8,"bots":0,"spectators":0,"protected":false}]',
        '71.187.161.39',
        1234,
      ),
      (
        'soldat',
        'https://api.soldat.pl/v0/servers',
        '{"Servers":[{"IP":"45.76.84.88","Port":23077,"Name":"Soldat CTF","NumPlayers":4,"MaxPlayers":12,"NumBots":0,"CurrentMap":"ctf_Ash","GameStyle":"CTF","Version":"1.7.1","Private":false}]}',
        '45.76.84.88',
        23077,
      ),
    ]) {
      final c = FakeClock();
      final fn = _CountingUdpNetwork(c);
      fn.web[url] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));
      final e = QueryEnv(net: fn, clock: c, catalog: catalog);
      final times = <int>[];
      final tr = PausableServerTracker(
        Queries(e),
        catalog.byKey(key)!,
        host,
        port,
        onAnswer: (_, ok) {
          if (ok) times.add(c.nowMs());
        },
      );
      await c.run(() async {
        await tr.start();
        await c.delay(25000);
        tr.stop();
      });
      expect(times.length, greaterThanOrEqualTo(2), reason: key);
      expect(times[1] - times[0], greaterThanOrEqualTo(10000), reason: '$key poll floor >= 10 s');
    }

    // Separate check: 1st silent miss waits 1000 ms (matching trackWaitMs(1)) for faster tick-1 recovery.
    final clock2 = FakeClock();
    final net2 = _CountingUdpNetwork(clock2);
    final env2 = QueryEnv(net: net2, clock: clock2, catalog: catalog);
    final q2 = catalog.byKey('quake2')!;
    final missTimes = <int>[];
    final silentTracker = PausableServerTracker(
      Queries(env2),
      q2,
      '198.51.100.88',
      27910,
      onAnswer: (_, ok) {
        if (!ok) missTimes.add(clock2.nowMs());
      },
    );
    await clock2.run(() async {
      await silentTracker.start();
      await clock2.delay(8000);
      silentTracker.stop();
    });
    expect(missTimes.length, greaterThanOrEqualTo(2));
    // Gap between 1st miss and 2nd miss is 1000 ms retry wait + 1800 ms q2 timeout (~2800 ms, < 3500 ms).
    final firstMissGap = missTimes[1] - missTimes[0];
    expect(firstMissGap, greaterThanOrEqualTo(2500));
    expect(firstMissGap, lessThan(3500));
  });

  test('CoreNet.scan does not contact defaultSteamFeedUrl when static feed is disabled', () async {
    final clock = FakeClock();
    final requestedUrls = <String>[];
    final net = FakeNetwork(clock)
      ..webAll = (url, _) {
        requestedUrls.add(url);
        return HttpAnswer(503, Uint8List(0));
      };
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(
      env,
      steamKey: () => '',
      feedUrl: () => feedUrlFrom('', 'off'),
      wallNow: () => DateTime.utc(2026, 12, 30, 10, 0, 0),
    );
    final cs16 = catalog.byKey('counterstrike16')!;

    await clock.run(() => coreNet.scan(cs16, dropFakes: true));
    expect(requestedUrls, isEmpty, reason: 'disabling static feed must not fall back to defaultSteamFeedUrl');
    expect(coreNet.internet.feedUrl, isEmpty);
  });

  test('PausableServerTracker infoOnlyFallback drops stale players/bots on map change and clamps bots to players', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final oa = catalog.byKey('openarena')!;
    final getstatus = _q3Pkt('getstatus\n');
    final getinfo = _q3Pkt('getinfo xxx');
    final statusReply = _q3Pkt(
      'statusResponse\n'
      '\\sv_hostname\\OA Arena\\mapname\\oa_dm1\\sv_maxclients\\16\\version\\ioq3 1.36 linux\\protocol\\71\\g_gametype\\0\n'
      '12 40 "Alice"\n'
      '4 0 "BotA"\n'
      '2 0 "BotB"\n'
      '1 0 "BotC"\n',
    );
    final fewerPlayersSameMap = _q3Pkt(
      'infoResponse\n'
      '\\hostname\\OA Arena\\mapname\\oa_dm1\\clients\\2\\sv_maxclients\\16\\protocol\\71\\gametype\\0\n',
    );
    final newMapInfo = _q3Pkt(
      'infoResponse\n'
      '\\hostname\\OA Arena\\mapname\\oa_dm2\\clients\\2\\sv_maxclients\\16\\protocol\\71\\gametype\\0\n',
    );

    final srv = net.udpServer('198.51.100.61', 27960)..on(getstatus, [statusReply]);
    final results = <LiveResult>[];
    final tracker = PausableServerTracker(
      queries,
      oa,
      '198.51.100.61',
      27960,
      onAnswer: (res, ok) {
        if (ok) results.add(res);
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(500);
      expect(results.length, 1);
      expect(results.first.info!.bots, 3);

      // Same map with clients dropping to 2: carried bots clamp to 2 (never > players).
      srv
        ..silence()
        ..on(getinfo, [fewerPlayersSameMap]);
      await clock.delay(4500);
      expect(results.length, 2);
      expect(results[1].infoOnlyFallback, isTrue);
      expect(results[1].info!.players, 2);
      expect(results[1].info!.bots, 2);
      expect(results[1].players.length, 4);

      // Map changed to oa_dm2: stale players and bots must not carry across map change.
      srv
        ..silence()
        ..on(getinfo, [newMapInfo]);
      await clock.delay(5500);
      tracker.stop();
      expect(results.length, greaterThanOrEqualTo(3));
      expect(results[2].infoOnlyFallback, isTrue);
      expect(results[2].info!.map, 'oa_dm2');
      expect(results[2].info!.bots, 0);
      expect(results[2].players, isEmpty);
    });
  });

  test('ListRow feed extraBots baseline, invalidation, TTL, and undated JSON restore', () {
    final cod4 = catalog.byKey('callofduty4')!;
    final feedRec = ServerRecord(
      name: 'CoD4 Server',
      game: cod4.name,
      players: 0,
      max: 32,
      bots: 10,
      extraBots: 10,
      playersExcludeBots: true,
      appId: 7940,
      map: 'mp_crash',
      pingMs: 0,
      host: '8.8.4.77',
      port: 28960,
    );
    var mono = Duration.zero;
    final row = ListRow(
      feedRec,
      query: const Endpoint('8.8.4.77', 28960),
      feedExtraBotsMono: Duration.zero,
      monoClock: () => mono,
    );
    expect(row.row.players, '0 / 32');
    expect(row.humans, 0);
    expect(row.bots, 0);

    // Single-packet live UDP reply (extraBots == 0, bots == 0) keeps raw ServerRecord pure (0 bots)
    // while preserving legacy feed extraBots in BackendVerdict within TTL (2 / 32, 0 bots).
    final livePing = ServerRecord(
      name: 'CoD4 Server',
      game: cod4.name,
      players: 12,
      max: 32,
      bots: 0,
      map: 'mp_crash',
      pingMs: 32,
      host: '8.8.4.77',
      port: 28960,
    );
    mono = const Duration(minutes: 1);
    row.answer(livePing, mono: mono);
    expect(row.rec.bots, 0);
    expect(row.rec.extraBots, 0);
    expect(row.backendLegacyExtraBotsAt(mono), 10);
    expect(row.humans, 2);
    expect(row.bots, 0);
    expect(row.row.players, '2 / 32');

    // Live reply that sees 4 real bots directly reaches baseline 10 (4 real + 6 hidden fake -> 2 (6) / 32).
    mono = const Duration(minutes: 5);
    row.answer(livePing.copyWith(players: 12, bots: 4, pingMs: 33), mono: mono);
    expect(row.rec.bots, 4);
    expect(row.rec.extraBots, 0);
    expect(row.backendLegacyExtraBotsAt(mono), 6);
    expect(row.humans, 2);
    expect(row.bots, 4);
    expect(row.row.players, '2 (6) / 32');

    // Carried live update (pingMs > 0, extraBots > 0) must NOT renew the TTL timestamp.
    mono = const Duration(minutes: 10);
    row.answer(
      livePing.copyWith(players: 12, bots: 10, extraBots: 10, botsByServer: true, pingMs: 34),
      mono: mono,
    );
    expect(row.rec.bots, 0);
    expect(row.backendLegacyExtraBotsAt(mono), 10);
    expect(row.humans, 2);

    // Still valid just before 15 minutes (strict <).
    mono = const Duration(minutes: 14, seconds: 59);
    row.answer(livePing.copyWith(players: 10, pingMs: 35), mono: mono);
    expect(row.backendLegacyExtraBotsAt(mono), 10);
    expect(row.humans, 0);

    // Expires at exact 15 minutes from initial feed baseline (strict <, not <=).
    mono = const Duration(minutes: 15);
    row.answer(
      livePing.copyWith(players: 12, bots: 10, extraBots: 10, botsByServer: true, pingMs: 36),
      mono: mono,
    );
    expect(row.rec.bots, 0);
    expect(row.rec.extraBots, 0);
    expect(row.backendLegacyExtraBotsAt(mono), 0);
    expect(row.humans, 12);

    // Human-eating clamp guard: dropping below targetBots clears carry instead of zeroing humans.
    var dropMono = const Duration(minutes: 1);
    final dropRow = ListRow(feedRec, query: const Endpoint('8.8.4.77', 28960), feedExtraBotsMono: Duration.zero, monoClock: () => dropMono);
    dropRow.answer(livePing.copyWith(players: 6, bots: 0), mono: dropMono);
    expect(dropRow.rec.bots, 0);
    expect(dropRow.rec.extraBots, 0);
    expect(dropRow.humans, 6);
    // Dormant carry must not revive later.
    dropMono = const Duration(minutes: 2);
    dropRow.answer(livePing.copyWith(players: 12, bots: 0), mono: dropMono);
    expect(dropRow.rec.bots, 0);
    expect(dropRow.humans, 12);

    // Map change clears carry immediately.
    final mapRow = ListRow(feedRec, query: const Endpoint('8.8.4.77', 28960), feedExtraBotsMono: Duration.zero, monoClock: () => const Duration(minutes: 1));
    mapRow.answer(livePing.copyWith(map: 'mp_strike'), mono: const Duration(minutes: 1));
    expect(mapRow.rec.bots, 0);
    expect(mapRow.rec.extraBots, 0);
    expect(mapRow.humans, 12);

    // players == 0 clears carry immediately.
    var emptyMono = const Duration(minutes: 1);
    final emptyRow = ListRow(feedRec, query: const Endpoint('8.8.4.77', 28960), feedExtraBotsMono: Duration.zero, monoClock: () => emptyMono);
    emptyRow.answer(livePing.copyWith(players: 0), mono: emptyMono);
    emptyMono = const Duration(minutes: 2);
    emptyRow.answer(livePing.copyWith(players: 12), mono: emptyMono);
    expect(emptyRow.rec.bots, 0);
    expect(emptyRow.humans, 12);

    // Live declared bots exceeding baseline clears carry immediately.
    var directMono = const Duration(minutes: 1);
    final directRow = ListRow(feedRec, query: const Endpoint('8.8.4.77', 28960), feedExtraBotsMono: Duration.zero, monoClock: () => directMono);
    directRow.answer(livePing.copyWith(players: 14, bots: 12, botsByServer: true), mono: directMono);
    expect(directRow.rec.bots, 12);
    expect(directRow.rec.extraBots, 0);
    directMono = const Duration(minutes: 2);
    directRow.answer(livePing.copyWith(players: 12, bots: 0), mono: directMono);
    expect(directRow.rec.bots, 0);

    // recordFromJson clamps extraBots <= bots, and undated JSON restore does not carry extraBots onto live pings.
    final restored = recordFromJson(<String, Object?>{
      'host': '8.8.4.77',
      'port': 28960,
      'game': cod4.name,
      'players': 0,
      'max': 32,
      'bots': 8,
      'extraBots': 20,
      'playersExcludeBots': true,
      'map': 'mp_crash',
    })!;
    expect(restored.bots, 8);
    expect(restored.extraBots, 8);
    final restoredRow = ListRow(restored, query: const Endpoint('8.8.4.77', 28960));
    restoredRow.answer(livePing.copyWith(players: 12, bots: 0), mono: const Duration(minutes: 1));
    expect(restoredRow.rec.bots, 0);
    expect(restoredRow.rec.extraBots, 0);
    expect(restoredRow.humans, 12);
  });

  test('HTTP 304 unchanged feed snapshot does not extend extraBots TTL or resurrect expired baseline', () async {
    final cod4 = catalog.byKey('callofduty4')!;
    final t1 = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final t2 = DateTime.utc(2026, 12, 22, 15, 20, 0);
    final feedRec = ServerRecord(
      name: 'CoD4 304 Server',
      game: cod4.name,
      players: 0,
      max: 32,
      bots: 10,
      extraBots: 10,
      playersExcludeBots: true,
      appId: 7940,
      map: 'mp_crash',
      pingMs: 0,
      host: '8.8.4.88',
      port: 28960,
    );
    final livePing = ServerRecord(
      name: 'CoD4 304 Server',
      game: cod4.name,
      players: 12,
      max: 32,
      bots: 0,
      map: 'mp_crash',
      pingMs: 30,
      host: '8.8.4.88',
      port: 28960,
    );

    // Direct ListRow unit check: unchanged snapshotStamp at t=10m does not renew TTL (still expires at t=15m).
    var unitMono = const Duration(minutes: 1);
    final row = ListRow(
      feedRec,
      query: const Endpoint('8.8.4.88', 28960),
      feedExtraBotsMono: Duration.zero,
      feedSnapshotStamp: t1,
      monoClock: () => unitMono,
    );
    row.answer(livePing, mono: unitMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(unitMono), row.humans), (0, 10, 2));

    // Simulated HTTP 304 rescan with identical snapshot timestamp t1 at 10 minutes.
    row.seedFeedExtraBots(feedRec, const Duration(minutes: 10), snapshotStamp: t1);
    unitMono = const Duration(minutes: 14, seconds: 59);
    row.answer(livePing.copyWith(pingMs: 31), mono: unitMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(unitMono), row.humans), (0, 10, 2));

    // Expires at 15 minutes from t=0 (proving the 10-minute 304 did NOT renew the TTL).
    unitMono = const Duration(minutes: 15);
    row.answer(livePing.copyWith(pingMs: 32), mono: unitMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(unitMono), row.humans), (0, 0, 12));

    // Another 304 rescan after expiry with the same timestamp t1 must NOT resurrect the expired baseline.
    row.seedFeedExtraBots(feedRec, const Duration(minutes: 16), snapshotStamp: t1);
    unitMono = const Duration(minutes: 16, seconds: 10);
    row.answer(livePing.copyWith(pingMs: 33), mono: unitMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(unitMono), row.humans), (0, 0, 12));

    // A genuinely newer feed snapshot timestamp t2 DOES re-seed and start a new 15-minute TTL.
    row.seedFeedExtraBots(feedRec, const Duration(minutes: 20), snapshotStamp: t2);
    unitMono = const Duration(minutes: 25);
    row.answer(livePing.copyWith(pingMs: 34), mono: unitMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(unitMono), row.humans), (0, 10, 2));

    // ServersModel scan path check: streaming listed feed rows on a 304 rescan keep the original TTL.
    var monoNow = Duration.zero;
    var wallNow = t1;
    var activeStamp = t1;
    final net = _FeedRescanNet(
      feedRow: feedRec,
      liveRow: livePing,
      stamp: () => activeStamp,
    );
    final m = model(net: net, now: () => wallNow, mono: () => monoNow);
    m.chooseGame(cod4.name);
    await pumpEventQueue();
    expect(m.view, hasLength(1));
    expect((m.view.single.rec.bots, m.view.single.backendLegacyExtraBotsAt(monoNow), m.view.single.humans), (0, 10, 2));

    // Auto-rescan (purge: false) at 8 minutes with HTTP 304 (same snapshot timestamp t1).
    monoNow = const Duration(minutes: 8);
    wallNow = t1.add(const Duration(minutes: 8));
    await m.refreshAll(purge: false);
    expect((m.view.single.rec.bots, m.view.single.backendLegacyExtraBotsAt(monoNow), m.view.single.humans), (0, 10, 2));

    // Manual Refresh All (purge: true) at 10 minutes with HTTP 304 (same snapshot timestamp t1).
    monoNow = const Duration(minutes: 10);
    wallNow = t1.add(const Duration(minutes: 10));
    await m.refreshAll();
    expect((m.view.single.rec.bots, m.view.single.backendLegacyExtraBotsAt(monoNow), m.view.single.humans), (0, 10, 2));

    // Live requery at 15 minutes from initial snapshot: TTL must have expired despite both 304 rescans.
    monoNow = const Duration(minutes: 15);
    wallNow = t1.add(const Duration(minutes: 15));
    m.view.single.answer(livePing.copyWith(pingMs: 35), mono: monoNow);
    expect((m.view.single.rec.bots, m.view.single.backendLegacyExtraBotsAt(monoNow), m.view.single.humans), (0, 0, 12));

    // Rescan at 20 minutes with a newer snapshot t2 re-seeds cleanly.
    activeStamp = t2;
    monoNow = const Duration(minutes: 20);
    wallNow = t2;
    await m.refreshAll();
    expect((m.view.single.rec.bots, m.view.single.backendLegacyExtraBotsAt(monoNow), m.view.single.humans), (0, 10, 2));
  });

  test('older feed snapshot with extraBots == 0 does not wipe newer feed baseline', () {
    final cod4 = catalog.byKey('callofduty4')!;
    final t1 = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final t2 = DateTime.utc(2026, 12, 22, 15, 10, 0);
    final t3 = DateTime.utc(2026, 12, 22, 15, 20, 0);
    final feedWithExtra = ServerRecord(
      name: 'CoD4 Stale Clear',
      game: cod4.name,
      players: 0,
      max: 32,
      bots: 10,
      extraBots: 10,
      playersExcludeBots: true,
      appId: 7940,
      map: 'mp_crash',
      pingMs: 0,
      host: '8.8.4.89',
      port: 28960,
    );
    final feedZeroExtra = feedWithExtra.copyWith(players: 12, bots: 0, extraBots: 0);
    final livePing = ServerRecord(
      name: 'CoD4 Stale Clear',
      game: cod4.name,
      players: 12,
      max: 32,
      bots: 0,
      map: 'mp_crash',
      pingMs: 28,
      host: '8.8.4.89',
      port: 28960,
    );

    var staleMono = const Duration(minutes: 1);
    final row = ListRow(
      feedWithExtra,
      query: const Endpoint('8.8.4.89', 28960),
      feedExtraBotsMono: Duration.zero,
      feedSnapshotStamp: t2,
      monoClock: () => staleMono,
    );
    row.answer(livePing, mono: staleMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(staleMono), row.humans), (0, 10, 2));

    // Stale snapshot t1 < t2 with extraBots == 0 via seedFeedExtraBots must NOT clear baseline.
    row.seedFeedExtraBots(feedZeroExtra, const Duration(minutes: 2), snapshotStamp: t1);
    staleMono = const Duration(minutes: 3);
    row.answer(livePing.copyWith(pingMs: 29), mono: staleMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(staleMono), row.humans), (0, 10, 2));

    // Equal snapshot t2 == t2 with extraBots == 0 via seedFeedExtraBots must NOT clear baseline.
    row.seedFeedExtraBots(feedZeroExtra, const Duration(minutes: 4), snapshotStamp: t2);
    staleMono = const Duration(minutes: 5);
    row.answer(livePing.copyWith(pingMs: 30), mono: staleMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(staleMono), row.humans), (0, 10, 2));

    // Stale snapshot t1 < t2 via answer(..., fromFeed: true) must NOT wipe the t2 baseline either.
    row.answer(feedZeroExtra, fromFeed: true, feedSnapshotStamp: t1, mono: const Duration(minutes: 6));
    staleMono = const Duration(minutes: 7);
    row.answer(livePing.copyWith(pingMs: 31), mono: staleMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(staleMono), row.humans), (0, 10, 2));

    // Live-ping invalidation (snapshotStamp: null) still clears normally.
    var liveClearMono = const Duration(minutes: 1);
    final liveClearRow = ListRow(
      feedWithExtra,
      query: const Endpoint('8.8.4.89', 28960),
      feedExtraBotsMono: Duration.zero,
      feedSnapshotStamp: t2,
      monoClock: () => liveClearMono,
    );
    liveClearRow.answer(livePing.copyWith(map: 'mp_strike'), mono: liveClearMono);
    liveClearMono = const Duration(minutes: 2);
    liveClearRow.answer(livePing.copyWith(map: 'mp_crash'), mono: liveClearMono);
    expect((liveClearRow.rec.bots, liveClearRow.backendLegacyExtraBotsAt(liveClearMono), liveClearRow.humans), (0, 0, 12));

    // Genuinely newer snapshot t3 > t2 with extraBots == 0 DOES clear the baseline.
    row.seedFeedExtraBots(feedZeroExtra, const Duration(minutes: 8), snapshotStamp: t3);
    staleMono = const Duration(minutes: 9);
    row.answer(livePing.copyWith(pingMs: 32), mono: staleMono);
    expect((row.rec.bots, row.backendLegacyExtraBotsAt(staleMono), row.humans), (0, 0, 12));
  });

  test('CoreNet.refreshFeedIndex coalesces concurrent calls and ServersModel awaits it before non-Steam scan', () async {
    final clock = FakeClock();
    const feedBase = 'https://lists.example.org/v1';
    final indexGate = Completer<void>();
    var indexHits = 0;
    final nowUtc = DateTime.utc(2026, 12, 31, 15, 0, 0);
    final indexPayload = jsonEncode(<String, Object?>{
      'v': 1,
      'updated': nowUtc.toIso8601String(),
      'games': <String, Object?>{
        'callofduty4': <String, Object?>{'count': 1, 'updated': nowUtc.toIso8601String()},
      },
    });
    final netRaw = _AsyncUrlFakeNetwork(clock, (url, headers) async {
      if (url == '$feedBase/index.json.gz') {
        indexHits++;
        await indexGate.future;
        return HttpAnswer(200, Uint8List.fromList(gzip.encode(utf8.encode(indexPayload))));
      }
      return HttpAnswer(404, Uint8List(0));
    });
    final env = QueryEnv(catalog: catalog, net: netRaw, clock: clock);

    final core = CoreNet(env, feedUrl: () => feedBase, wallNow: () => nowUtc);
    final first = core.refreshFeedIndex();
    final second = core.refreshFeedIndex();
    expect(identical(first, second), isTrue);
    expect(indexHits, 1);

    indexGate.complete();
    final results = await Future.wait<bool>(<Future<bool>>[first, second]);
    expect(results, <bool>[true, true]);
    expect(indexHits, 1);
    expect(core.hasFeedGame('callofduty4'), isTrue);

    // Cold-start ServersModel scan awaits an in-flight refreshFeedIndex before calling scan().
    final cod4 = catalog.byKey('callofduty4')!;
    final scanGate = Completer<void>();
    final coldNet = _ColdFeedScanNet(
      onRefreshIndex: () async {
        await scanGate.future;
        return true;
      },
      feedRow: ServerRecord(
        name: 'CoD4 Feed Server',
        game: cod4.name,
        players: 4,
        max: 32,
        bots: 8,
        extraBots: 8,
        playersExcludeBots: true,
        map: 'mp_crash',
        pingMs: 0,
        host: '198.51.100.44',
        port: 28960,
      ),
    );
    final m = model(net: coldNet)..hasFeedUrl = () => true;
    addTearDown(m.dispose);
    m.chooseGame(cod4.name);
    await pumpEventQueue();
    expect(coldNet.refreshIndexCalls, 1);
    expect(coldNet.scans, 0);

    scanGate.complete();
    await pumpEventQueue();
    expect(coldNet.scans, 1);
    expect(coldNet.sawFeedGameOnScan, isTrue);
    expect(m.view, hasLength(1));
    expect((m.view.single.rec.bots, m.view.single.rec.extraBots), (8, 8));
  });

  test('disabling reHLSW Master skips the cold-start feed index wait', () async {
    final cod4 = catalog.byKey('callofduty4')!;
    final hungIndex = Completer<bool>();
    final coldNet = _ColdFeedScanNet(
      onRefreshIndex: () => hungIndex.future,
      feedRow: ServerRecord(
        name: 'CoD4 Direct Master Server',
        game: cod4.name,
        players: 4,
        max: 32,
        map: 'mp_crash',
        pingMs: 25,
        host: '198.51.100.45',
        port: 28960,
      ),
    );
    final m = model(net: coldNet)..hasFeedUrl = () => true;
    addTearDown(m.dispose);
    m.setSourceOn(cod4.name, 'reHLSW Master', false);
    expect(m.sourcesOff(cod4.name), contains('rehlsw master'));

    m.chooseGame(cod4.name);
    await pumpEventQueue();
    expect(coldNet.refreshIndexCalls, 0, reason: 'disabled reHLSW Master must not trigger refreshFeedIndex wait');
    expect(coldNet.scans, 1, reason: 'scan must proceed immediately without 1.2s wait');
  });

  test('unsigned self-build CoreNet.scan sends 0 HTTP calls to official feed and falls back cleanly to direct masters', () async {
    final clock = FakeClock();
    final requestedUrls = <String>[];
    final net = FakeNetwork(clock)
      ..webAll = (url, _) {
        requestedUrls.add(url);
        return HttpAnswer(403, Uint8List(0));
      };
    final cs16 = catalog.byKey('counterstrike16')!;
    final valveSlot = slotFor(catalog, cs16)!;
    final firstMaster = parseMasterTarget(valveSlot.defaults.first, valveSlot.defaultPort);
    net.names[firstMaster.host] = '198.51.100.10';
    final reply = BytesBuilder()
      ..add(const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A])
      ..add(const <int>[8, 8, 4, 55, 27015 >> 8, 27015 & 0xFF])
      ..add(const <int>[0, 0, 0, 0, 0, 0]);
    net.udpServer('198.51.100.10', firstMaster.port > 0 ? firstMaster.port : 27011).onPrefix(const <int>[0x31, 0xFF], [reply.takeBytes()]);
    net.udpServer('8.8.4.55', 27015).onPrefix(
      const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54],
      [_a2sInfoPkt(name: 'Direct Master CS', map: 'de_dust2', players: 4, max: 32)],
    );

    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(
      env,
      steamKey: () => '',
      feedUrl: () => defaultSteamFeedUrl,
      feedAuth: FeedAuth.unconfigured(appVersion: '1.1.0'),
      wallNow: () => DateTime.utc(2026, 12, 30, 10, 0, 0),
    );

    final res = await clock.run(() => coreNet.scan(cs16, dropFakes: true));
    expect(requestedUrls, isEmpty, reason: 'unsigned self-build must never hit master.rehlsw.workers.dev');
    expect(res.rows.map((r) => r.host), contains('8.8.4.55'));
    expect(
      res.sources.any((s) => s.name == 'Steam' && s.provider == 'no answer'),
      isFalse,
      reason: 'unsigned self-build must not report Steam: no answer noise',
    );
  });

  test('CoreNet.clearMasters clears StaticFeed 3-minute cache so Refresh All fetches fresh feed data', () async {
    final clock = FakeClock();
    var hits = 0;
    const feedBase = 'https://lists.example.org/v1';
    final nowUtc = DateTime.utc(2026, 12, 31, 15, 0, 0);
    final payload = jsonEncode(<String, Object?>{
      'v': 1,
      'updated': nowUtc.toIso8601String(),
      'game': 'counterstrike16',
      'servers': <Object?>[
        <Object?>['198.51.100.77', 27015, 27015, 'Feed CS 1.6', 'de_dust2', 10, 32, 0, 0, 0, '1.1.2.7'],
      ],
    });
    final netRaw = _AsyncUrlFakeNetwork(clock, (url, headers) async {
      if (url == '$feedBase/counterstrike16.json.gz') {
        hits++;
        return HttpAnswer(200, Uint8List.fromList(gzip.encode(utf8.encode(payload))));
      }
      return HttpAnswer(404, Uint8List(0));
    });
    final env = QueryEnv(catalog: catalog, net: netRaw, clock: clock);
    final core = CoreNet(env, feedUrl: () => feedBase, wallNow: () => nowUtc);
    final cs16 = catalog.byKey('counterstrike16')!;

    await clock.run(() => core.scan(cs16, dropFakes: true));
    expect(hits, 1);

    // Without clearMasters, a second scan within 3 minutes hits the in-memory StaticFeed cache.
    await clock.run(() => core.scan(cs16, dropFakes: true));
    expect(hits, 1);

    // Calling clearMasters (as Refresh All does) clears StaticFeed cache so the next scan refetches.
    core.clearMasters();
    await clock.run(() => core.scan(cs16, dropFakes: true));
    expect(hits, 2);
  });

  test('ServersModel revalidates known non-Steam feed-game membership on scan past TTL', () async {
    final cod4 = catalog.byKey('callofduty4')!;
    var allowGameInIndex = true;
    final coldNet = _ColdFeedScanNet(
      onRefreshIndex: () async => true,
      feedRow: ServerRecord(
        name: 'CoD4 Server',
        game: cod4.name,
        players: 4,
        max: 32,
        map: 'mp_crash',
        pingMs: 20,
        host: '198.51.100.88',
        port: 28960,
      ),
    )..feedGames = const <String>{'callofduty4'};
    coldNet.onRefreshOverride = () {
      coldNet.feedGames = allowGameInIndex ? const <String>{'callofduty4'} : const <String>{};
      return true;
    };
    final m = model(net: coldNet)..hasFeedUrl = () => true;
    addTearDown(m.dispose);

    // Even though callofduty4 is already in feedGames, scan still calls refreshFeedIndex() so removed games drop out.
    allowGameInIndex = false;
    m.chooseGame(cod4.name);
    await pumpEventQueue();
    expect(coldNet.refreshIndexCalls, 1);
    expect(coldNet.sawFeedGameOnScan, isFalse);
  });

  test('PausableServerTracker stops carrying stale players after maxPlayerCarryTicks', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final oa = catalog.byKey('openarena')!;
    final getstatus = _q3Pkt('getstatus\n');
    final getinfo = _q3Pkt('getinfo xxx');
    final statusReply = _q3Pkt(
      'statusResponse\n'
      '\\sv_hostname\\OA Arena\\mapname\\oa_dm1\\sv_maxclients\\16\\version\\ioq3 1.36 linux\\protocol\\71\\g_gametype\\0\n'
      '12 40 "Alice"\n'
      '4 35 "Bob"\n',
    );
    final sameMapInfo = _q3Pkt(
      'infoResponse\n'
      '\\hostname\\OA Arena\\mapname\\oa_dm1\\clients\\2\\sv_maxclients\\16\\protocol\\71\\gametype\\0\n',
    );

    final srv = net.udpServer('198.51.100.62', 27960)..on(getstatus, [statusReply]);
    final results = <LiveResult>[];
    final tracker = PausableServerTracker(
      queries,
      oa,
      '198.51.100.62',
      27960,
      onAnswer: (res, ok) {
        if (ok) results.add(res);
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(500);
      expect(results, hasLength(1));
      expect(results[0].players, hasLength(2));

      srv
        ..silence()
        ..on(getinfo, [sameMapInfo]);
      // Carry ticks 1 and 2 succeed; tick 3 exceeds maxPlayerCarryTicks and clears stale players.
      await clock.delay(16000);
      tracker.stop();
    });

    expect(results.length, greaterThanOrEqualTo(4));
    expect(results[1].players, hasLength(2));
    expect(results[2].players, hasLength(2));
    expect(results[3].players, isEmpty, reason: 'stale players must expire after maxPlayerCarryTicks');
  });

  test('AdaptiveGoldsrcTracker emits tagged INFO+PLAYER partial before dead A2S_RULES timeout and backs off cvars=0 rules', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final adapter = GoldsrcQueryAdapter();
    final queries = Queries(env, challengeCache: adapter.challengeCache);
    final cs = catalog.byKey('halflife_steam')!;
    const infoReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54, ...[83, 111, 117, 114, 99, 101, 32, 69, 110, 103, 105, 110, 101, 32, 81, 117, 101, 114, 121, 0]];
    const playerReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 0xFF, 0xFF, 0xFF, 0xFF];
    const chalPkt = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x41, 1, 2, 3, 4];
    const playerChalReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 1, 2, 3, 4];

    // Server answers A2S_INFO and A2S_PLAYER cleanly, but NEVER answers A2S_RULES (0x56).
    net.udpServer('198.51.100.55', 27015)
      ..on(infoReq, [_a2sInfoPkt(name: 'NoRules Pub', map: 'de_dust2', players: 1, max: 16)])
      ..on(playerReq, [chalPkt])
      ..on(playerChalReq, [_a2sPlayersPkt(const <(String, int, double)>[('Alice', 10, 120.0)])]);

    final partialPlayersAt = <int>[];
    final answerTimes = <int>[];
    final partialSeqs = <(int, int)>[];
    final answerSeqs = <(int, int)>[];
    final tracker = AdaptiveGoldsrcTracker(
      queries,
      cs,
      '198.51.100.55',
      27015,
      adapter: adapter,
      onPartial: (p) {
        if (p.playersReceived) {
          partialPlayersAt.add(clock.nowMs());
          partialSeqs.add((p.liveTrackerGen, p.liveTickSeq));
        }
      },
      onAnswer: (res, ok) {
        if (ok) {
          answerTimes.add(clock.nowMs());
          answerSeqs.add((res.liveTrackerGen, res.liveTickSeq));
        }
      },
    );

    await clock.run(() async {
      await tracker.start();
      // Tick 1 PLAYER partial arrives well before the A2S_RULES timeout completes!
      await clock.delay(250);
      expect(partialPlayersAt, hasLength(1));
      expect(partialSeqs.first.$2, 1);

      // Run past 35s: because cvars=0 backed off to 60s, tick at 30s must NOT re-stall on A2S_RULES!
      await clock.delay(35000);
      tracker.stop();
    });

    expect(answerSeqs.first, partialSeqs.first, reason: 'final answer shares exact (gen, tickSeq) with its PLAYER partial');
    // Check that consecutive ticks after tick 1 maintain >= minLiveBurstGapMs spacing without 30s rules stall.
    expect(answerTimes.length, greaterThanOrEqualTo(30));
    for (var i = 2; i < answerTimes.length; i++) {
      final gap = answerTimes[i] - answerTimes[i - 1];
      expect(gap, greaterThanOrEqualTo(AdaptiveGoldsrcTracker.minLiveBurstGapMs));
      expect(gap, lessThan(1300), reason: '30s tick must not stall on dead A2S_RULES during 60s backoff');
    }
  });
}

class _AsyncUrlFakeNetwork extends FakeNetwork {
  _AsyncUrlFakeNetwork(super.clock, this._handler);

  final Future<HttpAnswer?> Function(String url, Map<String, String> headers) _handler;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) {
    asked.add(url);
    return _handler(url, headers ?? const <String, String>{});
  }
}

class _ColdFeedScanNet extends FakeNet {
  _ColdFeedScanNet({
    required this.onRefreshIndex,
    required this.feedRow,
  });

  final Future<bool> Function() onRefreshIndex;
  final ServerRecord feedRow;
  bool Function()? onRefreshOverride;
  int refreshIndexCalls = 0;
  bool sawFeedGameOnScan = false;

  @override
  Future<bool> refreshFeedIndex({bool force = false}) async {
    refreshIndexCalls++;
    if (onRefreshOverride != null) {
      return onRefreshOverride!();
    }
    final changed = await onRefreshIndex();
    if (changed) {
      feedGames = const <String>{'callofduty4'};
    }
    return changed;
  }

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    scans++;
    sawFeedGameOnScan = hasFeedGame(d.key);
    listed?.call(<ServerRecord>[feedRow]);
    return InternetResult(<ServerRecord>[feedRow], feedUsed: sawFeedGameOnScan);
  }
}

class _FeedRescanNet extends FakeNet {
  _FeedRescanNet({
    required this.feedRow,
    required this.liveRow,
    required this.stamp,
  }) : super(feedUsed: true);

  final ServerRecord feedRow;
  final ServerRecord liveRow;
  final DateTime Function() stamp;

  @override
  DateTime? feedSnapshotUpdated(GameDef d) => stamp();

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    scans++;
    listed?.call([feedRow]);
    found?.call(liveRow);
    return InternetResult([liveRow], feedUsed: true);
  }
}
