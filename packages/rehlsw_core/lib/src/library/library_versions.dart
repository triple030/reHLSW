/// Version notes (08-library G21) and the Half-Life engine version (G22), bounded reads only, off the UI thread.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/catalog.dart';
import 'library_fs.dart';

const int maxIniBytes = 2 * 1024 * 1024;
const int maxProgramScan = 16 * 1024 * 1024;

/// Game key -> where its version is read.
const Map<String, String> versionRules = {
  'ut2004': 'ini', 'ut99': 'dll', 'quake3': 'exestr', 'wolfenstein_et': 'exestr', 'rtcw': 'exestr',
};

/// The version text inside a program (G21a) in the form of the server list's Version column: Q3 1.32 and ioq3 1.36 as
/// 1.32 and 1.36, ET Legacy v2.83.2 as 2.83.2, ET 2.60b, Wolf 1.41b-MP as 1.41b.
final Map<String, List<(RegExp, String)>> exeStrings = {
  'quake3': [
    (RegExp(r'Q3 (1\.\d\d[a-z]?)(?![A-Za-z0-9])'), ''),
    (RegExp(r'ioq3 (1\.\d\d)(?![0-9])'), ''),
    (RegExp(r'Quake3e (1\.\d\d[a-z]?)(?![A-Za-z0-9])', caseSensitive: false), ''),
    (RegExp(r'CNQ3 (1\.\d\d(?:\.\d)?)(?![0-9])', caseSensitive: false), ''),
    (RegExp(r'oDFe (1\.\d\d(?:\.\d)?)(?![0-9])', caseSensitive: false), ''),
  ],
  'wolfenstein_et': [(RegExp(r'ET Legacy v(\d\.\d\d(?:\.\d{1,3})?)(?![0-9])'), ''), (RegExp(r'ET (2\.\d\d[a-z]?) win'), '')],
  'rtcw': [(RegExp(r'Wolf (1\.\d\d?[a-z]?)-MP'), '')],
};

final RegExp _ut99DllRx = RegExp(r'Unreal Tournament v(4\d\d)(?![0-9])');

class GameVersions {
  GameVersions(this.fs, {this.catalog});
  final LibFs fs;
  final Catalog? catalog;
  final Map<String, String> _gold = {};

  static bool has(String key) => versionRules.containsKey(key);

  /// The version note of a program ("3374", "469", "1.32") or "".
  String detect(String gameKey, String exe) {
    final rule = versionRules[gameKey];
    if (exe.isEmpty || rule == null) return '';
    try {
      final dir = pdir(exe);
      switch (rule) {
        case 'ini':
          final sys = _systemDir(dir);
          final v = fromBuild(pjoin(sys, 'Build.ini'));
          return v.isNotEmpty ? v : fromManifest(pjoin(sys, 'Manifest.ini'));
        case 'dll':
          final sys = _systemDir(dir);
          final v = scanUtf16(pjoin(sys, 'Engine.dll'), _ut99DllRx);
          return v.isNotEmpty ? v : fromManifest(pjoin(sys, 'Manifest.ini'));
        case 'exestr':
          final text = latin1.decode(_bounded(exe, maxProgramScan));
          for (final (rx, prefix) in exeStrings[gameKey] ?? const <(RegExp, String)>[]) {
            final m = rx.firstMatch(text);
            if (m != null) return '$prefix${m.group(1)}';
          }
          return '';
        case 'fileversion':
          final v = fileVersionOf(exe);
          return v.endsWith('.0') ? v.substring(0, v.length - 2) : v;
      }
    } on Object {
      return '';
    }
    return '';
  }

  String _systemDir(String dir) => fs.exists(pjoin(dir, 'Build.ini')) || fs.exists(pjoin(dir, 'Manifest.ini')) || fs.exists(pjoin(dir, 'Engine.dll'))
      ? dir
      : pjoin(pdir(dir), 'System');

  Uint8List _bounded(String path, int max) => fs.head(path, max) ?? Uint8List(0);

  /// The first match (group 1) of an ASCII pattern in the first 16 MB of a file.
  String scan(String path, RegExp rx) => rx.firstMatch(latin1.decode(_bounded(path, maxProgramScan)))?.group(1) ?? '';

  /// The first match in the UTF-16LE printable ASCII runs of the first 16 MB (both byte alignments).
  String scanUtf16(String path, RegExp rx) {
    final b = _bounded(path, maxProgramScan);
    final len = b.length;
    final buf = Uint8List(512);
    for (var off = 0; off < 2 && off + 1 < len; off++) {
      var p = off;
      while (p + 1 < len) {
        if (b[p + 1] != 0 || b[p] < 0x20 || b[p] > 0x7E) {
          p += 2;
          continue;
        }
        final start = p;
        while (p + 1 < len && b[p + 1] == 0 && b[p] >= 0x20 && b[p] <= 0x7E) {
          p += 2;
        }
        final chars = (p - start) >> 1;
        if (chars < 3) continue;
        final String text;
        if (chars <= buf.length) {
          for (var i = 0; i < chars; i++) {
            buf[i] = b[start + (i << 1)];
          }
          text = String.fromCharCodes(buf, 0, chars);
        } else {
          final big = Uint8List(chars);
          for (var i = 0; i < chars; i++) {
            big[i] = b[start + (i << 1)];
          }
          text = String.fromCharCodes(big);
        }
        final m = rx.firstMatch(text);
        if (m != null) return m.group(1)!;
      }
    }
    return '';
  }

  String _text(String path) => utf8.decode(_bounded(path, maxIniBytes), allowMalformed: true);

  static String _digits(String s) {
    s = s.trim();
    var i = 0;
    while (i < s.length && i < 6 && s.codeUnitAt(i) >= 48 && s.codeUnitAt(i) <= 57) {
      i++;
    }
    return i >= 3 && (i == s.length || !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(s[i])) ? s.substring(0, i) : '';
  }

  /// Label=UT2004_v3374_... in [BuildVersion].
  String fromBuild(String path) {
    var sec = '';
    for (final raw in _text(path).split('\n')) {
      final t = raw.trim();
      if (t.startsWith('[')) {
        sec = t;
        continue;
      }
      if (sec.toLowerCase() == '[buildversion]' && t.toLowerCase().startsWith('label=')) {
        final p = t.substring(6).split('_');
        return p.length > 1 && p[1].length > 1 && p[1][0] == 'v' ? _digits(p[1].substring(1)) : '';
      }
    }
    return '';
  }

  /// Version=3369 in [Setup], [UT2004], or [UnrealTournament].
  String fromManifest(String path) {
    var sec = '';
    for (final raw in _text(path).split('\n')) {
      final t = raw.trim();
      if (t.startsWith('[')) {
        sec = t.toLowerCase();
        continue;
      }
      if ((sec == '[setup]' || sec == '[ut2004]' || sec == '[unrealtournament]') && t.toLowerCase().startsWith('version=')) {
        final d = _digits(t.substring(8));
        if (d.isNotEmpty) return d;
      }
    }
    return '';
  }

  /// Detects a version using the game's rule (G21), falling back to the PE FileVersion for other games.
  String detectAny(String gameKey, String exe) {
    if (exe.isEmpty) return '';
    final specific = detect(gameKey, exe);
    if (specific.isNotEmpty || has(gameKey) || gameKey == 'halflife_won' || gameKey == 'halflife_steam' || gameKey == 'halflife_xash3d') {
      return specific;
    }
    final fv = fileVersionOf(exe);
    if (fv.isEmpty || fv == '0.0.0.0') return '';
    return fv.endsWith('.0') ? fv.substring(0, fv.length - 2) : fv;
  }

  static String _clean(String s) {
    // a version is a few digits: a longer foreign line is cut first (16 X5a, the digit runs below would be quadratic)
    if (s.length > 200) s = s.substring(0, 200);
    final m = RegExp(r'(\d+)\s*[.,]\s*(\d+)\s*[.,]\s*(\d+)\s*[.,]\s*(\d+)').firstMatch(s);
    if (m != null) return '${m.group(1)}.${m.group(2)}.${m.group(3)}.${m.group(4)}';
    // G21b: newer programs write 2 or 3 parts (Arma 3 "2.22", UZDoom "5.0.3")
    final short = RegExp(r'^[\s\x00]*(\d{1,5}(?:\.\d{1,6}){1,2})(?![\d.])').firstMatch(s);
    return short?.group(1) ?? '';
  }

  /// The FileVersion string of the version resource (UTF-16), "" when none: the resource section found through the PE section
  /// table by bounded seeks (programs of any size, G21b), else the first 16 MB.
  String fileVersionOf(String exe) {
    final sz = fs.size(exe);
    if (sz == null) return '';
    final rsrc = resourceSectionOf(exe);
    if (rsrc != null) {
      final v = fileVersionIn(rsrc);
      if (v.isNotEmpty) return v;
    }
    if (sz > maxProgramScan) return '';
    final d = fs.read(exe, max: maxProgramScan);
    return d == null ? '' : fileVersionIn(d);
  }

  /// The bytes of the resource section of a PE program (at most 16 MB), read by seeks; null when it is no PE or has none.
  Uint8List? resourceSectionOf(String exe) {
    final src = fs.openRead(exe);
    if (src == null) return null;
    try {
      final len = src.length;
      Uint8List at(int off, int n) => off < 0 || off + n > len ? Uint8List(0) : src.read(off, n);
      final mz = at(0, 64);
      if (mz.length != 64 || mz[0] != 0x4D || mz[1] != 0x5A) return null;
      final pe = ByteData.sublistView(mz).getUint32(0x3C, Endian.little);
      final head = at(pe, 24);
      if (head.length != 24 || head[0] != 0x50 || head[1] != 0x45 || head[2] != 0 || head[3] != 0) return null;
      final hb = ByteData.sublistView(head);
      final sections = hb.getUint16(6, Endian.little), optSize = hb.getUint16(20, Endian.little);
      if (sections == 0 || sections > 96 || optSize < 96 || optSize > 4096) return null;
      final opt = at(pe + 24, optSize);
      if (opt.length != optSize) return null;
      final ob = ByteData.sublistView(opt);
      final magic = ob.getUint16(0, Endian.little);
      final dirAt = magic == 0x20B ? 112 : (magic == 0x10B ? 96 : -1);
      // data directory 2: resources
      if (dirAt < 0 || dirAt + 3 * 8 > optSize) return null;
      final rva = ob.getUint32(dirAt + 16, Endian.little), rsize = ob.getUint32(dirAt + 20, Endian.little);
      if (rva == 0 || rsize == 0) return null;
      final table = at(pe + 24 + optSize, sections * 40);
      if (table.length != sections * 40) return null;
      final tb = ByteData.sublistView(table);
      for (var i = 0; i < sections; i++) {
        final va = tb.getUint32(i * 40 + 12, Endian.little), raw = tb.getUint32(i * 40 + 16, Endian.little);
        final ptr = tb.getUint32(i * 40 + 20, Endian.little);
        if (rva < va || rva >= va + raw) continue;
        final off = ptr + (rva - va);
        final n = [rsize, raw - (rva - va), maxProgramScan].reduce((a, b) => a < b ? a : b);
        final b = at(off, n);
        return b.length == n ? b : null;
      }
      return null;
    } on Object {
      return null;
    } finally {
      src.close();
    }
  }

  /// 08 G52: the ProductName of the version resource (UTF-16), else FileDescription; "" when none. Bounded as [fileVersionOf].
  String productNameOf(String exe) {
    final sz = fs.size(exe);
    if (sz == null) return '';
    final d = resourceSectionOf(exe) ?? (sz <= maxProgramScan ? fs.read(exe, max: maxProgramScan) : null);
    if (d == null) return '';
    for (final k in const ['ProductName', 'FileDescription']) {
      final v = versionTextIn(d, k);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  /// A text value [key] of a version resource in program bytes: printable, trimmed, at most 60 characters; "" when none.
  static String versionTextIn(Uint8List d, String key) {
    final k = Uint8List((key.length + 1) * 2);
    for (var i = 0; i < key.length; i++) {
      k[2 * i] = key.codeUnitAt(i);
    }
    for (var i = 0; i + k.length < d.length; i++) {
      if (d[i] != k[0]) continue;
      var j = 1;
      while (j < k.length && d[i + j] == k[j]) {
        j++;
      }
      if (j < k.length) continue;
      final s = (i + k.length + 3) & ~3;
      final units = <int>[];
      for (var x = s; x + 1 < d.length && units.length < 120; x += 2) {
        final u = d[x] | (d[x + 1] << 8);
        if (u == 0) break;
        units.add(u);
      }
      final v = String.fromCharCodes(units).trim();
      if (v.isNotEmpty && v.length <= 60 && !v.codeUnits.any((c) => c < 0x20 || (c >= 0x7F && c <= 0x9F))) return v;
    }
    return '';
  }

  /// The FileVersion value in program bytes.
  static String fileVersionIn(Uint8List d) {
    const key = 'FileVersion\x00';
    final k = Uint8List(key.length * 2);
    for (var i = 0; i < key.length; i++) {
      k[2 * i] = key.codeUnitAt(i);
    }
    for (var i = 0; i + k.length < d.length; i++) {
      if (d[i] != k[0]) continue;
      var j = 1;
      while (j < k.length && d[i + j] == k[j]) {
        j++;
      }
      if (j < k.length) continue;
      final s = (i + k.length + 3) & ~3;
      if (s >= d.length) return '';
      final len = (d.length - s < 80 ? d.length - s : 80) & ~1;
      final units = [for (var x = 0; x < len; x += 2) d[s + x] | (d[s + x + 1] << 8)];
      final v = _clean(String.fromCharCodes(units));
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  String _infValue(String path, String key) {
    final b = fs.read(path, max: 64 * 1024);
    if (b == null) return '';
    for (final line in latin1.decode(b).split('\n').take(100)) {
      final t = line.trim();
      if (t.toLowerCase().startsWith(key.toLowerCase())) return _clean(t.substring(key.length));
    }
    return '';
  }

  /// Engine version like 1.1.1.0 of a program (G22): steam.inf next to a Steam hl.exe, its FileVersion, sierra.inf; another launcher
  /// only through the launchers table; "" when it cannot be told.
  String goldVersionOf(String exe) {
    if (exe.isEmpty) return '';
    final hit = _gold[exe];
    if (hit != null) return hit;
    var v = '';
    final name = pname(exe).toLowerCase();
    if (name == 'hl.exe') {
      v = _infValue(pjoin(pjoin(pdir(exe), 'valve'), 'steam.inf'), 'PatchVersion');
      if (v.isEmpty) v = fileVersionOf(exe);
      if (v.isEmpty) {
        final inf = pjoin(pdir(exe), 'sierra.inf');
        final patch = _infValue(inf, 'PatchVersion');
        v = patch.isNotEmpty ? patch : _infValue(inf, 'Version=');
      }
    } else {
      v = fileVersionOf(exe);
      v = v.isNotEmpty ? (catalog?.byName('Half-Life (Steam)')?.launchers?['$name $v'] ?? '') : '';
    }
    if (_gold.length > 2000) _gold.clear();
    _gold[exe] = v;
    return v;
  }

  /// Protocol of a version from the builds table; 0 = not known, never guessed.
  int protocolOf(String version) => version.isEmpty ? 0 : int.tryParse(catalog?.byName('Half-Life (Steam)')?.builds?[version] ?? '') ?? 0;

  /// A hl.exe of a Steam install is the Steam build (48), else the protocol of its version.
  int protocolOfExe(String exe) => exe.replaceAll('/', r'\').toLowerCase().contains(r'\steamapps\common\') ? 48 : protocolOf(goldVersionOf(exe));

  /// The version set by hand wins over the program file.
  int protocolOfGame(String goldVersion, String exe) {
    final p = protocolOf(goldVersion);
    return p > 0 ? p : protocolOfExe(exe);
  }

  /// The versions of the builds table with their protocol, newest first.
  List<(String, int)> known() {
    final b = catalog?.byName('Half-Life (Steam)')?.builds;
    if (b == null) return const [];
    final l = [for (final kv in b.entries) if ((int.tryParse(kv.value) ?? 0) > 0) (kv.key, int.parse(kv.value))];
    l.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : b.$1.compareTo(a.$1));
    return l;
  }
}
