/// Follow ups of a list pass (02-queries rule 11; 04-fake-filter F7 recheck, F9 player lists).
library;

import 'dart:async';

import '../catalog/game_def.dart';
import '../filter/fake_rules.dart';
import '../filter/observer.dart' show ObsInfo, Seen, obsParseEntries;
import '../masters/quake_masters.dart' show goldSrcEngineApps;
import 'bulk.dart';
import 'goldsrc.dart';
import 'queries.dart';
import 'record.dart';
import 'rehldswon.dart';

const int recheckAfterMs = 1100, recheckMax = 500;
const int playerListMax = 20000, playerListParallel = 64;
const int rehldsWonRuleMax = 500, rehldsWonPerIpGapMs = 400, rehldsWonParallel = 32;

/// F7: answers without extra data asked again (not WON 1 to 46, name and map known, 500 at most); none for one server.
List<ServerRecord> recheckSet(List<ServerRecord> rows, int asked) => asked < 2
    ? const []
    : rows.where((f) => f.noExtra && !(f.proto > 0 && f.proto <= 46) && f.name.isNotEmpty && f.map.isNotEmpty).take(recheckMax).toList();

const Set<String> _goldSrcGameKeys = {
  'halflife_steam',
  'halflife_won',
  'halflife_xash3d',
  'counterstrike16',
  'cs_cz',
  'dod_13',
  'tfc',
  'svencoop',
};

bool _isGenuineGoldSrcGame(GameDef d) =>
    goldSrcEngineApps.contains(d.steamApp) ||
    _goldSrcGameKeys.contains(d.key.toLowerCase()) ||
    d.onlineSource.contains('valve:goldsrc') ||
    d.onlineSource.startsWith('won2:') ||
    d.onlineSource.startsWith('xash:');

/// F9: genuine GoldSrc rows (protocol 47..48 or GoldSrc AppIDs/keys) claiming 8 or more players, 20000 at most; none for one server.
/// Never includes Source / CS2 / DayZ games even though they share the A2S query family.
List<int> playerClaims(Queries q, GameDef d, List<ServerRecord> rows, int asked) {
  if (asked < 2 || q.families.of(d)?.name != 'goldsrc') return const [];
  final goldSrcGame = _isGenuineGoldSrcGame(d);
  final l = <int>[];
  for (var i = 0; i < rows.length && l.length < playerListMax; i++) {
    final f = rows[i];
    if (f.players < fakePlayerClaim) continue;
    final isGoldSrcRow = (f.proto >= 47 && f.proto <= 48) ||
        goldSrcEngineApps.contains(f.appId) ||
        (goldSrcGame && f.proto == 0);
    if (isGoldSrcRow) l.add(i);
  }
  return l;
}

/// GoldSrc WON / crossplay / reHLDSWON rows that may expose `sv_rehldswon`, `sv_won_protocols`, and `sv_won_clients` in `rules`.
List<int> rehldsWonTargets(Queries q, GameDef d, List<ServerRecord> rows, int asked) {
  if (asked < 2 || q.families.of(d)?.name != 'goldsrc') return const [];
  final l = <int>[];
  for (var i = 0; i < rows.length && l.length < rehldsWonRuleMax; i++) {
    final f = rows[i];
    if (f.rehldsWon != null) continue;
    final wonCandidate = d.key == 'halflife_won' ||
        (f.proto >= 0 && f.proto <= 46) ||
        isRehldsWonDesc(f.desc) ||
        isRehldsWonVersion(f.version) ||
        f.desc.toLowerCase().contains('crossplay') ||
        f.name.toLowerCase().contains('crossplay');
    if (wonCandidate) l.add(i);
  }
  return l;
}

/// The follow ups over the answered [rows] of a pass that asked [asked] servers: the recheck marks mirrors in [mirrors]
/// when two answers after the pass both changed name and map; the rows come back with the listed count of F9 (the server stays, I2). An address of the recheck gets its
/// player list after it (no two kinds at once).
Future<List<ServerRecord>> listFollowUps(
  Queries q,
  GameDef d,
  List<ServerRecord> rows,
  int asked,
  MirrorNotes mirrors, {
  void Function(Seen snap)? onPlayers,
  DateTime Function()? wallNow,
  bool Function()? cancelled,
}) async {
  bool stopped() => cancelled?.call() ?? false;
  if (stopped()) return rows;
  final odd = recheckSet(rows, asked);
  final claims = playerClaims(q, d, rows, asked);
  final wonRules = rehldsWonTargets(q, d, rows, asked);
  if (odd.isEmpty && claims.isEmpty && wonRules.isEmpty) return rows;
  final env = q.env;
  final clockNow = wallNow ?? (() => DateTime.now().toUtc());
  Endpoint qep(ServerRecord f) => Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
  bool other(ServerRecord a, ServerRecord b) => a.name != b.name && a.map != b.map;
  Future<void> recheck() async {
    if (odd.isEmpty || stopped()) return;
    await env.clock.delay(recheckAfterMs);
    if (stopped()) return;
    try {
      final again = await probeList(q, d, [for (final f in odd) qep(f)], cancelled: cancelled);
      if (stopped()) return;
      final by = {for (final g in again) qep(g): g};
      // the first answer may be a whole pass old: a real server with a timer in its name may have changed its map since.
      // Only a second change 1.1 s later proves a mirror (two changes, I2; seen live on respawn.romanii.ro)
      final changed = [for (final f in odd) if (by[qep(f)] case final g? when other(g, f)) g];
      if (changed.isEmpty || stopped()) return;
      await env.clock.delay(recheckAfterMs);
      if (stopped()) return;
      final third = {for (final h in await probeList(q, d, [for (final g in changed) qep(g)], cancelled: cancelled)) qep(h): h};
      if (stopped()) return;
      for (final g in changed) {
        final h = third[qep(g)];
        if (h != null && other(h, g)) mirrors.markMirror(g.host, g.port, h.name, h.map);
      }
    } on Object {
      // a failed recheck proves nothing
    }
  }

  final rc = recheck();
  final later = {for (final f in odd) f.host};
  final out = List.of(rows);
  var running = 0, next = 0;
  final done = Completer<void>();
  void pump() {
    while (running < playerListParallel && next < claims.length) {
      if (stopped()) {
        if (running == 0 && !done.isCompleted) done.complete();
        return;
      }
      final i = claims[next++];
      running++;
      final f = rows[i];
      final ep = qep(f);
      Future<int> one() async {
        if (later.contains(f.host)) await rc;
        if (stopped()) return -1;
        await env.gate.enter(ep.host, ep.port);
        if (stopped()) return -1;
        final pkt = await a2sPlayerPacket(env, ep.host, ep.port);
        if (pkt == null || pkt.length <= 5) return -1;
        if (onPlayers != null) {
          final entries = obsParseEntries(pkt);
          final info = ObsInfo(f.name, f.map, f.players, f.max, f.bots, f.tv ? 'p' : 'd', f.proto);
          onPlayers(Seen(f.host, f.port, info, clockNow(), entries, pingMs: f.pingMs));
        }
        return pkt[5];
      }

      unawaited(one().then((n) {
        if (n >= 0) out[i] = f.copyWith(listed: n);
      }, onError: (Object _) {}).whenComplete(() {
        running--;
        if ((next >= claims.length || stopped()) && running == 0) {
          if (!done.isCompleted) done.complete();
        } else {
          pump();
        }
      }));
    }
  }

  if (claims.isEmpty) {
    done.complete();
  } else {
    pump();
  }
  await Future.wait([rc, done.future]);
  if (wonRules.isNotEmpty && !stopped()) {
    // Group by host IP so per-IP pacing stays under reHLDSWON's 3/s per-IP legacy rules cap.
    final byHost = <String, List<int>>{};
    for (final idx in wonRules) {
      (byHost[rows[idx].host] ??= []).add(idx);
    }
    final hosts = byHost.keys.toList();
    var hNext = 0;
    Future<void> worker() async {
      while (hNext < hosts.length && !stopped()) {
        final list = byHost[hosts[hNext++]]!;
        for (var j = 0; j < list.length && !stopped(); j++) {
          if (j > 0) await env.clock.delay(rehldsWonPerIpGapMs);
          if (stopped()) break;
          final idx = list[j];
          final f = out[idx];
          final ep = qep(f);
          try {
            final rw = await a2sRehldsWonInfo(env, ep.host, ep.port, tryA2s: f.proto == 48 || f.proto == 0, serverProto: f.proto);
            if (rw != null && rw.isNotEmpty) {
              final cur = out[idx];
              final recovered = cur.proto == 0 ? recoverRehldsWonProto(rw) : 0;
              out[idx] = cur.copyWith(
                proto: recovered > 0 ? recovered : cur.proto,
                version: markRehldsWonVersion(recovered > 0 ? env.catalog.goldVersion(recovered) : cur.version),
                rehldsWon: rw,
              );
            }
          } on Object {
            // unanswered rules probe leaves the row as is
          }
        }
      }
    }
    final workers = hosts.length < rehldsWonParallel ? hosts.length : rehldsWonParallel;
    await Future.wait([for (var w = 0; w < workers; w++) worker()]);
  }
  return out;
}
