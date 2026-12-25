// 05 L15b: the row dropped is the row held down, even when the rows change during the drag.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

List<String> _order(ServersModel m) => [for (final e in m.lists.entries(m.lists.current)) e.host];

void main() {
  for (final skin in <String?>[null, '2003']) {
    testWidgets('05 L15b ${skin ?? 'reHLSW'}: a drag whose row the filters hide meanwhile moves nothing', (t) async {
      final m = model();
      m.setTab(ServersTab.lists);
      m.paste('198.51.100.1:27960 198.51.100.2:27960 198.51.100.3:27960 198.51.100.4:27960');
      if (skin != null) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1400, 900));
      await t.pump();
      final first = _key('row:198.51.100.1:27960');
      final rowH = t.getSize(first).height;
      final g = await t.startGesture(t.getCenter(first));
      await g.moveBy(Offset(0, rowH * 0.6));
      await t.pump();
      await g.moveBy(Offset(0, rowH * 2));
      await t.pump();
      expect(_key('row-insert'), findsOneWidget);
      // the rows change under the held row: only .3 stays shown
      m.setFilters(name: '100.3');
      await t.pump();
      await g.up();
      await t.pump();
      expect(_order(m), ['198.51.100.1', '198.51.100.2', '198.51.100.3', '198.51.100.4']);
      m.setFilters(name: '');
      await t.pump();
    });
  }
}
