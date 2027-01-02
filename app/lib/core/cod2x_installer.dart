import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show IoLibFs, lanInflate, verifyFileSha256OffThread;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'desktop.dart';
import 'install.dart';
import 'library.dart';

/// Process-state classification for Call of Duty 2 before modifying overlay files.
enum Cod2ProcessCheck {
  /// Confirmed that neither `CoD2MP_s` nor `CoD2SP_s` is running.
  notRunning,

  /// Call of Duty 2 is currently running.
  running,

  /// Process enumeration returned empty/failed; refuse writes safely.
  unavailable,
}

/// Outcome of a CoD2x install run.
class Cod2xInstallOutcome {
  const Cod2xInstallOutcome({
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
  final Cod2xReceipt? receipt;
}

/// Windows-only opt-in 1-click CoD2x v1.4.6.8 overlay installer and reversible uninstaller.
/// Reuses [Downloader], [fetchToFile], [verifyFileSha256OffThread], [RunningJobs], and [JobState].
class Cod2xInstaller {
  Cod2xInstaller({
    required this.library,
    Downloader? downloader,
    bool? isWindows,
    Set<String> Function()? runningNames,
    bool? requireNonEmptyProcesses,
    ReleaseAsset? releaseAsset,
    int? expectedMssSize,
    String? expectedMssSha256,
    String? expectedOrigMilesSha256,
    BoundedInflate? inflate,
    Cod2xAtomicWrite? writeFile,
    Future<bool> Function(String path, String sha256, int size, Future<void> cancel)? verifyFile,
  })  : downloader = downloader ?? library.downloader,
        isWindows = isWindows ?? Platform.isWindows,
        _runningNames = runningNames ?? DesktopPlatform.current.runningNames,
        _requireNonEmptyProcesses = requireNonEmptyProcesses ?? (isWindows ?? Platform.isWindows),
        _releaseAsset = releaseAsset ?? cod2xReleaseAsset(),
        _expectedMssSize = expectedMssSize ?? cod2xPinnedMssSize,
        _expectedMssSha256 = expectedMssSha256 ?? cod2xPinnedMssSha256,
        _expectedOrigMilesSha256 = expectedOrigMilesSha256 ?? cod2StockMilesSha256,
        _inflate = inflate ?? lanInflate,
        _writeFile = writeFile,
        _verifyFile = verifyFile;

  final AppLibrary library;
  final Downloader downloader;
  final bool isWindows;
  final Set<String> Function() _runningNames;
  final bool _requireNonEmptyProcesses;
  final ReleaseAsset _releaseAsset;
  final int _expectedMssSize;
  final String _expectedMssSha256;
  final String _expectedOrigMilesSha256;
  final BoundedInflate _inflate;
  final Cod2xAtomicWrite? _writeFile;
  final Future<bool> Function(String path, String sha256, int size, Future<void> cancel)? _verifyFile;

  Cod2xOverlay get overlay => Cod2xOverlay(
        library.fs,
        dataDir: library.lib.folder,
        writeFile: _writeFile,
        expectedMssSize: _expectedMssSize,
        expectedMssSha256: _expectedMssSha256,
        expectedOrigMilesSha256: _expectedOrigMilesSha256,
        sourceUrl: _releaseAsset.url,
      );

  /// Evaluates whether [entry] can install or uninstall CoD2x.
  Cod2xTargetCheck inspectEntry(LibraryEntry entry) {
    if (!isWindows) {
      return const Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedUnsupportedExe,
        reason: '1-click CoD2x installation is available on Windows only. Visit github.com/callofduty2x/CoD2x for manual setup.',
      );
    }
    return overlay.inspectTarget(entry.exePath);
  }

  /// Reads the persisted reHLSW receipt for [entry], or null when not installed by reHLSW.
  Cod2xReceipt? receiptFor(LibraryEntry entry) {
    final exe = entry.exePath.trim();
    if (exe.isEmpty) return null;
    final dir = pdir(exe);
    if (dir.isEmpty) return null;
    return overlay.readReceipt(dir);
  }

  /// Recovers any pending transaction for [entry] under locks when Call of Duty 2 is confirmed not running.
  bool recoverIfNeeded(LibraryEntry entry) {
    if (!isWindows) return false;
    try {
      final exe = entry.exePath.trim();
      final gameDir = pdir(exe);
      if (exe.isEmpty || gameDir.isEmpty) return false;
      final existing = overlay.readReceipt(gameDir);
      if (existing == null || !existing.isPending) return false;
      final locks = <String>[
        RunningJobs.game('callofduty2'),
        RunningJobs.folder(library.fs.realPath(gameDir)),
      ];
      if (!RunningJobs.take(library.lib, locks)) return false;
      try {
        if (checkProcessState() != Cod2ProcessCheck.notRunning) return false;
        final recovered = overlay.recoverPending(
          gameDir,
          isGameRunning: () => checkProcessState() != Cod2ProcessCheck.notRunning,
        );
        if (recovered) {
          library.detectVersions(force: true);
        }
        return recovered;
      } finally {
        RunningJobs.release(library.lib, locks);
      }
    } on Object {
      return false;
    }
  }

  /// Checks whether `CoD2MP_s.exe` or `CoD2SP_s.exe` is currently running.
  Cod2ProcessCheck checkProcessState() {
    final names = _runningNames();
    if (names.isEmpty && _requireNonEmptyProcesses) {
      return Cod2ProcessCheck.unavailable;
    }
    for (final raw in names) {
      var n = raw.trim().toLowerCase();
      if (n.endsWith('.exe')) {
        n = n.substring(0, n.length - 4);
      }
      if (n == 'cod2mp_s' || n == 'cod2sp_s') {
        return Cod2ProcessCheck.running;
      }
    }
    return Cod2ProcessCheck.notRunning;
  }

  /// Probes create + rename + delete in [dir] with unique filenames so protected folders fail cleanly before downloading.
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

  Future<bool> _verifyStagedFile(String path, String expectedSha256, int expectedSize, Future<void> cancel) async {
    if (_verifyFile != null) {
      return _verifyFile(path, expectedSha256, expectedSize, cancel);
    }
    if (unwrapLibFs(library.fs) is IoLibFs) {
      return verifyFileSha256OffThread(path, expectedSha256, expectedSize: expectedSize, cancel: cancel);
    }
    final bytes = library.fs.read(path, max: 16 * 1024 * 1024);
    if (bytes == null || bytes.length != expectedSize) return false;
    return sha256Hex(bytes) == expectedSha256;
  }

  /// Runs the full verified CoD2x download, zip SHA-256 check, selective `mss32.dll` extraction, backup, and commit.
  Future<Cod2xInstallOutcome> install(LibraryEntry entry, JobState job) async {
    job
      ..host = 'github.com/callofduty2x'
      ..hostUrl = cod2xTagPageUrl
      ..hostLabel = 'OFFICIAL RELEASE';

    if (!isWindows) {
      const msg = '1-click CoD2x installation is available on Windows only. Visit github.com/callofduty2x/CoD2x for manual setup.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod2xInstallOutcome(ok: false, error: msg);
    }

    final exePath = entry.exePath.trim();
    final gameDir = pdir(exePath);
    if (exePath.isEmpty || gameDir.isEmpty) {
      const msg = 'Call of Duty 2 folder is not available.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod2xInstallOutcome(ok: false, error: msg);
    }

    final locks = <String>[
      RunningJobs.game('callofduty2'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) {
      const msg = 'Another Call of Duty 2 installation or update is already running.';
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return const Cod2xInstallOutcome(ok: false, error: msg);
    }

    final stageDir = pjoin(pjoin(pjoin(library.lib.folder, 'cod2x'), 'stage'), library.newId());
    try {
      job.step('Checking Call of Duty 2 installation...', 0.02);
      final proc = checkProcessState();
      if (proc == Cod2ProcessCheck.running) {
        const msg = 'Close Call of Duty 2 before installing CoD2x.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod2xInstallOutcome(ok: false, error: msg);
      }
      if (proc == Cod2ProcessCheck.unavailable) {
        const msg = 'Could not verify running processes. Close Call of Duty 2 and try again.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod2xInstallOutcome(ok: false, error: msg);
      }

      final ov = overlay;
      if (ov.recoverPending(gameDir, isGameRunning: () => checkProcessState() != Cod2ProcessCheck.notRunning)) {
        job.say('Recovered an interrupted CoD2x transaction.');
      }

      final check = ov.inspectTarget(exePath);
      if (check.status == Cod2xTargetStatus.alreadyInstalled) {
        job
          ..say('CoD2x is already installed.')
          ..finish(text: 'CoD2x is already installed.');
        library.detectVersions(force: true);
        return Cod2xInstallOutcome(ok: true, receipt: ov.readReceipt(gameDir));
      }
      if (!check.canInstall) {
        job
          ..say(check.reason, error: true)
          ..finish(problem: check.reason);
        return Cod2xInstallOutcome(ok: false, error: check.reason);
      }

      if (!_probeWritable(gameDir)) {
        const msg =
            'This Call of Duty 2 folder is write-protected. Move the game to a writable folder or install CoD2x manually from GitHub.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod2xInstallOutcome(ok: false, protectedFolder: true, error: msg);
      }
      if (!_probeWritable(library.lib.folder, createIfMissing: true)) {
        const msg = 'Could not write to the reHLSW data folder.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod2xInstallOutcome(ok: false, error: msg);
      }

      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod2xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      final metaFs = unwrapLibFs(library.fs);
      metaFs.mkdirs(stageDir);
      final stagedZip = pjoin(stageDir, _releaseAsset.name);
      final stagedMss = pjoin(stageDir, 'mss32.dll');

      job
        ..say('Downloading ${_releaseAsset.name} (callofduty2x/CoD2x ${_releaseAsset.release})...')
        ..step('Downloading ${_releaseAsset.name}...', 0.08);
      await fetchToFile(
        downloader,
        _releaseAsset,
        metaFs,
        stagedZip,
        streams: 1,
        cancel: job.onCancel,
        progress: (got) {
          final frac = _releaseAsset.size > 0 ? (0.08 + 0.50 * (got / _releaseAsset.size)).clamp(0.08, 0.58) : 0.30;
          job.step('Downloading ${_releaseAsset.name}...', frac, detail: '${formatSize(got)} / ${formatSize(_releaseAsset.size)}');
        },
      );
      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod2xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      job.step('Verifying ${_releaseAsset.name}...', 0.62);
      final okZip = await _verifyStagedFile(stagedZip, _releaseAsset.sha256, _releaseAsset.size, job.onCancel);
      if (!okZip) {
        final msg = 'SHA-256 verification failed for ${_releaseAsset.name}.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return Cod2xInstallOutcome(ok: false, error: msg);
      }
      job.say('Verified ${_releaseAsset.name} (SHA-256 ok).');

      job.step('Extracting mss32.dll...', 0.70);
      final zipBytes = metaFs.read(stagedZip, max: 16 * 1024 * 1024);
      if (zipBytes == null) {
        const msg = 'Could not read downloaded CoD2x archive.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return const Cod2xInstallOutcome(ok: false, error: msg);
      }
      final (mssBytes, extractErr) = extractCod2xMssFromZip(
        zipBytes,
        _inflate,
        expectedSize: _expectedMssSize,
        expectedSha256: _expectedMssSha256,
      );
      if (mssBytes == null || extractErr != null) {
        final msg = extractErr ?? 'Failed to extract mss32.dll.';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return Cod2xInstallOutcome(ok: false, error: msg);
      }
      metaFs.writeAtomic(stagedMss, mssBytes);
      job.say('Verified extracted mss32.dll (SHA-256 ok).');

      await Future<void>.delayed(Duration.zero);
      if (job.cancelled) {
        job.finish(problem: 'Cancelled.');
        return const Cod2xInstallOutcome(ok: false, cancelled: true, error: 'Cancelled.');
      }

      final commit = ov.commitStaged(
        exePath: exePath,
        stagedMssPath: stagedMss,
        isGameRunning: () => checkProcessState() != Cod2ProcessCheck.notRunning,
        onProgress: (step, frac) {
          job
            ..say(step)
            ..step(step, frac);
        },
      );
      if (!commit.ok) {
        final msg = commit.rolledBack
            ? 'CoD2x installation failed and was rolled back: ${commit.error}'
            : 'CoD2x installation failed: ${commit.error}';
        job
          ..say(msg, error: true)
          ..finish(problem: msg);
        return Cod2xInstallOutcome(ok: false, error: msg);
      }

      library.detectVersions(force: true);
      library.touched();
      job
        ..say('CoD2x $cod2xPinnedVersion installed cleanly.')
        ..finish(text: 'CoD2x installed.');
      return Cod2xInstallOutcome(ok: true, receipt: commit.receipt);
    } on DownloadRefused catch (e) {
      final cancelled = e.kind == DownloadFailureKind.cancelled || e.message == 'Cancelled.';
      job
        ..say(e.message, error: !cancelled)
        ..finish(problem: e.message);
      return Cod2xInstallOutcome(ok: false, cancelled: cancelled, error: e.message);
    } on Object catch (e) {
      final msg = plainReason(e);
      job
        ..say(msg, error: true)
        ..finish(problem: msg);
      return Cod2xInstallOutcome(ok: false, error: msg);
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

  /// Reversibly removes CoD2x from [entry] under folder locks and process checks.
  Future<Cod2xUninstallResult> uninstall(LibraryEntry entry) async {
    if (!isWindows) {
      return const Cod2xUninstallResult(ok: false, error: 'CoD2x removal is available on Windows only.');
    }
    final exePath = entry.exePath.trim();
    final gameDir = pdir(exePath);
    if (exePath.isEmpty || gameDir.isEmpty) {
      return const Cod2xUninstallResult(ok: false, error: 'Call of Duty 2 folder is not available.');
    }

    final locks = <String>[
      RunningJobs.game('callofduty2'),
      RunningJobs.folder(library.fs.realPath(gameDir)),
    ];
    if (!RunningJobs.take(library.lib, locks)) {
      return const Cod2xUninstallResult(ok: false, error: 'Another Call of Duty 2 operation is already running.');
    }
    try {
      final proc = checkProcessState();
      if (proc == Cod2ProcessCheck.running) {
        return const Cod2xUninstallResult(ok: false, error: 'Close Call of Duty 2 before removing CoD2x.');
      }
      if (proc == Cod2ProcessCheck.unavailable) {
        return const Cod2xUninstallResult(
          ok: false,
          error: 'Could not verify running processes. Close Call of Duty 2 and try again.',
        );
      }
      final res = overlay.uninstall(
        gameDir: gameDir,
        isGameRunning: () => checkProcessState() != Cod2ProcessCheck.notRunning,
      );
      if (res.ok) {
        library.detectVersions(force: true);
        library.touched();
      }
      return res;
    } on Object catch (e) {
      return Cod2xUninstallResult(ok: false, error: plainReason(e));
    } finally {
      RunningJobs.release(library.lib, locks);
    }
  }
}
