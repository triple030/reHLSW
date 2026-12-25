// 05 L34: in every skin a
// drag on the sideways bar's thumb and a click on its right end move the list sideways.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'skins_support.dart';

void main() {
  for (final skin in everySkin) {
    testWidgets('$skin: the sideways bar takes a drag and a click', (t) async {
      // narrow: the columns are wider than the list
      await pumpSkin(t, skin, size: const Size(700, 800));
      final bar = find.byKey(const ValueKey<String>('hscroll:servers'));
      expect(bar, findsOneWidget, reason: 'columns wider than the list');
      final list = t.widget<ServerList>(find.byType(ServerList).first);
      final r = t.getRect(bar);
      expect(list.controller.scrollX, 0);
      // the thumb starts at the left (after the arrow of the Windows looks): drag it right
      await t.dragFrom(Offset(r.left + 24, r.center.dy), const Offset(60, 0));
      await t.pump();
      final x1 = list.controller.scrollX;
      expect(x1, greaterThan(0), reason: 'a drag on the thumb moves it');
      // a click at the right end (the arrow or the track) moves it further
      await t.tapAt(Offset(r.right - 4, r.center.dy));
      await t.pump();
      expect(list.controller.scrollX, greaterThan(x1), reason: 'a click at the right end moves it');
      await settle(t);
    });
  }
}
