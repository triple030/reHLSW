/// Bounded binary inspection for GoldSrc mod client libraries (Valve encrypted blob DLL detection
/// and Xash3D-FWGS / Steam Half-Life 1.1.2.2 engine compatibility checks).
library;

import 'dart:convert';

import 'library_entry.dart' show gameMarker, inSteamApps;
import 'library_fs.dart' show LibFs, pdir, pjoin, pname;

/// The libraries the Windows program of Xash3D-FWGS loads from its own folder before its window shows; without one
/// the engine ends with an error box of its own (08 G42c).
const List<String> xash3dEngineLibraries = <String>['xash.dll', 'filesystem_stdio.dll'];

/// The first of [xash3dEngineLibraries] that is gone from a Xash3D-FWGS folder this program installed (its marker
/// names `halflife_xash3d`); null when all are there, and for another program, a folder of the user's own, a program
/// that is gone itself or a network path (never touched).
String? xash3dMissingLibrary(LibFs fs, String exePath) {
  final exe = exePath.trim();
  if (exe.isEmpty || exe.startsWith(r'\\') || exe.startsWith('//')) return null;
  if (pname(exe).toLowerCase() != 'xash3d.exe') return null;
  final dir = pdir(exe);
  if (dir.isEmpty || !fs.exists(exe)) return null;
  final mk = fs.read(pjoin(dir, gameMarker), max: 256);
  if (mk == null || utf8.decode(mk, allowMalformed: true).trim() != 'halflife_xash3d') return null;
  for (final f in xash3dEngineLibraries) {
    if (!fs.exists(pjoin(dir, f))) return f;
  }
  return null;
}

/// The note for a library [file] that is gone from [folder] (08 G42c).
String missingLibraryReason(String file, String folder) =>
    '$file is missing in $folder. An antivirus program may have removed it. Use Install Client... to get it back.';

/// Reason shown when a Counter-Strike mod with an encrypted Valve `cl_dlls/client.dll` is configured under Xash3D-FWGS.
const String encryptedClientDllXash3dReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Xash3D-FWGS. Use Half-Life (WON 1.1.1.0) for Counter-Strike 1.5, or install Counter-Strike 1.3 or CS16Client for Xash3D.';

/// Reason shown when a Counter-Strike mod with an encrypted Valve `cl_dlls/client.dll` is configured under Steam Half-Life 1.1.2.2.
const String encryptedClientDllSteamReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Steam Half-Life 1.1.2.2. Use Half-Life (WON 1.1.1.0) for Counter-Strike 1.5, or use Steam Counter-Strike 1.6.';

/// Reason shown when Day of Defeat with an encrypted Valve `cl_dlls/client.dll` is configured under Xash3D-FWGS.
const String encryptedClientDllDodXash3dReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Xash3D-FWGS. Use Half-Life (WON 1.1.1.0) for Day of Defeat 1.0 or Beta 3.1, or use Steam Day of Defeat 1.3.';

/// Reason shown when Day of Defeat with an encrypted Valve `cl_dlls/client.dll` is configured under Steam Half-Life 1.1.2.2.
const String encryptedClientDllDodSteamReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Steam Half-Life 1.1.2.2. Use Half-Life (WON 1.1.1.0) for Day of Defeat 1.0 or Beta 3.1, or use Steam Day of Defeat 1.3.';

/// Reason shown when any other mod with an encrypted Valve `cl_dlls/client.dll` is configured under Xash3D-FWGS.
const String encryptedClientDllGenericXash3dReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Xash3D-FWGS. Use Half-Life (WON 1.1.1.0) for this mod.';

/// Reason shown when any other mod with an encrypted Valve `cl_dlls/client.dll` is configured under Steam Half-Life 1.1.2.2.
const String encryptedClientDllGenericSteamReason =
    'Encrypted Valve cl_dlls/client.dll cannot be loaded by Steam Half-Life 1.1.2.2. Use Half-Life (WON 1.1.1.0) for this mod.';

/// Structured incompatibility kind for a GoldSrc mod on its configured engine.
enum GoldSrcModIncompat {
  encryptedClientDllXash3d,
  encryptedClientDllSteam,
}

String _effectiveGoldSrcModFolder(String gameKey, String modFolder) {
  final mod = modFolder.trim();
  if (mod.isNotEmpty) return mod;
  return switch (gameKey) {
    'counterstrike16' => 'cstrike',
    'cs_cz' => 'czero',
    'dod_13' => 'dod',
    'tfc' => 'tfc',
    _ => '',
  };
}

/// Returns true when [head] starts with the Valve encrypted client DLL blob header:
/// bytes 0x00..0x03 are 0x00 (not MZ), uint32 LE at 0x3C == 0x40, uint32 LE at 0x40 == 0x12345678 (BLOB_MAGIC).
bool isValveEncryptedClientDll(List<int> head) {
  if (head.length < 68) return false;
  if (head[0] != 0 || head[1] != 0 || head[2] != 0 || head[3] != 0) return false;
  final lfanew = head[0x3C] | (head[0x3D] << 8) | (head[0x3E] << 16) | (head[0x3F] << 24);
  if (lfanew != 0x40) return false;
  final magic = head[0x40] | (head[0x41] << 8) | (head[0x42] << 16) | (head[0x43] << 24);
  return magic == 0x12345678;
}

/// Bounded read (68 bytes) checking whether `<modDir>/cl_dlls/client.dll` is a Valve encrypted blob DLL.
bool hasEncryptedValveClientDll(LibFs fs, String modDir) {
  if (modDir.trim().isEmpty) return false;
  final head = fs.head(pjoin(pjoin(modDir, 'cl_dlls'), 'client.dll'), 68);
  return head != null && isValveEncryptedClientDll(head);
}

/// Returns true when `<modDir>/cl_dlls/` contains a native Xash3D / CS16Client library
/// (`client_amd64.dll`, `client_amd64.so`, or `client.so`).
bool hasXashNativeClientDll(LibFs fs, String modDir) {
  if (modDir.trim().isEmpty) return false;
  final clDir = pjoin(modDir, 'cl_dlls');
  return fs.exists(pjoin(clDir, 'client_amd64.dll')) ||
      fs.exists(pjoin(clDir, 'client_amd64.so')) ||
      fs.exists(pjoin(clDir, 'client.so'));
}

/// Checks whether [modFolder] under [exePath] contains a Valve encrypted `cl_dlls/client.dll`
/// on an engine that cannot load it (`halflife_xash3d` or `halflife_steam`).
///
/// Returns null when compatible or when no encrypted client DLL is present.
/// Never touches UNC/network paths.
GoldSrcModIncompat? goldSrcModIncompat(
  LibFs fs, {
  required String gameKey,
  required String exePath,
  required String modFolder,
}) {
  final exe = exePath.trim();
  if (exe.isEmpty || exe.startsWith(r'\\') || exe.startsWith('//')) return null;

  final base = pname(exe).toLowerCase();
  final isXash = gameKey == 'halflife_xash3d' || base == 'xash3d.exe' || base == 'xash3d' || base == 'xash3d.sh';
  final isSteam = !isXash &&
      (gameKey == 'halflife_steam' ||
          gameKey == 'counterstrike16' ||
          gameKey == 'cs_cz' ||
          gameKey == 'dod_13' ||
          gameKey == 'tfc' ||
          ((base == 'hl.exe' || base == 'hl_linux') && inSteamApps(exe)));
  if (!isXash && !isSteam) return null;

  final mod = _effectiveGoldSrcModFolder(gameKey, modFolder);
  if (mod.isEmpty || mod.toLowerCase() == 'valve') return null;
  if (mod.contains('/') || mod.contains(r'\') || mod.contains('..')) return null;

  final hlDir = pdir(exe);
  if (hlDir.isEmpty) return null;
  final modDir = pjoin(hlDir, mod);

  if (isXash && hasXashNativeClientDll(fs, modDir)) return null;
  if (!hasEncryptedValveClientDll(fs, modDir)) return null;

  return isXash ? GoldSrcModIncompat.encryptedClientDllXash3d : GoldSrcModIncompat.encryptedClientDllSteam;
}

/// Human-readable incompatibility reason for [modFolder] under [exePath], or null when compatible.
String? goldSrcModIncompatReason(
  LibFs fs, {
  required String gameKey,
  required String exePath,
  required String modFolder,
}) {
  final kind = goldSrcModIncompat(fs, gameKey: gameKey, exePath: exePath, modFolder: modFolder);
  if (kind == null) return null;
  final modLow = _effectiveGoldSrcModFolder(gameKey, modFolder).toLowerCase();
  final isXash = kind == GoldSrcModIncompat.encryptedClientDllXash3d;
  if (modLow == 'cstrike' || modLow.startsWith('cstrike') || modLow.startsWith('cstrk')) {
    return isXash ? encryptedClientDllXash3dReason : encryptedClientDllSteamReason;
  }
  if (modLow == 'dod' || modLow.startsWith('dod_') || modLow.startsWith('dod-')) {
    return isXash ? encryptedClientDllDodXash3dReason : encryptedClientDllDodSteamReason;
  }
  return isXash ? encryptedClientDllGenericXash3dReason : encryptedClientDllGenericSteamReason;
}
