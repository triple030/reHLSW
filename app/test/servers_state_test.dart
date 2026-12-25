// 05 L27, data: what the Servers window keeps (tab, game and mod per tab, sort, filters, columns) comes back after a
// restart in every skin; hostile values in settings.json never break the window.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

void main() {
  for (final skin in everySkin) {
    testWidgets('$skin: a restart brings back tab, game, sort, filters and columns', (t) async {
      final settings = plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false);
      final fs = plat.MemFs();
      final m = model(net: q3Net(), settings: settings, fs: fs);
      useSkin(m, skin);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(settings);
      await pumpApp(t, m, ui: ui);
      m
        ..sortBy('players')
        ..sortBy('players')
        ..setFilters(name: 'Server', map: 'dm', latency: 100, notFull: true, hasPlayers: true, noPassword: true, dead: true, fake: true);
      ui
        ..setColumnShown('Mode', false)
        ..setColumnWidths(<String, double>{'Map': 150})
        ..moveColumn('Map', 'Game')
        ..setFilters(true);
      m.setTab(ServersTab.history);
      await t.pump();
      await t.pumpWidget(const SizedBox());

      final m2 = model(net: q3Net(), settings: settings, fs: fs);
      final ui2 = UiSettings(settings);
      expect(m2.tab, ServersTab.history, reason: skin);
      m2.setTab(ServersTab.internet);
      expect(m2.game, q3);
      expect((m2.sortColumn, m2.sortAsc), ('players', false));
      expect((m2.fName, m2.fMap, m2.fLatency, m2.fNotFull, m2.fHasPlayers, m2.fNoPassword, m2.hideDead, m2.hideFake), ('Server', 'dm', 100, true, true, true, true, true));
      expect(ui2.hiddenColumns, contains('Mode'));
      expect(ui2.columnWidths['Map'], 150);
      expect(ui2.columnOrder.take(3), <String>['Servers', 'Map', 'Game']);
      expect(ui2.filters, isTrue);
      expect(isRetro(skin) ? ui2.theme : ui2.skin, skin == 'reHLSW' ? ui2.skin : skin);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await pumpApp(t, m2, ui: ui2);
      expect(find.byKey(const ValueKey<String>('filter:name')), findsOneWidget);
      await settle(t);
    });

    testWidgets('$skin: hostile values in the settings give a working window', (t) async {
      final settings = plat.Settings()
        ..set('ui.density', 'compact')
        ..set('srv.tab', '99')
        ..set('srv.game.0', '\u0000../../etc')
        ..set('srv.sort', 'drop table|x|y')
        ..set('srv.cols', 'Map,Mode|-5,NaN,999999999')
        ..set('srv.hide', ',,Servers,Servers,${'x,' * 500}')
        ..set('srv.order', 'Map,,Map,\u0000,#,lock,${'y' * 999},${'Game,' * 400}')
        ..set('srv.f.latency', '-77')
        ..set('srv.f.name', 'x' * 5000)
        ..set('srv.scroll.0', '-9999999')
        ..set('srv.sel.0', 'no:such:row')
        ..set('srv.detailsH', '-1')
        ..set('srv.rconH', '1e309')
        ..set('ui.sidebar.width', 'NaN')
        ..set('win.servers.size', '10x10');
      final m = model(net: q3Net(), settings: settings);
      useSkin(m, skin);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(settings)
        ..setFilters(true)
        ..setRcon(true)
        ..setInfo(true);
      await pumpApp(t, m, ui: ui);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(m.tab, isIn(ServersTab.values));
      expect(m.fLatency, inInclusiveRange(0, 250));
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(m.view, isNotEmpty);
      for (final c in ui.columnWidths.values) {
        expect(c.isFinite && c >= 0, isTrue, reason: '$c');
      }
      // srv.order: empty, doubled, unknown and fixed ids dropped; the titles follow the cleaned order
      expect(ui.columnOrder, <String>['Map', 'Game']);
      final xs = <String, double>{
        for (final id in const <String>['#', 'Map', 'Game', 'Servers'])
          id: t.getTopLeft(find.byKey(ValueKey<String>('header:$id')).first).dx,
      };
      expect(xs['#']! < xs['Map']! && xs['Map']! < xs['Game']! && xs['Game']! < xs['Servers']!, isTrue, reason: '$skin $xs');
      await settle(t);
    });
  }
}
