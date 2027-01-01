/// The LAN server search parts of 09-lan (N52 to N54): the deep scan of computers with servers and the game of a LAN answer.
/// Requests, answers and challenges are those of 02-queries (the families of the core).
library;

import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/bound_log.dart';
import '../common/bytes.dart';
import '../common/ip.dart' show isOwnNetwork;
import '../query/detect.dart';
import '../query/family.dart';
import '../query/goldsrc.dart' show isRehldsWonDesc, markRehldsWonVersion;
import '../query/list_filter.dart';
import '../query/q3.dart' show q3ModeFor;
import '../query/queries.dart';
import '../query/record.dart';
import '../query/trackmania.dart';
import '../query/transport.dart';

const int deepScanPauseEvery = 8000, deepScanPauseMs = 5, challengesPerScan = 4096, deepScanMaxPacket = 65000, lanMaxServers = LanRows.maxRows;
const int trackmaniaLanParallel = 16, trackmaniaLanTimeoutMs = 450;

/// Probes [hosts] on TCP [ports] (default GBXRemote 2 ports 5000, 5001) for TrackMania dedicated servers on a LAN.
Future<List<ServerRecord>> scanTrackmaniaLan(
  QueryEnv env,
  GameDef tmDef,
  Iterable<String> hosts,
  Iterable<int> ports, {
  Iterable<Endpoint> extra = const [],
  int timeoutMs = trackmaniaLanTimeoutMs,
  bool Function()? cancelled,
  void Function(ServerRecord rec)? onFound,
}) async {
  final targets = <Endpoint>[];
  final seen = <String>{};
  void addTarget(String host, int port) {
    if (host.isEmpty || port < 1 || port > 65535) return;
    if (seen.add('$host:$port')) targets.add(Endpoint(host, port));
  }

  for (final h in hosts) {
    for (final p in ports) {
      addTarget(h, p);
    }
  }
  for (final ep in extra) {
    addTarget(ep.host, ep.port);
  }
  if (targets.isEmpty) return const [];

  final found = <ServerRecord>[];
  for (var i = 0; i < targets.length; i += trackmaniaLanParallel) {
    if (cancelled?.call() ?? false) break;
    final end = i + trackmaniaLanParallel > targets.length ? targets.length : i + trackmaniaLanParallel;
    final batch = targets.sublist(i, end);
    final results = await Future.wait([
      for (final ep in batch)
        trackmaniaQuery(env, tmDef, ep.host, ep.port, timeoutMs: timeoutMs).catchError((Object _) => null),
    ]);
    for (final r in results) {
      if (r == null) continue;
      found.add(r.record);
      onFound?.call(r.record);
    }
  }
  return found;
}

/// Answers one challenge per address, 4096 per scan.
class ChallengeBook {
  final Set<String> _done = {};
  bool take(Endpoint from) => _done.length < challengesPerScan && _done.add('$from');
  int get count => _done.length;
}

/// Every distinct query of [reps] to each port of each computer; an answer goes to the first family that reads it. Result per family, in the order asked.
Future<List<(String, List<ServerRecord>)>> deepScan(QueryEnv env, List<GameDef> reps, List<String> hosts, List<int> ports,
    {int listenMs = 1200, Set<String>? skip, bool Function()? cancelled}) async {
  final fams = Families(env.clock);
  final probes = <Uint8List>[];
  for (final r in reps) {
    final fam = fams.of(r);
    for (final p in fam?.probes(r) ?? const <Uint8List>[]) {
      if (p.isNotEmpty && !probes.any((x) => bytesEqual(x, p))) probes.add(p);
    }
    if (fam?.name == 'teeworlds') {
      for (final p in fam?.lastProbes(r) ?? const <Uint8List>[]) {
        if (p.isNotEmpty && !probes.any((x) => bytesEqual(x, p))) probes.add(p);
      }
    }
  }
  final udp = await env.net.bulkUdp();
  if (udp == null) return const [];
  final res = <String, (String, ServerRecord)>{};
  final hostSet = hosts.toSet();
  final book = ChallengeBook();
  final sw = Watch(env.clock);
  final sentAt = <int, int>{};
  var open = true;
  bool isAborted() => (cancelled?.call() ?? false) || isBulkClosed(udp);
  Future<void> rx() async {
    while (open && !isAborted()) {
      try {
        final got = await udp.receive(250);
        if (got == null) {
          if (!open || isAborted()) break;
          continue;
        }
        if (!open || isAborted()) break;
        final (buf, from) = got;
        if (buf.length > deepScanMaxPacket) continue;
        if (!hostSet.contains(from.host) || !isOwnNetwork(from.host)) continue;
        var challenged = false;
        for (final d in reps) {
          final ch = fams.of(d)?.challengeFor(buf);
          if (ch != null) {
            if (book.take(from)) await udp.send(ch, from);
            challenged = true;
            break;
          }
        }
        if (challenged) continue;
        for (final d in reps) {
          final fam = fams.of(d);
          if (fam == null) continue;
          var f = parseSafe(fam, lanParseDef(d), buf, from, (sw.ms - (sentAt[from.port] ?? 0)).clamp(1, 1 << 30));
          if (f == null) continue;
          if (d.family == 'goldsrc' && f.proto >= 35 && f.proto < 49) {
            var v = env.catalog.goldVersion(f.proto);
            if (isRehldsWonDesc(f.desc)) v = markRehldsWonVersion(v);
            f = f.copyWith(version: v);
          }
          final key = '${f.host}:${f.port}';
          final prev = res[key];
          if (prev == null) {
            if (res.length >= lanMaxServers) break;
            res[key] = (d.family, f);
          } else if (fam.isFallbackAnswer(d, prev.$2) && !fam.isFallbackAnswer(d, f)) {
            res[key] = (d.family, f);
          }
          break;
        }
      } on Object {
        if (!open || isAborted()) break;
      }
    }
  }

  Future<void>? rxDone;
  try {
    rxDone = rx();
    var n = 0;
    outer:
    for (final h in hosts) {
      for (final port in ports) {
        if (isAborted()) break outer;
        if (skip != null && skip.contains('$h:$port')) continue;
        sentAt[port] = sw.ms;
        for (final p in probes) {
          if (isAborted()) break outer;
          await udp.send(p, Endpoint(h, port));
          if (++n % deepScanPauseEvery == 0) await env.clock.delay(deepScanPauseMs);
        }
      }
    }
    if (!isAborted()) {
      await env.clock.delay(listenMs);
    }
  } finally {
    open = false;
    try {
      await rxDone;
    } finally {
      udp.close();
    }
  }
  // in the order asked: families as in [reps], servers by computer, then port
  int rank(ServerRecord f) {
    final h = hosts.indexOf(f.host), p = ports.indexOf(f.port);
    return (h < 0 ? hosts.length : h) * 70000 + (p < 0 ? ports.length : p);
  }
  final out = <(String, List<ServerRecord>)>[];
  for (final fam in {for (final r in reps) r.family}) {
    final l = [for (final x in res.values) if (x.$1 == fam) x.$2]..sort((a, b) => rank(a).compareTo(rank(b)));
    if (l.isNotEmpty) out.add((fam, l));
  }
  return out;
}

/// The game of a LAN answer among the games of its family, and whether that is sure (a rule or the GameSpy name) or a guess (N54).
(GameDef?, bool) lanOwnerSure(Catalog c, List<GameDef> group, ServerRecord f) {
  final cands = [for (final g in group) if (listKeeps(c, g, f)) g];
  if (f.gameKey.isNotEmpty) {
    final named = cands.where((g) => gameSpyNames(g).any((x) => x.toLowerCase() == f.gameKey.toLowerCase())).firstOrNull;
    if (named != null) return (named, true);
    // UT2004, Killing Floor and Red Orchestra say "ut2004": the game type decides, as the detection does
    final ut = ut2GameOf(c, f.gameKey, f.mode);
    final utc = ut == null ? null : cands.where((g) => g.key == ut.key).firstOrNull;
    if (utc != null) return (utc, true);
    return (cands.where((g) => gameSpyNames(g).isEmpty && g.family != 'gs1').firstOrNull, false);
  }
  final byRule = f.raw == null ? null : c.byRules(f.raw);
  final ruled = cands.where((g) => g.key == byRule?.key).firstOrNull;
  if (ruled != null) return (ruled, true);
  // a native answer names its game by key (Neverwinter Nights: neverwinter_ee)
  final said = f.raw?['game']?.toLowerCase();
  final keyed = said == null ? null : cands.where((g) => g.key == said).firstOrNull;
  if (keyed != null) return (keyed, true);
  // else a game of the port it answered from, before the first of the family (a GameSpy 2 answer without a name)
  final free = [for (final g in cands) if (g.match == null) g];
  bool onPort(GameDef g) => g.lanPorts.contains(f.port) || (f.queryPort > 0 && g.lanPorts.contains(f.queryPort));
  final byFacts = f.proto > 0 ? c.byRules({...?f.raw, 'proto': '${f.proto}', if (f.folder.isNotEmpty) 'folder': f.folder}) : null;
  final matchedOnPort = byFacts == null ? null : cands.where((g) => g.key == byFacts.key && onPort(g)).firstOrNull;
  return (free.where(onPort).firstOrNull ?? matchedOnPort ?? cands.where(onPort).firstOrNull ?? free.firstOrNull ?? cands.firstOrNull, false);
}

/// The LAN games of a family in catalog order (games with LAN ports).
List<GameDef> lanFamily(Catalog c, String family) => [for (final g in c.games) if (g.lanPorts.isNotEmpty && g.family == family) g];

/// One row per address: a sure answer replaces a guess, a guess never replaces anything (N54).
class LanRows {
  final Map<String, (ServerRecord, bool)> _rows = {};
  final Map<String, int> _perHost = {};

  /// Rows of one search and of one computer in it (16 X90c): safety nets far above a LAN party's some hundred servers
  /// and a tournament box's one server per match; a hit is logged once per search.
  static const int maxRows = 16384, maxPerHost = 1024;
  bool _saidRows = false, _saidHost = false;
  List<ServerRecord> get rows => [for (final r in _rows.values) r.$1];

  /// Clears rows between searches so subsequent LAN refreshes report current answers instead of skipping known entries.
  void clear() {
    _rows.clear();
    _perHost.clear();
    _saidRows = false;
    _saidHost = false;
  }

  /// Adds the answers of a family; returns the new rows.
  List<ServerRecord> assign(
    Catalog c,
    List<GameDef> family,
    List<ServerRecord> raw, {
    bool Function(GameDef owner, ServerRecord prev, ServerRecord next)? canUpgrade,
  }) {
    final mine = <ServerRecord>[];
    for (final f in raw) {
      final (owner, sure) = lanOwnerSure(c, family, f);
      final at = '${f.host}:${f.port}';
      final had = _rows[at];
      final upgrades = owner != null && had != null && (canUpgrade?.call(owner, had.$1, f) ?? false);
      if (owner == null || (had != null && !upgrades && (had.$2 || !sure))) continue;
      // Cap per-host and total rows so one computer answering from every port (or with forged addresses) cannot fill the list
      if (had == null) {
        final n = _perHost[f.host] ?? 0;
        if (_rows.length >= maxRows) {
          if (!_saidRows) {
            _saidRows = true;
            BoundLog.hit('$maxRows rows of a LAN search', 'further answers left out');
          }
          continue;
        }
        if (n >= maxPerHost) {
          if (!_saidHost) {
            _saidHost = true;
            BoundLog.hit('$maxPerHost LAN rows of one computer', 'further answers of ${f.host} left out');
          }
          continue;
        }
        _perHost[f.host] = n + 1;
      }
      // the owner's modes table: GameSpy (02 rule 51a), Quake 3 from the answer's facts (rule 35)
      final mode = switch (owner.family) {
        'gs1' || 'gs3' => tableMode(owner, f.mode),
        'q3' when f.raw != null => q3ModeFor(owner, f.raw!),
        _ => f.mode,
      };
      final row = f.copyWith(game: owner.name, mode: mode);
      _rows.remove(at);
      _rows[at] = (row, sure);
      mine.add(row);
    }
    return mine;
  }
}
