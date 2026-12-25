// 05 L14a: the game list of the filter's Game box shows each game's icon.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  for (final skin in const <String>['2003', '2005', '2007']) {
    testWidgets('$skin Original: every game of the open Game list has its icon (05 L14a)', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)..setFilters(true);
      await pumpApp(t, m, ui: ui, size: const Size(1200, 4000));
      await t.pump();

      final box = find.byKey(const ValueKey<String>('filter:game'));
      final before = t.widgetList<GameIcon>(find.byType(GameIcon)).length;
      await t.tap(box);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));

      // 05 L14e: All games first, without an icon
      final games = m.boxChoices.length;
      expect(games, greaterThan(1));
      final names = <String>{for (final g in m.boxChoices) m.boxIconOf(g)};
      expect(m.boxIconOf(m.boxChoices.first), isEmpty);
      final added = t.widgetList<GameIcon>(find.byType(GameIcon)).skip(before).toList();
      expect(added.length, games);
      expect(<String>{for (final i in added) i.name}, names);
    });
  }
}
