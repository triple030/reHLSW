/// Pure, injectable CoD4X 21.8 overlay transaction, journal receipt, crash recovery, and reversible uninstall engine.
/// Never writes `.rehlsw-game` or `.bak` into the user's commercial CoD4 folder or `%LOCALAPPDATA%\CallofDuty4MW`.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/json_bounded.dart';
import '../common/sha256.dart';
import 'cod4_detection.dart';
import 'cod4x_assets.dart';
import 'library_download.dart' show safeRelative;
import 'library_fs.dart';

/// Strict eligibility classification for installing or repairing CoD4X on one target folder.
enum Cod4xTargetStatus {
  /// Verified stock Miles `mss32.dll` and no `miles32.dll`: ready for full install.
  eligibleFull,

  /// Verified stock Miles `mss32.dll` plus identical `miles32.dll` (e.g. after Steam verify): reuse `miles32.dll`.
  eligibleReuseMiles,

  /// Valid CoD4X shim `mss32.dll` and stock `miles32.dll`, plus working AppData payload.
  alreadyInstalled,

  /// Valid CoD4X shim `mss32.dll` and stock `miles32.dll`, but missing required AppData payload files.
  repairAppData,

  /// Stock `mss32.dll` alongside an unknown/mismatched `miles32.dll`: refuse automatic install.
  refusedUnknownMiles,

  /// CoD4X shim `mss32.dll` with missing or non-stock `miles32.dll`: broken install, refuse overwrite.
  refusedBrokenShim,

  /// Unrecognized or legacy `mss32.dll`: refuse automatic install.
  refusedUnknownMss,

  /// Missing or unsupported `iw3mp.exe` (not Retail 1.7 or Steam 1.8).
  refusedUnsupportedExe,

  /// Unsafe path (non-rooted, UNC, symlink/junction, overlapping roots, or wrong executable name).
  refusedUnsafePaths,
}

/// Classification result of inspecting a candidate CoD4 target folder for CoD4X overlay operations.
class Cod4xTargetCheck {
  const Cod4xTargetCheck({
    required this.status,
    required this.reason,
    this.exeKind = Cod4ExeKind.unknown,
    this.exeVersion = '',
    this.gameDir = '',
    this.appDataCod4Dir = '',
    this.origMilesSha256 = '',
    this.preserveExistingAppData = false,
    this.assetsNeeded = const <Cod4xAsset>[],
  });

  final Cod4xTargetStatus status;
  final String reason;
  final Cod4ExeKind exeKind;
  final String exeVersion;
  final String gameDir;
  final String appDataCod4Dir;
  final String origMilesSha256;

  /// True when an equal or newer working CoD4X 21.x payload already exists in `%LOCALAPPDATA%\CallofDuty4MW`.
  final bool preserveExistingAppData;

  /// Subset of [cod4xPinnedAssets] that must be downloaded and staged for this target.
  final List<Cod4xAsset> assetsNeeded;

  bool get canInstall =>
      status == Cod4xTargetStatus.eligibleFull ||
      status == Cod4xTargetStatus.eligibleReuseMiles ||
      status == Cod4xTargetStatus.repairAppData;
}

/// Per-file ownership entry stored inside a [Cod4xReceipt].
class Cod4xTrackedFile {
  const Cod4xTrackedFile({
    required this.id,
    required this.relativePath,
    required this.sha256,
    required this.createdByRehlsw,
    this.backupPath = '',
    this.origSha256 = '',
  });

  final String id;
  final String relativePath;
  final String sha256;
  final bool createdByRehlsw;

  /// Optional on-disk backup path inside reHLSW's data dir for pre-existing AppData files overwritten during commit.
  /// Used only for crash-safe rollback if the pending transaction fails or crashes; deleted once committed.
  final String backupPath;
  final String origSha256;

  Cod4xTrackedFile withoutBackup() => Cod4xTrackedFile(
        id: id,
        relativePath: relativePath,
        sha256: sha256,
        createdByRehlsw: createdByRehlsw,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'relativePath': relativePath,
        'sha256': sha256,
        'createdByRehlsw': createdByRehlsw,
        if (backupPath.isNotEmpty) 'backupPath': backupPath,
        if (origSha256.isNotEmpty) 'origSha256': origSha256,
      };

  static Cod4xTrackedFile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final rel = raw['relativePath'];
    final sha = raw['sha256'];
    final created = raw['createdByRehlsw'];
    final backupPath = raw['backupPath'];
    final origSha = raw['origSha256'];
    if (id is! String || rel is! String || sha is! String || created is! bool) return null;
    if (backupPath != null && backupPath is! String) return null;
    if (origSha != null && (origSha is! String || (origSha.isNotEmpty && origSha.length != 64))) return null;
    if (id.isEmpty || !safeRelative(rel) || sha.length != 64) return null;
    return Cod4xTrackedFile(
      id: id,
      relativePath: rel,
      sha256: sha,
      createdByRehlsw: created,
      backupPath: (backupPath as String?) ?? '',
      origSha256: (origSha as String?) ?? '',
    );
  }
}

/// Persistent transaction journal and ownership receipt stored inside reHLSW's own data folder.
class Cod4xReceipt {
  const Cod4xReceipt({
    this.schemaVersion = 1,
    required this.installId,
    required this.state,
    required this.gameDir,
    required this.appDataCod4Dir,
    required this.exePath,
    required this.origIw3mpSha256,
    required this.iw3mpBackupPath,
    required this.origMilesSha256,
    required this.milesPreexisted,
    this.shimPreexisted = false,
    required this.shimSha256,
    required this.appDataFiles,
  });

  final int schemaVersion;
  final String installId;

  /// `'pending'` during transaction, `'installed'` after final verification.
  final String state;

  final String gameDir;
  final String appDataCod4Dir;
  final String exePath;
  final String origIw3mpSha256;
  final String iw3mpBackupPath;
  final String origMilesSha256;
  final bool milesPreexisted;

  /// True when a valid CoD4X shim already existed before this transaction (AppData repair).
  /// Rollback must never remove or replace a pre-existing shim.
  final bool shimPreexisted;
  final String shimSha256;
  final List<Cod4xTrackedFile> appDataFiles;

  bool get isPending => state == 'pending';
  bool get isInstalled => state == 'installed';

  Cod4xReceipt copyWith({
    String? state,
    List<Cod4xTrackedFile>? appDataFiles,
  }) =>
      Cod4xReceipt(
        schemaVersion: schemaVersion,
        installId: installId,
        state: state ?? this.state,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
        exePath: exePath,
        origIw3mpSha256: origIw3mpSha256,
        iw3mpBackupPath: iw3mpBackupPath,
        origMilesSha256: origMilesSha256,
        milesPreexisted: milesPreexisted,
        shimPreexisted: shimPreexisted,
        shimSha256: shimSha256,
        appDataFiles: appDataFiles ?? this.appDataFiles,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'installId': installId,
        'state': state,
        'gameDir': gameDir,
        'appDataCod4Dir': appDataCod4Dir,
        'exePath': exePath,
        'origIw3mpSha256': origIw3mpSha256,
        'iw3mpBackupPath': iw3mpBackupPath,
        'origMilesSha256': origMilesSha256,
        'milesPreexisted': milesPreexisted,
        if (shimPreexisted) 'shimPreexisted': true,
        'shimSha256': shimSha256,
        'appDataFiles': <Object?>[for (final f in appDataFiles) f.toJson()],
      };

  static Cod4xReceipt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ver = raw['schemaVersion'];
    final id = raw['installId'];
    final state = raw['state'];
    final gameDir = raw['gameDir'];
    final appDataDir = raw['appDataCod4Dir'];
    final exePath = raw['exePath'];
    final origIw3mp = raw['origIw3mpSha256'];
    final backupPath = raw['iw3mpBackupPath'];
    final origMiles = raw['origMilesSha256'];
    final milesPre = raw['milesPreexisted'];
    final shimPre = raw['shimPreexisted'];
    final shimSha = raw['shimSha256'];
    final filesRaw = raw['appDataFiles'];
    if (ver != 1 ||
        id is! String ||
        state is! String ||
        gameDir is! String ||
        appDataDir is! String ||
        exePath is! String ||
        origIw3mp is! String ||
        backupPath is! String ||
        origMiles is! String ||
        milesPre is! bool ||
        (shimPre != null && shimPre is! bool) ||
        shimSha is! String ||
        filesRaw is! List) {
      return null;
    }
    if (state != 'pending' && state != 'installed') return null;
    if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(id)) return null;
    final files = <Cod4xTrackedFile>[];
    for (final item in filesRaw.take(32)) {
      final parsed = Cod4xTrackedFile.fromJson(item);
      if (parsed == null) return null;
      files.add(parsed);
    }
    return Cod4xReceipt(
      schemaVersion: ver as int,
      installId: id,
      state: state,
      gameDir: gameDir,
      appDataCod4Dir: appDataDir,
      exePath: exePath,
      origIw3mpSha256: origIw3mp,
      iw3mpBackupPath: backupPath,
      origMilesSha256: origMiles,
      milesPreexisted: milesPre,
      shimPreexisted: (shimPre as bool?) ?? false,
      shimSha256: shimSha,
      appDataFiles: files,
    );
  }
}

/// Result of committing a staged CoD4X overlay transaction.
class Cod4xCommitResult {
  const Cod4xCommitResult({
    required this.ok,
    this.error = '',
    this.receipt,
    this.rolledBack = false,
  });

  final bool ok;
  final String error;
  final Cod4xReceipt? receipt;
  final bool rolledBack;
}

/// Result of a reversible CoD4X overlay uninstall.
class Cod4xUninstallResult {
  const Cod4xUninstallResult({
    required this.ok,
    this.error = '',
    this.restoredStockMiles = false,
    this.removedMilesBackup = false,
    this.removedAppDataFiles = const <String>[],
    this.keptAppDataFiles = const <String>[],
    this.sharedAppDataPreserved = false,
    this.iw3mpModified = false,
    this.iw3mpBackupPath = '',
    this.origIw3mpSha256 = '',
  });

  final bool ok;
  final String error;
  final bool restoredStockMiles;
  final bool removedMilesBackup;
  final List<String> removedAppDataFiles;
  final List<String> keptAppDataFiles;
  final bool sharedAppDataPreserved;
  final bool iw3mpModified;
  final String iw3mpBackupPath;
  final String origIw3mpSha256;
}

/// Optional test/platform hook for committing a verified file byte buffer to [destPath].
typedef Cod4xAtomicWrite = void Function(String destPath, Uint8List bytes);

/// Pure CoD4X overlay manager operating strictly over [LibFs].
class Cod4xOverlay {
  Cod4xOverlay(
    this.fs, {
    required this.dataDir,
    Cod4xAtomicWrite? writeFile,
    List<Cod4xAsset>? assets,
  })  : _metaFs = unwrapLibFs(fs),
        _writeFile = writeFile ?? ((path, bytes) => fs.writeAtomic(path, bytes)),
        _assets = assets ?? cod4xPinnedAssets;

  final LibFs fs;
  final LibFs _metaFs;
  final String dataDir;
  final Cod4xAtomicWrite _writeFile;
  final List<Cod4xAsset> _assets;

  Cod4xAsset get _shimAsset => _assets.firstWhere((a) => a.root == Cod4xAssetRoot.gameDir);
  List<Cod4xAsset> get _appDataAssets => _assets.where((a) => a.root == Cod4xAssetRoot.appData).toList(growable: false);

  static const int _maxManagedFileBytes = 16 * 1024 * 1024;
  static const int _maxReceiptBytes = 128 * 1024;

  String get _cod4xMetaDir => pjoin(dataDir, 'cod4x');
  String get _receiptsDir => pjoin(_cod4xMetaDir, 'receipts');
  String get _backupsDir => pjoin(_cod4xMetaDir, 'backups');
  String get _sharedOwnershipFile => pjoin(_cod4xMetaDir, 'shared_appdata.json');

  /// Stable 16-hex identifier for one canonical CoD4 installation directory.
  String installIdFor(String gameDir) {
    final canon = pnorm(fs.realPath(gameDir));
    return sha256Hex(utf8.encode(canon)).substring(0, 16);
  }

  String receiptPathFor(String installId) => pjoin(_receiptsDir, '$installId.json');

  String iw3mpBackupPathFor(String installId) => pjoin(pjoin(_backupsDir, installId), 'iw3mp.exe');

  /// True when [raw] is a local rooted path (not UNC, not empty, no NUL/traversal).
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

  /// Checks [path] and every ancestor directory up to the root for symlinks/junctions when supported by [LinkInspectFs].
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

  /// Validates game dir, `%LOCALAPPDATA%\CallofDuty4MW`, and reHLSW data dir for safety, non-overlap, and link absence.
  String? _validateRoots(String exePath, String localAppData) {
    if (!_isSafeLocalRootPath(exePath)) return 'Call of Duty 4 path must be a local folder.';
    if (pname(exePath).toLowerCase() != 'iw3mp.exe') return 'Expected iw3mp.exe in the Call of Duty 4 folder.';
    if (!_isSafeLocalRootPath(localAppData)) return 'LocalAppData folder is not available.';
    if (!_isSafeLocalRootPath(dataDir)) return 'reHLSW data folder is not valid.';

    final gameDir = pdir(exePath);
    final appDataCod4Dir = pjoin(localAppData, 'CallofDuty4MW');
    final realGame = fs.realPath(gameDir);
    final realAppData = fs.realPath(appDataCod4Dir);
    final realData = fs.realPath(dataDir);

    if (_rootsOverlap(realGame, realAppData) || _rootsOverlap(realGame, realData) || _rootsOverlap(realAppData, realData)) {
      return 'Call of Duty 4, LocalAppData, and reHLSW data folders must not overlap.';
    }
    if (_hasLinkOnPath(exePath) ||
        _hasLinkOnPath(gameDir) ||
        _hasLinkOnPath(pjoin(gameDir, 'mss32.dll')) ||
        _hasLinkOnPath(pjoin(gameDir, 'miles32.dll')) ||
        _hasLinkOnPath(localAppData) ||
        _hasLinkOnPath(appDataCod4Dir) ||
        _hasLinkOnPath(pjoin(appDataCod4Dir, 'bin')) ||
        _hasLinkOnPath(pjoin(pjoin(appDataCod4Dir, 'bin'), 'cod4x_021')) ||
        _hasLinkOnPath(pjoin(appDataCod4Dir, 'main')) ||
        _hasLinkOnPath(pjoin(appDataCod4Dir, 'zone'))) {
      return 'Symbolic links or junctions in the Call of Duty 4 or LocalAppData folders are not allowed.';
    }
    final raw = unwrapLibFs(fs);
    if (raw is LinkInspectFs) {
      if (fs.dirExists(appDataCod4Dir)) {
        for (final sub in const <String>['bin', 'main', 'zone']) {
          final subPath = pjoin(appDataCod4Dir, sub);
          if (fs.dirExists(subPath) && raw.hasLinks(subPath)) {
            return 'Symbolic links or junctions inside LocalAppData\\CallofDuty4MW are not allowed.';
          }
        }
      }
    }
    return null;
  }

  /// True when [bytes] is a verified stock Miles Sound System DLL (known retail 1.7 SHA-256 or clean Miles PE32 without CoD4X shim markers).
  static bool isStockMilesBytes(Uint8List bytes) {
    if (bytes.length < 64 || bytes.length > 2 * 1024 * 1024) return false;
    if (sha256Hex(bytes) == cod4StockMilesSha256) return true;
    // Check DOS MZ + PE signature.
    if (bytes[0] != 0x4D || bytes[1] != 0x5A) return false;
    final peOff = bytes[0x3C] | (bytes[0x3D] << 8) | (bytes[0x3E] << 16) | (bytes[0x3F] << 24);
    if (peOff < 64 || peOff + 24 > bytes.length) return false;
    if (bytes[peOff] != 0x50 || bytes[peOff + 1] != 0x45 || bytes[peOff + 2] != 0 || bytes[peOff + 3] != 0) {
      return false;
    }
    final text = latin1.decode(bytes);
    const shimMarkers = <String>['StartLauncher', 'get_mss32_version', "Couldn't find CoD4x launcher DLL", 'cod4x_'];
    if (shimMarkers.any(text.contains)) return false;
    return text.contains('Miles Sound System') || text.contains('AIL_startup');
  }

  /// Compares two dotted version strings like `'21.9'` vs `'21.8'`.
  static int _compareDotVersion(String a, String b) {
    final pa = a.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final pb = b.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// True when `%LOCALAPPDATA%\CallofDuty4MW` already has an intact newer CoD4X 21.x+ installation that must not be downgraded.
  bool _hasNewerWorkingAppData(String localAppData) {
    final app = inspectCod4AppData(fs, localAppData);
    if (!app.hasLauncher) return false;
    if (app.maxProtocol > cod4xPinnedProtocol) return true;
    if (app.maxProtocol == cod4xPinnedProtocol &&
        app.version.isNotEmpty &&
        _compareDotVersion(app.version, cod4xPinnedVersion) > 0) {
      return true;
    }
    return false;
  }

  /// Strictly classifies a Call of Duty 4 installation before downloading or writing any files.
  Cod4xTargetCheck inspectTarget(String exePath, {required String localAppData}) {
    final pathErr = _validateRoots(exePath, localAppData);
    if (pathErr != null) {
      return Cod4xTargetCheck(status: Cod4xTargetStatus.refusedUnsafePaths, reason: pathErr);
    }
    final gameDir = pdir(exePath);
    final appDataCod4Dir = pjoin(localAppData, 'CallofDuty4MW');
    if (!fs.exists(exePath)) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedUnsupportedExe,
        reason: 'iw3mp.exe was not found in this folder.',
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
      );
    }
    final (exeKind, exeVer) = inspectCod4ExeVersion(fs, exePath);
    if (exeKind != Cod4ExeKind.retail17 && exeKind != Cod4ExeKind.steam18) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedUnsupportedExe,
        reason: exeKind == Cod4ExeKind.legacy
            ? 'Call of Duty 4 version $exeVer is not supported. Update to 1.7 first.'
            : 'Unsupported or modified iw3mp.exe binary. Automatic CoD4X installation requires Stock 1.7 or Steam 1.8.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
      );
    }

    final mssPath = pjoin(gameDir, 'mss32.dll');
    final milesPath = pjoin(gameDir, 'miles32.dll');
    final mssBytes = fs.read(mssPath, max: 4 * 1024 * 1024);
    if (mssBytes == null) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedUnknownMss,
        reason: 'mss32.dll is missing or unreadable in the Call of Duty 4 folder.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
      );
    }
    final mssSha = sha256Hex(mssBytes);
    final mssIsStock = isStockMilesBytes(mssBytes);
    final mssIsPinnedShim = mssSha == _shimAsset.sha256;
    final mssHasShimMarkers = !mssIsStock && hasCod4xShimMarkers(fs, mssPath);

    final milesExists = fs.exists(milesPath);
    final milesBytes = milesExists ? fs.read(milesPath, max: 4 * 1024 * 1024) : null;
    final milesSha = milesBytes == null ? '' : sha256Hex(milesBytes);
    final milesIsStock = milesBytes != null && isStockMilesBytes(milesBytes);

    final preserveNewer = _hasNewerWorkingAppData(localAppData);
    List<Cod4xAsset> missingAppDataAssets() {
      if (preserveNewer) return const <Cod4xAsset>[];
      final needed = <Cod4xAsset>[];
      for (final a in _appDataAssets) {
        final dest = pjoin(appDataCod4Dir, a.relativePath);
        final cur = fs.read(dest, max: _maxManagedFileBytes);
        if (cur == null || cur.length != a.size || sha256Hex(cur) != a.sha256) {
          needed.add(a);
        }
      }
      return needed;
    }

    if (mssIsStock && !milesExists) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.eligibleFull,
        reason: 'Ready to install CoD4X.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
        origMilesSha256: mssSha,
        preserveExistingAppData: preserveNewer,
        assetsNeeded: <Cod4xAsset>[_shimAsset, ...missingAppDataAssets()],
      );
    }
    if (mssIsStock && milesExists && milesSha == mssSha) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.eligibleReuseMiles,
        reason: 'Ready to install CoD4X (reusing existing stock miles32.dll).',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
        origMilesSha256: mssSha,
        preserveExistingAppData: preserveNewer,
        assetsNeeded: <Cod4xAsset>[_shimAsset, ...missingAppDataAssets()],
      );
    }
    if (mssIsStock && milesExists) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedUnknownMiles,
        reason: 'miles32.dll already exists and does not match stock mss32.dll. Install CoD4X manually from cod4x.ovh.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
      );
    }
    if ((mssIsPinnedShim || mssHasShimMarkers) && !milesIsStock) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.refusedBrokenShim,
        reason: 'CoD4X mss32.dll shim is present without a valid stock miles32.dll backup. Restore stock mss32.dll first.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
      );
    }
    if (mssIsPinnedShim && milesIsStock) {
      final missing = missingAppDataAssets();
      if (missing.isEmpty) {
        return Cod4xTargetCheck(
          status: Cod4xTargetStatus.alreadyInstalled,
          reason: 'CoD4X is already installed.',
          exeKind: exeKind,
          exeVersion: exeVer,
          gameDir: gameDir,
          appDataCod4Dir: appDataCod4Dir,
          origMilesSha256: milesSha,
          preserveExistingAppData: preserveNewer,
        );
      }
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.repairAppData,
        reason: 'CoD4X shim is present, but LocalAppData files are missing.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
        origMilesSha256: milesSha,
        preserveExistingAppData: preserveNewer,
        assetsNeeded: missing,
      );
    }
    if (mssHasShimMarkers && milesIsStock) {
      return Cod4xTargetCheck(
        status: Cod4xTargetStatus.alreadyInstalled,
        reason: 'An existing CoD4X installation was detected.',
        exeKind: exeKind,
        exeVersion: exeVer,
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4Dir,
        origMilesSha256: milesSha,
        preserveExistingAppData: preserveNewer,
      );
    }
    return Cod4xTargetCheck(
      status: Cod4xTargetStatus.refusedUnknownMss,
      reason: 'Unrecognized mss32.dll in the Call of Duty 4 folder. Install CoD4X manually from cod4x.ovh.',
      exeKind: exeKind,
      exeVersion: exeVer,
      gameDir: gameDir,
      appDataCod4Dir: appDataCod4Dir,
    );
  }

  /// Reads the persisted receipt for [gameDir], or null when none exists or it is unreadable.
  Cod4xReceipt? readReceipt(String gameDir) {
    final id = installIdFor(gameDir);
    return _readReceiptByPath(receiptPathFor(id));
  }

  Cod4xReceipt? _readReceiptByPath(String path) {
    final b = _metaFs.read(path, max: _maxReceiptBytes);
    if (b == null || b.isEmpty) return null;
    try {
      final parsed = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: _maxReceiptBytes, maxDepth: 6);
      return Cod4xReceipt.fromJson(parsed);
    } on Object {
      return null;
    }
  }

  void _writeReceipt(Cod4xReceipt receipt) {
    _metaFs.mkdirs(_receiptsDir);
    const enc = JsonEncoder.withIndent('  ');
    _metaFs.writeAtomic(receiptPathFor(receipt.installId), utf8.encode(enc.convert(receipt.toJson())));
  }

  List<Cod4xTrackedFile> _readSharedOwnership() {
    final b = _metaFs.read(_sharedOwnershipFile, max: _maxReceiptBytes);
    if (b == null || b.isEmpty) return const <Cod4xTrackedFile>[];
    try {
      final parsed = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: _maxReceiptBytes, maxDepth: 5);
      if (parsed is! List) return const <Cod4xTrackedFile>[];
      return <Cod4xTrackedFile>[
        for (final item in parsed.take(32))
          if (Cod4xTrackedFile.fromJson(item) case final f?) f,
      ];
    } on Object {
      return const <Cod4xTrackedFile>[];
    }
  }

  void _writeSharedOwnership(List<Cod4xTrackedFile> files) {
    if (files.isEmpty) {
      if (_metaFs.exists(_sharedOwnershipFile)) {
        _metaFs.delete(_sharedOwnershipFile);
      }
      return;
    }
    _metaFs.mkdirs(_cod4xMetaDir);
    const enc = JsonEncoder.withIndent('  ');
    _metaFs.writeAtomic(_sharedOwnershipFile, utf8.encode(enc.convert([for (final f in files) f.toJson()])));
  }

  /// Commits verified staged assets ([stagedById]: `asset.id -> stagedFilePath`) onto [exePath] + [localAppData].
  /// Any error during commit triggers an idempotent reverse rollback restoring stock `mss32.dll` and deleting newly created files.
  Cod4xCommitResult commitStaged({
    required String exePath,
    required String localAppData,
    required Map<String, String> stagedById,
    bool Function()? isGameRunning,
    void Function(String step, double fraction)? onProgress,
  }) {
    final check = inspectTarget(exePath, localAppData: localAppData);
    if (!check.canInstall) {
      return Cod4xCommitResult(ok: false, error: check.reason);
    }
    if (isGameRunning?.call() == true) {
      return const Cod4xCommitResult(ok: false, error: 'Close Call of Duty 4 before installing CoD4X.');
    }

    // 1. Read and SHA-256 verify every required staged file before writing a single byte.
    final verifiedBytes = <String, Uint8List>{};
    for (final asset in check.assetsNeeded) {
      if (!isValidCod4xAsset(asset)) {
        return Cod4xCommitResult(ok: false, error: 'Invalid CoD4X asset definition: ${asset.fileName}.');
      }
      final stagedPath = stagedById[asset.id];
      if (stagedPath == null || !fs.exists(stagedPath)) {
        return Cod4xCommitResult(ok: false, error: 'Missing staged file for ${asset.fileName}.');
      }
      final bytes = fs.read(stagedPath, max: _maxManagedFileBytes);
      if (bytes == null || bytes.length != asset.size || sha256Hex(bytes) != asset.sha256) {
        return Cod4xCommitResult(ok: false, error: 'SHA-256 verification failed for ${asset.fileName}.');
      }
      verifiedBytes[asset.id] = bytes;
    }

    final gameDir = check.gameDir;
    final appDataCod4Dir = check.appDataCod4Dir;
    final installId = installIdFor(gameDir);
    final iw3mpBytes = fs.read(exePath, max: _maxManagedFileBytes);
    if (iw3mpBytes == null || iw3mpBytes.isEmpty) {
      return const Cod4xCommitResult(ok: false, error: 'Could not read iw3mp.exe.');
    }
    final origIw3mpSha = sha256Hex(iw3mpBytes);
    final backupPath = iw3mpBackupPathFor(installId);
    final appDataBackupDir = pjoin(pdir(backupPath), 'appdata');
    final needShim = check.status == Cod4xTargetStatus.eligibleFull || check.status == Cod4xTargetStatus.eligibleReuseMiles;
    final shimPreexisted = check.status == Cod4xTargetStatus.repairAppData;
    final milesPreexisted = check.status == Cod4xTargetStatus.eligibleReuseMiles || check.status == Cod4xTargetStatus.repairAppData;

    // Record preexisting AppData file states BEFORE writing, persisting on-disk backups inside reHLSW dataDir
    // so crash recovery can restore overwritten files even across a process crash.
    final trackedAppData = <Cod4xTrackedFile>[];
    final previousAppDataBytes = <String, Uint8List>{};
    for (final asset in _appDataAssets) {
      final dest = pjoin(appDataCod4Dir, asset.relativePath);
      final existed = fs.exists(dest);
      final oldBytes = existed ? fs.read(dest, max: _maxManagedFileBytes) : null;
      if (verifiedBytes.containsKey(asset.id)) {
        var prevBackupPath = '';
        var prevOrigSha = '';
        if (existed) {
          if (oldBytes == null) {
            return Cod4xCommitResult(
              ok: false,
              error: 'Could not read existing ${asset.fileName} for backup before updating.',
            );
          }
          previousAppDataBytes[asset.id] = oldBytes;
          prevOrigSha = sha256Hex(oldBytes);
          prevBackupPath = pjoin(appDataBackupDir, '${asset.id}.orig');
        }
        trackedAppData.add(Cod4xTrackedFile(
          id: asset.id,
          relativePath: asset.relativePath,
          sha256: asset.sha256,
          createdByRehlsw: !existed,
          backupPath: prevBackupPath,
          origSha256: prevOrigSha,
        ));
      } else if (oldBytes != null && sha256Hex(oldBytes) == asset.sha256) {
        trackedAppData.add(Cod4xTrackedFile(
          id: asset.id,
          relativePath: asset.relativePath,
          sha256: asset.sha256,
          createdByRehlsw: false,
        ));
      }
    }

    final pendingReceipt = Cod4xReceipt(
      installId: installId,
      state: 'pending',
      gameDir: gameDir,
      appDataCod4Dir: appDataCod4Dir,
      exePath: exePath,
      origIw3mpSha256: origIw3mpSha,
      iw3mpBackupPath: backupPath,
      origMilesSha256: check.origMilesSha256,
      milesPreexisted: milesPreexisted,
      shimPreexisted: shimPreexisted,
      shimSha256: _shimAsset.sha256,
      appDataFiles: trackedAppData,
    );

    final mssPath = pjoin(gameDir, 'mss32.dll');
    final milesPath = pjoin(gameDir, 'miles32.dll');
    final stockMssBytes = needShim ? fs.read(mssPath, max: 4 * 1024 * 1024) : null;
    if (needShim && (stockMssBytes == null || sha256Hex(stockMssBytes) != check.origMilesSha256)) {
      return const Cod4xCommitResult(ok: false, error: 'Stock mss32.dll changed before installation started.');
    }

    try {
      // 2. Persist on-disk backups of any pre-existing AppData files we are about to overwrite BEFORE journaling/writing.
      if (previousAppDataBytes.isNotEmpty) {
        _metaFs.mkdirs(appDataBackupDir);
        for (final tracked in trackedAppData) {
          final prev = previousAppDataBytes[tracked.id];
          if (prev == null || tracked.backupPath.isEmpty) continue;
          _metaFs.writeAtomic(tracked.backupPath, prev);
          final verifyPrev = _metaFs.read(tracked.backupPath, max: _maxManagedFileBytes);
          if (verifyPrev == null || sha256Hex(verifyPrev) != tracked.origSha256) {
            throw StateError('Pre-existing ${tracked.relativePath} backup verification failed.');
          }
        }
      }

      // 3. Persist pending journal receipt in reHLSW data folder.
      _writeReceipt(pendingReceipt);

      // 4. Back up iw3mp.exe into reHLSW data folder (never inside the game dir) and verify its SHA-256.
      onProgress?.call('Backing up iw3mp.exe...', 0.72);
      _metaFs.mkdirs(pdir(backupPath));
      _metaFs.writeAtomic(backupPath, iw3mpBytes);
      final verifyBackup = _metaFs.read(backupPath, max: _maxManagedFileBytes);
      if (verifyBackup == null || sha256Hex(verifyBackup) != origIw3mpSha) {
        throw StateError('iw3mp.exe backup verification failed.');
      }

      // 5. Commit AppData payload files first (inert until shim is active).
      onProgress?.call('Installing CoD4X files...', 0.80);
      for (final asset in _appDataAssets) {
        final bytes = verifiedBytes[asset.id];
        if (bytes == null) continue;
        final dest = pjoin(appDataCod4Dir, asset.relativePath);
        fs.mkdirs(pdir(dest));
        _writeFile(dest, bytes);
        if (asset.isDll) {
          fs.markDownloaded(dest, hostUrl: asset.url);
        }
        final checkWritten = fs.read(dest, max: _maxManagedFileBytes);
        if (checkWritten == null || checkWritten.length != asset.size || sha256Hex(checkWritten) != asset.sha256) {
          throw StateError('Verification failed after writing ${asset.fileName}.');
        }
      }

      // 6. Copy (never bare-rename) stock mss32.dll -> miles32.dll and verify SHA-256.
      if (check.status == Cod4xTargetStatus.eligibleFull) {
        onProgress?.call('Backing up stock mss32.dll to miles32.dll...', 0.90);
        _writeFile(milesPath, stockMssBytes!);
        final checkMiles = fs.read(milesPath, max: 4 * 1024 * 1024);
        if (checkMiles == null || sha256Hex(checkMiles) != check.origMilesSha256) {
          throw StateError('miles32.dll backup verification failed.');
        }
      }

      // 7. Final process check right before atomic shim commit.
      if (isGameRunning?.call() == true) {
        throw StateError('Call of Duty 4 was started during installation.');
      }

      // 8. Commit verified CoD4X mss32.dll shim last.
      if (needShim) {
        onProgress?.call('Installing CoD4X mss32.dll shim...', 0.95);
        final shimBytes = verifiedBytes[_shimAsset.id]!;
        _writeFile(mssPath, shimBytes);
        fs.markDownloaded(mssPath, hostUrl: _shimAsset.url);
        final checkShim = fs.read(mssPath, max: 4 * 1024 * 1024);
        if (checkShim == null || checkShim.length != _shimAsset.size || sha256Hex(checkShim) != _shimAsset.sha256) {
          throw StateError('Verification failed after writing CoD4X mss32.dll shim.');
        }
      }

      // 9. Finalize receipt to installed (strip transient pre-commit AppData backup paths) and clean up temp backups.
      final installed = pendingReceipt.copyWith(
        state: 'installed',
        appDataFiles: <Cod4xTrackedFile>[for (final f in trackedAppData) f.withoutBackup()],
      );
      _writeReceipt(installed);
      _cleanupAppDataBackups(pendingReceipt);
      onProgress?.call('CoD4X installed.', 1.0);
      return Cod4xCommitResult(ok: true, receipt: installed);
    } on Object catch (e) {
      final rolledBack = _rollbackPending(
        pendingReceipt,
        stockMssBytes: stockMssBytes,
        previousAppDataBytes: previousAppDataBytes,
      );
      return Cod4xCommitResult(ok: false, error: '$e', rolledBack: rolledBack);
    }
  }

  void _cleanupAppDataBackups(Cod4xReceipt receipt) {
    final dirs = <String>{};
    for (final f in receipt.appDataFiles) {
      if (f.backupPath.isEmpty) continue;
      if (_metaFs.exists(f.backupPath)) {
        try {
          _metaFs.delete(f.backupPath);
        } on Object {
          // best-effort cleanup
        }
      }
      final d = pdir(f.backupPath);
      if (d.isNotEmpty) dirs.add(d);
    }
    for (final d in dirs) {
      if (_metaFs.dirExists(d)) {
        try {
          _metaFs.deleteTree(d);
        } on Object {
          // best-effort cleanup
        }
      }
    }
  }

  /// Idempotent reverse rollback of a pending transaction: restores stock `mss32.dll` first (only when the shim did
  /// not already exist before this transaction), removes newly created `miles32.dll` only after stock `mss32.dll` is
  /// confirmed intact, restores overwritten AppData files from memory or on-disk backups, removes newly created AppData
  /// files, and cleans `.tmp`.
  bool _rollbackPending(
    Cod4xReceipt receipt, {
    Uint8List? stockMssBytes,
    Map<String, Uint8List> previousAppDataBytes = const <String, Uint8List>{},
  }) {
    var clean = true;
    final mssPath = pjoin(receipt.gameDir, 'mss32.dll');
    final milesPath = pjoin(receipt.gameDir, 'miles32.dll');

    // Clean stray .tmp files in gameDir if any exist from an interrupted writeAtomic.
    for (final tmp in <String>['$mssPath.tmp', '$milesPath.tmp']) {
      if (fs.exists(tmp)) {
        try {
          fs.delete(tmp);
        } on Object {
          clean = false;
        }
      }
    }

    // 1. Only touch mss32.dll / miles32.dll when this transaction was installing the shim (never on repairAppData).
    if (!receipt.shimPreexisted) {
      final curMss = fs.read(mssPath, max: 4 * 1024 * 1024);
      final mssIsStock = curMss != null && sha256Hex(curMss) == receipt.origMilesSha256;
      if (!mssIsStock) {
        final source = stockMssBytes ?? fs.read(milesPath, max: 4 * 1024 * 1024);
        if (source != null && sha256Hex(source) == receipt.origMilesSha256) {
          try {
            fs.writeAtomic(mssPath, source);
          } on Object {
            clean = false;
          }
        } else {
          clean = false;
        }
      }

      // 2. Remove miles32.dll ONLY if we created it AND mss32.dll is confirmed restored to origMilesSha256.
      final afterMss = fs.read(mssPath, max: 4 * 1024 * 1024);
      final mssConfirmedStock = afterMss != null && sha256Hex(afterMss) == receipt.origMilesSha256;
      if (!receipt.milesPreexisted && fs.exists(milesPath)) {
        if (mssConfirmedStock) {
          try {
            fs.delete(milesPath);
          } on Object {
            clean = false;
          }
        } else {
          clean = false;
        }
      }
    }

    // 3. Restore overwritten AppData files (from memory or crash-safe on-disk backup) or delete newly created ones.
    for (final tracked in receipt.appDataFiles.reversed) {
      final dest = pjoin(receipt.appDataCod4Dir, tracked.relativePath);
      final tmp = '$dest.tmp';
      if (fs.exists(tmp)) {
        try {
          fs.delete(tmp);
        } on Object {
          clean = false;
        }
      }
      var prev = previousAppDataBytes[tracked.id];
      if (prev == null && tracked.backupPath.isNotEmpty && _metaFs.exists(tracked.backupPath)) {
        final diskPrev = _metaFs.read(tracked.backupPath, max: _maxManagedFileBytes);
        if (diskPrev != null && (tracked.origSha256.isEmpty || sha256Hex(diskPrev) == tracked.origSha256)) {
          prev = diskPrev;
        }
      }
      if (prev != null) {
        try {
          fs.mkdirs(pdir(dest));
          fs.writeAtomic(dest, prev);
        } on Object {
          clean = false;
        }
      } else if (tracked.backupPath.isNotEmpty) {
        // Expected backup to restore an overwritten pre-existing file, but it could not be read.
        clean = false;
      } else if (tracked.createdByRehlsw && fs.exists(dest)) {
        final cur = fs.read(dest, max: _maxManagedFileBytes);
        if (cur != null && sha256Hex(cur) == tracked.sha256) {
          try {
            fs.delete(dest);
          } on Object {
            clean = false;
          }
        }
      }
    }

    // 4. Clean transient AppData backup files and delete pending receipt only if rollback succeeded cleanly.
    if (clean) {
      _cleanupAppDataBackups(receipt);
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

  /// Recovers any `pending` receipt for [gameDir]: promotes to `installed` if all files are already intact,
  /// otherwise rolls back cleanly. Returns true when recovery was performed.
  bool recoverPending(String gameDir, {bool Function()? isGameRunning}) {
    final receipt = readReceipt(gameDir);
    if (receipt == null || !receipt.isPending) return false;
    if (isGameRunning?.call() == true) return false;

    final mssPath = pjoin(receipt.gameDir, 'mss32.dll');
    final milesPath = pjoin(receipt.gameDir, 'miles32.dll');
    final mssBytes = fs.read(mssPath, max: 4 * 1024 * 1024);
    final milesBytes = fs.read(milesPath, max: 4 * 1024 * 1024);
    final shimIntact = mssBytes != null &&
        (sha256Hex(mssBytes) == receipt.shimSha256 || (receipt.shimPreexisted && hasCod4xShimMarkers(fs, mssPath)));
    final milesIntact = milesBytes != null && sha256Hex(milesBytes) == receipt.origMilesSha256;
    var appDataIntact = true;
    for (final f in receipt.appDataFiles) {
      final b = fs.read(pjoin(receipt.appDataCod4Dir, f.relativePath), max: _maxManagedFileBytes);
      if (b == null || sha256Hex(b) != f.sha256) {
        appDataIntact = false;
        break;
      }
    }
    if (shimIntact && milesIntact && appDataIntact) {
      final installed = receipt.copyWith(
        state: 'installed',
        appDataFiles: <Cod4xTrackedFile>[for (final f in receipt.appDataFiles) f.withoutBackup()],
      );
      _writeReceipt(installed);
      _cleanupAppDataBackups(receipt);
      return true;
    }
    return _rollbackPending(receipt);
  }

  /// Reversibly removes CoD4X from [gameDir] using its persisted receipt.
  /// Preserves shared `%LOCALAPPDATA%\CallofDuty4MW` when any folder in [otherCod4GameDirs] still has a CoD4X shim
  /// (even if `legacymode 1` is configured). Never deletes user profiles, mods, configs, or folders recursively.
  Cod4xUninstallResult uninstall({
    required String gameDir,
    required String localAppData,
    Iterable<String> otherCod4GameDirs = const <String>[],
    bool Function()? isGameRunning,
  }) {
    if (!_isSafeLocalRootPath(gameDir) || !_isSafeLocalRootPath(localAppData)) {
      return const Cod4xUninstallResult(ok: false, error: 'Invalid Call of Duty 4 or LocalAppData path.');
    }
    if (isGameRunning?.call() == true) {
      return const Cod4xUninstallResult(ok: false, error: 'Close Call of Duty 4 before removing CoD4X.');
    }
    var receipt = readReceipt(gameDir);
    if (receipt == null) {
      return const Cod4xUninstallResult(
        ok: false,
        error: 'No reHLSW CoD4X installation receipt found for this folder. Remove CoD4X manually.',
      );
    }
    if (receipt.isPending) {
      recoverPending(gameDir, isGameRunning: isGameRunning);
      receipt = readReceipt(gameDir);
      if (receipt == null) {
        return const Cod4xUninstallResult(
          ok: false,
          error: 'An interrupted CoD4X installation was rolled back. No installed CoD4X receipt remains.',
        );
      }
      if (receipt.isPending) {
        return const Cod4xUninstallResult(
          ok: false,
          error: 'An interrupted CoD4X installation could not be recovered automatically.',
        );
      }
    }
    final pathErr = _validateRoots(receipt.exePath, localAppData);
    if (pathErr != null) {
      return Cod4xUninstallResult(ok: false, error: pathErr);
    }

    try {
      final mssPath = pjoin(gameDir, 'mss32.dll');
      final milesPath = pjoin(gameDir, 'miles32.dll');
      final mssBytes = fs.read(mssPath, max: 4 * 1024 * 1024);
      final milesBytes = fs.read(milesPath, max: 4 * 1024 * 1024);
      final mssSha = mssBytes == null ? '' : sha256Hex(mssBytes);
      final milesSha = milesBytes == null ? '' : sha256Hex(milesBytes);

      var restoredStock = false;
      var removedMiles = false;

      if (mssSha == receipt.origMilesSha256) {
        // Steam verify already restored stock mss32.dll: only delete miles32.dll if it matches our stock backup.
        if (milesBytes != null && milesSha == receipt.origMilesSha256 && !receipt.milesPreexisted) {
          fs.delete(milesPath);
          removedMiles = true;
        }
      } else {
        // Verify mss32.dll is our shim (or an auto-updated CoD4X shim) and miles32.dll matches original stock Miles hash.
        final recognizedShim = mssBytes != null && (mssSha == receipt.shimSha256 || hasCod4xShimMarkers(fs, mssPath));
        if (!recognizedShim) {
          return const Cod4xUninstallResult(
            ok: false,
            error: 'mss32.dll is not a recognized CoD4X shim. Automatic removal stopped to protect your files.',
          );
        }
        if (milesBytes == null || milesSha != receipt.origMilesSha256) {
          return const Cod4xUninstallResult(
            ok: false,
            error: 'miles32.dll is missing or does not match the recorded stock Miles backup.',
          );
        }
        // Restore stock mss32.dll atomically, verify SHA-256, then remove miles32.dll.
        _writeFile(mssPath, milesBytes);
        final afterMss = fs.read(mssPath, max: 4 * 1024 * 1024);
        if (afterMss == null || sha256Hex(afterMss) != receipt.origMilesSha256) {
          return const Cod4xUninstallResult(ok: false, error: 'Failed to verify restored stock mss32.dll.');
        }
        restoredStock = true;
        if (!receipt.milesPreexisted) {
          fs.delete(milesPath);
          removedMiles = true;
        }
      }

      // Check if any other CoD4 library entry still has a CoD4X shim (regardless of legacymode).
      final normThis = pnorm(fs.realPath(gameDir));
      var otherUsesCod4x = false;
      for (final other in otherCod4GameDirs) {
        final cleanOther = other.trim();
        if (cleanOther.isEmpty) continue;
        if (pnorm(fs.realPath(cleanOther)) == normThis) continue;
        if (!fs.dirExists(cleanOther)) {
          // Offline drive or unmounted install: conservatively preserve shared AppData.
          otherUsesCod4x = true;
          break;
        }
        if (hasCod4xShimMarkers(fs, pjoin(cleanOther, 'mss32.dll'))) {
          otherUsesCod4x = true;
          break;
        }
      }

      final mergedOwned = <String, Cod4xTrackedFile>{
        for (final f in _readSharedOwnership()) f.id: f,
        for (final f in receipt.appDataFiles)
          if (f.createdByRehlsw) f.id: f,
      };

      final removedAppData = <String>[];
      final keptAppData = <String>[];
      if (otherUsesCod4x) {
        _writeSharedOwnership(mergedOwned.values.toList());
      } else {
        final appDataCod4Dir = pjoin(localAppData, 'CallofDuty4MW');
        for (final f in mergedOwned.values) {
          final dest = pjoin(appDataCod4Dir, f.relativePath);
          if (!fs.exists(dest)) continue;
          final cur = fs.read(dest, max: _maxManagedFileBytes);
          if (cur != null && sha256Hex(cur) == f.sha256) {
            fs.delete(dest);
            removedAppData.add(f.relativePath);
          } else {
            keptAppData.add(f.relativePath);
          }
        }
        _writeSharedOwnership(const <Cod4xTrackedFile>[]);
      }

      // Check whether iw3mp.exe still matches the backed-up original hash.
      // Never delete the backup if iw3mp.exe is missing, unreadable, oversized, or modified.
      final curIw3mp = fs.read(receipt.exePath, max: _maxManagedFileBytes);
      final iw3mpMatchesOriginal = curIw3mp != null && sha256Hex(curIw3mp) == receipt.origIw3mpSha256;
      final iw3mpModified = !iw3mpMatchesOriginal;
      final hasBackup = _metaFs.exists(receipt.iw3mpBackupPath);

      // Delete receipt now; keep backup file unless iw3mp.exe is confirmed identical to the backed-up original.
      final rp = receiptPathFor(receipt.installId);
      if (_metaFs.exists(rp)) {
        _metaFs.delete(rp);
      }
      if (iw3mpMatchesOriginal && hasBackup) {
        try {
          _metaFs.delete(receipt.iw3mpBackupPath);
        } on Object {
          // best-effort backup cleanup when exe is confirmed untouched
        }
      }

      return Cod4xUninstallResult(
        ok: true,
        restoredStockMiles: restoredStock,
        removedMilesBackup: removedMiles,
        removedAppDataFiles: removedAppData,
        keptAppDataFiles: keptAppData,
        sharedAppDataPreserved: otherUsesCod4x,
        iw3mpModified: iw3mpModified && hasBackup,
        iw3mpBackupPath: hasBackup ? receipt.iw3mpBackupPath : '',
        origIw3mpSha256: receipt.origIw3mpSha256,
      );
    } on Object catch (e) {
      return Cod4xUninstallResult(ok: false, error: 'Failed to remove CoD4X: $e');
    }
  }

  /// Restores the backed-up original `iw3mp.exe` ONLY after explicit user confirmation.
  /// Returns null on success, or an error string.
  String? restoreIw3mpBackup({
    required String exePath,
    required String backupPath,
    required String expectedSha256,
    bool Function()? isGameRunning,
  }) {
    if (isGameRunning?.call() == true) {
      return 'Close Call of Duty 4 before restoring iw3mp.exe.';
    }
    if (!_isSafeLocalRootPath(exePath) || pname(exePath).toLowerCase() != 'iw3mp.exe') {
      return 'Invalid iw3mp.exe path.';
    }
    if (_hasLinkOnPath(exePath) || _hasLinkOnPath(pdir(exePath))) {
      return 'Symbolic links or junctions in the Call of Duty 4 folder are not allowed.';
    }
    try {
      final bytes = _metaFs.read(backupPath, max: _maxManagedFileBytes);
      if (bytes == null || sha256Hex(bytes) != expectedSha256) {
        return 'Original iw3mp.exe backup is missing or failed SHA-256 verification.';
      }
      _writeFile(exePath, bytes);
      final check = fs.read(exePath, max: _maxManagedFileBytes);
      if (check == null || sha256Hex(check) != expectedSha256) {
        return 'Verification failed after restoring iw3mp.exe.';
      }
      try {
        _metaFs.delete(backupPath);
      } on Object {
        // best-effort cleanup
      }
      return null;
    } on Object catch (e) {
      return 'Could not restore iw3mp.exe: $e';
    }
  }
}
