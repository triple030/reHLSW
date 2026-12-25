// 13 S19c (old app ServersMastersPage): the Master Servers page of 2003, 2005, 2007 with the reHLSW lists switch,
// New game..., Delete game and Config files.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/games/game_options.dart' show GameOptionsBody;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

(SettingsController, plat.MemFs) controller({String? skin}) {
  final fs = plat.MemFs();
  final s = plat.Settings();
  if (skin != null) {
    s
      ..set('ui.skin', skin)
      ..set('ui.theme', '$skin Original');
  }
  final ctl = SettingsController(ui: UiSettings(s), catalog: catalog, fs: fs, userDir: '/user', initialTab: SettingsTab.masters);
  return (ctl, fs);
}

void main() {
  test('Delete game takes only a game of games_user.yml', () {
    final (ctl, fs) = controller();

    final q3 = catalog.byKey('quake3')!;
    final ut = catalog.byKey('ut99')!;
    fs.write('/user/games_user.yml', utf8.encode(upsertGameText('', q3).text!));
    ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.id == ut.key));
    ctl.deleteUserGame();
    expect(ctl.note, 'Only games you added yourself can be deleted.');
    ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.id == q3.key));
    ctl.deleteUserGame();
    expect(ctl.note, contains('deleted'));
    expect(utf8.decode(fs.read('/user/games_user.yml')!), isNot(contains('quake3:')));
    ctl.selectMasterGame(ctl.filteredMasterGames.first);
    ctl.deleteUserGame();
    expect(ctl.note, 'Choose a game first.');
    ctl.dispose();
  });

  for (final skin in <String?>['2003', '2005', '2007', null]) {
    testWidgets('Master Servers page (${skin ?? 'reHLSW'}): switch and old buttons only in the classic looks', (t) async {
      final (ctl, _) = controller(skin: skin);
      addTearDown(ctl.dispose);
      var opened = 0;
      final before = GameOptionsBody.openUserGames;
      GameOptionsBody.openUserGames = () => opened++;
      addTearDown(() => GameOptionsBody.openUserGames = before);
      await t.pumpWidget(
        RehlswHost(
          colors: ctl.ui.colors,
          child: SizedBox(
            width: SettingsWindow.defaultSize.width,
            height: SettingsWindow.defaultSize.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (skin == null) {
        expect(key('settings:masters-service'), findsNothing);
        expect(key('settings:masters:New game...'), findsNothing);
        return;
      }
      expect(key('settings:masters-service'), findsNothing);
      for (final b in <String>['New game...', 'Delete game', 'Config files']) {
        expect(key('settings:masters:$b'), findsOneWidget, reason: b);
      }
      await t.tap(key('settings:masters:Config files'));
      await t.pump();
      expect(opened, 1);
    });
  }
}
