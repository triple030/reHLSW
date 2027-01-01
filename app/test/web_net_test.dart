// The web version without a browser: what it lists from the static feed, what it asks, where a Connect leads.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/host_caps.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/web/web_api_client.dart';
import 'package:rehlsw/web/web_links.dart';
import 'package:rehlsw/web/web_net.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'support.dart' show catalog;

const String _base = 'https://lists.example.org/v1';

ServerRecord _row(GameDef d, String host, {int port = 27015, int q = 0, String name = 'Server', String invite = '', bool password = false}) => ServerRecord(
  name: name,
  game: d.name,
  players: 7,
  max: 32,
  map: 'de_dust2',
  pingMs: 0,
  host: host,
  port: port,
  queryPort: q,
  invite: invite,
  password: password,
  folder: d.key == 'counterstrike16' || d.key == 'cs_source' ? 'cstrike' : '',
  appId: d.steamApp,
);

/// A web that answers when the test says so.
class _HeldNetwork extends FakeNetwork {
  _HeldNetwork(super.clock);

  final List<Completer<HttpAnswer?>> held = <Completer<HttpAnswer?>>[];

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) {
    asked.add(url);
    final c = Completer<HttpAnswer?>();
    held.add(c);
    return c.future;
  }
}

void main() {
  final cs = catalog.byKey('counterstrike16')!;
  final start = DateTime.utc(2026, 12, 24);
  var now = start;
  late FakeNetwork net;
  late FakeClock clock;
  late QueryEnv env;
  var feed = _base;

  WebNet web({BanList? bans, Blacklists? blacklists}) => WebNet(
    env,
    bans: bans,
    blacklists: blacklists,
    feedUrl: () => feed,
    remoteBanlistEnabled: () => true,
    feed: StaticFeed(env, wallNow: () => now, transportUnpacks: true),
  );

  HttpAnswer file(GameDef d, List<ServerRecord> rows) =>
      HttpAnswer(200, Uint8List.fromList(utf8.encode(encodeStaticFeedJson(gameKey: d.key, updated: now, rows: rows))));

  void answer(GameDef d, List<ServerRecord> rows) => net.webAll = (_, _) => file(d, rows);

  _HeldNetwork hold() {
    final held = _HeldNetwork(clock);
    net = held;
    env = QueryEnv(catalog: catalog, net: net, clock: clock);
    return held;
  }

  Future<void> pass(Duration time) async {
    now = now.add(time);
    await clock.run(() => clock.delay(time.inMilliseconds), limitMs: clock.nowMs() + time.inMilliseconds * 2);
  }

  setUp(() {
    now = start;
    clock = FakeClock();
    net = FakeNetwork(clock);
    env = QueryEnv(catalog: catalog, net: net, clock: clock);
    feed = _base;
  });

  group('scan', () {
    test('a Steam game lists the rows of its feed file, no server is asked', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1'), _row(cs, '8.8.4.2')]);
      final got = await web().scan(cs);
      expect([for (final r in got.rows) (r.host, r.players, r.max, r.map)], [('8.8.4.1', 7, 32, 'de_dust2'), ('8.8.4.2', 7, 32, 'de_dust2')]);
      expect(net.asked.single, startsWith('$_base/counterstrike16.json'));
      expect(net.sentTo, isEmpty);
      expect(got.sources.single.count, 2);
    });

    test('a game without a feed says the desktop app is needed and asks nobody', () async {
      final xonotic = catalog.games.firstWhere((g) => g.onlineSource.isNotEmpty && !hasWebFeed(g) && g.key != 'wardogs');
      final got = await web().scan(xonotic);
      expect((got.rows.length, got.note), (0, needsDesktopNote));
      expect(net.asked, isEmpty);
      expect(net.sentTo, isEmpty);
    });

    test('the 6 classic non-Steam games fetch from reHLSW Master, keep rows with appId 0, and emit desktop join links', () async {
      final w = web();
      final samples = <(String, String, int, String, String, String, String, bool)>[
        ('halflife_won', '8.8.4.10', 27015, 'cstrike', 'Counter-Strike', '1.1.1.0', 'de_dust2', false),
        ('netquake', '8.8.4.11', 26000, 'id1', 'NetQuake', '1.09', 'dm4', false),
        ('quakeworld', '8.8.4.12', 27500, 'fortress', 'QuakeWorld', '2.40', '2fort5r', false),
        ('quake2', '8.8.4.13', 27910, 'baseq2', 'Quake 2', '3.20', 'q2dm1', false),
        ('quake3', '8.8.4.14', 27960, 'cpma', 'Quake 3 Arena', 'Q3 1.32b', 'q3dm17', true),
        ('ut99', '8.8.4.15', 7777, 'ut', 'Unreal Tournament', '469d', 'DM-Deck16][', false),
      ];
      for (final (key, host, port, folder, desc, ver, map, pw) in samples) {
        final d = catalog.byKey(key)!;
        expect((hasSteamFeed(d), hasWebFeed(d), w.canAsk(d), w.desktopOnly(d)), (false, true, true, false), reason: key);
        final payload = jsonEncode(<String, Object?>{
          'v': staticFeedSchemaVersion,
          'game': key,
          'updated': '2026-12-24T00:00:00Z',
          'servers': <Map<String, Object?>>[
            <String, Object?>{
              'a': '$host:$port',
              'n': 'Classic $key',
              'm': map,
              'p': 12,
              'x': 20,
              'g': folder,
              'd': desc,
              'v': ver,
              if (pw) 'w': 1,
            },
          ],
        });
        net.webAll = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(payload)));
        final got = await w.scan(d);
        expect(net.asked.last, startsWith('$_base/$key.json'), reason: key);
        expect(got.note, isEmpty, reason: key);
        expect(got.sources.single, isA<SourceSeen>(), reason: key);
        expect((got.sources.single.name, got.sources.single.count, got.sources.single.provider), ('reHLSW Master', 1, 'backend'), reason: key);
        expect(got.rows.length, 1, reason: key);
        final r = got.rows.single;
        expect((r.host, r.port, r.appId, r.folder, r.desc, r.version, r.map, r.players, r.max, r.password), (host, port, 0, folder, desc, ver, map, 12, 20, pw), reason: key);
        expect(r.raw?['folder'], folder, reason: key);
        expect(r.raw?['desc'], desc, reason: key);
        expect(r.raw?['version'], ver, reason: key);
        final join = webJoinOf(catalog, r);
        expect(join, (kind: WebJoinKind.desktop, url: 'rehlsw://join/$host:$port?game=$key'), reason: key);
      }
      expect(net.sentTo, isEmpty);
    });

    test('a game the feed does not have says so too', () async {
      net.webAll = (_, _) => HttpAnswer(404, Uint8List(0));
      expect((await web().scan(cs)).note, needsDesktopNote);
    });

    test('a feed that does not answer is an error, not an empty list', () async {
      await expectLater(web().scan(cs), throwsStateError);
    });

    test('the switched off feed and the switched off source ask nobody', () async {
      feed = '';
      expect((await web().scan(cs)).rows, isEmpty);
      feed = _base;
      final got = await web().scan(cs, off: <String>{'steam'});
      expect(got.sources.single.provider, 'off');
      expect(net.asked, isEmpty);
    });

    test('every scan asks the feed anew', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1')]);
      final w = web();
      await w.scan(cs);
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.2')]);
      expect((await w.scan(cs)).rows.single.host, '8.8.4.2');
      expect(net.asked.length, 2);
    });

    test('blacklisted servers leave the list only when fakes are dropped, and are looked up all the same', () async {
      final css = catalog.byKey('cs_source')!;
      final lists = Blacklists([parseBlacklist('"addr" "91.219.23.0:0"\n', 'test blacklist (CS:Source)', 240)]);
      answer(css, <ServerRecord>[_row(css, '91.219.23.5'), _row(css, '8.8.4.1')]);
      final w = web(blacklists: lists);
      final kept = await w.scan(css, dropFakes: false);
      expect([for (final r in kept.rows) r.host], <String>['91.219.23.5', '8.8.4.1']);
      expect(kept.leftOut, 0);
      final dropped = await w.scan(css);
      expect([for (final r in dropped.rows) r.host], <String>['8.8.4.1']);
      expect((dropped.leftOut, dropped.fakeLog.length), (1, 1));
      expect((await web(blacklists: lists).probe(css, '91.219.23.5', 27015, 0))?.host, '91.219.23.5');
    });
  });

  group('single servers', () {
    test('are looked up in one feed file, by game port and by query port', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1', q: 27016), _row(cs, '8.8.4.2')]);
      final w = web();
      final got = await Future.wait(<Future<ServerRecord?>>[
        w.probe(cs, '8.8.4.1', 27015, 0),
        w.probe(cs, '8.8.4.1', 27016, 0),
        w.probe(cs, '8.8.4.2', 27015, 0),
        w.probe(cs, '8.8.4.9', 27015, 0),
      ]);
      expect([for (final r in got) r?.host], ['8.8.4.1', '8.8.4.1', '8.8.4.2', null]);
      expect(net.asked.length, 1);
      expect(net.sentTo, isEmpty);
    });

    test('a failed feed is no answer about the server', () async {
      await expectLater(web().requery(cs, const <Endpoint>[Endpoint('8.8.4.1', 27015)]), throwsStateError);
    });

    test('games without a feed cannot be asked', () async {
      final w = web();
      expect((w.canAsk(cs), w.canAsk(null)), (true, false));
      feed = '';
      expect(w.canAsk(cs), isFalse);
      await expectLater(w.requery(cs, const <Endpoint>[Endpoint('8.8.4.1', 27015)]), throwsStateError);
      expect(net.asked, isEmpty);
    });

    test('a batch reads one feed file and tells its progress', () async {
      answer(cs, <ServerRecord>[for (var i = 1; i <= 40; i++) _row(cs, '8.8.4.$i')]);
      final said = <(int, int)>[];
      final got = await web().requery(
        cs,
        <Endpoint>[for (var i = 1; i <= 50; i++) Endpoint('8.8.4.$i', 27015)],
        progress: (all, answered) => said.add((all, answered)),
      );
      expect((got.length, net.asked.length, said.last), (40, 1, (50, 40)));
    });

    test('a batch called off gives nothing, before and after the feed came', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1')]);
      const eps = <Endpoint>[Endpoint('8.8.4.1', 27015)];
      expect(await web().requery(cs, eps, cancelled: () => true), isEmpty);
      expect(net.asked, isEmpty);
      final held = hold();
      var off = false;
      final late = web().requery(cs, eps, cancelled: () => off);
      await pumpEventQueue();
      held.held.single.complete(file(cs, <ServerRecord>[_row(cs, '8.8.4.1')]));
      off = true;
      expect(await late, isEmpty);
    });

    test('a query port that is the game port of the next server mixes nobody up', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1', q: 27016, name: 'A'), _row(cs, '8.8.4.1', port: 27016, q: 27017, name: 'B')]);
      final w = web();
      expect((await w.probe(cs, '8.8.4.1', 27015, 27016))?.name, 'A');
      expect((await w.probe(cs, '8.8.4.1', 27016, 27017))?.name, 'B');
      final got = await w.requery(cs, const <Endpoint>[Endpoint('8.8.4.1', 27016), Endpoint('8.8.4.1', 27017)]);
      expect([for (final r in got) r.name], unorderedEquals(<String>['A', 'B']));
    });

    test('a host name is an error: a page cannot look it up', () async {
      await expectLater(web().probe(cs, 'play.example.org', 27015, 0), throwsStateError);
      expect(net.asked, isEmpty);
    });

    test('an old feed file helps out for ten minutes, not longer', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1')]);
      final w = web();
      expect(await w.probe(cs, '8.8.4.1', 27015, 0), isNotNull);
      net.webAll = null;
      await pass(const Duration(minutes: 4));
      expect(await w.probe(cs, '8.8.4.1', 27015, 0), isNotNull);
      expect(net.asked.length, 2);
      await pass(const Duration(minutes: 7));
      await expectLater(w.probe(cs, '8.8.4.1', 27015, 0), throwsStateError);
    });

    test('a lookup never uses a file older than two minutes', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1', name: 'Old')]);
      final w = web();
      expect((await w.probe(cs, '8.8.4.1', 27015, 0))?.name, 'Old');
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1', name: 'New')]);
      await pass(const Duration(seconds: 119));
      expect((await w.probe(cs, '8.8.4.1', 27015, 0))?.name, 'Old');
      await pass(const Duration(seconds: 2));
      expect((await w.probe(cs, '8.8.4.1', 27015, 0))?.name, 'New');
      expect(net.asked.length, 2);
    });

    test('another feed address has its own files', () async {
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.1')]);
      final w = web();
      await w.probe(cs, '8.8.4.1', 27015, 0);
      feed = 'https://other.example.org/v1';
      answer(cs, <ServerRecord>[_row(cs, '8.8.4.2')]);
      expect((await w.probe(cs, '8.8.4.1', 27015, 0), (await w.probe(cs, '8.8.4.2', 27015, 0))?.host), (null, '8.8.4.2'));
      expect(net.asked.last, startsWith('https://other.example.org/v1/'));
    });

    test('an answer asked for before a refresh never takes the place of the new one', () async {
      final held = hold();
      final w = web();
      final before = w.probe(cs, '8.8.4.2', 27015, 0);
      await pumpEventQueue();
      w.clearMasters();
      final scan = w.scan(cs);
      await pumpEventQueue();
      expect(held.held.length, 2);
      held.held.last.complete(file(cs, <ServerRecord>[_row(cs, '8.8.4.2')]));
      expect((await scan).rows.single.host, '8.8.4.2');
      held.held.first.complete(file(cs, <ServerRecord>[_row(cs, '8.8.4.1')]));
      expect((await before)?.host, '8.8.4.2');
      expect(await w.probe(cs, '8.8.4.1', 27015, 0), isNull);
    });
  });

  group('shared ban list', () {
    const bans = '$banListVersion\n8.8.4.1\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-24T00:00:00Z\tev\n';
    HttpAnswer tsv() => HttpAnswer(200, Uint8List.fromList(utf8.encode(bans)));

    test('is loaded from the feed', () async {
      net.webAll = (_, _) => tsv();
      final list = BanList(MemoryTextStore(), now: () => now);
      expect(await web(bans: list).refreshRemoteBanlist(), isTrue);
      expect(list.remoteCount, 1);
    });

    test('switched off while it loads, it stays away', () async {
      final held = hold();
      final list = BanList(MemoryTextStore(), now: () => now);
      final w = web(bans: list);
      final loading = w.refreshRemoteBanlist();
      await pumpEventQueue();
      w.setRemoteBanlistEnabled(false);
      held.held.single.complete(tsv());
      expect((await loading, list.remoteCount), (false, 0));
    });

    test('of another feed address is not used', () async {
      final held = hold();
      final list = BanList(MemoryTextStore(), now: () => now);
      final loading = web(bans: list).refreshRemoteBanlist();
      await pumpEventQueue();
      feed = 'https://other.example.org/v1';
      held.held.single.complete(tsv());
      expect((await loading, list.remoteCount), (false, 0));
    });

    test('resetBans replaces in-memory bans and drops in-flight remote fetch', () async {
      final held = hold();
      final oldStore = MemoryTextStore();
      oldStore.write('banlist-manual.txt', '8.8.4.9:27015 manual\n');
      final list = BanList(oldStore, now: () => now);
      expect(list.count, 1);
      final w = web(bans: list);
      final loading = w.refreshRemoteBanlist();
      await pumpEventQueue();
      final fresh = BanList(MemoryTextStore(), now: () => now);
      w.resetBans(fresh);
      held.held.single.complete(tsv());
      expect(await loading, isFalse);
      expect((w.bans?.count, w.bans?.remoteCount), (0, 0));
    });

    test('web reset flow clears undo state and restores remote banlist onto loaded rows', () async {
      final css = catalog.byKey('cs_source')!;
      net.webAll = (url, _) => url.contains('banlist.tsv') ? tsv() : file(css, <ServerRecord>[_row(css, '8.8.4.1'), _row(css, '8.8.4.2')]);
      final banList = BanList(MemoryTextStore(), now: () => now);
      final w = web(bans: banList);
      final m = ServersModel(catalog: catalog, net: w, settings: plat.Settings(), fs: plat.MemFs(), userDir: '/user', now: () => now);
      addTearDown(m.dispose);

      m.chooseGame(css.name);
      await pumpEventQueue();
      expect(m.internetList?.rows.where((r) => r.rec.host == '8.8.4.1').single.fake, isNotNull);

      m.paste('8.8.4.1:27015');
      m.setTab(ServersTab.lists);
      m.removeFromList(m.view.toList());
      expect(m.canUndoRemove, isTrue);

      // Simulate webResetDefaults sequence: resetSessionState, resetBans, forced remote banlist refresh and rejudge.
      m
        ..lists = NamedLists()
        ..ignored = IgnoredServers()
        ..history = History(now: m.now)
        ..resetSessionState()
        ..resetFilters();
      w
        ..clearMasters()
        ..resetBans(BanList(MemoryTextStore(), now: () => now));
      expect((m.canUndoRemove, m.canUndoHistoryRemove, w.bans?.remoteCount), (false, false, 0));

      m.rejudgeInternet();
      expect(m.internetList?.rows.where((r) => r.rec.host == '8.8.4.1').single.fake, isNull);

      final changed = await w.refreshRemoteBanlist(force: true);
      expect(changed, isTrue);
      m.rejudgeInternet();
      expect(w.bans?.remoteCount, 1);
      expect(m.internetList?.rows.where((r) => r.rec.host == '8.8.4.1').single.fake, isNotNull);
      expect(m.internetList?.rows.where((r) => r.rec.host == '8.8.4.2').single.fake, isNull);
    });
  });

  group('join links', () {
    ({WebJoinKind kind, String url})? link(String key, {int q = 0, bool password = false}) =>
        webJoinOf(catalog, _row(catalog.byKey(key)!, '8.8.4.1', port: 27015, q: q, password: password));

    test('Steam games that take steam://connect get it, at the query port', () {
      expect(link('counterstrike16'), (kind: WebJoinKind.steam, url: 'steam://connect/8.8.4.1:27015'));
      expect(link('counterstrike2', q: 27020)?.url, 'steam://connect/8.8.4.1:27020');
      expect(link('counterstrike2', q: 70000)?.url, 'steam://connect/8.8.4.1:27015');
      expect(link('counterstrike2', q: -5)?.url, 'steam://connect/8.8.4.1:27015');
    });

    test('a Steam list behind another source counts, and Steam starts that game with its join arguments', () {
      final warfork = catalog.byKey('warfork')!;
      expect(hasSteamFeed(warfork), isFalse);
      final mixed = warfork.copyWith(onlineSource: '${warfork.onlineSource};valve:appid=671610');
      expect(mixed.onlineSource, isNot(startsWith('valve:')));
      expect(hasSteamFeed(mixed), isTrue);
      final mixedCat = Catalog.build(
        MapCatalogFiles(const <String, String>{
          'games/index.yml': 'files:\n  - warfork.yml\n',
          'games/warfork.yml':
              'games:\n  warfork:\n    title: Warfork\n    steam: 671610\n    query:\n      family: q3\n    masters: dp:master1.forbidden.gg/27950/Warfork 26;valve:appid=671610\n    join:\n      args: +connect <ADDRPORT>\n',
        }),
      );
      final l = webJoinOf(mixedCat, _row(mixedCat.byKey('warfork')!, '8.8.4.1', port: 27015, q: 27016));
      expect(l?.kind, WebJoinKind.steam);
      expect(l?.url, 'steam://run/671610//%2Bconnect%208.8.4.1%3A27015/');
      expect((hasSteamFeed(null), hasSteamFeed(catalog.byKey('quake3'))), (false, false));
    });

    test('every Steam game of the catalog gets a link of an allowed kind', () {
      for (final g in catalog.games.where((g) => g.onlineSource.contains('valve:'))) {
        final l = link(g.key, q: 27016);
        expect(l, isNotNull, reason: g.key);
        expect(l!.url, l.kind == WebJoinKind.steam ? matches(r'^steam://(connect|run)/') : startsWith('rehlsw://join/8.8.4.1:27015?game='), reason: g.key);
        if (steamNoConnect.contains(g.key) && l.kind == WebJoinKind.steam && g.key != 'vrising') {
          expect(l.url, startsWith('steam://run/'), reason: g.key);
        }
      }
    });

    test('other games go to the desktop app', () {
      expect(link('quake3'), (kind: WebJoinKind.desktop, url: 'rehlsw://join/8.8.4.1:27015?game=quake3'));
    });

    test('an address that is none, and an invite that is no join page, give no link', () {
      expect(webJoinOf(catalog, _row(cs, '8.8.4.1;quit')), isNull);
      final quake = catalog.byKey('quake3')!;
      for (final (host, port) in const <(String, int)>[('8.8.4.1&x=1', 27015), ('8.8.4.1/x', 27015), ('8.8.4.1', 0), ('8.8.4.1', 70000), ('', 27015)]) {
        expect(webJoinOf(catalog, _row(quake, host, port: port)), isNull, reason: '$host:$port');
      }
      expect(webJoinOf(catalog, _row(cs, '8.8.4.1', invite: 'https://evil.example/x')), isNull);
      expect(webJoinOf(catalog, _row(cs, '8.8.4.1', invite: 'javascript:alert(1)')), isNull);
    });
  });

  group('dynamic feed index discovery', () {
    test('refreshFeedIndex enables newly published non-Steam games, handles ETag/304, survives clearMasters, and falls back on error', () async {
      final tv = catalog.byKey('tribesvengeance')!;
      final w = web();
      expect((w.desktopOnly(tv), w.canAsk(tv), w.hasFeedGame(tv.key)), (true, false, false));

      // Failing index (network error or 404) keeps webClassicFeeds fallback intact without backing off the host in browser mode.
      net.webAll = (_, _) => null;
      expect(await w.refreshFeedIndex(force: true), isFalse);
      expect(w.desktopOnly(tv), isTrue);
      expect(w.desktopOnly(catalog.byKey('quake3')), isFalse);

      net.webAll = (_, _) => HttpAnswer(404, Uint8List(0));
      expect(await w.refreshFeedIndex(force: true), isFalse);
      expect(w.desktopOnly(tv), isTrue);
      expect(w.desktopOnly(catalog.byKey('quake3')), isFalse);

      // Valid index.json.gz enables tribesvengeance dynamically.
      final idxBody = Uint8List.fromList(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'v': staticFeedSchemaVersion,
            'updated': '2026-12-24T00:00:00Z',
            'games': <String, Object?>{
              'quake3': <String, Object?>{'count': 50},
              'tribesvengeance': <String, Object?>{'count': 3},
            },
          }),
        ),
      );
      final tvBody = Uint8List.fromList(
        utf8.encode(
          encodeStaticFeedJson(
            gameKey: tv.key,
            updated: now,
            rows: <ServerRecord>[_row(tv, '8.8.4.33', port: 7777, name: 'Tribes V Arena')],
          ),
        ),
      );
      final seenHeaders = <Map<String, String>>[];
      net.webAll = (url, headers) {
        if (url == '$_base/index.json.gz') {
          seenHeaders.add(Map.of(headers));
          if (headers['if-none-match'] == '"idx-v1"') {
            return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"idx-v1"'});
          }
          return HttpAnswer(200, idxBody, headers: const {'etag': '"idx-v1"'});
        }
        if (url == '$_base/tribesvengeance.json.gz') {
          return HttpAnswer(200, tvBody);
        }
        return HttpAnswer(404, Uint8List(0));
      };

      expect(await w.refreshFeedIndex(force: true), isTrue);
      expect((w.desktopOnly(tv), w.canAsk(tv), w.hasFeedGame(tv.key)), (false, true, true));

      final scan = await w.scan(tv);
      expect(scan.note, isEmpty);
      expect(scan.rows.single.name, 'Tribes V Arena');
      expect((scan.sources.single.name, scan.sources.single.provider), ('reHLSW Master', 'backend'));

      // ETag 304 on unchanged index reports changed == false.
      expect(await w.refreshFeedIndex(force: true), isFalse);
      expect(seenHeaders.last['if-none-match'], '"idx-v1"');

      // clearMasters must keep discovered feed games intact.
      w.clearMasters();
      expect((w.desktopOnly(tv), w.canAsk(tv), w.hasFeedGame(tv.key)), (false, true, true));
    });

    test('Call of Duty 4 compact static-feed rows pass _rowAllowed and decode i: 7940 with f', () async {
      final cod4 = catalog.byKey('callofduty4')!;
      final w = web();
      expect((hasSteamFeed(cod4), hasWebFeed(cod4), w.canAsk(cod4), w.desktopOnly(cod4)), (false, true, true, false));
      final payload = jsonEncode(<String, Object?>{
        'v': staticFeedSchemaVersion,
        'game': 'callofduty4',
        'updated': '2026-12-24T00:00:00Z',
        'servers': <Map<String, Object?>>[
          <String, Object?>{
            'a': '8.8.4.77:28960',
            'n': 'CoD4 Feed Server',
            'm': 'mp_crash',
            'p': 0,
            'b': 10,
            'f': 10,
            'x': 32,
            'i': 7940,
          },
        ],
      });
      net.webAll = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(payload)));
      final got = await w.scan(cod4);
      expect(got.note, isEmpty);
      expect(got.rows, hasLength(1));
      final r = got.rows.single;
      expect((r.host, r.port, r.players, r.bots, r.extraBots, r.max, r.appId, r.playersExcludeBots), ('8.8.4.77', 28960, 0, 10, 10, 32, 7940, true));
      expect(playersText(r), '0 (10) / 32');
      expect(webJoinOf(catalog, r), (kind: WebJoinKind.desktop, url: 'rehlsw://join/8.8.4.77:28960?game=callofduty4'));
    });
  });

  group('web same-origin feed URL and 401 session renewal', () {
    test('webDefaultFeedUrl resolves <origin>/api/v1 on HTTPS and falls back otherwise; webFeedUrlFrom migrates legacy master URL', () {
      final liteOrigin = Uri.parse('https://lite.rehlsw.workers.dev/?game=quake3');
      final customOrigin = Uri.parse('https://web.example.org/app/');
      final localOrigin = Uri.parse('http://localhost:8080/');

      expect(webDefaultFeedUrl(liteOrigin), 'https://lite.rehlsw.workers.dev/api/v1');
      expect(webDefaultFeedUrl(customOrigin), 'https://web.example.org/api/v1');
      expect(webDefaultFeedUrl(localOrigin), defaultWebFeedFallbackUrl);

      expect(webFeedUrlFrom('', baseUri: customOrigin), 'https://web.example.org/api/v1');
      expect(webFeedUrlFrom('https://master.rehlsw.workers.dev/v1', baseUri: customOrigin), 'https://web.example.org/api/v1');
      expect(webFeedUrlFrom('https://MASTER.rehlsw.workers.dev/v1/', baseUri: liteOrigin), 'https://lite.rehlsw.workers.dev/api/v1');
      expect(webFeedUrlFrom('off', baseUri: customOrigin), '');
      expect(webFeedUrlFrom('none', baseUri: customOrigin), '');
      expect(webFeedUrlFrom('https://thirdparty.example.net/v1/', baseUri: customOrigin), 'https://thirdparty.example.net/v1');
    });

    test('WebApiClient scopes X-Rehlsw-Web and credentials: same-origin strictly to same-origin /api/v1/*', () async {
      final origin = Uri.parse('https://lite.rehlsw.workers.dev/');
      final calls = <({String url, String method, String mode, String credentials, String redirect, String referrerPolicy, Map<String, String> headers})>[];
      final client = WebApiClient(
        (
          String url, {
          String method = 'GET',
          Map<String, String> headers = const <String, String>{},
          required int maxBytes,
          int timeoutMs = 15000,
          String mode = 'cors',
          String credentials = 'omit',
          String redirect = 'error',
          String referrerPolicy = 'no-referrer',
          CancelToken? cancel,
        }) async {
          calls.add((
            url: url,
            method: method,
            mode: mode,
            credentials: credentials,
            redirect: redirect,
            referrerPolicy: referrerPolicy,
            headers: Map<String, String>.of(headers),
          ));
          return (status: 200, headers: const <String, String>{}, body: Uint8List(0));
        },
        baseUri: () => origin,
      );

      // Same-origin /api/v1/* uses same-origin mode/credentials, redirect: error, referrerPolicy: no-referrer, and X-Rehlsw-Web: 1.
      await client.getUrl('https://lite.rehlsw.workers.dev/api/v1/counterstrike16.json.gz', maxBytes: 1024, timeoutMs: 5000);
      expect(calls.last.mode, 'same-origin');
      expect(calls.last.credentials, 'same-origin');
      expect(calls.last.redirect, 'error');
      expect(calls.last.referrerPolicy, 'no-referrer');
      expect(calls.last.headers, const <String, String>{'X-Rehlsw-Web': '1'});

      // External WARDOGS and third-party feeds stay mode: cors, credentials: omit, redirect: error, referrerPolicy: no-referrer, zero extra headers.
      for (final externalUrl in const <String>[
        'https://wardogserverlist.com/api/servers',
        'https://lists.example.org/v1/counterstrike16.json.gz',
        'https://lite.rehlsw.workers.dev:8443/api/v1/counterstrike16.json.gz',
        'https://lite.rehlsw.workers.dev/other/file.json',
      ]) {
        await client.getUrl(externalUrl, maxBytes: 1024, timeoutMs: 5000);
        expect(calls.last.mode, 'cors', reason: externalUrl);
        expect(calls.last.credentials, 'omit', reason: externalUrl);
        expect(calls.last.redirect, 'error', reason: externalUrl);
        expect(calls.last.referrerPolicy, 'no-referrer', reason: externalUrl);
        expect(calls.last.headers, isEmpty, reason: externalUrl);
      }
    });

    test('WebApiClient coalesces concurrent 401 x-rehlsw-session: expired into one POST /api/session with same-origin referrerPolicy and retries once', () async {
      final origin = Uri.parse('https://lite.rehlsw.workers.dev/');
      var sessionValid = false;
      var sessionPosts = 0;
      final sessionGate = Completer<void>();
      final getCounts = <String, int>{};
      final seenPolicies = <String, List<String>>{};

      final client = WebApiClient(
        (
          String url, {
          String method = 'GET',
          Map<String, String> headers = const <String, String>{},
          required int maxBytes,
          int timeoutMs = 15000,
          String mode = 'cors',
          String credentials = 'omit',
          String redirect = 'error',
          String referrerPolicy = 'no-referrer',
          CancelToken? cancel,
        }) async {
          seenPolicies.putIfAbsent('$method $url', () => <String>[]).add(referrerPolicy);
          if (method == 'POST' && url == 'https://lite.rehlsw.workers.dev/api/session') {
            expect((mode, credentials, redirect, referrerPolicy, headers['X-Rehlsw-Web']), ('same-origin', 'same-origin', 'error', 'same-origin', '1'));
            sessionPosts++;
            await sessionGate.future;
            sessionValid = true;
            return (status: 204, headers: const <String, String>{}, body: Uint8List(0));
          }
          expect(referrerPolicy, 'no-referrer', reason: 'feed GET requests must keep no-referrer');
          getCounts[url] = (getCounts[url] ?? 0) + 1;
          if (!sessionValid) {
            return (
              status: 401,
              headers: const <String, String>{'X-Rehlsw-Session': 'EXPIRED'},
              body: Uint8List(0),
            );
          }
          return (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode('ok:$url')));
        },
        baseUri: () => origin,
      );

      final f1 = client.getUrl('https://lite.rehlsw.workers.dev/api/v1/index.json.gz', maxBytes: 1024, timeoutMs: 5000);
      final f2 = client.getUrl('https://lite.rehlsw.workers.dev/api/v1/banlist.tsv.gz', maxBytes: 1024, timeoutMs: 5000);
      await pumpEventQueue();
      expect(sessionPosts, 1, reason: 'concurrent 401s must coalesce into a single POST /api/session');

      sessionGate.complete();
      final results = await Future.wait(<Future<HttpAnswer?>>[f1, f2]);
      expect(results[0]?.status, 200);
      expect(results[1]?.status, 200);
      expect(sessionPosts, 1);
      expect(getCounts['https://lite.rehlsw.workers.dev/api/v1/index.json.gz'], 2);
      expect(getCounts['https://lite.rehlsw.workers.dev/api/v1/banlist.tsv.gz'], 2);
      expect(seenPolicies['POST https://lite.rehlsw.workers.dev/api/session'], const <String>['same-origin']);
      expect(seenPolicies['GET https://lite.rehlsw.workers.dev/api/v1/index.json.gz'], const <String>['no-referrer', 'no-referrer']);
      expect(seenPolicies['GET https://lite.rehlsw.workers.dev/api/v1/banlist.tsv.gz'], const <String>['no-referrer', 'no-referrer']);
    });

    test('WebApiClient never loops infinitely on repeated 401 and ignores 401 without x-rehlsw-session: expired or on external URLs', () async {
      final origin = Uri.parse('https://lite.rehlsw.workers.dev/');
      var posts = 0;
      var gets = 0;
      var sendExpired = true;

      final client = WebApiClient(
        (
          String url, {
          String method = 'GET',
          Map<String, String> headers = const <String, String>{},
          required int maxBytes,
          int timeoutMs = 15000,
          String mode = 'cors',
          String credentials = 'omit',
          String redirect = 'error',
          String referrerPolicy = 'no-referrer',
          CancelToken? cancel,
        }) async {
          if (method == 'POST') {
            expect(referrerPolicy, 'same-origin');
            posts++;
            return (status: 204, headers: const <String, String>{}, body: Uint8List(0));
          }
          expect(referrerPolicy, 'no-referrer');
          gets++;
          return (
            status: 401,
            headers: sendExpired ? const <String, String>{'x-rehlsw-session': 'expired'} : const <String, String>{},
            body: Uint8List(0),
          );
        },
        baseUri: () => origin,
      );

      // Persistent 401 after 204 renewal retries at most once.
      final repeated = await client.getUrl('https://lite.rehlsw.workers.dev/api/v1/index.json.gz', maxBytes: 1024, timeoutMs: 5000);
      expect(repeated?.status, 401);
      expect((posts, gets), (1, 2));

      // External URL returning 401 + x-rehlsw-session: expired must never trigger POST /api/session.
      posts = 0;
      gets = 0;
      final ext = await client.getUrl('https://lists.example.org/v1/index.json.gz', maxBytes: 1024, timeoutMs: 5000);
      expect(ext?.status, 401);
      expect((posts, gets), (0, 1));

      // Same-origin 401 without x-rehlsw-session: expired must not trigger POST /api/session.
      sendExpired = false;
      posts = 0;
      gets = 0;
      final plain401 = await client.getUrl('https://lite.rehlsw.workers.dev/api/v1/index.json.gz', maxBytes: 1024, timeoutMs: 5000);
      expect(plain401?.status, 401);
      expect((posts, gets), (0, 1));
    });

    test('webJoinOf strips redundant own Steam -game arg and brackets IPv6 in steam://connect', () {
      final runCat = Catalog.build(
        MapCatalogFiles(
          const <String, String>{
            'games/index.yml': 'files:\n  - tf2_run_test.yml\n',
            'games/tf2_run_test.yml': '''
games:
  tf2_run_test:
    title: Team Fortress 2 Run Test
    steam: 440
    query:
      family: goldsrc
    masters: valve:appid=440
    join:
      steam-run: yes
      template: HL2
join-templates:
  games:
    HL2:
      name: Half-Life 2
      type: HL
      game: [-game, <GAMEDIR>]
      connect: [+connect, <CONNECTADDRPORT>]
''',
          },
        ),
      );
      final tf2Run = runCat.byKey('tf2_run_test')!;
      final tf2Join = webJoinOf(
        runCat,
        ServerRecord(
          name: 'TF2 EU',
          game: tf2Run.name,
          folder: 'tf',
          players: 12,
          max: 24,
          map: 'pl_upward',
          pingMs: 25,
          host: '198.51.100.40',
          port: 27015,
        ),
      );
      expect(tf2Join?.kind, WebJoinKind.steam);
      expect(tf2Join?.url, startsWith('steam://run/440//'));
      expect(tf2Join?.url, isNot(contains('-game')));

      final cs16 = catalog.byKey('counterstrike16')!;
      final ipv6Join = webJoinOf(
        catalog,
        ServerRecord(
          name: 'CS 1.6 IPv6',
          game: cs16.name,
          players: 4,
          max: 16,
          map: 'de_dust2',
          pingMs: 20,
          host: '2001:db8::1',
          port: 27015,
        ),
      );
      expect(ipv6Join, (kind: WebJoinKind.steam, url: 'steam://connect/[2001:db8::1]:27015'));
    });
  });
}
