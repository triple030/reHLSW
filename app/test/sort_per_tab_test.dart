// 05 L15d: every tab keeps its own sort.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'lists_test.dart' show listNet;
import 'skins_support.dart';
import 'support.dart';

void main() {
  drawn();
  test('05 L15d: Favorites start in their own order, a sort on one tab leaves the others', () {
    final m = model(net: listNet());
    m.setTab(ServersTab.lists);
    expect((m.sortColumn, m.sortAsc), ('#', true));
    m.setTab(ServersTab.internet);
    expect(m.sortColumn, 'latency');
    m.sortBy('players');
    m.setTab(ServersTab.lists);
    expect(m.sortColumn, '#', reason: 'Internet sorting does not reach Favorites');
    m.sortBy('servers');
    m.setTab(ServersTab.lan);
    expect(m.sortColumn, 'players', reason: 'Lan has the Internet sort until it gets its own');
    m.sortBy('map');
    m.setTab(ServersTab.internet);
    expect(m.sortColumn, 'players');
    m.setTab(ServersTab.lists);
    expect(m.sortColumn, 'servers');
    expect(m.settings.get('srv.sort.1'), 'servers|1');
  });

  test('05 L15d: the sorts are kept over a restart', () {
    final fs = plat.MemFs();
    final a = model(net: listNet(), fs: fs);
    a.setTab(ServersTab.lists);
    a.sortBy('game');
    a.setTab(ServersTab.lan);
    a.sortBy('map');
    a.setTab(ServersTab.internet);
    a.sortBy('players');
    final b = model(net: listNet(), fs: fs, settings: a.settings);
    b.setTab(ServersTab.lists);
    expect(b.sortColumn, 'game');
    b.setTab(ServersTab.lan);
    expect(b.sortColumn, 'map');
    b.setTab(ServersTab.internet);
    expect(b.sortColumn, 'players');
  });
}

void drawn() {
  for (final skin in everySkin) {
    testWidgets('05 L25e: the Lists tab with its # sort draws without an overflow ($skin)', (t) async {
      final (m, ui, _) = await pumpSkin(t, skin, size: const Size(1280, 900));
      await chooseTab(t, skin, ServersTab.lists);
      await t.pump();
      expect(m.sortColumn, '#');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
      for (final p in const ['compact', 'default', 'large']) {
        for (var step = -3; step <= 5; step++) {
          ui
            ..setPreset(plat.SizePreset.of(p))
            ..resetText()
            ..stepText(step);
          await t.pump();
          await t.pump(const Duration(milliseconds: 50));
          expect(t.takeException(), isNull, reason: '$skin $p text $step');
        }
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
