// 05 L2d, L19b, L24f, L24g: the four tabs offer and do the same where the user expects the same, in every look.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart' show ListRow;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/menus.dart' show MenuShots;
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

const String _alpha = '198.51.100.11', _bravo = '198.51.100.12', _silent = '198.51.100.13';

/// Alpha and Bravo answer, the third never does.
FakeNet _net() => FakeNet(
  answers: {
    '$_alpha:27960': rec('Alpha Arena', _alpha, 27960),
    '$_bravo:27960': rec('Bravo Base', _bravo, 27960),
  },
);

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

/// The hint the list shows while it has no row.
String _hint(WidgetTester t) {
  final l = t.widget<ServerList>(find.byType(ServerList).first);
  return l.emptyOf?.call() ?? l.empty ?? '';
}

/// A right click on the empty part of the list, under its rows.
Future<void> _emptyMenu(WidgetTester t) async {
  final r = t.getRect(find.byType(ServerList).first);
  final g = await t.startGesture(Offset(r.center.dx, r.top + r.height * 0.6), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await _frames(t);
}

void main() {
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('05 L19b the menu below the History rows has Undo remove, as Favorites has; it puts the server back', (t) async {
        final (m, _, _) = await pumpSkin(t, skin, net: _net());
        for (final (h, n) in <(String, String)>[(_alpha, 'Alpha'), (_bravo, 'Bravo'), (_silent, 'Charlie')]) {
          m.history.record(q3, h, 27960, 0, n);
        }
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        expect(m.view.length, 3);
        MenuShots.on = true;
        addTearDown(() => MenuShots.on = false);
        await _emptyMenu(t);
        expect(MenuShots.text, contains('~Undo remove'), reason: 'off while nothing was removed');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _frames(t);
        m.removeFromHistory(<ListRow>[m.view.firstWhere((r) => r.rec.host == _bravo)]);
        await _frames(t);
        expect(m.history.all.length, 2);
        await _emptyMenu(t);
        expect(_key('empty-menu:undo'), findsOneWidget, reason: '$skin: Undo remove under the History rows');
        await t.tap(_key('empty-menu:undo'));
        await _frames(t);
        expect(m.history.all.length, 3, reason: '$skin: the removed server is back');
        expect(<String>[for (final h in m.history.all) h.host], contains(_bravo));
        await _end(t);
      });

      testWidgets('05 L24g Favorites and History whose entries the filters hide say so, as Internet and Lan do', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, net: _net());
        m.lists.add(m.lists.current, <ListEntry>[ListEntry(game: q3, host: _silent, port: 27960, title: 'Charlie')]);
        m.history.record(q3, _silent, 27960, 0, 'Charlie');
        m.setFilters(dead: true);
        for (final tab in <ServersTab>[ServersTab.lists, ServersTab.history]) {
          await chooseTab(t, skin, tab);
          await _frames(t);
          await t.runAsync(() => m.refreshEntries(all: true));
          await _frames(t);
          expect(m.tab, tab);
          // the one entry never answers: Hide unresponsive hides it
          expect(m.view, isEmpty, reason: '$skin $tab');
          expect(_hint(t), 'No servers match the filters.', reason: '$skin $tab: the list is not empty, the filters hide it');
          m.setFilters(dead: false);
          await _frames(t);
          expect(m.view, hasLength(1));
          m.setFilters(dead: true);
          await _frames(t);
        }
        // with no entry at all each tab keeps its own hint
        m.setFilters(dead: false);
        await chooseTab(t, skin, ServersTab.lists);
        await _frames(t);
        m.removeFromList(List<ListRow>.of(m.view));
        await _frames(t);
        expect(_hint(t), startsWith('This list is empty.'), reason: skin);
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        m.removeFromHistory(List<ListRow>.of(m.view));
        await _frames(t);
        expect(_hint(t), 'Servers you join show here.', reason: skin);
        expect(ui.filters, isNotNull);
        await _end(t);
      });

      testWidgets('05 L24f Scan only installed games shows and hides non-installed rows in every skin', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, net: _net());
        m.history
          ..record(q3, _alpha, 27960, 0, 'Alpha')
          ..record('Unreal Tournament', '198.51.100.40', 7777, 0, 'UT Night');
        m.installedGames = () => <String>{q3};
        m.setScanInstalledOnly(true);
        ui.setFilters(true);
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        final shown = find.text('Scan only installed games').evaluate().isNotEmpty ||
            find.byWidgetPredicate((w) => w.key == const ValueKey<String>('check:Scan only installed games')).evaluate().isNotEmpty;
        final hosts = <String>{for (final r in m.view) r.rec.host};
        expect(shown, isTrue, reason: '$skin shows Scan only installed games on History');
        expect(hosts, <String>{_alpha}, reason: '$skin: hides the non-installed UT server');
        await _end(t);
      });

      if (!isClassic(skin)) {
        testWidgets('05 L2d Reset on Favorites, History and Lan leaves Hide fake servers, the Internet filter, alone', (t) async {
          final (m, ui, _) = await pumpSkin(t, skin, net: _net());
          ui.setFilters(true);
          m.setFilters(dead: false, fake: true);
          for (final tab in <ServersTab>[ServersTab.lists, ServersTab.history, ServersTab.lan]) {
            await chooseTab(t, skin, tab);
            await _frames(t);
            final reset = _key('filter:reset');
            expect(reset, findsOneWidget, reason: '$skin $tab');
            expect(m.filtersAtReset, isTrue, reason: '$skin $tab: every filter the tab shows stands at Reset');
            m.setFilters(name: 'Alpha');
            await _frames(t);
            expect(m.filtersAtReset, isFalse);
            await t.tap(reset);
            await _frames(t);
            expect(m.fName, isEmpty, reason: '$skin $tab');
            expect(m.hideFake, isTrue, reason: '$skin $tab: the hidden Internet box is not changed');
          }
          await chooseTab(t, skin, ServersTab.internet);
          await _frames(t);
          expect(m.filtersAtReset, isFalse, reason: 'Internet shows Hide fake servers on');
          await t.tap(_key('filter:reset'));
          await _frames(t);
          expect(m.hideFake, isFalse);
          await _end(t);
        });
      }
    });
  }
}
