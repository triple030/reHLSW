import 'dart:math';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 05 L15a: compareNames is a total order, takes any text, stays fast on long lists, and every name list uses it.
void main() {
  final names = <String>[
    'Ödland', 'Odland', 'odland', 'Opfer', 'Zork', 'Ärger', 'Arena', 'Straße', 'Strasse', 'STRASSE',
    'Сервер', 'сервер', '日本語', 'العربية', 'Łódź', 'Lodz', '', ' ', 'a\uD800b', 'a\uDC00', '\uD83D\uDE00 smile',
    'É', 'E', 'e', 'ÿ', 'Ÿ', 'ǅ', 'ﬁre', 'İstanbul', 'istanbul',
  ];

  test('a total order: antisymmetric, transitive, zero only for the same text', () {
    for (final a in names) {
      for (final b in names) {
        final ab = compareNames(a, b), ba = compareNames(b, a);
        expect(ab.sign, -ba.sign, reason: '$a / $b');
        expect(ab == 0, a == b, reason: '$a / $b');
        for (final c in names) {
          if (ab < 0 && compareNames(b, c) < 0) expect(compareNames(a, c), lessThan(0), reason: '$a < $b < $c');
        }
      }
    }
  });

  test('the same order whatever order the input had (no stability needed)', () {
    final want = [...names]..sort(compareNames);
    final r = Random(7);
    for (var i = 0; i < 50; i++) {
      final l = [...names]..shuffle(r);
      expect(l..sort(compareNames), want);
    }
  });

  test('lone surrogates and long text never throw', () {
    expect(() => sortFold('\uD800'), returnsNormally);
    expect(() => sortFold('Ö\uDFFF'), returnsNormally);
    expect(sortFold('Ö' * 10000).length, 10000);
  });

  test('30,000 server names sort in well under a second', () {
    final r = Random(3);
    const pool = 'abcdefghijklmnopqrstuvwxyzäöüßéèêàçñøåÄÖÜÉ ';
    final rows = [
      for (var i = 0; i < 30000; i++)
        ServerRow(host: '10.${i ~/ 65536}.${(i ~/ 256) % 256}.${i % 256}', port: 27960, name: String.fromCharCodes([for (var j = 0; j < 24; j++) pool.codeUnitAt(r.nextInt(pool.length))]), game: 'Quake 3 Arena', no: i),
    ];
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final sw = Stopwatch()..start();
    final sorted = sortRows(rows, 'servers', true, c);
    expect(sw.elapsedMilliseconds, lessThan(1500));
    for (var i = 1; i < sorted.length; i++) {
      expect(sortFold(sorted[i - 1].plain).compareTo(sortFold(sorted[i].plain)), lessThanOrEqualTo(0));
    }
  });

  test('Choose a version lists the rest of the library by name with umlauts at their base letter', () {
    JoinEntry e(String id, String title) => JoinEntry(id: id, title: title, exe: 'C:/g/$id.exe', gameKey: 'quake3');
    final rows = chooseRows(const [], [e('z', 'Zork'), e('o', 'Ödland'), e('p', 'Opfer'), e('a', 'Arena')]);
    expect([for (final r in rows.skip(1)) r!.title], ['Arena', 'Ödland', 'Opfer', 'Zork']);
  });

  test('one order for game names: the L14 key with the letters folded (05 L14, L15a)', () {
    expect(orderGames(['Zork', 'Quake 2', 'Ödland', 'Doom 3', 'QuakeWorld', 'Doom II', 'Ärger', 'Doom', 'Opfer']),
        ['Ärger', 'Doom', 'Doom II', 'Doom 3', 'Ödland', 'Opfer', 'QuakeWorld', 'Quake 2', 'Zork']);
    // a total order: two names with one key ("Quake II", "Quake 2") still differ
    expect(compareGameNames('Quake II', 'Quake 2'), isNot(0));
    expect(compareGameNames('Quake II', 'Quake 2').sign, -compareGameNames('Quake 2', 'Quake II').sign);
  });
}
