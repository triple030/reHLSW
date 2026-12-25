// 08 G23b: the program opens the old Options window as tall as its stack (the same sum as the layout).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/game_options.dart';

import 'game_options_old_test.dart' show key, open;

void main() {
  for (final look in const <String>['2003']) {
    testWidgets('$look Original: the program sizes the window by the same sum as the stack (G23b)', (t) async {
      for (final title in const <String>['Quake 3 Arena', 'Half-Life (WON)', 'Counter-Strike (WON 1.1.1.0)', 'Arma 3']) {
        final lib = await open(t, look, title);
        final e = lib.lib.entries.firstWhere((x) => x.title == title);
        expect(t.getRect(key('game-options')).height, oldOptionsHeight(look, lib, e), reason: title);
        await t.pumpWidget(const SizedBox());
      }
    });

  }
}
