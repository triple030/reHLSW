// The program never shows the design's sample people and counts (samples like "Dana wrote"
// never stand in the real app). Parts that open nothing take no click.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';

import 'support.dart';

void main() {
  testWidgets('default app window never shows design sample people or counts', (t) async {
    final m = model();
    await pumpApp(t, m);
    for (final s in ['Dana', 'Ben', 'Dana wrote', '1 request', '1 update', 'player', 'Online, 3 friends online']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nav bar with real values: no sample lines, only built items take a click', (t) async {
    t.view.physicalSize = const Size(1200, 200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final picked = <int>[];
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: NavBar(
            selected: 1,
            onSelect: picked.add,
            serversSub: '72 listed',
            gamesSub: null,
            built: const <int>{0, 1},
          ),
        ),
      ),
    );
    for (final s in ['Dana wrote', '1 request', '1 update', 'player', 'Online, 3 friends online']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('72 listed'), findsWidgets);
    await t.tap(find.byKey(const ValueKey<String>('nav:Settings')), warnIfMissed: false);
    await t.tap(find.byKey(const ValueKey<String>('nav:Games')));
    expect(picked, [0]);
  });
}
