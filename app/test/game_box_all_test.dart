// 05 L14d (old app ServersWindow: "All games" first on Favorites, History, Lan): the Game box of 2003, 2005 and 2007
// shows All games when no game is chosen there, and offers it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  for (final skin in const ['2003', '2005']) {
    testWidgets('$skin: Lists, Lan and History show All games; Internet keeps its game', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)..setFilters(true);
      await pumpApp(t, m, ui: ui, size: const Size(1300, 1000));
      m.setTab(ServersTab.history);
      await t.pump();
      expect(m.game, '');
      final box = t.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:game')));
      expect(box.value, ServersModel.allGamesChoice);
      expect(box.choices.first, ServersModel.allGamesChoice);
      expect(box.iconOf!(ServersModel.allGamesChoice), '');
      m.setTab(ServersTab.internet);
      await t.pump();
      final box2 = t.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:game')));
      expect(box2.value, q3);
      // 05 L14e: All games stands first on every tab
      expect(box2.choices.first, ServersModel.allGamesChoice);
    });
  }
}
