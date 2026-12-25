import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

// 05 L15a: every list of game names takes the same order (umlauts with their base letter), not only the Servers window.
class _WithUserGames implements CatalogFiles {
  _WithUserGames(this.base, this.userYaml);
  final CatalogFiles base;
  final String userYaml;
  @override
  String? shipped(String rel) => base.shipped(rel);
  @override
  String? user(String rel) => rel == 'games_user.yml' ? userYaml : null;
  @override
  int? userSize(String rel) => user(rel)?.length;
  @override
  List<String> userGameFiles() => const [];
}

void main() {
  test('Settings: Masters and Supported Games put an umlaut name with its base letter, as the game lists do', () {
    String game(String key, String title) => '  $key:\n    title: $title\n    query:\n      family: q3\n      lan-ports: 27960\n';
    final c = Catalog.build(_WithUserGames(DirCatalogFiles('../data'),
        'games:\n${game('oedland', 'Ödland')}${game('aergernis', 'Ärgernis')}${game('zzzork', 'Zzork')}'));
    expect(c.byKey('oedland')?.name, 'Ödland');
    final want = orderGames([for (final g in c.games) if (isListedGame(g)) g.name]);
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: c, fs: plat.MemFs(), userDir: '/user');
    final masters = [for (final g in ctl.filteredMasterGames) if (!g.isSteamAll) g.name];
    final supported = [for (final r in ctl.supportedGames) r.game.name];
    int at(List<String> l, String n) => l.indexOf(n);
    for (final l in [masters, supported]) {
      expect(at(l, 'Ödland'), lessThan(at(l, 'Zzork')));
      expect(at(l, 'Ärgernis'), lessThan(at(l, 'Zzork')));
    }
    // the same relative order as the sidebar's game list for these names
    List<String> mine(List<String> l) => [for (final n in l) if (n == 'Ödland' || n == 'Ärgernis' || n == 'Zzork' || n == 'Quake 3 Arena' || n == 'Doom') n];
    expect(mine(masters), mine(want));
    expect(mine(supported), mine(want));
  });
}
