// 06 S0: Server info (Server info...) opens from the row menu in every skin with the row's fields; its Connect,
// Auto-retry and Cvars act the same everywhere.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/window_views.dart';

import 'servers_menus_test.dart' show menuRows, shownMenus;
import 'skins_support.dart';
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: Server info... shows the row; Connect, Auto-retry and Cvars act', (t) async {
      final l = FakeLauncher();
      final (m, ui, _) = await pumpSkin(t, skin, launcher: l, size: const Size(1400, 1000));
      final row = m.view.first;
      MenuShots.on = true;
      final g = await t.startGesture(t.getCenter(key('row:${row.key}')), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await g.up();
      await t.pump();
      await t.pump();
      final labels = shownMenus().single.split(' | ').where((e) => e != '-' && !e.startsWith('~')).toList();
      await t.tapAt(t.getCenter(find.byWidget(menuRows()[labels.indexOf('Server info...')].widget)));
      await t.pump();
      await t.pump();
      MenuShots.on = false;
      expect(key('info-field:Map'), findsOneWidget, reason: skin);
      expect(key('info:connect'), findsOneWidget);

      final retry = WindowViews.instance.autoRetry?.call();
      await t.tap(key('info:auto-retry'));
      await t.pump();
      expect(WindowViews.instance.autoRetry?.call(), isNot(retry), reason: '$skin Auto-retry');

      final cvars = ui.infoCvars;
      await t.tap(key('info:cvars'));
      await t.pump();
      await t.pump();
      expect(ui.infoCvars, !cvars, reason: '$skin Cvars');

      final shown = find.byWidgetPredicate((_) => true).evaluate().length;
      await t.tap(key('info:connect'));
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
      expect(find.byWidgetPredicate((_) => true).evaluate().length != shown || l.started.isNotEmpty, isTrue, reason: '$skin Connect');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
    });
  }
}
