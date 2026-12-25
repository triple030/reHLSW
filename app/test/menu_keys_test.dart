// design rules, menus: the keyboard chooses in an open list (first letter, arrows, Enter).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('2003 Original: a typed letter goes to the next game that starts with it, Enter chooses it', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setFilters(true);
    await pumpApp(t, m, ui: ui, size: const Size(1200, 4000));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('filter:game')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));

    final games = m.gameChoices;
    final withU = <String>[for (final g in games) if (g.toLowerCase().startsWith('u')) g];
    expect(withU.length, greaterThan(1));
    await t.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
    await t.pump();
    // the second press goes on to the next one
    await t.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(m.game, withU[1]);

    // arrows: one down from the chosen game
    await t.tap(find.byKey(const ValueKey<String>('filter:game')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(m.game, games[games.indexOf(withU[1]) + 1]);
  });

  testWidgets('Home, End, Page Down and Page Up move in a long list, Page by 15 entries (old menu keys)', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setFilters(true);
    await pumpApp(t, m, ui: ui, size: const Size(1200, 4000));
    await t.pump();
    Future<String> pick(List<LogicalKeyboardKey> keys) async {
      await t.tap(find.byKey(const ValueKey<String>('filter:game')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      for (final k in keys) {
        await t.sendKeyEvent(k);
        await t.pump();
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      return m.boxGame;
    }

    // the box starts with All games (05 L14e)
    final games = m.boxChoices;
    expect(games.length, greaterThan(40));
    expect(await pick([LogicalKeyboardKey.end]), games.last);
    expect(await pick([LogicalKeyboardKey.home]), games.first);
    expect(await pick([LogicalKeyboardKey.home, LogicalKeyboardKey.pageDown]), games[15]);
    expect(await pick([LogicalKeyboardKey.home, LogicalKeyboardKey.pageDown, LogicalKeyboardKey.pageDown, LogicalKeyboardKey.pageUp]), games[15]);
    expect(await pick([LogicalKeyboardKey.home, LogicalKeyboardKey.pageDown, LogicalKeyboardKey.pageUp, LogicalKeyboardKey.pageUp]), games.first);
  });
}
