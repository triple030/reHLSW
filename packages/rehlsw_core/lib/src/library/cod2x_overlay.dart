/// Pure, injectable CoD2x overlay transaction, journal receipt, crash recovery, and reversible uninstall engine.
/// Operates strictly over [LibFs] and keeps all receipts inside reHLSW's own data directory.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/json_bounded.dart';
import '../common/sha256.dart';
import 'cod2_detection.dart';
import 'cod2x_assets.dart';
import 'library_fs.dart';

/// Strict eligibility classification for installing CoD2x on one Call of Duty 2 folder.
enum Cod2xTargetStatus {
  /// Verified Stock 1.3 + stock Miles `mss32.dll` + no `mss32_original.dll`: ready for full install.
  eligibleFull,

  /// Verified Stock 1.3 + stock Miles `mss32.dll` + identical `mss32_original.dll`: reuse existing backup.
  eligibleReuseOriginal,

  /// CoD2x `mss32.dll` and verified stock `mss32_original.dll` are already installed.
  alreadyInstalled,

  /// Stock `mss32.dll` alongside an unknown/mismatched `mss32_original.dll`: refuse overwrite.
  refusedUnknownOriginal,

  /// CoD2x `mss32.dll` without a valid stock `mss32_original.dll`: broken install, refuse overwrite.
  refusedBrokenShim,

  /// Unrecognized or missing `mss32.dll`: refuse automatic modification.
  refusedUnknownMss,

  /// Missing, legacy (`1.0`/`1.2`), or unrecognized `CoD2MP_s.exe` (strict Stock 1.3 prerequisite).
  refusedUnsupportedExe,

  /// Unsafe path (non-rooted, UNC, symlink/junction, overlapping roots, or wrong executable name).
  refusedUnsafePaths,
}

/// Classification result of inspecting a Call of Duty 2 installation before downloading or modifying files.
class Cod2xTargetCheck {
  const Cod2xTargetCheck({
    required this.status,
    required this.reason,
    this.exeKind = Cod2ExeKind.unknown,
    this.exeVersion = '',
    this.gameDir = '',
    this.origMilesSha256 = '',
  });

  final Cod2xTargetStatus status;
  final String reason;
  final Cod2ExeKind exeKind;
  final String exeVersion;
  final String gameDir;
  final String origMilesSha256;

  bool get canInstall =>
      status == Cod2xTargetStatus.eligibleFull || status == Cod2xTargetStatus.eligibleReuseOriginal;
}

/// Persistent transaction journal and ownership receipt stored inside `<dataDir>/cod2x/receipts/<installId>.json`.
class Cod2xReceipt {
  const Cod2xReceipt({
    this.schemaVersion = 1,
    required this.installId,
    required this.state,
    required this.gameDir,
    required this.exePath,
    required this.origMilesSha256,
    required this.originalPreexisted,
    required this.shimSha256,
    required this.installedVersion,
  });

  final int schemaVersion;
  final String installId;

  /// `'pending'` during transaction, `'installed'` after final verification.
  final String state;
  final String gameDir;
  final String exePath;
  final String origMilesSha256;
  final bool originalPreexisted;
  final String shimSha256;
  final String installedVersion;

  bool get isPending => state == 'pending';
  bool get isInstalled => state == 'installed';

  Cod2xReceipt copyWith({String? state}) => Cod2xReceipt(
        schemaVersion: schemaVersion,
        installId: installId,
        state: state ?? this.state,
        gameDir: gameDir,
        exePath: exePath,
        origMilesSha256: origMilesSha256,
        originalPreexisted: originalPreexisted,
        shimSha256: shimSha256,
        installedVersion: installedVersion,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'installId': installId,
        'state': state,
        'gameDir': gameDir,
        'exePath': exePath,
        'origMilesSha256': origMilesSha256,
        'originalPreexisted': originalPreexisted,
        'shimSha256': shimSha256,
        'installedVersion': installedVersion,
      };

  static Cod2xReceipt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ver = raw['schemaVersion'];
    final id = raw['installId'];
    final state = raw['state'];
    final gameDir = raw['gameDir'];
    final exePath = raw['exePath'];
    final origMiles = raw['origMilesSha256'];
    final origPre = raw['originalPreexisted'];
    final shimSha = raw['shimSha256'];
    final instVer = raw['installedVersion'];
    if (ver != 1 ||
        id is! String ||
        state is! String ||
        gameDir is! String ||
        exePath is! String ||
        origMiles is! String ||
        origPre is! bool ||
        shimSha is! String ||
        instVer is! String) {
      return null;
    }
    if (state != 'pending' && state != 'installed') return null;
    if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(id)) return null;
    if (origMiles.length != 64 || shimSha.length != 64) return null;
    return Cod2xReceipt(
      schemaVersion: ver as int,
      installId: id,
      state: state,
      gameDir: gameDir,
      exePath: exePath,
      origMilesSha256: origMiles,
      originalPreexisted: origPre,
      shimSha256: shimSha,
      installedVersion: instVer,
    );
  }
}

/// Result of committing a staged CoD2x overlay transaction.
class Cod2xCommitResult {
  const Cod2xCommitResult({
    required this.ok,
    this.error = '',
    this.receipt,
    this.rolledBack = false,
  });

  final bool ok;
  final String error;
  final Cod2xReceipt? receipt;
  final bool rolledBack;
}

/// Result of a reversible CoD2x overlay uninstall.
class Cod2xUninstallResult {
  const Cod2xUninstallResult({
    required this.ok,
    this.error = '',
    this.restoredStockMiles = false,
    this.removedOriginalBackup = false,
    this.removedUpdaterArtifacts = const <String>[],
  });

  final bool ok;
  final String error;
  final bool restoredStockMiles;
  final bool removedOriginalBackup;
  final List<String> removedUpdaterArtifacts;
}

/// Optional test/platform hook for committing a verified file byte buffer to [destPath].
typedef Cod2xAtomicWrite = void Function(String destPath, Uint8List bytes);

final RegExp _cod2xUpdaterArtifactRx = RegExp(r'^mss32_(?:new|old[0-9._-]*)\.dll$', caseSensitive: false);

/// Pure CoD2x overlay manager operating strictly over [LibFs].
class Cod2xOverlay {
  Cod2xOverlay(
    this.fs, {
    required this.dataDir,
    Cod2xAtomicWrite? writeFile,
    int? expectedMssSize,
    String? expectedMssSha256,
    String? expectedOrigMilesSha256,
    String? installedVersion,
    String? sourceUrl,
  })  : _metaFs = unwrapLibFs(fs),
        _writeFile = writeFile ?? ((path, bytes) => fs.writeAtomic(path, bytes)),
        _expectedMssSize = expectedMssSize ?? cod2xPinnedMssSize,
        _expectedMssSha256 = expectedMssSha256 ?? cod2xPinnedMssSha256,
        _expectedOrigMilesSha256 = expectedOrigMilesSha256 ?? cod2StockMilesSha256,
        _installedVersion = installedVersion ?? cod2xPinnedVersion,
        _sourceUrl = sourceUrl ?? cod2xZipUrl;

  final LibFs fs;
  final LibFs _metaFs;
  final String dataDir;
  final Cod2xAtomicWrite _writeFile;
  final int _expectedMssSize;
  final String _expectedMssSha256;
  final String _expectedOrigMilesSha256;
  final String _installedVersion;
  final String _sourceUrl;

  bool _isVerifiedStockMilesBytes(Uint8List bytes, String sha) =>
      sha == _expectedOrigMilesSha256 && isStockCod2MilesBytes(bytes);

  bool _receiptMatchesGameDir(Cod2xReceipt receipt, String gameDir) {
    if (receipt.installId != installIdFor(gameDir)) return false;
    final canonGame = pnorm(fs.realPath(gameDir));
    if (pnorm(fs.realPath(receipt.gameDir)) != canonGame) return false;
    if (pnorm(fs.realPath(pdir(receipt.exePath))) != canonGame) return false;
    if (receipt.origMilesSha256 != _expectedOrigMilesSha256) return false;
    return _validateRoots(receipt.exePath) == null;
  }

  static const int _maxManagedFileBytes = 16 * 1024 * 1024;
  static const int _maxReceiptBytes = 64 * 1024;

  String get _cod2xMetaDir => pjoin(dataDir, 'cod2x');
  String get _receiptsDir => pjoin(_cod2xMetaDir, 'receipts');

  /// Stable 16-hex identifier for one canonical CoD2 installation directory.
  String installIdFor(String gameDir) {
    final canon = pnorm(fs.realPath(gameDir));
    return sha256Hex(utf8.encode(canon)).substring(0, 16);
  }

  String receiptPathFor(String installId) => pjoin(_receiptsDir, '$installId.json');

  static bool _isSafeLocalRootPath(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.length > 1024 || s.contains('\u0000')) return false;
    if (s.startsWith(r'\\') || s.startsWith('//')) return false;
    if (!isRooted(s)) return false;
    final parts = s.replaceAll(r'\', '/').split('/');
    for (final p in parts) {
      if (p == '..' || p == '.') return false;
    }
    return true;
  }

  static bool _rootsOverlap(String a, String b) {
    final na = pnorm(a);
    final nb = pnorm(b);
    if (na.isEmpty || nb.isEmpty) return true;
    if (na == nb) return true;
    final pa = na.endsWith('/') ? na : '$na/';
    final pb = nb.endsWith('/') ? nb : '$nb/';
    return na.startsWith(pb) || nb.startsWith(pa);
  }

  bool _hasLinkOnPath(String path) {
    final raw = unwrapLibFs(fs);
    if (raw is! LinkInspectFs) return false;
    var cur = path;
    for (var depth = 0; depth < 64 && cur.isNotEmpty; depth++) {
      if (raw.isLink(cur)) return true;
      final parent = pdir(cur);
      if (parent.isEmpty || parent == cur) break;
      cur = parent;
    }
    return false;
  }

  String? _validateRoots(String exePath) {
    if (!_isSafeLocalRootPath(exePath)) return 'Call of Duty 2 path must be a local folder.';
    if (pname(exePath).toLowerCase() != 'cod2mp_s.exe') {
      return 'Expected CoD2MP_s.exe in the Call of Duty 2 folder.';
    }
    if (!_isSafeLocalRootPath(dataDir)) return 'reHLSW data folder is not valid.';

    final gameDir = pdir(exePath);
    final realGame = fs.realPath(gameDir);
    final realData = fs.realPath(dataDir);
    if (_rootsOverlap(realGame, realData)) {
      return 'Call of Duty 2 and reHLSW data folders must not overlap.';
    }
    if (_hasLinkOnPath(exePath) ||
        _hasLinkOnPath(gameDir) ||
        _hasLinkOnPath(pjoin(gameDir, 'mss32.dll')) ||
        _hasLinkOnPath(pjoin(gameDir, 'mss32_original.dll'))) {
      return 'Symbolic links or junctions in the Call of Duty 2 folder are not allowed.';
    }
    return null;
  }

  /// Strictly classifies a Call of Duty 2 installation before downloading or modifying any files.
  Cod2xTargetCheck inspectTarget(String exePath) {
    final pathErr = _validateRoots(exePath);
    if (pathErr != null) {
      return Cod2xTargetCheck(status: Cod2xTargetStatus.refusedUnsafePaths, reason: pathErr);
    }
    final gameDir = pdir(exePath);
    if (!fs.exists(exePath)) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedUnsupportedExe,
        reason: 'CoD2MP_s.exe was not found in this folder.',
        gameDir: gameDir,
      );
    }
    final (exeKind, exeVer) = inspectCod2ExeVersion(fs, exePath);
    if (exeKind != Cod2ExeKind.stock13) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedUnsupportedExe,
        reason: exeKind == Cod2ExeKind.legacy
            ? 'Call of Duty 2 version $exeVer is not supported. Install Patch 1.3 first.'
            : 'Unsupported or modified CoD2MP_s.exe binary. Automatic CoD2x installation requires Stock 1.3.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
      );
    }

    final mssPath = pjoin(gameDir, 'mss32.dll');
    final origPath = pjoin(gameDir, 'mss32_original.dll');
    final mssBytes = fs.read(mssPath, max: _maxManagedFileBytes);
    if (mssBytes == null) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedUnknownMss,
        reason: 'mss32.dll is missing or unreadable in the Call of Duty 2 folder.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
      );
    }

    final mssSha = sha256Hex(mssBytes);
    final mssIsStock = _isVerifiedStockMilesBytes(mssBytes, mssSha);
    final mssIsPinnedShim = mssBytes.length == _expectedMssSize && mssSha == _expectedMssSha256;
    final mssHasShimMarkers = !mssIsStock && inspectCod2xProxyBytes(mssBytes).$1;

    final origExists = fs.exists(origPath);
    final origBytes = origExists ? fs.read(origPath, max: 2 * 1024 * 1024) : null;
    final origSha = origBytes == null ? '' : sha256Hex(origBytes);
    final origIsStock = origBytes != null && _isVerifiedStockMilesBytes(origBytes, origSha);

    if (mssIsStock && !origExists) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.eligibleFull,
        reason: 'Ready to install CoD2x.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        origMilesSha256: mssSha,
      );
    }
    if (mssIsStock && origExists && origSha == mssSha) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.eligibleReuseOriginal,
        reason: 'Ready to install CoD2x (reusing existing stock mss32_original.dll).',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        origMilesSha256: mssSha,
      );
    }
    if (mssIsStock && origExists) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedUnknownOriginal,
        reason: 'mss32_original.dll already exists and does not match stock mss32.dll. Install CoD2x manually.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
      );
    }
    if ((mssIsPinnedShim || mssHasShimMarkers) && !origIsStock) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.refusedBrokenShim,
        reason: 'CoD2x mss32.dll is present without a valid stock mss32_original.dll backup. Restore stock mss32.dll first.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
      );
    }
    if ((mssIsPinnedShim || mssHasShimMarkers) && origIsStock) {
      return Cod2xTargetCheck(
        status: Cod2xTargetStatus.alreadyInstalled,
        reason: 'CoD2x is already installed.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        origMilesSha256: origSha,
      );
    }
    return Cod2xTargetCheck(
      status: Cod2xTargetStatus.refusedUnknownMss,
      reason: 'Unrecognized mss32.dll in the Call of Duty 2 folder. Install CoD2x manually from GitHub.',
      exeKind: exeKind,
      exeVersion: exeVer,
      gameDir: gameDir,
    );
  }

  /// Reads the persisted receipt for [gameDir], or null when absent/unreadable.
  Cod2xReceipt? readReceipt(String gameDir) {
    final id = installIdFor(gameDir);
    final b = _metaFs.read(receiptPathFor(id), max: _maxReceiptBytes);
    if (b == null || b.isEmpty) return null;
    try {
      final parsed = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: _maxReceiptBytes, maxDepth: 5);
      return Cod2xReceipt.fromJson(parsed);
    } on Object {
      return null;
    }
  }

  void _writeReceipt(Cod2xReceipt receipt) {
    _metaFs.mkdirs(_receiptsDir);
    const enc = JsonEncoder.withIndent('  ');
    _metaFs.writeAtomic(receiptPathFor(receipt.installId), utf8.encode(enc.convert(receipt.toJson())));
  }

  /// Commits verified staged CoD2x `mss32.dll` bytes onto [exePath]'s game directory.
  /// Any error during commit rolls back cleanly, restoring stock `mss32.dll` first.
  Cod2xCommitResult commitStaged({
    required String exePath,
    required String stagedMssPath,
    bool Function()? isGameRunning,
    void Function(String step, double fraction)? onProgress,
  }) {
    final check = inspectTarget(exePath);
    if (!check.canInstall) {
      return Cod2xCommitResult(ok: false, error: check.reason);
    }
    if (isGameRunning?.call() == true) {
      return const Cod2xCommitResult(ok: false, error: 'Close Call of Duty 2 before installing CoD2x.');
    }

    final stagedBytes = _metaFs.read(stagedMssPath, max: _maxManagedFileBytes);
    if (stagedBytes == null || stagedBytes.length != _expectedMssSize || sha256Hex(stagedBytes) != _expectedMssSha256) {
      return const Cod2xCommitResult(ok: false, error: 'SHA-256 verification failed for mss32.dll.');
    }

    final gameDir = check.gameDir;
    final installId = installIdFor(gameDir);
    final mssPath = pjoin(gameDir, 'mss32.dll');
    final origPath = pjoin(gameDir, 'mss32_original.dll');
    final origPreexisted = check.status == Cod2xTargetStatus.eligibleReuseOriginal;

    final stockMssBytes = fs.read(mssPath, max: 2 * 1024 * 1024);
    if (stockMssBytes == null || sha256Hex(stockMssBytes) != check.origMilesSha256) {
      return const Cod2xCommitResult(ok: false, error: 'Stock mss32.dll changed before installation started.');
    }

    final pendingReceipt = Cod2xReceipt(
      installId: installId,
      state: 'pending',
      gameDir: gameDir,
      exePath: exePath,
      origMilesSha256: check.origMilesSha256,
      originalPreexisted: origPreexisted,
      shimSha256: _expectedMssSha256,
      installedVersion: _installedVersion,
    );

    try {
      // 1. Write pending journal receipt in reHLSW data folder.
      _writeReceipt(pendingReceipt);

      // 2. Copy (never bare-rename) stock mss32.dll -> mss32_original.dll and verify SHA-256.
      if (!origPreexisted) {
        onProgress?.call('Backing up stock mss32.dll to mss32_original.dll...', 0.80);
        _writeFile(origPath, stockMssBytes);
        final verifyOrig = fs.read(origPath, max: 2 * 1024 * 1024);
        if (verifyOrig == null || sha256Hex(verifyOrig) != check.origMilesSha256) {
          throw StateError('mss32_original.dll backup verification failed.');
        }
      }

      // 3. Final process check right before atomic proxy commit.
      if (isGameRunning?.call() == true) {
        throw StateError('Call of Duty 2 was started during installation.');
      }

      // 4. Commit verified CoD2x mss32.dll atomically.
      onProgress?.call('Installing CoD2x mss32.dll...', 0.92);
      _writeFile(mssPath, stagedBytes);
      fs.markDownloaded(mssPath, hostUrl: _sourceUrl);
      final verifyShim = fs.read(mssPath, max: _maxManagedFileBytes);
      if (verifyShim == null || verifyShim.length != _expectedMssSize || sha256Hex(verifyShim) != _expectedMssSha256) {
        throw StateError('Verification failed after writing CoD2x mss32.dll.');
      }

      // 5. Finalize receipt to installed.
      final installed = pendingReceipt.copyWith(state: 'installed');
      _writeReceipt(installed);
      onProgress?.call('CoD2x installed.', 1.0);
      return Cod2xCommitResult(ok: true, receipt: installed);
    } on Object catch (e) {
      final rolledBack = _rollbackPending(pendingReceipt, stockMssBytes: stockMssBytes);
      return Cod2xCommitResult(ok: false, error: '$e', rolledBack: rolledBack);
    }
  }

  bool _rollbackPending(Cod2xReceipt receipt, {Uint8List? stockMssBytes}) {
    var clean = true;
    final mssPath = pjoin(receipt.gameDir, 'mss32.dll');
    final origPath = pjoin(receipt.gameDir, 'mss32_original.dll');

    for (final tmp in <String>['$mssPath.tmp', '$origPath.tmp']) {
      if (fs.exists(tmp)) {
        try {
          fs.delete(tmp);
        } on Object {
          clean = false;
        }
      }
    }

    // 1. Restore stock mss32.dll first, never overwriting an unrecognized or unreadable existing file.
    final mssExists = fs.exists(mssPath);
    final curMss = mssExists ? fs.read(mssPath, max: _maxManagedFileBytes) : null;
    final curMssSha = curMss == null ? '' : sha256Hex(curMss);
    final mssIsStock = curMss != null && curMssSha == receipt.origMilesSha256;
    if (!mssIsStock) {
      final safeToReplace =
          !mssExists || (curMss != null && (curMssSha == receipt.shimSha256 || inspectCod2xProxyBytes(curMss).$1));
      final source = stockMssBytes ?? fs.read(origPath, max: 2 * 1024 * 1024);
      if (safeToReplace && source != null && sha256Hex(source) == receipt.origMilesSha256) {
        try {
          fs.writeAtomic(mssPath, source);
        } on Object {
          clean = false;
        }
      } else {
        clean = false;
      }
    }

    // 2. Remove mss32_original.dll ONLY if we created it, it still matches our backup hash, AND stock mss32.dll is confirmed restored.
    final afterMss = fs.read(mssPath, max: 2 * 1024 * 1024);
    final mssConfirmedStock = afterMss != null && sha256Hex(afterMss) == receipt.origMilesSha256;
    if (!receipt.originalPreexisted && fs.exists(origPath)) {
      final origNow = fs.read(origPath, max: 2 * 1024 * 1024);
      final origMatchesBackup = origNow != null && sha256Hex(origNow) == receipt.origMilesSha256;
      if (mssConfirmedStock && origMatchesBackup) {
        try {
          fs.delete(origPath);
        } on Object {
          clean = false;
        }
      } else {
        clean = false;
      }
    }

    // 3. Delete pending receipt only when rollback succeeded cleanly.
    if (clean) {
      final rp = receiptPathFor(receipt.installId);
      if (_metaFs.exists(rp)) {
        try {
          _metaFs.delete(rp);
        } on Object {
          clean = false;
        }
      }
    }
    return clean;
  }

  /// Recovers any `pending` receipt for [gameDir]: promotes to `installed` if intact, otherwise rolls back cleanly.
  bool recoverPending(String gameDir, {bool Function()? isGameRunning}) {
    try {
      final receipt = readReceipt(gameDir);
      if (receipt == null || !receipt.isPending) return false;
      if (!_receiptMatchesGameDir(receipt, gameDir)) return false;
      if (isGameRunning?.call() == true) return false;

      final mssPath = pjoin(receipt.gameDir, 'mss32.dll');
      final origPath = pjoin(receipt.gameDir, 'mss32_original.dll');
      final mssBytes = fs.read(mssPath, max: _maxManagedFileBytes);
      final origBytes = fs.read(origPath, max: 2 * 1024 * 1024);
      final shimIntact = mssBytes != null &&
          (sha256Hex(mssBytes) == receipt.shimSha256 || inspectCod2xProxyBytes(mssBytes).$1);
      final origIntact = origBytes != null && sha256Hex(origBytes) == receipt.origMilesSha256;
      if (shimIntact && origIntact) {
        _writeReceipt(receipt.copyWith(state: 'installed'));
        return true;
      }
      return _rollbackPending(receipt);
    } on Object {
      return false;
    }
  }

  /// Reversibly removes CoD2x from [gameDir], restoring stock `mss32_original.dll` -> `mss32.dll` and cleaning
  /// recognized CoD2x updater artifacts (`mss32_new.dll`, `mss32_old*.dll`).
  Cod2xUninstallResult uninstall({
    required String gameDir,
    bool Function()? isGameRunning,
  }) {
    if (!_isSafeLocalRootPath(gameDir)) {
      return const Cod2xUninstallResult(ok: false, error: 'Invalid Call of Duty 2 folder path.');
    }
    if (isGameRunning?.call() == true) {
      return const Cod2xUninstallResult(ok: false, error: 'Close Call of Duty 2 before removing CoD2x.');
    }
    var receipt = readReceipt(gameDir);
    if (receipt == null) {
      return const Cod2xUninstallResult(
        ok: false,
        error: 'No reHLSW CoD2x installation receipt found for this folder. Remove CoD2x manually.',
      );
    }
    if (receipt.isPending) {
      recoverPending(gameDir, isGameRunning: isGameRunning);
      receipt = readReceipt(gameDir);
      if (receipt == null) {
        return const Cod2xUninstallResult(
          ok: false,
          error: 'An interrupted CoD2x installation was rolled back. No installed CoD2x receipt remains.',
        );
      }
      if (receipt.isPending) {
        return const Cod2xUninstallResult(
          ok: false,
          error: 'An interrupted CoD2x installation could not be recovered automatically.',
        );
      }
    }
    final pathErr = _validateRoots(receipt.exePath);
    if (pathErr != null) {
      return Cod2xUninstallResult(ok: false, error: pathErr);
    }
    if (!_receiptMatchesGameDir(receipt, gameDir)) {
      return const Cod2xUninstallResult(
        ok: false,
        error: 'CoD2x installation receipt does not match this Call of Duty 2 folder.',
      );
    }

    try {
      final mssPath = pjoin(gameDir, 'mss32.dll');
      final origPath = pjoin(gameDir, 'mss32_original.dll');
      final mssBytes = fs.read(mssPath, max: _maxManagedFileBytes);
      final origBytes = fs.read(origPath, max: 2 * 1024 * 1024);
      final mssSha = mssBytes == null ? '' : sha256Hex(mssBytes);
      final origSha = origBytes == null ? '' : sha256Hex(origBytes);

      var restoredStock = false;
      var removedOriginal = false;

      if (mssSha == receipt.origMilesSha256) {
        // Stock mss32.dll was already restored (e.g. Steam verify): clean up mss32_original.dll if we created it.
        if (origBytes != null && origSha == receipt.origMilesSha256 && !receipt.originalPreexisted) {
          fs.delete(origPath);
          removedOriginal = true;
        }
      } else {
        // Recognize pinned OR auto-updated CoD2x mss32.dll before touching it.
        final recognizedShim = mssBytes != null &&
            (mssSha == receipt.shimSha256 || inspectCod2xProxyBytes(mssBytes).$1);
        if (!recognizedShim) {
          return const Cod2xUninstallResult(
            ok: false,
            error: 'mss32.dll is not a recognized CoD2x library. Automatic removal stopped to protect your files.',
          );
        }
        if (origBytes == null || origSha != receipt.origMilesSha256) {
          return const Cod2xUninstallResult(
            ok: false,
            error: 'mss32_original.dll is missing or does not match the recorded stock Miles backup.',
          );
        }
        // Restore stock mss32.dll atomically, verify SHA-256, then remove mss32_original.dll.
        _writeFile(mssPath, origBytes);
        final afterMss = fs.read(mssPath, max: 2 * 1024 * 1024);
        if (afterMss == null || sha256Hex(afterMss) != receipt.origMilesSha256) {
          return const Cod2xUninstallResult(ok: false, error: 'Failed to verify restored stock mss32.dll.');
        }
        restoredStock = true;
        if (!receipt.originalPreexisted) {
          fs.delete(origPath);
          removedOriginal = true;
        }
      }

      // Clean recognized CoD2x auto-updater artifacts (mss32_new.dll / mss32_old*.dll) only when they are CoD2x DLLs.
      final removedArtifacts = <String>[];
      for (final name in fs.files(gameDir)) {
        if (!_cod2xUpdaterArtifactRx.hasMatch(name)) continue;
        final artifactPath = pjoin(gameDir, name);
        if (_hasLinkOnPath(artifactPath)) continue;
        final ab = fs.read(artifactPath, max: _maxManagedFileBytes);
        if (ab != null && inspectCod2xProxyBytes(ab).$1) {
          try {
            fs.delete(artifactPath);
            removedArtifacts.add(name);
          } on Object {
            // best-effort artifact cleanup
          }
        }
      }

      final rp = receiptPathFor(receipt.installId);
      if (_metaFs.exists(rp)) {
        _metaFs.delete(rp);
      }

      return Cod2xUninstallResult(
        ok: true,
        restoredStockMiles: restoredStock,
        removedOriginalBackup: removedOriginal,
        removedUpdaterArtifacts: removedArtifacts,
      );
    } on Object catch (e) {
      return Cod2xUninstallResult(ok: false, error: 'Failed to remove CoD2x: $e');
    }
  }
}
