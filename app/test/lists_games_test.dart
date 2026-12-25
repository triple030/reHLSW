// 05 L24: Lists and History list the games of their entries with "All games" first; a game chosen
// there was a hidden filter (Favorites of two games showed only one).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

ServerRecord hl(String name, String host, String game, String folder) =>
    rec(name, host, 27015, game: game, map: 'de_dust2', mode: '', version: '').copyWith(folder: folder);

final List<ServerRecord> won = [
  hl('Old CS one', '198.51.100.51', 'Half-Life (WON)', 'cstrike'),
  hl('Old CS two', '198.51.100.52', 'Half-Life (WON)', 'cstrike'),
];
final List<ServerRecord> steam = [
  hl('HL dm', '198.51.100.61', 'Half-Life (Steam)', 'valve'),
];
final List<ServerRecord> cs16 = [
  hl('CS new', '198.51.100.62', 'Counter-Strike 1.6', 'cstrike'),
];

FakeNet hlNet() => FakeNet(
  internet: {'Half-Life (WON)': won, 'Half-Life (Steam)': steam, 'Counter-Strike 1.6': cs16},
  answers: {for (final r in [...won, ...steam, ...cs16]) '${r.host}:${r.port}': r},
);

/// The steps: Counter-Strike 1.5 servers starred, later Half-Life (Steam) and Counter-Strike 1.6 servers.
Future<ServersModel> starred() async {
  final m = model(net: hlNet());
  m.chooseGame('Counter-Strike 1.5');
  await pumpEventQueue();
  for (final r in m.view) {
    m.toggleFavorite(r);
  }
  m.chooseGame('Half-Life (Steam)');
  await pumpEventQueue();
  for (final r in m.view) {
    m.toggleFavorite(r);
  }
  m.chooseGame('Counter-Strike 1.6');
  await pumpEventQueue();
  for (final r in m.view) {
    m.toggleFavorite(r);
  }
  return m;
}

void main() {
  test('the star puts servers into Favorites whatever game is chosen', () async {
    final m = await starred();
    expect(m.lists.entries(ServersModel.favorites).map((e) => '${e.game} ${e.host}'), unorderedEquals([
      'Half-Life (WON) 198.51.100.51',
      'Half-Life (WON) 198.51.100.52',
      'Half-Life (Steam) 198.51.100.61',
      'Counter-Strike 1.6 198.51.100.62',
    ]));
  });

  test('Favorites of two games: every entry shows on All games, even with a game saved for the tab', () async {
    final m = await starred();
    // a game left from an earlier choice on the tab (the hidden filter)
    m.settings.set('srv.game.${ServersTab.lists.id}', 'Half-Life (Steam)');
    m.saveLists();
    final m2 = model(net: hlNet(), settings: m.settings, fs: m.fs as plat.MemFs);
    m2.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(m2.game, '');
    expect(m2.view.length, 4);
    expect(m2.listGames, ['Counter-Strike 1.5', 'Counter-Strike 1.6', 'Half-Life (Steam)']);
    expect(m2.countOf('Counter-Strike 1.5'), '2');
    expect(m2.countOf('Half-Life (Steam)'), '1');
    expect(m2.countOf('Counter-Strike 1.6'), '1');
    expect(m2.entryCount, 4);
    m2.chooseGame('Counter-Strike 1.5');
    expect(m2.view.map((r) => r.rec.name).toSet(), {'Old CS one', 'Old CS two'});
    // another tab and back: All games again
    m2.setTab(ServersTab.internet);
    m2.setTab(ServersTab.lists);
    expect(m2.game, '');
    expect(m2.view.length, 4);
  });

  test('a start on Lists opens All games; a list switch sets All games', () async {
    final m = await starred();
    m.saveLists();
    m.settings
      ..set('srv.tab', '${ServersTab.lists.id}')
      ..set('srv.game.${ServersTab.lists.id}', 'Half-Life (Steam)');
    final m2 = model(net: hlNet(), settings: m.settings, fs: m.fs as plat.MemFs);
    m2.openSavedTab();
    expect(m2.tab, ServersTab.lists);
    expect(m2.game, '');
    m2.chooseGame('Half-Life (Steam)');
    m2.newList();
    m2.useList('Favorites');
    expect(m2.game, '');
  });

  test('a chosen game without entries falls back to All games', () async {
    final m = await starred();
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    m.chooseGame('Counter-Strike 1.6');
    expect(m.view.single.rec.name, 'CS new');
    m.lists.remove(ServersModel.favorites, [serverId('198.51.100.62', 27015)]);
    m.touched();
    expect(m.game, '');
    expect(m.view.length, 3);
  });

  testWidgets('Lists sidebar: the lists, then All games and the games of the entries with counts; a click filters', (t) async {
    final m = await t.runAsync(starred);
    m!.settings
      ..set('games.pinned', catalog.byName('Unreal Tournament 2004')!.key)
      ..set('games.recent', catalog.byName('Quake 3 Arena')!.key);
    m.setTab(ServersTab.lists);
    await pumpApp(t, m);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(key('list:Favorites'), findsOneWidget);
    expect(find.byType(GamePicker), findsNothing);
    expect(key('game:Unreal Tournament 2004'), findsNothing, reason: 'no pinned game');
    expect(key('game:Quake 3 Arena'), findsNothing, reason: 'no recent game');
    expect(find.descendant(of: key('game:all'), matching: find.text('4')), findsWidgets);
    expect(find.descendant(of: key('game:Counter-Strike 1.5'), matching: find.text('2')), findsWidgets);
    expect(find.descendant(of: key('game:Counter-Strike 1.6'), matching: find.text('1')), findsWidgets);
    expect(find.descendant(of: key('game:Half-Life (Steam)'), matching: find.text('1')), findsWidgets);
    expect(key('game:Half-Life (WON)'), findsNothing, reason: 'both WON entries are Counter-Strike 1.5');
    await t.tap(key('game:Counter-Strike 1.5'));
    await t.pump();
    expect(m.game, 'Counter-Strike 1.5');
    expect(m.view.length, 2);
    await t.tap(key('game:all'));
    await t.pump();
    expect(m.view.length, 4);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('History: All games and the games of the joined servers; no hidden game filter', (t) async {
    final m = model(net: hlNet());
    for (final r in [...won, ...steam, ...cs16]) {
      m.history.record(r.game, r.host, r.port, 0, r.name);
    }
    m.settings.set('srv.game.${ServersTab.history.id}', 'Half-Life (WON)');
    final m2 = model(net: hlNet(), settings: m.settings);
    m2.history.all.addAll(m.history.all);
    m2.setTab(ServersTab.history);
    await pumpApp(t, m2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m2.game, '');
    expect(m2.view.length, 4);
    expect(find.byType(GamePicker), findsNothing);
    expect(find.descendant(of: key('game:all'), matching: find.text('4')), findsWidgets);
    expect(find.descendant(of: key('game:Counter-Strike 1.5'), matching: find.text('2')), findsWidgets);
    expect(m2.listGames, ['Counter-Strike 1.5', 'Counter-Strike 1.6', 'Half-Life (Steam)']);
    await t.tap(key('game:Counter-Strike 1.6'));
    await t.pump();
    expect(m2.view.single.rec.name, 'CS new');
    await t.pumpWidget(const SizedBox());
  });
}
