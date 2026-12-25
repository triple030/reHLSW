import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/bands.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('sorted text column headers stay left-aligned; numeric headers stay right-aligned', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m);

    Alignment headerAlign(String id) {
      final header = find.byKey(ValueKey<String>('header:$id'));
      final container = tester.widget<Container>(find.descendant(of: header, matching: find.byType(Container)).first);
      return container.alignment! as Alignment;
    }

    // Default sort is Latency: numeric column right-aligned, text columns left-aligned.
    expect(headerAlign('Latency'), Alignment.centerRight);
    expect(headerAlign('Players'), Alignment.centerRight);
    expect(headerAlign('Servers'), Alignment.centerLeft);

    // Clicking Servers sorts by Servers, its title ("Servers (N)") and sort chevron stay on the left.
    await tester.tap(find.byKey(const ValueKey<String>('header:Servers')));
    await tester.pump();
    expect(m.sortColumn, 'servers');
    expect(headerAlign('Servers'), Alignment.centerLeft);
    final headerRect = tester.getRect(find.byKey(const ValueKey<String>('header:Servers')));
    final chevronRect = tester.getRect(find.descendant(of: find.byKey(const ValueKey<String>('header:Servers')), matching: find.byType(SkinIcon)));
    expect(chevronRect.left - headerRect.left, lessThan(160));
    expect(headerAlign('Players'), Alignment.centerRight);

    // Clicking Game keeps Game left-aligned too.
    await tester.tap(find.byKey(const ValueKey<String>('header:Game')));
    await tester.pump();
    expect(m.sortColumn, 'game');
    expect(headerAlign('Game'), Alignment.centerLeft);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Preview values use the same list font size as the server list and scale with Size preset', (tester) async {
    for (final (preset, expectedPx) in [('compact', 11.0), ('default', 11.5), ('large', 12.5)]) {
      final m = model(net: q3Net());
      m.settings.set('ui.density', preset);
      m.chooseGame(q3);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      m.select(m.view[2]);
      final ui = UiSettings(m.settings)..setInfo(true);
      await pumpApp(tester, m, ui: ui);
      await tester.pump();

      final band = find.byType(DetailsBand);
      final valueText = tester.widget<Text>(find.descendant(of: band, matching: find.text('15 min, 30 frags')));
      final labelText = tester.widget<Text>(find.descendant(of: band, matching: find.text('Limits')));
      expect(valueText.style?.fontSize, closeTo(expectedPx, 0.01), reason: '$preset value');
      expect(labelText.style?.fontSize, closeTo(expectedPx, 0.01), reason: '$preset label');
      await tester.pumpWidget(const SizedBox());
    }
  });

  // 05 L34: the lane is kept only while rows overflow; the first frame must already know the row count, else the columns
  // keep the lane's room (Servers 10 px short) until something else redraws the list
  testWidgets('rows that fit leave no lane room in the columns from the first frames on', (tester) async {
    final m = model(net: q3Net())..setFilters(fake: true);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(m.view, isNotEmpty, reason: 'the rows are there before the first frame');
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setFilters(false);
    await pumpApp(tester, m, ui: ui, size: const Size(1700, 1000));
    await tester.pump();
    final ctl = tester.widget<ServerList>(find.byType(ServerList)).controller;
    expect(ctl.maxFirst, 0, reason: 'every row fits');
    final first = tester.getSize(find.byKey(const ValueKey<String>('header:Servers'))).width;
    ctl.notifyListeners();
    await tester.pump();
    expect(tester.getSize(find.byKey(const ValueKey<String>('header:Servers'))).width, first);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wider window grows text columns proportionally and respects dragged widths', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    await pumpApp(tester, m, ui: ui);
    tester.view.physicalSize = const Size(1200, 744);
    await tester.pump();

    final ctl = tester.widget<ServerList>(find.byType(ServerList)).controller;
    final narrow = {for (final id in ['Servers', 'Game', 'Map', 'Mode', 'IP address']) id: ctl.width(id)};

    // Resize wider to 1600 px: all flexible columns grow, not only Servers.
    tester.view.physicalSize = const Size(1600, 960);
    await tester.pump();
    for (final id in narrow.keys) {
      expect(ctl.width(id), greaterThan(narrow[id]!), reason: id);
    }

    // A user-dragged column keeps its explicit width.
    ctl.resize('Game', 135);
    ctl.endResize();
    await tester.pump();
    expect(ctl.width('Game'), 135);
    await tester.pumpWidget(const SizedBox());
  });

  test('bandColumns grows all un-dragged panels when wider than reference frame', () {
    final ref = bandColumns(990, players: true, cvars: true);
    expect((ref.info, ref.players, ref.cvars), (316, 300, 338));

    final wide = bandColumns(1390, players: true, cvars: true);
    expect(wide.info, greaterThan(316));
    expect(wide.players, greaterThan(300));
    expect(wide.cvars, greaterThan(338));
    expect(wide.info + wide.players + wide.cvars, closeTo(1390 - 36, 1));
  });

  // no wide gap right of the info column (graph capped at 360, column scaled to 420).
  test('bandColumns: the info column is never wider than its graph unless dragged; the rest goes to the panels', () {
    for (final w in <double>[990, 1320, 1700]) {
      final d = bandColumns(w, players: true, cvars: true, infoDesign: 420, playersDesign: 400, infoMax: 360);
      expect(d.info, lessThanOrEqualTo(360), reason: 'width $w');
      expect(d.info + d.players + d.cvars, closeTo(w - 36, 1), reason: 'width $w');
      final two = bandColumns(w, players: true, cvars: false, infoDesign: 420, infoMax: 360);
      expect(two.info, lessThanOrEqualTo(360), reason: 'two panels, width $w');
    }
    // a dragged info column keeps its width
    expect(bandColumns(1320, players: true, cvars: true, info: 500, infoMax: 360).info, 500);
  });

  test('UiSettings persists and validates main window size', () {
    final ui = UiSettings.memory();
    expect(ui.windowSize('servers'), isNull);
    ui.setWindowSize('servers', const Size(1520, 960));
    expect(ui.windowSize('servers'), const Size(1520, 960));
    ui.settings.set('win.servers.size', '50,50');
    expect(ui.windowSize('servers'), isNull);
  });

  test('gameOptionsWindowSize fits all active sections without scrolling', () {
    final lib = library(entries: ownerEntries());
    final q3Entry = lib.lib.entries.firstWhere((e) => e.title == 'Quake 3 Arena');
    final csMod = lib.lib.entries.firstWhere((e) => e.title == 'Counter-Strike (WON 1.1.1.0)');
    final hlBase = lib.lib.entries.firstWhere((e) => e.title == 'Half-Life (WON)');

    final sQ3 = gameOptionsWindowSize(lib, q3Entry);
    final sMod = gameOptionsWindowSize(lib, csMod);
    final sBase = gameOptionsWindowSize(lib, hlBase);

    expect(sQ3.width, 540);
    expect(sQ3.height, greaterThanOrEqualTo(720));
    expect(sMod.height, greaterThan(sQ3.height));
    expect(sBase.height, greaterThan(sMod.height));
  });

  test('toggle buttons are darker when pressed/on and lighter when off in both themes', () {
    for (final c in [RehlswColors.dark, RehlswColors.bright]) {
      expect(c.toggleOn.computeLuminance(), lessThan(c.toggleOff.computeLuminance()), reason: c.name);
    }
  });
}
