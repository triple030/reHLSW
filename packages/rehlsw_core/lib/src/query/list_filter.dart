/// Which answers a game's list keeps (01-game-catalog list-filter, rule 41).
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../masters/quake_masters.dart' show goldSrcEngineApps;
import 'record.dart';

final RegExp _valveAppIdRx = RegExp(r'^valve:appid=(\d{1,9})');

bool sourceProtocolOk(GameDef d, ServerRecord f) {
  if (d.family != 'goldsrc' || !d.onlineSource.startsWith('valve:appid=')) return true;
  final want = int.tryParse(_valveAppIdRx.firstMatch(d.onlineSource)?.group(1) ?? '');
  if (want != null && goldSrcEngineApps.contains(want)) return true;
  return f.proto == 0 || f.proto < 40;
}

/// Legacy CS:GO servers on Steam AppID 730 positively identified as `counterstrike_go` by catalog rules.
bool isLegacyCsgo730(Catalog c, GameDef d, ServerRecord f) =>
    d.key == 'counterstrike_go' && f.appId == 730 && f.raw != null && c.byRules(f.raw)?.key == 'counterstrike_go';

bool appIdOk(GameDef d, ServerRecord f, {Catalog? catalog}) {
  if (!d.onlineSource.startsWith('valve:appid=')) return true;
  if (catalog != null && isLegacyCsgo730(catalog, d, f)) return true;
  // the first number: a source of several parts (valve:appid=225840;valve:gamedir=svencoop) names its app first
  final want = int.tryParse(_valveAppIdRx.firstMatch(d.onlineSource)?.group(1) ?? '');
  if (want == null) return true;
  return f.appId == want || ((f.appId == 0 || sdkBaseApps.contains(f.appId)) && d.folders != null);
}

/// The Source SDK Base apps: old Source builds and mods answer with them (Counter-Strike: Source v34 says 215).
const Set<int> sdkBaseApps = {215, 218, 243750};

bool strictOk(Catalog c, GameDef d, ServerRecord f) => !d.strict || f.raw == null || c.byRules(f.raw)?.key == d.key;

bool familyRuleOk(Catalog c, GameDef d, ServerRecord f) {
  if (f.raw == null || (d.family != 'q3' && d.family != 'd3' && d.family != 'nq')) return true;
  final best = c.byRules(f.raw);
  final sameGroup = best != null &&
      (best.family == d.family ||
          (d.family == 'q3' && best.family == 'nq') ||
          (d.family == 'nq' && best.family == 'q3'));
  if (sameGroup) return best.key == d.key;
  if (d.family == 'q3' || d.family == 'nq') {
    if (d.key == 'quake3' || d.match == null) return true;
    // rule 41a, only adding: an answer no rule at all knows also goes to the one game whose lists ask its protocol
    return best == null && protocolOwner(c, f.raw!) == d.key;
  }
  return d.key == 'doom3' || d.match == null;
}

/// Protocols the bare `dpmaster` kind asks on the shared list (03 rules 14, 20c), used across the client,
/// the Masters test, and rule 41a.
const List<String> dpmasterProtocols = ['68', '71', '43', '67'];

final Expando<(int, Map<String, List<(String, String)>>)> _q3Claims = Expando();

/// Rule 41a: protocol to the (game key, gamename or '') pairs of the q3 games whose list sources ask it.
Map<String, List<(String, String)>> _claimsOf(Catalog c) {
  final cached = _q3Claims[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final m = <String, List<(String, String)>>{};
  void add(String proto, String key, String name) {
    final l = m[proto] ??= [];
    if (!l.contains((key, name))) l.add((key, name));
  }

  for (final g in c.games) {
    if (g.family != 'q3' && g.family != 'nq') continue;
    for (final p in splitSource(g.onlineSource)) {
      if (p == 'dpmaster' || p.startsWith('dpmaster:')) {
        for (final n in dpmasterProtocols) {
          add(n, g.key, '');
        }
      } else if (p.startsWith('dp:')) {
        for (final e in p.substring(3).split(',')) {
          final w = e.trim().split('/');
          if (w.length != 3) continue;
          final arg = w[2].trim();
          final sp = arg.lastIndexOf(' ');
          final n = sp < 0 ? arg : arg.substring(sp + 1);
          if (int.tryParse(n) == null) continue;
          add(n, g.key, sp < 0 ? '' : arg.substring(0, sp).trim().toLowerCase());
        }
      }
    }
  }
  _q3Claims[c] = (c.generation, m);
  return m;
}

/// The one q3 game whose list sources ask the protocol of an answer (rule 41a); null when none or several do.
String? protocolOwner(Catalog c, Map<String, String> raw) {
  final claims = _claimsOf(c)[(raw['protocol'] ?? '').trim()];
  if (claims == null) return null;
  final gn = (raw['gamename'] ?? '').trim().toLowerCase();
  final keys = {for (final (k, n) in claims) if (n.isEmpty || n == gn) k};
  return keys.length == 1 ? keys.first : null;
}

/// The parts of a source (03 rule 1): split at ";", a "gsm:" part takes the rest of the text.
List<String> splitSource(String source) {
  final out = <String>[];
  var rest = source.trim();
  while (rest.isNotEmpty && out.length < 16) {
    if (rest.startsWith('gsm:')) {
      out.add(rest);
      break;
    }
    final i = rest.indexOf(';');
    final p = (i < 0 ? rest : rest.substring(0, i)).trim();
    if (p.isNotEmpty) out.add(p);
    if (i < 0) break;
    rest = rest.substring(i + 1).trim();
  }
  return out;
}

/// GameSpy game names of a source: its gs1, gs2, gsm and pws parts, in order.
List<String> gameSpyNamesOf(String source) {
  final out = <String>[];
  for (final p in splitSource(source)) {
    if (p.startsWith('gs1:') || p.startsWith('pws:')) {
      final w = p.split(':');
      if (w.length > 1 && w[1].trim().isNotEmpty) out.add(w[1].trim());
    } else if (p.startsWith('gs2:')) {
      final w = p.split(':');
      final n = w.length >= 4 ? w[2].trim() : (w.length >= 2 ? w[1].trim() : '');
      if (n.isNotEmpty) out.add(n);
    } else if (p.startsWith('gsm:')) {
      for (final x in p.substring(4).split(';')) {
        final n = x.split(':')[0].trim();
        if (n.isNotEmpty) out.add(n);
      }
    }
  }
  return out;
}

const int _gsNamesCacheMax = 512;
final Map<String, Set<String>> _gsNamesCache = {};

Set<String> _gsNames(String s) {
  if (s.isEmpty) return const {};
  final cached = _gsNamesCache[s];
  if (cached != null) return cached;
  final set = Set<String>.unmodifiable({for (final n in gameSpyNamesOf(s)) n.toLowerCase()});
  if (_gsNamesCache.length >= _gsNamesCacheMax) _gsNamesCache.clear();
  _gsNamesCache[s] = set;
  return set;
}

final Expando<(int, Set<String>)> _catalogGsNames = Expando();

/// GameSpy name (rule 41): an answer that names another catalog game's GameSpy name and none of this game's is left out.
bool gameSpyNameOk(Catalog c, GameDef d, ServerRecord f) {
  if (f.gameKey.isEmpty) return true;
  final own = _gsNames(d.onlineSource);
  if (own.isEmpty) return true;
  final k = f.gameKey.toLowerCase();
  if (own.contains(k)) return true;
  // a list pass asks one part of the source: the names of the game's other parts are this game's too
  final whole = c.byKey(d.key)?.onlineSource;
  if (whole != null && whole != d.onlineSource && _gsNames(whole).contains(k)) return true;
  final cached = _catalogGsNames[c];
  final all = (cached != null && cached.$1 == c.generation)
      ? cached.$2
      : (_catalogGsNames[c] = (c.generation, {for (final g in c.games) ..._gsNames(g.onlineSource)})).$2;
  return !all.contains(k);
}

Catalog? _lastKeepCat;
int _lastKeepGen = -1;
GameDef? _lastKeepDef;
ServerRecord? _lastKeepRow;
bool _lastKeepVal = false;

/// Matches [actual] against an expected mod [folder] by exact lowercase equality or separator token boundary,
/// so `left4dead2` cannot prefix-match `left4dead` and `tfc` cannot prefix-match `tf`.
bool folderMatches(String actual, String folder) {
  final fl = actual.toLowerCase();
  final xl = folder.toLowerCase();
  if (fl == xl) return true;
  if (xl.isEmpty || !fl.startsWith(xl)) return false;
  final next = fl.codeUnitAt(xl.length);
  return next == 0x5F || next == 0x2D || next == 0x20 || next == 0x2F || next == 0x5C;
}

bool _folderOk(GameDef d, ServerRecord f) {
  final folders = d.folders;
  if (folders == null) return true;
  for (final x in folders) {
    if (folderMatches(f.folder, x)) return true;
  }
  return false;
}

bool listKeeps(Catalog c, GameDef d, ServerRecord f) {
  if (identical(f, _lastKeepRow) && identical(d, _lastKeepDef) && identical(c, _lastKeepCat) && c.generation == _lastKeepGen) {
    return _lastKeepVal;
  }
  final ok = sourceProtocolOk(d, f) &&
      appIdOk(d, f, catalog: c) &&
      strictOk(c, d, f) &&
      gameSpyNameOk(c, d, f) &&
      familyRuleOk(c, d, f) &&
      _folderOk(d, f) &&
      (f.proto == 0 || (f.proto >= d.minProto && f.proto <= d.maxProto));
  _lastKeepCat = c;
  _lastKeepGen = c.generation;
  _lastKeepDef = d;
  _lastKeepRow = f;
  _lastKeepVal = ok;
  return ok;
}
