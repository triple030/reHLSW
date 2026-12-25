// Concurrency, cancellation, and disposal race tests for Internet and LAN scans on ServersModel.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show SkinButton;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3;
import 'support.dart';

const String _ut = 'Unreal Tournament';

class _ScanHandle {
  _ScanHandle({
    required this.game,
    required this.cancelled,
    required this.status,
    required this.progress,
    required this.listed,
    required this.found,
  });

  final String game;
  final bool Function()? cancelled;
  final void Function(String)? status;
  final ProbeProgress? progress;
  final ListSink? listed;
  final RowSink? found;
  final Completer<InternetResult> done = Completer<InternetResult>();
  final Completer<List<ServerRecord>> later = Completer<List<ServerRecord>>();
}

class _RequeryHandle {
  _RequeryHandle(this.game, this.eps, this.cancelled);
  final String game;
  final List<Endpoint> eps;
  final bool Function()? cancelled;
  final Completer<List<ServerRecord>> done = Completer<List<ServerRecord>>();
}

class _RaceNet extends FakeNet {
  _RaceNet({super.answers, super.lan});

  final List<_ScanHandle> scanHandles = <_ScanHandle>[];
  final List<_RequeryHandle> requeryHandles = <_RequeryHandle>[];
  bool manualScans = false;
  bool manualRequeries = false;
  (String, String) customLanKnown = ('192.168.1.20,192.168.1.21', 'q3@192.168.1.20:27960');

  @override
  (String, String) get lanKnown => customLanKnown;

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
    bool Function()? cancelled,
  }) async {
    if (!manualScans) {
      return super.scan(
        d,
        status: status,
        progress: progress,
        off: off,
        listed: listed,
        found: found,
        sources: sources,
        dropFakes: dropFakes,
        cancelled: cancelled,
      );
    }
    scans++;
    lastOff = off;
    lastSource = d.onlineSource;
    lastScanCancelled = cancelled;
    final h = _ScanHandle(
      game: d.name,
      cancelled: cancelled,
      status: status,
      progress: progress,
      listed: listed,
      found: found,
    );
    scanHandles.add(h);
    return h.done.future;
  }

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    bool Function()? cancelled,
  }) async {
    if (!manualRequeries) {
      return super.requery(d, eps, progress: progress, cancelled: cancelled);
    }
    requeries++;
    final h = _RequeryHandle(d.name, eps, cancelled);
    requeryHandles.add(h);
    return h.done.future;
  }
}

String? _allButtonLabel(WidgetTester t) => t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:all'))).label;

void main() {
  group('Internet scan switching and late follow-up isolation', () {
    test('switching game mid-scan prevents late streaming rows and late follow-ups from leaking into the new game', () async {
      final q3Row1 = rec('Q3 Alpha', '198.51.100.1', 27960, game: q3, ping: 20);
      final q3Row2 = rec('Q3 Bravo', '198.51.100.2', 27960, game: q3, ping: 25);
      final utRow1 = rec('UT Deck16', '203.0.113.10', 7777, game: _ut, ping: 30);

      final net = _RaceNet()..manualScans = true;
      final m = model(net: net);
      addTearDown(m.dispose);

      // Start Q3 scan and stream one row.
      m.chooseGame(q3);
      expect(net.scanHandles.length, 1);
      final q3Scan = net.scanHandles.last;
      expect(m.scanning, isTrue);
      q3Scan.listed?.call([q3Row1, q3Row2]);
      q3Scan.found?.call(q3Row1);
      await Future<void>.delayed(const Duration(milliseconds: 280));
      expect(m.view.map((r) => r.rec.name), contains('Q3 Alpha'));

      // Switch to UT mid-scan.
      m.chooseGame(_ut);
      expect(net.scanHandles.length, 2);
      final utScan = net.scanHandles.last;
      expect(utScan.game, _ut);
      expect(m.game, _ut);
      expect(m.view, isEmpty);

      // Complete UT scan cleanly.
      utScan.found?.call(utRow1);
      utScan.done.complete(InternetResult([utRow1]));
      await pumpEventQueue();
      expect(m.scanning, isFalse);
      expect(m.view.map((r) => r.rec.name), ['UT Deck16']);

      // Late streaming rows, completion, and InternetResult.later follow-ups arrive from the abandoned Q3 scan.
      q3Scan.found?.call(q3Row2);
      q3Scan.status?.call('Late Q3 status');
      q3Scan.progress?.call(2, 2);
      q3Scan.done.complete(InternetResult([q3Row1, q3Row2], later: q3Scan.later.future));
      await Future<void>.delayed(const Duration(milliseconds: 280));
      q3Scan.later.complete([q3Row1.copyWith(listed: 12), q3Row2.copyWith(listed: 8)]);
      await pumpEventQueue();

      // Current UT view and scanning state are completely unaffected.
      expect(m.game, _ut);
      expect(m.scanning, isFalse);
      expect(m.view.map((r) => r.rec.name), ['UT Deck16']);
      expect(m.view.any((r) => r.rec.game == q3), isFalse);
    });

    test('switching tab mid-Internet scan never leaks late rows into Lists or LAN', () async {
      final q3Row1 = rec('Q3 Stream 1', '198.51.100.11', 27960, game: q3, ping: 15);
      final q3Row2 = rec('Q3 Stream 2', '198.51.100.12', 27960, game: q3, ping: 18);
      final favRow = rec('My Fav Server', '203.0.113.55', 27960, game: q3, ping: 22);
      final lanRow = rec('LAN Box', '192.168.1.44', 27960, game: q3, ping: 2);

      final net = _RaceNet(
        answers: {'203.0.113.55:27960': favRow, '192.168.1.44:27960': lanRow},
        lan: [lanRow],
      )..manualScans = true;
      final m = model(net: net);
      addTearDown(m.dispose);
      m.lists.add(m.lists.current, [ListEntry(game: q3, host: '203.0.113.55', port: 27960, title: 'My Fav Server')]);

      m.chooseGame(q3);
      final q3Scan = net.scanHandles.single;
      q3Scan.found?.call(q3Row1);

      // Switch to Lists tab while Q3 Internet scan is still active.
      m.setTab(ServersTab.lists);
      await pumpEventQueue();
      expect(m.tab, ServersTab.lists);
      expect(m.view.map((r) => r.rec.name), ['My Fav Server']);

      // Emit late Q3 streaming row and complete Q3 scan + follow-up while on Lists tab.
      q3Scan.found?.call(q3Row2);
      q3Scan.done.complete(InternetResult([q3Row1, q3Row2], later: q3Scan.later.future));
      await Future<void>.delayed(const Duration(milliseconds: 280));
      q3Scan.later.complete([q3Row1.copyWith(listed: 10)]);
      await pumpEventQueue();

      expect(m.tab, ServersTab.lists);
      expect(m.view.map((r) => r.rec.name), ['My Fav Server']);
      expect(m.scanning, isFalse);

      // Switch to LAN tab and confirm LAN shows only LAN rows.
      m.setTab(ServersTab.lan);
      await pumpEventQueue();
      expect(m.view.map((r) => r.rec.name), ['LAN Box']);
      expect(m.view.any((r) => r.rec.name.startsWith('Q3 Stream')), isFalse);
    });

    test('late InternetResult.later from an older scan is dropped after a newer scan completes', () async {
      var nowAt = DateTime(2026, 12, 16, 12, 0, 0);
      final rowOld = rec('Srv', '198.51.100.9', 27960, game: q3, ping: 30);
      final net = _RaceNet()..manualScans = true;
      final m = model(net: net, now: () => nowAt);
      addTearDown(m.dispose);

      // Scan 1 finishes with a pending follow-up.
      m.chooseGame(q3);
      final scan1 = net.scanHandles[0];
      scan1.done.complete(InternetResult([rowOld], later: scan1.later.future));
      await pumpEventQueue();
      expect(m.scanning, isFalse);
      expect(m.view.single.rec.listed, -1);

      // Scan 2 starts and completes at a later timestamp before scan1.later resolves.
      nowAt = DateTime(2026, 12, 16, 12, 1, 0);
      unawaited(m.refreshAll());
      final scan2 = net.scanHandles[1];
      scan2.done.complete(InternetResult([rowOld.copyWith(players: 9)]));
      await pumpEventQueue();
      expect(m.view.single.rec.players, 9);

      // Now scan1.later resolves with stale metadata; it must be ignored.
      scan1.later.complete([rowOld.copyWith(listed: 99, version: '1.1.1.0 (reHLDSWON)')]);
      await pumpEventQueue();
      expect(m.view.single.rec.listed, -1);
      expect(m.view.single.rec.version, '1.32c');
    });
  });

  group('Quick refresh and Refresh all concurrency and generation handoff', () {
    testWidgets('Quick refresh while Refresh all is running (and vice versa) never gets stuck and resets button to Refresh all', (t) async {
      final row1 = rec('Arena 1', '198.51.100.1', 27960, game: q3, ping: 20);
      final row2 = rec('Arena 2', '198.51.100.2', 27960, game: q3, ping: 25);
      final net = _RaceNet()
        ..manualScans = true
        ..manualRequeries = true;
      final m = model(net: net);
      await pumpApp(t, m);

      // Initial scan populates two rows.
      m.chooseGame(q3);
      await t.pump();
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');
      net.scanHandles.last.done.complete(InternetResult([row1, row2]));
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isFalse);
      expect(_allButtonLabel(t), 'Refresh all');
      expect(m.view.length, 2);

      // 1. Trigger Refresh all, then trigger Quick refresh while Refresh all is running.
      unawaited(m.refreshAll());
      await t.pump();
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');
      final reqBefore = net.requeries;
      unawaited(m.quickRefresh());
      await t.pump();
      expect(net.requeries, reqBefore, reason: 'quickRefresh must be ignored while refreshAll is running');
      expect(m.scanning, isTrue);

      // Finish Refresh all -> clean reset.
      net.scanHandles.last.done.complete(InternetResult([row1, row2]));
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isFalse);
      expect(_allButtonLabel(t), 'Refresh all');

      // 2. Trigger Quick refresh, then trigger Refresh all while Quick refresh is running.
      unawaited(m.quickRefresh());
      await t.pump();
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');
      final scansBefore = net.scans;
      unawaited(m.refreshAll());
      await t.pump();
      expect(net.scans, scansBefore, reason: 'refreshAll must be ignored while quickRefresh is running');
      expect(m.view.length, 2, reason: 'rows must not be purged while quickRefresh is active');

      // Complete Quick refresh -> clean reset.
      net.requeryHandles.last.done.complete([row1.copyWith(players: 11), row2.copyWith(players: 7)]);
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isFalse);
      expect(_allButtonLabel(t), 'Refresh all');
      expect(m.view.firstWhere((r) => r.rec.host == '198.51.100.1').rec.players, 11);

      // 3. Stop Refresh all mid-flight -> start Quick refresh -> old Refresh all finishes late.
      unawaited(m.refreshAll());
      await t.pump();
      final abandonedScan = net.scanHandles.last;
      abandonedScan.found?.call(row1);
      await t.pump(const Duration(milliseconds: 300));
      expect(m.view.length, 1);

      m.stopRefresh();
      await t.pump();
      expect(m.scanning, isFalse);
      expect(abandonedScan.cancelled?.call(), isTrue);

      unawaited(m.quickRefresh());
      await t.pump();
      final activeQuick = net.requeryHandles.last;
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');

      // Abandoned Refresh all completes late: must NOT clear scanning of activeQuick or overwrite rows.
      abandonedScan.done.complete(InternetResult([row1, row2]));
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isTrue, reason: 'stale scan completion must not flip active quickRefresh scanning flag');
      expect(_allButtonLabel(t), 'Stop refresh');

      // Complete activeQuick -> scanning resets cleanly.
      activeQuick.done.complete([row1.copyWith(players: 14)]);
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isFalse);
      expect(_allButtonLabel(t), 'Refresh all');
      expect(m.view.single.rec.players, 14);

      // 4. Reverse handoff: Stop Quick refresh mid-flight -> start Refresh all -> old Quick refresh finishes late.
      unawaited(m.quickRefresh());
      await t.pump();
      final abandonedQuick = net.requeryHandles.last;
      m.stopRefresh();
      await t.pump();
      expect(abandonedQuick.cancelled?.call(), isTrue);

      unawaited(m.refreshAll());
      await t.pump();
      final activeScan = net.scanHandles.last;
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');

      // Abandoned Quick refresh finishes late: must NOT clear scanning of activeScan.
      abandonedQuick.done.complete([row1.copyWith(players: 1)]);
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isTrue);
      expect(_allButtonLabel(t), 'Stop refresh');

      activeScan.done.complete(InternetResult([row1.copyWith(players: 5), row2.copyWith(players: 6)]));
      await t.pump(const Duration(milliseconds: 50));
      expect(m.scanning, isFalse);
      expect(_allButtonLabel(t), 'Refresh all');
      expect(m.view.length, 2);

      await t.pumpWidget(const SizedBox());
      await t.pump();
    });
  });

  group('dispose() during active Internet and LAN scans', () {
    test('dispose() during active Internet streaming scan and pending follow-up produces zero uncaught errors', () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final row1 = rec('Q3 A', '198.51.100.1', 27960, game: q3, ping: 15);
        final row2 = rec('Q3 B', '198.51.100.2', 27960, game: q3, ping: 20);
        final net = _RaceNet()..manualScans = true;
        final m = model(net: net);

        // Start streaming scan and queue rows so the 250ms stream flush timer is armed.
        m.chooseGame(q3);
        final scan1 = net.scanHandles.single;
        scan1.listed?.call([row1, row2]);
        scan1.found?.call(row1);

        // Dispose immediately while scan and stream timer are active.
        m.dispose();
        expect(scan1.cancelled?.call(), isTrue);

        // Fire late callbacks and complete scan + later after dispose.
        scan1.found?.call(row2);
        scan1.status?.call('after dispose');
        scan1.progress?.call(2, 2);
        scan1.done.complete(InternetResult([row1, row2], later: scan1.later.future));
        scan1.later.complete([row1.copyWith(listed: 5)]);

        // Wait past the 250ms stream flush timer interval to verify timer firing after dispose is silent.
        await Future<void>.delayed(const Duration(milliseconds: 300));

        // Also test dispose while a scan rejects with an error.
        final net2 = _RaceNet()..manualScans = true;
        final m2 = model(net: net2);
        m2.chooseGame(q3);
        final scan2 = net2.scanHandles.single;
        m2.dispose();
        scan2.done.completeError(StateError('socket closed'));
        await pumpEventQueue();
      }, (e, _) => errors.add(e));

      expect(errors, isEmpty);
    });

    test('dispose() during active LAN scan and LAN reping produces zero uncaught errors', () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final lan1 = rec('LAN One', '192.168.1.30', 27960, game: q3, ping: 2);
        final lan2 = rec('LAN Two', '192.168.1.31', 27960, game: q3, ping: 3);

        // 1. Dispose during net.lanSearch await.
        final net1 = _RaceNet(lan: [lan1, lan2])..lanHold = Completer<void>();
        final m1 = model(net: net1);
        m1.setTab(ServersTab.lan);
        await pumpEventQueue();
        expect(m1.lan.scanning, isTrue);
        m1.dispose();
        expect(net1.lastLanCancelled?.call(), isTrue);
        net1.emitLan(lan1);
        net1.lanHold!.complete();
        await pumpEventQueue();

        // 2. Dispose during post-search LAN reping (_askEntry awaiting net.probe).
        final net2 = _RaceNet(
          lan: [lan1],
          answers: {'192.168.1.30:27960': lan1},
        )..probeHold = Completer<void>();
        final m2 = model(net: net2);
        m2.setTab(ServersTab.lan);
        await pumpEventQueue();
        expect(m2.lan.scanning, isTrue);
        expect(net2.probed, contains('192.168.1.30:27960'));
        m2.dispose();
        net2.probeHold!.complete();
        await pumpEventQueue();
      }, (e, _) => errors.add(e));

      expect(errors, isEmpty);
    });

    testWidgets('unmounting app widget tree and disposing model during active Internet and LAN scans throws no setState-after-dispose', (t) async {
      final row1 = rec('Q3 W1', '198.51.100.71', 27960, game: q3, ping: 20);
      final lan1 = rec('LAN W1', '192.168.1.71', 27960, game: q3, ping: 2);
      final net = _RaceNet(lan: [lan1])
        ..manualScans = true
        ..lanHold = Completer<void>();
      final m = model(net: net);
      await pumpApp(t, m);

      // Start Internet scan and LAN scan, then unmount widget tree and dispose model mid-flight.
      m.chooseGame(q3);
      await t.pump();
      final scan = net.scanHandles.single;
      scan.found?.call(row1);
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(m.lan.scanning, isTrue);

      await t.pumpWidget(const SizedBox());
      m.dispose();
      // Complete abandoned futures and advance past the 250ms stream flush timer.
      scan.done.complete(InternetResult([row1], later: scan.later.future));
      scan.later.complete([row1.copyWith(listed: 3)]);
      net.emitLan(lan1);
      net.lanHold!.complete();
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
    });

    testWidgets('dispose() cancels active stream flush timer immediately without leaving pending timers', (t) async {
      final row1 = rec('Q3 Timer', '198.51.100.88', 27960, game: q3, ping: 12);
      final net = _RaceNet()..manualScans = true;
      final m = model(net: net);
      await pumpApp(t, m);

      m.chooseGame(q3);
      await t.pump();
      final scan = net.scanHandles.single;
      // Queue a row to arm the 250 ms stream flush timer.
      scan.found?.call(row1);

      // Unmount and dispose immediately without advancing the clock past 250 ms.
      // Flutter's widget test harness fails if any Timer remains pending.
      await t.pumpWidget(const SizedBox());
      m.dispose();
      expect(scan.cancelled?.call(), isTrue);
      expect(t.takeException(), isNull);
    });
  });

  group('LAN purge vs non-purge, knownHosts/knownServers preservation, and Stop refresh', () {
    test('LAN Refresh all (purge: true) vs auto-open (purge: false) preserves lan.knownHosts/lan.knownServers and cancels cleanly on Stop refresh', () async {
      final hostA = rec('LAN A', '192.168.1.20', 27960, game: q3, ping: 2);
      final hostB = rec('LAN B', '192.168.1.21', 27960, game: q3, ping: 4);
      final hostC = rec('LAN C', '192.168.1.22', 27960, game: q3, ping: 6);

      final settings = plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false)
        ..set('lan.knownHosts', '192.168.1.20,192.168.1.21')
        ..set('lan.knownServers', 'q3@192.168.1.20:27960,q3@192.168.1.21:27960');

      final net = _RaceNet(
        lan: [hostA, hostB],
        answers: {
          '192.168.1.20:27960': hostA,
          '192.168.1.21:27960': hostB,
          '192.168.1.22:27960': hostC,
        },
      )..customLanKnown = ('192.168.1.20,192.168.1.21', 'q3@192.168.1.20:27960,q3@192.168.1.21:27960');

      final m = model(net: net, settings: settings);
      addTearDown(m.dispose);

      // 1. Initial auto-open on LAN tab uses purge: false and preserves knownHosts/knownServers.
      m.setTab(ServersTab.lan);
      await pumpEventQueue();
      expect(m.lan.scanning, isFalse);
      expect(m.lan.rows.map((r) => r.rec.name).toSet(), {'LAN A', 'LAN B'});
      expect(settings.get('lan.knownHosts'), '192.168.1.20,192.168.1.21');
      expect(settings.get('lan.knownServers'), 'q3@192.168.1.20:27960,q3@192.168.1.21:27960');

      // 2. Subsequent auto-open (purge: false) keeps existing rows visible during search and retains a missed row that answers direct reping.
      net.lan = [hostA];
      net.lanHold = Completer<void>();
      final autoRun = m.searchLan(purge: false);
      expect(m.lan.scanning, isTrue);
      expect(m.lan.rows.length, 2, reason: 'purge: false must keep existing rows while scanning');
      expect(settings.get('lan.knownHosts'), '192.168.1.20,192.168.1.21');
      net.lanHold!.complete();
      net.lanHold = null;
      await autoRun;
      expect(m.lan.rows.map((r) => r.rec.name).toSet(), {'LAN A', 'LAN B'});

      // 3. Explicit Refresh all (purge: true) clears lan.rows immediately while preserving knownHosts/knownServers in settings.
      net.lan = [hostC];
      net.lanHold = Completer<void>();
      final purgeRun = m.refreshAll();
      expect(m.lan.scanning, isTrue);
      expect(m.lan.rows, isEmpty, reason: 'Refresh all (purge: true) clears LAN rows immediately');
      expect(settings.get('lan.knownHosts'), '192.168.1.20,192.168.1.21', reason: 'knownHosts must stay intact during purge');
      expect(settings.get('lan.knownServers'), 'q3@192.168.1.20:27960,q3@192.168.1.21:27960', reason: 'knownServers must stay intact during purge');

      // Stream one server, then Stop refresh mid-scan.
      net.emitLan(hostC);
      expect(m.lan.rows.map((r) => r.rec.name), ['LAN C']);
      m.stopRefresh();
      expect(m.lan.scanning, isFalse);
      expect(net.lastLanCancelled?.call(), isTrue);
      expect(m.lan.rows.map((r) => r.rec.name), ['LAN C']);
      expect(settings.get('lan.knownHosts'), '192.168.1.20,192.168.1.21');
      expect(settings.get('lan.knownServers'), 'q3@192.168.1.20:27960,q3@192.168.1.21:27960');

      // Late emit and completion of stopped LAN search do not modify rows or re-enter scanning.
      net.emitLan(hostA);
      net.lanHold!.complete();
      net.lanHold = null;
      await purgeRun;
      expect(m.lan.scanning, isFalse);
      expect(m.lan.rows.map((r) => r.rec.name), ['LAN C']);
    });
  });
}
