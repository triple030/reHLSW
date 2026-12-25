// 08 G23c (old app ServersActions.MenuFor): "Master servers..." opens Settings, Master Servers, at the game.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  tearDown(() {
    openMasterServers = null;
    SettingsHost.pendingMasterGame = '';
  });

  test('Settings opened for a game: Master Servers tab, that game chosen', () {
    final m = model(net: q3Net());
    final ctl = SettingsController(ui: UiSettings(m.settings), catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: SettingsTab.masters, masterGame: 'wolfenstein_et');
    addTearDown(ctl.dispose);
    expect(ctl.tab, SettingsTab.masters);
    expect(ctl.selectedMaster.def?.key, 'wolfenstein_et');
  });

  testWidgets('the Games menu entry is live and names the game', (t) async {
    final opened = <String>[];
    openMasterServers = opened.add;
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final lib = library(entries: entries());
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}))),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.text('Wolfenstein: Enemy Territory'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('games-menu:Master servers...')));
    await t.pumpAndSettle();
    expect(opened, ['wolfenstein_et']);
  });
}
