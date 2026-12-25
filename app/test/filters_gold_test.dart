// 05 L2a (old app SteamButton.Highlight): Change filters turns gold while the filters narrow, also with the bar closed.
// 05 L24e (old app Rebuild): Sources only on the Internet tab.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'support.dart';

ServersModel skinned(String? skin) {
  final m = model();
  if (skin != null) {
    m.settings
      ..set('ui.skin', skin)
      ..set('ui.theme', '$skin Original');
  }
  return m;
}

void main() {
  test('narrowing: name, map, version, mode, latency and the three boxes; game and Hide unresponsive do not count', () {
    final m = model();
    expect(m.filtersNarrowing, isFalse);
    m.setFilters(dead: true, fake: true);
    expect(m.filtersNarrowing, isFalse);
    m.setFilters(map: 'q3dm17');
    expect(m.filtersNarrowing, isTrue);
    m.setFilters(map: '', notFull: true);
    expect(m.filtersNarrowing, isTrue);
    m.resetFilters();
    expect(m.filtersNarrowing, isFalse);
    m.dispose();
  });

  testWidgets('2003: the Change filters label is gold while filters narrow, bar closed', (t) async {
    final m = skinned('2003');
    final ui = UiSettings(m.settings)..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
    await t.pump();
    Color label() => t.widget<Label>(find.widgetWithText(Label, 'Change filters')).color;
    final plain = label();
    m.setFilters(name: 'clan');
    await t.pump();
    expect(label(), isNot(plain));
    expect(label(), const Color(0xFFC4B550));
    m.setFilters(name: '');
    await t.pump();
    expect(label(), plain);
  });

  testWidgets('05 L2a 2003: on every tab Hide unresponsive on or off and Hide fake servers never make Change filters gold; the open bar pushes it', (t) async {
    const skin = '2003';
    final m = skinned(skin);
    final ui = UiSettings(m.settings)..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
    await t.pump();
    SkinButton button() => t.widget<SkinButton>(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Change filters'));
    for (final tab in ServersTab.values) {
      m.setTab(tab);
      for (final (dead, fake) in const <(bool, bool)>[(false, false), (false, true), (true, false), (true, true)]) {
        m.setFilters(dead: dead, fake: fake);
        ui.setFilters(false);
        await t.pump();
        expect(button().highlight, isFalse, reason: '$skin ${tab.name} dead=$dead fake=$fake');
        expect(button().on, isFalse);
        // the bar open: pushed in (old app SteamButton.Latched), still no narrowing
        ui.setFilters(true);
        await t.pump();
        expect(button().highlight, isFalse, reason: '$skin ${tab.name} bar open');
        expect(button().on, isTrue);
      }
      m.setFilters(mode: 'FFA');
      await t.pump();
      expect(button().highlight, isTrue, reason: '$skin ${tab.name}: a narrowing filter');
      m.setFilters(mode: '');
    }
    await t.pump(const Duration(seconds: 5));
  });

  for (final skin in <String?>[null, '2003']) {
    testWidgets('Sources only on Internet (${skin ?? 'reHLSW'})', (t) async {
      final m = skinned(skin);
      final ui = UiSettings(m.settings)..setFilters(true);
      await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
      await t.pump();
      bool shown() => find.widgetWithText(Label, 'Sources').evaluate().isNotEmpty;
      expect(shown(), isTrue, reason: 'Internet');
      for (final tab in <ServersTab>[ServersTab.lists, ServersTab.history, ServersTab.lan]) {
        m.setTab(tab);
        await t.pump();
        expect(shown(), isFalse, reason: tab.name);
      }
    });
  }

  // 05 L24d: with the bar closed the count line leaves Games and Settings whole
  testWidgets('2003, bar closed: every left button stays reachable beside the count line', (t) async {
    final m = skinned('2003');
    final ui = UiSettings(m.settings)..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1600, 900));
    await t.pump();
    for (final b in <String>['Change filters', 'Add a server', 'Sources', 'Rcon', 'Games', 'Settings']) {
      expect(find.widgetWithText(Label, b).hitTestable(), findsOneWidget, reason: b);
    }
  });
}
