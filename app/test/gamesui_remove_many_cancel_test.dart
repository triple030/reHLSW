// 08 G0b, GD9b: Remove... (N games) uninstalls the games one after the other; a Cancel in one Uninstall window ends the
// whole removal, the games after it keep their files and their entries.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('08 GD9b a Cancel in the first Uninstall window of Remove (2 games) leaves the second game alone', (t) async {
    final fs = MemLibFs();
    for (final k in <String>['alpha-game', 'bravo-game']) {
      fs.put('/games/$k/$gameMarker', utf8.encode('quakeworld'));
      for (var i = 0; i < 450; i++) {
        fs.put('/games/$k/maps/m$i.bsp', <int>[i & 255]);
      }
    }
    final lib = Library(fs, '/user')
      ..entries.addAll(<LibraryEntry>[
        LibraryEntry(id: 'a')
          ..title = 'Alpha'
          ..path = '/games/alpha-game'
          ..gameKey = 'quakeworld',
        LibraryEntry(id: 'b')
          ..title = 'Bravo'
          ..path = '/games/bravo-game'
          ..gameKey = 'quakeworld',
      ]);
    final app = AppLibrary(catalog, lib, fs: fs);
    final settings = plat.Settings();
    final ui = UiSettings(settings);
    final flows = GamesFlows(app, settings, sys: GamesSys(windows: false));
    t.view.physicalSize = const Size(900, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext host;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: ui.colors,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (c) {
                  host = c;
                  return const SizedBox.expand();
                },
              ),
            ],
          ),
        ),
      ),
    );
    final rows = gameRows(app).mine.where((r) => r.entry != null).toList();
    expect(rows.length, 2);
    final done = flows.removeMany(host, rows, (title, text, buttons) async {
      expect(buttons, <String>['Remove from list', 'Uninstall', 'Cancel']);
      return 'Uninstall';
    });
    // frames without timers: the first window stands before its job has run
    await t.pump();
    await t.pump();
    expect(_key('dialog-button:Cancel'), findsOneWidget, reason: 'the first game is being removed');
    await t.tap(_key('dialog-button:Cancel'));
    await t.pump(const Duration(milliseconds: 1));
    await t.pump();
    expect(_key('dialog-button:Close'), findsOneWidget, reason: 'the window tells the stop');
    await t.tap(_key('dialog-button:Close'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 5));
    }
    await t.pumpAndSettle();
    await done;
    expect(fs.files('/games/bravo-game/maps').length, 450, reason: 'the second game was not asked to go');
    expect(lib.byId('b'), isNotNull);
    expect(lib.byId('b')!.incomplete, isFalse);
  });
}
