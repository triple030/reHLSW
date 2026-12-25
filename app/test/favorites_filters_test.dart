// 05 L2c, L9: Favorites has Change filters and the filters of the other tabs in every skin and theme; Hide
// unresponsive takes silent rows out of Favorites and History too.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

const String _alpha = '198.51.100.11', _bravo = '198.51.100.12', _silent = '198.51.100.13';

FakeNet _net() => FakeNet(
  answers: {
    '$_alpha:27960': rec('Alpha Arena', _alpha, 27960, map: 'q3dm17'),
    '$_bravo:27960': rec('Bravo Base', _bravo, 27960, map: 'q3dm6'),
  },
);

ListEntry _entry(String host, String title) => ListEntry(game: q3, host: host, port: 27960, title: title);

Set<String> _hosts(ServersModel m) => <String>{for (final r in m.view) r.rec.host};

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The open tab's entries asked once: the silent one is then offline.
Future<void> _asked(WidgetTester t, ServersModel m) async {
  await t.runAsync(() => m.refreshEntries(all: true));
  await _frames(t);
}

Future<void> _type(WidgetTester t, String key, String text) async {
  await t.enterText(find.descendant(of: _key(key), matching: find.byType(EditableText)), text);
  await _frames(t);
}

/// The box may stand below the edge of the filter band, which scrolls.
Future<void> _tapHideDead(WidgetTester t) async {
  final box = _key('check:Hide unresponsive');
  await t.ensureVisible(box);
  await t.pump();
  await t.tap(box);
  await _frames(t);
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

void main() {
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('05 L2c Favorites has Change filters; its filters narrow the rows', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, net: _net());
        m.lists.add(m.lists.current, <ListEntry>[_entry(_alpha, 'Alpha'), _entry(_bravo, 'Bravo'), _entry(_silent, 'Charlie')]);
        ui.setFilters(false);
        await chooseTab(t, skin, ServersTab.lists);
        await _frames(t);
        expect(m.tab, ServersTab.lists);
        await _asked(t, m);
        expect(_hosts(m), <String>{_alpha, _bravo, _silent});
        // Change filters is there and opens the filters (Retro: View > Filters)
        if (!isRetro(skin)) {
          expect(skinButton(skin, 'Change filters'), findsOneWidget, reason: 'Change filters on Favorites');
        }
        await openFilters(t, skin, ui);
        await _frames(t);
        expect(ui.filters, isTrue);
        expect(_key('filter:name'), findsOneWidget, reason: 'the filters show on Favorites');
        await _type(t, 'filter:name', 'Alpha');
        expect(_hosts(m), <String>{_alpha}, reason: 'the name filter applies to Favorites');
        await _type(t, 'filter:name', '');
        // reHLSW and Retro: the Map field filters the map (Quick add is the classic Map label's choice, 05 L18a)
        if (!isClassic(skin)) {
          await _type(t, 'filter:map', 'dm17');
          expect(_hosts(m), <String>{_alpha}, reason: 'the map filter applies to Favorites');
          await _type(t, 'filter:map', '');
        }
        expect(_hosts(m), <String>{_alpha, _bravo, _silent});
        // 05 L9: Hide unresponsive takes the silent entry out
        expect(m.hideDead, isFalse);
        await _tapHideDead(t);
        expect(m.hideDead, isTrue);
        expect(_hosts(m), <String>{_alpha, _bravo}, reason: 'the silent favorite goes');
        expect(t.takeException(), isNull);
        await _end(t);
      });

      testWidgets('05 L9 a silent History row goes with Hide unresponsive on', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, net: _net());
        m.history
          ..record(q3, _alpha, 27960, 0, 'Alpha')
          ..record(q3, _silent, 27960, 0, 'Charlie');
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        expect(m.tab, ServersTab.history);
        await _asked(t, m);
        expect(_hosts(m), <String>{_alpha, _silent});
        final silentRow = m.view.firstWhere((r) => r.rec.host == _silent);
        expect(silentRow.online, isFalse);
        await openFilters(t, skin, ui);
        await _frames(t);
        await _tapHideDead(t);
        expect(m.hideDead, isTrue);
        expect(_hosts(m), <String>{_alpha}, reason: 'the silent History row goes');
        expect(_key('row:${silentRow.key}'), findsNothing);
        await _tapHideDead(t);
        expect(_hosts(m), <String>{_alpha, _silent}, reason: 'off: it is back');
        expect(t.takeException(), isNull);
        await _end(t);
      });
    });
  }
}
