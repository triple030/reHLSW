// 05 L0: servers stream in during a scan: rows with the master list, answers as they come, coalesced at
// most every 250 ms; pending "...", latency sort answered first and pending last; "Scanning: N of M servers"; the selected
// row stays in place; a 2 px progress line.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'model_test.dart' show q3;
import 'support.dart';

FakeNet streamNet(int n) => FakeNet(
  internet: {
    q3: [for (var i = 0; i < n; i++) rec('Server $i', '198.51.100.${i ~/ 200 + 1}', 27960 + i % 200, players: i % 5, ping: 20 + i)],
  },
)
  ..stream = true
  ..hold = Completer<void>();

void main() {
  testWidgets('rows show before the probe pass ends: pending "...", answers fill in, status and progress line (L0)', (t) async {
    final net = streamNet(20);
    final m = model(net: net);
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    // the source list is there, 10 answers came, the pass still runs
    expect(m.view.length, 20);
    expect(find.text('...'), findsWidgets);
    expect(find.text('Server 0'), findsOneWidget);
    expect(find.textContaining('Scanning: 10 of 20 servers'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('scan-progress')), findsOneWidget);
    // latency sort: answered first, pending last
    expect(m.view.first.rec.name, 'Server 0');
    expect(m.view.last.pending, isTrue);
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(m.view.length, 20);
    expect(m.view.every((r) => !r.pending), isTrue);
    expect(find.byKey(const ValueKey<String>('scan-progress')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('updates are coalesced: one view rebuild per 250 ms, not one per answer', (t) async {
    final net = streamNet(400);
    final m = model(net: net);
    await pumpApp(t, m);
    var builds = 0;
    m.addListener(() => builds++);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 260));
    await t.pump(const Duration(milliseconds: 260));
    expect(m.view.length, 400);
    expect(builds, lessThan(12));
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the selected row stays in place on the screen while rows stream in', (t) async {
    final net = streamNet(60);
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    final pick = m.view.firstWhere((r) => r.rec.name == 'Server 3');
    m.select(pick);
    await t.pump();
    final row = find.byKey(ValueKey<String>('row:${pick.key}'));
    final y0 = t.getTopLeft(row).dy;
    // the rest answers, with lower pings than Server 3: they sort above it
    net.answerRest(fast: true);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ServerList), findsOneWidget);
    expect(t.getTopLeft(row).dy, y0);
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('servers the master listed that never answer stay as no answer rows; Hide unresponsive hides them', (t) async {
    final net = streamNet(20)..silentLast = 6;
    final m = model(net: net);
    await pumpApp(t, m);
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.view.length, 20);
    net.hold!.complete();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    // nothing falls out of the list when the scan ends: 14 answered, 6 silent, none pending
    expect(m.view.length, 20);
    expect(m.view.where((r) => r.online).length, 14);
    expect(m.view.where((r) => !r.online && !r.pending).length, 6);
    expect(m.view.take(14).every((r) => r.online), isTrue, reason: 'answered rows first');
    m.setFilters(dead: true);
    await t.pump();
    expect(m.view.length, 14);
    await t.pumpWidget(const SizedBox());
  });

  test('scanStatus keeps L23 when nothing streams', () {
    final g = GameList(q3)
      ..status = 'Asking 12 servers'
      ..asked = 12
      ..answered = 3;
    expect(g.statusLine, 'Asking 12 servers   3 of 12 servers answered');
    g.listed = 1800;
    g.answered = 420;
    expect(g.statusLine, 'Scanning: 420 of 1,800 servers');
  });
}
