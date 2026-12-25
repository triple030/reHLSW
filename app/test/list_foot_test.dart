// 05 L34b: rows count as shown only above the Preview tab at the list's foot; reHLSW Retro has no tab there, its
// folded Preview band leaves an opener under the list (13 S100q).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'skins_support.dart';

void main() {
  for (final skin in const <String>['reHLSW', ...retroThemes]) {
    testWidgets('05 L34b $skin: the last row scrolls above the Preview tab, chosen rows stay above it', (t) async {
      // 20 rows in a window too low for them, Preview and the other bands closed
      final (m, ui, _) = await pumpSkin(t, skin, size: const Size(1200, 420), setUp: (ui) {
        ui
          ..setInfo(false)
          ..setFilters(false)
          ..setRcon(false);
      });
      // Hide fake servers on (off by default): the 20 servers of q3Net without its farm of 62
      m.setFilters(fake: true);
      await t.pump(const Duration(milliseconds: 300));
      expect(m.view.length, 20);
      final tab = find.byKey(ValueKey<String>(isRetro(skin) ? 'info:opener' : 'info-tab'));
      expect(tab, findsOneWidget);
      expect(find.byKey(const ValueKey<String>('info-tab')), isRetro(skin) ? findsNothing : findsOneWidget);
      // the keyboard goes to the end of the list
      m.select(m.view.first);
      await t.pump();
      await t.tapAt(t.getRect(find.byKey(ValueKey<String>('row:${m.view.first.key}'))).center);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pump();
      await t.pump();
      expect(m.selected, m.view.last);
      final last = find.byKey(ValueKey<String>('row:${m.view.last.key}'));
      expect(last, findsOneWidget);
      expect(t.getRect(last).bottom, lessThanOrEqualTo(t.getRect(tab).top), reason: 'the last row lies under the Preview tab');
      // the wheel reaches it too
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pump();
      await t.pump();
      expect(find.byKey(ValueKey<String>('row:${m.view.first.key}')), findsOneWidget);
      await settle(t);
    });
  }

  testWidgets('05 L34b, 13 S100q rows that all fit above the Preview opener: no scroll lane, nothing moves', (t) async {
    final (m, ui, _) = await pumpSkin(t, 'Windows 2000', size: const Size(1200, 800), setUp: (ui) {
      ui
        ..setInfo(false)
        ..setFilters(false)
        ..setRcon(false);
    });
    // Hide fake servers on (off by default): 20 rows fit, the farm of 62 would not
    m.setFilters(fake: true);
    await t.pump(const Duration(milliseconds: 300));
    expect(m.view.length, 20);
    final first = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
    final last = find.byKey(ValueKey<String>('row:${m.view.last.key}'));
    expect(first, findsOneWidget);
    expect(last, findsOneWidget);
    expect(t.getRect(last).bottom, lessThan(t.getRect(find.byKey(const ValueKey<String>('info:opener'))).top));
    await settle(t);
  });
}
