/// The backend ban list (04-fake-filter F17, F18): proven fakes of the observer, hand entries, the allow list.
library;

import '../common/text.dart';
import '../masters/lists.dart' show targetOk;
import 'fake_rules.dart' show plainV4;
import 'observer.dart';

/// Where the lists live: banlist.tsv, banlist-manual.txt, banlist-allow.txt (null = memory only).
abstract class TextStore {
  /// The text of a file, null when missing or over [max] characters.
  String? read(String name, int max);

  /// Writes a file whole (temporary file, then move); false when it failed.
  bool write(String name, String text);
}

class MemoryTextStore implements TextStore {
  final Map<String, String> files = {};
  @override
  String? read(String name, int max) {
    final t = files[name];
    return t == null || t.length > max ? null : t;
  }

  @override
  bool write(String name, String text) {
    files[name] = text;
    return true;
  }
}

class Ban {
  const Ban(this.ip, this.port, this.reason, this.evidence, this.first, this.last, {this.game = '*'});
  final String ip;
  final int port;
  final String reason, evidence;
  final DateTime first, last;
  final String game;
  Ban renewed(String reason, String evidence, DateTime last) => Ban(ip, port, reason, evidence, first, last, game: game);
}

const String banListVersion = '# reHLSW ban list v2';
const String banListV3Version = '# reHLSW ban list v3';
const String observerStateVersion = '# reHLSW observer state v1';
const String observerStateFile = 'observer-state.tsv';
const int banIpAfter = 3, banMaxEntries = 200000, banMaxText = 1000000, banFileMax = 64000000;
const int remoteBanMaxEntries = 50000, remoteGlobalMaxEntries = 2000;
const Duration banKeep = Duration(days: 30), banAgain = Duration(hours: 6), banRenew = Duration(days: 7);
final RegExp _banGameRx = RegExp(r'^(\*|[a-z0-9][a-z0-9_.-]{0,62})$');

/// Maps a GoldSrc gamedir/folder to the catalog game key whose ban scope applies
/// when scanning omnibus GoldSrc lists such as `halflife_steam`.
const Map<String, String> goldSrcBanScopeByFolder = {
  'cstrike': 'counterstrike16',
  'czero': 'cs_cz',
  'dod': 'dod_13',
  'tfc': 'tfc',
  'svencoop': 'svencoop',
};

/// Maps a GoldSrc Steam AppID to its catalog game key for cross-game ban scoping.
const Map<int, String> goldSrcBanScopeByAppId = {
  10: 'counterstrike16',
  20: 'tfc',
  30: 'dod_13',
  80: 'cs_cz',
  225840: 'svencoop',
};

/// Returns the sub-game ban scope key for [game] given [gamedir] (and optional [appId]),
/// or null when no distinct sub-game scope applies.
String? banSubGameScope(String game, {String gamedir = '', int appId = 0}) {
  final g = game.trim().toLowerCase();
  if (g != 'halflife_steam' && g != 'halflife_won' && g != 'halflife_xash3d') return null;
  final f = gamedir.trim().toLowerCase();
  if (f.isNotEmpty) {
    final byDir = goldSrcBanScopeByFolder[f];
    if (byDir != null && byDir != g) return byDir;
  }
  if (appId > 0) {
    final byApp = goldSrcBanScopeByAppId[appId];
    if (byApp != null && byApp != g) return byApp;
  }
  return null;
}

String _k(String ip, int port) => port > 0 ? '$ip:$port' : ip;
String _flat(String s) => TextSafe.clean(s, 400).replaceAll('\t', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');

/// A hand or allow line: true = an entry (key "ip" or "ip:port", reason), null = blank or comment, false = not usable.
(bool?, String, String) parseBanLine(String raw) {
  final line = raw.trim();
  if (line.isEmpty || line.startsWith('#')) return (null, '', '');
  final m = RegExp(r'[ \t]').firstMatch(line);
  final sp = m?.start ?? -1;
  final k = sp > 0 ? line.substring(0, sp) : line;
  final colon = k.indexOf(':');
  final ip = plainV4(colon > 0 ? k.substring(0, colon) : k);
  var port = 0;
  if (ip == null) return (false, '', '');
  if (colon > 0) {
    final p = tryInt(k.substring(colon + 1));
    if (p == null || p < 1 || p > 65535) return (false, '', '');
    port = p;
  }
  return (true, _k(ip, port), sp > 0 ? _flat(line.substring(sp + 1).trim()) : '');
}

class BanList {
  BanList(this.store, {DateTime Function()? now}) : now = now ?? (() => DateTime.now().toUtc()) {
    _load();
    _loadObserverState();
    _loadManual();
  }
  final TextStore? store;
  final DateTime Function() now;
  final Map<String, Ban> _auto = {};
  final Map<String, Map<String, Ban>> _remoteByGame = {};
  int _remoteCount = 0;
  Map<String, String> _manual = {}, _allow = {};
  final Map<String, DateTime> _looked = {}, _clean = {};
  int _renewed = 0, _lifted = 0;

  /// A change of the lists (banned or not, ip, port 0 = whole IP, reason): webhooks.
  void Function(bool banned, String ip, int port, String reason)? changed;

  int get count => _auto.length + _manual.length;
  int get remoteCount => _remoteCount;
  Iterable<Ban> get auto => _auto.values;
  Iterable<Ban> get remote => _remoteByGame.values.expand((m) => m.values);

  /// Loads a shared remote BanList v2 or v3 TSV into a separate in-memory layer (never mixed into local banlist.tsv).
  /// Returns the count of loaded remote entries. Keeps the previous remote layer intact when the header is invalid.
  int loadRemoteText(String tsvText) {
    if (tsvText.isEmpty || tsvText.length > banFileMax) return 0;
    final clean = tsvText.startsWith('\uFEFF') ? tsvText.substring(1) : tsvText;
    final lines = clean.split('\n');
    final header = lines.first.trimRight();
    final bool isV3;
    if (header == banListV3Version) {
      isV3 = true;
    } else if (header == banListVersion) {
      isV3 = false;
    } else {
      return 0;
    }
    final at = now().toUtc();
    final next = <String, Map<String, Ban>>{};
    var total = 0;
    var globalTotal = 0;
    for (final raw in lines.skip(1)) {
      if (total >= remoteBanMaxEntries) break;
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.isEmpty || line.startsWith('#')) continue;
      final c = line.split('\t');
      final String game;
      final String ip;
      final int? port;
      final String reason;
      final DateTime? first;
      final DateTime? last;
      final String evidence;
      if (isV3) {
        if (c.length < 6) continue;
        game = c[0];
        if (!_banGameRx.hasMatch(game)) continue;
        ip = c[1];
        port = tryInt(c[2]);
        reason = _flat(c[3]).trim();
        first = DateTime.tryParse(c[4]);
        last = DateTime.tryParse(c[5]);
        evidence = c.length >= 7 ? _flat(c[6]) : '';
        if (game == '*' && port == 0) continue;
      } else {
        if (c.length < 6) continue;
        game = '*';
        ip = c[0];
        port = tryInt(c[1]);
        reason = _flat(c[2]).trim();
        first = DateTime.tryParse(c[3]);
        last = DateTime.tryParse(c[4]);
        evidence = _flat(c[5]);
      }
      if (plainV4(ip) != ip || port == null || port < 0 || port > 65535 || reason.isEmpty || first == null || last == null) continue;
      if (!targetOk(ip, port > 0 ? port : 27015)) continue;
      var lastUtc = last.toUtc();
      if (lastUtc.isAfter(at)) lastUtc = at;
      if (at.difference(lastUtc) > banKeep) continue;
      var firstUtc = first.toUtc();
      if (firstUtc.isAfter(lastUtc)) firstUtc = lastUtc;
      final bucket = next[game] ??= <String, Ban>{};
      final key = _k(ip, port);
      if (!bucket.containsKey(key)) {
        if (game == '*' && globalTotal >= remoteGlobalMaxEntries) continue;
        total++;
        if (game == '*') globalTotal++;
      }
      bucket[key] = Ban(ip, port, reason, evidence, firstUtc, lastUtc, game: game);
    }
    _remoteByGame
      ..clear()
      ..addAll(next);
    _remoteCount = total;
    return _remoteCount;
  }

  /// Clears all loaded shared remote ban entries from memory.
  void clearRemote() {
    _remoteByGame.clear();
    _remoteCount = 0;
  }

  Ban? _remoteOf(String ip, int port, String game, {String gamedir = '', int appId = 0}) {
    if (_remoteByGame.isEmpty) return null;
    final pk = port > 0 ? _k(ip, port) : '';
    final g = game.trim().toLowerCase();
    if (g.isNotEmpty && g != '*') {
      final scoped = _remoteByGame[g];
      if (scoped != null) {
        final hit = (pk.isNotEmpty ? scoped[pk] : null) ?? scoped[ip];
        if (hit != null) return hit;
      }
      final sub = banSubGameScope(g, gamedir: gamedir, appId: appId);
      if (sub != null) {
        final subScoped = _remoteByGame[sub];
        if (subScoped != null) {
          final hit = (pk.isNotEmpty ? subScoped[pk] : null) ?? subScoped[ip];
          if (hit != null) return hit;
        }
      }
    }
    final global = _remoteByGame['*'];
    if (global != null) {
      return (pk.isNotEmpty ? global[pk] : null) ?? global[ip];
    }
    return null;
  }

  bool isAllowed(String ip, int port) => _allow.containsKey(ip) || (port > 0 && _allow.containsKey(_k(ip, port)));
  bool isBanned(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) =>
      !isAllowed(ip, port) &&
      (_auto.containsKey(ip) ||
          _manual.containsKey(ip) ||
          (port > 0 && (_auto.containsKey(_k(ip, port)) || _manual.containsKey(_k(ip, port)))) ||
          _remoteOf(ip, port, game, gamedir: gamedir, appId: appId) != null);
  bool _byHand(String ip, int port) => _manual.containsKey(ip) || (port > 0 && _manual.containsKey(_k(ip, port)));
  Ban? _autoOf(String ip, int port) => (port > 0 ? _auto[_k(ip, port)] : null) ?? _auto[ip];

  void _putBounded(Map<String, DateTime> m, String key, DateTime at) {
    if (!m.containsKey(key) && m.length >= banMaxEntries) {
      m.remove(m.keys.first);
    }
    m[key] = at.toUtc();
  }

  void seen(String ip, int port, DateTime at) {
    if (plainV4(ip) != ip || port < 0 || port > 65535) return;
    _putBounded(_looked, _k(ip, port), at);
  }

  /// Not looked at in 6 hours, and not banned, or banned by the observer with the last proof 7 days old.
  bool due(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    final n = now();
    final t = _looked[_k(ip, port)];
    // F18a: a time after now (the clock jumped) counts as due
    if (t != null && !t.isAfter(n) && n.difference(t) < banAgain) return false;
    if (!isBanned(ip, port, game: game, gamedir: gamedir, appId: appId)) return true;
    final b = _autoOf(ip, port);
    return !_byHand(ip, port) && b != null && (b.last.isAfter(n) || n.difference(b.last) >= banRenew);
  }

  bool isAuto(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) =>
      isBanned(ip, port, game: game, gamedir: gamedir, appId: appId) && !_byHand(ip, port) && _autoOf(ip, port) != null;

  /// Since the last call: bans proven again, bans lifted by a clean look.
  (int, int) takeCounts() {
    final r = (_renewed, _lifted);
    _renewed = 0;
    _lifted = 0;
    return r;
  }

  /// Takes one look, returning true when it added a ban.
  bool record(Look? l, DateTime at) {
    if (l == null || plainV4(l.host) != l.host) return false;
    final key = _k(l.host, l.port);
    _putBounded(_looked, key, at);
    if (l.clean) {
      _putBounded(_clean, key, at);
      final had = _auto[key];
      final port = had != null && had.reason != cloneBan && had.reason != clockBan && _auto.remove(key) != null;
      final whole = _auto.remove(l.host) != null;
      if (port || whole) {
        _lifted++;
        if (port) changed?.call(false, l.host, l.port, 'clean look');
        if (whole) changed?.call(false, l.host, 0, 'clean look');
      }
    }
    final reason = l.ban;
    if (reason == null || _auto.length >= banMaxEntries || isAllowed(l.host, l.port)) return false;
    final old = _auto[key];
    var isNew = old == null;
    if (!isNew) _renewed++;
    _auto[key] = old == null ? Ban(l.host, l.port, reason, l.evidence, at, at) : old.renewed(reason, l.evidence, at);
    if (isNew) changed?.call(true, l.host, l.port, reason);
    if (reason == cloneBan) return isNew;
    final proven = _auto.values.where((b) => b.ip == l.host && b.port > 0 && b.reason != cloneBan).length;
    final pre = '${l.host}:';
    if (proven >= banIpAfter && !_clean.keys.any((k) => k.startsWith(pre))) {
      final w = _auto[l.host];
      isNew |= w == null;
      final r = '$proven ports proven fake';
      _auto[l.host] = w == null ? Ban(l.host, 0, r, l.evidence, at, at) : w.renewed(r, w.evidence, at);
      if (w == null) changed?.call(true, l.host, 0, r);
    }
    return isNew;
  }

  /// Drops entries 30 days after their last proof, and older observations.
  void prune(DateTime at) {
    for (final k in _auto.keys.toList()) {
      var b = _auto[k]!;
      // F18b: a proof after now (the clock was set back, or ran ahead once) counts from now: the 30 days end from here
      if (b.last.isAfter(at)) {
        b = _auto[k] = Ban(b.ip, b.port, b.reason, b.evidence, b.first.isAfter(at) ? at : b.first, at);
      }
      if (at.difference(b.last) > banKeep) {
        _auto.remove(k);
        changed?.call(false, b.ip, b.port, 'expired, no proof for 30 days');
      }
    }
    _looked.removeWhere((_, t) => at.difference(t) > banKeep);
    _clean.removeWhere((_, t) => at.difference(t) > banKeep);
    while (_looked.length > banMaxEntries) {
      _looked.remove(_looked.keys.first);
    }
    while (_clean.length > banMaxEntries) {
      _clean.remove(_clean.keys.first);
    }
    final atUtc = at.toUtc();
    for (final g in _remoteByGame.keys.toList()) {
      final bucket = _remoteByGame[g]!;
      for (final k in bucket.keys.toList()) {
        var b = bucket[k]!;
        if (b.last.isAfter(atUtc)) {
          b = bucket[k] = Ban(b.ip, b.port, b.reason, b.evidence, b.first.isAfter(atUtc) ? atUtc : b.first, atUtc, game: b.game);
        }
        if (atUtc.difference(b.last) > banKeep) {
          bucket.remove(k);
          _remoteCount--;
        }
      }
      if (bucket.isEmpty) _remoteByGame.remove(g);
    }
    if (_remoteCount < 0) _remoteCount = 0;
  }

  static String _iso(DateTime t) => t.toUtc().toIso8601String();

  String _formatBans({bool excludeAllowed = false}) {
    final bans = _auto.values.where((b) => !excludeAllowed || !isAllowed(b.ip, b.port)).toList()
      ..sort((a, b) {
        final c = a.ip.compareTo(b.ip);
        return c != 0 ? c : a.port.compareTo(b.port);
      });
    final sb = StringBuffer('$banListVersion\n# ip\tport (0 = whole IP)\treason\tfirst\tlast\tevidence\n');
    for (final b in bans) {
      sb.write('${b.ip}\t${b.port}\t${_flat(b.reason)}\t${_iso(b.first)}\t${_iso(b.last)}\t${_flat(b.evidence)}\n');
    }
    return sb.toString();
  }

  /// Formats the observer ban list as v2 TSV for public publishing, excluding any allow-listed entry.
  String toPublishTsv() => _formatBans(excludeAllowed: true);

  String _formatObserverState() {
    final sb = StringBuffer('$observerStateVersion\n# kind\tip\tport\tat\n');
    void writeMap(String kind, Map<String, DateTime> m) {
      final keys = m.keys.toList()..sort();
      for (final k in keys.take(banMaxEntries)) {
        final colon = k.indexOf(':');
        final ip = colon > 0 ? k.substring(0, colon) : k;
        final port = colon > 0 ? (tryInt(k.substring(colon + 1)) ?? 0) : 0;
        if (plainV4(ip) != ip || port < 0 || port > 65535) continue;
        sb.write('$kind\t$ip\t$port\t${_iso(m[k]!)}\n');
      }
    }

    writeMap('looked', _looked);
    writeMap('clean', _clean);
    return sb.toString();
  }

  void _loadObserverState() {
    final t = store?.read(observerStateFile, banFileMax);
    if (t == null) return;
    final lines = t.split('\n');
    if (lines.first.trimRight() != observerStateVersion) return;
    for (final raw in lines.take(banMaxEntries * 2 + 4)) {
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.isEmpty || line.startsWith('#')) continue;
      final c = line.split('\t');
      if (c.length < 4 || plainV4(c[1]) != c[1]) continue;
      final port = tryInt(c[2]);
      final at = DateTime.tryParse(c[3])?.toUtc();
      if (port == null || port < 0 || port > 65535 || at == null) continue;
      final key = _k(c[1], port);
      if (c[0] == 'looked' && _looked.length < banMaxEntries) {
        _looked[key] = at;
      } else if (c[0] == 'clean' && _clean.length < banMaxEntries) {
        _clean[key] = at;
      }
    }
  }

  void save() {
    final s = store;
    if (s == null) return;
    s.write('banlist.tsv', _formatBans());
    s.write(observerStateFile, _formatObserverState());
    _loadManual();
  }

  void _load() {
    final t = store?.read('banlist.tsv', banFileMax);
    if (t == null) return;
    final lines = t.split('\n');
    if (lines.first.trimRight() != banListVersion) return;
    for (final raw in lines.take(banMaxEntries + 2)) {
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      final c = line.split('\t');
      if (c.length < 6 || line.startsWith('#') || plainV4(c[0]) != c[0]) continue;
      final port = tryInt(c[1]);
      final first = DateTime.tryParse(c[3]), last = DateTime.tryParse(c[4]);
      if (port == null || port < 0 || port > 65535 || first == null || last == null) continue;
      _auto[_k(c[0], port)] = Ban(c[0], port, c[2], c[5], first.toUtc(), last.toUtc());
    }
  }

  Map<String, String> _readAddrs(String file, String fallback) {
    final m = <String, String>{};
    final t = store?.read(file, banMaxText);
    if (t == null) return m;
    for (final raw in t.split('\n').take(banMaxEntries)) {
      final (ok, key, reason) = parseBanLine(raw);
      if (ok == true) m[key] = reason.isNotEmpty ? reason : fallback;
    }
    return m;
  }

  void _loadManual() {
    _manual = _readAddrs('banlist-manual.txt', 'listed by hand');
    _allow = _readAddrs('banlist-allow.txt', 'allowed by hand');
  }

  String get manualText => store?.read('banlist-manual.txt', banMaxText) ?? '';
  String get allowText => store?.read('banlist-allow.txt', banMaxText) ?? '';

  /// Writes the hand list (manual) or the allow list as typed; the count of lines that are no entry, -1 = refused.
  int saveText(bool manual, String text) {
    final s = store;
    text = text.replaceAll('\r\n', '\n');
    if (s == null || text.length > banMaxText) return -1;
    final bad = text.split('\n').where((l) => parseBanLine(l).$1 == false).length;
    if (!s.write(manual ? 'banlist-manual.txt' : 'banlist-allow.txt', text)) return -1;
    _loadManual();
    return bad;
  }

  /// Why an address is banned now, or null when it is not (or allowed).
  String? why(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    if (isAllowed(ip, port)) return null;
    final a = port > 0 ? _auto[_k(ip, port)] : null;
    if (a != null) return a.reason;
    final w = _auto[ip];
    if (w != null) return w.reason;
    final r = port > 0 ? _manual[_k(ip, port)] : null;
    if (r != null) return 'by hand: $r';
    final r2 = _manual[ip];
    if (r2 != null) return 'by hand: $r2';
    final rem = _remoteOf(ip, port, game, gamedir: gamedir, appId: appId);
    return rem == null ? null : 'shared: ${rem.reason}';
  }

  /// Takes an observer or shared entry out and puts the address on the allow list. Returns true when there was one.
  bool unban(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    final key = _k(ip, port);
    final b = _auto.remove(key);
    Ban? rem;
    if (b == null) {
      rem = _remoteOf(ip, port, game, gamedir: gamedir, appId: appId);
      if (rem == null && game.isEmpty) {
        final pk = port > 0 ? key : '';
        for (final bucket in _remoteByGame.values) {
          rem = (pk.isNotEmpty ? bucket[pk] : null) ?? bucket[ip];
          if (rem != null) break;
        }
      }
    }
    if (b == null && rem == null) return false;
    if (rem != null && rem.port == port) {
      final bucket = _remoteByGame[rem.game];
      if (bucket != null && bucket.remove(key) != null) {
        _remoteCount--;
        if (bucket.isEmpty) _remoteByGame.remove(rem.game);
      }
    }
    final reason = b?.reason ?? rem!.reason;
    final allow = allowText;
    final d = now();
    final day = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    saveText(false, '$allow${allow.isNotEmpty && !allow.endsWith('\n') ? '\n' : ''}$key unbanned $day (${_flat(reason)})\n');
    if (b != null) save();
    changed?.call(false, ip, port, 'unbanned on the admin page');
    return true;
  }
}
