// 06 S13a: Zandronum answers one query per address in 10 s; the detail right after a list
// refresh shows the list answer instead of nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var t = DateTime.utc(2026, 12, 2, 6);

  Future<(DetailsController, ListRow)> open(String game) async {
    final m = model(net: FakeNet(), now: () => t);
    final f = rec('Doom QA', '203.0.113.30', 10666, game: game, map: 'MAP01', mode: 'Deathmatch', version: '3.2.1');
    final r = ListRow(f, query: const Endpoint('203.0.113.30', 10666))..answer(f, at: t, mono: m.mono());
    final c = DetailsController(m)..pin(r);
    await Future<void>.delayed(Duration.zero);
    await c.refresh();
    return (c, r);
  }

  test('Zandronum: a silent detail within 10 s shows the list answer, the row stays online', () async {
    for (final game in ['Zandronum', 'Doom II']) {
      t = DateTime.utc(2026, 12, 2, 6);
      final (c, r) = await open(game);
      expect(c.answered, isTrue, reason: game);
      expect(c.live?.info?.name, 'Doom QA', reason: game);
      expect(r.online, isTrue, reason: game);
      // 10 s later the silence counts
      t = t.add(const Duration(seconds: 10));
      await c.refresh();
      expect(r.online, isFalse, reason: game);
      c.dispose();
    }
  });

  test('another game: a silent detail is silent at once', () async {
    t = DateTime.utc(2026, 12, 2, 6);
    final (c, r) = await open('Quake 3 Arena');
    expect(c.answered, isFalse);
    expect(r.online, isFalse);
    c.dispose();
  });
}
