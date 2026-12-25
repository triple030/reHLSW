// 02 rule 9a: the second round of a list pass also asks a server whose answer to our challenge reply was lost (MV15).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;
import 'uncovered_paths_test.dart' show a2sInfo, ff4, infoReq;

void main() {
  test('a challenged server whose info answer was lost is asked again in the same pass; the challenge cap holds', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2');
    const ch = [1, 2, 3, 4];
    final eps = [for (var i = 1; i <= 70; i++) Endpoint('9.9.9.$i', 27015)];
    for (final e in eps) {
      r.fake.udpServer(e.host, e.port)
        ..on(infoReq, [
          [...ff4, 0x41, ...ch]
        ])
        // the first answer to the challenge reply is lost on the way
        ..onFrom(2, [...infoReq, ...ch], [a2sInfo('Lost once ${e.host}', 'de_dust2', 3, 16, proto: 17)]);
    }
    final got = await r.clock.run(() => probeList(r.q, d.copyWith(folders: null, strict: false, onlineSource: ''), eps));
    expect(got.length, eps.length);
    for (final e in eps.take(3)) {
      final sent = r.fake.udpServer(e.host, e.port).got.where((b) => b.length == infoReq.length + 4).length;
      expect(sent, lessThanOrEqualTo(2), reason: 'at most 2 challenge replies per server');
    }
  });

  test('massive list (> 1000 endpoints) skips round-1 retry for empty servers on multi-port IPs (> 6 ports)', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    final emptyEps = <Endpoint>{};
    // 1000 distinct 1-port servers that answer immediately in round 0.
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${1 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
      eps.add(ep);
    }
    // One 8-port IP (> 6 ports): 4 silent empty servers + 4 silent populated servers.
    const bigIp = '9.99.0.1';
    for (var i = 0; i < 4; i++) {
      final ep = Endpoint(bigIp, 27100 + i);
      eps.add(ep);
      emptyEps.add(ep);
    }
    for (var i = 0; i < 4; i++) {
      eps.add(Endpoint(bigIp, 27200 + i));
    }
    // One 2-port IP (<= 6 ports): silent empty server must still be retried in round 1.
    const smallEmpty = Endpoint('9.99.0.2', 27015);
    eps.add(smallEmpty);
    emptyEps.add(smallEmpty);

    final fam = r.q.families.of(d)!;
    await r.clock.run(() => bulkProbe(r.env, fam, d, eps, emptyEps: emptyEps), limitMs: 60000);

    // Empty servers on 8-port IP got sent 1 packet (round 0 only).
    for (var i = 0; i < 4; i++) {
      expect(r.wire.to(Endpoint(bigIp, 27100 + i)).length, 1, reason: 'empty on perIp > 6 skipped in round 1');
    }
    // Populated servers on 8-port IP were retried in round 1 (2 packets).
    for (var i = 0; i < 4; i++) {
      expect(r.wire.to(Endpoint(bigIp, 27200 + i)).length, 2, reason: 'populated on perIp > 6 still retried');
    }
    // Empty server on small IP (perIp == 1) was retried in round 1 (2 packets).
    expect(r.wire.to(smallEmpty).length, 2, reason: 'empty on small IP still retried');
  });

  test('massive list (> 1000 endpoints) early-aborts silent >= 20-port IP in round 0 while keeping live >= 20-port IP', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    // 1000 distinct 1-port servers that answer immediately in round 0.
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${1 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 32, proto: 48)]);
      eps.add(ep);
    }
    // Silent 100-port dead mega-IP: must abort after the initial 12-port burst + wait.
    const deadMegaIp = '9.88.0.1';
    for (var i = 0; i < 100; i++) {
      eps.add(Endpoint(deadMegaIp, 27100 + i));
    }
    // Live 25-port multi-port IP: all 25 ports must be probed and answered.
    const liveMultiIp = '9.88.0.2';
    for (var i = 0; i < 25; i++) {
      final ep = Endpoint(liveMultiIp, 27100 + i);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Multi $i', 'de_nuke', 8, 32, proto: 48)]);
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);
    final elapsed = r.clock.nowMs() - t0;

    final deadPortsProbed = {
      for (final p in r.wire.to(const Endpoint(deadMegaIp, 0), anyPort: true)) p.to.port,
    };
    expect(deadPortsProbed.length, bulkFirstAtOnce, reason: 'only initial 12 burst ports probed on silent mega-IP');
    expect(r.wire.to(const Endpoint(deadMegaIp, 0), anyPort: true).length, bulkFirstAtOnce,
        reason: 'no round 1/2 retries on early-aborted silent mega-IP');
    expect(res.found.where((f) => f.host == liveMultiIp).length, 25, reason: 'live 25-port IP must not be aborted');
    expect(res.found.length, 1025);
    expect(elapsed, lessThan(4000), reason: 'early-abort completes in seconds instead of pacing 100 dead ports');
  });

  test('mega-port IP (>= 60 ports) with 1 decoy port aborts after 25 probed ports while genuine hosters stay untouched', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];

    // 1) 120-port fake farm IP with 1 decoy port answering: must abort after 25 probed ports.
    const decoyFarmIp = '9.77.0.1';
    for (var i = 0; i < 120; i++) {
      final ep = Endpoint(decoyFarmIp, 27100 + i);
      if (i == 0) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Decoy 0', 'de_dust2', 12, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    // 2) 26-port hoster (Nitrado-like, < 60 ports) with only 2 live ports: must NEVER trigger low-answer cutoff.
    const nitradoIp = '9.77.0.2';
    for (var i = 0; i < 26; i++) {
      final ep = Endpoint(nitradoIp, 27100 + i);
      if (i < 2) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Nitrado $i', 'de_nuke', 6, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    // 3) Genuine 65-port multi-port hoster where 40 ports answer: must probe all 65 ports and find all 40.
    const genuineBigIp = '9.77.0.3';
    for (var i = 0; i < 65; i++) {
      final ep = Endpoint(genuineBigIp, 27100 + i);
      if (i < 40) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Host $i', 'de_inferno', 10, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);

    final farmProbed = {for (final p in r.wire.to(const Endpoint(decoyFarmIp, 0), anyPort: true)) p.to.port};
    expect(farmProbed.length, bulkMassiveLowAnswerSamplePorts,
        reason: 'decoy mega-farm aborts at 25 probed ports instead of pacing all 120');
    expect(res.found.where((f) => f.host == decoyFarmIp).length, 1);

    final nitradoProbed = {for (final p in r.wire.to(const Endpoint(nitradoIp, 0), anyPort: true)) p.to.port};
    expect(nitradoProbed.length, 26, reason: '26-port hoster (< 60 ports) is never aborted');

    final genuineProbed = {for (final p in r.wire.to(const Endpoint(genuineBigIp, 0), anyPort: true)) p.to.port};
    expect(genuineProbed.length, 65, reason: 'genuine 65-port hoster with > 2 answers is never aborted');
    expect(res.found.where((f) => f.host == genuineBigIp).length, 40);
  });

  // One address with [ports] ports from 27100 on, those with answers(i) answer (from the n-th request on).
  void addHost(Rig r, List<Endpoint> eps, String ip, int ports, bool Function(int i) answers, {int from = 1}) {
    for (var i = 0; i < ports; i++) {
      final ep = Endpoint(ip, 27100 + i);
      if (answers(i)) r.fake.udpServer(ep.host, ep.port).onFrom(from, infoReq, [a2sInfo('$ip $i', 'de_dust2', 4, 32)]);
      eps.add(ep);
    }
  }

  int portsAsked(Rig r, String ip) => {for (final p in r.wire.to(Endpoint(ip, 0), anyPort: true)) p.to.port}.length;
  int portsAskedTwice(Rig r, String ip, int ports) =>
      [for (var i = 0; i < ports; i++) r.wire.to(Endpoint(ip, 27100 + i)).length].where((n) => n == 2).length;

  test('3 decoys in the first 25 ports do not carry a 300-port address past 60 ports; real hosters keep all ports', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    addHost(r, eps, '9.66.0.1', 300, (i) => i < 3);
    addHost(r, eps, '9.66.0.2', 60, (i) => true);
    addHost(r, eps, '9.66.0.3', 60, (i) => i % 10 < 3);
    addHost(r, eps, '9.66.0.4', 300, (i) => i % 10 == 0);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps), limitMs: 120000);
    int found(String ip) => res.found.where((f) => f.host == ip).length;

    expect(portsAsked(r, '9.66.0.1'), bulkMassiveLowAnswerMinPorts, reason: 'stops when 60 ports are out and 3 answered');
    expect(r.wire.to(const Endpoint('9.66.0.1', 0), anyPort: true).length, bulkMassiveLowAnswerMinPorts, reason: 'no later round');
    expect(found('9.66.0.1'), 3);
    expect((portsAsked(r, '9.66.0.2'), found('9.66.0.2')), (60, 60), reason: '60 ports, all answer');
    expect((portsAsked(r, '9.66.0.3'), found('9.66.0.3')), (60, 18), reason: '60 ports, 30% answer');
    expect((portsAsked(r, '9.66.0.4'), found('9.66.0.4')), (300, 30), reason: '300 ports, 10% answer: on the edge, kept');
  });

  test('a later round asks 12 silent ports of an address where under a quarter answered', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 100; i++) {
      addHost(r, eps, '9.55.1.${i + 1}', 1, (_) => true);
    }
    addHost(r, eps, '9.55.0.1', 30, (i) => i < 2);
    addHost(r, eps, '9.55.0.2', 30, (i) => i < 8);
    addHost(r, eps, '9.55.0.3', 19, (i) => i < 1);

    await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps, maxRounds: 2), limitMs: 60000);

    expect(portsAsked(r, '9.55.0.1'), 30);
    expect(portsAskedTwice(r, '9.55.0.1', 30), bulkDeadHostRetryCap, reason: '2 of 30 answered: 12 of the 28 silent ports');
    expect(portsAskedTwice(r, '9.55.0.2', 30), 22, reason: '8 of 30 answered: every silent port');
    expect(portsAskedTwice(r, '9.55.0.3', 19), 18, reason: 'under 20 ports: every silent port');
  });

  test('a first round without any answer leaves the second round whole', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    // every server answers its second request only
    for (var i = 0; i < 100; i++) {
      addHost(r, eps, '9.55.1.${i + 1}', 1, (_) => true, from: 2);
    }
    addHost(r, eps, '9.55.0.1', 30, (_) => true, from: 2);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps, maxRounds: 2), limitMs: 60000);

    expect(portsAskedTwice(r, '9.55.0.1', 30), 30);
    expect(res.found.where((f) => f.host == '9.55.0.1').length, 30);
    expect(res.found.length, 130);
  });

  test('on a slow line the silent check waits twice the median reply time: a live 25-port address keeps all ports', () async {
    final r = Rig(replyDelayMs: 600);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 1000; i++) {
      addHost(r, eps, '9.${1 + i ~/ 250}.${1 + i % 250}.1', 1, (_) => true);
    }
    addHost(r, eps, '9.44.0.1', 100, (_) => false);
    addHost(r, eps, '9.44.0.2', 25, (_) => true);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps), limitMs: 60000);

    expect(portsAsked(r, '9.44.0.2'), 25);
    expect(res.found.where((f) => f.host == '9.44.0.2').length, 25, reason: 'answers after 600 ms, past the fixed 500 ms');
    expect(r.wire.to(const Endpoint('9.44.0.1', 0), anyPort: true).length, bulkFirstAtOnce, reason: 'a silent address still stops');
    expect(res.found.length, 1025);
  });

  test('challenge-exhausted server whose info replies were lost enters rest and recovers in probeList', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    const ch = [1, 2, 3, 4];
    final eps = <Endpoint>[];
    for (var i = 1; i <= 69; i++) {
      final ep = Endpoint('9.9.10.$i', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
      eps.add(ep);
    }
    // 70th server responds with a challenge, drops the first 2 challenge info answers (exhausting bulkMaxChallenges),
    // and answers on the 3rd challenge reply during _single rest pass.
    const flaky = Endpoint('9.9.10.70', 27015);
    r.fake.udpServer(flaky.host, flaky.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...ch]
      ])
      ..onFrom(3, [...infoReq, ...ch], [a2sInfo('Recovered Flaky', 'de_mirage', 6, 16, proto: 17)]);
    eps.add(flaky);

    final fam = r.q.families.of(d)!;
    final bulk = await r.clock.run(() => bulkProbe(r.env, fam, d, eps));
    expect(bulk.found.length, 69);
    expect(bulk.rest, contains(flaky));

    // Full probeList recovers it via _single.
    final r2 = Rig();
    for (var i = 1; i <= 69; i++) {
      r2.fake.udpServer('9.9.10.$i', 27015).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
    }
    r2.fake.udpServer(flaky.host, flaky.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...ch]
      ])
      ..onFrom(3, [...infoReq, ...ch], [a2sInfo('Recovered Flaky', 'de_mirage', 6, 16, proto: 17)]);
    final got = await r2.clock.run(() => probeList(r2.q, d, eps));
    expect(got.length, 70);
    expect(got.any((s) => s.name == 'Recovered Flaky'), isTrue);
  });

  test('non-blocking massive-list abort does not stall live multi-port hosts during round 0', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${20 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Fast $i', 'de_dust2', 4, 32, proto: 48)]);
      eps.add(ep);
    }
    // 5 silent 30-port mega-IPs listed BEFORE a live 15-port IP: without non-blocking defer, 5 * 500 ms = 2.5 s stall.
    for (var m = 1; m <= 5; m++) {
      for (var p = 0; p < 30; p++) {
        eps.add(Endpoint('9.88.$m.1', 27100 + p));
      }
    }
    const liveIp = '9.88.99.1';
    for (var p = 0; p < 15; p++) {
      final ep = Endpoint(liveIp, 27100 + p);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('LiveMulti $p', 'de_nuke', 6, 32, proto: 48)]);
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);
    expect(res.found.where((f) => f.host == liveIp).length, 15);
    // Live multi-port IP's 13th port (index 12) must not be stalled behind 5 * 500 ms = 2500 ms of silent-IP waits.
    final liveTimes = [
      for (final p in r.wire.to(const Endpoint(liveIp, 0), anyPort: true)) p.at,
    ]..sort();
    expect(liveTimes.last, lessThan(1500), reason: 'live multi-port host finished without waiting for silent mega-IPs');
  });

  test('_single O(N) per-host queue scheduler probes many ports per host fairly and honors singlePerAddress', () async {
    final r = Rig(replyDelayMs: 5);
    final d = r.game('Quake 3 Arena').copyWith(folders: null, strict: false, onlineSource: '');
    final status = [
      ...ff4,
      ...'statusResponse\n\\sv_hostname\\SingleTest\\mapname\\q3dm6\\sv_maxclients\\16\\version\\ioq3 1.36\n'.codeUnits,
    ];
    // 60 endpoints across 3 hosts (20 ports/host) -> below bulkMinList (64), runs directly through _single.
    final eps = <Endpoint>[];
    for (var h = 1; h <= 3; h++) {
      for (var p = 0; p < 20; p++) {
        final ep = Endpoint('9.33.0.$h', 27960 + p);
        r.fake.udpServer(ep.host, ep.port).onPrefix([...ff4, ...'getstatus'.codeUnits], [status]);
        eps.add(ep);
      }
    }
    final got = await r.clock.run(() => probeList(r.q, d, eps), limitMs: 60000);
    expect(got.length, 60);
    // Verify per-host starts were spaced by at least singleStepMs (200 ms).
    for (var h = 1; h <= 3; h++) {
      final times = [for (final p in r.wire.to(Endpoint('9.33.0.$h', 0), anyPort: true)) p.at]..sort();
      expect(times.length, 20);
      for (var i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], greaterThanOrEqualTo(singleStepMs));
      }
    }
  });
}
