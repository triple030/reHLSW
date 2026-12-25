// 08 G23b (old app GamesStore.Configure): a game with a config program has "Configure..." under Launch; it starts that program.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'support.dart';

void main() {
  testWidgets('08 G23b, 07 J10e: Configure... starts the config program and says why one did not start; a game without one has no entry', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final e = entries();
    e.first.configPath = r'C:\Games\Quake3\q3config.exe';
    final lib = library(entries: e);
    final launcher = FakeLauncher();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, launcher, findServers: (_) {})),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    final q3 = gameRows(lib).mine.firstWhere((r) => r.gameKey == 'quake3');
    expect(gameMenu(q3, config: true).take(2), ['Launch', 'Configure...']);
    expect(gameMenu(q3), isNot(contains('Configure...')));

    await t.tap(find.text('Wolfenstein: Enemy Territory'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('games-menu:Configure...')), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await t.tap(find.text('Quake 3 Arena'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('games-menu:Configure...')));
    await t.pumpAndSettle();
    expect(launcher.started.single.file, anyOf(r'C:\Games\Quake3\q3config.exe', 'wine'));

    // 07 J10e: a start that fails says why in the window
    launcher.fail = 'The game executable was not found: q3config.exe';
    await t.tap(find.text('Quake 3 Arena'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('games-menu:Configure...')));
    await t.pumpAndSettle();
    expect(launcher.started, hasLength(2));
    expect(find.textContaining('The game executable was not found: q3config.exe', findRichText: true), findsWidgets);
  });
}
