import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs, WinInstallerTrust, ioChunkInflater, lanInflate, winShellStart;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import '../../core/archive_streams.dart';
import '../../core/check_run.dart';
import '../../core/desktop.dart';
import '../../core/games.dart';
import '../../core/install.dart';
import '../../core/launch.dart' show launchPlanOf;
import '../../core/library.dart';
import '../../core/linux_runner.dart';
import '../servers/join_dialogs.dart' show AppJoinUi;
import 'add_game_window.dart';
import 'games_dialogs.dart';

/// The system parts of the Games dialogs: real ones on Windows, fakes in tests.
class GamesSys {
  GamesSys({
    this.freeBytes,
    this.pickFolder,
    this.openFolder,
    this.openPage,
    this.installerTrust,
    this.redistRun,
    this.linuxRunner,
    this.askDialog,
    this.windows = true,
    bool? linux,
  }) : linux = linux ?? !windows;

  final int? Function(String path)? freeBytes;
  final Future<String?> Function(String title)? pickFolder;
  final void Function(String path)? openFolder;
  final void Function(String url)? openPage;
  final InstallerTrust? installerTrust;

  /// Runs a runtime's installer after its checks (G43): null = it ran.
  final Future<String?> Function(AppLibrary lib, RedistEntry e, void Function(String, double) report, Future<void> cancel)? redistRun;
  final LinuxRunner? linuxRunner;
  final Future<String> Function(BuildContext context, String title, String text, List<String> buttons)? askDialog;
  final bool windows;
  final bool linux;

  static GamesSys real({String? runnersDir}) {
    final isWin = DesktopPlatform.current.isWindows;
    final isLinux = DesktopPlatform.current.isLinux;
    final runner = isLinux ? LinuxRunner(runnersDir: runnersDir) : null;
    return GamesSys(
      freeBytes: (p) => DesktopPlatform.current.freeBytes(p),
      pickFolder: (t) => DesktopPlatform.current.pickFolder(t),
      openFolder: (p) => DesktopPlatform.current.openFolder(p),
      openPage: (u) => DesktopPlatform.current.openHttpsUrl(u),
      installerTrust: isWin ? WinInstallerTrust() : const LinuxInstallerTrust(),
      redistRun: isWin
          ? (lib, e, report, cancel) => RedistInstaller(
                fs: lib.fs,
                downloader: lib.downloader,
                trust: WinInstallerTrust(),
                start: CheckRun.current.shellStart(winShellStart),
                dir: pjoin(lib.downloadDir, 'redist'),
                inflate: lanInflate,
                windows: true,
              ).run(e, report: report, cancel: cancel)
          : null,
      linuxRunner: runner,
      windows: isWin,
      linux: isLinux,
    );
  }
}

/// Details for the missing-executable dialog when Launch cannot find the binary on disk.
class MissingExeInfo {
  const MissingExeInfo({
    required this.game,
    required this.exeName,
    required this.folder,
    this.note = '',
    this.releaseUrl,
  });

  final String game;
  final String exeName;
  final String folder;
  final String note;
  final String? releaseUrl;

  String get message {
    if (exeName.isNotEmpty && folder.isNotEmpty) {
      return '$exeName was not found in $folder.';
    }
    if (exeName.isNotEmpty) {
      return 'The game executable was not found: $exeName';
    }
    if (folder.isNotEmpty) {
      return 'No program to start in $folder. Choose it in Options.';
    }
    return noProgramText;
  }
}

/// The flows behind the Games window and the game menu (08 GD1 to GD13): each opens its dialog and runs the core's function.
class GamesFlows {
  GamesFlows(this.lib, this.settings, {GamesSys? sys, VoidCallback? save})
      : sys = sys ?? GamesSys.real(runnersDir: pjoin(lib.lib.folder, 'runners')),
        _save = save ?? (() {});

  /// How long "Preparing to play" stands before the install window (the old app's 900 ms, 08 GD7).
  static Duration preparingTime = const Duration(milliseconds: 900);

  final AppLibrary lib;
  final plat.Settings settings;
  final GamesSys sys;
  final VoidCallback _save;

  /// The folder new games go into (remembered after an install).
  String get installRoot => installRootOf(settings, windows: sys.windows);

  /// "232.5 GB free" (sizes from the core).
  String freeText(String path) {
    final n = sys.freeBytes?.call(path);
    return n == null ? '' : '${formatSize(n)} free';
  }

  /// GD1 Rename.
  Future<bool> rename(BuildContext context, LibraryEntry e) async {
    final r = await showRename(context, lib.lib, e);
    if (r) {
      lib.touched();
    }
    return r;
  }

  /// G7 Duplicate.
  LibraryEntry duplicate(LibraryEntry e) {
    final c = duplicateEntry(lib.lib, e, lib.newId());
    lib.touched();
    return c;
  }

  List<String> _entryJobs(LibraryEntry e) => <String>[
    if (e.path.trim().isNotEmpty) RunningJobs.folder(e.path),
    if (e.gameKey.isNotEmpty) RunningJobs.game(e.gameKey),
  ];

  bool _isEntryBusy(LibraryEntry e) {
    final jobs = _entryJobs(e);
    if (jobs.isEmpty) {
      return false;
    }
    if (!RunningJobs.take(lib.lib, jobs)) {
      return true;
    }
    RunningJobs.release(lib.lib, jobs);
    return false;
  }

  /// Remove from library (G2, G3): a folder reHLSW made is uninstalled (GD9), every other entry only leaves the list.
  Future<bool> remove(BuildContext context, GameRow r, Future<String> Function(String title, String text, List<String> buttons) ask) async {
    final e = r.entry;
    if (e == null) {
      return false;
    }
    if (_isEntryBusy(e)) {
      await ask('Remove', '${r.title} is being installed or removed. Wait until it is done.', ['OK']);
      return false;
    }
    if (uninstalls(lib.lib, e)) {
      final b = await ask('Uninstall', 'Uninstall ${r.title}? Its folder is deleted: ${e.path}', ['Remove from list', 'Uninstall', 'Cancel']);
      if (b == 'Uninstall' && context.mounted) {
        if (_isEntryBusy(e)) {
          await ask('Remove', '${r.title} is being installed or removed. Wait until it is done.', ['OK']);
          return false;
        }
        await uninstall(context, e, r.title);
        return true;
      }
      if (b != 'Remove from list') {
        return false;
      }
    } else {
      final b = await ask('Remove from library', 'Remove ${r.title} from your games? No file is deleted.', ['Remove', 'Cancel']);
      if (b != 'Remove') {
        return false;
      }
    }
    final jobs = _entryJobs(e);
    if (jobs.isNotEmpty && !RunningJobs.take(lib.lib, jobs)) {
      if (context.mounted) {
        await ask('Remove', '${r.title} is being installed or removed. Wait until it is done.', ['OK']);
      }
      return false;
    }
    try {
      lib.removeEntry(e.id);
      lib.touched();
    } finally {
      if (jobs.isNotEmpty) {
        RunningJobs.release(lib.lib, jobs);
      }
    }
    return true;
  }

  /// Remove... (N games) (08 G0b, old `MenuForMany`): asks once, with non-destructive removal as the safe default.
  Future<bool> removeMany(BuildContext context, List<GameRow> rows, Future<String> Function(String title, String text, List<String> buttons) ask) async {
    final es = [for (final r in rows) if (r.entry != null) r];
    if (es.isEmpty) {
      return false;
    }
    for (final r in es) {
      if (_isEntryBusy(r.entry!)) {
        await ask('Remove', '${r.title} is being installed or removed. Wait until it is done.', ['OK']);
        return false;
      }
    }
    bool canUninstall(LibraryEntry e) => uninstalls(lib.lib, e);
    final inst = es.where((r) => canUninstall(r.entry!)).length;
    final bool doUninstall;
    if (inst == 0) {
      final b = await ask(
        'Remove',
        'Remove ${es.length} games from the list?\nYour files stay where they are.',
        ['Remove', 'Cancel'],
      );
      if (b != 'Remove') {
        return false;
      }
      doUninstall = false;
    } else {
      final detail = inst == 1
          ? '1 was installed by reHLSW.\n"Remove from list" keeps all files on disk. "Uninstall" deletes that folder.'
          : '$inst were installed by reHLSW.\n"Remove from list" keeps all files on disk. "Uninstall" deletes those $inst folders.';
      final b = await ask(
        'Remove',
        'Remove ${es.length} games from the list?\n$detail',
        ['Remove from list', 'Uninstall', 'Cancel'],
      );
      if (b != 'Remove from list' && b != 'Uninstall') {
        return false;
      }
      doUninstall = b == 'Uninstall';
    }
    var failed = false;
    var removedAny = false;
    String? busyTitle;
    for (final r in es) {
      final e = r.entry!;
      if (lib.lib.byId(e.id) == null) {
        continue;
      }
      try {
        if (doUninstall && canUninstall(e)) {
          if (!context.mounted) {
            break;
          }
          if (_isEntryBusy(e)) {
            busyTitle ??= r.title;
            continue;
          }
          if (!await uninstall(context, e, r.title)) {
            break;
          }
          removedAny = true;
        } else {
          final jobs = _entryJobs(e);
          if (jobs.isNotEmpty && !RunningJobs.take(lib.lib, jobs)) {
            busyTitle ??= r.title;
            continue;
          }
          try {
            lib.removeEntry(e.id);
            removedAny = true;
          } finally {
            if (jobs.isNotEmpty) {
              RunningJobs.release(lib.lib, jobs);
            }
          }
        }
      } on Object {
        failed = true;
      }
    }
    if (removedAny) {
      lib.touched();
    }
    if (busyTitle != null && context.mounted) {
      await ask('Remove', '$busyTitle is being installed or removed. Wait until it is done.', ['OK']);
    }
    if (failed && context.mounted) {
      await ask('Remove', 'Could not remove every game.', ['OK']);
    }
    return removedAny;
  }

  /// GD9: the core's uninstall (marker folders only, 08 G3) with its progress and log.
  /// Returns false when cancelled so batch removals stop before touching subsequent games.
  Future<bool> uninstall(BuildContext context, LibraryEntry e, String title) async {
    final job = JobState()..status = 'Removing $title ...';
    final u = Uninstaller(lib.lib);
    final shown = showUninstall(context, title, job);
    final before = [for (final x in lib.lib.entries) x.id];
    // GD8e: never under a running install or uninstall of the same folder
    final jobs = [RunningJobs.folder(e.path)];
    if (!RunningJobs.take(lib.lib, jobs)) {
      job.finish(problem: '$title is being installed or removed. Wait until it is done.');
      await shown;
      return true;
    }
    String? err;
    try {
      err = await u.uninstall(
        e.id,
        progress: (f, s) => job.step(s == 'Done' ? 'Removed $title.' : s, f),
        log: job.say,
        cancelled: () => job.cancelled,
      );
    } finally {
      RunningJobs.release(lib.lib, jobs);
    }
    job.finish(problem: err, text: 'Removed $title.');
    // 08 G3b: the entry and the mods inside its folder leave as Remove from library leaves them (G57a)
    final left = {for (final x in lib.lib.entries) x.id};
    lib.entriesGone([for (final id in before) if (!left.contains(id)) id]);
    lib.touched();
    await shown;
    return !job.cancelled && err != 'Cancelled.';
  }

  /// GD5 to GD8, GD10: the official install of [gameKey] (or the update of [existing]): options, licence, progress, log.
  /// [client]: the client chosen at the start (Zandronum for a Zandronum server, 07 J13b), else the default.
  /// [onLaunch]: when set and the installed executable exists on disk, offers a Launch button on the completion screen.
  Future<LibraryEntry?> install(
    BuildContext context,
    String gameKey, {
    LibraryEntry? existing,
    String client = '',
    FutureOr<void> Function(LibraryEntry entry)? onLaunch,
  }) async {
    final d = lib.catalog.byKey(gameKey);
    final clients = lib.clientsOf(gameKey).where((m) => m.steamApp == 0).toList();
    if (d == null || clients.isEmpty) {
      return null;
    }
    final offer = existing == null ? null : lib.clientUpdates.found[existing.id];
    final named = clients.indexWhere((m) => m.name.toLowerCase() == client.toLowerCase());
    final pick = existing != null
        ? clients.indexWhere((m) => m.name == existing.clientName)
        : (client.isNotEmpty && named >= 0 ? named : clients.indexWhere((m) => m.isDefault));
    final plan = InstallPlan(d, clients, client: pick < 0 ? 0 : pick, update: offer);
    try {
    final String target;
    if (existing != null) {
      target = existing.path;
    } else {
      unawaited(
        plan.lookUp(
          lib.releases.resolve,
          diskOf: (it, a) => diskSizeOf(lib.downloader, it, a, allowPrograms: it.required, allowLibraries: it.allowLibraries),
          isCached: lib.releases.hasFreshCache,
        ),
      );
      if (!context.mounted) {
        return null;
      }
      final t = await showOfficialInstall(
        context,
        plan,
        target: defaultInstallTarget(lib.lib, installRoot, plan),
        free: freeText,
        pickFolder: sys.pickFolder == null ? null : () => sys.pickFolder!('Install to'),
        pickDataFolder: sys.pickFolder == null ? null : () => sys.pickFolder!('Select existing game folder'),
        openPage: sys.openPage,
        check: (p) => checkInstallTarget(lib.lib.fs, pdir(p), pname(p), allowExisting: plan.manifest.openFolder),
        targetFor: (root) => defaultInstallTarget(lib.lib, root, plan),
        dataCandidatesFor: (m, tgt) => findGameDataCandidates(lib.lib.fs, lib.lib, m, excludeTarget: tgt),
        validateData: (spec, src, tgt) => validateGameDataSource(lib.lib.fs, spec, src, target: tgt),
      );
      if (t == null) {
        return null;
      }
      target = t;
      settings.set('games.installRoot', pdir(t));
      _save();
    }
    if (!context.mounted) {
      return null;
    }
    if (sys.linux && plan.manifest.windowsFallback) {
      if (!await ensureLinuxRunner(context) || !context.mounted) {
        return null;
      }
    }
    final title = existing == null ? d.name : entryName(lib.lib, existing);
    // GD7 as the old app: "Preparing to play GAME." a moment before the install window; Cancel stops the install
    if (!await showPreparing(context, title, until: Future<void>.delayed(preparingTime)) || !context.mounted) {
      return null;
    }
    final job = JobState();
    final env = InstallEnv(
      fs: lib.lib.fs,
      library: lib.lib,
      downloader: lib.downloader,
      resolve: lib.releases.resolve,
      downloadDir: lib.downloadDir,
      extraCacheDir: lib.extraCacheDir,
      inflate: lanInflate,
      stream: ioChunkInflater,
      tarDecoders: appTarDecoders,
      newId: lib.newId,
      trust: sys.installerTrust,
      runnableBatch: sys.linux ? _markLinuxExecutables : null,
      // GD8d: the Unpacking line is drawn before the unpack holds the isolate (a hidden window draws no frame: 100 ms at most)
      paint: () => Future.any(<Future<void>>[SchedulerBinding.instance.endOfFrame, Future<void>.delayed(const Duration(milliseconds: 100))]),
      eula: (it) async => context.mounted && await showLicense(
        context,
        it.eulaName.isNotEmpty ? it.eulaName : 'License',
        licenceLines(lib.downloader, it.eula!, start: it.eulaStart, end: it.eulaEnd),
        openPage: sys.openPage == null ? null : () => sys.openPage!(it.eula!),
      ),
    );
    final completion = ValueNotifier<InstallCompletion?>(null);
    var launchAfterClose = false;
    final shown = showProgress(
      context,
      title,
      job,
      openFolder: sys.openFolder != null ? () => sys.openFolder!(target) : null,
      openPage: sys.openPage,
      completion: completion,
    );
    LibraryEntry? g;
    try {
      g = await runInstall(plan, target, env, job, existing: existing);
      if (g != null && existing != null) {
        lib.clientUpdates.found.remove(existing.id);
      }
      if (g != null && existing == null) {
        final exe = g.exePath.trim();
        if (exe.isNotEmpty) {
          lib.clearDismissedModsForExe(exe);
        } else if (plan.manifest.exe.isNotEmpty) {
          lib.clearDismissedModsForExe(pjoin(target, plan.manifest.exe));
        }
      }
      lib.touched();
      if (g != null && job.problem == null) {
        final exe = g.exePath.trim();
        final hasExe = exe.isNotEmpty && (lib.lib.fs.exists(exe) || lib.fs.exists(exe));
        final note = !hasExe && plan.manifest.notes.isNotEmpty ? plan.manifest.notes.first : '';
        final releaseUrl = !hasExe
            ? resolveReleasePageUrl(page: plan.manifest.client?.page, spec: plan.manifest.source, host: job.host)
            : null;
        final label = plan.manifest.name.isNotEmpty ? plan.manifest.name : title;
        completion.value = InstallCompletion(
          headline: '$label installed',
          folder: target,
          canLaunch: hasExe && onLaunch != null,
          showOpenFolder: !hasExe || plan.manifest.openFolder,
          note: note,
          releaseUrl: releaseUrl,
          onLaunch: hasExe && onLaunch != null
              ? () {
                  launchAfterClose = true;
                }
              : null,
        );
      }
      if (job.problem != null && job.problem != 'Cancelled.' && job.log.isNotEmpty && context.mounted) {
        // GD10 over the finished progress window: the problem and the whole log
        await showProblemLog(context, title, job.problem!, job);
      }
    } catch (e) {
      if (!job.done) {
        job.finish(problem: '$e');
      }
      rethrow;
    } finally {
      await shown;
      completion.dispose();
    }
    if (launchAfterClose && g != null && onLaunch != null) {
      await onLaunch(g);
    }
    return g;
    } finally {
      plan.dispose();
    }
  }

  /// Matching non-Steam client manifest for [e], if any.
  ClientManifest? manifestOfEntry(LibraryEntry e) {
    final list = lib.clientsOf(e.gameKey).where((m) => m.steamApp == 0).toList();
    if (list.isEmpty) {
      return null;
    }
    if (e.clientName.isNotEmpty) {
      final hit = list.where((m) => m.name.toLowerCase() == e.clientName.toLowerCase()).firstOrNull;
      if (hit != null) {
        return hit;
      }
    }
    return list.length == 1 ? list.single : null;
  }

  /// If [e] has no exePath set yet (e.g. Xash3D on Windows after copying xash3d.exe) and the manifest's
  /// expected executable now exists inside [e.path], updates [e.exePath] and saves.
  bool recoverInstalledExe(LibraryEntry e) {
    if (e.exePath.trim().isNotEmpty || e.path.trim().isEmpty) {
      return false;
    }
    final m = manifestOfEntry(e);
    if (m == null || m.exe.isEmpty) {
      return false;
    }
    for (final fs in <LibFs>[lib.lib.fs, lib.fs]) {
      final direct = pjoin(e.path, m.exe);
      final found = fs.exists(direct) ? direct : findProgram(fs, e.path, pname(m.exe));
      if (found != null && found.isNotEmpty) {
        e.exePath = found;
        if (lib.lib.modOf(e).isEmpty) {
          lib.clearDismissedModsForExe(found);
        }
        lib.lib.save();
        lib.touched();
        return true;
      }
    }
    return false;
  }

  /// Builds missing-executable details (name, folder, manual note, release link) for [e].
  MissingExeInfo missingExeInfoOf(LibraryEntry e) {
    final m = manifestOfEntry(e);
    final exe = e.exePath.trim();
    final exeName = exe.isNotEmpty ? pname(exe) : (m != null && m.exe.isNotEmpty ? pname(m.exe) : '');
    final folder = e.path.trim().isNotEmpty ? e.path.trim() : (exe.isNotEmpty ? pdir(exe) : '');
    final note = m != null && m.notes.isNotEmpty && (m.client?.manual == true || exe.isEmpty) ? m.notes.first : '';
    final releaseUrl = resolveReleasePageUrl(
      page: m?.client?.page,
      spec: e.clientSource.isNotEmpty ? e.clientSource : m?.source,
    );
    return MissingExeInfo(
      game: entryName(lib.lib, e),
      exeName: exeName,
      folder: folder,
      note: note,
      releaseUrl: releaseUrl,
    );
  }

  /// Returns missing-executable details when [e] cannot launch because its local binary is absent,
  /// or null when [e] is ready to launch.
  MissingExeInfo? checkMissingExecutable(LibraryEntry e) {
    final plan = launchPlanOf(lib, e, windows: sys.windows);
    if (plan.bySteam) {
      return null;
    }
    if (plan.kind == StartKind.none) {
      if (plan.reason == incompleteText) {
        return null;
      }
      if (recoverInstalledExe(e)) {
        return null;
      }
      return missingExeInfoOf(e);
    }
    final exe = e.exePath.trim();
    if (exe.isEmpty) {
      return missingExeInfoOf(e);
    }
    if (lib.lib.fs.exists(exe) || lib.fs.exists(exe)) {
      return null;
    }
    final folder = e.path.trim().isNotEmpty ? e.path.trim() : pdir(exe);
    final authoritative = unwrapLibFs(lib.lib.fs) is IoLibFs ||
        unwrapLibFs(lib.fs) is IoLibFs ||
        (folder.isNotEmpty && (lib.lib.fs.dirExists(folder) || lib.fs.dirExists(folder)));
    if (!authoritative) {
      return null;
    }
    return missingExeInfoOf(e);
  }

  /// True when a launch error string reports a missing or unset game executable.
  static bool isMissingExeError(String err) =>
      err == noProgramText || err == 'The program was not found.' || err.startsWith('The game executable was not found:');

  /// Shows the missing-executable dialog with Open folder, optional release link, and Close.
  Future<void> showMissingExe(BuildContext context, LibraryEntry e, {MissingExeInfo? info}) async {
    if (!context.mounted) {
      return;
    }
    final d = info ?? missingExeInfoOf(e);
    final openFolder = d.folder.isNotEmpty && sys.openFolder != null ? () => sys.openFolder!(d.folder) : null;
    await showMissingExecutable(
      context,
      title: d.game,
      message: d.message,
      note: d.note,
      releaseUrl: d.releaseUrl,
      openFolder: openFolder,
      openPage: sys.openPage,
    );
  }

  LinuxRunner get _linuxRunner => sys.linuxRunner ?? LinuxRunner(runnersDir: pjoin(lib.lib.folder, 'runners'));

  /// Ensures an installed Linux compatibility runner (Steam Proton or system Wine)
  /// is available before installing or launching a Windows `.exe` game on Linux.
  ///
  /// Returns true to proceed, or false when neither Proton nor Wine is installed.
  Future<bool> ensureLinuxRunner(BuildContext context) async {
    if (!sys.linux) {
      return true;
    }
    final runner = _linuxRunner;
    if (runner.hasProton() || runner.hasWine()) {
      return true;
    }
    if (!context.mounted) {
      return false;
    }
    const title = 'Proton or Wine required';
    const message = LinuxRunner.missingRunnerMessage;
    const buttons = <String>['OK'];
    await (sys.askDialog != null
        ? sys.askDialog!(context, title, message, buttons)
        : AppJoinUi(() => context, iconOf: (_) => '').ask(title, message, buttons));
    return false;
  }

  /// G42, GD13: before a start, check GoldSrc client DLL compatibility, Linux runner, and missing runtimes
  /// (unless switched off for this game). True = start.
  Future<bool> beforeLaunch(BuildContext context, LibraryEntry e) async {
    // 08 G42c: a library of the engine that is gone (taken by an antivirus program) is said here, not by the engine
    final gone = xash3dMissingLibrary(lib.fs, e.exePath);
    if (gone != null) {
      if (!context.mounted) {
        return false;
      }
      const title = 'File missing';
      final text = missingLibraryReason(gone, pdir(e.exePath));
      const buttons = <String>['OK'];
      await (sys.askDialog != null
          ? sys.askDialog!(context, title, text, buttons)
          : AppJoinUi(() => context, iconOf: (_) => '').ask(title, text, buttons));
      return false;
    }
    final incompat = lib.incompatReasonOf(e, refresh: true);
    if (incompat != null) {
      if (!context.mounted) {
        return false;
      }
      const title = 'Incompatible mod';
      const buttons = <String>['OK'];
      await (sys.askDialog != null
          ? sys.askDialog!(context, title, incompat, buttons)
          : AppJoinUi(() => context, iconOf: (_) => '').ask(title, incompat, buttons));
      return false;
    }
    if (!sys.windows) {
      if (sys.linux && e.exePath.toLowerCase().endsWith('.exe')) {
        return ensureLinuxRunner(context);
      }
      return true;
    }
    if (settings.getBool('redist.skip.${e.id}', false)) {
      return true;
    }
    final keys = lib.catalog.byKey(e.gameKey)?.redist;
    if (keys == null || keys.isEmpty || e.exePath.isEmpty) {
      return true;
    }
    final check = RedistCheck(lib.fs, systemDir: _systemDir(), sxsDir: _sxsDir(), windows: sys.windows);
    final missing = check.missing(lib.redist, keys, pdir(e.exePath));
    if (missing.isEmpty || !context.mounted) {
      return true;
    }
    final r = await showRedist(
      context,
      entryName(lib.lib, e),
      missing,
      install: (x, report, cancel) async {
        final err = await (sys.redistRun?.call(lib, x, report, cancel) ?? Future<String?>.value('Only on Windows.'));
        if (err == null) {
          check.recheck(x.key);
          if (!check.installed(x, pdir(e.exePath))) {
            return 'Still missing after the install.';
          }
        }
        return err;
      },
      remember: (skip) {
        if (skip) {
          settings.setBool('redist.skip.${e.id}', true);
          _save();
        }
      },
      openPage: sys.openPage,
    );
    return r != 'cancel';
  }

  static String _systemDir() {
    final w = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    return pjoin(w, Directory(pjoin(w, 'SysWOW64')).existsSync() ? 'SysWOW64' : 'System32');
  }

  static String _sxsDir() => pjoin(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'WinSxS');

  /// 13 S19d: Settings > Master Servers New game... opens Add a game at step 5 with Advanced open (masters, ports, the own
  /// query template and its Test): every field of the old New game stays reachable; the game shows at once (01 rule 11c).
  /// The name of the added game, or null.
  Future<String?> newGame(BuildContext context, String dataDir, {VoidCallback? onFind, QueryEnv? env}) async {
    final flow = addGameFlowOf(lib);
    await showAddGameWindow(
      context,
      flow,
      advanced: true,
      onFind: onFind,
      tplAsk: env == null ? null : (t, host, port) => tplQuery(env, t, Endpoint(host, port)),
    );
    return flow.addedKey.isEmpty ? null : (lib.catalog.byKey(flow.addedKey)?.name ?? flow.addedKey);
  }

  /// GD11 Move library (G5): checked first, then moved with progress and Cancel.
  Future<String?> moveLibrary(BuildContext context, String root) async {
    final job = JobState();
    final shown = showMoveLibrary(context, job);
    final err = await moveLibraryTo(lib.lib, root, job, runnable: sys.linux ? _markLinuxExecutables : null);
    lib.touched();
    await shown;
    return err;
  }
}

Future<void> _markLinuxExecutables(List<String> exePaths) async {
  if (CheckRun.current.on || exePaths.isEmpty) {
    return;
  }
  final toChmod = <String>{};
  final parentDirs = <String>{};
  for (final exePath in exePaths) {
    if (exePath.isEmpty || exePath.toLowerCase().endsWith('.exe')) {
      continue;
    }
    toChmod.add(exePath);
    parentDirs.add(File(exePath).parent.path);
  }
  if (toChmod.isEmpty) {
    return;
  }
  for (final dirPath in parentDirs) {
    final dir = Directory(dirPath);
    try {
      if (!await dir.exists()) {
        continue;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || toChmod.contains(entity.path)) {
          continue;
        }
        final lower = entity.path.toLowerCase();
        if (lower.endsWith('.so') ||
            lower.contains('.so.') ||
            lower.endsWith('.pk3') ||
            lower.endsWith('.dpk') ||
            lower.endsWith('.pak')) {
          continue;
        }
        try {
          final raf = await entity.open();
          try {
            final hdr = await raf.read(4);
            if (hdr.length == 4 && hdr[0] == 0x7f && hdr[1] == 0x45 && hdr[2] == 0x4c && hdr[3] == 0x46) {
              toChmod.add(entity.path);
            }
          } finally {
            await raf.close();
          }
        } on Object {
          // ignore unreadable sibling files
        }
      }
    } on Object {
      // ignore directory listing failures
    }
  }
  final chmodExe = posixTool('chmod', candidates: const <String>['/bin/chmod', '/usr/bin/chmod']);
  final all = toChmod.toList(growable: false);
  const batchSize = 200;
  for (var i = 0; i < all.length; i += batchSize) {
    final end = i + batchSize < all.length ? i + batchSize : all.length;
    try {
      await Process.run(chmodExe, <String>['u+x', ...all.sublist(i, end)]);
    } on Object {
      // ignore if chmod is unavailable
    }
  }
}
