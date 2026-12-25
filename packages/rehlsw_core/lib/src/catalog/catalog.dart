/// The effective catalog (01-game-catalog effective, merge): shipped files, usergames/, games_user.yml.
library;

import '../common/text.dart';
import '../query/template.dart' show tplValidate;
import 'fields.dart';
import 'game_def.dart';
import 'game_files.dart';
import 'rules.dart';

/// Where the catalog reads its files from. Paths use "/".
abstract class CatalogFiles {
  /// A shipped file below data/ ("games/index.yml", "redist/redist.yml"); null when missing.
  String? shipped(String rel);

  /// A file of the user's data folder ("usergames/index.yml", "games_user.yml"); null when missing.
  String? user(String rel);

  /// Size in bytes of a user file; null when missing.
  int? userSize(String rel);

  /// Names of the .yml files in usergames/ (at most 500), for the log of files the index does not list.
  List<String> userGameFiles();
}

/// A catalog from a text lookup: shipped files and, when given, user files.
class MapCatalogFiles implements CatalogFiles {
  MapCatalogFiles(this.shippedFiles, [this.userFiles = const {}]);
  final Map<String, String> shippedFiles, userFiles;
  @override
  String? shipped(String rel) => shippedFiles[rel];
  @override
  String? user(String rel) => userFiles[rel];
  @override
  int? userSize(String rel) => userFiles[rel]?.length;
  @override
  List<String> userGameFiles() => [
        for (final k in userFiles.keys)
          if (k.startsWith('usergames/') && k.endsWith('.yml') && !k.substring(10).contains('/')) k.substring(10)
      ];
}

class Catalog {
  Catalog._(this._games, this._problems, this._masterLists, this._userMasters, this._hasUserMasters, this._sections,
      this._redistKeys, this._log);

  List<GameDef> _games;
  List<FileProblem> _problems;
  Map<String, List<String>> _masterLists, _userMasters;
  bool _hasUserMasters;
  Map<String, Object?> _sections;
  List<String> _redistKeys, _log;
  int _generation = 0;

  List<GameDef> get games => _games;
  List<FileProblem> get problems => _problems;

  /// Shared default master lists (won2, dpmaster, gamespy, ut2k4, steam) in the form host/port.
  Map<String, List<String>> get masterLists => _masterLists;

  /// The user's master slots as written (games_user.yml masters:).
  Map<String, List<String>> get userMasters => _userMasters;
  bool get hasUserMasters => _hasUserMasters;

  /// Merged data sections (join-templates, rcon, addons, icons, launchers).
  Map<String, Object?> get sections => _sections;
  List<String> get redistKeys => _redistKeys;

  /// Lines for the log (files not read).
  List<String> get log => _log;

  /// Counts [reload]s: a holder of something built from the games drops it when this changes.
  int get generation => _generation;

  /// Takes everything of [fresh] in one step (01 rule 11c): every holder of this catalog sees the new games at once.
  void reload(Catalog fresh) {
    _games = fresh._games;
    _problems = fresh._problems;
    _masterLists = fresh._masterLists;
    _userMasters = fresh._userMasters;
    _hasUserMasters = fresh._hasUserMasters;
    _sections = fresh._sections;
    _redistKeys = fresh._redistKeys;
    _log = fresh._log;
    _byKeyMap = null;
    _byNameMap = null;
    _ruleGamesCache = null;
    _byRulesCache = null;
    _goldVersionCache = null;
    _generation++;
  }

  Map<String, GameDef>? _byKeyMap, _byNameMap;
  Map<String, GameDef> get _byKey => _byKeyMap ??= {for (final g in _games) g.key: g};
  Map<String, GameDef> get _byName => _byNameMap ??= () {
        final m = ciMap<GameDef>();
        for (final g in _games) {
          m.putIfAbsent(g.name, () => g);
        }
        return m;
      }();

  GameDef? byKey(String key) => _byKey[key];
  GameDef? byName(String name) => _byName[name];

  static const Object _noRuleMatch = Object();
  List<GameDef>? _ruleGamesCache;
  Expando<Object>? _byRulesCache;

  List<GameDef> get _ruleGames => _ruleGamesCache ??= () {
        final indexed = <(GameDef, int)>[
          for (var i = 0; i < _games.length; i++)
            if (_games[i].match != null) (_games[i], i),
        ];
        indexed.sort((a, b) {
          final p = b.$1.priority.compareTo(a.$1.priority);
          return p != 0 ? p : a.$2.compareTo(b.$2);
        });
        return [for (final e in indexed) e.$1];
      }();

  /// The game an answer belongs to by the rules: of all matching games the highest priority, ties to catalog order.
  GameDef? byRules(Map<String, String>? facts) {
    if (facts == null) return null;
    final memo = _byRulesCache ??= Expando<Object>('catalogByRules');
    final cached = memo[facts];
    if (cached != null) {
      return identical(cached, _noRuleMatch) ? null : cached as GameDef;
    }
    GameDef? match;
    for (final g in _ruleGames) {
      if (Rules.matches(g.match, facts)) {
        match = g;
        break;
      }
    }
    memo[facts] = match ?? _noRuleMatch;
    return match;
  }

  Map<int, String>? _goldVersionCache;

  /// Half-Life version text of a GoldSrc protocol (01-game-catalog rule 42).
  String goldVersion(int proto) {
    final cache = _goldVersionCache ??= {};
    final hit = cache[proto];
    if (hit != null) return hit;
    final def = byName('Half-Life (Steam)');
    final key = '$proto';
    final v = def?.versions?[key];
    final String result;
    if (v != null) {
      result = '$v (P$proto)';
    } else {
      final all = <(List<int>, String)>[];
      def?.builds?.forEach((k, val) {
        if (val == key) {
          final pv = _version(k);
          if (pv != null) all.add((pv, k));
        }
      });
      if (all.isEmpty) {
        result = 'P$proto';
      } else {
        all.sort((a, b) => _cmpVersion(a.$1, b.$1));
        result = '${all.last.$2} (P$proto)';
      }
    }
    if (cache.length >= 512) cache.clear();
    cache[proto] = result;
    return result;
  }

  /// Builds the catalog from the files.
  static Catalog build(CatalogFiles files) {
    final entries = <Map<String, Object?>>[];
    final problems = <FileProblem>[];
    final state = FileReadState();
    final log = <String>[];
    final known = <String>{};
    final redistText = files.shipped('redist/redist.yml');
    final redist = RedistKeys.read(redistText);
    redistKeysForChecks = redistText == null ? null : redist;
    // shipped
    final idx = files.shipped('games/index.yml');
    if (idx == null) {
      problems.add(const FileProblem('games/index.yml', 0, 0, 'Could not read the index that ships with the program.'));
    } else {
      for (final name in indexNames(idx, 'games/index.yml', problems)) {
        final t = files.shipped('games/$name');
        if (t == null) {
          problems.add(FileProblem('games/$name', 0, 0, 'Could not read the file that ships with the program.'));
          continue;
        }
        readGameText('games/$name', t, entries, problems, state, known);
      }
    }
    // usergames/
    const idxFile = 'usergames/index.yml';
    final uidx = files.user(idxFile);
    if (uidx != null) {
      if ((files.userSize(idxFile) ?? 0) > 256 * 1024) {
        problems.add(const FileProblem(idxFile, 0, 0, 'The index is larger than 256 KB.'));
      } else {
        final names = indexNames(uidx, idxFile, problems);
        for (final n in names) {
          final rel = 'usergames/$n';
          final t = files.user(rel);
          if (t == null) {
            problems.add(FileProblem(idxFile, 0, 0, '"$n" is in the index but not in the folder.'));
            continue;
          }
          if ((files.userSize(rel) ?? 0) > 4 * 1024 * 1024) {
            problems.add(FileProblem(rel, 0, 0, 'The file is larger than 4 MB.'));
            continue;
          }
          readGameText(rel, t, entries, problems, state, known);
        }
        for (final f in files.userGameFiles().take(500)) {
          if (f.toLowerCase() != 'index.yml' && !names.any((x) => x.toLowerCase() == f.toLowerCase())) {
            log.add('usergames/$f is not in index.yml: not read');
          }
        }
      }
    }
    // games_user.yml
    final ut = files.user('games_user.yml');
    if (ut != null) {
      if ((files.userSize('games_user.yml') ?? 0) > 4 * 1024 * 1024) {
        problems.add(const FileProblem('games_user.yml', 0, 0, 'The file is larger than 4 MB.'));
      } else {
        readGameText('games_user.yml', ut, entries, problems, state, known);
      }
    }
    // merge
    final list = <GameDef>[];
    final at = <String, int>{};
    final hidden = <String>{};
    for (final e in entries) {
      final file = e['_file'] as String? ?? '';
      final key = e['key'];
      if (key is! String || key.isEmpty) {
        problems.add(FileProblem(file, 0, 0, 'An entry has no "key" (the short name of the game), so it was skipped.'));
        continue;
      }
      final lk = key.toLowerCase();
      final hv = e['hidden'];
      if (e.containsKey('hidden')) {
        if (hv == true) {
          hidden.add(lk);
        } else {
          hidden.remove(lk);
        }
      }
      final i = at[lk];
      if (i != null) {
        list[i] = fromEntry(list[i], e);
      } else if (e.containsKey('name')) {
        at[lk] = list.length;
        list.add(fromEntry(null, e));
      } else if (!e.containsKey('hidden')) {
        problems.add(FileProblem(file, 0, 0, 'Game "$key" changes a game that does not exist and has no "name" to add it as a new one.'));
      }
    }
    list.removeWhere((g) => hidden.contains(g.key.toLowerCase()));
    final um = <String, List<String>>{};
    (state.userMasters ?? const {}).forEach((k, v) => um[k] = v);
    return Catalog._(List.unmodifiable(list), problems, state.masterLists ?? const {}, um, state.hasUserMasters,
        state.sections, redist, log);
  }

  /// A new game, or the change of [cur] by one entry (rules 26 to 29).
  static GameDef fromEntry(GameDef? cur, Map<String, Object?> e) {
    String? s(String k) => e[k] is String ? e[k] as String : null;
    List<String>? a(String k) => e[k] is List ? [for (final x in e[k] as List) '$x'] : null;
    List<int>? n(String k) => e[k] is List ? [for (final x in e[k] as List) if (x is int) x] : null;
    Map<String, String>? d(String k) =>
        e[k] is Map ? {for (final x in (e[k] as Map).entries) '${x.key}': '${x.value}'} : null;
    int i(String k, int dflt) => e[k] is int ? e[k] as int : dflt;
    final key = s('key') ?? '';
    final name = s('name') ?? cur?.name ?? key;
    var g = cur ??
        GameDef(
          key: key,
          name: name,
          // a game without a query block gets no family (it is asked by nothing)
          family: s('family') ?? (e['_query'] == true ? 'goldsrc' : ''),
          lanPorts: n('lanPorts') ?? const [],
          titles: a('titles') ?? [name.toLowerCase()],
          joinArgs: a('join') ?? const [],
          onlineSource: s('source') ?? '',
          minProto: i('protoMin', 0),
          maxProto: i('protoMax', 255),
          templateKey: s('template') ?? '',
        );
    if (cur != null) {
      g = g.copyWith(
        name: name,
        family: s('family'),
        lanPorts: n('lanPorts'),
        titles: a('titles'),
        joinArgs: a('join'),
        onlineSource: s('source'),
        minProto: i('protoMin', g.minProto),
        maxProto: i('protoMax', g.maxProto),
        templateKey: s('template'),
      );
    }
    final tp = a('titles+');
    if (tp != null) g = g.copyWith(titles: _distinctCi([...g.titles, ...tp]));
    final lp = n('lanPorts+');
    if (lp != null) g = g.copyWith(lanPorts: {...g.lanPorts, ...lp}.toList());
    final fp = a('folders+');
    if (fp != null) g = g.copyWith(folders: _distinctCi([...?g.folders, ...fp]));
    final sp = s('source+');
    if (sp != null && sp.isNotEmpty) {
      final c = sp.indexOf(':');
      g = g.copyWith(
          onlineSource: c > 0 && g.onlineSource.startsWith(sp.substring(0, c + 1))
              ? '${g.onlineSource},${sp.substring(c + 1)}'
              : sp);
    }
    final ic = s('icon');
    if (ic != null) g = g.copyWith(icon: ic);
    if (e['tpl'] is Map) {
      final t = _tpl(e['tpl']! as Map);
      if (tplValidate(t) == null) g = g.copyWith(query: t);
    }
    final fo = a('folders');
    if (fo != null) g = g.copyWith(folders: fo);
    if (e.containsKey('match')) g = g.copyWith(match: e['match']);
    if (e.containsKey('names')) g = g.copyWith(names: e['names']);
    final mo = d('modes');
    if (mo != null) g = g.copyWith(modes: mo);
    final ve = d('versions');
    if (ve != null) g = g.copyWith(versions: ve);
    final bu = d('builds');
    if (bu != null) g = g.copyWith(builds: bu);
    final la = d('launchers');
    if (la != null) g = g.copyWith(launchers: {for (final x in la.entries) x.key.toLowerCase(): x.value});
    final bp = d('builds+');
    if (bp != null) g = g.copyWith(builds: {...?g.builds, ...bp});
    final vp = d('versions+');
    if (vp != null) g = g.copyWith(versions: {...?g.versions, ...vp});
    final hs = s('heading-style');
    if (hs != null && hs.isNotEmpty && HeadingNames.valid(hs)) g = g.copyWith(headingStyle: hs);
    final dl = s('download');
    if (dl != null && dl.isNotEmpty) g = g.copyWith(download: dl);
    final fe = s('fetch');
    if (fe != null && fe.isNotEmpty && FetchSpec.isValid(fe)) g = g.copyWith(fetch: fe);
    final cf = a('config');
    if (cf != null && cf.isNotEmpty) g = g.copyWith(config: cf.where(GameConfigProgram.valid).take(4).toList());
    final rd = a('redist');
    if (rd != null && rd.isNotEmpty) g = g.copyWith(redist: rd.where(RedistKeys.validKey).take(6).toList());
    if (e['steam'] is int) g = g.copyWith(steamApp: e['steam']! as int);
    final se = s('steamExe');
    if (se != null && se.isNotEmpty && GameConfigProgram.valid(se)) g = g.copyWith(steamExe: se);
    final pm = s('passwordMode');
    if (pm != null && pm.isNotEmpty && PasswordModes.valid(pm)) g = g.copyWith(passwordMode: pm);
    if (e.containsKey('steamRun')) g = g.copyWith(steamRun: e['steamRun'] == true);
    if (e.containsKey('antiCheat')) g = g.copyWith(antiCheat: e['antiCheat'] == true);
    final cp = s('connectPort');
    if (cp != null && cp.isNotEmpty && ConnectPorts.valid(cp)) g = g.copyWith(connectPort: cp);
    final pb = s('probe');
    if (pb != null && pb.isNotEmpty) g = g.copyWith(probe: pb);
    if (e['queryPorts'] is List) {
      g = g.copyWith(
          queryPorts: [for (final x in e['queryPorts']! as List) if (x is String && x.isNotEmpty) x].take(4).toList());
    }
    if (e['priority'] is int) g = g.copyWith(priority: e['priority']! as int);
    if (e.containsKey('strict')) g = g.copyWith(strict: e['strict'] == true);
    return g;
  }

  static QueryTemplateDef _tpl(Map<Object?, Object?> m) {
    final c = ciMap<Object?>();
    m.forEach((k, v) => c['$k'] = v);
    String s(String k, String d) => c[k] is String ? c[k]! as String : d;
    return QueryTemplateDef(
      transport: s('transport', 'udp'),
      request: s('request', ''),
      header: s('header', ''),
      format: s('format', 'kv'),
      delim: s('delim', r'\'),
      masterUrl: s('masterUrl', ''),
      masterPath: s('masterPath', ''),
      portOffset: c['portOffset'] is int ? c['portOffset']! as int : 0,
      fields: c['fields'] is Map ? {for (final x in (c['fields']! as Map).entries) '${x.key}': '${x.value}'} : {},
    );
  }
}

List<String> _distinctCi(List<String> l) {
  final seen = <String>{};
  final out = <String>[];
  for (final x in l) {
    if (seen.add(x.toLowerCase())) out.add(x);
  }
  return out;
}

/// A version of 2 to 4 numbers (System.Version); null otherwise.
List<int>? _version(String s) {
  final p = s.split('.');
  if (p.length < 2 || p.length > 4) return null;
  final out = <int>[];
  for (final x in p) {
    final n = tryInt(x);
    if (n == null || n < 0) return null;
    out.add(n);
  }
  return out;
}

int _cmpVersion(List<int> a, List<int> b) {
  for (var i = 0; i < 4; i++) {
    final x = i < a.length ? a[i] : -1, y = i < b.length ? b[i] : -1;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
