// 05 L0c: scrolling 30,000 rows builds only the rows that came into sight (a wheel step of 3 rows: 3 rows), and
// the list keeps one row layer per visible row, however far it scrolled. Counted, not timed.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart';
import 'support.dart';

List<ServerRecord> _made(int n) => [
  for (var i = 0; i < n; i++) rec('Server ${i + 1}', '10.${i ~/ 60000}.${(i ~/ 250) % 240}.${1 + i % 250}', 27960, ping: 10 + i % 250),
];

int _layers(WidgetTester t) {
  var n = 0;
  void walk(RenderObject r) {
    if (r is RenderRepaintBoundary) {
      n++;
    }
    r.visitChildren(walk);
  }

  walk(t.renderObject(find.byType(ServerList)));
  return n;
}

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: scrolling 30,000 rows builds the rows that came into sight; layers stay one per visible row', (t) async {
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 860), net: FakeNet(internet: {'Quake 3 Arena': _made(30000)}));
      while (m.scanning) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
      await t.pump(const Duration(milliseconds: 300));
      final ctl = ServerListController.last!;
      final visible = ctl.visibleRows;
      expect(m.view.length, 30000);
      final base = _layers(t);
      // a wheel step at a time (3 rows), 100 steps down
      var most = 0;
      for (var i = 1; i <= 100; i++) {
        ServerListController.rowBuilds = 0;
        ctl.scrollTo(i * 3);
        await t.pump();
        most = ServerListController.rowBuilds > most ? ServerListController.rowBuilds : most;
      }
      expect(most, lessThanOrEqualTo(3), reason: '$skin: rows built by a 3 row step ($visible visible)');
      // a thumb drag through the whole list: every row is new, still one layer per visible row
      for (var i = 0; i <= 40; i++) {
        ctl.scrollTo((29000 * i / 40).round());
        await t.pump();
        expect(_layers(t), lessThanOrEqualTo(base + 2), reason: '$skin: layers after a jump to ${ctl.firstRow}');
      }
      expect(base, lessThanOrEqualTo(visible + 40), reason: '$skin: $base layers for $visible visible rows');
      m.dispose();
      await settle(t);
    });
  }
}
