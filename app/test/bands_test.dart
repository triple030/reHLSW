// 05 L0, 06 S0, S8: toolbar menus and icon mode, stacked bands, the Preview band,
// panel and column menus, band column grips, the traffic meter.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/bands.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/bands.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show SplitHandle;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_test.dart' show entry, entry2;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// A clock moved by hand.
class FakeClock implements Clock {
  int ms = 0;
  @override
  int nowMs() => ms;
  @override
  Future<void> delay(int d) async {}
  void advance(Duration d) => ms += d.inMilliseconds;
}

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<UiSettings> open(WidgetTester t, {bool info = false, bool rcon = false, bool filters = true, Size size = const Size(1200, 744), List<JoinEntry> entries = const []}) async {
  final m = model(net: q3Net());
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  m.select(m.view[2]);
  final ui = UiSettings(m.settings)
    ..setInfo(info)
    ..setRcon(rcon)
    ..setFilters(filters);
  await pumpApp(t, m, ui: ui, entries: entries);
  t.view.physicalSize = size;
  await t.pump();
  await t.pump();
  return ui;
}

void main() {
  group('layout rules', () {
    test('stacked bands: the upper bands give way first, never below their minimum; a splitter takes what the list leaves', () {
      const asks = [BandAsk(Band.info, 300, 150), BandAsk(Band.rcon, 211, 147), BandAsk(Band.filters, 104, 104)];
      expect(stackBands(700, asks), [300, 211, 104]);
      expect(stackBands(500, asks), [185, 211, 104]);
      expect(stackBands(300, asks), [150, 147, 104]);
      expect(bandMax(700, [300, 211, 104], 1), 296);
      expect(bandMax(400, [150, 147, 104], 0), 150);
    });

    test('band columns: design widths, minimums info 240, Players 240, Cvars 220; a hidden panel gives its width away', () {
      final d = bandColumns(990, players: true, cvars: true);
      expect((d.info, d.players, d.cvars), (316, 300, 338));
      final small = bandColumns(990, players: true, cvars: true, info: 100, playersW: 2000);
      expect(small.info, 240);
      expect(small.cvars, 220);
      expect(small.players, 990 - 36 - 240 - 220);
      final noPlayers = bandColumns(990, players: false, cvars: true);
      expect((noPlayers.info, noPlayers.players, noPlayers.cvars), (316, 0, 990 - 18 - 316));
      final wide = bandColumns(990, players: true, cvars: false, info: 900);
      expect(wide.players, 240);
      // 3rd grip between Cvars and Map respects dragged cvarsW and keeps Map at or above minimum.
      final fourBase = bandColumns(1400, players: true, cvars: true, mapPreview: true);
      final fourDrag = bandColumns(1400, players: true, cvars: true, mapPreview: true, cvarsW: fourBase.cvars + 80);
      expect(fourDrag.cvars, closeTo(fourBase.cvars + 80, 1));
      expect(fourDrag.mapPreview, greaterThanOrEqualTo(200));
    });

    test('Players rows: sorted by score; Time only when the protocol gives it (A2S); Ping only when given', () {
      const pl = [PlayerInfo('Ben', 12, '28'), PlayerInfo('Dana', 27, '35'), PlayerInfo('Ben', 3, '40')];
      final clock = FakeClock();
      final times = PlayerTimes(clock)..see(pl);
      clock.advance(const Duration(minutes: 12, seconds: 4));
      final q = playerCells('q3', pl, times: times);
      expect([for (final p in q) p.name], ['Dana', 'Ben', 'Ben']);
      expect(q.first.time, '');
      expect(q.first.estimated, isFalse);
      expect(q.first.ping, '35');
      expect(pingColumn('q3', pl), isTrue);
      const a2s = [PlayerInfo('Hex', 5, '2:51:55')];
      final g = playerCells('goldsrc', a2s);
      expect((g.first.time, g.first.estimated, g.first.ping), ('2:51:55', false, ''));
      expect(pingColumn('goldsrc', a2s), isFalse);
      expect(playTime(3600 + 62), '1:01:02');
      expect(playTime(59), '0:59');

      // Humans sort above bots and connecting rows, with bot/connecting labels in the Ping cell.
      const mixed = <PlayerInfo>[
        PlayerInfo('BotHigh', 99, '0', kind: PlayerKind.bot),
        PlayerInfo('Joining', 0, '-1', kind: PlayerKind.connecting),
        PlayerInfo('HumanLow', 5, '42'),
        PlayerInfo('HumanHigh', 30, '28'),
      ];
      final cells = playerCells('q3', mixed);
      expect([for (final p in cells) p.name], <String>['HumanHigh', 'HumanLow', 'BotHigh', 'Joining']);
      expect([for (final p in cells) p.ping], <String>['28', '42', 'bot', 'connecting']);
      expect([for (final p in cells) p.kind], <PlayerKind>[
        PlayerKind.human,
        PlayerKind.human,
        PlayerKind.bot,
        PlayerKind.connecting,
      ]);
    });

    test('ping line: the latency shown and the average of the graph, one decimal', () {
      expect(pingLine(const [44, 47, 0, 46]), '46, \u00d8 45.7');
      expect(pingLine(const [0, 0]), '');
      expect(bandGraphTop, 400);
      expect(bandGraphSlots(316), 103);
    });

    test('band graph: dynamic scale (100 ms min, 50 ms steps up to 400 ms) and >= 3 px bar floor', () {
      const area = 34.0;
      expect(bandGraphScale(const [21]), 100);
      expect(bandGraphScale(const [110]), 150);
      expect(bandGraphScale(const [900]), 400);
      expect(bandGraphBar(21, area, top: bandGraphScale(const [21])), 7);
      expect(bandGraphBar(80, area) / area, closeTo(0.20, 0.02));
      expect(bandGraphBar(70, area) / area, lessThan(0.25));
      expect(bandGraphBar(400, area), area);
      expect(bandGraphBar(900, area), area);
      expect(bandGraphBar(1, area), 3);
      expect(bandGraphBar(200, 100), 50);
    });

    test('traffic meter: rates, session totals and packets from the core counters', () {
      final clock = FakeClock();
      final t = Traffic(clock);
      final meter = TrafficMeter(t);
      for (var s = 0; s < 3; s++) {
        t
          ..received(12698, packets: 40)
          ..sent(1843, packets: 30);
        clock.advance(const Duration(seconds: 1));
        meter.sample();
      }
      expect(meter.inRates.last, 12698);
      expect(meter.inText, '12.4 KB/s');
      expect(meter.outText, '1.8 KB/s');
      expect(meter.tooltip, 'This session: In 37.2 KB, Out 5.4 KB, 210 packets');
      // graph: a minute of samples, 0 before the first, a 5 s moving average; idle stays near the bottom
      expect(meter.inLine.length, 60);
      expect(meter.inLine.first, 0);
      expect(meter.inLine.last, closeTo(12698 * 3 / 5, 0.01));
      expect(graphLine(const [0, 10, 0, 10, 0], 5, window: 2), [0, 5, 5, 5, 5]);
      expect(graphTop(const [0, 20, 30]), 1024);
      expect(graphTop(const [0, 2000]), 2200);
      expect(sizeText(19084083), '18.2 MB');
      expect(grouped(41318), '41,318');
      expect(rateText(900), '900 B/s');
    });

    test('traffic meter: an idle meter tells nobody, traffic and its fading out do (no frame a second)', () {
      final clock = FakeClock();
      final t = Traffic(clock);
      final meter = TrafficMeter(t);
      var heard = 0;
      meter.addListener(() => heard++);
      for (var s = 0; s < 5; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
      }
      expect(heard, 0);
      t.received(5000);
      clock.advance(const Duration(seconds: 1));
      meter.sample();
      expect(heard, 1);
      // the peak walks through the minute of the graph, then the line is flat again
      for (var s = 0; s < 70; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
      }
      expect(heard, greaterThanOrEqualTo(60));
      final after = heard;
      for (var s = 0; s < 10; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
      }
      expect(heard, after);
      expect(meter.inLine.every((v) => v == 0), isTrue);
      expect(meter.inText, '0 B/s');
    });

    test('baselineDetailLines uses core antiCheatOf policies and suppresses bare P0 display version', () {
      final cs = catalog.byKey('counterstrike16')!;
      final rust = catalog.byKey('rust')!;
      final dayz = catalog.byKey('dayz')!;
      final kf2 = catalog.byKey('killingfloor2')!;
      final soldat = catalog.byKey('soldat')!;
      final hlWon = catalog.byKey('halflife_won')!;

      final rustRec = ServerRecord(
        name: 'Rust Box',
        game: rust.name,
        players: 10,
        max: 100,
        map: 'Procedural Map',
        pingMs: 25,
        host: '198.51.100.1',
        port: 28015,
        raw: const <String, String>{'secure': '1'},
      );
      expect(baselineDetailLines(catalog, rust, rustRec), contains(('Anticheat', 'Easy Anti-Cheat')));

      final dayzNoBe = ServerRecord(
        name: 'DayZ Plain',
        game: dayz.name,
        players: 5,
        max: 60,
        map: 'chernarusplus',
        pingMs: 30,
        host: '198.51.100.2',
        port: 2302,
        raw: const <String, String>{'secure': '1'},
      );
      expect(baselineDetailLines(catalog, dayz, dayzNoBe).where((x) => x.$1 == 'Anticheat'), isEmpty);

      final dayzBe = dayzNoBe.copyWith(raw: const <String, String>{'secure': '1', 'keywords': 'battleye,1pp'});
      expect(baselineDetailLines(catalog, dayz, dayzBe), contains(('Anticheat', 'BattlEye')));

      final kf2Rec = ServerRecord(
        name: 'KF2 Box',
        game: kf2.name,
        players: 4,
        max: 6,
        map: 'KF-BurningParis',
        pingMs: 20,
        host: '198.51.100.3',
        port: 7777,
        raw: const <String, String>{'secure': '1'},
      );
      expect(baselineDetailLines(catalog, kf2, kf2Rec).where((x) => x.$1 == 'Anticheat'), isEmpty);

      final soldatRec = ServerRecord(
        name: 'Soldat Box',
        game: soldat.name,
        players: 2,
        max: 12,
        map: 'ctf_Ash',
        pingMs: 0,
        host: '198.51.100.4',
        port: 23073,
        raw: const <String, String>{'anticheat': 'true'},
      );
      expect(baselineDetailLines(catalog, soldat, soldatRec), contains(('Anticheat', 'Yes')));

      final csRec = ServerRecord(
        name: 'CS Box',
        game: cs.name,
        players: 8,
        max: 32,
        map: 'de_dust2',
        pingMs: 15,
        host: '198.51.100.5',
        port: 27015,
        raw: const <String, String>{'secure': '1'},
      );
      expect(baselineDetailLines(catalog, cs, csRec), contains(('Anticheat', 'Valve Anti-Cheat')));

      final wonP0 = ServerRecord(
        name: 'WON Server',
        game: hlWon.name,
        players: 0,
        max: 16,
        map: 'crossfire',
        pingMs: 18,
        host: '198.51.100.6',
        port: 27015,
        proto: 0,
        version: 'P0',
      );
      expect(baselineDetailLines(catalog, hlWon, wonP0).where((x) => x.$1 == 'Version'), isEmpty);
      expect(baselineDetailLines(catalog, hlWon, wonP0.copyWith(version: '(P0)')).where((x) => x.$1 == 'Version'), isEmpty);
      expect(
        baselineDetailLines(catalog, hlWon, wonP0.copyWith(version: '1.1.1.0 (P0)')).where((x) => x.$1 == 'Version').single.$2,
        '1.1.1.0',
      );

      // L4D1 / L4D2 wire z_difficulty values Hard -> Advanced and Impossible -> Expert survive in baselineDetailLines.
      final l4d1 = catalog.byKey('left4dead')!;
      final l4d2 = catalog.byKey('left4dead2')!;
      final l4d1Hard = ServerRecord(
        name: 'L4D1 Advanced',
        game: l4d1.name,
        players: 2,
        max: 4,
        map: 'l4d_hospital01_apartment',
        pingMs: 25,
        host: '198.51.100.7',
        port: 27015,
        folder: 'left4dead',
        appId: 500,
        raw: const <String, String>{'z_difficulty': 'Hard'},
      );
      expect(baselineDetailLines(catalog, l4d1, l4d1Hard), contains(('Difficulty', 'Advanced')));

      final l4d2Expert = ServerRecord(
        name: 'L4D2 Expert',
        game: l4d2.name,
        players: 4,
        max: 4,
        map: 'c1m1_hotel',
        pingMs: 25,
        host: '198.51.100.8',
        port: 27015,
        folder: 'left4dead2',
        appId: 550,
        raw: const <String, String>{'z_difficulty': 'Impossible'},
      );
      expect(baselineDetailLines(catalog, l4d2, l4d2Expert), contains(('Difficulty', 'Expert')));
    });
  });

  testWidgets('Connect menu: other client, Auto-retry check (retry mark on Connect), icon modes (05 L0)', (t) async {
    final ui = await open(t, entries: const [entry, entry2]);
    // Auto-retry is on by default: the retry mark shows
    expect(key('retry-badge'), findsOneWidget);
    await t.tap(key('button:connect'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    for (final e in ['Connect using other client...', 'Auto-retry', 'Icons only', 'Icons + text']) {
      expect(find.text(e), findsOneWidget, reason: e);
    }
    expect(find.descendant(of: key('menu:icons-text'), matching: key('menu-check')), findsOneWidget);
    expect(find.descendant(of: key('menu:auto-retry'), matching: key('menu-check')), findsOneWidget);
    await t.tap(find.text('Auto-retry'));
    await t.pumpAndSettle();
    expect(key('retry-badge'), findsNothing);
    await t.tap(key('button:connect'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.descendant(of: key('menu:auto-retry'), matching: key('menu-check')), findsNothing);
    await t.tap(find.text('Icons only'));
    await t.pumpAndSettle();
    expect(ui.toolbarIcons, isTrue);
    expect(ui.settings.get('ui.toolbar.icons'), 'icons');
    // icons only: square buttons, the label as tooltip; tabs keep their text
    expect(find.text('Quick refresh'), findsNothing);
    expect(find.text('Internet'), findsWidgets);
    expect(t.getSize(key('button:quick')), const Size(24, 24));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(key('button:quick')));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Quick refresh'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pump();
  });

  testWidgets('right click on an empty part of the toolbar: only the icon pair', (t) async {
    final ui = await open(t, size: const Size(1300, 744));
    final bar = t.getRect(key('toolbar'));
    // the empty part between Refresh all and Preview (every button shows its name, 05 L0)
    final empty = Offset((t.getRect(key('button:all')).right + t.getRect(key('button:info')).left) / 2, bar.center.dy);
    expect(t.getRect(key('button:info')).left - t.getRect(key('button:all')).right, greaterThan(20));
    await t.tapAt(empty, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Icons only'), findsOneWidget);
    expect(find.text('Auto-retry'), findsNothing);
    await t.tap(find.text('Icons only'));
    await t.pumpAndSettle();
    expect(ui.toolbarIcons, isTrue);
    await t.tapAt(empty, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Icons + text'));
    await t.pumpAndSettle();
    expect(ui.settings.get('ui.toolbar.icons'), 'text');
    expect(find.text('Quick refresh'), findsOneWidget);
  });

  testWidgets('bands stack: Preview, Rcon, Filters top to bottom, each with its toggle; closing gives the height to the list', (t) async {
    final ui = await open(t, info: true, rcon: true, size: const Size(1200, 1000));
    final info = t.getRect(key('details-band')), rcon = t.getRect(key('rcon-band')), filters = t.getRect(key('filter-band'));
    expect(info.bottom, rcon.top);
    expect(rcon.bottom, filters.top);
    expect([info.height, rcon.height, filters.height], [300, 211, 104]);
    expect(key('info-tab'), findsNothing);
    final list = t.getSize(find.byType(ServerList)).height;
    await t.tap(key('rcon:toggle'));
    await t.pump();
    expect(ui.rcon, isFalse);
    expect(key('rcon-band'), findsNothing);
    expect(t.getSize(find.byType(ServerList)).height, list + 211);
    // Change filters, Info and Rcon open their own band; the others stay
    await t.tap(key('button:rcon'));
    await t.pump();
    expect((ui.info, ui.rcon, ui.filters), (true, true, true));
    await t.tap(key('details:toggle'));
    await t.pump();
    expect(key('info-tab'), findsOneWidget);
    await t.tap(key('filters:toggle'));
    await t.pump();
    expect((ui.info, ui.rcon, ui.filters), (false, true, false));
    await t.tap(key('info-tab'));
    await t.pump();
    expect(ui.info, isTrue);
    expect(t.getRect(key('details-band')).bottom, t.getRect(key('rcon-band')).top);
  });

  testWidgets('in a low window the list keeps its header and five rows; a band splitter stops there', (t) async {
    await open(t, info: true, rcon: true);
    expect(t.getSize(find.byType(ServerList)).height, greaterThanOrEqualTo(18 + 5 * 17));
    final band = t.getRect(key('details-band'));
    await t.dragFrom(Offset(band.center.dx, band.top + 2), const Offset(0, -400));
    await t.pump();
    expect(t.getSize(find.byType(ServerList)).height, closeTo(18 + 5 * 17, 0.5));
  });

  testWidgets('Preview band: info rows of the design, Q3 Players hides Time and shows Name Score Ping, Live mark (06 S0, S8)', (t) async {
    await open(t, info: true);
    await t.pump();
    final band = find.byType(DetailsBand);
    for (final l in ['Game', 'Players', 'Map', 'Limits']) {
      expect(find.descendant(of: band, matching: find.text(l)), findsWidgets, reason: l);
    }
    for (final gone in ['IP address', 'Mode', 'Latency', 'Owner']) {
      expect(find.descendant(of: band, matching: find.text(gone)), findsNothing, reason: gone);
    }
    expect(find.text('15 min, 30 frags'), findsOneWidget);
    expect(key('details:live'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    final players = key('table:players');
    for (final h in ['Name', 'Score', 'Ping']) {
      expect(find.descendant(of: players, matching: find.text(h)), findsWidgets, reason: h);
    }
    expect(find.descendant(of: players, matching: find.text('Time')), findsNothing);
    // the panel is 300 wide: the well takes it, the table sits inside it
    expect(t.getSize(key('band-well').first).width, 300);
    expect(t.getSize(key('table:players')).width, 300 - 2 * BandWell.inset);
    // whole rows only and no scroll bar for two players
    expect(key('scroll:players'), findsNothing);
  });

  testWidgets('panel menu: Players and Cvars with checks; a hidden panel gives its width away; one always stays', (t) async {
    final ui = await open(t, info: true);
    await t.tapAt(t.getRect(key('table:players')).bottomCenter - const Offset(0, 10), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.descendant(of: key('panel:Players'), matching: key('menu-check')), findsOneWidget);
    expect(find.descendant(of: key('panel:Cvars'), matching: key('menu-check')), findsOneWidget);
    final cvarsW = t.getSize(key('table:cvars')).width;
    await t.tap(key('panel:Players'));
    await t.pumpAndSettle();
    expect(ui.playersPanel, isFalse);
    expect(key('table:players'), findsNothing);
    expect(find.byType(ColumnGrip), findsOneWidget);
    expect(t.getSize(key('table:cvars')).width, greaterThan(cvarsW + 250));
    await t.tapAt(t.getRect(key('table:cvars')).bottomCenter - const Offset(0, 10), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('panel:Cvars'));
    await t.pumpAndSettle();
    // the last panel cannot be hidden
    expect(ui.cvarsPanel, isTrue);
  });

  testWidgets('band column grips: drag within the minimums (info 240, Players 200, Cvars 220)', (t) async {
    await open(t, info: true);
    expect(find.byType(ColumnGrip), findsNWidgets(2));
    final g = find.byType(ColumnGrip).first;
    await t.drag(g, const Offset(-200, 0));
    await t.pump();
    expect(t.getTopLeft(key('table:players')).dx - t.getTopLeft(find.byType(DetailsBand)).dx, 12 + 240 + 18 + BandWell.inset);
    await t.drag(find.byType(ColumnGrip).last, const Offset(2000, 0));
    await t.pump();
    expect(t.getSize(key('table:cvars')).width, 220 - 2 * BandWell.inset); // the Cvars minimum is the well's width
  });

  testWidgets('column menu on the server list header: hide a column, Servers stays, Reset column width', (t) async {
    final ui = await open(t);
    await t.tap(key('header:Game'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    for (final e in ['#', 'Password', 'Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Version', 'IP address', 'Reset column width']) {
      expect(find.descendant(of: find.byKey(ValueKey<String>('column:${e == 'Password' ? 'lock' : e == 'Reset column width' ? 'reset' : e}')), matching: find.text(e)), findsOneWidget, reason: e);
    }
    // Servers is disabled: a click keeps the menu open
    await t.tap(key('column:Servers'));
    await t.pumpAndSettle();
    expect(key('column:Game'), findsOneWidget);
    await t.tap(key('column:Game'));
    await t.pumpAndSettle();
    expect(key('header:Game'), findsNothing);
    expect(ui.settings.get('srv.hide'), 'Game');
    ui.setColumnWidths(const {'Map': 300});
    await t.pump();
    await t.tap(key('header:Map'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('column:reset'));
    await t.pumpAndSettle();
    expect(ui.columnWidths, isEmpty);
  });

  testWidgets('column menu of a band table: hide Score, Name stays', (t) async {
    final ui = await open(t, info: true);
    await t.tap(key('header:players'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Reset column width'), findsOneWidget);
    await t.tap(key('column:players:Score'));
    await t.pumpAndSettle();
    expect(ui.hiddenTableColumns, {'players.Score'});
    expect(find.descendant(of: key('table:players'), matching: find.text('Score')), findsNothing);
  });

  testWidgets('etched lines only on the five lines; toggles show on and off', (t) async {
    await open(t, info: true);
    expect(find.byType(EtchLine), findsNWidgets(5));
    // Preview has its splitter; the Filters band only the etched line
    expect(find.byType(BandSplitter), findsNWidgets(1));
  });

  testWidgets('Filters is never resized: no grip, no drag, its design height even when space is short (owner 2026-11-27)', (t) async {
    await open(t, info: true, rcon: true);
    final filters = key('filter-band');
    expect(t.getSize(filters).height, 104);
    expect(find.descendant(of: filters, matching: find.byType(BandSplitter)), findsNothing);
    expect(find.descendant(of: filters, matching: find.byType(SplitHandle)), findsNothing);
    final top = t.getRect(filters).top;
    await t.dragFrom(Offset(t.getRect(filters).center.dx, top + 1), const Offset(0, -80));
    await t.pump();
    expect(t.getSize(filters).height, 104);
    // the low window: Preview and Rcon gave way, Filters kept its height
    expect(t.getSize(key('details-band')).height, lessThan(300));
    // a drag on the Rcon splitter cannot take the filter height either
    final rcon = t.getRect(key('rcon-band'));
    await t.dragFrom(Offset(rcon.center.dx, rcon.top + 2), const Offset(0, -500));
    await t.pump();
    expect(t.getSize(filters).height, 104);
    // lower still: the other bands are at their least, the list gives way, Filters keeps 104
    t.view.physicalSize = const Size(1200, 690);
    await t.pump();
    expect(t.getSize(filters).height, 104);
  });

  testWidgets('band tables never stretch: with Cvars hidden on a wide band Score follows Name (06 S8)', (t) async {
    final ui = await open(t, info: true, size: const Size(1580, 744));
    ui.setCvarsPanel(false);
    await t.pump();
    final table = t.getRect(key('table:players'));
    expect(t.getRect(key('band-well').first).width, greaterThan(900), reason: 'the Players panel takes the wide band');
    final score = t.getTopLeft(find.descendant(of: key('table:players'), matching: find.text('Score')).first).dx;
    expect(score - table.left, lessThan(280));
    expect(score - table.left, greaterThan(150));
  });

  testWidgets('Preview band: GoldSrc Players keeps Time column with timeTip and hides Ping', (t) async {
    final hl = catalog.byKey('halflife_steam')!.name;
    final srv = ServerRecord(
      name: 'GoldSrc Box',
      game: hl,
      players: 1,
      max: 16,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.55',
      port: 27015,
    );
    final net = _LivePlayersNet(
      internet: <String, List<ServerRecord>>{hl: <ServerRecord>[srv]},
      livePlayers: const <PlayerInfo>[PlayerInfo('Gordon', 12, '14:22')],
    );
    final m = model(net: net);
    m.chooseGame(hl);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    await t.pump();

    final players = key('table:players');
    expect(find.descendant(of: players, matching: find.text('Name')), findsWidgets);
    expect(find.descendant(of: players, matching: find.text('Score')), findsWidgets);
    expect(find.descendant(of: players, matching: find.text('Time')), findsWidgets);
    expect(find.descendant(of: players, matching: find.text('Ping')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('14:22')), findsOneWidget);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.descendant(of: players, matching: find.text('Time'))));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text(timeTip), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pump();
  });
}

class _LivePlayersNet extends FakeNet {
  _LivePlayersNet({super.internet, required this.livePlayers});
  final List<PlayerInfo> livePlayers;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, [int queryPort = 0]) async {
    final res = await super.live(d, host, port, queryPort);
    res.players = livePlayers;
    return res;
  }
}
