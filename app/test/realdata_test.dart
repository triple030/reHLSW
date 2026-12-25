import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'support.dart';

const q3 = 'Quake 3 Arena';

/// Rows as real Quake 3 masters give them (names padded by colour codes, long modes, versions with protocol).
FakeNet realNet() => FakeNet(internet: {
  q3: [
    rec('       ! ^^##masters^/.^#fpsclasico^/.^#de ^/(^#Nov 27^/)', '198.51.100.1', 27960, mode: 'Tournament', version: '1.36 (P71)'),
    rec('^7!     ^1RAIL ^71v1', '198.51.100.2', 27960, mode: 'Team Deathmatch', version: '1.32b (P68)'),
    rec('Plain ^ caret', '198.51.100.3', 27960, mode: 'Capture the Flag', version: 'P71'),
  ],
});

void main() {
  testWidgets('list names: colour padding trimmed, space runs collapsed; the details keep the full name', (t) async {
    final m = model(net: realNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    // a doubled code (^^##) is cleaned once first, as the Quake 3 browser draws it (02 rule 37a)
    expect(find.text('! masters.fpsclasico.de (Nov 27)'), findsOneWidget);
    expect(find.text('! RAIL 1v1'), findsOneWidget);
    // "^ " is no colour code (02 rule 37)
    expect(find.text('Plain ^ caret'), findsOneWidget);
  });

  testWidgets('Mode fits the longest real mode; Version shows the short form', (t) async {
    final m = model(net: realNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    final mode = t.getSize(find.byKey(const ValueKey<String>('header:Mode'))).width;
    final tp = TextPainter(text: TextSpan(text: 'Capture the Flag', style: DefaultTextStyle.of(t.element(find.byType(ServerList))).style), textDirection: TextDirection.ltr)..layout();
    expect(mode, greaterThanOrEqualTo(tp.width < 150 ? tp.width : 150));
    expect(mode, greaterThan(56));
    expect(find.text('1.36'), findsOneWidget);
    expect(find.text('1.32b'), findsOneWidget);
    expect(find.text('1.36 (P71)'), findsNothing);
    expect(find.text('P71'), findsOneWidget);
  });

  testWidgets('no "free" in the sidebar without the library (an installed game must not show it)', (t) async {
    final m = model(net: realNet());
    await pumpApp(t, m);
    expect(find.text('free'), findsNothing);
  });

  testWidgets('Servers takes the width the other columns leave, the last column is never cut (L25)', (t) async {
    final m = model(net: realNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    // the test font is wider than the real one: a wider window gives the fitted columns their room
    t.view.physicalSize = const Size(1700, 744);
    await t.pump();
    final list = t.getRect(find.byType(ServerList));
    final ip = t.getRect(find.byKey(const ValueKey<String>('header:IP address')));
    expect(ip.right, lessThanOrEqualTo(list.right - 78));
    expect(t.getSize(find.byKey(const ValueKey<String>('header:Servers'))).width, greaterThanOrEqualTo(60));
  });
}
