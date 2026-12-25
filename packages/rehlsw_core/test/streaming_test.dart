// 05 L0: the Internet list streams: the source list as soon as it arrives, each answer while the pass
// runs; the result stays the whole truth. Fake network only.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, dpm, q3;

void main() {
  test('dpmaster list: every address listed before the first answer, answers stream before the pass ends', () async {
    final r = Rig();
    final eps = [for (var i = 0; i < 70; i++) Endpoint('9.9.${i ~/ 7 + 10}.1', 27960 + i % 7)];
    r.fake.names['master.example.org'] = '198.51.100.1';
    dpm(r.fake, '198.51.100.1', eps);
    for (final e in eps.take(50)) {
      q3(r.fake, e.host, e.port);
    }
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68');
    final events = <(String, int, int)>[];
    final res = await r.clock.run(() => InternetLists(r.env).list(
          d,
          listed: (rows) => events.add(('listed', rows.length, r.clock.nowMs())),
          found: (f) => events.add(('found', f.pingMs, r.clock.nowMs())),
        ));
    final end = r.clock.nowMs();
    expect(events.first.$1, 'listed');
    expect(events.first.$2, 70);
    final found = events.where((e) => e.$1 == 'found').toList();
    expect(found.length, 50);
    expect(res.rows.length, 50);
    // the answers came while the pass ran, not with its end
    expect(found.first.$3, lessThan(end - 1000));
    expect(found.every((e) => e.$3 <= end), isTrue);
  });

  test('a pending row is the address only; the scan status text', () {
    final rows = pendingRows(Rig.catalog.byName('Quake 3 Arena')!, const [Endpoint('198.51.100.9', 27961)]);
    expect((rows.single.name, rows.single.pingMs, rows.single.queryPort, rows.single.game), ('', 0, 27961, 'Quake 3 Arena'));
    expect(scanStatus(420, 1800), 'Scanning: 420 of 1,800 servers');
  });
}
