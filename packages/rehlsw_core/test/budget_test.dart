/// Packet budget (02-queries rules 81, 87 to 90; 03-masters rules 66 to 69): every path counted on the wire with fakes.
/// Budget per server: one operation per 2.5 s, a second caller joins a running one, at most 12 packets in a row then one a second.
/// Masters: requests to one master 5 s apart, Refresh within 60 s from the cache, blocked DNS answers never asked.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'uncovered_paths_test.dart' as up;

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> l1(String s) => latin1.encode(s);

/// A Quake 3 server: getstatus and getinfo.
FakeUdpServer q3(FakeNetwork net, String host, int port) => net.udpServer(host, port)
  ..onPrefix([...ff4, ...l1('getstatus')], [
    [...ff4, ...l1('statusResponse\n\\sv_hostname\\Red Rail\\mapname\\q3dm6\\sv_maxclients\\16\\protocol\\68\n0 50 "Ben"\n')],
  ])
  ..onPrefix([...ff4, ...l1('getinfo')], [
    [...ff4, ...l1('infoResponse\n\\hostname\\Red Rail\\mapname\\q3dm6\\clients\\1\\sv_maxclients\\16\\protocol\\68')],
  ]);

/// A UT99 server on its query port (GameSpy 1).
FakeUdpServer ut99(FakeNetwork net, String host, int qport) {
  final info = l1('\\hostname\\UT Server\\hostport\\${qport - 1}\\mapname\\DM-Deck16][\\numplayers\\2\\maxplayers\\16\\gametype\\DeathMatchPlus\\gamever\\436\\final\\\\queryid\\1.1');
  return net.udpServer(host, qport)
    ..onPrefix(l1('\\info\\'), [info])
    ..onPrefix(l1('\\basic\\\\info'), [info, l1('\\player_0\\Ben\\frags_0\\3\\ping_0\\40\\final\\\\queryid\\2.1')])
    ..onPrefix(l1('\\basic\\'), [l1('\\gamename\\ut\\gamever\\436\\location\\0\\final\\\\queryid\\1.2')])
    ..onPrefix(l1('\\status\\'), [l1('\\password\\False\\final\\\\queryid\\1.3')])
    ..onPrefix(l1('\\players\\'), [l1('\\player_0\\Ben\\frags_0\\3\\ping_0\\40\\final\\\\queryid\\3.1')]);
}

/// A dpmaster that lists [eps] for every protocol.
FakeUdpServer dpm(FakeNetwork net, String host, List<Endpoint> eps) {
  final b = BytesBuilder()..add([...ff4, ...l1('getserversResponse')]);
  for (final e in eps) {
    final p = e.host.split('.').map(int.parse).toList();
    b.add([0x5C, ...p, e.port >> 8, e.port & 0xFF]);
  }
  b.add([0x5C, 0x45, 0x4F, 0x54, 0, 0, 0]);
  return net.udpServer(host, 27950)..onPrefix([...ff4, ...l1('getservers')], [b.takeBytes()]);
}

/// A Source server with one challenge for every query (as real ones do).
FakeUdpServer a2sServer(FakeNetwork net, Endpoint ep) {
  const c = [1, 2, 3, 4];
  return net.udpServer(ep.host, ep.port)
    ..on(up.infoReq, [
      [...ff4, 0x41, ...c]
    ])
    ..on([...up.infoReq, ...c], [up.a2sInfo('Big Server', 'de_dust2', 2, 32)])
    ..on([...ff4, 0x55, ...ff4], [
      [...ff4, 0x41, ...c]
    ])
    ..on([...ff4, 0x55, ...c], [
      up.players([('alice', 12, 300.5), ('bob', -1, 61.0)])
    ])
    ..on([...ff4, 0x56, ...ff4], [
      [...ff4, 0x41, ...c]
    ])
    ..on([...ff4, 0x56, ...c], [
      [...ff4, 0x45, 1, 0, ...l1('sv_cheats'), 0, ...l1('0'), 0]
    ]);
}

class Rig {
  Rig({int replyDelayMs = 1}) {
    clock = FakeClock();
    fake = FakeNetwork(clock, replyDelayMs: replyDelayMs);
    wire = CountingNetwork(fake, clock);
    env = QueryEnv(catalog: catalog, net: wire, clock: clock);
    q = Queries(env);
  }
  static final Catalog catalog = shippedCatalog();
  late final FakeClock clock;
  late final FakeNetwork fake;
  late final CountingNetwork wire;
  late final QueryEnv env;
  late final Queries q;
  GameDef game(String name) => catalog.byName(name)!;
}

/// Stand-in public address (anycast DNS net): only the fake network ever sees it.
const Endpoint q3a = Endpoint('9.9.9.10', 27960);
const Endpoint uta = Endpoint('203.0.113.20', 7779);

void main() {
  trafficTests();
  trackTests();
  test('five callers ask one server at the same moment: one probe on the wire (rule 87)', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    final d = r.game('Quake 3 Arena');
    final got = await r.clock.run(() => Future.wait([for (var i = 0; i < 5; i++) r.q.probe(d, q3a)]));
    print('five probes at once:\n${r.wire.report()}');
    expect(got.every((f) => f != null), isTrue);
    expect(r.wire.to(q3a).length, 1);
  });

  test('a probe every 500 ms for 30 s: at most one operation per 2.5 s on the wire (rule 81)', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    final d = r.game('Quake 3 Arena');
    await r.clock.run(() async {
      final runs = <Future<void>>[];
      for (var t = 0; t < 30000; t += 500) {
        runs.add(r.q.probe(d, q3a));
        await r.clock.delay(500);
      }
      await Future.wait(runs);
    });
    print('probe every 500 ms, 30 s:\n${r.wire.report()}');
    expect(r.wire.maxIn(q3a, 2500), lessThanOrEqualTo(1));
    expect(r.wire.to(q3a).length, lessThanOrEqualTo(13));
  });

  test('a status probe while the detail runs joins the detail: no second query (rule 87)', () async {
    final r = Rig(replyDelayMs: 25);
    ut99(r.fake, uta.host, uta.port);
    final d = r.game('Unreal Tournament');
    await r.clock.run(() async {
      final live = r.q.live(d, uta.host, uta.port - 1, queryPort: uta.port);
      await r.clock.delay(10);
      final probe = await r.q.probe(d, uta);
      expect(probe?.name, 'UT Server');
      expect((await live).info?.name, 'UT Server');
    });
    print('detail and probe together:\n${r.wire.report()}');
    expect(r.wire.kinds(uta).keys.toSet(), {r'\basic\', r'\players\'});
  });

  test('a UT99 detail names its query port, so the next query goes there again, not to the game port (rule 91)', () async {
    final r = Rig();
    ut99(r.fake, uta.host, uta.port);
    final d = r.game('Unreal Tournament');
    final res = await r.clock.run(() => r.q.live(d, uta.host, uta.port - 1, queryPort: uta.port));
    expect(res.info?.port, uta.port - 1);
    expect(res.info?.queryPort, uta.port);
    final again = await r.clock.run(() => r.q.live(d, uta.host, res.info!.port, queryPort: res.info!.queryPort));
    expect(again.info?.name, 'UT Server');
    expect(r.wire.sent.every((p) => p.to == uta), isTrue);
  });

  test('UT99 list pass (70 servers on one address) then Refresh at once: the second pass keeps 2.5 s from the first (rule 9, 81)', () async {
    final r = Rig();
    final eps = [for (var i = 0; i < 70; i++) Endpoint(uta.host, 7779 + i * 10)];
    for (final e in eps) {
      ut99(r.fake, e.host, e.port);
    }
    final d = r.game('Unreal Tournament');
    final one = await r.clock.run(() => probeList(r.q, d, eps));
    final firstEnd = r.clock.nowMs();
    print('70 UT99 servers on one address: the pass took ${(firstEnd / 1000).toStringAsFixed(1)} s');
    final two = await r.clock.run(() => probeList(r.q, d, eps));
    print('UT99 list pass, then again:\n${r.wire.report()}');
    print('per address: max ${r.wire.maxIn(uta, 1000, anyPort: true)} packets/1s, ${r.wire.to(uta, anyPort: true).length} in all');
    expect(one.length, 70);
    expect(two.length, 70);
    expect(r.wire.maxIn(uta, 1000, anyPort: true), lessThanOrEqualTo(24 + 16));
    expect(firstEnd, lessThan(60000));
    for (final e in eps) {
      final l = r.wire.to(e);
      final second = l.where((p) => p.at >= firstEnd).toList();
      final firstLast = l.where((p) => p.at < firstEnd).last.at;
      expect(second.first.at - firstLast, greaterThanOrEqualTo(2500 - 1500), reason: '$e');
      expect(r.wire.maxIn(e, 1000), lessThanOrEqualTo(12));
    }
  });

  // the rest pass retries up to restSilentIpCap (10) silent servers on an active address within restBudgetMaxMs (10 s).
  test('rest pass of a busy WON address: silent servers up to cap retry and recover late answers within budget (rule 89)', () async {
    final r = Rig();
    final d = r.game('Half-Life (WON)');
    List<int> details(String name) => [...ff4, 0x6D, ...l1('x\x00$name\x00crossfire\x00valve\x00Half-Life\x00'), 2, 16, 46, 0x64, 0x6C, 0, 0, 0, 0];
    const busy = '203.0.113.40';
    final eps = <Endpoint>[];
    for (var i = 0; i < 56; i++) {
      final e = Endpoint('198.51.100.${i + 1}', 27015);
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, ...l1('details')], [details('Quick $i')]);
      eps.add(e);
    }
    r.fake.udpServer(busy, 27015).onPrefix([...ff4, ...l1('details')], [details('Busy main')]);
    eps.add(const Endpoint(busy, 27015));
    for (var i = 0; i < 4; i++) {
      r.fake.udpServer(busy, 27100 + i);
      eps.add(Endpoint(busy, 27100 + i));
    }
    for (var i = 0; i < 4; i++) {
      r.fake.udpServer(busy, 27200 + i).onFrom(3, [...ff4, ...l1('details\x00')], [details('Late $i')]);
      eps.add(Endpoint(busy, 27200 + i));
    }
    final rows = await r.clock.run(() => probeList(r.q, d, eps));
    print('busy WON address: ${rows.length} rows in ${(r.clock.nowMs() / 1000).toStringAsFixed(1)} s');
    expect(rows.where((f) => f.name.startsWith('Late')).length, 4);
    expect(rows.length, 61);
  });

  test('rest pass excludes half-dead multi-port IPs with more than 10 silent ports to avoid multi-minute tails', () async {
    final r = Rig();
    final d = r.game('Half-Life (WON)');
    List<int> details(String name) => [...ff4, 0x6D, ...l1('x\x00$name\x00crossfire\x00valve\x00Half-Life\x00'), 2, 16, 46, 0x64, 0x6C, 0, 0, 0, 0];
    const halfDead = '203.0.113.41';
    final eps = <Endpoint>[];
    for (var i = 0; i < 40; i++) {
      final e = Endpoint('198.51.100.${i + 1}', 27015);
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, ...l1('details')], [details('Quick $i')]);
      eps.add(e);
    }
    r.fake.udpServer(halfDead, 27015).onPrefix([...ff4, ...l1('details')], [details('Alive main')]);
    eps.add(const Endpoint(halfDead, 27015));
    for (var i = 0; i < 24; i++) {
      r.fake.udpServer(halfDead, 27100 + i);
      eps.add(Endpoint(halfDead, 27100 + i));
    }
    final t0 = r.clock.nowMs();
    final rows = await r.clock.run(() => probeList(r.q, d, eps));
    final elapsed = r.clock.nowMs() - t0;
    expect(rows.length, 41);
    expect(restBudgetMaxMs, 10000);
    expect(elapsed, lessThan(15000), reason: 'half-dead 24-port IP skipped in _single, no 4-minute tail');
  });

  test('massive quick list caps _single rest pass budget at restMassiveQuickBudgetMaxMs (2.5 s)', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${1 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(up.infoReq, [up.a2sInfo('Live $i', 'de_dust2', 4, 32, proto: 48)]);
      eps.add(ep);
    }
    // 10 live IPs each with 1 answered port and 8 silent ports (<= restSilentIpCap -> enters _single).
    for (var ip = 1; ip <= 10; ip++) {
      final host = '9.77.0.$ip';
      r.fake.udpServer(host, 27015).on(up.infoReq, [up.a2sInfo('Alive $ip', 'de_dust2', 5, 32, proto: 48)]);
      eps.add(Endpoint(host, 27015));
      for (var p = 1; p <= 8; p++) {
        r.fake.udpServer(host, 27015 + p);
        eps.add(Endpoint(host, 27015 + p));
      }
    }
    expect(restMassiveQuickBudgetMaxMs, 2500);
    final t0 = r.clock.nowMs();
    final rows = await r.clock.run(() => probeList(r.q, d, eps), limitMs: 60000);
    final elapsed = r.clock.nowMs() - t0;
    expect(rows.length, 1010);
    // Bulk (~3.6 s) + capped 2.5 s rest pass stays far below the old 10 s rest pass tail.
    expect(elapsed, lessThan(9000));
  });

  test('a server sent 30 packets at once gets 12, then one a second (rule 88)', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    await r.clock.run(() async {
      final u = (await r.env.net.udp(q3a.host, q3a.port))!;
      for (var i = 0; i < 30; i++) {
        await u.send([...ff4, ...l1('getstatus\n')]);
      }
      u.close();
    });
    print('30 packets at once:\n${r.wire.report()}');
    expect(r.wire.maxIn(q3a, 1000), lessThanOrEqualTo(12));
    expect(r.wire.maxIn(q3a, 10000), lessThanOrEqualTo(12 + 10));
  });

  test('dpmaster: three protocols on one master start 5 s apart; Refresh within 60 s from the cache (03 rules 66, 68)', () async {
    final r = Rig();
    const m = Endpoint('198.51.100.1', 27950);
    r.fake.names['master.example.org'] = m.host;
    dpm(r.fake, m.host, [q3a]);
    q3(r.fake, q3a.host, q3a.port);
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68,master.example.org/27950/71,master.example.org/27950/43');
    final lists = InternetLists(r.env);
    final a = await r.clock.run(() => lists.list(d));
    expect(a.rows.length, 1);
    final ats = [for (final p in r.wire.to(m)) p.at];
    print('dpmaster requests at $ats ms');
    expect(ats.length, 3);
    expect(ats[1] - ats[0], greaterThanOrEqualTo(5000));
    expect(ats[2] - ats[1], greaterThanOrEqualTo(5000));
    await r.clock.run(() => r.clock.delay(20000));
    refreshAll(lists);
    final b = await r.clock.run(() => lists.list(d));
    expect(b.rows.length, 1);
    print('master packets after Refresh 20 s later: ${r.wire.to(m).length - 3}');
    expect(r.wire.to(m).length, 3);
  });

  test('a master name the DNS answers with 0.0.0.0 is never asked and is reported as blocked by the DNS (03 rule 67)', () async {
    final r = Rig();
    r.fake.names['master.hypercoop.example'] = '0.0.0.0';
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.hypercoop.example/27950/68');
    final res = await r.clock.run(() => InternetLists(r.env).list(d));
    print('sent: ${r.wire.sent.map((p) => p.to).toList()}  sources: ${res.sources.map((s) => '${s.name} ${s.provider}').toList()}');
    expect(r.wire.sent, isEmpty);
    expect(res.sources.single.provider, 'dns blocked');
  });

  test('master DNS answers are kept an hour: two scans, one lookup (03 rule 67)', () async {
    final r = Rig();
    var lookups = 0;
    r.fake.names['master.example.org'] = '198.51.100.1';
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68');
    final counted = _CountResolve(r.env.net, () => lookups++);
    final env = QueryEnv(catalog: r.env.catalog, net: counted, clock: r.clock);
    final lists = InternetLists(env);
    await r.clock.run(() => lists.list(d));
    lists.cache.clear();
    await r.clock.run(() => lists.list(d));
    expect(lookups, 1);
  });
}

void trackTests() {
  test('tracking one Quake 3 server for 60 s: a tick 1 s after each answer, one packet each, never two at once (06 S13)', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    final t = ServerTracker(r.q, r.game('Quake 3 Arena'), q3a.host, q3a.port);
    var answers = 0;
    t.onAnswer = (res, ok) => answers += ok ? 1 : 0;
    await r.clock.run(() async {
      await t.start();
      await r.clock.delay(60000);
      t.stop();
    });
    print('track Quake 3 60 s: ${t.ticks} ticks\n${r.wire.report()}');
    expect(answers, t.ticks);
    expect(r.wire.maxIn(q3a, 1000), 1);
    expect(r.wire.to(q3a).length, inInclusiveRange(30, 60));
    expect(r.env.gate.tracked(q3a.host, q3a.port), isFalse);
  });

  test('while tracked, a probe, a detail and a list pass of that server take the tracked answer: nothing more on the wire', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    final d = r.game('Quake 3 Arena');
    final t = ServerTracker(r.q, d, q3a.host, q3a.port);
    await r.clock.run(() async {
      await t.start();
      await r.clock.delay(5000);
      final n = r.wire.to(q3a).length;
      final p = await r.q.probe(d, q3a);
      final l = await r.q.live(d, q3a.host, q3a.port);
      final list = await probeList(r.q, d, [q3a]);
      expect(p?.name, 'Red Rail');
      expect(l.info?.name, 'Red Rail');
      expect(list.single.name, 'Red Rail');
      expect(r.wire.to(q3a).length, n);
      t.stop();
    });
  });

  test('a silent server: after 2 timeouts 5 s, after 5 timeouts 15 s apart (06 S13)', () async {
    final r = Rig();
    const quiet = Endpoint('9.9.9.11', 27960);
    final t = ServerTracker(r.q, r.game('Quake 3 Arena'), quiet.host, quiet.port);
    await r.clock.run(() async {
      await t.start();
      await r.clock.delay(60000);
      t.stop();
    });
    final at = [for (final p in r.wire.to(quiet)) p.at];
    print('track a silent server 60 s: requests at $at');
    expect([trackWaitMs(0), trackWaitMs(1), trackWaitMs(2), trackWaitMs(4), trackWaitMs(5), trackWaitMs(9)], [1000, 1000, 5000, 5000, 15000, 15000]);
    expect(t.ticks, lessThanOrEqualTo(7));
    expect(at.length, lessThanOrEqualTo(14));
  });

  test('tracking a Source server: info and players every tick, the rules on the first tick and every 30 s (06 S13)', () async {
    final r = Rig();
    const src = Endpoint('9.9.9.12', 27015);
    a2sServer(r.fake, src);
    final t = ServerTracker(r.q, r.game('Counter-Strike: Source'), src.host, src.port);
    await r.clock.run(() async {
      await t.start();
      await r.clock.delay(65000);
      t.stop();
    });
    final k = r.wire.kinds(src);
    print('track Source 65 s: ${t.ticks} ticks $k\n${r.wire.report()}');
    expect(t.last?.players.length, 2);
    expect(t.last?.rules, isNotEmpty);
    expect(k['A2S_RULES'], lessThanOrEqualTo(3 * 2));
    // the challenge is used again: about 2 packets a tick (info and players)
    expect((k['A2S_INFO']! + k['A2S_PLAYER']!) / t.ticks, lessThanOrEqualTo(2.2));
    expect(r.wire.maxIn(src, 1000), lessThanOrEqualTo(6));
  });

  test('a stale A2S challenge: the server sends a fresh one, it is taken and kept (06 S13)', () async {
    final r = Rig();
    const src = Endpoint('9.9.9.13', 27015);
    a2sServer(r.fake, src);
    r.fake.udpServer(src.host, src.port)
      ..on([...up.infoReq, 9, 9, 9, 9], [
        [...ff4, 0x41, 1, 2, 3, 4]
      ])
      ..on([...ff4, 0x55, 9, 9, 9, 9], [
        [...ff4, 0x41, 1, 2, 3, 4]
      ]);
    r.env.gate.setChallenge(src.host, src.port, const [9, 9, 9, 9], true);
    final d = r.game('Counter-Strike: Source');
    final res = await r.clock.run(() => r.q.track(d, src.host, src.port));
    expect(res.info?.name, 'Big Server');
    expect(res.players.length, 2);
    expect(r.env.gate.challengeOf(src.host, src.port)?.$1, [1, 2, 3, 4]);
    final n = r.wire.to(src).length;
    await r.clock.run(() => r.clock.delay(3000));
    final again = await r.clock.run(() => r.q.track(d, src.host, src.port));
    expect(again.players.length, 2);
    expect(r.wire.to(src).length - n, 2);
  });

  test('player times: first seen on the injected clock, estimated; a player who leaves is forgotten; A2S sends its own', () async {
    final c = FakeClock();
    final pt = PlayerTimes(c);
    pt.see(const [PlayerInfo('Ben', 1, '40'), PlayerInfo('Ben', 0, '50')]);
    await c.run(() => c.delay(65000));
    pt.see(const [PlayerInfo('Ben', 1, '40'), PlayerInfo('Ben', 0, '50'), PlayerInfo('Dana', 0, '30')]);
    expect(PlayerTimes.keysOf(const [PlayerInfo('Ben', 1, ''), PlayerInfo('Ben', 0, '')]), ['Ben', 'Ben#2']);
    expect(pt.of('Ben'), (65, true));
    expect(pt.of('Ben#2'), (65, true));
    expect(pt.of('Dana'), (0, true));
    pt.see(const [PlayerInfo('Dana', 0, '30')]);
    expect(pt.of('Ben'), isNull);
    expect(PlayerTimes(c, realTime: true).of('Ben'), isNull);
  });
}

void trafficTests() {
  test('traffic: bytes and packets in and out of queries, masters and HTTP, a rate over the last seconds (03 rule 70)', () async {
    final r = Rig();
    q3(r.fake, q3a.host, q3a.port);
    r.fake.web['https://lists.example.org/a.json'] = (u, h) => HttpAnswer(200, Uint8List(1000));
    final d = r.game('Quake 3 Arena');
    await r.clock.run(() async {
      await r.q.probe(d, q3a);
      await r.env.net.getUrl('https://lists.example.org/a.json', maxBytes: 4000, timeoutMs: 1000);
      await r.clock.delay(1000);
    });
    final t = r.env.traffic;
    final out = r.wire.sent.where((p) => p.via == 'udp').fold(0, (a, p) => a + p.bytes.length);
    expect(t.packetsOut, 2);
    expect(t.bytesOut, out + 'https://lists.example.org/a.json'.length);
    expect(t.packetsIn, 2);
    expect(t.bytesIn, greaterThan(1000));
    final (rin, rout) = t.rate(seconds: 2);
    expect(rin, t.bytesIn / 2);
    expect(rout, t.bytesOut / 2);
    await r.clock.run(() => r.clock.delay(5000));
    expect(t.rate(seconds: 2), (0.0, 0.0));
  });
}

/// Refresh all of the Servers window (05 L26).
void refreshAll(InternetLists l) => l.refreshMasters();

class _CountResolve extends CountingNetwork {
  _CountResolve(Network inner, this.onResolve) : super(inner, FakeClock());
  final void Function() onResolve;
  @override
  Future<String?> resolve(String host, int timeoutMs) {
    onResolve();
    return super.resolve(host, timeoutMs);
  }
}
