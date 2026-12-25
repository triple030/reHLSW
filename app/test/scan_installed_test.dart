// 05 L24 (old app ServersWindow "Scan only installed games", lan.installedOnly): on Lists, History and Lan the
// servers of games that are not installed go; the box sits above Hide unresponsive there.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'history_remove_test.dart' show joined;
import 'model_test.dart' show q3;
import 'support.dart';

void main() {
  test('history rows of games not installed go while the switch is on; Internet ignores it', () {
    final m = joined(plat.MemFs());
    m.history.record('Unreal Tournament', '198.51.100.40', 7777, 0, 'UT Night');
    m.installedGames = () => {q3};
    m.setTab(ServersTab.history);
    final all = m.view.length;
    m.setScanInstalledOnly(true);
    expect(m.settings.get('lan.installedOnly'), '1');
    expect(m.view.length, all - 1);
    expect(m.view.every((r) => r.rec.game == q3), isTrue);
    m.setScanInstalledOnly(false);
    expect(m.view.length, all);
  });

  testWidgets('2003: the check box shows on History, not on Internet', (t) async {
    final m = joined(plat.MemFs());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    final ui = UiSettings(m.settings)..setFilters(true);
    m.setTab(ServersTab.history);
    await pumpApp(t, m, ui: ui, size: const Size(1300, 1000));
    await t.pump();
    expect(find.text('Scan only installed games'), findsOneWidget);
    m.setTab(ServersTab.internet);
    await t.pump();
    expect(find.text('Scan only installed games'), findsNothing);
  });
}
