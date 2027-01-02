/// Game options (08-library G23) without a window: the texts and the values the options change on an entry.
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import 'library_entry.dart';
import 'library_fs.dart';
import 'library_versions.dart';
import '../join/join_args.dart' show JoinEntry, isLauncherGame, isLauncherOnlyGame, quoteArgs, splitOptions;
import '../join/join_templates.dart';
import '../join/start_plan.dart';
import 'library_join.dart' show joinEntryOf;

class GameOptions {
  GameOptions(this.catalog, this.fs, this.entry, {GameVersions? versions}) : versions = versions ?? GameVersions(fs, catalog: catalog);
  final Catalog catalog;
  final LibFs fs;
  final LibraryEntry entry;
  final GameVersions versions;

  String windowTitle(String shownTitle) => 'Options - $shownTitle';

  GameDef? get preset => entry.gameKey.isEmpty ? null : catalog.byKey(entry.gameKey);

  static const String notAssigned = 'Not used to join servers.';
  static const String missingFile = 'This file does not exist.';

  /// The note under the preset choice: what joins use this entry for, else not assigned (G23).
  static String presetNoteOf(GameDef? d) => d == null ? notAssigned : 'Used to join ${d.name} servers.';
  String presetNote() => presetNoteOf(preset);

  static String presetTextOf(GameDef? d) => d == null ? '(not assigned)' : d.name;
  String presetText() => presetTextOf(preset);

  /// The dim example over the launch options field (G23): the join part of the planned start of this entry (07 J1h).
  /// [as]: the entry with the values of the open window ([OptionsDraft.example]); [launcherDirect]: a launcher game set
  /// to Start the game directly.
  String launchExample(JoinTemplates t, {JoinEntry? as, bool launcherDirect = false}) {
    final d = as == null ? preset : (as.gameKey.isEmpty ? null : catalog.byKey(as.gameKey));
    final x = d == null ? '' : startExample(t, d, as ?? joinEntryOf(entry), launcherDirect: launcherDirect);
    return x.isEmpty ? 'Example: +connect 192.168.1.10:27015' : 'Example: $x';
  }

  /// The parameters the window offers (GAME CONFIG): the template's list without fields to fill in, each once
  /// (G23e: the first of two with the same values). Xash3D executables always resolve XASH3D parameters.
  static List<TemplateParam> paramsOf(JoinTemplates t, GameDef? d, {String exePath = ''}) {
    final effective = d != null && isXash3DExe(exePath) ? (t.catalog.byKey('halflife_xash3d') ?? d) : d;
    final seen = <String>{};
    return [
      for (final p in t.params(effective))
        if (p.values.isNotEmpty && !p.values.any((v) => v.contains('<')) && seen.add(p.values.join(' '))) p,
    ];
  }

  List<TemplateParam> params(JoinTemplates t) => paramsOf(t, preset, exePath: entry.exePath);

  static const Set<String> _setAssignFlags = <String>{'+set', '+seta', '+setu', '+sets'};

  static bool _isSetTriple(List<String> vals) =>
      vals.length == 3 && _setAssignFlags.contains(vals[0].toLowerCase());

  static bool _matchTokensAt(List<String> tokens, int i, List<String> vals) {
    if (i + vals.length > tokens.length) return false;
    if (_isSetTriple(vals)) {
      return _setAssignFlags.contains(tokens[i].toLowerCase()) &&
          tokens[i + 1].toLowerCase() == vals[1].toLowerCase() &&
          tokens[i + 2].toLowerCase() == vals[2].toLowerCase();
    }
    for (var k = 0; k < vals.length; k++) {
      if (tokens[i + k] != vals[k]) return false;
    }
    return true;
  }

  /// A parameter is on when its values stand in the launch options in this order.
  /// For 3-token `+set`/`+seta <dvar> <val>` parameters, the last assignment for `<dvar>` wins.
  static bool paramOn(TemplateParam p, String options) {
    final t = splitOptions(options);
    if (_isSetTriple(p.values)) {
      final dvarLow = p.values[1].toLowerCase();
      for (var i = t.length - 3; i >= 0; i--) {
        if (_setAssignFlags.contains(t[i].toLowerCase()) && t[i + 1].toLowerCase() == dvarLow) {
          return t[i + 2].toLowerCase() == p.values[2].toLowerCase();
        }
      }
      return false;
    }
    for (var i = 0; i + p.values.length <= t.length; i++) {
      if (_matchTokensAt(t, i, p.values)) return true;
    }
    return false;
  }

  /// The launch options with the parameter added at the end or taken out (every place it stands).
  /// When turning [p] on and [all] is provided, removes any parameters listed as incompatible with [p].
  static String setParam(TemplateParam p, String options, bool on, {List<TemplateParam> all = const []}) {
    final t = splitOptions(options);
    void strip(List<String> vals) {
      if (vals.isEmpty) return;
      for (var i = 0; i + vals.length <= t.length;) {
        if (_matchTokensAt(t, i, vals)) {
          t.removeRange(i, i + vals.length);
        } else {
          i++;
        }
      }
    }

    strip(p.values);
    if (_isSetTriple(p.values)) {
      final bareFlag = '+${p.values[1].toLowerCase()}';
      for (var i = 0; i + 1 < t.length;) {
        if (t[i].toLowerCase() == bareFlag && !t[i + 1].startsWith('+') && !t[i + 1].startsWith('-')) {
          t.removeRange(i, i + 2);
        } else {
          i++;
        }
      }
    }
    if (on) {
      if (_isSetTriple(p.values)) {
        final dvarLow = p.values[1].toLowerCase();
        for (var i = 0; i + 2 < t.length;) {
          if (_setAssignFlags.contains(t[i].toLowerCase()) &&
              t[i + 1].toLowerCase() == dvarLow &&
              !t[i + 2].startsWith('+')) {
            t.removeRange(i, i + 3);
          } else {
            i++;
          }
        }
      } else if (p.values.length == 2 && p.values[0].startsWith('+')) {
        final flagLow = p.values[0].toLowerCase();
        if (!const <String>{'+set', '+seta', '+setu', '+sets', '+exec', '+vstr'}.contains(flagLow)) {
          for (var i = 0; i + 1 < t.length;) {
            if (t[i].toLowerCase() == flagLow && !t[i + 1].startsWith('-') && !t[i + 1].startsWith('+')) {
              t.removeRange(i, i + 2);
            } else {
              i++;
            }
          }
        }
      }
      if (all.isNotEmpty) {
        final blocked = p.incompatibleNames.toSet();
        for (final other in all) {
          if (other.name == p.name) continue;
          if (blocked.contains(other.name) || other.incompatibleNames.contains(p.name)) {
            strip(other.values);
          }
        }
      }
      t.addAll(p.values);
    }
    // written back as a command line: a value in quotes keeps them (07 J10i)
    return quoteArgs(t);
  }

  /// The launcher choices of Start game with / Join servers with: the program, or Steam.
  static const List<(String, String)> launchers = [('', 'Game executable'), ('steam', 'Steam')];

  /// The config program: the entry's own, else the first of the game file found beside the program.
  String configProgram() {
    if (entry.configPath.isNotEmpty) return entry.configPath;
    for (final c in preset?.config ?? const <String>[]) {
      if (RegExp(r'^[A-Za-z0-9 ._\-\\/]{1,120}$').hasMatch(c) && !c.contains('..')) {
        final p = pjoin(pdir(entry.exePath), c);
        if (fs.exists(p)) return p;
      }
    }
    return '';
  }

  String configNote(String path) => path.isNotEmpty && !fs.exists(path) ? missingFile : '';

  /// The Half-Life version shown: the one set by hand, else "Detected" with what the program says.
  String goldVersionShown() => entry.goldVersion.isNotEmpty ? entry.goldVersion : 'Detected${_det()}';
  String _det() {
    final v = versions.goldVersionOf(entry.exePath);
    return v.isEmpty ? '' : ' ($v)';
  }

  /// Sets a Half-Life version by hand ("" = detected); only versions of the table or a typed one of four numbers.
  bool setGoldVersion(String v) {
    if (v.isNotEmpty && !RegExp(r'^\d{1,3}(\.\d{1,4}){3}$').hasMatch(v)) return false;
    entry.goldVersion = v;
    return true;
  }

  /// Changes the program of this entry; with [allMods] every entry of the same program moves along.
  List<LibraryEntry> changeExe(String exe, Iterable<LibraryEntry> all, {bool allMods = false}) {
    final old = entry.exePath;
    final changed = <LibraryEntry>[];
    for (final e in allMods ? all.where((x) => pnorm(x.exePath) == pnorm(old)) : [entry]) {
      if (pnorm(e.exePath) != pnorm(exe)) e.modVersion = '';
      e.exePath = exe;
      changed.add(e);
    }
    if (!changed.contains(entry)) {
      if (pnorm(entry.exePath) != pnorm(exe)) entry.modVersion = '';
      entry.exePath = exe;
      changed.add(entry);
    }
    return changed;
  }
}

/// When joining a server, for games with a launcher in front: "" ask each time (or automatic for Arma 3/DayZ),
/// direct, launcher (setting join.mode.GAME).
const List<String> joinModes = ['', 'direct', 'launcher'];
const List<String> joinModeNames = ['Ask each time', 'Start the game directly', 'Open the launcher only'];

/// Available `join.mode.<key>` values offered in Game Options for [gameKey].
List<String> joinModesFor(String gameKey) => switch (gameKey) {
      'arma3' || 'dayz' => const ['', 'launcher'],
      _ => joinModes,
    };

/// Display labels corresponding to [joinModesFor] for [gameKey].
List<String> joinModeNamesFor(String gameKey) => switch (gameKey) {
      'arma3' => const ['Automatic', 'Arma 3 Launcher'],
      'dayz' => const ['Automatic', 'DayZ Launcher'],
      _ => joinModeNames,
    };

/// The values of an entry as the options window shows them (G23).
typedef _Shown = ({
  String gameKey,
  String exe,
  String config,
  String launchOptions,
  String launcher,
  String joinLauncher,
  String launchId,
  String goldVersion,
  String iconFile,
  String customVersion,
  bool showVersion,
  bool listed,
  String joinMode,
});

/// The values of the options window as a draft (G23): the window edits them, [apply] writes them to the entry with the old app's rules.
/// 13 S52l: [refresh] gives every value the user left alone the entry's value as it is now; [apply] does it first, so OK
/// writes the changed values only and never an older value over a change made elsewhere.
class OptionsDraft {
  OptionsDraft(this.options, this.library, {this.settings, bool? launcherGame}) {
    // launcherGame is kept for caller compatibility; the draft computes it live from the selected preset.
    _base = _read();
    _take(_base, all: true);
  }
  final GameOptions options;
  final Library library;
  final Map<String, String>? settings;

  String _gameKey = '';
  String get gameKey => _gameKey;
  set gameKey(String v) {
    if (_gameKey == v) return;
    _gameKey = v;
    if (launcherGame) {
      final mode = settings?['join.mode.$v'] ?? '';
      joinMode = joinModes.contains(mode) ? mode : '';
    } else {
      joinMode = '';
    }
  }

  GameDef? get preset => _gameKey.isEmpty ? null : options.catalog.byKey(_gameKey);
  bool get launcherGame => isLauncherGame(preset) && !isLauncherOnlyGame(preset);
  List<TemplateParam> params(JoinTemplates t) => GameOptions.paramsOf(t, preset, exePath: exe.trim());
  String get presetText => GameOptions.presetTextOf(preset);
  String get presetNote => GameOptions.presetNoteOf(preset);

  /// The config program: the draft's own, else the first of the selected game file found beside the program.
  String get configProgram {
    if (config.trim().isNotEmpty) return config.trim();
    for (final c in preset?.config ?? const <String>[]) {
      if (RegExp(r'^[A-Za-z0-9 ._\-\\/]{1,120}$').hasMatch(c) && !c.contains('..')) {
        final p = pjoin(pdir(exe.trim()), c);
        if (options.fs.exists(p)) return p;
      }
    }
    return '';
  }

  String get configNote {
    final t = config.trim();
    if (t.isNotEmpty) return options.configNote(t);
    final auto = configProgram;
    return auto.isNotEmpty ? 'Detected: $auto' : '';
  }

  String exe = '', config = '', launchOptions = '', launcher = '', joinLauncher = '', goldVersion = '', joinMode = '', launchId = '';

  /// The picture of the entry ("" = the game's own icon), set by Change icon... and Reset.
  String iconFile = '';
  bool allMods = false, listed = true;
  bool _showVersion = false, _versionTouched = false;

  /// "Shown version" as typed (G23f); "" = automatic.
  String customVersion = '';

  /// The entry's values when the window opened or last followed it (13 S52l): a value equal to its base is left alone.
  late _Shown _base;

  _Shown _read() {
    final g = options.entry;
    final key = g.gameKey;
    final def = key.isEmpty ? null : options.catalog.byKey(key);
    // the window shows what happens: an entry never set starts by Steam when it is a Steam copy (08 G13a)
    // a Steam find without a program shows Steam, never "Game executable" (08 G13b)
    final steamOnly = steamWithoutProgram(g);
    final start = steamOnly ? 'steam' : (g.launcher ?? (startsUsingSteam(g) ? 'steam' : ''));
    final mode = isLauncherGame(def) && !isLauncherOnlyGame(def) ? (settings?['join.mode.$key'] ?? '') : '';
    return (
      gameKey: key,
      exe: g.exePath,
      config: g.configPath,
      launchOptions: g.launchOptions,
      launcher: start,
      // Join servers with: Steam Half-Life / mods with an exe default to Game executable when unset,
      // while preserving an explicit choice (G13b, G13c).
      joinLauncher: steamOnly ? 'steam' : (g.joinLauncher ?? (isSteamHalfLifeEntry(g) ? '' : start)),
      launchId: g.launchIds?[start.isEmpty ? 'steam' : start] ?? (g.steamAppId > 0 ? '${g.steamAppId}' : ''),
      goldVersion: g.goldVersion,
      iconFile: g.iconFile,
      customVersion: g.customVersion,
      showVersion: g.showVersion ?? (library.listNotes()[g.id]?.isNotEmpty ?? library.versionNote(g, library.shownEntries(), modOf: library.modOf).isNotEmpty),
      listed: isMod ? g.listed != false : g.listMods != false,
      joinMode: joinModes.contains(mode) ? mode : '',
    );
  }

  /// Takes the values of [v]; without [all] only those still equal to the base (left alone by the user).
  void _take(_Shown v, {bool all = false}) {
    final b = _base;
    final sameGame = all || _gameKey == b.gameKey;
    if (sameGame) _gameKey = v.gameKey;
    if (all || exe == b.exe) exe = v.exe;
    if (all || config == b.config) config = v.config;
    if (all || launchOptions == b.launchOptions) launchOptions = v.launchOptions;
    if (all || launcher == b.launcher) launcher = v.launcher;
    if (all || joinLauncher == b.joinLauncher) joinLauncher = v.joinLauncher;
    if (all || launchId == b.launchId) launchId = v.launchId;
    if (all || goldVersion == b.goldVersion) goldVersion = v.goldVersion;
    if (all || iconFile == b.iconFile) iconFile = v.iconFile;
    if (all || customVersion == b.customVersion) customVersion = v.customVersion;
    if (all || !_versionTouched) _showVersion = v.showVersion;
    if (all || listed == b.listed) listed = v.listed;
    if (all || (sameGame && joinMode == b.joinMode)) joinMode = v.joinMode;
    _base = v;
  }

  /// 13 S52l: the entry changed elsewhere; every value the user left alone takes the entry's value as it is now.
  void refresh() => _take(_read());

  /// Show version in name: as set, else ticked while a shown version is typed (G23f).
  bool get showVersion => _versionTouched || entry.showVersion != null ? _showVersion : (_showVersion || customVersion.trim().isNotEmpty);
  set showVersion(bool v) {
    if (_versionTouched || v != showVersion) _versionTouched = true;
    _showVersion = v;
  }

  LibraryEntry get entry => options.entry;
  bool get isMod => RegExp(r'(^|\s)-game\s+\S').hasMatch(entry.launchOptions);

  /// The entries of the same program with their own -game (the mods of a base game).
  List<LibraryEntry> get mods => [for (final m in library.entries) if (m.id != entry.id && pnorm(m.exePath) == pnorm(entry.exePath) && entry.exePath.isNotEmpty) m];
  bool get hasMods => !isMod && mods.isNotEmpty;

  /// "List mods as individual games", or for a mod "List as individual game".
  String get listText => isMod ? 'List as individual game' : 'List mods as individual games';

  /// The entry as the window's values would start it (07 J10b): preset, program, launch options, both launcher choices, the id.
  JoinEntry get planned {
    final steamOnly = exe.trim().isEmpty;
    final joinSteam = steamOnly || joinLauncher == 'steam';
    return joinEntryOf(entry).copyWith(
        gameKey: _gameKey,
        exe: exe.trim(),
        launchOptions: launchOptions.trim(),
        useSteam: joinSteam,
        direct: !joinSteam,
        startSteam: steamOnly || launcher == 'steam',
        launcherId: launcher.isEmpty || launcher == 'steam' ? launchId.trim() : '');
  }

  /// The dim example over the launch options with the window's values as they stand (07 J1h).
  String example(JoinTemplates t) =>
      options.launchExample(t, as: planned, launcherDirect: launcherGame && joinMode == 'direct');

  /// The hint under the program field.
  String exeHint(String launcherName) {
    final t = exe.trim();
    final viaLauncher = launcher.isNotEmpty;
    if (viaLauncher && (t.isEmpty || !options.fs.exists(t))) return '$launcherName starts this game.';
    if (t.isEmpty) return 'Not set. Choose the program that starts the game.';
    return options.fs.exists(t) ? '' : GameOptions.missingFile;
  }

  /// The Half-Life version choice: "Detected: V" and the versions of the table with their protocol.
  List<String> versionItems() {
    final d = options.versions.goldVersionOf(entry.exePath);
    return ['Detected${d.isNotEmpty ? ': $d' : ''}', for (final (v, p) in options.versions.known()) '$v (P$p)'];
  }

  int get versionIndex {
    if (goldVersion.isEmpty) return 0;
    final i = options.versions.known().indexWhere((x) => x.$1 == goldVersion);
    return i < 0 ? 0 : i + 1;
  }

  void pickVersion(int index) {
    final k = options.versions.known();
    goldVersion = index <= 0 || index > k.length ? '' : k[index - 1].$1;
  }

  /// OK: the draft goes into the entry (and its mods with "Change executable for all mods"); the join mode into [settings].
  void apply() {
    // 13 S52l: a value left alone is written as the entry has it now, never as it was when the window opened
    refresh();
    final g = entry;
    final newExe = exe.trim();
    final oldKey = g.gameKey;
    final oldMod = library.modOf(g).toLowerCase();
    final exeChanged = pnorm(g.exePath) != pnorm(newExe);
    final keyChanged = oldKey != _gameKey;
    if (allMods && newExe.isNotEmpty) {
      for (final m in mods) {
        final modDir = pdir(m.exePath);
        final modExeChanged = pnorm(m.exePath) != pnorm(newExe);
        m.exePath = newExe;
        if (m.workingDirectory.isNotEmpty && pnorm(m.workingDirectory) == pnorm(modDir)) m.workingDirectory = pdir(newExe);
        if (modExeChanged) {
          m.buildVersion = null;
          m.modVersion = '';
          m.clientName = sourcePortClientName(m.gameKey, newExe);
        }
      }
    }
    final detected = options.versions.goldVersionOf(g.exePath);
    final oldV = g.goldVersion.isNotEmpty ? g.goldVersion : detected;
    if (keyChanged || exeChanged) {
      g.buildVersion = null;
      if (exeChanged) {
        g.modVersion = '';
        g.clientName = sourcePortClientName(_gameKey, newExe);
      } else if (g.clientName.isEmpty || g.clientName == sourcePortClientName(oldKey, newExe)) {
        g.clientName = sourcePortClientName(_gameKey, newExe);
      }
    }
    g.gameKey = _gameKey;
    g.exePath = newExe;
    g.configPath = config.trim();
    g.launcher = launcher;
    g.joinLauncher = joinLauncher;
    g.useSteam = launcher == 'steam';
    g.launchOptions = launchOptions.trim();
    if (library.modOf(g).toLowerCase() != oldMod) {
      g.modVersion = '';
    }
    final idKey = launcher.isEmpty ? 'steam' : launcher;
    final id = launchId.trim();
    if (id.isEmpty) {
      g.launchIds?.remove(idKey);
    } else if (idKey == 'steam' ? typedSteamApp(id) > 0 : RegExp(r'^[A-Za-z0-9._\-]{1,60}$').hasMatch(id)) {
      g.launchIds = {...?g.launchIds, idKey: id};
    } else {
      // 08 G23d: anything but an id is not kept
      g.launchIds?.remove(idKey);
    }
    if (_versionTouched) g.showVersion = _showVersion;
    // G23f: a refused text (too long, a control character) keeps the version the entry had
    g.customVersion = shownVersionOk(customVersion) ?? g.customVersion;
    g.goldVersion = goldVersion;
    g.iconFile = iconFile;
    final newV = g.goldVersion.isNotEmpty ? g.goldVersion : detected;
    if (oldV.isNotEmpty && newV.isNotEmpty && oldV != newV && g.title.contains(oldV)) g.title = g.title.replaceAll(oldV, newV);
    if (isMod) {
      g.listed = listed ? null : false;
    } else if (hasMods) {
      g.listMods = listed ? null : false;
    }
    if (launcherGame && settings != null) {
      if (joinMode.isEmpty) {
        settings!.remove('join.mode.${g.gameKey}');
      } else {
        settings!['join.mode.${g.gameKey}'] = joinMode;
      }
    }
    library.save();
    _base = _read();
  }

  /// Location and size lines.
  String location() => 'Location: ${entry.path}';
  String sizeLine(int bytes) => 'Size on disk: ${formatSize(bytes)}';
}

/// "1.5 GB", "320 MB", "12 KB".
String formatSize(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(0)} MB';
  if (b >= 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '$b B';
}
