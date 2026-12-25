// 06 S8b: a band table keeps its sort on the same column when the columns change with the server, and ends it when the
// column is gone.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/servers/details_band.dart';

typedef _Rows = List<List<(String, bool, bool)>>;

final ValueNotifier<(List<BandColumn>, _Rows)> _now = ValueNotifier<(List<BandColumn>, _Rows)>((const <BandColumn>[], const <List<(String, bool, bool)>>[]));

Widget _table(UiSettings ui) => Directionality(
  textDirection: TextDirection.ltr,
  child: Skin(
    ui: ui,
    child: Overlay(
      initialEntries: <OverlayEntry>[
        OverlayEntry(
          builder: (_) => ValueListenableBuilder<(List<BandColumn>, _Rows)>(
            valueListenable: _now,
            builder: (_, v, _) => Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 500, height: 200, child: BandTable(key: const ValueKey<String>('table:players'), id: 'players', ui: ui, columns: v.$1, rows: v.$2)),
            ),
          ),
        ),
      ],
    ),
  ),
);

(String, bool, bool) _c(String s) => (s, false, false);

void main() {
  testWidgets('06 S8b the sort stays on Time when the next server has a Team column before it, and ends when Time is gone', (t) async {
    final ui = UiSettings.memory();
    final a = <BandColumn>[const BandColumn('Name', 150), const BandColumn('Score', 60), const BandColumn('Time', 60)];
    final b = <BandColumn>[const BandColumn('Name', 150), const BandColumn('Team', 60), const BandColumn('Score', 60), const BandColumn('Time', 60)];
    final c = <BandColumn>[const BandColumn('Name', 150), const BandColumn('Score', 60)];
    final rowsA = <List<(String, bool, bool)>>[
      [_c('x'), _c('9'), _c('1')],
      [_c('y'), _c('1'), _c('2')],
    ];
    final rowsB = <List<(String, bool, bool)>>[
      [_c('p'), _c('red'), _c('1'), _c('30')],
      [_c('q'), _c('blue'), _c('9'), _c('5')],
    ];
    final rowsC = <List<(String, bool, bool)>>[
      [_c('r'), _c('7')],
      [_c('s'), _c('3')],
    ];
    _now.value = (a, rowsA);
    await t.pumpWidget(_table(ui));
    await t.pump();
    final state = t.state<BandTableState>(find.byType(BandTable));
    state.sortBy(2);
    await t.pump();
    _now.value = (b, rowsB);
    await t.pump();
    // Time (30, 5) ascending by natural order: q before p. Sorted by Score (1, 9) it would be p before q.
    final names = <String>[for (final e in t.widgetList<Text>(find.byType(Text))) e.data ?? ''];
    expect(names.indexOf('q'), lessThan(names.indexOf('p')), reason: names.join(','));
    _now.value = (c, rowsC);
    await t.pump();
    final names2 = <String>[for (final e in t.widgetList<Text>(find.byType(Text))) e.data ?? ''];
    expect(names2.indexOf('r'), lessThan(names2.indexOf('s')), reason: 'the order given: ${names2.join(',')}');
  });
}
