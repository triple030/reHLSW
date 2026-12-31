import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/clean_exit.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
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

    test('revealFile and openFolder validate paths and build safe Windows, Linux, and macOS arguments', () async {
      // Lexical path validation rejects empty, control chars, NUL, quotes, traversal, and Windows UNC/device paths.
      for (final bad in const <String>[
        '',
        '/tmp/file\x00.txt',
        '/tmp/file\nname.txt',
        '/tmp/file\rname.txt',
        '/tmp/file\x7Fname.txt',
        '/tmp/has"quote.txt',
        '/tmp/../etc/passwd',
        '../escape.txt',
      ]) {
        expect(isSafeLocalDesktopPath(bad, windows: false), isFalse, reason: 'posix: $bad');
        expect(isSafeLocalDesktopPath(bad, windows: true), isFalse, reason: 'win: $bad');
      }
      for (final badWin in const <String>[
        r'\\server\share\file.exe',
        '//server/share/file.exe',
        r'\/server/share/file.exe',
        r'/\server\share\file.exe',
        r'\\?\C:\Games\hl.exe',
        r'/\?\C:\Games\hl.exe',
        r'\\.\pipe\rehlsw',
        r'\/.\pipe\rehlsw',
        r'C:\Games\..\Windows\cmd.exe',
      ]) {
        expect(isSafeLocalDesktopPath(badWin, windows: true), isFalse, reason: badWin);
      }
      expect(isSafeLocalDesktopPath('/home/alice/foo..bar.txt', windows: false), isTrue);
      expect(isSafeLocalDesktopPath(r'C:\Games\My Mod\hl.exe', windows: true), isTrue);

      // Windows explorer.exe argument builders keep /select, separate and reject commas, flags, quotes, and NUL.
      expect(
        WinDesktopPlatform.explorerRevealFileArgs(r'C:\Games\Half Life\hl.exe'),
        <String>['/select,', r'C:\Games\Half Life\hl.exe'],
      );
      expect(WinDesktopPlatform.explorerOpenFolderArgs(r'C:\Games\Half Life'), <String>[r'C:\Games\Half Life']);
      for (final badExplorer in const <String>[
        r'C:\Games\a,b.exe',
        '-flag.exe',
        '/select,evil',
        r'C:\Games\"evil".exe',
        'C:\\Games\\a\x00b.exe',
        'C:\\Games\\a\nb.exe',
      ]) {
        expect(WinDesktopPlatform.explorerRevealFileArgs(badExplorer), isNull, reason: 'reveal: $badExplorer');
        expect(WinDesktopPlatform.explorerOpenFolderArgs(badExplorer), isNull, reason: 'open: $badExplorer');
      }

      // Linux dbus-send escapes commas as %2C so array:string: cannot split on filenames with commas,
      // and handles leading-dash filenames cleanly as file:// URIs.
      final dbusComma = LinuxDesktopPlatform.dbusRevealFileArgs('/home/alice/maps/a,b -flag.bsp');
      expect(dbusComma, isNotNull);
      expect(dbusComma, contains('--print-reply'));
      expect(dbusComma, contains('array:string:file:///home/alice/maps/a%2Cb%20-flag.bsp'));
      expect(LinuxDesktopPlatform.dbusRevealFileArgs('-relative.txt'), isNull);
      expect(LinuxDesktopPlatform.dbusRevealFileArgs('/home/alice/bad"quote.txt'), isNull);
      expect(LinuxDesktopPlatform.dbusRevealFileArgs('/home/alice/bad\nline.txt'), isNull);

      // xdg-open rejects `--` so relative `-flag` paths get `./` while control chars and quotes are rejected.
      expect(LinuxDesktopPlatform.xdgOpenPathArgs('-flag-dir'), <String>['./-flag-dir']);
      expect(LinuxDesktopPlatform.xdgOpenPathArgs('/home/alice/-flag-dir'), <String>['/home/alice/-flag-dir']);
      expect(LinuxDesktopPlatform.xdgOpenPathArgs('/home/alice/bad\x00dir'), isNull);

      // macOS open -R uses `--` plus cliPath so `-flag` filenames cannot be parsed as flags.
      expect(macosRevealFileArgs('-flag.txt'), <String>['-R', '--', './-flag.txt']);
      expect(macosRevealFileArgs('/Users/alice/a,b.txt'), <String>['-R', '--', '/Users/alice/a,b.txt']);
      expect(macosRevealFileArgs('/Users/alice/bad"quote.txt'), isNull);
      expect(macosRevealFileArgs('/Users/alice/bad\nfile.txt'), isNull);

      // resolveExistingDesktopPath canonicalizes real files/directories and rejects missing or unsafe paths.
      final tmp = Directory.systemTemp.createTempSync('rehlsw_reveal_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final realFile = File('${tmp.path}${Platform.pathSeparator}-dash,file.txt')..writeAsStringSync('ok');
      final resolved = resolveExistingDesktopPath(realFile.path, allowFile: true, allowDirectory: true);
      expect(resolved, isNotNull);
      expect(File(resolved!).existsSync(), isTrue);
      expect(
        resolveExistingDesktopPath('${tmp.path}${Platform.pathSeparator}missing.txt', allowFile: true, allowDirectory: true),
        isNull,
      );
      expect(
        resolveExistingDesktopPath('${tmp.path}${Platform.pathSeparator}..${Platform.pathSeparator}x', allowFile: true, allowDirectory: true),
        isNull,
      );

      // Linux revealFileWith prefers dbus-send and falls back to xdg-open on parent folder when dbus-send fails.
      final calls = <(String, List<String>)>[];
      final okDbus = await LinuxDesktopPlatform.revealFileWith(
        '/home/alice/a,b.txt',
        entityTypeOf: (p) => p == '/home/alice/a,b.txt' ? FileSystemEntityType.file : FileSystemEntityType.directory,
        resolveSymlinks: (p) => p,
        fileExists: (p) => p == '/usr/bin/dbus-send' || p == '/usr/bin/xdg-open',
        runProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
          return ProcessResult(1, 0, '', '');
        },
        startProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
        },
      );
      expect(okDbus, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.$1, '/usr/bin/dbus-send');
      expect(calls.single.$2, contains('array:string:file:///home/alice/a%2Cb.txt'));

      calls.clear();
      final okFallback = await LinuxDesktopPlatform.revealFileWith(
        '/home/alice/-flag.txt',
        entityTypeOf: (p) => p == '/home/alice/-flag.txt' ? FileSystemEntityType.file : FileSystemEntityType.directory,
        resolveSymlinks: (p) => p,
        fileExists: (p) => p == '/usr/bin/dbus-send' || p == '/usr/bin/xdg-open',
        runProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
          return ProcessResult(1, 1, '', 'no file manager');
        },
        startProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
        },
      );
      expect(okFallback, isTrue);
      expect(calls, hasLength(2));
      expect(calls[0].$1, '/usr/bin/dbus-send');
      expect(calls[1].$1, '/usr/bin/xdg-open');
      expect(calls[1].$2, <String>['/home/alice']);

      // Unsafe path never invokes any process.
      calls.clear();
      final refused = await LinuxDesktopPlatform.revealFileWith(
        '/home/alice/bad"quote.txt',
        entityTypeOf: (_) => FileSystemEntityType.file,
        resolveSymlinks: (p) => p,
        fileExists: (_) => true,
        runProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
          return ProcessResult(1, 0, '', '');
        },
        startProcess: (exe, args, {environment, includeParentEnvironment = true}) async {
          calls.add((exe, args));
        },
      );
      expect(refused, isFalse);
      expect(calls, isEmpty);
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

      // In-place updates make Alpha slower than Charlie across the 3-sample smoothed latency window without moving it while selected.
      final alpha = m.view.first;
      for (var i = 0; i < 3; i++) {
        alpha.answer(alpha.rec.copyWith(pingMs: 120), at: m.now(), mono: m.mono());
      }
      expect(alpha.shownPing, 120);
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
      final first = m.view.firstWhere((r) => r.rec.name == 'Alpha Server');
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

    test('cancelling an in-progress scan via chooseGame retains sidebar count without persisting incomplete cache', () async {
      const q3 = 'Quake 3 Arena';
      const ut = 'Unreal Tournament';
      final hold = Completer<void>();
      final net = _StreamHoldNet(
        holdGame: q3,
        scanHold: hold,
        internet: <String, List<ServerRecord>>{
          ut: <ServerRecord>[rec('UT Deck', '203.0.113.1', 7777, game: ut, ping: 25)],
        },
      );
      final fs = plat.MemFs();
      final m = model(net: net, fs: fs);
      addTearDown(m.dispose);

      m.chooseGame(q3);
      await pumpEventQueue();
      expect(m.scanning, isTrue);
      net.listedSink?.call(<ServerRecord>[
        rec('Q3 Alpha', '198.51.100.1', 27960, game: q3, ping: 18),
        rec('Q3 Bravo', '198.51.100.2', 27960, game: q3, ping: 22),
      ]);
      net.foundSink?.call(rec('Q3 Alpha', '198.51.100.1', 27960, game: q3, ping: 18));
      await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 50));

      // Switch away before Q3 scan finishes: sidebar count must remain visible (non-null).
      m.chooseGame(ut);
      await pumpEventQueue();
      expect(m.countOf(q3), '2');
      expect(m.countOf(ut), '1');

      // Incomplete abandoned scan must NOT be written to servers.cache.json.
      m.flushCache();
      final decoded = jsonDecode(utf8.decode(fs.read('/user/servers.cache.json')!)) as Map<String, Object?>;
      final lists = decoded['Lists']! as List<Object?>;
      expect(lists.map((e) => (e! as Map<String, Object?>)['Game']), <String>[ut]);

      hold.complete();
      await pumpEventQueue();
    });

    test('0-row uncached game skips cache write while 0-row previously cached game updates cache', () async {
      const q3 = 'Quake 3 Arena';
      const cod4 = 'Call of Duty 4';
      var cacheWrites = 0;
      final fs = _WriteCountingFs((p) {
        if (p.replaceAll(r'\', '/').endsWith('/servers.cache.json')) {
          cacheWrites++;
        }
      });
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[rec('Q3 Live', '198.51.100.1', 27960, game: q3, ping: 20)],
          cod4: const <ServerRecord>[],
        },
      );
      final m = model(net: net, fs: fs);
      addTearDown(m.dispose);

      // Scan Q3 -> writes cache once.
      m.chooseGame(q3);
      await pumpEventQueue();
      expect(cacheWrites, 1);

      // Scan uncached CoD4 with 0 rows -> must NOT rewrite servers.cache.json.
      m.chooseGame(cod4);
      await pumpEventQueue();
      expect(cacheWrites, 1);

      // Re-scanning previously cached Q3 when it returns 0 rows -> updates cache to drop stale Q3.
      net.internet[q3] = const <ServerRecord>[];
      m.chooseGame(q3);
      await m.refreshAll();
      expect(cacheWrites, 2);
    });

    test('debounced cache save coalesces and flushes cleanly on CleanExit with ok=true sync=true log', () async {
      const q3 = 'Quake 3 Arena';
      const ut = 'Unreal Tournament';
      var cacheWrites = 0;
      final fs = _WriteCountingFs((p) {
        if (p.replaceAll(r'\', '/').endsWith('/servers.cache.json')) {
          cacheWrites++;
        }
      });
      final debugLines = <String>[];
      final prevSink = DebugLog.sink;
      DebugLog.sink = (tag, msg) => debugLines.add('[$tag] $msg');
      addTearDown(() => DebugLog.sink = prevSink);

      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[rec('Q3 One', '198.51.100.1', 27960, game: q3, ping: 20)],
          ut: <ServerRecord>[rec('UT One', '203.0.113.1', 7777, game: ut, ping: 25)],
        },
      );
      final m = model(net: net, fs: fs)..cacheSaveDebounce = const Duration(seconds: 10);
      addTearDown(m.dispose);

      m.chooseGame(q3);
      await pumpEventQueue();
      m.chooseGame(ut);
      await pumpEventQueue();
      expect(cacheWrites, 0, reason: 'debounced saves must wait before writing');
      expect(m.hasPendingDebouncedCacheSave, isTrue);

      final cleanExit = CleanExit(
        stopServices: () {},
        flushFiles: m.flushCache,
        saveNow: () {},
        releaseLock: () {},
      );
      await cleanExit.run();

      expect(cacheWrites, 1);
      expect(m.hasPendingDebouncedCacheSave, isFalse);
      final decoded = jsonDecode(utf8.decode(fs.read('/user/servers.cache.json')!)) as Map<String, Object?>;
      expect(decoded['Schema'], 2);
      final savedGames = <String>[
        for (final e in decoded['Lists']! as List<Object?>) (e! as Map<String, Object?>)['Game']! as String,
      ];
      expect(savedGames.toSet(), <String>{q3, ut});
      expect(
        debugLines.any((l) => l.startsWith('[cache] save ') && l.contains('ok=true') && l.contains('sync=true')),
        isTrue,
      );
    });

    test('per-game serialized slice cache reuses unchanged games without re-encoding their rows', () async {
      const q3 = 'Quake 3 Arena';
      const ut = 'Unreal Tournament';
      final fs = plat.MemFs();
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            for (var i = 0; i < 60; i++) rec('Q3 $i', '198.51.100.${i + 1}', 27960, game: q3, ping: 20),
          ],
          ut: <ServerRecord>[
            for (var i = 0; i < 5; i++) rec('UT $i', '203.0.113.${i + 1}', 7777, game: ut, ping: 25),
          ],
        },
      );
      final m = model(net: net, fs: fs);
      addTearDown(() {
        ServersModel.cacheTurns = null;
        m.dispose();
      });

      m.chooseGame(q3);
      await pumpEventQueue();
      expect(m.serializedCacheSliceCount, 1);

      ServersModel.cacheTurns = <int>[];
      m.chooseGame(ut);
      await pumpEventQueue();
      // Only the 5 new UT rows were JSON-encoded; the 60 Q3 rows reused their pre-serialized UTF-8 slice.
      expect(ServersModel.cacheTurns, <int>[5]);
      expect(m.serializedCacheSliceCount, 2);

      // Output remains exact Schema 2 JSON readable by a fresh model.
      final reloaded = model(net: FakeNet(), fs: fs);
      addTearDown(reloaded.dispose);
      await reloaded.pendingCacheLoad;
      expect(reloaded.countOf(q3), '60');
      expect(reloaded.countOf(ut), '5');
    });

    test('setViewport suppresses automatic reanchor shift cascades after viewport refresh while keeping user scroll', () async {
      const q3 = 'Quake 3 Arena';
      var clock = DateTime(2026, 12, 28, 12, 0, 0);
      final rows = <ServerRecord>[
        for (var i = 0; i < 60; i++)
          rec('Srv $i', '198.51.100.${i + 1}', 27960, game: q3, players: 2, max: 16, ping: 20 + i),
      ];
      final answers = <String, ServerRecord>{
        for (final r in rows) '${r.host}:${r.port}': r.copyWith(players: 9, pingMs: 15),
      };
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: rows}, answers: answers);
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);

      m.chooseGame(q3);
      await pumpEventQueue();
      m.setScroll(8);
      m.setViewport(8, 10);

      // Trigger a viewport refresh that re-sorts rows and arms the reanchor guard.
      clock = clock.add(const Duration(seconds: 70));
      await m.refreshViewportIfStale(trigger: 'open');
      final vpAfterOpen = net.viewportRequeries;

      // Automatic reanchor shifts firstRow without updating model.scroll first -> must NOT schedule scroll refresh.
      m.setViewport(10, 10);
      await Future<void>.delayed(const Duration(milliseconds: 580));
      expect(net.viewportRequeries, vpAfterOpen);

      // Real user scroll updates setScroll(f) then setViewport(f, v) -> DOES schedule scroll refresh.
      clock = clock.add(const Duration(seconds: 70));
      m.setScroll(30);
      m.setViewport(30, 10);
      await Future<void>.delayed(const Duration(milliseconds: 580));
      expect(net.viewportRequeries, vpAfterOpen + 1);
    });

    testWidgets('off-screen rowTouched skips list, ButtonRow, and NavBar rebuilds while visible rowTouched updates only that row', (t) async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        for (var i = 0; i < 400; i++)
          rec('Srv $i', '198.51.100.${(i % 200) + 1}', 27960 + i, game: q3, ping: 20 + (i % 100), players: i % 16),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}), now: () => t.binding.clock.now());
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings)..setInfo(false);
      m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 50));
      await pumpApp(t, m, ui: ui, size: const Size(1280, 800));
      await t.pump(const Duration(milliseconds: 50));

      final rebuilds = <String, int>{};
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool _) {
        final name = e.widget.runtimeType.toString();
        rebuilds[name] = (rebuilds[name] ?? 0) + 1;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // Patch 50 off-screen rows (indices 250..299): zero ButtonRow, NavBar, ServerList, or _ServerRow rebuilds.
      ServerListController.rowBuilds = 0;
      for (var i = 250; i < 300; i++) {
        final r = m.view[i];
        r.answer(r.rec.copyWith(pingMs: 11 + (i % 20), players: 12), at: m.now(), mono: m.mono());
        m.rowTouched(r);
      }
      await t.pump();
      expect(rebuilds['ButtonRow'] ?? 0, 0);
      expect(rebuilds['NavBar'] ?? 0, 0);
      expect(rebuilds['ServerList'] ?? 0, 0);
      expect(ServerListController.rowBuilds, 0);

      // Patch 1 visible row (index 0): rebuilds only that 1 _ServerRow, still zero ButtonRow / NavBar rebuilds.
      rebuilds.clear();
      ServerListController.rowBuilds = 0;
      final first = m.view.first;
      first.answer(first.rec.copyWith(pingMs: 7, players: 15), at: m.now(), mono: m.mono());
      m.rowTouched(first);
      await t.pump();
      expect(ServerListController.rowBuilds, 1);
      expect(rebuilds['ButtonRow'] ?? 0, 0);
      expect(rebuilds['NavBar'] ?? 0, 0);

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('DetailsBody reuses Cvars BandTable row list when live ticks keep rules unchanged', (t) async {
      const q3 = 'Quake 3 Arena';
      final srv = rec('Tracked Q3', '198.51.100.1', 27960, game: q3, ping: 30, players: 6);
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]},
        answers: <String, ServerRecord>{'198.51.100.1:27960': srv},
      );
      final m = model(net: net, now: () => t.binding.clock.now());
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings)..setInfo(true);
      m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 50));
      await pumpApp(t, m, ui: ui, size: const Size(1280, 800));
      await t.pump(const Duration(milliseconds: 50));
      m.select(m.view.first);
      await t.pump(const Duration(milliseconds: 50));

      final cvarsFinder = find.byKey(const ValueKey<String>('table:cvars'));
      expect(cvarsFinder, findsOneWidget);
      final firstRowsRef = t.widget<BandTable>(cvarsFinder).rows;
      expect(firstRowsRef, isNotEmpty);

      // Update server ping/players via live refresh without changing rules -> BandTable receives identical rows reference.
      net.answers['198.51.100.1:27960'] = srv.copyWith(pingMs: 19, players: 9);
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(milliseconds: 50));
      final secondRowsRef = t.widget<BandTable>(cvarsFinder).rows;
      expect(identical(secondRowsRef, firstRowsRef), isTrue);

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('soak of 50 game switches, 20 skin/theme switches, and 30 viewport cycles disposes cleanly with zero leaked timers', (t) async {
      final games = catalog.games.where((g) => g.onlineSource.isNotEmpty).take(10).map((g) => g.name).toList();
      final answers = <String, ServerRecord>{};
      final internet = <String, List<ServerRecord>>{
        for (final g in games)
          g: <ServerRecord>[
            for (var i = 0; i < 60; i++)
              () {
                final r = rec('$g #$i', '198.51.100.${(i % 200) + 1}', 27015 + i, game: g, ping: 20 + i, players: i % 16);
                answers['${r.host}:${r.port}'] = r.copyWith(pingMs: 18);
                return r;
              }(),
          ],
      };
      final net = FakeNet(internet: internet, answers: answers);
      final m = model(net: net, now: () => t.binding.clock.now());
      final ui = UiSettings(m.settings)..setInfo(true);
      await pumpApp(t, m, ui: ui, size: const Size(1280, 800));
      await t.pump(const Duration(milliseconds: 50));

      for (var i = 0; i < 50; i++) {
        m.chooseGame(games[i % games.length]);
        await t.pump(const Duration(milliseconds: 16));
        if (m.view.isNotEmpty) {
          m.select(m.view[i % m.view.length]);
        }
        await t.pump(const Duration(milliseconds: 16));
      }

      const skins = <String>['reHLSW', 'reHLSW Retro', 'Original 2003'];
      for (var i = 0; i < 20; i++) {
        ui.setSkin(skins[i % skins.length]);
        ui.setBright(i.isEven);
        await t.pump(const Duration(milliseconds: 16));
      }
      ui.setSkin('reHLSW');
      await t.pump(const Duration(milliseconds: 16));

      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(seconds: 65));
        m.setViewport((i * 3) % 40, 20, userScroll: true);
        await t.pump(const Duration(milliseconds: 550));
      }

      expect(net.viewportRequeries, greaterThan(0));
      expect(GameIcon.cachedExistCount, lessThanOrEqualTo(2048));
      final navCtx = t.element(find.byType(NavBar));
      final w1 = TrafficView.widthOf(navCtx);
      expect(w1, greaterThan(0));
      expect(TrafficView.widthOf(navCtx), w1);

      await t.pumpWidget(const SizedBox());
      m.dispose();
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('viewport refresh changing only ping repaints visible row without structure change', (t) async {
      final r0 = rec('Ping Watch #0', '198.51.100.70', 27015, game: 'Counter-Strike 1.6', ping: 80, players: 12);
      final r1 = rec('Ping Watch #1', '198.51.100.71', 27015, game: 'Counter-Strike 1.6', ping: 90, players: 8);
      final net = FakeNet(
        internet: {'Counter-Strike 1.6': [r0, r1]},
        answers: {
          '${r0.host}:${r0.port}': r0.copyWith(pingMs: 15),
          '${r1.host}:${r1.port}': r1.copyWith(pingMs: 19),
        },
      );
      final m = model(net: net, now: () => t.binding.clock.now());
      final ui = UiSettings(m.settings)..setInfo(false);
      await pumpApp(t, m, ui: ui, size: const Size(1280, 720));
      m.chooseGame('Counter-Strike 1.6');
      await t.pump(const Duration(milliseconds: 80));
      m.sortBy('servers');
      await t.pump(const Duration(milliseconds: 20));

      expect(find.text('80 ms'), findsOneWidget);
      final structBefore = m.viewStructureGen;
      final touchBefore = m.touchGen;

      // Advance past viewport requery cooldown and trigger viewport refresh; sort is by server name so order does not change.
      await t.pump(const Duration(seconds: 70));
      m.setViewport(0, 10);
      unawaited(m.refreshViewportIfStale(trigger: 'open'));
      await t.pump(const Duration(milliseconds: 600));

      expect(net.viewportRequeries, greaterThan(0));
      expect(m.viewStructureGen, structBefore);
      expect(m.touchGen, touchBefore);
      expect(find.text('15 ms'), findsOneWidget);
      expect(find.text('19 ms'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      m.dispose();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('horizontal scroll reuses cached ServerList rows without rebuilding them', (t) async {
      const q3 = 'Quake 3 Arena';
      final rows = <ServerRecord>[
        for (var i = 0; i < 80; i++)
          rec('HScroll Srv $i', '198.51.100.${(i % 200) + 1}', 27960 + i, game: q3, ping: 20 + (i % 50), players: i % 16),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}));
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings);
      m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 30));

      final ctl = ServerListController(m, ui);
      addTearDown(ctl.dispose);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 620,
                height: 480,
                child: ServerList(controller: ctl),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(ctl.maxX, greaterThan(60));
      final firstRowKey = ValueKey<String>('row:${m.view.first.key}');
      expect(t.getRect(find.byKey(firstRowKey)).width, lessThanOrEqualTo(620));

      ServerListController.rowBuilds = 0;
      for (final x in const <double>[12, 36, 72, 120, 48, 0]) {
        ctl.scrollXTo(x, ctl.maxX);
        await t.pump();
      }
      expect(ServerListController.rowBuilds, 0);
      expect(t.getRect(find.byKey(firstRowKey)).width, lessThanOrEqualTo(620));
    });

    testWidgets('DetailsBand ignores RCON console noise and unrelated servers, rebuilding only on selected server connection or players change', (t) async {
      const cs2 = 'Counter-Strike 2';
      final srvA = rec('CS2 Alpha', '198.51.100.81', 27015, game: cs2, players: 4, max: 16, ping: 18);
      final srvB = rec('CS2 Beta', '198.51.100.82', 27015, game: cs2, players: 6, max: 16, ping: 24);
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{cs2: <ServerRecord>[srvA, srvB]}));
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings)..setInfo(true);
      m.chooseGame(cs2);
      await t.pump(const Duration(milliseconds: 30));
      final rowA = m.view[0];
      final rowB = m.view[1];
      m.select(rowA);

      final details = DetailsController(m, queries: false)..follow(true);
      addTearDown(details.dispose);

      RconController makeRcon() => RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => _TestPlayersRconLink(),
      );
      final rconA = makeRcon();
      final rconB = makeRcon();
      addTearDown(() {
        rconA.dispose();
        rconB.dispose();
      });

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 1100,
                      height: 260,
                      child: DetailsBand(
                        controller: details,
                        ui: ui,
                        height: 260,
                        onResize: (_) {},
                        onCollapse: () {},
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      var bodyRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool _) {
        if (e.widget.runtimeType.toString() == 'DetailsBody') {
          bodyRebuilds++;
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // Connecting RCON to another server (rowB) and refreshing rowB must not rebuild DetailsBody for rowA.
      rconB
        ..follow(rowB)
        ..password = 'pw';
      await rconB.connect();
      await rconB.send('status');
      await details.refreshRow(rowB, full: false);
      await t.pump();
      expect(bodyRebuilds, 0);

      // Connecting RCON to selected server (rowA) triggers a rebuild so CVAR edit / fallback activates.
      rconA
        ..follow(rowA)
        ..password = 'pw';
      await rconA.connect();
      await t.pump();
      expect(bodyRebuilds, greaterThan(0));

      // Streaming 20 console commands on rowA must cause zero DetailsBody rebuilds.
      bodyRebuilds = 0;
      for (var i = 0; i < 20; i++) {
        await rconA.send('echo line_$i');
        await t.pump();
      }
      expect(bodyRebuilds, 0);

      // Loading RCON players on rowA triggers a rebuild so CS2 RCON players fallback updates.
      await rconA.loadPlayers();
      await t.pump();
      expect(bodyRebuilds, greaterThan(0));

      // Disconnecting RCON on rowA triggers a rebuild to clear RCON fallback.
      bodyRebuilds = 0;
      rconA.disconnect();
      await t.pump();
      expect(bodyRebuilds, greaterThan(0));
    });
  });
}

class _TestPlayersRconLink implements RconLink {
  @override
  String get protocol => 'HL2';
  @override
  bool get hasKickChange => false;
  @override
  bool get canLog => false;
  @override
  void Function(String dir, String text)? traffic;

  @override
  Future<String> connect() async => 'hostname: Test\nversion : 1.0\n';
  @override
  Future<String> exec(String command) async => 'ok: $command';
  @override
  Future<String> version() async => '1.0';
  @override
  Future<List<RconPlayer>> players() async => const <RconPlayer>[
    RconPlayer('1', 'RconPlayer1', 'STEAM_1:0:1', '20', '198.51.100.1:27005'),
  ];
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
  void close() {}
}

class _StreamHoldNet extends FakeNet {
  _StreamHoldNet({required this.holdGame, required this.scanHold, super.internet});

  final String holdGame;
  final Completer<void> scanHold;
  ListSink? listedSink;
  RowSink? foundSink;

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
    if (d.name == holdGame) {
      listedSink = listed;
      foundSink = found;
      await scanHold.future;
      return InternetResult(const <ServerRecord>[]);
    }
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
    bool Function(String host)? probeHost,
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
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    lastRequeryEps = List<Endpoint>.of(eps);
    for (final f in requeryReplies) {
      found?.call(f);
    }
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
