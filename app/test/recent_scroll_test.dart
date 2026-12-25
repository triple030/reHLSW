import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'support.dart';

void main() {
  testWidgets('clicking a Recent server switches to History, selects it, and scrolls it into view', (t) async {
    final m = model();
    for (var i = 0; i < 79; i++) {
      final n = i.toString().padLeft(2, '0');
      m.history.record('Quake 3 Arena', '198.51.100.${i + 1}', 27960, 0, 'Alpha $n');
    }
    m.history.record('Quake 3 Arena', '198.51.100.80', 27960, 0, 'ZZZ Recent Target');
    // History sorted by name (its own sort, 05 L15c): the newest entry is the last row
    m
      ..setTab(ServersTab.history)
      ..sortBy('servers')
      ..setTab(ServersTab.internet);
    final ui = UiSettings(m.settings)..setInfo(false);
    await pumpApp(t, m, ui: ui);
    expect(m.tab, ServersTab.internet);

    await t.tap(find.byKey(const ValueKey<String>('recent:0')));
    await t.pump();

    expect(m.tab, ServersTab.history);
    expect(ui.info, isTrue);
    expect(m.selected?.rec.name, 'ZZZ Recent Target');

    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    final idx = ctl.rows.indexOf(m.selected!);
    expect(idx, 79);
    expect(ctl.firstRow, greaterThan(0));
    expect(idx, inInclusiveRange(ctl.firstRow, ctl.firstRow + ctl.visibleRows - 1));

    final rowFinder = find.byKey(ValueKey<String>('row:${m.selected!.key}'));
    expect(rowFinder, findsOneWidget);
    final listRect = t.getRect(find.byType(ServerList));
    final rowRect = t.getRect(rowFinder);
    expect(rowRect.top, greaterThanOrEqualTo(listRect.top));
    expect(rowRect.bottom, lessThanOrEqualTo(listRect.bottom));

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('clicking a Recent server near the top scrolls up when History is scrolled down', (t) async {
    final m = model();
    for (var i = 0; i < 79; i++) {
      final n = i.toString().padLeft(2, '0');
      m.history.record('Quake 3 Arena', '198.51.100.${i + 2}', 27960, 0, 'Mid $n');
    }
    m.history.record('Quake 3 Arena', '198.51.100.1', 27960, 0, 'AAA Recent Top');
    m.sortBy('servers');
    m.setTab(ServersTab.history);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(t, m, ui: ui);

    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    ctl.scrollTo(ctl.maxFirst);
    await t.pump();
    expect(ctl.firstRow, greaterThan(0));
    expect(find.byKey(const ValueKey<String>('row:198.51.100.1:27960')), findsNothing);

    await t.tap(find.byKey(const ValueKey<String>('recent:0')));
    await t.pump();

    expect(m.selected?.rec.name, 'AAA Recent Top');
    expect(ctl.firstRow, 0);
    expect(find.byKey(const ValueKey<String>('row:198.51.100.1:27960')), findsOneWidget);

    await t.pumpWidget(const SizedBox());
  });
}
