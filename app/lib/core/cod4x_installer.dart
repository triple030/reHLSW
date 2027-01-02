import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show IoLibFs, verifyFileSha256OffThread;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'desktop.dart';
import 'install.dart';
import 'library.dart';

/// Process-state classification for Call of Duty 4 before modifying overlay files.
enum Cod4ProcessCheck {
  /// Confirmed that neither `iw3mp` nor `iw3sp` is running.
  notRunning,

  /// Call of Duty 4 is currently running.
  running,

  /// Process enumeration returned empty/failed; refuse writes safely.
  unavailable,
}

/// Outcome of a CoD4X install or repair run.
class Cod4xInstallOutcome {
  const Cod4xInstallOutcome({
    required this.ok,
    this.cancelled = false,
    this.protectedFolder = false,
    this.error = '',
    this.receipt,
  });

  final bool ok;
  final bool cancelled;
  final bool protectedFolder;
  final String error;
  final Cod4xReceipt? receipt;
}

/// Windows-only opt-in 1-click CoD4X 21.8 overlay installer and reversible uninstaller.
/// Reuses [Downloader], [fetchToFile], [verifyFileSha256OffThread], [RunningJobs], and [JobState].
class Cod4xInstaller {
  Cod4xInstaller({
    required this.library,
    Downloader? downloader,
    bool? isWindows,
    String Function()? localAppData,
    Set<String> Function()? runningNames,
    bool? requireNonEmptyProcesses,
    List<Cod4xAsset>? assets,
    Cod4xAtomicWrite? writeFile,
    Future<bool> Function(String path, String sha256, int size, Future<void> cancel)? verifyFile,
  })  : downloader = downloader ?? library.downloader,
        isWindows = isWindows ?? Platform.isWindows,
        _localAppData = localAppData ?? (() => Platform.environment['LOCALAPPDATA'] ?? ''),
        _runningNames = runningNames ?? DesktopPlatform.current.runningNames,
        _requireNonEmptyProcesses = requireNonEmptyProcesses ?? (isWindows ?? Platform.isWindows),
        _assets = assets ?? cod4xPinnedAssets,
        _writeFile = writeFile,
        _verifyFile = verifyFile;

  final AppLibrary library;
  final Downloader downloader;
  final bool isWindows;
  final String Function() _localAppData;
  final Set<String> Function() _runningNames;
  final bool _requireNonEmptyProcesses;
  final List<Cod4xAsset> _assets;
  final Cod4xAtomicWrite? _writeFile;
  final Future<bool> Function(String path, String sha256, int size, Future<void> cancel)? _verifyFile;

  String get localAppData => _localAppData().trim();

  Cod4xOverlay get overlay => Cod4xOverlay(
        library.fs,
        dataDir: library.lib.folder,
        assets: _assets,
        writeFile: _writeFile,
      );

  /// Evaluates whether [entry] can install, repair, or uninstall CoD4X.
  Cod4xTargetCheck inspectEntry(LibraryEntry entry) {
    if (!isWindows) {
      return const Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedUnsupportedExe,
        reason: '1-click CoD4X installation is available on Windows only. Visit cod4x.ovh for manual setup.',
      );
    }
    return overlay.inspectTarget(entry.exePath, localAppData: localAppData);
  }

  /// Reads the persisted reHLSW receipt for [entry], or null when not installed by reHLSW.
  Cod4xReceipt? receiptFor(LibraryEntry entry) {
    final exe = entry.exePath.trim();
    if (exe.isEmpty) return null;
    final dir = pdir(exe);
    if (dir.isEmpty) return null;
    return overlay.readReceipt(dir);
  }

  /// Recovers any pending transaction for [entry] under locks when Call of Duty 4 is confirmed not running.
  /// Returns true if recovery ran and modified the receipt state.
  bool recoverIfNeeded(LibraryEntry entry) {
    if (!isWindows) return false;
    final exe = entry.exePath.trim();
    final gameDir = pdir(exe);
    final local = localAppData;
    if (exe.isEmpty || gameDir.isEmpty || local.isEmpty) return false;
    final existing = overlay.readReceipt(gameDir);
    if (existing == null || !existing.isPending) return false;
    final appDataCod4Dir = pjoin(local, 'CallofDuty4MW');
    final locks = <String>[
      RunningJobs.game('callofduty4'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
      RunningJobs.folder(library.fs.realPath(appDataCod4Dir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) return false;
    try {
      if (checkProcessState() != Cod4ProcessCheck.notRunning) return false;
      final recovered = overlay.recoverPending(
        gameDir,
        isGameRunning: () => checkProcessState() != Cod4ProcessCheck.notRunning,
      );
      if (recovered) {
        library.detectVersions(force: true);
      }
      return recovered;
    } finally {
      RunningJobs.release(library.lib, locks);
    }
  }

  /// Checks whether `iw3mp.exe` or `iw3sp.exe` is currently running.
  Cod4ProcessCheck checkProcessState() {
    final names = _runningNames();
    if (names.isEmpty && _requireNonEmptyProcesses) {
      return Cod4ProcessCheck.unavailable;
    }
    for (final raw in names) {
      var n = raw.trim().toLowerCase();
      if (n.endsWith('.exe')) {
        n = n.substring(0, n.length - 4);
      }
      if (n == 'iw3mp' || n == 'iw3sp') {
        return Cod4ProcessCheck.running;
      }
    }
    return Cod4ProcessCheck.notRunning;
  }

  /// Probes create + rename + delete in [dir] with unique filenames so protected folders (`Program Files`) fail
  /// cleanly before downloading without ever overwriting or deleting pre-existing user files.
  bool _probeWritable(String dir, {bool createIfMissing = false}) {
    final fs = library.fs;
    final token = library.newId();
    final probeA = pjoin(dir, '.rehlsw_write_probe_${token}_a');
    final probeB = pjoin(dir, '.rehlsw_write_probe_${token}_b');
    var createdA = false;
    var createdB = false;
    try {
      if (createIfMissing) {
        fs.mkdirs(dir);
      }
      if (!fs.dirExists(dir)) return false;
      if (fs.exists(probeA) || fs.exists(probeB)) return false;
      fs.writeAtomic(probeA, const <int>[0x72, 0x65]);
      createdA = true;
      fs.move(probeA, probeB);
      createdA = false;
      createdB = true;
      fs.delete(probeB);
      createdB = false;
      return true;
    } on Object {
      if (createdA && fs.exists(probeA)) {
        try {
          fs.delete(probeA);
        } on Object {
          // best-effort cleanup
        }
      }
      if (createdB && fs.exists(probeB)) {
        try {
          fs.delete(probeB);
        } on Object {
          // best-effort cleanup
        }
      }
      return false;
    }
  }

  Future<bool> _verifyStagedFile(String path, Cod4xAsset asset, Future<void> cancel) async {
    if (_verifyFile != null) {
      return _verifyFile(path, asset.sha256, asset.size, cancel);
    }
    if (unwrapLibFs(library.fs) is IoLibFs) {
      return verifyFileSha256OffThread(path, asset.sha256, expectedSize: asset.size, cancel: cancel);
    }
    final bytes = library.fs.read(path, max: 16 * 1024 * 1024);
    if (bytes == null || bytes.length != asset.size) return false;
    return sha256Hex(bytes) == asset.sha256;
  }

  /// Runs the full verified CoD4X download, SHA-256 verification, backup, and atomic overlay commit.
  Future<Cod4xInstallOutcome> install(LibraryEntry entry, JobState job) async {
    job
      ..host = 'github.com/callofduty4x'
      ..hostUrl = 'https://github.com/callofduty4x/CoD4x_Client_pub/releases/tag/$cod4xPinnedVersion'
      ..hostLabel = 'OFFICIAL RELEASE';

    if (!isWindows) {
      const msg = '1-click CoD4X installation is available on Windows only. Visit cod4x.ovh for manual setup.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod4xInstallOutcome(ok: false, error: msg);
    }

    final local = localAppData;
    final exePath = entry.exePath.trim();
    final gameDir = pdir(exePath);
    final appDataCod4Dir = pjoin(local, 'CallofDuty4MW');
    if (exePath.isEmpty || gameDir.isEmpty || local.isEmpty) {
      const msg = 'Call of Duty 4 folder or LocalAppData is not available.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod4xInstallOutcome(ok: false, error: msg);
    }

    final locks = <String>[
      RunningJobs.game('callofduty4'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
      RunningJobs.folder(library.fs.realPath(appDataCod4Dir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) {
      const msg = 'Another Call of Duty 4 installation or update is already running.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod4xInstallOutcome(ok: false, error: msg);
    }

    final stageDir = pjoin(pjoin(pjoin(library.lib.folder, 'cod4x'), 'stage'), library.newId());
    try {
      job.step('Checking Call of Duty 4 installation...', 0.02);
      final proc = checkProcessState();
      if (proc == Cod4ProcessCheck.running) {
        const msg = 'Close Call of Duty 4 before installing CoD4X.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod4xInstallOutcome(ok: false, error: msg);
      }
      if (proc == Cod4ProcessCheck.unavailable) {
        const msg = 'Could not verify running processes. Close Call of Duty 4 and try again.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod4xInstallOutcome(ok: false, error: msg);
      }

      // Recover any interrupted prior transaction under the lock before inspecting.
      final ov = overlay;
      if (ov.recoverPending(gameDir, isGameRunning: () => checkProcessState() != Cod4ProcessCheck.notRunning)) {
        job.say('Recovered an interrupted CoD4X transaction.');
      }

      final check = ov.inspectTarget(exePath, localAppData: local);
      if (check.status == Cod4xTargetStatus.alreadyInstalled) {
        job
          ..say('CoD4X is already installed.')
          ..finish(text: 'CoD4X is already installed.');
        library.detectVersions(force: true);
        return Cod4xInstallOutcome(ok: true, receipt: ov.readReceipt(gameDir));
      }
      if (!check.canInstall) {
        job
          ..say(check.reason, error: true)
          ..finish(problem: check.reason);
        return Cod4xInstallOutcome(ok: false, error: check.reason);
      }

      // Probe writability BEFORE downloading any files.
      if (!_probeWritable(gameDir)) {
        const msg =
            'This Call of Duty 4 folder is write-protected. Move the game to a writable folder or install CoD4X manually from cod4x.ovh.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod4xInstallOutcome(ok: false, protectedFolder: true, error: msg);
      }
      if (!_probeWritable(appDataCod4Dir, createIfMissing: true) || !_probeWritable(library.lib.folder, createIfMissing: true)) {
        const msg = 'Could not write to LocalAppData\\CallofDuty4MW or the reHLSW data folder.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod4xInstallOutcome(ok: false, error: msg);
      }

      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod4xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      final metaFs = unwrapLibFs(library.fs);
      metaFs.mkdirs(stageDir);

      final needed = check.assetsNeeded;
      final totalBytes = needed.fold<int>(0, (s, a) => s + a.size);
      var completedBytes = 0;
      final stagedById = <String, String>{};

      for (final asset in needed) {
        if (job.cancelled) {
          job.finish(problem: 'Cancelled.');
          return const Cod4xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
        }
        final stagedPath = pjoin(stageDir, '${asset.id}_${asset.fileName}');
        job
          ..say('Downloading ${asset.fileName} (${asset.repo} ${asset.tag})...')
          ..step(
            'Downloading ${asset.fileName}...',
            totalBytes > 0 ? 0.05 + 0.55 * (completedBytes / totalBytes) : 0.30,
          );
        await fetchToFile(
          downloader,
          asset.toReleaseAsset(),
          metaFs,
          stagedPath,
          streams: 1,
          cancel: job.onCancel,
          progress: (got) {
            final cur = completedBytes + got;
            final frac = totalBytes > 0 ? (0.05 + 0.55 * (cur / totalBytes)).clamp(0.05, 0.60) : 0.30;
            job.step('Downloading ${asset.fileName}...', frac, detail: '${formatSize(cur)} / ${formatSize(totalBytes)}');
          },
        );
        if (job.cancelled) {
          job.finish(problem: 'Cancelled.');
          return const Cod4xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
        }
        job.step('Verifying ${asset.fileName}...', 0.62);
        final okHash = await _verifyStagedFile(stagedPath, asset, job.onCancel);
        if (!okHash) {
          final msg = 'SHA-256 verification failed for ${asset.fileName}.';
          job
            ..say(msg, error: true)
            ..finish(problem: msg);
          return Cod4xInstallOutcome(ok: false, error: msg);
        }
        completedBytes += asset.size;
        stagedById[asset.id] = stagedPath;
        job.say('Verified ${asset.fileName} (SHA-256 ok).');
      }

      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod4xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      // Yield a microtask so UI paints verification state before atomic commit, then re-check cancel.
      await Future<void>.delayed(Duration.zero);
      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod4xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      final commit = ov.commitStaged(
        exePath: exePath,
        localAppData: local,
        stagedById: stagedById,
        isGameRunning: () => checkProcessState() != Cod4ProcessCheck.notRunning,
        onProgress: (step, frac) {
          job
            ..say(step)
            ..step(step, frac);
        },
      );
      if (!commit.ok) {
        final msg = commit.rolledBack
            ? 'CoD4X installation failed and was rolled back: ${commit.error}'
            : 'CoD4X installation failed: ${commit.error}';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return Cod4xInstallOutcome(ok: false, error: msg);
      }

      library.detectVersions(force: true);
      library.touched();
      job
        ..say('CoD4X $cod4xPinnedVersion installed cleanly.')
        ..finish(text: 'CoD4X installed.');
      return Cod4xInstallOutcome(ok: true, receipt: commit.receipt);
    } on DownloadRefused catch (e) {
      final cancelled = e.kind == DownloadFailureKind.cancelled || e.message == 'Cancelled.';
      job
        ..say(e.message, error: !cancelled)
        ..finish(problem: e.message);
      return Cod4xInstallOutcome(ok: false, cancelled: cancelled, error: e.message);
    } on Object catch (e) {
      final msg = plainReason(e);
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return Cod4xInstallOutcome(ok: false, error: msg);
    } finally {
      try {
        final metaFs = unwrapLibFs(library.fs);
        if (metaFs.dirExists(stageDir)) {
          metaFs.deleteTree(stageDir);
        }
      } on Object {
        // best-effort staging cleanup
      }
      RunningJobs.release(library.lib, locks);
    }
  }

  /// Reversibly removes CoD4X from [entry] under the same dual-root locks and process checks.
  Future<Cod4xUninstallResult> uninstall(LibraryEntry entry) async {
    if (!isWindows) {
      return const Cod4xUninstallResult(ok: false, error: 'CoD4X removal is available on Windows only.');
    }
    final local = localAppData;
    final exePath = entry.exePath.trim();
    final gameDir = pdir(exePath);
    final appDataCod4Dir = pjoin(local, 'CallofDuty4MW');
    if (exePath.isEmpty || gameDir.isEmpty || local.isEmpty) {
      return const Cod4xUninstallResult(ok: false, error: 'Call of Duty 4 folder or LocalAppData is not available.');
    }

    final locks = <String>[
      RunningJobs.game('callofduty4'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
      RunningJobs.folder(library.fs.realPath(appDataCod4Dir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) {
      return const Cod4xUninstallResult(ok: false, error: 'Another Call of Duty 4 operation is already running.');
    }
    try {
      final proc = checkProcessState();
      if (proc == Cod4ProcessCheck.running) {
        return const Cod4xUninstallResult(ok: false, error: 'Close Call of Duty 4 before removing CoD4X.');
      }
      if (proc == Cod4ProcessCheck.unavailable) {
        return const Cod4xUninstallResult(ok: false, error: 'Could not verify running processes. Close Call of Duty 4 and try again.');
      }
      // Pass all library CoD4 folders; overlay.uninstall skips any folder matching gameDir by canonical path.
      final otherDirs = <String>[
        for (final e in library.lib.entries)
          if (e.gameKey == 'callofduty4' && e.exePath.trim().isNotEmpty) pdir(e.exePath.trim()),
      ];
      final res = overlay.uninstall(
        gameDir: gameDir,
        localAppData: local,
        otherCod4GameDirs: otherDirs,
        isGameRunning: () => checkProcessState() != Cod4ProcessCheck.notRunning,
      );
      if (res.ok) {
        library.detectVersions(force: true);
        library.touched();
      }
      return res;
    } on Object catch (e) {
      return Cod4xUninstallResult(ok: false, error: plainReason(e));
    } finally {
      RunningJobs.release(library.lib, locks);
    }
  }

  /// Restores the backed-up original `iw3mp.exe` after explicit user confirmation.
  Future<String?> restoreIw3mp(LibraryEntry entry, {required String backupPath, required String expectedSha256}) async {
    if (!isWindows) return 'CoD4X restore is available on Windows only.';
    final exePath = entry.exePath.trim();
    final gameDir = pdir(exePath);
    if (exePath.isEmpty || gameDir.isEmpty) return 'Invalid Call of Duty 4 executable path.';
    final locks = <String>[
      RunningJobs.game('callofduty4'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) {
      return 'Another Call of Duty 4 operation is already running.';
    }
    try {
      final proc = checkProcessState();
      if (proc != Cod4ProcessCheck.notRunning) {
        return proc == Cod4ProcessCheck.running
            ? 'Close Call of Duty 4 before restoring iw3mp.exe.'
            : 'Could not verify running processes. Close Call of Duty 4 and try again.';
      }
      final err = overlay.restoreIw3mpBackup(
        exePath: exePath,
        backupPath: backupPath,
        expectedSha256: expectedSha256,
        isGameRunning: () => checkProcessState() != Cod4ProcessCheck.notRunning,
      );
      if (err == null) {
        library.detectVersions(force: true);
        library.touched();
      }
      return err;
    } on Object catch (e) {
      return plainReason(e);
    } finally {
      RunningJobs.release(library.lib, locks);
    }
  }
}
