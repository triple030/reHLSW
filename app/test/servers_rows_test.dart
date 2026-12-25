// 05 L1, L25, L34: in every skin the list takes 0, 1 and 5000 rows, very long, coloured, right-to-left and CJK names,
// at the smallest and a large size, with every bar open, without a layout error; the end of the list is reachable.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ServerRecord;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

List<ServerRecord> hostile(int n) => <ServerRecord>[
  rec('${'Very long server name ' * 20}end', '198.51.100.1', 27960, map: 'q3dm6_${'x' * 120}', mode: 'Capture the flag ' * 8, version: '1.32c ${'b' * 60}'),
  rec('^1R^2a^3i^4n^5b^6o^7w ^^1caret', '198.51.100.2', 27960),
  rec('سيرفر عربي للعب الجماعي', '198.51.100.3', 27960),
  rec('שרת עברי', '198.51.100.4', 27960),
  rec('中文服务器测试 日本語サーバー 한국어 서버', '198.51.100.5', 27960),
  rec('Emoji \u{1F600} and \u202Eright to left override', '198.51.100.6', 27960),
  rec('', '198.51.100.7', 27960),
  for (var i = 0; i < n; i++) rec('Server $i', '203.0.${i ~/ 250}.${i % 250 + 1}', 27960, players: i % 17, ping: 10 + i % 300),
];

void main() {
  for (final skin in everySkin) {
    for (final (label, n, size) in const <(String, int, Size)>[
      ('0 rows', -1, Size(1280, 800)),
      ('1 row', 0, Size(1160, 684)),
      ('5000 rows smallest', 5000, Size(1160, 684)),
      ('5000 rows large', 5000, Size(1780, 1134)),
    ]) {
      testWidgets('$skin, $label: no layout error, the last row reachable', (t) async {
        final rows = n < 0 ? <ServerRecord>[] : (n == 0 ? hostile(0).take(1).toList() : hostile(n));
        final net = FakeNet(internet: <String, List<ServerRecord>>{q3: rows});
        final (m, _, _) = await pumpSkin(
          t,
          skin,
          net: net,
          size: size,
          setUp: (ui) => ui
            ..setFilters(true)
            ..setRcon(true)
            ..setInfo(true),
        );
        m.setFilters(dead: false, fake: false);
        await t.pump();
        expect(t.takeException(), isNull);
        expect(m.view.length, rows.length);
        if (rows.isNotEmpty) {
          await t.tap(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
          await t.pump();
          await t.sendKeyEvent(LogicalKeyboardKey.end);
          await t.pump();
          expect(m.selected?.key, m.view.last.key);
          expect(find.byKey(ValueKey<String>('row:${m.view.last.key}')), findsOneWidget, reason: '$skin: the last row on the screen');
          expect(t.takeException(), isNull);
        }
        await settle(t);
      });
    }
  }
}
