import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label, SkinButton;
import 'package:rehlsw/ui/widgets/paint.dart' show RehlswIcon;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show shipped;
import 'budget_test.dart' show ff4, l1, q3Server;
import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

String? _refreshButtonLabel(WidgetTester t, String skin) {
  final f = find.descendant(
    of: skinButton(skin, 'Refresh all'),
    matching: find.byType(SkinButton),
    matchRoot: true,
  );
  if (f.evaluate().isEmpty) {
    final s = find.descendant(
      of: skinButton(skin, 'Stop refresh'),
      matching: find.byType(SkinButton),
      matchRoot: true,
    );
    if (s.evaluate().isEmpty) {
      return null;
    }
    return t.widget<SkinButton>(s.first).label;
  }
  return t.widget<SkinButton>(f.first).label;
}

String _serversHeaderText(WidgetTester t) {
  final header = find.byKey(const ValueKey<String>('header:Servers'));
  final labels = find.descendant(of: header, matching: find.byType(Label));
  expect(labels, findsWidgets);
  return t.widget<Label>(labels.first).text;
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

void main() {
  testWidgets('Internet Refresh all purges old rows, flips to Stop refresh, updates live header count, and resets on completion', (t) async {
    final oldRows = [for (var i = 0; i < 6; i++) rec('Old $i', '198.51.100.${i + 1}', 27960, ping: 30 + i)];
    final newRows = [for (var i = 0; i < 20; i++) rec('New $i', '203.0.113.${i + 1}', 27960, ping: 20 + i)];
    final net = FakeNet(internet: {q3: oldRows});
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.view.length, 6);
    expect(m.view.every((r) => r.rec.name.startsWith('Old ')), isTrue);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (6)');

    // Prepare a streaming fresh scan.
    net.internet[q3] = newRows;
    net
      ..stream = true
      ..hold = Completer<void>();
    final clearedBefore = net.cleared;

    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();

    // Immediately on click: old rows purged, master cache cleared, button is Stop refresh with stop icon, header shows (0).
    expect(net.cleared, clearedBefore + 1);
    expect(m.scanning, isTrue);
    expect(m.view, isEmpty);
    final stopBtn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:all')));
    expect(stopBtn.label, 'Stop refresh');
    expect(stopBtn.icon, RehlswIcon.stop);
    expect(_serversHeaderText(t), 'Servers (0)');

    // After first streaming flush: 10 answers arrived, header grows live to Servers (10).
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isTrue);
    expect(_serversHeaderText(t), 'Servers (10)');
    expect(m.view.any((r) => r.rec.name.startsWith('Old ')), isFalse);

    // Remaining answers arrive before scan ends: header grows live to Servers (20).
    net.answerRest();
    await t.pump(const Duration(milliseconds: 300));
    expect(_serversHeaderText(t), 'Servers (20)');

    // Complete scan: button flips back to Refresh all and header keeps the live Servers (20) count.
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isFalse);
    expect(m.view.length, 20);
    expect(m.view.every((r) => r.rec.name.startsWith('New ')), isTrue);
    final doneBtn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:all')));
    expect(doneBtn.label, 'Refresh all');
    expect(doneBtn.icon, RehlswIcon.refreshAll);
    expect(_serversHeaderText(t), 'Servers (20)');

    await _end(t);
  });

  testWidgets('Clicking Stop refresh cancels active scan, keeps received rows, and resets button and header', (t) async {
    final rows = [for (var i = 0; i < 20; i++) rec('Live $i', '203.0.113.${i + 1}', 27960, ping: 15 + i)];
    final net = FakeNet(internet: {q3: rows})
      ..stream = true
      ..hold = Completer<void>();
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));

    // Half have answered, half are still pending placeholders.
    expect(m.scanning, isTrue);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Stop refresh');
    expect(_serversHeaderText(t), 'Servers (10)');

    // Click Stop refresh.
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();

    expect(m.scanning, isFalse);
    expect(net.lastScanCancelled?.call(), isTrue);
    expect(m.view.length, 10);
    expect(m.view.every((r) => !r.pending && r.rec.name.startsWith('Live ')), isTrue);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (10)');

    // Late completion of the cancelled scan must not overwrite kept rows or re-enter scanning.
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isFalse);
    expect(m.view.length, 10);
    expect(_serversHeaderText(t), 'Servers (10)');

    await _end(t);
  });

  testWidgets('F5 starts Refresh all and stops it while scanning', (t) async {
    final rows = [for (var i = 0; i < 12; i++) rec('Key $i', '203.0.113.${i + 1}', 27960, ping: 20 + i)];
    final net = FakeNet(internet: {q3: rows})
      ..stream = true
      ..hold = Completer<void>();
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isTrue);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Stop refresh');

    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    await t.pump();
    expect(m.scanning, isFalse);
    expect(m.view.length, 6);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');

    net.hold!.complete();
    await _end(t);
  });

  testWidgets('Scan error reliably resets button to Refresh all and plain Servers header', (t) async {
    final net = FakeNet(internet: {q3: [rec('One', '198.51.100.1', 27960)]});
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isFalse);

    net.scanError = StateError('network down');
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump(const Duration(milliseconds: 100));
    expect(m.scanning, isFalse);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (0)');

    await _end(t);
  });

  testWidgets('LAN Refresh all purges old rows immediately, counts up live, and Stop refresh keeps received servers', (t) async {
    final oldRows = [
      rec('Old LAN 1', '192.168.1.10', 27960, ping: 2),
      rec('Old LAN 2', '192.168.1.11', 27960, ping: 3),
    ];
    final fresh1 = rec('Fresh LAN 1', '192.168.1.20', 27960, ping: 1);
    final fresh2 = rec('Fresh LAN 2', '192.168.1.21', 27960, ping: 2);
    final fresh3 = rec('Fresh LAN 3', '192.168.1.22', 27960, ping: 4);
    final net = FakeNet(
      lan: oldRows,
      answers: {
        '192.168.1.10:27960': oldRows[0],
        '192.168.1.11:27960': oldRows[1],
        '192.168.1.20:27960': fresh1,
        '192.168.1.21:27960': fresh2,
        '192.168.1.22:27960': fresh3,
      },
    );
    final m = model(net: net);
    await pumpApp(t, m);
    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m.scanning, isFalse);
    expect(m.view.length, 2);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (2)');

    // Start explicit Refresh all with a held LAN search.
    net.lan = [fresh1, fresh2, fresh3];
    net.lanHold = Completer<void>();

    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();

    // Immediately on click: old rows purged, button flips to Stop refresh, header starts at Servers (0).
    expect(m.scanning, isTrue);
    expect(m.lan.rows, isEmpty);
    expect(m.view, isEmpty);
    final stopBtn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:all')));
    expect(stopBtn.label, 'Stop refresh');
    expect(stopBtn.icon, RehlswIcon.stop);
    expect(_serversHeaderText(t), 'Servers (0)');

    // Stream LAN answers in live: header counts up 1 -> 2.
    net.emitLan(fresh1);
    await t.pump();
    expect(m.view.length, 1);
    expect(_serversHeaderText(t), 'Servers (1)');

    net.emitLan(fresh2);
    await t.pump();
    expect(m.view.length, 2);
    expect(_serversHeaderText(t), 'Servers (2)');

    // Click Stop refresh mid-scan: cancels cleanly, keeps the 2 received LAN rows, resets button and header.
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();
    expect(m.scanning, isFalse);
    expect(net.lastLanCancelled?.call(), isTrue);
    expect(m.view.map((r) => r.rec.name).toSet(), {'Fresh LAN 1', 'Fresh LAN 2'});
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (2)');

    // Late completion of cancelled search must not overwrite kept rows or re-enter scanning.
    net.lanHold!.complete();
    net.lanHold = null;
    await t.pump(const Duration(milliseconds: 50));
    expect(m.scanning, isFalse);
    expect(m.view.map((r) => r.rec.name).toSet(), {'Fresh LAN 1', 'Fresh LAN 2'});
    expect(_serversHeaderText(t), 'Servers (2)');

    // Full Refresh all to completion purges and streams all 3 fresh rows, then resets cleanly.
    net.lanHold = Completer<void>();
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();
    expect(m.scanning, isTrue);
    expect(m.view, isEmpty);
    expect(_serversHeaderText(t), 'Servers (0)');
    net.lanHold!.complete();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m.scanning, isFalse);
    expect(m.view.map((r) => r.rec.name).toSet(), {'Fresh LAN 1', 'Fresh LAN 2', 'Fresh LAN 3'});
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (3)');

    await _end(t);
  });

  testWidgets('Saved server lists (Favorites) never delete entries on Refresh all or Stop refresh', (t) async {
    final net = FakeNet(
      answers: {
        '198.51.100.1:27960': rec('Fav Alpha', '198.51.100.1', 27960, ping: 25),
        '198.51.100.2:27960': rec('Fav Bravo', '198.51.100.2', 27960, ping: 35),
        '198.51.100.3:27960': rec('Fav Charlie', '198.51.100.3', 27960, ping: 45),
      },
    );
    final m = model(net: net);
    m.lists.add(m.lists.current, <ListEntry>[
      ListEntry(game: q3, host: '198.51.100.1', port: 27960, title: 'Fav Alpha'),
      ListEntry(game: q3, host: '198.51.100.2', port: 27960, title: 'Fav Bravo'),
      ListEntry(game: q3, host: '198.51.100.3', port: 27960, title: 'Fav Charlie'),
    ]);
    await pumpApp(t, m);
    m.setTab(ServersTab.lists);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.lists.entries(m.lists.current).length, 3);
    expect(m.view.length, 3);
    expect(m.scanning, isFalse);

    // Hold probes so Refresh all stays active.
    net.probeHold = Completer<void>();
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();

    expect(m.scanning, isTrue);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Stop refresh');
    expect(m.lists.entries(m.lists.current).length, 3, reason: 'saved list entries must never be purged');
    expect(m.view.length, 3, reason: 'saved list rows must remain visible');
    expect(m.view.every((r) => r.pending), isTrue, reason: 'entries are marked pending while refreshing');
    expect(_serversHeaderText(t), 'Servers (0)');

    // Stop refresh cancels immediately, preserves all 3 entries, clears pending, flips button back.
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump();
    expect(m.scanning, isFalse);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (3)');
    expect(m.lists.entries(m.lists.current).length, 3);
    expect(m.view.length, 3);
    expect(m.view.every((r) => !r.pending), isTrue);

    // Let previous held probes finish and run a full Refresh all to completion.
    net.probeHold!.complete();
    net.probeHold = null;
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.byKey(const ValueKey<String>('button:all')));
    await t.pump(const Duration(milliseconds: 300));
    expect(m.scanning, isFalse);
    expect(_refreshButtonLabel(t, 'reHLSW'), 'Refresh all');
    expect(_serversHeaderText(t), 'Servers (3)');
    expect(m.lists.entries(m.lists.current).length, 3);
    expect(m.view.length, 3);
    expect(m.view.every((r) => !r.pending && r.online), isTrue);

    await _end(t);
  });

  for (final skin in const <String>['2003', 'Retro Bright', 'Retro Dark']) {
    testWidgets('$skin: Refresh all flips to Stop refresh during scan and resets on stop', (t) async {
      final rows = [for (var i = 0; i < 10; i++) rec('SkinSrv $i', '203.0.113.${i + 1}', 27960, ping: 20 + i)];
      final net = FakeNet(internet: {q3: rows})
        ..stream = true
        ..hold = Completer<void>();
      final (m, _, _) = await pumpSkin(t, skin, net: net);
      await t.pump(const Duration(milliseconds: 300));
      expect(m.scanning, isTrue);
      expect(_refreshButtonLabel(t, skin), 'Stop refresh');
      expect(_serversHeaderText(t), 'Servers (5)');

      await t.tap(skinButton(skin, 'Stop refresh'));
      await t.pump();
      expect(m.scanning, isFalse);
      expect(_refreshButtonLabel(t, skin), 'Refresh all');
      expect(m.view.length, 5);
      expect(_serversHeaderText(t), 'Servers (5)');

      net.hold!.complete();
      await _end(t);
    });
  }

  test('CoreNet Refresh all bypasses in-memory master cache within 60 seconds', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock);
    final wire = CountingNetwork(fake, clock);
    const master = Endpoint('198.51.100.1', 27950);
    const srvA = Endpoint('9.9.9.10', 27960);
    const srvB = Endpoint('9.9.9.11', 27960);
    fake.names['master.example.org'] = master.host;

    void setMaster(List<Endpoint> eps) {
      final out = <int>[...ff4, ...l1('getserversResponse')];
      for (final e in eps) {
        final b = e.host.split('.').map(int.parse).toList();
        out.addAll([0x5C, b[0], b[1], b[2], b[3], e.port >> 8, e.port & 0xFF]);
      }
      out.addAll([0x5C, 0x45, 0x4F, 0x54, 0, 0, 0]);
      fake.udpServer(master.host, master.port)
        ..silence()
        ..onPrefix([...ff4, ...l1('getservers')], [out]);
    }

    setMaster([srvA]);
    q3Server(fake, srvA, 'First Master Server');
    final customCatalog = Catalog.build(
      MapCatalogFiles(
        shipped,
        const {'games_user.yml': 'masters:\n  dpmaster:\n    - master.example.org:27950\n'},
      ),
    );
    final customEnv = QueryEnv(catalog: customCatalog, net: wire, clock: clock);
    final net = CoreNet(customEnv);
    final m = ServersModel(catalog: customCatalog, net: net, settings: plat.Settings(), fs: plat.MemFs(), userDir: '/user');
    addTearDown(m.dispose);

    await clock.run(() async {
      m.chooseGame(q3);
      await clock.delay(50);
      while (m.scanning) {
        await clock.delay(100);
      }
    });
    final firstMasterHits = wire.to(master).length;
    expect(firstMasterHits, greaterThan(0));
    expect(m.view.map((r) => r.rec.name), ['First Master Server']);

    // 10 seconds later (well within old 60s cache window), master returns a brand-new server.
    setMaster([srvB]);
    q3Server(fake, srvB, 'Fresh Master Server');
    await clock.run(() async {
      await clock.delay(10000);
      unawaited(m.refreshAll());
      expect(m.view, isEmpty, reason: 'old list purged immediately');
      await clock.delay(50);
      while (m.scanning) {
        await clock.delay(100);
      }
    });
    expect(wire.to(master).length, greaterThan(firstMasterHits), reason: 'master was queried again instead of reusing stale cache');
    expect(m.view.map((r) => r.rec.name), ['Fresh Master Server']);
  });
}
