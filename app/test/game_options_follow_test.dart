// An open Game Options window and changes made elsewhere (13 S52l): Move library while the window is open; the program
// field follows the entry, a typed field keeps the typed text, OK keeps the moved program.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_b.dart';

const String idA = '0a0a0a0a-0000-4000-8000-00000000000a';

String fieldText(WidgetTester t, String k) =>
    t.widget<EditableText>(find.descendant(of: key('game-options'), matching: find.descendant(of: key(k), matching: find.byType(EditableText)))).controller.text;

void main() {
  for (final skin in <String>['reHLSW', '2003', 'Retro Dark']) {
    for (final told in <bool>[true, false]) {
      testWidgets('13 S52l $skin: Move library while Options is open${told ? '' : ' (window not drawn again)'}: OK keeps the new program and the typed options', (t) async {
        final s = await pumpShell(
          t,
          skin,
          entries: <LibraryEntry>[
            LibraryEntry(id: idA)
              ..title = 'Quake 3 Arena'
              ..gameKey = 'quake3'
              ..path = '/games/q3a'
              ..exePath = '/games/q3a/quake3.exe'
              ..manual = false,
          ],
        );
        putExe(s.w, '/games/q3a/quake3.exe');
        s.w.fs.put('/games/q3a/$gameMarker', <int>[0x71]);
        await openGames(t, skin);
        await t.tapAt(gameRowOf(t, s.w.lib, idA), buttons: kSecondaryButton);
        await step(t);
        await t.tap(key('games-menu:Options...'));
        await step(t);
        expect(fieldText(t, 'options:exe'), '/games/q3a/quake3.exe');
        await t.enterText(find.descendant(of: key('options:launch'), matching: find.byType(EditableText)), '+set fs_game cpma');
        await step(t);
        // Move library of the Games window (its own window in the program)
        // the move gives the event loop a turn after each 1 MB (08 G5b): real timers
        expect(await t.runAsync(() => moveLibraryTo(s.w.lib.lib, '/moved', JobState())), isNull);
        final g = s.w.lib.lib.byId(idA)!;
        expect(g.exePath, '/moved/q3a/quake3.exe');
        if (told) {
          s.w.lib.touched();
          await step(t);
          expect(fieldText(t, 'options:exe'), '/moved/q3a/quake3.exe', reason: '$skin: the program field follows the entry');
          expect(fieldText(t, 'options:launch'), '+set fs_game cpma', reason: '$skin: the typed field keeps the typed text');
        }
        await t.ensureVisible(key('options:ok'));
        await t.tap(key('options:ok'));
        await step(t);
        expect(g.exePath, '/moved/q3a/quake3.exe', reason: '$skin: OK never writes the old program back');
        expect(g.launchOptions, '+set fs_game cpma', reason: '$skin: the typed options win');
        expect(takeErrors(t), '');
        await endShell(t);
      });
    }
  }
}

Future<void> step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}
