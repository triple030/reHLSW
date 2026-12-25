// 05 L25b: with kept column widths narrower than the list (a kept profile: Servers 376 in a 1780 px window) the
// column titles of the old skins still reach the right edge of the list: the empty rest is one title cell.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'skins_support.dart';

void main() {
  for (final skin in const <String>['2003']) {
    testWidgets('$skin: the titles end where the list ends, whatever widths are kept', (t) async {
      await pumpSkin(
        t,
        skin,
        size: const Size(1780, 900),
        setUp: (ui) => ui.setColumnWidths(<String, double>{'IP address': 167, 'Servers': 376, 'Game': 157, 'Version': 112}),
      );
      await t.pump(const Duration(milliseconds: 200));
      final header = t.getRect(find.byKey(const ValueKey<String>('header:servers')));
      // the last title cell (the rest) ends at the header's right edge or beyond (clipped), never before it
      var right = 0.0;
      for (final e in find.descendant(of: find.byKey(const ValueKey<String>('header:servers')), matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('header:') && (w.key! as ValueKey<String>).value != 'header:servers')).evaluate()) {
        final r = t.getRect(find.byElementPredicate((x) => x == e));
        if (r.right > right) right = r.right;
      }
      expect(header.width, greaterThan(1500));
      expect(right, greaterThanOrEqualTo(header.right - 1), reason: '$skin: titles end at $right, the list at ${header.right}');
      await settle(t);
    });
  }
}
