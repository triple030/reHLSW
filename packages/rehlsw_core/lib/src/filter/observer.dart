/// The backend observer (04-fake-filter F19): a second look at suspicious GoldSrc servers, read only; bans only on proof (I2).
library;

import 'dart:typed_data';

import '../common/bytes.dart';
import '../common/text.dart';
import '../query/family.dart';
import '../query/goldsrc.dart' show reassemble;
import '../query/record.dart';
import '../query/transport.dart';

/// One A2S_INFO answer; [old]: the old GoldSrc details (0x6D), [self] its address text.
class ObsInfo {
  const ObsInfo(this.name, this.map, this.players, this.max, this.bots, this.type, this.proto, {this.old = false, this.self = ''});
  final String name, map;
  final int players, max, bots;
  final String type;
  final int proto;
  final bool old;
  final String self;
}

/// The player list: entries, lowest score, shortest time connected (seconds); -1 = no entry read.
class Roster {
  const Roster(this.count, this.minScore, this.minSeconds);
  final int count, minScore, minSeconds;
}

/// A verdict: [ban] the reason of a proof (null = none), [clean] three stable answers with rules and players.
class Look {
  const Look(this.host, this.port, this.ban, this.evidence, this.clean, this.answers, this.rules, this.listed, {this.last, this.players});
  final String host;
  final int port;
  final String? ban;
  final String evidence;
  final bool clean;
  final int answers, rules, listed;
  final ObsInfo? last;
  final Roster? players;
  Look withDetail(ObsInfo? last, Roster? players) =>
      Look(host, port, ban, evidence, clean, answers, rules, listed, last: last, players: players);
}

class PlayerEntry {
  const PlayerEntry(this.name, this.score, this.seconds);
  final String name;
  final int score, seconds;
}

/// A server for P5 and P6: address, info, when its list came, its players.
class Seen {
  const Seen(this.host, this.port, this.info, this.at, this.players, {this.pingMs = 0});
  final String host;
  final int port;
  final ObsInfo? info;
  final DateTime at;
  final List<PlayerEntry> players;
  final int pingMs;
}

const int obsGapMs = 4000, obsTimeoutMs = 1500;
const String mirrorBan = 'mirror: name and map changed at every query';
const String cloneBan = 'roster clone: the same players in the same session as another server';
const String clockBan = 'made up player times: the connection times jump between two queries';
const String farmBan = 'full farm: 20+/32 by query while Steam lists no players, cvar rules hidden';
const int cloneMin = 10, cloneScored = 5, cloneScoreSlack = 2, cloneJoinSlack = 30, cloneCommonName = 40;
const int clockMin = 5, clockGapMin = 20, clockGapMax = 180, clockSlack = 5, clockCountGap = 5;
const int farmMin = 7, farmClaim = 20;

/// A row worth a second look: GoldSrc with more than 32 slots, or 31/32 and 32/32.
bool obsSuspect(ServerRecord f) => f.proto >= 40 && f.proto <= 48 && (f.max > 32 || (f.max == 32 && f.players >= 31));

/// The verdict from three answers (null = none), the rule count and the player list count (-1 = no answer).
Look obsJudge(String host, int port, List<ObsInfo?> a, int rules, int listed) {
  final got = [for (final x in a) if (x != null) x];
  if (got.isEmpty) return Look(host, port, null, 'no answer', false, 0, rules, listed);
  bool changed(ObsInfo? x, ObsInfo? y) => x != null && y != null && x.name != y.name && x.map != y.map;
  final last = got.last;
  String? ban;
  if (a.length == 3 && changed(a[0], a[1]) && changed(a[1], a[2])) {
    ban = mirrorBan;
  } else if (got.every((x) => x.proto >= 40 && x.proto <= 48 && x.type != 'p' && x.max > 32) &&
      (got.map((x) => x.name).toSet().length > 1 || got.map((x) => x.map).toSet().length > 1)) {
    ban = '${last.max} slots on GoldSrc, not HLTV, name or map changed within seconds';
  }
  final clean = ban == null && got.length == 3 && got.every((x) => x.name == got[0].name && x.map == got[0].map) && rules > 0 && listed > 0;
  String cut(String s) => TextSafe.clean(s, 40);
  final t = last.type.isNotEmpty && last.type.codeUnitAt(0) >= 0x20 && last.type.codeUnitAt(0) <= 0x7E ? last.type : '?';
  final ev = '${got.length}/3 answers; names ${got.map((x) => cut(x.name)).toSet().join(' | ')}; maps ${got.map((x) => cut(x.map)).toSet().join(' | ')}; '
      '${last.players}/${last.max} bots ${last.bots} type $t proto ${last.proto}; rules $rules; listed $listed';
  return Look(host, port, ban, ev, clean, got.length, rules, listed);
}

String? _str(Uint8List d, List<int> p) {
  final s = p[0];
  var i = s;
  while (i < d.length && d[i] != 0 && i - s < 256) {
    i++;
  }
  if (i >= d.length || d[i] != 0) return null;
  p[0] = i + 1;
  return utf8Of(d, s, i);
}

/// A2S_INFO answer, new (0x49) or old (0x6D); null when it is none or too short.
ObsInfo? obsParseInfo(Uint8List d) {
  if (d.length < 6 || d[0] != 0xFF || d[1] != 0xFF || d[2] != 0xFF || d[3] != 0xFF) return null;
  if (d[4] == 0x49) {
    final proto = d[5];
    final p = [6];
    final name = _str(d, p), map = _str(d, p);
    _str(d, p);
    _str(d, p);
    var q = p[0];
    if (name == null || map == null || q + 6 > d.length) return null;
    q += 2;
    return ObsInfo(name, map, d[q], d[q + 1], d[q + 2], String.fromCharCode(d[q + 3]), proto);
  }
  if (d[4] == 0x6D) {
    final p = [5];
    final self = _str(d, p), name = _str(d, p), map = _str(d, p);
    _str(d, p);
    _str(d, p);
    final q = p[0];
    if (name == null || map == null || q + 4 > d.length) return null;
    return ObsInfo(name, map, d[q], d[q + 1], 0, String.fromCharCode(d[q + 3]), d[q + 2], old: true, self: self ?? '');
  }
  return null;
}

/// Entries: index byte, name, score (int32), time (float32 seconds); a cut entry ends the reading; 128 at most.
List<PlayerEntry> obsParseEntries(Uint8List d, [int at = 0]) {
  final list = <PlayerEntry>[];
  if (d.length < at + 6) return list;
  final count = d[at + 5];
  final p = [at + 6];
  final bd = ByteData.sublistView(d);
  for (var i = 0; i < count && i < 128; i++) {
    if (p[0] + 1 > d.length) break;
    p[0]++;
    final name = _str(d, p);
    if (name == null || p[0] + 8 > d.length) break;
    final score = bd.getInt32(p[0], Endian.little);
    final t = bd.getFloat32(p[0] + 4, Endian.little);
    p[0] += 8;
    list.add(PlayerEntry(name, score, t.isFinite ? t.clamp(0, 0x3FFFFFFF).toInt() : 0));
  }
  return list;
}

/// The count of the header and the lowest score and time of the whole entries.
Roster obsParsePlayers(Uint8List d, [int at = 0]) {
  final e = obsParseEntries(d, at);
  int minOf(int Function(PlayerEntry x) f) => e.isEmpty ? -1 : e.map(f).reduce((a, b) => a < b ? a : b);
  return Roster(d.length > at + 5 ? d[at + 5] : 0, minOf((x) => x.score), minOf((x) => x.seconds));
}

final RegExp _obsLeadNumRx = RegExp(r'^\(\d+\)');
final RegExp _obsGenericNameRx = RegExp(r'^(player|unnamed|unknown|noname|name|gamer|counter-strike|cs ?1\.6|nick)\s*\d*$');

/// Names that prove nothing: short, default or numbered player names.
bool obsGeneric(String name) {
  final n = name.trim().toLowerCase().replaceFirst(_obsLeadNumRx, '');
  return n.length < 3 || _obsGenericNameRx.hasMatch(n);
}

/// P5: groups of servers showing the same session; each group keeps its canonical server
/// (lowest IP port density -> port 27015 -> lowest ping -> lowest port -> host; first: kept, second: the clones).
List<(Seen, List<Seen>)> obsCloneGroups(List<Seen?> servers) {
  final ipDensity = <String, int>{};
  for (final x in servers) {
    if (x == null) continue;
    final h = x.host.toLowerCase();
    ipDensity[h] = (ipDensity[h] ?? 0) + 1;
  }
  final s = [
    for (final x in servers)
      if (x != null && x.info != null && x.info!.bots == 0 && x.info!.type != 'p' && x.players.length >= cloneMin) x
  ];
  final byName = <String, List<(int, int, int)>>{};
  for (var i = 0; i < s.length; i++) {
    final atUs = s[i].at.microsecondsSinceEpoch;
    final seen = <String>{};
    for (final e in s[i].players) {
      if (obsGeneric(e.name) || !seen.add(e.name)) continue;
      (byName[e.name] ??= []).add((i, e.score, atUs - e.seconds * 1000000));
    }
  }
  final pairs = <(int, int), (int, int)>{};
  for (final l in byName.values) {
    if (l.length < 2 || l.length >= cloneCommonName) continue;
    for (var a = 0; a < l.length; a++) {
      final (xi, xScore, xJoinUs) = l[a];
      for (var b = a + 1; b < l.length; b++) {
        final (yi, yScore, yJoinUs) = l[b];
        if (xi == yi) continue;
        if ((xScore - yScore).abs() > cloneScoreSlack || ((xJoinUs - yJoinUs) ~/ 1000).abs() > cloneJoinSlack * 1000) continue;
        final key = xi < yi ? (xi, yi) : (yi, xi);
        final c = pairs[key] ?? (0, 0);
        pairs[key] = (c.$1 + 1, c.$2 + (xScore != 0 ? 1 : 0));
      }
    }
  }
  final parent = List.generate(s.length, (i) => i);
  int root(int i) => parent[i] == i ? i : parent[i] = root(parent[i]);
  pairs.forEach((k, v) {
    final (a, b) = k;
    final (same, scored) = v;
    final small = s[a].players.length < s[b].players.length ? s[a].players.length : s[b].players.length;
    if (same >= cloneMin && scored >= cloneScored && same * 5 >= small * 4) parent[root(a)] = root(b);
  });
  final groups = <int, List<int>>{};
  for (var i = 0; i < s.length; i++) {
    (groups[root(i)] ??= []).add(i);
  }
  int cmpCanonical(Seen x, Seen y) {
    final dx = ipDensity[x.host.toLowerCase()] ?? 1;
    final dy = ipDensity[y.host.toLowerCase()] ?? 1;
    if (dx != dy) return dx.compareTo(dy);
    final xStd = x.port == 27015;
    final yStd = y.port == 27015;
    if (xStd != yStd) return xStd ? -1 : 1;
    final xPing = x.pingMs > 0;
    final yPing = y.pingMs > 0;
    if (xPing != yPing) return xPing ? -1 : 1;
    if (xPing && x.pingMs != y.pingMs) return x.pingMs.compareTo(y.pingMs);
    if (x.port != y.port) return x.port.compareTo(y.port);
    return x.host.compareTo(y.host);
  }

  final out = <(Seen, List<Seen>)>[];
  for (final g in groups.values) {
    if (g.length < 2) continue;
    final l = [for (final i in g) s[i]]..sort(cmpCanonical);
    out.add((l.first, l.skip(1).toList()));
  }
  return out;
}

/// P6 for two lists of one server: players in both, the impossible ones, an example.
(int, int, String) obsClockPair(Seen? a, Seen? b) {
  if (a == null || b == null) return (0, 0, '');
  final gap = b.at.difference(a.at).inMilliseconds / 1000;
  if (gap < clockGapMin || gap > clockGapMax) return (0, 0, '');
  Map<String, PlayerEntry> unique(List<PlayerEntry> l) {
    final n = <String, int>{};
    for (final e in l) {
      n[e.name] = (n[e.name] ?? 0) + 1;
    }
    return {for (final e in l) if (n[e.name] == 1) e.name: e};
  }

  final before = unique(a.players);
  var shared = 0;
  final bad = <(PlayerEntry, PlayerEntry, double)>[];
  for (final e in unique(b.players).values) {
    final o = before[e.name];
    if (o == null) continue;
    shared++;
    final off = e.seconds - (o.seconds + gap);
    if (off.abs() <= clockSlack || e.seconds <= gap + clockSlack) continue;
    bad.add((o, e, off));
  }
  if (bad.length >= 2) {
    final offs = [for (final x in bad) x.$3]..sort();
    final mid = offs[bad.length ~/ 2];
    if (bad.every((x) => (x.$3 - mid).abs() <= clockSlack)) return (shared, 0, '');
  }
  return (
    shared,
    bad.length,
    bad.isEmpty ? '' : '${TextSafe.clean(bad[0].$1.name, 24)} ${bad[0].$1.seconds} s, ${gap.round()} s later ${bad[0].$2.seconds} s'
  );
}

/// P6: in both pairs 80 % or more of 5 or more players impossible, and the counts disagree by 5 or more; null = no proof; HLTV left out.
String? obsClockProof(List<Seen?> s, {int? steamPlayers}) {
  if (s.length < 3 || s.any((x) => x?.info == null) || s.any((x) => x!.info!.type == 'p')) return null;
  final p1 = obsClockPair(s[0], s[1]), p2 = obsClockPair(s[1], s[2]);
  bool made((int, int, String) p) => p.$1 >= clockMin && p.$2 * 5 >= p.$1 * 4;
  if (!made(p1) || !made(p2)) return null;
  final counts = s.any((x) =>
      (x!.info!.players - x.players.length).abs() >= clockCountGap ||
      (steamPlayers != null && (x.info!.players - steamPlayers).abs() >= clockCountGap));
  if (!counts) return null;
  final last = s.last!;
  return '${p1.$2} of ${p1.$1}, then ${p2.$2} of ${p2.$1} players neither connected longer by the time between the queries nor newly joined '
      '(for example ${p1.$3}); query ${last.info!.players}/${last.info!.max}, list ${last.players.length}${steamPlayers != null ? ', Steam $steamPlayers' : ''}';
}

/// P4 precondition: 7 or more servers on the IP, 5 or more answered, 80 % of them 20+/32 by query while Steam lists 2 or less.
bool obsFarmPattern(List<(int, ObsInfo?)> servers) {
  final ans = [for (final x in servers) if (x.$2 != null) x];
  return servers.length >= farmMin &&
      ans.length >= 5 &&
      ans.where((x) => x.$2!.max == 32 && x.$2!.players >= farmClaim && x.$1 <= 2).length * 5 >= ans.length * 4;
}

/// P4 proof per server of such an IP.
bool obsFarmProof(Look? l, {int? steamPlayers}) {
  if (l == null || l.answers <= 0 || l.rules > 0) return false;
  final p = l.players;
  if (p != null && p.count >= 10 && p.minScore >= 10 && p.minSeconds >= 600) return true;
  final i = l.last;
  if (l.listed <= 0 && i != null && i.old && i.self.startsWith('0.0.0.0:')) return true;
  if (l.listed > 0 || i == null || i.type == 'p' || i.max != 32 || i.players - i.bots < farmClaim) return false;
  if (steamPlayers == null || steamPlayers > 2) return false;
  // Timeouts on both rules and players (-1, -1) only count when all 3 A2S_INFO probes answered cleanly.
  if (l.rules < 0 && l.listed < 0 && l.answers < 3) return false;
  return true;
}

// The network part: read only, every answer bounded.

final Uint8List _infoReq = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x54, ...latin1Bytes('Source Engine Query'), 0]);

int _header(Uint8List d) {
  for (final at in const [0, 9, 12]) {
    if (d.length >= at + 5 && d[at] == 0xFF && d[at + 1] == 0xFF && d[at + 2] == 0xFF && d[at + 3] == 0xFF) return at;
  }
  return -1;
}

Future<void> _drain(UdpLink u) async {
  for (var i = 0; i < 8; i++) {
    if (await u.receive(0) == null) return;
  }
}

Future<Uint8List?> _ask(UdpLink u, List<int> req) async {
  await u.send(req);
  return u.receive(obsTimeoutMs);
}

Future<ObsInfo?> _info(UdpLink u) async {
  List<int> req = _infoReq;
  for (var i = 0; i < 3; i++) {
    final d = await _ask(u, req);
    if (d == null) continue;
    if (d.length >= 9 && d[0] == 0xFF && d[4] == 0x41) {
      req = [..._infoReq, d[5], d[6], d[7], d[8]];
      continue;
    }
    final info = obsParseInfo(d);
    if (info != null) return info;
  }
  return null;
}

Future<(Uint8List?, int)> _packet(UdpLink u, int kind, int answer) async {
  var req = <int>[0xFF, 0xFF, 0xFF, 0xFF, kind, 0xFF, 0xFF, 0xFF, 0xFF];
  for (var i = 0; i < 3; i++) {
    final d = await _ask(u, req);
    if (d == null) return (null, 0);
    // Split or bzip2-compressed A2S_RULES / A2S_PLAYER: collect fragments and reassemble so compressed servers do not false-positive.
    if (d.length >= 9 && d[0] == 0xFE && d[1] == 0xFF && d[2] == 0xFF && d[3] == 0xFF) {
      final frags = <Uint8List>[d];
      while (frags.length < 16) {
        final more = await u.receive(250);
        if (more == null) break;
        frags.add(more);
      }
      final joined = reassemble(frags);
      final hit = joined.where((x) => x.length >= 6 && x[0] == 0xFF && x[1] == 0xFF && x[2] == 0xFF && x[3] == 0xFF && x[4] == answer).firstOrNull;
      if (hit != null) return (hit, 0);
    }
    final at = _header(d);
    if (at < 0 || d.length < at + 6) return (null, 0);
    if (d[at + 4] == 0x41 && d.length >= at + 9) {
      req = [0xFF, 0xFF, 0xFF, 0xFF, kind, d[at + 5], d[at + 6], d[at + 7], d[at + 8]];
      continue;
    }
    return d[at + 4] == answer ? (d, at) : (null, 0);
  }
  return (null, 0);
}

Future<int> _rules(UdpLink u) async {
  final (d, at) = await _packet(u, 0x56, 0x45);
  if (d == null) return -1;
  return d.length >= at + 7 ? d[at + 5] | (d[at + 6] << 8) : -1;
}

/// Three A2S_INFO 4 s apart, A2S_RULES, A2S_PLAYER, returning the verdict or null when the socket fails.
Future<Look?> obsLook(QueryEnv env, Endpoint ep) async {
  final u = await env.net.udp(ep.host, ep.port);
  if (u == null) return null;
  try {
    final a = <ObsInfo?>[];
    for (var i = 0; i < 3; i++) {
      if (i > 0) await env.clock.delay(obsGapMs);
      await _drain(u);
      final info = await _info(u);
      a.add(info);
      if (i == 0 && info == null) {
        return obsJudge(ep.host, ep.port, a, -1, -1);
      }
    }
    await _drain(u);
    final rules = await _rules(u);
    await _drain(u);
    final (d, at) = await _packet(u, 0x55, 0x44);
    final roster = d == null ? null : obsParsePlayers(d, at);
    return obsJudge(ep.host, ep.port, a, rules, roster?.count ?? -1).withDetail(a.lastWhere((x) => x != null, orElse: () => null), roster);
  } finally {
    u.close();
  }
}

/// One A2S_INFO and the player list with names (P5, P6); null when either does not answer.
Future<Seen?> obsRoster(QueryEnv env, Endpoint ep, DateTime Function() now) async {
  final u = await env.net.udp(ep.host, ep.port);
  if (u == null) return null;
  try {
    final info = await _info(u);
    if (info == null) return null;
    await _drain(u);
    final (d, at) = await _packet(u, 0x55, 0x44);
    return d == null ? null : Seen(ep.host, ep.port, info, now(), obsParseEntries(d, at));
  } finally {
    u.close();
  }
}
