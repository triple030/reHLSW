import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'model_test.dart' show q3;
import 'support.dart';

// 05 L31a (old app ServersTable.OnKeyDown): a letter or digit jumps to the next server whose plain name starts with it;
// Esc drops a selection of several rows and keeps the focused one.
void main() {
  Future<ServersModel> listed(WidgetTester tester) async {
    final net = FakeNet(
      internet: {
        q3: [
          rec('Alpha', '198.51.100.1', 27960, ping: 10),
          rec('^1Bravo', '198.51.100.2', 27960, ping: 20),
          rec('Charlie', '198.51.100.3', 27960, ping: 30),
          rec('beta', '198.51.100.4', 27960, ping: 40),
          rec('7 days', '198.51.100.5', 27960, ping: 50),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m);
    return m;
  }

  testWidgets('a letter jumps to the next server starting with it, again to the one after; colour codes do not count (L31a)', (tester) async {
    final m = await listed(tester);
    await tester.tap(find.text('Alpha'));
    await tester.pump();
    expect(m.selected!.rec.name, 'Alpha');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(m.selected!.rec.name, '^1Bravo');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(m.selected!.rec.name, 'beta');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(m.selected!.rec.name, '^1Bravo');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
    await tester.pump();
    expect(m.selected!.rec.name, '7 days');
    expect(m.selection.length, 1);
  });

  testWidgets('Esc drops a selection of several rows, the focused row stays (L31a)', (tester) async {
    final m = await listed(tester);
    await tester.tap(find.text('Alpha'));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(m.selection.length, 5);
    final focus = m.selected;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(m.selection.length, 1);
    expect(m.selected, same(focus));
  });
}
