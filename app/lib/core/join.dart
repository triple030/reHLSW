import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs, SystemClock;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'desktop.dart';
import 'error_log.dart';
import 'library.dart';
import 'linux_runner.dart';
import 'linux_shared_libs.dart';
import 'rows.dart';
import 'servers_model.dart';
import 'shutdown_hooks.dart';

/// What the join needs of the system besides starting programs: the file dialog, a job object per game,
/// the running program names (tests give a fake).
abstract class JoinSystem {
  Future<String?> pickExe(String title);
  JobObject? jobFor(int pid);
  Set<String> runningNames();
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''});
}

class WinJoinSystem implements JoinSystem {
  @override
  Future<String?> pickExe(String title) => DesktopPlatform.current.pickExe(title);
  @override
  JobObject? jobFor(int pid) => DesktopPlatform.current.jobFor(pid);
  @override
  Set<String> runningNames() => DesktopPlatform.current.runningNames();
  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) =>
      DesktopPlatform.current.isSteamAppRunning(appId, exePath: exePath, modFolder: modFolder);
}

/// A launcher that knows the process id of its last start (process tracking, J12).
abstract class PidLauncher implements ProcessLauncher {
  int? get lastPid;
}

/// A chosen program file (Choose executable...): it exists, is an .exe on Windows (or an .exe, executable file,
/// or binary/script with program magic on Linux), and is at most 1024 characters.
bool exeOk(String? path, {bool windows = true, bool Function(String path)? isExecutable}) {
  if (path == null || path.isEmpty || path.length > 1024 || path.contains('\u0000')) {
    return false;
  }
  final f = File(path);
  if (!f.existsSync()) {
    return false;
  }
  if (path.toLowerCase().endsWith('.exe')) {
    return true;
  }
  if (windows) {
    return false;
  }
  if (isExecutable != null) {
    return isExecutable(path);
  }
  try {
    final stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file) {
      return false;
    }
    if (!Platform.isWindows) {
      return (stat.mode & 0x49) != 0;
    }
    RandomAccessFile? raf;
    try {
      raf = f.openSync();
      final head = raf.readSync(4);
      return looksLikeProgram(head);
    } finally {
      raf?.closeSync();
    }
  } on Object {
    return false;
  }
}

/// Lower case file names beside a program (at most 2000; the IWAD of a Doom join, 07 J13c).
Set<String> folderFiles(String exe) {
  final i = exe.replaceAll(String.fromCharCode(92), '/').lastIndexOf('/');
  if (i <= 0) {
    return const <String>{};
  }
  try {
    return {
      for (final f in Directory(exe.substring(0, i)).listSync(followLinks: false).whereType<File>().take(2000))
        f.uri.pathSegments.last.toLowerCase(),
    };
  } on FileSystemException {
    return const <String>{};
  }
}

/// Saved join passwords in the protected store of the platform (DPAPI of the user on Windows, J17).
class PlatformProtectedStore implements ProtectedStore {
  PlatformProtectedStore(this.secrets);
  final plat.SecretStore secrets;

  @override
  String? read(String name) {
    final v = secrets.get(name);
    return v.isEmpty ? null : v;
  }

  @override
  bool write(String name, String value) {
    secrets.set(name, value);
    return secrets.get(name) == value;
  }

  @override
  void remove(String name) => secrets.set(name, '');
}

/// Starts games with dart:io (never through a command shell, arguments as a list) and opens URLs of known schemes
/// through the Windows shell API; "elevation" when the program needs administrator rights (J10).
const List<String> _unsafeWindowsScriptExts = <String>[
  '.bat',
  '.cmd',
  '.com',
  '.pif',
  '.lnk',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.ps1',
  '.hta',
  '.msc',
  '.cpl',
  '.wsf',
  '.wsh',
];

/// A file Windows runs via a script/shell host (.bat, .cmd, .ps1, .vbs, .js, .lnk, etc.),
/// stripping trailing dots and spaces Windows ignores.
bool batchFile(String file) {
  final f = file.toLowerCase().replaceFirst(RegExp(r'[\s.]+$'), '');
  return _unsafeWindowsScriptExts.any(f.endsWith);
}

/// An argument with a sign of the command shell, a control character (incl. DEL), or non-ASCII text
/// that Windows ANSI best-fit folding can turn into shell metacharacters.
bool shellSign(String arg) => RegExp(r'[&|<>^%!"\x00-\x1F\x7F]').hasMatch(arg) || arg.runes.any((c) => c > 0x7E);

/// The reason of a refused start as one sentence (07 J10j): Windows error [code] and the system's own [text], which may
/// hold a placeholder (`%1`) and line ends.
String startErrorText(int code, String text) {
  switch (code) {
    case 2 || 3:
      return 'The program was not found.';
    case 5:
      return 'Windows refused to start the program.';
    case 193:
      return 'This is not a program Windows can run.';
  }
  final one = String.fromCharCodes(text.runes.where((c) => c >= 32)).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (one.isEmpty || one.contains('%')) {
    return 'The program could not be started.';
  }
  return one.length > 200 ? '${one.substring(0, 200)}...' : (one.endsWith('.') ? one : '$one.');
}

/// The reason of a refused shell call (ShellExecute result up to 32) as one sentence (07 J10j).
String shellErrorText(int result) => switch (result) {
  2 || 3 => 'The program was not found.',
  5 => 'Windows refused to start the program.',
  27 || 28 || 29 || 30 || 31 => 'No program is set up to open this link.',
  _ => 'The program could not be started.',
};

typedef ChildProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
  bool runInShell,
  ProcessStartMode mode,
});

class IoProcessLauncher implements PidLauncher {
  IoProcessLauncher({
    this.linuxRunner,
    this.parentEnvironment,
    bool? isLinux,
    bool? isWindows,
    ChildProcessStarter? startProcess,
    this.sharedLibCheck,
    this.hasWindowsBuildFor,
  }) : _isLinux = isLinux ?? (isWindows == true ? false : Platform.isLinux),
       _isWindows = isWindows ?? (isLinux == true ? false : Platform.isWindows),
       _startProcess = startProcess ?? Process.start;

  static const Set<String> schemes = {'steam', 'mtasa', 'fivem', 'redm', 'assaultcube', 'tmtp', 'ss14', 'ss14s', 'origin2', 'goggalaxy', 'uplay', 'com.epicgames.launcher', 'https'};

  final LinuxRunner? linuxRunner;
  final Map<String, String>? parentEnvironment;
  final bool _isLinux;
  final bool _isWindows;
  final ChildProcessStarter _startProcess;
  final LinuxSharedLibCheck? sharedLibCheck;
  final bool Function(String exePath)? hasWindowsBuildFor;

  @override
  int? lastPid;

  @override
  Future<String?> start(LaunchSpec spec) async {
    if (spec.shellLine != null) {
      if (_isWindows && batchFile(spec.file)) {
        return 'This game starts through a batch file, which cannot be started with administrator rights. Choose the program itself in the game options.';
      }
      return _isWindows
          ? _shellExecute('runas', spec.file, spec.shellLine!, spec.workDir)
          : 'Administrator rights are needed.';
    }
    if (_isLinux && (spec.file == 'wine' || spec.file.toLowerCase().endsWith('.exe'))) {
      final wrapped = spec.file == 'wine'
          ? spec
          : LaunchSpec('wine', <String>[spec.file, ...spec.args], spec.workDir);
      return _startLinuxWindowsExe(wrapped);
    }
    if (spec.file.isEmpty || !(File(spec.file).existsSync() || spec.file == 'wine')) {
      return 'The game executable was not found: ${spec.file}';
    }
    // Windows starts a batch file through its command shell, which reads `& | < > ^ % ! "` of an argument as its
    // own signs (a password `a&calc` would run calc): such a start is refused, never rewritten
    if (_isWindows && batchFile(spec.file) && spec.args.any(shellSign)) {
      return 'This game starts through a batch file, which cannot take an argument with one of & | < > ^ % ! ". Choose the program itself in the game options.';
    }
    lastPid = null;
    final workDir = spec.workDir.isEmpty || !Directory(spec.workDir).existsSync() ? null : spec.workDir;
    final childEnv = linuxChildProcessEnv(
      parentEnv: parentEnvironment,
      isLinux: _isLinux,
    );
    if (_isLinux) {
      final checker = sharedLibCheck ?? LinuxSharedLibCheck(runLdd: lddRunnerFor(_startProcess));
      final missing = await checker.findMissingLibs(
        spec.file,
        workingDirectory: workDir,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
      );
      if (missing.isNotEmpty) {
        return _missingLibsError(spec.file, missing);
      }
    }
    try {
      final p = await _startProcess(
        spec.file,
        spec.args,
        workingDirectory: workDir,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
      lastPid = p.pid;
      return null;
    } on ProcessException catch (e) {
      if (_isLinux) {
        final fromErr = parseMissingSharedLibsFromStderr(e.message);
        if (fromErr.isNotEmpty) {
          return _missingLibsError(spec.file, fromErr);
        }
      }
      // ERROR_ELEVATION_REQUIRED: the core asks again with the elevated start.
      return e.errorCode == 740 ? 'elevation' : startErrorText(e.errorCode, e.message);
    }
  }

  String _missingLibsError(String exePath, List<String> missing) {
    final runner = linuxRunner ?? LinuxRunner(environment: parentEnvironment);
    final protonAvailable = runner.hasProton();
    final hasWin = hasWindowsBuildFor?.call(exePath) ?? false;
    return formatMissingSharedLibsError(
      missing,
      protonAvailable: protonAvailable,
      hasWindowsBuild: hasWin,
    );
  }

  Future<String?> _startLinuxWindowsExe(LaunchSpec spec) async {
    if (spec.args.isEmpty) {
      return 'The game executable was not found: ${spec.file}';
    }
    final exe = spec.args.first;
    if (exe.isEmpty || !File(exe).existsSync()) {
      return 'The game executable was not found: $exe';
    }
    final runner = linuxRunner ?? LinuxRunner();
    final resolved = runner.resolve(
      exePath: exe,
      gameArgs: spec.args.sublist(1),
      workDir: spec.workDir,
    );
    final plan = resolved.plan;
    if (plan == null) {
      return resolved.error ?? LinuxRunner.missingRunnerMessage;
    }
    try {
      Directory(plan.prefixDir).createSync(recursive: true);
      final clientPath = plan.environment['STEAM_COMPAT_CLIENT_INSTALL_PATH'] ?? '';
      if (clientPath.isNotEmpty) {
        Directory(clientPath).createSync(recursive: true);
      }
    } on FileSystemException catch (e) {
      return 'Could not create the game prefix folder: ${e.message}';
    }
    lastPid = null;
    try {
      final childEnv = linuxChildProcessEnv(
        overrides: plan.environment,
        parentEnv: parentEnvironment,
        isLinux: _isLinux,
      );
      final p = await _startProcess(
        plan.executable,
        plan.arguments,
        workingDirectory: spec.workDir.isEmpty || !Directory(spec.workDir).existsSync() ? null : spec.workDir,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
      lastPid = p.pid;
      return null;
    } on ProcessException catch (e) {
      return startErrorText(e.errorCode, e.message);
    }
  }

  @override
  Future<String?> open(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || !schemes.contains(u.scheme.toLowerCase())) {
      return 'Not a known link: $url';
    }
    if (!_isLinux && Platform.isWindows) {
      final e = _shellExecute('open', url, '', '');
      // 07 J10e: no program takes the link
      return e != null && u.scheme.toLowerCase() == 'steam' ? steamNotOpenText : e;
    }
    try {
      final childEnv = linuxChildProcessEnv(
        parentEnv: parentEnvironment,
        isLinux: _isLinux,
      );
      final isSteamClientAction =
          u.scheme.toLowerCase() == 'steam' && (u.host.toLowerCase() == 'install' || u.host.toLowerCase() == 'store');
      final p = await _startProcess(
        posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']),
        [url],
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
        mode: isSteamClientAction ? ProcessStartMode.normal : ProcessStartMode.detached,
      );
      if (isSteamClientAction) {
        try {
          unawaited(p.stdout.drain<void>().catchError((Object _) {}));
          unawaited(p.stderr.drain<void>().catchError((Object _) {}));
          final code = await p.exitCode.timeout(const Duration(milliseconds: 500));
          if (code != 0) {
            return steamNotOpenText;
          }
        } on TimeoutException {
          // xdg-open handed off and is still waiting on the handler.
        } on Object {
          // Stub or detached process without exitCode/pipes.
        }
      }
      return null;
    } on ProcessException catch (e) {
      return u.scheme.toLowerCase() == 'steam' ? steamNotOpenText : e.message;
    }
  }

  static String? _shellExecute(String verb, String file, String params, String dir) {
    final shell = DynamicLibrary.open('shell32.dll');
    final f = shell.lookupFunction<
      IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
      int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)
    >('ShellExecuteW');
    final v = verb.toNativeUtf16(), fl = file.toNativeUtf16(), p = params.toNativeUtf16(), d = dir.toNativeUtf16();
    try {
      final r = f(0, v, fl, params.isEmpty ? nullptr : p, dir.isEmpty ? nullptr : d, 1);
      return r > 32 ? null : shellErrorText(r);
    } finally {
      calloc
        ..free(v)
        ..free(fl)
        ..free(p)
        ..free(d);
    }
  }
}

/// Unified Steam Workshop and Arma 3 Creator DLC inventory resolver shared by details lines and join checks.
class SteamModResolver {
  SteamModResolver(this.library, {this.entriesProvider, int Function()? nowMs})
      : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppLibrary library;
  final List<JoinEntry> Function()? entriesProvider;
  final int Function() _nowMs;

  static const int _cacheTtlMs = 5000;
  final Map<int, ({int atMs, SteamWorkshopInventory inv})> _cache = <int, ({int atMs, SteamWorkshopInventory inv})>{};

  SteamWorkshopInventory workshopInventory(int appId, {bool refresh = false}) {
    final now = _nowMs();
    final cached = _cache[appId];
    if (!refresh && cached != null && now - cached.atMs < _cacheTtlMs) {
      return cached.inv;
    }
    final inv = library.steam.workshopInventory(appId);
    _cache[appId] = (atMs: now, inv: inv);
    return inv;
  }

  String _arma3InstallDir() {
    final fromSteam = library.steam.appInstallDir(107410, verifyDir: true);
    if (fromSteam != null && fromSteam.isNotEmpty) return fromSteam;
    final currentEntries = entriesProvider?.call();
    if (currentEntries != null) {
      for (final e in currentEntries) {
        if (e.gameKey == 'arma3' && e.exe.trim().isNotEmpty) {
          final dir = pdir(e.exe);
          if (dir.isNotEmpty && library.fs.dirExists(dir)) return dir;
        }
      }
    }
    for (final e in library.lib.entries) {
      if (e.gameKey == 'arma3' && e.exePath.trim().isNotEmpty) {
        final dir = pdir(e.exePath);
        if (dir.isNotEmpty && library.fs.dirExists(dir)) return dir;
      }
    }
    return '';
  }

  /// Returns the Creator DLC `-mod=` folder name (`GM`, `SPE`, `VN`, `CSLA`, `WS`, `RF`, `EF`) when present
  /// inside the Arma 3 install folder, or null when not installed or unknown.
  String? arma3CreatorDlcFolder(int appId) {
    final name = arma3CreatorDlcFolders[appId];
    if (name == null) return null;
    final arma3Dir = _arma3InstallDir();
    if (arma3Dir.isEmpty) return null;
    if (library.fs.dirExists(pjoin(arma3Dir, name))) return name;
    final lower = name.toLowerCase();
    if (lower != name && library.fs.dirExists(pjoin(arma3Dir, lower))) return lower;
    return null;
  }

  bool? haveArma3Mod(Arma3Mod m) {
    if (m.dlc) return arma3CreatorDlcFolder(m.id) != null;
    if (m.isLocal) return false;
    final item = workshopInventory(107410).lookup(m.id);
    if (item.state == WorkshopItemState.unknown) return null;
    return item.isReady;
  }

  bool? haveDayzMod(Arma3Mod m) {
    if (m.dlc || m.isLocal) return false;
    final item = workshopInventory(221100).lookup(m.id);
    if (item.state == WorkshopItemState.unknown) return null;
    return item.isReady;
  }

  Arma3ModPlan evaluate(Arma3Info? info, {required bool isDayz, bool refresh = true, bool windows = true}) {
    final appId = isDayz ? 221100 : 107410;
    final inv = workshopInventory(appId, refresh: refresh);
    return evaluateArma3Mods(
      info,
      workshopLookup: inv.lookup,
      dlcFolder: isDayz ? null : arma3CreatorDlcFolder,
      isDayz: isDayz,
      windows: windows,
    );
  }
}

/// Joins from the Servers window through the core flow (07): quick query, questions, passwords, History, Auto-retry.
class JoinController {
  JoinController({
    required this.model,
    required this.ui,
    required this.launcher,
    required ProtectedStore store,
    JoinSystem? system,
    this.library,
    Clock? clock,
    this.entries = const [],
    this.dirExists,
    this.localAppDataPath,
    this.retryEvery = const Duration(seconds: detailsTickSeconds),
    this.windows,
  }) : passwords = SavedPasswords(store),
       system = system ?? WinJoinSystem(),
       clock = clock ?? SystemClock() {
    logRedactors.add(log.redact); // errors.log hides the passwords of this join log too
    _unregisterShutdown = ShutdownHooks.register(_onAppShutdown);
    if (library != null) {
      _prevArma3Have = arma3Have;
      _prevDayzHave = dayzHave;
      _modResolver = SteamModResolver(library!, entriesProvider: () => entries);
      _ownArma3Have = _modResolver!.haveArma3Mod;
      _ownDayzHave = _modResolver!.haveDayzMod;
      arma3Have = _ownArma3Have;
      dayzHave = _ownDayzHave;
    }
  }

  final JoinSystem system;

  /// The library (08): entries, Steam apps, versions, Add Game to Library; null in tests that give [entries].
  final AppLibrary? library;

  final ServersModel model;
  final JoinUi ui;

  /// Opens the install window of the free client of a game and ends when it closes (J13a); null: there is none.
  Future<void> Function(GameDef game, {String client})? installClient;

  /// Optional Windows 1-click CoD2x installer callback wired to [JoinFlow.installCod2x].
  Future<bool> Function(JoinEntry entry, Cod2InstallInfo info)? get installCod2x => flow.installCod2x;
  set installCod2x(Future<bool> Function(JoinEntry entry, Cod2InstallInfo info)? value) => flow.installCod2x = value;

  /// Optional Windows Stage 5 1-click CoD4X installer callback wired to [JoinFlow.installCod4x].
  Future<bool> Function(JoinEntry entry, Cod4InstallInfo info)? get installCod4x => flow.installCod4x;
  set installCod4x(Future<bool> Function(JoinEntry entry, Cod4InstallInfo info)? value) => flow.installCod4x = value;

  /// Pre-Join Mod Dialog callback for Arma 3 and DayZ when mods/CDLCs have issues; null falls back to [ui.ask].
  Future<Arma3JoinDecision> Function(
    JoinRow row,
    Arma3ModPlan plan, {
    required bool nonStandardQport,
    required bool windows,
  })? armaModDialog;

  /// The Doom carrier (odamex, zandronum) that answered an address, '' when not known (J13b).
  String Function(String host, int port)? carrierOf;

  /// J13b: the carriers whose client joins this row: none for a game that is no Doom list game.
  List<String> _carriers(ListRow r) {
    final d = model.catalog.byName(r.rec.game);
    if (d == null || askedAs(model.catalog, d).every((g) => g.key == d.key)) {
      return const <String>[];
    }
    final known = carrierOf?.call(r.rec.host, r.rec.port) ?? '';
    return known.isNotEmpty ? <String>[known] : doomCarriers.toList();
  }

  /// J13b: the entries a Doom row may start: the carrier's client whatever Doom game it was installed for (shown as
  /// the row's game) and program files picked in this session; other Doom programs (UZDoom, Brutal Doom) cannot join.
  List<JoinEntry> _carrierEntries(ListRow r, List<String> carriers) {
    final d = model.catalog.byName(r.rec.game)!;
    const doom = <String>{'doom', 'doom2', ...doomCarriers};
    bool client(JoinEntry e) {
      final f = e.exe.replaceAll(String.fromCharCode(92), '/').toLowerCase();
      final name = f.substring(f.lastIndexOf('/') + 1);
      return carriers.any(name.startsWith);
    }

    return <JoinEntry>[
      for (final e in entries)
        if (!doom.contains(e.gameKey))
          e
        else if (client(e) || e.id.startsWith('exe:'))
          e.copyWith(launchOptions: iwadFor(d.key, e.launchOptions, folderFiles(e.exe)), gameKey: d.key, also: const <String>[]),
    ];
  }
  final ProcessLauncher launcher;
  final SavedPasswords passwords;
  final Clock clock;
  final bool Function(String dirPath)? dirExists;

  /// Optional override for Windows `%LOCALAPPDATA%` path used by local CoD4X/PunkBuster detection (tests).
  final String? Function()? localAppDataPath;

  final Duration retryEvery;
  final bool? windows;

  /// Library entries (area 08).
  List<JoinEntry> entries;

  /// Auto-retry of the Connect menu: Connect on a full server waits instead of asking (S12 vector). Kept as
  /// `join.autoRetry`, on unless 0 (05 L0d).
  bool get autoRetry => model.settings.onUnless0('join.autoRetry');
  set autoRetry(bool v) {
    model.settings.setBool('join.autoRetry', v);
    model.settingsChanged();
  }
  void Function()? onGameLaunched;
  void Function(String game, String address, String serverName)? onPlayingChanged;
  final JoinLog log = JoinLog();
  String _said = '';
  bool _hasSteamClient() {
    final lib = library;
    if (lib == null) return false;
    final isWin = windows ?? Platform.isWindows;
    if (isWin) {
      return lib.steam.root() != null || lib.steam.steamExecutable() != null;
    }
    if (lib.steam.steamExecutable() != null) {
      return true;
    }
    final fs = lib.fs;
    for (final r in lib.steam.roots()) {
      final norm = r.replaceAll(r'\', '/');
      if (norm.contains('/.var/app/com.valvesoftware.Steam/')) {
        if (fs.exists('/usr/bin/flatpak') ||
            fs.exists('/bin/flatpak') ||
            fs.exists(pjoin(r, 'steam.sh')) ||
            fs.exists(pjoin(r, 'ubuntu12_32/steam'))) {
          return true;
        }
        continue;
      }
      if (norm.contains('/snap/steam/')) {
        if (fs.exists('/snap/bin/steam') ||
            fs.exists(pjoin(r, 'steam.sh')) ||
            fs.exists(pjoin(r, 'ubuntu12_32/steam'))) {
          return true;
        }
        continue;
      }
      if (fs.exists(pjoin(r, 'steam.sh')) ||
          fs.exists(pjoin(r, 'steam')) ||
          fs.exists(pjoin(r, 'ubuntu12_32/steam'))) {
        return true;
      }
    }
    return false;
  }

  bool? _isSteamAppRunning(int appId, JoinEntry e, GameDef? d) {
    final modFolder = modOfLaunch(e.launchOptions).isNotEmpty
        ? modOfLaunch(e.launchOptions)
        : (ownBaseModBySteamApp[appId] ?? '');
    final exact = system.isSteamAppRunning(appId, exePath: e.exe, modFolder: modFolder);
    if (exact != null) return exact;
    final cleanExe = e.exe.trim();
    if (cleanExe.isEmpty) return null;
    final base = cleanExe.replaceAll(r'\', '/').split('/').last.toLowerCase();
    final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
    if (sharedSteamProcessNames.contains(base) || sharedSteamProcessNames.contains(stem)) {
      return null;
    }
    return isUniqueSteamExeRunning(cleanExe, system.runningNames());
  }

  late final JoinFlow flow = JoinFlow(
    catalog: model.catalog,
    clock: clock,
    ui: _Ui(this),
    launcher: launcher,
    passwords: passwords,
    settings: model.settings.ini,
    history: model.history,
    log: log,
    entries: entries,
    steamInstalled: library == null ? null : (app) => library!.steamInstalled(app),
    hasSteamClient: library == null ? null : _hasSteamClient,
    exeVersion: library?.exeVersion,
    findSteamHlExe: library == null ? null : _findSteamHlExe,
    findSteamExe: library == null ? null : () => library!.steam.steamExecutable(),
    runningProcesses: system.runningNames,
    isSteamAppRunning: _isSteamAppRunning,
    vrisingPersistenceVersion: library == null ? null : _vrisingPersistenceVersion,
    dirExists: dirExists ??
        (library == null
            ? null
            : (unwrapLibFs(library!.fs) is IoLibFs ? (String p) => Directory(p).existsSync() : library!.fs.dirExists)),
    inspectCod2: library == null ? null : (e) => detectCod2Install(library!.fs, e.exe),
    inspectCod4: library == null
        ? null
        : (e) {
            final isWin = windows ?? Platform.isWindows;
            final localAppData = localAppDataPath?.call() ?? (isWin ? (Platform.environment['LOCALAPPDATA'] ?? '') : '');
            return detectCod4Install(
              library!.fs,
              e.exe,
              localAppData: localAppData,
              launchOptions: '${e.launchOptions} ${e.joinExtra}',
            );
          },
    quick: (r) async {
      // 02 rule 81: an answer of the last 3 s is this moment's; else one probe (joined with a running one, gated)
      // in running time (05 L32a): after a clock set back an old answer must not count as fresh
      final fresh = _fresh;
      final asked = fresh?.askedMono;
      if (fresh != null && fresh.key == rowKey(r.host, r.port) && asked != null && fresh.online && (model.mono() - asked).inMilliseconds < freshMs) {
        final occ = serverOccupancy(fresh.rec, online: fresh.online);
        return QuickAnswer(
          occ.total,
          fresh.rec.max,
          fresh.rec.password,
          humans: occ.humans,
          bots: occ.bots,
          botsByServer: botsCertain(fresh.rec) || fresh.rec.bots > fresh.rec.players,
          punkBuster: fresh.rec.punkBuster,
          version: fresh.rec.version,
          cod2Proto: cod2ProtocolFromVersion(fresh.rec.version, raw: fresh.rec.raw),
          cod4Proto: cod4ProtocolFromVersion(fresh.rec.version, raw: fresh.rec.raw),
        );
      }
      final f = await model.net.probe(model.catalog.byName(r.game), r.host, r.port, r.qport);
      if (f == null) return null;
      final occ = serverOccupancy(f);
      return QuickAnswer(
        occ.total,
        f.max,
        f.password,
        humans: occ.humans,
        bots: occ.bots,
        botsByServer: botsCertain(f) || f.bots > f.players,
        punkBuster: f.punkBuster,
        version: f.version,
        cod2Proto: cod2ProtocolFromVersion(f.version, raw: f.raw),
        cod4Proto: cod4ProtocolFromVersion(f.version, raw: f.raw),
      );
    },
    resolve: (h, ms) async => model.queryResolve?.call(h, ms),
    // 07 J7b: Arma 3 / DayZ Smart Join mod evaluation and Pre-Join Mod Dialog
    armaJoin: library == null ? null : _armaJoin,
    windows: windows ?? Platform.isWindows,
  )..notice = (text) => _said = text;

  /// 07 J7b: queries server mods (4 s), evaluates batch Workshop inventory and Creator DLC folders, and either
  /// authorizes direct launch or invokes the Pre-Join Mod Dialog.
  Future<Arma3JoinDecision> _armaJoin(JoinRow r, {required bool isDayz}) async {
    final joinGen = _joinGen;
    bool stale() => _disposed || joinGen != _joinGen;
    if (stale()) return const Arma3JoinDecision.cancel();
    final d = model.catalog.byKey(isDayz ? 'dayz' : 'arma3');
    Arma3Info? info;
    if (d != null) {
      try {
        info = (await model.net.live(d, r.host, r.port, r.qport).timeout(const Duration(seconds: 4))).arma3;
      } on Object {
        info = null;
      }
    }
    if (stale()) return const Arma3JoinDecision.cancel();
    final isWin = windows ?? Platform.isWindows;
    var plan = _modResolver!.evaluate(info, isDayz: isDayz, refresh: true, windows: isWin);
    JoinEntry? targetEntry;
    if (d != null) {
      final cands = flow.entriesFor(d);
      if (cands.length == 1) {
        targetEntry = cands.single;
      } else if (cands.length > 1) {
        final remembered = model.settings.ini['join.pick.${d.name}'];
        targetEntry = cands.where((e) => e.id == remembered).firstOrNull ??
            preferredEntry(model.catalog, cands, folder: r.folder, proto: r.proto, version: r.version, exeVersion: library?.exeVersion) ??
            cands.first;
      }
    }
    final appId = isDayz ? 221100 : 107410;
    final userOpts = targetEntry == null ? const <String>[] : steamOptions(appId, targetEntry.launchOptions);
    final hasManualMod = userOpts.any((a) => a.toLowerCase().startsWith('-mod='));
    if (hasManualMod && (plan.directModArg.isNotEmpty || plan.joinAnywayModArg.isNotEmpty)) {
      plan = plan.withAdvisory(steamManualModReplacedText);
    }
    final steamBin = library!.steam.steamExecutable()?.trim() ?? '';
    if (d != null) {
      const maxWinCmdLen = 32767;
      final pwReserve = r.locked ? 'p' * 64 : '';
      bool exceedsTransport(String modArg) {
        if (modArg.isEmpty) return false;
        final joinArgs = joinArgsFor(
          flow.templates,
          d,
          r.host,
          r.port,
          password: pwReserve,
          extra: targetEntry?.joinExtra ?? '',
          connectArgs: targetEntry?.connectArgs ?? '',
          armaMods: modArg,
          qport: r.qport,
        );
        final effOpts = <String>[
          for (final a in userOpts)
            if (!a.toLowerCase().startsWith('-mod=')) a,
        ];
        if (steamBin.isNotEmpty) {
          if (!isWin) return false;
          final spec = steamAppLaunchSpec(steamBin, appId, [...effOpts, ...joinArgs]);
          return quoteArgs([spec.file, ...spec.args]).length >= maxWinCmdLen;
        }
        final viaSteam = targetEntry == null || joinsBySteam(targetEntry, launcherDirect: true, def: d);
        if (viaSteam) {
          return steamRunUrl(appId, [...effOpts, ...joinArgs]) == null;
        }
        if (!isWin) return false;
        final spec = launchSpec(targetEntry, joinArgs, windows: isWin);
        return quoteArgs([spec.file, ...spec.args]).length >= maxWinCmdLen;
      }

      final directTooLong = exceedsTransport(plan.directModArg);
      final anywayTooLong = plan.joinAnywayModArg == plan.directModArg
          ? directTooLong
          : exceedsTransport(plan.joinAnywayModArg);
      if (directTooLong || anywayTooLong) {
        plan = plan.withTransportTooLong(true, joinAnywayTooLong: anywayTooLong);
      }
    }
    if (plan.canAutoDirect) {
      if (stale()) return const Arma3JoinDecision.cancel();
      final notes = <String>[
        if (hasManualMod && plan.directModArg.isNotEmpty) steamManualModReplacedText,
        for (final note in plan.advisories)
          if (note != steamManualModReplacedText) note,
      ];
      if (notes.isNotEmpty) {
        final msg = notes.join(' ');
        log.log('${isDayz ? 'DayZ' : 'Arma 3'}: $msg');
        flow.notice?.call(msg);
      }
      return Arma3JoinDecision.direct(plan.directModArg);
    }
    if (stale() || _armaDialogOpen) return const Arma3JoinDecision.cancel();
    final nonStandardQport = !isDayz && isNonStandardArma3QueryPort(r.port, r.qport);
    _armaDialogOpen = true;
    final Arma3JoinDecision decision;
    try {
      final dialog = armaModDialog;
      if (dialog != null) {
        decision = await dialog(r, plan, nonStandardQport: nonStandardQport, windows: isWin);
      } else {
        decision = await _armaFallbackAsk(plan, isDayz: isDayz, windows: isWin);
      }
    } finally {
      _armaDialogOpen = false;
    }
    if (stale()) return const Arma3JoinDecision.cancel();
    if (decision.action == Arma3JoinAction.direct) {
      if (plan.modsCut) {
        log.log('${isDayz ? 'DayZ' : 'Arma 3'}: $arma3CutModsNotice');
        flow.notice?.call(arma3CutModsNotice);
      } else if (hasManualMod && decision.modArg.isNotEmpty) {
        log.log('${isDayz ? 'DayZ' : 'Arma 3'}: $steamManualModReplacedText');
        flow.notice?.call(steamManualModReplacedText);
      }
    }
    return decision;
  }

  Future<Arma3JoinDecision> _armaFallbackAsk(Arma3ModPlan plan, {required bool isDayz, required bool windows}) async {
    final launcherLabel = isDayz ? 'Open in DayZ Launcher' : 'Open in Arma 3 Launcher';
    final title = plan.queryFailed
        ? 'Could not check server mods'
        : plan.parseUncertain
            ? 'Could not verify server mods'
            : 'Mods required';
    final parts = <String>[];
    if (plan.queryFailed) {
      parts.add('The server did not return its mod list.');
    } else if (plan.parseUncertain) {
      parts.add('The server mod list could not be read reliably.');
    }
    if (plan.modsCut) parts.add(arma3CutModsNotice);
    if (plan.transportTooLong) parts.add(steamModsTooLongText);
    if (plan.missingDlcs.isNotEmpty) {
      parts.add('Missing Creator DLCs: ${plan.missingDlcs.take(4).map((m) => m.name).join(', ')}.');
    }
    if (plan.missingWorkshop.isNotEmpty) {
      final names = plan.missingWorkshop.take(4).map((m) => m.name).join(', ');
      parts.add('${plan.missingWorkshop.length} missing Workshop mods: $names.');
    }
    if (plan.downloadingWorkshop.isNotEmpty) {
      parts.add('${plan.downloadingWorkshop.length} mods currently downloading.');
    }
    if (plan.outdatedWorkshop.isNotEmpty) {
      parts.add('${plan.outdatedWorkshop.length} mods outdated or updating.');
    }
    if (plan.unknownWorkshop.isNotEmpty) {
      parts.add('${plan.unknownWorkshop.length} unverified Workshop mods.');
    }
    if (plan.localMods.isNotEmpty) {
      parts.add('${plan.localMods.length} local or non-Workshop mods required.');
    }
    parts.addAll(plan.advisories);
    final allowAnyway = !plan.joinAnywayTooLong;
    final buttons = windows
        ? <String>[launcherLabel, 'Retry', if (allowAnyway) 'Join anyway', 'Cancel']
        : <String>['Retry', if (allowAnyway) 'Join anyway', launcherLabel, 'Cancel'];
    final picked = await _Ui(this).ask(title, parts.join(' '), buttons);
    if (picked == launcherLabel) return const Arma3JoinDecision.launcher();
    if (picked == 'Retry') return const Arma3JoinDecision.retry();
    if (allowAnyway && picked == 'Join anyway') return Arma3JoinDecision.direct(plan.joinAnywayModArg);
    return const Arma3JoinDecision.cancel();
  }

  int _vrisingPersistenceVersion(String? entryDir) {
    final lib = library;
    if (lib == null) return vrisingDefaultPersistenceVersion;
    if (entryDir != null && entryDir.isNotEmpty) {
      if (lib.fs.exists(pjoin(pjoin(entryDir, 'VRising_Data'), 'VersionDataSettings.json'))) {
        return readVRisingPersistenceVersion(lib.fs, entryDir);
      }
    }
    return readVRisingPersistenceVersion(lib.fs, lib.steam.appInstallDir(vrisingSteamAppId));
  }

  /// The row of the running Connect: a fresh answer of it stands in for the quick query.
  ListRow? _fresh;
  static const int freshMs = 3000;

  /// Joined server whose game runs: no background queries to it (06 S13).
  String playingKey = '';
  int? _activePlayingLaunchId;

  /// A started join keeps the background queries off its server this long (07 J16): the game connects alone.
  static const int quietAfterJoinSeconds = 60;
  int _launchSeq = 0;
  // in running time (05 L32a), launch-owned so confirmed game exit clears only its own lease.
  final Map<String, ({int launchId, Duration deadline})> _quietUntil = {};

  /// Called whenever quiet leases or active game-playing tracking state changes.
  void Function()? onQuietChanged;

  /// No background query (details band) to this row now: Auto-retry asks it, its game runs, or it was just joined.
  bool quiet(ListRow r) {
    if (identical(retrying, r) || (playingKey.isNotEmpty && r.key == playingKey)) {
      return true;
    }
    final lease = _quietUntil[r.key];
    return lease != null && model.mono() < lease.deadline;
  }

  Timer? _retry;
  ListRow? retrying;

  /// Counts the starts and stops of Auto-retry: an answer asked for under an older number is not used.
  int _retryGen = 0;

  /// Counts user-initiated join attempts so a stale post-install continuation cannot hijack a newer join.
  int _joinGen = 0;

  /// Guards against stacking a second Pre-Join Mod Dialog while one is already open.
  bool _armaDialogOpen = false;

  /// Auto-retry details for the details band (S12): the band shows them instead of asking itself.
  void Function(ListRow row, LiveResult live)? onRetryDetail;

  /// Called right when Auto-retry starts watching [row].
  void Function(ListRow row)? onAutoRetryStart;

  /// Called whenever Auto-retry starts or stops so live tracking can pause or resume.
  void Function()? onRetryChanged;

  /// Maximum wait for a Steam-launched game process to appear before clearing playing status.
  static const int steamAppearTimeoutMs = 90000;

  final AutoRetry _auto = AutoRetry();

  static JoinRow rowOf(ListRow r) {
    final occ = serverOccupancy(r.rec, online: r.online);
    return JoinRow(
      host: r.rec.host,
      port: r.rec.port,
      qport: r.rec.queryPort > 0 ? r.rec.queryPort : r.query.port,
      game: r.rec.game,
      title: plainText(r.rec.name),
      online: r.online,
      locked: r.rec.password,
      players: occ.total,
      max: r.rec.max,
      humans: occ.humans,
      bots: occ.bots,
      botsByServer: botsCertain(r.rec) || r.rec.bots > r.rec.players,
      invite: r.rec.invite,
      joinCode: r.rec.joinCode,
      folder: r.rec.folder,
      proto: r.rec.proto,
      cod2Proto: cod2ProtocolFromVersion(r.rec.version, raw: r.rec.raw),
      cod4Proto: cod4ProtocolFromVersion(r.rec.version, raw: r.rec.raw),
      version: r.rec.version,
      rehldsWon: r.rec.rehldsWon,
      punkBuster: r.rec.punkBuster,
    );
  }

  /// The entries Connect using other client offers, read now (the library may have changed since the last join).
  List<JoinEntry> get choices {
    _readEntries();
    return entries;
  }

  /// The library's entries and the program files of this session that are in no library.
  void _readEntries() {
    if (library != null) {
      entries = [...library!.joinEntries, ...entries.where((e) => e.id.startsWith('exe:'))];
    }
    flow.entries = entries;
  }

  String _gameKeyOf(ListRow r) => model.catalog.byName(r.rec.game)?.key ?? r.rec.game;

  String _runningSample(ListRow r) {
    final running = system.runningNames();
    if (running.isEmpty) return '';
    final d = model.catalog.byName(r.rec.game);
    final relevant = <String>{
      for (final e in entries)
        if (d == null || e.gameKey == d.key || e.also.contains(d.key)) ...watchNames(<String>[e.exe]),
    };
    if (relevant.isEmpty) return '';
    final hits = <String>[
      for (final n in running)
        if (relevant.contains(n.toLowerCase())) n,
    ];
    if (hits.isEmpty) return '';
    return hits.take(8).join(',');
  }

  static String _exeBaseName(String path) {
    final norm = path.replaceAll(r'\', '/').trim();
    if (norm.isEmpty) return '';
    final idx = norm.lastIndexOf('/');
    return idx >= 0 ? norm.substring(idx + 1) : norm;
  }

  /// Connect, double click, Enter (J16). The outcome as a short note for the status line.
  /// [pick]: the entry of a program file chosen for this join (J14a).
  Future<JoinOutcome> connect(ListRow r, {bool force = false, String pick = ''}) async {
    final joinRow = rowOf(r);
    if (!force && pick.isEmpty && flow.isAsking(joinRow.at)) {
      return const JoinOutcome('ignored');
    }
    final joinGen = ++_joinGen;
    _said = '';
    // 07 J16b: a Connect on another server ends the wait for a slot: the user moved on
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    if (DebugLog.enabled) {
      final full = r.row.full;
      final run = _runningSample(r);
      DebugLog.log(
        'join',
        'connect ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} players=${r.total}/${r.rec.max} full=$full running=[$run]',
      );
    }
    final carriers = _carriers(r);
    if (carriers.isNotEmpty) {
      flow.entries = _carrierEntries(r, carriers);
    }
    final gKey = _gameKeyOf(r);
    final isArmaOrDayz = gKey == 'arma3' || gKey == 'dayz';
    bool stale() => joinGen != _joinGen || (_disposed && isArmaOrDayz);
    _fresh = r;
    final JoinOutcome out;
    try {
      out = await flow.connect(
        joinRow,
        force: force,
        asked: force,
        pick: pick,
        isStale: stale,
      );
    } finally {
      _fresh = null;
    }
    if (_disposed) {
      return isArmaOrDayz ? const JoinOutcome('cancel') : out;
    }
    if (joinGen != _joinGen) {
      return const JoinOutcome('cancel');
    }
    if (out.kind == 'missing' && pick.isEmpty) {
      return _required(r, pickDirectly: out.detail == 'pickExe', joinGen: joinGen);
    }
    _after(r, out);
    return out;
  }

  /// Where a failed join is written (errors.log, 07 J4a); set by the program.
  static void Function(String line)? failureSink;

  /// The outcomes that hand the server to a game or a launcher.
  static const Set<String> _handedOver = <String>{'started', 'steam', 'url', 'launcher'};

  static bool _isSteamNonLaunch(JoinOutcome o) =>
      o.kind == 'steam' &&
      (o.detail == 'store' ||
          o.detail == 'steam_store' ||
          o.detail.startsWith('steam://store') ||
          o.detail == 'install' ||
          o.detail.startsWith('steam://install'));

  void _after(ListRow r, JoinOutcome out, {JoinEntry? chosenEntry}) {
    if (_disposed) {
      return;
    }
    if (DebugLog.enabled) {
      final d = model.catalog.byName(r.rec.game);
      final action = switch (out.kind) {
        'started' => 'direct_exe',
        'steam' => out.detail == 'install' || out.detail.startsWith('steam://install')
            ? 'install'
            : (out.detail == 'store' || out.detail == 'steam_store' || out.detail.startsWith('steam://store')
                ? 'store'
                : (out.detail.startsWith('steam://run')
                    ? 'steam_run'
                    : (out.detail.startsWith('steam://connect') ? 'steam_connect' : 'steam_launch'))),
        'autoRetry' => 'auto_retry',
        _ => out.kind,
      };
      final startedEntry = chosenEntry ??
          (out.entryId.isNotEmpty ? entries.where((e) => e.id == out.entryId).firstOrNull : null);
      String exePath = out.exe;
      if (exePath.isEmpty && startedEntry != null) {
        exePath = startedEntry.exe;
      }
      final exeBase = _exeBaseName(exePath);
      final mod = r.rec.folder.isNotEmpty
          ? r.rec.folder
          : (startedEntry != null ? modOfLaunch(startedEntry.launchOptions) : '');
      final appId = startedEntry != null && startedEntry.steamAppId > 0 ? startedEntry.steamAppId : (d?.steamApp ?? 0);
      final metaParts = <String>[
        if (exeBase.isNotEmpty) 'exe=${DebugLog.safeVal('exe', exeBase, maxLen: 48)}',
        if (mod.isNotEmpty) 'mod=${DebugLog.safeVal('mod', mod, maxLen: 32)}',
        if (appId > 0) 'appId=$appId',
      ];
      final metaStr = metaParts.isEmpty ? '' : ' ${metaParts.join(' ')}';
      String detailPart = '';
      if (out.kind == 'failed') {
        final detail = DebugLog.safeVal('detail', log.redact(out.detail), maxLen: 64);
        if (detail.isNotEmpty) detailPart = ' detail=$detail';
      } else if (out.kind != 'steam' && out.kind != 'url' && out.kind != 'launcher' && out.kind != 'started') {
        final detail = DebugLog.safeVal('detail', log.redact(out.detail), maxLen: 64);
        if (detail.isNotEmpty) detailPart = ' detail=$detail';
      }
      DebugLog.log(
        'join',
        'result ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} action=$action$metaStr$detailPart',
      );
    }
    if (out.kind != 'autoRetry' && retrying?.key == r.key) {
      stopRetry();
    }
    if (out.kind == 'failed') {
      final last = log.lines.isEmpty ? '' : ' | ${log.lines.last}';
      failureSink?.call('Join failed (${r.address}): ${out.detail}$last');
    }
    if (out.kind == 'autoRetry') {
      // 07 J16b: chosen in the Server is full question: the switch shows it and ends it
      autoRetry = true;
      _watch(r, chosenEntry: chosenEntry);
    }
    // 07 J16c: Steam store/install pages and external download links are not game starts
    final isExternalDownload = out.kind == 'url' && (out.detail == cod4xDownloadUrl || out.detail == cod2xReleasePageUrl);
    final handedOver = _handedOver.contains(out.kind) && !_isSteamNonLaunch(out) && !isExternalDownload;
    int? launchId;
    if (handedOver) {
      launchId = ++_launchSeq;
      _quietUntil[r.key] = (
        launchId: launchId,
        deadline: model.mono() + const Duration(seconds: quietAfterJoinSeconds),
      );
      if (_quietUntil.length > 50) {
        _quietUntil.removeWhere((_, lease) => lease.deadline < model.mono());
      }
    }
    if (out.kind == 'started') {
      _follow(
        r,
        out.detail,
        startedExe: out.exe,
        entryId: out.entryId.isNotEmpty ? out.entryId : (chosenEntry?.id ?? ''),
        launchId: launchId,
      );
    } else if (out.kind == 'steam' && out.exe.isNotEmpty && !_isSteamNonLaunch(out)) {
      _follow(
        r,
        '',
        steamExe: out.exe,
        entryId: out.entryId.isNotEmpty ? out.entryId : (chosenEntry?.id ?? ''),
        launchId: launchId,
      );
    }
    if (out.kind == 'steam' &&
        (out.detail == 'install' ||
            out.detail == 'steam_store' ||
            out.detail.startsWith('steam://install') ||
            out.detail.startsWith('steam://store'))) {
      final d = model.catalog.byName(r.rec.game);
      if (d != null && d.steamApp > 0) {
        library?.steamInstalled.invalidate(d.steamApp);
      } else {
        library?.steamInstalled.clear();
      }
    }
    if (handedOver) {
      onQuietChanged?.call();
      model.notifyTrackingPolicyChanged();
      model.saveHistory();
      model.used(r.rec.game);
      model.settingsChanged();
      onGameLaunched?.call();
    }
    // 07 J10d: what the flow had to say about a start it made (e.g. launch options dropped or non-standard qport)
    final said = _said;
    _said = '';
    model.note = said.isNotEmpty && const {'started', 'steam', 'launcher'}.contains(out.kind) && !_isSteamNonLaunch(out)
        ? said
        : noteOf(out, r);
    model.touched();
  }

  /// S12: asks the full server on retryEvery (full details every 4th tick), joining on the first non-full answer.
  void _watch(ListRow r, {JoinEntry? chosenEntry}) {
    if (_disposed) {
      return;
    }
    stopRetry(logCancel: false);
    final gen = ++_retryGen;
    bool stale() => _disposed || gen != _retryGen;
    retrying = r;
    if (DebugLog.enabled) {
      DebugLog.log('join', 'auto-retry start ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)}');
    }
    onAutoRetryStart?.call(r);
    onRetryChanged?.call();
    model.notifyTrackingPolicyChanged();
    model.rowsTouched();
    _auto
      ..on = true
      ..toast = '';
    final d = model.catalog.byName(r.rec.game);
    var asking = false;
    var ticks = 0;
    var lastTickState = '';
    _retry = Timer.periodic(retryEvery, (_) async {
      if (stale() || d == null || asking || model.isTrafficPaused) {
        return;
      }
      asking = true;
      ServerRecord? f;
      try {
        // S12: the status query, the full details every 4th tick (02 rules 81, 88)
        if (fullDetailsAt(++ticks)) {
          final live = await model.net.live(d, r.rec.host, r.rec.port, r.rec.queryPort);
          if (stale()) {
            return;
          }
          f = live.info;
          onRetryDetail?.call(r, live);
        } else {
          f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
        }
      } on Object {
        f = null;
      } finally {
        asking = false;
      }
      if (stale()) {
        return;
      }
      if (f != null) {
        r.answer(f.copyWith(game: d.name), at: model.now(), mono: model.mono());
        model.touched();
      }
      if (DebugLog.enabled) {
        final tickState = f == null ? 'miss' : '${f.players}/${f.max}';
        if (tickState != lastTickState) {
          lastTickState = tickState;
          DebugLog.log(
            'join',
            'auto-retry tick ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} players=$tickState',
          );
        }
      }
      if (_auto.tick(f == null ? null : playersText(f))) {
        if (DebugLog.enabled) {
          DebugLog.log('join', 'auto-retry trigger ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)}');
        }
        stopRetry(logCancel: false);
        final joining = _retryGen;
        final joinGen = ++_joinGen;
        _said = '';
        bool joinStale() => _disposed || joinGen != _joinGen;
        model.note = _auto.toast;
        model.touched();
        _readEntries();
        final JoinOutcome out;
        if (chosenEntry != null) {
          final all = entries;
          final chosen = _prepareChosenEntry(chosenEntry, r, all);
          if (chosen.incompatible) {
            return;
          }
          flow.entries = [for (final e in all) if (e.id != chosen.id) e, chosen];
          try {
            out = await flow.connect(rowOf(r), force: true, asked: true, chosen: chosen.id, isStale: joinStale);
          } finally {
            flow.entries = all;
          }
        } else {
          final carriers = _carriers(r);
          if (carriers.isNotEmpty) {
            flow.entries = _carrierEntries(r, carriers);
          }
          out = await flow.connect(rowOf(r), force: true, asked: true, isStale: joinStale);
        }
        final isExternalDownload =
            out.kind == 'url' && (out.detail == cod4xDownloadUrl || out.detail == cod2xReleasePageUrl);
        final launched = _handedOver.contains(out.kind) && !_isSteamNonLaunch(out) && !isExternalDownload;
        // a newer join or Auto-retry goes on over a join that came to nothing, a game that started is always followed
        if (_disposed || ((joinGen != _joinGen || joining != _retryGen) && !launched)) {
          return;
        }
        if (out.kind == 'missing' && chosenEntry == null) {
          unawaited(_required(r, pickDirectly: out.detail == 'pickExe', joinGen: joinGen));
          return;
        }
        _after(r, out, chosenEntry: chosenEntry);
      }
    });
    model.note = 'Server is full - joining when a slot is free';
  }

  /// J12: the started game is followed (job object, else by its program names); the window shows it while it runs.
  void _follow(
    ListRow r,
    String title, {
    String steamExe = '',
    String startedExe = '',
    String entryId = '',
    int? launchId,
  }) {
    if (_disposed) {
      return;
    }
    // 07 J12c: a start by Steam has no process of ours: its program names are watched
    final bySteam = steamExe.isNotEmpty;
    if (bySteam && watchNames(<String>[steamExe]).isEmpty) {
      return;
    }
    final pid = !bySteam && launcher is PidLauncher ? (launcher as PidLauncher).lastPid : null;
    final job = pid == null ? null : system.jobFor(pid);
    final names = watchNames(<String>[
      if (bySteam)
        steamExe
      else if (startedExe.isNotEmpty)
        startedExe
      else if (entryId.isNotEmpty) ...<String>[
        for (final e in entries)
          if (e.id == entryId && e.exe.isNotEmpty) e.exe,
      ] else ...<String>[
        for (final e in entries)
          if (e.title == title && e.exe.isNotEmpty) e.exe,
      ],
      if (r.rec.game.toLowerCase() == "garry's mod") ...const <String>['gmod.exe', 'hl2.exe'],
    ]);
    bool running(String n) => system.runningNames().any((p) => matchesProcessName(p, n));
    final stop = _StopJob(job);
    _tracks.add(stop);
    var nativeSeen = false;
    bool watched(String n) {
      if (stop.stopped) return false;
      final hit = running(n);
      if (hit) nativeSeen = true;
      return hit;
    }

    final track = job != null
        ? ProcessTrack.job(_SeenJobObject(stop, () => nativeSeen = true))
        : ProcessTrack.process(() {
            if (stop.stopped) return false;
            final snap = system.runningNames();
            final hit = names.any((n) => snap.any((p) => matchesProcessName(p, n)));
            if (hit) nativeSeen = true;
            return hit;
          });
    final gameName = r.rec.game.isEmpty ? (title.isEmpty ? r.address : title) : r.rec.game;
    // shown as the Game column names it (Counter-Strike 1.6, not Half-Life (Steam))
    final cell = model.gameCellOf(r);
    final shown = '${cell.isEmpty ? gameName : cell} on ${r.address}';
    _activePlayingLaunchId = launchId;
    model.setPlaying(shown);
    playingKey = r.key;
    onPlayingChanged?.call(gameName, r.address, Q3Text.plain(r.rec.name));
    void ended({bool confirmedExit = true}) {
      _tracks.remove(stop);
      if (!stop.stopped && confirmedExit && launchId != null) {
        final lease = _quietUntil[r.key];
        if (lease != null && lease.launchId == launchId) {
          _quietUntil.remove(r.key);
        }
      }
      final ownsPlaying = launchId == null || _activePlayingLaunchId == launchId;
      if (ownsPlaying && playingKey == r.key) {
        playingKey = '';
        if (_activePlayingLaunchId == launchId) {
          _activePlayingLaunchId = null;
        }
        if (!stop.stopped) {
          onPlayingChanged?.call('', '', '');
        }
      }
      // 07 J12b: only the game that holds the status clears it
      if (ownsPlaying && !stop.stopped && model.playing == shown) {
        model.setPlaying('');
      }
      if (!stop.stopped) {
        onQuietChanged?.call();
        model.notifyTrackingPolicyChanged();
      }
    }

    if (bySteam) {
      unawaited(
        _watchSteamByName(names, running, stop).then(
          (seen) => ended(confirmedExit: seen),
          onError: (Object _) => ended(confirmedExit: false),
        ),
      );
      return;
    }
    unawaited(followGame(clock, track, names, watched, () => ended(confirmedExit: nativeSeen), wait: (ms) => _wait(ms, stop)));
  }

  /// Watches a Steam-launched game by process name with a 90 s appearance timeout so cancelled Steam dialogs do not pin playing.
  /// Returns true when the game process was observed running and subsequently exited.
  Future<bool> _watchSteamByName(
    List<String> names,
    bool Function(String name) running,
    _StopJob stop,
  ) async {
    var seen = false;
    final start = clock.nowMs();
    bool checkRunning(String n) {
      if (running(n)) {
        seen = true;
        return true;
      }
      return false;
    }

    await watchByName(
      clock,
      names,
      checkRunning,
      cancelled: () => stop.stopped || (!seen && clock.nowMs() - start >= steamAppearTimeoutMs),
      wait: (ms) => _wait(ms, stop),
    );
    return seen;
  }

  /// 07 J12a: a game started by Launch is followed like a joined one: the window shows [title] while it runs. [exe] its
  /// program; [bySteam]: Steam starts it, so it is watched by its program names (seen and gone, or not seen within 90 s).
  void followLaunch(String title, String exe, {required bool bySteam}) {
    if (_disposed) {
      return;
    }
    stopRetry();
    final names = watchNames(<String>[if (exe.isNotEmpty) exe]);
    if (title.isEmpty || (bySteam && names.isEmpty)) {
      return;
    }
    bool running(String n) => system.runningNames().any((p) => matchesProcessName(p, n));
    final pid = !bySteam && launcher is PidLauncher ? (launcher as PidLauncher).lastPid : null;
    final stop = _StopJob(pid == null ? null : system.jobFor(pid));
    _tracks.add(stop);
    // a joined server's game is no longer the one that runs: its server is asked again
    _activePlayingLaunchId = null;
    playingKey = '';
    model.setPlaying(title);
    model.notifyTrackingPolicyChanged();
    void ended() {
      _tracks.remove(stop);
      // only when the status is still this game's (a game started later keeps its own)
      if (!stop.stopped && model.playing == title) {
        model.setPlaying('');
      }
      if (!stop.stopped) {
        model.notifyTrackingPolicyChanged();
      }
    }

    if (bySteam) {
      unawaited(_watchSteamByName(names, running, stop).then((_) => ended(), onError: (Object _) => ended()));
      return;
    }
    final track = stop.job != null ? ProcessTrack.job(stop) : ProcessTrack.process(() => !stop.stopped && names.any(running));
    unawaited(followGame(clock, track, names, (n) => !stop.stopped && running(n), ended, wait: (ms) => _wait(ms, stop)));
  }

  /// The wait between two looks at a followed game: called off when the window goes, so no timer is left behind it.
  Future<void> _wait(int ms, _StopJob stop) {
    final c = clock;
    if (stop.stopped) {
      return Completer<void>().future;
    }
    if (c is CancellableClock) {
      final (f, cancel) = (c as CancellableClock).delayCancellable(ms);
      stop.cancelWait = cancel;
      return f;
    }
    return c.delay(ms);
  }

  /// J13: no install of the game: "Game required" with Add Game to Library and the free client or the game's page (J8).
  Future<JoinOutcome> _required(ListRow r, {bool pickDirectly = false, required int joinGen}) async {
    if (_disposed || joinGen != _joinGen) {
      return const JoinOutcome('cancel');
    }
    final d = model.catalog.byName(r.rec.game);
    final game = d?.name ?? (r.rec.game.isEmpty ? 'This game' : r.rec.game);
    if (pickDirectly && d != null) {
      return _pickAndJoin(r, d, game, joinGen: joinGen);
    }
    // J13b: a Doom server needs the client of its carrier
    final carriers = _carriers(r);
    final carrier = carriers.length == 1 ? (carriers.single == 'odamex' ? 'Odamex' : 'Zandronum') : 'Odamex or Zandronum';
    // the carrier's own client is preselected (Zandronum for a Zandronum server); none shipped: its download page
    final client = carriers.length == 1 ? carrier : 'Odamex';
    final hasClient = library == null || (d != null && library!.clientsOf(d.key).any((m) => m.name.toLowerCase() == client.toLowerCase()));
    final isOdamex = client.toLowerCase() == 'odamex';
    final need = carriers.isEmpty
        ? gameRequired(game, d, clients: library?.clients ?? const [], hasSteam: _hasSteamClient())
        : GameRequired(
            lines: ['This server runs on $carrier.', 'Install $carrier to join it.'],
            addGame: GameRequired.addExecutableLabel,
            second: hasClient ? GameRequired.installClientLabel : (isOdamex ? 'Get Odamex' : 'Get Zandronum'),
            secondUrl: hasClient ? null : (isOdamex ? 'https://odamex.net/' : 'https://zandronum.com/download'),
          );
    final buttons = [?need.addGame, ?need.second, 'Cancel'];
    final b = await ui.ask(carriers.isEmpty ? 'Game required' : 'Client required', need.lines.join(String.fromCharCode(10)), buttons);
    if (_disposed || joinGen != _joinGen) {
      return const JoinOutcome('cancel');
    }
    if (b == need.addGame && d != null) {
      return _pickAndJoin(r, d, game, joinGen: joinGen);
    }
    if (b == need.second && need.secondUrl != null) {
      final isSteamInstall = need.secondUrl!.startsWith('steam://install/');
      final isSteamStoreClient = need.secondUrl!.startsWith('steam://store/');
      final isSteamClientUrl = isSteamInstall || isSteamStoreClient;
      final isSteamStore = need.secondUrl!.startsWith('https://store.steampowered.com/app/') || isSteamStoreClient;
      final e = await launcher.open(need.secondUrl!);
      if (isSteamClientUrl && e == null) {
        if (d != null && d.steamApp > 0) {
          library?.steamInstalled.invalidate(d.steamApp);
        } else {
          library?.steamInstalled.clear();
        }
      }
      if (DebugLog.enabled && (isSteamInstall || isSteamStore)) {
        final action = isSteamInstall ? 'install' : 'store';
        final appMeta = d != null && d.steamApp > 0 ? ' appId=${d.steamApp}' : '';
        final detailPart = e != null ? ' detail=${DebugLog.safeVal('detail', log.redact(e), maxLen: 64)}' : '';
        DebugLog.log(
          'join',
          'result ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} action=$action$appMeta$detailPart',
        );
      }
      if (_disposed || joinGen != _joinGen) {
        return const JoinOutcome('cancel');
      }
      model.note = e ?? (isSteamClientUrl ? 'Opened in Steam.' : 'Opened ${need.secondUrl}');
      model.touched();
      return isSteamClientUrl
          ? JoinOutcome(e == null ? 'steam' : 'failed', e ?? (isSteamInstall ? 'install' : 'steam_store'))
          : JoinOutcome(e == null ? 'url' : 'failed', e ?? need.secondUrl!);
    }
    if (b == need.second && d != null) {
      // J13a: the install window of the free client; once the game is installed this join goes on
      final install = installClient;
      if (install == null) {
        model.note = 'Install the client of $game in the Games window.';
        model.touched();
      } else {
        await install(d, client: carriers.isEmpty ? '' : client);
        if (_disposed || joinGen != _joinGen || playingKey.isNotEmpty || model.playing.isNotEmpty) {
          return const JoinOutcome('cancel');
        }
        _readEntries();
        if (carriers.isEmpty ? (library?.installed.contains(d.name) ?? false) : _carrierEntries(r, carriers).any((e) => e.gameKey == d.key)) {
          return connect(r);
        }
      }
    }
    const out = JoinOutcome('cancel');
    return out;
  }

  Future<JoinOutcome> _pickAndJoin(ListRow r, GameDef d, String game, {required int joinGen}) async {
    final path = await system.pickExe('Choose the program of $game');
    if (path == null || _disposed || joinGen != _joinGen) {
      return const JoinOutcome('cancel');
    }
    if (!exeOk(path, windows: windows ?? Platform.isWindows)) {
      model.note = 'Not a program file.';
      model.touched();
      return const JoinOutcome('cancel');
    }
    // J14a: in the library at once, then this join starts it
    return connect(r, pick: _addExe(d, path).id);
  }

  /// A checked program file of game [d] (J14a): added to the library as the Games window adds it (08 G16 to G18);
  /// without a library an entry of this session with the game's default parameters.
  JoinEntry _addExe(GameDef d, String path) {
    final added = library?.addExe(d, path) ??
        JoinEntry(id: 'exe:$path', title: d.name, exe: path, gameKey: d.key, launchOptions: flow.templates.defaultOptions(d));
    if (added.id.startsWith('exe:')) {
      entries = [...entries.where((x) => x.id != added.id), added];
    }
    _readEntries();
    return entries.where((e) => e.id == added.id).firstOrNull ?? added;
  }

  /// The row menu: a saved password of this server.
  bool hasPassword(ListRow r) => passwords.has(r.rec.host, r.rec.port);

  /// "Forget saved password" (J17).
  void forgetPassword(ListRow r) {
    passwords.forget(r.rec.host, r.rec.port);
    model.note = 'Saved password removed';
    model.touched();
  }

  /// Fitting executable entries of the row's game (07 J14: for Half-Life / Counter-Strike servers, offer all HL/CS client versions,
  /// with reHLDSWON-compatible installs sorted first).
  List<JoinEntry> fitting(ListRow r) {
    final d = model.catalog.byName(r.rec.game);
    if (d == null) return const [];
    if (isHalfLifeFamily(d)) {
      return halfLifeClientChoices(
        entries,
        d,
        folder: r.rec.folder,
        catalog: model.catalog,
        rehldsWon: r.rec.rehldsWon,
        serverProto: r.rec.proto,
        exeVersion: library?.exeVersion,
        includeIncompatible: true,
      );
    }
    return fittingForChoose(
      [for (final e in entries) if (e.gameKey == d.key) e],
      folder: r.rec.folder,
    );
  }

  /// Locally configured clients that can join a reHLDSWON multi-client / crossplay server, paired with clear,
  /// distinguishable labels (never prefixed with "Join with "). Empty for non-reHLDSWON or single-client servers.
  List<(JoinEntry, String)> compatibleClients(ListRow r) {
    final rw = r.rec.rehldsWon;
    if (rw == null || (rw.clients.isEmpty && rw.protocols.isEmpty)) return const [];
    final d = model.catalog.byName(r.rec.game);
    if (!isHalfLifeFamily(d)) return const [];
    _readEntries();
    final cands = halfLifeClientChoices(
      entries,
      d!,
      folder: r.rec.folder,
      catalog: model.catalog,
      rehldsWon: rw,
      serverProto: r.rec.proto,
      exeVersion: library?.exeVersion,
    );
    final compat = <JoinEntry>[
      for (final e in cands)
        if (!e.incompatible &&
            (e.exe.trim().isNotEmpty || e.steamAppId > 0) &&
            entryCompatibleWithRehldsWon(
              model.catalog,
              e,
              rehldsWon: rw,
              serverProto: r.rec.proto,
              serverFolder: r.rec.folder,
              exeVersion: library?.exeVersion,
            ))
          e,
    ];
    if (compat.isEmpty) return const [];

    // Put dedicated matching mod installs (e.g. CS 1.6, CS 1.5, CS Beta 6.1) ahead of generic Half-Life entries.
    compat.sort((a, b) {
      final ag = isGenericHalfLifeEntry(a) ? 1 : 0;
      final bg = isGenericHalfLifeEntry(b) ? 1 : 0;
      return ag.compareTo(bg);
    });

    String baseLabel(JoinEntry e) {
      final title = e.title.trim();
      final tok = wonClientTokenForEntry(model.catalog, e, exeVersion: library?.exeVersion);
      final base = title.isNotEmpty ? title : (tok.isNotEmpty ? wonClientJoinLabel(tok) : e.id);
      final note = e.note.trim();
      if (note.isNotEmpty) {
        final lowBase = base.toLowerCase();
        final lowNote = note.toLowerCase();
        final strippedNote = lowNote.replaceFirst(RegExp(r'^won\s+'), '');
        if (!lowBase.contains(lowNote) && (strippedNote.isEmpty || !lowBase.contains(strippedNote))) {
          return note.contains('(') ? '$base $note' : '$base ($note)';
        }
      }
      return base;
    }

    String folderTag(String distinctExe, JoinEntry e) {
      final mod = modOfLaunch(e.launchOptions).trim();
      final norm = distinctExe.replaceAll('/', r'\');
      final slash = norm.lastIndexOf(r'\');
      final dir = slash > 0 ? norm.substring(0, slash) : norm;
      if (dir.isNotEmpty && mod.isNotEmpty && !dir.toLowerCase().contains(mod.toLowerCase())) {
        return '$dir, $mod';
      }
      if (dir.isNotEmpty) return dir;
      return mod;
    }

    final rawLabels = <String>[for (final e in compat) baseLabel(e)];
    final counts = <String, int>{};
    for (final l in rawLabels) {
      counts[l.toLowerCase()] = (counts[l.toLowerCase()] ?? 0) + 1;
    }
    final exeLabels = distinctExePaths([for (final e in compat) e.exe]);

    return <(JoinEntry, String)>[
      for (var i = 0; i < compat.length; i++)
        (() {
          var label = rawLabels[i];
          if ((counts[label.toLowerCase()] ?? 0) > 1) {
            final tag = folderTag(exeLabels[i], compat[i]);
            if (tag.isNotEmpty) {
              label = '$label [$tag]';
            }
          }
          return (compat[i], label);
        })(),
    ];
  }

  String _findSteamHlExe() {
    final steamRoot = library?.steam.root();
    if (steamRoot == null || steamRoot.isEmpty) return '';
    for (final root in library!.steam.libraries(steamRoot)) {
      final candidate = pjoin(pjoin(pjoin(pjoin(root, 'steamapps'), 'common'), 'Half-Life'), 'hl.exe');
      if (File(candidate).existsSync()) return candidate;
    }
    return '';
  }

  /// Resolves the freshest library entry for a manual client pick (`Join with` / `Connect using other client`),
  /// preserving all user launch options and honoring an explicit Steam join launcher setting.
  JoinEntry _prepareChosenEntry(JoinEntry picked, ListRow r, List<JoinEntry> all) {
    final fresh = all.where((e) => e.id == picked.id).firstOrNull ?? picked;
    final resolved = resolveSteamGoldSrcEntry(fresh, all, findSteamHlExe: library == null ? null : _findSteamHlExe);
    final resolvedExe = resolved.exe.trim();
    final useDirect = resolvedExe.isNotEmpty && !resolved.useSteam;
    final serverKey = model.catalog.byName(r.rec.game)?.key ?? '';
    return resolved.copyWith(
      exe: resolvedExe,
      launchOptions: resolved.launchOptions.trim(),
      useSteam: useDirect ? false : resolved.useSteam,
      direct: useDirect ? true : resolved.direct,
      gameKey: resolved.gameKey.isNotEmpty ? resolved.gameKey : serverKey,
      also: const <String>[],
    );
  }

  /// Directly connects to [r] using a specific locally configured client [entry] (e.g. from the Crossplay `Join with` submenu).
  Future<JoinOutcome> connectWithEntry(ListRow r, JoinEntry entry) async {
    final joinRow = rowOf(r);
    if (flow.isAsking(joinRow.at)) {
      return const JoinOutcome('ignored');
    }
    final joinGen = ++_joinGen;
    _said = '';
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    if (DebugLog.enabled) {
      final full = r.row.full;
      final run = _runningSample(r);
      DebugLog.log(
        'join',
        'connect ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} players=${r.total}/${r.rec.max} full=$full running=[$run] via=entry',
      );
    }
    final all = entries;
    final chosen = _prepareChosenEntry(entry, r, all);
    if (chosen.incompatible) {
      return const JoinOutcome('cancel');
    }
    final gKey = _gameKeyOf(r);
    final isArmaOrDayz = gKey == 'arma3' || gKey == 'dayz';
    bool stale() => joinGen != _joinGen || (_disposed && isArmaOrDayz);
    flow.entries = [for (final e in all) if (e.id != chosen.id) e, chosen];
    try {
      final out = await flow.connect(
        rowOf(r),
        chosen: chosen.id,
        isStale: stale,
      );
      if (_disposed) {
        return isArmaOrDayz ? const JoinOutcome('cancel') : out;
      }
      if (joinGen != _joinGen) {
        return const JoinOutcome('cancel');
      }
      _after(r, out, chosenEntry: entry);
      return out;
    } finally {
      flow.entries = all;
    }
  }

  /// "Connect using other client" (J14): the fitting entries, AVAILABLE GAMES, every other entry; the pick starts.
  Future<JoinOutcome> otherClient(ListRow r) async {
    if (flow.isAsking(rowOf(r).at)) {
      return const JoinOutcome('ignored');
    }
    final joinGen = ++_joinGen;
    _said = '';
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    final fit = fitting(r);
    final pick = await ui.choose(r.rec.game.isEmpty ? 'this game' : r.rec.game, chooseRows(fit, entries));
    if (pick == null || pick.$1.incompatible || _disposed || joinGen != _joinGen) {
      return const JoinOutcome('cancel');
    }
    if (DebugLog.enabled) {
      final full = r.row.full;
      final run = _runningSample(r);
      DebugLog.log(
        'join',
        'connect ${r.rec.host}:${r.rec.port} game=${_gameKeyOf(r)} players=${r.total}/${r.rec.max} full=$full running=[$run] via=other',
      );
    }
    final all = entries;
    // the pick joins as the row's game; every other part of the entry stays (07 J10b)
    final chosen = _prepareChosenEntry(pick.$1, r, all);
    final gKey = _gameKeyOf(r);
    final isArmaOrDayz = gKey == 'arma3' || gKey == 'dayz';
    bool stale() => joinGen != _joinGen || (_disposed && isArmaOrDayz);
    flow.entries = [for (final e in all) if (e.id != chosen.id) e, chosen];
    try {
      // A pick from there is never remembered (J14); one that does not speak the server's version asks (J13f).
      final out = await flow.connect(
        rowOf(r),
        chosen: chosen.id,
        isStale: stale,
      );
      if (_disposed) {
        return isArmaOrDayz ? const JoinOutcome('cancel') : out;
      }
      if (joinGen != _joinGen) {
        return const JoinOutcome('cancel');
      }
      _after(r, out, chosenEntry: pick.$1);
      return out;
    } finally {
      flow.entries = all;
    }
  }

  /// "Choose executable..." of Choose a version: a checked program file becomes a library entry of [game] (J14a);
  /// of a game the catalog does not know an entry of this session.
  Future<JoinEntry?> chooseExe(String game) async {
    final path = await system.pickExe('Choose the program of $game');
    if (path == null) {
      return null;
    }
    if (!exeOk(path, windows: windows ?? Platform.isWindows)) {
      model.note = 'Not a program file: ${path.length > 80 ? '${path.substring(0, 80)}..' : path}';
      model.touched();
      return null;
    }
    final d = model.catalog.byName(game);
    if (d != null) {
      return _addExe(d, path);
    }
    final stem = path.replaceAll('\\', '/').split('/').last.replaceAll(RegExp(r'\.exe$', caseSensitive: false), '');
    final e = JoinEntry(id: 'exe:$path', title: stem, exe: path);
    entries = [...entries.where((x) => x.id != e.id), e];
    flow.entries = entries;
    return e;
  }

  /// Removes [entry] from the library (and session entries) without deleting game files.
  bool removeEntry(JoinEntry entry) {
    final removedFromLib = library?.removeEntry(entry.id) ?? false;
    final hadSession = entries.any((x) => x.id == entry.id);
    if (hadSession) {
      entries = [for (final x in entries) if (x.id != entry.id) x];
    }
    _readEntries();
    return removedFromLib || hadSession;
  }

  void stopRetry({bool logCancel = true}) {
    final prev = retrying;
    final had = prev != null;
    if (had && logCancel && DebugLog.enabled) {
      DebugLog.log('join', 'auto-retry cancel ${prev.rec.host}:${prev.rec.port} game=${_gameKeyOf(prev)}');
    }
    _retryGen++;
    _retry?.cancel();
    _retry = null;
    retrying = null;
    if (had) {
      model.rowsTouched();
      onRetryChanged?.call();
      model.notifyTrackingPolicyChanged();
    }
  }

  static String noteOf(JoinOutcome o, ListRow r) => switch (o.kind) {
    'started' => 'Started ${o.detail} on ${r.address}',
    'steam' || 'url' => (o.detail == 'install' || o.detail == 'steam_store' || o.detail.startsWith('steam://install'))
        ? 'Opened in Steam.'
        : (o.detail == cod4xDownloadUrl
            ? 'Opened $cod4xDownloadUrl'
            : (o.detail == cod2xReleasePageUrl
                ? 'Opened $cod2xReleasePageUrl'
                : 'Opened ${o.detail == 'store' || o.detail.startsWith('steam://store') ? 'the Steam store' : (r.rec.game.isEmpty ? 'the game' : r.rec.game)} for ${r.address}')),
    'launcher' => 'Launcher opened, ${r.address} is in the clipboard',
    'autoRetry' => 'Server is full - joining when a slot is free',
    'missing' => '${r.rec.game.isEmpty ? 'This game' : r.rec.game} is not in your games yet.',
    'failed' => o.detail,
    'refused' => 'This address cannot be joined.',
    // 07 J16a: never nothing without a word
    'nothing' => 'This server did not answer.',
    _ => '',
  };

  final List<_StopJob> _tracks = <_StopJob>[];
  bool _disposed = false;
  void Function()? _unregisterShutdown;
  SteamModResolver? _modResolver;
  bool? Function(Arma3Mod m)? _prevArma3Have;
  bool? Function(Arma3Mod m)? _prevDayzHave;
  bool? Function(Arma3Mod m)? _ownArma3Have;
  bool? Function(Arma3Mod m)? _ownDayzHave;

  void _onAppShutdown() {
    if (_disposed) {
      return;
    }
    stopRetry();
    for (final t in _tracks) {
      t.stopped = true;
      t.cancelWait?.call();
      t.close();
    }
    _tracks.clear();
  }

  /// The window closes: following stops (the games run on, the job never kills them).
  void dispose() {
    _disposed = true;
    _unregisterShutdown?.call();
    _unregisterShutdown = null;
    if (identical(arma3Have, _ownArma3Have)) {
      arma3Have = _prevArma3Have;
    }
    if (identical(dayzHave, _ownDayzHave)) {
      dayzHave = _prevDayzHave;
    }
    logRedactors.remove(log.redact);
    stopRetry();
    for (final t in _tracks) {
      t.stopped = true;
      t.cancelWait?.call();
      t.close();
    }
    _tracks.clear();
  }
}

/// The flow's questions; a full server with Auto-retry ticked waits without asking (S12 vector).
class _Ui implements JoinUi {
  _Ui(this.c);
  final JoinController c;

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    if (title == fullTitle && c.autoRetry && buttons.contains('Auto-retry')) {
      return 'Auto-retry';
    }
    return c.ui.ask(title, text, buttons);
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) => c.ui.password(row, saveTicked: saveTicked);

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) => c.ui.choose(game, rows);

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) => c.ui.note(title, lines, button: button);

  @override
  void clipboard(String text) => c.ui.clipboard(text);

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) => c.ui.askRemember(title, text, buttons);
}

/// A job whose following can be stopped; closing never ends the game.
class _StopJob implements JobObject {
  _StopJob(this.job);
  final JobObject? job;
  bool stopped = false;
  bool _closed = false;

  /// Calls the running wait of its watch off.
  void Function()? cancelWait;
  @override
  int activeProcesses() => stopped ? 0 : (job?.activeProcesses() ?? 0);
  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    job?.close();
  }
}

/// Wrapper around a [JobObject] that records when at least one child process was observed live.
class _SeenJobObject implements JobObject {
  _SeenJobObject(this._inner, this._onSeen);
  final JobObject _inner;
  final void Function() _onSeen;

  @override
  int activeProcesses() {
    final n = _inner.activeProcesses();
    if (n > 0) _onSeen();
    return n;
  }

  @override
  void close() => _inner.close();
}
