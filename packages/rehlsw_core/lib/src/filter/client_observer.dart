/// Local client-side fake-server observer (04-fake-filter P2-P6): runs bounded, cancellable
/// proof passes after a Steam/GoldSrc scan and writes proven fakes to the local [BanList].
library;

import 'dart:async';

import '../query/family.dart';
import '../query/record.dart';
import 'ban_list.dart';
import 'observer.dart';

/// Client-side caps: bounded traffic and quick cancellation on game switch or exit.
const int clientObsMaxSuspects = 30;
const int clientObsMaxFarmIps = 6;
const int clientObsMaxFarmPortsPerIp = 6;
const int clientObsMaxClockChecks = 8;
const int clientObsParallel = 8;
const int clientObsClockWaitMs = 25000;
const int clientObsCancelPollMs = 500;

/// Summary of one client observer run.
class ClientObserveResult {
  const ClientObserveResult({
    this.clonesBanned = 0,
    this.farmPortsBanned = 0,
    this.suspectsBanned = 0,
    this.clocksBanned = 0,
    this.lifted = 0,
  });

  final int clonesBanned;
  final int farmPortsBanned;
  final int suspectsBanned;
  final int clocksBanned;
  final int lifted;

  int get totalBanned => clonesBanned + farmPortsBanned + suspectsBanned + clocksBanned;
  bool get anyChange => totalBanned > 0 || lifted > 0;
}

/// Runs the local client observer passes (P5 roster clones, P4 spoofed full farms,
/// P2/P3 mirror & slot-faker checks, and selective P6 jumping-clock checks).
class ClientObserver {
  ClientObserver(
    this.env,
    this.bans, {
    DateTime Function()? wallNow,
    this.clockWaitMs = clientObsClockWaitMs,
    this.maxSuspects = clientObsMaxSuspects,
    this.maxFarmIps = clientObsMaxFarmIps,
    this.maxFarmPortsPerIp = clientObsMaxFarmPortsPerIp,
    this.maxClockChecks = clientObsMaxClockChecks,
  }) : wallNow = wallNow ?? (() => DateTime.now().toUtc());

  final QueryEnv env;
  final BanList bans;
  final DateTime Function() wallNow;
  final int clockWaitMs;
  final int maxSuspects;
  final int maxFarmIps;
  final int maxFarmPortsPerIp;
  final int maxClockChecks;

  /// Runs all client-safe observer passes over a finished scan's [rows].
  ///
  /// - [playerSnaps]: `A2S_PLAYER` snapshots already collected by `listFollowUps` (0 extra packets for P5).
  /// - [steamPlayers]: Steam Web API reported player count per `host:port` (enables P4 and strengthens P6).
  /// - [cancelled]: polled before every probe and during waits; stops promptly when true.
  /// - [onUpdated]: called whenever new bans are recorded so the UI can hide proven fakes immediately.
  Future<ClientObserveResult> run(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) async {
    bool stop() => cancelled?.call() ?? false;
    var clonesBanned = 0;
    var farmPortsBanned = 0;
    var suspectsBanned = 0;
    var clocksBanned = 0;
    var lifted = 0;
    var dirty = false;

    void notify() {
      dirty = true;
      onUpdated?.call();
    }

    // Pass A (P5): Cross-IP / cross-port roster clones (0 extra packets; covers GoldSrc + Source/CS2/TF2/DayZ).
    if (!stop() && playerSnaps.length >= 2) {
      final groups = obsCloneGroups(playerSnaps);
      final at = wallNow();
      var addedHere = 0;
      for (final (kept, clones) in groups) {
        final keptAddr = '${kept.host}:${kept.port}';
        for (final c in clones) {
          if (bans.isAllowed(c.host, c.port)) continue;
          final ev = 'same ${c.players.length}-player session as $keptAddr';
          final look = Look(c.host, c.port, cloneBan, ev, false, 1, -1, c.players.length, last: c.info);
          if (bans.record(look, at)) {
            clonesBanned++;
            addedHere++;
          }
        }
      }
      if (addedHere > 0) notify();
    }

    if (stop()) return _finish(dirty, clonesBanned, farmPortsBanned, suspectsBanned, clocksBanned, lifted);

    // Pass B (P4): Spoofed full farms (7+ servers on one IP claiming >=20/32 by query while Steam API lists <=2).
    if (steamPlayers.isNotEmpty) {
      final byIp = <String, List<(ServerRecord, int)>>{};
      for (final f in rows) {
        if (f.pingMs <= 0) continue;
        final sp = steamPlayers['${f.host}:${f.port}'] ?? steamPlayers['${f.host}:${f.queryPort}'];
        if (sp == null) continue;
        (byIp[f.host] ??= []).add((f, sp));
      }
      final farmIps = <String>[];
      for (final kv in byIp.entries) {
        if (farmIps.length >= maxFarmIps) break;
        if (bans.isBanned(kv.key, 0, game: game) || bans.isAllowed(kv.key, 0)) continue;
        final sample = [
          for (final (f, sp) in kv.value)
            (sp, ObsInfo(f.name, f.map, f.players, f.max, f.bots, f.tv ? 'p' : 'd', f.proto)),
        ];
        if (obsFarmPattern(sample)) farmIps.add(kv.key);
      }

      if (farmIps.isNotEmpty) {
        final targets = <(ServerRecord, int)>[];
        for (final ip in farmIps) {
          final candidates = [
            for (final pair in byIp[ip]!)
              if (pair.$1.players >= farmClaim && bans.due(pair.$1.host, pair.$1.port, game: game) && !bans.isAllowed(pair.$1.host, pair.$1.port)) pair,
          ]..sort((a, b) => a.$1.port.compareTo(b.$1.port));
          targets.addAll(candidates.take(maxFarmPortsPerIp));
        }
        var addedHere = 0;
        await _forEachBounded(targets, clientObsParallel, stop, (pair) async {
          final (f, sp) = pair;
          final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
          await env.gate.enter(ep.host, ep.port);
          if (stop()) return;
          final look = await obsLook(env, ep);
          if (look == null || stop()) return;
          final at = wallNow();
          if (obsFarmProof(look, steamPlayers: sp)) {
            final ev = 'farm IP; ${look.evidence}; Steam $sp';
            final bannedLook = Look(f.host, f.port, farmBan, ev, false, look.answers, look.rules, look.listed, last: look.last, players: look.players);
            if (bans.record(bannedLook, at)) {
              farmPortsBanned++;
              addedHere++;
            }
          } else {
            // Still record clean looks or mirror/slot proofs discovered during farm check.
            final before = bans.takeCounts();
            final added = bans.record(Look(f.host, f.port, look.ban, look.evidence, look.clean, look.answers, look.rules, look.listed), at);
            final after = bans.takeCounts();
            lifted += before.$2 + after.$2;
            if (added) {
              suspectsBanned++;
              addedHere++;
            }
          }
        });
        if (addedHere > 0) notify();
      }
    }

    if (stop()) return _finish(dirty, clonesBanned, farmPortsBanned, suspectsBanned, clocksBanned, lifted);

    // Pass C (P2 Mirrors + P3 Slot-Fakers): bounded second look on GoldSrc >32-slot or 31-32/32 suspects.
    final suspects = <ServerRecord>[];
    for (final f in rows) {
      if (suspects.length >= maxSuspects) break;
      if (f.pingMs <= 0 || !obsSuspect(f)) continue;
      if (bans.isAllowed(f.host, f.port) || !bans.due(f.host, f.port, game: game)) continue;
      suspects.add(f);
    }
    if (suspects.isNotEmpty) {
      var addedHere = 0;
      await _forEachBounded(suspects, clientObsParallel, stop, (f) async {
        final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
        await env.gate.enter(ep.host, ep.port);
        if (stop()) return;
        final look = await obsLook(env, ep);
        if (look == null || stop()) return;
        final at = wallNow();
        final normalized = Look(f.host, f.port, look.ban, look.evidence, look.clean, look.answers, look.rules, look.listed, last: look.last, players: look.players);
        final added = bans.record(normalized, at);
        final (_, lift) = bans.takeCounts();
        lifted += lift;
        if (added) {
          suspectsBanned++;
          addedHere++;
        } else if (lift > 0) {
          dirty = true;
        }
      });
      if (addedHere > 0 || lifted > 0) notify();
    }

    if (stop()) return _finish(dirty, clonesBanned, farmPortsBanned, suspectsBanned, clocksBanned, lifted);

    // Pass D (P6 Jumping Player Clocks): ultra-selective, only on servers that already show
    // a >=5 player count mismatch (claimed vs listed or vs Steam API) and >=5 player entries.
    final clockTargets = <(Seen, int?, int)>[];
    final qPortByKey = {for (final f in rows) '${f.host}:${f.port}': f.queryPort > 0 ? f.queryPort : f.port};
    for (final snap in playerSnaps) {
      if (clockTargets.length >= maxClockChecks) break;
      final info = snap.info;
      if (info == null || info.type == 'p' || snap.players.length < clockMin) continue;
      if (bans.isAllowed(snap.host, snap.port) || bans.isBanned(snap.host, snap.port, game: game) || !bans.due(snap.host, snap.port, game: game)) continue;
      final sp = steamPlayers['${snap.host}:${snap.port}'];
      final countGap = (info.players - snap.players.length).abs() >= clockCountGap ||
          (sp != null && (info.players - sp).abs() >= clockCountGap);
      if (!countGap) continue;
      clockTargets.add((snap, sp, qPortByKey['${snap.host}:${snap.port}'] ?? snap.port));
    }

    if (clockTargets.isNotEmpty) {
      final series = <List<Seen?>>[for (final t in clockTargets) <Seen?>[t.$1]];
      for (var round = 0; round < 2; round++) {
        if (!await _waitCancellable(clockWaitMs, stop)) break;
        await _forEachBounded(List.generate(clockTargets.length, (i) => i), clientObsParallel, stop, (idx) async {
          if (series[idx].last == null) {
            series[idx].add(null);
            return;
          }
          final snap = clockTargets[idx].$1;
          final ep = Endpoint(snap.host, clockTargets[idx].$3);
          await env.gate.enter(ep.host, ep.port);
          if (stop()) return;
          final next = await obsRoster(env, ep, wallNow);
          series[idx].add(next == null ? null : Seen(snap.host, snap.port, next.info, next.at, next.players));
        });
        if (stop()) break;
      }
      if (!stop()) {
        final at = wallNow();
        var addedHere = 0;
        for (var i = 0; i < clockTargets.length; i++) {
          final (first, sp, _) = clockTargets[i];
          final proof = obsClockProof(series[i], steamPlayers: sp);
          if (proof != null) {
            final last = series[i].last;
            final look = Look(first.host, first.port, clockBan, proof, false, 3, -1, last?.players.length ?? -1, last: last?.info);
            if (bans.record(look, at)) {
              clocksBanned++;
              addedHere++;
            }
          }
        }
        if (addedHere > 0) notify();
      }
    }

    return _finish(dirty, clonesBanned, farmPortsBanned, suspectsBanned, clocksBanned, lifted);
  }

  ClientObserveResult _finish(bool dirty, int clones, int farmPorts, int suspects, int clocks, int lifted) {
    final at = wallNow();
    bans.prune(at);
    if (dirty || clones > 0 || farmPorts > 0 || suspects > 0 || clocks > 0 || lifted > 0) {
      bans.save();
    }
    return ClientObserveResult(
      clonesBanned: clones,
      farmPortsBanned: farmPorts,
      suspectsBanned: suspects,
      clocksBanned: clocks,
      lifted: lifted,
    );
  }

  Future<bool> _waitCancellable(int totalMs, bool Function() stop) async {
    var left = totalMs;
    while (left > 0) {
      if (stop()) return false;
      final step = left > clientObsCancelPollMs ? clientObsCancelPollMs : left;
      await env.clock.delay(step);
      left -= step;
    }
    return !stop();
  }

  Future<void> _forEachBounded<T>(
    List<T> items,
    int maxParallel,
    bool Function() stop,
    Future<void> Function(T item) fn,
  ) async {
    if (items.isEmpty) return;
    var next = 0;
    final workers = items.length < maxParallel ? items.length : maxParallel;
    Future<void> worker() async {
      while (next < items.length && !stop()) {
        final item = items[next++];
        try {
          await fn(item);
        } on Object {
          // One failing probe never aborts the rest of the observer run.
        }
      }
    }

    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  }
}
