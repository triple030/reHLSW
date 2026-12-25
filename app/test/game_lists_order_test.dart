// Every list of games in the app in one order (05 L14: case blind, a roman numeral II to X as its
// number, QuakeWorld as Quake 1), and the same games where the lists mean the same thing.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'library_test.dart' show library;
import 'support.dart';

void main() {
  test('order: Doom, Doom II, Doom 3; QuakeWorld before Quake 2; C&C Renegade under C', () {
    final o = orderGames(['Quake 2', 'Doom 3', 'QuakeWorld', 'Doom II', 'Doom', 'C&C Renegade', 'Call of Duty', 'Rune']);
    expect(o, ['C&C Renegade', 'Call of Duty', 'Doom', 'Doom II', 'Doom 3', 'QuakeWorld', 'Quake 2', 'Rune']);
  });

  test('every game list of the program is in list order (05 L14)', () {
    final m = model();
    final lists = <String, List<String>>{};
    for (final tab in ServersTab.values) {
      m.setTab(tab);
      lists['all games ${tab.name}'] = m.allGames;
      lists['Game box ${tab.name}'] = [for (final g in m.gameChoices) if (!g.contains(ServersModel.modSep)) g];
      lists['picker ${tab.name}'] = m.pickerSections('').last.$2;
    }
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: plat.MemFs(), userDir: '/u');
    lists['Settings Masters'] = [for (final g in ctl.filteredMasterGames) if (g.def != null) g.name];
    lists['Settings Games'] = [for (final r in ctl.supportedGames) r.game.name];
    lists['Add a game presets'] = [for (final g in presetGames(catalog)) g.name];
    lists['Available games'] = [for (final r in gameRows(library()).available) r.title];
    final bad = <String>[];
    for (final e in lists.entries) {
      final want = orderGames(e.value);
      for (var i = 0; i < want.length; i++) {
        if (want[i] != e.value[i]) {
          bad.add('${e.key}: "${e.value[i]}" at ${i + 1}, list order "${want[i]}"');
          break;
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('My games are in list order too (08 G6)', () {
    LibraryEntry e(String id, String key, String title) => LibraryEntry(id: id)
      ..gameKey = key
      ..title = title
      ..exePath = 'C:\\Games\\$id\\x.exe';
    final lib = library(entries: [e('d3', 'doom3', 'Doom 3'), e('d2', 'doom2', 'Doom II'), e('q2', 'quake2', 'Quake 2'), e('qw', 'quakeworld', 'QuakeWorld')]);
    expect([for (final r in gameRows(lib).mine) r.title], ['Doom II', 'Doom 3', 'QuakeWorld', 'Quake 2']);
  });

  test('the Settings lists, the Add a game presets and the all games list hold the same games', () {
    final m = model()..setTab(ServersTab.lists);
    final all = {for (final g in m.allGames) if (catalog.byName(g) != null) g};
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: plat.MemFs(), userDir: '/u');
    expect({for (final g in ctl.filteredMasterGames) if (g.def != null) g.name}, all);
    expect({for (final r in ctl.supportedGames) r.game.name}, all);
    expect({for (final g in presetGames(catalog)) g.name}, all);
  });
}
