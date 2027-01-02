// 07 J16c: opening the Steam store page from "Not installed" is no game start.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

class _ExitCodeProcess implements Process {
  _ExitCodeProcess(this.pid, this._code);
  @override
  final int pid;
  final int _code;
  @override
  Future<int> get exitCode => Future<int>.value(_code);
  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('07 J16c: the Steam store page is no start: no recent game, no windows closed, no playing, no quiet time', () async {
    final fs = MemLibFs();
    final library = AppLibrary(catalog, Library(fs, r'C:\User'), fs: fs);
    final m = model();
    final launcher = FakeLauncher();
    final ui = ScriptUi()..answer = 'Steam Store';
    var launched = 0;
    final jc = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library)..onGameLaunched = () => launched++;
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.10', port: 27015),
      query: const Endpoint('198.51.100.10', 27015),
    );
    final out = await jc.connect(row, force: true);
    expect(ui.asked.single, startsWith('ask: Not installed'));
    expect(launcher.opened.single, 'https://store.steampowered.com/app/730/');
    expect(out.detail, 'store');
    expect(launched, 0, reason: 'Close all windows when a game starts must not fire for a store page');
    expect(m.recentGames, isNot(contains('Counter-Strike 2')));
    expect(jc.quiet(row), isFalse);
    expect(m.playing, '');
    expect(m.note, 'Opened the Steam store for 198.51.100.10:27015');
    jc.dispose();
    m.dispose();
  });

  test('Open in Steam (Path A) opens steam://store/<app> and triggers no launch side effects', () async {
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steam.exe', [1]);
    final reg = MapRegistry({
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam',
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamExe': r'C:\Steam\steam.exe',
    });
    final library = AppLibrary(catalog, Library(fs, r'C:\User'), fs: fs, registry: reg, windows: true);
    final m = model();
    final launcher = FakeLauncher();
    final ui = ScriptUi()..answer = 'Open in Steam';
    var launched = 0;
    final jc = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library)..onGameLaunched = () => launched++;
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.10', port: 27015),
      query: const Endpoint('198.51.100.10', 27015),
    );
    final out = await jc.connect(row, force: true);
    expect(ui.asked.single, startsWith('ask: Not installed'));
    expect(launcher.opened.single, 'steam://store/730');
    expect((out.kind, out.detail), ('steam', 'steam_store'));
    expect(launched, 0);
    expect(m.recentGames, isNot(contains('Counter-Strike 2')));
    expect(m.history.all, isEmpty);
    expect(jc.quiet(row), isFalse);
    expect(m.playing, '');
    expect(m.note, 'Opened in Steam.');
    jc.dispose();
    m.dispose();
  });

  test('Open in Steam (Path B gameRequired) uses steam://store for active apps, steam://install for delisted apps, and https store when Steam is absent', () async {
    final cod4 = catalog.byKey('callofduty4')!;
    final row = ListRow(
      ServerRecord(name: 'CoD4', game: cod4.name, players: 4, max: 16, map: 'mp_crash', pingMs: 25, host: '198.51.100.11', port: 28960),
      query: const Endpoint('198.51.100.11', 28960),
    );

    // Steam present -> Open in Steam (steam://store/<appId>).
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steam.exe', [1]);
    final reg = MapRegistry({
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam',
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamExe': r'C:\Steam\steam.exe',
    });
    final library = AppLibrary(catalog, Library(fs, r'C:\User'), fs: fs, registry: reg, windows: true);
    final m = model();
    final launcher = FakeLauncher();
    final ui = ScriptUi()..answer = 'Open in Steam';
    var launched = 0;
    final jc = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library)..onGameLaunched = () => launched++;
    final out = await jc.connect(row, force: true);
    expect(ui.asked.single, startsWith('ask: Game required'));
    expect(launcher.opened.single, 'steam://store/${cod4.steamApp}');
    expect((out.kind, out.detail), ('steam', 'steam_store'));
    expect(launched, 0);
    expect(m.history.all, isEmpty);
    expect(m.note, 'Opened in Steam.');
    jc.dispose();
    m.dispose();

    // Delisted Steam app (UT3, 13210) with Steam present keeps Install in Steam (steam://install/13210).
    final ut3 = catalog.byKey('ut3')!;
    final ut3Row = ListRow(
      ServerRecord(name: 'UT3 DM', game: ut3.name, players: 4, max: 16, map: 'DM-Deck', pingMs: 25, host: '198.51.100.12', port: 7777),
      query: const Endpoint('198.51.100.12', 7777),
    );
    final mDel = model();
    final launcherDel = FakeLauncher();
    final uiDel = ScriptUi()..answer = 'Install in Steam';
    final jcDel = JoinController(model: mDel, ui: uiDel, launcher: launcherDel, store: MemStore(), system: FakeSystem(), library: library);
    final outDel = await jcDel.connect(ut3Row, force: true);
    expect(uiDel.asked.single, startsWith('ask: Game required'));
    expect(launcherDel.opened.single, 'steam://install/13210');
    expect((outDel.kind, outDel.detail), ('steam', 'install'));
    expect(mDel.note, 'Opened in Steam.');
    jcDel.dispose();
    mDel.dispose();

    // Steam absent -> Steam Store (https://store.steampowered.com/app/<appId>/).
    final fs2 = MemLibFs();
    final library2 = AppLibrary(catalog, Library(fs2, r'C:\User'), fs: fs2, windows: true);
    final m2 = model();
    final launcher2 = FakeLauncher();
    final ui2 = ScriptUi()..answer = 'Steam Store';
    final jc2 = JoinController(model: m2, ui: ui2, launcher: launcher2, store: MemStore(), system: FakeSystem(), library: library2);
    final out2 = await jc2.connect(row, force: true);
    expect(ui2.asked.single, startsWith('ask: Game required'));
    expect(launcher2.opened.single, 'https://store.steampowered.com/app/${cod4.steamApp}/');
    expect(out2.kind, 'url');
    jc2.dispose();
    m2.dispose();
  });

  test('M9: Linux _hasSteamClient ignores empty leftover steamapps dir and IoProcessLauncher detects xdg-open failure', () async {
    final cod4 = catalog.byKey('callofduty4')!;
    final row = ListRow(
      ServerRecord(name: 'CoD4', game: cod4.name, players: 4, max: 16, map: 'mp_crash', pingMs: 25, host: '198.51.100.11', port: 28960),
      query: const Endpoint('198.51.100.11', 28960),
    );
    // Leftover empty ~/.local/share/Steam/steamapps without any Steam binary or script -> Steam Store (not Open in Steam).
    final fsEmpty = MemLibFs()..mkdirs('/home/u/.local/share/Steam/steamapps');
    final libEmpty = AppLibrary(catalog, Library(fsEmpty, '/home/u/.config/rehlsw'), fs: fsEmpty, windows: false, home: '/home/u');
    final m1 = model();
    final ui1 = ScriptUi()..answer = 'Steam Store';
    final launcher1 = FakeLauncher();
    final jc1 = JoinController(model: m1, ui: ui1, launcher: launcher1, store: MemStore(), system: FakeSystem(), library: libEmpty, windows: false);
    final out1 = await jc1.connect(row, force: true);
    expect(launcher1.opened.single, 'https://store.steampowered.com/app/${cod4.steamApp}/');
    expect(out1.kind, 'url');
    jc1.dispose();
    m1.dispose();

    // Real Steam marker (steam.sh) present -> Open in Steam.
    final fsReal = MemLibFs()
      ..mkdirs('/home/u/.local/share/Steam/steamapps')
      ..put('/home/u/.local/share/Steam/steam.sh', const [1]);
    final libReal = AppLibrary(catalog, Library(fsReal, '/home/u/.config/rehlsw'), fs: fsReal, windows: false, home: '/home/u');
    final m2 = model();
    final ui2 = ScriptUi()..answer = 'Open in Steam';
    final launcher2 = FakeLauncher();
    final jc2 = JoinController(model: m2, ui: ui2, launcher: launcher2, store: MemStore(), system: FakeSystem(), library: libReal, windows: false);
    final out2 = await jc2.connect(row, force: true);
    expect(launcher2.opened.single, 'steam://store/${cod4.steamApp}');
    expect((out2.kind, out2.detail), ('steam', 'steam_store'));
    jc2.dispose();
    m2.dispose();

    // Linux IoProcessLauncher.open('steam://store/...' and 'steam://install/...') report steamNotOpenText when xdg-open exits non-zero.
    final failingLauncher = IoProcessLauncher(
      isLinux: true,
      isWindows: false,
      startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async =>
          _ExitCodeProcess(99, 3),
    );
    expect(await failingLauncher.open('steam://store/550'), steamNotOpenText);
    expect(await failingLauncher.open('steam://install/550'), steamNotOpenText);
  });

  test('M11 & LOW15: _said does not leak across joins into Path A Open in Steam, and Open in Steam invalidates cache', () async {
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steam.exe', [1]);
    final reg = MapRegistry({
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam',
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamExe': r'C:\Steam\steam.exe',
    });
    final library = AppLibrary(catalog, Library(fs, r'C:\User'), fs: fs, registry: reg, windows: true);
    final m = model();
    final launcher = FakeLauncher();
    final ui = ScriptUi()..answer = 'Open in Steam';
    final jc = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library, windows: true);
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.10', port: 27015),
      query: const Endpoint('198.51.100.10', 27015),
    );

    // Prime SteamInstalled cache as not installed, and simulate a leftover notice from a prior join.
    expect(library.steamInstalled(730), isFalse);
    jc.flow.notice?.call('Stale notice from previous join');

    final out = await jc.connect(row, force: true);
    expect((out.kind, out.detail), ('steam', 'steam_store'));
    expect(m.note, 'Opened in Steam.', reason: 'stale _said must not leak onto Path A Open in Steam');

    // Immediately after Open in Steam, a new manifest is observed without waiting 60 s.
    fs.put(
      r'C:\Steam\steamapps\appmanifest_730.acf',
      utf8.encode('"AppState"\n{\n  "appid" "730"\n  "name" "Counter-Strike 2"\n  "StateFlags" "4"\n  "installdir" "Counter-Strike Global Offensive"\n}\n'),
    );
    expect(library.steamInstalled(730), isTrue);
    jc.dispose();
    m.dispose();
  });
}
