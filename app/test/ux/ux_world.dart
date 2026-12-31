// The UX crawler's world (13 S56a, design rules): every window kind of the app on fakes, opened in a look. Nothing here
// touches the network, starts a program or opens a system dialog: the swappable seams record what would have happened.
import 'dart:ui' as dui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart' show SettingsTab;
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/games/games_window.dart' show openMasterServers;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/window_timing.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show JobObject, LibraryEntry, ServerRecord;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import '../games_dialogs_test.dart' show library, q3Id;
import '../min_width_text_test.dart' show loadRealFonts;
import '../model_test.dart' show q3, q3Net;
import '../rcon_band_test.dart' show FakeRcon;
import '../skins_support.dart';
import '../support.dart';

/// The looks the crawler runs in: the four skins and the four themes of reHLSW Retro.
const List<String> uxLooks = everySkin;

/// A look as a file name part.
String lookFile(String look) => look.toLowerCase().replaceAll(' ', '-');

/// The view of a crawl: the Servers window with its shadow margins.
const Size uxSize = Size(1200, 800);

/// One window kind in one state: what the crawler opens before it lists and operates.
class UxScene {
  const UxScene(
    this.window, {
    this.show = '',
    this.tab = ServersTab.internet,
    this.info = false,
    this.rcon = false,
    this.filters = false,
    this.overlay = false,
    this.settingsTab,
    this.after,
    this.deep = true,
    this.select = true,
    this.again = const <String>{},
    this.games = true,
  });

  /// The library holds games; false: none (a join asks for the game).
  final bool games;

  /// A second state of a window listed before: only these kinds are operated again, nothing is listed or checked
  /// as a whole.
  final Set<String> again;

  /// A row of the list is selected (the usual state: Connect, Rcon and the bands have their server).
  final bool select;

  /// The name in the inventory.
  final String window;

  /// The check run state (`--show=`) that opens it; empty: the Servers window alone.
  final String show;
  final ServersTab tab;
  final bool info, rcon, filters;

  /// A window over the Servers window: only what lies over it is listed.
  final bool overlay;
  final SettingsTab? settingsTab;

  /// Further steps after the window is up.
  final Future<void> Function(WidgetTester t, UxWorld w)? after;

  /// Menus and dialogs an element opens are operated too.
  final bool deep;
}

/// Everything behind one open scene.
class UxWorld {
  UxWorld(this.model, this.ui, this.net, this.launcher, this.system, this.store, this.lib, this.fx, this.log);
  final ServersModel model;
  final UiSettings ui;
  final FakeNet net;
  final FakeLauncher launcher;
  final FakeSystem system;
  final MemStore store;
  final AppLibrary lib;

  /// What the fakes were asked to do (a folder opened, a program started, a window call, the clipboard).
  final List<String> fx;

  /// Lines the app would write into errors.log.
  final List<String> log;

  /// Everything a click may change besides the picture.
  String digest() => <Object?>[
    model.tab,
    model.game,
    model.view.length,
    model.selection.length,
    model.note,
    model.ignored.length,
    for (final n in model.lists.names) '$n:${model.lists.entries(n).length}',
    model.history.all.length,
    model.settings.ini.toString(),
    model.settings.zoomStep,
    net.scans,
    net.requeries,
    net.lives.length,
    net.probed.length,
    net.lanSearches,
    net.cleared,
    launcher.started.length,
    launcher.opened.length,
    store.data.toString(),
    lib.lib.entries.length,
    for (final e in lib.lib.entries) '${e.title}|${e.exePath}',
    fx.length,
  ].join('|');
}

/// A desktop that records and never shows a system dialog.
class FakeDesk extends DesktopPlatform {
  FakeDesk(this.fx);
  final List<String> fx;
  @override
  bool get isWindows => true;
  @override
  bool get isLinux => false;
  @override
  String get folderOpener => 'explorer.exe';
  @override
  Future<bool> registerDeepLink(String exePath) async {
    fx.add('registerDeepLink');
    return true;
  }

  @override
  Future<bool> unregisterDeepLink(String exePath) async {
    fx.add('unregisterDeepLink');
    return true;
  }
  @override
  Future<String?> pickExe(String title) async {
    fx.add('pickExe $title');
    return null;
  }

  @override
  Future<String?> pickGameFile(String title) async {
    fx.add('pickGameFile $title');
    return null;
  }

  @override
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) async {
    fx.add('pickOpenFile $title');
    return null;
  }

  @override
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) async {
    fx.add('pickSaveFile $title');
    return null;
  }

  @override
  Future<String?> pickImage(String title) async {
    fx.add('pickImage $title');
    return null;
  }

  @override
  Future<String?> pickFolder(String title) async {
    fx.add('pickFolder $title');
    return null;
  }

  @override
  int? freeBytes(String path) => 64 << 30;
  @override
  String? desktopDir() => r'C:\Users\x\Desktop';
  @override
  List<int>? itemIdList(String path) => null;
  @override
  void openFolder(String path) => fx.add('openFolder $path');
  @override
  void revealFile(String filePath) => fx.add('revealFile $filePath');
  @override
  void openHttpsUrl(String url) => fx.add('openHttpsUrl $url');
  @override
  JobObject? jobFor(int pid) => null;
  @override
  Set<String> runningNames() => const <String>{};
  @override
  Future<List<String>> fontFamilies() async => const <String>['Tahoma', 'Lucida Sans Unicode'];
}

/// A join system whose file dialog is recorded.
class UxSystem extends FakeSystem {
  UxSystem(this.fx);
  final List<String> fx;
  @override
  Future<String?> pickExe(String title) async {
    fx.add('join pickExe $title');
    return picked;
  }
}

/// The games of the crawler's library: a program, a Steam game, a client. Ids as library.json holds them (an entry
/// with another id is never read, and Duplicate cannot copy it).
List<LibraryEntry> uxEntries() => <LibraryEntry>[
  LibraryEntry(id: q3Id)
    ..title = 'Quake 3 Arena'
    ..exePath = r'C:\Games\Quake3\quake3.exe'
    ..gameKey = 'quake3'
    ..buildVersion = '1.32c',
  LibraryEntry(id: '00000000-0000-4000-8000-0000000000c2')
    ..title = 'Counter-Strike 2'
    ..gameKey = 'counterstrike2'
    ..steamAppId = 730,
  LibraryEntry(id: '00000000-0000-4000-8000-0000000000e1')
    ..title = 'Wolfenstein: Enemy Territory'
    ..exePath = r'C:\Games\ET\etl.exe'
    ..gameKey = 'wolfenstein_et'
    ..clientName = 'ET: Legacy'
    ..clientRelease = '2.83',
];

DesktopPlatform? _realDesk;
GameActionSys? _realSys;

/// The seams of one test: set before the first scene, taken back at its end.
void uxSeams(WidgetTester t, List<String> fx, List<String> log) {
  _realDesk ??= DesktopPlatform.current;
  _realSys ??= gameActionSys;
  DesktopPlatform.current = FakeDesk(fx);
  gameActionSys = _fakeSys = GameActionSys(
    isDir: (_) => true,
    exists: (_) => true,
    write: (p, _) => fx.add('write $p'),
    start: (exe, args) async => fx.add('start $exe'),
    desktop: () => r'C:\Users\x\Desktop',
  );
  WindowTiming.log = log.add;
  GameOptionsBody.openUserGames = () => fx.add('openUserGames');
  // as main wires it: a game's "Master servers..." opens Settings at that game (08 G23c)
  openMasterServers = (k) {
    SettingsHost.pendingMasterGame = k;
    WindowViews.instance.openSettings?.call();
  };
  dialogWindows = false;
  EditableText.debugDeterministicCursor = true;
  final msg = t.binding.defaultBinaryMessenger;
  for (final name in const <String>['rehlsw/window']) {
    msg.setMockMethodCallHandler(MethodChannel(name), (call) async {
      // openWindow answers "no window": every further window opens inside the Servers window, as where there is no runner
      if (call.method != 'openWindow') {
        fx.add('window ${call.method}');
      }
      return null;
    });
  }
  msg.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    switch (call.method) {
      case 'Clipboard.setData':
        fx.add('clipboard set');
        return null;
      case 'Clipboard.getData':
        return <String, Object?>{'text': '198.51.100.77:27960'};
      case 'Clipboard.hasStrings':
        return <String, Object?>{'value': true};
    }
    return null;
  });
  addTearDown(() {
    DesktopPlatform.current = _realDesk!;
    gameActionSys = _realSys!;
    WindowTiming.log = null;
    GameOptionsBody.openUserGames = null;
    openMasterServers = null;
    EditableText.debugDeterministicCursor = false;
    SettingsHost.sampleTab = null;
    MenuShots.on = false;
    msg.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null);
    msg.setMockMethodCallHandler(SystemChannels.platform, null);
  });
}

bool _warm = false;

GameActionSys? _fakeSys;

/// The game actions (start, shortcut, folder) still go to the crawler's fake.
bool uxFakeSys() => identical(gameActionSys, _fakeSys);

/// Opens [s] in [look]: a new model, a new library, the app pumped, the scene's state shown.
Future<UxWorld> uxOpen(WidgetTester t, String look, UxScene s, List<String> fx, List<String> log, {Size size = uxSize, int textStep = 0}) async {
  final net = q3Net()
    ..lan = <ServerRecord>[
      rec('Lan Arena', '192.168.1.20', 27960, players: 3, ping: 1),
      rec('Lan Duel', '192.168.1.21', 27960, players: 2, ping: 2),
    ];
  final settings = plat.Settings()
    ..zoomStep = textStep
    ..set('games.pinned', 'quake3,xonotic,counterstrike2');
  // a fixed clock: no label moves with the time of day
  final m = model(net: net, settings: settings, now: () => DateTime(2026, 12, 7, 12));
  useSkin(m, look);
  m.history
    ..record(q3, '198.51.100.10', 27960, 0, 'Frag Arena')
    ..record(q3, '198.51.100.11', 27960, 0, 'Rail Only');
  m.chooseGame(q3);
  await t.runAsync(() async {
    if (!_warm) {
      _warm = true;
      await loadFonts();
      await loadRealFonts();
    }
    await Future<void>.delayed(Duration.zero);
  });
  final ui = UiSettings(m.settings)
    ..setInfo(s.info)
    ..setRcon(s.rcon)
    ..setFilters(s.filters);
  final launcher = FakeLauncher();
  final system = UxSystem(fx);
  final store = MemStore();
  final lib = library(entries: s.games ? uxEntries() : const <LibraryEntry>[]);
  SettingsHost.sampleTab = s.settingsTab;
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  final w = UxWorld(m, ui, net, launcher, system, store, lib, fx, log);
  await t.pumpWidget(
    RehlswApp(
      ui: ui,
      model: m,
      launcher: launcher,
      store: store,
      system: system,
      library: lib,
      show: s.show,
      rconOpen: (host, port, pw, set, {user = ''}) => FakeRcon(pw, 'Q3'),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  if (s.tab != ServersTab.internet) {
    m.setTab(s.tab);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }
  if (s.select && !s.overlay && m.view.isNotEmpty) {
    m.select(m.view.first);
    await t.pump();
  }
  if (s.show.isNotEmpty) {
    // the check run state opens 3 s after the start
    await t.pump(const Duration(seconds: 3));
    await t.pump();
  }
  await s.after?.call(t, w);
  await uxSettle(t);
  return w;
}

/// Lets animations, double click times and answers end.
Future<void> uxSettle(WidgetTester t) async {
  await t.pump();
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  await t.pump(const Duration(milliseconds: 350));
  await t.pump(const Duration(milliseconds: 350));
}

/// Closes the scene: the tree goes, its timers end.
Future<void> uxClose(WidgetTester t, UxWorld? w) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
  w?.fx.clear();
  w?.log.clear();
}

/// The picture of the view as drawn now (raw RGBA).
Future<Uint8List> uxShot(WidgetTester t, {bool png = false}) async {
  late Uint8List out;
  final size = t.view.physicalSize;
  await t.runAsync(() async {
    final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
    final img = await layer.toImage(Offset.zero & size);
    final bd = await img.toByteData(format: png ? dui.ImageByteFormat.png : dui.ImageByteFormat.rawRgba);
    out = bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
    img.dispose();
  });
  return out;
}

/// How many pixels of two pictures differ (0: the same picture).
int uxDiff(Uint8List a, Uint8List b) {
  if (a.length != b.length) {
    return a.length ~/ 4;
  }
  final x = ByteData.sublistView(a), y = ByteData.sublistView(b);
  var n = 0;
  final words = a.length ~/ 4;
  for (var i = 0; i < words; i++) {
    if (x.getUint32(i * 4) != y.getUint32(i * 4)) {
      n++;
    }
  }
  return n;
}

/// Types the rcon password of the fake server and connects (the band's connected state).
Future<void> uxRconConnect(WidgetTester t, UxWorld w) async {
  final pw = find.byKey(const ValueKey<String>('rcon:password'));
  final go = find.byKey(const ValueKey<String>('rcon:connect'));
  if (pw.evaluate().isEmpty || go.evaluate().isEmpty) {
    return;
  }
  final field = find.descendant(of: pw, matching: find.byType(EditableText));
  if (field.evaluate().isEmpty) {
    return;
  }
  await t.enterText(field.first, 'secret');
  await t.pump();
  await t.tap(go.first, warnIfMissed: false);
  await t.pump();
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  await t.pump(const Duration(milliseconds: 700));
}

/// Every window kind and state the crawler knows. The Servers window first: its tabs and bands share most controls,
/// each is operated where it shows first.
const List<UxScene> uxScenes = <UxScene>[
  UxScene('servers'),
  UxScene('servers-none', select: false, again: <String>{'button', 'tool', 'menu-word', 'toggle'}),
  UxScene('servers-filters', filters: true),
  UxScene('servers-info', info: true),
  UxScene('servers-rcon', rcon: true),
  UxScene('servers-rcon-on', rcon: true, after: uxRconConnect),
  UxScene('servers-lists', tab: ServersTab.lists),
  UxScene('servers-history', tab: ServersTab.history),
  UxScene('servers-lan', tab: ServersTab.lan),
  UxScene('games', show: 'games-window', overlay: true),
  UxScene('game-options', show: 'game-options', overlay: true),
  UxScene('settings-interface', show: 'settings', overlay: true, settingsTab: SettingsTab.interfaceTab),
  UxScene('settings-masters', show: 'settings-masters', overlay: true, settingsTab: SettingsTab.masters),
  UxScene('settings-games', show: 'settings-games', overlay: true, settingsTab: SettingsTab.games),
  UxScene('server-info', show: 'info-window', overlay: true),
  UxScene('sources', show: 'sources', overlay: true),
  UxScene('server-lists', show: 'server-lists', overlay: true),
  UxScene('add-server', show: 'add-server', overlay: true),
  UxScene('ignored-servers', show: 'ignored', overlay: true),
  UxScene('password', show: 'password', overlay: true),
  UxScene('choose-version', show: 'choose', overlay: true),
  UxScene('game-required', show: 'connect', overlay: true, games: false),
  UxScene('tray-notice', show: 'tray-notice', overlay: true),
  UxScene('note', show: 'note', overlay: true),
  UxScene('update-offer', show: 'update-offer', overlay: true),
  UxScene('steam-key-hint', show: 'steam-key-hint', overlay: true),
  UxScene('whats-new', show: 'whats-new', overlay: true),
  UxScene('add-game-program', show: 'dialog-add-game-program', overlay: true),
  UxScene('add-game-tie', show: 'dialog-add-game-tie', overlay: true),
  UxScene('add-game-name', show: 'dialog-add-game-name', overlay: true),
  UxScene('add-game-servers', show: 'dialog-add-game-servers', overlay: true),
  UxScene('add-game-servers-many', show: 'dialog-add-game-servers-many', overlay: true),
  UxScene('add-game-join', show: 'dialog-add-game-join', overlay: true),
  UxScene('add-game-more', show: 'dialog-add-game-more', overlay: true),
  UxScene('add-game-advanced', show: 'dialog-add-game-advanced', overlay: true),
  UxScene('add-game-import', show: 'dialog-add-game-import', overlay: true),
  UxScene('rename', show: 'dialog-rename', overlay: true),
  UxScene('launcher', show: 'dialog-launcher', overlay: true),
  UxScene('new-game', show: 'dialog-new-game', overlay: true),
  UxScene('install', show: 'dialog-install', overlay: true),
  UxScene('install-official', show: 'dialog-official', overlay: true),
  UxScene('license', show: 'dialog-license', overlay: true),
  UxScene('preparing', show: 'dialog-preparing', overlay: true),
  UxScene('progress', show: 'dialog-progress', overlay: true),
  UxScene('progress-done', show: 'dialog-progress-done', overlay: true),
  UxScene('uninstall', show: 'dialog-uninstall', overlay: true),
  UxScene('problem-log', show: 'dialog-problem-log', overlay: true),
  UxScene('move-library', show: 'dialog-move-library', overlay: true),
  UxScene('redist', show: 'dialog-redist', overlay: true),
  UxScene('credits', show: 'dialog-credits', overlay: true),
  UxScene('game-files', show: 'dialog-game-files', overlay: true),
];

/// Opens [window] of the crawler's scenes in [look] and runs [check], then closes the scene.
Future<void> inScene(WidgetTester t, String look, String window, Future<void> Function(UxWorld w) check, {Size size = uxSize, int textStep = 0}) async {
  final fx = <String>[], log = <String>[];
  uxSeams(t, fx, log);
  addTearDown(t.view.reset);
  final s = uxScenes.firstWhere((s) => s.window == window);
  final w = await uxOpen(t, look, s, fx, log, size: size, textStep: textStep);
  await check(w);
  await uxClose(t, w);
}
