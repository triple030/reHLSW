/// Match stats from the live log (12-rcon R28 to R36): map, rounds, team scores and per player counters, bounded at every step;
/// texts for the tables and the CSV; saved matches as small JSON files.
library;

import 'dart:convert';

import '../common/json_bounded.dart';
import '../common/text.dart';
import '../library/library_fs.dart';

const int matchMaxLine = 2048, matchMaxPlayers = 256, matchMaxTeams = 16, matchMaxKept = 50, matchMaxName = 64, matchMaxCount = 1000000;
const int _maxNameRaw = 128, _maxTeamLen = 32, _maxIdLen = 48, _maxCandidates = 16;

class MatchPlayer {
  String name = '', id = '', team = '';
  bool bot = false;
  int kills = 0, deaths = 0, teamKills = 0, suicides = 0, headshots = 0, assists = 0, seconds = 0;
  int damage = 0, armorDamage = 0, hits = 0;
  DateTime? onSince;
  int uid = -1;
  Map<String, Object?> toJson() => {
        'Name': name,
        'Id': id,
        'Team': team,
        'Bot': bot,
        'Kills': kills,
        'Deaths': deaths,
        'TeamKills': teamKills,
        'Suicides': suicides,
        'Headshots': headshots,
        'Assists': assists,
        'Seconds': seconds,
        if (damage > 0) 'Damage': damage,
        if (armorDamage > 0) 'ArmorDamage': armorDamage,
        if (hits > 0) 'Hits': hits,
      };
}

class MatchTeam {
  MatchTeam(this.name, [this.score = 0]);
  String name;
  int score;
  Map<String, Object?> toJson() => {'Name': name, 'Score': score};
}

class GameMatch {
  int format = 1;
  String server = '', game = '', map = '', start = '', end = '';
  bool fromStart = false, toEnd = false;
  int rounds = 0, seconds = 0;
  final List<MatchTeam> teams = [];
  final List<MatchPlayer> players = [];
  String file = '';
  Map<String, Object?> toJson() => {
        'Format': format,
        'Server': server,
        'Game': game,
        'Map': map,
        'Start': start,
        'End': end,
        'FromStart': fromStart,
        'ToEnd': toEnd,
        'Rounds': rounds,
        'Seconds': seconds,
        'Teams': [for (final t in teams) t.toJson()],
        'Players': [for (final p in players) p.toJson()],
      };

  /// A match read back, clamped to the reader's limits (R34).
  static GameMatch? fromJson(Object? o) {
    if (o is! Map) return null;
    String t(Object? v, int n) => TextSafe.clean(v is String ? v : '', n);
    int c(Object? v) => v is int ? v.clamp(0, matchMaxCount) : 0;
    final m = GameMatch()
      ..server = t(o['Server'], 128)
      ..game = t(o['Game'], 32)
      ..map = t(o['Map'], matchMaxName)
      ..start = t(o['Start'], 19)
      ..end = t(o['End'], 19)
      ..fromStart = o['FromStart'] == true
      ..toEnd = o['ToEnd'] == true
      ..rounds = c(o['Rounds'])
      ..seconds = c(o['Seconds']);
    for (final x in (o['Teams'] is List ? o['Teams'] as List : const <Object?>[]).whereType<Map<dynamic, dynamic>>().take(matchMaxTeams)) {
      m.teams.add(MatchTeam(t(x['Name'], 32), c(x['Score'])));
    }
    for (final x in (o['Players'] is List ? o['Players'] as List : const <Object?>[]).whereType<Map<dynamic, dynamic>>().take(matchMaxPlayers)) {
      m.players.add(MatchPlayer()
        ..name = t(x['Name'], matchMaxName)
        ..id = t(x['Id'], 48)
        ..team = t(x['Team'], 32)
        ..bot = x['Bot'] == true
        ..kills = c(x['Kills'])
        ..deaths = c(x['Deaths'])
        ..teamKills = c(x['TeamKills'])
        ..suicides = c(x['Suicides'])
        ..headshots = c(x['Headshots'])
        ..assists = c(x['Assists'])
        ..seconds = c(x['Seconds'])
        ..damage = c(x['Damage'])
        ..armorDamage = c(x['ArmorDamage'])
        ..hits = c(x['Hits']));
    }
    return m;
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String matchTime(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// Texts of a match (R32, R33).
abstract final class MatchesFormat {
  static String team(String t) => t == 'TERRORIST' ? 'T' : t;

  static String duration(int s) {
    if (s < 0) s = 0;
    final h = s ~/ 3600, m = s ~/ 60 % 60, sec = s % 60;
    return h > 0 ? '$h:${_two(m)}:${_two(sec)}' : '$m:${_two(sec)}';
  }

  static String score(GameMatch m) {
    final t = m.teams.where((x) => x.name.isNotEmpty).toList();
    if (t.length == 2) return '${team(t[0].name)} ${t[0].score} : ${t[1].score} ${team(t[1].name)}';
    return [for (final x in t) '${team(x.name)} ${x.score}'].join(', ');
  }

  static String summary(GameMatch m, int seconds, bool live) {
    final start = m.start.length >= 16 ? m.start.substring(11, 16) : m.start;
    final s = score(m);
    return '${m.map.isNotEmpty ? m.map : '?'}   $start   ${duration(seconds)}   Rounds ${m.rounds}${s.isNotEmpty ? '   $s' : ''}'
        '${!m.fromStart || !live && !m.toEnd ? '   (partial log)' : ''}';
  }

  static String ended(GameMatch m) => m.end.length >= 16 ? m.end.substring(5, 16) : m.end;

  static String state(String protocol, bool connected, bool logging) => protocol == 'Q3'
      ? 'Quake 3 servers send no log over the network: no live stats.'
      : protocol != 'HL' && protocol != 'HL2'
          ? 'This game sends no log over the network: no live stats.'
          : !connected
              ? 'Connect and press Start log to count kills, deaths and rounds.'
              : !logging
                  ? 'Press Start log to count kills, deaths and rounds.'
                  : 'Waiting for the server log ...';

  static String ratio(MatchPlayer p) => (p.deaths == 0 ? p.kills.toDouble() : p.kills / p.deaths).toStringAsFixed(2);

  static String cell(String s) {
    if (s.isNotEmpty && '=+-@\t\r'.contains(s[0])) s = "'$s";
    if (s.contains(RegExp(r'[,";\r\n]'))) s = '"${s.replaceAll('"', '""')}"';
    return s;
  }

  static String csv(GameMatch m) {
    final sb = StringBuffer('Server,Map,Start,End,Name,SteamID,Team,Kills,Deaths,TeamKills,Suicides,Headshots,Assists,Seconds\r\n');
    for (final p in m.players) {
      sb.write([cell(m.server), cell(m.map), cell(m.start), cell(m.end), cell(p.name), cell(p.id), cell(p.team)].join(','));
      sb.write(',${p.kills},${p.deaths},${p.teamKills},${p.suicides},${p.headshots},${p.assists},${p.seconds}\r\n');
    }
    return sb.toString();
  }
}

class _Ref {
  _Ref(this.name, this.uid, this.sid, this.team, this.end);
  final String name, sid, team;
  final int uid, end;
}

const Set<String> _wins = {
  'target_bombed', 'bomb_defused', 'target_saved', 'hostages_rescued', 'all_hostages_rescued', 'hostages_not_rescued', 'vip_escaped', //
  'vip_assassinated', 'vip_not_escaped', 'terrorists_escaped', 'terrorists_not_escaped', 'cts_preventescape',
  'escaping_terrorists_neutralized', 'round_win',
};

/// Reads the HL log format line by line (R28 to R31, R36). Not for several threads.
class MatchLog {
  GameMatch? current;
  final List<GameMatch> finished = [];
  void Function(GameMatch m)? onFinished;
  String server = '', defaultMap = '';
  int lines = 0, skipped = 0;
  DateTime now = DateTime(2000);
  String _game = '', _loading = '';
  DateTime _start = DateTime(2000);
  final Map<String, MatchPlayer> _byKey = {};
  final Map<int, MatchPlayer> _byUid = {};
  List<MatchPlayer> _carry = [];

  static int _cap(int v) => v < 0 ? 0 : (v > matchMaxCount ? matchMaxCount : v);
  static int _span(DateTime a, DateTime b) {
    final s = b.difference(a).inSeconds;
    return s <= 0 ? 0 : (s > 86400 ? 86400 : s);
  }

  int secondsOf(MatchPlayer p) => _cap(p.seconds + (p.onSince != null ? _span(p.onSince!, now) : 0));
  int get matchSeconds => current == null ? 0 : _span(_start, now);

  void _skip() {
    if (skipped < matchMaxCount) skipped++;
  }

  /// One log line; true when it changed the stats.
  bool feed(String? line) {
    if (lines < matchMaxCount) lines++;
    if (line == null || line.length > matchMaxLine || line.length < 22) {
      _skip();
      return false;
    }
    final i = line.startsWith('L ') ? 2 : 0;
    final t = _stamp(line, i);
    if (t == null) {
      _skip();
      return false;
    }
    now = t;
    var b = i + 22;
    while (b < line.length && line.codeUnitAt(b) == 32) {
      b++;
    }
    return _body(line.substring(b), t);
  }

  /// The log stopped: the running match ends here (R31).
  void stop() {
    if (current != null) _finish(false, now);
    _carry = [];
    _loading = '';
  }

  static int? _num(String s, int i, int n) {
    var v = 0;
    for (var k = 0; k < n; k++) {
      final c = s.codeUnitAt(i + k);
      if (c < 48 || c > 57) return null;
      v = v * 10 + c - 48;
    }
    return v;
  }

  static DateTime? _stamp(String s, int i) {
    if (s.length < i + 22 || s[i + 2] != '/' || s[i + 5] != '/' || s[i + 10] != ' ' || s[i + 11] != '-' || s[i + 12] != ' ' || s[i + 15] != ':' || s[i + 18] != ':' || s[i + 21] != ':') {
      return null;
    }
    final mo = _num(s, i, 2), d = _num(s, i + 3, 2), y = _num(s, i + 6, 4), h = _num(s, i + 13, 2), mi = _num(s, i + 16, 2), se = _num(s, i + 19, 2);
    if (mo == null || d == null || y == null || h == null || mi == null || se == null) return null;
    if (y < 1990 || y > 2200 || mo < 1 || mo > 12 || d < 1 || h > 23 || mi > 59 || se > 59) return null;
    if (d > DateTime(y, mo + 1, 0).day) return null;
    return DateTime(y, mo, d, h, mi, se);
  }

  static bool _at(String s, int i, String w) => i >= 0 && i + w.length <= s.length && s.startsWith(w, i);

  /// A quoted text at [i] without quotes inside, at most [max]; (value, end after the closing quote).
  static (String, int)? _quoted(String s, int i, int max) {
    if (i >= s.length || s[i] != '"') return null;
    final q = s.indexOf('"', i + 1);
    if (q < 0 || q - i - 1 > max) return null;
    return (s.substring(i + 1, q), q + 1);
  }

  static String _clean(String s) => TextSafe.clean(s, matchMaxName).trim();

  bool _body(String s, DateTime t) {
    if (_at(s, 0, 'Loading map "')) {
      if (current != null) _finish(true, t);
      final m = _quoted(s, 12, matchMaxName);
      if (m != null) _loading = _clean(m.$1);
      return true;
    }
    if (_at(s, 0, 'Started map "')) {
      if (current != null) _finish(true, t);
      final m = _clean(_quoted(s, 12, matchMaxName)?.$1 ?? '');
      _new(m.isNotEmpty ? m : _loading, t, true);
      return true;
    }
    if (_at(s, 0, 'Log file started')) {
      final g = s.indexOf('(game "');
      final q = g > 0 ? _quoted(s, g + 6, 32) : null;
      if (q != null) _game = _clean(q.$1);
      return false;
    }
    if (_at(s, 0, 'Log file closed') || _at(s, 0, 'Server shutdown') || _at(s, 0, 'server_message: "quit"')) {
      if (current == null) return false;
      _finish(true, t);
      return true;
    }
    if (_at(s, 0, 'World triggered "')) return _world(s, t);
    if (_at(s, 0, 'Team "')) return _teamLine(s, t);
    if (s.isNotEmpty && s[0] == '"') return _playerLine(s, t);
    return false;
  }

  bool _world(String s, DateTime t) {
    final q = _quoted(s, 16, 64);
    if (q == null) return false;
    final (ev, end) = q;
    if (ev == 'Round_Start') {
      _ensure(t);
      return false;
    }
    if (ev == 'Round_End') {
      _ensure(t);
      current!.rounds = _cap(current!.rounds + 1);
      return true;
    }
    if (ev == 'Round_Win') {
      _ensure(t);
      current!.rounds = _cap(current!.rounds + 1);
      final w = s.indexOf('(winner "', end);
      final team = w > 0 ? _quoted(s, w + 8, _maxTeamLen) : null;
      final mt = team == null ? null : _team(team.$1);
      if (mt != null) mt.score = _cap(mt.score + 1);
      return true;
    }
    if (ev == 'Game_Commencing' || ev == 'Match_Start' || ev.startsWith('Restart_Round_')) {
      _ensure(t);
      _restart(t);
      return true;
    }
    return false;
  }

  bool _teamLine(String s, DateTime t) {
    final q = _quoted(s, 5, _maxTeamLen);
    if (q == null) return false;
    final (name, end) = q;
    if (_at(s, end, ' triggered "')) {
      final e = _quoted(s, end + 11, 64);
      if (e == null) return false;
      var ev = e.$1;
      if (ev.startsWith('SFUI_Notice_')) ev = ev.substring(12);
      if (!_wins.contains(ev.toLowerCase()) && !ev.toLowerCase().endsWith('_win')) return false;
      _ensure(t);
      final ct = _tuple(s, e.$2, ' (CT "'), tt = _tuple(s, e.$2, ' (T "');
      if (ct >= 0 && tt >= 0) {
        _team('CT')?.score = ct;
        _team('TERRORIST')?.score = tt;
      } else {
        final mt = _team(name);
        if (mt != null) mt.score = _cap(mt.score + 1);
      }
      return true;
    }
    for (final w in const [' scored "', ' final score "', ' current score "']) {
      if (!_at(s, end, w)) continue;
      final n = _quoted(s, end + w.length - 1, 9);
      final v = n == null ? null : int.tryParse(n.$1);
      if (v == null) continue;
      _ensure(t);
      _team(name)?.score = _cap(v);
      return true;
    }
    return false;
  }

  static int _tuple(String s, int from, String key) {
    final k = s.indexOf(key, from);
    if (k <= 0) return -1;
    final n = _quoted(s, k + key.length - 1, 9);
    if (n == null || !RegExp(r'^\d{1,9}$').hasMatch(n.$1)) return -1;
    return _cap(int.parse(n.$1));
  }

  MatchTeam? _team(String raw) {
    final name = _clean(raw);
    final m = current;
    if (name.isEmpty || m == null) return null;
    for (final x in m.teams) {
      if (x.name == name) return x;
    }
    if (m.teams.length >= matchMaxTeams) return null;
    final mt = MatchTeam(name);
    m.teams.add(mt);
    return mt;
  }

  /// The ways the quoted player at [i] can be read: a name may hold quotes and brackets (R30).
  static List<_Ref> _refs(String s, int i) {
    final l = <_Ref>[];
    if (i >= s.length || s[i] != '"') return l;
    final limit = (s.length - 1) < (i + 1 + _maxNameRaw + 8 + _maxIdLen + _maxTeamLen + 6) ? s.length - 1 : i + 1 + _maxNameRaw + 8 + _maxIdLen + _maxTeamLen + 6;
    for (var q = i + 1; q < limit && l.length < _maxCandidates; q++) {
      if (s[q] == '>' && s[q + 1] == '"') {
        final r = _back(s, i, q);
        if (r != null) l.add(r);
      }
    }
    return l;
  }

  static _Ref? _back(String s, int i, int q) {
    final t0 = _open(s, q - 1, i + 1, _maxTeamLen);
    if (t0 < 0 || t0 - 1 <= i || s[t0 - 1] != '>') return null;
    final s0 = _open(s, t0 - 2, i + 1, _maxIdLen);
    if (s0 < 0 || s0 - 1 <= i || s[s0 - 1] != '>') return null;
    final u0 = _open(s, s0 - 2, i + 1, 8);
    if (u0 < 0 || u0 - i - 1 > _maxNameRaw) return null;
    final uid = int.tryParse(s.substring(u0 + 1, s0 - 1));
    if (uid == null) return null;
    return _Ref(s.substring(i + 1, u0), uid, s.substring(s0 + 1, t0 - 1), s.substring(t0 + 1, q), q + 2);
  }

  static int _open(String s, int from, int min, int max) {
    for (var k = from; k >= min && from - k <= max; k--) {
      final c = s[k];
      if (c == '<') return k;
      if (c == '>' || c == '"') return -1;
    }
    return -1;
  }

  static int _pos(String s, int i) {
    if (!_at(s, i, ' [')) return i;
    for (var k = i + 2; k < s.length && k < i + 48; k++) {
      final c = s.codeUnitAt(k);
      if (c == 0x5D) return k + 1;
      if (!(c == 32 || c == 0x2D || c == 0x2E || c >= 48 && c <= 57)) return i;
    }
    return i;
  }

  static int? _weapon(String s, int i) {
    final q = _quoted(s, i, 48);
    if (q == null || !RegExp(r'^[A-Za-z0-9_\-. ]*$').hasMatch(q.$1)) return null;
    return q.$2;
  }

  /// The groups after a kill up to the end of the line; (ok, headshot).
  static (bool, bool) _tail(String s, int i) {
    var hs = false;
    for (var g = 0; g < 8; g++) {
      if (i == s.length) return (true, hs);
      if (!_at(s, i, ' (')) return (false, hs);
      var k = i + 2;
      for (; k < s.length && s[k] != ')'; k++) {
        final c = s.codeUnitAt(k);
        if (c == 0x3C || c == 0x3E || c == 0x28 || c < 32) return (false, hs);
      }
      if (k >= s.length) return (false, hs);
      if (s.substring(i + 2, k).toLowerCase().contains('headshot')) hs = true;
      i = k + 1;
    }
    return (i == s.length, hs);
  }

  bool _playerLine(String s, DateTime t) {
    for (final a in _refs(s, 0)) {
      if (_verb(s, a, t)) return true;
    }
    return false;
  }

  bool _verb(String s, _Ref a, DateTime t) {
    final p = _pos(s, a.end);
    if (_at(s, p, ' killed "')) {
      for (final v in _refs(s, p + 8)) {
        final w = _pos(s, v.end);
        if (!_at(s, w, ' with "')) continue;
        final we = _weapon(s, w + 6);
        if (we == null) continue;
        final (ok, hs) = _tail(s, we);
        if (ok) {
          _kill(a, v, hs, t);
          return true;
        }
      }
      return false;
    }
    if (_at(s, p, ' attacked "')) {
      for (final v in _refs(s, p + 10)) {
        final w = _pos(s, v.end);
        if (!_at(s, w, ' with "')) continue;
        final we = _weapon(s, w + 6);
        if (we == null) continue;
        final dmg = _tuple(s, we, ' (damage "');
        if (dmg < 0) continue;
        final dmgArmor = _tuple(s, we, ' (damage_armor "');
        final attacker = _get(a, t, true);
        _get(v, t, true);
        if (attacker != null && !(a.team.isNotEmpty && a.team == v.team && !_neutral(a.team))) {
          attacker.damage = _cap(attacker.damage + dmg);
          if (dmgArmor > 0) attacker.armorDamage = _cap(attacker.armorDamage + dmgArmor);
          attacker.hits = _cap(attacker.hits + 1);
        }
        return true;
      }
      return false;
    }
    if (_at(s, p, ' committed suicide with "')) {
      final we = _weapon(s, p + 24);
      if (we == null || !_tail(s, we).$1) return false;
      final m = _get(a, t, true);
      if (m != null) {
        m.suicides = _cap(m.suicides + 1);
        m.deaths = _cap(m.deaths + 1);
      }
      return true;
    }
    if (_at(s, p, ' assisted killing "') || _at(s, p, ' flash-assisted killing "')) {
      final skip = _at(s, p, ' flash-assisted killing "') ? 24 : 18;
      for (final v in _refs(s, p + skip)) {
        if (_tail(s, _pos(s, v.end)).$1) {
          final m = _get(a, t, true);
          if (m != null) m.assists = _cap(m.assists + 1);
          return true;
        }
      }
      return false;
    }
    final rest = s.substring(a.end);
    if (rest == ' entered the game') {
      final m = _get(a, t, true);
      if (m != null && m.onSince == null) m.onSince = t;
      return true;
    }
    if (rest == ' disconnected' || rest.startsWith(' disconnected (reason "') && rest.endsWith('")')) {
      final m = _get(a, t, false);
      if (m != null) _leave(m, t);
      return true;
    }
    if (rest.startsWith(' connected, address "') && rest.endsWith('"')) {
      _get(a, t, true, online: false);
      return true;
    }
    if (rest.startsWith(' joined team "')) {
      final q = _quoted(rest, 13, _maxTeamLen);
      if (q != null && q.$2 == rest.length) {
        final m = _get(a, t, true);
        final team = _clean(q.$1);
        if (m != null && team.isNotEmpty) m.team = team;
        return true;
      }
    }
    if (rest.startsWith(' changed name to "') && rest.length >= 19 && rest.endsWith('"') && rest.length - 19 <= _maxNameRaw) {
      final m = _get(a, t, true);
      if (m != null) _rename(m, rest.substring(18, rest.length - 1));
      return true;
    }
    return false;
  }

  static bool _neutral(String t) {
    final l = t.toLowerCase();
    return l == 'unassigned' || l == 'ffa' || l == 'deathmatch' || l == 'players' || l.startsWith('spectator');
  }

  void _kill(_Ref a, _Ref v, bool headshot, DateTime t) {
    final k = _get(a, t, true), d = _get(v, t, true);
    if (d != null) d.deaths = _cap(d.deaths + 1);
    if (k == null) return;
    if (identical(k, d)) {
      k.suicides = _cap(k.suicides + 1);
    } else if (a.team.isNotEmpty && a.team == v.team && !_neutral(a.team)) {
      k.teamKills = _cap(k.teamKills + 1);
    } else {
      k.kills = _cap(k.kills + 1);
      if (headshot) k.headshots = _cap(k.headshots + 1);
    }
  }

  /// A real Steam id (R28: a LAN id is none).
  static bool _realId(String sid) =>
      sid.length > 6 && sid.length <= _maxIdLen && (sid.startsWith('STEAM_') && !sid.contains('ID_') || sid.startsWith('[U:'));

  MatchPlayer? _get(_Ref r, DateTime t, bool create, {bool online = true}) {
    if (r.sid == 'HLTV') return null;
    _ensure(t);
    var name = _clean(r.name);
    if (name.isEmpty) name = '?';
    final id = _realId(r.sid) ? r.sid : '';
    final key = id.isNotEmpty ? 'i:$id' : 'n:$name';
    var p = _byKey[key];
    if (p == null && r.uid >= 0) {
      final u = _byUid[r.uid];
      if (u != null && u.id == id) {
        p = u;
        if (id.isEmpty) _rename(p, name);
      }
    }
    if (p == null) {
      if (!create || current!.players.length >= matchMaxPlayers) return null;
      p = MatchPlayer()
        ..name = name
        ..id = id;
      current!.players.add(p);
      _byKey[key] = p;
    }
    if (r.uid >= 0 && p.uid != r.uid) {
      if (_byUid.length >= matchMaxPlayers * 4) _byUid.clear();
      p.uid = r.uid;
      _byUid[r.uid] = p;
    }
    p.bot = r.sid == 'BOT';
    final team = _clean(r.team);
    if (r.team.isNotEmpty && team.isNotEmpty) p.team = team;
    if (online && p.onSince == null) p.onSince = t;
    return p;
  }

  void _rename(MatchPlayer p, String raw) {
    final name = _clean(raw);
    if (name.isEmpty || name == p.name) return;
    if (p.id.isEmpty) {
      if (identical(_byKey['n:${p.name}'], p)) _byKey.remove('n:${p.name}');
      _byKey['n:$name'] = p;
    }
    p.name = name;
  }

  void _leave(MatchPlayer p, DateTime t) {
    if (p.onSince != null) p.seconds = _cap(p.seconds + _span(p.onSince!, t));
    p.onSince = null;
  }

  void _ensure(DateTime t) {
    if (current == null) _new(_loading.isNotEmpty ? _loading : _clean(defaultMap), t, false);
  }

  void _index(MatchPlayer p) {
    _byKey[p.id.isNotEmpty ? 'i:${p.id}' : 'n:${p.name}'] = p;
    if (p.uid >= 0) _byUid[p.uid] = p;
  }

  void _new(String map, DateTime t, bool fromStart) {
    current = GameMatch()
      ..server = _clean(server)
      ..game = _game
      ..map = map
      ..start = matchTime(t)
      ..fromStart = fromStart;
    _start = t;
    _byKey.clear();
    _byUid.clear();
    for (final c in _carry) {
      final p = MatchPlayer()
        ..name = c.name
        ..id = c.id
        ..team = c.team
        ..bot = c.bot
        ..uid = c.uid
        ..onSince = t;
      current!.players.add(p);
      _index(p);
    }
    _carry = [];
  }

  void _restart(DateTime t) {
    final m = current!;
    m
      ..rounds = 0
      ..start = matchTime(t)
      ..fromStart = true;
    _start = t;
    for (final x in m.teams) {
      x.score = 0;
    }
    m.players.removeWhere((p) => p.onSince == null);
    for (final p in m.players) {
      p
        ..kills = 0
        ..deaths = 0
        ..teamKills = 0
        ..suicides = 0
        ..headshots = 0
        ..assists = 0
        ..seconds = 0
        ..damage = 0
        ..armorDamage = 0
        ..hits = 0
        ..onSince = t;
    }
    _byKey.clear();
    _byUid.clear();
    m.players.forEach(_index);
  }

  static bool _hasContent(GameMatch m) => m.rounds > 0 || m.players.any((p) => p.kills + p.deaths + p.teamKills + p.suicides > 0);

  void _finish(bool ended, DateTime t) {
    final m = current!;
    current = null;
    _carry = [for (final p in m.players) if (p.onSince != null) p];
    for (final p in m.players) {
      _leave(p, t);
    }
    if (!_hasContent(m)) return;
    m
      ..end = matchTime(t)
      ..seconds = _span(_start, t)
      ..toEnd = ended;
    m.players.removeWhere((p) => p.kills + p.deaths + p.teamKills + p.suicides + p.assists == 0 && p.seconds == 0);
    finished.add(m);
    if (finished.length > matchMaxKept) finished.removeAt(0);
    onFinished?.call(m);
  }
}

/// Saved matches (R34): JSON files in `matches/` of the data folder, newest first, 200 files, 512 KB each. Local only.
class MatchStore {
  MatchStore(this.fs, this.folder, {required this.now});
  final LibFs fs;
  final String folder;
  final DateTime Function() now;
  static const int maxFiles = 200, maxFileBytes = 512 * 1024;

  /// A map name for a file name: letters, digits, _ and -, 32.
  static String safe(String map) {
    final b = StringBuffer();
    for (final c in map.codeUnits) {
      if (b.length < 32 && (c >= 97 && c <= 122 || c >= 65 && c <= 90 || c >= 48 && c <= 57 || c == 95 || c == 45)) b.writeCharCode(c);
    }
    return b.isEmpty ? 'map' : b.toString();
  }

  String _stamp() {
    final t = now();
    return '${t.year}${_two(t.month)}${_two(t.day)}-${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';
  }

  List<String> _files() => [for (final f in fs.files(folder)) if (f.startsWith('match-') && f.endsWith('.json')) f]..sort((a, b) => b.compareTo(a));

  /// Writes the match and removes the oldest above 200; the file name, "" on a failure.
  String save(GameMatch m) {
    try {
      fs.mkdirs(folder);
      final stem = 'match-${_stamp()}-${safe(m.map)}';
      var name = '$stem.json';
      for (var n = 2; fs.exists(pjoin(folder, name)) && n < 100; n++) {
        name = '$stem-$n.json';
      }
      fs.writeAtomic(pjoin(folder, name), utf8.encode(jsonEncode(m.toJson())));
      m.file = name;
      for (final f in _files().skip(maxFiles)) {
        fs.delete(pjoin(folder, f));
        fs.delete(pjoin(folder, '${f.substring(0, f.length - 5)}.csv'));
      }
      return name;
    } on Object {
      return '';
    }
  }

  List<GameMatch> load() {
    final out = <GameMatch>[];
    for (final f in _files().take(maxFiles)) {
      final b = fs.read(pjoin(folder, f), max: maxFileBytes);
      if (b == null) continue;
      try {
        final m = GameMatch.fromJson(boundedJson(utf8.decode(b, allowMalformed: true), maxChars: maxFileBytes, maxDepth: 6));
        if (m != null) out.add(m..file = f);
      } on Object {
        // a broken file
      }
    }
    return out;
  }

  /// The CSV next to the match (with a byte order mark for spreadsheets); its path or "".
  String exportCsv(GameMatch m) {
    try {
      fs.mkdirs(folder);
      final stem = m.file.isNotEmpty ? m.file.substring(0, m.file.length - 5) : 'match-${_stamp()}-${safe(m.map)}';
      final p = pjoin(folder, '$stem.csv');
      fs.writeAtomic(p, [0xEF, 0xBB, 0xBF, ...utf8.encode(MatchesFormat.csv(m))]);
      return p;
    } on Object {
      return '';
    }
  }
}
