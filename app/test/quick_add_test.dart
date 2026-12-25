// 05 L18, L18a (old app ServersQuickAdd): on the Lists tab the Map field of 2003, 2005 and 2007 takes addresses.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  test('Quick add is on by default on Lists only; off it the field filters maps again', () {
    final m = model();
    m.setFilters(map: 'q3dm17');
    expect(m.quickAdd, isFalse, reason: 'Internet');
    m.setTab(ServersTab.lists);
    expect(m.quickAdd, isTrue);
    // the map filter does not act behind Quick add
    expect(m.filter.map, '');
    m.setQuickAdd(false);
    expect(m.settings.get('srv.quickadd.fav'), '0');
    expect(m.quickAdd, isFalse);
    expect(m.filter.map, 'q3dm17');
    m.setQuickAdd(true);
    expect(m.quickAdd, isTrue);
    m.dispose();
  });

  test('Enter adds the addresses to the open list with the old notes', () async {
    final m = model();
    m.setTab(ServersTab.lists);
    expect(await m.quickAddSubmit('198.51.100.10:27960, 198.51.100.11:27961'), isTrue);
    expect(m.lists.entries(m.lists.current).length, 2);
    expect(m.note, 'Added to favorites');
    expect(await m.quickAddSubmit('198.51.100.10:27960'), isFalse);
    expect(m.note, 'These servers are already in the favorites.');
    expect(await m.quickAddSubmit('198.51.100.9:99999'), isFalse);
    expect(m.note, 'Please enter an address like 192.168.1.10:27015 (or a list of them)');
    expect(await m.quickAddSubmit('   '), isFalse);
    m.dispose();
  });

  test('a host without a port takes the first port that answers (L18)', () async {
    final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)});
    final m = model(net: net);
    m.setTab(ServersTab.lists);
    expect(await m.quickAddSubmit('198.51.100.50'), isTrue);
    expect(net.probed.take(4), ['198.51.100.50:27015', '198.51.100.50:25565', '198.51.100.50:19132', '198.51.100.50:27960']);
    final e = m.lists.entries(m.lists.current).single;
    expect(e.port, 27960);
    // nobody answers: 27015
    expect(await m.quickAddSubmit('198.51.100.51'), isTrue);
    expect(m.lists.entries(m.lists.current).last.port, 27015);
    m.dispose();
  });

  for (final skin in <String>['2003', '2005', '2007']) {
    testWidgets('$skin: the Map label menu and Enter in Quick add', (t) async {
      final m = model();
      m.settings
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      final ui = UiSettings(m.settings)..setFilters(true);
      await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
      m.setTab(ServersTab.internet);
      await t.pump();
      expect(key('filter:maplabel'), findsNothing, reason: 'Internet: plain Map label');
      m.setTab(ServersTab.lists);
      await t.pump();
      expect(key('filter:maplabel'), findsOneWidget);
      expect(key('filter:quickadd'), findsOneWidget);
      await t.enterText(find.descendant(of: key('filter:quickadd'), matching: find.byType(EditableText)), '198.51.100.10:27960');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      expect(m.lists.entries(m.lists.current).length, 1);
      expect(find.descendant(of: key('filter:quickadd'), matching: find.text('198.51.100.10:27960')), findsNothing, reason: 'cleared');
      expect(key('quickadd-note'), findsOneWidget);
      // the menu: Map switches back to the filter
      await t.tap(key('filter:maplabel'));
      await t.pumpAndSettle();
      expect(find.text('Quick add'), findsWidgets);
      await t.tap(key('maplabel:map'));
      await t.pumpAndSettle();
      expect(m.quickAdd, isFalse);
      expect(key('filter:quickadd'), findsNothing);
      expect(key('filter:map'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
    });
  }
}
