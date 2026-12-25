// Design rules (menus and lists): in the Games window list a typed letter or digit goes
// to the next game whose title starts with it, as in every menu, through the one shared rule ([letterJump]).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/menus.dart' show letterJump;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;

void main() {
  test('letterJump: next after the current one, case blind, round; none: null', () {
    final l = ['Arma 3', 'Black Mesa', 'Counter-Strike 2', 'counter-strike 1.6', 'Doom'];
    String at(int i) => l[i];
    expect(letterJump(l.length, -1, 'c', at), 2);
    expect(letterJump(l.length, 2, 'c', at), 3);
    expect(letterJump(l.length, 3, 'C', at), 2);
    expect(letterJump(l.length, 0, 'z', at), isNull);
    expect(letterJump(l.length, 0, 'c', at, choosable: (i) => i != 2), 3);
  });

  for (final classic in [false, true]) {
    testWidgets('Games window (${classic ? '2003 Original' : 'reHLSW'}): letters go to the game, round', (t) async {
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(290, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      LibraryEntry e(String id, String key, String title) => LibraryEntry(id: id)
        ..gameKey = key
        ..title = title
        ..exePath = 'C:\\Games\\$id\\x.exe';
      final lib = library(entries: [
        e('q3', 'quake3', 'Quake 3 Arena'),
        e('ut', 'ut99', 'Unreal Tournament'),
        e('d', 'doom', 'Doom'),
        e('u4', 'ut2004', 'Unreal Tournament 2004'),
      ]);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classic ? classic2003Original : RehlswColors.dark,
            metrics: RehlswMetrics.design,
            child: Overlay(
              initialEntries: [
                OverlayEntry(builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => k)),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      final rows = gameRows(lib);
      await t.tap(find.byKey(const ValueKey<String>('games-list')), warnIfMissed: false);
      await t.pump();
      final state = t.state<State<GamesWindow>>(find.byType(GamesWindow));
      String? sel() => (state as dynamic).selectedId as String?;
      // every row starting with U in list order (My games, then the free ones below: Unvanquished, Urban Terror), round
      final us = [for (final r in [...rows.mine, ...rows.available]) if (r.title.toLowerCase().startsWith('u')) r.id];
      expect(us.take(2), ['ut', 'u4']);
      final seen = <String?>[];
      for (var i = 0; i < us.length + 1; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
        await t.pump();
        seen.add(sel());
      }
      final at = us.indexOf(seen.first!);
      expect(seen, [for (var i = 0; i < us.length + 1; i++) us[(at + i) % us.length]]);
      while (sel() != 'ut') {
        await t.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
        await t.pump();
      }
      // from Unreal Tournament the next "d" walks through every available D game (e.g. Doom II, Doom 3), then round to Doom
      final ds = [for (final r in [...rows.mine, ...rows.available]) if (r.title.toLowerCase().startsWith('d')) r.id];
      final availDs = ds.where((id) => id.startsWith('free:')).toList();
      for (final id in availDs) {
        await t.sendKeyEvent(LogicalKeyboardKey.keyD, character: 'd');
        await t.pump();
        expect(sel(), id);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.keyD, character: 'd');
      await t.pump();
      expect(sel(), 'd');
      // the available games below take letters too
      final free = rows.available.where((r) => r.title.startsWith('X')).firstOrNull;
      if (free != null) {
        await t.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
        await t.pump();
        expect(sel(), free.id);
      }
    });
  }
}
