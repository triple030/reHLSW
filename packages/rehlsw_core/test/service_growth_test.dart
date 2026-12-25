/// 03 rule 52a: a master list that jumps past 4 times its old count and 2000 more (a hostile or hijacked master: 20,000 made up
/// addresses every client would ask) is held for an hour as the shrink case: the old list stays, not ok, with its old time.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

List<Endpoint> addrs(int n, [int net = 8]) => [for (var i = 0; i < n; i++) Endpoint('$net.${(i >> 14) & 255}.${(i >> 7) & 127}.${(i & 127) + 1}', 27960)];

void main() {
  final t0 = DateTime.utc(2026, 12, 2, 10);
  const k = 'dp:master.example.org:68';

  ServiceEntry merge(List<Endpoint> old, List<Endpoint> fresh, Duration later, {bool ok = true}) =>
      serviceMerge([ServiceEntry(k, t0, ok, old)], {k: fresh}, t0.add(later)).single;

  test('a flood within the hour: the old list stays, not ok, old time', () {
    final e = merge(addrs(100), addrs(20000, 9), const Duration(minutes: 15));
    expect((e.ok, e.at, e.addrs.length), (false, t0, 100));
  });

  test('from an empty list: held empty and not ok', () {
    final e = merge(const [], addrs(20000, 9), const Duration(minutes: 15));
    expect((e.ok, e.addrs.length), (false, 0));
  });

  test('after the hour the fresh list replaces it (a real master that grew)', () {
    final e = merge(addrs(100), addrs(20000, 9), const Duration(minutes: 61));
    expect((e.ok, e.addrs.length), (true, 20000));
  });

  for (final (old, fresh) in [(100, 2100), (1000, 4000), (0, 2000), (3000, 12000)]) {
    test('normal growth $old to $fresh: replaces at once', () {
      final e = merge(addrs(old), addrs(fresh, 9), const Duration(minutes: 15));
      expect((e.ok, e.addrs.length), (true, fresh));
    });
  }

  test('no old list: the first list is taken', () {
    final e = serviceMerge(const [], {k: addrs(20000)}, t0).single;
    expect((e.ok, e.addrs.length), (true, 20000));
  });
}
