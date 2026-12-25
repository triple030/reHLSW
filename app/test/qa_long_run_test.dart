// Long session: a 5000 row list refreshed 50 times, 500 switches of tab and
// game, then the window goes. No exception, rows never doubled, and no timer left running after the window and the
// model are gone (the test fails on a pending timer).
@Tags(<String>['slow'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'support.dart';

void main() {
  testWidgets('5000 rows refreshed 50 times, 500 tab and game switches, nothing left running', (t) async {
    const q3 = 'Quake 3 Arena', ut = 'Unreal Tournament';
    final net = FakeNet(
      internet: {
        q3: [for (var i = 0; i < 5000; i++) rec('Q $i', '10.${i ~/ 250}.${i % 250}.1', 27960, ping: 10 + i % 300)],
        ut: [for (var i = 0; i < 300; i++) rec('U $i', '10.99.${i % 250}.${1 + i ~/ 250}', 7777, game: ut)],
      },
    );
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await pumpApp(t, m);
    for (var i = 0; i < 50; i++) {
      await m.refreshAll();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(m.internetList!.rows.length, 5000, reason: 'refresh $i');
    }
    for (var i = 0; i < 500; i++) {
      switch (i % 5) {
        case 0:
          m.setTab(ServersTab.lan);
        case 1:
          m.setTab(ServersTab.history);
        case 2:
          m.setTab(ServersTab.internet);
        case 3:
          m.chooseGame(ut);
        default:
          m.chooseGame(q3);
      }
      await t.pump();
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(net.scans, 52, reason: 'the first look, 50 refreshes, Unreal Tournament once: a game switch shows its kept list');
    await t.pumpWidget(const SizedBox());
    m.dispose();
    await t.pump(const Duration(minutes: 10));
  });
}
