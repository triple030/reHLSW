/// Finding and recognising games (08-library G9, G10, G14, G16 to G18): registry install hints, the game of a program file,
/// Half-Life and Quake mod folders, the question before adding.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../join/join_args.dart' show quoteArgs;
import '../join/join_templates.dart';
import 'goldsrc_client_check.dart';
import 'library_fs.dart';
import 'library_steam.dart';
import 'library_versions.dart';

/// Version texts of a program (product name, description, internal name); the platform reads them, null = none.
typedef ProgramTexts = List<String> Function(String exe);

class FoundGame {
  const FoundGame(this.def, this.exe);
  final GameDef def;
  final String exe;
}

class GameFinder {
  GameFinder(this.catalog, this.fs, {this.registry = const NoRegistry(), GameVersions? versions, this.texts})
      : templates = JoinTemplates(catalog),
        versions = versions ?? GameVersions(fs, catalog: catalog);
  final Catalog catalog;
  final LibFs fs;
  final RegistryReader registry;
  final JoinTemplates templates;
  final GameVersions versions;
  final ProgramTexts? texts;

  /// The template keys whose program file is [fileName], with their sub folder.
  List<(String, String)> keysForExe(String fileName) {
    final out = <(String, String)>[];
    for (final kv in templates.games.entries) {
      final g = kv.value;
      if (g is! Map || g['file'] is! String) continue;
      if (pname((g['file'] as String).replaceAll(r'\', '/')).toLowerCase() == fileName.toLowerCase()) {
        final sub = g['sub'] is String ? (g['sub'] as String).replaceAll(r'\', '/').replaceAll(RegExp(r'^/+|/+$'), '') : '';
        out.add((kv.key as String, sub));
      }
    }
    return out;
  }

  int _hlBonus(GameDef d, String path) {
    if (d.key != 'halflife_steam' && d.key != 'halflife_won' && d.key != 'counterstrike16') return 0;
    final proto = versions.protocolOfExe(path);
    final steam = path.replaceAll(r'\', '/').toLowerCase().contains('/steamapps/') || proto >= 47;
    return (d.key != 'halflife_won') == steam ? 40 : 0;
  }

  /// The game of a program file (G16): template program names, up to 4 folders above, the program's own texts; a tie gives none.
  GameDef? defForExe(String path) {
    final f = _fits(path);
    return f.length == 1 ? f.single : null;
  }

  /// 08 G51: the games that fit a program file best: one when it is recognised (G16), two or more on a tie, none else.
  List<GameDef> fitsForExe(String path) => {..._fits(path)}.toList();

  List<GameDef> _fits(String path) {
    if (path.trim().isEmpty) return const [];
    final file = pname(path);
    if (file.toLowerCase() != 'hl.exe') {
      final lv = versions.goldVersionOf(path);
      if (lv.isNotEmpty) {
        final d = catalog.byKey(versions.protocolOf(lv) >= 47 ? 'halflife_steam' : 'halflife_won');
        return d == null ? const [] : [d];
      }
    }
    final parts = path.replaceAll(r'\', '/').split('/').where((x) => x.isNotEmpty).toList();
    final dirs = parts.sublist(0, parts.length - 1).reversed.take(4).toList();
    final evidence = [...dirs, pstem(file)];
    try {
      evidence.addAll((texts?.call(path) ?? const []).where((t) => t.trim().isNotEmpty));
    } on Object {
      // no texts
    }
    int score(GameDef d) {
      var best = 0;
      for (final e in evidence) {
        final el = e.toLowerCase();
        for (final k in [...d.titles, d.name]) {
          if (k.length > 2 && el.contains(k.toLowerCase()) && k.length > best) best = k.length;
        }
      }
      return best;
    }

    final slashed = path.replaceAll(r'\', '/').toLowerCase();
    final cands = <(GameDef, int)>[];
    for (final (key, sub) in keysForExe(file)) {
      for (final d in catalog.games) {
        if (templates.keyFor(d).$1 != key) continue;
        cands.add((d, (sub.isNotEmpty && slashed.contains('/${sub.toLowerCase()}/') ? 1 : 0) + _hlBonus(d, path)));
      }
    }
    List<GameDef> top(List<(GameDef, int)> l) => [for (final x in l) if (x.$2 == l[0].$2) x.$1].take(8).toList();
    if (cands.isNotEmpty) {
      final best = [for (final c in cands) (c.$1, score(c.$1) * 2 + c.$2)]..sort((a, b) => b.$2.compareTo(a.$2));
      return top(best);
    }
    final byTitle = [for (final d in catalog.games) (d, score(d))].where((x) => x.$2 > 0).toList()..sort((a, b) => b.$2.compareTo(a.$2));
    if (byTitle.isEmpty) return const [];
    // Half-Life starts from hl.exe or a retail launcher (above); hl2.exe, hlds.exe, hltv.exe beside it are other programs
    final won = top(byTitle);
    return won.length == 1 && (won.single.key == 'halflife_steam' || won.single.key == 'halflife_won') ? const [] : won;
  }

  /// Registry install hints (G9): `REGISTRY_VALUE|PROGRAM|[PROOF]`; a hit counts only when the file exists. Windows only.
  List<FoundGame> findAll() => findAllSteps().whereType<FoundGame>().toList();

  /// [findAll] one hint at a time: a hit, or null after a hint without one, so a caller can give the event loop back (08 G12a).
  Iterable<FoundGame?> findAllSteps() sync* {
    final seen = <String>{};
    for (final kv in templates.games.entries) {
      final g = kv.value;
      if (g is! Map || g['install'] is! List) continue;
      final defs = [for (final d in catalog.games) if (templates.keyFor(d).$1 == kv.key) d];
      if (defs.isEmpty) continue;
      final sub = g['sub'] is String ? (g['sub'] as String).replaceAll(RegExp(r'^[\\/]+|[\\/]+$'), '') : '';
      final matchedReg = <String>{};
      for (final line in (g['install'] as List).take(16)) {
        final p = '$line'.split('|').map((x) => x.trim()).toList();
        if (p.length < 2 || p[1].isEmpty) continue;
        final regKey = p[0].toLowerCase();
        if (matchedReg.contains(regKey)) continue;
        final hit = _resolve(p[0], p[1], sub, p.length > 2 ? p[2] : '');
        if (hit == null) {
          yield null;
          continue;
        }
        matchedReg.add(regKey);
        // one spelling per file: two hints may name it by a long and a short (8.3) name
        final exe = fs.realPath(hit);
        if (!seen.add(pnorm(exe))) continue;
        for (final d in defs) {
          yield FoundGame(d, exe);
        }
      }
    }
  }

  String? _resolve(String regPath, String file, String sub, String proof) {
    var v = readRegistryPath(registry, regPath)?.trim();
    if (v == null || v.isEmpty) return null;
    if (v.startsWith('"')) {
      final e = v.indexOf('"', 1);
      if (e > 1) v = v.substring(1, e);
    }
    if (fs.exists(v)) return pname(v).toLowerCase() == file.toLowerCase() ? v : null;
    if (!fs.dirExists(v)) return null;
    if (proof.isNotEmpty) {
      final pp = pjoin(v, proof);
      if (!fs.exists(pp)) return null;
      if (proof.toLowerCase().endsWith('.exe')) return pp;
      final exe = pjoin(v, file);
      return fs.exists(exe) ? exe : null;
    }
    for (final c in [pjoin(v, file), if (sub.isNotEmpty) pjoin(pjoin(v, sub), file)]) {
      if (fs.exists(c)) return c;
    }
    return null;
  }

  /// Found games not in the library (G10): the same program file is there already, except hl.exe (mods may have come).
  List<FoundGame> findNew(Iterable<String> libraryExes) => findNewSteps(libraryExes).whereType<FoundGame>().toList();

  /// [findNew] one hint at a time, null between hits (08 G12a).
  Iterable<FoundGame?> findNewSteps(Iterable<String> libraryExes) sync* {
    final known = {for (final e in libraryExes) if (e.isNotEmpty) pnorm(fs.realPath(e))};
    for (final f in findAllSteps()) {
      if (f == null || !known.contains(pnorm(f.exe)) || isGoldSrcExe(f.exe, f.def)) yield f;
    }
  }

  /// A mod folder a launch option can name (`-game NAME`, `+set fs_game NAME`; 16 X90c): 1 to 64
  /// characters; only what could become another argument or command is refused: a control character, `"`, `;` or `+`
  /// anywhere (the Quake engines start a new command at `;` and `+` inside one argument), a first `-`, `.` or blank, a
  /// last blank. A blank inside is fine: [modOption] quotes the name, so it reaches the program as one argument.
  static bool modFolderOk(String name) {
    if (name.isEmpty || name.length > 64) return false;
    final first = name.codeUnitAt(0);
    if (first == 0x2D || first == 0x2E || first == 0x20 || name.codeUnitAt(name.length - 1) == 0x20) return false;
    for (final c in name.runes) {
      if (c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0x22 || c == 0x3B || c == 0x2B) return false;
      // line and paragraph separators, the marks that reorder text
      if (c == 0x2028 || c == 0x2029 || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069)) return false;
    }
    return true;
  }

  /// The launch option that starts mod [folder] with [flag] (`-game`, `+set fs_game`): the name in quotes when it holds
  /// a blank, so the split of the options (07 J10i) gives it back as one argument.
  static String modOption(String flag, String folder) => '$flag ${quoteArgs([folder])}';

  static bool isGoldSrcExe(String exe, GameDef? d) {
    if (d == null) return false;
    final base = pname(exe).toLowerCase();
    if (d.key == 'halflife_steam' || d.key == 'halflife_won') {
      return base == 'hl.exe' || base == 'hl_linux';
    }
    if (d.key == 'halflife_xash3d' || d.key == 'counterstrike16') {
      return base == 'xash3d.exe' || base == 'xash3d' || base == 'xash3d.sh';
    }
    return false;
  }

  /// Mod folders beside hl.exe/hl_linux/xash3d: every folder with a liblist.gam except valve (G18).
  List<String> goldSrcModFolders(String exe) {
    final dir = pdir(exe);
    final l = [for (final d in fs.dirs(dir).take(500)) if (d.toLowerCase() != 'valve' && modFolderOk(d) && fs.exists(pjoin(pjoin(dir, d), 'liblist.gam'))) d];
    l.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return l;
  }

  /// "(WON 1.1.1.0)", "(Xash3D)", or "(Steam)": Steam entries carry no version.
  static String engineSuffix(GameDef d, String version) =>
      d.key == 'halflife_won' ? '(WON${version.isNotEmpty ? ' $version' : ''})' : d.key == 'halflife_xash3d' ? '(Xash3D)' : '(Steam)';

  String goldBaseTitle(GameDef d, String version) => d.key == 'halflife_won' && version.isNotEmpty ? 'Half-Life (WON $version)' : d.name;

  static final RegExp _liblistQuotedRx = RegExp(r'^([A-Za-z_]+)\s+"([^"]*)"');
  static final RegExp _liblistBareRx = RegExp(r'^([A-Za-z_]+)\s+(\S+)');
  static final RegExp _ver15Rx = RegExp(r'(?:^|[^0-9])1\.5(?:$|[^0-9])');
  static final RegExp _ver14Rx = RegExp(r'(?:^|[^0-9])1\.4(?:$|[^0-9])');
  static final RegExp _ver16Rx = RegExp(r'(?:^|[^0-9])1\.6(?:$|[^0-9])');
  static final RegExp _readmeCs1415Rx = RegExp(r'\bv?(1\.[45])\b', caseSensitive: false);
  static final RegExp _csVersionTokenRx = RegExp(r'(?:beta|\d+\.\d+)', caseSensitive: false);
  static final RegExp _placeholderVerOneRx = RegExp(r'^v?1$', caseSensitive: false);
  static final RegExp _majorMinorVerRx = RegExp(r'^v?(\d+\.\d+(?:\.\d+)?[a-z]?)$', caseSensitive: false);

  static String _sanitizeLiblistValue(String raw, int maxLen) {
    final buf = StringBuffer();
    var lastSpace = true;
    for (final c in raw.codeUnits) {
      if (c >= 0x20 && c <= 0x7E) {
        if (c == 0x20) {
          if (!lastSpace) {
            buf.writeCharCode(c);
            lastSpace = true;
          }
        } else {
          buf.writeCharCode(c);
          lastSpace = false;
        }
        if (buf.length >= maxLen) break;
      }
    }
    return buf.toString().trim();
  }

  ({String game, String version, String hlversion, String gamedll}) _parseLiblistFile(String path) {
    final bytes = fs.head(path, 4096);
    if (bytes == null || bytes.isEmpty) {
      return (game: '', version: '', hlversion: '', gamedll: '');
    }
    final text = String.fromCharCodes(bytes);
    var game = '';
    var ver = '';
    var hlver = '';
    var gamedll = '';
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('//')) continue;
      final m = _liblistQuotedRx.firstMatch(line) ?? _liblistBareRx.firstMatch(line);
      if (m == null) continue;
      final k = m.group(1)!.toLowerCase();
      final maxLen = k == 'gamedll' ? 128 : (k == 'game' ? 64 : 24);
      final v = _sanitizeLiblistValue(m.group(2)!, maxLen);
      if (v.isEmpty) continue;
      if (k == 'game' && game.isEmpty) {
        game = v;
      } else if (k == 'version' && ver.isEmpty) {
        ver = v;
      } else if (k == 'hlversion' && hlver.isEmpty) {
        hlver = v;
      } else if (k == 'gamedll' && gamedll.isEmpty) {
        gamedll = v;
      }
      if (game.isNotEmpty && ver.isNotEmpty && hlver.isNotEmpty && gamedll.isNotEmpty) break;
    }
    return (game: game, version: ver, hlversion: hlver, gamedll: gamedll);
  }

  /// Reads `liblist.gam`, falling back to PODBot's backup `csold.gam` in the same folder when
  /// `gamedll` points to PODBot (PODBot 2.5 overwrites `liblist.gam` with `version "1.1"`).
  ({String game, String version, String hlversion, String gamedll}) _readEffectiveLiblistMeta(String path) {
    final primary = _parseLiblistFile(path);
    if (primary.gamedll.toLowerCase().contains('podbot')) {
      final backupPath = pjoin(pdir(path), 'csold.gam');
      if (fs.exists(backupPath)) {
        final backup = _parseLiblistFile(backupPath);
        if (backup.game.isNotEmpty || backup.version.isNotEmpty) {
          return (
            game: backup.game.isNotEmpty ? backup.game : primary.game,
            version: backup.version.isNotEmpty ? backup.version : primary.version,
            hlversion: backup.hlversion.isNotEmpty ? backup.hlversion : primary.hlversion,
            gamedll: backup.gamedll.isNotEmpty ? backup.gamedll : primary.gamedll,
          );
        }
      }
    }
    return primary;
  }

  static String _formatLiblistTitle(({String game, String version, String hlversion, String gamedll}) meta) {
    var game = meta.game;
    final ver = meta.version;
    if (game.isEmpty) return '';
    if (game.toLowerCase() == 'counterstrike') game = 'Counter-Strike';
    if (ver.isEmpty || _placeholderVerOneRx.hasMatch(ver)) return game;
    final gl = game.toLowerCase();
    final vl = ver.toLowerCase();
    final bareVer = vl.startsWith('v') ? vl.substring(1) : vl;
    if (gl.contains(vl) || (bareVer.isNotEmpty && gl.contains(bareVer))) return game;
    return '$game $ver';
  }

  /// Reads the mod display title from `liblist.gam` (or PODBot's `csold.gam` backup when `gamedll` is PODBot).
  /// Bounded to the first 4 KB and sanitized to printable 7-bit ASCII.
  String readLiblistTitle(String path) => _formatLiblistTitle(_readEffectiveLiblistMeta(path));

  String _resolveEncryptedCsTitle(String modDir) {
    final meta = _readEffectiveLiblistMeta(pjoin(modDir, 'liblist.gam'));
    final metaText = '${meta.game} ${meta.version}';
    if (_ver15Rx.hasMatch(metaText)) return 'Counter-Strike 1.5';
    if (_ver14Rx.hasMatch(metaText)) return 'Counter-Strike 1.4';
    if (fs.exists(pjoin(modDir, 'de_piranesi.wad')) ||
        fs.exists(pjoin(pjoin(modDir, 'maps'), 'de_piranesi.bsp'))) {
      return 'Counter-Strike 1.5';
    }
    final readmeBytes = fs.head(pjoin(modDir, 'readme.txt'), 4096);
    if (readmeBytes != null && readmeBytes.isNotEmpty) {
      final readme = utf8.decode(readmeBytes, allowMalformed: true);
      final m = _readmeCs1415Rx.firstMatch(readme);
      if (m != null) return 'Counter-Strike ${m.group(1)}';
    }
    return 'Counter-Strike 1.5';
  }

  String _resolveCstrikeTitle(String modDir, GameDef d) {
    // 1. Valve encrypted blob client.dll (CS 1.4 / CS 1.5 WON).
    if (hasEncryptedValveClientDll(fs, modDir)) {
      return _resolveEncryptedCsTitle(modDir);
    }

    // 2. Xash3D / Steam cstrike inspection before falling back to protocol 48 -> Counter-Strike 1.6.
    if (d.key != 'halflife_won') {
      if (hasXashNativeClientDll(fs, modDir)) return 'Counter-Strike 1.6';
      final meta = _readEffectiveLiblistMeta(pjoin(modDir, 'liblist.gam'));
      if (meta.hlversion == '1111' || _ver16Rx.hasMatch('${meta.game} ${meta.version}')) {
        return 'Counter-Strike 1.6';
      }
      final fromLiblist = _formatLiblistTitle(meta);
      if (fromLiblist.isNotEmpty && _csVersionTokenRx.hasMatch(fromLiblist)) {
        return fromLiblist;
      }
    }

    return '';
  }

  String _resolveTfcTitle(String modDir, GameDef d, String version, int proto) {
    final meta = _readEffectiveLiblistMeta(pjoin(modDir, 'liblist.gam'));
    final ver = meta.version.trim();
    if (ver.isEmpty) return '';
    final mm = _majorMinorVerRx.firstMatch(ver);
    if (mm != null) {
      return 'Team Fortress Classic ${mm.group(1)}';
    }
    if (_placeholderVerOneRx.hasMatch(ver) &&
        d.key == 'halflife_won' &&
        (proto <= 40 || version.trim().startsWith('1.0.'))) {
      return 'Team Fortress Classic 1.0';
    }
    return '';
  }

  /// The title of a mod entry: the shown name of the folder plus the engine.
  /// Inspects `cstrike` binary/metadata on Xash3D and Steam before falling back to protocol 48,
  /// reads real TFC versions from `liblist.gam`, and falls back to reading `liblist.gam` under [hlDir]
  /// when neither `names:` nor mod tables match [folder].
  String goldModTitle(String folder, GameDef d, String version, {String hlDir = ''}) {
    if (hlDir.isNotEmpty && folder.toLowerCase() == 'cstrike') {
      final resolved = _resolveCstrikeTitle(pjoin(hlDir, folder), d);
      if (resolved.isNotEmpty) {
        return '$resolved ${engineSuffix(d, version)}';
      }
    }
    var proto = versions.protocolOf(version);
    if (proto == 0) proto = d.key == 'halflife_won' ? 46 : 48;
    if (d.key != 'halflife_won' && proto < 47) proto = 48;
    final shown = templates.modDisplay(folder, proto: proto, version: version);
    final tail = ' ($folder)';
    var n = shown.toLowerCase().endsWith(tail.toLowerCase()) && shown.toLowerCase() != '$folder$tail'.toLowerCase()
        ? shown.substring(0, shown.length - tail.length)
        : templates.modName(folder);
    if (hlDir.isNotEmpty) {
      if (folder.toLowerCase() == 'tfc') {
        final resolvedTfc = _resolveTfcTitle(pjoin(hlDir, folder), d, version, proto);
        if (resolvedTfc.isNotEmpty) n = resolvedTfc;
      } else if (n.toLowerCase() == folder.toLowerCase() && !templates.hasModName(folder)) {
        final fromLiblist = readLiblistTitle(pjoin(pjoin(hlDir, folder), 'liblist.gam'));
        if (fromLiblist.isNotEmpty) n = fromLiblist;
      } else if (folder.toLowerCase() == 'cstrike' && n.toLowerCase() == 'counter-strike') {
        final fromLiblist = readLiblistTitle(pjoin(pjoin(hlDir, folder), 'liblist.gam'));
        if (fromLiblist.isNotEmpty && _csVersionTokenRx.hasMatch(fromLiblist)) {
          n = fromLiblist;
        }
      }
    }
    return '$n ${engineSuffix(d, version)}';
  }

  /// The entries hl.exe brings: the base game and every mod folder, (title, launch options) (G18).
  List<(String, String)> goldSrcEntries(String exe, GameDef d) {
    final ver = versions.goldVersionOf(exe);
    final dir = pdir(exe);
    return [(goldBaseTitle(d, ver), ''), for (final m in goldSrcModFolders(exe)) (goldModTitle(m, d, ver, hlDir: dir), modOption('-game', m))];
  }

  /// Quake engine mod specifications (G18): game key -> (base folder, archive extension, launch flag).
  static const Map<String, ({String base, String ext, String flag})> quakeEngines = {
    'quakeworld': (base: 'id1', ext: '.pak', flag: '+gamedir'),
    'quake2': (base: 'baseq2', ext: '.pak', flag: '+set game'),
    'quake3': (base: 'baseq3', ext: '.pk3', flag: '+set fs_game'),
    'quake4': (base: 'q4base', ext: '.pk4', flag: '+set fs_game'),
  };

  /// QuakeWorld client data folders that are not mods (G18).
  static bool isQuakeClientFolder(GameDef d, String folder) =>
      d.key == 'quakeworld' && const {'ezquake', 'qw'}.contains(folder.toLowerCase());

  static bool isQuakeModExe(GameDef? d) => d != null && quakeEngines.containsKey(d.key);

  /// Mod folders beside a Quake engine executable: folders containing engine data archives, excluding base and client data folders (G18).
  List<String> quakeModFolders(String exe, GameDef d) {
    final eng = quakeEngines[d.key];
    if (eng == null || exe.isEmpty) return const [];
    final dir = pdir(exe);
    final out = <String>[];
    for (final name in fs.dirs(dir).take(200)) {
      if (name.startsWith('.') || name.length > 40 || !modFolderOk(name)) continue;
      if (name.toLowerCase() == eng.base || isQuakeClientFolder(d, name)) continue;
      final sub = pjoin(dir, name);
      final files = fs.files(sub);
      final hasData = files.any((f) {
        final fl = f.toLowerCase();
        return fl.endsWith(eng.ext) ||
            (eng.ext == '.pak' && fl.endsWith('.pk3')) ||
            fl == 'qwprogs.dat' ||
            fl == 'game.dll' ||
            fl == 'gamex86.dll';
      });
      if (hasData) out.add(name);
    }
    out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  /// Library titles of Quake engine mods (G18a), keyed by lower-case mod folder name.
  static const Map<String, Map<String, String>> quakeModNames = {
  'quakeworld': {'ktx': 'KTX', 'qw': 'QuakeWorld', 'fortress': 'Team Fortress', 'ctf': 'Threewave CTF', 'arena': 'Rocket Arena', 'clanarena': 'Clan Arena', 'kombat': 'Kombat Teams', 'frogbot': 'Frogbot', 'qwdm': 'QW Deathmatch', 'hipnotic': 'Scourge of Armagon', 'rogue': 'Dissolution of Eternity', 'dopa': 'Dimension of the Past', 'mg1': 'Dimension of the Machine', 'ad': 'Arcane Dimensions', 'coop': 'Coop', 'qrack': 'Qrack', 'ra': 'Rocket Arena', 'tf': 'Team Fortress', 'mvdsv': 'MVDSV'},
  'quake2': {'ctf': 'Quake II CTF', 'xatrix': 'The Reckoning', 'rogue': 'Ground Zero', 'action': 'Action Quake 2', 'lithium': 'Lithium II', 'opentdm': 'OpenTDM', 'q2dm': 'Q2 Deathmatch', 'rocketarena': 'Rocket Arena 2', 'arena': 'Rocket Arena 2', 'jailbreak': 'Jailbreak', 'l_fire': "Loki's Minions CTF", 'dday': 'Day of Defeat (Quake 2)', 'gloom': 'Gloom', 'weaponsfactory': 'Weapons Factory', '3zb2': '3rd-Zigock Bot II', 'eraser': 'Eraser Bot', 'zaero': 'Zaero', 'baseq2r': 'Quake II Rerelease'},
  'quake3': {'missionpack': 'Team Arena', 'osp': 'OSP Tourney DM/CA/CTF', 'cpma': 'Challenge ProMode Arena', 'defrag': 'DeFRaG', 'arena': 'Rocket Arena 3', 'ra3': 'Rocket Arena 3', 'ufreeze': 'Ultra Freeze Tag', 'freeze': 'Freeze Tag', 'excessive': 'Excessive Plus', 'threewave': 'Threewave CTF', 'q3ut4': 'Urban Terror 4', 'q3ut3': 'Urban Terror 3', 'westernq3': 'Western Quake 3', 'q3f2': 'Q3 Fortress', 'truecombat': 'True Combat', 'tremulous': 'Tremulous', 'instaunlagged': 'InstaUnlagged', 'unfreeze': 'Unfreeze', 'bfp': 'Bid For Power', 'smokinguns': "Smokin' Guns", 'q3tc045': 'True Combat 0.45', 'wfa': 'Weapons Factory Arena', 'generations': 'Generations Arena', 'noghost': 'NoGhost', 'battle': 'Battle Mod', 'edawn': 'Edawn', 'thefreeze': 'The Freeze', 'q3plus': 'Q3Plus', 'promode': 'Promode', 'baseoa': 'OpenArena'},
  'quake4': {'q4max': 'Q4Max', 'q4ctf': 'Quake 4 CTF', 'xbattle': 'X-Battle', 'arena': 'Rocket Arena (Quake 4)', 'q4ra': 'Rocket Arena (Quake 4)'},
};

  /// The old table's name of a Quake engine mod folder, else null (G18a).
  static String? quakeModName(String gameKey, String folder) => quakeModNames[gameKey]?[folder.toLowerCase()];

  /// Display title of a Quake mod folder: the old table, then the game's mod table, else the folder name (G18a).
  String quakeModTitle(String folder, GameDef d) => quakeModName(d.key, folder) ?? templates.modNameFor(d, folder);

  /// The entries a Quake engine executable brings: the base game and every mod folder, (title, launch options) (G18).
  List<(String, String)> quakeEntries(String exe, GameDef d) {
    final eng = quakeEngines[d.key];
    if (eng == null) return [(d.name, '')];
    return [(d.name, ''), for (final m in quakeModFolders(exe, d)) (quakeModTitle(m, d), modOption(eng.flag, m))];
  }

  /// A retail launcher (cstrike.exe) is titled by its folder plus " retail" (G10).
  String foundTitle(FoundGame f) {
    final base = pname(f.exe).toLowerCase();
    if (base == 'hl.exe') return f.def.name;
    final lv = versions.goldVersionOf(f.exe);
    if (lv.isEmpty && base != 'cstrike.exe') return f.def.name;
    final t = goldModTitle(pstem(f.exe), f.def, lv, hlDir: pdir(f.exe));
    final p = t.lastIndexOf(' (');
    return p > 0 ? '${t.substring(0, p)} retail${t.substring(p)}' : '$t retail';
  }

  /// The question before adding a known game (G17): lines of the dialog.
  List<String> addQuestion(GameDef d, String exe, {String version = ''}) {
    final lines = ['Add ${d.name}${version.isNotEmpty ? ' $version' : ''} (${pname(exe)})?', 'Preset: ${d.name}'];
    final mods = isGoldSrcExe(exe, d)
        ? goldSrcModFolders(exe)
        : (isQuakeModExe(d) ? quakeModFolders(exe, d) : const <String>[]);
    if (mods.isNotEmpty) {
      var t = 'Mods too: ${mods.join(', ')}';
      if (t.length > 58) t = '${t.substring(0, 55)}...';
      lines.add(t);
    }
    return lines;
  }

  /// The note when no program was chosen (G17).
  static String noProgramNote(GameDef d) =>
      d.steamApp > 0 ? 'Choose the game executable or a game that Steam has.' : 'This game is not on Steam. Choose the game executable.';
}

/// A registry path `HIVE\KEY\NAME` (a trailing backslash = the default value) read in the 64 bit view, then the 32 bit one.
String? readRegistryPath(RegistryReader r, String path) {
  final h = path.indexOf(r'\');
  if (h < 0) return null;
  final hive = switch (path.substring(0, h).toUpperCase()) {
    'HKEY_LOCAL_MACHINE' || 'HKLM' => 'HKEY_LOCAL_MACHINE',
    'HKEY_CURRENT_USER' || 'HKCU' => 'HKEY_CURRENT_USER',
    'HKEY_CLASSES_ROOT' || 'HKCR' => 'HKEY_CLASSES_ROOT',
    _ => null,
  };
  if (hive == null) return null;
  var rest = path.substring(h + 1);
  var name = '';
  if (!rest.endsWith(r'\')) {
    final l = rest.lastIndexOf(r'\');
    if (l < 0) return null;
    name = rest.substring(l + 1);
    rest = rest.substring(0, l);
  } else {
    rest = rest.replaceAll(RegExp(r'\\+$'), '');
  }
  for (final v64 in [true, false]) {
    final s = r.value('$hive\\$rest', name, view64: v64);
    if (s != null && s.isNotEmpty) return s;
  }
  // Uninstall keys listed without a value name (e.g. ...\Uninstall\ioquake3_is1): read InstallLocation or default value.
  if (name.isNotEmpty && rest.toLowerCase().endsWith(r'\uninstall')) {
    final fullKey = '$hive\\$rest\\$name';
    for (final valName in const ['InstallLocation', '']) {
      for (final v64 in [true, false]) {
        final s = r.value(fullKey, valName, view64: v64);
        if (s != null && s.isNotEmpty) return s;
      }
    }
  }
  return null;
}

/// Launcher ids on this computer (G14): Epic manifests (`*.item`), GOG and Ubisoft registry keys, EA installer data.
class LauncherIds {
  LauncherIds(this.fs, {this.registry = const NoRegistry()});
  final LibFs fs;
  final RegistryReader registry;
  static final RegExp epicIdRx = RegExp(r'^[A-Za-z0-9]{1,64}(:[A-Za-z0-9]{1,64}){0,2}$');

  /// Epic: (AppName, InstallLocation) of every manifest of [manifestDir] under 1 MB.
  List<(String, String)> epic(String manifestDir) {
    final out = <(String, String)>[];
    for (final f in fs.files(manifestDir).take(500)) {
      if (!f.toLowerCase().endsWith('.item')) continue;
      final b = fs.read(pjoin(manifestDir, f), max: 1 << 20);
      if (b == null) continue;
      final t = String.fromCharCodes(b);
      final app = RegExp(r'"AppName"\s*:\s*"([^"]{1,200})"').firstMatch(t)?.group(1) ?? '';
      final loc = RegExp(r'"InstallLocation"\s*:\s*"([^"]{1,400})"').firstMatch(t)?.group(1) ?? '';
      if (epicIdRx.hasMatch(app) && loc.isNotEmpty) out.add((app, loc.replaceAll(r'\\', r'\')));
    }
    return out;
  }

  /// GOG: game ids (key names of digits) with their path.
  List<(String, String)> gog() => [
        for (final v64 in [false, true])
          for (final k in registry.subKeys(r'HKEY_LOCAL_MACHINE\SOFTWARE\GOG.com\Games', view64: v64))
            if (RegExp(r'^\d{1,20}$').hasMatch(k)) (k, registry.value('HKEY_LOCAL_MACHINE\\SOFTWARE\\GOG.com\\Games\\$k', 'path', view64: v64) ?? '')
      ];

  /// Ubisoft: install ids (key names of digits) with their folder.
  List<(String, String)> ubisoft() => [
        for (final v64 in [false, true])
          for (final k in registry.subKeys(r'HKEY_LOCAL_MACHINE\SOFTWARE\Ubisoft\Launcher\Installs', view64: v64))
            if (RegExp(r'^\d{1,10}$').hasMatch(k)) (k, registry.value('HKEY_LOCAL_MACHINE\\SOFTWARE\\Ubisoft\\Launcher\\Installs\\$k', 'InstallDir', view64: v64) ?? '')
      ];

  /// EA: the content id of `__Installer/installerdata.xml` of a game folder, "" when none.
  String ea(String gameDir) {
    final b = fs.read(pjoin(pjoin(gameDir, '__Installer'), 'installerdata.xml'), max: 1 << 20);
    if (b == null) return '';
    final m = RegExp(r'<contentID>\s*([A-Za-z0-9.:_\-]{1,64})\s*</contentID>').firstMatch(String.fromCharCodes(b));
    return m?.group(1) ?? '';
  }
}
