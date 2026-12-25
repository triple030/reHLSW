// Server info (06 S8): the players table and the selectable text around it each have their own right click menu.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ux/ux_inventory.dart';
import 'ux/ux_world.dart';

void main() {
  for (final look in const <String>['reHLSW', 'Retro Dark', 'Windows XP Blue']) {
    testWidgets('06 S8 Server info, $look: a right click on a players row opens the row menu only', (t) async {
      final fx = <String>[], log = <String>[];
      uxSeams(t, fx, log);
      addTearDown(t.view.reset);
      final w = await uxOpen(t, look, uxScenes.firstWhere((s) => s.window == 'server-info'), fx, log);
      final table = uxInventory(t).all.where((e) => e.name == 'table:info-players/pointer' && e.point != null).first;
      final g = await t.startGesture(table.point!, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await g.up();
      await g.removePointer();
      await uxSettle(t);
      final menus = uxInventory(t).menus;
      expect(<List<String?>>[for (final m in menus) <String?>[for (final e in m.entries) e.label]], <List<String?>>[
        <String?>['Copy name', 'Copy row'],
      ]);
      await uxClose(t, w);
    });
  }

  testWidgets('06 S8 Server info: Esc after a click into the selectable text throws nothing', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);
    final w = await uxOpen(t, 'reHLSW', uxScenes.firstWhere((s) => s.window == 'server-info'), fx, log);
    final text = uxInventory(t).all.where((e) => e.name.startsWith('pointer:Server:') && e.point != null).last;
    await t.tapAt(text.point!);
    await uxSettle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await uxSettle(t);
    expect(t.takeException(), isNull);
    await uxClose(t, w);
  });
}
