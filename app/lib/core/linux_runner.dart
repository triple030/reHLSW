import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'check_run.dart';

/// Env var set by `app/linux/runner/main.cc` when it forces `LIBGL_ALWAYS_SOFTWARE=1`
/// on Intel Gen4 GPUs so reHLSW's UI avoids Mesa crocus i915 chip resets.
const String rehlswInjectedSwGlEnv = 'REHLSW_INJECTED_SW_GL';

const List<String> _injectedSwGlKeys = <String>[
  'LIBGL_ALWAYS_SOFTWARE',
  rehlswInjectedSwGlEnv,
  'REHLSW_NO_IMPELLER',
];

/// Builds `(environment, includeParentEnvironment)` for starting child processes
/// on Linux.
///
/// When `REHLSW_INJECTED_SW_GL=1` is present in [parentEnv], returns a copy of
/// [parentEnv] with `LIBGL_ALWAYS_SOFTWARE`, `REHLSW_INJECTED_SW_GL`, and
/// `REHLSW_NO_IMPELLER` removed, merged with [overrides], and
/// `includeParentEnvironment: false` so launched games keep hardware OpenGL.
///
/// When `REHLSW_INJECTED_SW_GL` is absent or not `'1'`, preserves parent
/// inheritance (including any user-specified `LIBGL_ALWAYS_SOFTWARE`).
({Map<String, String>? environment, bool includeParentEnvironment}) linuxChildProcessEnv({
  Map<String, String>? overrides,
  Map<String, String>? parentEnv,
  bool? isLinux,
}) {
  final linux = isLinux ?? Platform.isLinux;
  final parent = parentEnv ?? Platform.environment;
  if (linux && parent[rehlswInjectedSwGlEnv] == '1') {
    final clean = Map<String, String>.of(parent);
    for (final key in _injectedSwGlKeys) {
      clean.remove(key);
    }
    if (overrides != null && overrides.isNotEmpty) {
      clean.addAll(overrides);
    }
    return (environment: clean, includeParentEnvironment: false);
  }
  return (
    environment: (overrides == null || overrides.isEmpty) ? null : overrides,
    includeParentEnvironment: true,
  );
}

/// Starts a child process (the shape of [Process.start] a test replaces).
typedef RunnerProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
  bool runInShell,
});

/// Sends [signal] to [pid]; a negative pid is a whole process group.
typedef SignalSender = bool Function(int pid, ProcessSignal signal);

/// Ends [proc] and, with [group], everything of its process group (started through `setsid`, so the group id is
/// [proc]'s pid): TERM at once, KILL when it still runs after [grace]. A wine or proton start spawns children that a
/// kill of the direct child leaves running.
Future<void> stopProcessTree(
  Process proc, {
  required bool group,
  Duration grace = const Duration(milliseconds: 1500),
  SignalSender? send,
}) async {
  final SignalSender sender = send ?? Process.killPid;
  void signal(ProcessSignal s) {
    // pid 0 and 1 would name the caller's own group or everything
    if (group && proc.pid > 1) {
      try {
        sender(-proc.pid, s);
      } on Object {
        // the group is gone
      }
    }
    try {
      proc.kill(s);
    } on Object {
      // the process is gone
    }
  }

  var ended = false;
  unawaited(proc.exitCode.then<void>((_) => ended = true, onError: (Object _) => ended = true));
  signal(ProcessSignal.sigterm);
  await Future.any<void>(<Future<void>>[proc.exitCode.then<void>((_) {}, onError: (Object _) {}), Future<void>.delayed(grace)]);
  if (!ended) {
    signal(ProcessSignal.sigkill);
  }
}

/// A Windows installer's exit code as a problem sentence; null = it succeeded. 3010 and 1641 ask for a restart and
/// count as success; Wine hands on only the low 8 bits of a code (194, 105).
String? installerExitProblem(int code) {
  const ok = <int>{0, 3010, 1641, 3010 & 0xff, 1641 & 0xff};
  if (ok.contains(code)) {
    return null;
  }
  return 'The installer ended with code $code. It was cancelled or failed. Start the install again.';
}

/// Which Linux compatibility runner is used to launch a Windows `.exe`.
enum LinuxRunnerKind { umu, proton, wine }

/// Filesystem abstraction for [LinuxRunner] so Linux discovery and Vulkan checks
/// can be unit-tested deterministically on any host OS without subprocesses.
abstract class LinuxRunnerFs {
  const LinuxRunnerFs();

  /// Whether [path] exists as a regular file (or symlink to one).
  bool fileExists(String path);

  /// Whether [path] exists as an executable file.
  bool isExecutable(String path);

  /// Whether [path] exists as a directory.
  bool dirExists(String path);

  /// Immediate child directory names inside [path], or empty if unreadable.
  List<String> listDirs(String path);

  /// Immediate child file names inside [path], or empty if unreadable.
  List<String> listFiles(String path);

  /// Reads up to [maxBytes] of [path] as a UTF-8/ASCII string, or null if unreadable.
  String? readText(String path, {int maxBytes = 4096});
}

/// Real `dart:io` filesystem implementation for [LinuxRunner].
class IoLinuxRunnerFs extends LinuxRunnerFs {
  const IoLinuxRunnerFs();

  @override
  bool fileExists(String path) {
    try {
      return File(path).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  @override
  bool isExecutable(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) {
        return false;
      }
      if (Platform.isWindows) {
        return true;
      }
      return (f.statSync().mode & 0x49) != 0;
    } on FileSystemException {
      return false;
    }
  }

  @override
  bool dirExists(String path) {
    try {
      return Directory(path).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  @override
  List<String> listDirs(String path) {
    try {
      final d = Directory(path);
      if (!d.existsSync()) {
        return const <String>[];
      }
      final out = <String>[];
      for (final entity in d.listSync(followLinks: true)) {
        if (entity is Directory) {
          final name = _posixBasename(entity.path);
          if (name.isNotEmpty) {
            out.add(name);
          }
        }
      }
      return out;
    } on FileSystemException {
      return const <String>[];
    }
  }

  @override
  List<String> listFiles(String path) {
    try {
      final d = Directory(path);
      if (!d.existsSync()) {
        return const <String>[];
      }
      final out = <String>[];
      for (final entity in d.listSync(followLinks: true)) {
        if (entity is File) {
          final name = _posixBasename(entity.path);
          if (name.isNotEmpty) {
            out.add(name);
          }
        }
      }
      return out;
    } on FileSystemException {
      return const <String>[];
    }
  }

  @override
  String? readText(String path, {int maxBytes = 4096}) {
    try {
      final f = File(path);
      if (!f.existsSync()) {
        return null;
      }
      final len = f.lengthSync();
      if (len > maxBytes) {
        return null;
      }
      return f.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }
}

/// A discovered Steam Proton or GE-Proton installation.
class ProtonInstall {
  const ProtonInstall({
    required this.name,
    required this.scriptPath,
    required this.protonDir,
    required this.steamRoot,
    required this.isGe,
  });

  final String name;
  final String scriptPath;
  final String protonDir;
  final String steamRoot;
  final bool isGe;
}

/// A resolved command and environment for launching a Windows `.exe` on Linux.
class LinuxLaunchPlan {
  const LinuxLaunchPlan({
    required this.kind,
    required this.executable,
    required this.arguments,
    required this.environment,
    required this.prefixDir,
  });

  final LinuxRunnerKind kind;
  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  final String prefixDir;
}

/// Outcome of resolving a Linux compatibility runner.
class LinuxRunnerResolution {
  const LinuxRunnerResolution({this.plan, this.error});

  final LinuxLaunchPlan? plan;
  final String? error;
}

/// Resolves `umu-run`, Steam Proton / GE-Proton, or system `wine` for running
/// Windows `.exe` games on Linux, with per-game prefixes and automatic WineD3D
/// fallback when no hardware Vulkan support is available.
class LinuxRunner {
  LinuxRunner({
    LinuxRunnerFs? fs,
    Map<String, String>? environment,
    this.prefixesDir,
    this.dataDir,
    this.runnersDir,
    this.startProcess,
    this.sendSignal,
    this.killGrace = const Duration(milliseconds: 1500),
  }) : _fs = fs ?? const IoLinuxRunnerFs(),
       _env = environment ?? Platform.environment;

  /// Replaces [Process.start] for the installer run (tests).
  final RunnerProcessStarter? startProcess;

  /// Replaces [Process.killPid] for the installer run (tests).
  final SignalSender? sendSignal;

  /// How long a cancelled installer may take to end before it is killed.
  final Duration killGrace;

  static const String missingRunnerMessage =
      'To run Windows games (.exe) on Linux, install Steam (with Proton) or Wine.';

  /// Intel Gen4 and Gen5 PCI device IDs (vendor `0x8086`) that lack hardware Vulkan support.
  static const Set<String> _nonVulkanIntelDevices = <String>{
    '0x2972',
    '0x2982',
    '0x2992',
    '0x29a2',
    '0x29b2',
    '0x29c2',
    '0x29d2',
    '0x2a02',
    '0x2a12',
    '0x2a42',
    '0x2e02',
    '0x2e12',
    '0x2e22',
    '0x2e32',
    '0x2e42',
    '0x2e92',
    '0x0042',
    '0x0046',
  };

  static const Set<String> _genericBinFolders = <String>{
    'bin',
    'bin32',
    'bin64',
    'win32',
    'win64',
    'x86',
    'x64',
    'system',
    'system32',
    'release',
  };

  static const List<String> _defaultVulkanIcdDirs = <String>[
    '/usr/share/vulkan/icd.d',
    '/etc/vulkan/icd.d',
    '/usr/local/share/vulkan/icd.d',
  ];

  final LinuxRunnerFs _fs;
  final Map<String, String> _env;
  final String? prefixesDir;
  final String? dataDir;
  final String? runnersDir;

  /// Base directory where reHLSW-managed runners (such as GE-Proton) are stored.
  String resolveRunnersDir() {
    final explicit = (runnersDir ?? '').trim();
    if (explicit.isNotEmpty) {
      return _trimTrailingSlash(explicit);
    }
    final data = (dataDir ?? '').trim();
    if (data.isNotEmpty) {
      return '${_trimTrailingSlash(data)}/runners';
    }
    final home = (_env['HOME'] ?? '').trim();
    if (home.isNotEmpty) {
      return '${_trimTrailingSlash(home)}/.config/rehlsw/runners';
    }
    return '.rehlsw-runners';
  }

  /// Base directory where per-game Wine/Proton prefixes are stored.
  String resolvePrefixesDir() {
    final explicit = (prefixesDir ?? '').trim();
    if (explicit.isNotEmpty) {
      return _trimTrailingSlash(explicit);
    }
    final data = (dataDir ?? '').trim();
    if (data.isNotEmpty) {
      return '${_trimTrailingSlash(data)}/prefixes';
    }
    final xdg = (_env['XDG_DATA_HOME'] ?? '').trim();
    if (xdg.isNotEmpty) {
      return '${_trimTrailingSlash(xdg)}/rehlsw/prefixes';
    }
    final home = (_env['HOME'] ?? '').trim();
    if (home.isNotEmpty) {
      return '${_trimTrailingSlash(home)}/.local/share/rehlsw/prefixes';
    }
    return '.rehlsw-prefixes';
  }

  /// Derives a clean, safe, bounded-length directory slug (`[a-z0-9_-]`) from
  /// [workDir] or the folder containing [exePath].
  static String prefixSlug(String exePath, {String workDir = ''}) {
    String candidate = _folderCandidate(workDir);
    if (candidate.isEmpty) {
      candidate = _folderCandidate(_posixDirname(exePath));
    }
    if (candidate.isEmpty) {
      var stem = _posixBasename(exePath);
      if (stem.toLowerCase().endsWith('.exe')) {
        stem = stem.substring(0, stem.length - 4);
      }
      candidate = stem;
    }
    return _sanitizeSlug(candidate);
  }

  /// Searches `PATH` (colon-separated) and [extraPaths] for an executable named [name].
  String? findExecutable(String name, {List<String> extraPaths = const <String>[]}) {
    final pathVar = _env['PATH'] ?? '';
    if (pathVar.isNotEmpty) {
      for (final raw in pathVar.split(':')) {
        final dir = _trimTrailingSlash(raw.trim());
        if (dir.isEmpty) {
          continue;
        }
        final candidate = '$dir/$name';
        if (_fs.isExecutable(candidate)) {
          return candidate;
        }
      }
    }
    for (final raw in extraPaths) {
      final candidate = raw.trim();
      if (candidate.isNotEmpty && _fs.isExecutable(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// Finds `umu-run` in `PATH` or `~/.local/bin/umu-run` (and standard bin dirs).
  String? findUmuRun() {
    final home = _trimTrailingSlash((_env['HOME'] ?? '').trim());
    return findExecutable(
      'umu-run',
      extraPaths: <String>[
        if (home.isNotEmpty) '$home/.local/bin/umu-run',
        '/usr/bin/umu-run',
        '/usr/local/bin/umu-run',
      ],
    );
  }

  /// Finds system `wine` in `PATH` or `/usr/bin/wine`.
  String? findWine() => findExecutable(
    'wine',
    extraPaths: const <String>['/usr/bin/wine', '/usr/local/bin/wine'],
  );

  /// Whether at least one Steam Proton or GE-Proton installation is available.
  bool hasProton() => discoverProtons().isNotEmpty;

  /// Whether system `wine` is installed on PATH or in standard bin directories.
  bool hasWine() => findWine() != null;

  /// Discovers installed Steam Proton and GE-Proton builds, sorted best-first
  /// (newest GE-Proton first, then Experimental/Hotfix, then newest numbered Proton).
  List<ProtonInstall> discoverProtons() {
    final home = _trimTrailingSlash((_env['HOME'] ?? '').trim());
    final managedRoot = resolveRunnersDir();
    final runnerRoots = <String>[
      managedRoot,
      if (runnersDir == null && dataDir == null) ...<String>[
        if ((_env['XDG_DATA_HOME'] ?? '').trim().isNotEmpty)
          '${_trimTrailingSlash(_env['XDG_DATA_HOME']!.trim())}/rehlsw/runners',
        if (home.isNotEmpty) '$home/.local/share/rehlsw/runners',
      ],
    ];
    final steamRoots = <String>[
      if (home.isNotEmpty) '$home/.local/share/Steam',
      if (home.isNotEmpty) '$home/.steam/root',
      if (home.isNotEmpty) '$home/.steam/steam',
      if (home.isNotEmpty) '$home/.steam/debian-installation',
      if (home.isNotEmpty) '$home/.var/app/com.valvesoftware.Steam/.local/share/Steam',
      if (home.isNotEmpty) '$home/snap/steam/common/.local/share/Steam',
    ];

    final found = <ProtonInstall>[];
    final seenScripts = <String>{};
    final seenRoots = <String>{};
    String? primarySteamRoot;

    void addCandidate({
      required String name,
      required String protonDir,
      required String steamRoot,
      required bool isGe,
    }) {
      final scriptPath = '$protonDir/proton';
      if (seenScripts.contains(scriptPath)) {
        return;
      }
      if (!_fs.fileExists(scriptPath)) {
        return;
      }
      seenScripts.add(scriptPath);
      found.add(
        ProtonInstall(
          name: name,
          scriptPath: scriptPath,
          protonDir: protonDir,
          steamRoot: steamRoot,
          isGe: isGe,
        ),
      );
    }

    for (final root in runnerRoots) {
      if (!seenRoots.add(root) || !_fs.dirExists(root)) {
        continue;
      }
      for (final name in _fs.listDirs(root)) {
        if (name.startsWith('.') || name.endsWith('.part')) {
          continue;
        }
        final low = name.toLowerCase();
        if (!low.contains('proton')) {
          continue;
        }
        addCandidate(
          name: name,
          protonDir: '$root/$name',
          steamRoot: root,
          isGe: _looksLikeGeProton(low),
        );
      }
    }

    for (final root in steamRoots) {
      if (!_fs.dirExists(root)) {
        continue;
      }
      primarySteamRoot ??= root;

      final compatDir = '$root/compatibilitytools.d';
      if (_fs.dirExists(compatDir)) {
        for (final name in _fs.listDirs(compatDir)) {
          final low = name.toLowerCase();
          if (!low.contains('proton')) {
            continue;
          }
          addCandidate(
            name: name,
            protonDir: '$compatDir/$name',
            steamRoot: root,
            isGe: _looksLikeGeProton(low),
          );
        }
      }

      final commonDir = '$root/steamapps/common';
      if (_fs.dirExists(commonDir)) {
        for (final name in _fs.listDirs(commonDir)) {
          final low = name.toLowerCase();
          if (!low.startsWith('proton')) {
            continue;
          }
          addCandidate(
            name: name,
            protonDir: '$commonDir/$name',
            steamRoot: root,
            isGe: _looksLikeGeProton(low),
          );
        }
      }
    }

    const systemCompatDir = '/usr/share/steam/compatibilitytools.d';
    if (_fs.dirExists(systemCompatDir)) {
      final fallbackRoot = primarySteamRoot ?? (_fs.dirExists(managedRoot) ? managedRoot : systemCompatDir);
      for (final name in _fs.listDirs(systemCompatDir)) {
        final low = name.toLowerCase();
        if (!low.contains('proton')) {
          continue;
        }
        addCandidate(
          name: name,
          protonDir: '$systemCompatDir/$name',
          steamRoot: fallbackRoot,
          isGe: _looksLikeGeProton(low),
        );
      }
    }

    found.sort(_compareProtons);
    return found;
  }

  /// Lightweight, subprocess-free hardware Vulkan capability check.
  ///
  /// Returns `false` if only software Vulkan ICDs (such as `lvp_icd`) or no ICDs
  /// exist, or if all detected DRM PCI GPUs are known non-Vulkan legacy Intel
  /// Gen4/Gen5 chips (e.g. Intel 965GM `0x8086:0x2a02`).
  bool hasHardwareVulkan() {
    if (!_hasHardwareVulkanIcd()) {
      return false;
    }
    final gpus = _readDrmPciGpus();
    if (gpus.isNotEmpty && gpus.every(_isNonVulkanGpu)) {
      return false;
    }
    return true;
  }

  /// Whether `PROTON_USE_WINED3D=1` should be enabled for Proton / `umu-run`.
  bool needsWineD3d() {
    final override = (_env['REHLSW_WINED3D'] ?? '').trim().toLowerCase();
    if (override == '1' || override == 'true' || override == 'yes') {
      return true;
    }
    if (override == '0' || override == 'false' || override == 'no') {
      return false;
    }
    return !hasHardwareVulkan();
  }

  /// Converts a Linux POSIX path to a Wine `Z:\...` Windows path.
  /// Paths that already have a Windows drive prefix only normalize slashes.
  static String toWinePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (RegExp(r'^[A-Za-z]:').hasMatch(trimmed)) {
      final norm = trimmed.replaceAll('/', r'\');
      var end = norm.length;
      while (end > 3 && norm.codeUnitAt(end - 1) == 0x5C) {
        end--;
      }
      return norm.substring(0, end);
    }
    final norm = _trimTrailingSlash(trimmed.replaceAll(r'\', '/'));
    if (norm.startsWith('/')) {
      return 'Z:${norm.replaceAll('/', r'\')}';
    }
    return norm.replaceAll('/', r'\');
  }

  /// Translates Windows installer target arguments (`/D=<path>` for NSIS,
  /// `/DIR="<path>"` for Inno Setup) into Wine `Z:\` argv entries.
  static List<String> translateInstallerArgs(String rawArgs) {
    final trimmed = rawArgs.trim();
    if (trimmed.isEmpty) {
      return const <String>[];
    }
    String stripQuotes(String value) {
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        return value.substring(1, value.length - 1);
      }
      return value;
    }

    final upper = trimmed.toUpperCase();
    if (upper.startsWith('/DIR=')) {
      final target = toWinePath(stripQuotes(trimmed.substring(5)));
      return <String>['/DIR=$target'];
    }
    if (upper.startsWith('/D=')) {
      final target = toWinePath(stripQuotes(trimmed.substring(3)));
      return <String>['/D=$target'];
    }
    return <String>[trimmed];
  }

  /// Derives the target install directory for an installer placed inside
  /// `<target>/.rehlsw-installer/<setup>.exe` so the installer shares the same
  /// Wine/Proton prefix slug as the installed game.
  static String installerWorkDir(String installerExePath) {
    final dir = _posixDirname(installerExePath);
    if (_posixBasename(dir) == '.rehlsw-installer') {
      final parent = _posixDirname(dir);
      if (parent.isNotEmpty) {
        return parent;
      }
    }
    return dir;
  }

  /// Resolves the runner plan for running a Windows installer `.exe` on Linux.
  LinuxRunnerResolution resolveInstaller({
    required String exePath,
    required String rawArgs,
    String workDir = '',
  }) {
    final wd = workDir.trim().isNotEmpty ? workDir.trim() : installerWorkDir(exePath);
    return resolve(
      exePath: exePath,
      gameArgs: translateInstallerArgs(rawArgs),
      workDir: wd,
    );
  }

  /// Runs a Windows installer `.exe` via `umu-run`, Proton, or `wine` and waits
  /// for it to finish. Returns null on completion, or a human error string.
  Future<String?> runInstaller(
    String exePath,
    String rawArgs, {
    Future<void>? cancel,
  }) async {
    if (CheckRun.current.on) {
      return checkRunNote;
    }
    final wd = installerWorkDir(exePath);
    final resolved = resolveInstaller(
      exePath: exePath,
      rawArgs: rawArgs,
      workDir: wd,
    );
    final plan = resolved.plan;
    if (plan == null) {
      return resolved.error ?? missingRunnerMessage;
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
    final Process proc;
    // the installer leads a process group of its own: a cancel then ends what it started too
    final setsid = findExecutable('setsid', extraPaths: const <String>['/usr/bin/setsid', '/bin/setsid']);
    final grouped = setsid != null;
    try {
      final childEnv = linuxChildProcessEnv(
        overrides: plan.environment,
        parentEnv: _env,
      );
      proc = await (startProcess ?? Process.start)(
        grouped ? setsid : plan.executable,
        grouped ? <String>[plan.executable, ...plan.arguments] : plan.arguments,
        workingDirectory: wd.isNotEmpty && Directory(wd).existsSync() ? wd : null,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
      );
    } on ProcessException catch (e) {
      return e.message.trim().isEmpty ? 'The installer could not be started.' : e.message.trim();
    }
    unawaited(proc.stdout.drain<void>());
    unawaited(proc.stderr.drain<void>());
    var cancelled = false;
    var exited = false;
    unawaited(
      cancel?.then((_) async {
        // a group id of an ended installer may be another process's by now
        if (exited) {
          return;
        }
        cancelled = true;
        await stopProcessTree(proc, group: grouped, grace: killGrace, send: sendSignal);
      }),
    );
    final code = await proc.exitCode;
    exited = true;
    return cancelled ? 'Cancelled.' : installerExitProblem(code);
  }

  /// Resolves the runner plan for launching [exePath] with [gameArgs].
  LinuxRunnerResolution resolve({
    required String exePath,
    required List<String> gameArgs,
    String workDir = '',
  }) {
    final slug = prefixSlug(exePath, workDir: workDir);
    final prefixDir = '${resolvePrefixesDir()}/$slug';
    final requested = _parseRequestedRunner(_env['REHLSW_RUNNER']);

    if (requested != null) {
      final plan = _tryBuild(
        requested,
        exePath: exePath,
        gameArgs: gameArgs,
        prefixDir: prefixDir,
      );
      if (plan != null) {
        return LinuxRunnerResolution(plan: plan);
      }
      return LinuxRunnerResolution(
        error: 'Requested Linux runner "${requested.name}" was not found. $missingRunnerMessage',
      );
    }

    for (final kind in const <LinuxRunnerKind>[
      LinuxRunnerKind.umu,
      LinuxRunnerKind.proton,
      LinuxRunnerKind.wine,
    ]) {
      final plan = _tryBuild(
        kind,
        exePath: exePath,
        gameArgs: gameArgs,
        prefixDir: prefixDir,
      );
      if (plan != null) {
        return LinuxRunnerResolution(plan: plan);
      }
    }

    return const LinuxRunnerResolution(error: missingRunnerMessage);
  }

  LinuxLaunchPlan? _tryBuild(
    LinuxRunnerKind kind, {
    required String exePath,
    required List<String> gameArgs,
    required String prefixDir,
  }) {
    switch (kind) {
      case LinuxRunnerKind.umu:
        final umu = findUmuRun();
        if (umu == null) {
          return null;
        }
        final protons = discoverProtons();
        final runEnv = <String, String>{
          'GAMEID': (_env['GAMEID'] ?? '').trim().isNotEmpty ? _env['GAMEID']!.trim() : '0',
          'WINEPREFIX': prefixDir,
        };
        final customProton = (_env['PROTONPATH'] ?? '').trim();
        if (customProton.isNotEmpty) {
          runEnv['PROTONPATH'] = customProton;
        } else if (protons.isNotEmpty) {
          runEnv['PROTONPATH'] = protons.first.protonDir;
        }
        _applyWineD3d(runEnv);
        return LinuxLaunchPlan(
          kind: LinuxRunnerKind.umu,
          executable: umu,
          arguments: <String>[exePath, ...gameArgs],
          environment: runEnv,
          prefixDir: prefixDir,
        );

      case LinuxRunnerKind.proton:
        final protons = discoverProtons();
        if (protons.isEmpty) {
          return null;
        }
        final proton = protons.first;
        final clientInstallPath = proton.steamRoot.isNotEmpty ? proton.steamRoot : resolveRunnersDir();
        final runEnv = <String, String>{
          'STEAM_COMPAT_DATA_PATH': prefixDir,
          'STEAM_COMPAT_CLIENT_INSTALL_PATH': clientInstallPath,
        };
        _applyWineD3d(runEnv);
        return LinuxLaunchPlan(
          kind: LinuxRunnerKind.proton,
          executable: proton.scriptPath,
          arguments: <String>['run', exePath, ...gameArgs],
          environment: runEnv,
          prefixDir: prefixDir,
        );

      case LinuxRunnerKind.wine:
        final wine = findWine();
        if (wine == null) {
          return null;
        }
        return LinuxLaunchPlan(
          kind: LinuxRunnerKind.wine,
          executable: wine,
          arguments: <String>[exePath, ...gameArgs],
          environment: <String, String>{'WINEPREFIX': prefixDir},
          prefixDir: prefixDir,
        );
    }
  }

  void _applyWineD3d(Map<String, String> runEnv) {
    final explicitWineD3d = (_env['REHLSW_WINED3D'] ?? '').trim().toLowerCase();
    final userProtonWineD3d = (_env['PROTON_USE_WINED3D'] ?? '').trim();
    if (explicitWineD3d.isEmpty && userProtonWineD3d.isNotEmpty) {
      return;
    }
    if (needsWineD3d()) {
      runEnv['PROTON_USE_WINED3D'] = '1';
    }
  }

  bool _hasHardwareVulkanIcd() {
    final envFiles = (_env['VK_DRIVER_FILES'] ?? '').trim().isNotEmpty
        ? _env['VK_DRIVER_FILES']!.trim()
        : (_env['VK_ICD_FILENAMES'] ?? '').trim();
    if (envFiles.isNotEmpty) {
      for (final raw in envFiles.split(':')) {
        final p = raw.trim();
        if (p.isEmpty || !_fs.fileExists(p)) {
          continue;
        }
        final name = _posixBasename(p);
        if (name.toLowerCase().endsWith('.json') && !_isSoftwareIcd(name)) {
          return true;
        }
      }
      return false;
    }

    for (final dir in _defaultVulkanIcdDirs) {
      if (!_fs.dirExists(dir)) {
        continue;
      }
      for (final file in _fs.listFiles(dir)) {
        if (file.toLowerCase().endsWith('.json') && !_isSoftwareIcd(file)) {
          return true;
        }
      }
    }
    return false;
  }

  List<(String, String)> _readDrmPciGpus() {
    const drmDir = '/sys/class/drm';
    if (!_fs.dirExists(drmDir)) {
      return const <(String, String)>[];
    }
    final cardRx = RegExp(r'^card\d+$');
    final out = <(String, String)>[];
    for (final entry in _fs.listDirs(drmDir)) {
      if (!cardRx.hasMatch(entry)) {
        continue;
      }
      final vendor = _fs.readText('$drmDir/$entry/device/vendor')?.trim().toLowerCase();
      final device = _fs.readText('$drmDir/$entry/device/device')?.trim().toLowerCase();
      if (vendor != null && vendor.isNotEmpty && device != null && device.isNotEmpty) {
        out.add((vendor, device));
      }
    }
    return out;
  }

  static bool _isNonVulkanGpu((String, String) gpu) {
    final (vendor, device) = gpu;
    return vendor == '0x8086' && _nonVulkanIntelDevices.contains(device);
  }

  static bool _isSoftwareIcd(String fileName) {
    final low = fileName.toLowerCase();
    return low.startsWith('lvp_icd') || low.contains('lavapipe') || low.contains('swiftshader');
  }

  static LinuxRunnerKind? _parseRequestedRunner(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'umu' || 'umu-run':
        return LinuxRunnerKind.umu;
      case 'proton':
        return LinuxRunnerKind.proton;
      case 'wine':
        return LinuxRunnerKind.wine;
      default:
        return null;
    }
  }

  static bool _looksLikeGeProton(String lowerName) =>
      lowerName.startsWith('ge-proton') || lowerName.contains('-ge-') || lowerName.contains('proton-ge');

  static int _compareProtons(ProtonInstall a, ProtonInstall b) {
    final ta = _protonTier(a);
    final tb = _protonTier(b);
    if (ta != tb) {
      return tb.compareTo(ta);
    }
    final va = _protonVersion(a);
    final vb = _protonVersion(b);
    final maxLen = va.length > vb.length ? va.length : vb.length;
    for (var i = 0; i < maxLen; i++) {
      final av = i < va.length ? va[i] : 0;
      final bv = i < vb.length ? vb[i] : 0;
      if (av != bv) {
        return bv.compareTo(av);
      }
    }
    final betaA = a.name.toLowerCase().contains('beta') ? 1 : 0;
    final betaB = b.name.toLowerCase().contains('beta') ? 1 : 0;
    if (betaA != betaB) {
      return betaA.compareTo(betaB);
    }
    final nameCmp = b.name.compareTo(a.name);
    if (nameCmp != 0) {
      return nameCmp;
    }
    return a.scriptPath.compareTo(b.scriptPath);
  }

  static int _protonTier(ProtonInstall p) {
    if (p.isGe) {
      return 3;
    }
    final low = p.name.toLowerCase();
    if (low.contains('experimental') || low.contains('hotfix') || RegExp(r'\d').hasMatch(low)) {
      return 2;
    }
    return 1;
  }

  static List<int> _protonVersion(ProtonInstall p) {
    final low = p.name.toLowerCase();
    if (!p.isGe) {
      if (low.contains('experimental')) {
        return const <int>[999];
      }
      if (low.contains('hotfix')) {
        return const <int>[998];
      }
    }
    final cleaned = low.replaceAll(RegExp(r'[-_](?:x86_64|amd64|aarch64|arm64)\b'), '');
    return <int>[
      for (final m in RegExp(r'\d+').allMatches(cleaned)) int.tryParse(m.group(0)!) ?? 0,
    ];
  }

  static String _folderCandidate(String rawPath) {
    final norm = _trimTrailingSlash(rawPath.replaceAll(r'\', '/').trim());
    if (norm.isEmpty) {
      return '';
    }
    final parts = norm.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
    if (parts.isEmpty) {
      return '';
    }
    var idx = parts.length - 1;
    if (idx > 0 && _genericBinFolders.contains(parts[idx].toLowerCase())) {
      idx--;
    }
    return parts[idx];
  }

  static String _sanitizeSlug(String raw) {
    final stripped = raw.toLowerCase().replaceAll('.', '');
    var slug = stripped.replaceAll(RegExp(r'[^a-z0-9_-]+'), '-');
    slug = slug.replaceAll(RegExp(r'-{2,}'), '-');
    slug = slug.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
    if (slug.length > 64) {
      slug = slug.substring(0, 64).replaceAll(RegExp(r'[-_]+$'), '');
    }
    return slug.isEmpty ? 'default' : slug;
  }
}

String _trimTrailingSlash(String path) {
  var end = path.length;
  while (end > 1 && path.codeUnitAt(end - 1) == 0x2F) {
    end--;
  }
  return path.substring(0, end);
}

String _posixBasename(String path) {
  final norm = _trimTrailingSlash(path.replaceAll(r'\', '/'));
  final i = norm.lastIndexOf('/');
  return i < 0 ? norm : norm.substring(i + 1);
}

String _posixDirname(String path) {
  final norm = _trimTrailingSlash(path.replaceAll(r'\', '/'));
  final i = norm.lastIndexOf('/');
  return i <= 0 ? '' : norm.substring(0, i);
}

class _HeldPosixFile implements HeldFile {
  _HeldPosixFile(this._raf);
  final RandomAccessFile _raf;
  bool _closed = false;

  @override
  String get canonicalPath => '';

  @override
  void release() {
    if (_closed) {
      return;
    }
    _closed = true;
    try {
      _raf.closeSync();
    } on Object {
      // ignore close errors during cleanup
    }
  }
}

/// Installer trust for Linux Proton/Wine game installers: checks file size and
/// SHA-256 and keeps a read-only descriptor open until released. Authenticode
/// signature checks remain Windows-only.
class LinuxInstallerTrust implements AsyncInstallerTrust {
  const LinuxInstallerTrust();

  @override
  String? check(String file, String signer) => 'Signature checks need Windows.';

  @override
  String signerName(String file) => '';

  @override
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes}) {
    RandomAccessFile? raf;
    try {
      if (FileSystemEntity.isLinkSync(file) ||
          FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file) {
        return null;
      }
      raf = File(file).openSync(mode: FileMode.read);
      if (FileSystemEntity.isLinkSync(file) ||
          FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file) {
        raf.closeSync();
        return null;
      }
      final len = raf.lengthSync();
      if (len < 0 || len > maxBytes) {
        raf.closeSync();
        return null;
      }
      final want = (sha256 ?? '').trim().toLowerCase();
      if (want.isNotEmpty) {
        final hasher = Sha256Hasher();
        var at = 0;
        while (at < len) {
          final chunk = raf.readSync(len - at < (1 << 20) ? len - at : (1 << 20));
          if (chunk.isEmpty) {
            break;
          }
          hasher.add(chunk);
          at += chunk.length;
        }
        if (at != len || hexOf(hasher.close()) != want) {
          raf.closeSync();
          return null;
        }
      }
      return _HeldPosixFile(raf);
    } on Object {
      try {
        raf?.closeSync();
      } on Object {
        // ignore close error
      }
      return null;
    }
  }

  @override
  Future<HeldFile?> holdAsync(String file, String? sha256, {int maxBytes = maxRedistBytes, Future<void>? cancel}) async {
    RandomAccessFile? raf;
    try {
      if (FileSystemEntity.isLinkSync(file) ||
          FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file) {
        return null;
      }
      raf = await File(file).open(mode: FileMode.read);
      if (FileSystemEntity.isLinkSync(file) ||
          FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file) {
        await raf.close();
        return null;
      }
      final len = await raf.length();
      if (len < 0 || len > maxBytes) {
        await raf.close();
        return null;
      }
      final want = (sha256 ?? '').trim().toLowerCase();
      if (want.isNotEmpty) {
        var cancelled = false;
        if (cancel != null) {
          unawaited(cancel.then((_) => cancelled = true));
        }
        // Hash directly through the already-open file descriptor so unlink/rename cannot swap targets.
        final hasher = Sha256Hasher();
        var at = 0;
        const chunkBytes = 1 << 20;
        while (at < len) {
          if (cancelled) {
            await raf.close();
            throw const DownloadRefused('Cancelled.');
          }
          final take = len - at < chunkBytes ? len - at : chunkBytes;
          final chunk = await raf.read(take);
          if (chunk.isEmpty) {
            break;
          }
          hasher.add(chunk);
          at += chunk.length;
        }
        if (cancelled) {
          await raf.close();
          throw const DownloadRefused('Cancelled.');
        }
        if (at != len ||
            hexOf(hasher.close()) != want ||
            FileSystemEntity.isLinkSync(file) ||
            FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file ||
            await raf.length() != len) {
          await raf.close();
          return null;
        }
      }
      return _HeldPosixFile(raf);
    } on DownloadRefused {
      try {
        raf?.closeSync();
      } on Object {
        // ignore close error
      }
      rethrow;
    } on Object {
      try {
        raf?.closeSync();
      } on Object {
        // ignore close error
      }
      return null;
    }
  }
}
