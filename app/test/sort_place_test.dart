// 05 L25c: where the list stands after a click on a column title. A chosen row that was on screen keeps its place
// there; a chosen row that was out of sight comes into view; with no row chosen the list shows the start of the new
// order. 05 L25d: the place the list ends at is the place the tab keeps.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'journey_state_test.dart' show bigNet, key, wheel;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';

void main() {
  testWidgets('the pictures of every look load first', warmLooks);

  for (final skin in everySkin) {
    testWidgets('05 L25c ($skin): a sort click keeps a chosen row at its place on screen, brings one out of sight into view, and shows the start with none chosen', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, skin);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
      Future<void> sort(String title) async {
        await t.tap(key('header:$title'));
        await t.pump();
      }

      // a chosen row on screen, third from the top
      for (var i = 0; i < 4; i++) {
        await wheel(t, find.byType(ServerList), 100);
      }
      final chosen = m.view[ctl.firstRow + 2];
      await t.tap(key('row:${chosen.key}'), warnIfMissed: false);
      await t.pump();
      await sort('Players');
      expect(m.view.indexOf(m.selected!) - ctl.firstRow, 2, reason: 'the chosen row keeps its place on screen');
      expect(key('row:${chosen.key}'), findsOneWidget);
      expect(m.scroll[m.tab], ctl.firstRow, reason: '05 L25d: the place after the sort is the kept one');

      // the chosen row out of sight (the wheel moved the list to its start or its end, whichever is farther)
      final at = m.view.indexOf(m.selected!);
      for (var i = 0; i < 45; i++) {
        await wheel(t, find.byType(ServerList), at > 60 ? -100 : 100);
      }
      expect(key('row:${chosen.key}'), findsNothing, reason: 'the wheel moved it out of sight');
      await sort('Latency');
      expect(key('row:${chosen.key}'), findsOneWidget, reason: 'a sort shows the chosen row again');
      expect(m.scroll[m.tab], ctl.firstRow);

      // no row chosen, the list somewhere in the middle
      m.select(null);
      await t.pump();
      for (var i = 0; i < 6; i++) {
        await wheel(t, find.byType(ServerList), ctl.firstRow > 60 ? -100 : 100);
      }
      expect(ctl.firstRow, greaterThan(0));
      await sort('Map');
      expect(ctl.firstRow, 0, reason: 'no row chosen: the start of the new order');
      expect(key('row:${m.view.first.key}'), findsOneWidget);
      expect(m.scroll[m.tab], 0);
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  testWidgets('05 L0, L25c: rows that answer while the list stands in the middle do not count as a sort', (t) async {
    final p = Profile();
    final (m, ui) = p.start(net: bigNet());
    await pumpMain(t, m, ui);
    m.chooseGame(q3);
    await turn(t);
    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    for (var i = 0; i < 4; i++) {
      await wheel(t, find.byType(ServerList), 100);
    }
    final top = m.view[ctl.firstRow];
    expect(top.rec.map, 'q3dm6');
    // a filter takes every second row away: the top row stays the top row (the anchor rule), the list does not go to
    // its start
    m.setFilters(map: 'q3dm6');
    await t.pump();
    expect(m.view.length, 60);
    expect(m.view[ctl.firstRow].key, top.key);
    expect(ctl.firstRow, 6);
    expect(m.scroll[m.tab], 6, reason: '05 L25d: the place a filter leaves is the kept one');
    await closeApp(t);
  });
}
