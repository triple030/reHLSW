import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/country_flag.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/fake_player_fade.dart' show FakePlayerFadeTracker, InlineSpinner;
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showFakeReport;
import 'package:rehlsw/ui/servers/mobile_details_sheet.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show CapacityBar, StatusDot;
import 'package:rehlsw/ui/widgets/scroll_lane.dart' show LaneBar;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

class _ManualTracker extends ServerTracker {
  _ManualTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  bool started = false;
  bool stopped = false;

  @override
  Future<void> start() async {
    started = true;
  }

  @override
  void stop() {
    stopped = true;
  }

  void emitPartial(LiveResult res) => onPartial?.call(res);
  void emitAnswer(LiveResult res, bool ok) => onAnswer?.call(res, ok);
}

class _TrackedFakeNet extends FakeNet {
  _TrackedFakeNet({super.internet, this.testBans});

  final BanList? testBans;
  final List<_ManualTracker> trackers = <_ManualTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  BanList? get bans => testBans;

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) {
    final t = _ManualTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

void main() {
  testWidgets('fresh defaults have Preview and Filters open, saved overrides are kept across reload', (tester) async {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/user');
    final fresh = UiSettings(store.load(), save: store.saveNow);
    expect(fresh.info, isTrue);
    expect(fresh.filters, isTrue);

    // Fresh reHLSW and reHLSW Retro windows open with both Preview and Filters visible.
    for (final look in const <String>['reHLSW', 'Retro Dark', 'Windows 2000']) {
      final (_, ui, _) = await pumpSkin(tester, look);
      expect(ui.info, isTrue, reason: look);
      expect(ui.filters, isTrue, reason: look);
      expect(find.byKey(const ValueKey<String>('details-band')), findsOneWidget, reason: look);
      expect(find.byKey(const ValueKey<String>('filter-band')), findsOneWidget, reason: look);
      expect(find.byKey(const ValueKey<String>('info-tab')), findsNothing, reason: look);
      expect(find.byKey(const ValueKey<String>('info:opener')), findsNothing, reason: look);
      expect(find.byKey(const ValueKey<String>('filters:opener')), findsNothing, reason: look);
      await settle(tester);
    }

    // Saved settings.json overrides (both closed) persist across reload.
    fresh
      ..setInfo(false)
      ..setFilters(false);
    final reloaded = UiSettings(plat.SettingsStore(fs: fs, dir: '/user').load());
    expect(reloaded.info, isFalse);
    expect(reloaded.filters, isFalse);
  });

  testWidgets('Info shows the details band of the selection: fields, detail lines, players, cvars (06 S0, S1, S8, S9)', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    await pumpApp(tester, m, ui: ui);
    expect(ui.info, isTrue);
    expect(ui.filters, isTrue);
    expect(find.byType(DetailsBand), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('info-tab')), findsNothing);
    await tester.tap(find.text('Server 4'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Limits'), findsOneWidget);
    expect(find.text('15 min, 30 frags'), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Ben')), findsOneWidget);
    expect(find.text('timelimit'), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('4')), findsWidgets);
    expect(find.text('4 cvars'), findsNothing);
    // the filter band stays below; the toggle collapses to the Preview tab, and the button opens it again
    expect(ui.filters, isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('details:toggle')));
    await tester.pump();
    expect(ui.info, isFalse);
    expect(find.byKey(const ValueKey<String>('info-tab')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('button:info')));
    await tester.pump();
    expect(ui.info, isTrue);
    expect(find.byType(DetailsBand), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // 06 S0: the game's own folder is no mod ("QuakeWorld - qw", "Quake 2 - baseq2")
  test('band Game row: a mod is named, the own folder is not', () {
    String g(String key, String mod, {String mode = '', String row = ''}) {
      final d = catalog.byKey(key)!;
      return bandGameText(catalog, d, d.name, mod, mode, row);
    }

    expect(g('quake2', 'baseq2', row: 'baseq2'), 'Quake 2');
    expect(g('quakeworld', 'qw', mode: 'Deathmatch 3', row: '2on2'), 'QuakeWorld');
    expect(g('quake3', 'baseq3'), 'Quake 3 Arena');
    expect(g('rtcw', 'main', row: 'Objective'), 'Return to Castle Wolfenstein');
    expect(g('quake2', 'lithium'), 'Quake 2 - Lithium II');
    expect(g('bfvietnam', '', mode: 'Conquest'), 'Battlefield Vietnam - Conquest');
    expect(g('wardogs', '', mode: 'EU Central', row: 'EU Central'), 'WARDOGS');
  });

  testWidgets('latency graph tooltip: min, avg, max of the answers, lost ones not counted (S11)', (tester) async {
    tester.view.physicalSize = const Size(400, 200);
    addTearDown(tester.view.reset);
    final m = model();
    await pumpApp(tester, m);
    await tester.pumpWidget(
      const RehlswHost(child: BandGraph(pings: [41, 0, 46, 61, 0, 36], width: 316, height: 40)),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(BandGraph)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Last 4 queries: min 36, avg 46, max 61 ms'), findsOneWidget);
  });

  testWidgets('a long server name stays one line with an ellipsis, the full name in a tooltip, no underline (06 S0)', (tester) async {
    const long = 'Red Rail Arena | CTF 24/7 | Clan Base Europe ladder server with a very long name';
    final net = q3Net();
    net.internet[q3]!.insert(0, rec(long, '198.51.100.99', 27960));
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.name == long));
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final name = find.byKey(const ValueKey<String>('details:name'));
    expect(tester.widget<ServerName>(name).wrap, isFalse);
    expect(tester.widget<ServerName>(name).ellipsis, isTrue);
    expect(tester.widget<ServerName>(name).style.decoration, isNot(TextDecoration.underline));
    expect(tester.getSize(name).height, lessThanOrEqualTo(20));
    final before = find.text(long).evaluate().length;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(name));
    await tester.pump(const Duration(milliseconds: 600));
    // the tooltip with the full name
    expect(find.text(long).evaluate().length, before + 1);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('band splitter: anchored at the bottom, kept, never below its minimum or over the list (L25 design)', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    final band = find.byType(DetailsBand);
    expect(tester.getSize(band).height, 300);
    final bottom = tester.getBottomLeft(band).dy;
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -6));
    await tester.pump();
    expect(tester.getSize(band).height, 306);
    expect(tester.getBottomLeft(band).dy, bottom);
    expect(m.settings.get('srv.detailsH'), '306');
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, 400));
    await tester.pump();
    expect(tester.getSize(band).height, 150);
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -900));
    await tester.pump();
    // the list keeps its header and five rows
    expect(tester.getSize(find.byType(ServerList)).height, greaterThanOrEqualTo(18 + 5 * 17));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a network without tracking: a status query every 5 s, the full details every 4th tick (S13; tracking: budget_test)', (tester) async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final r = m.view.first;
    m.select(r);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    final before = r.pings.length;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(net.probed.length, 3);
    await tester.pump(const Duration(seconds: 5));
    expect(net.probed.length, 3);
    expect(r.pings.length, before + 4);
    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController: progressive onPartial records single ping sample per tick and keeps pending hints until tick finishes', () async {
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Half-Life (WON)': <ServerRecord>[
          rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 42),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame('Half-Life (WON)');
    await Future<void>.delayed(Duration.zero);
    final r = m.view.first;
    final pingsBefore = r.pings.length;
    m.select(r);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    expect(net.trackers.length, 1);
    final t = net.trackers.single;

    // Before first partial: not answered, not tried, pending hints are null (06 S9b).
    expect(ctl.answered, isFalse);
    expect(ctl.tried, isFalse);
    expect(ctl.playersHint(0), isNull);
    expect(ctl.cvarsHint(), isNull);

    // Partial #1 (details only): live dot turns green, 1 ping sample added, tried stays false so "Nobody is playing." is not shown prematurely.
    final p1 = LiveResult()
      ..info = rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 28)
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46;
    t.emitPartial(p1);
    expect(ctl.answered, isTrue);
    expect(ctl.tried, isFalse);
    expect(ctl.playersHint(0), isNull);
    expect(ctl.cvarsHint(), isNull);
    expect(r.pings.length, pingsBefore + 1);
    expect(r.pings.last, 28);

    // Partial #2 (details + players): players populate immediately, NO duplicate ping sample.
    final p2 = LiveResult()
      ..info = p1.info
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46
      ..players = const <PlayerInfo>[PlayerInfo('Alice', 10, '5:00')];
    t.emitPartial(p2);
    expect(ctl.live?.players.length, 1);
    expect(ctl.tried, isFalse);
    expect(r.pings.length, pingsBefore + 1);

    // Final tick answer (details + players + rules): tried becomes true, still NO duplicate ping sample for this tick.
    final fin = LiveResult()
      ..info = p1.info
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46
      ..players = p2.players
      ..rules = const <(String, String)>[('mp_timelimit', '20')];
    t.emitAnswer(fin, true);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isTrue);
    expect(ctl.live?.rules.length, 1);
    expect(r.pings.length, pingsBefore + 1);

    // Next tick pushes exactly one new ping sample.
    t.emitAnswer(
      LiveResult()
        ..info = rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 31)
        ..players = p2.players
        ..rules = fin.rules,
      true,
    );
    expect(r.pings.length, pingsBefore + 2);
    expect(r.pings.last, 31);
  });

  test('DetailsController: 0 ms LRU cache hit on revisit, TTL expiry after 60 s, and 64-entry cap', () async {
    var now = DateTime.utc(2026, 12, 18, 12);
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          for (var i = 0; i < 66; i++) rec('Srv $i', '198.51.100.${i + 1}', 27960, game: q3, players: 1, max: 16),
        ],
      },
    );
    final m = model(net: net, now: () => now);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);

    final r0 = m.view[0];
    final r1 = m.view[1];
    m.select(r0);
    ctl.follow(true);
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = r0.rec
        ..players = const <PlayerInfo>[PlayerInfo('CachedPlayer', 9, '25')]
        ..rules = const <(String, String)>[('timelimit', '15')],
      true,
    );
    expect(ctl.live?.players.single.name, 'CachedPlayer');

    // Switch to r1 (uncached), then back to r0 within 60 s: cached data appears synchronously at 0 ms.
    m.select(r1);
    ctl.follow(true);
    expect(ctl.live, isNull);
    expect(net.trackers.first.stopped, isTrue);

    now = now.add(const Duration(seconds: 30));
    m.select(r0);
    ctl.follow(true);
    expect(ctl.live, isNotNull);
    expect(ctl.answered, isTrue);
    expect(ctl.tried, isTrue);
    expect(ctl.live!.players.single.name, 'CachedPlayer');
    expect(ctl.live!.rules.single.$1, 'timelimit');

    // After 61 s past last write, TTL expires and r0 starts fresh.
    m.select(r1);
    ctl.follow(true);
    now = now.add(const Duration(seconds: 35));
    m.select(r0);
    ctl.follow(true);
    expect(ctl.live, isNull);
    expect(ctl.tried, isFalse);

    // Fill 65 distinct servers to verify 64-entry LRU eviction evicts the oldest entry.
    for (var i = 0; i < 65; i++) {
      final ri = m.view[i];
      m.select(ri);
      ctl.follow(true);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = ri.rec
          ..players = <PlayerInfo>[PlayerInfo('P$i', i, '20')],
        true,
      );
    }
    // Entry 0 should have been evicted (65 > 64), while entry 1 is still cached.
    m.select(m.view[0]);
    ctl.follow(true);
    expect(ctl.live, isNull);
    m.select(m.view[1]);
    ctl.follow(true);
    expect(ctl.live?.players.single.name, 'P1');
  });

  testWidgets('DetailsBand renders baseline Version, Clients, and Anticheat at 0 ms before live answer while keeping tried false', (tester) async {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46],
      clients: <String>['cs16', 'cs15'],
      baseVersion: 'Counter-Strike 1.5',
    );
    const csRec = ServerRecord(
      name: 'Berlin CS 1.5',
      game: 'Counter-Strike 1.6',
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 24,
      host: '198.51.100.80',
      port: 27015,
      proto: 48,
      version: '1.1.2.7/Stdio (reHLDSWON) (P48)',
      raw: <String, String>{'vac': '1', 'version': '1.1.2.7/Stdio'},
      rehldsWon: rw,
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Counter-Strike 1.6': <ServerRecord>[csRec],
      },
    );
    final m = model(net: net);
    m.chooseGame('Counter-Strike 1.6');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    expect(row.asked, isTrue);
    expect(row.online, isTrue);

    final baseLines = baselineDetailLines(catalog, catalog.byName('Counter-Strike 1.6'), row.rec);
    expect(baseLines.where((e) => e.$1 == 'Version').single.$2, contains('reHLDSWON 1.0'));
    expect(baseLines.where((e) => e.$1 == 'Clients').single.$2, 'CS 1.5-1.6');
    expect(baseLines.where((e) => e.$1 == 'Anticheat').single.$2, 'Valve Anti-Cheat');

    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Baseline fields appear immediately at 0 ms before tracker emits any reply.
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('Version')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Clients')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('CS 1.5-1.6')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Anticheat')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Valve Anti-Cheat')), findsOneWidget);
    // Spec 06 S9b: "Nobody is playing." and cvar hints must NOT appear before the first query ends.
    expect(find.descendant(of: band, matching: find.text('Nobody is playing.')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('The server gives out no variables (rules query unanswered).')), findsNothing);

    // Emit live answer with 1 real cvar + server meta rows (gamedir/game_id): Cvars header counts real cvars only.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = csRec.copyWith(folder: 'cstrike', appId: 10)
        ..rules = const <(String, String)>[('mp_timelimit', '25')],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('1')), findsWidgets);
    expect(find.descendant(of: band, matching: find.text('3')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('gamedir')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('game_id')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('3 cvars')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand shows 0 and bandNoCvars when wire cvars are empty instead of synthetic metadata', (tester) async {
    const csRec = ServerRecord(
      name: 'No-Rules CS2',
      game: 'Counter-Strike 2',
      players: 12,
      max: 24,
      map: 'de_mirage',
      pingMs: 18,
      host: '198.51.100.81',
      port: 27015,
      folder: 'csgo',
      appId: 730,
      raw: <String, String>{'steamid': '85568392920000001', 'gamedir': 'csgo'},
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Counter-Strike 2': <ServerRecord>[csRec],
      },
    );
    final m = model(net: net);
    m.chooseGame('Counter-Strike 2');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Server replies with live A2S_INFO (including folder/appId/steamid) but 0 wire cvars (A2S_RULES disabled).
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = csRec
        ..rules = const <(String, String)>[],
      true,
    );
    await tester.pump();

    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('0')), findsWidgets);
    expect(find.descendant(of: band, matching: find.text('0 cvars')), findsNothing);
    expect(find.descendant(of: band, matching: find.text(bandNoCvars)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('gamedir')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('game_id')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('steamid')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  test('Preview draws no latency samples without queries of its own and for WARDOGS: no bar of a timeout', () async {
    const join = 'https://wardogserverlist.com/join?key=id%7C1111';
    final wd = catalog.byKey('wardogs')!.name;
    final net = q3Net();
    final m = model(
      net: FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: net.internet[q3]!,
          wd: <ServerRecord>[
            ServerRecord(name: 'Community', game: wd, gameKey: 'wardogs', players: 5, max: 100, map: 'Ozeti', pingMs: 0, host: '', port: 0, invite: join),
          ],
        },
      ),
    );
    m.chooseGame(q3);
    await pumpEventQueue();
    final r = m.view.first;
    r.pings.addAll(<int>[41, 0, 46]);
    expect(shownPings(m, r, 316), isNotEmpty);
    expect(shownPings(m, r, 316, queries: false), isEmpty);
    m.chooseGame(wd);
    await pumpEventQueue();
    final w = m.view.single;
    w.pings.add(0);
    expect(shownPings(m, w, 316), isEmpty);
    m.dispose();
  });

  testWidgets('Preview: Live status stands over the server fields with no manual Refresh button', (tester) async {
    for (final width in const <double>[1000, 1280]) {
      await pumpSkin(tester, 'reHLSW', size: Size(width, 744), setUp: (ui) => ui.setInfo(true));
      await tester.tap(find.byType(ServerName).first);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('details:refresh')), findsNothing, reason: '$width');
      final live = tester.getRect(find.byKey(const ValueKey<String>('details:live')));
      final players = tester.getRect(find.byKey(const ValueKey<String>('table:players')));
      expect(live.right, lessThanOrEqualTo(players.left), reason: '$width');
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a band table by the keyboard: Ctrl+A takes every row, Up and Down go along, Shift stretches', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> withKey(LogicalKeyboardKey held, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(held);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(held);
      await tester.pump();
    }

    Future<String?> rows() async {
      copied = null;
      await withKey(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyC);
      return copied;
    }

    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(true));
    await tester.tap(find.text('Server 4'));
    await tester.pump();
    await tester.pump();
    final table = find.byKey(const ValueKey<String>('table:players'));
    await tester.tap(find.descendant(of: table, matching: find.text('Ben')));
    await tester.pump();
    expect(await rows(), allOf(contains('Ben'), isNot(contains('Dana'))));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(await rows(), allOf(contains('Dana'), isNot(contains('Ben'))));
    await withKey(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.arrowUp);
    expect(await rows(), allOf(contains('Ben'), contains('Dana')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(await rows(), isNot(contains('Dana')));
    await withKey(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyA);
    expect(await rows(), allOf(contains('Ben'), contains('Dana')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand _editCvar Save reads value before dialog closes and does not throw use-after-dispose', (tester) async {
    tester.view.physicalSize = const Size(1100, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.firstWhere((r) => r.rec.name == 'Server 2');
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    final details = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(details.dispose);
    details.follow(true);

    late FakeRcon link;
    final rcon = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, pw, set, {user = ''}) => link = FakeRcon(pw, set.protocol),
    );
    addTearDown(rcon.dispose);
    rcon
      ..follow(row)
      ..password = 'secret';
    await rcon.connect();

    await tester.pumpWidget(
      RehlswHost(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: DetailsBand(
            controller: details,
            ui: ui,
            rcon: rcon,
            height: 300,
            onResize: (_) {},
            onCollapse: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cvarCell = find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('timelimit'));
    await tester.tap(cvarCell, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('band-menu:cvars:Change value...')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey<String>('cvar-edit:value')), '25');
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Save')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('cvar-edit:value')), findsNothing);
    expect(link.sent, contains('timelimit "25"'));
    await tester.pumpWidget(const SizedBox());
  });

  test('bandGameText strips Q3 color codes before deduplicating mod names', () {
    final d = catalog.byKey('quake3')!;
    expect(
      bandGameText(catalog, d, '^1Quake 3 Arena - Challenge Pro Mode Arena', '^2cpma', '', ''),
      '^1Quake 3 Arena - Challenge Pro Mode Arena',
    );
    expect(bandGameText(catalog, d, 'Quake 3 Arena', '^1baseq3', '', ''), 'Quake 3 Arena');
  });

  testWidgets('DetailsController 2-miss guard, offline status dot, shared cache seeding, and deliverExternal fan-out', (tester) async {
    const rec = ServerRecord(
      name: 'Live Q3',
      game: q3,
      players: 2,
      max: 16,
      map: 'q3dm17',
      pingMs: 32,
      host: '198.51.100.91',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Before 350ms, table hints stay null and header shows Querying... without Live.
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Live')), findsNothing);
    expect(find.byKey(const ValueKey<String>('hint:players')), findsNothing);
    expect(find.byKey(const ValueKey<String>('hint:cvars')), findsNothing);

    // Slow first query shows Querying... (without Live) and muted Querying... inside empty wells after 350ms.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey<String>('details:querying')), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Live')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:players')), matching: find.text('Querying...')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:cvars')), matching: find.text('Querying...')), findsOneWidget);

    final liveRes = LiveResult()
      ..info = rec
      ..players = const <PlayerInfo>[PlayerInfo('Alpha', 10, '20'), PlayerInfo('', 0, '30')]
      ..rules = const <(String, String)>[('timelimit', '20')];
    net.trackers.last.emitAnswer(liveRes, true);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(row.online, isTrue);

    // Second DetailsController (e.g. ServerInfoWindow) inherits cache from frame 1 even while paused.
    final infoCtl = DetailsController(m, paused: (_) => true)..pin(row);
    addTearDown(infoCtl.dispose);
    expect(infoCtl.answered, isTrue);
    expect(infoCtl.tried, isTrue);
    expect(infoCtl.live?.players.length, 2);
    expect(infoCtl.live?.rules.length, 1);

    // deliverExternal updates both Preview and ServerInfoWindow controllers.
    final retryRes = LiveResult()
      ..info = rec.copyWith(players: 3)
      ..players = const <PlayerInfo>[PlayerInfo('Beta', 15, '25')]
      ..rules = const <(String, String)>[('timelimit', '30')];
    DetailsController.deliverExternal(m, row, retryRes);
    await tester.pump();
    expect(infoCtl.live?.players.single.name, 'Beta');
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Beta')), findsOneWidget);

    // 1st miss: transient guard keeps row online and ping line intact.
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(row.online, isTrue);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsNothing);

    // 2nd consecutive miss: marks offline, sets answered=false, StatusDot turns pingBad, ping shows dim no answer.
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(row.online, isFalse);
    final c = RehlswTheme.of(tester.element(find.byType(DetailsBand)));
    expect(tester.widget<StatusDot>(find.byKey(const ValueKey<String>('details:live'))).color, c.pingBad);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand renders BF2 team flags beside team summary', (tester) async {
    final bf2 = catalog.byKey('battlefield2')!.name;
    final rec = ServerRecord(
      name: 'BF2 Strike',
      game: bf2,
      players: 2,
      max: 64,
      map: 'strike_at_karkand',
      pingMs: 25,
      host: '198.51.100.92',
      port: 16567,
      queryPort: 29900,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{bf2: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(bf2);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = rec
        ..players = const <PlayerInfo>[
          PlayerInfo('P1', 10, '20', team: 'USMC'),
          PlayerInfo('P2', 8, '22', team: 'PLA'),
        ],
      true,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('team-flag:US')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('team-flag:CN')), findsOneWidget);
    expect(find.byType(CountryFlag), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('ServerListController.reanchor resets scroll on scrollResetGen and keeps row 0 on background inserts', () {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    final ui = UiSettings(m.settings);
    final ctl = ServerListController(m, ui);
    addTearDown(ctl.dispose);
    ctl.reanchor();
    ctl.firstRow = 2;
    ctl.rememberAnchor();
    m.scrollResetGen++;
    ctl.reanchor();
    expect(ctl.firstRow, 0);

    // At row 0 with top row anchored (_anchorOffset == 0), keep firstRow == 0.
    ctl.rememberAnchor();
    m.rowsTouched();
    ctl.reanchor();
    expect(ctl.firstRow, 0);
  });

  testWidgets('details:ping stays blank while querying an offline row before first result arrives', (tester) async {
    const rec = ServerRecord(
      name: 'Silent Row',
      game: q3,
      players: 0,
      max: 16,
      map: 'q3dm6',
      pingMs: 0,
      host: '198.51.100.99',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first..silent();
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // While Live Querying... is active before tried == true, details:ping must NOT say "no answer".
    expect(find.byKey(const ValueKey<String>('details:querying')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsNothing);

    // Once the first query fails (tried == true, answered == false), details:ping shows "no answer".
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('No answer')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:players')), matching: find.text('The server did not answer.')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:cvars')), matching: find.text('The server did not answer.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('partial live answer clears Querying... so green Live dot never pairs with Querying...', (tester) async {
    const rec = ServerRecord(
      name: 'Black Mesa Slow Rules',
      game: 'Black Mesa',
      players: 4,
      max: 16,
      map: 'dm_crossfire',
      pingMs: 35,
      host: '38.199.7.221',
      port: 27015,
      raw: <String, String>{'vac': '1'},
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{'Black Mesa': <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame('Black Mesa');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitPartial(LiveResult()..info = rec.copyWith(pingMs: 28));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Anticheat')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SS14 hub URI row starts no UDP polling, shows Snapshot, copies hub URI, and omits Quake-3 player columns', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final ss14 = catalog.byKey('ss14')!.name;
    const hubUri = 'ss14://fallout14.example.org:1212';
    final rec = ServerRecord(
      name: 'Fallout 14 Frontier',
      game: ss14,
      gameKey: 'ss14',
      players: 42,
      max: 80,
      map: 'Wasteland',
      mode: 'Fallout14',
      region: 'North America',
      queue: 3,
      pingMs: 0,
      host: '',
      port: 0,
      invite: hubUri,
      raw: const <String, String>{
        'source': 'SS14 Hub (HTTPS)',
        'address': hubUri,
        'preset': 'Fallout14',
        'run_level': '1',
        'round_id': '1234',
        'soft_max_players': '80',
        'tags': 'lang:en, region:na',
        'empty_ignored': '',
      },
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{ss14: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(ss14);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // No UDP tracker started, no false Live dot or Refresh button, no Ping graph.
    expect(net.trackers, isEmpty);
    expect(find.byKey(const ValueKey<String>('details:live')), findsNothing);
    expect(find.byKey(const ValueKey<String>('details:refresh')), findsNothing);
    expect(find.byKey(const ValueKey<String>('details:snapshot')), findsOneWidget);
    expect(find.byType(BandGraph), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Ping:')), findsNothing);

    // Game line uses plain ASCII hyphen, never en-dash.
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('$ss14 - Fallout14')), findsOneWidget);

    // Copy button says Copy address (not Copy IP address) and copies the ss14:// URI.
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:copy')), matching: find.text('Copy address')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('details:copy')));
    await tester.pump();
    expect(copied, hubUri);

    // Players panel omits Quake-3 Score/Ping columns and shows clean hint.
    final players = find.byKey(const ValueKey<String>('table:players'));
    expect(find.descendant(of: players, matching: find.text('Score')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('Ping')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('The server does not list its players.')), findsOneWidget);

    // Cvars panel populates hub metadata from rec.raw (filtering empty values, adding region/queue).
    final cvars = find.byKey(const ValueKey<String>('table:cvars'));
    expect(find.descendant(of: cvars, matching: find.text('preset')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('round_id')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('soft_max_players')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('empty_ignored')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('9')), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController surfaces synthetic A2S_PLAYER rosters on live detail queries', () async {
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'Synthetic Roster Test',
      game: cs,
      players: 12,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.98',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(cs);
    await Future<void>.delayed(Duration.zero);
    final row = m.view.single;
    m.select(row);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    expect(row.fake, isNull);
    final fakesBefore = m.counts.$2;

    // Live detail tick returns synthetic Player1..Player12 with identical 1:05:00 duration.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '1:05:00'),
        ],
      true,
    );
    expect(row.liveFakeReason, syntheticRosterReason);
    expect(row.fake, syntheticRosterReason);
    expect(m.counts.$2, fakesBefore + 1);
    expect(m.fakeReport().$2, contains(syntheticRosterReason));

    // Subsequent legitimate roster clears the live roster fake flag.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 1; i <= 12; i++) PlayerInfo('RealUser_$i', i, '${i * 3}:10'),
        ],
      true,
    );
    expect(row.liveFakeReason, isNull);
    expect(row.fake, isNull);
    expect(m.counts.$2, fakesBefore);
  });

  testWidgets('Preview ping average uses live-measured pings once live ticks arrive, ignoring inflated bulk-scan ping', (tester) async {
    const srv = ServerRecord(
      name: 'Congested Bulk Scan Server',
      game: q3,
      players: 4,
      max: 16,
      map: 'q3dm17',
      pingMs: 185,
      host: '198.51.100.95',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    expect(row.pings, <int>[185]);
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Live ticks arrive at 24 ms and 26 ms: average must be 25.0, not inflated by the 185 ms bulk-scan ping.
    net.trackers.last.emitAnswer(LiveResult()..info = srv.copyWith(pingMs: 24), true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('24, \u00d8 24.0')), findsOneWidget);

    net.trackers.last.emitAnswer(LiveResult()..info = srv.copyWith(pingMs: 26), true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('24, \u00d8 25.0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('overflowing Cvars BandTable renders an always-visible scrollbar cue', (tester) async {
    const srv = ServerRecord(
      name: 'Many Cvars Server',
      game: q3,
      players: 1,
      max: 16,
      map: 'q3dm17',
      pingMs: 25,
      host: '198.51.100.96',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..rules = <(String, String)>[
          for (var i = 0; i < 40; i++) ('bm_lagcompensation_setting_$i', '$i'),
        ],
      true,
    );
    await tester.pump();

    final bar = tester.widget<LaneBar>(find.byKey(const ValueKey<String>('scroll:cvars')));
    expect(bar.alwaysVisible, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ServerList row with max == 0 omits CapacityBar and uses full Players cell width', (tester) async {
    const seRec = ServerRecord(
      name: 'Space Engineers Torch Cluster',
      game: q3,
      players: 14,
      bots: 34,
      max: 0,
      map: 'Star System',
      pingMs: 32,
      host: '198.51.100.97',
      port: 27016,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[seRec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    expect(find.byType(CapacityBar), findsNothing);
    final playersHeader = tester.getRect(find.byKey(const ValueKey<String>('header:Players')));
    final playersText = tester.getRect(find.text(m.view.first.row.playersWithQueue));
    // Text right edge sits flush near the right edge of the Players column, not recessed by 50 px.
    expect(playersHeader.right - playersText.right, lessThan(16));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Hidden servers modal renders summary, hairline separator, and whole-row non-wrapping list', (tester) async {
    final fakeNet = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Good Server', '198.51.100.1', 27960, players: 6, max: 16),
          for (var i = 0; i < 20; i++)
            rec('Clone Farm Server With Long Title', '203.0.113.50', 27015 + i, players: 40, max: 32),
        ],
      },
    );
    final m = model(net: fakeNet);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    final ctx = tester.element(find.byType(ServerList));
    showFakeReport(ctx, m);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:Hidden servers')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('fake-report:separator')), findsOneWidget);
    final listRect = tester.getRect(find.byKey(const ValueKey<String>('fake-report:list')));
    // Exact integer multiple of row height (14 rows * 20 px = 280 px) so the last visible row is never sliced.
    expect(listRect.height % 20.0, closeTo(0.0, 0.01));
    expect(find.byKey(const ValueKey<String>('scroll:fake-report')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dialog-button:Copy')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dialog-button:OK')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:Hidden servers')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('1-tick transient miss guard preserves recently-online rows for 1 retry while stale rows go No answer on tick 1', () async {
    var now = DateTime.utc(2026, 12, 28, 12);
    const freshRec = ServerRecord(
      name: 'Fresh Rust Server',
      game: q3,
      players: 10,
      max: 100,
      map: 'q3dm17',
      pingMs: 27,
      host: '198.51.100.110',
      port: 27960,
    );
    const staleZeroPing = ServerRecord(
      name: 'Stale Cache Zero Ping',
      game: q3,
      players: 0,
      max: 16,
      map: 'q3dm6',
      pingMs: 0,
      host: '198.51.100.111',
      port: 27960,
    );
    const staleOldAnswer = ServerRecord(
      name: 'Stale Old Answer',
      game: q3,
      players: 4,
      max: 16,
      map: 'q3dm6',
      pingMs: 42,
      host: '198.51.100.112',
      port: 27960,
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[freshRec, staleZeroPing, staleOldAnswer],
      },
    );
    final m = model(net: net, now: () => now);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);

    final freshRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.110');
    final zeroPingRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.111');
    final oldAnswerRow = m.view.firstWhere((r) => r.rec.host == '198.51.100.112');

    // Recently answered (5 s ago, pingMs > 0, consecutiveSilent == 0): tick 1 miss stays online and querying.
    freshRow.answer(freshRec, at: now, mono: m.mono());
    now = now.add(const Duration(seconds: 5));
    m.select(freshRow);
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);

    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(freshRow.online, isTrue);
    expect(ctl.tried, isFalse);
    expect(ctl.misses, 0);

    // Tick 2 recovers cleanly.
    net.trackers.last.emitAnswer(LiveResult()..info = freshRec.copyWith(pingMs: 31), true);
    expect(freshRow.online, isTrue);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isTrue);

    // Selecting a freshly-answered row that misses BOTH tick 1 and tick 2 demotes on tick 2.
    m.select(zeroPingRow);
    ctl.follow(true);
    // zeroPingRow has pingMs == 0 -> stale, goes No answer immediately on tick 1.
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(zeroPingRow.online, isFalse);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isFalse);

    // oldAnswerRow answered 65 s ago -> stale, goes No answer immediately on tick 1.
    oldAnswerRow.answer(staleOldAnswer, at: now, mono: m.mono());
    now = now.add(const Duration(seconds: 65));
    m.select(oldAnswerRow);
    ctl.follow(true);
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(oldAnswerRow.online, isFalse);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isFalse);

    // Fresh row with consecutiveSilent > 0 (e.g. missed viewport probe) goes No answer immediately on tick 1.
    final silentFresh = ListRow(freshRec, query: const Endpoint('198.51.100.110', 27960))
      ..answer(freshRec, at: now, mono: m.mono())
      ..consecutiveSilent = 1;
    final silentCtl = DetailsController(m, tick: const Duration(hours: 1))..pin(silentFresh);
    addTearDown(silentCtl.dispose);
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(silentFresh.online, isFalse);
    expect(silentCtl.tried, isTrue);
    expect(silentCtl.answered, isFalse);

    // Fresh row with 2 consecutive misses (tick 1 guarded, tick 2 demotes).
    final twoMissRow = ListRow(freshRec, query: const Endpoint('198.51.100.110', 27960))
      ..answer(freshRec, at: now, mono: m.mono());
    final twoMissCtl = DetailsController(m, tick: const Duration(hours: 1))..pin(twoMissRow);
    addTearDown(twoMissCtl.dispose);
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(twoMissRow.online, isTrue);
    expect(twoMissCtl.tried, isFalse);
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(twoMissRow.online, isFalse);
    expect(twoMissCtl.tried, isTrue);
    expect(twoMissCtl.answered, isFalse);
  });

  testWidgets('OpenRA, Luanti, and Soldat show Live without Refresh, Snapshot, or a fake ping graph', (tester) async {
    for (final (key, host, port) in const <(String, String, int)>[
      ('openra_ra', '71.187.161.39', 1234),
      ('luanti', '185.104.249.119', 30000),
      ('soldat', '45.76.84.88', 23077),
    ]) {
      final def = catalog.byKey(key)!;
      final srv = ServerRecord(
        name: '${def.name} Live Box',
        game: def.name,
        gameKey: def.key,
        players: 4,
        max: 16,
        map: 'Arena',
        pingMs: 0,
        host: host,
        port: port,
      );
      final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{def.name: <ServerRecord>[srv]});
      final m = model(net: net);
      m.chooseGame(def.name);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      final row = m.view.single;
      m.select(row);
      final ui = UiSettings(m.settings)..setInfo(true);
      await pumpApp(tester, m, ui: ui);
      await tester.pump();

      net.trackers.last.emitAnswer(LiveResult()..info = srv, true);
      await tester.pump();

      expect(find.byKey(const ValueKey<String>('details:live')), findsOneWidget, reason: key);
      expect(find.byKey(const ValueKey<String>('details:refresh')), findsNothing, reason: key);
      expect(find.byKey(const ValueKey<String>('details:snapshot')), findsNothing, reason: key);
      expect(find.byType(BandGraph), findsNothing, reason: key);
      expect(find.byKey(const ValueKey<String>('details:ping')), findsNothing, reason: key);
      expect(shownPings(m, row, 316), isEmpty, reason: key);

      await tester.pumpWidget(const SizedBox());
    }
  });

  test('DetailsController never flags Valve Max Players privacy sentinel and requires 2 ticks or corroboration before BanList write', () async {
    final bans = BanList(null, now: () => DateTime.utc(2026, 12, 28));
    const csgo = 'Counter-Strike: Global Offensive';
    const cs16 = 'Counter-Strike 1.6';
    const privacySrv = ServerRecord(
      name: 'FEAR PROJECT / CS:GO MIRAGE #2',
      game: csgo,
      players: 12,
      max: 20,
      map: 'de_mirage',
      pingMs: 24,
      host: '94.26.255.106',
      port: 27055,
      proto: 17,
      appId: 9032,
    );
    const synthSrv = ServerRecord(
      name: 'Synthetic Two Tick',
      game: cs16,
      players: 12,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.120',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    const corroboratedSrv = ServerRecord(
      name: 'Feed Inflated Synthetic',
      game: cs16,
      players: 0,
      max: 32,
      map: 'de_dust2',
      pingMs: 0,
      host: '198.51.100.121',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TrackedFakeNet(
      testBans: bans,
      internet: <String, List<ServerRecord>>{
        csgo: <ServerRecord>[privacySrv],
        cs16: <ServerRecord>[synthSrv, corroboratedSrv],
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);

    // 1. CS:GO "Max Players" (host_players_show 1) privacy sentinel is NEVER flagged or banned.
    m.chooseGame(csgo);
    await Future<void>.delayed(Duration.zero);
    final privRow = m.view.single;
    m.select(privRow);
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = privacySrv
        ..playersReceived = true
        ..players = const <PlayerInfo>[PlayerInfo('Max Players', 20, '1:01:32')],
      true,
    );
    expect(privRow.liveFakeReason, isNull);
    expect(privRow.fake, isNull);
    expect(bans.isBanned('94.26.255.106', 27055, game: 'counterstrike_go'), isFalse);

    // 2. Live synthetic roster without corroboration requires 2 consecutive ticks before permanent BanList write.
    m.chooseGame(cs16);
    await Future<void>.delayed(Duration.zero);
    final synthRow = m.internetList!.rows.firstWhere((r) => r.rec.host == '198.51.100.120');
    m.select(synthRow);
    ctl.follow(true);
    final synthPlayers = <PlayerInfo>[for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '1:05:00')];
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = synthSrv
        ..playersReceived = true
        ..players = synthPlayers,
      true,
    );
    expect(synthRow.liveFakeReason, syntheticRosterReason);
    expect(bans.isBanned('198.51.100.120', 27015, game: 'counterstrike16'), isFalse, reason: 'tick 1 alone must not permanently ban without corroboration');

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = synthSrv
        ..playersReceived = true
        ..players = synthPlayers,
      true,
    );
    expect(bans.isBanned('198.51.100.120', 27015, game: 'counterstrike16'), isTrue, reason: '2 consecutive synthetic ticks record permanent ban');

    // 3. Live synthetic roster corroborated by feed-vs-UDP inflation (0 in feed -> 24 live) bans on tick 1.
    final corrRow = m.internetList!.rows.firstWhere((r) => r.rec.host == '198.51.100.121');
    m.select(corrRow);
    ctl.follow(true);
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = corroboratedSrv.copyWith(players: 24, pingMs: 25)
        ..playersReceived = true
        ..players = synthPlayers,
      true,
    );
    expect(bans.isBanned('198.51.100.121', 27015, game: 'counterstrike16'), isTrue, reason: 'feed-vs-UDP corroboration permits BanList write on tick 1');
  });

  testWidgets('Hidden servers modal rebalances name/reason flex to 2:3 and shows HoverTip for full reason', (tester) async {
    final fakeNet = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Good Server', '198.51.100.1', 27960, players: 6, max: 16),
          rec('Short', '203.0.113.55', 27960, players: 40, max: 32),
        ],
      },
    );
    final m = model(net: fakeNet);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    final ctx = tester.element(find.byType(ServerList));
    showFakeReport(ctx, m);
    await tester.pumpAndSettle();

    final listFinder = find.byKey(const ValueKey<String>('fake-report:list'));
    final expanded = tester.widgetList<Expanded>(find.descendant(of: listFinder, matching: find.byType(Expanded))).toList();
    expect(expanded.length, 2);
    expect(expanded[0].flex, 2, reason: 'name column uses flex 2');
    expect(expanded[1].flex, 3, reason: 'reason column uses flex 3');

    final reasonFinder = find.descendant(of: listFinder, matching: find.text('40 players on 32 slots'));
    expect(reasonFinder, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(reasonFinder));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('40 players on 32 slots'), findsNWidgets(2), reason: 'HoverTip renders full reason on hover');
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Preview shows Luanti without Score column, ARK named player count, and Q3 cvar value colors', (tester) async {
    final luanti = catalog.byKey('luanti')!.name;
    final ark = catalog.byKey('ark_evolved')!.name;
    final rtcw = catalog.byKey('rtcw')!.name;

    final luantiRec = ServerRecord(
      name: 'Luanti Survival',
      game: luanti,
      gameKey: 'luanti',
      players: 2,
      max: 20,
      map: '',
      pingMs: 0,
      host: '185.104.249.119',
      port: 30000,
    );
    final arkRec = ServerRecord(
      name: 'ARK Cluster',
      game: ark,
      gameKey: 'ark_evolved',
      players: 2,
      max: 70,
      map: 'TheIsland',
      pingMs: 32,
      host: '198.51.100.140',
      port: 27015,
    );
    final rtcwRec = ServerRecord(
      name: '^1Wolf ^7Server',
      game: rtcw,
      gameKey: 'rtcw',
      players: 1,
      max: 16,
      map: 'mp_beach',
      pingMs: 28,
      host: '198.51.100.141',
      port: 27960,
    );

    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        luanti: <ServerRecord>[luantiRec],
        ark: <ServerRecord>[arkRec],
        rtcw: <ServerRecord>[rtcwRec],
      },
    );
    final m = model(net: net);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);

    // 1. Luanti omits the all-zero Score column when player names are listed.
    m.chooseGame(luanti);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.single);
    await tester.pump();
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = luantiRec
        ..players = const <PlayerInfo>[PlayerInfo('BuilderOne', 0, ''), PlayerInfo('MinerTwo', 0, '')],
      true,
    );
    await tester.pump();
    final playersTable = find.byKey(const ValueKey<String>('table:players'));
    expect(find.descendant(of: playersTable, matching: find.text('BuilderOne')), findsOneWidget);
    expect(find.descendant(of: playersTable, matching: find.text('Score')), findsNothing);

    // 2. ARK Players header uses cells.length (3) when bots == 0 and named players exceed r.humans (2).
    m.chooseGame(ark);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.single);
    await tester.pump();
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = arkRec
        ..playersReceived = true
        ..players = const <PlayerInfo>[
          PlayerInfo('SurvivorA', 0, '10:00'),
          PlayerInfo('SurvivorB', 0, '12:00'),
          PlayerInfo('SurvivorC', 0, '14:00'),
        ],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('3')), findsWidgets);

    // 3. RtCW / Q3 cvar values render with ServerName color codes (stripping ^1 on gamename).
    m.chooseGame(rtcw);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.single);
    await tester.pump();
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = rtcwRec
        ..rules = const <(String, String)>[('gamename', 'rtcw^1Pro')],
      true,
    );
    await tester.pump();
    final cvarsTable = find.byKey(const ValueKey<String>('table:cvars'));
    expect(find.descendant(of: cvarsTable, matching: find.byWidgetPredicate((w) => w is ServerName && w.raw == 'rtcw^1Pro')), findsOneWidget);
    expect(find.descendant(of: cvarsTable, matching: find.text('rtcw^1Pro')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController.follow rebinds equal key and query in place without restarting tracker', () async {
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'CS Arena',
      game: cs,
      players: 4,
      max: 24,
      map: 'de_dust2',
      pingMs: 22,
      host: '198.51.100.150',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await Future<void>.delayed(Duration.zero);

    final firstRow = m.view.single;
    m.select(firstRow);
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    expect(net.trackers.length, 1);
    final tracker = net.trackers.single;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv
        ..players = const <PlayerInfo>[PlayerInfo('First', 10, '5:00')],
      true,
    );
    expect(ctl.answered, isTrue);

    // Replace the row in the list with a fresh ListRow having the same key, query, and game.
    final replacement = ListRow(srv.copyWith(players: 5), query: firstRow.query);
    m.internetList!.rows[0] = replacement;
    m.internetList!.bump();
    m.rejudgeInternet();
    expect(identical(m.selected, replacement), isTrue);
    ctl.follow(true);

    expect(identical(ctl.row, replacement), isTrue);
    expect(net.trackers.length, 1, reason: 'existing tracker must be reused without restart');
    expect(tracker.stopped, isFalse);

    // Subsequent ticks from the reused tracker apply directly to the rebound replacement row.
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(players: 9, pingMs: 19)
        ..players = const <PlayerInfo>[PlayerInfo('Second', 12, '6:00')],
      true,
    );
    expect(replacement.rec.players, 9);
    expect(ctl.live?.players.single.name, 'Second');
  });

  testWidgets('InfoText._claimed only suppresses the exact pointer and timestamp event', (tester) async {
    const e1 = PointerDownEvent(pointer: 7, timeStamp: Duration(milliseconds: 100), buttons: kSecondaryMouseButton);
    const e2SameIdDifferentTime = PointerDownEvent(pointer: 7, timeStamp: Duration(milliseconds: 250), buttons: kSecondaryMouseButton);

    InfoText.claim(e1);
    expect(InfoText.isClaimed(e1), isTrue);
    expect(InfoText.isClaimed(e2SameIdDifferentTime), isFalse);

    await tester.pumpWidget(
      const RehlswHost(
        child: SizedBox(
          width: 300,
          height: 120,
          child: InfoText(child: Text('Selectable info line')),
        ),
      ),
    );
    await tester.pump();

    // Claiming an earlier event with pointer id 1 must not block a later right click that reuses pointer id 1.
    InfoText.claim(const PointerDownEvent(pointer: 1, timeStamp: Duration(milliseconds: 1), buttons: kSecondaryMouseButton));
    final center = tester.getCenter(find.text('Selectable info line'));
    await tester.sendEventToBinding(
      PointerDownEvent(pointer: 1, timeStamp: const Duration(milliseconds: 500), position: center, buttons: kSecondaryMouseButton),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('info-menu:all')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController live roster check never flags or bans 24-bot servers or live TV relays', () async {
    const cs = 'Counter-Strike 1.6';
    const botSrv = ServerRecord(
      name: '24 Bot Arena',
      game: cs,
      players: 24,
      max: 24,
      bots: 24,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.160',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    const tvSrv = ServerRecord(
      name: 'HLTV Relay',
      game: cs,
      players: 24,
      max: 32,
      bots: 0,
      map: 'de_inferno',
      pingMs: 25,
      host: '198.51.100.161',
      port: 27020,
      proto: 48,
      appId: 10,
      tv: false,
    );
    final bans = BanList(null, now: () => DateTime.utc(2026, 12, 28));
    final net = _TrackedFakeNet(
      testBans: bans,
      internet: <String, List<ServerRecord>>{cs: <ServerRecord>[botSrv, tvSrv]},
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await Future<void>.delayed(Duration.zero);

    final frozenZeroRoster = <PlayerInfo>[
      for (var i = 0; i < 24; i++) PlayerInfo('BotPlayer_$i', 0, '3:20:00'),
    ];

    final botRow = m.internetList!.rows[0];
    m.select(botRow);
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    for (var tick = 0; tick < 3; tick++) {
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = botSrv
          ..protocol = 48
          ..playersReceived = true
          ..players = frozenZeroRoster,
        true,
      );
    }
    expect(botRow.liveFakeReason, isNull);
    expect(botRow.fake, isNull);
    expect(bans.why(botSrv.host, botSrv.port, game: 'counterstrike16'), isNull);

    // Server whose tv flag arrives only in res.info is also exempt from synthetic roster flagging and bans.
    final tvRow = m.internetList!.rows[1];
    m.select(tvRow);
    ctl.follow(true);
    for (var tick = 0; tick < 3; tick++) {
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = tvSrv.copyWith(tv: true)
          ..protocol = 48
          ..playersReceived = true
          ..players = frozenZeroRoster,
        true,
      );
    }
    expect(tvRow.liveFakeReason, isNull);
    expect(tvRow.fake, isNull);
    expect(bans.why(tvSrv.host, tvSrv.port, game: 'counterstrike16'), isNull);
  });

  testWidgets('DetailsBand suppresses false connecting text for hidden bots and keeps classified human count', (tester) async {
    final cod4 = catalog.byKey('callofduty4')!.name;
    final hiddenBotsSrv = ServerRecord(
      name: 'CoD4 Hidden Bots',
      game: cod4,
      players: 20,
      max: 32,
      bots: 8,
      botsByServer: true,
      map: 'mp_crash',
      pingMs: 30,
      host: '198.51.100.170',
      port: 28960,
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{cod4: <ServerRecord>[hiddenBotsSrv]},
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(cod4);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.single);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = hiddenBotsSrv
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 1; i <= 12; i++) PlayerInfo('Human$i', i * 10, '${25 + i}'),
        ],
      true,
    );
    await tester.pump();

    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('12 + 8 bots')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('connecting')), findsNothing);

    // Server with only connecting rows (0 humans, 0 bots) must not overwrite shownHumans with 2.
    final connOnlySrv = hiddenBotsSrv.copyWith(players: 0, bots: 0, botsByServer: false);
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = connOnlySrv
        ..playersReceived = true
        ..players = const <PlayerInfo>[
          PlayerInfo('JoinA', 0, '-1', kind: PlayerKind.connecting),
          PlayerInfo('JoinB', 0, '-1', kind: PlayerKind.connecting),
        ],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('0')), findsWidgets);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:players')), matching: find.text('connecting')), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsController and DetailsBand preserve feed-verified extraBots on raw live preview answers', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final feedRec = ServerRecord(
      name: 'Dust2 Public',
      game: cs,
      players: 4,
      max: 32,
      bots: 16,
      extraBots: 16,
      playersExcludeBots: true,
      map: 'de_dust2',
      pingMs: 0,
      host: '198.51.100.181',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final rawLive = ServerRecord(
      name: 'Dust2 Public',
      game: cs,
      players: 20,
      max: 32,
      bots: 0,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.181',
      port: 27015,
      proto: 48,
      appId: 10,
    );

    final unitRow = ListRow(
      feedRec,
      query: const Endpoint('198.51.100.181', 27015),
      feedExtraBotsMono: Duration.zero,
    )..answer(rawLive, mono: const Duration(seconds: 30), fromFeed: false);
    expect((unitRow.rec.bots, unitRow.rec.extraBots, unitRow.humans), (0, 0, 4));
    expect(DetailsController.effectiveLiveBots(unitRow, LiveResult()..info = rawLive, nowMono: const Duration(seconds: 30)), 16);
    expect(DetailsController.effectiveLiveBots(unitRow, LiveResult()..info = rawLive.copyWith(map: 'de_inferno'), nowMono: const Duration(seconds: 30)), 0);
    expect(DetailsController.effectiveLiveBots(unitRow, LiveResult()..info = rawLive.copyWith(players: 10), nowMono: const Duration(seconds: 30)), 0);

    final bans = BanList(null, now: () => DateTime.utc(2026, 12, 28));
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{cs: <ServerRecord>[feedRec]},
      testBans: bans,
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.single;
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    final botHeavyRoster = <PlayerInfo>[
      for (var i = 0; i < 20; i++) PlayerInfo('BotPlayer_$i', 0, '3:20:00'),
    ];
    for (var tick = 0; tick < 3; tick++) {
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = rawLive
          ..protocol = 48
          ..playersReceived = true
          ..players = botHeavyRoster,
        true,
      );
    }
    await tester.pump();

    expect((row.rec.bots, row.rec.extraBots, row.humans), (0, 0, 4));
    expect(row.backendLegacyExtraBotsAt(m.mono()), 16);
    expect(row.liveFakeReason, isNull);
    expect(row.fake, isNull);
    expect(bans.why(rawLive.host, rawLive.port, game: 'counterstrike16'), isNull);
    // During warm-up (< 6 live commits with feed extraBots > 0 and hidden == 0), Checking players... is shown
    // with an inline monochrome spinner, and feed extraBots are NOT added into real bots.
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.byType(InlineSpinner)), findsOneWidget);
    expect(
      find.descendant(of: find.byType(DetailsBand), matching: find.textContaining('Checking players...')),
      findsOneWidget,
    );
    // Once 6 live commits complete without hiding anyone, Checking players... and spinner clear cleanly.
    for (var tick = 0; tick < 3; tick++) {
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = rawLive
          ..protocol = 48
          ..playersReceived = true
          ..players = botHeavyRoster,
        true,
      );
    }
    await tester.pump();
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.byType(InlineSpinner)), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('4')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsController, DetailsBand, ServerInfoWindow, and MobileDetailsSheet apply RosterFilter cleanly', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Preview Filter Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.190',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final srvOther = srv.copyWith(name: 'Clean Server', host: '198.51.100.191');
    var monoMs = 1000;
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv, srvOther]},
    );
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows[0];
    final otherRow = m.internetList!.rows[1];
    m.select(row);

    LiveResult wave(String prefix, int baseSec, {bool includeReal = true}) => LiveResult()
      ..info = srv.copyWith(players: includeReal ? 10 : 8)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        if (includeReal) const PlayerInfo('RealHuman1', 12, '10:00'),
        if (includeReal) const PlayerInfo('RealHuman2', 8, '8:00'),
        for (var i = 0; i < 8; i++) PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}'),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    final tracker = net.trackers.last;
    // Partial updates must never commit filter state (commit: false).
    tracker.emitPartial(wave('WaveA', 400));
    monoMs += 2000;
    tracker.emitPartial(wave('WaveB', 900));
    monoMs += 2000;
    tracker.emitPartial(wave('WaveA', 1400));
    await tester.pump();
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsOneWidget);

    // Complete ticks prove the rotating ghost roster.
    monoMs += 2000;
    tracker.emitAnswer(wave('WaveA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('WaveB', 900), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('WaveA', 1400), true);
    await tester.pump();

    // DetailsBand hides the 8 ghosts (fades/collapses exiting fakes with "(fake)" over 400ms regardless of ui.smooth),
    // shows spinning "Fake players detected, filtering..." during fade, then settles to clean header "2" + bottom footer.
    expect(find.descendant(of: band, matching: find.text('RealHuman1')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('RealHuman2')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('WaveA_0 (fake)')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.byType(InlineSpinner)), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Fake players detected, filtering...')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);
    expect(find.descendant(of: band, matching: find.textContaining('connecting')), findsNothing);
    // After the 720ms hold+collapse finishes, exiting "(fake)" rows & spinner are gone, and bottom footer appears.
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(find.descendant(of: band, matching: find.text('WaveA_0 (fake)')), findsNothing);
    expect(find.descendant(of: band, matching: find.byType(InlineSpinner)), findsNothing);
    expect(find.descendant(of: band, matching: find.text('2')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);
    // Raw live players remain intact on ListRow, and hidden fake players stay separated from real bots (2 / 32, 0 bots).
    expect(row.playerNames.length, 10);
    expect((row.humans, row.bots, row.total, row.row.players), (2, 0, 2, '2 / 32'));

    // Consecutive info-only partial updates and fallback ticks reusing previous raw players
    // must NEVER flicker hidden ghosts back.
    monoMs += 1000;
    tracker.emitPartial(
      LiveResult()
        ..info = srv.copyWith(players: 10)
        ..protocol = 48
        ..playersReceived = false,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);

    // Second consecutive info-only partial (previous `live` was itself a partial with playersReceived=false).
    monoMs += 1000;
    tracker.emitPartial(
      LiveResult()
        ..info = srv.copyWith(players: 10)
        ..protocol = 48
        ..playersReceived = false,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);

    // Tracker fallback complete tick reusing raw players (playersReceived=false).
    monoMs += 1000;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(players: 10)
        ..protocol = 48
        ..playersReceived = false
        ..players = wave('WaveA', 1400).players,
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);

    // When all players are hidden (0 visible, 8 hidden), DetailsBand shows "Nobody is playing." + empty-server footer
    // and does NOT fall back to RCON.
    final rcon = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, pw, set, {user = ''}) => FakeRcon(pw, set.protocol)
        ..statusText = 'hostname: Test\n#      name userid uniqueid frag time ping loss adr\n'
            '# 1 "RconOnlyGhost" 1 STEAM_0:0:1 0 10:00 20 0 198.51.100.1:27005\n',
    );
    addTearDown(rcon.dispose);
    rcon
      ..follow(row)
      ..password = 'secret';
    await rcon.connect();
    expect(rcon.players, isNotEmpty);
    monoMs += 2000;
    tracker.emitAnswer(wave('WaveB', 1900, includeReal: false), true);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: band, matching: find.text('0')), findsWidgets);
    expect(find.descendant(of: band, matching: find.text('Nobody is playing.')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Server is actually empty - 8 fake players hidden')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('RconOnlyGhost')), findsNothing);
    expect(row.playerNames.length, 8);

    // Switching rows resets the filter cleanly.
    m.select(otherRow);
    await tester.pump();
    monoMs += 2000;
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srvOther.copyWith(players: 1)
        ..protocol = 48
        ..playersReceived = true
        ..players = const <PlayerInfo>[PlayerInfo('WaveA_0', 5, '10:00')],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('WaveA_0')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Fake players')), findsNothing);
    expect(find.descendant(of: band, matching: find.textContaining('fake players hidden')), findsNothing);

    // ServerInfoWindow filters ghosts, shows bottom summary footer once settled, and shows empty-server footer when all hidden.
    await tester.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 520,
          height: 520,
          child: ServerInfoWindow(model: m, ui: ui, row: row, onClose: () {}),
        ),
      ),
    );
    await tester.pump();
    final infoTracker = net.trackers.last;
    monoMs += 2000;
    infoTracker.emitAnswer(wave('WaveA', 400), true);
    monoMs += 2000;
    infoTracker.emitAnswer(wave('WaveB', 900), true);
    monoMs += 2000;
    infoTracker.emitAnswer(wave('WaveA', 1400), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('RealHuman1'), findsOneWidget);
    expect(find.text('WaveA_0'), findsNothing);
    expect(find.text('8 fake players hidden (spoofed by server)'), findsOneWidget);
    expect(find.textContaining('Checking players'), findsNothing);
    monoMs += 2000;
    infoTracker.emitAnswer(wave('WaveB', 1900, includeReal: false), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Nobody is playing.'), findsOneWidget);
    expect(find.text('Server is actually empty - 8 fake players hidden'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // MobileDetailsSheet filters ghosts, updates Players tab count, and shows settled bottom footer.
    final mobileCtl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(mobileCtl.dispose);
    m.select(row);
    mobileCtl.follow(true);
    final mobileTracker = net.trackers.last;
    await tester.pumpWidget(
      RehlswHost(
        child: MobileDetailsSheet(
          row: row,
          model: m,
          controller: mobileCtl,
          onClose: () {},
          onConnect: (_) {},
          onCopyAddress: (_) {},
          onCopyLink: (_) {},
          onAddedToList: (_, _) {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    monoMs += 2000;
    mobileTracker.emitAnswer(wave('WaveA', 400), true);
    monoMs += 2000;
    mobileTracker.emitAnswer(wave('WaveB', 900), true);
    monoMs += 2000;
    mobileTracker.emitAnswer(wave('WaveA', 1400), true);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('mobile-details:tab-players')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Players (2)'), findsWidgets);
    expect(find.text('RealHuman1'), findsOneWidget);
    expect(find.text('WaveA_0'), findsNothing);
    expect(find.text('8 fake players hidden (spoofed by server)'), findsOneWidget);
    expect(find.textContaining('Checking players'), findsNothing);
    expect(find.textContaining('connecting'), findsNothing);

    monoMs += 2000;
    mobileTracker.emitAnswer(wave('WaveB', 1900, includeReal: false), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Players (0)'), findsWidgets);
    expect(find.text('Nobody is playing.'), findsOneWidget);
    expect(find.text('Server is actually empty - 8 fake players hidden'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  test('playersHeaderSummary avoids double-counting across declared bots, feed extraBots, and live-hidden rows', () {
    // 1. Proven Q3 all-fake server: 23 total, 0 declared, 0 feed extra, 23 hidden, 0 visible.
    const q3Rec = ServerRecord(name: 'Q3', game: 'Call of Duty 4', players: 23, max: 46, map: 'mp_crash', pingMs: 30, host: '198.51.100.30', port: 28960);
    final s1 = playersHeaderSummary(
      rec: q3Rec,
      rowHumans: 0,
      rowBots: 23,
      listedHumans: 0,
      classifiedBotRows: 0,
      hiddenFake: 23,
      validLiveHidden: 23,
      hideFakePlayers: true,
    );
    expect((s1.shownHumans, s1.nonHiddenBots, s1.hiddenFake), (0, 0, 23));

    // 2. A2S server with legacy feed extraBots=31, 24 hidden live, 8 listed -> single-source live positive wins (8 humans, 0 real bots, 24 hidden; never cross-subtracts extraBots!).
    const a2sRec = ServerRecord(
      name: 'A2S',
      game: 'Counter-Strike 1.6',
      players: 32,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.31',
      port: 27015,
      bots: 31,
      extraBots: 31,
      botsByServer: true,
      appId: 10,
    );
    final s2 = playersHeaderSummary(
      rec: a2sRec,
      rowHumans: 8,
      rowBots: 0,
      listedHumans: 8,
      classifiedBotRows: 0,
      hiddenFake: 24,
      validLiveHidden: 24,
      hideFakePlayers: true,
    );
    expect((s2.shownHumans, s2.nonHiddenBots, s2.hiddenFake), (8, 0, 24));

    // 3. Toggle Hide fake players OFF -> raw 32 humans, 0 bots, 0 hidden.
    final s3 = playersHeaderSummary(
      rec: a2sRec,
      rowHumans: 32,
      rowBots: 0,
      listedHumans: 32,
      classifiedBotRows: 0,
      hiddenFake: 0,
      validLiveHidden: 24,
      hideFakePlayers: false,
    );
    expect((s3.shownHumans, s3.nonHiddenBots, s3.hiddenFake), (32, 0, 0));

    // 4. Declared bots preserved with classified bot rows and live-hidden ghosts.
    const mixedRec = ServerRecord(
      name: 'Mixed',
      game: 'Counter-Strike 1.6',
      players: 18,
      max: 32,
      map: 'de_dust2',
      pingMs: 20,
      host: '198.51.100.32',
      port: 27015,
      bots: 4,
      extraBots: 0,
      botsByServer: true,
      appId: 10,
    );
    final s4 = playersHeaderSummary(
      rec: mixedRec,
      rowHumans: 8,
      rowBots: 10,
      listedHumans: 8,
      classifiedBotRows: 4,
      hiddenFake: 6,
      validLiveHidden: 6,
      hideFakePlayers: true,
    );
    expect((s4.shownHumans, s4.nonHiddenBots, s4.hiddenFake), (8, 4, 6));
  });

  testWidgets('Q3 live fake-bot overlay syncs Players, Details, and ServerList, honors Hide fake players toggle, and guards multi-controller', (tester) async {
    final cod4 = catalog.byKey('callofduty4')!.name;
    final srv = ServerRecord(
      name: 'Randomized Q3 Server',
      game: cod4,
      players: 6,
      max: 46,
      map: 'mp_crash',
      pingMs: 32,
      host: '198.51.100.201',
      port: 28960,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{cod4: <ServerRecord>[srv]},
    );
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cod4);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult q3Res(List<int> scores) => LiveResult()
      ..info = srv.copyWith(players: scores.length)
      ..playersReceived = true
      ..players = <PlayerInfo>[
        for (var i = 0; i < scores.length; i++) PlayerInfo('Ghost_$i', scores[i], '40'),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;

    // Tick 0..2: prove all 6 Q3 fake players hidden.
    tracker.emitAnswer(q3Res([15, 14, 16, 12, 13, 17]), true);
    monoMs += 2500;
    tracker.emitAnswer(q3Res([11, 18, 12, 16, 9, 10]), true);
    monoMs += 2500;
    tracker.emitAnswer(q3Res([17, 11, 18, 10, 15, 16]), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // All three surfaces match: middle Players, left Details, and upper ServerList row (0 / 46, NOT 0 (6) / 46).
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('Server is actually empty - 6 fake players hidden')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Nobody is playing.')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('0 / 46')), findsOneWidget);
    expect((row.humans, row.bots, row.total, row.row.players, row.row.botsByServer), (0, 0, 0, '0 / 46', false));
    // Non-destructive: raw ServerRecord.bots and extraBots remain untouched (0).
    expect((row.rec.bots, row.rec.extraBots), (0, 0));

    // Multi-controller safety: a newly opened unproven ServerInfoWindow AND a partially converged
    // second controller must NOT downgrade the existing 6-fake overlay!
    final infoCtl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(infoCtl.dispose);
    infoCtl.pin(row);
    final infoTracker = net.trackers.last;
    monoMs += 2000;
    infoTracker.emitAnswer(q3Res([12, 15, 14, 16, 11, 13]), true);
    await tester.pump();
    expect((row.humans, row.bots, row.total, row.row.players), (0, 0, 0, '0 / 46'));

    // Toggling Hide fake players OFF immediately reveals all 6 raw rows marked muted with " (fake)"
    // and shows calm "Fake players detected" header while restoring 6 / 46 across Details & List.
    m.setHideFakePlayers(false);
    await tester.pump();
    expect(m.settings.getBool(ServersModel.hideFakePlayersKey, true), isFalse);
    expect((row.humans, row.bots, row.total, row.row.players), (6, 0, 6, '6 / 46'));
    expect(find.descendant(of: band, matching: find.text('6 / 46')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Ghost_0 (fake)')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('6, Fake players detected')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Fake players hidden')), findsNothing);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    // Filter Reset must NOT reset srv.hideFakePlayers.
    m.setFilters(hasPlayers: true);
    m.resetFilters();
    expect(m.hideFakePlayers, isFalse);

    // Background learning continues while OFF, and toggling back ON hides the fakes immediately in the header summary.
    monoMs += 2500;
    tracker.emitAnswer(q3Res([8, 12, 9, 13, 18, 9]), true);
    await tester.pump();
    m.setHideFakePlayers(true);
    await tester.pump();
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect((row.humans, row.bots, row.total, row.row.players), (0, 0, 0, '0 / 46'));
    expect(find.descendant(of: band, matching: find.text('Server is actually empty - 6 fake players hidden')), findsOneWidget);

    // Max-slot change on the same map clears the stale live overlay immediately.
    monoMs += 2000;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(players: 6, max: 32)
        ..playersReceived = true
        ..players = const <PlayerInfo>[
          PlayerInfo('Clean_0', 10, '25'),
          PlayerInfo('Clean_1', 8, '30'),
        ],
      true,
    );
    await tester.pump();
    expect((row.humans, row.bots, row.row.players), (6, 0, '6 / 32'));

    // Re-establish overlay, deselect under Has users playing filter, and verify 60s TTL expiry clears overlay & re-evaluates filter.
    row.setLiveHiddenFakes(6, mono: Duration(milliseconds: monoMs), map: 'mp_crash', maxSlots: 32);
    m.trackLiveOverlayRow(row);
    m.setFilters(hasPlayers: true);
    m.select(null);
    await tester.pump();
    expect(m.view, isEmpty);
    monoMs += 61000;
    await tester.pump(const Duration(seconds: 61));
    expect((row.humans, row.bots, row.row.players), (6, 0, '6 / 32'));
    expect(m.view.length, 1);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Checking players... clears immediately on pause, offline, and 12s staleness', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Warmup Check Server',
      game: cs,
      players: 4,
      max: 32,
      map: 'de_dust2',
      pingMs: 0,
      host: '198.51.100.205',
      port: 27015,
      proto: 48,
      appId: 10,
      bots: 16,
      extraBots: 16,
      botsByServer: true,
      playersExcludeBots: true,
    );
    var monoMs = 1000;
    var isPaused = false;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ctl = DetailsController(m, paused: (_) => isPaused);
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final tracker = net.trackers.last;

    final warmupRoster = <PlayerInfo>[
      for (var i = 0; i < 20; i++) PlayerInfo('P$i', i, '${5 + i}:${'${(i * 13) % 60}'.padLeft(2, '0')}'),
    ];
    LiveResult tickRes() => LiveResult()
      ..info = srv.copyWith(players: 20, pingMs: 25, bots: 0, extraBots: 0, botsByServer: false, playersExcludeBots: false)
      ..protocol = 48
      ..playersReceived = true
      ..players = warmupRoster;

    tracker.emitAnswer(tickRes(), true);
    expect(ctl.filteredPlayers.checking, isTrue);

    // 1. Pausing tracking clears Checking players... immediately.
    isPaused = true;
    ctl.follow(true);
    expect(ctl.filteredPlayers.checking, isFalse);

    // 2. Resuming and receiving a fresh tick restores Checking players..., then 12s staleness expires it.
    isPaused = false;
    ctl.follow(true);
    monoMs += 2000;
    net.trackers.last.emitAnswer(tickRes(), true);
    expect(ctl.filteredPlayers.checking, isTrue);
    monoMs += 13000;
    await tester.pump(const Duration(seconds: 13));
    expect(ctl.filteredPlayers.checking, isFalse);

    // 3. Confirmed offline (2 silent ticks) clears Checking players... immediately.
    monoMs += 1000;
    net.trackers.last.emitAnswer(tickRes(), true);
    expect(ctl.filteredPlayers.checking, isTrue);
    monoMs += 1000;
    net.trackers.last.emitAnswer(LiveResult(), false);
    monoMs += 1000;
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(ctl.answered, isFalse);
    expect(ctl.filteredPlayers.checking, isFalse);
  });

  testWidgets('InfoBody2003 includes hiddenFake and checking in PxCanvas sig for live repaints', (tester) async {
    final state = ValueNotifier<(int, bool)>((0, true));
    addTearDown(state.dispose);
    await tester.pumpWidget(
      RehlswHost(
        colors: classicSkinThemes['2003 Original']!,
        child: SizedBox(
          width: 480,
          height: 520,
          child: ValueListenableBuilder<(int, bool)>(
            valueListenable: state,
            builder: (_, v, _) => InfoBody2003(
              width: 480,
              height: 500,
              titleBar: 20,
              name: 'Test Server',
              game: 'Call of Duty 4',
              address: '198.51.100.50:28960',
              map: 'mp_crash',
              players: '0 (12) / 32',
              latency: '30 ms',
              locked: false,
              pings: const <int>[30],
              lines: const <(String, String)>[],
              playerRows: const <(String, String, String)>[],
              playersHint: 'Nobody is playing.',
              hiddenFake: v.$1,
              checking: v.$2,
              cvarsOpen: false,
              cvars: const <List<String>>[],
              cvarsHint: '',
              autoRetry: false,
              onAutoRetry: null,
              onCvars: () {},
              onJoin: null,
              onRefresh: null,
              onClose: () {},
              nameRuns: (s, {bool keepWhite = false}) => <(String, String?)>[(s, null)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final sig1 = tester.widget<PxCanvas>(find.byType(PxCanvas).first).sig;
    state.value = (12, false);
    await tester.pump();
    final sig2 = tester.widget<PxCanvas>(find.byType(PxCanvas).first).sig;
    expect(sig2, isNot(equals(sig1)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('M4: expiring an older live overlay vote preserves newer unexpired votes from sibling controllers', (tester) async {
    var monoMs = 10000;
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'Dual View CS',
      game: cs,
      players: 20,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.141',
      port: 27015,
      proto: 48,
    );
    final m = model(net: _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]}), mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    final srcA = Object();
    final srcB = Object();

    // Source A votes 8 hidden at t=10s; Source B votes 5 hidden at t=60s.
    row.setLiveHiddenFakes(8, mono: Duration(milliseconds: monoMs), source: srcA, map: 'de_dust2', maxSlots: 32);
    m.trackLiveOverlayRow(row);
    expect(row.liveHiddenFakes, 8);

    monoMs += 50000;
    await tester.pump(const Duration(seconds: 50));
    row.setLiveHiddenFakes(5, mono: Duration(milliseconds: monoMs), source: srcB, map: 'de_dust2', maxSlots: 32);
    m.trackLiveOverlayRow(row);
    expect(row.liveHiddenFakes, 8);

    // At t=70s (60s after Source A), Source A expires, dropping count from 8 -> 5 (preserving Source B!).
    monoMs += 10100;
    await tester.pump(const Duration(milliseconds: 10100));
    expect(row.liveHiddenFakes, 5);

    // At t=120s (60s after Source B), Source B expires, dropping count to 0.
    monoMs += 50100;
    await tester.pump(const Duration(milliseconds: 50100));
    expect(row.liveHiddenFakes, 0);

    // Anonymous setLiveRosterHidden(0) clears anonymous vote stored under `this`.
    row.setLiveHiddenFakes(8, mono: Duration(milliseconds: monoMs));
    expect(row.liveHiddenFakes, 8);
    row.setLiveHiddenFakes(0, mono: Duration(milliseconds: monoMs + 1000));
    expect(row.liveHiddenFakes, 0);
  });

  testWidgets('L4 & L5: refresh catch notifies model + clears overlay, and _tookPartial blocks stale player carry on map change or 0 players', (tester) async {
    var monoMs = 10000;
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'Partial & Err CS',
      game: cs,
      players: 6,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.142',
      port: 27015,
      proto: 48,
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]},
    );
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ctl = DetailsController(m);
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final tracker = net.trackers.last;

    final fullTick = LiveResult()
      ..info = srv
      ..playersReceived = true
      ..players = const <PlayerInfo>[PlayerInfo('RealOne', 5, '05:00')];
    tracker.emitAnswer(fullTick, true);
    expect(ctl.live!.players.map((p) => p.name), <String>['RealOne']);

    // Same-map populated partial carries previous players while within carry window.
    tracker.emitPartial(LiveResult()..info = srv.copyWith(pingMs: 22));
    expect(ctl.live!.players.map((p) => p.name), <String>['RealOne']);

    // Partial past maxPlayerCarryMs (15s) without fresh players must NOT carry stale players.
    monoMs += 16000;
    tracker.emitPartial(LiveResult()..info = srv.copyWith(pingMs: 23));
    expect(ctl.live!.players, isEmpty);

    // Restore fresh players, then map-change partial must NOT carry stale players from the old map.
    tracker.emitAnswer(fullTick, true);
    expect(ctl.live!.players.map((p) => p.name), <String>['RealOne']);
    tracker.emitPartial(LiveResult()..info = srv.copyWith(map: 'de_inferno', players: 6));
    expect(ctl.live!.players, isEmpty);

    // Restore players on de_inferno, then 0-player partial must NOT carry stale players.
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(map: 'de_inferno', players: 6)
        ..playersReceived = true
        ..players = const <PlayerInfo>[PlayerInfo('RealTwo', 3, '01:00')],
      true,
    );
    expect(ctl.live!.players.map((p) => p.name), <String>['RealTwo']);
    tracker.emitPartial(LiveResult()..info = srv.copyWith(map: 'de_inferno', players: 0));
    expect(ctl.live!.players, isEmpty);

    // L4: refresh() catch path clears live overlay and notifies ServersModel via rowTouched().
    final errNet = _ThrowingLiveFakeNet(
      internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]},
    );
    final m2 = model(net: errNet, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m2.dispose);
    m2.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row2 = m2.internetList!.rows.single;
    m2.select(row2);
    final errCtl = DetailsController(m2);
    addTearDown(errCtl.dispose);
    errCtl.pin(row2);
    row2.setLiveHiddenFakes(4, mono: Duration(milliseconds: monoMs), source: errCtl, map: 'de_dust2', maxSlots: 32);
    m2.trackLiveOverlayRow(row2);
    expect(row2.liveHiddenFakes, 4);
    final ticksBefore = m2.rowsTick.value;
    await errCtl.refresh();
    expect(row2.online, isFalse);
    expect(row2.liveHiddenFakes, 0);
    expect(m2.rowsTick.value, greaterThan(ticksBefore));
  });

  testWidgets('Fake-player (fake) hold + smooth collapse runs regardless of Window animations, skips on reduced motion, and cancels cleanly', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Fade Test Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.220',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final cleanSrv = srv.copyWith(name: 'Clean Other', host: '198.51.100.221', players: 1);
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv, cleanSrv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    addTearDown(() => UiSettings.reduceMotion = false);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows[0];
    final otherRow = m.internetList!.rows[1];
    m.select(row);

    LiveResult wave(String prefix, int baseSec) => LiveResult()
      ..info = srv.copyWith(players: 10)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('RealAlpha', 14, '12:00'),
        const PlayerInfo('RealBeta', 9, '10:00'),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', 20 + i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}'),
      ];

    // 1. Default ui.smooth = false STILL runs the 600ms hold + 450ms fade/collapse animation (decoupled from Window animations).
    final ui = UiSettings(m.settings)..setInfo(true);
    expect(ui.smoothWindows, isFalse);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);
    final playersTableFinder = find.byKey(const ValueKey<String>('table:players'));

    tracker.emitAnswer(wave('GhostA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('GhostB', 900), true);
    await tester.pump();
    // Bounded pre-proof hold keeps initial GhostA rows calm instead of thrashing to GhostB during Checking players...
    expect(find.descendant(of: band, matching: find.text('GhostA_0')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);

    // Tick 3 proves the 8 fake players. Toggle OFF to show them muted with "(fake)", then toggle ON to verify hold + collapse.
    monoMs += 2000;
    tracker.emitAnswer(wave('GhostA', 1400), true);
    await tester.pump();
    m.setHideFakePlayers(false);
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('10, Fake players detected')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('RealAlpha')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('RealAlpha (fake)')), findsNothing);
    // Clean copy: raw row text keeps clean name without " (fake)" suffix.
    final playersTable = tester.state<BandTableState>(playersTableFinder);
    expect(playersTable.widget.rows.any((r) => r.first.$1 == 'GhostA_0'), isTrue);
    expect(playersTable.widget.rows.any((r) => r.first.$1.contains('(fake)')), isFalse);

    // Toggle Hide fake players back ON with smooth=false AND UiSettings.reduceMotion=true (Windows SPI=0):
    // exiting fake rows STILL hold 260ms at full opacity/height, then collapse smoothly over 460ms!
    UiSettings.reduceMotion = true;
    m.setHideFakePlayers(true);
    await tester.pump();
    expect(find.descendant(of: band, matching: find.byType(InlineSpinner)), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Fake players detected, filtering...')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsOneWidget);
    final realTopHoldStart = tester.getTopLeft(find.descendant(of: playersTableFinder, matching: find.text('RealAlpha'))).dy;

    // During hold (200ms < 260ms): full opacity (no Opacity fade wrapper) and real player has not jumped yet.
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.descendant(of: playersTableFinder, matching: find.byType(Opacity)), findsNothing);
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsOneWidget);
    final realTopHoldEnd = tester.getTopLeft(find.descendant(of: playersTableFinder, matching: find.text('RealAlpha'))).dy;
    expect(realTopHoldEnd, equals(realTopHoldStart));

    // Mid-collapse (490ms): partial opacity (< 1.0) AND real player below has glided upward smoothly (no blank gap!).
    await tester.pump(const Duration(milliseconds: 290));
    final fadingOpacities = tester
        .widgetList<Opacity>(find.descendant(of: playersTableFinder, matching: find.byType(Opacity)))
        .map((w) => w.opacity)
        .toList();
    expect(fadingOpacities, isNotEmpty);
    expect(fadingOpacities.every((o) => o > 0.0 && o < 1.0), isTrue);
    final realTopMidCollapse = tester.getTopLeft(find.descendant(of: playersTableFinder, matching: find.text('RealAlpha'))).dy;
    expect(realTopMidCollapse, lessThan(realTopHoldStart));

    // After 720ms total: exiting fake rows are gone and real player settled smoothly even further up.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('RealAlpha')), findsOneWidget);
    final realTopSettled = tester.getTopLeft(find.descendant(of: playersTableFinder, matching: find.text('RealAlpha'))).dy;
    expect(realTopSettled, lessThan(realTopMidCollapse));

    // 2. Cancellation on server switch mid-fade leaves zero dangling rows/timers.
    m.setHideFakePlayers(false);
    await tester.pump();
    m.setHideFakePlayers(true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsOneWidget);
    m.select(otherRow);
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('GhostA_0 (fake)')), findsNothing);

    // 3. With explicit Flutter accessibility reduceMotion=true, hiding is instantaneous with 0 fade widgets.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(reduceMotion: true),
        child: RehlswHost(
          child: SizedBox(
            width: 1120,
            height: 280,
            child: DetailsBand(
              controller: DetailsController(m)..follow(true),
              ui: ui,
              height: 280,
              onResize: (_) {},
              onCollapse: () {},
            ),
          ),
        ),
      ),
    );
    m.select(row);
    final reducedBand = find.byType(DetailsBand);
    final reducedCtl = tester.widget<DetailsBand>(reducedBand).controller..follow(true);
    addTearDown(reducedCtl.dispose);
    await tester.pump();
    final t2 = net.trackers.last;
    monoMs += 2000;
    t2.emitAnswer(wave('GhostA', 400), true);
    monoMs += 2000;
    t2.emitAnswer(wave('GhostB', 900), true);
    monoMs += 2000;
    t2.emitAnswer(wave('GhostA', 1400), true);
    await tester.pump();
    m.setHideFakePlayers(false);
    await tester.pump();
    expect(find.descendant(of: reducedBand, matching: find.text('GhostA_0 (fake)')), findsOneWidget);
    m.setHideFakePlayers(true);
    await tester.pump();
    expect(find.descendant(of: reducedBand, matching: find.text('GhostA_0 (fake)')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Real bots stay strictly separated from hidden fake players across ListRow, CapacityBar, and Preview', (tester) async {
    const cs = 'Counter-Strike 1.6';
    // 32-slot server: 12 real humans, 0 real bots, 19 hidden fake players -> 12 / 32 (0 bots).
    const noRealBots = ServerRecord(
      name: 'Fake Only Server',
      game: cs,
      players: 31,
      max: 32,
      bots: 0,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.222',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final r1 = ListRow(noRealBots, query: const Endpoint('198.51.100.222', 27015))
      ..setLiveHiddenFakes(19, mono: const Duration(seconds: 10), map: 'de_dust2', maxSlots: 32);
    expect((r1.humans, r1.bots, r1.total, r1.row.players, r1.row.bots), (12, 0, 12, '12 / 32', 0));

    // 32-slot server: 12 real humans, 3 real bots, 19 hidden fake players -> 12 (15) / 32 (3 bots).
    const withRealBots = ServerRecord(
      name: 'Mixed Bots Server',
      game: cs,
      players: 34,
      max: 32,
      bots: 3,
      botsByServer: true,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.223',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final r2 = ListRow(withRealBots, query: const Endpoint('198.51.100.223', 27015))
      ..setLiveHiddenFakes(19, mono: const Duration(seconds: 10), map: 'de_dust2', maxSlots: 32);
    expect((r2.humans, r2.bots, r2.total, r2.row.players, r2.row.bots), (12, 3, 15, '12 (15) / 32', 3));

    // With Hide fake players OFF, r1 shows 31 / 32 and r2 shows 31 (34) / 32.
    ListRow.setHideFakePlayersGlobal(false);
    addTearDown(() => ListRow.setHideFakePlayersGlobal(true));
    expect((r1.humans, r1.bots, r1.total, r1.row.players), (31, 0, 31, '31 / 32'));
    expect((r2.humans, r2.bots, r2.total, r2.row.players), (31, 3, 34, '31 (34) / 32'));
  });

  testWidgets('Calm map-change bridge holds filtered display during re-check, re-locks on new map, and clears on timeout/switch/toggle-off', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Map Bridge Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.225',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult wave(String map, String prefix, int baseSec, {int maxSlots = 32}) => LiveResult()
      ..info = srv.copyWith(map: map, players: 10, max: maxSlots)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('RealHuman1', 12, '10:00'),
        const PlayerInfo('RealHuman2', 8, '8:00'),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}'),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);

    // Prove 8 fake players on de_dust2 (2 real humans visible, 2 / 32 in list).
    tracker.emitAnswer(wave('de_dust2', 'OldA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_dust2', 'OldB', 900), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_dust2', 'OldA', 1400), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect((row.humans, row.bots, row.row.players), (2, 0, '2 / 32'));
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);

    // Map changes to de_inferno (partial + 2 confirmed ticks): bridge holds calm 2-human display & 2 / 32 with Checking players... (NO jump to 10!).
    monoMs += 2000;
    tracker.emitPartial(LiveResult()..info = srv.copyWith(map: 'de_inferno', players: 10));
    await tester.pump();
    expect((row.humans, row.bots, row.row.players), (2, 0, '2 / 32'));
    expect(find.descendant(of: band, matching: find.byType(InlineSpinner)), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('fake players hidden')), findsNothing);

    monoMs += 2000;
    tracker.emitAnswer(wave('de_inferno', 'NewA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_inferno', 'NewB', 900), true);
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('NewB_0')), findsNothing);
    expect((row.humans, row.row.players), (2, '2 / 32'));
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);

    // New map re-proves within 9s (swap #1 NewB->NewA, swap #2 NewA->NewB) -> bridge exits cleanly and locks!
    monoMs += 1500;
    tracker.emitAnswer(wave('de_inferno', 'NewA', 1400), true);
    monoMs += 1500;
    tracker.emitAnswer(wave('de_inferno', 'NewB', 1900), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('NewB_0')), findsNothing);

    // Second map change without a preceding partial reply and with fewer raw players (6 instead of 10):
    // bridge starts immediately on tick 1 and keeps 2 / 32 (matching the 2 held humans, not 0 / 32 or 6 / 32),
    // then expires cleanly after 9s revealing the true clean new-map state.
    monoMs += 2000;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(map: 'de_nuke', players: 6, max: 32)
        ..protocol = 48
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 0; i < 6; i++) PlayerInfo('CleanP_$i', i, '0:20'),
        ],
      true,
    );
    await tester.pump();
    expect((row.humans, row.row.players), (2, '2 / 32'));
    expect(find.descendant(of: band, matching: find.text('CleanP_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);

    monoMs += 2000;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(map: 'de_nuke', players: 6, max: 32)
        ..protocol = 48
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 0; i < 6; i++) PlayerInfo('CleanP_$i', i, '0:22'),
        ],
      true,
    );
    await tester.pump();
    expect((row.humans, row.row.players), (2, '2 / 32'));
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);

    // Expire the 9s bridge timer without further ticks -> true clean new-map state is revealed.
    monoMs += 9500;
    await tester.pump(const Duration(milliseconds: 9500));
    expect((row.humans, row.row.players), (6, '6 / 32'));
    expect(find.descendant(of: band, matching: find.text('CleanP_0')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    // Re-prove and verify Hide fake players toggle OFF clears bridge immediately.
    monoMs += 2000;
    tracker.emitAnswer(wave('de_nuke', 'FakeX', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_nuke', 'FakeY', 900), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_nuke', 'FakeX', 1400), true);
    await tester.pump();
    monoMs += 2000;
    tracker.emitAnswer(wave('de_train', 'TrainA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_train', 'TrainB', 900), true);
    await tester.pump();
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);

    m.setHideFakePlayers(false);
    await tester.pump();
    expect((row.humans, row.row.players), (10, '10 / 32'));
    expect(find.descendant(of: band, matching: find.text('TrainB_0')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Excluded flat-uptime games never trigger synthetic player auto-ban in DetailsController', (tester) async {
    final rust = catalog.byKey('rust')!;
    final srv = ServerRecord(
      name: 'Rust Vanilla EU',
      game: rust.name,
      gameKey: rust.key,
      players: 20,
      max: 100,
      map: 'Procedural Map',
      pingMs: 32,
      host: '198.51.100.230',
      port: 28015,
      proto: 17,
      appId: 252490,
    );
    final bans = BanList(null, now: () => DateTime.utc(2026, 12, 28));
    final net = _TrackedFakeNet(testBans: bans, internet: <String, List<ServerRecord>>{rust.name: <ServerRecord>[srv]});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(rust.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final tracker = net.trackers.last;

    LiveResult flatUptimeTick(int sec) => LiveResult()
      ..info = srv
      ..protocol = 17
      ..playersReceived = true
      ..players = <PlayerInfo>[
        for (var i = 0; i < 20; i++) PlayerInfo('Survivor_$i', 0, '${sec ~/ 3600}:${'${(sec % 3600) ~/ 60}'.padLeft(2, '0')}:${'${sec % 60}'.padLeft(2, '0')}'),
      ];

    tracker.emitAnswer(flatUptimeTick(14400), true);
    tracker.emitAnswer(flatUptimeTick(14402), true);
    tracker.emitAnswer(flatUptimeTick(14404), true);

    expect(row.fake, isNull);
    expect(row.liveFakeReason, isNull);
    expect(bans.why(srv.host, srv.port, game: rust.key), isNull);
  });

  testWidgets('Q3 rapid-map server stays out of map-change bridge loops across rotating maps', (tester) async {
    final cod2 = catalog.byKey('callofduty2')!;
    final srv = ServerRecord(
      name: 'CoD2 Rapid Reroller',
      game: cod2.name,
      gameKey: cod2.key,
      players: 6,
      max: 24,
      map: 'mp_map1',
      pingMs: 30,
      host: '198.51.100.231',
      port: 28960,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cod2.name: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cod2.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult rapidTick(String map, int maxSlots, List<int> scores) => LiveResult()
      ..info = srv.copyWith(map: map, max: maxSlots, players: scores.length)
      ..playersReceived = true
      ..players = <PlayerInfo>[
        for (var i = 0; i < scores.length; i++) PlayerInfo('Rapid_$i', scores[i], '45'),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);

    tracker.emitAnswer(rapidTick('mp_map1', 24, const <int>[120, 95, 84, 73, 62, 51]), true);
    monoMs += 3000;
    tracker.emitAnswer(rapidTick('mp_map2', 28, const <int>[40, 28, 35, 19, 44, 31]), true);
    monoMs += 3000;
    tracker.emitAnswer(rapidTick('mp_map3', 32, const <int>[90, 12, 18, 80, 21, 11]), true);
    await tester.pump();
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(
      find.descendant(of: band, matching: find.text('Server is actually empty - 6 fake players hidden, rotating fake maps')),
      findsOneWidget,
    );
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    // Next rotating map partial + complete tick must NOT enter a 9s bridge loop.
    monoMs += 2000;
    tracker.emitPartial(LiveResult()..info = srv.copyWith(map: 'mp_map4', max: 32, players: 6));
    await tester.pump();
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    monoMs += 1000;
    tracker.emitAnswer(rapidTick('mp_map4', 32, const <int>[55, 14, 22, 61, 19, 10]), true);
    await tester.pump();
    expect(
      find.descendant(of: band, matching: find.text('Server is actually empty - 6 fake players hidden, rotating fake maps')),
      findsOneWidget,
    );
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Closing ServerInfoWindow during an active map-change bridge disposes without locked-tree setState', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Bridge Dispose Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.232',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult wave(String map, String prefix, int baseSec) => LiveResult()
      ..info = srv.copyWith(map: map, players: 10, max: 32)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('RealHuman1', 12, '10:00'),
        const PlayerInfo('RealHuman2', 8, '8:00'),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}'),
      ];

    final ui = UiSettings(m.settings)..setInfo(false);
    var showInfo = true;
    late StateSetter rebuildHost;
    await tester.pumpWidget(
      RehlswHost(
        child: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            return Stack(
              children: <Widget>[
                ValueListenableBuilder<int>(
                  valueListenable: m.rowsTick,
                  builder: (context, tick, _) => Text('tick:$tick'),
                ),
                if (showInfo)
                  SizedBox(
                    width: 520,
                    height: 520,
                    child: ServerInfoWindow(model: m, ui: ui, row: row, onClose: () {}),
                  ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();
    final infoTracker = net.trackers.last;

    // Prove 8 fake players on de_dust2, then trigger an active bridge via a map-change partial.
    infoTracker.emitAnswer(wave('de_dust2', 'OldA', 400), true);
    monoMs += 2000;
    infoTracker.emitAnswer(wave('de_dust2', 'OldB', 900), true);
    monoMs += 2000;
    infoTracker.emitAnswer(wave('de_dust2', 'OldA', 1400), true);
    await tester.pump();
    expect(row.liveHiddenFakes, 8);

    monoMs += 2000;
    infoTracker.emitPartial(LiveResult()..info = srv.copyWith(map: 'de_inferno', players: 10));
    await tester.pump();
    expect(row.liveHiddenFakes, 8);

    // Tear down ServerInfoWindow while ServerListHost is mounted and listening to rowsTick.
    final prevTouch = m.touchGen;
    rebuildHost(() => showInfo = false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(row.liveHiddenFakes, 0);
    expect(m.touchGen, greaterThan(prevTouch));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Complete map-change tick with overlapping ghost name starts bridge without polluting calm snapshot', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Overlap Map Bridge',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.233',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult wave(String map, String prefix, int baseSec) => LiveResult()
      ..info = srv.copyWith(map: map, players: 10, max: 32)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('RealHuman1', 12, '10:00'),
        const PlayerInfo('RealHuman2', 8, '8:00'),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}'),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);

    // Prove 8 fake players on de_dust2.
    tracker.emitAnswer(wave('de_dust2', 'OldA', 400), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_dust2', 'OldB', 900), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_dust2', 'OldA', 1400), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: band, matching: find.text('8 fake players hidden (spoofed by server)')), findsOneWidget);

    // Complete map-change tick (no partial) with 1 overlapping old ghost name (`OldA_0`) and 7 brand-new fake names:
    // must bridge Map A's calm view immediately instead of overwriting calm snapshot with the 7 unhidden fakes!
    monoMs += 2000;
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(map: 'de_inferno', players: 10, max: 32)
        ..protocol = 48
        ..playersReceived = true
        ..players = <PlayerInfo>[
          const PlayerInfo('RealHuman1', 12, '10:02'),
          const PlayerInfo('RealHuman2', 8, '8:02'),
          const PlayerInfo('OldA_0', 0, '7:00'),
          for (var i = 0; i < 7; i++) PlayerInfo('NewFake_$i', i, '0:30'),
        ],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('NewFake_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);
    expect((row.humans, row.row.players), (2, '2 / 32'));

    // Bridge expiry without a second tick reconciles list occupancy with the 1 hidden overlapping ghost (9 / 32, not 10 / 32).
    monoMs += 9500;
    await tester.pump(const Duration(milliseconds: 9500));
    expect((row.humans, row.row.players), (9, '9 / 32'));
    expect(find.descendant(of: band, matching: find.text('OldA_0')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('NewFake_0')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('MobileDetailsSheet keeps ms ping suffix on fake human players while omitting it on bots', (tester) async {
    final cod4 = catalog.byKey('callofduty4')!;
    final srv = ServerRecord(
      name: 'CoD4 Mobile Ping',
      game: cod4.name,
      gameKey: cod4.key,
      players: 6,
      max: 24,
      map: 'mp_crash',
      pingMs: 30,
      host: '198.51.100.234',
      port: 28960,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cod4.name: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cod4.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final tracker = net.trackers.last;

    await tester.pumpWidget(
      RehlswHost(
        child: MobileDetailsSheet(
          row: row,
          model: m,
          controller: ctl,
          onClose: () {},
          onConnect: (_) {},
          onCopyAddress: (_) {},
          onCopyLink: (_) {},
          onAddedToList: (_, _) {},
        ),
      ),
    );
    await tester.pump();

    LiveResult q3Tick(List<int> scores) => LiveResult()
      ..info = srv.copyWith(players: scores.length + 2)
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('RealAce', 45, '30'),
        const PlayerInfo('BotHelper', 2, '0', kind: PlayerKind.bot),
        for (var i = 0; i < scores.length; i++) PlayerInfo('FakeQ3_$i', scores[i], '42'),
      ];

    tracker.emitAnswer(q3Tick(const <int>[18, 17, 16, 15, 14]), true);
    monoMs += 2000;
    tracker.emitAnswer(q3Tick(const <int>[5, 4, 3, 2, 1]), true);
    monoMs += 2000;
    tracker.emitAnswer(q3Tick(const <int>[18, 17, 16, 15, 14]), true);
    monoMs += 2000;
    tracker.emitAnswer(q3Tick(const <int>[4, 3, 2, 1, 1]), true);
    await tester.pump();

    m.setHideFakePlayers(false);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('mobile-details:tab-players')));
    await tester.pump();

    expect(find.text('FakeQ3_0 (fake)'), findsOneWidget);
    expect(find.textContaining('42 ms'), findsWidgets);
    expect(find.textContaining('bot ms'), findsNothing);
    expect(find.textContaining('bot'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand never shows green Live badge when tracking is paused and updates on trackingPolicyTick', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Honest Live Badge',
      game: cs,
      players: 4,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.240',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var isPaused = false;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ctl = DetailsController(m, tick: const Duration(hours: 1), paused: (_) => isPaused);
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final ui = UiSettings(m.settings)..setInfo(true);
    await tester.pumpWidget(
      RehlswHost(
        child: DetailsBand(
          controller: ctl,
          ui: ui,
          height: 260,
          onResize: (_) {},
          onCollapse: () {},
        ),
      ),
    );
    await tester.pump();
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..playersReceived = true
        ..players = const <PlayerInfo>[PlayerInfo('Alice', 5, '5:00')],
      true,
    );
    await tester.pump();
    const c = RehlswColors.dark;
    expect(tester.widget<StatusDot>(find.byKey(const ValueKey<String>('details:live'))).color, c.pingGood);
    expect(find.text('Live'), findsOneWidget);

    // Pause tracking (e.g. game running / quiet lease) -> dot turns neutral and label says Paused, never green Live.
    isPaused = true;
    m.notifyTrackingPolicyChanged();
    await tester.pump();
    expect(tester.widget<StatusDot>(find.byKey(const ValueKey<String>('details:live'))).color, c.offline);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Live'), findsNothing);

    // Resume tracking -> immediately restarts tracker and returns to green Live.
    isPaused = false;
    m.notifyTrackingPolicyChanged();
    await tester.pump();
    expect(tester.widget<StatusDot>(find.byKey(const ValueKey<String>('details:live'))).color, c.pingGood);
    expect(find.text('Live'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Atomic partial guard blocks 0/32 and 8/32 flashes, untagged PLAYER partials, cached raw dumps, and freezes timers while playing', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Variable Tail Server',
      game: cs,
      players: 32,
      max: 32,
      map: 'aim_qpad_2007',
      pingMs: 25,
      host: '198.51.100.241',
      port: 27021,
      proto: 48,
      appId: 10,
    );
    final srv2 = ServerRecord(
      name: 'Clean Other Server',
      game: cs,
      players: 4,
      max: 32,
      map: 'de_dust2',
      pingMs: 20,
      host: '198.51.100.242',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    var isPaused = false;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv, srv2]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.firstWhere((r) => r.rec.port == 27021);
    final row2 = m.internetList!.rows.firstWhere((r) => r.rec.port == 27015);
    m.select(row);

    LiveResult fakeWave(String prefix, int fakeCount, double realDur, double fakeBase, {int tickSeq = 0}) => LiveResult()
      ..info = srv.copyWith(players: 6 + fakeCount)
      ..protocol = 48
      ..playersReceived = true
      ..liveTrackerGen = tickSeq > 0 ? 1 : 0
      ..liveTickSeq = tickSeq
      ..players = <PlayerInfo>[
        for (var i = 0; i < 6; i++) PlayerInfo('Real_$i', 10 - i, '5:00', durationSec: realDur + i * 10),
        for (var i = 0; i < fakeCount; i++) PlayerInfo('${prefix}_$i', i, '10:00', durationSec: fakeBase + i * 17),
      ];

    final ctl = DetailsController(m, tick: const Duration(hours: 1), paused: (_) => isPaused);
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final tracker = net.trackers.last;

    // Converge on variable-tail split-clock server: 6 real humans + rotating fake tail (23..26 fakes).
    tracker.emitAnswer(fakeWave('GhostA', 26, 300.0, 500.0), true);
    monoMs += 2000;
    tracker.emitAnswer(fakeWave('GhostB', 20, 300.0, 900.0), true);
    monoMs += 2000;
    tracker.emitAnswer(fakeWave('GhostA', 26, 305.0, 504.0), true);
    expect((row.humans, row.row.players, ctl.filteredPlayers.visible.length), (6, '6 / 32', 6));

    // Step 1: INFO-only partial drops raw players 32 -> 18 (old bug: (18 - 26).clamp = 0/32!).
    monoMs += 1000;
    tracker.emitPartial(LiveResult()..info = srv.copyWith(players: 18, pingMs: 28));
    expect((row.humans, row.row.players, ctl.filteredPlayers.visible.length), (6, '6 / 32', 6));

    // Step 2: INFO-only partial spikes raw players 29 -> 31 then tracker stops on game launch (old bug: stuck 8/32!).
    tracker.emitPartial(LiveResult()..info = srv.copyWith(players: 31, pingMs: 26));
    expect((row.humans, row.total, row.row.players), (6, 6, '6 / 32'));

    // Step 3: Untagged PLAYER-before-RULES partial with new unclassified fake names must NOT flash or corrupt state.
    tracker.emitPartial(fakeWave('GhostC', 15, 305.0, 1200.0, tickSeq: 0));
    expect((row.humans, ctl.filteredPlayers.visible.length), (6, 6));
    expect(ctl.filteredPlayers.visible.any((p) => p.name.startsWith('GhostC_')), isFalse);

    // Step 4: Tagged A2S_INFO + A2S_PLAYER partial commits immediately, trailing A2S_RULES merges cvars without double-commit.
    monoMs += 1500;
    tracker.emitPartial(fakeWave('GhostA', 22, 305.0, 506.5, tickSeq: 42));
    expect((row.humans, ctl.filteredPlayers.visible.length), (6, 6));
    final trailing = fakeWave('GhostA', 22, 305.0, 506.5, tickSeq: 42)
      ..rules = const <(String, String)>[('mp_timelimit', '20')];
    tracker.emitAnswer(trailing, true);
    expect(ctl.live!.rule('mp_timelimit'), '20');
    expect((row.humans, ctl.filteredPlayers.visible.length), (6, 6));

    // Step 5: Gameplay pause freezes overlay TTL so a 70s match does not expire the 60s overlay mid-game.
    isPaused = true;
    m.setPlaying('Counter-Strike 1.6 on 198.51.100.241:27021');
    monoMs += 70000;
    await tester.pump(const Duration(seconds: 70));
    expect(row.humans, 6, reason: 'overlay TTL must stay frozen while playing');
    m.setPlaying('');
    expect(row.humans, 6, reason: 'unpausing shifts overlay TTL forward by pause duration');

    // Step 6: Switching away and back while paused restores cached filtered projection (6 visible, NOT 28 raw!).
    m.select(row2);
    ctl.follow(true);
    m.select(row);
    ctl.follow(true);
    expect(ctl.filteredPlayers.visible.length, 6);
    expect(ctl.filteredPlayers.visible.every((p) => p.name.startsWith('Real_')), isTrue);
  });

  test('Coherent multi-controller overlay votes and playersHeaderSummary never cross-subtract, and maxChanged ignores exemptMapClear', () {
    const srv = ServerRecord(
      name: 'Sibling Sync Server',
      game: 'Counter-Strike 1.6',
      players: 14,
      max: 32,
      map: 'aim_qpad_2007',
      pingMs: 25,
      host: '198.51.100.243',
      port: 27021,
      proto: 48,
      appId: 10,
    );
    final row = ListRow(srv, query: const Endpoint('198.51.100.243', 27021));
    final previewCtl = Object();
    final infoCtl = Object();

    // Preview observed raw=31, hidden=25, humans=6; Info window newer observed raw=14, hidden=8, humans=6.
    row.setLiveHiddenFakes(
      25,
      mono: const Duration(seconds: 10),
      source: previewCtl,
      map: 'aim_qpad_2007',
      maxSlots: 32,
      humansAtCommit: 6,
      declaredBotsAtCommit: 0,
      rawAtCommit: 31,
      variableTail: true,
    );
    row.setLiveHiddenFakes(
      8,
      mono: const Duration(seconds: 11),
      source: infoCtl,
      map: 'aim_qpad_2007',
      maxSlots: 32,
      humansAtCommit: 6,
      declaredBotsAtCommit: 0,
      rawAtCommit: 14,
      variableTail: true,
    );
    // Must pick newest coherent vote (6 humans, hidden=8), NEVER max(25,8)=25 against raw=14 -> 0!
    expect((row.humans, row.liveHiddenFakes), (6, 8));

    // playersHeaderSummary must not subtract stale validLiveHidden - effectiveHidden from listedHumans.
    final summary = playersHeaderSummary(
      rec: srv,
      rowHumans: 6,
      rowBots: 0,
      listedHumans: 6,
      classifiedBotRows: 0,
      hiddenFake: 8,
      validLiveHidden: 25,
      hideFakePlayers: true,
    );
    expect(summary.shownHumans, 6);

    // maxChanged must invalidate overlay even when exemptMapClear is true.
    row.setLiveHiddenFakes(
      8,
      mono: const Duration(seconds: 12),
      source: infoCtl,
      map: 'mp_map1',
      maxSlots: 32,
      exemptMapClear: true,
    );
    row.answer(srv.copyWith(max: 24, players: 10), mono: const Duration(seconds: 13));
    expect(row.liveHiddenFakes, 0);
  });

  testWidgets('Spoofed 1-2 tick decoy map on proven split-clock server preserves verified map without Checking players bridge flash', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Split Clock Map Shield',
      game: cs,
      players: 20,
      max: 32,
      map: 'aim_qpad_2007',
      pingMs: 22,
      host: '198.51.100.244',
      port: 27021,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult tick(String map, List<String> fakeNames, double realStep, double fakeBase, double fakeElapsed) => LiveResult()
      ..info = srv.copyWith(map: map, players: 6 + fakeNames.length)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        for (var i = 0; i < 6; i++)
          PlayerInfo('RealHuman_$i', 20 - i, '5:00', durationSec: 300.0 + realStep + i * 10),
        for (var i = 0; i < fakeNames.length; i++)
          PlayerInfo(fakeNames[i], i, '10:00', durationSec: fakeBase + fakeElapsed + i * 25),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);

    final waveA = <String>[for (var i = 0; i < 14; i++) 'FakeA_$i'];
    final waveB = <String>[for (var i = 0; i < 10; i++) 'FakeB_$i'];
    // Converge split-clock proof on aim_qpad_2007 (5s stepped real clock vs continuous fake clock).
    tracker.emitAnswer(tick('aim_qpad_2007', waveA, 0.0, 500.0, 0.0), true);
    monoMs += 1600;
    tracker.emitAnswer(tick('aim_qpad_2007', waveB, 0.0, 950.0, 1.6), true);
    monoMs += 1600;
    tracker.emitAnswer(tick('aim_qpad_2007', waveA, 0.0, 500.0, 3.2), true);
    await tester.pump();
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect((row.humans, row.displayMap), (6, 'aim_qpad_2007'));
    expect(find.descendant(of: band, matching: find.text('14 fake players hidden (spoofed by server)')), findsOneWidget);

    // 2 consecutive spoofed decoy map ticks (awp_india, awp_india) + de_dust2 + return to aim_qpad_2007:
    // verified map aim_qpad_2007 stays rock-steady, ZERO Checking players bridge, ZERO count jump!
    monoMs += 1600;
    tracker.emitAnswer(tick('awp_india', waveA, 5.0, 500.0, 4.8), true);
    await tester.pump();
    expect((row.humans, row.displayMap), (6, 'aim_qpad_2007'));
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    monoMs += 1600;
    tracker.emitAnswer(tick('awp_india', waveA, 5.0, 500.0, 6.4), true);
    await tester.pump();
    expect((row.humans, row.displayMap), (6, 'aim_qpad_2007'));
    expect(find.descendant(of: band, matching: find.textContaining('Checking players')), findsNothing);

    monoMs += 1600;
    tracker.emitAnswer(tick('de_dust2', waveA, 5.0, 500.0, 8.0), true);
    await tester.pump();
    expect((row.humans, row.displayMap), (6, 'aim_qpad_2007'));

    monoMs += 1600;
    tracker.emitAnswer(tick('aim_qpad_2007', waveA, 10.0, 500.0, 9.6), true);
    await tester.pump();
    expect((row.humans, row.displayMap), (6, 'aim_qpad_2007'));
    expect(
      find.descendant(of: band, matching: find.text('14 fake players hidden, rotating fake maps (spoofed by server)')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
  });

  test('VerificationPhase.inconclusive and stabilizePreProofOrder produce honest UI status without banned wording', () {
    const filtered = FilteredPlayers(
      <PlayerInfo>[PlayerInfo('Anchor1', 200, '30:00')],
      hidden: 6,
      detected: 6,
      filtering: true,
      phase: VerificationPhase.inconclusive,
    );
    final status = fakePlayerHeaderStatus(
      filtered: filtered,
      hideFakePlayers: true,
    );
    expect(status.kind, FakePlayerStatusKind.none);
    expect(status.label, isEmpty);
    expect(status.spinning, isFalse);

    final footer = fakePlayerFooterSummary(
      filtered: filtered,
      hideFakePlayers: true,
      hasVisiblePlayers: true,
    );
    expect(footer.label, '6 fake players hidden (spoofed by server)');
    expect(footer.tooltip.toLowerCase(), isNot(contains('roster')));
    expect(footer.tooltip, 'Fake players hidden. Remaining players could not be verified.');

    // Pre-proof ordering keeps surviving players in their prior relative positions instead of bouncing.
    final prev = <String, int>{'RealA': 0, 'RealB': 1};
    final ordered = stabilizePreProofOrder(
      const <PlayerCells>[
        PlayerCells('HighBot', '250', '5:00', '', stableKey: 'HighBot'),
        PlayerCells('RealB', '12', '8:00', '', stableKey: 'RealB'),
        PlayerCells('RealA', '10', '9:00', '', stableKey: 'RealA'),
      ],
      prev,
    );
    expect(ordered.map((c) => c.name).toList(), <String>['RealA', 'RealB', 'HighBot']);
  });

  testWidgets('Lifecycle restore unfreezes bridge, gameplay pause preserves filter proof, coherent votes isolate flags, trailing rules keep rehldsWon/mode, ping bumps revision, and empty/map-change rejects cache', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'MAGI Hardening Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.245',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    LiveResult wave(String map, String prefix, int baseSec, {int realElapsed = 0, int trackerGen = 0, int tickSeq = 0, String mode = '', RehldsWonInfo? rw}) => LiveResult()
      ..info = srv.copyWith(map: map, players: 10, max: 32, mode: mode, rehldsWon: rw)
      ..protocol = 48
      ..playersReceived = true
      ..liveTrackerGen = trackerGen
      ..liveTickSeq = tickSeq
      ..players = <PlayerInfo>[
        PlayerInfo('Real1', 12, '10:00', durationSec: 600.0 + realElapsed),
        PlayerInfo('Real2', 8, '8:00', durationSec: 480.0 + realElapsed),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 35) ~/ 60}:${'${(baseSec + i * 35) % 60}'.padLeft(2, '0')}', durationSec: (baseSec + i * 35).toDouble()),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final ctl = tester.widget<DetailsBand>(find.byType(DetailsBand)).controller;

    // 1. Prove 8 fakes + verify trailing A2S_RULES merge preserves rehldsWon & mode (M7).
    tracker.emitAnswer(wave('de_dust2', 'FA', 400, realElapsed: 0), true);
    monoMs += 2000;
    tracker.emitAnswer(wave('de_dust2', 'FB', 900, realElapsed: 2), true);
    monoMs += 2000;
    const rwInfo = RehldsWonInfo(engineVersion: '3.13', baseVersion: 'HL 1.1.0.8');
    tracker.emitPartial(wave('de_dust2', 'FA', 1300, realElapsed: 4, trackerGen: 1, tickSeq: 9));
    tracker.emitAnswer(
      LiveResult()
        ..info = srv.copyWith(map: 'de_dust2', players: 10, max: 32, mode: 'Classic', rehldsWon: rwInfo)
        ..protocol = 48
        ..playersReceived = true
        ..liveTrackerGen = 1
        ..liveTickSeq = 9
        ..rules = const <(String, String)>[('mp_timelimit', '20')]
        ..players = wave('de_dust2', 'FA', 1300, realElapsed: 4).players,
      true,
    );
    await tester.pump();
    expect(row.humans, 2);
    expect(row.rec.mode, 'Classic');
    expect(row.rec.rehldsWon?.engineVersion, '3.13');
    expect(ctl.live?.info?.mode, 'Classic');
    expect(ctl.live?.info?.rehldsWon?.engineVersion, '3.13');

    // 2. Gameplay pause (window inactive while playing) for 90s preserves FakePlayerFilter proof via _filterPauseOffsetMs (M4).
    m.setAppLifecycle(hidden: false, inactive: true);
    m.setPlaying('Counter-Strike 1.6 on 198.51.100.245:27015');
    await tester.pump();
    monoMs += 90000;
    m.setPlaying('');
    m.setAppLifecycle(hidden: false, inactive: false);
    await tester.pump();
    monoMs += 2000;
    final trackerAfterGame = net.trackers.last;
    trackerAfterGame.emitAnswer(wave('de_dust2', 'FA', 1302, realElapsed: 6), true);
    await tester.pump();
    expect(row.humans, 2, reason: 'FakePlayerFilter proof must survive a 90s gameplay pause');
    expect(ctl.filteredPlayers.hidden, 8);

    // 2b. Alt-tabbed browsing while another game runs: active controller MUST NOT rewind its filter clock or wipe its overlay on game exit!
    m.setPlaying('Counter-Strike 1.6 on 198.51.100.1:27015');
    await tester.pump();
    monoMs += 30000;
    trackerAfterGame.emitAnswer(wave('de_dust2', 'FB', 1332, realElapsed: 36), true);
    await tester.pump();
    expect(row.humans, 2);
    monoMs += 5000;
    m.setPlaying('');
    await tester.pump();
    monoMs += 2000;
    trackerAfterGame.emitAnswer(wave('de_dust2', 'FA', 1339, realElapsed: 43), true);
    await tester.pump();
    expect(row.humans, 2, reason: 'alt-tabbed server overlay and filter clock must stay valid after game exit');
    expect(ctl.filteredPlayers.hidden, 8);

    // 3. Ctrl+M minimize during active map-change bridge + restore via setAppLifecycle unfreezes bridge cleanly (M5/Neon#1).
    monoMs += 2000;
    trackerAfterGame.emitPartial(LiveResult()..info = srv.copyWith(map: 'de_inferno', players: 10));
    await tester.pump();
    expect(ctl.filteredPlayers.bridging, isTrue);
    m.setMinimizedNoTraffic(true);
    await tester.pump();
    monoMs += 70000;
    m.setAppLifecycle(hidden: false, inactive: false);
    await tester.pump();
    monoMs += 9500;
    await tester.pump(const Duration(milliseconds: 9500));
    expect(ctl.filteredPlayers.bridging, isFalse, reason: 'bridge timer must unfreeze and expire after lifecycle restore');

    // 4. Coherent multi-controller overlay vote must NOT inherit older vote's variableTail / exemptMapClear (M6),
    // and an expired older vote must NOT shield a surviving newer vote from map-change invalidation.
    final rowMulti = ListRow(srv.copyWith(host: '198.51.100.246'), query: const Endpoint('198.51.100.246', 27015));
    rowMulti.answer(srv.copyWith(host: '198.51.100.246', pingMs: 25), mono: const Duration(milliseconds: 500));
    rowMulti.setLiveHiddenFakes(
      8,
      source: 'oldCtl',
      mono: const Duration(milliseconds: 1000),
      map: 'de_dust2',
      maxSlots: 32,
      humansAtCommit: 2,
      declaredBotsAtCommit: 0,
      rawAtCommit: 10,
      variableTail: true,
      exemptMapClear: true,
    );
    rowMulti.setLiveHiddenFakes(
      5,
      source: 'newCtl',
      mono: const Duration(milliseconds: 50000),
      map: 'de_dust2',
      maxSlots: 32,
      humansAtCommit: 5,
      declaredBotsAtCommit: 0,
      rawAtCommit: 10,
      variableTail: false,
      exemptMapClear: false,
    );
    expect(rowMulti.humans, 5);
    // At mono = 62000ms, oldCtl (1000ms) is expired while newCtl (50000ms) is still unexpired;
    // map change to de_nuke must prune oldCtl AND immediately clear newCtl on the same answer()!
    rowMulti.answer(
      srv.copyWith(host: '198.51.100.246', map: 'de_nuke', players: 10, pingMs: 25),
      mono: const Duration(milliseconds: 62000),
    );
    expect(rowMulti.liveHiddenFakes, 0, reason: 'expired older vote must not bypass map-change invalidation of surviving vote');
    // And _recordPing bumps displayRevision when ping updates (Neon#4b).
    final revBeforePing = rowMulti.displayRevision;
    rowMulti.answer(
      srv.copyWith(host: '198.51.100.246', map: 'de_nuke', players: 10, pingMs: 12),
      mono: const Duration(milliseconds: 62100),
    );
    expect(rowMulti.displayRevision, greaterThan(revBeforePing));

    // 5. Cached filtered projection AND stale raw players are BOTH rejected if server became empty (players == 0) while deselected (M8).
    m.select(null);
    await tester.pump();
    row.answer(srv.copyWith(players: 0, map: 'de_dust2', pingMs: 25), mono: Duration(milliseconds: monoMs + 1000));
    m.select(row);
    await tester.pump();
    expect(ctl.filteredPlayers.hidden, 0, reason: 'stale filtered cache must be rejected when server is now empty');
    expect(ctl.filteredPlayers.visible, isEmpty, reason: 'stale raw players must not reappear for an empty server');
    expect(ctl.answered, isFalse);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Classic 2003 InfoBody2003 isolates InlineSpinner outside PxCanvas and shows bottom summary footer once settled', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Classic 2003 Filter Server',
      game: cs,
      players: 10,
      max: 32,
      map: 'fy_inferno',
      pingMs: 22,
      host: '198.51.100.247',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;

    LiveResult wave(String map, String prefix, int baseSec, {bool includeReal = true}) => LiveResult()
      ..info = srv.copyWith(map: map, players: includeReal ? 10 : 8)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        if (includeReal) const PlayerInfo('RealA', 12, '10:00', durationSec: 600.0),
        if (includeReal) const PlayerInfo('RealB', 8, '8:00', durationSec: 480.0),
        for (var i = 0; i < 8; i++)
          PlayerInfo('${prefix}_$i', i, '${(baseSec + i * 45) ~/ 60}:${'${(baseSec + i * 45) % 60}'.padLeft(2, '0')}', durationSec: (baseSec + i * 45).toDouble()),
      ];

    final ui = UiSettings(m.settings)..setSkin('2003 Original');
    await tester.pumpWidget(
      RehlswHost(
        colors: classicSkinThemes['2003 Original']!,
        child: SizedBox(
          width: 520,
          height: 520,
          child: ServerInfoWindow(model: m, ui: ui, row: row, onClose: () {}),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(InfoBody2003), findsOneWidget);
    final infoTracker = net.trackers.last;

    // Tick 1..2: renders initial players and enters Checking players... with spinner outside PxCanvas!
    infoTracker.emitAnswer(wave('fy_inferno', 'GA', 400), true);
    await tester.pump();
    monoMs += 2000;
    infoTracker.emitAnswer(wave('fy_inferno', 'GB', 900), true);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('info2003:players-spinner')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('info2003:players-spinner')),
        matching: find.byType(PxCanvas),
      ),
      findsNothing,
      reason: 'InlineSpinner must stay outside PxCanvas so 60 FPS rotation never repaints static 2003 canvas',
    );

    // Tick 3: proves 8 fake players -> during 400ms fade, spinner stays active with filtering label!
    monoMs += 2000;
    infoTracker.emitAnswer(wave('fy_inferno', 'GA', 1400), true);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('info2003:players-spinner')), findsOneWidget);

    // After 720ms fade settles: spinner unmounts cleanly and bottom summary footer appears!
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('info2003:players-spinner')), findsNothing);
    expect(find.text('8 fake players hidden (spoofed by server)'), findsOneWidget);

    // Spoofed 1-tick decoy map bounce (fy_inferno -> de_dust2 -> fy_inferno) upgrades footer with fake maps detected!
    monoMs += 2000;
    infoTracker.emitAnswer(wave('de_dust2', 'GA', 1402), true);
    await tester.pump();
    monoMs += 2000;
    infoTracker.emitAnswer(wave('fy_inferno', 'GA', 1404), true);
    await tester.pump();
    expect(find.text('8 fake players hidden, fake maps detected (spoofed by server)'), findsOneWidget);

    // All real players gone: steady real players (streak >= 3) get 1 grace tick, then drop on tick 2 -> empty-server + mapSpoofing footer!
    monoMs += 2000;
    infoTracker.emitAnswer(wave('fy_inferno', 'GB', 1900, includeReal: false), true);
    await tester.pump();
    expect(find.text('8 fake players hidden, fake maps detected (spoofed by server)'), findsOneWidget);

    monoMs += 2000;
    infoTracker.emitAnswer(wave('fy_inferno', 'GA', 2400, includeReal: false), true);
    await tester.pump();
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(find.text('Server is actually empty - 8 fake players hidden, fake maps detected'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Suppresses connectingText during Checking players... and enforces bounded <=3.0s presentational pre-proof hold', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Pre-Proof Hold Server',
      game: cs,
      players: 20,
      max: 32,
      map: 'de_nuke',
      pingMs: 20,
      host: '198.51.100.248',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final otherSrv = srv.copyWith(name: 'Other Clean', host: '198.51.100.249', players: 1);
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv, otherSrv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows[0];
    final otherRow = m.internetList!.rows[1];
    m.select(row);

    LiveResult churnTick(int claimed, int listed, String prefix, int realScore) => LiveResult()
      ..info = srv.copyWith(players: claimed)
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        PlayerInfo('RealHold', realScore, '10:00', durationSec: 600.0 + (monoMs - 1000) / 1000.0),
        for (var i = 0; i < listed - 1; i++)
          PlayerInfo(
            '${prefix}_$i',
            i,
            '${(720 + i * 17) ~/ 60}:${'${(720 + i * 17) % 60}'.padLeft(2, '0')}',
            durationSec: 720.0 + i * 17,
          ),
      ];

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);
    final ctl = tester.widget<DetailsBand>(band).controller;

    // Tick 1: initial 20/20 list displayed (RealHold score 50 + InitA_18 score 18 near top of viewport).
    tracker.emitAnswer(churnTick(20, 20, 'InitA', 50), true);
    await tester.pump();
    expect(ctl.isPreProofHolding, isFalse);
    expect(find.descendant(of: band, matching: find.text('InitA_18')), findsOneWidget);

    // Tick 2 (t=2000): claimed=20, listed=14 (spread=6 >= 5 -> hasRawChurn + Checking players! Also claimed>listed by 6!).
    // 1) "6 more connecting" MUST be suppressed while Checking players... spins!
    // 2) Pre-proof hold keeps InitA rows + updates RealHold score in place (50 -> 55) + never writes unproven hidden fakes to ListRow!
    monoMs += 1000;
    tracker.emitAnswer(churnTick(20, 14, 'ChurnB', 55), true);
    await tester.pump();
    expect(ctl.isPreProofHolding, isTrue);
    expect(ctl.preProofHeldCount, 20);
    expect(row.liveHiddenFakes, 0, reason: 'pre-proof hold must never write unproven counts into ListRow');
    expect(find.descendant(of: band, matching: find.textContaining('Checking players...')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.textContaining('connecting')), findsNothing, reason: 'connectingText must never collide with Checking players...');
    expect(find.descendant(of: band, matching: find.text('InitA_18')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('55')), findsOneWidget);

    // Tick 3 (t=3500, 1.5s into 3.0s hold): still holding InitA_18 calmly without restarting deadline.
    monoMs += 1500;
    tracker.emitAnswer(churnTick(18, 12, 'ChurnC', 58), true);
    await tester.pump();
    expect(ctl.isPreProofHolding, isTrue);
    expect(find.descendant(of: band, matching: find.text('InitA_18')), findsOneWidget);

    // Past 3.0s monotonic deadline (t=5100): hold releases cleanly via neutral-only exit
    // (without claiming "Fake players detected, filtering...") and does NOT re-acquire in the same episode!
    monoMs += 1600;
    await tester.pump(const Duration(milliseconds: 3100));
    expect(ctl.isPreProofHolding, isFalse);
    expect(find.descendant(of: band, matching: find.textContaining('Fake players detected')), findsNothing);
    tracker.emitAnswer(churnTick(19, 13, 'ChurnD', 59), true);
    await tester.pump();
    expect(ctl.isPreProofHolding, isFalse, reason: 'hold must not re-acquire in same checking episode after 3.0s expiry');
    await tester.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(find.descendant(of: band, matching: find.text('ChurnD_11')), findsOneWidget);

    // Switching server and Hide OFF / empty / pause release cleanly.
    m.select(otherRow);
    await tester.pump();
    expect(ctl.isPreProofHolding, isFalse);

    // Incomplete initial packet (20/12 -> 20/20) must NOT seed a 12-row hold under "Players 20".
    m.select(row);
    await tester.pump();
    final tInc = net.trackers.last;
    monoMs += 1000;
    tInc.emitAnswer(churnTick(20, 12, 'ShortA', 50), true);
    await tester.pump();
    monoMs += 1000;
    tInc.emitAnswer(churnTick(20, 20, 'FullB', 52), true);
    await tester.pump();
    expect(ctl.filteredPlayers.visible.length, 20, reason: 'incomplete 12-row list must never be frozen under a 20-player full reply');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('RC2 & RC6: evidence-aware 6.0s bounded hold, INFO-only partial guard during hold/checking, and filteredRawPlayers alignment', (tester) async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final srv = ServerRecord(
      name: 'Loki Split Hold Test',
      game: cs,
      players: 7,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.250',
      port: 27017,
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    m.chooseGame(cs);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.internetList!.rows.single;
    m.select(row);

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final tracker = net.trackers.last;
    final band = find.byType(DetailsBand);
    final ctl = tester.widget<DetailsBand>(band).controller;

    PlayerInfo flt(String name, int score, double sec) =>
        PlayerInfo(name, score, '${sec.floor() ~/ 60}:${'${sec.floor() % 60}'.padLeft(2, '0')}', durationSec: sec);

    LiveResult fullTick(List<PlayerInfo> players, {String map = 'de_dust2'}) => LiveResult()
      ..info = srv.copyWith(players: players.length, map: map)
      ..protocol = 48
      ..playersReceived = true
      ..players = players;

    // Tick 1 (t=1000): 2 reals + 2 ghosts
    tracker.emitAnswer(
      fullTick([flt('RealA', 20, 300.0), flt('RealB', 18, 420.0), flt('Ghost1', 10, 900.0), flt('Ghost2', 9, 1000.0)]),
      true,
    );
    await tester.pump();
    expect(ctl.isPreProofHolding, isFalse);

    // Tick 2 (t=3000): clean float32 two-clock split -> strong pre-proof evidence -> 6.0s bounded hold starts!
    monoMs += 2000;
    tracker.emitAnswer(
      fullTick([flt('RealA', 20, 302.0), flt('RealB', 18, 422.0), flt('Ghost1', 10, 900.0), flt('Ghost2', 9, 1000.0)]),
      true,
    );
    await tester.pump();
    expect(ctl.isPreProofHolding, isTrue);
    expect(ctl.filteredRawPlayers.length, 4);

    // RC6: INFO-only partial with spoofed different map and EMPTY players MUST NOT break hold or wipe fade baseline!
    tracker.emitPartial(
      LiveResult()
        ..info = srv.copyWith(players: 18, map: 'fy_snow')
        ..protocol = 48
        ..playersReceived = false
        ..players = const <PlayerInfo>[],
    );
    await tester.pump();
    expect(ctl.isPreProofHolding, isTrue, reason: 'INFO-only partial must not break active pre-proof hold');
    expect(ctl.filteredPlayers.visible.length, 4);
    expect(ctl.filteredRawPlayers.length, 4);
    expect(find.descendant(of: band, matching: find.text('RealA')), findsOneWidget);

    // Past 3.5s (t=6500): STILL holding because strong two-clock evidence extended the bounded hold to 6.0s!
    monoMs += 3500;
    await tester.pump(const Duration(milliseconds: 3500));
    expect(ctl.isPreProofHolding, isTrue, reason: 'strong pre-proof evidence must extend bounded hold up to 6.0s');

    // Fresh tick at t=7500 (4.5s from hold start) must NOT extend deadline beyond 6.0s from original start (t=9000)!
    monoMs += 1000;
    tracker.emitAnswer(
      fullTick([flt('RealA', 20, 306.5), flt('RealB', 18, 426.5), flt('Ghost1', 10, 900.0), flt('Ghost2', 9, 1000.0)]),
      true,
    );
    await tester.pump(const Duration(milliseconds: 1000));
    expect(ctl.isPreProofHolding, isTrue);

    // Past 6.0s from original hold start (t=9100): expires cleanly via neutral release (no fake claim!).
    monoMs += 1600;
    await tester.pump(const Duration(milliseconds: 1600));
    expect(ctl.isPreProofHolding, isFalse, reason: '6.0s extended hold must expire without infinite renewal');
    expect(ctl.preProofNeutralReleaseGen, greaterThanOrEqualTo(1));
    expect(find.descendant(of: band, matching: find.textContaining('Fake players detected')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}

class _ThrowingLiveFakeNet extends FakeNet {
  _ThrowingLiveFakeNet({super.internet});

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    throw StateError('injected network failure');
  }
}
