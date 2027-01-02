/// Bounded read-only local Call of Duty 2 binary and CoD2x proxy detection.
/// Never loads or executes binaries and stays pure over [LibFs] (no `dart:io`).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../common/sha256.dart';
import '../common/text.dart' show sOf;
import 'cod2x_assets.dart';
import 'library_fs.dart';

/// Official CoD2x GitHub Releases page.
const String cod2xReleasePageUrl = 'https://github.com/callofduty2x/CoD2x/releases';

/// Official CoD2x pinned release tag page (`v1.4.6.8`).
const String cod2xTagPageUrl = 'https://github.com/callofduty2x/CoD2x/releases/tag/$cod2xPinnedTag';

/// Classification of a local `CoD2MP_s.exe` binary.
enum Cod2ExeKind {
  /// Unrecognized, missing, or modified binary (stays silent, refuses automatic install).
  unknown,

  /// Confirmed pre-1.3 retail build (`1.0`, `1.1`, `1.2`).
  legacy,

  /// Confirmed Stock 1.3 (`EntryPoint VA 0x0057DB54` and `pc_1.3_1_1` marker at `0x19B6C0` / VA `0x0059B6C0`).
  stock13,
}

/// Detected state of one local Call of Duty 2 installation.
class Cod2InstallInfo {
  const Cod2InstallInfo({
    this.exeKind = Cod2ExeKind.unknown,
    this.exeVersion = '',
    this.hasCod2xShim = false,
    this.hasCod2xMssShim,
    this.hasMilesBackup = false,
    this.cod2xVersion = '',
  });

  final Cod2ExeKind exeKind;
  final String exeVersion;
  final bool hasCod2xShim;
  final bool? hasCod2xMssShim;
  final bool hasMilesBackup;
  final String cod2xVersion;

  /// True when `mss32.dll` contains CoD2x proxy markers regardless of whether `mss32_original.dll` exists.
  bool get hasAnyCod2xMssShim => hasCod2xMssShim ?? hasCod2xShim;

  /// True when CoD2x is installed and active (CoD2x `mss32.dll` + stock `mss32_original.dll`).
  bool get cod2xActive => hasCod2xShim;

  /// Human-readable version badge for the Games window (`CoD2x 1.4.6.8`, `CoD2x`, `1.3`, `1.2`, `1.0`, or `''`).
  String get displayVersion {
    if (cod2xActive) {
      return cod2xVersion.isNotEmpty ? 'CoD2x $cod2xVersion' : 'CoD2x';
    }
    return exeVersion;
  }

  /// True when this installation is eligible for 1-click CoD2x overlay installation.
  /// Strictly requires verified Stock 1.3 and no existing CoD2x proxy `mss32.dll`.
  bool get isCod2xInstallEligible => exeKind == Cod2ExeKind.stock13 && !hasAnyCod2xMssShim;
}

final RegExp _cod2VersionProtoRx = RegExp(r'(?:^|\()P(\d+)\)?$');
final RegExp _versionInfExtRx = RegExp(r'^\s*ExtVersion\s*=\s*(1\.\d+)\b', multiLine: true, caseSensitive: false);

/// Parses a Call of Duty 2 protocol number without reading or mutating `ServerRecord.proto`.
/// Reads `raw['protocol']` / `raw['com_protocol']` first, then trailing `(P<n>)` or bare `P<n>` from [version].
int cod2ProtocolFromVersion(String version, {Map<String, String>? raw}) {
  if (raw != null) {
    final p = sOf(raw, 'protocol').isNotEmpty ? sOf(raw, 'protocol') : sOf(raw, 'com_protocol');
    final parsed = int.tryParse(p.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  final m = _cod2VersionProtoRx.firstMatch(version.trim());
  if (m == null) return 0;
  return int.tryParse(m.group(1)!) ?? 0;
}

const int _cod2Stock13EntryVa = 0x0057DB54;
const int _cod2Stock13MarkerOffset = 0x19B6C0;
const int _cod2Stock13MarkerVa = 0x0059B6C0;
const String _cod2Stock13Marker = 'pc_1.3_1_1';
const int _maxCod2DllScanBytes = 16 * 1024 * 1024;

const List<String> _cod2xSecondaryMarkers = <String>[
  'Failed to load mss32_original.dll',
  'CoD2x error',
  'You have to install patch 1.3',
  'master.cod2x.me',
];

int _le16(Uint8List b, int off) => b[off] | (b[off + 1] << 8);
int _le32(Uint8List b, int off) =>
    b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

bool _matchesAsciiNullTerminated(Uint8List buf, String expected) {
  if (buf.length < expected.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (buf[i] != expected.codeUnitAt(i)) return false;
  }
  return buf.length == expected.length || buf[expected.length] == 0;
}

bool _isPe32Bytes(Uint8List bytes) {
  if (bytes.length < 64) return false;
  if (bytes[0] != 0x4D || bytes[1] != 0x5A) return false;
  final peOff = _le32(bytes, 0x3C);
  if (peOff < 64 || peOff + 26 > bytes.length) return false;
  if (bytes[peOff] != 0x50 || bytes[peOff + 1] != 0x45 || bytes[peOff + 2] != 0 || bytes[peOff + 3] != 0) {
    return false;
  }
  return _le16(bytes, peOff + 24) == 0x010B;
}

/// Checks PE32 entry point VA (`0x0057DB54`) and Stock 1.3 marker (`"pc_1.3_1_1"` at file offset `0x19B6C0` or
/// mapped PE VA `0x0059B6C0`). Returns true strictly for verified Stock 1.3 `CoD2MP_s.exe`.
bool _isVerifiedCod2Stock13Exe(LibFs fs, String exePath) {
  final reader = fs.openRead(exePath);
  if (reader == null) return false;
  try {
    final dos = reader.read(0, 64);
    if (dos.length < 64 || dos[0] != 0x4D || dos[1] != 0x5A) return false;
    final peOff = _le32(dos, 0x3C);
    if (peOff < 64 || peOff > 0x10000) return false;
    final peHdr = reader.read(peOff, 24 + 96);
    if (peHdr.length < 24 + 32) return false;
    if (peHdr[0] != 0x50 || peHdr[1] != 0x45 || peHdr[2] != 0 || peHdr[3] != 0) return false;
    final numSections = _le16(peHdr, 6);
    final optSize = _le16(peHdr, 20);
    if (numSections <= 0 || numSections > 64 || optSize < 32 || optSize > 1024) return false;
    if (_le16(peHdr, 24) != 0x010B) return false; // PE32 only
    final entryRva = _le32(peHdr, 24 + 16);
    final imageBase = _le32(peHdr, 24 + 28);
    if (imageBase + entryRva != _cod2Stock13EntryVa) return false;

    // 1. Check direct Stock 1.3 file offset 0x19B6C0 == "pc_1.3_1_1".
    final atOff = reader.read(_cod2Stock13MarkerOffset, _cod2Stock13Marker.length + 1);
    if (_matchesAsciiNullTerminated(atOff, _cod2Stock13Marker)) {
      return true;
    }

    // 2. Fallback: map VA 0x0059B6C0 through PE section headers in case raw/virtual alignment differs.
    if (_cod2Stock13MarkerVa >= imageBase) {
      final targetRva = _cod2Stock13MarkerVa - imageBase;
      final secOff = peOff + 24 + optSize;
      final secBytes = reader.read(secOff, numSections * 40);
      if (secBytes.length >= 40) {
        final count = math.min(numSections, secBytes.length ~/ 40);
        for (var i = 0; i < count; i++) {
          final base = i * 40;
          final virtSize = _le32(secBytes, base + 8);
          final virtAddr = _le32(secBytes, base + 12);
          final rawSize = _le32(secBytes, base + 16);
          final rawPtr = _le32(secBytes, base + 20);
          final span = virtSize > 0 ? math.min(rawSize, virtSize) : rawSize;
          if (span < _cod2Stock13Marker.length) continue;
          if (targetRva >= virtAddr && targetRva + _cod2Stock13Marker.length <= virtAddr + span) {
            final fileOff = rawPtr + (targetRva - virtAddr);
            final atVa = reader.read(fileOff, _cod2Stock13Marker.length + 1);
            if (_matchesAsciiNullTerminated(atVa, _cod2Stock13Marker)) {
              return true;
            }
          }
        }
      }
    }
    return false;
  } on Object {
    return false;
  } finally {
    reader.close();
  }
}

/// Identifies a local `CoD2MP_s.exe` version via strict PE32 Stock 1.3 binary verification, with `version.inf`
/// fallback for non-1.3 display (`1.0`, `1.1`, `1.2`) only. Never promotes an unverified binary to `stock13`.
(Cod2ExeKind, String) inspectCod2ExeVersion(LibFs fs, String exePath) {
  if (exePath.trim().isEmpty || !fs.exists(exePath)) {
    return (Cod2ExeKind.unknown, '');
  }
  if (_isVerifiedCod2Stock13Exe(fs, exePath)) {
    return (Cod2ExeKind.stock13, '1.3');
  }
  final dir = pdir(exePath);
  if (dir.isNotEmpty) {
    final infBytes = fs.read(pjoin(dir, 'version.inf'), max: 4096);
    if (infBytes != null) {
      final m = _versionInfExtRx.firstMatch(latin1.decode(infBytes));
      final extVer = m?.group(1) ?? '';
      if (const <String>{'1.0', '1.1', '1.2'}.contains(extVer)) {
        return (Cod2ExeKind.legacy, extVer);
      }
    }
  }
  return (Cod2ExeKind.unknown, '');
}

/// True when [bytes] is a verified stock Call of Duty 2 Miles Sound System DLL (exact Stock 1.3 SHA-256 or clean
/// Miles PE32 without CoD2x proxy markers).
bool isStockCod2MilesBytes(Uint8List bytes) {
  if (bytes.length < 64 || bytes.length > 2 * 1024 * 1024) return false;
  if (sha256Hex(bytes) == cod2StockMilesSha256) return true;
  if (!_isPe32Bytes(bytes)) return false;
  final text = latin1.decode(bytes);
  if (text.contains('mss32_original.dll') || _cod2xSecondaryMarkers.any(text.contains)) {
    return false;
  }
  return text.contains('Miles Sound System') || text.contains('AIL_startup');
}

/// Inspects a DLL for CoD2x proxy markers without pinning forever to one hash (since CoD2x auto-updates `mss32.dll`
/// in place). Returns `(isCod2x, detectedVersion)` where `detectedVersion` is `'1.4.6.8'` when the current binary
/// matches the pinned release SHA-256, else `''`.
(bool, String) inspectCod2xProxyBytes(Uint8List bytes) {
  if (!_isPe32Bytes(bytes)) return (false, '');
  if (bytes.length == cod2xPinnedMssSize && sha256Hex(bytes) == cod2xPinnedMssSha256) {
    return (true, cod2xPinnedVersion);
  }
  final text = latin1.decode(bytes);
  if (!text.contains('mss32_original.dll')) return (false, '');
  if (_cod2xSecondaryMarkers.any(text.contains)) {
    return (true, '');
  }
  return (false, '');
}

/// True when [dllPath] is a PE32 DLL containing verified CoD2x proxy markers (bounded 16 MB read).
bool hasCod2xShimMarkers(LibFs fs, String dllPath) {
  if (dllPath.trim().isEmpty) return false;
  final bytes = fs.head(dllPath, _maxCod2DllScanBytes);
  if (bytes == null || bytes.isEmpty) return false;
  return inspectCod2xProxyBytes(bytes).$1;
}

/// Inspects a local Call of Duty 2 installation (`CoD2MP_s.exe` version, CoD2x `mss32.dll`, and stock `mss32_original.dll`).
Cod2InstallInfo detectCod2Install(LibFs fs, String exePath) {
  final cleanExe = exePath.trim();
  if (cleanExe.isEmpty) return const Cod2InstallInfo();
  final cod2Dir = pdir(cleanExe);
  final (exeKind, exeVersion) = inspectCod2ExeVersion(fs, cleanExe);
  if (cod2Dir.isEmpty) {
    return Cod2InstallInfo(exeKind: exeKind, exeVersion: exeVersion);
  }

  final origPath = pjoin(cod2Dir, 'mss32_original.dll');
  final origBytes = fs.exists(origPath) ? fs.read(origPath, max: 2 * 1024 * 1024) : null;
  final hasMilesBackup = origBytes != null && isStockCod2MilesBytes(origBytes);

  final mssPath = pjoin(cod2Dir, 'mss32.dll');
  final mssBytes = fs.exists(mssPath) ? fs.head(mssPath, _maxCod2DllScanBytes) : null;
  final (hasMssShim, cod2xVer) = mssBytes == null ? (false, '') : inspectCod2xProxyBytes(mssBytes);
  final hasShim = hasMilesBackup && hasMssShim;

  return Cod2InstallInfo(
    exeKind: exeKind,
    exeVersion: exeVersion,
    hasCod2xShim: hasShim,
    hasCod2xMssShim: hasMssShim,
    hasMilesBackup: hasMilesBackup,
    cod2xVersion: hasShim ? cod2xVer : '',
  );
}
