/// My games (08-library G1 to G8, G15, G45): the entries of library.json, shown titles and notes, remove and uninstall.
library;

import 'dart:convert';

import '../common/json_bounded.dart';
import '../common/plain_failure.dart';
import '../join/join_args.dart' show splitOptions;
import '../servers/server_rows.dart' show compareGameNames;
import 'library_fs.dart';

/// The marker file of a folder reHLSW created: only such folders are deleted (G3).
const String gameMarker = '.rehlsw-game';

/// The uninstall scripts a game may bring (run only for a complete game reHLSW installed, fixed arguments, 60 s).

/// library.json is read up to this size.
const int maxLibraryFile = 16 * 1024 * 1024;

/// One game of the library as library.json stores it (G45).
class LibraryEntry {
  LibraryEntry({required this.id, DateTime? installedOn}) : installedOn = installedOn ?? DateTime.now();
  String id;
  String title = '', path = '';
  int sizeBytes = 0;
  String language = 'English', launchOptions = '';
  List<String>? joinParams;
  String joinExtra = '', clientName = '', clientSource = '', clientRelease = '', clientSha = '', goldVersion = '';
  String? buildVersion;
  String connectArgs = '', playerName = '', gameKey = '';
  DateTime installedOn;
  bool manual = false, incomplete = false;
  String serverVersion = '', workingDirectory = '', exePath = '';
  bool? useSteam;
  String? launcher, joinLauncher;
  Map<String, String>? launchIds;
  int steamAppId = 0;
  bool paramsInOptions = false;
  String iconFile = '', configPath = '';
  bool? showVersion, listed, listMods;
  bool iconCustom = false;

  /// The shown version typed in Game Options (G23f); "" = automatic.
  String customVersion = '';

  /// Detected mod or game-content version (e.g. from liblist.gam or a versioned mod folder); "" = none.
  String modVersion = '';

  static String _dt(DateTime t) {
    // G1d: written as local time without a zone (the old form); a UTC time (read with an offset) is turned local first
    final d = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final base = '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
    if (d.millisecond == 0 && d.microsecond == 0) return base;
    return '$base.${(d.millisecond * 1000 + d.microsecond).toString().padLeft(6, '0')}0';
  }

  Map<String, Object?> toJson() => {
        'Id': id,
        'Title': title,
        'Path': path,
        'SizeBytes': sizeBytes,
        'Language': language,
        'LaunchOptions': launchOptions,
        'JoinParams': joinParams,
        'JoinExtra': joinExtra,
        'ClientName': clientName,
        'ClientSource': clientSource,
        'ClientRelease': clientRelease,
        'ClientSha': clientSha,
        'GoldVersion': goldVersion,
        'BuildVersion': buildVersion,
        'ConnectArgs': connectArgs,
        'PlayerName': playerName,
        'GameKey': gameKey,
        'InstalledOn': _dt(installedOn),
        'Manual': manual,
        'Incomplete': incomplete,
        'ServerVersion': serverVersion,
        'WorkingDirectory': workingDirectory,
        'ExePath': exePath,
        'UseSteam': useSteam,
        'Launcher': launcher,
        'JoinLauncher': joinLauncher,
        'LaunchIds': launchIds,
        'SteamAppId': steamAppId,
        'ParamsInOptions': paramsInOptions,
        'IconFile': iconFile,
        'ConfigPath': configPath,
        'ShowVersion': showVersion,
        'Listed': listed,
        'ListMods': listMods,
        'IconCustom': iconCustom,
        // G45: only when set, so a library without one keeps the old form
        if (customVersion.isNotEmpty) 'CustomVersion': customVersion,
        if (modVersion.isNotEmpty) 'ModVersion': modVersion,
      };

  static String _s(Map<dynamic, dynamic> m, String k, [int max = 2000]) {
    final v = m[k];
    if (v is! String) return '';
    return v.length > max ? v.substring(0, max) : v;
  }

  static bool? _b(Map<dynamic, dynamic> m, String k) => m[k] is bool ? m[k] as bool : null;
  static final RegExp _idRx = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  /// An entry of library.json; null when it is not a usable entry (no valid id). Every text is cut.
  static LibraryEntry? fromJson(Object? o) {
    if (o is! Map) return null;
    final id = _s(o, 'Id', 40);
    if (!_idRx.hasMatch(id)) return null;
    final e = LibraryEntry(id: id.toLowerCase(), installedOn: DateTime.tryParse(_s(o, 'InstalledOn', 40)) ?? DateTime(2000));
    e
      ..title = _s(o, 'Title', 200)
      ..path = _s(o, 'Path')
      ..sizeBytes = o['SizeBytes'] is int && (o['SizeBytes'] as int) >= 0 ? o['SizeBytes'] as int : 0
      ..language = o['Language'] is String ? _s(o, 'Language', 40) : 'English'
      ..launchOptions = _s(o, 'LaunchOptions')
      ..joinParams = o['JoinParams'] is List ? [for (final x in (o['JoinParams'] as List).take(100)) if (x is String) x.length > 200 ? x.substring(0, 200) : x] : null
      ..joinExtra = _s(o, 'JoinExtra')
      ..clientName = _s(o, 'ClientName', 100)
      ..clientSource = _s(o, 'ClientSource', 400)
      ..clientRelease = _s(o, 'ClientRelease', 100)
      ..clientSha = _s(o, 'ClientSha', 64)
      ..goldVersion = _s(o, 'GoldVersion', 40)
      ..buildVersion = o['BuildVersion'] is String ? _s(o, 'BuildVersion', 40) : null
      ..connectArgs = _s(o, 'ConnectArgs', 200)
      ..playerName = _s(o, 'PlayerName', 64)
      ..gameKey = _s(o, 'GameKey', 40)
      ..manual = o['Manual'] == true
      ..incomplete = o['Incomplete'] == true
      ..serverVersion = _s(o, 'ServerVersion', 100)
      ..workingDirectory = _s(o, 'WorkingDirectory')
      ..exePath = _s(o, 'ExePath')
      ..useSteam = _b(o, 'UseSteam')
      ..launcher = o['Launcher'] is String ? _s(o, 'Launcher', 40) : null
      ..joinLauncher = o['JoinLauncher'] is String ? _s(o, 'JoinLauncher', 40) : null
      ..launchIds = o['LaunchIds'] is Map
          ? {
              for (final kv in (o['LaunchIds'] as Map).entries.take(20))
                if (kv.key is String && kv.value is String && (kv.key as String).length <= 40 && (kv.value as String).length <= 200) kv.key as String: kv.value as String
            }
          : null
      ..steamAppId = o['SteamAppId'] is int && (o['SteamAppId'] as int) > 0 && (o['SteamAppId'] as int) < 100000000 ? o['SteamAppId'] as int : 0
      ..paramsInOptions = o['ParamsInOptions'] == true
      ..iconFile = _s(o, 'IconFile')
      ..configPath = _s(o, 'ConfigPath')
      ..showVersion = _b(o, 'ShowVersion')
      ..listed = _b(o, 'Listed')
      ..listMods = _b(o, 'ListMods')
      ..iconCustom = o['IconCustom'] == true
      ..customVersion = o['CustomVersion'] is String ? (shownVersionOk(o['CustomVersion'] as String) ?? '') : ''
      ..modVersion = o['ModVersion'] is String ? (shownVersionOk(o['ModVersion'] as String) ?? '') : '';
    return e;
  }

  /// A copy with a new id (Duplicate, G7): title + " (copy)".
  LibraryEntry duplicate(String newId) {
    final c = fromJson(jsonDecode(jsonEncode(toJson())))!;
    c.id = newId;
    c.title = '$title (copy)';
    return c;
  }
}

/// Longest shown version of Game Options (G23f).
const int maxShownVersion = 40;

/// A typed shown version with the blanks around it cut; null when it is refused (G23f): longer than [maxShownVersion]
/// or with a control character (C0, DEL, C1) or a Unicode format character (direction marks could turn a shown name
/// around).
String? shownVersionOk(String typed) {
  final v = typed.trim();
  if (v.length > maxShownVersion) return null;
  for (final c in v.runes) {
    if (c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0xAD || c == 0x061C || c == 0x180E || (c >= 0x200B && c <= 0x200F) || (c >= 0x2028 && c <= 0x202E) || (c >= 0x2060 && c <= 0x206F) || c == 0xFEFF || (c >= 0xFFF9 && c <= 0xFFFB)) {
      return null;
    }
  }
  return v;
}

/// An install through Steam (G6d): its program below a `steamapps` folder, or a Steam app without a program (G13b).
bool isSteamInstall(LibraryEntry g) => g.exePath.trim().isEmpty ? steamWithoutProgram(g) : inSteamApps(g.exePath);

/// The engine tail of a title: "(WON ...)", "(Steam)", "(Xash3D)", "retail (WON ...)" (G6).
final RegExp versionTailRx = RegExp(r'\s*(retail\s*)?\((WON[^)]*|Steam|Xash3D)\)\s*$');

/// The tails a client name loses as a note (G6e): " (64 bit)", " (32 bit)", " installer".
final RegExp _clientTailRx = RegExp(r'\s*\((?:64 bit|32 bit)\)\s*$|\s+installer\s*$', caseSensitive: false);

/// The installer wrapper of a client name that is no version (G6e).
final RegExp _clientWrapperRx = RegExp(r'\(OldUnreal\)\s*$', caseSensitive: false);

/// The user chose "Game executable" in the options and there is one: the program starts, never Steam (08 G13a).
bool startsDirect(LibraryEntry g) => g.useSteam == false && g.exePath.isNotEmpty;

/// Steam starts this entry: chosen in the options, else a Steam copy (G13a); a Steam find without a program always (G13b).
bool startsUsingSteam(LibraryEntry g) => steamWithoutProgram(g) || (g.useSteam ?? (g.steamAppId > 0 || inSteamApps(g.exePath)));

/// True when [exePath] names a Xash3D-FWGS executable (`xash3d.exe`, `xash3d`, or `xash3d.sh`).
bool isXash3DExe(String exePath) {
  final base = pname(exePath.trim()).toLowerCase();
  return base == 'xash3d.exe' || base == 'xash3d' || base == 'xash3d.sh';
}

/// True when [g] is a Xash3D-FWGS entry (by gameKey or executable name).
bool isXash3DEntry(LibraryEntry g) => g.gameKey == 'halflife_xash3d' || isXash3DExe(g.exePath);

/// True when [candidate] repeats the trailing version token already shown at the end of [title]
/// (for example "Adrenaline Gamer 6.6" + "6.6", "Counter-Strike 1.3" + "1.3", "ESF Beta 1.2" + "beta1.2").
bool isRedundantTitleVersion(String title, String candidate) {
  final t = title.trim().toLowerCase();
  final c = candidate.trim().toLowerCase();
  if (t.isEmpty || c.isEmpty) return false;
  if (t == c) return true;
  if (t.endsWith(' $c') || t.endsWith('-$c') || t.endsWith(' v$c')) return true;
  final cCompact = c.replaceAll(RegExp(r'[\s\-_]+'), '');
  if (cCompact.length >= 2) {
    final tTokens = t.split(RegExp(r'\s+'));
    if (tTokens.length >= 2) {
      final last1 = tTokens.last.replaceAll(RegExp(r'[\-_]+'), '');
      if (last1 == cCompact || (last1.startsWith('v') && last1.substring(1) == cCompact)) return true;
      final last2 = '${tTokens[tTokens.length - 2]}${tTokens.last}'.replaceAll(RegExp(r'[\-_]+'), '');
      if (last2 == cCompact) return true;
    }
  }
  return false;
}

/// True when [g] is a Steam Half-Life or GoldSrc mod install (incl. CS 1.6, Sven Co-op) with a local executable.
bool isSteamHalfLifeEntry(LibraryEntry g) {
  final exe = g.exePath.trim();
  if (exe.isEmpty) return false;
  if (isXash3DEntry(g)) return false;
  if (const <String>{'halflife_steam', 'counterstrike16', 'cs_cz', 'dod_13', 'tfc', 'svencoop'}.contains(g.gameKey)) return true;
  final p = exe.replaceAll('/', r'\').toLowerCase();
  return p.contains(r'\steamapps\common\') && (p.endsWith(r'\hl.exe') || p.endsWith(r'\hl_linux'));
}

/// Joins by Steam (08 G13c): "Join servers with" Steam, or never set and the start is by Steam. Without a program, always.
/// Steam Half-Life and its mods (incl. CS 1.6) with a local executable default to joining via the executable when unset,
/// while honoring an explicit Steam choice in Game Options.
bool joinsUsingSteam(LibraryEntry g) =>
    g.exePath.trim().isEmpty ||
    (g.joinLauncher ?? (isSteamHalfLifeEntry(g) ? '' : (startsUsingSteam(g) ? 'steam' : ''))) == 'steam';

/// A Steam app with no program set: only Steam can start it, whatever an older save says (08 G13b).
bool steamWithoutProgram(LibraryEntry g) => g.exePath.trim().isEmpty && (g.steamAppId > 0 || (g.launchIds?['steam'] ?? '').isNotEmpty);

/// The library: entries in library.json (G1), own names in names.json, written whole.
class Library {
  Library(this.fs, this.folder);
  final LibFs fs;
  final String folder;
  final List<LibraryEntry> entries = [];
  final Map<String, String> aliases = {};

  /// User-removed game identities skipped by automatic startup rescans (`steam:<appId>`, `exe:<normPath>`).
  final Set<String> dismissed = <String>{};

  String get file => pjoin(folder, 'library.json');
  String get aliasFile => pjoin(folder, 'names.json');

  static String dismissedSteamKey(int appId) => 'steam:$appId';
  static String dismissedExeKey(String exe) => 'exe:${pnorm(exe)}';

  static String? _cleanDismissedKey(Object? x) {
    if (x is! String) return null;
    final s = x.trim();
    if (s.isEmpty || s.length > 2000) return null;
    if (s.startsWith('steam:')) {
      final id = int.tryParse(s.substring(6));
      return id != null && id > 0 && id < 100000000 ? 'steam:$id' : null;
    }
    if (s.startsWith('exe:')) {
      final norm = pnorm(s.substring(4));
      return norm.isNotEmpty ? 'exe:$norm' : null;
    }
    return null;
  }

  bool isDismissedSteam(int appId) => appId > 0 && dismissed.contains(dismissedSteamKey(appId));

  bool isDismissedExe(String exe) {
    final t = exe.trim();
    if (t.isEmpty) return false;
    if (dismissed.contains(dismissedExeKey(t))) return true;
    final real = fs.realPath(t);
    return real != t && dismissed.contains(dismissedExeKey(real));
  }

  /// True when any dismissed executable path sits inside [dir].
  bool isDismissedUnderDir(String dir) {
    final t = dir.trim();
    if (t.isEmpty) return false;
    final prefixes = <String>{
      pnorm(t),
      pnorm(fs.realPath(t)),
    }..removeWhere((p) => p.isEmpty);
    for (final k in dismissed) {
      if (!k.startsWith('exe:')) continue;
      final exeNorm = k.substring(4);
      for (final p in prefixes) {
        final pre = p.endsWith('/') ? p : '$p/';
        if (exeNorm.startsWith(pre)) return true;
      }
    }
    return false;
  }

  void undismissEntry(LibraryEntry e) {
    if (e.steamAppId > 0) dismissed.remove(dismissedSteamKey(e.steamAppId));
    undismissExe(e.exePath);
  }

  void undismissExe(String exe) {
    final t = exe.trim();
    if (t.isEmpty) return;
    dismissed.remove(dismissedExeKey(t));
    final real = fs.realPath(t);
    if (real != t) dismissed.remove(dismissedExeKey(real));
  }

  void clearDismissed() {
    dismissed.clear();
  }

  /// library.json was there but could not be read: it goes to library.json.bad before the first save over it (G1a).
  bool _unreadable = false;
  bool _aliasesUnreadable = false;
  bool _aliasesHeld = false;

  /// Reads library.json and names.json; a broken file gives an empty list (never throws).
  void load() {
    entries.clear();
    dismissed.clear();
    aliases.clear();
    final b = fs.read(file, max: maxLibraryFile);
    final size = fs.size(file) ?? 0;
    // G1c: there, not too big, yet not read: another program holds it; not broken, never written over this run
    _held = b == null && size > 0 && size <= maxLibraryFile;
    _unreadable = b == null && size > maxLibraryFile;
    if (b != null) {
      try {
        final o = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: maxLibraryFile, maxDepth: 6);
        if (o is List) {
          for (final x in o.take(5000)) {
            final e = LibraryEntry.fromJson(x);
            if (e != null && !entries.any((y) => y.id == e.id)) entries.add(e);
          }
        } else if (o is Map && o['Entries'] is List) {
          for (final x in (o['Entries'] as List).take(5000)) {
            final e = LibraryEntry.fromJson(x);
            if (e != null && !entries.any((y) => y.id == e.id)) entries.add(e);
          }
          if (o['Dismissed'] is List) {
            for (final x in (o['Dismissed'] as List).take(5000)) {
              final k = _cleanDismissedKey(x);
              if (k != null) dismissed.add(k);
            }
          }
        } else if (b.isNotEmpty) {
          _unreadable = true;
        }
      } on Object {
        // a broken file: empty list
        _unreadable = true;
      }
    }
    final a = fs.read(aliasFile, max: 1 << 20);
    final aExists = fs.exists(aliasFile);
    final aSize = fs.size(aliasFile);
    _aliasesUnreadable = a == null && aExists && aSize != null && aSize > (1 << 20);
    _aliasesHeld = a == null && aExists && !_aliasesUnreadable;
    if (a != null) {
      try {
        final o = boundedJson(utf8.decode(a, allowMalformed: true), maxDepth: 3);
        if (o is Map) {
          for (final kv in o.entries.take(5000)) {
            if (kv.key is String && kv.value is String && (kv.value as String).length <= 200) aliases[(kv.key as String).toLowerCase()] = kv.value as String;
          }
        } else if (a.isNotEmpty) {
          _aliasesUnreadable = true;
        }
      } on Object {
        _aliasesUnreadable = true;
      }
    }
    _svenCoop();
    _codIntroDefault();
  }

  /// Upgrades legacy bare `+com_introPlayed 1` tokens on CoD2/CoD4/WaW entries to `+set com_introPlayed 1`
  /// so `Com_StartupVariable` applies it before `Com_PlayIntroMovies` and the `Skip intro video` checkbox reflects it.
  /// Preserves unrelated arguments, quoting, explicit `+set com_introPlayed` values, and non-`1` values.
  void _codIntroDefault() {
    const codKeys = <String>{'callofduty2', 'callofduty4', 'callofduty_waw'};
    for (final e in entries) {
      if (!codKeys.contains(e.gameKey)) continue;
      final migrated = migrateCodIntroOption(e.launchOptions);
      if (migrated != e.launchOptions) {
        e.launchOptions = migrated;
      }
    }
  }

  /// Quote-aware migration of legacy bare `+com_introPlayed 1` inside [options] to `+set com_introPlayed 1`.
  static String migrateCodIntroOption(String options) {
    if (!options.toLowerCase().contains('+com_introplayed')) return options;
    final spans = <({int start, int end, String value, bool quoted})>[];
    var i = 0;
    final n = options.length;
    while (i < n) {
      while (i < n && (options[i] == ' ' || options[i] == '\t')) {
        i++;
      }
      if (i >= n) break;
      final start = i;
      if (options[i] == '"') {
        i++;
        final buf = StringBuffer();
        var closed = false;
        while (i < n) {
          if (options[i] == '\\' && i + 1 < n && options[i + 1] == '"') {
            buf.write('"');
            i += 2;
            continue;
          }
          if (options[i] == '"') {
            i++;
            closed = true;
            break;
          }
          buf.write(options[i]);
          i++;
        }
        if (!closed) return options;
        spans.add((start: start, end: i, value: buf.toString(), quoted: true));
      } else {
        while (i < n && options[i] != ' ' && options[i] != '\t') {
          if (options[i] == '"') return options;
          i++;
        }
        spans.add((start: start, end: i, value: options.substring(start, i), quoted: false));
      }
    }
    const setFlags = <String>{'+set', '+seta', '+setu', '+sets'};
    var hasExplicitSet = false;
    for (var k = 0; k + 2 < spans.length; k++) {
      if (!spans[k].quoted &&
          !spans[k + 1].quoted &&
          setFlags.contains(spans[k].value.toLowerCase()) &&
          spans[k + 1].value.toLowerCase() == 'com_introplayed') {
        hasExplicitSet = true;
        break;
      }
    }
    final barePairs = <({int start, int end})>[];
    for (var k = 0; k + 1 < spans.length; k++) {
      if (!spans[k].quoted &&
          spans[k].value.toLowerCase() == '+com_introplayed' &&
          spans[k + 1].value == '1') {
        barePairs.add((start: spans[k].start, end: spans[k + 1].end));
        k++;
      }
    }
    if (barePairs.isEmpty) return options;

    final out = StringBuffer();
    var cursor = 0;
    var replacedFirst = hasExplicitSet;
    for (final pair in barePairs) {
      var segStart = pair.start;
      var segEnd = pair.end;
      if (!replacedFirst) {
        out.write(options.substring(cursor, segStart));
        out.write('+set com_introPlayed 1');
        cursor = segEnd;
        replacedFirst = true;
      } else {
        // Drop redundant bare pair along with one adjacent space separator.
        if (segStart > cursor && options[segStart - 1] == ' ') {
          segStart--;
        } else if (segEnd < n && options[segEnd] == ' ') {
          segEnd++;
        }
        out.write(options.substring(cursor, segStart));
        cursor = segEnd;
      }
    }
    out.write(options.substring(cursor));
    return out.toString().trim();
  }

  /// 08 G12: Sven Co-op (Steam app 225840) is its own game; an entry made as Half-Life with -game svencoop moves
  /// over with the user's other options. Changed entries are written at the next save.
  void _svenCoop() {
    for (final e in entries) {
      if (e.steamAppId != 225840 || e.gameKey != 'halflife_steam') continue;
      if (e.manual || isRenamed(e.id)) continue;
      final exeName = pname(e.exePath.trim()).toLowerCase();
      if (exeName == 'hl.exe' || exeName == 'hl_linux') continue;
      e.gameKey = 'svencoop';
      // only the one pair goes; the rest of the user's line keeps its spacing and quotes
      e.launchOptions = e.launchOptions.replaceFirst(_svenGame, '').trim();
      if (e.title == 'Sven Co-op (Steam)') e.title = 'Sven Co-op';
    }
  }

  static final RegExp _svenGame = RegExp(r'(?<=^|\s)-game\s+"?svencoop"?(?=\s|$)\s*', caseSensitive: false);

  /// False after a save the folder did not take (read only, full disk, G1b): the entries stay for this run.
  bool saved = true;

  /// library.json could not be read at load though it is fine (another program held it, G1c): this run writes nothing.
  bool _held = false;
  bool get held => _held;

  void save() {
    if (_held) {
      saved = false;
      return;
    }
    const enc = JsonEncoder.withIndent('  ');
    if (_unreadable && fs.exists(file)) {
      try {
        fs.move(file, '$file.bad');
      } on Object {
        saved = false;
        return; // not kept aside: never written over (the entries stay for this run)
      }
    }
    _unreadable = false;
    final payload = dismissed.isEmpty
        ? <Object?>[for (final e in entries) e.toJson()]
        : <String, Object?>{
            'Entries': <Object?>[for (final e in entries) e.toJson()],
            'Dismissed': dismissed.toList()..sort(),
          };
    saved = _write(file, utf8.encode(enc.convert(payload)));
  }

  void saveAliases() {
    if (_aliasesHeld) {
      saved = false;
      return;
    }
    if (_aliasesUnreadable && fs.exists(aliasFile)) {
      try {
        fs.move(aliasFile, '$aliasFile.bad');
      } on Object {
        saved = false;
        return;
      }
    }
    _aliasesUnreadable = false;
    saved = _write(aliasFile, utf8.encode(jsonEncode(aliases)));
  }

  bool _write(String path, List<int> bytes) {
    try {
      fs.writeAtomic(path, bytes);
      return true;
    } on Object {
      return false; // G1b: a folder that takes no file keeps the entries in memory
    }
  }

  bool isRenamed(String id) => (aliases[id.toLowerCase()] ?? '').isNotEmpty;
  String titleOf(LibraryEntry g) => isRenamed(g.id) ? aliases[g.id.toLowerCase()]! : g.title;

  /// The own name of an entry; empty removes it.
  void rename(String id, String name) {
    final n = name.trim();
    if (n.isEmpty) {
      aliases.remove(id.toLowerCase());
    } else {
      aliases[id.toLowerCase()] = n.length > 200 ? n.substring(0, 200) : n;
    }
    saveAliases();
  }

  /// The name in the Games list without the engine tail; an own name stays as it is (G6).
  String shownTitle(LibraryEntry g) => isRenamed(g.id) ? titleOf(g) : titleOf(g).replaceFirst(versionTailRx, '');

  static String _launcherLabel(String k) => switch (k) {
    'steam' => 'Steam',
    'epic' => 'Epic',
    'gog' => 'GOG',
    'ubisoft' => 'Ubisoft',
    'ea' => 'EA',
    _ => k,
  };

  /// Formats [LibraryEntry.modVersion] with its explicit engine context tag (Option B):
  /// standalone Steam -> `5.26 (Steam)`, HL1 Steam mod -> `4.8 (HL Steam)`,
  /// WON mod -> `3.0 (WON 1.1.1.0)`, Xash3D mod -> `6.6 (Xash3D FWGS)`,
  /// client mod -> `0.45 (ioquake3)`, or bare `modVersion` when no engine context applies.
  String _modVersionLabel(LibraryEntry g, {String Function(LibraryEntry)? modOf, bool clean = true}) {
    final mv = g.modVersion.trim();
    final shownName = shownTitle(g);
    if (mv.isEmpty || isRedundantTitleVersion(shownName, mv)) return '';
    final isMod = (modOf?.call(g) ?? this.modOf(g)).isNotEmpty;
    final steam = isSteamInstall(g);
    final xash = isXash3DEntry(g);
    final base = isMod ? baseOf(g) : null;
    final exeName = pname(g.exePath.trim()).toLowerCase();
    final isHlExe = exeName == 'hl.exe' || exeName == 'hl_linux';

    var ctx = '';
    if (xash) {
      if (g.clientName.isNotEmpty) {
        final cn = clean ? clientNote(g) : g.clientName;
        if (cn.isNotEmpty) ctx = cn;
      }
      if (ctx.isEmpty && base != null && base.clientName.isNotEmpty) {
        final cn = clean ? clientNote(base) : base.clientName;
        if (cn.isNotEmpty) ctx = cn;
      }
      if (ctx.isEmpty) ctx = 'Xash3D FWGS';
    } else if (steam) {
      ctx = (isMod && (g.gameKey == 'halflife_steam' || isHlExe)) ? 'HL Steam' : 'Steam';
    } else {
      final m = versionTailRx.firstMatch(titleOf(g)) ?? versionTailRx.firstMatch(g.title);
      final retail = m != null && m.group(1) != null;
      if (g.goldVersion.isNotEmpty) {
        final gv = g.gameKey == 'halflife_won' ? 'WON ${g.goldVersion}' : g.goldVersion;
        ctx = retail ? '$gv retail' : gv;
      } else if (m != null) {
        ctx = retail ? '${m.group(2)} retail' : m.group(2)!;
      } else if (base != null && base.goldVersion.isNotEmpty) {
        ctx = base.gameKey == 'halflife_won' ? 'WON ${base.goldVersion}' : base.goldVersion;
      } else if (base != null) {
        final bm = versionTailRx.firstMatch(titleOf(base)) ?? versionTailRx.firstMatch(base.title);
        if (bm != null) {
          ctx = bm.group(2)!;
        } else if (g.clientName.isNotEmpty) {
          ctx = clean ? clientNote(g) : g.clientName;
        } else if (base.clientName.isNotEmpty) {
          ctx = clean ? clientNote(base) : base.clientName;
        } else if (g.gameKey == 'halflife_won') {
          ctx = 'WON';
        }
      } else if (g.clientName.isNotEmpty) {
        ctx = clean ? clientNote(g) : g.clientName;
      } else if (g.gameKey == 'halflife_won') {
        ctx = 'WON';
      }
    }
    if (ctx.isEmpty || ctx.toLowerCase() == mv.toLowerCase()) return mv;
    return '$mv ($ctx)';
  }

  /// The small note behind the name (G6, G6d, G23f): the shown version of the options, mod version with engine
  /// context (Option B), client name (G6e), read version (not of a Steam install), a retail tail; when two shown
  /// entries share a name, the tail, "Steam" / "HL Steam", the program.
  /// [clean]: the client name cleaned (G6e); false gives it as it is.
  String versionNote(LibraryEntry g, Iterable<LibraryEntry> shown, {String Function(LibraryEntry)? modOf, bool clean = true}) {
    if (g.showVersion == false) return '';
    final shownName = shownTitle(g);
    if (g.customVersion.isNotEmpty && !isRedundantTitleVersion(shownName, g.customVersion)) return g.customVersion;
    if (isRenamed(g.id) && g.showVersion != true) return '';
    final modLabel = _modVersionLabel(g, modOf: modOf, clean: clean);
    if (modLabel.isNotEmpty) return modLabel;
    if (g.clientName.isNotEmpty) {
      final cn = clean ? clientNote(g) : g.clientName;
      if (cn.isNotEmpty && !isRedundantTitleVersion(shownName, cn)) return cn;
    }
    final steam = isSteamInstall(g);
    final isMod = (modOf?.call(g) ?? this.modOf(g)).isNotEmpty;
    final xash = isXash3DEntry(g);
    if (xash && isMod) {
      final base = baseOf(g);
      if (base != null && base.clientName.isNotEmpty) {
        final cn = clean ? clientNote(base) : base.clientName;
        if (cn.isNotEmpty) return cn;
      }
      return 'Xash3D FWGS';
    }
    final build = (g.buildVersion ?? '').trim();
    final buildOk = build.isNotEmpty && !isRedundantTitleVersion(shownName, build);
    final cod4SteamBuild = g.gameKey == 'callofduty4' && g.exePath.trim().isNotEmpty;
    if ((!steam || cod4SteamBuild) && !xash && buildOk && !isMod) {
      return g.goldVersion.isNotEmpty ? (g.gameKey == 'halflife_won' ? 'WON ${g.goldVersion}' : g.goldVersion) : build;
    }
    final m = versionTailRx.firstMatch(titleOf(g)) ?? versionTailRx.firstMatch(g.title);
    if (m != null && m.group(1) != null) {
      if (g.goldVersion.isNotEmpty) return '${g.gameKey == 'halflife_won' ? 'WON ${g.goldVersion}' : g.goldVersion} retail';
      return '${m.group(2)} retail';
    }
    final name = shownName.toLowerCase();
    final same = [for (final o in shown) if (shownTitle(o).toLowerCase() == name) o];
    if (g.showVersion != true && same.length < 2) return '';
    final steamModVsStandalone = steam &&
        isMod &&
        (g.gameKey == 'halflife_steam' ||
            pname(g.exePath.trim()).toLowerCase() == 'hl.exe' ||
            pname(g.exePath.trim()).toLowerCase() == 'hl_linux') &&
        same.any((o) => o.id != g.id && isSteamInstall(o) && (modOf?.call(o) ?? this.modOf(o)).isEmpty);
    if (g.goldVersion.isNotEmpty) return g.gameKey == 'halflife_won' ? 'WON ${g.goldVersion}' : g.goldVersion;
    if (steamModVsStandalone) return 'HL Steam';
    if (m != null) return m.group(2)!;
    if (xash) {
      final base = isMod ? baseOf(g) : null;
      if (base != null && base.clientName.isNotEmpty) {
        final cn = clean ? clientNote(base) : base.clientName;
        if (cn.isNotEmpty) return cn;
      }
      return 'Xash3D FWGS';
    }
    if ((!steam || cod4SteamBuild) && buildOk) return build;
    if (steam) return 'Steam';
    final base = isMod ? baseOf(g) : null;
    if (base != null) {
      if (base.goldVersion.isNotEmpty) return base.gameKey == 'halflife_won' ? 'WON ${base.goldVersion}' : base.goldVersion;
      final bm = versionTailRx.firstMatch(titleOf(base)) ?? versionTailRx.firstMatch(base.title);
      if (bm != null) return bm.group(2)!;
      final baseBuild = (base.buildVersion ?? '').trim();
      if (!isSteamInstall(base) && baseBuild.isNotEmpty && !isRedundantTitleVersion(shownName, baseBuild)) return baseBuild;
    }
    if (g.gameKey == 'halflife_won') return 'WON';
    if (g.showVersion == true && g.clientRelease.isNotEmpty && !isRedundantTitleVersion(shownName, g.clientRelease)) return g.clientRelease;
    final exe = pname(g.exePath);
    final exeDiffers = {for (final o in same) pname(o.exePath).toLowerCase()}.length > 1;
    if (exe.isNotEmpty && (exeDiffers || (g.showVersion == true && g.gameKey != 'callofduty4'))) return exe;
    if (g.showVersion == true) {
      if (g.clientName.isNotEmpty) return g.clientName;
      final l = (g.launcher ?? '').trim().toLowerCase();
      if (l.isNotEmpty) return _launcherLabel(l);
      final idKey = g.launchIds?.entries.where((kv) => kv.value.isNotEmpty).map((kv) => kv.key.toLowerCase()).firstOrNull ?? '';
      if (idKey.isNotEmpty) return _launcherLabel(idKey);
    }
    return '';
  }

  /// Always-shown version label of an entry for Choose a version (07 J14, 08 G6e): the shown version of the options
  /// (G23f), mod version with engine context (Option B), manual GoldSrc version, the note of the Games list ([note],
  /// else looked up), then read build version (not of a Steam install, G6d), title engine/retail tail, "Steam",
  /// detected exe version, or the cleaned client name.
  String versionOf(LibraryEntry g, {String Function(String exe)? exeVersion, String? note}) {
    final shownName = shownTitle(g);
    if (g.customVersion.isNotEmpty && !isRedundantTitleVersion(shownName, g.customVersion)) return g.customVersion;
    final listed = note ?? listNotes()[g.id] ?? '';
    final modLabel = _modVersionLabel(g);
    if (modLabel.isNotEmpty) {
      if (listed.isNotEmpty && listed.startsWith(modLabel)) return listed;
      return modLabel;
    }
    final tail = versionTailRx.firstMatch(titleOf(g));
    final retail = tail != null && tail.group(1) != null;
    final steam = isSteamInstall(g);
    if (g.goldVersion.isNotEmpty) return retail ? '${g.goldVersion} retail' : g.goldVersion;
    if (listed.isNotEmpty) return listed;
    final build = (g.buildVersion ?? '').trim();
    final cod4SteamBuild = g.gameKey == 'callofduty4' && g.exePath.trim().isNotEmpty;
    if ((!steam || cod4SteamBuild) && !isXash3DEntry(g) && build.isNotEmpty && !isRedundantTitleVersion(shownName, build)) {
      return retail ? '$build retail' : build;
    }
    if (tail != null) return retail ? '${tail.group(2)} retail' : tail.group(2)!;
    if (steam) return 'Steam';
    final detected = exeVersion != null && g.exePath.isNotEmpty ? exeVersion(g.exePath) : '';
    if (detected.isNotEmpty) return detected;
    return clientNote(g);
  }

  /// The client name as a note (G6e): "(OldUnreal)" or only the title gives the read version or nothing; a leading
  /// "TITLE " and a tail " (64 bit)", " (32 bit)", " installer" are cut.
  String clientNote(LibraryEntry g) {
    final n = g.clientName.trim();
    if (n.isEmpty) return '';
    final title = shownTitle(g).toLowerCase();
    if (_clientWrapperRx.hasMatch(n) || n.toLowerCase() == title) return g.buildVersion ?? '';
    final low = n.toLowerCase();
    // a letter that changes its length in lower case never cuts at a wrong place
    final rest = low.length == n.length && low.startsWith('$title ') ? n.substring(title.length + 1).trim() : '';
    return (rest.isNotEmpty ? rest : n).replaceFirst(_clientTailRx, '').trim();
  }

  /// The note of every row of the Games list by entry id (G6, G6e).
  Map<String, String> listNotes() => {for (final r in listRows()) r.entry.id: r.note};

  /// The mod folder an entry starts ("-game cstrike", "+set fs_game osp", "+gamedir ctf"); "" for the base game (G6a; the
  /// base folders valve, hl2, baseq3, baseq2 are no mod).
  String modOf(LibraryEntry g) {
    final t = splitOptions(g.launchOptions);
    for (var i = 0; i + 1 < t.length; i++) {
      if ((t[i] == '-game' || t[i] == '+gamedir' || t[i] == '-gamedir') && !const {'valve', 'hl2'}.contains(t[i + 1].toLowerCase())) {
        return t[i + 1];
      }
      if (i + 2 < t.length && t[i] == '+set' && (t[i + 1] == 'fs_game' || t[i + 1] == 'game') && !const {'baseq3', 'baseq2'}.contains(t[i + 2].toLowerCase())) {
        return t[i + 2];
      }
    }
    return '';
  }

  /// The base game of a mod entry: the entry with the same program file and no mod.
  LibraryEntry? baseOf(LibraryEntry g) {
    if (g.exePath.isEmpty) return null;
    for (final o in entries) {
      if (o.id != g.id && modOf(o).isEmpty && pnorm(o.exePath) == pnorm(g.exePath)) return o;
    }
    return null;
  }

  /// "List mods as individual games" (G6a): a base game is always listed; a mod unless switched off for itself or, in the
  /// options of its base game, for all its mods.
  bool shownInList(LibraryEntry g) {
    if (modOf(g).isEmpty) return true;
    if (g.listed == false) return false;
    return baseOf(g)?.listMods != false;
  }

  /// A Steam app entry without a program of its own whose game is in the library already as a complete program in a
  /// Steam folder: the same install, one row (G6b).
  bool sameSteamInstall(LibraryEntry g) =>
      g.exePath.isEmpty &&
      g.steamAppId > 0 &&
      entries.any((o) => o.id != g.id && !o.incomplete && o.gameKey == g.gameKey && o.gameKey.isNotEmpty && inSteamApps(o.exePath));

  /// The entries shown as rows of the Games list (G6a, G6b).
  List<LibraryEntry> shownEntries() => [for (final g in entries) if (shownInList(g) && !sameSteamInstall(g)) g];

  /// The rows of the Games list (G6, G6a, G6b): every listed install once, by shown title (then note); each with its
  /// shown title and its small note. The one source of shown game names: the Games window, the sidebar, the footer
  /// picker and Choose a version take them from here.
  List<({LibraryEntry entry, String title, String note})> listRows() {
    final shown = shownEntries();
    var rows = [for (final g in shown) (entry: g, title: shownTitle(g), note: versionNote(g, shown, modOf: modOf))];
    // G6e: rows of one name that read the same only after the cleaning keep their client names as they are
    final raw = <String, Set<String>>{};
    for (final r in rows) {
      if (r.entry.clientName.isNotEmpty) (raw['${r.title.toLowerCase()}\n${r.note.toLowerCase()}'] ??= {}).add(r.entry.clientName);
    }
    rows = [
      for (final r in rows)
        (raw['${r.title.toLowerCase()}\n${r.note.toLowerCase()}']?.length ?? 0) > 1
            ? (entry: r.entry, title: r.title, note: versionNote(r.entry, shown, modOf: modOf, clean: false))
            : r,
    ];
    // Disambiguate entries that still share an identical (title, note) by shortest distinguishing folder name.
    final groups = <String, List<int>>{};
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (r.entry.showVersion == false) continue;
      (groups['${r.title.toLowerCase()}\n${r.note.toLowerCase()}'] ??= <int>[]).add(i);
    }
    for (final idxs in groups.values) {
      if (idxs.length < 2) continue;
      final tags = _distinctEntryTags([for (final i in idxs) rows[i].entry]);
      for (var j = 0; j < idxs.length; j++) {
        final tag = tags[j];
        if (tag.isEmpty) continue;
        final cur = rows[idxs[j]];
        final nextNote = cur.note.isEmpty ? tag : '${cur.note} ($tag)';
        rows[idxs[j]] = (entry: cur.entry, title: cur.title, note: nextNote);
      }
    }
    rows.sort((a, b) {
      // list order of game names (05 L14, letters folded L15a): Doom II before Doom 3
      final t = compareGameNames(a.title, b.title);
      return t != 0 ? t : a.note.toLowerCase().compareTo(b.note.toLowerCase());
    });
    return rows;
  }

  /// Shortest distinguishing folder label (falling back to mod folder, exe filename, or combined folder + mod/exe) for colliding library rows.
  List<String> _distinctEntryTags(List<LibraryEntry> entries) {
    final segs = <List<String>>[
      for (final e in entries)
        (() {
          final rawDir = e.path.trim().isNotEmpty ? e.path.trim() : pdir(e.exePath.trim());
          final clean = rawDir.replaceAll(r'\', '/').replaceFirst(RegExp(r'/+$'), '');
          return [for (final s in clean.split('/')) if (s.isNotEmpty) s];
        })(),
    ];
    final maxDepth = segs.fold<int>(0, (m, l) => l.length > m ? l.length : m);
    bool allDistinct(List<String> labels, {bool requireNonEmpty = true}) =>
        (!requireNonEmpty || labels.every((s) => s.isNotEmpty)) &&
        {for (final s in labels) s.toLowerCase()}.length == labels.length;

    List<String> folderLabels(int depth) => <String>[
      for (final l in segs) l.isEmpty ? '' : l.sublist(l.length > depth ? l.length - depth : 0).join('/'),
    ];

    for (var depth = 1; depth <= maxDepth; depth++) {
      final labels = folderLabels(depth);
      if (allDistinct(labels)) {
        return labels;
      }
    }
    final mods = <String>[for (final e in entries) modOf(e).trim()];
    if (mods.any((s) => s.isNotEmpty) && allDistinct(mods, requireNonEmpty: false)) {
      return mods;
    }
    final exes = <String>[for (final e in entries) pname(e.exePath).trim()];
    if (allDistinct(exes)) {
      return exes;
    }
    for (var depth = 1; depth <= maxDepth; depth++) {
      final dirs = folderLabels(depth);
      final dirMod = <String>[
        for (var i = 0; i < entries.length; i++)
          [if (dirs[i].isNotEmpty) dirs[i], if (mods[i].isNotEmpty) mods[i]].join(', '),
      ];
      if (allDistinct(dirMod)) {
        return dirMod;
      }
      final dirModExe = <String>[
        for (var i = 0; i < entries.length; i++)
          [if (dirs[i].isNotEmpty) dirs[i], if (mods[i].isNotEmpty) mods[i], if (exes[i].isNotEmpty) exes[i]].join(', '),
      ];
      if (allDistinct(dirModExe)) {
        return dirModExe;
      }
    }
    return List<String>.filled(entries.length, '');
  }

  LibraryEntry? byId(String id) {
    for (final e in entries) {
      if (e.id == id.toLowerCase()) return e;
    }
    return null;
  }

  /// The same program file is in the library already (G10).
  bool hasProgram(String exe) => exe.isNotEmpty && entries.any((e) => pnorm(e.exePath) == pnorm(exe));

  void add(LibraryEntry e) {
    undismissEntry(e);
    entries.add(e);
    save();
  }

  /// Remove from library: no file is touched (G2).
  bool remove(String id, {bool recordDismissed = true}) {
    final idLow = id.toLowerCase();
    LibraryEntry? removed;
    for (final e in entries) {
      if (e.id == idLow) {
        removed = e;
        break;
      }
    }
    if (removed == null) return false;
    entries.remove(removed);
    aliases.remove(idLow);
    if (recordDismissed && !removed.incomplete && dismissed.length < 5000) {
      if (removed.steamAppId > 0 &&
          modOf(removed).isEmpty &&
          !entries.any((o) => o.steamAppId == removed!.steamAppId)) {
        dismissed.add(dismissedSteamKey(removed.steamAppId));
      }
      final exe = removed.exePath.trim();
      if (exe.isNotEmpty) {
        final real = fs.realPath(exe);
        final norm = pnorm(real);
        final stillUsed = entries.any((o) => o.exePath.isNotEmpty && pnorm(fs.realPath(o.exePath)) == norm);
        if (!stillUsed && norm.isNotEmpty) {
          dismissed.add('exe:$norm');
        }
      }
    }
    save();
    return true;
  }

  /// Whether another distinct non-mod entry in this library references the same normalized folder.
  bool _sharesFolderWithOther(LibraryEntry g) {
    final norm = pnorm(g.path);
    if (norm.isEmpty) return false;
    final idLow = g.id.toLowerCase();
    return entries.any((o) => o.id.toLowerCase() != idLow && modOf(o).isEmpty && o.path.isNotEmpty && pnorm(o.path) == norm);
  }

  /// Whether Uninstall may delete the folder: not manual, carries the marker, not a short path, and not shared by another non-mod entry (G3).
  bool folderDeletable(LibraryEntry g) =>
      !g.manual && g.path.length > 10 && fs.dirExists(g.path) && fs.exists(pjoin(g.path, gameMarker)) && !_sharesFolderWithOther(g);

  /// Uninstall: the folder only with the marker (and not manual or shared), then the entry; null = done, else the reason (G3).
  String? uninstall(String id) {
    final g = byId(id);
    if (g == null) return 'Not in the library.';
    if (folderDeletable(g)) {
      try {
        fs.deleteTree(g.path);
      } on Object catch (e) {
        return 'The folder could not be removed: ${plainFailure(e, withPath: false)}';
      }
    }
    remove(id);
    return null;
  }

  /// Lost list (G4): folders of [root] with the marker that no entry names; (folder, game key) for the caller to add.
  List<(String, String)> lostFolders(String root, {int max = 500}) {
    final out = <(String, String)>[];
    for (final d in fs.dirs(root).take(max)) {
      final dir = pjoin(root, d);
      final mk = fs.read(pjoin(dir, gameMarker), max: 256);
      if (mk == null || entries.any((e) => pnorm(e.path) == pnorm(dir))) continue;
      final key = utf8.decode(mk, allowMalformed: true).trim();
      if (RegExp(r'^[A-Za-z0-9_\-]{1,30}$').hasMatch(key)) out.add((dir, key));
    }
    return out;
  }

  /// The folder of a game reHLSW installs: the name in letters and digits (G31).
  static String folderName(String gameName) => String.fromCharCodes(gameName.runes.where((c) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(String.fromCharCode(c))));
}
