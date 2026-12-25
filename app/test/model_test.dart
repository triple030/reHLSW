import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart' show recordFromJson;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show maxListFile;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const q3 = 'Quake 3 Arena';

/// 20 real looking rows plus a farm of 62 servers on one address (F1; F1a: it answers with copies of the real servers' names).
FakeNet q3Net() => FakeNet(
  internet: {
    q3: [
      for (var i = 0; i < 20; i++) rec('Server $i', '198.51.100.${i + 1}', 27960, players: i % 5, ping: 20 + i * 7),
      for (var i = 0; i < 62; i++) rec('Server ${i % 20}', '203.0.113.9', 28000 + i, players: 0),
    ],
  },
  answers: {for (var i = 0; i < 20; i++) '198.51.100.${i + 1}:27960': rec('Server $i new', '198.51.100.${i + 1}', 27960, players: 7, ping: 33)},
);

void main() {
  test('choosing a game scans it once: rows, fakes hidden and counted with the left out ones (L23, F11) (04 F1, 04 F11)', () async {
    final net = q3Net();
    final m = model(net: net, settings: plat.Settings()..setBool('srv.hideFake', true));
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(net.scans, 1);
    expect(m.view.length, 20);
    expect(m.counts, (20, 62 + 3));
    expect(m.countLine.$1, startsWith('20 servers (65 fake hidden)   Last updated: '));
    expect(m.countLine.$2, '65 fake hidden');
    m.setFilters(fake: false);
    expect(m.view.length, 82);
    expect(m.counts.$2, 0);
  });

  test('the cache shows at once after a restart, the masters are not asked (L26, L27)', () async {
    final fs = plat.MemFs();
    final settings = plat.Settings()..setBool('srv.hideFake', true);
    final net = q3Net();
    final a = model(net: net, fs: fs, settings: settings);
    a.chooseGame(q3);
    await pumpEventQueue();
    expect(fs.exists('/user/servers.cache.json'), isTrue);
    final net2 = q3Net();
    final b = model(net: net2, fs: fs, settings: settings);
    expect(b.game, q3);
    expect(b.view.length, 20);
    expect(net2.scans, 0);
    final j = jsonDecode(utf8.decode(fs.read('/user/servers.cache.json')!)) as Map;
    expect(j['Schema'], 2);
  });

  test('a broken favorites.json or history.json is kept as .bad before the first save over it (L27a)', () {
    final fs = plat.MemFs()
      ..files['/user/favorites.json'] = Uint8List.fromList(utf8.encode('{"Lists": {"Mine": [ {"Host": "1.2.3.4", "Port": 270'))
      ..files['/user/history.json'] = Uint8List.fromList(utf8.encode('{"not": "a list"}'));
    final m = model(fs: fs);
    expect(m.lists.names, <String>['Favorites']);
    m.newList('Party');
    m.saveHistory();
    expect(utf8.decode(fs.files['/user/favorites.json.bad']!), startsWith('{"Lists": {"Mine"'));
    expect(utf8.decode(fs.files['/user/history.json.bad']!), '{"not": "a list"}');
    expect(utf8.decode(fs.files['/user/favorites.json']!), contains('Party'));
    // a readable file is never moved aside, and a .bad goes only once
    fs.files.remove('/user/favorites.json.bad');
    final again = model(fs: fs);
    again.newList('Other');
    expect(fs.files.containsKey('/user/favorites.json.bad'), isFalse);
    // over its size counts as unreadable too
    fs.files['/user/favorites.json'] = Uint8List(maxListFile + 1);
    model(fs: fs).newList('Third');
    expect(fs.files['/user/favorites.json.bad']!.length, maxListFile + 1);
  });

  test('legacy lists.json is read when favorites.json does not exist yet and saved as favorites.json', () {
    final fs = plat.MemFs()
      ..files['/user/lists.json'] = Uint8List.fromList(
        utf8.encode('{"Current":"Favorites","Lists":{"Favorites":[{"Host":"198.51.100.42","Port":27015,"Title":"Legacy"}]}}'),
      );
    final m = model(fs: fs);
    expect(m.lists.entries('Favorites').map((e) => e.host), <String>['198.51.100.42']);
    m.saveLists();
    expect(utf8.decode(fs.files['/user/favorites.json']!), contains('198.51.100.42'));
  });

  test('the cache file is the same JSON as before and reads back the same rows (docs/perf: bytes straight, rows while parsing)', () async {
    final fs = plat.MemFs();
    final settings = plat.Settings();
    final names = ['\u00dcn\u00efc\u00f6d\u00e9 "quoted" \\ back', '\u65e5\u672c\u8a9e\u30b5\u30fc\u30d0\u30fc', '\u{1F3AE} games ^1red', 'tab\there', 'x' * 120, ''];
    final net = FakeNet(
      internet: {
        q3: [
          for (var i = 0; i < 40; i++) rec(names[i % names.length], '198.51.100.${i + 1}', 27960 + i % 3, players: i % 5, ping: i % 4 == 0 ? 0 : 20 + i),
          for (var i = 0; i < 62; i++) rec(names[i % names.length], '203.0.113.9', 28000 + i, players: 0),
        ],
      },
    );
    final a = model(net: net, fs: fs, settings: settings);
    a.chooseGame(q3);
    await pumpEventQueue();
    final g = a.internetList!;
    final compact = utf8.encode(
      jsonEncode({
        'Schema': 2,
        'Lists': [
          {'Game': g.game, 'At': g.at!.toUtc().toIso8601String(), 'LeftOut': g.leftOut, 'Rows': [for (final r in g.rows) r.rec.toCacheJson()]},
        ],
      }),
    );
    expect(fs.read('/user/servers.cache.json'), compact);
    final b = model(net: FakeNet(), fs: fs, settings: settings);
    final back = b.internetList!;
    // the loader cleans every text (a tab goes)
    expect([for (final r in back.rows) r.rec.toJson()], [for (final r in g.rows) recordFromJson(r.rec.toJson())!.copyWith(game: q3).toJson()]);
    expect([for (final r in back.rows) r.fake], [for (final r in g.rows) r.fake]);
    expect([for (final r in back.rows) '${r.query.host}:${r.query.port}'], [for (final r in g.rows) '${r.query.host}:${r.query.port}']);
    // backward compatibility: legacy full toJson() cache files still hydrate identically
    final legacyFs = plat.MemFs()
      ..files['/user/servers.cache.json'] = Uint8List.fromList(utf8.encode(
        jsonEncode({
          'Schema': 2,
          'Lists': [
            {'Game': g.game, 'At': g.at!.toUtc().toIso8601String(), 'LeftOut': g.leftOut, 'Rows': [for (final r in g.rows) r.rec.toJson()]},
          ],
        }),
      ));
    final legacyModel = model(net: FakeNet(), fs: legacyFs, settings: settings);
    expect([for (final r in legacyModel.internetList!.rows) r.rec.toJson()], [for (final r in back.rows) r.rec.toJson()]);
  });

  test('Quick refresh asks the listed servers only; Refresh all asks the masters again (L26)', () async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    await m.quickRefresh();
    expect(net.requeries, 1);
    expect(net.scans, 1);
    expect(net.cleared, 1);
    expect(m.view.firstWhere((r) => r.rec.host == '198.51.100.1').rec.name, 'Server 0 new');
    await m.refreshAll();
    expect(net.scans, 2);
    expect(net.cleared, 2);
  });

  test('another game clears Version, Mode, Map and Name (L14); filters narrow the rows (L3 to L7)', () async {
    final m = model(net: q3Net(), settings: plat.Settings()..setBool('srv.hideFake', true));
    m.chooseGame(q3);
    await pumpEventQueue();
    m.setFilters(name: 'server 1', latency: 100);
    expect(m.view.map((r) => r.rec.name), ['Server 1', 'Server 10', 'Server 11']);
    m.setFilters(name: '', latency: 0, hasPlayers: true);
    expect(m.view.every((r) => r.rec.players > 0), isTrue);
    m.setFilters(map: 'x', mode: 'CTF', version: '1.32c', hasPlayers: false);
    m.chooseGame('Unreal Tournament');
    expect((m.fName, m.fMap, m.fMode, m.fVersion), ('', '', '', ''));
  });

  test('sorting by latency keeps rows without a ping last both ways (L15)', () async {
    final net = FakeNet(internet: {q3: [rec('a', '198.51.100.1', 1, ping: 50), rec('b', '198.51.100.2', 1, ping: 0), rec('c', '198.51.100.3', 1, ping: 10)]});
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.view.map((r) => r.rec.name), ['c', 'a', 'b']);
    m.sortBy('latency');
    expect(m.view.map((r) => r.rec.name), ['a', 'c', 'b']);
    m.sortBy('servers');
    expect(m.view.map((r) => r.rec.name), ['a', 'b', 'c']);
  });

  test('sidebar Servers list: empty by default; picks enter the recent part newest first (10 at most); pinned in their own order (L28)', () async {
    final m = model(net: q3Net(), settings: plat.Settings()..setBool('srv.hideFake', true));
    m.settings
      ..set('games.pinned', '')
      ..set('games.recent', '');
    expect(m.sidebarGames, isEmpty);
    m.installedGames = () => {'Xonotic', q3};
    // choosing from the sidebar or elsewhere adds nothing; the footer picker does
    m.chooseGame('Xonotic');
    expect(m.sidebarGames, isEmpty);
    m.pickGame('Xonotic');
    m.pickGame(q3);
    m.pickGame('Counter-Strike 1.6');
    expect(m.sidebarGames, ['Counter-Strike 1.6', q3, 'Xonotic']);
    expect(m.settings.get('games.recent'), 'counterstrike16,quake3,xonotic');
    // pin: end of the pinned part; unpin: top of the recent part
    m.togglePin('Xonotic');
    m.togglePin(q3);
    expect(m.pinned, ['Xonotic', q3]);
    expect(m.sidebarGames, ['Xonotic', q3, 'Counter-Strike 1.6']);
    m.movePinned(q3, 0);
    expect(m.pinned, [q3, 'Xonotic']);
    m.togglePin('Xonotic');
    expect(m.sidebarGames, [q3, 'Xonotic', 'Counter-Strike 1.6']);
    // a picked pinned game stays where it is; remove takes it out of either part
    m.pickGame(q3);
    expect(m.pinned, [q3]);
    m.removeFromSidebar('Xonotic');
    expect(m.sidebarGames, [q3, 'Counter-Strike 1.6']);
    // at most 10 recent games, the oldest drops off
    for (final g in m.allGames.where((g) => g != q3).take(12)) {
      m.pickGame(g);
    }
    expect(m.recentGames.length, ServersModel.recentMax);
    expect(m.recentGames.contains('Counter-Strike 1.6'), isFalse);
    expect(m.notInstalled('Xonotic'), isFalse);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.countOf(q3), '20');
  });

  test('Counter-Strike 1.6 is its own top-level game with the hl_cs icon (L14)', () async {
    final net = FakeNet(internet: {
      'Counter-Strike 1.6': [
        rec('cs', '198.51.100.1', 27015, game: 'Counter-Strike 1.6').copyWith(folder: 'cstrike'),
      ],
    });
    final m = model(net: net);
    m.chooseGame('Counter-Strike 1.6');
    await pumpEventQueue();
    expect(m.view.map((r) => r.rec.name), ['cs']);
    expect(m.countOf('Counter-Strike 1.6'), '1');
    expect(m.iconOf('Counter-Strike 1.6'), 'hl_cs');
  });

  test('size preset and text step live in the platform settings (S30, S31, S75)', () {
    final s = plat.Settings();
    final ui = UiSettings(s);
    expect((ui.preset, ui.textStep, ui.textPx), (plat.SizePreset.compact, 0, 0));
    ui.stepText(1);
    expect(s.zoomStep, 1);
    expect(ui.textPx, 1);
    for (var i = 0; i < 30; i++) {
      ui.stepText(1);
    }
    expect(ui.textStep, s.chatFont.range.max);
    ui.resetText();
    ui.setPreset(plat.SizePreset.normal);
    expect(s.get('ui.density'), 'default');
    expect(ui.bright, isFalse);
    ui.setBright(true);
    expect(s.get('ui.theme'), 'reHLSW Bright');
  });

  test('while scanning the status says "A of L servers answered" (L23)', () async {
    final net = q3Net()..hold = Completer<void>();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.internetList!.statusLine, 'Asking master.example.org   0 of 87 servers answered');
    net.hold!.complete();
    await pumpEventQueue();
    expect(m.internetList!.scanning, isFalse);
  });

  test('Lan tab: one search over the games with LAN ports, rows asked again, known computers kept (L24, L26)', () async {
    final net = FakeNet(
      lan: [rec('LAN party q3', '192.168.1.20', 27960)],
      answers: {'192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2)},
    );
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(net.lanSearches, 1);
    expect(net.lanGames, contains(q3));
    expect(net.lanGames.length, greaterThan(20));
    expect(m.view.single.rec.name, 'LAN party q3');
    expect(net.probed, ['192.168.1.20:27960']);
    expect(m.settings.get('lan.knownHosts'), '192.168.1.20');
    expect(m.countLine.$1, startsWith('1 server   Last updated: '), reason: '05 L23a: one in the singular');
    // a game on the left filters the rows, the search stays over every game; the pill counts LAN rows
    expect(m.countOf(q3), '1');
    expect(m.countOf('Unreal Tournament'), isNull, reason: 'no Internet count on Lan');
    m.chooseGame(q3);
    await m.refreshAll();
    expect(net.lanGames.length, greaterThan(20));
    expect(m.view.single.rec.name, 'LAN party q3');
    m.chooseGame('Unreal Tournament');
    expect(m.view, isEmpty);
    m.chooseGame('');
    expect(m.view.length, 1);
  });
}
