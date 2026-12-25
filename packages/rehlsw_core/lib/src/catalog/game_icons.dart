/// Icon names of the games and their mods (`_icons.yml`, section icons): the game's own icon, then `defs` by key, `games` by
/// template key; a row's mod folder can pick a mod icon (`mods`). Names are file names without `.png` in assets/icons/games.
library;

import 'catalog.dart';
import 'game_def.dart';

class GameIcons {
  GameIcons(Catalog c) {
    final s = c.sections['icons'];
    Map<String, Object?> part(String k) => s is Map && s[k] is Map ? (s[k]! as Map).cast<String, Object?>() : const {};
    final defs = part('defs'), games = part('games'), mods = part('mods');
    final jtSec = c.sections['join-templates'];
    final jtGames = jtSec is Map && jtSec['games'] is Map ? jtSec['games']! as Map : const <Object?, Object?>{};
    String norm(String v) => v.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final jtByNormName = <String, String>{
      for (final kv in jtGames.entries)
        if (!'${kv.key}'.startsWith('own_') && kv.value is Map && (kv.value as Map)['name'] is String)
          norm((kv.value as Map)['name'] as String): '${kv.key}',
    };
    for (final g in c.games) {
      final own = g.icon;
      final ownIcon = own != null && own.isNotEmpty;
      final name = ownIcon
          ? own.replaceAll(RegExp(r'\.png$'), '')
          : (defs[g.key] is String ? defs[g.key]! as String : null) ?? (games[g.templateKey] is String ? games[g.templateKey]! as String : null) ?? g.key;
      final n = g.name.toLowerCase();
      _byGame[n] = name;
      _defs[n] = g;
      // mod icons by template key (explicit or matched by join-template name, e.g. Q3, BF2), else Half-Life groups
      final src = g.onlineSource;
      final source = src.startsWith('valve:appid') || src.startsWith('valve:mod');
      final tplKey = g.templateKey.isNotEmpty ? g.templateKey : (jtByNormName[norm(g.name)] ?? '');
      final byTemplate = mods[tplKey];
      final m = byTemplate ?? (g.family == 'goldsrc' ? mods[source ? 'HL2' : 'HL'] : null);
      if (m is Map) {
        _mods[n] = {
          for (final e in m.entries)
            if (e.key is String && e.value is String) (e.key as String).toLowerCase(): e.value as String,
        };
      }
      // a Source game keeps its own picture in its own folder (the first it names, or any when it names none): the
      // Source mod table is for foreign mods inside it (CS Promod in Counter-Strike: Source), as the old app
      if (byTemplate == null && source) {
        final f = g.folders;
        _ownFolder[n] = f == null || f.isEmpty ? '*' : f.first.toLowerCase();
      }
    }
  }

  final Map<String, String> _byGame = {};
  final Map<String, GameDef> _defs = {};
  final Map<String, Map<String, String>> _mods = {};
  final Map<String, String> _ownFolder = {};

  /// Counter-Strike folders up to 1.3 (all betas and 1.0/1.1/1.2/1.3) use the old red-black-green icon (`hl_csbeta`),
  /// 1.4 and above use `hl_cs`.
  static final RegExp _csOldFolderRx = RegExp(
    r'^(?:cstrike[._-]?beta(?:\d+[a-z]?)?|cs[._-]?beta(?:\d+[a-z]?)?|cstrk[._-]?[02-9]\d[a-z]?|cstr(?:ike|k)[._-]?1[0123][a-z]?|cs[._-]?1[0123][a-z]?)(?:_\d+)?$',
  );
  static final RegExp _csNewFolderRx = RegExp(
    r'^(?:cstr(?:ike|k)[._-]?1[4-9][a-z]?|cs[._-]?1[4-9][a-z]?)(?:_\d+)?$',
  );

  /// Trailing version, edition, or duplicate suffix stripped when matching renamed mod folders
  /// (e.g. `svencoop40b`, `dod_beta13b`, `dod_beta13b_2`, `si_097bsp2`, `action_dc`).
  static final RegExp _modVersionTailRx = RegExp(
    r'(?:[._-]?(?:(?:beta|alpha|rc|v)?\d+(?:[._]\d+)*(?:[a-z]+\d*)*)|[._-](?:dc|gold|sp\d+|openbeta|beta|alpha|rc))$',
  );

  /// Pictures of a family for a game without its own (Odamex: Doom, user games of a Quake engine).
  static const Map<String, String> _familyParent = {
    'odamex': 'doom',
    'zandronum': 'doom',
    'q3': 'quake3',
    'q2': 'quake2',
    'qw': 'quakeworld',
    'd3': 'doom3',
  };

  /// The icon name of a game (by its name), with the row's mod folder when that has its own icon, or "" when unknown.
  String of(String game, [String folder = '']) {
    final g = game.toLowerCase();
    if (folder.isNotEmpty) {
      final f = folder.toLowerCase();
      final own = _ownFolder[g];
      if (own != null && (own == '*' || own == f)) {
        return _byGame[g] ?? '';
      }
      final mods = _mods[g];
      final m = mods?[f];
      if (m != null) return m;
      if (mods != null) {
        if (mods['cstrike'] == 'hl_cs') {
          if (_csOldFolderRx.hasMatch(f)) return 'hl_csbeta';
          if (_csNewFolderRx.hasMatch(f)) return 'hl_cs';
        }
        var cur = f;
        for (var i = 0; i < 3; i++) {
          final base = cur.replaceFirst(_modVersionTailRx, '');
          if (base.isEmpty || base == cur) break;
          final bm = mods[base];
          if (bm != null) return bm;
          cur = base;
        }
      }
    }
    return _byGame[g] ?? '';
  }

  /// The picture a game shows when its own is not shipped ([exists] says what is): its template key, else its parent: a
  /// Doom carrier Doom, a Source mod (valve:mod) Half-Life 2, a GoldSrc game Half-Life, a Quake engine game its Quake; a
  /// Steam app (valve:appid) none. "" when none exists.
  String parentOf(String game, bool Function(String name) exists) {
    final d = _defs[game.toLowerCase()];
    if (d == null) return '';
    final src = d.onlineSource;
    final parent = d.family == 'goldsrc'
        ? (src.startsWith('valve:appid') ? '' : (src.startsWith('valve:mod') ? 'hl2_steam' : 'hl'))
        : (_familyParent[d.family] ?? '');
    for (final n in [d.templateKey.toLowerCase(), parent]) {
      if (n.isNotEmpty && exists(n)) return n;
    }
    return '';
  }

  /// The shipped picture of a game and the row's mod folder: the mod's, else the game's own, else its parent
  /// ([parentOf]); "" when none exists.
  String shown(String game, String folder, bool Function(String name) exists) {
    for (final n in [if (folder.isNotEmpty) of(game, folder), of(game)]) {
      if (n.isNotEmpty && exists(n)) return n;
    }
    return parentOf(game, exists);
  }
}
