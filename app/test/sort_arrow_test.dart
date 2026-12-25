// 13 S97a: the sorted column title of a classic kit draws one sort arrow, after its title, never the design's fixed pixels.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/kit_box.dart';

import 'skins_support.dart';

void main() {
  testWidgets('2003 Original: a sorted column title draws its face, edges and label, and no fixed arrow pixels', (t) async {
    final (m, _, _) = await pumpSkin(t, '2003');
    await t.tap(find.byKey(const ValueKey<String>('header:IP address')).first);
    await t.pump();
    expect(m.sortColumn, 'ip');
    final box = t.widget<KitBox>(find.descendant(of: find.byKey(const ValueKey<String>('header:IP address')).first, matching: find.byType(KitBox)).first);
    final drawn = <String>{
      for (final n in box.pick.root.children)
        if (!box.skip.contains(n.name)) n.name,
    };
    expect(drawn, <String>{'face', 'edge top-left', 'edge bottom-right', 'label'});

    final paint = t.widget<CustomPaint>(find.descendant(of: find.byWidget(box), matching: find.byType(CustomPaint)).first);
    final colors = (paint.painter! as KitPainter).colors;
    final painterA = KitPainter(box.pick, colors, skip: const <String>{'arrow'});
    final painterB = KitPainter(box.pick, colors, skip: const <String>{'arrow'});
    final painterC = KitPainter(box.pick, colors, skip: const <String>{});
    expect(painterA.shouldRepaint(painterB), isFalse);
    expect(painterA.shouldRepaint(painterC), isTrue);
    await settle(t);
  });
}
