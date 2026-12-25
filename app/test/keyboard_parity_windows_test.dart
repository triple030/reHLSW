// 13 S56a for these windows (Credits, News, crash notice, Game files, New game, Server lists, Steam key
// hint), every skin: Tab reaches every control that takes a click, Escape closes the dialog.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/dialog_shots.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show showSteamKeyHint;
import 'package:rehlsw/ui/servers/lists_parts.dart' show showServerLists;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'keyboard_windows_test.dart' show colorsOf, host, report, skins, walkKeys;
import 'library_test.dart' show library;
import 'support.dart';

void main() {
  setUp(() => dialogWindows = false);

  const shots = <String>['credits', 'game-files', 'new-game'];
  for (final (skin, theme) in skins) {
    for (final name in <String>[...shots, 'server-lists', 'steam-key-hint']) {
      testWidgets('$skin $name by keys', (t) async {
        t.view.physicalSize = const Size(1100, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final settings = plat.Settings()..set('ui.density', 'compact');
        if (skin != 'reHLSW') {
          settings
            ..set('ui.skin', skin)
            ..set('ui.theme', theme);
        }
        late BuildContext ctx;
        await t.pumpWidget(host(colorsOf(theme), const Size(1000, 800), Builder(builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        })));
        await t.pump();
        final lib = library(entries: const []);
        if (shots.contains(name)) {
          showDialogShot(ctx, name, lib, GamesFlows(lib, settings, sys: GamesSys(windows: false)));
        } else if (name == 'server-lists') {
          unawaited(showServerLists(ctx, model(settings: settings), null));
        } else {
          unawaited(showSteamKeyHint(ctx, 12));
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byType(ModalScrim), findsWidgets, reason: 'the dialog is open');
        final r = await walkKeys(t, dialog: true);
        report('$skin $name', r);
        expect(r.missed, isEmpty);
        expect(r.bare, isEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(ModalScrim), findsNothing, reason: 'Escape closes $name');
        await t.pump(const Duration(seconds: 5));
      });
    }
  }
}
