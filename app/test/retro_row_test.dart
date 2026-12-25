// 13 S100b: the first row of reHLSW Retro, every theme: the Game box at the start (its label in the column of IP/Port),
// then the label Server list and the Server list box in the rest of the row; Tab reaches the Game box first.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';

import 'skins_support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

/// The row part ([parts]) the keyboard is on, '' elsewhere.
String _focusedIn(List<String> parts) {
  var out = '';
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && parts.contains(k.value)) {
      out = k.value;
      return false;
    }
    return true;
  });
  return out;
}

void main() {
  for (final theme in retroThemes) {
    testWidgets('13 S100b $theme: Game box and label first, then Server list, the boxes line up with IP/Port', (t) async {
      await pumpSkin(t, theme);
      final game = t.getRect(_key('filter:game'));
      final list = t.getRect(_key('win-source'));
      final addr = t.getRect(_key('win-address'));
      // the Game box at the start of the boxes' room, the Server list box after it to the end of the row
      expect(game.left, addr.left, reason: '$theme: the Game box starts where IP/Port starts');
      expect(game.right, lessThan(list.left), reason: '$theme: the Game box left of the Server list box');
      expect(list.right, addr.right, reason: '$theme: the Server list box takes the rest of the row');
      expect(game.top, list.top, reason: theme);
      expect(list.width, greaterThan(game.width), reason: '$theme: the Server list box keeps the remaining width');
      // the labels where the look draws them: Game in the column of IP/Port, Server list between the boxes
      final ctx = t.element(find.byType(RetroServersView));
      final look = RetroScope.of(ctx)!;
      final p = look.places(ctx);
      final view = t.getRect(find.byType(RetroServersView));
      final row = RetroRow.of(p, view.width);
      Rect at(String label) => look.labelRect(ctx, label, p, row).shift(game.topLeft - Offset(p.comboX, p.comboY));
      final gameAt = at('Game:'), listAt = at('Server list:'), ipAt = at('IP/Port:');
      expect(gameAt.right, lessThanOrEqualTo(game.left), reason: theme);
      expect(gameAt.left, ipAt.left, reason: '$theme: Game: lines up with IP/Port:');
      expect(listAt.left, greaterThanOrEqualTo(game.right), reason: theme);
      expect(listAt.right, lessThanOrEqualTo(list.left), reason: theme);
      final gameLabel = t.getRect(find.text('Game:'));
      final listLabel = t.getRect(find.text('Server list:'));
      final ipLabel = t.getRect(find.text('IP/Port:'));
      expect(gameLabel.left, ipLabel.left, reason: 'Game: in the label column of IP/Port:');
      expect(gameLabel.right, lessThanOrEqualTo(game.left));
      expect(listLabel.left, greaterThanOrEqualTo(game.right));
      expect(listLabel.right, lessThanOrEqualTo(list.left));
      expect(t.takeException(), isNull);
      await settle(t);
    });

    testWidgets('13 S100b $theme: Tab reaches the Game box before the Server list box', (t) async {
      await pumpSkin(t, theme);
      const parts = <String>['filter:game', 'win-source', 'win-address'];
      final order = <String>[];
      for (var i = 0; i < 80 && order.length < parts.length; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final at = _focusedIn(parts);
        if (at.isNotEmpty && !order.contains(at)) {
          order.add(at);
        }
      }
      expect(order, parts, reason: theme);
      await settle(t);
    });
  }
}
