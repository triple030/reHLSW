import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as dui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/io.dart' show DirCatalogFiles, IoLibFs, openLogSocket, openUconSocket;
import 'package:rehlsw_core/rehlsw_core.dart' show arma3Have, BanList, BoundLog, Catalog, counted, dayzHave, DebugLog, LanKnown, DeepLink, ProcessLauncher, ProtectedStore, JoinEntry, MatchStore, RconClient;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'core/ban_store.dart';
import 'core/check_run.dart';
import 'core/clean_exit.dart';
import 'core/crash_report.dart';
import 'core/debug_log_file.dart';
import 'core/desktop.dart';
import 'core/env.dart';
import 'core/error_log.dart';
import 'core/feed_auth.dart';
import 'core/file_reload.dart';
import 'core/game_actions.dart' show gameActionSys;
import 'core/geo_service.dart';
import 'core/ipc_opens.dart';
import 'core/join.dart';
import 'core/lang.dart';
import 'core/launch.dart' show findServersOf;
import 'core/library.dart';
import 'core/linux_runner.dart';
import 'core/map_preview.dart';
import 'core/net.dart';
import 'core/perf_net.dart';
import 'core/perf_probe.dart';
import 'core/rcon.dart';
import 'core/rows.dart';
import 'core/servers_model.dart';
import 'core/services.dart';
import 'core/settings_controller.dart' show SettingsController, SettingsTab, copyLanguages;
import 'core/shutdown_hooks.dart';
import 'core/start_windows.dart';
import 'core/steam_key.dart';
import 'core/tray_menu.dart';
import 'core/ui_settings.dart';
import 'core/ux_sweep.dart';
import 'theme/tracker_scheme.dart';
import 'ui/app_shell.dart';
import 'ui/games/add_game_window.dart' show AddGameHooks;
import 'ui/games/dialog_frame.dart';
import 'ui/games/game_file_problems.dart' show gameFileProblemsHook;
import 'ui/games/game_options.dart';
import 'ui/games/games_window.dart';
import 'ui/servers/bottom_parts.dart' show ChoiceBox;
import 'ui/servers/info_window.dart';
import 'ui/servers/lists_parts.dart';
import 'ui/servers/server_list.dart' show ServerListController;
import 'ui/servers/servers_window.dart';
import 'ui/servers/sources_window.dart';
import 'ui/settings/settings_window.dart';
import 'ui/widgets/menus.dart';
import 'ui/widgets/paint.dart';
import 'ui/window/dialog_window.dart';
import 'ui/window/live_size.dart';
import 'ui/window/native_popup.dart';
import 'ui/window/native_window.dart';
import 'ui/window/resize_watch.dart';
import 'ui/window/window_frame.dart';
import 'ui/window/window_ready.dart';
import 'ui/window/window_timing.dart';
import 'ui/window/window_trace.dart';
import 'ui/window/window_views.dart';

export 'ui/app_shell.dart';

/// Uncaught errors after the start write a local crash report, while an error out of the start itself triggers the update trial rollback.
CrashHooks? _crash;

Future<String?> _nativeFileDialog({
  required String mode,
  required String title,
  String? initialDir,
  String? defaultName,
  List<String> extensions = const <String>[],
}) => NativeWindow.instance.fileDialog(
  mode: mode,
  title: title,
  initialDir: initialDir,
  defaultName: defaultName,
  extensions: extensions,
);

/// Arguments: `--bright` / `--dark` set and keep the theme; `--density=compact|default|large` sets and keeps the size preset;
/// `--text=N` sets and keeps the text step; `--sidebar=0|1`; `--show=row-menu|game-popup|list-menu`;
/// `--game=NAME` chooses the Internet game; `--tab=Internet|Lists|History|Lan` opens a tab; `--info` / `--filters` show a band.
void main(List<String> args) {
  appClock.start();
  WidgetsFlutterBinding.ensureInitialized();
  final log = ErrorLog();
  FlutterError.onError = (d) => log.add('${d.exception}\n${d.stack}');
  PlatformDispatcher.instance.onError = (e, st) {
    log.add('$e\n$st');
    // the program lives on: the report only
    _crash?.uncaught(e, st);
    return true;
  };
  try {
    unawaited(
      _start(startArgs(args), log).catchError((Object e, StackTrace st) {
        log.add('$e\n$st');
        unawaited(_crash?.startFailed(e, st));
      }),
    );
  } on Object catch (e, st) {
    log.add('$e\n$st');
    rethrow;
  }
}

Future<void> _start(List<String> args, ErrorLog log) async {
  String? arg(String name) => args.where((a) => a.startsWith('--$name=')).map((a) => a.substring(name.length + 3)).firstOrNull;
  // 16 X100: a check run starts no program, opens no link and stays on the loopback; set before any part is built
  final check = CheckRun.current = CheckRun.of(args);
  DesktopPlatform.current = check.desktop(DesktopPlatform.current);
  DesktopPlatform.nativeFileDialog = _nativeFileDialog;
  gameActionSys = check.actions(gameActionSys);
  // 13 S95a: a check run takes no input; its menus stay open for their shots whatever the windows' focus does
  OpenPopups.follow = !check.on;
  NativePopup.enabled = !check.on;
  final paths = AppPaths.resolve();
  // 13 S6a: a data folder that takes no file (read only, missing drive): the program starts and says so once
  var writable = true;
  try {
    Directory(paths.user).createSync(recursive: true);
    writable = const plat.IoFs().writable(paths.user, pid);
  } on FileSystemException {
    writable = false;
  }
  log.path = '${paths.user}${Platform.pathSeparator}errors.log';
  final link = args.where(DeepLink.looks).firstOrNull;
  final debugLogPath = DebugLogFile.resolvePath(
    args,
    Platform.environment,
    userDir: paths.user,
    skipEnv: link != null,
  );
  final preLockDebug = <(String, String)>[];
  DebugLogFile? debugLog;
  DebugPerfMonitor? perfMonitor;
  if (debugLogPath != null) {
    DebugLog.sink = (tag, msg) {
      if (preLockDebug.length < 64) {
        preLockDebug.add((tag, msg));
      }
    };
    log.onAdd = (text) {
      if (DebugLog.enabled) {
        DebugLog.log('err', text);
      }
    };
    final sys = plat.SystemInfo.current;
    final tz = DateTime.now().timeZoneOffset;
    final tzSign = tz.isNegative ? '-' : '+';
    final tzH = tz.inHours.abs().toString().padLeft(2, '0');
    final tzM = (tz.inMinutes.abs() % 60).toString().padLeft(2, '0');
    DebugLog.log(
      'app',
      'start version=$appVersion os=${sys.os}/${sys.arch} portable=${paths.portable} writable=$writable tz=$tzSign$tzH:$tzM log=${DebugLogFile.scrubUserPaths(debugLogPath)}',
    );
  }
  // 13 S52d: a slow further window notes its times
  WindowTiming.log = log.add;
  // 16 X90c: a safety bound that cut data says so in errors.log
  BoundLog.sink = log.add;
  // 07 J4a: a failed join leaves its trace
  JoinController.failureSink = log.add;
  // the UX sweep (check runs only): every further window's times into --ux-log=FILE
  final uxLog = arg('ux-log');
  if (uxLog != null && arg('shot') != null) {
    UxSweep.start(uxLog);
    UxSweep.repeat = (int.tryParse(arg('ux-repeat') ?? '') ?? 1).clamp(1, 50);
    WindowTiming.trace = (kind, title, total, made, build, raster, shown) => UxSweep.line(<Object>['window', kind, title, total, made, build, raster, shown ? 'shown' : 'never']);
    // window openings and every frame on one clock (13 S52d, S52g)
    WindowTrace.sink = (what, at) => UxSweep.line(<Object>['mark', what, at ~/ 1000]);
    SchedulerBinding.instance.addTimingsCallback((List<dui.FrameTiming> l) {
      for (final f in l) {
        UxSweep.line(<Object>[
          'frame',
          f.timestampInMicroseconds(dui.FramePhase.vsyncStart) ~/ 1000,
          f.timestampInMicroseconds(dui.FramePhase.rasterStart) ~/ 1000,
          f.timestampInMicroseconds(dui.FramePhase.rasterFinish) ~/ 1000,
          f.buildDuration.inMilliseconds,
          f.rasterDuration.inMilliseconds,
        ]);
      }
    });
  }
  final uxBusy = args.contains('--ux-busy') && arg('shot') != null;
  PerfProbe.mark('paths');
  final env = AppEnv.load(paths, errorLine: log.add);
  ShutdownHooks.register(env.closeNetwork);
  MapPreviewLoader.setUserDataDir(paths.user);
  MapPreviewLoader.setShippedDataDir(paths.shipped);
  ShutdownHooks.register(MapPreviewLoader.clearCache);
  PerfProbe.mark('env');
  GeoService.instance.setEnabled(env.settings.getBool(GeoService.enabledSettingKey, true));
  unawaited(GeoService.instance.ensureLoaded(baseDir: paths.shipped));
  // 13 S64, S65: the shipped language files copied into data/lang, the chosen language used from the first frame
  final langs = Lang.files(const plat.IoFs(), paths.shipped, paths.user);
  if (arg('shot') == null) {
    // a read-only data folder starts all the same (13 S64)
    copyLanguages(const plat.IoFs(), paths.shipped, paths.user);
  }
  Lang.load(langs, env.settings.language);
  GameIcon.dir = paths.icons;
  ServersModel.iconExists = GameIcon.exists;
  GameOptionsBody.openUserGames = () => openUserGamesFolder(paths.data); // Add a version... (08 G23)
  SettingsController.gamesDir = paths.data; // games_user.yml (13 S19c Delete game, S19e master servers)
  // every game icon decoded in the background; the first frame waits for it at most 1 s (icons never pop in)
  final icons = GameIconCache.warm(paths.icons);
  TrackerSchemeRegistry.loadUserDir(const plat.IoFs(), paths.user);
  final ui = UiSettings(env.settings, save: env.store.saveSoon);
  final density = arg('density');
  if (density != null && const {'compact', 'default', 'large', 'design'}.contains(density)) {
    ui.setPreset(plat.SizePreset.of(density));
  }
  // --skin=NAME before --bright / --dark: the skin's Bright or Dark theme (13 S93)
  // a name with spaces may be written with _ (`--skin=reHLSW_Retro --theme=Windows_XP_Silver`, 13 S100)
  final skinArg = arg('skin')?.replaceAll('_', ' ');
  if (skinArg != null) {
    ui.setSkin(skinArg);
  }
  final themeArg = arg('theme')?.replaceAll('_', ' ');
  if (themeArg != null) {
    ui.setTheme(themeArg);
  }
  if (args.contains('--bright') || args.contains('--dark')) {
    ui.setBright(args.contains('--bright'));
  }
  final windowArg = arg('window');
  final text = int.tryParse(arg('text') ?? '');
  if (text != null) {
    ui
      ..resetText()
      ..stepText(text);
  }
  final side = arg('sidebar');
  if (side == '0' || side == '1') {
    ui.setSidebar(side == '1');
  }
  if (args.contains('--info')) {
    ui
      ..setInfo(true)
      ..setFilters(false);
  } else if (args.contains('--filters')) {
    ui
      ..setFilters(true)
      ..setInfo(false);
  }
  // check run --show=perf-stream: 10,000 made-up rows stream in (05 L0); nothing on the wire
  final perf = arg('show') == 'perf-stream' && arg('shot') != null;
  PerfProbe.mark('settings');
  final secretLog = plat.Log()..also = log.add;
  final secretStore = plat.SecretStore.forSystem(
    ini: env.settings.ini,
    saveNow: env.store.saveNow,
    baseDir: env.paths.user,
    log: secretLog,
  );
  if (plat.migratePlainSteamKey(env.settings.ini, secretStore)) {
    env.store.saveNow();
  }
  _steamKey(secretStore);
  final banList = BanList(FsTextStore(const plat.IoFs(), paths.user));
  final remoteBanStore = RemoteBanStore(const plat.IoFs(), paths.user);
  final farmStore = SteamFarmStore(const plat.IoFs(), paths.user);
  CoreNet? coreNet;
  final model = ServersModel(
    catalog: env.catalog,
    net: perf || uxBusy || arg('perf') == 'list'
        ? PerfNet(count: (int.tryParse(arg('perf-rows') ?? '') ?? (uxBusy ? 30000 : 10000)).clamp(1, 100000))
        : (arg('shot') != null && const {'list-streaming', 'band-long-name', 'server-info-cvars'}.contains(arg('show')))
        ? DemoNet()
        : coreNet = CoreNet(
            env.query,
            blacklists: env.blacklists,
            bans: banList,
            remoteBanStore: remoteBanStore,
            remoteBanlistEnabled: () => env.settings.getBool('masters.remoteBanlist', true),
            farmStore: farmStore,
            portHints: env.portHints,
            gameSpyNames: env.gameSpyNames,
            known: LanKnown(hosts: env.settings.get('lan.knownHosts'), servers: env.settings.get('lan.knownServers')),
            // 03 rule 48: REHLSW_STEAM_KEY (fallback LB_STEAM_KEY), else the saved key, read at each scan
            steamKey: () => _steamKey(secretStore),
            feedUrl: () => _feedUrl(env.settings),
          ),
    settings: env.settings,
    fs: const plat.IoFs(),
    userDir: paths.user,
    save: env.store.saveSoon,
    queryResolve: env.query.net.resolve,
  )..hasFeedUrl = () => hasEffectiveDesktopFeedUrl(_feedUrl(env.settings));
  PerfProbe.mark('model');
  // 13 S6b: a save the data folder refuses during the run is said once, whoever saves (settings here, the library below)
  if (!writable) {
    model.refusedAtStart();
  }
  env.store.onSaved = (ok) => model.saved(env.store.fileName, ok);
  model.retryWith(env.store.fileName, env.store.saveNow);
  final tab = arg('tab');
  if (tab != null) {
    model.setTab(ServersTab.values.firstWhere((t) => t.label.toLowerCase() == tab.toLowerCase(), orElse: () => model.tab));
  }
  final game = arg('game');
  if (game != null) {
    model.chooseGame(game);
  }
  final shot = arg('shot');
  // One program per user (16 X80) plus update start guard (14 U22 to U33).
  final instance = plat.Instance(paths.user);
  final periodicTimers = <Timer>[];
  void cancelPeriodicTimers() {
    for (final t in periodicTimers) {
      t.cancel();
    }
    periodicTimers.clear();
  }

  // Every way out (window, tray, IPC quit, update) ends here: hooks run, files flushed and saved before the lock goes.
  Future<void>? earlyQuit;
  Future<void> Function() quitClean = () => earlyQuit ??= () async {
    cancelPeriodicTimers();
    model.setAppLifecycle(hidden: true, inactive: false, stateName: 'exit');
    model.stopAllRefreshes();
    await ShutdownHooks.runAll();
    env.store.saveNow();
    perfMonitor?.stop();
    if (DebugLog.enabled) {
      DebugLog.log('app', 'exit uptimeMs=${appClock.elapsedMilliseconds}');
    }
    debugLog?.close();
  }();
  var exiting = false;
  void exitClean() {
    if (exiting) {
      return;
    }
    exiting = true;
    unawaited(
      quitClean().whenComplete(() async {
        if (Platform.isWindows) {
          Timer(const Duration(milliseconds: 1500), () => exit(0));
          try {
            await NativeWindow.instance.exitApp().timeout(const Duration(milliseconds: 1000));
          } on Object {
            exit(0);
          }
        } else {
          try {
            await NativeWindow.instance.exitApp().timeout(const Duration(milliseconds: 1000));
          } on Object {
            // fall through to exit(0)
          }
          exit(0);
        }
      }),
    );
  }

  late final AppServices services;
  services = AppServices(
    log: log.add,
    settings: env.settings,
    catalog: env.catalog,
    fs: const plat.IoFs(),
    dataDir: paths.user,
    exe: Platform.resolvedExecutable,
    pid: pid,
    lock: plat.InstanceFiles(instance),
    saveSoon: env.store.saveSoon,
    gameRunning: () => model.playing.isNotEmpty,
    launch: check.restart(AppServices.realLaunch),
    exitApp: exitClean,
    onRolledBack: (_) {
      model.note = plat.UpdateGuard.rolledBackTitle;
      model.touched();
    },
    // 14 U39: the Update dialog of the Servers window
    onUpdateOffer: (info) => model.offerUpdate(info, canReplace: services.updater.canReplace),
  );
  model.installUpdate = (info, progress) => services.updates.install(info, progress: progress);
  if (check.on) {
    // a check run never brings a running program to the front and never runs update swaps
    if (!await instance.acquire()) {
      DebugLog.sink = null;
      preLockDebug.clear();
      exit(0);
    }
  } else {
    final started = await services.startUp.begin(plat.StartArgs.parse(args));
    if (started != plat.StartResult.run) {
      DebugLog.sink = null;
      preLockDebug.clear();
      exit(0);
    }
  }
  if (debugLogPath != null) {
    final file = DebugLogFile(debugLogPath);
    if (file.open()) {
      debugLog = file;
      file.attach();
      for (final (tag, msg) in preLockDebug) {
        file.write(tag, msg);
      }
      perfMonitor = DebugPerfMonitor(rowBuilds: () => ServerListController.rowBuilds)..start();
      model.note = 'Debug log active: ${file.path}';
    } else {
      DebugLog.sink = null;
      model.note = 'Debug log could not be opened: $debugLogPath';
    }
    preLockDebug.clear();
  }
  PerfProbe.mark('startup');
  // Local scrubbed crash log and update trial rollback (14 U28a); no crash uploads.
  final crashes = CrashReports(
    fs: const plat.IoFs(),
    dataDir: paths.user,
    version: appVersion,
    os: services.system.os,
    ownNames: <String>[
      for (final k in const ['USERNAME', 'USER', 'COMPUTERNAME', 'HOSTNAME']) Platform.environment[k] ?? '',
    ].where((n) => n.length >= 3).toList(),
  );
  _crash = CrashHooks(reports: crashes, rollBack: services.uncaught);
  WindowViews.instance.onViewGone = (id) {
    _infoCvars.remove(id);
    _infoResizeTo.remove(id);
  };
  WindowViews.instance.whatsNewWindow = (show) => services.whatsNewWindow =
      show == null ? null : (v, notes) => show(v, [for (final n in notes) (version: n.version, text: n.text)]);
  // 13 S43b: one clean end
  quitClean = CleanExit(
    beforeStop: () async {
      cancelPeriodicTimers();
      // Pause live trackers cleanly so active DetailsController sockets emit [live] stop before network teardown.
      model.setAppLifecycle(hidden: true, inactive: false, stateName: 'exit');
      model.stopAllRefreshes();
      await ShutdownHooks.runAll();
    },
    stopServices: () {
      // 13 S41: ending the program keeps the remembered windows
      StartWindows.keep = true;
      services.stop();
      env.closeNetwork();
    },
    // a cache write in slices ends now, even when a service would not stop (05 L27c)
    flushFiles: model.flushCache,
    saveNow: env.store.saveNow,
    releaseLock: () {
      perfMonitor?.stop();
      if (DebugLog.enabled) {
        DebugLog.log('app', 'exit uptimeMs=${appClock.elapsedMilliseconds}');
      }
      instance.release();
      debugLog?.close();
    },
  ).run;
  final links = StreamController<String>();
  final lifecycle = AppLifecycleListener(
    onExitRequested: () async {
      await quitClean();
      unawaited(links.close());
      return dui.AppExitResponse.exit;
    },
    onDetach: () {
      unawaited(quitClean());
      unawaited(links.close());
    },
  );
  // listened to again when a window is built anew; links before the first listener wait
  final linkStream = links.stream.asBroadcastStream();
  if (link != null) {
    links.add(link);
  }
  // 13 S43d, S43e: Servers and the given windows shown, every window still open to the front
  void showAll(List<String> acts) {
    final starts = StartWindows.current ??= StartWindows(env.settings, env.store.saveSoon);
    for (final a in acts) {
      if (a == 'servers') {
        unawaited(NativeWindow.instance.activate());
        starts.opened('Servers');
      } else {
        NativeWindow.instance.onTrayAction?.call(a);
      }
    }
    for (final v in WindowViews.instance.liveViews.toList()) {
      unawaited(NativeWindow.view(v).activate());
    }
  }

  periodicTimers.add(
    Timer.periodic(const Duration(milliseconds: 600), (_) {
      // Keep lifecycle listener anchored for the lifetime of the main isolate.
      lifecycle.hashCode;
      for (final c in instance.poll()) {
        if (c.kind == plat.IpcKind.link && c.link != null) {
          links.add(c.link!.canonical);
          unawaited(NativeWindow.instance.activate());
        } else if (c.kind == plat.IpcKind.show || c.kind == plat.IpcKind.front || c.kind == plat.IpcKind.open) {
          // 13 S43e: a second start opens what a tray click opens; 16 X81: open NAME opens that window too
          showAll(ipcOpens(c, env.settings.get('app.lastWindow')));
        } else if (c.kind == plat.IpcKind.quit) {
          exitClean();
        }
      }
    }),
  );
  // Wire system tray actions (the tray notice, Games/Settings shortcuts, clean Exit).
  if (!check.on) {
    WindowViews.instance.exitApp = exitClean;
    NativeWindow.instance.onExitRequested = exitClean;
    NativeWindow.instance.onTrayAction = (action) => handleTrayAction(
      action,
      settings: env.settings,
      saveSoon: env.store.saveSoon,
      showNotice: () => NativeWindow.instance.composited.value
          ? (WindowViews.instance.trayNotice?.call() ?? Future<bool?>.value())
          : Future<bool?>.value(),
      openGames: () => WindowViews.instance.openGames?.call(),
      openSettings: () => WindowViews.instance.openSettings?.call(),
      onExit: exitClean,
      // 13 S43d: a tray click shows Servers, every remembered window, and brings the open ones to the front
      onTrayClick: () => showAll(trayClickOpens(env.settings.get('app.lastWindow'))),
    );
    // 13 S45c: the tray menu as data, sent again when the language changes
    var trayKey = '';
    void sendTray() {
      final key = '${Lang.changes.value}';
      if (key != trayKey) {
        trayKey = key;
        unawaited(NativeWindow.instance.setTrayMenu(trayMenu()));
      }
    }

    sendTray();
    Lang.changes.addListener(sendTray);
  }
  // Windows "Show animations" off: no pop in (13 S56b)
  UiSettings.reduceMotion = DesktopPlatform.current.reduceMotion();
  PerfProbe.mark('links');
  final library = AppLibrary.load(env.catalog, paths.user, paths.shipped, deferPostLoad: true);
  library.saveWatch?.onSaved = model.saved;
  model
    ..retryWith('library.json', library.lib.save)
    ..retryWith('names.json', library.lib.saveAliases);
  // 08 G4: installed clients the list lost come back
  library.addLost(installRootOf(env.settings, windows: Platform.isWindows));
  // 08 G19c: an installed program's own icon where its game ships none
  model.programIconOf = (game, entry) => library.programIcon(game, entry: entry);
  // 08 G23c: a game's "Master servers..." opens Settings, Master Servers, at that game
  openMasterServers = (k) => SettingsHost.openAtMasters(k, () => WindowViews.instance.openSettings?.call());
  // 02 rule 26: Arma 3 and DayZ mod lines share the unified Workshop and Creator DLC resolver
  final modResolver = SteamModResolver(library);
  arma3Have = modResolver.haveArma3Mod;
  dayzHave = modResolver.haveDayzMod;
  PerfProbe.mark('library');
  // Check runs take no input: the shot window may get the focus while someone works on the desktop.
  Widget guard(Widget w) => !check.on ? w : IgnorePointer(child: ExcludeFocus(child: w));
  // dialogs open as their own windows unless a visual compare explicitly asks for overlays (--overlay-dialogs)
  dialogWindows = !args.contains('--overlay-dialogs');
  // sample people and counts only when explicitly requested by design compare (--design-sample)
  final designSample = args.contains('--design-sample');
  RehlswApp app(String window, {ListRow? infoRow, String dialogKind = ''}) => RehlswApp(
    ui: ui,
    model: model,
    // 05 L21a: favorites of Half-Life (the library's game folders) and Steam found on this computer
    files: ListFiles(
      _documents(),
      steamRoot: library.steam.root,
      gameFolders: () => <String>[
        for (final e in library.lib.entries)
          if (e.path.isNotEmpty) File(e.path).existsSync() ? File(e.path).parent.path : e.path,
      ],
    ),
    show: arg('show') ?? '',
    // 16 X100: the launcher of a check run records its starts and never starts a real game
    launcher: check.launcher(
      IoProcessLauncher(
        linuxRunner: Platform.isLinux ? LinuxRunner(runnersDir: '${paths.user}/runners') : null,
        hasWindowsBuildFor: Platform.isLinux
            ? (exePath) {
                String normPath(String p) => p.replaceAll(r'\', '/').toLowerCase();
                final want = normPath(exePath);
                for (final e in library.lib.entries) {
                  if (normPath(e.exePath) != want) continue;
                  if (library.lib.entries.any((o) => o.gameKey == e.gameKey && o.exePath.toLowerCase().endsWith('.exe'))) {
                    return true;
                  }
                  if (library.clientsOf(e.gameKey).any((m) => m.windowsFallback || m.exe.toLowerCase().endsWith('.exe'))) {
                    return true;
                  }
                }
                return false;
              }
            : null,
      ),
    ),
    store: PlatformProtectedStore(secretStore),
    links: window == 'games' ? null : linkStream,
    library: library,
    rconOpen: (host, port, pw, set, {user = ''}) =>
        CoreRconLink(
          RconClient(env.query.net, env.query.clock, host, port, pw, set, user: user, openUcon: openUconSocket),
          openLog: check.logSocket(openLogSocket),
        ),
    matches: MatchStore(const IoLibFs(), '${paths.user}${Platform.pathSeparator}matches', now: DateTime.now),
    window: window,
    infoRow: infoRow,
    dialogKind: dialogKind,
    // check runs never show the start notices
    startNotices: !check.on && arg('show') == null,
    designSample: designSample,
    shippedDir: paths.shipped,
    saveNow: env.store.saveNow,
    saveProblem: () => SettingsController.problemOf(env.store),
    checkUpdates: () => services.checkNow((info, bad) => model.offerUpdate(info, badBefore: bad, canReplace: services.updater.canReplace)),
    packageManaged: services.updater.isPackageManaged,
    linksManagedExternally: services.updater.isPackageManaged,
    isLinksRegistered: check.on
        ? null
        : () => DesktopPlatform.current.isDeepLinkRegistered(Platform.resolvedExecutable),
    onRegisterLinks: check.on
        ? null
        : (on) async {
            final exe = Platform.resolvedExecutable;
            if (on) {
              return DesktopPlatform.current.registerDeepLink(exe);
            }
            final removed = await DesktopPlatform.current.unregisterDeepLink(exe);
            return removed || !DesktopPlatform.current.isDeepLinkRegistered(exe);
          },
  );
  // 13 S45b: the start plan before the first frame; a start into the tray never shows the main window
  final startPlan = !check.on && arg('window') == null && link == null
      ? await prepareStart(
          (StartWindows.current = StartWindows(env.settings, env.store.saveSoon)).plan(tray: Platform.isWindows || Platform.isLinux),
          NativeWindow.instance.startHidden,
        )
      : null;
  await icons.timeout(const Duration(seconds: 1), onTimeout: () {});
  PerfProbe.mark('icons');
  final main = RepaintBoundary(key: _shotKey, child: guard(app(windowArg ?? '')));
  if (windowArg == 'games' || windowArg == 'settings') {
    runApp(LiveSize(child: main));
  } else {
    // One process, one isolate: further top-level windows (Games, Settings, Info, Dialogs) are views of this engine.
    runWidget(
      AppViews(
        main: main,
        // what a further view shows: the kind it was opened with; blank until the runner answered
        other: (v) => ListenableBuilder(
          listenable: WindowViews.instance,
          builder: (context, _) {
            final kind = WindowViews.instance.kindOf(v.viewId);
            if (kind == 'games') {
              return RepaintBoundary(key: _gamesShotKey, child: RememberWindow('Games', child: guard(app('games'))));
            }
            if (kind == 'settings') {
              return RepaintBoundary(key: _settingsShotKey, child: guard(app('settings')));
            }
            if (kind == 'sources') {
              return guard(app('sources'));
            }
            if (kind != null && WindowViews.hostsDialog(kind)) {
              // check runs only, one key per window (a shared GlobalKey would move one dialog window's content into another)
              return RepaintBoundary(key: dialogShot ? _dialogWinShotKeys.putIfAbsent(kind, GlobalKey.new) : null, child: guard(app('dialog', dialogKind: kind)));
            }
            final row = kind == null ? null : WindowViews.instance.rowOf(kind);
            if (row != null) {
              return RepaintBoundary(
                key: shot != null ? _infoShotKeys.putIfAbsent(kind!, GlobalKey.new) : null,
                child: guard(app('info', infoRow: row)),
              );
            }
            return const SizedBox();
          },
        ),
      ),
    );
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (DebugLog.enabled) {
      DebugLog.log('app', 'ready startupMs=${appClock.elapsedMilliseconds}');
    }
    library
      ..scheduleSyncInstalledMods()
      ..scheduleDetectVersions();
  });
  // 01 rule 47: the readable copy of the shipped game files and the usergames templates, off the UI thread.
  if (shot == null) {
    final shippedPath = paths.shipped;
    final dataPath = paths.data;
    Timer(const Duration(seconds: 2), () {
      unawaited(_writeCatalogCopiesInIsolate(shippedPath, dataPath));
    });
  }
  // 13 S6a: said once, when the window is up and after the found games note (4 s)
  // 13 S13b: a data file another program held at the start is not written this run: said once too, never silent
  final held = env.store.held || library.lib.held || model.heldAny;
  if (!writable || held) {
    Timer(const Duration(seconds: 5), () {
      model.warn(!writable ? ServersModel.notKept : 'A data file is in use by another program: changes are not kept.');
    });
  }
  // Find installed games (08 G9 to G12) after the window is up: full search on first start,
  // lightweight rescan on subsequent starts that skips entries the user removed.
  if (env.settings.get('lib.found') != '1') {
    Timer(const Duration(seconds: 1), () async {
      final n = await library.findInstalledAsync(reason: 'startup');
      env.settings.set('lib.found', '1');
      env.store.saveSoon();
      if (n > 0) {
        model.note = '${counted(n, 'installed game')} found.';
      }
      model.touched();
    });
  } else if (shot == null && !check.on) {
    Timer(const Duration(seconds: 2), () async {
      final n = await library.findInstalledAsync(respectDismissed: true, reason: 'startup');
      if (n > 0) {
        model.note = '${counted(n, 'installed game')} found.';
        model.touched();
      }
    });
  }
  // Newer free clients (08 G37) and platform backend services (14, 15): never in check runs.
  if (shot == null) {
    // 08 G19c: icons of installed programs, read once per program off the UI thread
    void readIcons() => unawaited(library.readProgramIcons('${library.lib.folder}${Platform.pathSeparator}icons', model.ownIconShipped));
    Timer(const Duration(seconds: 2), readIcons);
    library.changed.addListener(readIcons);
    if (windowArg != 'games' && arg('size') == null) {
      final restore = keepMainWindow(ui, NativeWindow.instance);
      if (restore != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(restore()));
      }
    }
    if (!check.on) {
      services.startUp.windowsUp();
    }
    // 13 S40 to S45: the start window, or the remembered ones; Servers stays in the tray when another is chosen
    final starts = StartWindows.current ??= StartWindows(env.settings, env.store.saveSoon);
    final steps = startPlan;
    if (steps != null) {
      if (!steps.hideMain) {
        starts.opened('Servers');
      }
      Timer(const Duration(milliseconds: 600), () {
        for (final a in steps.open) {
          NativeWindow.instance.onTrayAction?.call(a);
        }
        if (steps.hideMain && NativeWindow.instance.composited.value) {
          unawaited(hideForStart(NativeWindow.instance.hideToTray, starts));
        }
      });
    }
    // 16 X100: no backend job and no update look in a check run
    if (!check.on) {
      services.start();
    }
    // 01 rule 11c (stamp every 3 s): edited user game files are read again in place
    final games = GameFilesReload(
      catalog: env.catalog,
      build: () => Catalog.build(DirCatalogFiles(paths.shipped, userDir: paths.data)),
      stamp: () => GameFilesReload.userStamp(paths.data),
      asyncStamp: () => GameFilesReload.userStampAsync(paths.data),
      // 13 S19k: the Games and Settings windows follow the library's games too
      onReloaded: () {
        model.catalogChanged();
        library.touched();
      },
      onProblems: (ps) => gameFileProblemsHook?.call(ps),
    );
    periodicTimers.add(Timer.periodic(const Duration(seconds: 3), (_) => unawaited(games.watch.tickAsync())));
    // 08 G50 to G62: Add a game finds on the one address, reads the game files again at once, never writes a shipped key
    Set<String>? shippedKeys;
    final net = coreNet;
    AddGameHooks.ask = net?.detectAll;
    model.askAll = net?.detectAll;
    AddGameHooks.reload = games.watch.tick;
    AddGameHooks.gamesDir = paths.data;
    AddGameHooks.iconOf = (k) => gameIconOf(model.catalog, model.iconOf, k);
    // 13 S19e: master servers saved in Settings are asked by the next scan
    SettingsController.reloadGames = games.watch.tick;
    AddGameHooks.shippedKeys = () => shippedKeys ??= {for (final g in Catalog.build(DirCatalogFiles(paths.shipped)).games) g.key};
    // 13 S65: an edited language file applies to the language in use
    final langs2 = ReloadWatch.async(
      () => filesStampAsync(plat.joinPath(paths.user, 'lang'), (n) => n.toLowerCase().endsWith('.txt'), max: plat.Languages.maxFiles),
      () => Lang.load(langs, Lang.key),
    );
    unawaited(langs2.tickAsync());
    periodicTimers.add(
      Timer.periodic(const Duration(seconds: 4), (_) {
        if (!model.isTrafficPaused) {
          unawaited(langs2.tickAsync());
        }
      }),
    );
    if (!check.on) {
      if (coreNet != null) {
        unawaited(
          coreNet.refreshRemoteBanlist().then((changed) {
            if (changed) {
              model.rejudgeInternet();
            }
          }).catchError((Object _) {}),
        );
        unawaited(
          coreNet.refreshFeedIndex().then((changed) {
            if (changed) {
              model.touched();
            }
          }).catchError((Object _) {}),
        );
      }
      void checkAutoClientUpdates() {
        unawaited(
          library.checkAutomaticUpdates(
            enabled: !services.updater.isPackageManaged && env.settings.onUnless0('update.auto'),
          ),
        );
      }

      periodicTimers.add(Timer(const Duration(seconds: 30), checkAutoClientUpdates));
      periodicTimers.add(Timer.periodic(const Duration(hours: 24), (_) => checkAutoClientUpdates()));
    }
  }
  // measurement runs (tools/perf/measure.ps1): the app drives itself and quits; nothing else changes
  PerfProbe.colourStep = () {
    final v = ui.colourValues;
    ui.setColourValues(v.copyWith(hue: (v.hue + 1) % 360));
  };
  // while the window's size is dragged the costly parts keep their last layout (ResizeWatch)
  ResizeWatch.instance.start();
  PerfProbe.resizeStep = (i) => unawaited(NativeWindow.instance.setSize(Size(1000 + 4.0 * i, 620 + 3.0 * i)));
  Future<void> saveBoundaryShot(RenderRepaintBoundary? boundary, String outPath) async {
    if (boundary == null) {
      return;
    }
    final img = await boundary.toImage();
    try {
      final png = await img.toByteData(format: dui.ImageByteFormat.png);
      if (png != null) {
        File(outPath).writeAsBytesSync(png.buffer.asUint8List());
      }
    } finally {
      img.dispose();
    }
  }

  final perfShot = arg('perf-shot');
  if (perfShot != null) {
    PerfProbe.resizeShot = (tag) async {
      final b = _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(b, perfShot.replaceFirst(RegExp(r'\.png$'), '-$tag.png'));
    };
  }
  PerfProbe.start(
    args,
    model: model,
    quit: () => quitClean(),
    scroll: (n) => ServerListController.last?.scrollTo(n),
    maxFirst: () => ServerListController.last?.maxFirst ?? 0,
  );
  final timings = <dui.FrameTiming>[];
  final idle = <dui.FrameTiming>[];
  if (perf) {
    ServersModel.flushMicros = <int>[];
    var after = false;
    SchedulerBinding.instance.addTimingsCallback((l) => (after ? idle : timings).addAll(l));
    Timer(const Duration(seconds: 1), () {
      model
        ..setTab(ServersTab.internet)
        ..chooseGame('Quake 3 Arena');
    });
    // after the stream: the same window redrawn every 250 ms with nothing new (the cost of a rebuild alone)
    Timer(const Duration(seconds: 10), () {
      after = true;
      periodicTimers.add(Timer.periodic(const Duration(milliseconds: 250), (_) => model.rowsTouched()));
    });
  }
  if (uxBusy) {
    // the UX sweep with a busy list: rows stream in while the windows open (nothing on the wire)
    Timer(const Duration(seconds: 1), () {
      model
        ..setTab(ServersTab.internet)
        ..chooseGame('Quake 3 Arena');
      unawaited(model.refreshAll());
    });
  }
  optionsShot = shot != null;
  // check runs --show=settings-masters(-steam) / settings-games: the Settings window on that tab
  if (shot != null) {
    SettingsHost.sampleTab = switch (arg('show')) {
      'settings-masters' || 'settings-masters-steam' => SettingsTab.masters,
      'settings-games' => SettingsTab.games,
      _ => null,
    };
    SettingsHost.sampleSteam = arg('show') == 'settings-masters-steam';
  }
  MenuShots.on = shot != null;
  // check runs: a combo box opens by itself (the Latency filter, the Skin combo of Settings)
  ChoiceBox.sample = switch (arg('show')) {
    'filter-menu' when shot != null => '< 100',
    'game-menu' when shot != null => 'Quake 3 Arena',
    'settings-skin-menu' when shot != null => 'reHLSW Retro',
    _ => '',
  };
  dialogShot = shot != null;
  if (shot != null) {
    // Check runs: the window as drawn after N seconds into a PNG (read-only, no input), then the program ends.
    final wait = int.tryParse(arg('shot-after') ?? '') ?? 20;
    var frames = 0;
    SchedulerBinding.instance.addTimingsCallback((l) => frames += l.length);
    Timer(Duration(seconds: wait.clamp(1, 600)), () async {
      // a note or state set after the first frames shows too: one fresh frame of the current state first (bounded)
      SchedulerBinding.instance.scheduleForcedFrame();
      await SchedulerBinding.instance.endOfFrame.timeout(const Duration(seconds: 2), onTimeout: () {});
      File('$shot.frames.txt').writeAsStringSync('frames drawn $frames\n');
      final b = _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(b, shot);
      // the Games window when it is open (--show=games-window): OUT-games.png
      final g = _gamesShotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(g, shot.replaceFirst(RegExp(r'\.png$'), '-games.png'));
      // the Game Options window when open (--show=game-options*): OUT-options.png
      final opt = optionsShotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(opt, shot.replaceFirst(RegExp(r'\.png$'), '-options.png'));
      // a Games dialog when open (--show=dialog-*): OUT-dialog.png
      final dlg = dialogShotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(dlg, shot.replaceFirst(RegExp(r'\.png$'), '-dialog.png'));
      // a dialog window with its frame (--show=dialog-*, password, choose): OUT-dialogwin.png
      final dw = _dialogWinShotKeys.values.lastOrNull?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(dw, shot.replaceFirst(RegExp(r'\.png$'), '-dialogwin.png'));
      // every menu shown: view, window and panel rects, entries (MenuShots)
      if (MenuShots.text.isNotEmpty) {
        File('$shot.menus.txt').writeAsStringSync(MenuShots.text);
      }
      // the Settings window when open (--show=settings): OUT-settings.png
      final stg = _settingsShotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(stg, shot.replaceFirst(RegExp(r'\.png$'), '-settings.png'));
      // the first Server info window when one is open (--show=info-window): OUT-info.png
      final info = _infoShotKeys.values.where((k) => k.currentContext != null).firstOrNull?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      await saveBoundaryShot(info, shot.replaceFirst(RegExp(r'\.png$'), '-info.png'));
      if (UxSweep.on) {
        UxSweep.line(<Object>['rss', ProcessInfo.currentRss, ProcessInfo.maxRss]);
        UxSweep.line(<Object>['rows', model.view.length]);
      }
      File('$shot.icons.txt').writeAsStringSync(
        'icons ${GameIconCache.images.value.length}, warm ${((GameIconCache.warmMicros ?? -1000) / 1000).toStringAsFixed(1)} ms\n',
      );
      if (perf) {
        File('$shot.perf.txt').writeAsStringSync(
          '${perfReport(timings, ServersModel.flushMicros ?? const [], model.view.length)}\nafter the scan, rows touched every 250 ms (tracking answers):\n'
          '${perfReport(idle, const [], model.view.length)}',
        );
      }
      env.store.saveNow();
      exit(0);
    });
  }
}

/// The smallest Servers window (13 S53d): 1000 x 600; the Original skins keep the old app's 1080 (its filter bar
/// needs that much: three field columns and two check box columns).
Size serversMinSize(UiSettings ui) => ui.serversMin;

/// The main window keeps its size and place (13 S51): moves and sizes are stored; the returned call puts it back
/// (the runner centres it when the place lies on no monitor, S53a); null when nothing is kept.
Future<void> Function()? keepMainWindow(UiSettings ui, NativeWindow win) {
  win.onResized = (w, h) => ui.setWindowSize('servers', Size(w, h));
  win.onMoved = (x, y) => ui.setWindowPlace('servers', Offset(x, y));
  final size = ui.windowSize('servers'), place = ui.windowPlace('servers');
  if (size == null && place == null) {
    return null;
  }
  return () => win.setSize(size ?? const Size(1480, 940), centre: true, at: place);
}

final GlobalKey _shotKey = GlobalKey();
final GlobalKey _gamesShotKey = GlobalKey();
final GlobalKey _settingsShotKey = GlobalKey();
final Map<String, GlobalKey> _dialogWinShotKeys = <String, GlobalKey>{};

/// Width a Server info window is being resized to (its Cvars part), by view; its size is not kept until it arrives.
final Map<int, double> _infoResizeTo = <int, double>{};

/// Whether the Cvars part of each Server info window (by view) is open (06 S0f).
final Map<int, bool> _infoCvars = <int, bool>{};
final Map<String, GlobalKey> _infoShotKeys = <String, GlobalKey>{};

/// Every window of the process: the main view and the further views the runner opened
/// (`openWindow`, today only Games); a view that closes leaves the collection.
class AppViews extends StatefulWidget {
  const AppViews({super.key, required this.main, required this.other});

  final Widget main;
  final Widget Function(dui.FlutterView view) other;

  @override
  State<AppViews> createState() => _AppViewsState();
}

class _AppViewsState extends State<AppViews> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativePopup.instance.addListener(_onPopupChanged);
  }

  @override
  void dispose() {
    NativePopup.instance.removeListener(_onPopupChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onPopupChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeMetrics() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final d = WidgetsBinding.instance.platformDispatcher;
    final implicit = d.implicitView;
    final popups = NativePopup.instance;
    bool isPendingPopup(dui.FlutterView v) =>
        v.viewId != implicit?.viewId && popups.isOpening && WindowViews.instance.kindOf(v.viewId) == null;
    final ids = <int>[
      for (final v in d.views)
        if (popups.slotForView(v.viewId) == null && !isPendingPopup(v)) v.viewId,
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) => WindowViews.instance.viewsAre(ids));
    return ViewCollection(
      views: <Widget>[
        if (implicit != null) View(view: implicit, child: LiveSize(child: widget.main)),
        for (final v in d.views)
          if (v.viewId != implicit?.viewId)
            if (popups.slotForView(v.viewId) != null)
              popups.buildView(v)
            else if (isPendingPopup(v))
              RawView(key: ValueKey<String>('popup-raw:${v.viewId}'), view: v, child: const SizedBox.shrink())
            else
              View(key: ValueKey<int>(v.viewId), view: v, child: LiveSize(child: WindowReady(child: widget.other(v)))),
      ],
    );
  }
}

String _documents() {
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
  final docs = Directory('$home${Platform.pathSeparator}Documents');
  return docs.existsSync() ? docs.path : home;
}

class RehlswApp extends StatelessWidget {
  const RehlswApp({
    super.key,
    required this.ui,
    required this.model,
    this.freeGames = const <String>{},
    this.files,
    this.show = '',
    required this.launcher,
    required this.store,
    this.entries = const [],
    this.system,
    this.links,
    this.library,
    this.rconOpen,
    this.matches,
    this.window = '',
    this.infoRow,
    this.dialogKind = '',
    this.startNotices = false,
    this.designSample = false,
    this.shippedDir = '',
    this.saveNow,
    this.saveProblem,
    this.checkUpdates,
    this.isLinksRegistered,
    this.onRegisterLinks,
    this.packageManaged = false,
    this.linksManagedExternally = false,
  });

  final String shippedDir;
  final VoidCallback? saveNow;

  /// Why settings.json did not take the last write ('' = it did; 13 S19m).
  final String Function()? saveProblem;
  final Future<String> Function()? checkUpdates;
  final bool Function()? isLinksRegistered;
  final FutureOr<bool> Function(bool enabled)? onRegisterLinks;
  final bool packageManaged;
  final bool linksManagedExternally;

  /// True only when `--design-sample` is passed by the design compare script.
  final bool designSample;

  /// The start notices show (What's New, crash report, game file problems, Steam key hint); never in check runs.
  final bool startNotices;

  /// The server of a Server info window (`window` info, 06 S0).
  final ListRow? infoRow;

  /// A dialog window (`window` "dialog"): its kind in [WindowViews].
  final String dialogKind;

  /// `games`: the Games window alone (08 G0, `--window=games`); else the Servers window.
  final String window;

  /// Rcon links to a server and saved matches (null in tests: none).
  final RconOpen? rconOpen;
  final MatchStore? matches;
  final AppLibrary? library;
  final JoinSystem? system;
  final Stream<String>? links;
  final ProcessLauncher launcher;
  final ProtectedStore store;
  final List<JoinEntry> entries;

  final String show;

  final UiSettings ui;
  final ServersModel model;
  final Set<String> freeGames;
  final ListFiles? files;

  @override
  Widget build(BuildContext context) {
    // 05 L34: no platform scroll bars over the content; ours lie in their own lane (ScrollLane).
    // Skin below listens to ui directly so colour drags never rebuild WidgetsApp / Overlay.
    return ScrollConfiguration(
      behavior: const ScrollBehavior().copyWith(scrollbars: false),
      child: WidgetsApp(
        title: 'reHLSW',
        color: ui.colors.frame,
        debugShowCheckedModeBanner: false,
        builder: (context, _) => Overlay(
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (context) => TextSizeKeys(
                ui: ui,
                // dialog windows close through their own buttons (their caller waits for them)
                closeKeys: window != 'dialog',
                child: Skin(
                  ui: ui,
                  // the corner pop up has no window frame
                  child: WindowFrame(
                    allowSmooth: !designSample,
                    dialog: window == 'dialog',
                    paintFrame: window == 'dialog' || window == 'sources',
                    resizable: window == 'dialog' && WindowViews.instance.dialogMinSize(dialogKind) != null,
                    grip: !(window == 'info' && ui.px2003),
                    minSize: window == 'dialog'
                        ? (WindowViews.instance.dialogMinSize(dialogKind) ?? const Size(200, 100))
                        : window == 'games'
                        ? const Size(240, 300)
                        : window == 'settings'
                        ? const Size(540, 440)
                        : window == 'sources'
                        ? Size(ui.px2003 ? 460 : 520, 380)
                        : (window == 'info' ? const Size(400, 400) : serversMinSize(ui)),
                    // 13 S53d: the smallest size follows a switch of the skin
                    minOf: window.isEmpty ? () => serversMinSize(ui) : null,
                    minListen: window.isEmpty ? ui : null,
                    // 13 S53d, S97k: the old Servers window was never narrower (its filter bar needs the room)
                    pixelMinSize: window.isEmpty ? const Size(1080, 600) : null,
                    onMinGrow: window.isEmpty
                        ? (min) {
                            final now = NativeWindow.instance.lastSize ?? ui.windowSize('servers');
                            if (now != null && now.width < min.width) {
                              unawaited(NativeWindow.instance.setSize(Size(min.width, math.max(now.height, min.height))));
                            }
                          }
                        : null,
                    child: window == 'dialog'
                        ? DialogHostView(key: ValueKey<String>(dialogKind), kind: dialogKind)
                        : window == 'sources'
                        ? SourcesWindow(model: model)
                        : window == 'settings'
                        ? SettingsHost(
                            ui: ui,
                            catalog: model.catalog,
                            fs: model.fs,
                            userDir: model.userDir,
                            shippedDir: shippedDir,
                            iconOf: (k) => gameIconOf(model.catalog, model.iconOf, k),
                            library: library,
                            store: store,
                            saveNow: saveNow,
                            checkUpdates: checkUpdates,
                            isLinksRegistered: isLinksRegistered,
                            onRegisterLinks: onRegisterLinks,
                            packageManaged: packageManaged,
                            linksManagedExternally: linksManagedExternally,
                            queryEnv: model.net.queryEnv,
                            servers: model,
                            saveProblem: saveProblem,
                          )
                        : window == 'info' && infoRow != null
                        ? LayoutBuilder(
                            builder: (context, box) {
                              // the size is kept without the Cvars part (window places rule: size yes, place never);
                              // not while a Cvars resize is on its way
                              final size = box.biggest;
                              // 06 S0f: this window's own Cvars part, as the last choice was when it opened
                              final viewId = View.of(context).viewId;
                              final extra = (_infoCvars.putIfAbsent(viewId, () => ui.infoCvars)) ? UiSettings.infoCvarsWidth : 0.0;
                              final targetW = _infoResizeTo[viewId];
                              if (targetW == null || (targetW - size.width).abs() < 1) {
                                _infoResizeTo.remove(viewId);
                                WidgetsBinding.instance.addPostFrameCallback(
                                  (_) => ui.setInfoSize(Size(size.width - extra, size.height + NativeWindow.heightShift)),
                                );
                              }
                              final views = WindowViews.instance;
                              return ServerInfoWindow(
                                model: model,
                                ui: ui,
                                row: infoRow!,
                                onConnect: views.connect,
                                onConnectOther: views.connectOther,
                                canConnectOther: views.canConnectOther,
                                compatibleClientActions: views.compatibleClientActions,
                                paused: views.quiet,
                                autoRetry: views.autoRetry,
                                setAutoRetry: views.setAutoRetry,
                                onCvars: (open) {
                                  _infoCvars[viewId] = open;
                                  final w = size.width + (open ? UiSettings.infoCvarsWidth : -UiSettings.infoCvarsWidth);
                                  _infoResizeTo[viewId] = w;
                                  unawaited(NativeWindow.of(context).setSize(Size(w, size.height)));
                                },
                              );
                            },
                          )
                        : window == 'games' && library != null
                        ? GamesWindow(
                            library: library!,
                            ui: ui,
                            show: show,
                            iconOf: (k, [mod = '', entry = '']) => gameIconOf(model.catalog, model.iconOf, k, mod, entry),
                            actions: gamesActions(
                              library!,
                              launcher,
                              system: system,
                              findServers: (name) {
                                // the Servers window (same model) lists that game
                                findServersOf(model, name);
                                unawaited(NativeWindow.instance.activate());
                              },
                            ),
                          )
                        : ServersWindow(
                            model: model,
                            ui: ui,
                            freeGames: freeGames,
                            files: files,
                            show: show,
                            launcher: launcher,
                            store: store,
                            entries: entries,
                            system: system,
                            links: links,
                            library: library,
                            rconOpen: rconOpen,
                            matches: matches,
                            startNotices: startNotices,
                            designSample: designSample,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 16 X81: `open NAME` of a second start opens that window as its tray entry does; Servers only comes to the front.
String ipcOpenAction(String window) => switch (window) {
  'Games' => 'games',
  'Settings' => 'settings',
  _ => '',
};

/// Routes system tray events from the Windows runner (`tray_icon.cpp`): the tray notice after a close by the close button
/// (13 S43a), quick window shortcuts (Games, Settings), and clean shutdown on Exit.
void handleTrayAction(
  String action, {
  required plat.Settings settings,
  required VoidCallback saveSoon,
  required Future<bool?> Function() showNotice,
  required VoidCallback openGames,
  required VoidCallback openSettings,
  required VoidCallback onExit,
  VoidCallback? onTrayClick,
}) {
  switch (action) {
    case 'trayClick':
      onTrayClick?.call();
    case 'hiddenToTray':
      // a tray click hides by hand; the start and a game launch hide quietly (13 S41)
      if (StartWindows.quietHide) {
        StartWindows.quietHide = false;
        return;
      }
      StartWindows.current?.closedByHand('Servers');
    case 'closedToTray':
      // 13 S41: Servers closed by hand drops out of the remembered windows
      StartWindows.current?.closedByHand('Servers');
      // the notice on every close by the close button until Close leaves "Don't show" ticked
      if (!settings.hideTrayNotice) {
        unawaited(
          showNotice().then((dontShow) {
            if (dontShow != null) {
              settings.hideTrayNotice = dontShow;
              saveSoon();
            }
          }),
        );
      }
    case 'open' || 'servers':
      // 13 S45e: the runner showed the Servers window again: it is one of the remembered windows (S41)
      StartWindows.current?.opened('Servers');
    case 'games':
      openGames();
    case 'settings':
      openSettings();
    case 'exit' || 'closeRequested':
      onExit();
  }
}

/// Check runs: frame times of the UI thread (build, layout) and the raster thread, and the stream flushes (05 L0).
String perfReport(List<dui.FrameTiming> t, List<int> flushes, int rows) {
  String stats(List<int> us) {
    if (us.isEmpty) {
      return 'none';
    }
    final s = List.of(us)..sort();
    int at(double q) => s[((s.length - 1) * q).round()];
    return 'n ${s.length}  p50 ${(at(.5) / 1000).toStringAsFixed(2)} ms  p95 ${(at(.95) / 1000).toStringAsFixed(2)} ms  max ${(s.last / 1000).toStringAsFixed(2)} ms';
  }

  return [
    'rows $rows',
    'ui (build, layout): ${stats([for (final f in t) f.buildDuration.inMicroseconds])}',
    'raster: ${stats([for (final f in t) f.rasterDuration.inMicroseconds])}',
    'stream flush (model, between frames): ${stats(flushes)}',
  ].join('\n');
}

/// Top-level helper so Isolate.run only captures the two path strings, never _start's lexical context.
Future<void> _writeCatalogCopiesInIsolate(String shipped, String data) =>
    Isolate.run(() => writeCatalogCopies(const plat.IoFs(), shipped, data));

/// The Steam Web API key of the scans (03 rule 48), never logged.
String _steamKey(plat.SecretStore secrets) =>
    SteamKeySession.resolve(environment: plat.envVar(Platform.environment, 'STEAM_KEY'), saved: secrets.get('steam.key'));

/// Optional static CDN server list feed URL (REHLSW_STEAM_FEED_URL, fallback LB_STEAM_FEED_URL, saved setting, or defaultSteamFeedUrl).
String _feedUrl(plat.Settings settings) => feedUrlFrom(plat.envVar(Platform.environment, 'STEAM_FEED_URL'), settings.get('masters.feedUrl'));
