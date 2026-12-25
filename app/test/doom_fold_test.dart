// 03 rule 20a: Odamex and Zandronum are how Doom servers are asked, not games of their own.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

ServerRecord rec(String game, String map, int port) =>
    ServerRecord(name: 'Server $port', game: game, players: 2, max: 8, map: map, pingMs: 20, host: '192.168.1.20', port: port, queryPort: port);

void main() {
  test('a carrier row shows under Doom (ExMy or no map yet) or Doom II; other games stay (03 rule 20a)', () {
    expect(shownGameName(catalog, 'Odamex', 'E1M1'), 'Doom');
    expect(shownGameName(catalog, 'Zandronum', 'e2m8'), 'Doom');
    expect(shownGameName(catalog, 'Odamex', ''), 'Doom');
    expect(shownGameName(catalog, 'Zandronum', 'MAP01'), 'Doom II');
    expect(shownGameName(catalog, 'Doom II', 'E1M1'), 'Doom II');
    expect(shownGameName(catalog, 'Quake 3 Arena', 'E1M1'), 'Quake 3 Arena');
    expect(shownGameName(catalog, 'No such game', 'E1M1'), 'No such game');
  });

  test('Doom and Doom II are asked through both carriers, every other game as itself', () {
    expect(<String>[for (final g in askedAs(catalog, catalog.byKey('doom')!)) g.key], unorderedEquals(<String>['odamex', 'zandronum']));
    expect(<String>[for (final g in askedAs(catalog, catalog.byKey('doom2')!)) g.key], unorderedEquals(<String>['odamex', 'zandronum']));
    expect(<String>[for (final g in askedAs(catalog, catalog.byKey('odamex')!)) g.key], <String>['odamex']);
    expect(<String>[for (final g in askedAs(catalog, catalog.byName('Quake 3 Arena')!)) g.name], <String>['Quake 3 Arena']);
  });

  test('no game list offers the carriers (03 rule 20a)', () {
    final m = model()..setTab(ServersTab.lan);
    for (final list in <List<String>>[m.allGames, m.gameChoices]) {
      expect(list, containsAll(<String>['Doom', 'Doom II']));
      expect(list, isNot(contains('Odamex')));
      expect(list, isNot(contains('Zandronum')));
    }
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: plat.MemFs(), userDir: '/u');
    final supported = <String>[for (final r in ctl.supportedGames) r.game.name];
    expect(supported, contains('Doom'));
    expect(supported, isNot(contains('Odamex')));
    expect(supported, isNot(contains('Zandronum')));
  });

  test('the filter Game box: the tab list in list order, Internet without games that have no online source (05 L14b)', () {
    final m = model()..setTab(ServersTab.internet);
    expect(m.gameChoices, orderGames(m.gameChoices));
    expect(m.gameChoices, isNot(contains('Far Cry')));
    final i = m.gameChoices.indexOf('C&C Renegade');
    expect(m.gameChoices[i - 1].toLowerCase().compareTo('c') < 0 || m.gameChoices[i - 1].startsWith('B'), isTrue);
    expect(m.gameChoices[i + 1], startsWith('C'));
    expect(m.iconOf('Half-Life (Xash3D)'), m.iconOf('Half-Life (Steam)'));
    m.setTab(ServersTab.lan);
    expect(m.gameChoices, contains('Far Cry'));
  });

  test('LAN rows of the carriers stand under Doom and Doom II', () async {
    final m = model(net: FakeNet(lan: <ServerRecord>[rec('Odamex', 'E1M1', 10666), rec('Zandronum', 'MAP07', 10667)]))..setTab(ServersTab.lan);
    await m.searchLan();
    expect(m.lanGames, <String>['Doom', 'Doom II']);
    expect(<String>[for (final r in m.lan.rows) r.rec.game], <String>['Doom', 'Doom II']);
  });
}
