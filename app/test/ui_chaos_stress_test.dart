// Headless UI/UX chaos, state-machine fuzzing, hostile data, 29-language, 3-skin x 20-theme, and HiDPI layout tests.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/ui/servers/bottom_parts.dart' show FilterBand;
import 'package:rehlsw/ui/servers/export_dialog.dart' show showExportDialog;
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart'
    show ListFiles, askReplace, showAddServer, showIgnoredServers, showServerLists;
import 'package:rehlsw/ui/servers/rcon_band.dart' show RconBand;
import 'package:rehlsw/ui/servers/rcon_players_tab.dart' show buildRconPlayerContextMenu;
import 'package:rehlsw/ui/servers/rcon_workspace.dart';
import 'package:rehlsw/ui/servers/servers_window.dart' show ServersWindow;
import 'package:rehlsw/ui/servers/sources_window.dart' show showSources;
import 'package:rehlsw/ui/servers/traceroute_dialog.dart' show showTracerouteDialog;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw/web/web_layout.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show library;
import 'min_width_text_test.dart' show loadRealFonts;
import 'model_test.dart' show q3;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart';
import 'support.dart';
import 'ux/ux_world.dart' show uxEntries, uxSeams;

class _ChaosScan {
  _ChaosScan(this.game, this.listed, this.found, this.status, this.progress, this.cancelled);
  final String game;
  final ListSink? listed;
  final RowSink? found;
  final void Function(String)? status;
  final ProbeProgress? progress;
  final bool Function()? cancelled;
  final Completer<InternetResult> done = Completer<InternetResult>();
  final Completer<List<ServerRecord>> later = Completer<List<ServerRecord>>();
}

class _ChaosRequery {
  _ChaosRequery(this.game, this.eps, this.found, this.cancelled);
  final String game;
  final List<Endpoint> eps;
  final RowSink? found;
  final bool Function()? cancelled;
  final Completer<List<ServerRecord>> done = Completer<List<ServerRecord>>();
}

class _ChaosNet extends FakeNet {
  _ChaosNet({super.internet, super.answers, super.lan});

  bool manualScans = false;
  bool manualRequeries = false;
  final List<_ChaosScan> scanHandles = <_ChaosScan>[];
  final List<_ChaosRequery> requeryHandles = <_ChaosRequery>[];
  List<PlayerInfo> customPlayers = const <PlayerInfo>[];
  List<(String, String)> customRules = const <(String, String)>[];

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    if (!manualScans) {
      return super.scan(
        d,
        status: status,
        progress: progress,
        off: off,
        listed: listed,
        found: found,
        sources: sources,
        dropFakes: dropFakes,
        probeHost: probeHost,
        cancelled: cancelled,
      );
    }
    scans++;
    final h = _ChaosScan(d.name, listed, found, status, progress, cancelled);
    scanHandles.add(h);
    return h.done.future;
  }

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    if (!manualRequeries) {
      return super.requery(d, eps, progress: progress, found: found, cancelled: cancelled);
    }
    requeries++;
    final h = _ChaosRequery(d.name, eps, found, cancelled);
    requeryHandles.add(h);
    return h.done.future;
  }

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    lives.add('$host:$port');
    final info = answers['$host:$port'];
    final r = LiveResult()..info = info;
    if (info != null) {
      r.playersReceived = true;
      r.players = customPlayers.isNotEmpty
          ? customPlayers
          : const <PlayerInfo>[PlayerInfo('Alpha', 12, '10'), PlayerInfo('Beta', 7, '5')];
      r.rules = customRules.isNotEmpty
          ? customRules
          : <(String, String)>[('sv_hostname', info.name), ('timelimit', '20'), ...moreRules];
    }
    return r;
  }
}

class _ErrorCollector {
  final List<String> errors = <String>[];
  FlutterExceptionHandler? _prev;
  void Function(String)? _prevLog;

  void start() {
    _prev = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      final stack = details.stack?.toString().split('\n').take(4).join(' | ') ?? '';
      errors.add('$msg${stack.isEmpty ? '' : ' :: $stack'}');
    };
    _prevLog = BoundLog.sink;
    BoundLog.sink = (line) {
      errors.add('BoundLog: $line');
    };
  }

  void drain(WidgetTester t, String tag) {
    for (var i = 0; i < 8; i++) {
      final e = t.takeException();
      if (e == null) break;
      errors.add('[$tag] $e');
    }
  }

  Future<void> run(Future<void> Function() body) async {
    start();
    try {
      await body();
    } finally {
      stop();
    }
  }

  void stop() {
    if (_prev != null) {
      FlutterError.onError = _prev;
      _prev = null;
    }
    BoundLog.sink = _prevLog;
    _prevLog = null;
  }
}

class _RecordingListFiles extends ListFiles {
  _RecordingListFiles({this.existing = const <String>{}}) : super(r'C:\Temp');
  final Set<String> existing;
  final List<(String, String)> writes = <(String, String)>[];

  @override
  Uint8List? read(String path) => null;

  @override
  bool exists(String path) => existing.contains(path);

  @override
  String? write(String path, String text) {
    writes.add((path, text));
    return null;
  }
}

List<String> _onlineGameNames(int count) {
  final out = <String>[];
  for (final g in catalog.games) {
    if (g.onlineSource.isNotEmpty && isListedGame(g)) {
      out.add(g.name);
      if (out.length >= count) break;
    }
  }
  return out;
}

void main() {
  final langDir = Directory.systemTemp.createTempSync('rehlsw-chaos-lang');
  final langs = Lang.files(const plat.IoFs(), '../data', langDir.path);
  final allLangKeys = <String>[for (final l in langs.available()) l.key];

  setUpAll(() async {
    await loadFonts();
    await loadRealFonts();
  });

  tearDownAll(() {
    Lang.use('English', const {});
    try {
      langDir.deleteSync(recursive: true);
    } on Object {
      // ignore temp cleanup failure
    }
  });

  testWidgets('chaos: rapid 15-game switch, refresh/stop/quick/tab spam, late stream isolation', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    final games = _onlineGameNames(15);
    expect(games.length, 15);

    final net = _ChaosNet(
      lan: <ServerRecord>[rec('LAN One', '192.168.1.50', 27960, game: games.first, ping: 2)],
    )
      ..manualScans = true
      ..manualRequeries = true;

    final m = model(net: net);
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setInfo(true);
    m.lists.add(m.lists.current, <ListEntry>[
      ListEntry(game: games.first, host: '198.51.100.99', port: 27960, title: 'Fav One'),
    ]);
    m.history.record(games.first, '198.51.100.98', 27960, 0, 'Hist One');

    final collector = _ErrorCollector();
    await collector.run(() async {
      await pumpApp(
        t,
        m,
        ui: ui,
        library: library(entries: uxEntries()),
        rconOpen: (h, p, pw, s, {user = ''}) => FakeRcon(pw, 'Q3'),
      );
      await t.pump();

      for (var i = 0; i < games.length; i++) {
        final g = games[i];
        m.chooseGame(g);
        await t.pump(const Duration(milliseconds: 20));
        final scan = net.scanHandles.isNotEmpty ? net.scanHandles.last : null;
        if (scan != null && scan.game == g) {
          final r1 = rec('Row-$i-A', '198.51.${100 + i}.1', 27015 + i, game: g, ping: 15 + i);
          final r2 = rec('Row-$i-B', '198.51.${100 + i}.2', 27015 + i, game: g, ping: 25 + i);
          scan.listed?.call(<ServerRecord>[r1.copyWith(pingMs: 0), r2.copyWith(pingMs: 0)]);
          scan.found?.call(r1);
          scan.progress?.call(2, 1);
        }
        if (i % 3 == 0) {
          m.stopRefresh();
          await t.pump(const Duration(milliseconds: 10));
          unawaited(m.quickRefresh());
          await t.pump(const Duration(milliseconds: 10));
          m.stopRefresh();
          await t.pump(const Duration(milliseconds: 10));
          unawaited(m.refreshAll());
          await t.pump(const Duration(milliseconds: 10));
        }
        if (i % 4 == 0) {
          m.setTab(ServersTab.lists);
          await t.pump(const Duration(milliseconds: 10));
          m.setTab(ServersTab.history);
          await t.pump(const Duration(milliseconds: 10));
          m.setTab(ServersTab.lan);
          await t.pump(const Duration(milliseconds: 10));
          m.setTab(ServersTab.internet);
          await t.pump(const Duration(milliseconds: 10));
        }
        collector.drain(t, 'game-cycle-$i');
      }

      final finalGame = games.last;
      m.chooseGame(finalGame);
      await t.pump(const Duration(milliseconds: 20));
      if (!m.scanning) {
        unawaited(m.refreshAll());
        await t.pump(const Duration(milliseconds: 20));
      }
      final activeScan = net.scanHandles.last;
      final finalRow = rec('Final-Only', '203.0.113.200', 27960, game: finalGame, ping: 12);
      activeScan.found?.call(finalRow);
      activeScan.done.complete(InternetResult(<ServerRecord>[finalRow]));
      await t.pump(const Duration(milliseconds: 300));

      // Fire late emissions, completions, and follow-ups from ALL abandoned earlier scans.
      for (var i = 0; i < net.scanHandles.length - 1; i++) {
        final old = net.scanHandles[i];
        if (!old.done.isCompleted) {
          final leak = rec('LEAK-$i', '192.0.2.${i + 1}', 27000 + i, game: old.game, ping: 9);
          old.listed?.call(<ServerRecord>[leak]);
          old.found?.call(leak);
          old.status?.call('STALE STATUS $i');
          old.progress?.call(99, 99);
          old.done.complete(InternetResult(<ServerRecord>[leak], later: old.later.future));
        }
        if (!old.later.isCompleted) {
          old.later.complete(<ServerRecord>[rec('LEAK-LATER-$i', '192.0.2.${i + 1}', 27000 + i, game: old.game, ping: 9)]);
        }
      }
      for (final rq in net.requeryHandles) {
        if (!rq.done.isCompleted) {
          rq.done.complete(const <ServerRecord>[]);
        }
      }
      await t.pump(const Duration(milliseconds: 600));
      collector.drain(t, 'after-late-scans');
    });

    final finalGame = games.last;
    expect(m.tab, ServersTab.internet);
    expect(m.game, finalGame);
    expect(m.scanning, isFalse);
    expect(m.view.map((r) => r.rec.name), contains('Final-Only'));
    expect(m.view.any((r) => r.rec.name.startsWith('LEAK-') || r.rec.game != finalGame), isFalse);

    await collector.run(() async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
      collector.drain(t, 'teardown');
    });
    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));
  });

  testWidgets('chaos: alternating notice transitions A->B->A->C within 200ms never cause duplicate AnimatedSwitcher keys', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    final m = model(net: FakeNet());
    final ui = UiSettings(m.settings);
    final collector = _ErrorCollector();
    await collector.run(() async {
      await pumpApp(t, m, ui: ui, library: library(entries: uxEntries()));
      await t.pump();

      const notes = <String>['Choose a server first.', '', 'Choose a server first.', 'Copied 1.2.3.4:27960', '', 'Another notice'];
      for (final n in notes) {
        m.note = n;
        m.noteOnly();
        await t.pump(const Duration(milliseconds: 35));
        collector.drain(t, 'note-$n');
      }
      await t.pump(const Duration(milliseconds: 300));
      collector.drain(t, 'note-settle');
    });
    expect(noticeText(t), contains('Another notice'));

    await collector.run(() async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
    });
    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));
  });

  testWidgets('chaos: filter spam, hostile regex/unicode text, debounced FilterTyping race & post-dispose guard', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    final rows = <ServerRecord>[
      for (var i = 0; i < 2200; i++)
        rec(
          i.isEven ? 'Arena #$i [EU] (FFA)' : 'BotBox $i ^1Red',
          '198.51.${(i ~/ 250) + 1}.${(i % 250) + 1}',
          27960,
          players: i % 17,
          max: 16,
          bots: i % 5,
          ping: i % 11 == 0 ? 0 : (10 + i % 240),
          map: 'q3dm${i % 20}',
          password: i % 7 == 0,
        ),
    ];
    final net = FakeNet(internet: <String, List<ServerRecord>>{
      q3: rows,
      'Unreal Tournament': <ServerRecord>[rec('UT One', '203.0.113.1', 7777, game: 'Unreal Tournament', ping: 20)],
    });
    final m = model(net: net);
    final ui = UiSettings(m.settings)..setFilters(true);
    m.chooseGame(q3);

    await pumpApp(t, m, ui: ui, library: library(entries: uxEntries()));
    await t.pump(const Duration(milliseconds: 100));
    expect(m.sourceLength, greaterThanOrEqualTo(2000));
    final nameField = find.descendant(of: find.byKey(const ValueKey<String>('filter:name')), matching: find.byType(EditableText));
    final mapField = find.descendant(of: find.byKey(const ValueKey<String>('filter:map')), matching: find.byType(EditableText));
    expect(nameField, findsOneWidget);
    expect(mapField, findsOneWidget);

    final collector = _ErrorCollector();
    await collector.run(() async {
      const hostileFilters = <String>[
        r'[a-z+(.*)?\^$|{}',
        '(((((****++++????',
        'a\u0000b\u202Ec\r\n\t',
        '🚀🔥💀中文РусскийΕλληνικά',
        '../../../../etc/passwd',
        'SELECT * FROM servers; DROP TABLE --',
        '',
      ];
      for (var i = 0; i < hostileFilters.length; i++) {
        final s = hostileFilters[i];
        m.setFilters(
          name: s,
          map: s,
          notFull: i.isEven,
          minPlayers: i % 3 == 0 ? 1 : null,
          clearMinPlayers: i % 3 != 0,
          noPassword: i % 2 == 1,
          noBots: i % 3 == 1,
          latency: latencyChoices[i % latencyChoices.length].$2,
          fake: i.isEven,
          dead: i.isOdd,
        );
        await t.pump(const Duration(milliseconds: 15));
        collector.drain(t, 'filter-spam-$i');
      }

      // 1. Debounced edit + collapsing Filters + switching game in the same turn must NOT overwrite new game's filter.
      await t.enterText(nameField, 'stale-q3-filter');
      ui.setFilters(false);
      m.chooseGame('Unreal Tournament');
      await t.pump(const Duration(milliseconds: 250));
      collector.drain(t, 'debounced-game-switch');
    });
    expect(m.game, 'Unreal Tournament');
    expect(m.fName, isEmpty);

    // 2. Post-dispose setFilters must be a safe no-op (never mutate settings or notify).
    await collector.run(() async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
      final iniBefore = m.settings.ini.toString();
      m.setFilters(name: 'after-dispose', map: 'after-dispose');
      expect(m.settings.ini.toString(), iniBefore);
      collector.drain(t, 'post-dispose');
    });
    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));
  });

  testWidgets('chaos: sort spam across all 13 columns, empty/dead/offline double-click connect', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    final deadRow = rec('Dead Server', '198.51.100.1', 27960, players: 0, max: 0, ping: 0);
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[deadRow, rec('Live Server', '198.51.100.2', 27960, players: 5, max: 16, ping: 32)],
      },
      lan: <ServerRecord>[rec('LAN Dead', '192.168.1.9', 27960, ping: 0)],
    );
    final m = model(net: net);
    final ui = UiSettings(m.settings);
    for (final col in UiSettings.optionalColumns) {
      ui.setOptionalColumnShown(col, true);
    }

    final collector = _ErrorCollector();
    final launcher = FakeLauncher();
    await collector.run(() async {
      await pumpApp(t, m, ui: ui, launcher: launcher, library: library(entries: uxEntries()));
      await t.pump();

      final connectBtn = find.byKey(const ValueKey<String>('button:connect'));
      await t.tap(connectBtn);
      await t.pump(const Duration(milliseconds: 20));
      await t.tap(connectBtn);
      await t.pump(const Duration(milliseconds: 20));

      m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 50));
      m.internetList!.rows.first.silent(at: m.now(), mono: m.mono());
      m.rowsTouched();
      await t.pump();

      for (final tab in ServersTab.values) {
        m.setTab(tab);
        await t.pump(const Duration(milliseconds: 20));
        for (final col in sortColumns) {
          m.sortBy(col);
          await t.pump();
          m.sortBy(col);
          await t.pump();
        }
        if (m.view.isNotEmpty) {
          m.select(m.view.first);
          await t.pump();
          await t.tap(connectBtn);
          await t.pump(const Duration(milliseconds: 30));
          await t.tap(connectBtn);
          await t.pump(const Duration(milliseconds: 50));
        }
        collector.drain(t, 'sort-connect-${tab.name}');
      }

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
      collector.drain(t, 'teardown');
    });
    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));
  });

  testWidgets('chaos: singleton dialog guards, skin switch mid-dialog, askReplace unmounted guard, stale enterAddress & RCON drift', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    // 1. UiSettings.infoSize rejects NaN / Infinity / out-of-range values.
    final badSettings = plat.Settings();
    final badUi = UiSettings(badSettings);
    for (final raw in const <String>['NaN,NaN', 'Infinity,600', '-Infinity,600', 'NaN,500', '100,100']) {
      badSettings.set('win.info.size', raw);
      expect(badUi.infoSize, const Size(468, 578), reason: 'infoSize must ignore $raw');
    }

    // 2. Singleton dialogs never stack duplicates on repeated invocation.
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Server Alpha', '198.51.100.10', 27960, players: 4, max: 16, ping: 20),
          rec('Server Beta', '198.51.100.11', 27960, players: 8, max: 16, ping: 35),
        ],
      },
    );
    final m = model(net: net);
    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(true)
      ..setRcon(true);
    m.chooseGame(q3);

    final collector = _ErrorCollector();
    await collector.run(() async {
      await pumpApp(
        t,
        m,
        ui: ui,
        library: library(entries: uxEntries()),
        rconOpen: (h, p, pw, s, {user = ''}) => FakeRcon(pw, 'Q3'),
      );
      await t.pump(const Duration(milliseconds: 100));
      m.select(m.view.first);
      await t.pump();

      final ctx = t.element(find.byType(ServersWindow).first);

      // Call each singleton opener twice and assert cardinality == 1.
      showAddServer(ctx, m);
      showAddServer(ctx, m);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:Add a server')), findsOneWidget);

      showSources(ctx, m);
      showSources(ctx, m);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('sources-window')), findsOneWidget);

      unawaited(showTracerouteDialog(ctx, initialHost: '198.51.100.10'));
      unawaited(showTracerouteDialog(ctx, initialHost: '198.51.100.10'));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:traceroute')), findsOneWidget);

      showExportDialog(ctx, model: m, listName: 'Quake 3 Arena', rows: m.view);
      showExportDialog(ctx, model: m, listName: 'Quake 3 Arena', rows: m.view);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:Export "Quake 3 Arena"')), findsOneWidget);

      unawaited(showServerLists(ctx, m, null));
      unawaited(showServerLists(ctx, m, null));
      await t.pump();
      unawaited(showIgnoredServers(ctx, m));
      unawaited(showIgnoredServers(ctx, m));
      await t.pump();

      // Switch through all 3 skins while dialogs and all 3 bands are open.
      for (final skin in const <String>['reHLSW Retro', '2003', 'reHLSW']) {
        ui.setSkin(skin);
        await t.pump(const Duration(milliseconds: 50));
        collector.drain(t, 'skin-switch-$skin');
      }

      // Close all dialogs via Escape.
      for (var i = 0; i < 10; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump(const Duration(milliseconds: 25));
      }
      collector.drain(t, 'esc-close');

      // Verify Retro Exit is disabled when WindowViews.instance.exitApp is null (tapping it leaves menu open).
      final prevExit = WindowViews.instance.exitApp;
      WindowViews.instance.exitApp = null;
      ui.setSkin('reHLSW Retro');
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('win-menu:reHLSW')));
      await t.pump();
      final exitFinder = find.text('Exit');
      expect(exitFinder, findsOneWidget);
      await t.tap(exitFinder);
      await t.pump();
      // Disabled menu entry does not dismiss the popup menu.
      expect(find.text('Exit'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      WindowViews.instance.exitApp = prevExit;

      // 3a. Stale enterAddress port probe must abort if user navigates away while findPort is pending.
      net.probeHold = Completer<void>();
      final staleFuture = m.enterAddress('slow.example');
      await t.pump(const Duration(milliseconds: 20));
      m.setTab(ServersTab.history);
      await t.pump();
      net.probeHold!.complete();
      net.probeHold = null;
      final entered = await staleFuture;
      expect(entered, isFalse);
      expect(m.tab, ServersTab.history);

      // 3b. Stale enterAddress port probe must also abort when a list is imported mid-probe.
      net.probeHold = Completer<void>();
      final importRaceFuture = m.enterAddress('slow2.example');
      await t.pump(const Duration(milliseconds: 20));
      m.importBytes('clan.txt', Uint8List.fromList('198.51.100.77:27960\n'.codeUnits));
      net.probeHold!.complete();
      net.probeHold = null;
      expect(await importRaceFuture, isFalse);

      // 3c. Competing enterAddress submissions: first must abort when a second supersedes it.
      net.probeHold = Completer<void>();
      final firstAddr = m.enterAddress('first.example');
      await t.pump(const Duration(milliseconds: 20));
      final secondAddr = m.enterAddress('198.51.100.88:27960');
      net.probeHold!.complete();
      net.probeHold = null;
      expect(await firstAddr, isFalse);
      expect(await secondAddr, isTrue);

      // 4a. askReplace when opener unmounts DURING confirmation dialog must NOT overwrite an existing file.
      final fakeFiles = _RecordingListFiles(existing: const <String>{r'C:\Temp\exists.txt'});
      var showOpener = true;
      late StateSetter setOpener;
      late BuildContext openerCtx;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => StatefulBuilder(
                    builder: (_, setLocal) {
                      setOpener = setLocal;
                      return showOpener
                          ? Builder(
                              builder: (c) {
                                openerCtx = c;
                                return const SizedBox(width: 40, height: 40);
                              },
                            )
                          : const SizedBox.shrink();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      askReplace(openerCtx, fakeFiles, r'C:\Temp\exists.txt', () {
        fakeFiles.write(r'C:\Temp\exists.txt', 'OVERWRITTEN_DURING');
      });
      await t.pump();
      // Unmount opener BEFORE clicking Replace!
      setOpener(() => showOpener = false);
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Replace')));
      await t.pump();
      expect(fakeFiles.writes, isEmpty);

      // 4b. askReplace on an already-unmounted BuildContext must NOT overwrite an existing file.
      askReplace(openerCtx, fakeFiles, r'C:\Temp\exists.txt', () {
        fakeFiles.write(r'C:\Temp\exists.txt', 'OVERWRITTEN_UNMOUNTED');
      });
      expect(fakeFiles.writes, isEmpty);

      // 4c. FilterBand didUpdateWidget swaps model cleanly without leaking edits to the old model.
      final mA = model(net: net);
      final mB = model(net: net);
      var activeModel = mA;
      late StateSetter setBandModel;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: StatefulBuilder(
              builder: (_, setLocal) {
                setBandModel = setLocal;
                return SizedBox(width: 900, height: 180, child: FilterBand(model: activeModel, height: 180));
              },
            ),
          ),
        ),
      );
      await t.pump();
      setBandModel(() => activeModel = mB);
      await t.pump();
      mA.dispose();
      await t.pump();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      mB.dispose();

      // 4d. Unmounting ServersWindow while the in-window Games overlay is open must NOT call setState inside dispose().
      final mGames = model(net: net);
      final uiGames = UiSettings(mGames.settings)..setSkin('reHLSW');
      await pumpApp(t, mGames, ui: uiGames, size: const Size(1280, 720), library: library(entries: uxEntries()));
      await t.tap(find.byKey(const ValueKey<String>('nav:Games')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('games-window')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      collector.drain(t, 'unmount-with-games-overlay');
      mGames.dispose();

      m.dispose();
    });
    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));

    // 5a. RCON confirmation target drift (RconWorkspace Kick + Kick with reason + OldRconBand under 2003 skin).
    final r1 = ListRow(rec('Rcon One', '198.51.100.20', 27960), query: const Endpoint('198.51.100.20', 27960));
    final r2 = ListRow(rec('Rcon Two', '198.51.100.21', 27960), query: const Endpoint('198.51.100.21', 27960));
    final links = <String, FakeRcon>{};
    final rconCtl = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (h, p, pw, set, {user = ''}) {
        final link = FakeRcon(pw, 'Q3');
        links['$h:$p'] = link;
        return link;
      },
    );
    addTearDown(rconCtl.dispose);
    rconCtl
      ..follow(r1)
      ..password = 'secret';
    await rconCtl.connect();

    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: UiSettings.memory(),
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => SizedBox(
                  width: 900,
                  height: 360,
                  child: RconWorkspace(controller: rconCtl),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    // Switch to Players tab (FakeRcon.status provides Ben & Hex), select Ben, tap Kick to open confirmation dialog.
    await t.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
    await t.pump();
    await t.tap(find.text('Ben').first);
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await t.pump();
    // Switch RCON controller to Server 2 BEFORE confirming!
    rconCtl
      ..follow(r2)
      ..password = 'secret';
    await rconCtl.connect();
    await rconCtl.loadPlayers();
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Kick')));
    await t.pump();
    expect(links['198.51.100.21:27960']?.sent.where((c) => c.contains('kick')), isEmpty);

    // 5b. Kick with reason context menu target drift must ALSO block kick on Server 2.
    rconCtl
      ..follow(r1)
      ..password = 'secret';
    await rconCtl.connect();
    await rconCtl.loadPlayers();
    await t.pump();
    final wsCtx = t.element(find.byType(RconWorkspace));
    final menu = buildRconPlayerContextMenu(
      context: wsCtx,
      controller: rconCtl,
      selected: <RconPlayer>[rconCtl.players.first],
      ask: (_, _, _) async => true,
      onConnectServer: null,
    );
    final kickReasonEntry = menu.firstWhere((e) => e.key == const ValueKey<String>('rcon-menu:kick-reason'));
    kickReasonEntry.onTap!();
    await t.pump();
    // Switch to Server 2 before submitting the reason dialog!
    rconCtl
      ..follow(r2)
      ..password = 'secret';
    await rconCtl.connect();
    await rconCtl.loadPlayers();
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Kick')));
    await t.pump();
    expect(links['198.51.100.21:27960']?.sent.where((c) => c.contains('kick')), isEmpty);

    // 5c. Old-look RCON band (2003 skin) confirmation target drift must ALSO block kick on Server 2.
    final oldUi = UiSettings.memory()..setSkin('2003');
    rconCtl
      ..follow(r1)
      ..password = 'secret';
    await rconCtl.connect();
    await rconCtl.loadPlayers();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: oldUi,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => SizedBox(
                  width: 900,
                  height: 360,
                  child: RconBand(controller: rconCtl, height: 360, onResize: (_) {}),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
    await t.pump();
    await t.tap(find.text('Ben').first);
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await t.pump();
    rconCtl
      ..follow(r2)
      ..password = 'secret';
    await rconCtl.connect();
    await rconCtl.loadPlayers();
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Kick')));
    await t.pump();
    expect(links['198.51.100.21:27960']?.sent.where((c) => c.contains('kick')), isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('chaos: hostile UI strings, negative/overflow player counts, path traversal map, 2000 CVARs across all 3 skins', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    // Canonical hostile player count formatting checks.
    expect(playersText(rec('H', '1.2.3.4', 27960, players: -1, bots: 999, max: 0)), '0 (999) / 0');
    expect(playersText(rec('H', '1.2.3.4', 27960, players: -1, bots: 0, max: -5)), '0 / 0');
    expect(playersText(rec('H', '1.2.3.4', 27960, players: 255, bots: -3, max: 32)), '255 / 32');
    expect(playersText(rec('H', '1.2.3.4', 27960, players: 8, bots: 9, max: 32)), '8 (17) / 32');
    expect(playersText(rec('H', '1.2.3.4', 27960, players: 20, bots: 5, max: 32)), '15 (20) / 32');

    final long2kb = List<String>.filled(256, '^1A^2B^3C\u202E\x00').join();
    final hostile1 = ServerRecord(
      name: long2kb,
      game: q3,
      players: -1,
      max: 0,
      bots: 999,
      map: '../../etc/passwd',
      mode: '^1^2\u202E\x00${'M' * 400}',
      version: '\u202E\x00${'9' * 300}',
      pingMs: -50,
      host: '198.51.100.1',
      port: 27960,
      region: '../../bad',
      folder: '../../evil',
      password: true,
    );
    const hostile2 = ServerRecord(
      name: '\u202EesreveR\x00\r\n\t^7^0^9',
      game: q3,
      players: 255,
      max: 32,
      bots: -3,
      map: r'..\..\Windows\System32\cmd.exe',
      mode: '',
      version: '',
      pingMs: 999999,
      host: '198.51.100.2',
      port: 27960,
      region: '',
      folder: '',
    );

    expect(sanitizeMapshotSegment('../../etc/passwd'), isNot(contains('..')));
    expect(sanitizeMapshotSegment('../../etc/passwd'), isNot(contains('/')));
    expect(sanitizeMapshotSegment(r'..\..\Windows\System32\cmd.exe'), isNot(contains(r'\')));

    final cvars2000 = <(String, String)>[
      for (var i = 0; i < 2000; i++) ('cvar_${i.toString().padLeft(4, '0')}', '^1val_$i\u202E\x00${i % 50 == 0 ? 'X' * 200 : ''}'),
    ];
    final players200 = <PlayerInfo>[
      for (var i = 0; i < 200; i++) PlayerInfo('^${i % 8}Player_$i\u202E\x00${i % 20 == 0 ? 'Z' * 120 : ''}', i - 50, '${i * 3}'),
    ];

    final net = _ChaosNet(
      internet: <String, List<ServerRecord>>{q3: <ServerRecord>[hostile1, hostile2]},
      answers: <String, ServerRecord>{
        '198.51.100.1:27960': hostile1,
        '198.51.100.2:27960': hostile2,
      },
    )
      ..customRules = cvars2000
      ..customPlayers = players200;

    final collector = _ErrorCollector();
    await collector.run(() async {
      for (final skin in const <String>['reHLSW', 'reHLSW Retro', '2003']) {
        final m = model(net: net);
        final ui = UiSettings(m.settings)
          ..setSkin(skin)
          ..setInfo(true)
          ..setFilters(true)
          ..setInfoCvars(true);
        for (final col in UiSettings.optionalColumns) {
          ui.setOptionalColumnShown(col, true);
        }
        m
          ..setFilters(fake: false, dead: false)
          ..chooseGame(q3);

        await pumpApp(t, m, ui: ui, size: const Size(1280, 720), library: library(entries: uxEntries()));
        await t.pump(const Duration(milliseconds: 120));
        expect(m.view.map((e) => e.row.players).toSet(), containsAll(<String>['0 (999) / 0', '255 / 32']));
        m.select(m.view.first);
        await t.pump(const Duration(milliseconds: 120));
        m.select(m.view.last);
        await t.pump(const Duration(milliseconds: 120));

        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Skin(
              ui: ui,
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Center(
                      child: SizedBox(
                        width: ui.infoSize.width + UiSettings.infoCvarsWidth,
                        height: ui.infoSize.height,
                        child: ServerInfoWindow(
                          model: m,
                          ui: ui,
                          row: m.view.first,
                          onClose: () {},
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 120));
        collector.drain(t, 'hostile-$skin');

        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
        m.dispose();
      }
    });

    expect(collector.errors, isEmpty, reason: collector.errors.join('\n'));
  });

  testWidgets('matrix: 29 languages x 3 skins x window sizes x HiDPI on Servers, Settings, and Mobile/Tablet shells', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);
    addTearDown(() => Lang.use('English', const {}));

    expect(allLangKeys.length, 29, reason: 'Expected English + 28 shipped languages');

    final net = _ChaosNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Frag Arena EU', '198.51.100.10', 27960, players: 8, max: 16, ping: 22),
          rec('Rail Only US', '198.51.100.11', 27960, players: 12, max: 16, ping: 88, password: true),
        ],
      },
      answers: <String, ServerRecord>{
        '198.51.100.10:27960': rec('Frag Arena EU', '198.51.100.10', 27960, players: 8, max: 16, ping: 22),
      },
    );
    final m = model(net: net);
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setInfo(true);
    m.chooseGame(q3);

    final collector = _ErrorCollector();
    await collector.run(() async {
      await pumpApp(
        t,
        m,
        ui: ui,
        size: const Size(1024, 700),
        library: library(entries: uxEntries()),
        rconOpen: (h, p, pw, s, {user = ''}) => FakeRcon(pw, 'Q3'),
      );
      await t.pump(const Duration(milliseconds: 100));
      m.select(m.view.first);
      await t.pump();

      const skins = <String>['reHLSW', 'reHLSW Retro', '2003'];
      const sizes = <Size>[Size(800, 600), Size(1024, 700), Size(1280, 720), Size(1920, 1080)];
      const dprs = <double>[1.0, 1.25, 1.5, 2.0];

      for (var li = 0; li < allLangKeys.length; li++) {
        final langKey = allLangKeys[li];
        Lang.load(langs, langKey);
        final sz = sizes[li % sizes.length];
        final dpr = dprs[li % dprs.length];
        t.view.devicePixelRatio = dpr;
        t.view.physicalSize = Size(sz.width * dpr, sz.height * dpr);
        for (final skin in skins) {
          ui.setSkin(skin);
          await t.pump();
          collector.drain(t, 'servers|$langKey|$skin|${sz.width.toInt()}x${sz.height.toInt()}@${dpr}x');
        }
        t.view.devicePixelRatio = 1.0;
        t.view.physicalSize = const Size(800, 600);
        for (final skin in skins) {
          ui.setSkin(skin);
          await t.pump();
          collector.drain(t, 'servers-800x600|$langKey|$skin');
        }
      }

      // All 29 languages on SettingsWindow across all 3 skins and all 3 tabs + Masters non-Steam Wrap & Games Installed width check.
      final settingsCtl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        library: library(entries: uxEntries()),
      );
      addTearDown(settingsCtl.dispose);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListenableBuilder(
            listenable: ui,
            builder: (_, _) => Skin(
              ui: ui,
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Center(
                      child: SizedBox(
                        width: SettingsWindow.visibleSizeFor(ui).width,
                        height: SettingsWindow.visibleSizeFor(ui).height,
                        child: SettingsWindow(ctl: settingsCtl, iconOf: (_) => 'quake3', onClose: () {}),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      t.view.devicePixelRatio = 1.25;
      t.view.physicalSize = const Size(1280 * 1.25, 720 * 1.25);
      // Select non-Steam Quake 3 on Masters so Apply / Default / Check connection Wrap is exercised.
      settingsCtl.selectMasterByKey('quake3');
      for (final langKey in allLangKeys) {
        Lang.load(langs, langKey);
        for (final skin in skins) {
          ui.setSkin(skin);
          for (final tab in SettingsTab.shown) {
            settingsCtl.tab = tab;
            await t.pump();
            collector.drain(t, 'settings|$langKey|$skin|${tab.name}');
            if (tab == SettingsTab.masters) {
              // Verify Check connection button stays visible inside the Settings window!
              final winRect = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
              final checkRect = t.getRect(find.byKey(const ValueKey<String>('settings:masters-test')));
              expect(checkRect.right, lessThanOrEqualTo(winRect.right + 1), reason: 'Check connection clipped in $langKey/$skin');
            } else if (tab == SettingsTab.games && langKey == 'German' && skin == 'reHLSW') {
              // Verify sorted Games Installed header keeps its German translation ("Installiert ^"/"v") instead of English.
              settingsCtl.sortSupported(2);
              await t.pump();
              expect(find.textContaining('Installiert'), findsWidgets);
              expect(find.text('Installed ^'), findsNothing);
              expect(find.text('Installed v'), findsNothing);
              settingsCtl.sortSupported(0);
              await t.pump();
            }
          }
        }
      }

      // Responsive Web Lite Mobile (390x844) and Tablet (820x1024) shells across worst-case long languages.
      for (final (vp, sz) in const <(WebViewport, Size)>[
        (WebViewport.mobile, Size(390, 844)),
        (WebViewport.tablet, Size(820, 1024)),
      ]) {
        t.view.devicePixelRatio = 2.0;
        t.view.physicalSize = Size(sz.width * 2.0, sz.height * 2.0);
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: WebLayoutScope(
              viewport: vp,
              child: Skin(
                ui: ui,
                child: Overlay(
                  initialEntries: <OverlayEntry>[
                    OverlayEntry(
                      builder: (_) => ServersWindow(
                        model: m,
                        ui: ui,
                        launcher: FakeLauncher(),
                        store: MemStore(),
                        hasGames: false,
                        webLite: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final langKey in const <String>['English', 'German', 'Russian', 'Greek', 'Portuguese', 'zh_cn']) {
          Lang.load(langs, langKey);
          await t.pump();
          collector.drain(t, 'web-${vp.name}|$langKey');
        }
      }

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
    });
    if (collector.errors.isNotEmpty) {
      final unique = collector.errors.toSet().toList();
      // ignore: avoid_print
      print('MATRIX ERRORS (${collector.errors.length} total, ${unique.length} unique):\n${unique.take(40).join('\n')}');
    }
    expect(collector.errors, isEmpty, reason: 'Found ${collector.errors.length} layout/runtime errors');
  });

  testWidgets('matrix: 3 skins x all 20 curated themes (+ defaults) x 4 sizes x 4 HiDPI DPRs', (t) async {
    final fx = <String>[], log = <String>[];
    uxSeams(t, fx, log);
    addTearDown(t.view.reset);

    final net = _ChaosNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Theme Arena', '198.51.100.10', 27960, players: 6, max: 16, ping: 18),
        ],
      },
      answers: <String, ServerRecord>{
        '198.51.100.10:27960': rec('Theme Arena', '198.51.100.10', 27960, players: 6, max: 16, ping: 18),
      },
    );
    final m = model(net: net);
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setInfo(true)
      ..setRcon(true);
    m.chooseGame(q3);

    final collector = _ErrorCollector();
    var comboCount = 0;
    await collector.run(() async {
      await pumpApp(
        t,
        m,
        ui: ui,
        size: const Size(1280, 720),
        library: library(entries: uxEntries()),
        rconOpen: (h, p, pw, s, {user = ''}) => FakeRcon(pw, 'Q3'),
      );
      await t.pump(const Duration(milliseconds: 100));
      m.select(m.view.first);
      await t.pump();

      const sizes = <Size>[Size(800, 600), Size(1024, 700), Size(1280, 720), Size(1920, 1080)];
      const dprs = <double>[1.0, 1.25, 1.5, 2.0];

      for (final skinDef in plat.Skins.all) {
        ui.setSkin(skinDef.name);
        for (var ti = 0; ti < skinDef.themes.length; ti++) {
          final themeName = skinDef.themes[ti];
          ui.setTheme(themeName);
          final sz = sizes[comboCount % sizes.length];
          final dpr = dprs[(comboCount ~/ sizes.length) % dprs.length];
          t.view.devicePixelRatio = dpr;
          t.view.physicalSize = Size(sz.width * dpr, sz.height * dpr);
          await t.pump();
          collector.drain(t, 'theme|${skinDef.name}|$themeName|${sz.width.toInt()}x${sz.height.toInt()}@${dpr}x');
          comboCount++;
        }
      }

      // Every single size x DPR combination explicitly on all 3 skins (3 x 4 x 4 = 48 combos) plus zoomStep +4.
      for (final skinDef in plat.Skins.all) {
        ui.setSkin(skinDef.name);
        for (final sz in sizes) {
          for (final dpr in dprs) {
            t.view.devicePixelRatio = dpr;
            t.view.physicalSize = Size(sz.width * dpr, sz.height * dpr);
            await t.pump();
            collector.drain(t, 'hidpi|${skinDef.name}|${sz.width.toInt()}x${sz.height.toInt()}@${dpr}x');
          }
        }
        m.settings.zoomStep = 4;
        t.view.devicePixelRatio = 1.5;
        t.view.physicalSize = const Size(1024 * 1.5, 700 * 1.5);
        await t.pump();
        collector.drain(t, 'zoom+4|${skinDef.name}');
        m.settings.zoomStep = 0;
      }

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      m.dispose();
    });
    expect(comboCount, greaterThanOrEqualTo(65));
    if (collector.errors.isNotEmpty) {
      final unique = collector.errors.toSet().toList();
      // ignore: avoid_print
      print('THEME/HIDPI ERRORS (${collector.errors.length} total, ${unique.length} unique):\n${unique.take(40).join('\n')}');
    }
    expect(collector.errors, isEmpty, reason: 'Found ${collector.errors.length} theme/HiDPI errors');
  });
}
