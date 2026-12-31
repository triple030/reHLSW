// 05 L28 game menu: Launch (the version choice with several installed), Open game folder (an existing
// folder, Explorer with the path as one argument), Add desktop shortcut (a link on the desktop under a free name, never
// overwriting). Fakes for the file system and process start.
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart' show DesktopPlatform, StubDesktopPlatform;
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/linux_runner.dart' show LinuxRunner, LinuxRunnerFs;
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Interactive;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' show isDeviceName;

import 'library_test.dart' show library;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// A file system and starter in memory.
class FakeSys {
  final Set<String> dirs = <String>{};
  final Map<String, List<int>> files = <String, List<int>>{};
  final List<(String, List<String>)> started = <(String, List<String>)>[];
  String? desk = r'C:\Users\player\Desktop';

  GameActionSys get sys => GameActionSys(
    isDir: dirs.contains,
    exists: (p) => dirs.contains(p) || files.containsKey(p),
    write: (p, b) {
      if (files.containsKey(p)) {
        throw StateError('overwrite $p');
      }
      files[p] = b;
    },
    start: (exe, args) async => started.add((exe, args)),
    desktop: () => desk,
  );
}

LibraryEntry entry(String id, String exe, {String title = 'Quake III Arena', String options = ''}) => LibraryEntry(id: id)
  ..title = title
  ..exePath = exe
  ..gameKey = 'quake3'
  ..launchOptions = options;

Finder key(String k) => find.byKey(ValueKey<String>(k));

class _WinDesktop extends StubDesktopPlatform {
  const _WinDesktop();

  @override
  bool get isWindows => true;

  @override
  String get folderOpener => r'C:\Windows\explorer.exe';
}

class _LinuxDesktop extends StubDesktopPlatform {
  const _LinuxDesktop();

  @override
  bool get isLinux => true;

  @override
  String get folderOpener => '/usr/bin/xdg-open';
}

class _ShortcutLinuxFs extends LinuxRunnerFs {
  const _ShortcutLinuxFs(this._execs, this._files);
  final Set<String> _execs;
  final Set<String> _files;

  @override
  bool fileExists(String path) => _execs.contains(path) || _files.contains(path);

  @override
  bool isExecutable(String path) => _execs.contains(path);

  @override
  bool dirExists(String path) => true;

  @override
  List<String> listDirs(String path) => const <String>[];

  @override
  List<String> listFiles(String path) => const <String>[];

  @override
  String? readText(String path, {int maxBytes = 4096}) => null;
}

void main() {
  late DesktopPlatform prevDesktop;
  setUp(() {
    prevDesktop = DesktopPlatform.current;
    DesktopPlatform.current = const _WinDesktop();
  });
  tearDown(() {
    DesktopPlatform.current = prevDesktop;
  });

  group('pure parts', () {
    test('16 X60b audit S-54: open game folder: only an existing folder, Explorer by its full path with the folder as one argument', () async {
      final f = FakeSys();
      final e = entry('a', '/mock/games/quake3/quake3.exe');
      expect(await openGameFolder(e, f.sys), 'The game folder does not exist.');
      expect(f.started, isEmpty);
      f.dirs.add(r'\mock\games\quake3');
      expect(await openGameFolder(e, f.sys), '');
      expect(f.started.single.$1.toLowerCase(), endsWith('explorer.exe'));
      expect(f.started.single.$1, DesktopPlatform.current.folderOpener, reason: 'never a bare name the search path resolves');
      expect(f.started.single.$2, <String>[r'\mock\games\quake3']);
    });

    test('shortcut names: no characters Windows refuses, never an existing file (" (2)")', () {
      expect(shortcutName('Quake 3: "Arena" / CTF?'), 'Quake 3 Arena CTF');
      expect(shortcutName('...'), 'Game');
      expect(shortcutName('CON'), 'Game CON');
      expect(shortcutName('nul'), 'Game nul');
      expect(shortcutName('CON.txt'), 'Game CON.txt');
      expect(shortcutName('COM1.2'), 'Game COM1.2');
      expect(isDeviceName(shortcutName('CON.txt')), isFalse);
      expect(isDeviceName(shortcutName('COM1.2')), isFalse);
      // UTF-16 surrogate pair at boundary (U+10400 = 0xD801 0xDC00) must never split into a lone high surrogate.
      final splitAt79 = shortcutName('${'a' * 79}\u{10400}');
      expect(splitAt79, 'a' * 79);
      expect(utf8.decode(utf8.encode(splitAt79)), splitAt79);
      final fitsAt80 = shortcutName('${'a' * 78}\u{10400}z');
      expect(fitsAt80, '${'a' * 78}\u{10400}');
      expect(fitsAt80.length, 80);
      expect(utf8.decode(utf8.encode(fitsAt80)), fitsAt80);
      final have = <String>{'/mock/desk/Quake.lnk', '/mock/desk/Quake (2).lnk'};
      expect(freeShortcutPath('/mock/desk', 'Quake', have.contains), '/mock/desk/Quake (3).lnk');
    });

    test('Linux desktop shortcut for a Windows .exe checks the actual target and uses LinuxRunner', () {
      DesktopPlatform.current = const _LinuxDesktop();
      final f = FakeSys()
        ..desk = '/home/alice/Desktop'
        ..dirs.add('/home/alice/Desktop')
        ..files['/home/alice/Games/HL/hl.exe'] = const <int>[];
      final e = entry('hl', '/home/alice/Games/HL/hl.exe', title: 'Half-Life', options: '-game cstrike');
      final plan = planStart(joinEntryOf(e), windows: false);
      expect(plan.spec!.file, 'wine');
      final runner = LinuxRunner(
        fs: const _ShortcutLinuxFs(
          <String>{'/usr/bin/wine'},
          <String>{'/home/alice/Games/HL/hl.exe'},
        ),
        environment: const <String, String>{'HOME': '/home/alice', 'PATH': '/usr/bin:/bin'},
      );
      expect(
        addDesktopShortcut(plan, 'Half-Life', f.sys, linuxRunner: runner),
        'Shortcut added: Half-Life.desktop',
      );
      final text = utf8.decode(f.files['/home/alice/Desktop/Half-Life.desktop']!);
      expect(text, contains('Exec='));
      expect(text, contains('/usr/bin/wine'));
      expect(text, contains('/home/alice/Games/HL/hl.exe'));
      expect(text, contains('-game'));
      expect(text, contains('cstrike'));
      expect(text, contains('Path=/home/alice/Games/HL'));
    });

    test('desktop shortcut: a shell link to the program with its options and folder; the second one gets " (2)"', () {
      final f = FakeSys()
        ..desk = '/mock/desktop'
        ..dirs.add('/mock/desktop')
        ..files['/mock/games/quake3/quake3.exe'] = const <int>[];
      final e = entry('a', '/mock/games/quake3/quake3.exe', options: '+set fs_game osp');
      expect(addDesktopShortcut(planStart(joinEntryOf(e), windows: true), 'Quake III Arena', f.sys), 'Shortcut added: Quake III Arena.lnk');
      expect(addDesktopShortcut(planStart(joinEntryOf(e), windows: true), 'Quake III Arena', f.sys), 'Shortcut added: Quake III Arena (2).lnk');
      final link = Uint8List.fromList(f.files['/mock/desktop/Quake III Arena.lnk']!);
      // header size and the shell link class id
      expect(link.sublist(0, 4), <int>[0x4C, 0, 0, 0]);
      expect(link.sublist(4, 20), <int>[0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
      expect(linkUnicodePath(link), '/mock/games/quake3/quake3.exe');
      bool holds(String t) {
        final want = <int>[for (final c in t.codeUnits) ...<int>[c & 0xff, c >> 8]];
        for (var i = 0; i + want.length <= link.length; i++) {
          var ok = true;
          for (var k = 0; k < want.length && ok; k++) {
            ok = link[i + k] == want[k];
          }
          if (ok) {
            return true;
          }
        }
        return false;
      }

      expect(holds('+set fs_game osp'), isTrue);
      expect(holds('/mock/games/quake3'), isTrue);
    });

    test('desktop shortcut: no program or no desktop: a note, nothing written', () {
      final f = FakeSys()..desk = null;
      final e = entry('a', '/mock/games/quake3/quake3.exe');
      expect(addDesktopShortcut(planStart(joinEntryOf(e), windows: true), 'Q', f.sys), 'The game program does not exist.');
      f.files['/mock/games/quake3/quake3.exe'] = const <int>[];
      expect(addDesktopShortcut(planStart(joinEntryOf(e), windows: true), 'Q', f.sys), 'The desktop folder was not found.');
      expect(f.files.length, 1);
    });
  });

  testWidgets('game menu: Launch, Open game folder and Add desktop shortcut are on for an installed game; Launch with two versions asks', (t) async {
    final f = FakeSys()
      ..desk = '/mock/desktop'
      ..dirs.addAll(<String>['/mock/desktop', r'\mock\games\quake3'])
      ..files['/mock/games/quake3/quake3'] = const <int>[]
      ..files['/mock/games/quake3/ioquake3'] = const <int>[];
    gameActionSys = f.sys;
    addTearDown(() => gameActionSys = GameActionSys.real());
    final lib = library(entries: <LibraryEntry>[entry('a', '/mock/games/quake3/quake3'), entry('b', '/mock/games/quake3/ioquake3', title: 'ioquake3')]);
    final m = model(net: q3Net());
    m.togglePin(q3);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final launcher = FakeLauncher();
    t.view.physicalSize = const Size(1200, 744);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RehlswApp(ui: UiSettings(m.settings), model: m, launcher: launcher, store: MemStore(), system: FakeSystem(), library: lib));
    await t.pump();
    Future<void> menu() async {
      await t.tap(key('game:$q3'), buttons: kSecondaryButton);
      await t.pumpAndSettle();
    }

    await menu();
    // Install client... opens the official install of the game's free client (08 GD5)
    for (final l in ['Launch', 'Choose version...', 'Game options...', 'Open game folder', 'Add desktop shortcut', 'Refresh servers', 'Add a server...', 'Install client...']) {
      expect(t.widget<Interactive>(key('game-menu:$l')).onTap, isNotNull, reason: l);
    }
    await t.tap(key('game-menu:Open game folder'));
    await t.pumpAndSettle();
    expect(f.started.single.$1.toLowerCase(), endsWith('explorer.exe'));
    expect(f.started.single.$2, <String>[r'\mock\games\quake3']);
    await menu();
    await t.tap(key('game-menu:Add desktop shortcut'));
    await t.pumpAndSettle();
    // several versions: the first of the library list (by title)
    expect(f.files.keys, contains('/mock/desktop/ioquake3.lnk'));
    // two versions: the version choice of the join, then the pick starts without a server
    await menu();
    await t.tap(key('game-menu:Launch'));
    await t.pumpAndSettle();
    expect(key('choose:b'), findsOneWidget);
    await t.tap(key('choose:b'));
    await t.pumpAndSettle();
    await t.tap(key('join-button:Start'));
    await t.pumpAndSettle();
    expect(launcher.started.single.file, '/mock/games/quake3/ioquake3');
    expect(launcher.started.single.args.any((a) => a.contains('connect')), isFalse);
    // Choose version...: the same dialog; the pick is kept for joins (join.pick.GAME), Launch then starts it without asking
    await menu();
    await t.tap(key('game-menu:Choose version...'));
    await t.pumpAndSettle();
    expect(key('join-dialog:Choose a version'), findsOneWidget);
    await t.tap(key('choose:a'));
    await t.pump(const Duration(milliseconds: 400));
    // 08 G0g: a choice, not a start
    await t.tap(key('join-button:OK'));
    await t.pumpAndSettle();
    expect(m.settings.get('join.pick.$q3'), 'a');
    expect(launcher.started.length, 1);
    await menu();
    await t.tap(key('game-menu:Launch'));
    await t.pumpAndSettle();
    expect(key('join-dialog:Choose a version'), findsNothing);
    expect(launcher.started.last.file, '/mock/games/quake3/quake3');
  });
}
