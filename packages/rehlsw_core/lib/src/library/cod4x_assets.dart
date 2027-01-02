/// Pinned official CoD4X 21.8 client overlay assets from GitHub Releases (`callofduty4x`).
/// Pure definitions only (no `dart:io`, no network, no EXE installers or proprietary Activision binaries).
library;

import 'library_download.dart' show ReleaseAsset, safeRelative;

/// Destination root for one pinned CoD4X asset.
enum Cod4xAssetRoot {
  /// User's existing Call of Duty 4 installation folder (`<cod4_dir>`).
  gameDir,

  /// Shared CoD4X user data root (`<LocalAppData>\CallofDuty4MW`).
  appData,
}

/// One SHA-256-pinned official CoD4X release asset.
class Cod4xAsset {
  const Cod4xAsset({
    required this.id,
    required this.repo,
    required this.tag,
    required this.fileName,
    required this.root,
    required this.relativePath,
    required this.size,
    required this.sha256,
    required this.license,
    required this.isDll,
  });

  final String id;
  final String repo;
  final String tag;
  final String fileName;
  final Cod4xAssetRoot root;
  final String relativePath;
  final int size;
  final String sha256;
  final String license;
  final bool isDll;

  /// Exact GitHub Releases download URL under `https://github.com/callofduty4x/`.
  String get url => 'https://github.com/callofduty4x/$repo/releases/download/$tag/$fileName';

  /// GitHub Releases tag page for human inspection.
  String get releasePageUrl => 'https://github.com/callofduty4x/$repo/releases/tag/$tag';

  /// Converts to [ReleaseAsset] for `Downloader` + `fetchToFile` verification.
  ReleaseAsset toReleaseAsset() => ReleaseAsset(
        url: url,
        size: size,
        sha256: sha256,
        release: tag,
        name: fileName,
        page: releasePageUrl,
      );
}

/// Verified stock Retail 1.7 Miles Sound System `mss32.dll` (Miles 7.0w, 434,688 bytes).
const String cod4StockMilesSha256 = '94040e19177580544e78aa37bf5bba6a28350d258b590cb7445da5ccca0d34a1';
const int cod4StockMilesSize = 434688;

/// Official pinned CoD4X 21.8 client payload (7 files, 7,030,434 bytes total).
/// Hard-excluded: `core` (proprietary `iw3mp.exe`), `mss` (proprietary `miles32.dll`),
/// Activision patches, PunkBuster DLLs, and EXE/script installers.
const List<Cod4xAsset> cod4xPinnedAssets = <Cod4xAsset>[
  Cod4xAsset(
    id: 'mss32',
    repo: 'CoD4x-mss',
    tag: '1.0.2',
    fileName: 'mss32.dll',
    root: Cod4xAssetRoot.gameDir,
    relativePath: 'mss32.dll',
    size: 87040,
    sha256: '58c1fd0ccfd27b88675375232d3ae3a45a55f3d18b2c210d0d3c20f7854c08c5',
    license: 'MIT',
    isDll: true,
  ),
  Cod4xAsset(
    id: 'launcher',
    repo: 'CoD4x-launcher',
    tag: '1.1.3',
    fileName: 'launcher.dll',
    root: Cod4xAssetRoot.appData,
    relativePath: 'bin/launcher.dll',
    size: 2165248,
    sha256: '61b43581397d7be1b6002cc37fae5d4ed12e88e037550c7053db312a5a342c08',
    license: 'MIT',
    isDll: true,
  ),
  Cod4xAsset(
    id: 'cod4x_021',
    repo: 'CoD4x_Client_pub',
    tag: '21.8',
    fileName: 'cod4x_021.dll',
    root: Cod4xAssetRoot.appData,
    relativePath: 'bin/cod4x_021/cod4x_021.dll',
    size: 2844160,
    sha256: 'f92e9480abc882d39fff35367ca5a2baffca2d70a69ebb2f64e4f1e3bb041908',
    license: 'Activision ref + MIT disclaimer',
    isDll: true,
  ),
  Cod4xAsset(
    id: 'jcod4x_00',
    repo: 'CoD4x_Client_pub',
    tag: '21.8',
    fileName: 'jcod4x_00.iwd',
    root: Cod4xAssetRoot.appData,
    relativePath: 'main/jcod4x_00.iwd',
    size: 860805,
    sha256: '8188b0bedb08aebbd51aad023ed6bb8a0e9fb996d682ae5c787407bfb66e3733',
    license: 'Activision ref + MIT disclaimer',
    isDll: false,
  ),
  Cod4xAsset(
    id: 'cod4x_ambfix',
    repo: 'CoD4x_Client_pub',
    tag: '21.8',
    fileName: 'cod4x_ambfix.ff',
    root: Cod4xAssetRoot.appData,
    relativePath: 'zone/cod4x_ambfix.ff',
    size: 496286,
    sha256: 'a94db0826dbfeca936209bf3b43c2eab6ff6f3480a86ecb9a4e76c766b70eacd',
    license: 'Activision ref + MIT disclaimer',
    isDll: false,
  ),
  Cod4xAsset(
    id: 'cod4x_patch',
    repo: 'CoD4x_Client_pub',
    tag: '21.8',
    fileName: 'cod4x_patch.ff',
    root: Cod4xAssetRoot.appData,
    relativePath: 'zone/cod4x_patch.ff',
    size: 26284,
    sha256: 'e55cd5dfe89833b80ca4b37c0ca6f18c0056fcac9d97eb08003307c55645e71d',
    license: 'Activision ref + MIT disclaimer',
    isDll: false,
  ),
  Cod4xAsset(
    id: 'cod4x_patchv2',
    repo: 'CoD4x_Client_pub',
    tag: '21.8',
    fileName: 'cod4x_patchv2.ff',
    root: Cod4xAssetRoot.appData,
    relativePath: 'zone/cod4x_patchv2.ff',
    size: 550611,
    sha256: '02a834ca1c1278ec9bd2113f402850454f5c39aa787603dc5132cbb114fda01a',
    license: 'Activision ref + MIT disclaimer',
    isDll: false,
  ),
];

/// The single game-directory shim asset (`mss32.dll`).
Cod4xAsset get cod4xShimAsset => cod4xPinnedAssets.first;

/// The 6 AppData payload assets under `<LocalAppData>\CallofDuty4MW`.
List<Cod4xAsset> get cod4xAppDataAssets =>
    cod4xPinnedAssets.where((a) => a.root == Cod4xAssetRoot.appData).toList(growable: false);

/// Total byte size of all 7 pinned assets (`7,030,434` bytes).
int get cod4xTotalPayloadBytes => cod4xPinnedAssets.fold<int>(0, (sum, a) => sum + a.size);

/// Target CoD4X protocol number installed by [cod4xPinnedAssets].
const int cod4xPinnedProtocol = 21;

/// Target CoD4X version string installed by [cod4xPinnedAssets].
const String cod4xPinnedVersion = '21.8';

const Set<String> _allowedRepos = <String>{'CoD4x-mss', 'CoD4x-launcher', 'CoD4x_Client_pub'};
const Set<String> _allowedExtensions = <String>{'.dll', '.iwd', '.ff'};
const Set<String> _forbiddenNames = <String>{
  'core',
  'core.zip',
  'mss',
  'mss.zip',
  'iw3mp.exe',
  'iw3sp.exe',
  'miles32.dll',
  'pbcl.dll',
  'pbsv.dll',
  'pbsetup.exe',
  'install.cmd',
  'install.bat',
};
final RegExp _sha256HexRx = RegExp(r'^[0-9a-f]{64}$');
final RegExp _forbiddenExtRx = RegExp(r'\.(?:exe|bat|cmd|ps1|msi|vbs|js|scr|com|zip|7z|rar)$', caseSensitive: false);

/// True when [name] is a forbidden proprietary, installer, or PunkBuster asset name.
bool isForbiddenCod4xAssetName(String name) {
  final low = name.trim().toLowerCase();
  if (low.isEmpty) return true;
  if (_forbiddenNames.contains(low)) return true;
  if (_forbiddenExtRx.hasMatch(low)) return true;
  if (low.contains('setup') || low.contains('patch_1_') || low.contains('punkbuster')) return true;
  return false;
}

/// Validates that [asset] satisfies the strict pinned CoD4X allowlist and safety invariants.
bool isValidCod4xAsset(Cod4xAsset asset) {
  if (!_allowedRepos.contains(asset.repo)) return false;
  if (asset.tag.trim().isEmpty || asset.tag == 'latest') return false;
  if (isForbiddenCod4xAssetName(asset.fileName)) return false;
  if (!safeRelative(asset.relativePath)) return false;
  final dot = asset.fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : asset.fileName.substring(dot).toLowerCase();
  if (!_allowedExtensions.contains(ext)) return false;
  if (asset.size <= 0 || asset.size > 16 * 1024 * 1024) return false;
  if (!_sha256HexRx.hasMatch(asset.sha256)) return false;
  if (!asset.url.startsWith('https://github.com/callofduty4x/${asset.repo}/releases/download/${asset.tag}/')) {
    return false;
  }
  return true;
}
