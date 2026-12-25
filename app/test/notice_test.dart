// L32: a footer notice goes after 4 s (200 ms fade), a new one starts the 4 s again, hovering keeps nothing.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('a notice shows 4 s, fades, the count line comes back; a new notice restarts the time; hover does not keep it', (t) async {
    var clock = DateTime(2026, 11, 27, 12);
    // Hide fake servers on (off by default): the 20 servers of q3Net without its farm of 62
    final m = model(net: q3Net(), now: () => clock)..setFilters(fake: true);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    final line = find.byKey(const ValueKey<String>('count-line'));
    String shown() => (t.widget<Text>(line.last).textSpan! as TextSpan).toPlainText();
    expect(shown(), startsWith('20 servers'));
    m.note = 'Copied 203.0.113.12:27962';
    m.touched();
    await t.pump();
    expect(shown(), contains('Copied 203.0.113.12:27962'));
    // the pointer rests on the notice: it still goes
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(line.last));
    addTearDown(mouse.removePointer);
    clock = clock.add(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 3));
    expect(shown(), contains('Copied'));
    // a new notice: 4 s again from now
    m.note = '1 server added, 0 already there';
    m.touched();
    clock = clock.add(const Duration(milliseconds: 3900));
    await t.pump(const Duration(milliseconds: 3900));
    expect(shown(), contains('1 server added'));
    clock = clock.add(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 250));
    expect(shown(), isNot(contains('1 server added')));
    expect(shown(), startsWith('20 servers'));
    expect(m.note, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
