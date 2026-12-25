// 05 L22d, L22c (old app ServersTable column 8, HistoryRows): History shows "Last connected" in place of Version,
// sorts by it, and a server that stops answering keeps its last answer, dim.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3;
import 'support.dart';

ServersModel joinedAt(FakeNet net) {
  final day = DateTime(2026, 11, 18, 18, 15);
  var at = day.subtract(const Duration(days: 6));
  final m = model(net: net, now: () => at);
  m.history.record(q3, '198.51.100.30', 27960, 0, 'Clan war server');
  at = day.subtract(const Duration(days: 1));
  m.history
    ..record(q3, '198.51.100.20', 27960, 0, 'UT99 Facing Worlds')
    ..record(q3, '198.51.100.20', 27960, 0, 'UT99 Facing Worlds');
  at = day;
  m.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Fest #1');
  return m;
}

void main() {
  test('History: Last connected text per row, sorted by the last join (L22d)', () {
    final m = joinedAt(FakeNet());
    m.setTab(ServersTab.history);
    final texts = {for (final r in m.view) r.title: m.lastConnectedOf(r)};
    expect(texts['Frag Fest #1'], 'Today 18:15');
    expect(texts['UT99 Facing Worlds'], 'Yesterday 18:15 (2x)');
    expect(texts['Clan war server'], '12.11. 18:15');
    // the column is the Version column: its sort orders by the last join
    m.sortBy('version');
    expect([for (final r in m.view) r.title], ['Clan war server', 'UT99 Facing Worlds', 'Frag Fest #1']);
    m.sortBy('version');
    expect([for (final r in m.view) r.title], ['Frag Fest #1', 'UT99 Facing Worlds', 'Clan war server']);
    // other tabs have no Last connected text
    final row = m.view.first;
    m.setTab(ServersTab.lists);
    expect(m.lastConnectedOf(row), '');
    m.dispose();
  });

  test('History: a row that stops answering keeps its last answer, dim (L22c)', () async {
    final net = FakeNet(answers: {'198.51.100.10:27960': rec('Frag Fest #1 [EU]', '198.51.100.10', 27960, players: 5, max: 16, map: 'q3dm17')});
    final m = joinedAt(net);
    m.setTab(ServersTab.history);
    await m.refreshEntries(all: true);
    var r = m.view.firstWhere((x) => x.rec.host == '198.51.100.10');
    expect(r.online, isTrue);
    expect(r.row.players, '5 / 16');
    // the server goes away
    net.answers.clear();
    await m.refreshEntries(all: true);
    r = m.view.firstWhere((x) => x.rec.host == '198.51.100.10');
    expect(r.online, isFalse);
    expect(r.row.name, 'Frag Fest #1 [EU]');
    expect(r.rec.map, 'q3dm17');
    expect(r.row.players, '5 / 16');
    // never answered: the history title and "?"
    final silent = m.view.firstWhere((x) => x.rec.host == '198.51.100.30');
    expect(silent.online, isFalse);
    expect(silent.row.name, 'Clan war server');
    expect(silent.row.players, '?');
    m.dispose();
  });

  test('History columns: Version is titled Last connected there, nowhere else', () {
    String title(ServersTab t) => tabColumns(t).firstWhere((c) => c.id == 'Version').title;
    expect(title(ServersTab.history), 'Last connected');
    expect(title(ServersTab.internet), 'Version');
    expect(title(ServersTab.lists), 'Version', reason: '05 L25b: the Lists tab shows the versions');
    expect(tabColumns(ServersTab.lists).where((c) => c.id == 'lock'), isEmpty);
    expect(columnMenuName(tabColumns(ServersTab.history).firstWhere((c) => c.id == 'Version')), 'Last connected');
  });

  for (final skin in <String?>[null, '2003', '2005', '2007']) {
    testWidgets('History list shows Last connected and its texts (${skin ?? 'reHLSW'})', (t) async {
      final m = joinedAt(FakeNet());
      if (skin != null) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      m.setTab(ServersTab.history);
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1400, 900));
      await t.pump();
      // 2005 and 2007 paint their titles: the column list names it
      if (skin == null || skin == '2003') {
        expect(find.text('Last connected'), findsWidgets);
      }
      expect(find.text('Yesterday 18:15 (2x)'), findsOneWidget);
      // 05 L22c: rows that got no answer: classic looks leave the latency empty, never "..." (old app)
      await t.runAsync(() => m.refreshEntries(all: true));
      await t.pump();
      expect(m.view.every((r) => !r.online), isTrue);
      if (skin != null) {
        expect(find.text('...'), findsNothing);
      }
    });
  }

  test('a fresh memory store: no history, no text', () {
    final m = model(fs: plat.MemFs());
    m.setTab(ServersTab.history);
    expect(m.view, isEmpty);
    m.dispose();
  });
}
