// 05 L22a: an entry taken out of the history.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('remove takes the entry of host (any case) and port, nothing else', () {
    final h = History()
      ..record('Quake 3 Arena', 'frag.example.org', 27960, 0, 'A')
      ..record('Quake 3 Arena', 'frag.example.org', 27961, 0, 'B')
      ..record('Quake 3 Arena', '1.2.3.4', 27960, 0, 'C');
    expect(h.remove('FRAG.example.org', 27960), isTrue);
    expect([for (final x in h.all) x.title], ['C', 'B']);
    expect(h.remove('frag.example.org', 27960), isFalse);
    expect(h.all.length, 2);
  });

  test('05 L22: one entry per host ignoring case and port; a second join counts, newest first (mutation H03 survived)', () {
    final h = History()
      ..record('Quake 3 Arena', 'Frag.Example.org', 27960, 27960, 'A')
      ..record('Quake 3 Arena', '1.2.3.4', 27960, 0, 'C')
      ..record('Quake 3 Arena', 'frag.example.org', 27960, 0, '');
    expect(h.all.length, 2);
    expect(h.all.first.count, 2);
    expect(h.all.first.title, 'A', reason: 'an empty title keeps the known one');
    expect(h.all.first.qport, 27960, reason: 'an empty query port keeps the known one');
  });

  test('a join after a remove starts at count 1', () {
    final h = History()
      ..record('Quake 3 Arena', '1.2.3.4', 27960, 0, 'C')
      ..record('Quake 3 Arena', '1.2.3.4', 27960, 0, 'C');
    expect(h.all.single.count, 2);
    h.remove('1.2.3.4', 27960);
    h.record('Quake 3 Arena', '1.2.3.4', 27960, 0, 'C');
    expect(h.all.single.count, 1);
  });
}
