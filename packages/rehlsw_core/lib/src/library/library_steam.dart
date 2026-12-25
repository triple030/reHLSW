/// Steam on this computer (08-library G11 to G13): its folder, the libraries, installed apps, start URLs. Read only.
library;

import 'dart:convert';

import '../join/start_plan.dart' show steamStartUrl;
import 'library_fs.dart';

/// GoldSrc mod folder -> Steam app (all live in the Half-Life folder).
const Map<String, int> goldSrcApps = {
  'valve': 70, 'cstrike': 10, 'czero': 80, 'czeror': 100, 'dod': 30, 'tfc': 20, 'dmc': 40, 'ricochet': 60, 'gearbox': 50, 'bshift': 130, 'svencoop': 225840,
};

/// The Windows registry, read only (hives HKLM, HKCU, HKCR, 64 and 32 bit views). The real one in io.dart.
abstract class RegistryReader {
  /// A string value; [key] like `HKEY_LOCAL_MACHINE\Software\Valve\Steam`, [view64] false = the 32 bit view. null = none.
  String? value(String key, String name, {bool view64 = true});

  /// The names of the sub keys (at most [max]).
  List<String> subKeys(String key, {bool view64 = true, int max = 500});
}

/// No registry (Linux, tests).
class NoRegistry implements RegistryReader {
  const NoRegistry();
  @override
  String? value(String key, String name, {bool view64 = true}) => null;
  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) => const [];
}

/// A registry in memory: "KEY|NAME" -> value (both views).
class MapRegistry implements RegistryReader {
  MapRegistry(this.values);
  final Map<String, String> values;
  static String _n(String k) => k.toLowerCase();
  @override
  String? value(String key, String name, {bool view64 = true}) {
    for (final kv in values.entries) {
      if (_n(kv.key) == _n('$key|$name')) return kv.value;
    }
    return null;
  }

  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) {
    final p = '${_n(key)}\\';
    final s = <String>{};
    for (final k in values.keys) {
      final kk = _n(k.split('|').first);
      if (kk.startsWith(p)) s.add(k.split('|').first.substring(p.length).split(r'\').first);
    }
    return s.take(max).toList();
  }
}

class SteamApp {
  const SteamApp(this.id, this.name, this.dir);
  final int id;
  final String name, dir;
}

/// `steam://rungameid/N`, with options `steam://run/N//OPTIONS/` ("-game FOLDER" left out when the app names the mod)
/// (G13); the one encoder of the planned start (07 J10d).
String steamGameUrl(int id, [String options = '']) => steamStartUrl(id, options);

/// A field of an app manifest or vdf ("" when missing).
String acfField(String acf, String key) =>
    RegExp('"${RegExp.escape(key)}"\\s+"([^"]*)"', caseSensitive: false).firstMatch(acf)?.group(1) ?? '';

class SteamLibrary {
  SteamLibrary(this.fs, {this.registry = const NoRegistry(), this.home = '', this.windows = true});
  final LibFs fs;
  final RegistryReader registry;
  final String home;
  final bool windows;

  /// The Steam folder (G11): registry SteamPath, InstallPath; on Linux ~/.steam/steam, debian-installation, ~/.local/share/Steam, Flatpak, Snap.
  String? root() {
    final c = <String>[];
    if (windows) {
      final p = registry.value(r'HKEY_CURRENT_USER\Software\Valve\Steam', 'SteamPath');
      if (p != null) c.add(p);
      for (final v64 in [false, true]) {
        final q = registry.value(r'HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam', 'InstallPath', view64: v64);
        if (q != null) c.add(q);
      }
    } else if (home.isNotEmpty) {
      c.addAll([
        pjoin(home, '.steam/steam'),
        pjoin(home, '.steam/debian-installation'),
        pjoin(home, '.local/share/Steam'),
        pjoin(home, '.var/app/com.valvesoftware.Steam/.local/share/Steam'),
        pjoin(home, 'snap/steam/common/.local/share/Steam'),
      ]);
    }
    for (final x in c) {
      if (fs.dirExists(pjoin(x, 'steamapps'))) return x;
    }
    return null;
  }

  /// The Steam client binary (`steam.exe` on Windows, `steam.sh` / `steam` on Linux); null when not found.
  String? steamExecutable() {
    final r = root();
    if (windows) {
      final regExe = registry.value(r'HKEY_CURRENT_USER\Software\Valve\Steam', 'SteamExe');
      if (regExe != null && regExe.isNotEmpty) {
        final norm = regExe.replaceAll('/', r'\');
        if (fs.exists(norm)) return norm;
        if (fs.exists(regExe)) return regExe;
      }
      if (r != null) {
        final p = pjoin(r, 'steam.exe');
        if (fs.exists(p)) return p;
      }
      return null;
    }
    final normRoot = r?.replaceAll(r'\', '/');
    final sandboxed = normRoot != null && (normRoot.contains('/.var/app/') || normRoot.contains('/snap/steam/'));
    for (final candidate in <String>[
      '/usr/bin/steam',
      '/usr/local/bin/steam',
      '/bin/steam',
      '/snap/bin/steam',
      if (r != null && !sandboxed) pjoin(r, 'steam.sh'),
      if (r != null && !sandboxed) pjoin(r, 'steam'),
    ]) {
      if (fs.exists(candidate)) return candidate;
    }
    return null;
  }

  /// Resolves a relative executable path (e.g. `CoDMP.exe` or `ShareThePain/System/Postal2MP.exe`) inside a Steam
  /// app's install directory, checking direct path, case-insensitive segments, and common subdirectories for bare names.
  String? appExecutable(SteamApp app, String relExe) {
    final clean = relExe.trim().replaceAll(r'\', '/');
    if (clean.isEmpty || clean.contains('..') || clean.startsWith('/')) return null;
    final segs = clean.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) return null;

    String? resolveFrom(String baseDir, List<String> parts) {
      var cur = baseDir;
      for (final s in parts) {
        cur = pjoin(cur, s);
      }
      if (fs.exists(cur)) return cur;
      var dir = baseDir;
      for (var i = 0; i < parts.length; i++) {
        final want = parts[i].toLowerCase();
        final isLast = i == parts.length - 1;
        final items = isLast ? fs.files(dir) : fs.dirs(dir);
        final hit = items.where((c) => c.toLowerCase() == want).firstOrNull;
        if (hit == null) return null;
        dir = pjoin(dir, hit);
      }
      return fs.exists(dir) ? dir : null;
    }

    final direct = resolveFrom(app.dir, segs);
    if (direct != null) return direct;
    if (segs.length == 1) {
      for (final sub in const <List<String>>[
        ['GameData'],
        ['System'],
        ['Main'],
        ['Binaries'],
        ['Binaries', 'Win32'],
        ['Binaries', 'Win64'],
      ]) {
        final hit = resolveFrom(app.dir, [...sub, segs.single]);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  /// Every steamapps folder: Steam's own and each existing "path" of libraryfolders.vdf (under 1 MB, one spelling per folder).
  List<String> libraries(String root) {
    final res = [pjoin(root, 'steamapps')];
    final b = fs.read(pjoin(pjoin(root, 'steamapps'), 'libraryfolders.vdf'), max: 1000000 - 1);
    if (b == null) return res;
    for (final m in RegExp(r'"path"\s+"([^"]+)"').allMatches(utf8.decode(b, allowMalformed: true)).take(64)) {
      final p = pjoin(m.group(1)!.replaceAll(r'\\', r'\'), 'steamapps');
      if (fs.dirExists(p) && !res.any((r) => pnorm(r) == pnorm(p))) res.add(p);
    }
    return res;
  }

  /// The apps that are completely installed (StateFlags bit 4), manifests under 200 KB, installdir a plain name (G12).
  List<SteamApp> installed() => installedSteps().whereType<SteamApp>().toList();

  /// [installed] one manifest at a time, null after a manifest that is no app, so a caller can give the event loop back (08 G12a).
  Iterable<SteamApp?> installedSteps() sync* {
    final r = root();
    if (r == null) return;
    var n = 0;
    final manifest = RegExp(r'^appmanifest_\d+\.acf$', caseSensitive: false);
    for (final lib in libraries(r)) {
      yield null;
      for (final f in fs.files(lib)) {
        if (!manifest.hasMatch(f)) continue;
        final b = fs.read(pjoin(lib, f), max: 200000);
        if (b == null) {
          yield null;
          continue;
        }
        final t = utf8.decode(b, allowMalformed: true);
        final id = int.tryParse(acfField(t, 'appid')), fl = int.tryParse(acfField(t, 'StateFlags'));
        if (id == null || fl == null || fl & 4 == 0) {
          yield null;
          continue;
        }
        final dir = acfField(t, 'installdir');
        if (dir.isEmpty || dir.contains('/') || dir.contains(r'\') || dir.contains('..')) {
          yield null;
          continue;
        }
        yield SteamApp(id, acfField(t, 'name'), pjoin(pjoin(lib, 'common'), dir));
        if (++n >= 2000) return;
      }
    }
  }

  /// The install folder of a completely installed Steam app (StateFlags bit 4), or null when not found.
  String? appInstallDir(int appId) {
    final r = root();
    if (r == null || appId <= 0) return null;
    for (final lib in libraries(r)) {
      final b = fs.read(pjoin(lib, 'appmanifest_$appId.acf'), max: 200000);
      if (b == null) continue;
      final t = utf8.decode(b, allowMalformed: true);
      final fl = int.tryParse(acfField(t, 'StateFlags'));
      if (fl == null || fl & 4 == 0) continue;
      final dir = acfField(t, 'installdir');
      if (dir.isEmpty || dir.contains('/') || dir.contains(r'\') || dir.contains('..')) continue;
      return pjoin(pjoin(lib, 'common'), dir);
    }
    return null;
  }

  /// A workshop item folder, null when not there.
  String? workshopItem(int appId, int id) {
    final r = root();
    if (r == null || appId <= 0 || id <= 0) return null;
    for (final lib in libraries(r)) {
      final p = pjoin(lib, 'workshop/content/$appId/$id');
      if (fs.dirExists(p)) return p;
    }
    return null;
  }
}
