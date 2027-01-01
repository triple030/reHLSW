import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart'
    show GoldsrcFamily, a2sDetailsRequest, a2sInfoRequest, parseSourceInfo, rustCountsFromKeywords, usesLegacyGoldSrcDetails;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;
import 'uncovered_paths_test.dart' show a2sInfo, ff4, infoReq, players;

/// Splits a GoldSrc payload into [parts] FE FF FF FF fragments (high nibble = index, low nibble = total).
List<List<int>> _splitGoldsrcN(List<int> payload, int parts, {int id = 13}) {
  final out = <List<int>>[];
  final chunk = (payload.length + parts - 1) ~/ parts;
  for (var idx = 0; idx < parts; idx++) {
    final start = idx * chunk;
    final end = (start + chunk > payload.length) ? payload.length : start + chunk;
    out.add([
      0xFE,
      0xFF,
      0xFF,
      0xFF,
      id & 0xFF,
      (id >> 8) & 0xFF,
      (id >> 16) & 0xFF,
      (id >> 24) & 0xFF,
      (idx << 4) | parts,
      ...payload.sublist(start, end),
    ]);
  }
  return out;
}

List<int> _detailsPkt(String name, String map, String folder, String desc, int proto) => [
      ...ff4,
      0x6D,
      ...utf8.encode('192.168.0.101:27015\x00$name\x00$map\x00$folder\x00$desc\x00'),
      2,
      16,
      proto,
      0x64,
      0x6C,
      0,
      0,
    ];

List<int> _rulesPayload(Map<String, String> kv) {
  final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
  kv.forEach((k, v) {
    out.addAll(utf8.encode('$k\x00$v\x00'));
  });
  return out;
}

/// Splits a GoldSrc payload into two FE FF FF FF fragments (id, packet byte: high nibble = index, low nibble = total).
List<List<int>> _splitGoldsrc(List<int> payload, {int id = 13}) {
  final mid = payload.length ~/ 2;
  List<int> frag(int idx, List<int> slice) => [
        0xFE,
        0xFF,
        0xFF,
        0xFF,
        id & 0xFF,
        (id >> 8) & 0xFF,
        (id >> 16) & 0xFF,
        (id >> 24) & 0xFF,
        (idx << 4) | 2,
        ...slice,
      ];
  return [
    frag(0, payload.sublist(0, mid)),
    frag(1, payload.sublist(mid)),
  ];
}

void main() {
  test('defaultProbe waits past 0x6D proto=0 for A2S_INFO 0x41 challenge and 0x49 proto=48', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6');
    const ep = Endpoint('192.168.0.101', 27015);
    const chal = [0x83, 0x65, 0x43, 0x9A];
    r.fake.udpServer(ep.host, ep.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('CS 1.5 Matchmaking Test', 'de_dust2', 'cstrike', 'Counter-Strike', 0)])
      ..on(infoReq, [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...infoReq, ...chal], [a2sInfo('CS 1.5 Matchmaking Test', 'de_dust2', 0, 12, proto: 48)]);

    final t0 = r.clock.nowMs();
    final got = await r.clock.run(() => r.q.probe(d, ep));
    final elapsed = r.clock.nowMs() - t0;

    expect(got, isNotNull);
    expect(got!.proto, 48);
    expect(got.version, '1.1.2.x (P48)');
    expect(elapsed, lessThan(200));
  });

  test('defaultProbe keeps genuine old WON 0x6D proto=46 immediately and falls back to proto=0 on A2S_INFO timeout', () async {
    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    final csDef = r.game('Counter-Strike 1.6');

    const epWon = Endpoint('192.168.0.102', 27015);
    r.fake.udpServer(epWon.host, epWon.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Old WON', 'de_dust', 'cstrike', 'Counter-Strike', 46)]);

    final t0 = r.clock.nowMs();
    final gotWon = await r.clock.run(() => r.q.probe(wonDef, epWon));
    expect(r.clock.nowMs() - t0, lessThan(100));
    expect(gotWon, isNotNull);
    expect(gotWon!.proto, 46);
    expect(gotWon.version, '1.1.1.0 (P46)');

    const epP0Only = Endpoint('192.168.0.103', 27015);
    r.fake.udpServer(epP0Only.host, epP0Only.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Legacy Zero Proto', 'de_dust2', 'cstrike', 'Counter-Strike', 0)]);

    final gotP0 = await r.clock.run(() => r.q.probe(csDef, epP0Only));
    expect(gotP0, isNotNull);
    expect(gotP0!.proto, 0);
    expect(gotP0.version, 'P0');
  });

  test('bulkProbe upgrades 0x6D proto=0 to 0x49 proto=48 via 0x41 challenge and retains proto=0 fallback when A2S_INFO is silent', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6');
    const chal = [0x11, 0x22, 0x33, 0x44];
    final eps = [for (var i = 1; i <= 65; i++) Endpoint('10.10.0.$i', 27015)];
    for (var i = 0; i < eps.length; i++) {
      final e = eps[i];
      final srv = r.fake.udpServer(e.host, e.port)
        ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Srv $i', 'de_dust2', 'cstrike', 'Counter-Strike', 0)]);
      if (i < eps.length - 1) {
        srv
          ..on(infoReq, [
            [...ff4, 0x41, ...chal],
          ])
          ..on([...infoReq, ...chal], [a2sInfo('Srv $i', 'de_dust2', 2, 16, proto: 48)]);
      }
    }

    final family = r.q.families.of(d)!;
    final res = await r.clock.run(() => bulkProbe(r.env, family, d, eps));
    expect(res.found.length, eps.length);
    final byHost = {for (final x in res.found) x.host: x};
    for (var i = 0; i < eps.length - 1; i++) {
      final rec = byHost[eps[i].host]!;
      expect(rec.proto, 48);
      expect(rec.version, '1.1.2.x (P48)');
    }
    final fallbackOnly = byHost[eps.last.host]!;
    expect(fallbackOnly.proto, 0);
    expect(fallbackOnly.version, 'P0');
  });

  test('GoldsrcFamily.live finishes fast with challenge and split 0xFE rules packets', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6');
    const ep = Endpoint('192.168.0.101', 27116);
    const chal = [0xBF, 0xA4, 0x5A, 0x97];

    final rules = <String, String>{
      for (var i = 0; i < 40; i++) 'mp_cvar_$i': 'value_${i}_padding_text',
      'sv_rehldswon': '1.0 (unknown)',
      'sv_won_protocols': '48,46,45',
      'sv_won_clients': 'cs16,cs15',
      'sv_won_baseversion': 'Counter-Strike 1.6',
    };
    final splitRules = _splitGoldsrc(_rulesPayload(rules));
    expect(splitRules.length, 2);

    r.fake.udpServer(ep.host, ep.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...infoReq, ...chal], [a2sInfo('Berlin Test', 'de_dust2', 1, 16, proto: 48)])
      ..on([...ff4, 0x55, ...chal], [players([('Alice', 12, 300.0)])])
      ..on([...ff4, 0x56, ...chal], splitRules);

    final t0 = r.clock.nowMs();
    final live = await r.clock.run(() => r.q.live(d, ep.host, ep.port));
    final elapsed = r.clock.nowMs() - t0;

    expect(elapsed, lessThan(200), reason: 'live() should exit early instead of sleeping 900ms + 700ms');
    expect(live.info, isNotNull);
    expect(live.info!.proto, 48);
    expect(live.players.map((p) => p.name), ['Alice']);
    expect(live.rules.length, rules.length);
    expect(live.rule('sv_won_baseversion'), 'Counter-Strike 1.6');
    expect(live.rehldsWon?.protocols, [48, 46, 45]);
    final details = detailLines(r.env.catalog, d, live);
    expect(details.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (Linux, WON/Steam)');
    expect(details.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    // Second query reuses the cached challenge and also finishes fast with split rules.
    r.env.gate.setChallenge(ep.host, ep.port, Uint8List.fromList(chal), true);
    final t1 = r.clock.nowMs();
    final live2 = await r.clock.run(() => r.q.track(d, ep.host, ep.port, rules: true));
    final elapsed2 = r.clock.nowMs() - t1;
    expect(elapsed2, lessThan(200));
    expect(live2.rules.length, rules.length);
  });

  test('WON old() emits progressive onPartial, finishes fast with oldGapMs=15, and keeps 3-part split players/rules intact', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Half-Life (WON)');
    const ep = Endpoint('198.51.100.40', 27015);

    final playerList = [for (var i = 0; i < 18; i++) ('Player_$i', i * 3, 120.0 + i)];
    final splitPlayers = _splitGoldsrcN(players(playerList), 3, id: 21);
    final rules = <String, String>{
      for (var i = 0; i < 45; i++) 'mp_rule_$i': 'val_${i}_payload_data',
      'mp_timelimit': '25',
    };
    final splitRules = _splitGoldsrcN(_rulesPayload(rules), 3, id: 22);
    // Deliver fragments out of order (2, 0, 1) to verify isLast waits for every fragment.
    final oooPlayers = [splitPlayers[2], splitPlayers[0], splitPlayers[1]];
    final oooRules = [splitRules[2], splitRules[0], splitRules[1]];

    final srv = r.fake.udpServer(ep.host, ep.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('WON Fast', 'crossfire', 'valve', 'Half-Life', 46)])
      ..on([...ff4, ...utf8.encode('players\x00')], oooPlayers)
      ..on([...ff4, ...utf8.encode('rules\x00')], oooRules);

    final partials = <(int ms, int players, int rules, String? name)>[];
    final t0 = r.clock.nowMs();
    final live = await r.clock.run(
      () => r.q.track(
        d,
        ep.host,
        ep.port,
        rules: true,
        onPartial: (p) => partials.add((r.clock.nowMs() - t0, p.players.length, p.rules.length, p.info?.name)),
      ),
    );
    final totalMs = r.clock.nowMs() - t0;

    // 1st partial right after details (~25 ms), 2nd right after 3-part split players (~60 ms).
    expect(partials.length, 2);
    expect(partials[0].$1, lessThan(50));
    expect(partials[0].$2, 0);
    expect(partials[0].$3, 0);
    expect(partials[0].$4, 'WON Fast');
    expect(partials[1].$1, lessThan(100));
    expect(partials[1].$2, playerList.length);
    expect(partials[1].$3, 0);

    // Final arrives right after 3-part split rules (~95 ms) with all players and all rules intact.
    expect(totalMs, lessThan(150));
    expect(live.info?.name, 'WON Fast');
    expect(live.players.length, playerList.length);
    expect(live.rules.length, rules.length);
    expect(live.rule('mp_timelimit'), '25');
    expect(srv.times.length, 3);
    expect(srv.times[1] - srv.times[0], greaterThanOrEqualTo(15));
    expect(srv.times[2] - srv.times[1], greaterThanOrEqualTo(15));
  });

  test('A2S with silent A2S_RULES emits onPartial with info and players fast before rules timeout', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Counter-Strike 1.6');
    const ep = Endpoint('198.51.100.41', 27015);
    const chal = [0x10, 0x20, 0x30, 0x40];

    r.fake.udpServer(ep.host, ep.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...infoReq, ...chal], [a2sInfo('Silent Rules', 'de_nuke', 2, 16, proto: 48)])
      ..on([...ff4, 0x55, ...chal], [players([('Alice', 8, 90.0), ('Bob', 4, 45.0)])]);
    // Intentionally no A2S_RULES (0x56) handler so rules times out.

    final partials = <(int ms, int players, String? name)>[];
    final t0 = r.clock.nowMs();
    final live = await r.clock.run(
      () => r.q.track(
        d,
        ep.host,
        ep.port,
        rules: true,
        onPartial: (p) => partials.add((r.clock.nowMs() - t0, p.players.length, p.info?.name)),
      ),
    );
    final totalMs = r.clock.nowMs() - t0;

    expect(partials, isNotEmpty);
    expect(partials.any((e) => e.$1 < 120 && e.$3 == 'Silent Rules'), isTrue);
    expect(partials.any((e) => e.$1 < 120 && e.$2 == 2), isTrue);
    expect(totalMs, greaterThanOrEqualTo(400));
    expect(totalMs, lessThan(800));
    expect(live.players.length, 2);
    expect(live.rules, isEmpty);
  });

  test('ServerTracker.stop cancels in-flight WON old() query immediately with zero zombie packets and resolves DNS once', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Half-Life (WON)');
    const ip = '198.51.100.42';
    r.fake.names['won.example.test'] = ip;
    // Server answers details, stays silent on players (so old() blocks inside collect waiting for players).
    final srv = r.fake.udpServer(ip, 27015)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Cancel Test', 'boot_camp', 'valve', 'Half-Life', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [_rulesPayload({'mp_timelimit': '20'})]);

    var partialCount = 0;
    var answerCount = 0;
    final tracker = ServerTracker(
      r.q,
      d,
      'won.example.test',
      27015,
      onPartial: (_) => partialCount++,
      onAnswer: (_, _) => answerCount++,
    );

    await r.clock.run(() async {
      await tracker.start();
      // Wait for details to arrive (20 ms) and players request to be in-flight.
      await r.clock.delay(150);
      expect(partialCount, 1);
      final sentBeforeStop = srv.got.length;
      expect(sentBeforeStop, 2); // details + first players attempt
      tracker.stop();
      // Advance 10 s after stop: no retry players or delayed zombie rules packets may ever fire.
      await r.clock.delay(10000);
      expect(srv.got.length, sentBeforeStop, reason: 'no retry or zombie packets after stop()');
    });

    expect(answerCount, 0);
    expect(r.fake.lookups, ['won.example.test']);

    // Verify a multi-tick tracker on a hostname only resolves DNS once across ticks.
    r.fake.lookups.clear();
    final q3Def = r.game('Quake 3 Arena');
    r.fake.names['q3.example.test'] = '198.51.100.43';
    r.fake.udpServer('198.51.100.43', 27960).onPrefix(
      [...ff4, ...utf8.encode('getstatus')],
      [
        [...ff4, ...utf8.encode('statusResponse\n\\sv_hostname\\Host Reuse\\mapname\\q3dm17\\sv_maxclients\\16\\protocol\\68\n')],
      ],
    );
    final t2 = ServerTracker(r.q, q3Def, 'q3.example.test', 27960);
    await r.clock.run(() async {
      await t2.start();
      await r.clock.delay(3500);
      t2.stop();
    });
    expect(t2.ticks, greaterThanOrEqualTo(3));
    expect(r.fake.lookups, ['q3.example.test']);
  });

  test('defaultProbe caps 0x6D proto=0 fallback wait at 350 ms', () async {
    final r = Rig(replyDelayMs: 5);
    final hlDef = r.game('Half-Life (Steam)');
    const ep = Endpoint('192.168.0.104', 27101);
    r.fake.udpServer(ep.host, ep.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('A2S Silent Crossplay', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 0)]);

    final t0 = r.clock.nowMs();
    final got = await r.clock.run(() => r.q.probe(hlDef, ep));
    final elapsed = r.clock.nowMs() - t0;

    expect(got, isNotNull);
    expect(got!.proto, 0);
    expect(elapsed, greaterThanOrEqualTo(probeFallbackWaitMs));
    expect(elapsed, lessThan(500));
  });

  test('A2S-silent reHLDSWON server marks legacyGoldSrc on cold live(), skips A2S on warm live(), and clears hint when A2S answers', () async {
    final r = Rig(replyDelayMs: 5);
    final csDef = r.game('Counter-Strike 1.6');
    const epLegacy = Endpoint('192.168.0.105', 27101);

    final srv = r.fake.udpServer(epLegacy.host, epLegacy.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Local Crossplay', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 0)])
      ..on([...ff4, ...utf8.encode('players\x00')], [players([('Alice', 7, 180.0)])])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        _rulesPayload({
          'sv_rehldswon': '1.0',
          'sv_version': '1.1.2.7/Stdio,48,4635',
          'sv_won_protocols': '48,46,45',
          'sv_won_clients': 'cs16,cs15',
          'sv_won_baseversion': 'Counter-Strike 1.5',
        }),
      ]);

    expect(r.env.gate.isLegacyGoldSrc(epLegacy.host, epLegacy.port), isFalse);
    final partials = <(int ms, String? name)>[];
    final t0 = r.clock.nowMs();
    final cold = await r.clock.run(
      () => r.q.track(
        csDef,
        epLegacy.host,
        epLegacy.port,
        rules: true,
        onPartial: (p) => partials.add((r.clock.nowMs() - t0, p.info?.name)),
      ),
    );
    final coldMs = r.clock.nowMs() - t0;

    // CS 1.6 does not send 0x6D alongside 0x54 on tick 1; after 0x54 times out (900 ms) it falls back to 0x6D and marks legacyGoldSrc.
    expect(partials, isNotEmpty);
    expect(partials.first.$1, greaterThanOrEqualTo(900));
    expect(partials.first.$1, lessThan(1000));
    expect(partials.first.$2, 'Local Crossplay');
    expect(coldMs, greaterThanOrEqualTo(900));
    expect(coldMs, lessThan(1150));
    expect(r.env.gate.isLegacyGoldSrc(epLegacy.host, epLegacy.port), isTrue);
    expect(cold.protocol, 48);
    expect(cold.info?.proto, 48);
    expect(cold.info?.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(cold.wonProto, 46);
    expect(cold.players.map((p) => p.name), ['Alice']);

    // Warm live goes directly to old() without waiting 250 ms for A2S.
    final sentBeforeWarm = srv.got.length;
    final t1 = r.clock.nowMs();
    final warm = await r.clock.run(() => r.q.track(csDef, epLegacy.host, epLegacy.port, rules: true));
    final warmMs = r.clock.nowMs() - t1;
    expect(warmMs, lessThan(100));
    expect(warm.protocol, 48);
    expect(warm.info?.proto, 48);
    expect(warm.info?.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(warm.players.map((p) => p.name), ['Alice']);
    // Warm pass sent only details, players, rules (no 0x54 A2S_INFO).
    final warmPackets = srv.got.sublist(sentBeforeWarm);
    expect(warmPackets.length, 3);
    expect(warmPackets.any((p) => p.length > 4 && p[4] == 0x54), isFalse);

    // An A2S-capable server that answers both details (0x6D proto=0) and A2S challenge/0x49 still returns 0x49
    // and clears any prior legacyGoldSrc hint.
    const epA2s = Endpoint('192.168.0.106', 27102);
    const chal = [0x44, 0x55, 0x66, 0x77];
    r.fake.udpServer(epA2s.host, epA2s.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [_detailsPkt('Dual Answer', 'de_nuke', 'cstrike', 'Counter-Strike', 0)])
      ..on(infoReq, [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal],
      ])
      ..on([...infoReq, ...chal], [a2sInfo('Dual Answer', 'de_nuke', 2, 16, proto: 48)])
      ..on([...ff4, 0x55, ...chal], [players([('Bob', 4, 60.0)])])
      ..on([...ff4, 0x56, ...chal], [_rulesPayload({'mp_timelimit': '20'})]);

    final t2 = r.clock.nowMs();
    final a2sRes = await r.clock.run(() => r.q.live(csDef, epA2s.host, epA2s.port));
    final a2sMs = r.clock.nowMs() - t2;
    expect(a2sMs, lessThan(100));
    expect(a2sRes.protocol, 48);
    expect(a2sRes.info?.proto, 48);
    expect(a2sRes.info?.version, '1.1.2.x (P48)');
    expect(r.env.gate.isLegacyGoldSrc(epA2s.host, epA2s.port), isFalse);

    // Pre-marking an A2S server and probing it via defaultProbe clears the hint on 0x49.
    r.env.gate.markLegacyGoldSrc(epA2s.host, epA2s.port);
    expect(r.env.gate.isLegacyGoldSrc(epA2s.host, epA2s.port), isTrue);
    final probed = await r.clock.run(() => r.q.probe(csDef, epA2s));
    expect(probed?.proto, 48);
    expect(r.env.gate.isLegacyGoldSrc(epA2s.host, epA2s.port), isFalse);

    // QueryGate legacyGoldSrc cache is bounded with FIFO eviction at 2048 entries.
    final gate = QueryGate(r.clock);
    for (var i = 0; i < 2048; i++) {
      gate.markLegacyGoldSrc('10.0.${i ~/ 256}.${i % 256}', 27015);
    }
    expect(gate.isLegacyGoldSrc('10.0.0.0', 27015), isTrue);
    gate.markLegacyGoldSrc('10.1.0.1', 27015);
    expect(gate.isLegacyGoldSrc('10.0.0.0', 27015), isFalse);
    expect(gate.isLegacyGoldSrc('10.0.0.1', 27015), isTrue);
    expect(gate.isLegacyGoldSrc('10.1.0.1', 27015), isTrue);
    gate.clearLegacyGoldSrc('10.1.0.1', 27015);
    expect(gate.isLegacyGoldSrc('10.1.0.1', 27015), isFalse);
  });

  test('GoldsrcFamily sends legacy details\\x00 in probes() only for WON/Xash3D/Half-Life Steam, keeping lastProbes fallback for CS 1.6', () async {
    final r = Rig();
    final fam = GoldsrcFamily();
    for (final key in const ['halflife_steam', 'halflife_xash3d']) {
      final d = Rig.catalog.byKey(key)!;
      expect(usesLegacyGoldSrcDetails(d), isTrue, reason: key);
      expect(fam.probes(d), [a2sDetailsRequest, a2sInfoRequest], reason: key);
      expect(fam.lastProbes(d), isEmpty, reason: key);
    }
    final won = Rig.catalog.byKey('halflife_won')!;
    expect(usesLegacyGoldSrcDetails(won), isTrue);
    expect(fam.probes(won), [a2sDetailsRequest]);
    expect(fam.lastProbes(won), [a2sInfoRequest]);

    for (final key in const ['counterstrike16', 'cs_cz', 'dod_13', 'tfc', 'svencoop']) {
      final d = Rig.catalog.byKey(key)!;
      expect(usesLegacyGoldSrcDetails(d), isFalse, reason: key);
      expect(fam.probes(d), [a2sInfoRequest], reason: '$key must send only A2S_INFO in probes()');
      expect(fam.lastProbes(d), [a2sDetailsRequest], reason: '$key keeps legacy details\\x00 in lastProbes()');
    }

    for (final key in const ['dayz', 'counterstrike2', 'counterstrike_go', 'cs_source', 'teamfortress2', 'garrysmod', 'rust', 'arma3']) {
      final d = Rig.catalog.byKey(key)!;
      expect(usesLegacyGoldSrcDetails(d), isFalse, reason: key);
      expect(fam.probes(d), [a2sInfoRequest], reason: '$key must send only A2S_INFO');
      expect(fam.lastProbes(d), isEmpty, reason: '$key has no legacy details fallback');
    }

    // Wire-level check: probing CS 1.6 sends only A2S_INFO (1 packet, no details\x00).
    final cs16 = Rig.catalog.byKey('counterstrike16')!;
    const csEp = Endpoint('198.51.100.87', 27015);
    final csSrv = r.fake.udpServer(csEp.host, csEp.port)..on(infoReq, [a2sInfo('CS 1.6 Fast', 'de_dust2', 12, 32, proto: 48)]);
    final csGot = await r.clock.run(() => r.q.probe(cs16, csEp));
    expect(csGot?.name, 'CS 1.6 Fast');
    expect(csSrv.got.length, 1);
    expect(csSrv.got.single, a2sInfoRequest);

    // Wire-level check: probing DayZ sends 0 legacy details packets.
    final dayz = Rig.catalog.byKey('dayz')!;
    const ep = Endpoint('198.51.100.88', 27016);
    final dayzInfo = <int>[
      ...ff4,
      0x49,
      17,
      ...utf8.encode('DayZ Server\x00chernarusplus\x00dayz\x00DayZ\x00'),
      0, 0, // 16-bit appid placeholder; full 221100 carried in EDF 0x01 gameId
      25, 60, 0,
      0x64, 0x6C, 0, 1,
      ...utf8.encode('1.26\x00'),
      0x01, // EDF: 64-bit GameID
      221100 & 0xFF, (221100 >> 8) & 0xFF, (221100 >> 16) & 0xFF, 0, 0, 0, 0, 0,
    ];
    final srv = r.fake.udpServer(ep.host, ep.port)..on(infoReq, [dayzInfo]);
    final got = await r.clock.run(() => r.q.probe(dayz, ep));
    expect(got?.name, 'DayZ Server');
    expect(srv.got.length, 1);
    expect(srv.got.single, a2sInfoRequest);
  });

  test('Rust mp/cp/qp uint8 overflow and region parsing in parseSourceInfo, static feed, and Steam rows', () {
    final rust = Rig.catalog.byKey('rust')!;
    final kw = 'mp500,cp312,qp45,eu,vanilla';
    final parsedKw = rustCountsFromKeywords(kw, players: 255, max: 255);
    expect(parsedKw.players, 312);
    expect(parsedKw.max, 500);
    expect(parsedKw.queue, 45);
    expect(parsedKw.region, 'EU');
    // Conflicting regions must not guess a region.
    expect(rustCountsFromKeywords('mp500,cp100,eu,us', players: 100, max: 255).region, '');

    // Wire A2S_INFO with EDF 0x20 keywords + EDF 0x01 gameId (252490).
    final rustInfo = Uint8List.fromList([
      ...ff4,
      0x49,
      17,
      ...utf8.encode('Rust EU Main\x00Procedural Map\x00rust\x00Rust\x00'),
      0, 0, // 16-bit appid placeholder
      255, 255, 0, // uint8-clamped players/max
      0x64, 0x6C, 0, 1,
      ...utf8.encode('2575\x00'),
      0x21, // EDF: keywords (0x20) + gameId (0x01)
      ...utf8.encode('$kw\x00'),
      252490 & 0xFF, (252490 >> 8) & 0xFF, (252490 >> 16) & 0xFF, 0, 0, 0, 0, 0,
    ]);
    final rec = parseSourceInfo(rust, rustInfo, const Endpoint('198.51.100.90', 28015), 22);
    expect(rec, isNotNull);
    expect(rec!.players, 312);
    expect(rec.max, 500);
    expect(rec.queue, 45);
    expect(rec.region, 'EU');

    // Steam Web API row also applies Rust keyword counts.
    final steamRec = steamRow(rust, {
      'addr': '198.51.100.90:28015',
      'gameport': 28015,
      'name': 'Rust EU Main',
      'map': 'Procedural Map',
      'players': 255,
      'max_players': 255,
      'bots': 0,
      'appid': 252490,
      'gametype': kw,
      'version': '2575',
    }, '');
    expect(steamRec, isNotNull);
    expect(steamRec!.players, 312);
    expect(steamRec.max, 500);
    expect(steamRec.queue, 45);
    expect(steamRec.region, 'EU');
  });

  test('KF2 crossplay bots mapped to players and m:N keywords extracted into mode', () {
    final kf2 = Rig.catalog.byKey('killingfloor2')!;
    final kf2Info = Uint8List.fromList([
      ...ff4,
      0x49,
      17,
      ...utf8.encode('KF2 Endless EU\x00KF-BioticsLab\x00killingfloor2\x00Clan Ad Desc\x00'),
      0, 0,
      2, 6, 5, // players=2, max=6, bots=5 (Epic crossplay players reported in bots byte)
      0x64, 0x6C, 0, 1,
      ...utf8.encode('1140\x00'),
      0x21,
      ...utf8.encode('b:0,m:2,d:3\x00'),
      232090 & 0xFF, (232090 >> 8) & 0xFF, (232090 >> 16) & 0xFF, 0, 0, 0, 0, 0,
    ]);
    final rec = parseSourceInfo(kf2, kf2Info, const Endpoint('198.51.100.91', 27015), 18);
    expect(rec, isNotNull);
    expect(rec!.players, 5);
    expect(rec.bots, 0);
    expect(rec.mode, 'Endless');

    final sRec = steamRow(kf2, {
      'addr': '198.51.100.91:27015',
      'gameport': 7777,
      'name': 'KF2 Endless EU',
      'map': 'KF-BioticsLab',
      'players': 1,
      'max_players': 6,
      'bots': 4,
      'appid': 232090,
      'gametype': 'm:4',
    }, '');
    expect(sRec, isNotNull);
    expect(sRec!.players, 4);
    expect(sRec.bots, 0);
    expect(sRec.mode, 'Objective');
  });

  test('GoldsrcFamily.queryPort applies single offset only and leaves multi-offset games on gamePort', () {
    final fam = GoldsrcFamily();
    final arma3 = Rig.catalog.byKey('arma3')!;
    final valheim = Rig.catalog.byKey('valheim')!;
    final rust = Rig.catalog.byKey('rust')!;
    expect(fam.queryPort(arma3, 2302), 2303);
    expect(fam.queryPort(valheim, 2456), 2457);
    expect(fam.queryPort(arma3, 65535), 65535, reason: 'overflow stays in 1..65535');
    // Multi-offset games (e.g. rust or games with queryPorts.length != 1) keep gamePort.
    if ((rust.queryPorts?.length ?? 0) != 1) {
      expect(fam.queryPort(rust, 28015), 28015);
    }
  });

  test('GoldsrcFamily.live runs sequential A2S_INFO -> A2S_PLAYER -> A2S_RULES, never sends legacy rules on Source, and bounds _rules by header count', () async {
    final r = Rig(replyDelayMs: 15);
    final css = Rig.catalog.byKey('cs_source')!;
    const ep = Endpoint('198.51.100.92', 27015);
    const chal1 = [0x11, 0x22, 0x33, 0x44];
    const chal2 = [0x55, 0x66, 0x77, 0x88];

    // Rules packet claiming count=2 but carrying a trailing truncated orphan key after the 2nd pair.
    final rulesWithOrphan = <int>[
      ...ff4,
      0x45,
      2, 0, // count = 2
      ...utf8.encode('mp_timelimit\x0030\x00sv_gravity\x00800\x00orphan_truncated_key\x00'),
    ];
    final cssInfo = <int>[
      ...ff4,
      0x49,
      17,
      ...utf8.encode('CSS Sequential\x00de_dust2\x00cstrike\x00Counter-Strike: Source\x00'),
      240, 0,
      1, 24, 0,
      0x64, 0x6C, 0, 1,
      ...utf8.encode('6630498\x00'),
    ];

    final srv = r.fake.udpServer(ep.host, ep.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...infoReq, ...chal1], [cssInfo])
      // Rotate challenge on player request (returns two 0x41s, last one wins via _lastWhere).
      ..on([...ff4, 0x55, ...chal1], [
        [...ff4, 0x41, ...chal1],
        [...ff4, 0x41, ...chal2],
      ])
      ..on([...ff4, 0x55, ...chal2], [players([('Tester', 5, 60.0)])])
      ..on([...ff4, 0x56, ...chal2], [rulesWithOrphan]);

    final live = await r.clock.run(() => r.q.live(css, ep.host, ep.port));
    expect(live.info?.name, 'CSS Sequential');
    expect(live.info?.pingMs, 15, reason: 'sw.restart() after challenge retry measures true RTT');
    expect(live.playersReceived, isTrue);
    expect(live.players.map((p) => p.name), ['Tester']);
    expect(live.rules.length, 2, reason: 'rules loop bounded by count=2 drops trailing orphan key');
    expect(live.rule('mp_timelimit'), '30');
    expect(live.rule('sv_gravity'), '800');
    // Strict sequential order: info -> info+chal1 -> player+chal1 -> player+chal2 -> rules+chal2
    expect([for (final p in srv.got) p[4]], [0x54, 0x54, 0x55, 0x55, 0x56]);

    // Source server that returns 0x49 without challenge and does not answer player/rules must NEVER receive legacy rules\0 or players\0.
    const epNoChal = Endpoint('198.51.100.93', 27015);
    final srv2 = r.fake.udpServer(epNoChal.host, epNoChal.port)
      ..on(infoReq, [cssInfo])
      ..on([...ff4, 0x56, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x45, 0, 0, ...utf8.encode('should_not_read\x001\x00')],
      ]);
    final live2 = await r.clock.run(() => r.q.live(css, epNoChal.host, epNoChal.port));
    expect(live2.info?.name, 'CSS Sequential');
    expect(live2.playersReceived, isFalse);
    expect(live2.rules, isEmpty, reason: 'count == 0 returns empty immediately');
    for (final pkt in srv2.got) {
      final body = utf8.decode(pkt.sublist(4), allowMalformed: true);
      expect(body.startsWith('rules'), isFalse, reason: 'Source server must never receive legacy rules\\0');
      expect(body.startsWith('players'), isFalse, reason: 'Source server must never receive legacy players\\0');
    }
  });

  test('CS 1.6 tick-1 live query does not send legacy 0x6D alongside 0x54 and breaks early on repeated 0x41', () async {
    final r = Rig(replyDelayMs: 20);
    final cs16 = Rig.catalog.byKey('counterstrike16')!;
    const chal1 = [0x11, 0x22, 0x33, 0x44];
    const chal2 = [0x55, 0x66, 0x77, 0x88];

    // 1) Modern CS 1.6 server: tick-1 sends only 0x54 (zero 0x6D details packets).
    const epModern = Endpoint('198.51.100.94', 27015);
    final srvModern = r.fake.udpServer(epModern.host, epModern.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...infoReq, ...chal1], [a2sInfo('CS 1.6 Clean', 'de_dust2', 2, 32, proto: 48)])
      ..on([...ff4, 0x55, ...chal1], [players([('Alpha', 10, 120.0)])])
      ..on([...ff4, 0x56, ...chal1], [_rulesPayload({'mp_timelimit': '20'})]);

    final liveModern = await r.clock.run(() => r.q.live(cs16, epModern.host, epModern.port));
    expect(liveModern.info?.name, 'CS 1.6 Clean');
    expect(liveModern.players.map((p) => p.name), ['Alpha']);
    expect(srvModern.got.any((p) => bytesEqual(p, a2sDetailsRequest)), isFalse,
        reason: 'CS 1.6 tick-1 must not send legacy details alongside A2S_INFO');

    // 2) Same-challenge 0x41 on A2S_PLAYER retries with 0xFFFFFFFF and recovers fresh challenge fast.
    const epRecover = Endpoint('198.51.100.95', 27015);
    final srvRecover = r.fake.udpServer(epRecover.host, epRecover.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...infoReq, ...chal1], [a2sInfo('CS 1.6 Recover', 'de_inferno', 1, 32, proto: 48)])
      ..on([...ff4, 0x55, ...chal1], [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal2],
      ])
      ..on([...ff4, 0x55, ...chal2], [players([('Bravo', 7, 80.0)])])
      ..on([...ff4, 0x56, ...chal2], [_rulesPayload({'mp_timelimit': '25'})]);

    final t1 = r.clock.nowMs();
    final liveRecover = await r.clock.run(() => r.q.live(cs16, epRecover.host, epRecover.port));
    final elapsedRecover = r.clock.nowMs() - t1;
    expect(liveRecover.playersReceived, isTrue);
    expect(liveRecover.players.map((p) => p.name), ['Bravo']);
    expect(liveRecover.rule('mp_timelimit'), '25');
    expect(elapsedRecover, lessThan(250), reason: 'must not burn 250ms quiet wait on same-challenge 0x41');
    expect(srvRecover.got.any((p) => bytesEqual(p, [...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF])), isTrue);

    // 3) Repeated identical 0x41 on both A2S_PLAYER and A2S_RULES breaks immediately without 250ms/700ms stalls.
    const epRepeat = Endpoint('198.51.100.96', 27015);
    r.fake.udpServer(epRepeat.host, epRepeat.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...infoReq, ...chal1], [a2sInfo('CS 1.6 Repeat41', 'de_nuke', 4, 32, proto: 48)])
      ..on([...ff4, 0x55, ...chal1], [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...ff4, 0x56, ...chal1], [
        [...ff4, 0x41, ...chal1],
      ])
      ..on([...ff4, 0x56, 0xFF, 0xFF, 0xFF, 0xFF], [
        [...ff4, 0x41, ...chal1],
      ]);

    final t2 = r.clock.nowMs();
    final liveRepeat = await r.clock.run(() => r.q.live(cs16, epRepeat.host, epRepeat.port));
    final elapsedRepeat = r.clock.nowMs() - t2;
    expect(liveRepeat.info?.name, 'CS 1.6 Repeat41');
    expect(liveRepeat.playersReceived, isFalse);
    expect(elapsedRepeat, lessThan(300), reason: 'repeated 0x41 must break early instead of burning 250ms/700ms x 4');
  });
}
