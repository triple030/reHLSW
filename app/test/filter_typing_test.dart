// Typing in Name and Map: a long list is filtered once the typing rests, a short one with every key, and a text that only
// gets longer is chosen from the rows already shown. The rows and counts are those of a whole build.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/filter_typing.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _q3 = 'Quake 3 Arena';

List<ServerRecord> _rows(int n) => <ServerRecord>[
  for (var i = 0; i < n; i++)
    rec(
      '${const <String>['Alpha', 'Beta', 'Alpine', 'Duel-1'][i % 4]} ${i % 97}',
      '10.${i ~/ 60000}.${(i ~/ 250) % 240}.${1 + i % 250}',
      27960 + i % 3,
      ping: 1 + (i * 7919) % 300,
      players: i % 17,
      map: 'q3dm${i % 19}',
    ),
];

void main() {
  Future<ServersModel> listed(WidgetTester t, int n) async {
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{_q3: _rows(n)}));
    addTearDown(m.dispose);
    m.chooseGame(_q3);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(m.sourceLength, n);
    return m;
  }

  FilterTyping typing(ServersModel m) {
    final f = FilterTyping(m);
    addTearDown(f.dispose);
    return f;
  }

  void type(FilterTyping f, {String? name, String? map}) {
    if (name != null) {
      f.name.text = name;
      f.typeName(name);
    }
    if (map != null) {
      f.map.text = map;
      f.typeMap(map);
    }
  }

  testWidgets('a short list is filtered with every key', (t) async {
    final m = await listed(t, 100);
    type(typing(m), name: 'al');
    expect(m.fName, 'al');
  });

  testWidgets('a long list waits until the typing rests', (t) async {
    final m = await listed(t, 2500);
    final f = typing(m);
    type(f, name: 'a');
    await t.pump(const Duration(milliseconds: 100));
    type(f, name: 'al');
    await t.pump(const Duration(milliseconds: 100));
    expect(m.fName, '');
    await t.pump(const Duration(milliseconds: 50));
    expect(m.fName, 'al');
  });

  testWidgets('an emptied field and Enter do not wait', (t) async {
    final m = await listed(t, 2500);
    final f = typing(m);
    type(f, name: 'al', map: 'q3dm1');
    f.submitName('al');
    expect((m.fName, m.fMap), ('al', ''));
    type(f, name: '', map: '');
    expect(m.fName, '');
    await t.pump(const Duration(seconds: 1));
    expect((m.fName, m.fMap), ('', ''));
  });

  testWidgets('other changes of the model leave alone what is being typed', (t) async {
    final m = await listed(t, 2500);
    final f = typing(m);
    type(f, name: 'al');
    m
      ..touched()
      ..setFilters(notFull: true);
    type(f, map: 'q3dm1');
    f.submitMap('q3dm1');
    expect((f.name.text, m.fName, m.fMap), ('al', '', 'q3dm1'));
    await t.pump(FilterTyping.rest);
    expect((f.name.text, m.fName), ('al', 'al'));
  });

  testWidgets('Reset and another game end the pause: the text goes and does not come back', (t) async {
    final m = await listed(t, 2500);
    final f = typing(m);
    for (final clear in <void Function()>[m.resetFilters, () => m.chooseGame('')]) {
      type(f, name: 'al');
      clear();
      expect(f.name.text, '');
      await t.pump(const Duration(seconds: 1));
      expect(m.fName, '');
    }
  });

  testWidgets('nothing runs on after the bar is gone', (t) async {
    final m = await listed(t, 2500);
    FilterTyping(m)
      ..typeName('x')
      ..typeMap('x')
      ..dispose();
    await t.pump(const Duration(seconds: 1));
    expect((m.fName, m.fMap), ('', ''));
  });

  group('a longer text', () {
    /// The view now, then the one a whole build makes.
    void same(ServersModel m, String reason) {
      final shown = List.of(m.view);
      final counts = m.counts;
      m.touched();
      final whole = m.view;
      expect(shown.length, whole.length, reason: reason);
      for (var i = 0; i < whole.length; i++) {
        expect(identical(shown[i], whole[i]), isTrue, reason: '$reason row $i');
      }
      expect(counts, m.counts, reason: reason);
    }

    testWidgets('is chosen from the shown rows and gives those of a whole build', (t) async {
      final m = await listed(t, 3000);
      m.sortBy('latency');
      m.view;
      for (final (name, map) in <(String?, String?)>[('a', null), ('al', null), (null, 'q3'), ('alp', 'q3dm1'), (' ALPH', null), ('alpha 1', 'q3dm10')]) {
        final before = m.view.length;
        ServersModel.viewWork = 0;
        m.setFilters(name: name, map: map);
        m.view;
        expect(ServersModel.viewWork, before + m.view.length, reason: '$name $map');
        same(m, '$name $map');
      }
      expect(m.view, isNotEmpty);
    });

    testWidgets('that is shorter, other or no plain text makes the whole list anew', (t) async {
      final m = await listed(t, 3000);
      for (final (before, after) in <(String, String)>[
        ('alpha', 'al'),
        ('alpha', 'beta'),
        ('alpha', 'alpha -1'),
        ('-alpha', 'x-alpha'),
        ('duel', 'duel-1'),
        ('@bob', 'x@bob'),
        ('player:bob', 'player:bobby'),
      ]) {
        m
          ..setFilters(name: before)
          ..view;
        ServersModel.viewWork = 0;
        m.setFilters(name: after);
        m.view;
        expect(ServersModel.viewWork, greaterThanOrEqualTo(3000), reason: '$before to $after');
        same(m, '$before to $after');
      }
    });

    testWidgets('with another filter, a new order or changed rows is a whole build too', (t) async {
      final m = await listed(t, 3000);
      final after = <String, void Function()>{
        'another filter': () => m.setFilters(name: 'alp', notFull: true),
        'a sort before the rows are asked for': () => m
          ..setFilters(name: 'alp')
          ..sortBy('players'),
        'changed rows': () => m
          ..setFilters(name: 'alp')
          ..rowsTouched(),
        'an order that waits': () {
          final r = m.view.first;
          r.answer(r.rec.copyWith(pingMs: 299), at: m.now(), mono: m.mono());
          m
            ..rowTouched(r)
            ..setFilters(name: 'alp');
        },
      };
      for (final MapEntry(key: what, value: change) in after.entries) {
        m
          ..setFilters(name: 'al', notFull: false)
          ..view;
        ServersModel.viewWork = 0;
        change();
        m.view;
        expect(ServersModel.viewWork, greaterThanOrEqualTo(3000), reason: what);
        same(m, what);
      }
    });

    testWidgets('counts the hidden fakes it still matches', (t) async {
      final m = await listed(t, 3000);
      m.setFilters(name: 'a', fake: true);
      final list = m.internetList!;
      for (var i = 0; i < 40; i++) {
        list.rows[i].fake = 'test';
      }
      list.bump();
      m
        ..touched()
        ..view;
      final wide = m.counts.$2;
      expect(wide, greaterThan(0));
      m.setFilters(name: 'alpha');
      expect(m.counts.$2, allOf(greaterThan(0), lessThan(wide)));
      same(m, 'fakes');
    });
  });

  test('a tab saves only the filters it changed itself', () {
    final settings = plat.Settings();
    final m = model(settings: settings);
    addTearDown(m.dispose);
    // another tab chose a map, this one still shows none
    settings.set('srv.f.map', 'de_dust2');
    m.setFilters(name: 'al');
    expect((settings.get('srv.f.map'), settings.get('srv.f.name')), ('de_dust2', 'al'));
  });
}
