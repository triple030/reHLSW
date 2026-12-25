// 05 L28: the game picker lists every game with a list source once in Pinned + alphabetical All
// games (installed games are not pulled into a separate group at the top); toggling "Installed only" restricts the
// picker (both unfiltered and filtered) to installed games.
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/sidebar.dart' show GamePicker, GamePickerState;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  test('Default picker lists Pinned then alphabetical All games without pulling installed games to the top', () {
    final m = model(net: q3Net());
    m.installedGames = () => {'Half-Life (WON)', q3};
    m.togglePin('Counter-Strike 2');
    final parts = m.pickerSections('');
    expect([for (final p in parts) p.$1], ['Pinned', 'All games']);
    final names = [for (final p in parts) ...p.$2];
    final want = <String>{
      for (final g in catalog.games)
        if (hasInternetSource(g) && isListedGame(g)) g.name,
      for (final v in virtualGames) v.$1,
    };
    expect(names.toSet(), want);
    expect(names.length, want.length);
    expect(parts[0].$2, ['Counter-Strike 2']);
    expect(parts[1].$2, orderGames(parts[1].$2));
    // Installed games stay in alphabetical order inside All games (e.g., Battlefield 1942 comes before Quake 3 Arena)
    final all = parts[1].$2;
    expect(all.indexOf('Battlefield 1942'), lessThan(all.indexOf(q3)));
    for (final n in ['Counter-Strike 1.5', 'Half-Life (WON)', q3, 'Counter-Strike: Source', 'Counter-Strike 1.6', 'Half-Life (Steam)']) {
      expect(all, contains(n), reason: n);
    }
  });

  test('Installed only restricts both unfiltered and filtered picker sections to installed games', () {
    final m = model(net: q3Net());
    m.installedGames = () => {'Half-Life (WON)', q3};
    m.togglePin('Counter-Strike 2');
    m.togglePin(q3);

    expect(m.pickerInstalledOnly, isFalse);
    m.setPickerInstalledOnly(true);
    expect(m.pickerInstalledOnly, isTrue);
    expect(m.settings.get('games.picker.installedOnly'), '1');

    final parts = m.pickerSections('');
    expect([for (final p in parts) p.$1], ['Pinned', 'Installed']);
    // Only installed pinned games appear under Pinned (Counter-Strike 2 is not installed)
    expect(parts[0].$2, [q3]);
    // Counter-Strike 1.5 runs on installed Half-Life (WON)
    expect(parts[1].$2, orderGames(['Counter-Strike 1.5', 'Half-Life (WON)']));

    final filtered = m.pickerSections('stri');
    expect(filtered.single.$1, '');
    expect(filtered.single.$2, ['Counter-Strike 1.5']);
  });

  test('a filter: one flat list, best matches first (name starts with it, a word starts with it, inside), then by name', () {
    final m = model(net: q3Net());
    m.togglePin('Counter-Strike 2');
    final parts = m.pickerSections('stri');
    expect(parts.length, 1);
    expect(parts.single.$1, '');
    final l = parts.single.$2;
    expect(l, isNotEmpty);
    expect(l.every((g) => g.toLowerCase().contains('stri')), isTrue);
    final starts = m.pickerSections('half').single.$2;
    expect(starts.first.toLowerCase().startsWith('half'), isTrue);
    // "Counter-Strike" has a word starting with "strike": before names holding it only inside
    final word = m.pickerSections('strike').single.$2;
    expect(word.first, startsWith('Counter-Strike'));
  });

  testWidgets('Installed only check box in the game picker popup toggles the list live', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m);
    m.installedGames = () => {'Half-Life (WON)', q3};

    await t.tap(find.byKey(const ValueKey<String>('game-picker')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('popup-heading:All games')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('popup-heading:Installed')), findsNothing);

    await t.tap(find.byKey(const ValueKey<String>('game-picker:installed-only')));
    await t.pumpAndSettle();
    expect(m.pickerInstalledOnly, isTrue);
    expect(find.byKey(const ValueKey<String>('popup-heading:Installed')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('popup-heading:All games')), findsNothing);
    expect(find.byKey(const ValueKey<String>('popup:$q3')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('popup:Xonotic')), findsNothing);
  });

  testWidgets('Down and Up choose a row of the picker and keep it in view, Enter takes it', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m);
    final names = [for (final p in m.pickerSections('')) ...p.$2];
    await t.tap(find.byKey(const ValueKey<String>('game-picker')));
    await t.pumpAndSettle();
    final popup = find.byKey(const ValueKey<String>('game-picker-popup'));
    for (var i = 0; i < 40; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
    }
    await t.pumpAndSettle();
    final box = t.getRect(popup), row = t.getRect(find.byKey(ValueKey<String>('popup:${names[39]}')));
    expect(row.top >= box.top && row.bottom <= box.bottom, isTrue, reason: '$row in $box');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(popup, findsNothing);
    expect(m.game, names[38]);
  });

  testWidgets('the picker opens inside a small window', (t) async {
    t.view.physicalSize = const Size(260, 240);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final picker = GlobalKey<GamePickerState>();
    await t.pumpWidget(RehlswHost(child: SizedBox(width: 200, child: GamePicker(key: picker, model: model(net: q3Net())))));
    picker.currentState!.open();
    await t.pumpAndSettle();
    final box = t.getRect(find.byKey(const ValueKey<String>('game-picker-popup')));
    expect(box.left >= 0 && box.top >= 0 && box.right <= 260 && box.bottom <= 240, isTrue, reason: '$box');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ArrowUp from -1 wraps to last row and Enter selects the highlighted row', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m);
    final names = [for (final p in m.pickerSections('')) ...p.$2];
    await t.tap(find.byKey(const ValueKey<String>('game-picker')));
    await t.pumpAndSettle();

    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('game-picker-popup')), findsNothing);
    expect(m.game, names.last);
    await t.pumpWidget(const SizedBox());
  });
}
