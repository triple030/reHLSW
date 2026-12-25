// 13 S100q: in every theme of reHLSW Retro a folded Filters band leaves its opener at the bottom of the list area,
// marked while the filters narrow the list (05 L2a); a click or Enter opens the band again.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Interactive;

import 'servers_game_menu_test.dart' show q3Library;
import 'skins_support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));
final Finder _opener = _key('filters:opener');
final Finder _band = _key('filter-band');

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

void main() {
  for (final theme in retroThemes) {
    group(theme, () {
      testWidgets('13 S100q a folded Filters band leaves its opener under the list; a click opens the band again', (t) async {
        final (_, ui, _) = await pumpSkin(t, theme, library: q3Library());
        expect(ui.filters, isTrue);
        expect(_band, findsOneWidget);
        expect(_opener, findsNothing, reason: 'no opener while the band is open');
        await t.tap(_key('filters:toggle'));
        await _frames(t);
        expect(ui.filters, isFalse);
        expect(_band, findsNothing);
        expect(_opener, findsOneWidget, reason: 'the folded band leaves its opener');
        final o = t.getRect(_opener), l = t.getRect(find.byType(ServerList));
        expect(o.top, greaterThanOrEqualTo(l.bottom - 0.5), reason: 'under the list');
        expect(o.height, greaterThan(10));
        expect(o.height, lessThan(40), reason: 'one row high');
        expect(t.widget<BandOpener>(_opener).marked, isFalse, reason: 'nothing narrows the list');
        await t.tap(find.descendant(of: _opener, matching: find.byType(Interactive)).first);
        await _frames(t);
        expect(ui.filters, isTrue);
        expect(_band, findsOneWidget);
        expect(_opener, findsNothing);
        expect(t.takeException(), isNull);
        await _end(t);
      });

      testWidgets('13 S100q, 05 L2a the opener is marked while the filters narrow the list', (t) async {
        final (m, ui, _) = await pumpSkin(t, theme, library: q3Library());
        ui.setFilters(false);
        await _frames(t);
        m.setFilters(name: 'zz');
        await _frames(t);
        expect(m.filtersNarrowing, isTrue);
        expect(t.widget<BandOpener>(_opener).marked, isTrue);
        m.setFilters(name: '');
        await _frames(t);
        expect(t.widget<BandOpener>(_opener).marked, isFalse);
        await _end(t);
      });

      testWidgets('13 S100q, S56a, 05 L2c Tab reaches the opener, Enter opens the band; Favorites has the opener too', (t) async {
        final (m, ui, _) = await pumpSkin(t, theme, library: q3Library());
        ui.setFilters(false);
        await _frames(t);
        var there = false;
        for (var i = 0; i < 250 && !there; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pump();
          FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
            there = e.widget.key == const ValueKey<String>('filters:opener');
            return !there;
          });
        }
        expect(there, isTrue, reason: 'Tab reaches the opener');
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(t);
        expect(ui.filters, isTrue);
        ui.setFilters(false);
        m.setTab(ServersTab.lists);
        await _frames(t);
        expect(_opener, findsOneWidget, reason: 'Favorites has the Filters band (05 L2c)');
        await _end(t);
      });
    });
  }
}
