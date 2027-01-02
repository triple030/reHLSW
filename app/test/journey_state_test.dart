// Journeys, charter 3: state and persistence. A user changes the Servers window by hand (the look's own
// controls), ends the program, starts it again: the window must look as he left it. The settings go through the real
// settings.json (see journey_support_a.dart), so a key that is set but never written, or written and not read, shows here.

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

/// 120 Quake 3 servers: more than one page of the list.
FakeNet bigNet() {
  final rows = [
    for (var i = 0; i < 120; i++) rec('Server ${i.toString().padLeft(3, '0')}', '198.51.100.${i + 1}', 27960, players: i % 13, ping: 15 + i, map: i.isEven ? 'q3dm6' : 'q3dm17'),
  ];
  return FakeNet(internet: {q3: rows}, answers: {for (final r in rows) '${r.host}:${r.port}': r});
}

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<void> wheel(WidgetTester t, Finder on, double dy) async {
  final p = TestPointer(77, PointerDeviceKind.mouse);
  await t.sendEventToBinding(p.hover(t.getCenter(on)));
  await t.sendEventToBinding(p.scroll(Offset(0, dy)));
  await t.pump();
}

void main() {
  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  // what the journey below saw after its restart, per look: (the chosen row on screen, the same top row)
  final shownAfter = <String, (bool, bool)>{};

  for (final skin in everySkin) {
    testWidgets('05 L27, L24, L25, L15 ($skin): sort, column width, selection, name filter and tab set by hand are back after a clean end and a new start', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, skin);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      expect(m.view.length, 120, reason: 'the list of the game');

      // down the list by the wheel (one notch is three rows), then a row chosen by a click
      for (var i = 0; i < 4; i++) {
        await wheel(t, find.byType(ServerList), 100);
      }
      ServerListController ctl() => t.widget<ServerList>(find.byType(ServerList)).controller;
      expect(ctl().firstRow, 12, reason: 'the wheel moved the list');
      final chosen = m.view[ctl().firstRow + 2];
      await t.tap(key('row:${chosen.key}'), warnIfMissed: false);
      await t.pump();
      expect(m.selected?.key, chosen.key);

      // sort by Players, descending: two clicks on the title; the chosen row stays on screen (05 L31)
      await t.tap(key('header:Players'));
      await t.pump();
      await t.tap(key('header:Players'));
      await t.pump();
      expect((m.sortColumn, m.sortAsc), ('players', false));
      expect(key('row:${chosen.key}'), findsOneWidget, reason: 'a sort keeps the chosen row in view');

      // the Map column 40 px wider
      final before = t.getSize(key('header:Map')).width;
      await t.dragFrom(t.getCenter(key('resize:Map')), const Offset(40, 0));
      await t.pump();
      final wide = t.getSize(key('header:Map')).width;
      expect(wide, before + 40);

      // a name filter typed into the look's own field
      await openFilters(t, skin, ui);
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.descendant(of: key('filter:name'), matching: find.byType(EditableText)), 'Server 0');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(m.view.length, 100, reason: 'Server 000 to Server 099');
      expect(key('row:${chosen.key}'), findsOneWidget, reason: 'a filter keeps the chosen row in view');
      final firstName = m.view[ctl().firstRow].rec.name;

      p.exit(m);
      await closeApp(t);

      // the next start: nothing asked again, the cache shows the list
      final net2 = bigNet();
      final (m2, ui2) = p.start(net: net2);
      expect(lookOf(ui2), skin);
      await pumpMain(t, m2, ui2);
      await turn(t);
      expect(m2.tab, ServersTab.internet);
      expect(m2.game, q3);
      expect(net2.scans, 0, reason: 'the cached list shows, the masters are not asked (05 L27)');
      expect((m2.sortColumn, m2.sortAsc), ('players', false), reason: 'sort');
      expect(t.getSize(key('header:Map')).width, wide, reason: 'the dragged column width');
      expect(m2.fName, 'Server 0');
      expect(m2.view.length, 100);
      expect(ui2.filters, isTrue, reason: 'the filters stay open');
      final shownFilter = t.widget<EditableText>(find.descendant(of: key('filter:name'), matching: find.byType(EditableText)));
      expect(shownFilter.controller.text, 'Server 0', reason: 'the filter field shows what filters the list');
      expect(m2.selected?.key, chosen.key, reason: 'the chosen server (srv.sel)');
      // where the list stands after the start: finding J-40 below
      shownAfter[skin] = (key('row:${chosen.key}').evaluate().isNotEmpty, m2.view[ctl().firstRow].rec.name == firstName);
      await closeApp(t);
    });
  }

  // J-40. The list position (srv.scroll) is written when the wheel, the keys, the scroll bar, a sort or a filter move
  // the list (a sort or filter follows the chosen row): the next start shows the list where it was left.
  test('J-40 05 L24, L25d (every look): after a new start the list stands where it stood, the chosen server on screen', () {
    expect(shownAfter.keys, everySkin, reason: 'run the whole file: the journeys above fill this');
    expect(shownAfter, {for (final s in everySkin) s: (true, true)});
  });

  test('J-40 05 L24, 13 S11 (model side): a list position told to the model is written with the next batch, not only at a clean end', () async {
    final p = Profile();
    final (m, _) = p.start(net: bigNet());
    m.chooseGame(q3);
    await p.idle();
    expect(p.onDisk()['srv.scroll.${ServersTab.internet.id}'], anyOf(isNull, '0'));
    // the list follows the chosen row through a new sort and tells the model where it stands now
    m.setScroll(37);
    expect(p.store.pending, isTrue, reason: 'nothing else changed: the place alone must reach the file');
    await p.idle();
    expect(p.onDisk()['srv.scroll.${ServersTab.internet.id}'], '37');
    // told again at every layout: no write without a move
    m.setScroll(37);
    expect(p.store.pending, isFalse);
    // no clean end: the next start still knows the place
    final (m2, _) = p.start(net: bigNet());
    expect(m2.scroll[ServersTab.internet], 37);
    m.dispose();
    m2.dispose();
  });

  // J-41. With no server chosen the list follows the row that stood on top through a sort: sorted by Players, most
  // first, the window shows the end of the list (the emptiest servers), not its start.
  for (final skin in journeyLooks) {
    testWidgets('J-41 05 L25c ($skin): a click on a column title with no server chosen shows the start of the new order', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, skin);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
      expect((m.selected, ctl.firstRow), (null, 0));
      await t.tap(key('header:Players'));
      await t.pump();
      await t.tap(key('header:Players'));
      await t.pump();
      expect((m.sortColumn, m.sortAsc), ('players', false));
      final most = m.view.first;
      expect(most.rec.players, 12);
      expect(ctl.firstRow, 0, reason: 'the list jumped to row ${ctl.firstRow + 1} of ${m.view.length}');
      expect(key('row:${most.key}'), findsOneWidget, reason: 'the fullest server is on screen after sorting by Players, most first');
      await closeApp(t);
    });
  }

  // every kept value through the real file

  /// What a user set, by name: how it is set (as its control does) and how it reads.
  final kept = <String, (void Function(ServersModel, UiSettings), Object? Function(ServersModel, UiSettings))>{
    'tab': ((m, ui) => m.setTab(ServersTab.history), (m, ui) => m.tab),
    'skin and theme': ((m, ui) => setLook(ui, 'Retro Bright'), (m, ui) => (ui.skin, ui.theme)),
    'size preset': ((m, ui) => ui.setPreset(plat.SizePreset.large), (m, ui) => ui.preset),
    'text step': ((m, ui) => ui.stepText(2), (m, ui) => ui.textStep),
    'toolbar icons': ((m, ui) => ui.setToolbarIcons(true), (m, ui) => ui.toolbarIcons),
    'sidebar hidden': ((m, ui) => ui.setSidebar(false), (m, ui) => ui.sidebar),
    'sidebar width': ((m, ui) => ui.setSidebarWidth(260), (m, ui) => ui.sidebarWidth),
    'filters closed': ((m, ui) => ui.setFilters(false), (m, ui) => ui.filters),
    'info band closed': ((m, ui) => ui.setInfo(false), (m, ui) => ui.info),
    'info band height': ((m, ui) => ui.setDetailsHeight(222), (m, ui) => ui.detailsHeight),
    'rcon band': ((m, ui) => ui.setRcon(true), (m, ui) => ui.rcon),
    'rcon band height': ((m, ui) => ui.setRconHeight(333), (m, ui) => ui.rconHeight),
    'players panel': ((m, ui) => ui.setPlayersPanel(false), (m, ui) => ui.playersPanel),
    'cvars panel': ((m, ui) => ui.setCvarsPanel(false), (m, ui) => ui.cvarsPanel),
    'hidden column': ((m, ui) => ui.setColumnShown('Mode', false), (m, ui) => ui.hiddenColumns.contains('Mode')),
    'IP column': ((m, ui) => ui.setColumnShown('IP address', false), (m, ui) => ui.ipColumn),
    'column order': ((m, ui) => ui.moveColumn('Map', 'Game'), (m, ui) => ui.columnOrder.join(',')),
    'column width': ((m, ui) => ui.setColumnWidths(<String, double>{'Map': 155}), (m, ui) => ui.columnWidths['Map']),
    'folded section': ((m, ui) => ui.toggleSection('Recent'), (m, ui) => ui.closedSections.join(',')),
    'smooth windows': ((m, ui) => ui.setSmoothWindows(true), (m, ui) => ui.smoothWindows),
    'Server info size': ((m, ui) => ui.setInfoSize(const Size(500, 620)), (m, ui) => ui.infoSize),
    'Server info cvars': ((m, ui) => ui.setInfoCvars(true), (m, ui) => ui.infoCvars),
    'main window place': ((m, ui) => ui.setWindowPlace('servers', const Offset(120, 80)), (m, ui) => ui.windowPlace('servers')),
    'main window size': ((m, ui) => ui.setWindowSize('servers', const Size(1300, 820)), (m, ui) => ui.windowSize('servers')),
    'Games window place': ((m, ui) => ui.setWindowPlace('games', const Offset(1500, 80)), (m, ui) => ui.windowPlace('games')),
    'sort': (
      (m, ui) => m
        ..sortBy('map')
        ..sortBy('map'),
      (m, ui) => (m.sortColumn, m.sortAsc),
    ),
    'filters': (
      (m, ui) => m.setFilters(name: 'abc', map: 'dm', latency: 150, notFull: true, minPlayers: 1, noPassword: true, dead: true, fake: false),
      (m, ui) => (m.fName, m.fMap, m.fLatency, m.fNotFull, m.fMinPlayers, m.fNoPassword, m.hideDead, m.hideFake),
    ),
    'pinned games': (
      (m, ui) => m
        ..togglePin('Quake 2')
        ..togglePin('Unreal Tournament'),
      (m, ui) => m.pinned.join(','),
    ),
    'recent games': ((m, ui) {}, (m, ui) => m.recentGames.join(',')),
    'picker installed only': ((m, ui) => m.setPickerInstalledOnly(true), (m, ui) => m.pickerInstalledOnly),
    'scan only installed': ((m, ui) => m.setScanInstalledOnly(true), (m, ui) => m.scanInstalledOnly),
    'named list in use': (
      (m, ui) => m
        ..newList('Party')
        ..useList('Party'),
      (m, ui) => (m.lists.current, m.lists.names.join(',')),
    ),
  };

  for (final clean in const <bool>[true, false]) {
    test('05 Data, 13 keys: every value the window keeps is back after ${clean ? 'a clean end' : 'a kill 1 s after the last change (13 S11)'}', () async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      // two games picked in the game picker: the recent part
      m.pickGame('Xonotic');
      m.pickGame(q3);
      await pumpEventQueue();
      final before = <String, Object?>{};
      for (final e in kept.entries) {
        e.value.$1(m, ui);
      }
      for (final e in kept.entries) {
        before[e.key] = e.value.$2(m, ui);
      }
      // each one really differs from a fresh profile, else the check proves nothing
      final (m0, ui0) = Profile().start(net: bigNet());
      for (final e in kept.entries) {
        expect(e.value.$2(m0, ui0), isNot(before[e.key]), reason: '${e.key} was not changed by its setter');
      }
      if (clean) {
        p.exit(m);
      } else {
        await p.idle();
      }
      expect(p.errors, isEmpty);
      final (m2, ui2) = p.start(net: bigNet());
      final lost = <String>[
        for (final e in kept.entries)
          if (e.value.$2(m2, ui2) != before[e.key]) '${e.key}: ${before[e.key]} became ${e.value.$2(m2, ui2)}',
      ];
      expect(lost, isEmpty, reason: lost.join('\n'));
    });
  }
}
