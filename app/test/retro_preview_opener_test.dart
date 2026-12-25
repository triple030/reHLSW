// 13 S100q, 06 S0b: in every theme of reHLSW Retro a folded Preview band leaves the same opener as a folded Filters band:
// one part, the same height and left edge, in the place of its band (under the list, over Rcon and Filters); no tab at
// the list foot. A click opens the band again.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/details_band.dart' show PreviewTab;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Interactive;

import 'servers_game_menu_test.dart' show q3Library;
import 'skins_support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));
final Finder _info = _key('info:opener');
final Finder _filters = _key('filters:opener');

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
      testWidgets('13 S100q, 06 S0b a folded Preview band leaves the Filters opener\'s part in its place; a click opens it', (t) async {
        final (_, ui, _) = await pumpSkin(t, theme, library: q3Library());
        ui
          ..setInfo(false)
          ..setRcon(false)
          ..setFilters(false);
        await _frames(t);
        expect(find.byType(PreviewTab), findsNothing, reason: 'no tab at the list foot');
        expect(_info, findsOneWidget);
        expect(_filters, findsOneWidget);
        final a = t.widget<BandOpener>(_info), b = t.widget<BandOpener>(_filters);
        expect(a.label, 'Preview');
        expect(b.label, 'Filters');
        final ra = t.getRect(_info), rb = t.getRect(_filters), list = t.getRect(find.byType(ServerList));
        expect(ra.height, rb.height, reason: 'one row high, as the Filters opener');
        expect(ra.left, rb.left, reason: 'the same left edge');
        expect(ra.width, rb.width, reason: 'the same row');
        Rect inner(Finder f) => t.getRect(find.descendant(of: f, matching: find.byType(Interactive)).first);
        expect(inner(_info).left, inner(_filters).left, reason: 'the buttons start at the same place');
        expect(inner(_info).height, inner(_filters).height, reason: 'the buttons are as high');
        expect(ra.top, greaterThanOrEqualTo(list.bottom - 0.5), reason: 'under the list');
        expect(rb.top, greaterThanOrEqualTo(ra.bottom - 0.5), reason: 'Filters the lowest');
        expect(t.widget<BandOpener>(_info).marked, isFalse);
        // the Rcon band goes between them, as the bands stack (06 S0)
        ui.setRcon(true);
        await _frames(t);
        final rcon = t.getRect(_key('rcon-band'));
        expect(rcon.top, greaterThanOrEqualTo(t.getRect(_info).bottom - 0.5));
        expect(t.getRect(_filters).top, greaterThanOrEqualTo(rcon.bottom - 0.5));
        ui.setRcon(false);
        await _frames(t);
        await t.tap(find.descendant(of: _info, matching: find.byType(Interactive)).first);
        await _frames(t);
        expect(ui.info, isTrue);
        expect(_key('details-band'), findsOneWidget);
        expect(_info, findsNothing, reason: 'the open band takes its place');
        expect(t.takeException(), isNull);
        await _end(t);
      });
    });
  }

  testWidgets('06 S0b reHLSW keeps the Preview tab at the list foot', (t) async {
    final (_, ui, _) = await pumpSkin(t, 'reHLSW', library: q3Library());
    ui.setInfo(false);
    await _frames(t);
    expect(find.byType(PreviewTab), findsOneWidget);
    expect(_info, findsNothing);
    await _end(t);
  });
}
