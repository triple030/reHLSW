// 08 G23f: Game Options takes a shown version in every skin and theme; OK shows it in the Games list, Cancel keeps the
// old one, the keyboard reaches the field.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_b.dart';
import 'skins_support.dart';

const String _id = '0c0c0c0c-0000-4000-8000-00000000000c';
const String _q3 = 'Quake 3 Arena';

Future<void> _step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

String _note(Shell s) => gameRows(s.w.lib).mine.firstWhere((r) => r.id == _id).version;

Future<void> _options(WidgetTester t, Shell s, String skin) async {
  await t.tapAt(gameRowOf(t, s.w.lib, _id), buttons: kSecondaryButton);
  await _step(t);
  await t.tap(key('games-menu:Options...'));
  await _step(t);
  expect(key('options:shown-version'), findsOneWidget, reason: '$skin: Game Options has the Shown version field');
}

bool _focused(WidgetTester t, String k) {
  final f = find.descendant(of: key(k), matching: find.byType(EditableText));
  return f.evaluate().isNotEmpty && t.widget<EditableText>(f).focusNode.hasFocus;
}

void main() {
  for (final skin in everySkin) {
    testWidgets('08 G23f $skin: a shown version typed in Game Options names the row after OK; Cancel keeps the old one; Tab reaches it', (t) async {
      final s = await pumpShell(t, skin, entries: <LibraryEntry>[entry(_id, 'quake3', _q3, exe: '/games/q3a/quake3.exe', version: '1.32c')]);
      putExe(s.w, '/games/q3a/quake3.exe');
      await openGames(t, skin);
      expect(_note(s), '1.32c');
      // Cancel: the typed text goes
      await _options(t, s, skin);
      await t.ensureVisible(key('options:shown-version'));
      await t.enterText(key('options:shown-version'), 'Cancelled 1');
      await t.ensureVisible(key('options:cancel'));
      await t.tap(key('options:cancel'));
      await _step(t);
      final e = s.w.lib.lib.byId(_id)!;
      expect(e.customVersion, '', reason: '$skin: Cancel keeps the old one');
      expect(_note(s), '1.32c');
      // the keyboard: Tab from the config program field reaches the field (13 S56a)
      await _options(t, s, skin);
      expect(fieldText(t, 'options:shown-version'), '', reason: '$skin: a cancelled text does not come back');
      await t.ensureVisible(key('options:config'));
      await t.tap(key('options:config'));
      await t.pump();
      for (var i = 0; i < 12 && !_focused(t, 'options:shown-version'); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      expect(_focused(t, 'options:shown-version'), isTrue, reason: '$skin: Shown version is a Tab stop');
      await t.enterText(key('options:shown-version'), 'LAN build 7');
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await _step(t);
      expect(e.customVersion, 'LAN build 7');
      expect(_note(s), 'LAN build 7', reason: '$skin: the Games list names the row by the typed version');
      if (skin == 'reHLSW' || isRetro(skin)) {
        expect(shownText(t, 'game-version:$_q3'), 'LAN build 7', reason: '$skin: the row draws it');
      }
      final again = Library(s.w.fs, '/user')..load();
      expect(again.byId(_id)!.customVersion, 'LAN build 7', reason: 'kept in library.json for a restart');
      // emptied: automatic again
      await _options(t, s, skin);
      expect(fieldText(t, 'options:shown-version'), 'LAN build 7');
      await t.enterText(key('options:shown-version'), '');
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await _step(t);
      expect(_note(s), '1.32c', reason: '$skin: empty is automatic');
      expect(takeErrors(t), '');
      await endShell(t);
    });
  }
}
