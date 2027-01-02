import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/session_verdicts.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;

import 'support.dart';

class _ManualTracker extends ServerTracker {
  _ManualTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  @override
  Future<void> start() async {}

  @override
  void stop() {}

  void emitAnswer(LiveResult res, bool ok) => onAnswer?.call(res, ok);
}

class _TrackedFakeNet extends FakeNet {
  _TrackedFakeNet();

  final List<_ManualTracker> trackers = <_ManualTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) {
    final t = _ManualTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

void main() {
  final defaultWallClock = ListRow.wallClockSec;

  tearDown(() {
    ListRow.wallClockSec = defaultWallClock;
    ListRow.setHideFakePlayersGlobal(true);
  });

  group('SessionVerdictCache (512-entry RAM LRU)', () {
    test('enforces 512-entry LRU cap, TTL expiry, shiftMono, map invalidation, and rejectedFeedGeneration', () {
      final cache = SessionVerdictCache();
      for (var i = 0; i < 520; i++) {
        final key = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '198.51.100.${i % 250}', port: 27000 + i);
        cache.put(
          key,
          SessionVerdict(
            outcome: SessionVerdictOutcome.positive,
            humans: i % 16,
            map: 'de_dust2',
            displayMap: 'de_dust2',
            maxSlots: 32,
            observedMono: Duration(seconds: i),
            ttl: SessionVerdictCache.positiveTtl,
          ),
        );
      }
      expect(cache.length, SessionVerdictCache.maxEntries);

      // Oldest keys 0..7 were evicted, key 8 and 519 survive.
      final evictedKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '198.51.100.0', port: 27000);
      final keptKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '198.51.100.8', port: 27008);
      final newestKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '198.51.100.19', port: 27519);
      expect(cache.get(evictedKey, const Duration(seconds: 100)), isNull);
      expect(cache.get(keptKey, const Duration(seconds: 100))?.humans, 8);
      expect(cache.get(newestKey, const Duration(seconds: 600))?.humans, 519 % 16);

      // Touching keptKey refreshed its LRU recency; inserting one more evicts key 9, not key 8.
      final key9 = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '198.51.100.9', port: 27009);
      final extraKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '203.0.113.1', port: 27015);
      cache.put(
        extraKey,
        const SessionVerdict(
          outcome: SessionVerdictOutcome.clean,
          map: 'de_inferno',
          displayMap: 'de_inferno',
          maxSlots: 32,
          observedMono: Duration(seconds: 600),
          ttl: SessionVerdictCache.cleanTtl,
        ),
      );
      expect(cache.get(key9, const Duration(seconds: 600)), isNull);
      expect(cache.get(keptKey, const Duration(seconds: 100)), isNotNull);

      // TTL expiry removes entry on read.
      expect(cache.get(extraKey, const Duration(seconds: 600) + SessionVerdictCache.cleanTtl), isNull);

      // shiftMono extends TTL across gameplay pause without moving post-pause entries into the future.
      final shiftKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '203.0.113.2', port: 27015);
      cache.put(
        shiftKey,
        const SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 6,
          map: 'de_nuke',
          displayMap: 'de_nuke',
          maxSlots: 32,
          observedMono: Duration(seconds: 100),
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      cache.shiftMono(
        const Duration(minutes: 5),
        pauseStartedMono: const Duration(seconds: 200),
        nowMono: const Duration(minutes: 8),
      );
      expect(cache.get(shiftKey, const Duration(minutes: 10))?.humans, 6);

      // Genuine map change invalidates non-map-spoofing entry, but preserves mapSpoofing entry.
      expect(cache.invalidateMapChange(shiftKey, 'de_train'), isTrue);
      expect(cache.get(shiftKey, const Duration(minutes: 10)), isNull);

      final spoofMapKey = SessionVerdictCache.keyOf(game: 'counterstrike16', host: '203.0.113.3', port: 27015);
      cache.put(
        spoofMapKey,
        const SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 4,
          map: 'de_inferno',
          displayMap: 'de_inferno',
          maxSlots: 32,
          observedMono: Duration(seconds: 100),
          ttl: SessionVerdictCache.positiveTtl,
          mapSpoofing: true,
        ),
      );
      expect(cache.invalidateMapChange(spoofMapKey, 'de_dust2'), isFalse);
      expect(cache.get(spoofMapKey, const Duration(seconds: 200))?.displayMap, 'de_inferno');

      // Rejected feed generation persists monotonically and blocks older feed generations.
      cache.markFeedRejected(spoofMapKey, 3);
      expect(cache.isFeedRejected(spoofMapKey, 2), isTrue);
      expect(cache.isFeedRejected(spoofMapKey, 3), isTrue);
      expect(cache.isFeedRejected(spoofMapKey, 4), isFalse);
      cache.markFeedRejected(spoofMapKey, 1);
      expect(cache.rejectedFeedGeneration(spoofMapKey), 3);
    });
  });

  group('ListRow single-source precedence, BackendVerdict, vx expiry, and hideFakePlayers toggle', () {
    test('displays fresh feed {h, vm} before clicking, survives live UDP without mutating rec.bots, and expires cleanly on vx', () {
      var nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      const mono = Duration(seconds: 10);

      final row = ListRow(
        ServerRecord(
          name: 'Loki Pub',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 31,
          max: 32,
          bots: 1,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.30',
          port: 27015,
          verifiedHumans: 7,
          verifiedMap: 'de_inferno',
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed,
          verdictExpiresAt: nowSec + 600,
        ),
        query: const Endpoint('198.51.100.30', 27015),
        feedGen: 1,
        monoClock: () => mono,
      );

      // Before clicking: displays h=7 (plus 1 declared bot -> 8 total) and vm='de_inferno'.
      expect(row.humans, 7);
      expect(row.bots, 1);
      expect(row.displayMap, 'de_inferno');
      expect(row.row.players, '7 (8) / 32');
      expect(row.row.map, 'de_inferno');

      // Live UDP answer updates ping/rec without overwriting dedicated BackendVerdict or mutating rec.bots.
      row.answer(
        const ServerRecord(
          name: 'Loki Pub',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 31,
          max: 32,
          bots: 1,
          map: 'de_dust2',
          pingMs: 22,
          host: '198.51.100.30',
          port: 27015,
        ),
      );
      expect(row.rec.bots, 1);
      expect(row.rec.extraBots, 0);
      expect(row.humans, 7);
      expect(row.displayMap, 'de_inferno');

      // hideFakePlayers == false honestly bypasses backend h and vm.
      ListRow.setHideFakePlayersGlobal(false);
      expect(row.humans, 30);
      expect(row.bots, 1);
      expect(row.displayMap, 'de_dust2');
      expect(row.row.players, '30 (31) / 32');
      expect(row.row.map, 'de_dust2');

      // Turning hideFakePlayers back ON restores h and vm while now < vx.
      ListRow.setHideFakePlayersGlobal(true);
      expect(row.humans, 7);
      expect(row.displayMap, 'de_inferno');

      // Hard vx expiry reverts cleanly to raw live values without any new packet.
      nowSec += 601;
      expect(row.hasFreshBackendHumans, isFalse);
      expect(row.hasFreshBackendMap, isFalse);
      expect(row.humans, 30);
      expect(row.displayMap, 'de_dust2');
      expect(row.row.players, '30 (31) / 32');
      expect(row.row.map, 'de_dust2');
    });

    test('enforces single-source precedence: live positive > live clean (unless sf & 4) > session > feed h > raw', () {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      const mono = Duration(seconds: 100);

      ListRow makeRow({required int spoofFlags}) => ListRow(
        ServerRecord(
          name: 'Precedence Test',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 30,
          max: 32,
          bots: 2,
          map: 'de_dust2',
          pingMs: 18,
          host: '198.51.100.31',
          port: 27015,
          verifiedHumans: 6,
          verifiedMap: 'de_mirage',
          spoofFlags: spoofFlags,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.31', 27015),
        feedGen: 2,
        monoClock: () => mono,
      );

      // Standard A2S spoofer (sf == 1): feed h=6 wins over raw 28.
      final a2sRow = makeRow(spoofFlags: SpoofFlags.spoofer);
      expect(a2sRow.humans, 6);

      // Session positive (humans=9) beats feed h=6 without double-subtraction.
      a2sRow.setSessionVerdict(
        const SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 9,
          declaredBots: 2,
          map: 'de_dust2',
          displayMap: 'de_dust2',
          maxSlots: 32,
          observedMono: mono,
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      expect(a2sRow.humans, 9);

      // Live clean beats session & feed h on non-bit-4 server, and rejects feedGen 2.
      a2sRow.setLiveClean(active: true, rejectedFeedGen: 2);
      expect(a2sRow.humans, 28);

      // Live positive beats live clean and everything below it.
      a2sRow.setLiveHiddenFakes(
        23,
        mono: mono,
        humansAtCommit: 5,
        declaredBotsAtCommit: 2,
        rawAtCommit: 30,
      );
      expect(a2sRow.humans, 5);

      // Non-A2S backend proof (sf & 4, e.g. P48/Q128): live A2S clean CANNOT refute feed h/vm.
      final p48Row = makeRow(spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed | SpoofFlags.nonA2sProof);
      expect(p48Row.humans, 6);
      expect(p48Row.displayMap, 'de_mirage');
      p48Row.setLiveClean(active: true, rejectedFeedGen: 2);
      expect(p48Row.humans, 6, reason: 'sf & 4 non-A2S proof stays authoritative over A2S live clean');
      expect(p48Row.displayMap, 'de_mirage');

      // playersHeaderSummary respects single-source override without double-subtracting.
      final hdr = playersHeaderSummary(
        rec: p48Row.rec,
        rowHumans: p48Row.humans,
        rowBots: p48Row.bots,
        listedHumans: 28,
        classifiedBotRows: 2,
        hiddenFake: 0,
        validLiveHidden: 0,
        hideFakePlayers: true,
        hasBackendOrSessionOverride: p48Row.hasBackendOrSessionOverride,
      );
      expect(hdr.shownHumans, 6);
      expect(hdr.nonHiddenBots, 2);
    });

    test('ServersModel.expireStaleVerdicts re-includes rows excluded by min-players filter once vx expires', () async {
      var nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          cs16.name: <ServerRecord>[
            ServerRecord(
              name: 'Expiring Verdict Server',
              game: cs16.name,
              gameKey: cs16.key,
              players: 28,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.40',
              port: 27015,
              verifiedHumans: 3,
              spoofFlags: SpoofFlags.spoofer,
              verdictExpiresAt: nowSec + 120,
            ),
          ],
        },
        feedUsed: true,
      );
      final m = model(net: net);
      m.chooseGame(cs16.name);
      await Future<void>.delayed(Duration.zero);

      // Filter to minPlayers = 10 -> row with fresh h=3 is hidden by filter.
      m.setFilters(minPlayers: 10);
      expect(m.view, isEmpty);

      // Advance wall clock past vx and call expireStaleVerdicts -> row reverts to raw 28/32 and re-enters shown list!
      nowSec += 121;
      m.expireStaleVerdicts();
      expect(m.view, hasLength(1));
      expect(m.view.single.humans, 28);
      expect(m.view.single.row.players, '28 / 32');
    });

    test('invalidateBackendMapChange clears normal verdict on map change but preserves sf & 2 map-spoofing servers', () {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      final normal = ListRow(
        const ServerRecord(
          name: 'Normal Rotation',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 24,
          max: 32,
          map: 'de_dust2',
          pingMs: 15,
          host: '198.51.100.41',
          port: 27015,
          verifiedHumans: 6,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.41', 27015),
      );
      final mapSpoofer = ListRow(
        const ServerRecord(
          name: 'Map Spoofer',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 24,
          max: 32,
          map: 'de_dust2',
          pingMs: 15,
          host: '198.51.100.42',
          port: 27015,
          verifiedHumans: 6,
          verifiedMap: 'fy_snow',
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.42', 27015),
      );

      expect(normal.invalidateBackendMapChange(), isTrue);
      expect(normal.humans, 24);
      expect(mapSpoofer.invalidateBackendMapChange(), isFalse);
      expect(mapSpoofer.humans, 6);
      expect(mapSpoofer.displayMap, 'fy_snow');
    });
  });

  group('DetailsController 8s click grace, live clean + sf & 4, and session cache switching', () {
    ServerRecord csInfo(String host, int players, {String map = 'de_dust2', int max = 32, int bots = 0}) => ServerRecord(
      name: 'Test Server',
      game: 'Counter-Strike 1.6',
      gameKey: 'counterstrike16',
      players: players,
      max: max,
      bots: bots,
      map: map,
      pingMs: 24,
      host: host,
      port: 27015,
      folder: 'cstrike',
      appId: 10,
      proto: 48,
    );

    List<PlayerInfo> ghostTickPlayers(int tick) {
      // 7 real players + 24 rotating ghosts that swap every tick -> locks quickly on tick 3.
      final out = <PlayerInfo>[
        for (var i = 0; i < 7; i++) PlayerInfo('Real_$i', 10 + i, '', durationSec: 600.0 + i * 10 + tick),
      ];
      final pool = tick.isEven ? 'A' : 'B';
      final baseDur = tick.isEven ? 1900.0 : 400.0;
      for (var i = 0; i < 24; i++) {
        out.add(PlayerInfo('Ghost_${pool}_$i', 0, '', durationSec: baseDur + i * 7.0 + tick * 23.0));
      }
      return out;
    }

    List<PlayerInfo> cleanTickPlayers(int tick) => <PlayerInfo>[
      for (var i = 0; i < 12; i++) PlayerInfo('Clean_$i', 5 + i, '', durationSec: 300.0 + i * 15 + tick * 3.0),
    ];

    testWidgets('8s click grace prevents 7 -> 31 -> 7 twitch on click, confirms cleanly, and caches in RAM for instant switch-back', (tester) async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = _TrackedFakeNet();
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings);

      final spooferRow = ListRow(
        ServerRecord(
          name: 'Loki Spoofer',
          game: cs16.name,
          gameKey: cs16.key,
          players: 31,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.50',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 7,
          verifiedMap: 'de_inferno',
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.50', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      final otherRow = ListRow(
        csInfo('198.51.100.51', 10, map: 'de_nuke'),
        query: const Endpoint('198.51.100.51', 27015),
        monoClock: m.mono,
      );

      final ctrl = DetailsController(m, queries: true);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 1100,
            height: 360,
            child: DetailsBand(
              controller: ctrl,
              ui: ui,
              height: 360,
              onResize: (_) {},
              onCollapse: () {},
            ),
          ),
        ),
      );

      // Clicking spooferRow starts 8s click grace: shows 7 / 32 and de_inferno immediately.
      ctrl.pin(spooferRow);
      await tester.pump();
      expect(spooferRow.humans, 7);
      expect(spooferRow.displayMap, 'de_inferno');
      expect(ctrl.filteredPlayers.checking, isTrue);

      // Tick 1: raw UDP reports 31/32 on de_dust2 -> click grace MUST hold 7/32 (NO jump to 31!).
      final t1 = net.trackers.last;
      mono += const Duration(seconds: 1);
      t1.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.50', 31, map: 'de_dust2')
          ..players = ghostTickPlayers(1)
          ..playersReceived = true,
        true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(spooferRow.humans, 7, reason: 'tick 1 must NOT twitch 7 -> 31');
      expect(spooferRow.displayMap, 'de_inferno');
      expect(find.textContaining('31 / 32'), findsNothing);

      // Tick 2 & 3: live A2S locks onto the 24 ghosts -> smoothly stays at 7 humans and stores in session cache!
      mono += const Duration(seconds: 1);
      t1.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.50', 31, map: 'de_dust2')
          ..players = ghostTickPlayers(2)
          ..playersReceived = true,
        true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(spooferRow.humans, 7);

      mono += const Duration(seconds: 1);
      t1.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.50', 31, map: 'de_dust2')
          ..players = ghostTickPlayers(3)
          ..playersReceived = true,
        true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(ctrl.filteredPlayers.filtering, isTrue);
      expect(ctrl.filteredPlayers.hidden, 24);
      expect(spooferRow.humans, 7);

      final skey = SessionVerdictCache.keyOf(
        game: cs16.key,
        host: '198.51.100.50',
        port: 27015,
        qport: 27015,
      );
      final cached = m.sessionVerdicts.get(skey, m.mono());
      expect(cached, isNotNull);
      expect(cached!.outcome, SessionVerdictOutcome.positive);
      expect(cached.humans, 7);

      // Switch to another server and back: session cache restores 7 immediately with zero twitch to 31.
      ctrl.pin(otherRow);
      await tester.pump();
      ctrl.pin(spooferRow);
      await tester.pump();
      expect(spooferRow.humans, 7);
    });

    testWidgets('8s click grace expires honestly to raw live occupancy when server never proves spoofed, and breaks immediately on empty/max change', (tester) async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = _TrackedFakeNet();
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);

      final row = ListRow(
        ServerRecord(
          name: 'Unproven Spoofer',
          game: cs16.name,
          gameKey: cs16.key,
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.55',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 5,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.55', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );

      final ctrl = DetailsController(m, queries: true);
      addTearDown(ctrl.dispose);
      ctrl.pin(row);

      // Single tick (not enough to prove clean or spoofed) -> holds 5 during grace.
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.55', 20)
          ..players = <PlayerInfo>[
            for (var i = 0; i < 20; i++) PlayerInfo('P_$i', i, '', durationSec: 100.0 + i * 5),
          ]
          ..playersReceived = true,
        true,
      );
      expect(row.humans, 5);

      // After 8 seconds without proof, click grace expires -> falls back to raw 20.
      mono += const Duration(seconds: 9);
      await tester.pump(const Duration(seconds: 9));
      expect(row.humans, 20);

      // Immediate break on players == 0 or max change.
      final row2 = ListRow(
        ServerRecord(
          name: 'Immediate Break',
          game: cs16.name,
          gameKey: cs16.key,
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.56',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 5,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.56', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      ctrl.pin(row2);
      expect(row2.humans, 5);
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.56', 0)
          ..players = const <PlayerInfo>[]
          ..playersReceived = true,
        true,
      );
      expect(row2.humans, 0);
    });

    testWidgets('VerificationPhase.clean overrides stale feed (sf==1) with rejectedFeedGeneration, but respects sf & 4 non-A2S proof', (tester) async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = _TrackedFakeNet();
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);

      // Case 1: sf == 1 (stale A2S feed verdict) -> 7 clean ticks over 18s produce VerificationPhase.clean and refute feedGen 1.
      final staleRow = ListRow(
        ServerRecord(
          name: 'Now Clean Server',
          game: cs16.name,
          gameKey: cs16.key,
          players: 12,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.60',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 3,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.60', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      final ctrl = DetailsController(m, queries: true);
      addTearDown(ctrl.dispose);
      ctrl.pin(staleRow);
      expect(staleRow.humans, 3);

      final tClean = net.trackers.last;
      for (var tick = 1; tick <= 7; tick++) {
        mono += const Duration(seconds: 3);
        tClean.emitAnswer(
          LiveResult()
            ..info = csInfo('198.51.100.60', 12)
            ..players = cleanTickPlayers(tick)
            ..playersReceived = true,
          true,
        );
        await tester.pump(const Duration(seconds: 3));
      }
      expect(ctrl.filteredPlayers.phase, VerificationPhase.clean);
      expect(staleRow.humans, 12, reason: 'live clean overrides stale sf==1 feed verdict');
      final cleanKey = SessionVerdictCache.keyOf(
        game: cs16.key,
        host: '198.51.100.60',
        port: 27015,
        qport: 27015,
      );
      expect(m.sessionVerdicts.isFeedRejected(cleanKey, 1), isTrue);

      // Case 2: sf & 4 (P48/Q128 non-A2S proof) -> 7 clean A2S ticks MUST keep backend h=3 respected!
      final p48Row = ListRow(
        ServerRecord(
          name: 'P48 Verified Spoofer',
          game: cs16.name,
          gameKey: cs16.key,
          players: 12,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.61',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 3,
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.nonA2sProof,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.61', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      ctrl.pin(p48Row);
      expect(p48Row.humans, 3);
      final tP48 = net.trackers.last;
      for (var tick = 1; tick <= 7; tick++) {
        mono += const Duration(seconds: 3);
        tP48.emitAnswer(
          LiveResult()
            ..info = csInfo('198.51.100.61', 12)
            ..players = cleanTickPlayers(tick)
            ..playersReceived = true,
          true,
        );
        await tester.pump(const Duration(seconds: 3));
      }
      expect(p48Row.humans, 3, reason: 'sf & 4 non-A2S proof must NOT be overridden by A2S live clean');
      final p48Key = SessionVerdictCache.keyOf(
        game: cs16.key,
        host: '198.51.100.61',
        port: 27015,
        qport: 27015,
      );
      expect(m.sessionVerdicts.isFeedRejected(p48Key, 1), isFalse);
    });

    test('atomic newer feed replacement, legacy f fallback after vx, monotonic session row expiry, and scoped live-clean clear', () {
      var nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);

      // 1. Row with both h and legacy f: h wins while now < vx, then falls back to legacy f after vx!
      final row = ListRow(
        ServerRecord(
          name: 'Dual Verdict',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          bots: 10,
          extraBots: 10,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.70',
          port: 27015,
          verifiedHumans: 4,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 60,
        ),
        query: const Endpoint('198.51.100.70', 27015),
        feedExtraBotsMono: mono,
        feedSnapshotStamp: DateTime.utc(2026, 12, 22, 15, 0, 0),
        feedGen: 1,
        monoClock: () => mono,
      );
      expect(row.humans, 4);
      expect(row.row.humans, 4);

      // After vx expires (still within 15m legacy TTL), falls back cleanly to legacy f (20 - 10 = 10).
      nowSec += 61;
      expect(row.humans, 10);
      expect(row.row.humans, 10);

      // 2. Newer legacy-only snapshot atomically replaces prior backend slot (does NOT inherit old h/vm).
      mono += const Duration(seconds: 30);
      row.seedFeedExtraBots(
        const ServerRecord(
          name: 'Dual Verdict',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          bots: 6,
          extraBots: 6,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.70',
          port: 27015,
        ),
        mono,
        snapshotStamp: DateTime.utc(2026, 12, 22, 15, 5, 0),
        feedGen: 2,
      );
      expect(row.backendVerdict?.verifiedHumans, isNull);
      expect(row.humans, 14);
      expect(row.row.humans, 14);

      // 3. Newer snapshot omitting all verdict fields clears stale verdict atomically.
      mono += const Duration(seconds: 30);
      row.seedFeedExtraBots(
        const ServerRecord(
          name: 'Dual Verdict',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.70',
          port: 27015,
        ),
        mono,
        snapshotStamp: DateTime.utc(2026, 12, 22, 15, 10, 0),
        feedGen: 3,
      );
      expect(row.backendVerdict, isNull);
      expect(row.humans, 20);
      expect(row.row.humans, 20);

      // 4. Monotonic session verdict expiry invalidates cached row.row without needing a new packet.
      row.setSessionVerdict(
        SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 5,
          map: 'de_dust2',
          displayMap: 'de_dust2',
          maxSlots: 32,
          observedMono: mono,
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      expect(row.row.humans, 5);
      // Unconfirmed session-positive click grace expiry drops to raw 20.
      row.startClickGrace(untilMono: mono + const Duration(seconds: 8));
      row.clearClickGrace(expired: true);
      expect(row.humans, 20);
      expect(row.row.humans, 20);
      // Fresh session positive restores override, then monotonic TTL expiry drops r.row back to 20.
      row.setSessionVerdict(
        SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 6,
          map: 'de_dust2',
          displayMap: 'de_dust2',
          maxSlots: 32,
          observedMono: mono,
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      expect(row.row.humans, 6);
      mono += SessionVerdictCache.positiveTtl + const Duration(seconds: 1);
      expect(row.humans, 20);
      expect(row.row.humans, 20);

      // 5. Scoped live-clean vote clears when controller releases it, allowing newer feedGen to take effect.
      final ctrlToken = Object();
      row.seedFeedExtraBots(
        ServerRecord(
          name: 'Dual Verdict',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.70',
          port: 27015,
          verifiedHumans: 7,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 600,
        ),
        mono,
        snapshotStamp: DateTime.utc(2026, 12, 22, 15, 15, 0),
        feedGen: 4,
      );
      expect(row.humans, 7);
      row.setLiveClean(active: true, source: ctrlToken, rejectedFeedGen: 4);
      expect(row.humans, 20);
      row.setLiveClean(active: false, source: ctrlToken);
      // FeedGen 4 stays rejected; newer feedGen 5 takes effect cleanly!
      expect(row.humans, 20);
      row.seedFeedExtraBots(
        ServerRecord(
          name: 'Dual Verdict',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.70',
          port: 27015,
          verifiedHumans: 8,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        mono,
        snapshotStamp: DateTime.utc(2026, 12, 22, 15, 20, 0),
        feedGen: 5,
      );
      expect(row.humans, 8);
    });
  });

  group('Verdict expiry timer scheduling, pause/resume shift, maxSlots M8, map/empty M9, and visible players L4', () {
    ServerRecord csInfo(String host, int players, {String map = 'de_dust2', int max = 32, int bots = 0}) => ServerRecord(
      name: 'Loop5A Server',
      game: 'Counter-Strike 1.6',
      gameKey: 'counterstrike16',
      players: players,
      max: max,
      bots: bots,
      map: map,
      pingMs: 22,
      host: host,
      port: 27015,
      folder: 'cstrike',
      appId: 10,
      proto: 48,
    );

    List<PlayerInfo> steadyPlayers(int count, int tick) => <PlayerInfo>[
      for (var i = 0; i < count; i++) PlayerInfo('Steady_$i', i, '', durationSec: 200.0 + i * 11 + tick * 2.0),
    ];

    test('H6: expired vx + fresh session verdict AND future vx + expired legacy f never schedule 50ms spin loop', () async {
      var nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(minutes: 20);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          cs16.name: <ServerRecord>[
            ServerRecord(
              name: 'Expired Vx Fresh Session',
              game: cs16.name,
              gameKey: cs16.key,
              players: 28,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.81',
              port: 27015,
              verifiedHumans: 5,
              spoofFlags: SpoofFlags.spoofer,
              verdictExpiresAt: nowSec + 10,
            ),
            ServerRecord(
              name: 'Future Vx Expired Legacy',
              game: cs16.name,
              gameKey: cs16.key,
              players: 24,
              max: 32,
              bots: 10,
              extraBots: 10,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.82',
              port: 27015,
              verifiedHumans: 6,
              spoofFlags: SpoofFlags.spoofer,
              verdictExpiresAt: nowSec + 1200,
            ),
          ],
        },
        feedUsed: true,
      );
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);
      m.chooseGame(cs16.name);
      await Future<void>.delayed(Duration.zero);

      final row1 = m.view.firstWhere((r) => r.rec.host == '198.51.100.81');
      final row2 = m.view.firstWhere((r) => r.rec.host == '198.51.100.82');

      // Case 1: row1 has already-expired vx + fresh 8-minute RAM session verdict.
      row1.setSessionVerdict(
        SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 7,
          map: 'de_dust2',
          displayMap: 'de_dust2',
          maxSlots: 32,
          observedMono: mono,
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      m.trackVerdictExpiryRow(row1);
      nowSec += 20; // row1 vx is now expired, session verdict has ~8 min left; row2 vx still has 1180s left.
      m.expireStaleVerdicts();
      expect(m.hasVerdictExpiryTimer, isTrue);
      expect(m.scheduledVerdictDelayMs, 30050, reason: 'expired vx + fresh session must schedule 30050ms cap, never 50ms');

      // Re-tracking row1 directly must also ignore expired vx.
      m.trackVerdictExpiryRow(row1);
      expect(m.scheduledVerdictDelayMs, 30050);

      // Case 2 (mirror): advance mono by 16 minutes so row2 legacy f (15m TTL) is expired while row2 vx is still future.
      mono += const Duration(minutes: 16);
      m.expireStaleVerdicts();
      expect(m.hasVerdictExpiryTimer, isTrue);
      expect(m.scheduledVerdictDelayMs, 30050, reason: 'future vx + expired legacy f must schedule 30050ms cap, never 50ms');
      m.trackVerdictExpiryRow(row2);
      expect(m.scheduledVerdictDelayMs, 30050);

      // Case 3: Unstamped legacy-only row MUST NOT reactivate raw _rec.extraBots after its 15m TTL expires!
      final unstampedLegacy = ListRow(
        const ServerRecord(
          name: 'Unstamped Legacy',
          game: 'Counter-Strike 1.6',
          gameKey: 'counterstrike16',
          players: 20,
          max: 32,
          bots: 10,
          extraBots: 10,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.89',
          port: 27015,
        ),
        query: const Endpoint('198.51.100.89', 27015),
        feedExtraBotsMono: mono,
        monoClock: () => mono,
      );
      expect(unstampedLegacy.humans, 10);
      mono += ListRow.feedExtraBotsTtl + const Duration(seconds: 5);
      unstampedLegacy.checkVerdictExpiry(nowSec, nowMono: mono);
      expect(unstampedLegacy.humans, 20, reason: 'expired dated legacy f must not fall back to undated _rec.extraBots');

      // Case 4: Already-due scheduled deadline must NOT be postponed by 30s when another row registers a new mono deadline.
      final mDue = model(net: FakeNet(feedUsed: true), mono: () => mono);
      addTearDown(mDue.dispose);
      final dueRow = ListRow(
        ServerRecord(
          name: 'Already Due',
          game: cs16.name,
          gameKey: cs16.key,
          players: 22,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.92',
          port: 27015,
          verifiedHumans: 4,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 5,
        ),
        query: const Endpoint('198.51.100.92', 27015),
        monoClock: () => mono,
      );
      mDue.trackVerdictExpiryRow(dueRow);
      expect(mDue.scheduledVerdictDelayMs, 5050);
      final freshMonoRow = ListRow(
        csInfo('198.51.100.93', 22),
        query: const Endpoint('198.51.100.93', 27015),
        monoClock: () => mono,
      );
      freshMonoRow.setSessionVerdict(
        SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: 6,
          map: 'de_dust2',
          displayMap: 'de_dust2',
          maxSlots: 32,
          observedMono: mono,
          ttl: SessionVerdictCache.positiveTtl,
        ),
      );
      nowSec += 6; // dueRow is now already past its deadline before callback fires.
      mDue.trackVerdictExpiryRow(freshMonoRow); // fresh mono deadline minutes away -> must NOT postpone dueRow to 30050ms!
      expect(mDue.scheduledVerdictDelayMs, 50);
    });

    test('H6 & M7.2: verdict expiry timer pauses while minimized/playing, shifts ListRow session verdicts on resume, and keeps M7.1 LRU rows', () async {
      var nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          cs16.name: <ServerRecord>[
            ServerRecord(
              name: 'Session Pause Server',
              game: cs16.name,
              gameKey: cs16.key,
              players: 26,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.83',
              port: 27015,
            ),
            ServerRecord(
              name: 'Wall Vx Server',
              game: cs16.name,
              gameKey: cs16.key,
              players: 30,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.84',
              port: 27015,
              verifiedHumans: 4,
              spoofFlags: SpoofFlags.spoofer,
              verdictExpiresAt: nowSec + 300,
            ),
          ],
        },
        feedUsed: true,
      );
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);
      m.chooseGame(cs16.name);
      await Future<void>.delayed(Duration.zero);

      final sessRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.83');
      final vxRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.84');
      final skey = m.sessionVerdictKeyOf(sessRow);
      final sv = SessionVerdict(
        outcome: SessionVerdictOutcome.positive,
        humans: 6,
        map: 'de_dust2',
        displayMap: 'de_dust2',
        maxSlots: 32,
        observedMono: mono,
        ttl: SessionVerdictCache.positiveTtl,
      );
      m.sessionVerdicts.put(skey, sv);
      sessRow.setSessionVerdict(sv);
      m.trackVerdictExpiryRow(sessRow);
      expect(m.hasVerdictExpiryTimer, isTrue);
      expect(sessRow.humans, 6);
      expect(vxRow.humans, 4);

      // Enter playing state at t=60s -> verdict expiry timer must pause cleanly.
      mono = const Duration(seconds: 60);
      m.setPlaying('Counter-Strike 1.6');
      expect(m.hasVerdictExpiryTimer, isFalse);

      // Play for 20 minutes (> 8m session TTL and > 300s vx TTL).
      mono += const Duration(minutes: 20);
      nowSec += 1200;

      // Resume -> session verdict monotonic timestamp shifted forward (+20m), wall-clock vx expired immediately, timer re-armed!
      m.setPlaying('');
      expect(m.hasVerdictExpiryTimer, isTrue);
      expect(sessRow.humans, 6, reason: 'ListRow session verdict must be shifted forward by gameplay pause delta');
      expect(sessRow.activeSessionVerdict?.observedMono, const Duration(minutes: 20, seconds: 10));
      expect(vxRow.humans, 30, reason: 'wall-clock vx expired during pause must invalidate immediately on resume');

      // Minimize (no traffic) also pauses and resumes verdict expiry timer cleanly.
      m.setMinimizedNoTraffic(true);
      expect(m.hasVerdictExpiryTimer, isFalse);
      mono += const Duration(minutes: 5);
      m.setMinimizedNoTraffic(false);
      expect(m.hasVerdictExpiryTimer, isTrue);
      expect(sessRow.humans, 6);
      expect(sessRow.activeSessionVerdict?.observedMono, const Duration(minutes: 25, seconds: 10));

      // M7.1 invariant preserved: LRU eviction from sessionVerdicts must NOT clear still-valid ListRow._sessionVerdict.
      m.sessionVerdicts.remove(skey);
      m.syncSessionVerdictToRow(sessRow);
      expect(sessRow.humans, 6);

      // M7.2 retained Lists row survives tab switch to Internet, expiry sweep, and gameplay pause/resume shift!
      m.addToList('Favorites', <ListRow>[sessRow]);
      m.setTab(ServersTab.lists);
      final favRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.83');
      favRow.answer(csInfo('198.51.100.83', 26, map: 'de_dust2'), mono: mono, fromFeed: false);
      final favKey = m.sessionVerdictKeyOf(favRow);
      final favSv = SessionVerdict(
        outcome: SessionVerdictOutcome.positive,
        humans: 5,
        map: 'de_dust2',
        displayMap: 'de_dust2',
        maxSlots: 32,
        observedMono: mono,
        ttl: SessionVerdictCache.positiveTtl,
      );
      m.sessionVerdicts.put(favKey, favSv);
      m.syncSessionVerdictToRow(favRow);
      expect(favRow.humans, 5);
      // Switch to Internet tab and run expiry sweep -> favRow must stay tracked!
      m.setTab(ServersTab.internet);
      m.expireStaleVerdicts();
      // Play 20 minutes and resume -> favRow session verdict shifts forward cleanly!
      m.setPlaying('Counter-Strike 1.6');
      mono += const Duration(minutes: 20);
      m.setPlaying('');
      m.setTab(ServersTab.lists);
      final favRowAfter = m.view.firstWhere((r) => r.rec.host == '198.51.100.83');
      expect(favRowAfter.humans, 5, reason: 'retained Favorites row must remain tracked across tab switch and shift on resume');
    });

    testWidgets('M8: sf & 4 non-A2S proof yields and breaks click grace when maxSlots changes', (tester) async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = _TrackedFakeNet();
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);

      final p48Row = ListRow(
        ServerRecord(
          name: 'P48 Capacity Change',
          game: cs16.name,
          gameKey: cs16.key,
          players: 28,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.85',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 6,
          verifiedMap: 'de_mirage',
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed | SpoofFlags.nonA2sProof,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.85', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      final ctrl = DetailsController(m, queries: true);
      addTearDown(ctrl.dispose);

      ctrl.pin(p48Row);
      expect(p48Row.humans, 6);
      expect(p48Row.displayMap, 'de_mirage');
      expect(ctrl.isClickGraceActive, isTrue);

      // Same maxSlots=32 keeps sf & 4 authoritative.
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.85', 28, map: 'de_dust2', max: 32)
          ..players = steadyPlayers(28, 1)
          ..playersReceived = true,
        true,
      );
      expect(p48Row.humans, 6);
      expect(p48Row.displayMap, 'de_mirage');

      // Live answer changes maxSlots 32 -> 20: sf & 4 MUST yield h and vm and end click grace immediately!
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.85', 18, map: 'de_inferno', max: 20)
          ..players = steadyPlayers(18, 2)
          ..playersReceived = true,
        true,
      );
      expect(ctrl.isClickGraceActive, isFalse);
      expect(p48Row.humans, 18);
      expect(p48Row.displayMap, 'de_inferno');

      // Reversible seedMaxSlots check: returning to maxSlots=32 while vx is fresh restores sf & 4 authority.
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.85', 28, map: 'de_dust2', max: 32)
          ..players = steadyPlayers(28, 3)
          ..playersReceived = true,
        true,
      );
      expect(p48Row.humans, 6);
      expect(p48Row.displayMap, 'de_mirage');
    });

    testWidgets('M9: decoupled 2-tick consecutive same-new-map invalidation after click grace, and single empty poll does not permanently poison h or disable 8s grace', (tester) async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      var mono = const Duration(seconds: 10);
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = _TrackedFakeNet();
      final m = model(net: net, mono: () => mono);
      addTearDown(m.dispose);

      // 1. Transient empty poll (players == 0) via ListRow.answer does NOT permanently poison h.
      final p48Row = ListRow(
        ServerRecord(
          name: 'Transient Empty P48',
          game: cs16.name,
          gameKey: cs16.key,
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.86',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 5,
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.nonA2sProof,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.86', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      p48Row.answer(csInfo('198.51.100.86', 0, map: 'de_dust2'), mono: mono, fromFeed: false);
      expect(p48Row.humans, 0);
      p48Row.answer(csInfo('198.51.100.86', 20, map: 'de_dust2'), mono: mono + const Duration(seconds: 1), fromFeed: false);
      expect(p48Row.humans, 5, reason: 'single transient players==0 must not permanently set _backendMapInvalidated');

      // 2. Empty tick during 8s click grace shows 0 while empty, recovers h on next tick, AND STILL expires at 8s!
      final ctrl = DetailsController(m, queries: true);
      addTearDown(ctrl.dispose);
      final graceRow = ListRow(
        ServerRecord(
          name: 'Transient Empty Grace',
          game: cs16.name,
          gameKey: cs16.key,
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.87',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 6,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.87', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      ctrl.pin(graceRow);
      expect(ctrl.isClickGraceActive, isTrue);
      // Empty tick at t=1s: displays 0 immediately while keeping original 8s grace deadline active!
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.87', 0, map: 'de_dust2')
          ..players = const <PlayerInfo>[]
          ..playersReceived = true,
        true,
      );
      expect(graceRow.humans, 0);
      expect(ctrl.isClickGraceActive, isTrue, reason: 'single empty tick must keep original 8s click-grace deadline running');
      // Tick at t=2s: server recovers 20 players -> still holds h=6 during remaining grace window.
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.87', 20, map: 'de_dust2')
          ..players = steadyPlayers(20, 1)
          ..playersReceived = true,
        true,
      );
      expect(graceRow.humans, 6);
      // After 8s total without proof: grace MUST expire honestly to raw 20!
      mono += const Duration(seconds: 9);
      await tester.pump(const Duration(seconds: 9));
      expect(ctrl.isClickGraceActive, isFalse);
      expect(graceRow.humans, 20, reason: '8s click grace must still expire after an earlier transient empty tick');

      // 3. Empty tick with NO active click grace on an sf & 4 row must be a no-op for _clickGraceExpired.
      ctrl.pin(p48Row);
      mono += const Duration(seconds: 9);
      await tester.pump(const Duration(seconds: 9));
      expect(ctrl.isClickGraceActive, isFalse);
      expect(p48Row.humans, 5);
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.86', 0, map: 'de_dust2')
          ..players = const <PlayerInfo>[]
          ..playersReceived = true,
        true,
      );
      expect(p48Row.humans, 0);
      mono += const Duration(seconds: 1);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.86', 20, map: 'de_dust2')
          ..players = steadyPlayers(20, 2)
          ..playersReceived = true,
        true,
      );
      expect(p48Row.humans, 5);

      // 4. Decoupled 2-tick consecutive same-new-map invalidation AFTER click grace has already ended:
      // Row with sf & 4 (not map-spoofed, sf == 5) survives 8s click grace expiry, then rotates maps cleanly.
      final mapRow = ListRow(
        ServerRecord(
          name: 'Ordinary Map Rotation',
          game: cs16.name,
          gameKey: cs16.key,
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '198.51.100.88',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 5,
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.nonA2sProof,
          verdictExpiresAt: nowSec + 900,
        ),
        query: const Endpoint('198.51.100.88', 27015),
        feedGen: 1,
        monoClock: m.mono,
      );
      ctrl.pin(mapRow);
      // Let 8s click grace expire completely (mapRow keeps h=5 because sf & 4).
      mono += const Duration(seconds: 9);
      await tester.pump(const Duration(seconds: 9));
      expect(ctrl.isClickGraceActive, isFalse);
      expect(mapRow.humans, 5);

      final tMap = net.trackers.last;
      // Tick 1 on de_inferno: single tick must NOT invalidate yet.
      mono += const Duration(seconds: 2);
      tMap.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.88', 20, map: 'de_inferno')
          ..players = steadyPlayers(20, 1)
          ..playersReceived = true,
        true,
      );
      expect(mapRow.humans, 5, reason: '1-tick map flicker must not invalidate');

      // Empty map observation interrupts pending consecutive counter (de_inferno -> '' -> de_inferno must NOT invalidate).
      mono += const Duration(seconds: 2);
      tMap.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.88', 20, map: '')
          ..players = steadyPlayers(20, 2)
          ..playersReceived = true,
        true,
      );
      expect(mapRow.humans, 5);
      mono += const Duration(seconds: 2);
      tMap.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.88', 20, map: 'de_inferno')
          ..players = steadyPlayers(20, 3)
          ..playersReceived = true,
        true,
      );
      expect(mapRow.humans, 5, reason: 'intervening empty map must break consecutive map counter');

      // Tick on a DIFFERENT new map de_nuke: must NOT invalidate because not the same new map twice consecutively!
      mono += const Duration(seconds: 2);
      tMap.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.88', 20, map: 'de_nuke')
          ..players = steadyPlayers(20, 4)
          ..playersReceived = true,
        true,
      );
      expect(mapRow.humans, 5, reason: 'two differing maps must not invalidate ordinary map change');

      // Next tick on de_nuke again (2nd consecutive tick of same new map): MUST invalidate backend h even after click grace ended!
      mono += const Duration(seconds: 2);
      tMap.emitAnswer(
        LiveResult()
          ..info = csInfo('198.51.100.88', 20, map: 'de_nuke')
          ..players = steadyPlayers(20, 5)
          ..playersReceived = true,
        true,
      );
      expect(mapRow.humans, 20, reason: '2 consecutive ticks of same new map must invalidate backend h after click grace');
    });

    test('L4: ServersModel.visiblePlayerCount sums effective visible row totals consistently across view rebuilds and narrows', () async {
      const nowSec = 1766400000;
      ListRow.wallClockSec = () => nowSec;
      final cs16 = catalog.byKey('counterstrike16')!;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          cs16.name: <ServerRecord>[
            ServerRecord(
              name: 'Alpha Spoofer',
              game: cs16.name,
              gameKey: cs16.key,
              players: 31,
              max: 32,
              bots: 1,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.90',
              port: 27015,
              verifiedHumans: 7,
              spoofFlags: SpoofFlags.spoofer,
              verdictExpiresAt: nowSec + 600,
            ),
            ServerRecord(
              name: 'Alpha Clean',
              game: cs16.name,
              gameKey: cs16.key,
              players: 10,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '198.51.100.91',
              port: 27015,
            ),
          ],
        },
        feedUsed: true,
      );
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(cs16.name);
      await Future<void>.delayed(Duration.zero);

      // Alpha Spoofer effective total = 7 humans + 1 bot = 8; Alpha Clean = 10 -> total = 18 (not 41!).
      expect(m.visiblePlayerCount, 18);

      // Narrowing filter by typing longer name triggers _narrowOnly path -> must still sum effective totals!
      m.setFilters(name: 'Alpha');
      expect(m.visiblePlayerCount, 18);
      m.setFilters(name: 'Alpha Spoofer');
      expect(m.visiblePlayerCount, 8);

      // Turning hideFakePlayers OFF switches back to raw 31.
      m.setHideFakePlayers(false);
      expect(m.visiblePlayerCount, 31);
    });
  });
}
