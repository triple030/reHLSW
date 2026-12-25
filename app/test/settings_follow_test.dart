// An open Settings window follows the library and the game files (13 S19k); "Master servers..." with Settings open is
// not kept for the next Settings window (08 G23g).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/settings/settings_window.dart' show SettingsHost;
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, shippedKeys;

const String hut = '''
games:
  hutshooter:
    title: Hut Shooter
    family: q3
    lan-ports: [29070]
''';

void main() {
  test('13 S19k: Master Servers and Supported Games follow a game added or removed and installed or not while Settings is open', () {
    final w = World();
    AddGameHooks.shippedKeys = () => shippedKeys;
    addTearDown(() => AddGameHooks.shippedKeys = null);
    final ctl = SettingsController(ui: UiSettings(plat.Settings()), catalog: w.catalog, fs: plat.MemFs(), userDir: '/user', library: w.lib, masterGame: 'quake3');
    addTearDown(ctl.dispose);
    var told = 0;
    ctl.addListener(() => told++);
    bool listed(String key) => ctl.filteredMasterGames.any((g) => g.def?.key == key);
    bool supported(String key) => ctl.supportedGames.any((r) => r.game.key == key);
    bool installed(String key) => ctl.supportedGames.firstWhere((r) => r.game.key == key).installed;
    expect((listed('hutshooter'), supported('hutshooter')), (false, false));

    // Add a game in the Games window: the game file is read again, the library tells its windows
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode(hut));
    w.catalog.reload(w.build());
    w.lib.lib.entries.add(LibraryEntry(id: 'hut-1')
      ..title = 'Hut Shooter'
      ..gameKey = 'hutshooter'
      ..exePath = '/games/hut/hut.exe');
    w.lib.touched();
    expect(told, greaterThan(0), reason: 'the open page draws again');
    expect(listed('hutshooter'), isTrue, reason: 'Master Servers lists the new game');
    expect((supported('hutshooter'), installed('hutshooter')), (true, true));
    expect(ctl.selectedMaster.def?.key, 'quake3', reason: 'the chosen game stays');

    // Uninstall: installed no more
    told = 0;
    w.lib.lib.entries.clear();
    w.lib.touched();
    expect(told, greaterThan(0));
    expect(installed('hutshooter'), isFalse);

    // Remove game with the game chosen: it leaves, the first entry is chosen
    ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.def?.key == 'hutshooter'));
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode('games:\n'));
    w.catalog.reload(w.build());
    w.lib.touched();
    expect((listed('hutshooter'), supported('hutshooter')), (false, false));
    expect(ctl.selectedMaster.id, ctl.filteredMasterGames.first.id);
  });

  test('08 G23g: Master servers... with Settings open only brings it to the front; the next Settings opens as it would', () {
    addTearDown(() {
      WindowViews.instance.viewsAre(const <int>[]);
      SettingsHost.pendingMasterGame = '';
    });
    var opened = 0;
    WindowViews.instance
      ..opened(901, 'settings')
      ..viewsAre(const <int>[901]);
    SettingsHost.openAtMasters('wolfenstein_et', () => opened++);
    expect(opened, 1);
    expect(SettingsHost.pendingMasterGame, '', reason: 'the open window comes to the front; nothing waits for the next one');
    WindowViews.instance.viewsAre(const <int>[]);
    SettingsHost.openAtMasters('wolfenstein_et', () => opened++);
    expect((opened, SettingsHost.pendingMasterGame), (2, 'wolfenstein_et'), reason: 'a new Settings window opens at the game');
  });

}
