// 05 L34: every scroll bar lies in its own lane: the whole lane takes the mouse (a drag at the thumb's
// middle or 2 px from its edges moves the list, a click on the track pages), the content ends before the lane, and with
// nothing to scroll no lane is kept.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/scroll_lane.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

const String longName = 'A very long server name that goes on and on [EU] 128 tick surf easy tiers one to three';

FakeNet manyNet({int players = 0}) => FakeNet(
  internet: {
    q3: [for (var i = 0; i < 200; i++) rec(i == 0 ? longName : 'Server $i', '9.9.$i.1', 27960, players: i % 5, ping: 20 + i)],
  },
  answers: {'9.9.0.1:27960': rec(longName, '9.9.0.1', 27960, ping: 20)},
)..players = players;

Future<ServerListController> openList(WidgetTester t, {int players = 0, bool info = false}) async {
  final m = model(net: manyNet(players: players));
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  m.select(m.view.firstWhere((r) => r.rec.name == longName));
  final ui = UiSettings(m.settings)
    ..setInfo(info)
    ..setRcon(false)
    ..setFilters(false);
  await pumpApp(t, m, ui: ui);
  t.view.physicalSize = const Size(1200, 744);
  await t.pump();
  await t.pump();
  return t.widget<ServerList>(find.byType(ServerList)).controller;
}

void main() {
  test('the lane is at least 10 px at Compact and grows with the size preset', () {
    expect(scrollLane(metricsFor(preset: plat.SizePreset.compact, textPx: 0)), 10);
    expect(scrollLane(metricsFor(preset: plat.SizePreset.normal, textPx: 0)), 11);
    expect(scrollLane(metricsFor(preset: plat.SizePreset.large, textPx: 0)), 13);
    expect(scrollLane(metricsFor(preset: plat.SizePreset.compact, textPx: 5)), greaterThan(10));
  });

  testWidgets('server list: a drag at the thumb middle and 2 px from each edge of the lane and thumb moves the list', (t) async {
    final ctl = await openList(t);
    final bar = t.getRect(key('scroll:servers'));
    expect(bar.width, 10);
    final size = (bar.height * ctl.visibleRows / ctl.rows.length).clamp(24.0, bar.height);
    for (final p in <Offset>[
      Offset(bar.center.dx, bar.top + size / 2),
      Offset(bar.left + 2, bar.top + size / 2),
      Offset(bar.right - 2, bar.top + size / 2),
      Offset(bar.center.dx, bar.top + 2),
      Offset(bar.center.dx, bar.top + size - 2),
    ]) {
      ctl.scrollTo(0);
      await t.pump();
      await t.dragFrom(p, const Offset(0, 120));
      await t.pump();
      expect(ctl.firstRow, greaterThan(20), reason: '$p');
    }
  });

  testWidgets('server list: a click on the track below the thumb pages down, above it pages up', (t) async {
    final ctl = await openList(t);
    final bar = t.getRect(key('scroll:servers'));
    await t.tapAt(Offset(bar.left + 2, bar.bottom - 4));
    await t.pump();
    expect(ctl.firstRow, ctl.visibleRows);
    await t.tapAt(Offset(bar.left + 2, bar.top + 2));
    await t.pump();
    expect(ctl.firstRow, 0);
  });

  testWidgets('server list: rows end before the lane; a long name ends before the bar', (t) async {
    final ctl = await openList(t);
    ctl.resize('Servers', 2000);
    ctl.endResize();
    await t.pump();
    final bar = t.getRect(key('scroll:servers'));
    final name = find.byWidgetPredicate((w) => w is ServerName && w.raw == longName);
    expect(name, findsOneWidget);
    // the row area (and its clip) ends at the lane's left edge
    final clip = find.ancestor(of: name, matching: find.byType(ClipRect)).last;
    expect(t.getRect(clip).right, lessThanOrEqualTo(bar.left));
  });

  testWidgets('Large at 1200 px: columns wider than the list scroll sideways in a lane at the bottom; the IP column is reachable (05 L25)', (t) async {
    final m = model(net: manyNet());
    m.settings.set('ui.density', 'large');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setRcon(false)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    final list = t.getRect(find.byType(ServerList));
    final ip = key('header:IP address');
    expect(t.getRect(ip).right, greaterThan(list.right), reason: 'cut at first');
    final bar = t.getRect(key('hscroll:servers'));
    expect(bar.height, 13);
    // the lane is below the rows (no overlap) and the whole lane takes a drag
    expect(bar.top, greaterThanOrEqualTo(t.getRect(find.byType(ServerList)).top));
    await t.dragFrom(Offset(bar.left + 4, bar.top + 2), const Offset(1200, 0));
    await t.pump();
    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    expect(ctl.scrollX, greaterThan(0), reason: 'max ${ctl.maxX}');
    // the header scrolls with the rows: the IP header and an IP cell end inside the list
    expect(t.getRect(ip).right, lessThanOrEqualTo(list.right + 0.5));
    final cell = find.text('9.9.0.1:27960');
    expect(t.getRect(cell).left, closeTo(t.getRect(ip).left + 6, 8));
  });

  // the columns share the room beside the vertical lane, else a horizontal bar always shows.
  testWidgets('Default at 1600 px with a vertical lane: the columns fit, no horizontal bar', (t) async {
    final m = model(net: manyNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setRcon(false)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1600, 744);
    await t.pump();
    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    expect(ctl.maxFirst, greaterThan(0), reason: 'the list scrolls down, so the vertical lane is there');
    expect(ctl.maxX, 0);
    expect(key('hscroll:servers'), findsNothing);
    expect(t.getRect(key('header:IP address')).right, lessThanOrEqualTo(t.getRect(key('scroll:servers')).left + 0.5));
  });

  // the last column has no separator after it, the ones before keep theirs.
  testWidgets('server list header: separators between columns, none after the last', (t) async {
    final m = model(net: manyNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false)..setRcon(false)..setFilters(false));
    t.view.physicalSize = const Size(1600, 744);
    await t.pump();
    final sep = RehlswTheme.of(t.element(key('header:servers'))).separator;
    final xs = <double>[
      for (final e in find.descendant(of: key('header:servers'), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == sep)).evaluate())
        (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
    ];
    bool lineAt(double x) => xs.any((v) => (v - x).abs() < 1.5);
    expect(lineAt(t.getRect(key('header:Map')).right - 1), isTrue, reason: 'Map | Latency keeps its separator');
    expect(lineAt(t.getRect(key('header:Country')).right - 1), isTrue, reason: 'Country | Version keeps its separator');
    expect(lineAt(t.getRect(key('header:Version')).right - 1), isTrue, reason: 'Version | IP address keeps its separator');
    expect(lineAt(t.getRect(key('header:IP address')).right - 1), isFalse, reason: 'no line after last column IP address');
  });

  testWidgets('band table: the Players bar takes a drag on its lane; no lane without scrolling', (t) async {
    await openList(t, players: 40, info: true);
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    final bar = t.getRect(key('scroll:players'));
    expect(bar.width, greaterThanOrEqualTo(10));
    expect(find.text('Player 0'), findsOneWidget);
    await t.dragFrom(Offset(bar.left + 2, bar.top + 10), const Offset(0, 200));
    await t.pump();
    expect(find.text('Player 0'), findsNothing);
    // rows end before the lane
    final row = find.ancestor(of: find.text('Player 39'), matching: find.byType(ClipRect)).first;
    expect(t.getRect(row).right, lessThanOrEqualTo(bar.left));
  });

  testWidgets('a band table wider than its box scrolls sideways in a bottom lane; header and rows move together (05 L25)', (t) async {
    final ui = UiSettings(plat.Settings());
    Widget table(double w) => RehlswTheme(
      colors: RehlswColors.dark,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: w,
            height: 120,
            child: BandTable(
              id: 'wide',
              ui: ui,
              columns: const <BandColumn>[BandColumn('Name', 60), BandColumn('Score', 80, right: true), BandColumn('Ping', 80, right: true)],
              rows: const <List<(String, bool, bool)>>[
                [('Ben', false, false), ('31', false, false), ('28', false, false)],
              ],
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(table(400));
    expect(key('hscroll:wide'), findsNothing);
    await t.pumpWidget(table(150));
    await t.pump();
    final bar = t.getRect(key('hscroll:wide'));
    expect(bar.height, 10);
    final ping = find.text('Ping');
    expect(t.getRect(ping).right, greaterThan(150));
    await t.dragFrom(Offset(bar.left + 3, bar.top + 2), const Offset(400, 0));
    await t.pump();
    expect(t.getRect(ping).right, lessThanOrEqualTo(150));
    expect(t.getRect(find.text('28')).right, closeTo(t.getRect(ping).right, 1));
  });

  testWidgets('a scroll view keeps no lane when nothing scrolls, and reserves one when it does', (t) async {
    Widget view(int n) => RehlswTheme(
      colors: RehlswColors.dark,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 100,
            child: ScrollLane(
              barKey: const ValueKey<String>('bar'),
              builder: (context, ctl) => ListView(
                controller: ctl,
                children: <Widget>[for (var i = 0; i < n; i++) SizedBox(key: ValueKey<int>(i), height: 20)],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(view(3));
    await t.pump();
    expect(key('bar'), findsNothing);
    expect(t.getSize(find.byKey(const ValueKey<int>(0))).width, 200);
    await t.pumpWidget(view(30));
    await t.pump();
    await t.pump();
    final bar = t.getRect(key('bar'));
    expect(bar.width, 10);
    expect(t.getRect(find.byKey(const ValueKey<int>(0))).right, lessThanOrEqualTo(bar.left));
    await t.dragFrom(Offset(bar.left + 2, bar.top + 5), const Offset(0, 40));
    await t.pump();
    expect(find.byKey(const ValueKey<int>(0)), findsNothing);
  });
}
