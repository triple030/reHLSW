// 05 L0a compareRows orders rows as sortRows does when arrival numbers differ, every column both
// ways (the app merges streamed rows into the sorted view with it).
import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

void main() {
  final r = Random(15);
  const names = ['^1Red Rail', 'alpha', 'Beta', 'gamma', '[EU] Duel', 'Ärger', 'zeta', ''];
  final rows = [
    for (var i = 0; i < 600; i++)
      ServerRow(
        name: '${names[r.nextInt(names.length)]}${r.nextInt(4)}',
        game: ['Quake 3 Arena', 'Half-Life (Steam)', 'Unreal Tournament'][r.nextInt(3)],
        players: ['${r.nextInt(17)}/16', '?', '3 (2)/16', ''][r.nextInt(4)],
        map: 'q3dm${r.nextInt(5)}',
        latency: ['', '${r.nextInt(300)}', '${r.nextInt(30)}'][r.nextInt(3)],
        online: r.nextBool(),
        host: '10.0.${r.nextInt(4)}.${r.nextInt(250)}',
        port: 27960 + r.nextInt(3),
        mode: ['FFA', 'ctf', 'CTF', ''][r.nextInt(4)],
        version: ['1.32c', '1.32C', '', 'ioq3'][r.nextInt(4)],
        folder: ['', 'cstrike', 'valve'][r.nextInt(3)],
        no: i * 7 % 600,
      ),
  ];
  for (final column in ['name', 'latency', 'players', 'map', 'mode', 'version', 'ip', 'game']) {
    for (final asc in [true, false]) {
      test('$column ${asc ? 'up' : 'down'}', () {
        final want = sortRows(rows, column, asc, Rig.catalog);
        final got = List.of(rows)..sort((a, b) => compareRows(a, b, column, asc, Rig.catalog));
        expect([for (final x in got) x.no], [for (final x in want) x.no]);
      });
    }
  }

  group('compareNatural and natural name sorting', () {
    test('orders Official #1..#20 naturally ascending and descending', () {
      final names = [
        'Official #10',
        'Official #2',
        'Official #20',
        'Official #1',
        'Official #11',
        'Official #3',
      ];
      final sample = [
        for (var i = 0; i < names.length; i++)
          ServerRow(name: names[i], game: 'WARDOGS', mode: 'EU Central', no: i),
      ];
      final asc = sortRows(sample, 'name', true, Rig.catalog);
      expect(
        asc.map((r) => r.name).toList(),
        ['Official #1', 'Official #2', 'Official #3', 'Official #10', 'Official #11', 'Official #20'],
      );
      final cmpAsc = List.of(sample)..sort((a, b) => compareRows(a, b, 'name', true, Rig.catalog));
      expect(cmpAsc.map((r) => r.no).toList(), asc.map((r) => r.no).toList());

      final rev = reverseSortedByRows(asc, (r) => r, 'name', Rig.catalog);
      final desc = sortRows(sample, 'name', false, Rig.catalog);
      expect(
        desc.map((r) => r.name).toList(),
        ['Official #20', 'Official #11', 'Official #10', 'Official #3', 'Official #2', 'Official #1'],
      );
      expect(rev.map((r) => r.no).toList(), desc.map((r) => r.no).toList());
    });

    test('handles leading zeros deterministically without breaking value order', () {
      final items = ['Server #001', 'Server #2', 'Server #01', 'Server #1', 'Server #10', 'Server #00', 'Server #0'];
      final sorted = List.of(items)..sort(compareNatural);
      expect(
        sorted,
        ['Server #0', 'Server #00', 'Server #1', 'Server #01', 'Server #001', 'Server #2', 'Server #10'],
      );
      // Suffixes after numerically equal runs still decide before leading-zero length
      expect(compareNatural('a001a', 'a1b'), lessThan(0));
      expect(compareNatural('a1b', 'a001a'), greaterThan(0));
      // Case-insensitive primary comparison with deterministic tie-break
      expect(compareNatural('alpha 2', 'ALPHA 10'), lessThan(0));
      expect(compareNatural('Alpha 1', 'alpha 1'), isNot(0));
      expect(compareNatural('Alpha 1', 'alpha 1'), -compareNatural('alpha 1', 'Alpha 1'));
    });

    test('compares oversized digit blocks without int overflow', () {
      const a = 'Server #999999999999999999999999999998';
      const b = 'Server #999999999999999999999999999999';
      const c = 'Server #1000000000000000000000000000000';
      const d = 'Server #000000000000000000000000000000000000000999999999999999999999999999999';
      expect(compareNatural(a, b), lessThan(0));
      expect(compareNatural(b, c), lessThan(0));
      expect(compareNatural(a, c), lessThan(0));
      expect(compareNatural(b, d), lessThan(0));
      expect(compareNatural(d, c), lessThan(0));
    });

    test('maintains strict total order across mixed inputs', () {
      const values = [
        '',
        '0',
        '00',
        '1',
        '01',
        '2',
        '10',
        'a',
        'A',
        'a!',
        'a0',
        'a00',
        'a0a',
        'a00a',
        'a0b',
        'a1',
        'a01',
        'a2',
        'a10',
        'a100',
        'b',
      ];
      for (var i = 0; i < values.length; i++) {
        expect(compareNatural(values[i], values[i]), 0);
        for (var j = i + 1; j < values.length; j++) {
          final c1 = compareNatural(values[i], values[j]);
          final c2 = compareNatural(values[j], values[i]);
          expect(c1.sign, -c2.sign, reason: '${values[i]} vs ${values[j]}');
          for (var k = j + 1; k < values.length; k++) {
            final ab = compareNatural(values[i], values[j]);
            final bc = compareNatural(values[j], values[k]);
            final ac = compareNatural(values[i], values[k]);
            if (ab < 0 && bc < 0) expect(ac, lessThan(0), reason: '${values[i]} < ${values[j]} < ${values[k]}');
            if (ab > 0 && bc > 0) expect(ac, greaterThan(0), reason: '${values[i]} > ${values[j]} > ${values[k]}');
          }
        }
      }
    });
  });
}
