// 05 L25: a column title dragged onto another puts its column there, in every skin, as the old app; # and the lock stay
// first; a plain click still sorts; the order is kept over a restart and a hostile value reads as the default order.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show RehldsWonInfo, ServerRecord;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'skins_support.dart';
import 'support.dart';

Finder header(String id) => find.byKey(ValueKey<String>('header:$id')).first;

/// The left edges of the shown column titles, left to right.
List<String> shownOrder(WidgetTester t) {
  final ids = <(double, String)>[
    for (final c in serverColumns)
      if (find.byKey(ValueKey<String>('header:${c.id}')).evaluate().isNotEmpty) (t.getTopLeft(header(c.id)).dx, c.id),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return <String>[for (final (_, id) in ids) id];
}

Future<void> dragTitle(WidgetTester t, String from, Offset to) async {
  final g = await t.startGesture(t.getCenter(header(from)), kind: PointerDeviceKind.mouse);
  // in steps, as a hand moves
  final start = t.getCenter(header(from));
  for (var i = 1; i <= 8; i++) {
    await g.moveTo(Offset.lerp(start, to, i / 8)!);
    await t.pump();
  }
  await g.up();
  await t.pump();
}

void main() {
  test('the order reads back; unknown, doubled and fixed ids are dropped', () {
    final ui = UiSettings.memory();
    expect(ui.columnOrder, isEmpty);
    ui.settings.set('srv.order', 'Map,Map,#,lock,${'x' * 300},Game,\u0000,Players');
    expect(ui.columnOrder, <String>['Map', 'Game', 'Players']);
    expect(<String>[for (final c in columnsFor(ServersTab.internet, order: ui.columnOrder)) c.id].take(5), <String>['#', 'lock', 'Map', 'Game', 'Players']);
  });

  test('05 L25, L22d, L25b: every tab has the one column order, History with Last connected at the place of Version, Lists without the lock', () {
    const all = <String>['#', 'lock', 'Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Version', 'IP address'];
    for (final tab in ServersTab.values) {
      final want = <String>[
        for (final id in all)
          if (!(tab == ServersTab.lists && id == 'lock')) id,
      ];
      expect(<String>[for (final c in columnsFor(tab)) c.id], want, reason: '$tab');
      // a kept order that names only some columns: they come first, the others follow in the table's order
      expect(<String>[for (final c in columnsFor(tab, order: const <String>['Map', 'Game'])) c.id], <String>[
        for (final id in want)
          if (id == '#' || id == 'lock') id,
        'Map',
        'Game',
        for (final id in want)
          if (!const <String>['#', 'lock', 'Map', 'Game'].contains(id)) id,
      ], reason: '$tab, kept order');
      // a hidden column leaves the others where they are
      expect(<String>[for (final c in columnsFor(tab, hidden: const <String>{'Game', 'Latency'})) c.id], <String>[
        for (final id in want)
          if (id != 'Game' && id != 'Latency') id,
      ], reason: '$tab, hidden');
      final version = columnsFor(tab).firstWhere((c) => c.id == 'Version');
      expect(version.title, tab == ServersTab.history ? 'Last connected' : 'Version', reason: '$tab');
    }
  });

  for (final skin in allSkins) {
    testWidgets('$skin: Map dragged onto Game stands before it; a click still sorts; kept over a restart', (t) async {
      final settings = plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false);
      final (m, ui, _) = await pumpSkin(t, skin, settings: settings);
      final before = shownOrder(t);
      expect(before.indexOf('Game'), lessThan(before.indexOf('Map')));
      final sort = (m.sortColumn, m.sortAsc);
      await dragTitle(t, 'Map', t.getCenter(header('Game')));
      final after = shownOrder(t);
      expect(after.indexOf('Map'), after.indexOf('Game') - 1, reason: '$skin $after');
      expect(after.take(2), <String>['#', 'lock']);
      expect((m.sortColumn, m.sortAsc), sort, reason: 'a drag is no click');
      // the rows follow the titles: the map cell stands under its title
      final row = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
      final mapText = find.descendant(of: row, matching: find.text(m.view.first.rec.map));
      if (mapText.evaluate().isNotEmpty) {
        expect(t.getTopLeft(mapText.first).dx, lessThan(t.getTopLeft(header('Game')).dx), reason: skin);
      }
      await t.tap(header('Players'));
      await t.pump();
      expect(m.sortColumn, 'players');
      expect(UiSettings(settings).columnOrder.take(2), <String>['Servers', 'Map']);
      // a restart shows the same order
      await t.pumpWidget(const SizedBox());
      await pumpSkin(t, skin, settings: settings);
      expect(shownOrder(t), after);
      await settle(t);
    });

    testWidgets('$skin: # and the lock column never move; a drag to the far left goes after them', (t) async {
      await pumpSkin(t, skin);
      await dragTitle(t, 'IP address', t.getTopLeft(header('#')) + const Offset(2, 4));
      final o = shownOrder(t);
      expect(o.take(3), <String>['#', 'lock', 'IP address'], reason: skin);
      await settle(t);
    });
  }

  testWidgets('Classic skins expand Version column for reHLDSWON 1.1.1.0 (WON/Steam) and History Last connected while keeping short versions at 79 px', (t) async {
    final rwServer = rec('reHLDSWON Test', '198.51.100.55', 27015, game: 'Half-Life (WON)', version: '1.1.1.0').copyWith(
      rehldsWon: const RehldsWonInfo(
        engineVersion: '1.1.1.0',
        protocols: <int>[46, 48],
        clients: <String>['won', 'steam'],
        baseVersion: '1.1.1.0',
      ),
    );
    final shortServer = rec('Short Ver', '198.51.100.56', 27960, game: 'Quake 3 Arena', version: '1.32c');

    for (final skin in const <String>['2003 Original']) {
      final m = model(
        net: FakeNet(
          internet: <String, List<ServerRecord>>{
            'Half-Life (WON)': <ServerRecord>[rwServer],
            'Quake 3 Arena': <ServerRecord>[shortServer],
          },
        ),
      );
      m.history.record('Quake 3 Arena', '198.51.100.56', 27960, 0, 'Short Ver');
      m.setTab(ServersTab.internet);
      m.chooseGame('Half-Life (WON)');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));

      final ctl = ServerListController(m, UiSettings(m.settings));
      addTearDown(ctl.dispose);
      final colors = classicSkinThemes[skin]!;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: colors,
            child: SizedBox(width: 1100, height: 400, child: ServerList(controller: ctl)),
          ),
        ),
      );
      await t.pump();

      // reHLDSWON "1.1.1.0 (WON/Steam)" expands past 79 px cleanly without truncating.
      expect(ctl.width('Version'), greaterThan(79), reason: '$skin expands for reHLDSWON');

      // Short version keeps classic 79 px baseline.
      m.chooseGame('Quake 3 Arena');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(ctl.width('Version'), 79, reason: '$skin keeps 79 px for short version');

      // History Last connected expands past 79 px cleanly even in 2005/2007.
      m.setTab(ServersTab.history);
      await t.pump();
      expect(ctl.width('Version'), greaterThan(79), reason: '$skin expands for History Last connected');
    }
  });

  testWidgets('2003: the Players column grows for a waiting queue and keeps its old width without one', (t) async {
    var plain = 0.0;
    for (final queue in const <int>[0, 128]) {
      final m = model(
        net: FakeNet(
          internet: <String, List<ServerRecord>>{
            'Quake 3 Arena': <ServerRecord>[rec('Full', '198.51.100.57', 27960, players: 100, max: 100).copyWith(queue: queue)],
          },
        ),
      );
      m.chooseGame('Quake 3 Arena');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ctl = ServerListController(m, UiSettings(m.settings));
      addTearDown(ctl.dispose);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classicSkinThemes['2003 Original']!,
            child: SizedBox(width: 1100, height: 400, child: ServerList(controller: ctl)),
          ),
        ),
      );
      await t.pump();
      final shown = ctl.width('Players');
      if (queue == 0) {
        plain = shown;
        expect(shown, 75, reason: 'the width of the 2003 look');
      } else {
        expect(shown, greaterThan(plain));
      }
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a click on the strip under the list chooses no row hidden below it', (t) async {
    final m = model(net: q3Net());
    m.chooseGame('Quake 3 Arena');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ctl = ServerListController(m, UiSettings(m.settings));
    addTearDown(ctl.dispose);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 1000,
          height: 200,
          child: ServerList(controller: ctl, foot: const SizedBox(height: 40), footHeight: 40),
        ),
      ),
    );
    await t.pump();
    final list = t.getRect(find.byType(ServerList));
    await t.tapAt(Offset(list.left + 300, list.bottom - 20));
    await t.pump();
    expect(m.selected, isNull);
    await t.tapAt(Offset(list.left + 300, list.bottom - 60));
    await t.pump();
    expect(m.selected, isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('default visible column order places Country between Latency and Version and keeps it there after dragging another column', (t) async {
    t.view.physicalSize = const Size(1600, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    m.chooseGame('Quake 3 Arena');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    final ctl = ServerListController(m, ui);
    addTearDown(ctl.dispose);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(width: 1500, height: 300, child: ServerList(controller: ctl)),
      ),
    );
    await t.pump();

    const expectedBefore = <String>[
      '#',
      'lock',
      'Servers',
      'Game',
      'Mode',
      'Players',
      'Map',
      'Latency',
      'Country',
      'Version',
      'IP address',
    ];
    expect(shownOrder(t), expectedBefore);

    await dragTitle(t, 'Map', t.getCenter(header('Game')));
    expect(shownOrder(t), <String>[
      '#',
      'lock',
      'Servers',
      'Map',
      'Game',
      'Mode',
      'Players',
      'Latency',
      'Country',
      'Version',
      'IP address',
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('right-clicking blank header space opens the column menu', (t) async {
    t.view.physicalSize = const Size(1600, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    m.chooseGame('Quake 3 Arena');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setColumnWidths(const <String, double>{'Servers': 180, 'Game': 80, 'Mode': 50, 'Players': 80, 'Map': 80, 'Latency': 60, 'Country': 80, 'Version': 50, 'IP address': 100});
    final ctl = ServerListController(m, ui);
    addTearDown(ctl.dispose);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(width: 1600, height: 300, child: ServerList(controller: ctl)),
      ),
    );
    await t.pump();

    final hdr = t.getRect(find.byKey(const ValueKey<String>('header:servers')));
    final lastCol = t.getRect(header('IP address'));
    // Ensure there is blank header space well past the last column and filler cell.
    expect(hdr.right, greaterThan(lastCol.right + 150));
    final blankPoint = Offset(hdr.right - 20, hdr.center.dy);
    expect(ctl.columnAt(blankPoint.dx - hdr.left, ctl.currentColumns()), isNull);
    final g = await t.startGesture(blankPoint, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey<String>('column:Country')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('column:reset')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
