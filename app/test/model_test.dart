import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/lang.dart' show Lang;
import 'package:rehlsw/core/rows.dart' show ListRow, recordFromJson;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ClientObserveResult, Endpoint, GameDef, InternetResult, ListSink, LiveResult, ObsInfo, PlayerEntry, PlayerInfo, ProbeProgress, RowSink, Seen, ServerRecord, SourcesSink, maxListFile, pendingRows;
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
    expect(m.view.map((r) => r.rec.name), ['Server 1', 'Server 11', 'Server 10']);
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
    m.sortBy('latency');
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

  test('ListRow handles bots > players, shownPing sync, HTTPS 0-ping skip, and bare P-version degrade guard', () {
    // Space Engineers: 0 humans + 39 bots / 0 slots, and 12 humans + 39 bots / 0 slots.
    final seZero = ListRow(
      rec('SE Bots', '198.51.100.1', 27016, game: 'Space Engineers', players: 0, max: 0, ping: 40).copyWith(bots: 39, botsByServer: true),
      query: const Endpoint('198.51.100.1', 27016),
    );
    expect(seZero.row.slots, (39, 0));
    expect(seZero.row.humans, 0);

    final seMix = ListRow(
      rec('SE Mix', '198.51.100.2', 27016, game: 'Space Engineers', players: 12, max: 0, ping: 40).copyWith(bots: 39, botsByServer: true),
      query: const Endpoint('198.51.100.2', 27016),
    );
    expect(seMix.row.slots, (51, 0));
    expect(seMix.row.humans, 12);

    // Mixed humans/bots where bots < players uses human count for sorting.
    final mixRow = ListRow(
      rec('Mix', '198.51.100.3', 27960, players: 12, max: 16, ping: 50).copyWith(bots: 2),
      query: const Endpoint('198.51.100.3', 27960),
    );
    expect(mixRow.row.slots, (12, 16));
    expect(mixRow.row.humans, 10);

    // shownPing sync: 2nd sample changes smoothed shownPing and invalidates row latency/ping.
    final pRow = ListRow(rec('Ping', '198.51.100.4', 27960, ping: 80), query: const Endpoint('198.51.100.4', 27960));
    pRow.answer(rec('Ping', '198.51.100.4', 27960, ping: 80));
    expect(pRow.row.ping, 80);
    pRow.answer(rec('Ping', '198.51.100.4', 27960, ping: 35));
    expect(pRow.shownPing, 35);
    expect(pRow.row.ping, 35);
    expect(pRow.row.latency, '35');

    // Successful HTTPS row with pingMs == 0 must NOT push a 0 red packet-loss bar.
    final httpsRow = ListRow(
      rec('Luanti', '198.51.100.5', 30000, game: 'Luanti', ping: 0),
      query: const Endpoint('198.51.100.5', 30000),
    );
    httpsRow.answer(rec('Luanti', '198.51.100.5', 30000, game: 'Luanti', ping: 0));
    expect(httpsRow.pings, isEmpty);

    // Version degrade guard: real version '1.36' must not be overwritten by bare 'P71'.
    final oaRow = ListRow(
      rec('OA', '198.51.100.6', 27960, game: 'OpenArena', ping: 20).copyWith(version: '1.36', proto: 71),
      query: const Endpoint('198.51.100.6', 27960),
    );
    oaRow.answer(rec('OA', '198.51.100.6', 27960, game: 'OpenArena', ping: 22).copyWith(version: 'P71', proto: 71));
    expect(oaRow.rec.version, '1.36');
  });

  test('chooseGame cancels previous running Internet scan, resets scroll, and bumps scrollResetGen on game/filter change', () async {
    final hold = Completer<void>();
    final net = FakeNet(
      internet: {
        q3: [for (var i = 0; i < 6; i++) rec('Q3 $i', '198.51.100.${i + 1}', 27960)],
        'Unreal Tournament': [rec('UT 1', '203.0.113.1', 7778, game: 'Unreal Tournament')],
      },
    )..hold = hold;
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.scanning, isTrue);
    final q3Cancelled = net.lastScanCancelled;
    m.setScroll(42);
    final genBeforeSwitch = m.scrollResetGen;

    // Switching to another Internet game immediately cancels the previous scan and resets scroll.
    net.hold = null;
    m.chooseGame('Unreal Tournament');
    expect(q3Cancelled?.call(), isTrue);
    expect(m.scroll[ServersTab.internet], 0);
    expect(m.scrollResetGen, genBeforeSwitch + 1);
    hold.complete();
    await pumpEventQueue();
    expect(m.game, 'Unreal Tournament');
    expect(m.view.single.rec.name, 'UT 1');

    // setFilters increments scrollResetGen only when a filter value actually changes.
    final genBeforeFilter = m.scrollResetGen;
    m.setFilters(name: '');
    expect(m.scrollResetGen, genBeforeFilter);
    m.setFilters(name: 'UT');
    expect(m.scrollResetGen, genBeforeFilter + 1);
    m.setFilters(name: 'UT');
    expect(m.scrollResetGen, genBeforeFilter + 1);
  });

  test('hasUdpQuery, statusLine answered progress, and sidebar base-mod / standalone stray-folder cleanup', () async {
    const csgo = 'Counter-Strike: Global Offensive';
    const gmod = "Garry's Mod";
    final net = FakeNet(
      internet: {
        q3: [
          rec('Base 1', '198.51.100.1', 27960).copyWith(folder: 'baseq3'),
          rec('Base 2', '198.51.100.2', 27960).copyWith(folder: 'baseq3'),
          rec('OSP 1', '198.51.100.3', 27960).copyWith(folder: 'osp'),
        ],
        csgo: [
          for (var i = 0; i < 200; i++)
            rec('CSGO $i', '198.51.101.${(i % 250) + 1}', 27015 + i, game: csgo).copyWith(folder: 'csgo'),
          // 2 stray cstrike servers (< 1% of 202 = 3): must be suppressed on standalone CS:GO.
          rec('Stray 1', '198.51.102.1', 27015, game: csgo).copyWith(folder: 'cstrike'),
          rec('Stray 2', '198.51.102.2', 27015, game: csgo).copyWith(folder: 'cstrike'),
        ],
        gmod: [
          for (var i = 0; i < 50; i++)
            rec('GMod $i', '198.51.103.${i + 1}', 27015, game: gmod).copyWith(folder: 'garrysmod'),
          rec('Stray Arma', '198.51.103.99', 27015, game: gmod).copyWith(folder: 'arma3'),
        ],
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);

    expect(m.hasUdpQuery(catalog.byKey('quake3')), isTrue);
    expect(m.hasUdpQuery(catalog.byKey('doom')), isTrue);
    expect(m.hasUdpQuery(catalog.byKey('luanti')), isFalse);
    expect(m.hasUdpQuery(catalog.byKey('wardogs')), isFalse);
    expect(m.hasUdpQuery(catalog.byKey('openrct2')), isFalse);

    // GameList.statusLine reports answered of listed when listed > 0 (L0/L23).
    final gl = GameList(q3)
      ..listed = 100
      ..asked = 60
      ..answered = 12;
    expect(gl.statusLine, 'Scanning: 12 of 100 servers');

    // Q3 baseq3 excluded, single genuine mod osp shown because base rows also exist.
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.modsOf(q3), <String>['$q3${ServersModel.modSep}osp']);

    // CS:GO base csgo excluded and stray cstrike (< 1%) suppressed -> no mod subtree.
    m.chooseGame(csgo);
    await pumpEventQueue();
    expect(m.modsOf(csgo), isEmpty);

    // Garry's Mod base garrysmod excluded and single stray arma3 suppressed -> no mod subtree.
    m.chooseGame(gmod);
    await pumpEventQueue();
    expect(m.modsOf(gmod), isEmpty);
  });

  test('refreshAll marks probed unanswered UDP rows silent, keeps w3d rows on renegade, and drops shared-carrier pending rows', () async {
    final renegade = catalog.byKey('renegade')!.name;
    final doom = catalog.byKey('doom')!.name;
    final probedSilent = rec('Steam Silent', '198.51.100.10', 27960, ping: 0);
    final probedLive = rec('Steam Live', '198.51.100.11', 27960, ping: 24);
    final w3dRow = rec('W3D Renegade', '198.51.100.20', 4848, game: renegade, ping: 0);
    final doomLive = rec('Doom Live', '198.51.100.30', 10666, game: doom, ping: 18);
    const doomPending = Endpoint('198.51.100.31', 10666);

    final net = _SettleTestNet(
      onScan: (d, listed, found, progress) async {
        if (d.name == q3) {
          listed?.call(<ServerRecord>[probedSilent, probedLive]);
          progress?.call(2, 1);
          found?.call(probedLive);
          return InternetResult(<ServerRecord>[probedLive, probedSilent]);
        }
        if (d.name == renegade) {
          progress?.call(1, 0);
          return InternetResult(<ServerRecord>[w3dRow]);
        }
        if (d.name == doom) {
          listed?.call(pendingRows(d, <Endpoint>[const Endpoint('198.51.100.30', 10666), doomPending]));
          progress?.call(2, 1);
          found?.call(doomLive);
          return InternetResult(<ServerRecord>[doomLive]);
        }
        return InternetResult(const <ServerRecord>[]);
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);

    // Probed unanswered UDP row becomes silent (online == false) instead of online.
    m.chooseGame(q3);
    await pumpEventQueue();
    final q3ByHost = {for (final r in m.internetList!.rows) r.rec.host: r};
    expect(q3ByHost['198.51.100.11']!.online, isTrue);
    expect(q3ByHost['198.51.100.10']!.online, isFalse);

    // W3D Hub HTTPS row on C&C Renegade stays online without a 0-ping bar even when gs1 probed.
    m.chooseGame(renegade);
    await pumpEventQueue();
    final renRow = m.internetList!.rows.single;
    expect(renRow.online, isTrue);
    expect(renRow.pings, isEmpty);

    // Shared-carrier game (Doom): unanswered pending row is dropped instead of kept as no-answer.
    m.chooseGame(doom);
    await pumpEventQueue();
    expect(m.internetList!.rows.map((r) => r.rec.host).toList(), <String>['198.51.100.30']);
  });

  test('_followUpsOf skips bump/notify when unchanged and feedUsed runs selective cancellable observer', () async {
    const hl = 'Half-Life (Steam)';
    final srv1 = rec('CS 1', '198.51.100.40', 27015, game: hl, players: 12, max: 32, ping: 20).copyWith(proto: 48);
    final srv2 = rec('CS 2', '198.51.100.41', 27015, game: hl, players: 12, max: 32, ping: 25).copyWith(proto: 48);
    final snap = Seen(
      '198.51.100.40',
      27015,
      const ObsInfo('CS 1', 'de_dust2', 12, 32, 0, 'd', 48),
      DateTime.utc(2026, 12, 27, 12, 0, 0),
      const <PlayerEntry>[PlayerEntry('Alice', 5, 100)],
    );
    final followUpDone = Completer<List<ServerRecord>>();
    final observeStarted = Completer<void>();
    List<ServerRecord>? observedRows;
    bool Function()? observedCancelled;

    final net = _SettleTestNet(
      onScan: (d, listed, found, progress) async => InternetResult(
        <ServerRecord>[srv1, srv2],
        later: followUpDone.future,
        playerSnaps: <Seen>[snap],
        feedUsed: true,
      ),
      onObserve: (rows, cancelled) async {
        observedRows = rows;
        observedCancelled = cancelled;
        if (!observeStarted.isCompleted) observeStarted.complete();
        return const ClientObserveResult();
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(hl);
    await pumpEventQueue();

    final g = m.internetList!;
    final verBefore = g.version;
    var notifies = 0;
    m.addListener(() => notifies++);

    // Follow-up returns identical metadata: must NOT bump version or trigger extra notifyListeners.
    followUpDone.complete(<ServerRecord>[srv1]);
    await observeStarted.future;
    await pumpEventQueue();
    expect(g.version, verBefore);
    expect(notifies, 0);

    // Selective feedUsed observer ran with only the snapped server neutralized for Pass B/C (Pass A/D only).
    expect(observedRows, isNotNull);
    expect(observedRows!.length, 1);
    expect(observedRows!.single.host, '198.51.100.40');
    expect(observedRows!.single.pingMs, 0);
    expect(observedRows!.single.max, 0);
    expect(observedCancelled?.call(), isFalse);

    // Switching games immediately flips observer cancelled to true.
    m.chooseGame(q3);
    expect(observedCancelled?.call(), isTrue);
  });

  test('band_data: gs1 none team, connecting ghosts, hidden/unnamed, Q3 Spec, and bf2TeamFlagCode', () {
    expect(teamName('gs1', 'None'), '');
    expect(teamName('gs1', 'none'), '');
    expect(teamName('gs1', '0'), 'Red');

    // Connecting ghosts filtered out on GoldSrc; real blank players kept as (hidden) or (unnamed).
    expect(isConnectingGhost('goldsrc', const PlayerInfo('', 0, '0:00')), isTrue);
    expect(isConnectingGhost('goldsrc', const PlayerInfo('\u00A0 ', 0, '')), isTrue);
    expect(isConnectingGhost('goldsrc', const PlayerInfo('', 0, '5:12')), isFalse);
    expect(isConnectingGhost('goldsrc', const PlayerInfo('', 3, '0:00')), isFalse);

    final gsCells = playerCells('goldsrc', const <PlayerInfo>[
      PlayerInfo('', 0, '0:00'),
      PlayerInfo('\u00A0', 0, ''),
      PlayerInfo('\u00A0 ', 4, '3:10'),
      PlayerInfo('PlayerOne', 10, '8:00'),
    ]);
    expect(gsCells.length, 2);
    expect(gsCells[0].name, 'PlayerOne');
    expect(gsCells[0].unnamed, isFalse);
    expect(gsCells[1].name, '(hidden)');
    expect(gsCells[1].unnamed, isTrue);

    final q3Cells = playerCells('q3', const <PlayerInfo>[
      PlayerInfo('SpecGuy', -9999, '42'),
      PlayerInfo('\u00A0', 5, '30'),
      PlayerInfo('TopFrag', 25, '20'),
    ]);
    expect([for (final c in q3Cells) (c.name, c.score, c.unnamed)], <(String, String, bool)>[
      ('TopFrag', '25', false),
      ('SpecGuy', 'Spec', false),
      ('(unnamed)', '5', true),
    ]);

    // Hell Let Loose: blank (hidden) placeholder rows with score 0 and server uptime sort after named players.
    final hllCells = playerCells('goldsrc', const <PlayerInfo>[
      PlayerInfo('', 0, '324:32:28'),
      PlayerInfo('   ', 0, '324:32:28'),
      PlayerInfo('Alpha', 0, '12:05'),
      PlayerInfo('Bravo', 0, '8:40'),
    ]);
    expect([for (final c in hllCells) (c.name, c.unnamed)], <(String, bool)>[
      ('Alpha', false),
      ('Bravo', false),
      ('(hidden)', true),
      ('(hidden)', true),
    ]);

    expect(bf2TeamFlagCode('battlefield2', 'US'), 'US');
    expect(bf2TeamFlagCode('battlefield2', 'USMC'), 'US');
    expect(bf2TeamFlagCode('battlefield2', 'CH'), 'CN');
    expect(bf2TeamFlagCode('battlefield2', 'PLA'), 'CN');
    expect(bf2TeamFlagCode('battlefield2', 'EU'), 'EU');
    expect(bf2TeamFlagCode('battlefield2', 'MEC'), '');
    expect(bf2TeamFlagCode('battlefield2142', 'EU'), 'EU');
    expect(bf2TeamFlagCode('battlefield2142', 'PAC'), '');
    expect(bf2TeamFlagCode('quake3', 'US'), '');
  });

  test('cancelled full scan marks incomplete, skips cache, and restarts on return; cancelled quickRefresh stays complete', () async {
    final hold = Completer<void>();
    final net = _SettleTestNet(
      onScan: (d, listed, found, progress) async {
        if (d.name == q3) {
          final r0 = rec('Q3 Partial', '198.51.100.1', 27960);
          listed?.call(pendingRows(d, const [Endpoint('198.51.100.1', 27960), Endpoint('198.51.100.2', 27960)]));
          found?.call(r0);
          await hold.future;
          return InternetResult(<ServerRecord>[r0, rec('Q3 Full', '198.51.100.2', 27960)]);
        }
        return InternetResult(<ServerRecord>[rec('UT 1', '203.0.113.1', 7778, game: 'Unreal Tournament')]);
      },
    );
    final fs = plat.MemFs();
    final m = model(net: net, fs: fs);
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(m.scanning, isTrue);

    // Switch away mid-scan: partial Q3 list is marked incomplete and excluded from cache.
    m.chooseGame('Unreal Tournament');
    await pumpEventQueue();
    m.saveCache();
    m.flushCache();
    final cacheRaw = utf8.decode(fs.read('/user/servers.cache.json') ?? const <int>[]);
    expect(cacheRaw, contains('Unreal Tournament'));
    expect(cacheRaw, isNot(contains(q3)));

    // Returning to incomplete Q3 automatically starts a fresh scan.
    final scansBefore = net.scans;
    hold.complete();
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(net.scans, scansBefore + 1);
    expect(m.internetList?.incomplete, isFalse);
    expect(m.internetList?.rows.length, 2);
  });

  test('manual quickRefresh re-evaluates active filters when row state changes', () async {
    final rows = <ServerRecord>[
      rec('EmptyNow', '198.51.100.1', 27960, players: 0, max: 16, ping: 20),
      rec('Busy', '198.51.100.2', 27960, players: 6, max: 16, ping: 30),
    ];
    final answers = <String, ServerRecord>{};
    final net = FakeNet(internet: <String, List<ServerRecord>>{q3: rows}, answers: answers);
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await pumpEventQueue();
    m.sortBy('servers');
    m.setFilters(hasPlayers: true);
    expect(m.view.map((r) => r.rec.name).toList(), <String>['Busy']);

    // Server gains players without changing server name (active sort key).
    answers['198.51.100.1:27960'] = rec('EmptyNow', '198.51.100.1', 27960, players: 4, max: 16, ping: 20);
    answers['198.51.100.2:27960'] = rec('Busy', '198.51.100.2', 27960, players: 6, max: 16, ping: 30);
    await m.quickRefresh();
    expect(m.view.map((r) => r.rec.name).toList(), <String>['Busy', 'EmptyNow']);
  });

  test('updateLiveMeta live AddOns None overrides stale baseline and baseline antiCheat/limits use core helpers', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final m = model();
    addTearDown(m.dispose);
    addTearDown(() => Lang.use('English', const <String, String>{}));

    final cs = catalog.byKey('counterstrike16')!;
    final csRec = ServerRecord(
      name: 'CS Box',
      game: cs.name,
      gameKey: cs.key,
      players: 4,
      max: 20,
      map: 'de_dust2',
      pingMs: 18,
      host: '198.51.100.70',
      port: 27015,
      proto: 48,
      raw: const <String, String>{
        'amxmodx_version': '1.9.0',
        'mp_timelimit': '60',
        'amx_timeleft': '32:26',
        'mp_maxrounds': '1',
        'secure': '1',
      },
    );
    final csRow = ListRow(csRec, query: const Endpoint('198.51.100.70', 27015));
    expect(m.addonsCellOf(csRow), 'AMXMODX v1.9.0');
    expect(m.antiCheatCellOf(csRow), 'VAC');
    expect(m.limitsCellOf(csRow), '60 min (32:26 left), 1 round');

    // Live query returning AddOns: None and Limits: None overrides stale baseline values instead of falling back.
    final liveNone = LiveResult()
      ..info = csRec.copyWith(raw: const <String, String>{'secure': '1'})
      ..protocol = 48
      ..rules = const <(String, String)>[('mp_friendlyfire', '0')];
    m.updateLiveMeta(csRow, liveNone, queries: true);
    expect(m.addonsCellOf(csRow), '');
    expect(m.limitsCellOf(csRow), '');
    expect(m.antiCheatCellOf(csRow), 'VAC');

    // Baseline anti-cheat obeys core SteamSecurePolicy (Rust EAC, DayZ BattlEye, KF2 ignoreSecure).
    final rust = catalog.byKey('rust')!;
    final rustRow = ListRow(
      ServerRecord(
        name: 'Rust Box',
        game: rust.name,
        gameKey: rust.key,
        players: 10,
        max: 100,
        map: 'Procedural Map',
        pingMs: 25,
        host: '198.51.100.71',
        port: 28015,
        raw: const <String, String>{'secure': '1'},
      ),
      query: const Endpoint('198.51.100.71', 28015),
    );
    expect(m.antiCheatCellOf(rustRow), 'EAC');

    final dayz = catalog.byKey('dayz')!;
    final dayzRow = ListRow(
      ServerRecord(
        name: 'DayZ Box',
        game: dayz.name,
        gameKey: dayz.key,
        players: 12,
        max: 60,
        map: 'chernarusplus',
        pingMs: 30,
        host: '198.51.100.72',
        port: 2302,
        raw: const <String, String>{'secure': '1', 'keywords': 'battleye,1pp'},
      ),
      query: const Endpoint('198.51.100.72', 2302),
    );
    expect(m.antiCheatCellOf(dayzRow), 'BattlEye');

    final kf2 = catalog.byKey('killingfloor2')!;
    final kf2Row = ListRow(
      ServerRecord(
        name: 'KF2 Box',
        game: kf2.name,
        gameKey: kf2.key,
        players: 3,
        max: 6,
        map: 'KF-BurningParis',
        pingMs: 22,
        host: '198.51.100.73',
        port: 7777,
        raw: const <String, String>{'secure': '1'},
      ),
      query: const Endpoint('198.51.100.73', 7777),
    );
    expect(m.antiCheatCellOf(kf2Row), '');

    // Baseline limits converts seconds to minutes for Battlefield 2 and localizes via trLimits.
    final bf2 = catalog.byKey('battlefield2')!;
    final bf2Row = ListRow(
      ServerRecord(
        name: 'BF2 Box',
        game: bf2.name,
        gameKey: bf2.key,
        players: 16,
        max: 64,
        map: 'Strike at Karkand',
        pingMs: 28,
        host: '198.51.100.74',
        port: 16567,
        raw: const <String, String>{'timelimit': '1800', 'roundtime': '1'},
      ),
      query: const Endpoint('198.51.100.74', 16567),
    );
    expect(m.limitsCellOf(bf2Row), '30 min, 1 round/map');
    Lang.use('German', const <String, String>{'{n} min': '{n} Min.', '1 round/map': '1 Runde/Karte'});
    expect(m.limitsCellOf(bf2Row), '30 Min., 1 Runde/Karte');
  });

  test('takeOverLists, takeOverHistory and takeOverIgnored reload changes written by another tab', () {
    final fs = plat.MemFs();
    final tabA = model(fs: fs);
    final tabB = model(fs: fs);

    final rowA = ListRow(rec('Box A', '198.51.100.11', 27960), query: const Endpoint('198.51.100.11', 27960));
    final rowSpam = ListRow(rec('Spam Box', '198.51.100.99', 27961), query: const Endpoint('198.51.100.99', 27961));

    tabA.newList('LAN Night');
    tabA.addToList('LAN Night', <ListRow>[rowA]);
    tabA.history.record(q3, '198.51.100.11', 27960, 0, 'Box A');
    tabA.saveHistory();
    tabA.ignore(<ListRow>[rowSpam]);

    // Before takeover, tabB still has its initial empty state.
    expect(tabB.lists.names, isNot(contains('LAN Night')));
    expect(tabB.history.all, isEmpty);
    expect(tabB.ignored.contains(rowSpam.key), isFalse);

    tabB.takeOverLists();
    tabB.takeOverHistory();
    tabB.takeOverIgnored();

    expect(tabB.lists.names, contains('LAN Night'));
    expect(tabB.lists.entries('LAN Night').map((e) => e.host), <String>['198.51.100.11']);
    expect(tabB.history.all.map((e) => e.host), <String>['198.51.100.11']);
    expect(tabB.ignored.contains(rowSpam.key), isTrue);
  });

  test('L7: toggleSelect and selectRange release anchored occupancy key when focus moves off the anchored row', () async {
    final rows = <ServerRecord>[
      rec('Server A', '198.51.100.1', 27960, players: 8, max: 16),
      rec('Server B', '198.51.100.2', 27960, players: 5, max: 16),
      rec('Server C', '198.51.100.3', 27960, players: 3, max: 16),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    m.setFilters(hasPlayers: true);
    expect(m.view.length, 3);

    // Anchor Server A when its occupancy drops to 0 during live Details tracking -> kept visible while focused.
    final rowA = m.view.firstWhere((r) => r.rec.name == 'Server A');
    final rowB = m.view.firstWhere((r) => r.rec.name == 'Server B');
    final rowC = m.view.firstWhere((r) => r.rec.name == 'Server C');
    m.select(rowA);
    rowA.answer(rowA.rec.copyWith(players: 0), fromFeed: false);
    m.rowTouched(rowA, occupancyChanged: true);
    expect(m.view.any((r) => r.key == rowA.key), isTrue, reason: 'focused row stays anchored until focus moves');

    // Ctrl+click on Server B moves focus away -> releases anchor and filters out 0-player Server A.
    m.toggleSelect(rowB);
    expect(m.view.any((r) => r.key == rowA.key), isFalse);

    // Repeat for Shift+click (selectRange): anchor Server B, then Shift+click Server C.
    m.select(rowB);
    rowB.answer(rowB.rec.copyWith(players: 0), fromFeed: false);
    m.rowTouched(rowB, occupancyChanged: true);
    expect(m.view.any((r) => r.key == rowB.key), isTrue);
    m.selectRange(rowC);
    expect(m.view.any((r) => r.key == rowB.key), isFalse);
  });
}

class _SettleTestNet extends FakeNet {
  _SettleTestNet({required this.onScan, this.onObserve});
  final Future<InternetResult> Function(GameDef d, ListSink? listed, RowSink? found, ProbeProgress? progress) onScan;
  final Future<ClientObserveResult?> Function(List<ServerRecord> rows, bool Function()? cancelled)? onObserve;

  @override
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) => onObserve == null ? super.observe(rows, game: game, playerSnaps: playerSnaps, steamPlayers: steamPlayers, cancelled: cancelled, onUpdated: onUpdated) : onObserve!(rows, cancelled);

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    bool dropFakes = true,
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) {
    scans++;
    return onScan(d, listed, found, progress);
  }
}
