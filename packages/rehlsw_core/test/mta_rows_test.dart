// 16 X5a: the MTA 0.5 row pattern stays linear on a hostile page; real rows read as before.
import 'package:rehlsw_core/src/masters/lists.dart';
import 'package:test/test.dart';

String row(String first) =>
    '<tr> <td>$first</td> <td>Vice City DM</td> <td>8.8.4.4:2003</td> <td>Deathmatch</td> <td>3 / 16</td> </tr>';

void main() {
  test('16 X5a 03 rule 34: MTA 0.5 rows with and without the flag span read alike', () {
    for (final first in <String>['', 'x', '<span class="de">DE</span>', 'a <span title="t">b</span> c', 'y' * 600]) {
      final got = parseMta05(row(first));
      expect(got, hasLength(1), reason: first.length > 40 ? 'long cell' : first);
      expect((got[0].host, got[0].port, got[0].name, got[0].players, got[0].max), ('8.8.4.4', 2003, 'Vice City DM', 3, 16));
    }
  });

  test('16 X5a 03 rule 34: 400 KB of row starts that never end take no quadratic time', () {
    final sb = StringBuffer();
    while (sb.length < 399000) {
      sb.write('<tr><td>');
      sb.write('a' * 600);
    }
    final sw = Stopwatch()..start();
    expect(parseMta05(sb.toString()), isEmpty);
    expect(sw.elapsedMilliseconds, lessThan(250), reason: 'took ${sw.elapsedMilliseconds} ms');
  });
}
