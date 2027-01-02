/// Bounded read-only local Call of Duty 4 binary, CoD4X shim, and PunkBuster detection.
/// Never loads or executes binaries and stays pure over [LibFs] (no `dart:io`).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../common/sha256.dart';
import '../common/text.dart' show sOf;
import '../join/join_args.dart' show splitOptions;
import 'library_fs.dart';

/// Official CoD4X website (verified live HTTPS 200 OK).
const String cod4xDownloadUrl = 'https://cod4x.ovh/';

/// Classification of a local `iw3mp.exe` binary.
enum Cod4ExeKind {
  /// Unrecognized, missing, or modified binary (stays silent, zero false warnings).
  unknown,

  /// Confirmed pre-1.7 retail build (`1.0`..`1.6`).
  legacy,

  /// Confirmed Retail 1.7 (`build 568`, VA `0x006748CE` signature).
  retail17,

  /// Confirmed Steam 1.8 (VA `0x006748CE` signature).
  steam18,
}

/// Classification of a local PunkBuster `pbcl.dll` binary.
enum Cod4PbState {
  /// File is absent.
  missing,

  /// Verified modern post-2012 `pbcl.dll` (`967,165` B / `TimeDateStamp 0x50522BB2` or matching SHA-256).
  modern,

  /// Known outdated 2007 retail `pbcl.dll` (`774,144` B or pre-2012 PE `TimeDateStamp < 0x4F000000`).
  outdated2007,

  /// Valid PE with modern timestamp that does not match the known 2012 build (no false warning, no auto-inject).
  unverified,
}

/// Cached `%LOCALAPPDATA%\CallofDuty4MW` CoD4X binary inspection shared across CoD4 library entries.
class Cod4AppDataInfo {
  const Cod4AppDataInfo({
    this.known = false,
    this.hasLauncher = false,
    this.maxProtocol = 0,
    this.version = '',
  });

  final bool known;
  final bool hasLauncher;
  final int maxProtocol;
  final String version;
}

/// Detected state of one local Call of Duty 4 installation.
class Cod4InstallInfo {
  const Cod4InstallInfo({
    this.exeKind = Cod4ExeKind.unknown,
    this.exeVersion = '',
    this.hasCod4xShim = false,
    this.hasCod4xMssShim,
    this.hasMilesBackup = false,
    this.hasCod4xLauncher = false,
    this.cod4xMaxProtocol = 0,
    this.cod4xVersion = '',
    this.legacyModeSet = false,
    this.appDataKnown = true,
    this.gamePbState = Cod4PbState.missing,
    this.localAppDataPbState = Cod4PbState.missing,
  });

  final Cod4ExeKind exeKind;
  final String exeVersion;
  final bool hasCod4xShim;
  final bool? hasCod4xMssShim;
  final bool hasMilesBackup;
  final bool hasCod4xLauncher;
  final int cod4xMaxProtocol;
  final String cod4xVersion;
  final bool legacyModeSet;

  /// True when `%LOCALAPPDATA%` could be inspected (Windows, or explicit path in tests).
  final bool appDataKnown;

  final Cod4PbState gamePbState;
  final Cod4PbState localAppDataPbState;

  /// True when `mss32.dll` contains CoD4X shim markers regardless of whether `miles32.dll` exists.
  bool get hasAnyCod4xMssShim => hasCod4xMssShim ?? hasCod4xShim;

  /// True when CoD4X is installed and active for this launch (shim + AppData payload when known, and not suppressed by `legacymode 1`).
  bool get cod4xActive =>
      hasCod4xShim && !legacyModeSet && (!appDataKnown || hasCod4xLauncher || cod4xMaxProtocol >= 16);

  /// Human-readable version badge for the Games window (e.g. `CoD4X 21.8`, `1.7`, `1.8 Steam`, `1.6`, or `''`).
  String get displayVersion {
    if (cod4xActive) {
      return cod4xVersion.isNotEmpty ? 'CoD4X $cod4xVersion' : 'CoD4X';
    }
    if (exeKind == Cod4ExeKind.steam18) {
      return '1.8 Steam';
    }
    return exeVersion;
  }

  /// True when an outdated 2007 `pbcl.dll` in `%LOCALAPPDATA%\PunkBuster\COD4\pb` overrides game PB files.
  bool get hasPbConflict => appDataKnown && localAppDataPbState == Cod4PbState.outdated2007;

  /// True when a verified modern `pbcl.dll` is active and not shadowed by an outdated LocalAppData copy.
  bool get hasModernPb =>
      appDataKnown &&
      !hasPbConflict &&
      (localAppDataPbState == Cod4PbState.modern ||
          (localAppDataPbState == Cod4PbState.missing && gamePbState == Cod4PbState.modern));

  /// True when PunkBuster is missing or outdated (including a conflicting 2007 LocalAppData copy).
  bool get pbMissingOrOutdated =>
      hasPbConflict ||
      (appDataKnown &&
          localAppDataPbState == Cod4PbState.missing &&
          (gamePbState == Cod4PbState.missing || gamePbState == Cod4PbState.outdated2007));

  /// True when this installation is eligible for the Stage 5 1-click CoD4X overlay installer.
  /// Rejects broken shims (CoD4X `mss32.dll` without `miles32.dll`) so stock backup is never overwritten with a shim.
  bool get isCod4xInstallEligible =>
      (exeKind == Cod4ExeKind.retail17 || exeKind == Cod4ExeKind.steam18) && !hasAnyCod4xMssShim;
}

final RegExp _cod4VersionProtoRx = RegExp(r'(?:^|\()P(\d+)\)?$');
final RegExp _cod4xDirRx = RegExp(r'^cod4x_(\d+)$', caseSensitive: false);
final RegExp _cod4xVersionRx = RegExp(r'CoD4 MP (\d+\.\d+)');
final RegExp _versionInfExtRx = RegExp(r'^\s*ExtVersion\s*=\s*(1\.\d+)\b', multiLine: true, caseSensitive: false);

/// Parses a Call of Duty 4 protocol number without reading or mutating `ServerRecord.proto`.
/// Reads `raw['protocol']` / `raw['com_protocol']` first, then the trailing `(P<n>)` or bare `P<n>` from [version].
int cod4ProtocolFromVersion(String version, {Map<String, String>? raw}) {
  if (raw != null) {
    final p = sOf(raw, 'protocol').isNotEmpty ? sOf(raw, 'protocol') : sOf(raw, 'com_protocol');
    final parsed = int.tryParse(p.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  final m = _cod4VersionProtoRx.firstMatch(version.trim());
  if (m == null) return 0;
  return int.tryParse(m.group(1)!) ?? 0;
}

const Set<String> _setFlags = <String>{'+set', '+seta', '+setu', '+sets'};

/// True when [options] explicitly sets [dvarName] via `+set`/`+seta <dvar> <val>` or `+<dvar> <val>`.
bool hasCod4DvarOption(String options, String dvarName) {
  final tokens = splitOptions(options);
  final want = dvarName.toLowerCase();
  final bare = '+$want';
  for (var i = 0; i < tokens.length; i++) {
    final cur = tokens[i].toLowerCase();
    if (_setFlags.contains(cur) && i + 1 < tokens.length && tokens[i + 1].toLowerCase() == want) {
      return true;
    }
    if (cur == bare) return true;
  }
  return false;
}

/// True when [options] explicitly enables CoD4X legacy Stock 1.7 mode (`+set legacymode 1` or `+legacymode 1`).
bool hasCod4LegacyMode(String options) {
  final tokens = splitOptions(options);
  for (var i = 0; i < tokens.length; i++) {
    final cur = tokens[i].toLowerCase();
    if (_setFlags.contains(cur) &&
        i + 2 < tokens.length &&
        tokens[i + 1].toLowerCase() == 'legacymode' &&
        tokens[i + 2] == '1') {
      return true;
    }
    if (cur == '+legacymode' && i + 1 < tokens.length && tokens[i + 1] == '1') {
      return true;
    }
  }
  return false;
}

const int _cod4SigVa = 0x006748CE;
const int _pbModernSize = 967165;
const int _pbModernTimestamp = 0x50522BB2;
const String _pbModernSha256 = 'b1b32990f47ed2e39eb18aea0839d9521b87e9ed18c0bca8e2c6873fba9d6494';
const int _pbOutdated2007Size = 774144;
const int _pbPre2012Cutoff = 0x4F000000;

const List<String> _cod4xShimMarkers = <String>[
  'StartLauncher',
  'get_mss32_version',
  "Couldn't find CoD4x launcher DLL",
  'cod4x_',
];

int _le16(Uint8List b, int off) => b[off] | (b[off + 1] << 8);
int _le32(Uint8List b, int off) =>
    b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

/// Maps virtual address [_cod4SigVa] in a PE32 executable to its file offset and reads 8 bytes (`cmp1`, `cmp2`).
/// Returns null when the file is missing, truncated, or not a valid PE32 covering [_cod4SigVa].
(int, int)? _readCod4PeSignature(LibFs fs, String exePath) {
  final reader = fs.openRead(exePath);
  if (reader == null) return null;
  try {
    final dos = reader.read(0, 64);
    if (dos.length < 64 || dos[0] != 0x4D || dos[1] != 0x5A) return null;
    final peOff = _le32(dos, 0x3C);
    if (peOff < 64 || peOff > 0x10000) return null;
    final peHdr = reader.read(peOff, 24 + 96);
    if (peHdr.length < 24 + 32) return null;
    if (peHdr[0] != 0x50 || peHdr[1] != 0x45 || peHdr[2] != 0 || peHdr[3] != 0) return null;
    final numSections = _le16(peHdr, 6);
    final optSize = _le16(peHdr, 20);
    if (numSections <= 0 || numSections > 64 || optSize < 32 || optSize > 1024) return null;
    // PE32 optional header magic must be 0x010B.
    if (_le16(peHdr, 24) != 0x010B) return null;
    final imageBase = _le32(peHdr, 24 + 28);
    if (_cod4SigVa < imageBase) return null;
    final targetRva = _cod4SigVa - imageBase;
    final secOff = peOff + 24 + optSize;
    final secBytes = reader.read(secOff, numSections * 40);
    if (secBytes.length < 40) return null;
    final count = math.min(numSections, secBytes.length ~/ 40);
    for (var i = 0; i < count; i++) {
      final base = i * 40;
      final virtSize = _le32(secBytes, base + 8);
      final virtAddr = _le32(secBytes, base + 12);
      final rawSize = _le32(secBytes, base + 16);
      final rawPtr = _le32(secBytes, base + 20);
      final span = virtSize > 0 ? math.min(rawSize, virtSize) : rawSize;
      if (span < 8) continue;
      if (targetRva >= virtAddr && targetRva + 8 <= virtAddr + span) {
        final fileOff = rawPtr + (targetRva - virtAddr);
        final sig = reader.read(fileOff, 8);
        if (sig.length < 8) return null;
        return (_le32(sig, 0), _le32(sig, 4));
      }
    }
    return null;
  } on Object {
    return null;
  } finally {
    reader.close();
  }
}

/// Identifies a local `iw3mp.exe` version via bounded PE VA `0x006748CE` signature lookup
/// (`CoD4x-mss/src/mss/module.rs`), with conservative `version.inf` + `build 568` cross-check.
(Cod4ExeKind, String) inspectCod4ExeVersion(LibFs fs, String exePath) {
  if (exePath.trim().isEmpty || !fs.exists(exePath)) {
    return (Cod4ExeKind.unknown, '');
  }
  final sig = _readCod4PeSignature(fs, exePath);
  if (sig != null) {
    final matched = switch (sig) {
      (0x48C28BFF, 0x74481774) => (Cod4ExeKind.legacy, '1.0'),
      (0xE80875FF, 0xFFFFFEEF) => (Cod4ExeKind.legacy, '1.1'),
      (0x89C53300, 0x458BFC45) => (Cod4ExeKind.legacy, '1.2'),
      (0x8C0F01FE, 0xFFFFFF79) => (Cod4ExeKind.legacy, '1.3'),
      (0x6A000072, 0x1075FF01) => (Cod4ExeKind.legacy, '1.4'),
      (0xC08510C4, 0x7D8B0874) => (Cod4ExeKind.legacy, '1.5'),
      (0xEBE4458B, 0x40C03313) => (Cod4ExeKind.legacy, '1.6'),
      (0xF02C7DE8, 0xE44589FF) => (Cod4ExeKind.retail17, '1.7'),
      (0xE9FFC883, 0x00000552) => (Cod4ExeKind.steam18, '1.8'),
      _ => null,
    };
    if (matched != null) return matched;
  }

  // Conservative fallback: check version.inf + CoD4 MP build marker when PE VA did not match.
  final dir = pdir(exePath);
  if (dir.isNotEmpty) {
    final infBytes = fs.read(pjoin(dir, 'version.inf'), max: 4096);
    if (infBytes != null) {
      final m = _versionInfExtRx.firstMatch(latin1.decode(infBytes));
      final extVer = m?.group(1) ?? '';
      if (extVer.isNotEmpty) {
        final head = fs.head(exePath, 4 * 1024 * 1024);
        if (head != null) {
          final text = latin1.decode(head);
          if (extVer == '1.7' && text.contains('CoD4 MP') && text.contains('build 568')) {
            return (Cod4ExeKind.retail17, '1.7');
          }
          if (const <String>{'1.0', '1.1', '1.2', '1.3', '1.4', '1.5', '1.6'}.contains(extVer) &&
              text.contains('CoD4 MP $extVer')) {
            return (Cod4ExeKind.legacy, extVer);
          }
        }
      }
    }
  }
  return (Cod4ExeKind.unknown, '');
}

/// Classifies one PunkBuster `pbcl.dll` path via bounded read, PE `TimeDateStamp`, size, and SHA-256.
Cod4PbState inspectCod4PbDll(LibFs fs, String pbclPath) {
  if (pbclPath.trim().isEmpty || !fs.exists(pbclPath)) return Cod4PbState.missing;
  final bytes = fs.read(pbclPath, max: 2 * 1024 * 1024);
  if (bytes == null || bytes.length < 64) return Cod4PbState.unverified;
  if (bytes[0] != 0x4D || bytes[1] != 0x5A) return Cod4PbState.unverified;
  final peOff = _le32(bytes, 0x3C);
  if (peOff < 64 || peOff + 12 > bytes.length) return Cod4PbState.unverified;
  if (bytes[peOff] != 0x50 || bytes[peOff + 1] != 0x45 || bytes[peOff + 2] != 0 || bytes[peOff + 3] != 0) {
    return Cod4PbState.unverified;
  }
  final ts = _le32(bytes, peOff + 8);
  if (bytes.length == _pbModernSize && ts == _pbModernTimestamp) {
    return Cod4PbState.modern;
  }
  if (sha256Hex(bytes) == _pbModernSha256) {
    return Cod4PbState.modern;
  }
  if (bytes.length == _pbOutdated2007Size || (ts > 0 && ts < _pbPre2012Cutoff)) {
    return Cod4PbState.outdated2007;
  }
  return Cod4PbState.unverified;
}

/// True when [dllPath] contains known CoD4X `mss32.dll` shim ASCII markers.
bool hasCod4xShimMarkers(LibFs fs, String dllPath) {
  if (dllPath.trim().isEmpty) return false;
  final mss = fs.head(dllPath, 512 * 1024);
  if (mss == null || mss.isEmpty) return false;
  final text = latin1.decode(mss);
  return _cod4xShimMarkers.any(text.contains);
}

/// Inspects shared `%LOCALAPPDATA%\CallofDuty4MW\bin` once so callers scanning multiple CoD4 entries can reuse it.
Cod4AppDataInfo inspectCod4AppData(LibFs fs, String localAppData) {
  final cleanLocal = localAppData.trim();
  if (cleanLocal.isEmpty) return const Cod4AppDataInfo();
  final cod4xBin = pjoin(pjoin(cleanLocal, 'CallofDuty4MW'), 'bin');
  final hasLauncher = fs.exists(pjoin(cod4xBin, 'launcher.dll'));
  var maxProto = 0;
  var cod4xVer = '';
  String? bestDll;
  for (final sub in fs.dirs(cod4xBin)) {
    final m = _cod4xDirRx.firstMatch(sub);
    if (m == null) continue;
    final digits = m.group(1)!;
    final proto = int.tryParse(digits) ?? 0;
    if (proto <= 0) continue;
    final dll = pjoin(pjoin(cod4xBin, sub), 'cod4x_$digits.dll');
    if (fs.exists(dll) && proto > maxProto) {
      maxProto = proto;
      bestDll = dll;
    }
  }
  if (bestDll != null) {
    final head = fs.head(bestDll, 4 * 1024 * 1024);
    if (head != null) {
      final m = _cod4xVersionRx.firstMatch(latin1.decode(head));
      if (m != null) cod4xVer = m.group(1)!;
    }
  }
  return Cod4AppDataInfo(
    known: true,
    hasLauncher: hasLauncher,
    maxProtocol: maxProto,
    version: cod4xVer,
  );
}

/// Inspects a local Call of Duty 4 installation (iw3mp.exe version, CoD4X shim/AppData payload, and optional PunkBuster paths).
Cod4InstallInfo detectCod4Install(
  LibFs fs,
  String exePath, {
  String localAppData = '',
  String launchOptions = '',
  bool inspectPb = true,
  Cod4AppDataInfo? cachedAppData,
}) {
  final cleanExe = exePath.trim();
  if (cleanExe.isEmpty) return const Cod4InstallInfo();
  final cod4Dir = pdir(cleanExe);
  final (exeKind, exeVersion) = inspectCod4ExeVersion(fs, cleanExe);
  final hasMiles = cod4Dir.isNotEmpty && fs.exists(pjoin(cod4Dir, 'miles32.dll'));
  final hasMssShim = cod4Dir.isNotEmpty && hasCod4xShimMarkers(fs, pjoin(cod4Dir, 'mss32.dll'));
  final hasShim = hasMiles && hasMssShim;

  final appData = cachedAppData ?? inspectCod4AppData(fs, localAppData);

  final gamePb = (!inspectPb || cod4Dir.isEmpty)
      ? Cod4PbState.missing
      : inspectCod4PbDll(fs, pjoin(pjoin(cod4Dir, 'pb'), 'pbcl.dll'));
  final cleanLocal = localAppData.trim();
  final appDataPb = (!inspectPb || cleanLocal.isEmpty)
      ? Cod4PbState.missing
      : inspectCod4PbDll(fs, pjoin(pjoin(pjoin(cleanLocal, 'PunkBuster'), 'COD4'), pjoin('pb', 'pbcl.dll')));

  return Cod4InstallInfo(
    exeKind: exeKind,
    exeVersion: exeVersion,
    hasCod4xShim: hasShim,
    hasCod4xMssShim: hasMssShim,
    hasMilesBackup: hasMiles,
    hasCod4xLauncher: appData.hasLauncher,
    cod4xMaxProtocol: appData.maxProtocol,
    cod4xVersion: appData.version,
    legacyModeSet: hasCod4LegacyMode(launchOptions),
    appDataKnown: appData.known,
    gamePbState: gamePb,
    localAppDataPbState: appDataPb,
  );
}
