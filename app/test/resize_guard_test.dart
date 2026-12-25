// Resize speed: while the window's size is dragged the server list keeps its layout and builds no
// row again (ResizeWatch); once the size stands still it lays out once for the new size. Counted, not timed.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/window/resize_watch.dart';

import 'skins_support.dart';

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: 20 drag steps build no row again; the settled size lays out once', (t) async {
      ResizeWatch.instance.start();
      addTearDown(ResizeWatch.instance.stop);
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 860), setUp: (ui) => ui.setFilters(true));
      await t.pump(const Duration(milliseconds: 200));
      final shownRows = m.view.length;
      ServerListController.rowBuilds = 0;
      // the width grows and the height stays: no new row comes into sight
      for (var i = 1; i <= 20; i++) {
        t.view.physicalSize = Size(1280 + 4.0 * i, 860);
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(ResizeWatch.instance.active.value, isTrue);
      final during = ServerListController.rowBuilds;
      expect(during, 0, reason: '$skin: rows built while dragging ($shownRows rows)');
      await t.pump(const Duration(milliseconds: 120));
      await t.pump();
      expect(ResizeWatch.instance.active.value, isFalse);
      expect(ServerListController.rowBuilds, greaterThan(0), reason: 'the settled size lays out again');
      // the list fills the new width once settled
      final header = t.getRect(find.byKey(const ValueKey<String>('header:servers')));
      expect(header.width, greaterThan(1000));
      await settle(t);
    });
  }
}
