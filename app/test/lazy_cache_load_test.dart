import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _q3 = 'Quake 3 Arena';
const String _hl = 'Half-Life (Steam)';
const String _qw = 'QuakeWorld';
const String _q2 = 'Quake 2';

plat.MemFs _cacheFs(Map<String, List<ServerRecord>> games, {DateTime? at}) {
  final stamp = (at ?? DateTime.utc(2026, 6, 1, 12, 0, 0)).toIso8601String();
  final lists = <(String, String, int, List<ServerRecord>)>[
    for (final e in games.entries) (e.key, stamp, 0, e.value),
  ];
  return plat.MemFs()..files['/user/servers.cache.json'] = Uint8List.fromList(ServersModel.cacheBytes(lists));
}

List<ServerRecord> _rowsFor(String game, String prefix, int count) => <ServerRecord>[
  for (var i = 0; i < count; i++) rec('$prefix $i', '198.51.100.${1 + (i % 200)}', 27960 + (i ~/ 200), game: game),
];

void main() {
  group('ServersModel lazy cold-start cache loading (headless)', () {
    test('loads only active game synchronously on cold start and hydrates remaining games asynchronously', () async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 10),
        _hl: _rowsFor(_hl, 'HL', 12),
        _qw: _rowsFor(_qw, 'QW', 8),
        _q2: _rowsFor(_q2, 'Q2', 6),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );

      // Immediately after constructor: active game is hydrated, inactive games are deferred.
      expect(m.internetList?.rows.length, 10);
      expect(m.countOf(_q3), '10');
      expect(m.pendingCacheGames, 3);
      expect(m.countOf(_hl), isNull);
      expect(m.countOf(_qw), isNull);
      expect(m.countOf(_q2), isNull);

      var notifications = 0;
      m.addListener(() => notifications++);

      // Wait for deferred background cache loading to finish.
      await m.pendingCacheLoad;

      expect(m.pendingCacheGames, 0);
      expect(m.countOf(_q3), '10');
      expect(m.countOf(_hl), '12');
      expect(m.countOf(_qw), '8');
      expect(m.countOf(_q2), '6');
      expect(notifications, greaterThanOrEqualTo(3));

      m.dispose();
    });

    test('switching to a deferred game early hydrates it on demand without triggering a master scan', () async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 5),
        _hl: _rowsFor(_hl, 'HL', 9),
        _qw: _rowsFor(_qw, 'QW', 7),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);
      final net = FakeNet(internet: <String, List<ServerRecord>>{_hl: _rowsFor(_hl, 'LIVE', 3)});

      final m = ServersModel(
        catalog: catalog,
        net: net,
        settings: settings,
        fs: fs,
        userDir: '/user',
        now: () => DateTime.utc(2026, 6, 1, 12, 0, 10),
      );

      expect(m.pendingCacheGames, 2);
      expect(m.countOf(_hl), isNull);

      // Switch to Half-Life before background load runs.
      m.chooseGame(_hl);
      expect(m.internetList?.rows.length, 9);
      expect(m.view.first.rec.name, startsWith('HL '));
      expect(net.scans, 0, reason: 'cached game should load on demand instead of scanning masters');

      await m.pendingCacheLoad;
      expect(m.countOf(_qw), '7');
      m.dispose();
    });

    test('live scan results are never clobbered by deferred stale cache', () async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'STALE_Q3', 4),
        _hl: _rowsFor(_hl, 'STALE_HL', 15),
        _qw: _rowsFor(_qw, 'STALE_QW', 6),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          _hl: _rowsFor(_hl, 'FRESH_LIVE', 3),
        },
      );

      final m = ServersModel(
        catalog: catalog,
        net: net,
        settings: settings,
        fs: fs,
        userDir: '/user',
        now: () => DateTime.utc(2026, 6, 1, 12, 0, 10),
      );

      // User switches to HL and triggers a fresh live Refresh All immediately.
      m.chooseGame(_hl);
      await m.refreshAll();
      await m.pendingCacheLoad;

      expect(m.internetList?.rows.length, 3);
      expect(m.internetList!.rows.every((r) => r.rec.name.startsWith('FRESH_LIVE')), isTrue);
      expect(m.countOf(_qw), '6');
      m.dispose();
    });

    test('saveCache before deferred load finishes preserves all cached games', () async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 4),
        _hl: _rowsFor(_hl, 'HL', 7),
        _qw: _rowsFor(_qw, 'QW', 5),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );
      expect(m.pendingCacheGames, 2);

      m
        ..saveCache()
        ..flushCache()
        ..dispose();

      // Reloading confirms none of the deferred games were lost.
      final m2 = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );
      await m2.pendingCacheLoad;
      expect(m2.countOf(_q3), '4');
      expect(m2.countOf(_hl), '7');
      expect(m2.countOf(_qw), '5');
      m2.dispose();
    });

    test('dispose during deferred cache loading cancels cleanly without throwing', () async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 5),
        _hl: _rowsFor(_hl, 'HL', 5),
        _qw: _rowsFor(_qw, 'QW', 5),
        _q2: _rowsFor(_q2, 'Q2', 5),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );
      var afterDisposeNotifies = 0;
      m.addListener(() => afterDisposeNotifies++);
      final pending = m.pendingCacheLoad;
      expect(m.pendingCacheGames, 3);

      m.dispose();
      await pending;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(afterDisposeNotifies, 0);
    });

    test('large deferred slices (>32 KB) hydrate off-thread with 100% of rows intact', () async {
      final q3Rows = _rowsFor(_q3, 'Large Q3 Server Entry With Details', 350);
      final hlRows = _rowsFor(_hl, 'Large HL Server Entry With Details', 450);
      final qwRows = _rowsFor(_qw, 'QW', 10);
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _qw: qwRows,
        _q3: q3Rows,
        _hl: hlRows,
      });
      // Confirm each deferred slice exceeds 32 KB so Isolate.run off-thread parsing is exercised.
      final q3Bytes = ServersModel.cacheBytes(<(String, String, int, List<ServerRecord>)>[(_q3, '2026-06-01T12:00:00Z', 0, q3Rows)]);
      final hlBytes = ServersModel.cacheBytes(<(String, String, int, List<ServerRecord>)>[(_hl, '2026-06-01T12:00:00Z', 0, hlRows)]);
      expect(q3Bytes.length, greaterThan(32768));
      expect(hlBytes.length, greaterThan(32768));

      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _qw)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );
      expect(m.countOf(_qw), '10');
      expect(m.pendingCacheGames, 2);

      await m.pendingCacheLoad;

      expect(m.pendingCacheGames, 0);
      expect(m.countOf(_qw), '10');
      expect(m.countOf(_q3), '350');
      expect(m.countOf(_hl), '450');

      m.chooseGame(_hl);
      expect(m.internetList?.rows.length, 450);
      m.chooseGame(_q3);
      expect(m.internetList?.rows.length, 350);

      m.dispose();
    });

    test('saveCache during in-flight off-thread parse (>32 KB) never drops deferred games', () async {
      final hlRows = _rowsFor(_hl, 'Large InFlight HL Server Entry', 450);
      final q3Rows = _rowsFor(_q3, 'Large Pending Q3 Server Entry', 350);
      final qwRows = _rowsFor(_qw, 'QW', 10);
      final hlBytes = ServersModel.cacheBytes(<(String, String, int, List<ServerRecord>)>[(_hl, '2026-06-01T12:00:00Z', 0, hlRows)]);
      expect(hlBytes.length, greaterThan(32768));

      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _qw)
        ..setBool('srv.hideDead', false);

      // Case 1: single large deferred game -> _pendingCacheSlices becomes empty while _inFlightCacheSlices holds _hl.
      final fs1 = _cacheFs(<String, List<ServerRecord>>{
        _qw: qwRows,
        _hl: hlRows,
      });
      final m1 = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs1,
        userDir: '/user',
      );
      // Let Timer(Duration.zero) fire _stepDeferredCache so _hl moves into _inFlightCacheSlices.
      await Future<void>.delayed(Duration.zero);
      m1
        ..saveCache()
        ..flushCache()
        ..dispose();

      final verify1 = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs1,
        userDir: '/user',
      );
      await verify1.pendingCacheLoad;
      expect(verify1.countOf(_qw), '10');
      expect(verify1.countOf(_hl), '450');
      verify1.dispose();

      // Case 2: multi-game large cache where saveCache runs while one slice is in-flight and another is pending.
      final fs2 = _cacheFs(<String, List<ServerRecord>>{
        _qw: qwRows,
        _hl: hlRows,
        _q3: q3Rows,
      });
      final m2 = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs2,
        userDir: '/user',
      );
      await Future<void>.delayed(Duration.zero);
      m2
        ..saveCache()
        ..flushCache()
        ..dispose();

      final verify2 = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs2,
        userDir: '/user',
      );
      await verify2.pendingCacheLoad;
      expect(verify2.countOf(_qw), '10');
      expect(verify2.countOf(_hl), '450');
      expect(verify2.countOf(_q3), '350');
      verify2.dispose();
    });
  });

  group('ServersModel lazy cold-start cache loading (widget frames)', () {
    testWidgets('deferred games load after Frame 1 and dispose leaves zero pending timers', (tester) async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 5),
        _hl: _rowsFor(_hl, 'HL', 11),
        _qw: _rowsFor(_qw, 'QW', 9),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );

      // Before Frame 1 renders: only active game is loaded.
      expect(m.countOf(_q3), '5');
      expect(m.countOf(_hl), isNull);
      expect(m.countOf(_qw), isNull);
      expect(m.pendingCacheGames, 2);

      // Render Frame 1: post-frame callback runs after Frame 1 builds.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListenableBuilder(
            listenable: m,
            builder: (context, _) => Text('hl=${m.countOf(_hl) ?? '-'} qw=${m.countOf(_qw) ?? '-'}'),
          ),
        ),
      );
      // Pump scheduled turns to finish remaining deferred games and rebuild UI.
      await tester.pumpAndSettle();

      expect(m.pendingCacheGames, 0);
      expect(find.text('hl=11 qw=9'), findsOneWidget);

      m.dispose();
    });

    testWidgets('disposing immediately after Frame 1 leaves no dangling timers', (tester) async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 5),
        _hl: _rowsFor(_hl, 'HL', 11),
        _qw: _rowsFor(_qw, 'QW', 9),
        _q2: _rowsFor(_q2, 'Q2', 7),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      // Dispose while remaining deferred games are still queued.
      m.dispose();
      // Flutter test harness asserts no pending timers remain after this test finishes.
    });

    testWidgets('pumping Frame 1 without pumpAndSettle or dispose leaves zero pending timers', (tester) async {
      final fs = _cacheFs(<String, List<ServerRecord>>{
        _q3: _rowsFor(_q3, 'Q3', 5),
        _hl: _rowsFor(_hl, 'HL', 11),
        _qw: _rowsFor(_qw, 'QW', 9),
        _q2: _rowsFor(_q2, 'Q2', 7),
      });
      final settings = plat.Settings()
        ..set('srv.tab', '0')
        ..set('srv.game.0', _q3)
        ..setBool('srv.hideDead', false);

      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(),
        settings: settings,
        fs: fs,
        userDir: '/user',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(m.countOf(_q3), '5');
      // Intentionally omit pumpAndSettle() and m.dispose(), post-frame hydration must not leave a pending Timer.
    });
  });
}
