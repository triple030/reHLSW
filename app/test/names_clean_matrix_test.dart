// 02 rules 37, 37a: live server names of 14 games shown clean in the rows, details, History, window
// titles, and sorting and typing ignore the codes.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/info_window.dart' show infoTitle;
import 'package:rehlsw/ui/servers/server_list.dart' show nameRuns;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void main() {
  final names = [
    for (final l in File('../packages/rehlsw_core/test/fixtures/assign/names-2026-12-02.jsonl').readAsLinesSync())
      (jsonDecode(l) as Map<String, Object?>)['name']! as String,
  ];

  test('every live name: the drawn runs, the History title and the window title are the plain name', () {
    expect(names.length, greaterThan(150));
    final bad = <String>[];
    for (final (i, raw) in names.indexed) {
      final plain = Q3Text.plain(raw);
      final drawn = nameRuns(raw).map((r) => r.$1).join();
      final row = ListRow(rec(raw, '198.51.100.${i % 250 + 1}', 27960 + i ~/ 250), query: Endpoint('198.51.100.${i % 250 + 1}', 27960 + i ~/ 250));
      if (drawn != plain || plainText(raw) != plain || infoTitle(row) != 'Server info - $plain' || Q3Text.has(plain)) {
        bad.add('${jsonEncode(raw)}: drawn ${jsonEncode(drawn)}, plain ${jsonEncode(plain)}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  testWidgets('a hostile name with a caret before an emoji draws (02 rule 37b, review 2026-12-02)', (t) async {
    for (final n in ['^\u{1F600}smile', '^^\u{1F600}', 'a^\u{10348}^7b']) {
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [Text(Q3Text.plain(n)), Text.rich(TextSpan(children: [for (final r in nameRuns(n)) TextSpan(text: r.$1)]))]),
      ));
      expect(t.takeException(), isNull, reason: n);
    }
  });

  test('sorting by name and the Name filter go by the plain name', () async {
    const q3 = 'Quake 3 Arena';
    final rows = [for (final (i, n) in names.indexed) rec(n, '198.51.${i ~/ 250}.${i % 250 + 1}', 27960)];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}))..setTab(ServersTab.internet);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    m.sortBy('servers');
    final shown = [for (final r in m.view) Q3Text.plain(r.rec.name).toLowerCase()];
    final sorted = List.of(shown)..sort();
    expect(shown, sorted);
    // typed text of a doubled-code name finds it
    m.setFilters(name: 'AW FFA');
    expect(m.view.map((r) => r.rec.name), contains('  ^^77AW FFA @ wrong-place.com'));
  });

  test('SOH control-byte server names render and sort cleanly without tofu or sort hijacking', () async {
    const cs = 'Counter-Strike 1.6';
    const ugc = '\x01\x01\x01\x01\x01 UGC.GS | Zombie Plague';
    const napas = '\x01 Public | Napas Project';
    const intl = 'España CLÁSSICO Сервер 日本語';
    final rows = [
      rec(ugc, '198.51.100.1', 27015, game: cs),
      rec(napas, '198.51.100.2', 27015, game: cs),
      rec('! First Bang', '198.51.100.3', 27015, game: cs),
      rec('Alpha Arena', '198.51.100.4', 27015, game: cs),
      rec(intl, '198.51.100.5', 27015, game: cs),
      rec('^1Red ^7Quake', '198.51.100.6', 27015, game: cs),
    ];

    expect(plainText(ugc), 'UGC.GS | Zombie Plague');
    expect(plainText(napas), 'Public | Napas Project');
    expect(nameRuns(ugc).map((r) => r.$1).join(), 'UGC.GS | Zombie Plague');
    expect(nameRuns(napas).map((r) => r.$1).join(), 'Public | Napas Project');
    expect(infoTitle(ListRow(rows[0], query: const Endpoint('198.51.100.1', 27015))), 'Server info - UGC.GS | Zombie Plague');
    expect(nameRuns('^1Red ^7Quake'), [('Red ', '1'), ('Quake', null)]);
    expect(nameRuns(intl).map((r) => r.$1).join(), intl);

    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{cs: rows}))..setTab(ServersTab.internet);
    m.chooseGame(cs);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    m.sortBy('servers');
    expect([for (final r in m.view) plainText(r.rec.name)], [
      '! First Bang',
      'Alpha Arena',
      intl,
      'Public | Napas Project',
      'Red Quake',
      'UGC.GS | Zombie Plague',
    ]);
  });
}
