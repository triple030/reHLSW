// 08 G57a: a removed game or library entry leaves no trace: Delete game of Settings goes the way of Remove game, an
// entry takes its pictures with it, a game that left through an edited game file is no longer chosen.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, shippedKeys;
import 'support.dart' show FakeNet;

const String own = '''
games:
  hutshooter:
    title: Hut Shooter
    family: q3
    lan-ports: [29070]
''';

void main() {
  World world() {
    final w = World();
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode(own));
    w.catalog.reload(w.build());
    w.lib.lib.entries.add(
      LibraryEntry(id: 'hut-1')
        ..title = 'Hut Shooter'
        ..gameKey = 'hutshooter'
        ..exePath = '/games/hut/hut.exe',
    );
    for (final n in const ['hut-1-32.png', 'hut-1-16.png', 'exe-hut-1-00ff00ff-32.png', 'exe-hut-1-00ff00ff-16.png', 'hut-10-32.png', 'exe-hut-1-zz-32.png', 'game-hutshooter-32.png']) {
      w.fs.writeAtomic('/user/icons/$n', Uint8List(4));
    }
    AddGameHooks.shippedKeys = () => shippedKeys;
    AddGameHooks.reload = () => w.catalog.reload(w.build());
    addTearDown(() {
      AddGameHooks.shippedKeys = null;
      AddGameHooks.reload = null;
    });
    return w;
  }

  test('08 G57a: Remove from library takes the pictures of the entry with it, no other file', () {
    final w = world();
    final told = <String>[];
    w.lib.onRemoved = (key, name, entries) => told.add('$key|$name|${entries.join(',')}');
    expect(w.lib.removeEntry('hut-1'), isTrue);
    expect(w.fs.files('/user/icons')..sort(), <String>['exe-hut-1-zz-32.png', 'game-hutshooter-32.png', 'hut-10-32.png']);
    expect(told, <String>['||hut-1']);
    expect(w.lib.removeEntry('hut-1'), isFalse);
    expect(told, hasLength(1));
  });

  test('08 G57a, 13 S19c: Delete game of Settings removes an own game as Remove game does and tells the Servers model', () {
    final w = world();
    final settings = plat.Settings()
      ..set('games.pinned', 'quake3,hutshooter')
      ..set('games.recent', 'hutshooter')
      ..set('srv.tab', '${ServersTab.lan.id}')
      ..set('redist.skip.hut-1', '1');
    final m = ServersModel(catalog: w.catalog, net: FakeNet(), settings: settings, fs: plat.MemFs(), userDir: '/user');
    addTearDown(m.dispose);
    w.lib.onRemoved = (key, name, entries) => m.forgetGame(key, name, entries: entries);
    m.chooseGame('Hut Shooter');
    expect(m.game, 'Hut Shooter');
    SettingsController.reloadGames = AddGameHooks.reload;
    addTearDown(() => SettingsController.reloadGames = null);
    final ctl = SettingsController(ui: UiSettings(settings), catalog: w.catalog, fs: plat.MemFs(), userDir: '/user', library: w.lib, masterGame: 'hutshooter');
    addTearDown(ctl.dispose);
    expect(ctl.selectedMaster.def?.key, 'hutshooter');
    ctl.deleteUserGame();
    expect(ctl.noteError, isFalse, reason: ctl.note);
    expect(w.catalog.byKey('hutshooter'), isNull, reason: 'read again at once (01 rule 11c)');
    expect(w.lib.lib.entries, isEmpty);
    expect(w.fs.files('/user/icons')..sort(), <String>['exe-hut-1-zz-32.png', 'hut-10-32.png']);
    expect(ctl.filteredMasterGames.where((g) => g.def?.key == 'hutshooter'), isEmpty, reason: 'the page no longer lists it');
    expect(m.game, '');
    expect((settings.get('games.pinned'), settings.get('games.recent'), settings.get('srv.mru')), ('quake3', '', ''));
    expect(settings.ini.containsKey('redist.skip.hut-1'), isFalse);
  });

  test('08 G57a: a shipped game whose own block goes stays everywhere', () {
    final w = World();
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode(upsertGameText('', w.catalog.byKey('quake3')!).text!));
    AddGameHooks.shippedKeys = () => shippedKeys;
    addTearDown(() => AddGameHooks.shippedKeys = null);
    final settings = plat.Settings()..set('games.pinned', 'quake3');
    final m = ServersModel(catalog: w.catalog, net: FakeNet(), settings: settings, fs: plat.MemFs(), userDir: '/user');
    addTearDown(m.dispose);
    m.chooseGame('Quake 3 Arena');
    m.forgetGame('quake3', 'Quake 3 Arena');
    expect(m.game, 'Quake 3 Arena');
    expect(settings.get('games.pinned'), 'quake3');
  });

  test('08 G57a (01 rule 11c): a game that left through an edited game file is no longer the chosen game; its pin stays for a block put back', () {
    final w = world();
    final settings = plat.Settings()
      ..set('games.pinned', 'hutshooter')
      ..set('srv.tab', '${ServersTab.lan.id}');
    final m = ServersModel(catalog: w.catalog, net: FakeNet(), settings: settings, fs: plat.MemFs(), userDir: '/user');
    addTearDown(m.dispose);
    m.chooseGame('Hut Shooter');
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode('games:\n'));
    w.catalog.reload(w.build());
    m.touched();
    expect(m.game, '');
    expect(settings.get('srv.game.${ServersTab.lan.id}'), '');
    expect(m.pinned, isEmpty);
    expect(settings.get('games.pinned'), 'hutshooter');
    w.fs.writeAtomic('/user/games_user.yml', utf8.encode(own));
    w.catalog.reload(w.build());
    m.touched();
    expect(m.pinned, <String>['Hut Shooter']);
  });
}
