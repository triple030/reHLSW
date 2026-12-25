// 13 S97: under the list of 2003 Original stands the filter bar or the Rcon band, never both.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('2003 Original: the Rcon band takes the place of the filter bar; Change filters brings it back', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setRcon(true);
    await pumpApp(t, m, ui: ui, size: const Size(1300, 1000));
    await t.pump();
    final mapField = find.byKey(const ValueKey<String>('filter:map'));
    expect(mapField, findsNothing);
    expect(ui.rcon, isTrue);

    await t.tap(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Change filters'));
    await t.pump();
    await t.pump();
    expect(ui.rcon, isFalse);
    expect(ui.filters, isTrue);
    expect(mapField, findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
