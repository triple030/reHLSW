// 13 S97: pixel-accurate 2003 skin chrome, tabs, classic server list, collapsible filters and button row.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('2003 skin renders classic Servers layout without sidebar, capacity bar or ping dots (13 S97)', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original')
      ..set('chat.nick', 'player');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setFilters(true);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1080, 596);
    await t.pump();

    // Classic Servers layout replaces modern sidebar, toolbar and nav-bar.
    expect(find.byKey(const ValueKey<String>('classic-servers')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('servers-sidebar')), findsNothing);
    expect(find.byKey(const ValueKey<String>('nav-bar')), findsNothing);
    expect(find.byKey(const ValueKey<String>('toolbar')), findsNothing);

    // Four 2003 folder tabs: Internet, Favorites, History, Lan.
    for (final tab in const <String>['Internet', 'Favorites', 'History', 'Lan']) {
      expect(find.byKey(ValueKey<String>('classic-tab:$tab')), findsOneWidget, reason: tab);
    }
    expect(find.byKey(const ValueKey<String>('classic-tab:My games')), findsNothing);

    // Classic button row: 6 left, 3 right.
    for (final label in const <String>[
      'Change filters',
      'Add a server',
      'Sources',
      'Rcon',
      'Games',
      'Settings',
      'Quick refresh',
      'Refresh all',
      'Connect',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    // Collapsible classic filter bar is visible with checkboxes and inline Players Min/Max and toggles cleanly.
    expect(find.byKey(const ValueKey<String>('classic-filters')), findsOneWidget);
    expect(find.text('Server not full'), findsOneWidget);
    expect(find.text('Has users playing'), findsNothing);
    expect(find.byKey(const ValueKey<String>('filter:players')), findsOneWidget);
    expect(find.text('Is not password protected'), findsOneWidget);
    expect(find.text('Hide unresponsive'), findsOneWidget);
    expect(find.text('Hide fake servers'), findsOneWidget);

    await t.tap(find.text('Change filters'));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('classic-filters')), findsNothing);

    // Classic server list has no CapacityBar and no StatusDot.
    expect(find.byType(CapacityBar), findsNothing);
    expect(find.byType(StatusDot), findsNothing);

    // Live switch back to reHLSW restores the modern sidebar and nav-bar.
    ui.setSkin('reHLSW');
    await t.pump();
    expect(find.byKey(const ValueKey<String>('classic-servers')), findsNothing);
    expect(find.byKey(const ValueKey<String>('servers-sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('nav-bar')), findsOneWidget);
  });
}
