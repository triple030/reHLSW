// 08 G0a (old app CommonData): the client dim behind an available game. 08 G0b (old app GameList Multi, MenuForMany):
// several games chosen with Ctrl and Shift, removed at once.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  test('available games: uniform list without mixed version or client suffixes', () {
    final lib = library(entries: entries());
    final avail = gameRows(lib).available;
    expect(avail, isNotEmpty);
    expect(avail.every((r) => r.version.isEmpty), isTrue);
  });

  for (final skin in <String?>[null, '2003']) {
    testWidgets('Ctrl and Shift choose several games; Remove... (N games) asks once (${skin ?? 'reHLSW'})', (t) async {
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final lib = library(entries: [for (final e in entries()) e..manual = true]);
      final settings = plat.Settings();
      if (skin != null) {
        settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      final ui = UiSettings(settings);
      final flows = GamesFlows(lib, settings, sys: GamesSys(windows: false));
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: ui.colors,
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) => GamesWindow(library: lib, ui: ui, flows: flows, iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, FakeLauncher(), findServers: (_) {})),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      // reHLSW keys its rows by title; 2003 keys its icons by entry (two rows may share a title)
      Offset at(String title) {
        final row = key('game-row:$title');
        if (row.evaluate().isNotEmpty) {
          return t.getTopLeft(row) + const Offset(40, 8);
        }
        final id = gameRows(lib).mine.firstWhere((r) => r.title == title).id;
        return t.getCenter(key('game-icon:$id')) + const Offset(30, 0);
      }
      await t.tapAt(at('Counter-Strike 2'));
      await t.pump(const Duration(milliseconds: 600));
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.tapAt(at('Wolfenstein: Enemy Territory'));
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(at('Wolfenstein: Enemy Territory'), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(key('games-menu:Remove... (2 games)'), findsOneWidget);
      await t.tap(key('games-menu:Remove... (2 games)'));
      await t.pumpAndSettle();
      // 2003 paints the question's text itself
      if (skin == null) {
        expect(find.textContaining('Remove 2 games from the list?'), findsOneWidget);
        expect(find.textContaining('Your files stay where they are.'), findsOneWidget);
      }
      await t.tap(key('join-button:Remove'));
      await t.pumpAndSettle();
      expect([for (final e in lib.lib.entries) e.id], ['quake3-1']);

      // Shift picks a range
      lib.lib.entries.addAll(entries().where((e) => e.id != 'quake3-1'));
      lib.touched();
      await t.pump();
      await t.tapAt(at('Counter-Strike 2'));
      await t.pump(const Duration(milliseconds: 600));
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.tapAt(at('Wolfenstein: Enemy Territory'));
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump(const Duration(milliseconds: 600));
      await t.tapAt(at('Quake 3 Arena'), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(key('games-menu:Remove... (3 games)'), findsOneWidget);
    });
  }

  test('an incomplete entry: Resume install and Remove, never Launch (08 G8, G8a), and marked (incomplete) in rows', () {
    final e = entries().first
      ..clientName = 'ioquakezero'
      ..incomplete = true;
    final r = GameRow(id: e.id, gameKey: e.gameKey, title: 'Quake 3 Arena', version: '', entry: e);
    expect(gameMenu(r), ['Resume install', '', 'Remove (delete the files loaded so far)']);
    final lib = library(entries: [e]);
    final row = gameRows(lib, updates: {e.id: 'v2'}).mine.single;
    expect(row.version, 'ioquakezero (incomplete)');
    expect(row.update, isNull);
  });
}
