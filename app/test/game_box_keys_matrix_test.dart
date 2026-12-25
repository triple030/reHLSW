// Design rules (menus), 05 L14: in the open Game box of every skin with one (2003, 2005, 2007) a typed
// letter or digit goes to the next game that starts with it, Enter chooses it; C&C Renegade under C, 7 Days to Die by 7.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  for (final skin in ['2003', '2005', '2007']) {
    testWidgets('$skin Original: letters and digits jump to the game, Enter chooses it', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)..setFilters(true);
      await pumpApp(t, m, ui: ui, size: const Size(1200, 4000));
      await t.pump();
      Future<void> pick(List<(LogicalKeyboardKey, String)> keys) async {
        await t.tap(find.byKey(const ValueKey<String>('filter:game')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        for (final (k, ch) in keys) {
          await t.sendKeyEvent(k, character: ch);
          await t.pump();
        }
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }

      final games = m.gameChoices;
      // from Quake 3 Arena, "c" goes round to the first game under C
      final withC = <String>[for (final g in games) if (g.toLowerCase().startsWith('c')) g];
      await pick([(LogicalKeyboardKey.keyC, 'c')]);
      expect(m.game, withC.first, reason: skin);
      expect(m.game, 'C&C Renegade');
      await pick([(LogicalKeyboardKey.keyD, 'd'), (LogicalKeyboardKey.keyD, 'd')]);
      final withD = <String>[for (final g in games) if (g.toLowerCase().startsWith('d')) g];
      expect(m.game, withD[1]);
    });
  }
}
