// 06 S8 and S12: the band uses its room: Team and Deaths when sent, the team line, Cvars Value to the
// well's edge, the header line to the edge, quick actions Join, Copy IP address, Favorite.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show FitFirst, Label;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));
String clip = '';

Future<DetailsBand> open(WidgetTester t, {double? info}) async {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      clip = ((call.arguments as Map)['text'] as String?) ?? '';
    }
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  clip = '';
  final m = model(net: q3Net());
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  m.select(m.view[2]);
  final ui = UiSettings(m.settings)..setInfo(true)..setFilters(false);
  if (info != null) {
    ui.setBandColumn('info', info);
  }
  await pumpApp(t, m, ui: ui);
  t.view.physicalSize = const Size(1600, 744);
  await t.pump();
  await t.pump();
  return t.widget<DetailsBand>(find.byType(DetailsBand));
}

PlayerCells cell(String team, [String deaths = '']) => PlayerCells('p', '0', '', '', team: team, deaths: deaths);

void main() {
  test('team names: UT numbers named in gs1, other families as sent; the team line', () {
    expect(teamName('gs1', '0'), 'Red');
    expect(teamName('gs1', '1'), 'Blue');
    expect(teamName('gs1', '255'), '');
    expect(teamName('gs3', '1'), '1');
    expect(teamName('gs3', 'US'), 'US');
    expect(teamLine(<PlayerCells>[cell('Red'), cell('Blue'), cell('Red'), cell('')]), 'Red 2 : 1 Blue');
    expect(teamLine(<PlayerCells>[cell('A'), cell('B'), cell('C'), cell('C')]), 'C 2, A 1, B 1');
    expect(teamLine(<PlayerCells>[cell(''), cell('')]), '');
    expect(teamColumn(<PlayerCells>[cell('')]), isFalse);
    expect(deathsColumn(<PlayerCells>[cell('', '3')]), isTrue);
  });

  testWidgets('Players: no Team or Deaths for Quake 3; with a team and deaths sent both columns and the team line show', (t) async {
    final band = await open(t);
    final players = key('table:players');
    expect(find.descendant(of: players, matching: find.text('Team')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('Deaths')), findsNothing);

    final ctl = band.controller;
    ctl.live = LiveResult()
      ..info = ctl.live?.info
      ..players = const <PlayerInfo>[
        PlayerInfo('Xan', 9, '40', team: 'Red', deaths: 2),
        PlayerInfo('Loque', 4, '80', team: 'Blue', deaths: 5),
        PlayerInfo('Malcom', 3, '60', team: 'Red', deaths: 1),
      ];
    ctl.answered = true;
    ctl.notifyListeners();
    await t.pump();
    expect(find.descendant(of: players, matching: find.text('Team')), findsOneWidget);
    expect(find.descendant(of: players, matching: find.text('Deaths')), findsOneWidget);
    expect(find.textContaining('Red 2 : 1 Blue'), findsOneWidget);
  });

  testWidgets('Cvars Value fills the well; every header line runs to the well edge', (t) async {
    await open(t);
    final sep = RehlswTheme.of(t.element(key('table:cvars'))).separator;
    for (final table in <String>['players', 'cvars']) {
      final box = t.getRect(key('table:$table'));
      final lines = <double>[
        for (final e in find.descendant(of: key('header:$table'), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == sep)).evaluate())
          (e.renderObject! as RenderBox).size.width,
      ];
      expect(lines.reduce((a, b) => a > b ? a : b), greaterThanOrEqualTo(box.width - 14), reason: '$table: underline to the edge');
    }
    final value = t.getRect(find.descendant(of: key('header:cvars'), matching: find.text('Value')));
    expect(t.getRect(key('table:cvars')).right - value.left, greaterThan(300), reason: 'Value takes the room left');
  });

  testWidgets('quick actions: Copy IP address copies the address, Favorite adds and removes, Join is there', (t) async {
    final band = await open(t, info: 520);
    final m = band.controller.model;
    final row = band.controller.row!;
    expect(key('details:join'), findsOneWidget);
    await t.tap(key('details:copy'));
    await t.pump();
    expect(clip, row.address);
    expect(m.isFavorite(row), isFalse);
    await t.tap(key('details:favorite'));
    await t.pump();
    expect(m.isFavorite(row), isTrue);
    await t.tap(key('details:favorite'));
    await t.pump();
    expect(m.isFavorite(row), isFalse);
  });

  testWidgets('06 S12a a narrow info column shows the Favorite star only, never a cut name', (t) async {
    final band = await open(t, info: 420);
    final m = band.controller.model;
    final row = band.controller.row!;
    final fav = key('details:favorite');
    expect(find.descendant(of: fav, matching: find.byType(Label)), findsNothing);
    final col = t.getRect(find.ancestor(of: fav, matching: find.byType(FitFirst)));
    expect(t.getRect(fav).right, lessThanOrEqualTo(col.right + 0.5));
    await t.tap(fav);
    await t.pump();
    expect(m.isFavorite(row), isTrue);
  });

  testWidgets('06 S12a a wide info column names all three quick actions', (t) async {
    await open(t, info: 700);
    expect(find.descendant(of: key('details:favorite'), matching: find.byType(Label)), findsOneWidget);
    expect(find.descendant(of: key('details:copy'), matching: find.byType(Label)), findsOneWidget);
  });
}
