import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show NeverDl;
import 'support.dart';

class _BlockingRconLink implements RconLink {
  _BlockingRconLink(this.connectCompleter);

  final Completer<String> connectCompleter;
  bool closed = false;
  int closeCount = 0;

  @override
  String get protocol => 'Q3';
  @override
  bool get hasKickChange => false;
  @override
  bool get canLog => false;
  @override
  void Function(String dir, String text)? traffic;

  @override
  Future<String> connect() => connectCompleter.future;
  @override
  Future<String> exec(String command) async => '';
  @override
  Future<String> version() async => '';
  @override
  Future<List<RconPlayer>> players() async => const <RconPlayer>[];
  @override
  Future<List<(String, String)>> mapFiles() async => const <(String, String)>[];
  @override
  Future<List<RconBan>> bans() async => const <RconBan>[];
  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) async => '';
  @override
  Future<String> say(String text) async => '';
  @override
  Future<String> ban(RconPlayer p, int minutes) async => '';
  @override
  Future<String> unban(RconBan b) async => '';
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) async => '';
  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async => '';
  @override
  Future<void> stopLog() async {}
  @override
  void close() {
    closed = true;
    closeCount++;
  }
}

class _CountingProbeNet extends FakeNet {
  _CountingProbeNet({super.answers});

  int activeProbes = 0;
  int peakProbes = 0;

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) async {
    activeProbes++;
    if (activeProbes > peakProbes) {
      peakProbes = activeProbes;
    }
    try {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return await super.probe(d, host, port, qport);
    } finally {
      activeProbes--;
    }
  }
}

void main() {
  group('ServersModel performance and single-row patching', () {
    test('rowTouched updates a visible row in place without re-sorting or rebuilding the view', () async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        for (var i = 0; i < 120; i++)
          rec('Srv $i', '198.51.100.${(i % 200) + 1}', 27960 + i, game: q3, ping: 20 + i, players: i % 16),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      m.sortBy('latency');
      if (!m.sortAsc) {
        m.sortBy('latency');
      }
      final initial = m.view;
      expect(initial.length, 120);

      // Live tracker update updates the row in place (O(1) view work, zero re-sort).
      final target = initial[60];
      m.select(target);
      final ticksBeforeUpdate = m.rowsTick.value;
      ServersModel.viewWork = 0;
      target.answer(target.rec.copyWith(pingMs: 1, players: 15), at: m.now(), mono: m.mono());
      m.rowTouched(target);
      final afterTouch = m.view;

      expect(m.rowsTick.value, ticksBeforeUpdate + 1);
      expect(identical(afterTouch, initial), isTrue);
      expect(afterTouch.indexOf(target), 60);
      expect(afterTouch[60].rec.pingMs, 1);
      expect(afterTouch[60].rec.players, 15);
      expect(ServersModel.viewWork, 0);

      // Explicit rowsTouched() still performs a full rebuild and re-sorts the updated row to index 0.
      ServersModel.viewWork = 0;
      m.rowsTouched();
      final rebuilt = m.view;
      expect(rebuilt.length, 120);
      expect(identical(rebuilt.first, target), isTrue);
      expect(ServersModel.viewWork, greaterThanOrEqualTo(240));

      // A foreign row (e.g. pinned Server info from another game) must not be injected into the active view.
      final foreign = ListRow(
        rec('Foreign HL', '203.0.113.55', 27015, game: 'Half-Life (Steam)', ping: 5),
        query: const Endpoint('203.0.113.55', 27015),
      );
      final ticksBefore = m.rowsTick.value;
      m.rowTouched(foreign);
      expect(m.rowsTick.value, ticksBefore);
      expect(m.view.length, 120);
      expect(m.view.any((r) => identical(r, foreign)), isFalse);
    });

    test('selected row index never jumps during live rowTouched updates when sorted by Servers or Latency', () async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        rec('Alpha', '198.51.100.1', 27960, game: q3, ping: 15, players: 4, max: 32),
        rec('Bravo', '198.51.100.2', 27960, game: q3, ping: 40, players: 6, max: 32),
        rec('Charlie', '198.51.100.3', 27960, game: q3, ping: 70, players: 8, max: 32),
        rec('Delta', '198.51.100.4', 27960, game: q3, ping: 110, players: 2, max: 32),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Sorted by Servers ascending: renaming selected row during live poll does not jump its index.
      m.sortBy('servers');
      if (!m.sortAsc) {
        m.sortBy('servers');
      }
      final bravo = m.view[1];
      m.select(bravo);
      bravo.answer(bravo.rec.copyWith(name: 'Zulu Renamed', pingMs: 99), at: m.now(), mono: m.mono());
      m.rowTouched(bravo);
      expect(m.view.indexOf(bravo), 1);
      expect(identical(m.selected, bravo), isTrue);

      // Sorted by Latency ascending: ping dropping/spiking during live poll does not jump its index.
      m.sortBy('latency');
      if (!m.sortAsc) {
        m.sortBy('latency');
      }
      final idxBefore = m.view.indexOf(bravo);
      bravo.answer(bravo.rec.copyWith(pingMs: 5), at: m.now(), mono: m.mono());
      m.rowTouched(bravo);
      expect(m.view.indexOf(bravo), idxBefore);
      expect(identical(m.selected, bravo), isTrue);

      // ListRow.answer preserves non-empty name while keeping real max (including 0) so noSlots fake rule works,
      // and shownPing matches latencyShown(pings).last once >= 2 samples exist.
      final keptName = bravo.rec.name;
      bravo.answer(bravo.rec.copyWith(name: '', max: 0, pingMs: 52), at: m.now(), mono: m.mono());
      expect(bravo.rec.name, keptName);
      expect(bravo.rec.max, 0);
      expect(bravo.pings.length, greaterThanOrEqualTo(2));
      expect(bravo.shownPing, latencyShown(bravo.pings).last);
    });

    test('pinned set cache updates cleanly when games.pinned changes and pickerSections orders matches', () {
      final m = model();
      addTearDown(m.dispose);
      m.settings.set('games.pinned', 'quake3');
      expect(m.isPinned('Quake 3 Arena'), isTrue);
      expect(m.isPinned('Xonotic'), isFalse);

      m.settings.set('games.pinned', 'quake3,xonotic');
      expect(m.isPinned('Xonotic'), isTrue);

      m.togglePin('Quake 3 Arena');
      expect(m.isPinned('Quake 3 Arena'), isFalse);
      expect(m.isPinned('Xonotic'), isTrue);

      final sections = m.pickerSections('quake');
      expect(sections, hasLength(1));
      expect(sections.single.$2, isNotEmpty);
      expect(sections.single.$2.first.toLowerCase().startsWith('quake'), isTrue);
    });

    test('refreshEntries bounds probe concurrency and coalesces saveLists writes', () async {
      final answers = <String, ServerRecord>{
        for (var i = 0; i < 60; i++)
          '198.51.100.${i + 1}:27960': rec('Srv $i', '198.51.100.${i + 1}', 27960, game: 'Quake 3 Arena', ping: 25),
      };
      final net = _CountingProbeNet(answers: answers);
      var listWrites = 0;
      final countingFs = _WriteCountingFs((p) {
        if (p.replaceAll(r'\', '/').endsWith('/favorites.json')) {
          listWrites++;
        }
      });
      final m = model(net: net, fs: countingFs);
      addTearDown(m.dispose);
      m.setTab(ServersTab.lists);
      m.lists.add(m.lists.current, <ListEntry>[
        for (var i = 0; i < 60; i++)
          ListEntry(host: '198.51.100.${i + 1}', port: 27960, game: '', title: ''),
      ]);
      listWrites = 0;
      await m.refreshEntries(all: true);

      expect(net.peakProbes, greaterThan(1));
      expect(net.peakProbes, lessThanOrEqualTo(24));
      // All 60 entries discovered their game, yet favorites.json was written once at the end of the batch.
      expect(listWrites, 1);
      expect(m.lists.entries(m.lists.current).every((e) => e.game == 'Quake 3 Arena'), isTrue);
    });

    test('naturalCompare compares numeric runs and text cleanly', () {
      expect(naturalCompare('2', '10'), lessThan(0));
      expect(naturalCompare('server2', 'server10'), lessThan(0));
      expect(naturalCompare('-5', '3'), lessThan(0));
      expect(naturalCompare('Alpha', 'alpha'), 0);
    });
  });

  group('Shortcut injection protection', () {
    test('desktopShortcut and urlShortcut strip CR, LF, and NUL', () {
      final desktopBytes = desktopShortcut(
        name: 'Quake 3\nExec=/bin/evil\r\x00',
        exec: '/usr/bin/ioquake3\r\nTerminal=true\x00',
        workDir: '/games/q3\nPath=/tmp\r\x00',
      );
      final desktopText = utf8.decode(desktopBytes);
      final lines = const LineSplitter().convert(desktopText);
      expect(lines.where((l) => l.startsWith('Exec=')), hasLength(1));
      expect(lines.where((l) => l.startsWith('Terminal=')), <String>['Terminal=false']);
      expect(lines.where((l) => l.startsWith('Path=')), hasLength(1));
      expect(desktopText.contains('\x00'), isFalse);
      expect(desktopText.contains('\r'), isFalse);
      expect(lines, contains('Name=Quake 3Exec=/bin/evil'));
      expect(lines, contains('Exec=/usr/bin/ioquake3Terminal=true'));
      expect(lines, contains('Path=/games/q3Path=/tmp'));

      // workDir containing only control chars should not emit an empty Path= line.
      final noWorkDir = utf8.decode(desktopShortcut(name: 'Q3', exec: '/bin/q3', workDir: '\r\n\x00'));
      expect(noWorkDir.contains('Path='), isFalse);

      final urlBytes = urlShortcut('https://example.com/\r\nIconFile=\\\\evil\\share\\x.ico\x00');
      final urlText = utf8.decode(urlBytes);
      expect(urlText.contains('\x00'), isFalse);
      expect(urlText, '[InternetShortcut]\r\nURL=https://example.com/IconFile=\\\\evil\\share\\x.ico\r\n');
    });
  });

  group('DesktopPlatform URL, font, and /proc hardening', () {
    test('isSafeHttpsUrl validates scheme, host, userInfo, length, and unsafe chars', () {
      expect(isSafeHttpsUrl('https://example.com/path?a=1&b=2#frag'), isTrue);
      expect(isSafeHttpsUrl('https://sub.domain.org:8443/release'), isTrue);

      // Rejected cases
      expect(isSafeHttpsUrl('http://example.com'), isFalse);
      expect(isSafeHttpsUrl('javascript:alert(1)'), isFalse);
      expect(isSafeHttpsUrl('https://'), isFalse);
      expect(isSafeHttpsUrl('https:///nohost'), isFalse);
      expect(isSafeHttpsUrl('https://user:pass@example.com/'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a b'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a\nb'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a\x00b'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a"b'), isFalse);
      expect(isSafeHttpsUrl("https://example.com/a'b"), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a|b'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/a`b'), isFalse);
      expect(isSafeHttpsUrl('https://example.com/${'a' * 2050}'), isFalse);
    });

    test('DesktopPlatform.cleanFontNames trims, deduplicates case-insensitively, filters odd/control names, and caps at 2000', () {
      final cleaned = DesktopPlatform.cleanFontNames(<String>[
        '  Segoe UI  ',
        'segoe ui',
        '@VerticalFont',
        '',
        '   ',
        'Bad\x00Font',
        'Bad\nFont',
        'Bad\x7FFont',
        'A' * 65,
        'B' * 64,
        'Arial',
        'Consolas',
      ]);
      expect(cleaned, <String>['Arial', 'B' * 64, 'Consolas', 'Segoe UI']);

      final many = DesktopPlatform.cleanFontNames(<String>[for (var i = 0; i < 2500; i++) 'Font $i']);
      expect(many.length, 2000);
    });

    test('LinuxDesktopPlatform.readProcComm survives per-entry FileSystemException and keeps scanning', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_proc_resilience_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      Directory('${tmp.path}/1001').createSync();
      File('${tmp.path}/1001/comm').writeAsStringSync('quake3\n');
      // Making `comm` a directory causes File.readAsStringSync() to throw FileSystemException.
      Directory('${tmp.path}/1002/comm').createSync(recursive: true);
      Directory('${tmp.path}/1003').createSync();
      File('${tmp.path}/1003/comm').writeAsStringSync('ioq3\n');

      expect(LinuxDesktopPlatform.readProcComm(tmp), <String>{'quake3', 'ioq3'});
    });
  });

  group('RconController mid-connect dispose', () {
    test('dispose mid-connect closes in-flight link cleanly without leaking or throwing', () async {
      final pendingConnect = Completer<String>();
      late _BlockingRconLink link;
      final ctl = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => link = _BlockingRconLink(pendingConnect),
      );
      ctl
        ..follow(ListRow(rec('Q3', '127.0.0.1', 27960, game: 'Quake 3 Arena'), query: const Endpoint('127.0.0.1', 27960)))
        ..password = 'secret';

      final connectFuture = ctl.connect();
      expect(ctl.state, RconState.connecting);
      expect(link.closed, isFalse);

      // Dispose while connect() is still awaiting.
      ctl.dispose();
      expect(link.closed, isTrue);

      // Late completion of connect() must not throw or notify disposed listeners.
      pendingConnect.complete('status ok');
      await connectFuture;
      expect(link.closeCount, greaterThanOrEqualTo(1));
    });
  });

  group('runInDialogWindow fallback and nested guard', () {
    testWidgets('falls back inline when openWindow returns null and guards nested runInDialogWindow', (t) async {
      final prevDialogWindows = dialogWindows;
      final prevEngineId = NativeWindow.debugEngineId;
      const channel = MethodChannel('rehlsw/window');
      var openWindowCalls = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openWindow') {
          openWindowCalls++;
          return null;
        }
        return null;
      });
      addTearDown(() {
        dialogWindows = prevDialogWindows;
        NativeWindow.debugEngineId = prevEngineId;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });

      dialogWindows = true;
      NativeWindow.debugEngineId = 1;

      late BuildContext hostContext;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Builder(
              builder: (c) {
                hostContext = c;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      final trace = <String>[];
      await runInDialogWindow(
        hostContext,
        title: 'Outer',
        size: const Size(320, 200),
        run: (ctx) async {
          trace.add('outer-start');
          // Nested call must NOT call openWindow again or recurse infinitely.
          await runInDialogWindow(
            ctx,
            title: 'Inner',
            size: const Size(240, 140),
            run: (_) async {
              trace.add('inner');
            },
          );
          trace.add('outer-end');
        },
      );

      expect(trace, <String>['outer-start', 'inner', 'outer-end']);
      expect(openWindowCalls, NativeWindow.multiWindow ? 1 : 0);
    });
  });

  group('AppLibrary derived caches', () {
    test('caches installed and freeClients sets and invalidates on touched()', () {
      final fs = MemLibFs();
      final coreLib = Library(fs, '/user');
      final q3Manifest = ClientManifest()
        ..game = 'quake3'
        ..games = const <String>['quake3']
        ..name = 'ioquake3'
        ..available = true
        ..steamApp = 0;
      final xonManifest = ClientManifest()
        ..game = 'xonotic'
        ..games = const <String>['xonotic']
        ..name = 'Xonotic'
        ..available = true
        ..steamApp = 0;
      final appLib = AppLibrary(
        catalog,
        coreLib,
        clients: <ClientManifest>[q3Manifest],
        fs: fs,
        transport: NeverDl(),
      );

      final inst1 = appLib.installed;
      expect(inst1, isEmpty);
      expect(identical(appLib.installed, inst1), isTrue);

      final free1 = appLib.freeClients;
      expect(free1, contains('Quake 3 Arena'));
      expect(free1, isNot(contains('Xonotic')));
      expect(identical(appLib.freeClients, free1), isTrue);

      // Adding an entry + touched() invalidates installed cache.
      final entry = LibraryEntry(id: 'e1')
        ..title = 'Quake 3 Arena'
        ..gameKey = 'quake3'
        ..exePath = '/games/q3/ioquake3.exe'
        ..incomplete = true;
      coreLib.entries.add(entry);
      appLib.touched();
      expect(appLib.installed, isEmpty);

      // In-place mutation of existing entry (same length!) invalidated by touched().
      entry.incomplete = false;
      appLib.touched();
      final inst2 = appLib.installed;
      expect(inst2, contains('Quake 3 Arena'));
      expect(identical(appLib.installed, inst2), isTrue);

      // Updating clients + touched() invalidates freeClients cache.
      appLib.clients = <ClientManifest>[q3Manifest, xonManifest];
      appLib.touched();
      final free2 = appLib.freeClients;
      expect(free2, containsAll(<String>['Quake 3 Arena', 'Xonotic']));
      expect(identical(appLib.freeClients, free2), isTrue);
    });

    test('ListRow caps silent pings at 200, caches shownPing, and invalidates cached row on no change', () {
      final r = ListRow(
        rec('Alpha', '198.51.100.1', 27960, ping: 45),
        query: const Endpoint('198.51.100.1', 27960),
        no: 3,
      );
      expect(r.row.no, 3);
      r.no = 7;
      expect(r.row.no, 7);

      r.answer(r.rec.copyWith(pingMs: 50));
      r.answer(r.rec.copyWith(pingMs: 30));
      expect(r.shownPing, 30);
      for (var i = 0; i < 250; i++) {
        r.silent();
      }
      expect(r.pings.length, 200);
      r.answer(r.rec.copyWith(pingMs: 42));
      expect(r.pings.length, 200);
      expect(r.shownPing, 42);
    });

    test('ServersModel re-sorts cleanly on latency flip after in-place rowTouched ping change', () async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        rec('Alpha', '198.51.100.1', 27960, game: q3, ping: 10),
        rec('Bravo', '198.51.100.2', 27960, game: q3, ping: 40),
        rec('Charlie', '198.51.100.3', 27960, game: q3, ping: 80),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      m.sortBy('latency');
      if (!m.sortAsc) {
        m.sortBy('latency');
      }
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Alpha', 'Bravo', 'Charlie']);

      // In-place update makes Alpha slower than Charlie without moving it while selected.
      final alpha = m.view.first;
      alpha.answer(alpha.rec.copyWith(pingMs: 120), at: m.now(), mono: m.mono());
      m.rowTouched(alpha);
      expect(m.view.first.rec.name, 'Alpha');

      // Flipping latency sort must re-sort cleanly (descending: 120, 80, 40), not blindly reverse stale order.
      m.sortBy('latency');
      expect(m.sortAsc, isFalse);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Alpha', 'Charlie', 'Bravo']);
    });

    test('progressTick is decoupled from rowsTick and throttles zero-asked updates', () async {
      const q3 = 'Quake 3 Arena';
      final done = Completer<void>();
      final started = Completer<void>();
      ProbeProgress? progressSink;
      void Function(String)? statusSink;
      final net = _ProgressTestNet(
        onStart: (status, progress) {
          statusSink = status;
          progressSink = progress;
          started.complete();
        },
        done: done,
      );
      var monoMs = 0;
      final m = ServersModel(
        catalog: catalog,
        net: net,
        settings: plat.Settings(),
        fs: plat.MemFs(),
        userDir: '/user',
        mono: () => Duration(milliseconds: monoMs),
      );
      addTearDown(m.dispose);

      m.chooseGame(q3);
      await started.future;
      final rowsBefore = m.rowsTick.value;
      final progBefore = m.progressTick.value;

      statusSink!('Asking 100 servers');
      expect(m.rowsTick.value, rowsBefore);
      expect(m.progressTick.value, progBefore + 1);

      // asked == 0 && answered == 0 must not bypass the 200 ms throttle.
      progressSink!(0, 0);
      final afterFirst = m.progressTick.value;
      monoMs += 50;
      progressSink!(0, 0);
      expect(m.progressTick.value, afterFirst);
      expect(m.rowsTick.value, rowsBefore);

      // Completing a non-empty probe fires once even within 200 ms, then stays throttled.
      progressSink!(10, 10);
      expect(m.progressTick.value, afterFirst + 1);
      progressSink!(10, 10);
      expect(m.progressTick.value, afterFirst + 1);
      expect(m.rowsTick.value, rowsBefore);

      done.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test('visibleLiveCount and visiblePlayerCount stay exact across full build, narrowing, and rowTouched', () async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        rec('Alpha Server', '198.51.100.1', 27960, game: q3, ping: 15, players: 4, max: 16),
        rec('Alpha Two', '198.51.100.2', 27960, game: q3, ping: 25, players: 6, max: 16),
        rec('Beta Server', '198.51.100.3', 27960, game: q3, ping: 35, players: 10, max: 16),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(m.visibleLiveCount, 3);
      expect(m.visiblePlayerCount, 20);

      // Narrowing updates cached counts.
      m.setFilters(name: 'Alpha');
      expect(m.visibleLiveCount, 2);
      expect(m.visiblePlayerCount, 10);

      // In-place rowTouched updates cached player count.
      final first = m.view.first;
      first.answer(first.rec.copyWith(players: 12), at: m.now(), mono: m.mono());
      m.rowTouched(first);
      expect(m.visiblePlayerCount, 18);
    });

    test('quickRefresh groups shared query endpoints and skips confirmed bans when hideFake is on', () async {
      const hl = 'Half-Life (Steam)';
      final bans = BanList(null, now: () => DateTime.utc(2026, 12, 23))
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t8.8.4.99\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      const shared1 = ServerRecord(
        name: 'Shared A', game: hl, players: 4, max: 16, map: 'de_dust2', pingMs: 20, host: '8.8.4.10', port: 27015, queryPort: 27015, folder: 'cstrike', appId: 10,
      );
      const shared2 = ServerRecord(
        name: 'Shared B', game: hl, players: 6, max: 16, map: 'de_nuke', pingMs: 22, host: '8.8.4.10', port: 27016, queryPort: 27015, folder: 'cstrike', appId: 10,
      );
      const banned = ServerRecord(
        name: 'Banned', game: hl, players: 28, max: 32, map: 'de_dust2', pingMs: 18, host: '8.8.4.99', port: 27015, queryPort: 27015, folder: 'cstrike', appId: 10,
      );
      final net = _QuickRefreshTestNet(
        bans,
        internet: <String, List<ServerRecord>>{hl: <ServerRecord>[shared1, shared2, banned]},
        requeryReplies: <ServerRecord>[
          shared1.copyWith(players: 9, pingMs: 14),
          shared2.copyWith(players: 11, pingMs: 16),
        ],
      );
      final m = ServersModel(
        catalog: catalog,
        net: net,
        settings: plat.Settings()..setBool('srv.hideFake', true),
        fs: plat.MemFs(),
        userDir: '/user',
      );
      addTearDown(m.dispose);
      m.chooseGame(hl);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(m.internetList!.rows.length, 3);

      await m.quickRefresh();
      // Confirmed banned endpoint was skipped, shared query endpoint updated both rows.
      expect(net.lastRequeryEps, const <Endpoint>[Endpoint('8.8.4.10', 27015)]);
      final byKey = <String, ListRow>{for (final r in m.internetList!.rows) r.key: r};
      expect(byKey['8.8.4.10:27015']!.rec.players, 9);
      expect(byKey['8.8.4.10:27016']!.rec.players, 11);
      expect(byKey['8.8.4.99:27015']!.rec.players, 28);
    });

    test('recordFromJson and cache round-trip persist listed player count', () {
      const r = ServerRecord(
        name: 'Padded', game: 'Half-Life (Steam)', players: 30, max: 32, map: 'de_dust2', pingMs: 20, host: '198.51.100.8', port: 27015, listed: 3,
      );
      final parsed = recordFromJson(r.toCacheJson());
      expect(parsed, isNotNull);
      expect(parsed!.listed, 3);
    });
  });
}

class _ProgressTestNet extends FakeNet {
  _ProgressTestNet({required this.onStart, required this.done});
  final void Function(void Function(String)? status, ProbeProgress? progress) onStart;
  final Completer<void> done;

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
    bool Function()? cancelled,
  }) async {
    onStart(status, progress);
    await done.future;
    return InternetResult(const <ServerRecord>[]);
  }
}

class _QuickRefreshTestNet extends FakeNet {
  _QuickRefreshTestNet(this._bans, {super.internet, required this.requeryReplies});
  final BanList _bans;
  final List<ServerRecord> requeryReplies;
  List<Endpoint> lastRequeryEps = const <Endpoint>[];

  @override
  BanList? get bans => _bans;

  @override
  Future<List<ServerRecord>> requery(GameDef d, List<Endpoint> eps, {ProbeProgress? progress, bool Function()? cancelled}) async {
    lastRequeryEps = List<Endpoint>.of(eps);
    return requeryReplies;
  }
}

class _WriteCountingFs extends plat.MemFs {
  _WriteCountingFs(this._onWrite);
  final void Function(String path) _onWrite;

  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    _onWrite(path);
    super.writeAtomic(path, bytes, mode: mode);
  }

  @override
  void write(String path, List<int> bytes) {
    _onWrite(path);
    super.write(path, bytes);
  }
}
