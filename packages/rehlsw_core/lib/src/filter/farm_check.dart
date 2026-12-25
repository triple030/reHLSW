/// F1 and F2 by evidence (04-fake-filter F1a): a farm-size address is a farm only when a sample of its servers looks like one.
library;

import '../masters/lists.dart' show randomToken;
import '../query/transport.dart' show Clock;

/// One sampled port of a farm-size address: the name the list gave and the server's answer.
class FarmLook {
  const FarmLook({this.listName = '', this.answered = false, this.name = '', this.players = 0, this.max = 0, this.bots = 0, this.again = ''});
  final String listName, name;

  /// The name of a second answer (asked again when the first came under another name); '' = not asked again.
  final String again;
  final bool answered;
  final int players, max, bots;
}

/// Ports asked per address (the renamed ones once more), answers needed to judge (fewer: kept), addresses sampled per list (more
/// stay unjudged: never hidden).
const int farmSamplePorts = 8, farmSampleAnswers = 3, farmSampleHosts = 600;

/// Cache TTL for per-game sampled farm verdicts (30 minutes).
const int farmNotesTtlMs = 30 * 60 * 1000;

/// The verdict per `(gameKey, host)` of this session: a farm reason, '' = real servers; null = not sampled or expired (never hidden).
class FarmNotes {
  FarmNotes({Clock? clock}) : _clock = clock;
  final Clock? _clock;
  final Map<String, ({String verdict, int atMs})> _v = {};

  int _nowMs() => _clock?.nowMs() ?? DateTime.now().millisecondsSinceEpoch;

  static String _key(String host, String gameKey) {
    final h = host.toLowerCase();
    final g = gameKey.trim().toLowerCase();
    return g.isEmpty ? h : '$g\u0000$h';
  }

  String? _readKey(String k) {
    final entry = _v[k];
    if (entry == null) return null;
    final age = _nowMs() - entry.atMs;
    if (age < 0 || age >= farmNotesTtlMs) {
      _v.remove(k);
      return null;
    }
    return entry.verdict;
  }

  /// Cached verdict for `(gameKey, host)`: non-empty = farm reason, `''` = verified clean, `null` = unsampled or expired.
  String? of(String host, {String gameKey = ''}) {
    final scoped = _readKey(_key(host, gameKey));
    if (scoped != null) return scoped;
    if (gameKey.isNotEmpty) {
      return _readKey(_key(host, ''));
    }
    return null;
  }

  /// Records a verdict for `(gameKey, host)`. Passing `null` (insufficient sample) is ignored so failed probes are never cached as clean.
  void set(String host, String? verdict, {String gameKey = ''}) {
    if (verdict == null) return;
    if (_v.length > 20000) _v.clear();
    _v[_key(host, gameKey)] = (verdict: verdict, atMs: _nowMs());
  }

  int get length => _v.length;
}

/// The verdict of a sample: a farm reason, '' = real servers, null = too few answers to judge (kept: silence is no sign, I2).
/// [elsewhere]: per name of the list's servers on addresses under the farm size, how many such addresses hold it.
String? farmVerdict(List<FarmLook> looks, Map<String, int> elsewhere) {
  final ans = [for (final l in looks) if (l.answered) l];
  if (ans.length < farmSampleAnswers) return null;
  final half = (ans.length + 1) ~/ 2;
  // a server that renames itself keeps its new name (Chinese ARK hosts put the date in it); a farm's name changes at every
  // query (CS 1.6 mirrors) or its renamed servers are empty (CS2)
  final renamed = [for (final l in ans) if (l.listName.isNotEmpty && !alikeNames(l.listName, l.name)) l];
  if (renamed.length >= half) {
    final asked = [for (final l in renamed) if (l.again.isNotEmpty) l];
    if (asked.isNotEmpty && asked.where((l) => !alikeNames(l.name, l.again)).length * 2 >= asked.length) {
      return 'sample: names change at every query';
    }
    if (renamed.where((l) => l.players == 0).length * 4 >= renamed.length * 3) return 'sample: empty servers answering under other names';
  }
  if (ans.where((l) => _copy(l, elsewhere)).length >= half) return 'sample: copies of servers on other addresses';
  if (ans.where((l) => randomToken(l.name) || randomToken(l.listName)).length >= half) return 'sample: generated names';
  return '';
}

/// A copy of one server listed elsewhere: its name on 1 to 3 small addresses, or on more while every claimed player is a bot
/// (relays); a name many addresses share with real or no players is a default name (ATLAS grids, "Left 4 Dead 2").
bool _copy(FarmLook l, Map<String, int> elsewhere) {
  final n = elsewhere[l.name.trim()] ?? 0;
  return n > 0 && (n <= farmCopyHolders || (l.players >= 2 && l.bots >= l.players));
}

/// A name held by more small addresses is shared, not one server's.
const int farmCopyHolders = 3;

/// Two names of one server: equal, one the start of the other, or half their letter pairs shared (a date or version changed).
bool alikeNames(String a, String b) {
  final x = a.trim().toLowerCase(), y = b.trim().toLowerCase();
  if (x == y) return true;
  if (x.isEmpty || y.isEmpty) return false;
  if (x.startsWith(y) || y.startsWith(x)) return true;
  final p = _pairs(x), q = _pairs(y);
  if (p.isEmpty || q.isEmpty) return false;
  var both = 0;
  var pTotal = 0;
  p.forEach((k, n) {
    pTotal += n;
    final m = q[k];
    if (m != null) both += n < m ? n : m;
  });
  var qTotal = 0;
  for (final n in q.values) {
    qTotal += n;
  }
  return both * 2 * 2 >= pTotal + qTotal;
}

Map<int, int> _pairs(String s) {
  final r = s.runes.toList();
  final out = <int, int>{};
  for (var i = 0; i + 1 < r.length && i < 200; i++) {
    final k = r[i] * 0x200000 + r[i + 1]; // 42 bits: a shift would cut them on the web
    out[k] = (out[k] ?? 0) + 1;
  }
  return out;
}
