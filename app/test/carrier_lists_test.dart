// The Doom carriers (Odamex, Zandronum) and games without an online source never stand as Internet
// games: not chosen, not in the sidebar of the Internet tab, a carrier's program counts as Doom and Doom II (03 rule 20a,
// 05 L14, L28, L29).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'support.dart';

void main() {
  test('choosing a carrier (Find servers of an Odamex entry, an old link) chooses Doom', () {
    final m = model()..setTab(ServersTab.internet);
    m.chooseGame('Odamex');
    expect(m.game, 'Doom');
    m.chooseGame('Zandronum');
    expect(m.game, 'Doom');
    expect(m.recentGames, isNot(contains('Zandronum')));
  });

  test('the sidebar never lists a carrier of an old setting; Internet only games with an online source', () {
    final m = model();
    m.settings
      ..set('games.pinned', 'quake3')
      ..set('games.recent', 'odamex,zandronum,farcry,xonotic');
    m.setTab(ServersTab.lists);
    expect(m.sidebarGames, ['Quake 3 Arena', 'Far Cry', 'Xonotic']);
    m.setTab(ServersTab.internet);
    expect(m.sidebarGames, ['Quake 3 Arena', 'Xonotic']);
    for (final g in m.sidebarGames) {
      expect(m.allGames, contains(g));
    }
    // the settings keep them for the other tabs
    expect(m.settings.get('games.pinned'), 'quake3');
  });

  test('an installed Odamex or Zandronum program counts as Doom and Doom II installed', () {
    final lib = library(entries: [
      LibraryEntry(id: 'oda')
        ..gameKey = 'odamex'
        ..title = 'Odamex'
        ..exePath = r'C:\Games\Odamex\odamex.exe',
    ]);
    expect(lib.installed, containsAll(<String>['Doom', 'Doom II']));
    expect(lib.installed, isNot(contains('Odamex')));
  });

  test('Doom II servers on another IWAD show as mod entries with their name (03 rule 20d, 05 L14c)', () async {
    ServersModel.iconExists = null;
    final rows = <ServerRecord>[
      for (var i = 0; i < 3; i++) rec('d$i', '198.51.100.${i + 1}', 10666, game: 'Doom II', map: 'MAP0$i'),
      for (var i = 0; i < 2; i++) rec('m$i', '198.51.100.${i + 11}', 10666, game: 'Doom II', map: 'MM2AIR').copyWith(folder: 'megagame'),
      rec('h', '198.51.100.21', 10666, game: 'Doom II', map: 'MAP01').copyWith(folder: 'heretic'),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{'Doom II': rows}))..setTab(ServersTab.internet);
    m.chooseGame('Doom II');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final mods = m.modsOf('Doom II');
    expect(m.gameChoices, contains(mods.first));
    expect([for (final e in mods) m.gameChoiceLabel(e)], ['Mega Man 8-bit Deathmatch (megagame)  [2]', 'Heretic  [1]']);
    expect(m.iconOf(mods.first), m.iconOf('Doom II'));
  });
}
