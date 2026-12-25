/// List passes (02-queries rules 9 and 10): big lists over one socket, paced per address; small lists one by one.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import 'family.dart';
import 'list_filter.dart';
import 'queries.dart';
import 'record.dart';
import 'transport.dart' show TimedBulkUdp;

/// Per address (all ports) 12 servers at once, then paced at 65 ms (~15.4/s, matching WireGate 16/s);
/// globally 400 servers per 100 ms (4,000/s) in 80-server 20 ms sub-ticks so OS UDP buffers stay healthy.
const int bulkMinList = 64, bulkFirstAtOnce = 12, bulkStepMs = 65, bulkBatch = 400, bulkRoundWaitMs = 1000;
const int bulkSubBatch = 80, bulkSubTickMs = 20;
const int bulkMaxChallenges = 2, bulkGapAfterMs = 800, singleParallel = 128, singlePerAddress = 4;
const int restBudgetMs = 6000;

/// Single probes to one address start at least this far apart (rule 89); the silent rest pass is capped at 10 s
/// (2.5 s for quick families on massive lists) and skips half-dead multi-port IPs with more than [restSilentIpCap]
/// silent ports to avoid multi-minute tails. Non-quick families (e.g. gs1/UT99) keep a wider [restAliveBudgetMaxMs] cap.
const int singleStepMs = 200,
    restBudgetMaxMs = 10000,
    restMassiveQuickBudgetMaxMs = 2500,
    restAliveBudgetMaxMs = 60000,
    restSilentIpCap = 10;
const int bulkMassiveListThreshold = 1000,
    bulkMassiveRetryPerIpCap = 6,
    bulkMassiveSilentAbortPorts = 20,
    bulkMassiveSilentAbortWaitMs = 500,
    bulkMassiveLowAnswerMinPorts = 60,
    bulkMassiveLowAnswerSamplePorts = 25,
    bulkMassiveLowAnswerMaxReplies = 2,
    bulkMassiveLowAnswerSlack = 8;

/// Later rounds ask at most [bulkDeadHostRetryCap] silent ports of an address with [bulkDeadHostMinPorts] ports or
/// more where less than a quarter answered, as long as a tenth of all asked servers answered.
const int bulkDeadHostMinPorts = 20, bulkDeadHostRetryCap = 12;
const int restPerServerMs = 2 * probeWaitMs ~/ singlePerAddress > singleStepMs ? 2 * probeWaitMs ~/ singlePerAddress : singleStepMs;

/// Families whose one answer is the whole record (the bulk pass may use it).
bool quickFamily(String name) => !const {'gs1', 'openttd', 'mc', 'tpl'}.contains(name);

/// Progress of a list pass: servers asked so far and servers that answered (kept rows).
typedef ProbeProgress = void Function(int asked, int answered);

/// A row as soon as it is known (05 L0 streaming): each answer of a list pass, or the rows of a source list.
typedef RowSink = void Function(ServerRecord row);
typedef ListSink = void Function(List<ServerRecord> rows);

/// The median of the first reply times of a pass, counted in 10 ms steps (2 s and more share the last step).
class _ReplyTimes {
  final Int32List _steps = Int32List(201);
  int _n = 0;

  void add(int ms) {
    final i = ms <= 0 ? 0 : ms ~/ 10;
    _steps[i < 200 ? i : 200]++;
    _n++;
  }

  /// The upper edge of the median step, 0 without a reply.
  int get median {
    if (_n == 0) return 0;
    var seen = 0;
    for (var i = 0; i <= 200; i++) {
      seen += _steps[i];
      if (seen * 2 >= _n) return (i + 1) * 10;
    }
    return 2010;
  }
}

class BulkResult {
  BulkResult(this.found, this.rest);
  final List<ServerRecord> found;

  /// Servers that need the single probe: silent ones on an address that answered elsewhere.
  final List<Endpoint> rest;
}

/// All servers over one socket: per address the first 12 at once, then paced at 65 ms; a second round for the silent;
/// at most 2 challenge replies per server; strangers dropped; ends [gapAfterMs] after the last send at the earliest.
/// For massive lists (> [bulkMassiveListThreshold]), endpoints in [emptyEps] on multi-port IPs (> [bulkMassiveRetryPerIpCap])
/// are not retried in later rounds, and silent multi-port IPs (>= [bulkMassiveSilentAbortPorts]) with 0 answers after the
/// initial burst + wait are aborted early in round 0. The wait is 500 ms or twice the median reply time so far,
/// [roundWaitMs] at most.
Future<BulkResult> bulkProbe(
  QueryEnv env,
  QueryFamily family,
  GameDef d,
  List<Endpoint> eps, {
  ProbeProgress? progress,
  RowSink? onRow,
  bool Function()? cancelled,
  Set<Endpoint>? emptyEps,
  int roundWaitMs = bulkRoundWaitMs,
  int? maxRounds,
  int gapAfterMs = bulkGapAfterMs,
}) async {
  bool isCancelled() => cancelled?.call() ?? false;
  if (isCancelled()) return BulkResult([], []);
  final clock = env.clock;
  final asked = <Endpoint>{};
  final want = eps.toSet();
  final wantIp = {for (final e in eps) e.host};
  final massive = eps.length > bulkMassiveListThreshold;
  final totalPerIp = <String, int>{};
  for (final e in eps) {
    totalPerIp[e.host] = (totalPerIp[e.host] ?? 0) + 1;
  }
  final abortedIps = <String>{};
  final sentCount = <String, int>{};
  final burstDoneAt = <String, int>{};
  final sampleDoneAt = <String, int>{};
  final aliveCountPerIp = <String, int>{};
  final replyTimes = _ReplyTimes();
  // a slow line gets a longer wait before an address counts as silent
  int abortWaitMs() {
    final slow = 2 * replyTimes.median;
    final ms = slow > bulkMassiveSilentAbortWaitMs ? slow : bulkMassiveSilentAbortWaitMs;
    return ms < roundWaitMs ? ms : roundWaitMs;
  }

  // few answers in the first 25 ports, or under a tenth of the ports asked once 60 are out (8 may still be on the way)
  bool lowAnswer(String host, int sent) {
    final n = aliveCountPerIp[host] ?? 0;
    return (sent >= bulkMassiveLowAnswerSamplePorts && n <= bulkMassiveLowAnswerMaxReplies) ||
        (sent >= bulkMassiveLowAnswerMinPorts && n * 10 < sent - bulkMassiveLowAnswerSlack);
  }

  final challenged = <Endpoint, int>{};
  final sentAt = <Endpoint, int>{};
  final found = <Endpoint, ServerRecord>{};
  final fallback = <Endpoint, ServerRecord>{};
  final alive = <Endpoint>{};
  final aliveIp = <String>{};
  final quick = quickFamily(family.name);
  var nIn = 0;
  var lastSend = 0;
  var stop = false;
  final udp = await env.net.bulkUdp();
  if (udp == null) return BulkResult([], []);
  final timedUdp = udp is TimedBulkUdp ? udp as TimedBulkUdp : null;
  Future<void> rxLoop() async {
    while (!stop && !isCancelled()) {
      try {
        final Uint8List b;
        final Endpoint ep;
        final int rxAt;
        if (timedUdp != null) {
          final m = await timedUdp.receiveTimed(50);
          if (m == null || stop || isCancelled()) continue;
          (b, ep, rxAt) = m;
        } else {
          final m = await udp.receive(50);
          if (m == null || stop || isCancelled()) continue;
          (b, ep) = m;
          rxAt = clock.nowMs();
        }
        if (!want.contains(ep)) {
          if (wantIp.contains(ep.host)) aliveIp.add(ep.host);
          continue;
        }
        aliveIp.add(ep.host);
        if (alive.add(ep)) {
          aliveCountPerIp[ep.host] = (aliveCountPerIp[ep.host] ?? 0) + 1;
          final at = sentAt[ep];
          if (at != null) replyTimes.add(rxAt - at);
          if (!quick) nIn++;
        }
        if (!quick || found.containsKey(ep)) continue;
        final ch = family.challengeFor(b);
        if (ch != null) {
          final n = (challenged[ep] ?? 0) + 1;
          challenged[ep] = n;
          if (n > bulkMaxChallenges) continue;
          final beforeSend = clock.nowMs();
          sentAt[ep] = beforeSend;
          if (beforeSend > lastSend) lastSend = beforeSend;
          unawaited(udp.send(ch, ep).then((_) {
            if (!stop && !isCancelled()) {
              final now = clock.nowMs();
              sentAt[ep] = now;
              if (now > lastSend) lastSend = now;
            }
          }, onError: (Object _) {}));
          continue;
        }
        final ping = rxAt - (sentAt[ep] ?? rxAt);
        var f = parseSafe(family, d, b, ep, ping < 1 ? 1 : ping);
        if (f == null) continue;
        f = family.quickFinish(env, d, f.copyWith(queryPort: ep.port));
        if (!found.containsKey(ep) && listKeeps(env.catalog, d, f)) {
          if (family.isFallbackAnswer(d, f)) {
            fallback[ep] ??= f;
          } else {
            fallback.remove(ep);
            found[ep] = f;
            nIn++;
            progress?.call(asked.length, found.length);
            onRow?.call(f);
          }
        }
      } on Object {
        if (stop) break;
      }
    }
  }
  // rule 9: a third round asks the still silent ones with the family's last requests (02 rule 5a)
  final last = quick ? family.lastProbes(d) : const <Uint8List>[];
  final totalRounds = maxRounds ?? (last.isEmpty ? 2 : 3);
  final challenges = family.mayChallenge;
  final baseProbeCount = family.probes(d).isEmpty ? 1 : family.probes(d).length;
  final round0Pk = (baseProbeCount + (challenges ? 1 : 0)).clamp(1, 24);
  final round0First = (24 ~/ round0Pk).clamp(1, 24);
  bool allIn() => nIn >= want.length;
  Future<void>? rx;
  try {
    rx = rxLoop();
    for (var round = 0; round < totalRounds && !allIn() && !isCancelled(); round++) {
      final k = <String, int>{};
      final plan = <(Endpoint, int)>[];
      // not after a round nearly nobody answered (the own line was down)
      final capDeadHosts = round > 0 && alive.length * 10 >= asked.length;
      final retried = <String, int>{};
      // round 2: the silent ones, and any challenged server whose answer to our
      // reply was lost, while it has a challenge reply left
      for (final e in round == 0
          ? eps
          : eps.where((e) {
              if (abortedIps.contains(e.host)) return false;
              final hasChallengeLeft =
                  quick && !found.containsKey(e) && (challenged[e] ?? 0) > 0 && challenged[e]! < bulkMaxChallenges;
              if (round == 2 && fallback.containsKey(e)) return true;
              if (hasChallengeLeft) return true;
              if (alive.contains(e)) return false;
              if (round >= 1 &&
                  massive &&
                  emptyEps != null &&
                  emptyEps.contains(e) &&
                  (totalPerIp[e.host] ?? 0) > bulkMassiveRetryPerIpCap) {
                return false;
              }
              return true;
            })) {
        if (capDeadHosts && !alive.contains(e)) {
          final total = totalPerIp[e.host] ?? 0;
          if (total >= bulkDeadHostMinPorts && (aliveCountPerIp[e.host] ?? 0) * 4 < total) {
            final r = retried[e.host] ?? 0;
            if (r >= bulkDeadHostRetryCap) continue;
            retried[e.host] = r + 1;
          }
        }
        final probeLen = round < 2 ? family.probesFor(d, e).length : last.length;
        final pk = ((probeLen > 0 ? probeLen : 1) + (challenges ? 1 : 0)).clamp(1, 24);
        final first = (24 ~/ pk).clamp(1, 24);
        final step = bulkStepMs * pk;
        final i = k[e.host] ?? 0;
        k[e.host] = i + 1;
        plan.add((e, i < first ? 0 : (i - first + 1) * step));
      }
      if (plan.isEmpty) continue;
      final order = List.generate(plan.length, (i) => i)
        ..sort((a, b) => plan[a].$2 != plan[b].$2 ? plan[a].$2.compareTo(plan[b].$2) : a.compareTo(b));
      final t0 = clock.nowMs();
      var pktCount = 0;

      Future<void> sendEndpoint(Endpoint ep) async {
        final probes = round < 2 ? family.probesFor(d, ep) : last;
        for (final pr in probes) {
          if (isCancelled()) return;
          await udp.send(pr, ep);
          final sentMs = clock.nowMs();
          sentAt[ep] = sentMs;
          if (sentMs > lastSend) lastSend = sentMs;
        }
        if (isCancelled()) return;
        final hostTotal = totalPerIp[ep.host] ?? 0;
        if (round == 0 && (hostTotal >= bulkMassiveLowAnswerMinPorts || (massive && hostTotal >= bulkMassiveSilentAbortPorts))) {
          final c = (sentCount[ep.host] ?? 0) + 1;
          sentCount[ep.host] = c;
          if (c == round0First) burstDoneAt[ep.host] = clock.nowMs();
          if (c == bulkMassiveLowAnswerSamplePorts) sampleDoneAt[ep.host] = clock.nowMs();
        }
        env.gate.note(ep.host, ep.port, clock.nowMs() - env.gate.gapMs + bulkGapAfterMs);
        if (asked.add(ep)) progress?.call(asked.length, found.length);
        final prev = pktCount;
        pktCount += probes.isEmpty ? 1 : probes.length;
        if (pktCount ~/ bulkSubBatch > prev ~/ bulkSubBatch) {
          var left = bulkSubTickMs;
          while (left > 0 && !isCancelled()) {
            final step = left < 50 ? left : 50;
            await clock.delay(step);
            left -= step;
          }
        } else if (pktCount ~/ 16 > prev ~/ 16) {
          // 02 rule 9a: yield one event-loop turn every 16 datagrams so incoming answers are read between bursts
          await clock.delay(0);
        }
      }

      // Check whether [host] must wait before sending more ports in round 0; returns wait deadline ms or null when clear.
      int? hostWaitDeadline(String host) {
        final hostTotal = totalPerIp[host] ?? 0;
        final sent = sentCount[host] ?? 0;
        if (massive && hostTotal >= bulkMassiveSilentAbortPorts && sent >= round0First && !aliveIp.contains(host)) {
          return (burstDoneAt[host] ?? t0) + abortWaitMs();
        }
        if (hostTotal >= bulkMassiveLowAnswerMinPorts && lowAnswer(host, sent)) {
          return (sampleDoneAt[host] ?? t0) + abortWaitMs();
        }
        return null;
      }

      final deferred = <String, Queue<(Endpoint, int)>>{};

      // Drains any deferred hosts whose wait condition cleared or expired; returns true if any packet was sent.
      Future<bool> drainDeferred() async {
        if (deferred.isEmpty || isCancelled()) return false;
        var progressed = false;
        for (final h in deferred.keys.toList()) {
          if (isCancelled()) break;
          if (abortedIps.contains(h)) {
            deferred.remove(h);
            continue;
          }
          final q = deferred[h]!;
          final deadline = hostWaitDeadline(h);
          if (deadline != null) {
            if (clock.nowMs() >= deadline) {
              abortedIps.add(h);
              deferred.remove(h);
            }
            continue;
          }
          while (q.isNotEmpty && !isCancelled()) {
            if (abortedIps.contains(h)) {
              deferred.remove(h);
              break;
            }
            final nextDeadline = hostWaitDeadline(h);
            if (nextDeadline != null) {
              if (clock.nowMs() >= nextDeadline) {
                abortedIps.add(h);
                deferred.remove(h);
              }
              break;
            }
            final (dep, dat) = q.first;
            if (t0 + dat > clock.nowMs()) break;
            q.removeFirst();
            await sendEndpoint(dep);
            progressed = true;
          }
          if (q.isEmpty) deferred.remove(h);
        }
        return progressed;
      }

      for (final i in order) {
        if (isCancelled()) break;
        final (ep, at) = plan[i];
        if (round == 0) {
          if (abortedIps.contains(ep.host)) continue;
          final existing = deferred[ep.host];
          if (existing != null) {
            final deadline = hostWaitDeadline(ep.host);
            if (deadline != null) {
              if (clock.nowMs() >= deadline) {
                abortedIps.add(ep.host);
                deferred.remove(ep.host);
              } else {
                existing.addLast((ep, at));
              }
              continue;
            }
            existing.addLast((ep, at));
            await drainDeferred();
            continue;
          }
          final deadline = hostWaitDeadline(ep.host);
          if (deadline != null) {
            if (clock.nowMs() >= deadline) {
              abortedIps.add(ep.host);
            } else {
              (deferred[ep.host] = Queue<(Endpoint, int)>()).addLast((ep, at));
            }
            continue;
          }
        }
        while (!isCancelled()) {
          if (round == 0 && deferred.isNotEmpty) {
            await drainDeferred();
            if (isCancelled()) break;
          }
          final wait = at - (clock.nowMs() - t0);
          if (wait <= 0) break;
          await clock.delay(wait < 50 ? wait : 50);
        }
        if (isCancelled()) break;
        if (round == 0 && abortedIps.contains(ep.host)) continue;
        await sendEndpoint(ep);
      }

      // Finish any round-0 deferred hosts once non-deferred hosts have been dispatched.
      while (round == 0 && deferred.isNotEmpty && !isCancelled()) {
        final progressed = await drainDeferred();
        if (deferred.isEmpty || isCancelled()) break;
        if (!progressed) {
          var minNextMs = clock.nowMs() + 50;
          for (final entry in deferred.entries) {
            final deadline = hostWaitDeadline(entry.key);
            final target = deadline ?? (t0 + entry.value.first.$2);
            if (target < minNextMs) minNextMs = target;
          }
          final left = minNextMs - clock.nowMs();
          await clock.delay(left <= 0 ? 1 : (left < 50 ? left : 50));
        }
      }
      if (isCancelled()) break;
      final end = clock.nowMs() + roundWaitMs;
      while (!allIn() && !isCancelled()) {
        final left = end - clock.nowMs();
        if (left <= 0) break;
        await clock.delay(left < 50 ? left : 50);
      }
    }
    if (!isCancelled() && gapAfterMs > 0) {
      final gapEnd = lastSend + gapAfterMs;
      while (!isCancelled()) {
        final gap = gapEnd - clock.nowMs();
        if (gap <= 0) break;
        await clock.delay(gap < 50 ? gap : 50);
      }
    }
  } finally {
    stop = true;
    try {
      await rx;
    } finally {
      udp.close();
    }
  }
  if (isCancelled()) return BulkResult(found.values.toList(), const []);
  for (final e in fallback.entries) {
    if (!found.containsKey(e.key)) {
      found[e.key] = e.value;
      progress?.call(asked.length, found.length);
      onRow?.call(e.value);
    }
  }
  final liveIp = {for (final e in alive) e.host, ...aliveIp};
  final List<Endpoint> rest;
  if (quick) {
    final activeIp = massive ? {for (final e in found.keys) e.host} : liveIp;
    final challengedUnfound = {
      for (final entry in challenged.entries)
        if (!found.containsKey(entry.key) &&
            entry.value > 0 &&
            entry.value <= bulkMaxChallenges &&
            !abortedIps.contains(entry.key.host))
          entry.key,
    };
    final silent = eps
        .where((e) =>
            !found.containsKey(e) &&
            !abortedIps.contains(e.host) &&
            (challengedUnfound.contains(e) || (!alive.contains(e) && activeIp.contains(e.host))))
        .toList();
    final silentPerIp = <String, int>{};
    for (final e in silent) {
      silentPerIp[e.host] = (silentPerIp[e.host] ?? 0) + 1;
    }
    rest = [
      for (final e in silent)
        if ((silentPerIp[e.host] ?? 0) <= restSilentIpCap) e,
    ];
  } else {
    rest = eps.where((e) => alive.contains(e) || aliveIp.contains(e.host)).toList();
  }
  return BulkResult(found.values.toList(), rest);
}

/// Probes many addresses: 64 or more of a UDP family over one socket (then the single probe for the rest, 10 s at most), else one by one,
/// 128 at a time and 4 per address.
/// [progress] hears the servers asked and answered while it runs (the second pass adds its own).
/// [found] hears each kept answer as it comes (05 L0 streaming).
Future<List<ServerRecord>> probeList(
  Queries q,
  GameDef d,
  List<Endpoint> eps, {
  ProbeProgress? progress,
  RowSink? found,
  bool Function()? cancelled,
  Set<Endpoint>? emptyEps,
}) async {
  if (cancelled?.call() ?? false) return [];
  final family = q.families.of(d);
  if (family == null) return [];
  final res = <ServerRecord>[];
  // 06 S13: a server the details band tracks is not asked again; its latest answer stands in
  if (eps.any((e) => q.env.gate.tracked(e.host, e.port))) {
    final rest = <Endpoint>[];
    for (final e in eps) {
      final t = q.env.gate.trackedAnswer(e.host, e.port);
      if (t is LiveResult && t.info != null) {
        res.add(t.info!.copyWith(queryPort: e.port));
        found?.call(res.last);
      } else {
        rest.add(e);
      }
    }
    eps = rest;
  }
  if (cancelled?.call() ?? false) return res;
  if (eps.length >= bulkMinList && family.usesUdp && family.probes(d).isNotEmpty) {
    var askedBulk = 0;
    final b = await bulkProbe(
      q.env,
      family,
      d,
      eps,
      onRow: found,
      cancelled: cancelled,
      emptyEps: emptyEps,
      progress: progress == null
          ? null
          : (a, n) {
              askedBulk = a;
              progress(a, n);
            },
    );
    res.addAll(b.found);
    if (cancelled?.call() ?? false) return res;
    if (b.rest.isEmpty) return res;
    final perIp = <String, int>{};
    for (final e in b.rest) {
      perIp[e.host] = (perIp[e.host] ?? 0) + 1;
    }
    final busiest = perIp.values.fold(0, (a, n) => n > a ? n : a);
    final extra = busiest * restPerServerMs;
    final isMassive = eps.length > bulkMassiveListThreshold;
    final cap = quickFamily(family.name)
        ? (isMassive ? restMassiveQuickBudgetMaxMs : restBudgetMaxMs)
        : restAliveBudgetMaxMs;
    final until = q.env.clock.nowMs() + (restBudgetMs + extra > cap ? cap : restBudgetMs + extra);
    final base = b.found.length;
    res.addAll(await _single(q, family, d, b.rest, until, progress == null ? null : (a, n) => progress(askedBulk, base + n), found, cancelled));
  } else {
    res.addAll(await _single(q, family, d, eps, null, progress, found, cancelled));
  }
  return res;
}

Future<List<ServerRecord>> _single(Queries q, QueryFamily family, GameDef d, List<Endpoint> eps, int? until,
    [ProbeProgress? progress, RowSink? found, bool Function()? cancelled]) async {
  bool isCancelled() => cancelled?.call() ?? false;
  final res = <ServerRecord>[];
  final total = eps.length;
  if (total == 0 || isCancelled()) return res;

  final byHost = <String, Queue<Endpoint>>{};
  final ready = Queue<String>();
  final inReady = <String>{};
  for (final ep in eps) {
    final hq = byHost.putIfAbsent(ep.host, Queue<Endpoint>.new);
    hq.addLast(ep);
    if (inReady.add(ep.host)) ready.addLast(ep.host);
  }

  final perIp = <String, int>{};
  final nextAt = <String, int>{};
  var running = 0;
  var remaining = total;
  var finished = 0;
  final done = Completer<void>();

  void finish() {
    if (!done.isCompleted) done.complete();
  }

  void pump() {
    if (isCancelled()) {
      finish();
      return;
    }
    while (running < singleParallel && ready.isNotEmpty) {
      if (isCancelled()) {
        finish();
        return;
      }
      if (until != null && q.env.clock.nowMs() >= until) {
        finished += remaining;
        remaining = 0;
        ready.clear();
        inReady.clear();
        byHost.clear();
        break;
      }
      final host = ready.removeFirst();
      inReady.remove(host);
      final hq = byHost[host];
      if (hq == null || hq.isEmpty) {
        byHost.remove(host);
        continue;
      }
      final cur = perIp[host] ?? 0;
      if (cur >= singlePerAddress) continue;

      final ep = hq.removeFirst();
      remaining--;
      final nextCur = cur + 1;
      perIp[host] = nextCur;
      if (hq.isEmpty) {
        byHost.remove(host);
      } else if (nextCur < singlePerAddress && inReady.add(host)) {
        ready.addLast(host);
      }
      running++;
      // rule 89: starts on one address 200 ms apart; rule 81: a server asked a moment ago keeps its gap
      final now = q.env.clock.nowMs();
      final at = (nextAt[host] ?? now) > now ? nextAt[host]! : now;
      nextAt[host] = at + singleStepMs;
      Future<ServerRecord?> one() async {
        if (isCancelled()) return null;
        if (at > now) await q.env.clock.delay(at - now);
        if (isCancelled()) return null;
        await q.env.gate.enter(ep.host, ep.port);
        if (isCancelled()) return null;
        return family.probe(q.env, d, ep);
      }

      unawaited(one().then((f) {
        if (f != null && !isCancelled()) {
          res.add(f);
          found?.call(f);
        }
      }, onError: (Object _) {}).whenComplete(() {
        if (!isCancelled()) {
          progress?.call(finished + 1, res.length);
        }
        running--;
        final left = (perIp[host] ?? 1) - 1;
        if (left <= 0) {
          perIp.remove(host);
        } else {
          perIp[host] = left;
        }
        finished++;
        final restQ = byHost[host];
        if (restQ != null && restQ.isNotEmpty && left < singlePerAddress && inReady.add(host)) {
          ready.addLast(host);
        }
        if (isCancelled() || finished >= total) {
          finish();
        } else {
          pump();
        }
      }));
    }
    if ((isCancelled() || finished >= total) && !done.isCompleted) finish();
  }

  pump();
  await done.future;
  return res;
}
