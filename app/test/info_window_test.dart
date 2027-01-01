// 06 S0 (window form): "Server info..." opens a Server info window: the band content of that server,
// Live mark, Connect, Refresh, Close; one window per server; tracked while open, nothing after Close.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/ui/servers/fake_player_fade.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'qa_fonts.dart' show loadRealFonts;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('Server info... opens Server info in the 2003 arrangement: fields, lines, players table, Auto-retry, Cvars >> widens', (t) async {
    // the real faces: the buttons' widths as on Windows (the test face is wider: the footer would take two rows, 13 S34a)
    await t.runAsync(loadRealFonts);
    final net = q3Net()..moreRules = const [('g_friendlyFire', '0')];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setRcon(false);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    final row = m.view[2];
    final name = find.descendant(of: key('row:${row.key}'), matching: find.byWidgetPredicate((w) => w is ServerName && w.raw == row.rec.name));
    await t.tap(name, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Server info...'));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    final w = key('info-window');
    expect(w, findsOneWidget);
    // the design size (inside the 1 px edge of the in-window form), title, fields and lines of the old window
    expect(t.getSize(w).width, closeTo(468, 2));
    expect(t.getSize(w).height, closeTo(578, 2));
    expect(find.descendant(of: w, matching: find.text('Server info - ${row.rec.name}')), findsOneWidget);
    for (final f in ['Server', 'Game', 'IP Address', 'Map', 'Players', 'Latency']) {
      expect(find.descendant(of: w, matching: find.text('$f:')), findsOneWidget, reason: f);
      expect(find.descendant(of: w, matching: key('info-field:$f')), findsOneWidget, reason: f);
    }
    expect(find.descendant(of: w, matching: find.text('${row.rec.host}:${row.rec.port}')), findsOneWidget);
    for (final l in ['Limits', 'Friendly Fire', 'Version', 'AddOns', 'Anticheat Tool']) {
      expect(find.descendant(of: w, matching: find.text('$l:')), findsOneWidget, reason: l);
    }
    expect(find.descendant(of: w, matching: find.text('15 min, 30 frags')), findsOneWidget);
    expect(find.descendant(of: w, matching: find.text('Players on this server:')), findsOneWidget);
    // short values: the old places (lines from 155, label at 260, table at 278; the Server field at 14)
    final top0 = t.getRect(key('info-field:Server')).top - 14;
    expect(t.getRect(find.descendant(of: w, matching: find.text('Limits:'))).center.dy - top0, closeTo(155 + 8.5, 1));
    expect(t.getRect(find.descendant(of: w, matching: find.text('Anticheat Tool:'))).center.dy - top0, closeTo(155 + 4 * 17 + 8.5, 1));
    expect(t.getRect(find.descendant(of: w, matching: find.text('Players on this server:'))).center.dy - top0, closeTo(260 + 8.5, 1));
    expect(t.getRect(key('table:info-players')).top - top0, closeTo(278, 1));
    final players = key('table:info-players');
    for (final h in ['#', 'Player', 'Score', 'Ping']) {
      expect(find.descendant(of: players, matching: find.text(h)), findsWidgets, reason: h);
    }
    expect(find.descendant(of: players, matching: find.text('Ben')), findsOneWidget);
    expect(find.descendant(of: w, matching: find.text('Auto-retry when the server is full')), findsOneWidget);
    for (final b in ['info:cvars', 'info:connect', 'info:refresh', 'info:close']) {
      expect(find.descendant(of: w, matching: key(b)), findsOneWidget, reason: b);
    }
    expect(find.byKey(const ValueKey<String>('info:connect')), findsOneWidget);
    // buttons 12 above the bottom edge, Close ends at the fields' right edge
    final win = t.getRect(w), close = t.getRect(key('info:close')), server = t.getRect(key('info-field:Server'));
    expect(win.bottom - close.bottom, closeTo(12, 1));
    expect(close.right, closeTo(server.right, 1));
    // Cvars >> widens the window to 912 with # / Key / Value; the choice is kept
    expect(key('table:info-cvars'), findsNothing);
    await t.tap(key('info:cvars'));
    await t.pump();
    expect(t.getSize(w).width, closeTo(912, 2));
    expect(find.descendant(of: key('table:info-cvars'), matching: find.text('timelimit')), findsOneWidget);
    expect(find.text('Cvars \u00AB'), findsOneWidget);
    expect(ui.infoCvars, isTrue);
    await t.tap(key('info:cvars'));
    await t.pump();
    expect(t.getSize(w).width, closeTo(468, 2));
    // tracked while open: the window asks its server again; after Close nothing more
    final at = '${row.rec.host}:${row.rec.port}';
    int asked() => net.lives.where((x) => x == at).length + net.probed.where((x) => x == at).length;
    final first = asked();
    expect(first, greaterThanOrEqualTo(1));
    await t.pump(const Duration(seconds: 3));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(seconds: 3));
    final open = asked();
    expect(open, greaterThan(first));
    await t.tap(key('info:close'));
    await t.pump();
    expect(w, findsNothing);
    await t.pump(const Duration(seconds: 10));
    expect(asked(), open);
  });

  // 06 S0a: "AMXMODX v1.8.1.3746, MetaMod v1.21p38, YAPB Bot v4.8.1435, ..." wraps, never cut.
  testWidgets('Server info: a long AddOns value wraps and is never cut; the rows below move down, the window keeps its size', (t) async {
    await t.runAsync(loadRealFonts);
    const version = '1.8.1.3746 with MetaMod 1.21p38, YAPB Bot 4.8.1435, StatsMe 2.8.3, ClanMod 1.81, Podbot 3.0, HLGuard 1.9, AdminMod 2.50.61, the last word';
    Future<({Rect addons, Rect anticheat, Rect playersLabel, Rect table, Rect retry, Size window, RenderParagraph text})> open(List<(String, String)> more) async {
      final net = q3Net()..moreRules = [('g_friendlyFire', '0'), ...more];
      final m = model(net: net);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)
        ..setInfo(false)
        ..setRcon(false);
      await pumpApp(t, m, ui: ui);
      t.view.physicalSize = const Size(1200, 744);
      await t.pump();
      final row = m.view[2];
      await t.tap(find.descendant(of: key('row:${row.key}'), matching: find.byWidgetPredicate((w) => w is ServerName && w.raw == row.rec.name)), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Server info...'));
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      await t.pump();
      final w = key('info-window');
      final line = find.descendant(of: w, matching: key('info-line:AddOns'));
      final out = (
        addons: t.getRect(line),
        anticheat: t.getRect(find.descendant(of: w, matching: find.text('Anticheat Tool:'))),
        playersLabel: t.getRect(find.descendant(of: w, matching: find.text('Players on this server:'))),
        table: t.getRect(key('table:info-players')),
        retry: t.getRect(key('info:auto-retry')),
        window: t.getSize(w),
        text: t.renderObject<RenderParagraph>(find.descendant(of: line, matching: find.byType(RichText))),
      );
      return out;
    }

    final short = await open(const <(String, String)>[]);
    expect(short.text.didExceedMaxLines, isFalse);
    final shortLabelTop = short.playersLabel.top, shortTableTop = short.table.top;
    await t.tap(key('info:close'));
    await t.pump();
    await t.pumpWidget(const SizedBox());

    final long = await open(const <(String, String)>[('etadmin_mod', version)]);
    final shown = long.text.text.toPlainText();
    expect(shown, contains('the last word'), reason: 'the whole value is in the line');
    expect(long.text.didExceedMaxLines, isFalse, reason: 'never cut with ...');
    expect(long.text.size.height, greaterThan(20), reason: 'wrapped onto further lines');
    expect(long.text.size.width, lessThanOrEqualTo(long.addons.width + 0.5));
    // the rows below move down, nothing overlaps, the window keeps its size
    expect(long.anticheat.top, greaterThanOrEqualTo(long.addons.bottom - 0.5));
    expect(long.playersLabel.top, greaterThanOrEqualTo(long.anticheat.bottom - 0.5));
    expect(long.playersLabel.top, greaterThan(shortLabelTop));
    expect(long.table.top, greaterThan(shortTableTop));
    expect(long.table.top, greaterThanOrEqualTo(long.playersLabel.bottom - 0.5));
    expect(long.table.height, greaterThanOrEqualTo(60));
    expect(long.retry.top, greaterThanOrEqualTo(long.table.bottom));
    expect(long.window, short.window);

    // lines taller than the room left: the block scrolls, the table keeps 60, nothing is cut
    await t.tap(key('info:close'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    final huge = await open(<(String, String)>[('etadmin_mod', List<String>.filled(12, version).join(', '))]);
    await t.pump();
    expect(huge.text.didExceedMaxLines, isFalse);
    expect(huge.text.text.toPlainText().split('the last word').length - 1, 12);
    expect(key('info-lines:bar'), findsOneWidget);
    // the table box is 60, the table 2 less (its inset)
    expect(huge.table.height, closeTo(58, 0.5));
    expect(huge.retry.top, greaterThanOrEqualTo(huge.table.bottom));
    expect(huge.window, short.window);
  });

  test('one window per server: the same server keeps its window kind, another server gets its own', () {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    return Future<void>.delayed(Duration.zero, () {
      final v = WindowViews.instance;
      final a = v.infoKind(m.view[0]), b = v.infoKind(m.view[1]);
      expect(v.infoKind(m.view[0]), a);
      expect(a, isNot(b));
      expect(a.length, lessThanOrEqualTo(32));
      expect(v.rowOf(a), same(m.view[0]));
    });
  });

  // 06 S0: each window opens at its own place, not exactly on top of the last.
  test('each further server window opens 24 px right and down of the one before, 8 steps, the same server keeps its place', () {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    return Future<void>.delayed(Duration.zero, () {
      final v = WindowViews.instance;
      final a = v.infoShift(v.infoKind(m.view[2])), b = v.infoShift(v.infoKind(m.view[3]));
      expect(b - a, const Offset(24, 24));
      expect(v.infoShift(v.infoKind(m.view[2])), a, reason: 'same server, same kind');
      for (final s in <Offset>[a, b]) {
        expect(s.dx, inInclusiveRange(0, 7 * 24));
        expect(s.dy, s.dx);
      }
    });
  });

  test('the window size is kept within bounds, design size at first', () {
    final ui = UiSettings(plat.Settings());
    expect(ui.infoSize, const Size(468, 578));
    ui.setInfoSize(const Size(1200, 500));
    expect(ui.infoSize, const Size(1200, 500));
    ui.setInfoSize(const Size(20, 20));
    expect(ui.infoSize, const Size(468, 578));
  });

  for (final look in const <(String, String)>[
    ('reHLSW', 'reHLSW Dark'),
    ('reHLSW Retro', 'Retro Dark'),
    ('2003', '2003 Original'),
  ]) {
    testWidgets('Server info Connect right-click offers Connect using other client... in ${look.$1}', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', look.$1)
        ..set('ui.theme', look.$2);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings);
      var otherCalls = 0;
      t.view.physicalSize = const Size(800, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        RehlswHost(
          colors: classicSkinThemes[look.$2],
          child: SizedBox(
            width: 520,
            height: 600,
            child: ServerInfoWindow(
              model: m,
              ui: ui,
              row: m.view[1],
              onConnect: (_) {},
              onConnectOther: (_) => otherCalls++,
              canConnectOther: () => true,
              onClose: () {},
            ),
          ),
        ),
      );
      await t.pump();
      await t.tap(key('info:connect'), buttons: kSecondaryButton);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key('info-menu:other-client'), findsOneWidget);
      await t.tap(key('info-menu:other-client'));
      await t.pump();
      expect(otherCalls, 1);
    });
  }

  testWidgets('Server info row 4 keeps Players field and Latency label non-overlapping at narrow widths', (t) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(420, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 340,
          height: 540,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view[2], onClose: () {}),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    final playersField = t.getRect(key('info-field:Players'));
    final latencyLabel = t.getRect(find.text('Latency:'));
    final latencyField = t.getRect(key('info-field:Latency'));
    final graph = t.getRect(key('info-graph'));
    expect(playersField.right, lessThanOrEqualTo(latencyLabel.left));
    expect(latencyLabel.right, lessThanOrEqualTo(latencyField.left));
    expect(latencyField.right, lessThanOrEqualTo(graph.left));
  });

  for (final look in const <(String, String)>[('reHLSW', 'reHLSW Dark'), ('2003', '2003 Original')]) {
    testWidgets('Server info shows retrying status next to Auto-retry in ${look.$1}', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', look.$1)
        ..set('ui.theme', look.$2);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings);
      t.view.physicalSize = const Size(800, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        RehlswHost(
          colors: classicSkinThemes[look.$2],
          child: SizedBox(
            width: 520,
            height: 600,
            child: ServerInfoWindow(
              model: m,
              ui: ui,
              row: m.view[1],
              autoRetry: () => true,
              setAutoRetry: (_) {},
              isRetrying: (_) => true,
              onClose: () {},
            ),
          ),
        ),
      );
      await t.pump();
      expect(key('info:retrying'), findsOneWidget);
      expect(find.text('Server is full - joining when a slot is free'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Server info shows Time column with play durations for GoldSrc/Source in modern and 2003 skins', (t) async {
    const cs16 = 'Counter-Strike 1.6';
    const csRow = ServerRecord(
      name: 'Dust2 Classic',
      game: cs16,
      players: 2,
      max: 32,
      map: 'de_dust2',
      pingMs: 24,
      host: '198.51.100.55',
      port: 27015,
      folder: 'cstrike',
      proto: 48,
      appId: 10,
    );
    final liveNet = _LivePlayersFakeNet(
      internet: <String, List<ServerRecord>>{cs16: <ServerRecord>[csRow]},
      livePlayers: const <PlayerInfo>[
        PlayerInfo('Ben', 14, '3:47:52'),
        PlayerInfo('Dana', 9, '1:24:35'),
      ],
    );
    final m = model(net: liveNet);
    m.chooseGame(cs16);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(800, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    // Modern skin: Time column header and formatted play times.
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 520,
          height: 600,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view.first, onClose: () {}),
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    final players = key('table:info-players');
    expect(find.descendant(of: players, matching: find.text('Time')), findsOneWidget);
    expect(find.descendant(of: players, matching: find.text('Ping')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('3:47:52')), findsOneWidget);
    expect(find.descendant(of: players, matching: find.text('1:24:35')), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    // 2003 skin: InfoBody2003 receives Time header and formatted play times.
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    await t.pumpWidget(
      RehlswHost(
        colors: classicSkinThemes['2003 Original'],
        child: SizedBox(
          width: 520,
          height: 600,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view.first, onClose: () {}),
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    final body2003 = t.widget<InfoBody2003>(find.byType(InfoBody2003));
    expect(body2003.playerLastHeader, 'Time');
    expect(body2003.playerRows.map((r) => r.$3).toList(), <String>['3:47:52', '1:24:35']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Project Zomboid ServerInfoWindow shows PvP, Whitelist, Last wipe, cleaned map, and merged description', (t) async {
    const pzRec = ServerRecord(
      name: 'PZ Test Server',
      game: 'Project Zomboid',
      players: 12,
      max: 64,
      map: 'Schniedelville MP;Schniedelvill',
      pingMs: 32,
      host: '198.51.100.88',
      port: 16261,
      appId: 108600,
      proto: 17,
      version: '1.0.0.0 (P17)',
      raw: {'keywords': ';modded;pvp;closed'},
    );
    final net = _LiveRulesFakeNet(
      internet: <String, List<ServerRecord>>{'Project Zomboid': <ServerRecord>[pzRec]},
      liveInfo: pzRec,
      liveRules: const <(String, String)>[
        ('pvp', '1'),
        ('open', '0'),
        ('lastWipe', '1797264129'),
        ('modCount', '69'),
        ('mods', r'\StarlitLibrary;12345\BF_Monitor;storm-core'),
        ('version', '42.23.0'),
        ('description:2/2', 'Survival<LINE>Server'),
        ('description:1/2', '<H1><RGB:1,1,1>PZ '),
      ],
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame('Project Zomboid');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    final ui = UiSettings(m.settings);
    t.view
      ..physicalSize = const Size(960, 640)
      ..devicePixelRatio = 1.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 920,
          height: 600,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view.first, onClose: () {}),
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();

    expect(find.descendant(of: key('info-field:Map'), matching: find.text('Schniedelville MP')), findsOneWidget);
    expect(find.text('Friendly Fire:'), findsNothing);
    expect(find.text('PvP:'), findsOneWidget);
    expect(find.text('Whitelist:'), findsOneWidget);
    expect(find.text('Last wipe:'), findsOneWidget);
    expect(find.text('2026-12-14'), findsOneWidget);
    expect(find.text('StarlitLibrary, BF_Monitor, storm-core (+66 more)'), findsOneWidget);

    await t.tap(key('info:cvars'));
    await t.pump();
    final cvars = key('table:info-cvars');
    expect(find.descendant(of: cvars, matching: find.text('description')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('PZ Survival Server')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('description:1/2')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Server info animates spinner and fade under UiSettings.reduceMotion=true and hides spinner cleanly under MediaQuery.reduceMotion=true', (t) async {
    const cs16 = 'Counter-Strike 1.6';
    const csRow = ServerRecord(
      name: 'Info Fade Server',
      game: cs16,
      players: 10,
      max: 32,
      map: 'de_nuke',
      pingMs: 22,
      host: '198.51.100.165',
      port: 27015,
      folder: 'cstrike',
      proto: 48,
      appId: 10,
    );
    var monoMs = 1000;
    final net = _TrackedInfoNet(internet: <String, List<ServerRecord>>{cs16: <ServerRecord>[csRow]});
    final m = model(net: net, mono: () => Duration(milliseconds: monoMs));
    addTearDown(m.dispose);
    addTearDown(() => UiSettings.reduceMotion = false);
    m.chooseGame(cs16);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(800, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    LiveResult wave(String prefix, int baseSec) => LiveResult()
      ..info = csRow
      ..protocol = 48
      ..playersReceived = true
      ..players = <PlayerInfo>[
        const PlayerInfo('InfoReal1', 15, '10:00', durationSec: 600.0),
        const PlayerInfo('InfoReal2', 12, '9:00', durationSec: 540.0),
        for (var i = 0; i < 8; i++)
          PlayerInfo(
            '${prefix}_$i',
            i,
            '${(baseSec + i * 40) ~/ 60}:${'${(baseSec + i * 40) % 60}'.padLeft(2, '0')}',
            durationSec: (baseSec + i * 40).toDouble(),
          ),
      ];

    // 1. Windows SPI_GETCLIENTAREAANIMATION=0 (UiSettings.reduceMotion=true) with MediaQuery.reduceMotion=false:
    // spinner MUST mount & rotate, and fade-out MUST visibly animate over 720ms!
    UiSettings.reduceMotion = true;
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(reduceMotion: false),
        child: RehlswHost(
          child: SizedBox(
            width: 520,
            height: 600,
            child: ServerInfoWindow(model: m, ui: ui, row: m.view.first, onClose: () {}),
          ),
        ),
      ),
    );
    await t.pump();
    final trk = net.trackers.last;
    trk.emitAnswer(wave('IG1', 400), true);
    await t.pump();
    monoMs += 2000;
    trk.emitAnswer(wave('IG2', 900), true);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('info:players-spinner')), findsOneWidget);
    expect(find.text('Checking players...'), findsOneWidget);

    monoMs += 2000;
    trk.emitAnswer(wave('IG1', 1400), true);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('info:players-spinner')), findsOneWidget);
    expect(find.text('Fake players detected, filtering...'), findsOneWidget);
    expect(find.text('IG1_0 (fake)'), findsOneWidget);

    await t.pump(FakePlayerFadeTracker.totalDuration + const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('info:players-spinner')), findsNothing);
    expect(find.text('IG1_0 (fake)'), findsNothing);
    expect(find.text('8 fake players hidden (spoofed by server)'), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    // 2. Explicit Flutter MediaQuery.reduceMotion=true: spinner is omitted cleanly while status text stays visible.
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(reduceMotion: true),
        child: RehlswHost(
          child: SizedBox(
            width: 520,
            height: 600,
            child: ServerInfoWindow(model: m, ui: ui, row: m.view.first, onClose: () {}),
          ),
        ),
      ),
    );
    await t.pump();
    final trk2 = net.trackers.last;
    monoMs += 2000;
    trk2.emitAnswer(wave('IG3', 400), true);
    await t.pump();
    monoMs += 2000;
    trk2.emitAnswer(wave('IG4', 900), true);
    await t.pump();
    expect(find.text('Checking players...'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('info:players-spinner')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}

class _TrackedInfoTracker extends ServerTracker {
  _TrackedInfoTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  @override
  Future<void> start() async {}

  @override
  void now() {}

  @override
  void stop() {}

  void emitAnswer(LiveResult res, bool ok) => onAnswer?.call(res, ok);
}

class _TrackedInfoNet extends FakeNet {
  _TrackedInfoNet({super.internet});

  final List<_TrackedInfoTracker> trackers = <_TrackedInfoTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) {
    final t = _TrackedInfoTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

class _LiveRulesFakeNet extends FakeNet {
  _LiveRulesFakeNet({super.internet, required this.liveInfo, required this.liveRules});

  final ServerRecord liveInfo;
  final List<(String, String)> liveRules;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    final res = await super.live(d, host, port, qport);
    res
      ..info = liveInfo
      ..protocol = liveInfo.proto
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..rules = liveRules;
    return res;
  }
}

class _LivePlayersFakeNet extends FakeNet {
  _LivePlayersFakeNet({super.internet, required this.livePlayers});

  final List<PlayerInfo> livePlayers;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    final res = await super.live(d, host, port, qport);
    res.players = livePlayers;
    return res;
  }
}
