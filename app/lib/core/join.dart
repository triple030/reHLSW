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
}

class WinJoinSystem implements JoinSystem {
  @override
  Future<String?> pickExe(String title) => DesktopPlatform.current.pickExe(title);
  @override
  JobObject? jobFor(int pid) => DesktopPlatform.current.jobFor(pid);
  @override
  Set<String> runningNames() => DesktopPlatform.current.runningNames();
}

/// A launcher that knows the process id of its last start (process tracking, J12).
abstract class PidLauncher implements ProcessLauncher {
  int? get lastPid;
}

/// A chosen program file (Choose executable...): it exists, an .exe on Windows, at most 1024 characters.
bool exeOk(String? path, {bool windows = true}) =>
    path != null &&
    path.isNotEmpty &&
    path.length <= 1024 &&
    !path.contains('\u0000') &&
    (!windows || path.toLowerCase().endsWith('.exe')) &&
    File(path).existsSync();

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
      await _startProcess(
        posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']),
        [url],
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
      return null;
    } on ProcessException catch (e) {
      return e.message;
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
    this.retryEvery = const Duration(seconds: detailsTickSeconds),
    this.windows,
  }) : passwords = SavedPasswords(store),
       system = system ?? WinJoinSystem(),
       clock = clock ?? SystemClock() {
    logRedactors.add(log.redact); // errors.log hides the passwords of this join log too
    _unregisterShutdown = ShutdownHooks.register(_onAppShutdown);
  }

  final JoinSystem system;

  /// The library (08): entries, Steam apps, versions, Add Game to Library; null in tests that give [entries].
  final AppLibrary? library;

  final ServersModel model;
  final JoinUi ui;

  /// Opens the install window of the free client of a game and ends when it closes (J13a); null: there is none.
  Future<void> Function(GameDef game, {String client})? installClient;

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
    exeVersion: library?.exeVersion,
    findSteamHlExe: library == null ? null : _findSteamHlExe,
    findSteamExe: library == null ? null : () => library!.steam.steamExecutable(),
    vrisingPersistenceVersion: library == null ? null : _vrisingPersistenceVersion,
    dirExists: dirExists ??
        (library == null
            ? null
            : (unwrapLibFs(library!.fs) is IoLibFs ? (String p) => Directory(p).existsSync() : library!.fs.dirExists)),
    quick: (r) async {
      // 02 rule 81: an answer of the last 3 s is this moment's; else one probe (joined with a running one, gated)
      // in running time (05 L32a): after a clock set back an old answer must not count as fresh
      final fresh = _fresh;
      final asked = fresh?.askedMono;
      if (fresh != null && fresh.key == rowKey(r.host, r.port) && asked != null && fresh.online && (model.mono() - asked).inMilliseconds < freshMs) {
        return QuickAnswer(fresh.total, fresh.rec.max, fresh.rec.password);
      }
      final f = await model.net.probe(model.catalog.byName(r.game), r.host, r.port, r.qport);
      return f == null ? null : QuickAnswer(f.players, f.max, f.password);
    },
    resolve: (h, ms) async => model.queryResolve?.call(h, ms),
    // 07 J7b: the server's mods, 4 s; -mod= with the installed ones, a question when some are missing
    armaMods: library == null ? null : _armaMods,
    windows: windows ?? Platform.isWindows,
  )..notice = (text) => _said = text;

  /// 07 J7b: the server's mods, 4 s; -mod= with the installed ones (incl. Creator DLCs), a question when some are missing.
  Future<String?> _armaMods(JoinRow r) async {
    final d = model.catalog.byKey('arma3');
    Arma3Info? info;
    if (d != null) {
      try {
        info = (await model.net.live(d, r.host, r.port, r.qport).timeout(const Duration(seconds: 4))).arma3;
      } on Object {
        info = null;
      }
    }
    final arma3Dir = _findArma3Dir();
    String? dlcFolder(int app) {
      final name = arma3CreatorDlcFolders[app];
      if (name == null) return null;
      if (arma3Dir.isNotEmpty && library!.fs.dirExists(pjoin(arma3Dir, name))) return name;
      return library!.steamInstalled(app) ? name : null;
    }

    return arma3JoinArg(
      info?.mods,
      folder: (id) => library!.steam.workshopItem(107410, id),
      owned: (app) => library!.steamInstalled(app) || dlcFolder(app) != null,
      dlcFolder: dlcFolder,
      cut: info?.cut ?? false,
      onNotice: (msg) {
        log.log('Arma 3: $msg');
        flow.notice?.call(msg);
      },
      ask: _Ui(this).ask,
    );
  }

  String _findArma3Dir() {
    for (final e in entries) {
      if (e.gameKey == 'arma3' && e.exe.trim().isNotEmpty) {
        return pdir(e.exe);
      }
    }
    final steamRoot = library?.steam.root();
    if (steamRoot == null || steamRoot.isEmpty) return '';
    for (final app in library!.steam.installed()) {
      if (app.id == 107410) return app.dir;
    }
    return '';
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

  /// A started join keeps the background queries off its server this long (07 J16): the game connects alone.
  static const int quietAfterJoinSeconds = 60;
  // in running time (05 L32a)
  final Map<String, Duration> _quietUntil = {};

  /// No background query (details band) to this row now: Auto-retry asks it, its game runs, or it was just joined.
  bool quiet(ListRow r) {
    if (identical(retrying, r) || (playingKey.isNotEmpty && r.key == playingKey)) {
      return true;
    }
    final t = _quietUntil[r.key];
    return t != null && model.mono() < t;
  }

  Timer? _retry;
  ListRow? retrying;

  /// Counts the starts and stops of Auto-retry: an answer asked for under an older number is not used.
  int _retryGen = 0;

  /// Auto-retry details for the details band (S12): the band shows them instead of asking itself.
  void Function(ListRow row, LiveResult live)? onRetryDetail;
  final AutoRetry _auto = AutoRetry();

  static JoinRow rowOf(ListRow r) => JoinRow(
    host: r.rec.host,
    port: r.rec.port,
    qport: r.rec.queryPort,
    game: r.rec.game,
    title: plainText(r.rec.name),
    online: r.online,
    locked: r.rec.password,
    players: r.total,
    max: r.rec.max,
    invite: r.rec.invite,
    folder: r.rec.folder,
    proto: r.rec.proto,
    version: r.rec.version,
    rehldsWon: r.rec.rehldsWon,
  );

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

  /// Connect, double click, Enter (J16). The outcome as a short note for the status line.
  /// [pick]: the entry of a program file chosen for this join (J14a).
  Future<JoinOutcome> connect(ListRow r, {bool force = false, String pick = ''}) async {
    // 07 J16b: a Connect on another server ends the wait for a slot: the user moved on
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    final carriers = _carriers(r);
    if (carriers.isNotEmpty) {
      flow.entries = _carrierEntries(r, carriers);
    }
    _fresh = r;
    final JoinOutcome out;
    try {
      out = await flow.connect(rowOf(r), force: force, asked: force, pick: pick);
    } finally {
      _fresh = null;
    }
    if (_disposed) {
      return out;
    }
    if (out.kind == 'missing' && pick.isEmpty) {
      return _required(r, pickDirectly: out.detail == 'pickExe');
    }
    _after(r, out);
    return out;
  }

  /// Where a failed join is written (errors.log, 07 J4a); set by the program.
  static void Function(String line)? failureSink;

  /// The outcomes that hand the server to a game or a launcher.
  static const Set<String> _handedOver = <String>{'started', 'steam', 'url', 'launcher'};

  void _after(ListRow r, JoinOutcome out, {JoinEntry? chosenEntry}) {
    if (_disposed) {
      return;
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
    if (out.kind == 'started') {
      _follow(r, out.detail);
    } else if (out.kind == 'steam' && out.exe.isNotEmpty) {
      _follow(r, '', steamExe: out.exe);
    }
    // 07 J16c: the Steam store page is no start
    if (_handedOver.contains(out.kind) && !(out.kind == 'steam' && out.detail == 'store')) {
      _quietUntil[r.key] = model.mono() + const Duration(seconds: quietAfterJoinSeconds);
      if (_quietUntil.length > 50) {
        _quietUntil.removeWhere((_, t) => t < model.mono());
      }
      model.saveHistory();
      model.used(r.rec.game);
      model.settingsChanged();
      onGameLaunched?.call();
    }
    // 07 J10d: what the flow had to say about a start it made (the launch options did not fit the Steam link)
    final said = _said;
    _said = '';
    model.note = said.isNotEmpty && const {'started', 'steam'}.contains(out.kind) ? said : noteOf(out, r);
    model.touched();
  }

  /// S12: the full server is asked every 3 s with the full details; the first answer online and not full joins.
  void _watch(ListRow r, {JoinEntry? chosenEntry}) {
    if (_disposed) {
      return;
    }
    stopRetry();
    final gen = ++_retryGen;
    bool stale() => _disposed || gen != _retryGen;
    retrying = r;
    model.rowsTouched();
    _auto
      ..on = true
      ..toast = '';
    final d = model.catalog.byName(r.rec.game);
    var asking = false;
    var ticks = 0;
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
      if (_auto.tick(f == null ? null : playersText(f))) {
        stopRetry();
        final joining = _retryGen;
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
            out = await flow.connect(rowOf(r), force: true, asked: true, chosen: chosen.id);
          } finally {
            flow.entries = all;
          }
        } else {
          final carriers = _carriers(r);
          if (carriers.isNotEmpty) {
            flow.entries = _carrierEntries(r, carriers);
          }
          out = await flow.connect(rowOf(r), force: true, asked: true);
        }
        // a newer Auto-retry goes on over a join that came to nothing; a game that started is always followed
        if (_disposed || (joining != _retryGen && !_handedOver.contains(out.kind))) {
          return;
        }
        _after(r, out, chosenEntry: chosenEntry);
      }
    });
    model.note = 'Server is full - joining when a slot is free';
  }

  /// J12: the started game is followed (job object, else by its program names); the window shows it while it runs.
  void _follow(ListRow r, String title, {String steamExe = ''}) {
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
      if (bySteam) steamExe else for (final e in entries) if (e.title == title) e.exe,
      if (r.rec.game.toLowerCase() == "garry's mod") ...const <String>['gmod.exe', 'hl2.exe'],
    ]);
    bool running(String n) => system.runningNames().contains(n.toLowerCase());
    final stop = _StopJob(job);
    _tracks.add(stop);
    bool watched(String n) => !stop.stopped && running(n);
    final track = job != null ? ProcessTrack.job(stop) : ProcessTrack.process(() => !stop.stopped && names.any(running));
    final gameName = r.rec.game.isEmpty ? (title.isEmpty ? r.address : title) : r.rec.game;
    // shown as the Game column names it (Counter-Strike 1.6, not Half-Life (Steam))
    final cell = model.gameCellOf(r);
    final shown = '${cell.isEmpty ? gameName : cell} on ${r.address}';
    model.setPlaying(shown);
    playingKey = r.key;
    onPlayingChanged?.call(gameName, r.address, Q3Text.plain(r.rec.name));
    void ended() {
      _tracks.remove(stop);
      if (playingKey == r.key) {
        playingKey = '';
        if (!stop.stopped) {
          onPlayingChanged?.call('', '', '');
        }
      }
      // 07 J12b: only the game that holds the status clears it
      if (!stop.stopped && model.playing == shown) {
        model.setPlaying('');
      }
    }

    if (bySteam) {
      unawaited(watchByName(clock, names, running, cancelled: () => stop.stopped, wait: (ms) => _wait(ms, stop)).then((_) => ended(), onError: (Object _) => ended()));
      return;
    }
    unawaited(followGame(clock, track, names, watched, ended, wait: (ms) => _wait(ms, stop)));
  }

  /// 07 J12a: a game started by Launch is followed like a joined one: the window shows [title] while it runs. [exe] its
  /// program; [bySteam]: Steam starts it, so it is watched by its program names (seen and gone, or not seen in 3 minutes).
  void followLaunch(String title, String exe, {required bool bySteam}) {
    if (_disposed) {
      return;
    }
    stopRetry();
    final names = watchNames(<String>[if (exe.isNotEmpty) exe]);
    if (title.isEmpty || (bySteam && names.isEmpty)) {
      return;
    }
    bool running(String n) => system.runningNames().contains(n.toLowerCase());
    final pid = !bySteam && launcher is PidLauncher ? (launcher as PidLauncher).lastPid : null;
    final stop = _StopJob(pid == null ? null : system.jobFor(pid));
    _tracks.add(stop);
    // a joined server's game is no longer the one that runs: its server is asked again
    playingKey = '';
    model.setPlaying(title);
    void ended() {
      _tracks.remove(stop);
      // only when the status is still this game's (a game started later keeps its own)
      if (!stop.stopped && model.playing == title) {
        model.setPlaying('');
      }
    }

    if (bySteam) {
      unawaited(watchByName(clock, names, running, cancelled: () => stop.stopped, wait: (ms) => _wait(ms, stop)).then((_) => ended(), onError: (Object _) => ended()));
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
  Future<JoinOutcome> _required(ListRow r, {bool pickDirectly = false}) async {
    final d = model.catalog.byName(r.rec.game);
    final game = d?.name ?? (r.rec.game.isEmpty ? 'This game' : r.rec.game);
    if (pickDirectly && d != null) {
      return _pickAndJoin(r, d, game);
    }
    // J13b: a Doom server needs the client of its carrier
    final carriers = _carriers(r);
    final carrier = carriers.length == 1 ? (carriers.single == 'odamex' ? 'Odamex' : 'Zandronum') : 'Odamex or Zandronum';
    // the carrier's own client is preselected (Zandronum for a Zandronum server); none shipped: its download page
    final client = carriers.length == 1 ? carrier : 'Odamex';
    final hasClient = library == null || (d != null && library!.clientsOf(d.key).any((m) => m.name.toLowerCase() == client.toLowerCase()));
    final isOdamex = client.toLowerCase() == 'odamex';
    final need = carriers.isEmpty
        ? gameRequired(game, d, clients: library?.clients ?? const [])
        : GameRequired(
            lines: ['This server runs on $carrier.', 'Install $carrier to join it.'],
            addGame: GameRequired.addExecutableLabel,
            second: hasClient ? GameRequired.installClientLabel : (isOdamex ? 'Get Odamex' : 'Get Zandronum'),
            secondUrl: hasClient ? null : (isOdamex ? 'https://odamex.net/' : 'https://zandronum.com/download'),
          );
    final buttons = [?need.addGame, ?need.second, 'Cancel'];
    final b = await ui.ask(carriers.isEmpty ? 'Game required' : 'Client required', need.lines.join(String.fromCharCode(10)), buttons);
    if (b == need.addGame && d != null) {
      return _pickAndJoin(r, d, game);
    }
    if (b == need.second && need.secondUrl != null) {
      final e = await launcher.open(need.secondUrl!);
      model.note = e ?? 'Opened ${need.secondUrl}';
      model.touched();
      return JoinOutcome(e == null ? 'url' : 'failed', e ?? need.secondUrl!);
    }
    if (b == need.second && d != null) {
      // J13a: the install window of the free client; once the game is installed this join goes on
      final install = installClient;
      if (install == null) {
        model.note = 'Install the client of $game in the Games window.';
        model.touched();
      } else {
        await install(d, client: carriers.isEmpty ? '' : client);
        _readEntries();
        if (carriers.isEmpty ? (library?.installed.contains(d.name) ?? false) : _carrierEntries(r, carriers).any((e) => e.gameKey == d.key)) {
          return connect(r);
        }
      }
    }
    const out = JoinOutcome('cancel');
    return out;
  }

  Future<JoinOutcome> _pickAndJoin(ListRow r, GameDef d, String game) async {
    final path = await system.pickExe('Choose the program of $game');
    if (path == null) {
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
          return '$base ($note)';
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
  /// preserving all user launch options and ensuring Steam GoldSrc mods (incl. CS 1.6) run via `hl.exe` directly
  /// rather than Steam's `steam://connect` join dialog.
  JoinEntry _prepareChosenEntry(JoinEntry picked, ListRow r, List<JoinEntry> all) {
    final fresh = all.where((e) => e.id == picked.id).firstOrNull ?? picked;
    final resolved = resolveSteamGoldSrcEntry(fresh, all, findSteamHlExe: library == null ? null : _findSteamHlExe);
    final isSteamGoldMod = steamGoldSrcDirectKeys.contains(resolved.gameKey) || goldSrcEngineApps.contains(resolved.steamAppId);
    final resolvedExe = resolved.exe.trim();
    final forceDirect = resolvedExe.isNotEmpty && (isSteamGoldMod || isSteamGoldSrcExe(resolvedExe) || !resolved.useSteam);
    final serverKey = model.catalog.byName(r.rec.game)?.key ?? '';
    return resolved.copyWith(
      exe: resolvedExe,
      launchOptions: resolved.launchOptions.trim(),
      useSteam: forceDirect ? false : resolved.useSteam,
      direct: forceDirect ? true : resolved.direct,
      gameKey: resolved.gameKey.isNotEmpty ? resolved.gameKey : serverKey,
      also: const <String>[],
    );
  }

  /// Directly connects to [r] using a specific locally configured client [entry] (e.g. from the Crossplay `Join with` submenu).
  Future<JoinOutcome> connectWithEntry(ListRow r, JoinEntry entry) async {
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    final all = entries;
    final chosen = _prepareChosenEntry(entry, r, all);
    if (chosen.incompatible) {
      return const JoinOutcome('cancel');
    }
    flow.entries = [for (final e in all) if (e.id != chosen.id) e, chosen];
    try {
      final out = await flow.connect(rowOf(r), chosen: chosen.id);
      _after(r, out, chosenEntry: entry);
      return out;
    } finally {
      flow.entries = all;
    }
  }

  /// "Connect using other client" (J14): the fitting entries, AVAILABLE GAMES, every other entry; the pick starts.
  Future<JoinOutcome> otherClient(ListRow r) async {
    if (retrying != null && retrying!.key != r.key) {
      stopRetry();
    }
    _readEntries();
    final fit = fitting(r);
    final pick = await ui.choose(r.rec.game.isEmpty ? 'this game' : r.rec.game, chooseRows(fit, entries));
    if (pick == null || pick.$1.incompatible) {
      return const JoinOutcome('cancel');
    }
    final all = entries;
    // the pick joins as the row's game; every other part of the entry stays (07 J10b)
    final chosen = _prepareChosenEntry(pick.$1, r, all);
    flow.entries = [for (final e in all) if (e.id != chosen.id) e, chosen];
    try {
      // A pick from there is never remembered (J14); one that does not speak the server's version asks (J13f).
      final out = await flow.connect(rowOf(r), chosen: chosen.id);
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

  void stopRetry() {
    final had = retrying != null;
    _retryGen++;
    _retry?.cancel();
    _retry = null;
    retrying = null;
    if (had) {
      model.rowsTouched();
    }
  }

  static String noteOf(JoinOutcome o, ListRow r) => switch (o.kind) {
    'started' => 'Started ${o.detail} on ${r.address}',
    'steam' || 'url' => 'Opened ${o.detail == 'store' || o.detail.startsWith('steam://store') ? 'the Steam store' : (r.rec.game.isEmpty ? 'the game' : r.rec.game)} for ${r.address}',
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
