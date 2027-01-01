/// List passes (02-queries rules 9 and 10): big lists over one socket, paced per address; small lists one by one.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/debug_log.dart';
import '../filter/fake_rules.dart' show MirrorNotes;
import 'family.dart';
import 'gate.dart';
import 'gs1.dart' show Gamespy1Family, gs1BasicName, gs1BasicVersion;
import 'list_filter.dart';
import 'queries.dart';
import 'record.dart';
import 'transport.dart';
import 'ut2004.dart' show utRulesRequest;

/// Optional [BulkUdp] capability exposing per-socket rebind counts so concurrent passes never double-count.
abstract class BulkUdpRebinds {
  int get rebinds;
}

class _BulkGateProxy implements BulkUdp, TimedBulkUdp, ClosableBulkUdp, BulkUdpRebinds {
  _BulkGateProxy(this._inner, this._wire, this._traffic);
  final BulkUdp _inner;
  final WireGate _wire;
  final Traffic _traffic;
  bool _closed = false;

  @override
  bool get isClosed => _closed || isBulkClosed(_inner);

  @override
  int get rebinds => _inner is BulkUdpRebinds ? (_inner as BulkUdpRebinds).rebinds : 0;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    await _wire.take(to.host, to.port);
    _traffic.sent(b.length);
    return _inner.send(b, to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    final m = await _inner.receive(timeoutMs);
    if (m != null) _traffic.received(m.$1.length);
    return m;
  }

  @override
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs) async {
    final inner = _inner;
    if (inner is TimedBulkUdp) {
      final m = await (inner as TimedBulkUdp).receiveTimed(timeoutMs);
      if (m != null) _traffic.received(m.$1.length);
      return m;
    }
    final m = await _inner.receive(timeoutMs);
    if (m == null) return null;
    _traffic.received(m.$1.length);
    return (m.$1, m.$2, _wire.clock.nowMs());
  }

  @override
  void close() {
    _closed = true;
    _inner.close();
  }
}

Future<(BulkUdp?, BulkUdpRebinds?)> _openBulk(QueryEnv env) async {
  if (env.net is GatedNetwork) {
    final rawUdp = await env.raw.bulkUdp();
    if (rawUdp == null) return (null, null);
    final rebindSource = rawUdp is BulkUdpRebinds ? rawUdp as BulkUdpRebinds : null;
    return (_BulkGateProxy(rawUdp, env.wire, env.traffic), rebindSource);
  }
  final udp = await env.net.bulkUdp();
  if (udp == null) return (null, null);
  return (udp, udp is BulkUdpRebinds ? udp as BulkUdpRebinds : null);
}

class _CancelQueryEnv implements QueryEnv {
  _CancelQueryEnv(this._base, CancelToken cancel) {
    net = _CancelNetwork(_base.net, _base.clock, cancel);
    masters = _base.masters;
  }
  final QueryEnv _base;

  @override
  Catalog get catalog => _base.catalog;
  @override
  Network get raw => _base.raw;
  @override
  late final Network net;
  @override
  Clock get clock => _base.clock;
  @override
  QueryGate get gate => _base.gate;
  @override
  WireGate get wire => _base.wire;
  @override
  late final MasterGate masters;
  @override
  List<String> Function(String host) get trustedPins => _base.trustedPins;
  @override
  MirrorNotes get mirrors => _base.mirrors;
  @override
  Traffic get traffic => _base.traffic;
}

class _CancelNetwork implements Network {
  _CancelNetwork(this._inner, this._clock, this._cancel);
  final Network _inner;
  final Clock _clock;
  final CancelToken _cancel;

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    if (_cancel.isCancelled) return null;
    return _inner.resolve(host, timeoutMs);
  }

  @override
  Future<UdpLink?> udp(String host, int port) async {
    if (_cancel.isCancelled) return null;
    final link = await _inner.udp(host, port);
    if (link == null) return null;
    if (_cancel.isCancelled) {
      link.close();
      return null;
    }
    return _CancelUdp(link, _clock, _cancel);
  }

  @override
  Future<BulkUdp?> bulkUdp() async {
    if (_cancel.isCancelled) return null;
    return _inner.bulkUdp();
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    if (_cancel.isCancelled) return null;
    final link = await _inner.tcp(host, port, timeoutMs);
    if (link == null) return null;
    if (_cancel.isCancelled) {
      link.close();
      return null;
    }
    return _CancelTcp(link, _cancel);
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    if (_cancel.isCancelled) return null;
    return _inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    if (_cancel.isCancelled) return null;
    return _inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
  }
}

class _CancelUdp implements UdpLink, TimedUdpLink, LocalPortUdp, GatedUdpMetrics, ReusableUdpLink {
  _CancelUdp(this._inner, this._clock, this._cancel) {
    _unreg = _cancel.onCancel(_closeNow);
  }
  final UdpLink _inner;
  final Clock _clock;
  final CancelToken _cancel;
  void Function()? _unreg;
  bool _closed = false;

  void _closeNow() {
    if (_closed) return;
    _closed = true;
    _unreg?.call();
    _unreg = null;
    _inner.close();
  }

  @override
  int get localPort => _inner is LocalPortUdp ? (_inner as LocalPortUdp).localPort : 0;

  @override
  int get gateWaitMs => _inner is GatedUdpMetrics ? (_inner as GatedUdpMetrics).gateWaitMs : 0;

  @override
  bool get isAlive =>
      !_closed && !_cancel.isCancelled && (_inner is ReusableUdpLink ? (_inner as ReusableUdpLink).isAlive : true);

  @override
  void drain() {
    if (!_closed && _inner is ReusableUdpLink) (_inner as ReusableUdpLink).drain();
  }

  @override
  Future<void> send(List<int> b) async {
    if (_closed || _cancel.isCancelled) return;
    await _inner.send(b);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    if (_closed || _cancel.isCancelled) return null;
    return _inner.receive(timeoutMs);
  }

  @override
  Future<(Uint8List, int)?> receiveTimed(int timeoutMs) async {
    if (_closed || _cancel.isCancelled) return null;
    final inner = _inner;
    if (inner is TimedUdpLink) {
      return (inner as TimedUdpLink).receiveTimed(timeoutMs);
    }
    final b = await inner.receive(timeoutMs);
    return b == null ? null : (b, _clock.nowMs());
  }

  @override
  void close() => _closeNow();
}

class _CancelTcp implements TcpLink {
  _CancelTcp(this._inner, this._cancel) {
    _unreg = _cancel.onCancel(_closeNow);
  }
  final TcpLink _inner;
  final CancelToken _cancel;
  void Function()? _unreg;
  bool _closed = false;

  void _closeNow() {
    if (_closed) return;
    _closed = true;
    _unreg?.call();
    _unreg = null;
    _inner.close();
  }

  @override
  Future<void> write(List<int> b) async {
    if (_closed || _cancel.isCancelled) return;
    await _inner.write(b);
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    if (_closed || _cancel.isCancelled) return null;
    return _inner.read(max, timeoutMs);
  }

  @override
  void close() => _closeNow();
}

const int _maxProbeErrorLogs = 10;

/// Per address (all ports) 12 servers at once, then paced at 65 ms (~15.4/s, matching WireGate 16/s);
/// router/CGNAT-safe sub-batching: 25 packets / 20 ms (~1,000-1,250 pps) for normal and massive lists.
const int bulkMinList = 64, bulkQuickMinList = 16, bulkFirstAtOnce = 12, bulkStepMs = 65, bulkBatch = 400, bulkRoundWaitMs = 1000;
const int bulkSubBatch = 25, bulkSubTickMs = 20, bulkMassiveSubBatch = 25, bulkMassiveSubTickMs = 20;
const int bulkMaxChallenges = 2, bulkGapAfterMs = 800, singleParallel = 32, singlePerAddress = 4;
const int restBudgetMs = 6000;

/// Single probes to one address start at least this far apart (rule 89); the silent rest pass is capped at 10 s
/// (2.5 s for quick families on massive lists) and skips half-dead multi-port IPs with more than [restSilentIpCap]
/// silent ports to avoid multi-minute tails. Non-quick families (e.g. gs1/UT99) keep a wider [restAliveBudgetMaxMs] cap.
const int singleStepMs = 200,
    singleMinProbeMs = 1200,
    restBudgetMaxMs = 10000,
    restMassiveQuickBudgetMaxMs = 2500,
    restAliveBudgetMaxMs = 60000,
    restSilentIpCap = 10;
const int bulkMassiveListThreshold = 1000,
    bulkMassiveRetryPerIpCap = 6,
    bulkMassiveSilentAbortPorts = 16,
    bulkMassiveSilentAbortWaitMs = 500,
    bulkMassiveLowAnswerMinPorts = 60,
    bulkMassiveLowAnswerSamplePorts = 25,
    bulkMassiveLowAnswerMaxReplies = 2,
    bulkMassiveLowAnswerSlack = 8,
    bulkEmptyHostCap = 64;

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
  final health = env.raw is UdpHealthMetrics ? env.raw as UdpHealthMetrics : null;
  final startUnsent = health?.unsent ?? 0;
  final startRebinds = health?.rebinds ?? 0;
  var lastTickUnsent = startUnsent;
  var lastTickRebinds = startRebinds;
  final asked = <Endpoint>{};
  final want = eps.toSet();
  final wantIp = {for (final e in eps) e.host};
  final startMs = clock.nowMs();
  var roundsRun = 0;
  var socketErrors = 0;
  var loggedErrors = 0;
  var sentPkts = 0;
  var rxPkts = 0;
  var currentRound = 0;
  var lastTickAt = startMs;
  var lastTickRx = 0;
  if (DebugLog.enabled) {
    DebugLog.log('probe', 'start mode=bulk game=${d.key} count=${eps.length} uniqueIps=${wantIp.length}');
  }
  final massive = eps.length > bulkMassiveListThreshold;
  final totalPerIp = <String, int>{};
  for (final e in eps) {
    totalPerIp[e.host] = (totalPerIp[e.host] ?? 0) + 1;
  }
  final subBatch = massive ? bulkMassiveSubBatch : bulkSubBatch;
  final subTickMs = massive ? bulkMassiveSubTickMs : bulkSubTickMs;
  final cappedEmpty = <Endpoint>{};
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
  final isGs1 = family.name == 'gs1';
  final isUtEngine = isGs1 && Gamespy1Family.utEngine(d);
  final gs1BasicMeta = <Endpoint, ({String ver, String gameKey})>{};
  final gs1Rejected = <Endpoint>{};
  final utRulesMeta = <Endpoint, ({String ver, bool pw})>{};
  final utRulesSent = <Endpoint>{};
  var nIn = 0;
  var lastSend = 0;
  var stop = false;
  final (udp, rebindSource) = await _openBulk(env);
  if (udp == null) {
    if (DebugLog.enabled) {
      DebugLog.log('probe', 'socket error mode=bulk game=${d.key} detail=bulkUdp_null');
    }
    return BulkResult([], []);
  }
  int currentRebinds() => rebindSource != null ? rebindSource.rebinds : ((health?.rebinds ?? 0) - startRebinds);
  lastTickRebinds = 0;
  final timedUdp = udp is TimedBulkUdp ? udp as TimedBulkUdp : null;
  bool isAborted() => isCancelled() || isBulkClosed(udp);
  void logError(String msg) {
    if (DebugLog.enabled && loggedErrors < _maxProbeErrorLogs) {
      loggedErrors++;
      DebugLog.log('probe', msg);
    }
  }
  void maybeBulkTick() {
    if (!DebugLog.enabled) return;
    final now = clock.nowMs();
    final dt = now - lastTickAt;
    if (dt < 2000) return;
    final rateRxPps = ((rxPkts - lastTickRx) * 1000 / dt).round();
    final inFlight = asked.length > alive.length ? asked.length - alive.length : 0;
    final curUnsent = health?.unsent ?? 0;
    final curRebinds = currentRebinds();
    final dUnsent = curUnsent - lastTickUnsent;
    final dRebinds = curRebinds - lastTickRebinds;
    lastTickAt = now;
    lastTickRx = rxPkts;
    lastTickUnsent = curUnsent;
    lastTickRebinds = curRebinds;
    DebugLog.log(
      'probe',
      'tick mode=bulk game=${d.key} elapsed=${now - startMs}ms sent=$sentPkts rx=$rxPkts '
      'inFlight=$inFlight rateRxPps=$rateRxPps round=$currentRound sockErr=$socketErrors unsent=$dUnsent rebinds=$dRebinds',
    );
  }
  final multiProbe = family.probes(d).length > 1 || family.mayChallenge;
  Future<void> rxLoop() async {
    while (!stop && !isAborted()) {
      try {
        final Uint8List b;
        final Endpoint ep;
        final int rxAt;
        if (timedUdp != null) {
          final m = await timedUdp.receiveTimed(50);
          if (m == null) {
            if (stop || isAborted()) break;
            maybeBulkTick();
            continue;
          }
          if (stop || isAborted()) break;
          (b, ep, rxAt) = m;
        } else {
          final m = await udp.receive(50);
          if (m == null) {
            if (stop || isAborted()) break;
            maybeBulkTick();
            continue;
          }
          if (stop || isAborted()) break;
          (b, ep) = m;
          rxAt = clock.nowMs();
        }
        rxPkts++;
        maybeBulkTick();
        if (!want.contains(ep)) {
          if (wantIp.contains(ep.host)) aliveIp.add(ep.host);
          continue;
        }
        aliveIp.add(ep.host);
        if (alive.add(ep)) {
          aliveCountPerIp[ep.host] = (aliveCountPerIp[ep.host] ?? 0) + 1;
          final at = sentAt[ep];
          if (at != null) replyTimes.add(rxAt - at);
          if (!quick && !isGs1) nIn++;
        }
        if (isGs1) {
          // UT2004 native 0x80 rules packet: merge ServerVersion and GamePassword into found[ep].
          if (isUtEngine && b.length > 7 && b[0] == 0x80 && b[4] == 1) {
            final (ver, pw, sawPw) = Gamespy1Family.parseUtRulesMeta(b);
            if (ver.isNotEmpty || sawPw) {
              final prev = utRulesMeta[ep];
              final nextVer = ver.isNotEmpty ? ver : (prev?.ver ?? '');
              final nextPw = pw || (prev?.pw ?? false);
              utRulesMeta[ep] = (ver: nextVer, pw: nextPw);
              final cur = found[ep];
              if (cur != null) {
                final updated = cur
                    .copyWith(
                      version: cur.version.isNotEmpty ? cur.version : nextVer,
                      password: cur.password || nextPw,
                    )
                    .cleaned();
                if (updated.version != cur.version || updated.password != cur.password) {
                  found[ep] = updated;
                  onRow?.call(updated);
                }
              }
            }
            continue;
          }
          // Standard GS1 \basic\ reply (no \hostname\): cache gamever/gamename and merge into found[ep].
          if (b.isNotEmpty && b[0] == 0x5C) {
            final bName = gs1BasicName(b);
            final bVer = gs1BasicVersion(b);
            if (bName != null || bVer != null) {
              final prev = gs1BasicMeta[ep];
              final nextVer = (bVer != null && bVer.isNotEmpty) ? bVer : (prev?.ver ?? '');
              final nextKey = (bName != null && bName.isNotEmpty) ? bName : (prev?.gameKey ?? '');
              gs1BasicMeta[ep] = (ver: nextVer, gameKey: nextKey);
              final cur = found[ep];
              if (cur != null) {
                final merged = cur
                    .copyWith(
                      version: cur.version.isNotEmpty ? cur.version : nextVer,
                      gameKey: cur.gameKey.isNotEmpty ? cur.gameKey : nextKey,
                    )
                    .cleaned();
                if (!listKeeps(env.catalog, d, merged)) {
                  found.remove(ep);
                  gs1Rejected.add(ep);
                } else if (merged.version != cur.version || merged.gameKey != cur.gameKey) {
                  found[ep] = merged;
                  onRow?.call(merged);
                }
              }
              continue;
            }
          }
          if (found.containsKey(ep) || gs1Rejected.contains(ep)) continue;
          final ping = rxAt - (sentAt[ep] ?? rxAt);
          var f = parseSafe(family, d, b, ep, ping < 1 ? 1 : ping);
          if (f == null) continue;
          if (isUtEngine && b.isNotEmpty && b[0] == 0x80) {
            final um = utRulesMeta[ep];
            if (um != null) {
              f = f.copyWith(
                version: f.version.isNotEmpty ? f.version : um.ver,
                password: f.password || um.pw,
              );
            }
          } else {
            final bm = gs1BasicMeta[ep];
            if (bm != null) {
              f = f.copyWith(
                version: f.version.isNotEmpty ? f.version : bm.ver,
                gameKey: f.gameKey.isNotEmpty ? f.gameKey : bm.gameKey,
              );
            }
          }
          f = family.quickFinish(env, d, f.copyWith(queryPort: ep.port)).cleaned();
          if (listKeeps(env.catalog, d, f)) {
            found[ep] = f;
            nIn++;
            progress?.call(asked.length, found.length);
            onRow?.call(f);
            if (isUtEngine && b.isNotEmpty && b[0] == 0x80 && utRulesSent.add(ep)) {
              if (DebugLog.enabled) env.wire.noteGame(ep.host, ep.port, d.key);
              final beforeSend = clock.nowMs();
              if (beforeSend > lastSend) lastSend = beforeSend;
              unawaited(udp.send(utRulesRequest, ep).then((_) {
                if (!stop && !isAborted()) {
                  sentPkts++;
                  final now = clock.nowMs();
                  if (now > lastSend) lastSend = now;
                }
              }, onError: (Object e) {
                socketErrors++;
                logError('send error mode=bulk game=${d.key} ep=${ep.host}:${ep.port} err=$e');
              }));
            }
          } else if (gs1Rejected.add(ep)) {
            nIn++;
          }
          continue;
        }
        if (!quick || found.containsKey(ep)) continue;
        final ch = family.challengeForEndpoint(b, ep, rxAt);
        if (ch != null) {
          final n = (challenged[ep] ?? 0) + 1;
          challenged[ep] = n;
          if (n > bulkMaxChallenges) continue;
          if (DebugLog.enabled) env.wire.noteGame(ep.host, ep.port, d.key);
          final beforeSend = clock.nowMs();
          sentAt[ep] = beforeSend;
          if (beforeSend > lastSend) lastSend = beforeSend;
          unawaited(udp.send(ch, ep).then((_) {
            if (!stop && !isAborted()) {
              sentPkts++;
              final now = clock.nowMs();
              sentAt[ep] = now;
              if (now > lastSend) lastSend = now;
            }
          }, onError: (Object e) {
            socketErrors++;
            logError('send error mode=bulk game=${d.key} ep=${ep.host}:${ep.port} err=$e');
          }));
          continue;
        }
        final ping = rxAt - (sentAt[ep] ?? rxAt);
        var f = parseSafe(family, d, b, ep, ping < 1 ? 1 : ping);
        if (f == null) continue;
        f = family.quickFinish(env, d, f.copyWith(queryPort: ep.port));
        if (!found.containsKey(ep) && listKeeps(env.catalog, d, f)) {
          if (multiProbe && family.isFallbackAnswer(d, f)) {
            fallback[ep] ??= f;
          } else {
            fallback.remove(ep);
            found[ep] = f;
            nIn++;
            progress?.call(asked.length, found.length);
            onRow?.call(f);
          }
        }
      } on Object catch (e) {
        if (stop || isAborted()) break;
        socketErrors++;
        logError('rx error mode=bulk game=${d.key} err=$e');
        await clock.delay(25);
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
  var closedExternally = false;
  try {
    rx = rxLoop();
    for (var round = 0; round < totalRounds && !allIn() && !isAborted(); round++) {
      final k = <String, int>{};
      final plan = <(Endpoint, int)>[];
      // not after a round nearly nobody answered (the own line was down)
      final capDeadHosts = round > 0 && alive.length * 10 >= asked.length;
      final retried = <String, int>{};
      final emptyRound0PerIp = <String, int>{};
      // round 2: the silent ones, and any challenged server whose answer to our
      // reply was lost, while it has a challenge reply left
      for (final e in round == 0
          ? eps
          : eps.where((e) {
              if (abortedIps.contains(e.host) || cappedEmpty.contains(e)) return false;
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
        if (round == 0 && emptyEps != null && (totalPerIp[e.host] ?? 0) > bulkEmptyHostCap && emptyEps.contains(e)) {
          final ec = emptyRound0PerIp[e.host] ?? 0;
          if (ec >= bulkEmptyHostCap) {
            cappedEmpty.add(e);
            continue;
          }
          emptyRound0PerIp[e.host] = ec + 1;
        }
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
      currentRound = round;
      roundsRun++;
      final order = List.generate(plan.length, (i) => i)
        ..sort((a, b) => plan[a].$2 != plan[b].$2 ? plan[a].$2.compareTo(plan[b].$2) : a.compareTo(b));
      final t0 = clock.nowMs();
      var pktCount = 0;

      Future<void> sendEndpoint(Endpoint ep) async {
        if (round == 1 && !alive.contains(ep)) {
          family.onEndpointSilent(ep);
        }
        if (DebugLog.enabled) {
          env.wire.noteGame(ep.host, ep.port, d.key);
        }
        final probes = round < 2 ? family.probesForAt(d, ep, clock.nowMs()) : last;
        for (final pr in probes) {
          if (isAborted()) return;
          try {
            await udp.send(pr, ep);
            sentPkts++;
            maybeBulkTick();
          } on Object catch (e) {
            socketErrors++;
            logError('send error mode=bulk game=${d.key} ep=${ep.host}:${ep.port} err=$e');
            rethrow;
          }
          final sentMs = clock.nowMs();
          sentAt[ep] = sentMs;
          if (sentMs > lastSend) lastSend = sentMs;
        }
        if (isAborted()) return;
        final hostTotal = totalPerIp[ep.host] ?? 0;
        if (round == 0 && (hostTotal >= bulkMassiveLowAnswerMinPorts || hostTotal >= bulkMassiveSilentAbortPorts)) {
          final c = (sentCount[ep.host] ?? 0) + 1;
          sentCount[ep.host] = c;
          if (c == round0First) burstDoneAt[ep.host] = clock.nowMs();
          if (c == bulkMassiveLowAnswerSamplePorts) sampleDoneAt[ep.host] = clock.nowMs();
        }
        env.gate.note(ep.host, ep.port, clock.nowMs() - env.gate.gapMs + bulkGapAfterMs);
        if (asked.add(ep)) progress?.call(asked.length, found.length);
        final prev = pktCount;
        pktCount += probes.isEmpty ? 1 : probes.length;
        if (pktCount ~/ subBatch > prev ~/ subBatch) {
          var left = subTickMs;
          while (left > 0 && !isAborted()) {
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
        if (hostTotal >= bulkMassiveSilentAbortPorts &&
            sent >= round0First &&
            !aliveIp.contains(host) &&
            (alive.isNotEmpty || totalPerIp.length == 1)) {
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
        if (deferred.isEmpty || isAborted()) return false;
        var progressed = false;
        for (final h in deferred.keys.toList()) {
          if (isAborted()) break;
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
          while (q.isNotEmpty && !isAborted()) {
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
        if (isAborted()) break;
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
        while (!isAborted()) {
          if (round == 0 && deferred.isNotEmpty) {
            await drainDeferred();
            if (isAborted()) break;
          }
          final wait = at - (clock.nowMs() - t0);
          if (wait <= 0) break;
          await clock.delay(wait < 50 ? wait : 50);
        }
        if (isAborted()) break;
        if (round == 0 && abortedIps.contains(ep.host)) continue;
        await sendEndpoint(ep);
      }

      // Finish any round-0 deferred hosts once non-deferred hosts have been dispatched.
      while (round == 0 && deferred.isNotEmpty && !isAborted()) {
        final progressed = await drainDeferred();
        if (deferred.isEmpty || isAborted()) break;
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
      if (isAborted()) break;
      final end = clock.nowMs() + roundWaitMs;
      while (!allIn() && !isAborted()) {
        final left = end - clock.nowMs();
        if (left <= 0) break;
        await clock.delay(left < 50 ? left : 50);
      }
    }
    if (!isAborted() && gapAfterMs > 0) {
      final gapEnd = lastSend + gapAfterMs;
      while (!isAborted()) {
        final gap = gapEnd - clock.nowMs();
        if (gap <= 0) break;
        await clock.delay(gap < 50 ? gap : 50);
      }
    }
    closedExternally = isBulkClosed(udp);
  } finally {
    stop = true;
    try {
      await rx;
    } finally {
      udp.close();
    }
  }
  for (final e in eps) {
    if (!found.containsKey(e) && !fallback.containsKey(e)) {
      family.onEndpointSilent(e);
    }
  }
  final totalUnsent = (health?.unsent ?? 0) - startUnsent;
  final totalRebinds = currentRebinds();
  final alivePart = (!quick && !isGs1) ? ' alive=${alive.length}/${eps.length}' : '';
  if (isCancelled() || closedExternally) {
    if (DebugLog.enabled) {
      DebugLog.log(
        'probe',
        'finish mode=bulk game=${d.key} answered=${found.length}/${eps.length}$alivePart rounds=$roundsRun socketErrors=$socketErrors unsent=$totalUnsent rebinds=$totalRebinds elapsed=${clock.nowMs() - startMs}ms cancelled=true',
      );
    }
    return BulkResult(found.values.toList(), const []);
  }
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
            !cappedEmpty.contains(e) &&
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
  } else if (isGs1) {
    rest = eps.where((e) => alive.contains(e) && !found.containsKey(e) && !gs1Rejected.contains(e)).toList();
  } else {
    rest = eps.where((e) => alive.contains(e)).toList();
  }
  if (DebugLog.enabled) {
    DebugLog.log(
      'probe',
      'finish mode=bulk game=${d.key} answered=${found.length}/${eps.length}$alivePart rounds=$roundsRun socketErrors=$socketErrors unsent=$totalUnsent rebinds=$totalRebinds elapsed=${clock.nowMs() - startMs}ms rest=${rest.length}',
    );
  }
  return BulkResult(found.values.toList(), rest);
}

/// Probes many addresses: 16 or more of a quick UDP family (64 or more for non-quick UDP families) over one socket
/// (then the single probe for the rest, 10 s at most), else one by one, 32 at a time and 4 per address.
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
  bool isCancelled() => cancelled?.call() ?? false;
  if (isCancelled()) return [];
  final family = q.families.of(d);
  if (family == null) return [];
  final res = <ServerRecord>[];
  // 06 S13: a server the details band tracks is not asked again; its latest answer stands in
  if (eps.any((e) => q.env.gate.tracked(e.host, e.port))) {
    final rest = <Endpoint>[];
    for (final e in eps) {
      if (isCancelled()) return res;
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
  if (isCancelled() || eps.isEmpty) return res;
  final minBulk = quickFamily(family.name) ? bulkQuickMinList : bulkMinList;
  if (eps.length >= minBulk && family.usesUdp && family.probes(d).isNotEmpty) {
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
    if (isCancelled()) return res;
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
  final startMs = q.env.clock.nowMs();
  final health = q.env.raw is UdpHealthMetrics ? q.env.raw as UdpHealthMetrics : null;
  final startUnsent = health?.unsent ?? 0;
  final startRebinds = health?.rebinds ?? 0;
  var lastTickUnsent = startUnsent;
  var lastTickRebinds = startRebinds;
  var socketErrors = 0;
  var loggedErrors = 0;
  var sentCount = 0;
  var rxCount = 0;
  var lastTickAt = startMs;
  var lastTickRx = 0;
  if (DebugLog.enabled) {
    DebugLog.log('probe', 'start mode=single game=${d.key} count=$total uniqueIps=${byHost.length}');
  }

  final perIp = <String, int>{};
  final nextAt = <String, int>{};
  var running = 0;
  var remaining = total;
  var finished = 0;
  final done = Completer<void>();
  final masterCancel = CancelToken();
  final watchStop = CancelToken();
  final activeProbes = <CancelToken, int>{};

  void maybeSingleTick() {
    if (!DebugLog.enabled || done.isCompleted || isCancelled()) return;
    final now = q.env.clock.nowMs();
    final dt = now - lastTickAt;
    if (dt < 2000) return;
    final rateRxPps = ((rxCount - lastTickRx) * 1000 / dt).round();
    final curUnsent = health?.unsent ?? 0;
    final curRebinds = health?.rebinds ?? 0;
    final dUnsent = curUnsent - lastTickUnsent;
    final dRebinds = curRebinds - lastTickRebinds;
    lastTickAt = now;
    lastTickRx = rxCount;
    lastTickUnsent = curUnsent;
    lastTickRebinds = curRebinds;
    DebugLog.log(
      'probe',
      'tick mode=single game=${d.key} elapsed=${now - startMs}ms sent=$sentCount rx=$rxCount '
      'inFlight=$running rateRxPps=$rateRxPps round=0 sockErr=$socketErrors unsent=$dUnsent rebinds=$dRebinds',
    );
  }

  void finish() {
    if (!done.isCompleted) done.complete();
  }

  void pump() {
    if (isCancelled()) {
      masterCancel.cancel();
      finish();
      return;
    }
    while (running < singleParallel && ready.isNotEmpty) {
      if (isCancelled()) {
        masterCancel.cancel();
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
      final probeToken = CancelToken();
      final unregMaster = masterCancel.onCancel(probeToken.cancel);
      Future<ServerRecord?> one() async {
        try {
          if (isCancelled() || probeToken.isCancelled) return null;
          while (at > q.env.clock.nowMs() && !isCancelled() && !probeToken.isCancelled) {
            if (until != null && q.env.clock.nowMs() >= until) return null;
            final left = at - q.env.clock.nowMs();
            await delayCancellable(q.env.clock, left < 50 ? left : 50, probeToken);
          }
          if (isCancelled() || probeToken.isCancelled) return null;
          if (until != null && q.env.clock.nowMs() >= until) return null;
          await q.env.gate.enter(ep.host, ep.port);
          if (isCancelled() || probeToken.isCancelled) return null;
          if (until != null && q.env.clock.nowMs() >= until) return null;
          if (DebugLog.enabled) {
            q.env.wire.noteGame(ep.host, ep.port, d.key);
          }
          sentCount++;
          maybeSingleTick();
          activeProbes[probeToken] = q.env.clock.nowMs();
          return await family.probe(_CancelQueryEnv(q.env, probeToken), d, ep);
        } finally {
          activeProbes.remove(probeToken);
          unregMaster();
        }
      }

      unawaited(one().then((f) {
        if (f != null && !done.isCompleted && !isCancelled()) {
          rxCount++;
          res.add(f);
          found?.call(f);
        }
        maybeSingleTick();
      }, onError: (Object e) {
        if (done.isCompleted || isCancelled()) return;
        socketErrors++;
        if (DebugLog.enabled && loggedErrors < _maxProbeErrorLogs) {
          loggedErrors++;
          DebugLog.log('probe', 'error mode=single game=${d.key} ep=${ep.host}:${ep.port} err=$e');
        }
      }).whenComplete(() {
        if (!done.isCompleted && !isCancelled()) {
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
        if (isCancelled()) {
          masterCancel.cancel();
          finish();
        } else if (finished >= total) {
          finish();
        } else {
          pump();
        }
      }));
    }
    if ((isCancelled() || finished >= total) && !done.isCompleted) {
      if (isCancelled()) masterCancel.cancel();
      finish();
    }
  }

  Future<void> watchCancel() async {
    while (!done.isCompleted && !watchStop.isCancelled) {
      if (isCancelled()) {
        masterCancel.cancel();
        finish();
        break;
      }
      if (until != null) {
        final now = q.env.clock.nowMs();
        if (now >= until) {
          if (remaining > 0) {
            finished += remaining;
            remaining = 0;
            ready.clear();
            inReady.clear();
            byHost.clear();
          }
          for (final entry in activeProbes.entries.toList()) {
            if (now - entry.value >= singleMinProbeMs) {
              entry.key.cancel();
            }
          }
          if (running == 0 && !done.isCompleted) {
            finish();
            break;
          }
        }
      }
      await delayCancellable(q.env.clock, 50, watchStop);
    }
  }

  Future<void>? watcher;
  try {
    pump();
    if (!done.isCompleted && (cancelled != null || until != null)) {
      watcher = watchCancel();
    }
    await done.future;
  } finally {
    watchStop.cancel();
    masterCancel.cancel();
    if (watcher != null) await watcher;
  }
  if (DebugLog.enabled) {
    final totalUnsent = (health?.unsent ?? 0) - startUnsent;
    final totalRebinds = (health?.rebinds ?? 0) - startRebinds;
    DebugLog.log(
      'probe',
      'finish mode=single game=${d.key} answered=${res.length}/$total rounds=1 socketErrors=$socketErrors unsent=$totalUnsent rebinds=$totalRebinds elapsed=${q.env.clock.nowMs() - startMs}ms${isCancelled() ? ' cancelled=true' : ''}',
    );
  }
  return res;
}

/// Rate-limit-safe single-socket UDP viewport probe (1 round, 0 retries).
/// Never falls back to per-server [_single] sockets below 64 rows.
/// Paces globally (~40 tx pps, burst 8) and interleaves per IP (max [maxInFlightPerIp] in-flight
/// and at least [perIpSpacingMs] between sends to the same IP) so multi-port hosts trickle cleanly
/// without bursts or head-of-line stalls. Skips endpoints actively tracked by Details/Preview.
Future<List<ServerRecord>> viewportProbe(
  Queries q,
  GameDef d,
  List<Endpoint> eps, {
  RowSink? found,
  bool Function()? cancelled,
  int globalPps = 40,
  int globalBurst = 8,
  int perIpSpacingMs = 250,
  int maxInFlightPerIp = 2,
  int tailWaitMs = 900,
}) async {
  bool isCancelled() => cancelled?.call() ?? false;
  if (eps.isEmpty || isCancelled()) return const [];
  final family = q.families.of(d);
  if (family == null || !family.usesUdp || !quickFamily(family.name) || family.probes(d).isEmpty) {
    return const [];
  }
  final env = q.env;
  final clock = env.clock;
  final targets = <Endpoint>[];
  final want = <Endpoint>{};
  for (final ep in eps) {
    if (env.gate.tracked(ep.host, ep.port)) continue;
    if (want.add(ep)) targets.add(ep);
  }
  if (targets.isEmpty || isCancelled()) return const [];

  final startMs = clock.nowMs();
  final health = env.raw is UdpHealthMetrics ? env.raw as UdpHealthMetrics : null;
  final startUnsent = health?.unsent ?? 0;
  final startRebinds = health?.rebinds ?? 0;
  var lastTickUnsent = startUnsent;
  var lastTickRebinds = startRebinds;
  var socketErrors = 0;
  var loggedErrors = 0;
  var sentPkts = 0;
  var rxPkts = 0;
  var lastTickAt = startMs;
  var lastTickRx = 0;
  if (DebugLog.enabled) {
    final ips = <String>{for (final e in targets) e.host};
    DebugLog.log('probe', 'start mode=viewport game=${d.key} count=${targets.length} uniqueIps=${ips.length}');
  }

  final (udp, rebindSource) = await _openBulk(env);
  if (udp == null) {
    if (DebugLog.enabled) {
      DebugLog.log('probe', 'socket error mode=viewport game=${d.key} detail=bulkUdp_null');
    }
    return const [];
  }
  int currentRebinds() => rebindSource != null ? rebindSource.rebinds : ((health?.rebinds ?? 0) - startRebinds);
  lastTickRebinds = 0;
  final timedUdp = udp is TimedBulkUdp ? udp as TimedBulkUdp : null;
  bool isAborted() => isCancelled() || isBulkClosed(udp);
  void logError(String msg) {
    if (DebugLog.enabled && loggedErrors < _maxProbeErrorLogs) {
      loggedErrors++;
      DebugLog.log('probe', msg);
    }
  }

  final foundMap = <Endpoint, ServerRecord>{};
  final fallbackMap = <Endpoint, ServerRecord>{};
  final multiProbeEps = <Endpoint>{};
  final sentAt = <Endpoint, int>{};
  final challenged = <Endpoint, int>{};
  final inFlightByIp = <String, Map<Endpoint, int>>{};
  final lastSentByIp = <String, int>{};
  final queue = ListQueue<Endpoint>.from(targets);
  var lastSend = clock.nowMs();
  var stop = false;

  void releaseSlot(Endpoint ep) {
    final ipMap = inFlightByIp[ep.host];
    if (ipMap != null) {
      ipMap.remove(ep);
      if (ipMap.isEmpty) inFlightByIp.remove(ep.host);
    }
  }

  final pps = globalPps > 0 ? globalPps : 40;
  final burst = globalBurst > 0 ? globalBurst : 8;
  var tokens = burst.toDouble();
  var lastRefillMs = clock.nowMs();

  void refillTokens(int now) {
    final dt = now - lastRefillMs;
    if (dt > 0) {
      tokens = (tokens + dt * pps / 1000.0).clamp(0.0, burst.toDouble());
      lastRefillMs = now;
    }
  }

  void pruneTimedOutInFlight(int now) {
    if (inFlightByIp.isEmpty) return;
    final emptyIps = <String>[];
    inFlightByIp.forEach((ip, map) {
      map.removeWhere((_, at) => now - at >= tailWaitMs);
      if (map.isEmpty) emptyIps.add(ip);
    });
    for (final ip in emptyIps) {
      inFlightByIp.remove(ip);
    }
  }

  void maybeVpTick() {
    if (!DebugLog.enabled) return;
    final now = clock.nowMs();
    final dt = now - lastTickAt;
    if (dt < 2000) return;
    final rateRxPps = ((rxPkts - lastTickRx) * 1000 / dt).round();
    var inFlight = 0;
    for (final m in inFlightByIp.values) {
      inFlight += m.length;
    }
    final curUnsent = health?.unsent ?? 0;
    final curRebinds = currentRebinds();
    final dUnsent = curUnsent - lastTickUnsent;
    final dRebinds = curRebinds - lastTickRebinds;
    lastTickAt = now;
    lastTickRx = rxPkts;
    lastTickUnsent = curUnsent;
    lastTickRebinds = curRebinds;
    DebugLog.log(
      'probe',
      'tick mode=viewport game=${d.key} elapsed=${now - startMs}ms sent=$sentPkts rx=$rxPkts '
      'inFlight=$inFlight rateRxPps=$rateRxPps round=0 sockErr=$socketErrors unsent=$dUnsent rebinds=$dRebinds',
    );
  }

  Future<void> rxLoop() async {
    while (!stop && !isAborted()) {
      try {
        final Uint8List b;
        final Endpoint ep;
        final int rxAt;
        if (timedUdp != null) {
          final m = await timedUdp.receiveTimed(50);
          if (m == null) {
            if (stop || isAborted()) break;
            maybeVpTick();
            continue;
          }
          if (stop || isAborted()) break;
          (b, ep, rxAt) = m;
        } else {
          final m = await udp.receive(50);
          if (m == null) {
            if (stop || isAborted()) break;
            maybeVpTick();
            continue;
          }
          if (stop || isAborted()) break;
          (b, ep) = m;
          rxAt = clock.nowMs();
        }
        rxPkts++;
        maybeVpTick();
        if (!want.contains(ep) || foundMap.containsKey(ep)) continue;
        final ch = family.challengeForEndpoint(b, ep, rxAt);
        if (ch != null) {
          final n = (challenged[ep] ?? 0) + 1;
          challenged[ep] = n;
          if (n > 1) continue;
          final beforeSend = clock.nowMs();
          sentAt[ep] = beforeSend;
          lastSentByIp[ep.host] = beforeSend;
          if (beforeSend > lastSend) lastSend = beforeSend;
          final ipMap = inFlightByIp[ep.host];
          if (ipMap != null && ipMap.containsKey(ep)) {
            ipMap[ep] = beforeSend;
          }
          unawaited(udp.send(ch, ep).then((_) {
            if (!stop && !isAborted()) {
              sentPkts++;
              final now = clock.nowMs();
              sentAt[ep] = now;
              lastSentByIp[ep.host] = now;
              if (now > lastSend) lastSend = now;
            }
          }, onError: (Object e) {
            socketErrors++;
            logError('send error mode=viewport game=${d.key} ep=${ep.host}:${ep.port} err=$e');
          }));
          continue;
        }
        final ping = rxAt - (sentAt[ep] ?? rxAt);
        var f = parseSafe(family, d, b, ep, ping < 1 ? 1 : ping);
        if (f == null) continue;
        f = family.quickFinish(env, d, f.copyWith(queryPort: ep.port));
        if (!foundMap.containsKey(ep) && listKeeps(env.catalog, d, f)) {
          if (multiProbeEps.contains(ep) && family.isFallbackAnswer(d, f)) {
            fallbackMap[ep] ??= f;
          } else {
            releaseSlot(ep);
            fallbackMap.remove(ep);
            foundMap[ep] = f;
            found?.call(f);
          }
        }
      } on Object catch (e) {
        if (stop || isAborted()) break;
        socketErrors++;
        logError('rx error mode=viewport game=${d.key} err=$e');
        await clock.delay(25);
      }
    }
  }

  Future<void>? rx;
  var closedExternally = false;
  try {
    rx = rxLoop();
    var sentTotal = 0;
    while (queue.isNotEmpty && !isAborted()) {
      final now = clock.nowMs();
      refillTokens(now);
      pruneTimedOutInFlight(now);
      if (tokens < 1.0) {
        final wait = ((1.0 - tokens) * 1000.0 / pps).ceil().clamp(1, 50);
        await clock.delay(wait);
        continue;
      }
      Endpoint? picked;
      var minWaitMs = 50;
      for (final cand in queue) {
        final ip = cand.host;
        final lastIp = lastSentByIp[ip];
        final spacingLeft = lastIp == null ? 0 : perIpSpacingMs - (now - lastIp);
        final ipFlight = inFlightByIp[ip];
        final flightCount = ipFlight?.length ?? 0;
        if (spacingLeft <= 0 && flightCount < maxInFlightPerIp) {
          picked = cand;
          break;
        }
        var waitForCand = spacingLeft > 0 ? spacingLeft : 0;
        if (flightCount >= maxInFlightPerIp && ipFlight != null && ipFlight.isNotEmpty) {
          var oldest = now;
          for (final t in ipFlight.values) {
            if (t < oldest) oldest = t;
          }
          final flightLeft = tailWaitMs - (now - oldest);
          if (flightLeft > waitForCand) waitForCand = flightLeft;
        }
        if (waitForCand > 0 && waitForCand < minWaitMs) {
          minWaitMs = waitForCand;
        }
      }
      if (picked == null) {
        await clock.delay(minWaitMs.clamp(1, 50));
        continue;
      }
      queue.remove(picked);
      final probes = family.probesForAt(d, picked, now);
      if (probes.isEmpty) continue;
      if (probes.length > 1) {
        multiProbeEps.add(picked);
      }
      if (DebugLog.enabled) {
        env.wire.noteGame(picked.host, picked.port, d.key);
      }
      for (final pr in probes) {
        if (isAborted()) break;
        try {
          await udp.send(pr, picked);
          sentPkts++;
          maybeVpTick();
        } on Object catch (e) {
          socketErrors++;
          logError('send error mode=viewport game=${d.key} ep=${picked.host}:${picked.port} err=$e');
          rethrow;
        }
        final sentMs = clock.nowMs();
        sentAt[picked] = sentMs;
        lastSentByIp[picked.host] = sentMs;
        if (sentMs > lastSend) lastSend = sentMs;
        tokens = (tokens - 1.0).clamp(0.0, burst.toDouble());
      }
      if (isAborted()) break;
      if (!foundMap.containsKey(picked)) {
        (inFlightByIp[picked.host] ??= <Endpoint, int>{})[picked] = sentAt[picked] ?? clock.nowMs();
      }
      env.gate.note(picked.host, picked.port, clock.nowMs() - env.gate.gapMs + bulkGapAfterMs);
      sentTotal++;
      if (sentTotal % 4 == 0) {
        await clock.delay(0);
      }
    }
    if (!isAborted()) {
      final deadline = lastSend + tailWaitMs;
      while (foundMap.length < want.length && !isAborted()) {
        final left = deadline - clock.nowMs();
        if (left <= 0) break;
        await clock.delay(left < 50 ? left : 50);
      }
    }
    closedExternally = isBulkClosed(udp);
  } finally {
    stop = true;
    try {
      await rx;
    } finally {
      udp.close();
    }
  }
  for (final entry in fallbackMap.entries) {
    if (isCancelled()) break;
    if (!foundMap.containsKey(entry.key)) {
      foundMap[entry.key] = entry.value;
      found?.call(entry.value);
    }
  }
  if (!isCancelled() && !closedExternally) {
    for (final ep in targets) {
      if (!foundMap.containsKey(ep) && !fallbackMap.containsKey(ep)) {
        family.onEndpointSilent(ep);
      }
    }
  }
  if (DebugLog.enabled) {
    final totalUnsent = (health?.unsent ?? 0) - startUnsent;
    final totalRebinds = currentRebinds();
    DebugLog.log(
      'probe',
      'finish mode=viewport game=${d.key} answered=${foundMap.length}/${targets.length} rounds=1 socketErrors=$socketErrors unsent=$totalUnsent rebinds=$totalRebinds elapsed=${clock.nowMs() - startMs}ms${(isCancelled() || closedExternally) ? ' cancelled=true' : ''}',
    );
  }
  return foundMap.values.toList();
}
