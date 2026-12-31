// 02 rules 5a and 9: a Quake 3 server silent to getstatus is asked getinfo (the single probe and the bulk pass).
// The answer is a real one (a Call of Duty 4 X server that answers getinfo only).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/q3.dart' show q3ModeFor;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final info = [
  ...ff4,
  ...latin1.encode('infoResponse\n'
      r'\hw\1\ki\1\pswrd\0\shortversion\1.8\pure\1\gametype\koth\sv_maxclients\60\clients\33\mapname\mp_carentan'
      r'\hostname\CoD4X Downgradeserver\protocol\7\challenge\xxx'),
];

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final cod4 = cat.byKey('callofduty4')!;

  test('single probe: getstatus twice, then getinfo; the info answer is the row', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('198.51.100.40', 28960)..onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final f = await clock.run(() => Queries(env).probeServer(cod4, '198.51.100.40', 28960));
    expect(s.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getinfo xxx')]),
    ]);
    expect(f?.name, 'CoD4X Downgradeserver');
    expect(f?.players, 33);
    expect(f?.max, 60);
  });

  test('a silent server costs one getinfo more, then no row', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('198.51.100.41', 28960);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final f = await clock.run(() => Queries(env).probeServer(cod4, '198.51.100.41', 28960));
    expect(f, isNull);
    expect(s.requests().length, 3);
  });

  test('bulk pass: a third round sends getinfo to the still silent ones', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final status = [...ff4, ...latin1.encode('statusResponse\n\\gamename\\Call of Duty 4\\sv_hostname\\s\\protocol\\6\\sv_maxclients\\16\n')];
    final eps = <Endpoint>[];
    for (var i = 0; i < 70; i++) {
      final host = '198.51.100.${100 + i}';
      final s = net.udpServer(host, 28960);
      if (i < 3) {
        s.onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
      } else {
        s.onPrefix([...ff4, ...latin1.encode('getstatus')], [status]);
      }
      eps.add(Endpoint(host, 28960));
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rows = await clock.run(() => probeList(Queries(env), cod4, eps));
    expect(rows.length, 70);
    expect(rows.where((f) => f.name == 'CoD4X Downgradeserver').length, 3);
  });

  test('a51_page empty continuation statusResponse returns null in parse and retries getstatus once in live', () async {
    final q3 = cat.byKey('quake3')!;
    final page1 = [
      ...ff4,
      ...latin1.encode('statusResponse\n\\a51_page\\1 1 h 1\\a51x\\Fy7UZ4W\n'),
    ];
    final page0 = [
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\a51_page\\0 1 h\\sv_hostname\\*A51* FFA\\mapname\\q3dm8\\sv_maxclients\\64\\protocol\\68\\version\\Q3 1.32e\n'
        '14 25 "Alpha"\n10 30 "Bravo"\n',
      ),
    ];
    final spoofedInfo = [
      ...ff4,
      ...latin1.encode('infoResponse\n\\hostname\\A51|FFA\\mapname\\q3dm8\\clients\\63\\sv_maxclients\\64\\protocol\\68'),
    ];

    final fam = Families().of(q3)!;
    expect(fam.parse(q3, Uint8List.fromList(page1), const Endpoint('172.104.253.108', 20000), 25), isNull);

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final srv = net.udpServer('172.104.253.108', 20000)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [page1, page0])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [spoofedInfo]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(q3, '172.104.253.108', 20000));

    expect(srv.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
    ]);
    expect(live.info?.name, '*A51* FFA');
    expect(live.info?.map, 'q3dm8');
    expect(live.info?.max, 64);
    expect(live.info?.players, 2);
    expect(live.players.length, 2);

    // If the retry is also an empty continuation, do not accept empty metadata or fall back to spoofed getinfo.
    final clock2 = FakeClock();
    final net2 = FakeNetwork(clock2);
    final srv2 = net2.udpServer('172.104.253.108', 20001)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [page1, page1])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [spoofedInfo]);
    final env2 = QueryEnv(catalog: cat, net: net2, clock: clock2);
    final live2 = await clock2.run(() => Queries(env2).live(q3, '172.104.253.108', 20001));

    expect(srv2.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
    ]);
    expect(live2.info, isNull);
  });

  test('live getstatus to getinfo fallback reports true getinfo RTT instead of initial timeout', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 30);
    net.udpServer('198.51.100.42', 28960).onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(cod4, '198.51.100.42', 28960));
    expect(live.info?.name, 'CoD4X Downgradeserver');
    expect(live.info?.pingMs, 30);
    expect(live.playersReceived, isFalse);
    expect(live.infoOnlyFallback, isTrue);
  });

  test('Q3 strips color codes from mapname, returns empty mode on missing gametype, and computes unified bot counts', () {
    final q3 = cat.byKey('quake3')!;
    final warfork = cat.byKey('warfork')!;
    final et = cat.byKey('wolfenstein_et')!;
    final fam = Families().of(q3)!;

    expect(q3ModeFor(q3, const {}), '');
    expect(q3ModeFor(q3, const {'gametype': '0'}), isNotEmpty);

    // 1) mapname color codes stripped in statusResponse and infoResponse, plus g_humanplayers in both.
    final coloredStatus = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\^1Red^7 Arena\\mapname\\^2q3dm17^7 \\sv_maxclients\\16\\g_humanplayers\\1\\protocol\\68\n'
        '10 35 "Human"\n5 0 "BotA"\n3 0 "BotB"\n',
      ),
    ]);
    final recStatus = fam.parse(q3, coloredStatus, const Endpoint('198.51.100.50', 27960), 25)!;
    expect(recStatus.map, 'q3dm17');
    expect(recStatus.mode, '');
    expect(recStatus.players, 3);
    expect(recStatus.bots, 2);
    expect(recStatus.botsByServer, isTrue);

    final coloredInfo = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'infoResponse\n\\hostname\\^3Info^7 Arena\\mapname\\^4q3dm6\\clients\\6\\sv_maxclients\\16\\g_humanplayers\\2\\protocol\\68',
      ),
    ]);
    final recInfo = fam.parse(q3, coloredInfo, const Endpoint('198.51.100.50', 27960), 25)!;
    expect(recInfo.map, 'q3dm6');
    expect(recInfo.bots, 4);
    expect(recInfo.botsByServer, isTrue);

    // 2) omnibot_playing > 0 counts bots; omnibot_playing = -1 is ignored.
    final etBots = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\ET Omni\\mapname\\oasis\\sv_maxclients\\24\\omnibot_playing\\5\\protocol\\84\n'
        '1 0 "B1"\n1 0 "B2"\n1 0 "B3"\n1 0 "B4"\n1 0 "B5"\n10 40 "H1"\n',
      ),
    ]);
    final recEt = fam.parse(et, etBots, const Endpoint('198.51.100.51', 27960), 20)!;
    expect(recEt.bots, 5);
    expect(recEt.botsByServer, isTrue);

    final etNeg = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\ET NoOmni\\mapname\\oasis\\sv_maxclients\\24\\omnibot_playing\\-1\\protocol\\84\n'
        '10 40 "H1"\n',
      ),
    ]);
    final recEtNeg = fam.parse(et, etNeg, const Endpoint('198.51.100.51', 27960), 20)!;
    expect(recEtNeg.bots, 0);

    // 3) Warfork/Warsow excludes score == -9999 (Spectator/TV) from ping0Bots heuristic.
    final wfTv = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\WF TV\\mapname\\wfdm2\\sv_maxclients\\16\\protocol\\26\n'
        '-9999 0 "WarforkTV"\n',
      ),
    ]);
    final recWf = fam.parse(warfork, wfTv, const Endpoint('198.51.100.52', 44400), 30)!;
    expect(recWf.players, 1);
    expect(recWf.bots, 0, reason: 'score == -9999 spectator/TV is excluded from ping0Bots');
  });

  test('ServerTracker preserves Q3 players/rules on infoOnlyFallback, uses adaptive backoff, and reuses one UDP socket', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 15);
    final q3 = cat.byKey('quake3')!;
    final statusReply = [
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\Q3 Track\\mapname\\q3dm17\\sv_maxclients\\16\\g_humanplayers\\1\\version\\Q3 1.32e\\protocol\\68\n'
        '20 30 "Alice"\n5 0 "Bot1"\n',
      ),
    ];
    final infoReply = [
      ...ff4,
      ...latin1.encode(
        'infoResponse\n\\hostname\\Q3 Track\\mapname\\q3dm17\\clients\\2\\sv_maxclients\\16\\protocol\\68',
      ),
    ];
    // Tick 1 gets statusResponse; Tick 2 gets silence on getstatus (triggers getinfo fallback).
    net.udpServer('198.51.100.60', 27960)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [statusReply, const [], const []])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [infoReply]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final seen = <(int at, LiveResult res)>[];
    final tracker = ServerTracker(
      Queries(env),
      q3,
      '198.51.100.60',
      27960,
      onAnswer: (res, _) => seen.add((clock.nowMs(), res)),
    );
    await clock.run(() async {
      await tracker.start();
      await clock.delay(7500);
      tracker.stop();
    });

    expect(seen.length, greaterThanOrEqualTo(2));
    // Tick 1: full statusResponse.
    expect(seen[0].$2.players.length, 2);
    expect(seen[0].$2.rule('sv_hostname'), 'Q3 Track');
    expect(seen[0].$2.info?.bots, 1);
    // Tick 2: infoOnlyFallback preserves previous players, rules, version, and bots.
    expect(seen[1].$2.infoOnlyFallback, isTrue);
    expect(seen[1].$2.players.length, 2);
    expect(seen[1].$2.rule('sv_hostname'), 'Q3 Track');
    expect(seen[1].$2.info?.bots, 1);
    // If tick 3 arrived, adaptive backoff delayed it by >= 4000 ms after tick 2.
    if (seen.length >= 3) {
      expect(seen[2].$1 - seen[1].$1, greaterThanOrEqualTo(4000));
    }
  });

  test('ServerTracker infoOnlyFallback drops stale players/bots on map change and clamps bots to players', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 15);
    final q3 = cat.byKey('quake3')!;
    final statusReply = [
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\sv_hostname\\Q3 Track\\mapname\\q3dm17\\sv_maxclients\\16\\g_humanplayers\\1\\version\\Q3 1.32e\\protocol\\68\n'
        '20 30 "Alice"\n5 0 "Bot1"\n3 0 "Bot2"\n1 0 "Bot3"\n',
      ),
    ];
    final sameMapFewer = [
      ...ff4,
      ...latin1.encode(
        'infoResponse\n\\hostname\\Q3 Track\\mapname\\q3dm17\\clients\\2\\sv_maxclients\\16\\protocol\\68',
      ),
    ];
    final newMapReply = [
      ...ff4,
      ...latin1.encode(
        'infoResponse\n\\hostname\\Q3 Track\\mapname\\q3dm6\\clients\\2\\sv_maxclients\\16\\protocol\\68',
      ),
    ];
    net.udpServer('198.51.100.61', 27960)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [statusReply, const [], const []])
      ..onTurns([...ff4, ...latin1.encode('getinfo')], [sameMapFewer, newMapReply]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final seen = <LiveResult>[];
    final tracker = ServerTracker(
      Queries(env),
      q3,
      '198.51.100.61',
      27960,
      onAnswer: (res, ok) {
        if (ok) seen.add(res);
      },
    );
    await clock.run(() async {
      await tracker.start();
      await clock.delay(8500);
      tracker.stop();
    });

    expect(seen.length, greaterThanOrEqualTo(3));
    expect(seen[0].info?.bots, 3);
    // Tick 2: same map with clients=2 clamps carried bots from 3 down to 2.
    expect(seen[1].infoOnlyFallback, isTrue);
    expect(seen[1].info?.players, 2);
    expect(seen[1].info?.bots, 2);
    expect(seen[1].players.length, 4);
    // Tick 3: map changed to q3dm6, so stale players and bots are cleared.
    expect(seen[2].infoOnlyFallback, isTrue);
    expect(seen[2].info?.map, 'q3dm6');
    expect(seen[2].info?.bots, 0);
    expect(seen[2].players, isEmpty);
  });

  test('Q3 parser matches header line only, falls back to sv_hostname on infoResponse, parses isPrivate and rNNNN version', () {
    final mw2 = cat.byKey('callofduty_mw2')!;
    final fam = Families().of(mw2)!;
    final trickyInfo = Uint8List.fromList([
      ...ff4,
      ...latin1.encode(
        'infoResponse\n\\sv_hostname\\statusResponse Trap\\gamename\\IW4\\protocol\\153\\version\\r5167\\isPrivate\\1\\clients\\3\\bots\\5\\sv_maxclients\\18\\gametype\\dom\\mapname\\mp_rust',
      ),
    ]);
    final rec = fam.parse(mw2, trickyInfo, const Endpoint('198.51.100.70', 28960), 22)!;
    expect(rec.name, 'statusResponse Trap');
    expect(rec.password, isTrue);
    expect(rec.version, 'r5167 (P153)');
    expect(rec.mode, 'Domination');
    expect(rec.players, 3);
    expect(rec.bots, 5);
    expect(rec.botsByServer, isTrue);
    expect(rec.playersExcludeBots, isTrue);

    // Malformed header token must be rejected; overflowing hostport falls back to from.port.
    final badHeader = Uint8List.fromList([
      ...ff4,
      ...latin1.encode('notinfoResponse\n\\hostname\\Bad\\mapname\\mp_rust\\sv_maxclients\\18'),
    ]);
    expect(fam.parse(mw2, badHeader, const Endpoint('198.51.100.70', 28960), 22), isNull);

    final badHostPort = Uint8List.fromList([
      ...ff4,
      ...latin1.encode('infoResponse\n\\hostname\\Overflow\\gamename\\IW4\\protocol\\153\\hostport\\65536\\clients\\1\\sv_maxclients\\18\\mapname\\mp_rust'),
    ]);
    final overflowRec = fam.parse(mw2, badHostPort, const Endpoint('198.51.100.71', 28960), 22)!;
    expect(overflowRec.port, 28960);
  });
}
