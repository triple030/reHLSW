// 05 L15b (old app ServersTable row drag, FavReorder): Lists rows are dragged into the list's own order.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

ServersModel listed([plat.MemFs? fs]) {
  final m = model(fs: fs);
  m.setTab(ServersTab.lists);
  m.paste('198.51.100.1:27960 198.51.100.2:27960 198.51.100.3:27960 198.51.100.4:27960');
  return m;
}

List<String> order(ServersModel m) => [for (final e in m.lists.entries(m.lists.current)) e.host];

void main() {
  test('# sorts by the list order; moveEntry makes the order on screen the own order', () {
    final fs = plat.MemFs();
    final m = listed(fs);
    expect(m.sortColumn, '#');
    expect([for (final r in m.view) r.rec.host], ['198.51.100.1', '198.51.100.2', '198.51.100.3', '198.51.100.4']);
    m.sortBy('#');
    expect(m.view.first.rec.host, '198.51.100.4', reason: 'descending');
    // drop the first row on screen (.4) after .2: the screen order becomes the own order, # ascending
    m.moveEntry(m.view.first, 2);
    expect(order(m), ['198.51.100.3', '198.51.100.2', '198.51.100.4', '198.51.100.1']);
    expect(m.sortColumn, '#');
    expect(m.sortAsc, isTrue);
    expect(m.settings.get('srv.sort.1'), '#|1');
    // kept in favorites.json
    final again = ServersModel(catalog: m.catalog, net: FakeNet(), settings: m.settings, fs: fs, userDir: m.userDir);
    expect(order(again), ['198.51.100.3', '198.51.100.2', '198.51.100.4', '198.51.100.1']);
    again.dispose();
    m.dispose();
  });

  test('entries the filters hide stay at their places; other tabs do not move', () {
    final m = model();
    m.setTab(ServersTab.lists);
    m.paste('198.51.100.1:27960 203.0.113.1:27960 198.51.100.2:27960 203.0.113.2:27960 198.51.100.3:27960');
    m.setFilters(name: '198.51');
    expect(m.view.length, 3);
    m.moveEntry(m.view.last, 0);
    const moved = ['198.51.100.3', '203.0.113.1', '198.51.100.1', '203.0.113.2', '198.51.100.2'];
    expect(order(m), moved);
    m.setFilters(name: '');
    final row = m.view.last;
    m.setTab(ServersTab.internet);
    m.moveEntry(row, 0);
    expect(order(m), moved);
    m.dispose();
  });

  for (final skin in <String?>[null, '2003', '2005']) {
    testWidgets('dragging a Lists row (${skin ?? 'reHLSW'}): insert line, new order after the drop', (t) async {
      final m = listed();
      if (skin != null) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1400, 900));
      await t.pump();
      final first = key('row:198.51.100.1:27960');
      final rowH = t.getSize(first).height;
      final g = await t.startGesture(t.getCenter(first));
      await g.moveBy(Offset(0, rowH * 0.6));
      await t.pump();
      await g.moveBy(Offset(0, rowH * 2));
      await t.pump();
      expect(key('row-insert'), findsOneWidget);
      await g.up();
      await t.pump();
      expect(key('row-insert'), findsNothing);
      expect(order(m), ['198.51.100.2', '198.51.100.3', '198.51.100.1', '198.51.100.4']);
    });
  }

  testWidgets('a click without a move keeps the order', (t) async {
    final m = listed();
    await pumpApp(t, m, size: const Size(1400, 900));
    await t.pump();
    await t.tap(key('row:198.51.100.1:27960'));
    await t.pump();
    expect(order(m), ['198.51.100.1', '198.51.100.2', '198.51.100.3', '198.51.100.4']);
  });
}
