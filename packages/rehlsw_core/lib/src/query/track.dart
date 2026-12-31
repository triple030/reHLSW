/// Live tracking of the one server shown in the details band (06-server-info S13): a tick 1 s after each answer or timeout,
/// never two at once; slower when silent; the rules every 30 s; who joined when.
library;

import 'dart:async';

import '../catalog/game_def.dart';
import '../common/text.dart';
import 'q3.dart' show Q3Text, q3BotCount, usesQ3CompanionGetInfo;
import 'queries.dart';
import 'record.dart';
import 'transport.dart';

/// S13: the wait after a tick: 1 s; after 2 timeouts in a row 5 s, after 5 timeouts 15 s.
int trackWaitMs(int silentInRow) => silentInRow >= 5 ? 15000 : (silentInRow >= 2 ? 5000 : 1000);

/// S13: the rules (cvars) on the first tick and every 30 s.
const int trackRulesEveryMs = 30000;
bool trackRulesDue(int? lastRulesMs, int nowMs) => lastRulesMs == null || nowMs - lastRulesMs >= trackRulesEveryMs;

/// Minimum spacing between Call of Duty 4 status ticks (respects sv_floodprotect).
const int cod4TrackMinWaitMs = 2600;

/// S13: when each player was first seen (injected clock); players that leave are forgotten.
/// [realTime]: the protocol sends a play time of its own (A2S, GoldSrc): that one counts, nothing is estimated.
class PlayerTimes {
  PlayerTimes(this.clock, {this.realTime = false});
  final Clock clock;
  final bool realTime;
  final Map<String, int> _first = {};
  static const int maxPlayers = 512;

  /// Keys of a list: the name, a second player of the same name "name#2" (no protocol here sends a stable slot id).
  static List<String> keysOf(List<PlayerInfo> l) {
    final n = <String, int>{};
    return [
      for (final p in l)
        () {
          final c = (n[p.name] ?? 0) + 1;
          n[p.name] = c;
          return c == 1 ? p.name : '${p.name}#$c';
        }(),
    ];
  }

  void see(List<PlayerInfo> players) {
    final keys = keysOf(players).take(maxPlayers).toSet();
    _first.removeWhere((k, _) => !keys.contains(k));
    final now = clock.nowMs();
    for (final k in keys) {
      _first.putIfAbsent(k, () => now);
    }
  }

  /// Seconds connected of the player with [key] (see [keysOf]) and whether that is an estimate; null when not seen.
  (int, bool)? of(String key) {
    if (realTime) return null;
    final f = _first[key];
    return f == null ? null : ((clock.nowMs() - f) ~/ 1000, true);
  }

  int get length => _first.length;
}

class ServerTracker {
  ServerTracker(this.q, this.d, this.host, this.port, {this.queryPort = 0, this.onAnswer, this.onPartial})
      : times = PlayerTimes(q.env.clock, realTime: d.family == 'goldsrc');
  final Queries q;
  final GameDef d;
  final String host;
  final int port, queryPort;

  /// Every tick: the result (its rules kept from the last rules tick) and whether the server answered.
  void Function(LiveResult res, bool answered)? onAnswer;

  /// Progressive partial result emitted mid-tick when info or players arrive before rules finish.
  void Function(LiveResult partial)? onPartial;
  final PlayerTimes times;

  /// Maximum age of cached companion Q3 getinfo metadata before expiry.
  static const int q3InfoTtlMs = 60000;

  /// Minimum wait before re-querying companion Q3 getinfo after a roster-size mismatch.
  static const int q3InfoRequeryMinMs = 5000;

  bool _on = false;
  int _gen = 0;
  bool _rebindUdp = false;
  int silentInRow = 0;
  int? _rulesAt;
  int? _cod4InfoAt;
  int? _q3InfoUpdatedAt;
  int? _q3InfoHp;
  int? _q3InfoClients;
  String? _q3InfoMap;
  String _q3LastMap = '';
  bool _q3InfoNeedsRequery = false;
  LiveResult? last;
  Endpoint? _ep;
  UdpLink? _udp;
  Completer<void>? _wake;
  void Function()? _cancel;
  CancelToken? _tickCancel;

  /// Max consecutive non-roster answers that may carry over the previous player list.
  static const int maxPlayerCarryTicks = 2;

  /// Max elapsed time (ms) since the last fresh roster before carried-over players expire.
  static const int maxPlayerCarryMs = 15000;

  int _playerCarryStreak = 0;
  int _playersFreshAtMs = -1;
  String _playersFreshMap = '';
  String _playersFreshMode = '';

  /// Ticks asked (checks).
  int ticks = 0;

  bool get on => _on;
  Clock get _clock => q.env.clock;

  /// Clears carried-over player roster tracking (on start or stop).
  void resetPlayerCarry() {
    _playerCarryStreak = 0;
    _playersFreshAtMs = -1;
    _playersFreshMap = '';
    _playersFreshMode = '';
  }

  static String _normTrackField(String? s) => Q3Text.plain(s ?? '').trim().toLowerCase();

  /// True when [prev] and [cur] share the same map and mode (treating empty fields as unknown).
  static bool sameTrackMap(ServerRecord? prev, ServerRecord? cur) {
    final prevMap = _normTrackField(prev?.map);
    final curMap = _normTrackField(cur?.map);
    if (prevMap.isNotEmpty && curMap.isNotEmpty && prevMap != curMap) {
      return false;
    }
    final prevMode = _normTrackField(prev?.mode);
    final curMode = _normTrackField(cur?.mode);
    if (prevMode.isNotEmpty && curMode.isNotEmpty && prevMode != curMode) {
      return false;
    }
    return true;
  }

  /// True when [last]'s player list may be carried over onto [cur] at [nowMs].
  bool canCarryPlayers(LiveResult cur, int nowMs) {
    final prev = last;
    if (prev == null || prev.players.isEmpty) return false;
    if ((cur.info?.players ?? 0) <= 0) return false;
    if (_playersFreshAtMs < 0 || nowMs - _playersFreshAtMs > maxPlayerCarryMs) return false;
    if (_playerCarryStreak >= maxPlayerCarryTicks) return false;
    final curMap = _normTrackField(cur.info?.map);
    if (_playersFreshMap.isNotEmpty && curMap.isNotEmpty && _playersFreshMap != curMap) {
      return false;
    }
    final curMode = _normTrackField(cur.info?.mode);
    if (_playersFreshMode.isNotEmpty && curMode.isNotEmpty && _playersFreshMode != curMode) {
      return false;
    }
    if (!sameTrackMap(prev.info, cur.info)) return false;
    return true;
  }

  /// Bounded player carry-over for in-flight partial updates (does not advance streak).
  void applyPartialPlayerCarry(LiveResult partial, int nowMs) {
    if (!partial.playersReceived && partial.players.isEmpty && canCarryPlayers(partial, nowMs)) {
      partial.players = last!.players;
    }
  }

  /// Applies bounded player carry-over onto a completed tick [res].
  /// Returns true when [res] has a fresh roster or carried players within bounds.
  bool applyPlayerCarry(LiveResult res, int nowMs) {
    if (res.playersReceived || res.players.isNotEmpty) {
      _playerCarryStreak = 0;
      _playersFreshAtMs = nowMs;
      _playersFreshMap = _normTrackField(res.info?.map);
      _playersFreshMode = _normTrackField(res.info?.mode);
      return true;
    }
    if (canCarryPlayers(res, nowMs)) {
      res.players = last!.players;
      _playerCarryStreak++;
      return true;
    }
    _playerCarryStreak = maxPlayerCarryTicks;
    return false;
  }

  /// Clears cached companion Q3 getinfo metadata (on start, stop, or map change).
  void resetQ3InfoCache() {
    _cod4InfoAt = null;
    _q3InfoUpdatedAt = null;
    _q3InfoHp = null;
    _q3InfoClients = null;
    _q3InfoMap = null;
    _q3LastMap = '';
    _q3InfoNeedsRequery = false;
  }

  /// True when CoD4 or Quake 3 should request companion getinfo on this tick (initial populated tick, mismatch requery, or every 30 s).
  bool cod4RulesDue(int? lastRulesMs, int nowMs) {
    if (trackRulesDue(lastRulesMs, nowMs)) return true;
    if (usesQ3CompanionGetInfo(d) && (last?.players.isNotEmpty ?? false)) {
      if (_cod4InfoAt == null) return true;
      if (_q3InfoNeedsRequery && nowMs - _cod4InfoAt! >= q3InfoRequeryMinMs) {
        return true;
      }
    }
    return false;
  }

  void _clearQ3InfoValues() {
    _q3InfoHp = null;
    _q3InfoClients = null;
    _q3InfoMap = null;
    _q3InfoUpdatedAt = null;
  }

  /// Reconciles Q3 companion getinfo `g_humanplayers` onto a fresh statusResponse tick.
  void applyQ3StatusInfo(LiveResult res, {required String resolvedHost, required bool rulesRequested, required int atMs}) {
    if (d.family != 'q3' || res.infoOnlyFallback || !res.playersReceived || res.info == null) return;
    final curMap = Q3Text.plain(res.info!.map).trim().toLowerCase();
    if (curMap.isNotEmpty && _q3LastMap.isNotEmpty && curMap != _q3LastMap) {
      _clearQ3InfoValues();
      _cod4InfoAt = null;
      _q3InfoNeedsRequery = false;
    }
    if (curMap.isNotEmpty) _q3LastMap = curMap;

    var observedBots = 0;
    var connecting = 0;
    for (final p in res.players) {
      if (p.kind == PlayerKind.bot) {
        observedBots++;
      } else if (p.kind == PlayerKind.connecting) {
        connecting++;
      }
    }
    final activeClients = res.players.length - connecting;
    final nonBotRows = activeClients - observedBots;

    final infoKv = res.q3InfoKv;
    if (infoKv != null) {
      final hpRaw = sOf(infoKv, 'g_humanplayers').trim();
      final hp = hpRaw.isEmpty ? null : tryInt(hpRaw);
      final clRaw = sOf(infoKv, 'clients').trim();
      final parsedCl = clRaw.isEmpty ? null : tryInt(clRaw);
      final clValid = clRaw.isEmpty || parsedCl != null;
      final clMatches = parsedCl == null || parsedCl == activeClients || parsedCl == res.players.length;
      final mp = Q3Text.plain(sOf(infoKv, 'mapname')).trim();
      final mpLow = mp.toLowerCase();
      final mapMatches = curMap.isEmpty || mpLow.isEmpty || curMap == mpLow;
      if (hp != null && hp >= 0 && hp <= nonBotRows && clValid && clMatches && mapMatches) {
        _q3InfoHp = hp;
        _q3InfoClients = parsedCl ?? res.players.length;
        _q3InfoMap = mp.isEmpty ? null : mp;
        _q3InfoUpdatedAt = atMs;
      } else {
        _clearQ3InfoValues();
      }
      _q3InfoNeedsRequery = false;
      _cod4InfoAt = atMs;
    } else if (usesQ3CompanionGetInfo(d) && rulesRequested && res.players.isNotEmpty) {
      _cod4InfoAt = atMs;
      _q3InfoNeedsRequery = false;
    }

    if (_q3InfoHp == null) return;
    if (_q3InfoUpdatedAt == null || atMs < _q3InfoUpdatedAt! || atMs - _q3InfoUpdatedAt! >= q3InfoTtlMs) {
      _clearQ3InfoValues();
      return;
    }
    final kv = ciMap<String>();
    for (final (k, v) in res.rules) {
      kv.putIfAbsent(k, () => v);
    }
    if (sOf(kv, 'g_humanplayers').trim().isNotEmpty) return;
    if (sOf(kv, 'mapname').trim().isEmpty && res.info!.map.isNotEmpty) {
      kv['mapname'] = res.info!.map;
    }
    final rosterMatches = _q3InfoClients == null ||
        _q3InfoClients == activeClients ||
        _q3InfoClients == res.players.length;
    if (!rosterMatches) {
      _clearQ3InfoValues();
      _q3InfoNeedsRequery = true;
      return;
    }
    final bc = q3BotCount(
      kv,
      clients: activeClients,
      ping0Bots: observedBots,
      isStatus: true,
      pingMs: res.info!.pingMs,
      host: resolvedHost,
      infoHumanPlayers: _q3InfoHp,
      infoClients: _q3InfoClients,
      infoMap: _q3InfoMap,
      rawRowCount: res.players.length,
    );
    res.info = res.info!.copyWith(
      players: activeClients,
      bots: bc.bots,
      botsByServer: bc.botsByServer,
    );
  }

  void _closeUdp() {
    final u = _udp;
    _udp = null;
    u?.close();
  }

  Future<void> start() async {
    if (_on) return;
    _on = true;
    final gen = ++_gen;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_on || gen != _gen) {
      if (gen == _gen) _on = false;
      return;
    }
    _ep = ep;
    resetQ3InfoCache();
    resetPlayerCarry();
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true);
    unawaited(_loop(gen));
  }

  void stop() {
    _on = false;
    _gen++;
    _rebindUdp = false;
    resetQ3InfoCache();
    resetPlayerCarry();
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
    _closeUdp();
    final ep = _ep;
    _ep = null;
    if (ep != null) {
      q.env.gate.untrack(ep.host, ep.port);
      q.env.wire.track(ep.host, ep.port, false);
    }
    _cancel?.call();
    _cancel = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  /// Refresh: the next tick now, with the rules.
  void now() {
    _rulesAt = null;
    resetQ3InfoCache();
    if (_tickCancel == null) {
      _closeUdp();
    } else {
      _rebindUdp = true;
    }
    _cancel?.call();
    _cancel = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<UdpLink?> _prepareUdp(int gen) async {
    if (!_on || gen != _gen) return null;
    final fam = q.families.of(d);
    final ep = _ep;
    if (fam == null || !fam.usesUdp || ep == null) return null;
    if (_rebindUdp) {
      _rebindUdp = false;
      _closeUdp();
    }
    var u = _udp;
    if (u != null) {
      if (u is ReusableUdpLink) {
        final ru = u as ReusableUdpLink;
        if (!ru.isAlive) {
          u.close();
          _udp = null;
          u = null;
        } else {
          ru.drain();
        }
      }
    }
    if (u == null && _on && gen == _gen) {
      u = await q.env.net.udp(ep.host, ep.port);
      if (!_on || gen != _gen) {
        u?.close();
        return null;
      }
      _udp = u;
    }
    return u;
  }

  Future<void> _loop(int gen) async {
    while (_on && gen == _gen) {
      final at = _clock.nowMs();
      final rules = cod4RulesDue(_rulesAt, at);
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final resolvedIp = _ep?.host;
      final udp = await _prepareUdp(gen);
      if (!_on || gen != _gen || tickCancel.isCancelled) return;
      LiveResult res;
      try {
        res = await q.track(
          d,
          host,
          port,
          queryPort: queryPort,
          rules: rules,
          udp: udp,
          resolvedIp: resolvedIp,
          cancel: tickCancel,
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_on || gen != _gen || tickCancel.isCancelled) return;
                  final cb = onPartial;
                  if (cb == null) return;
                  if (partial.rules.isEmpty && last != null && last!.rules.isNotEmpty) {
                    partial.rules = last!.rules;
                  }
                  if (partial.players.isNotEmpty) {
                    times.see(partial.players);
                  }
                  cb(partial);
                },
        );
      } on Object {
        res = LiveResult();
      }
      if (identical(_tickCancel, tickCancel)) _tickCancel = null;
      if (!_on || gen != _gen || tickCancel.isCancelled) return;
      ticks++;
      final ok = res.info != null;
      if (ok) {
        silentInRow = 0;
        if (rules && !res.infoOnlyFallback) {
          _rulesAt = at;
        } else if (res.rules.isEmpty && last != null) {
          res.rules = last!.rules;
        }
        if (res.infoOnlyFallback && last != null) {
          final prevInfo = last!.info;
          final curInfo = res.info!;
          final sameMap = ServerTracker.sameTrackMap(prevInfo, curInfo);
          final carriedPlayers = applyPlayerCarry(res, at);
          if (last!.rules.isNotEmpty && (!last!.infoOnlyFallback || last!.rules.length > res.rules.length)) {
            res.rules = last!.rules;
          }
          if (prevInfo != null) {
            final keepPrevBots = sameMap &&
                (carriedPlayers || last!.players.isEmpty) &&
                curInfo.bots == 0 &&
                !curInfo.botsByServer &&
                prevInfo.bots > 0;
            final maxBots = curInfo.players < 0 ? 0 : curInfo.players;
            final nextBots = keepPrevBots ? prevInfo.bots.clamp(0, maxBots) : curInfo.bots;
            final nextExtraBots = keepPrevBots
                ? prevInfo.extraBots.clamp(0, nextBots)
                : curInfo.extraBots.clamp(0, nextBots);
            res.info = curInfo.copyWith(
              version: curInfo.version.isEmpty ? prevInfo.version : curInfo.version,
              bots: nextBots,
              extraBots: nextExtraBots,
              botsByServer: keepPrevBots ? (nextBots > 0 && prevInfo.botsByServer) : curInfo.botsByServer,
              rosterHash: sameMap && curInfo.rosterHash.isEmpty ? prevInfo.rosterHash : curInfo.rosterHash,
            );
          }
        } else {
          applyQ3StatusInfo(res, resolvedHost: resolvedIp ?? host, rulesRequested: rules, atMs: at);
          applyPlayerCarry(res, at);
        }
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
        _closeUdp();
      }
      onAnswer?.call(res, ok);
      if (!_on || gen != _gen) return;
      var wait = trackWaitMs(silentInRow);
      if (d.key == 'callofduty4' && wait < cod4TrackMinWaitMs) {
        wait = cod4TrackMinWaitMs;
      }
      if (d.family == 'q3' && ((!ok && wait < 4500) || (ok && res.infoOnlyFallback))) {
        wait = 4500;
      }
      await _sleep(wait);
    }
  }

  Future<void> _sleep(int ms) async {
    final w = _wake = Completer<void>();
    final c = _clock;
    if (c is CancellableClock) {
      final (f, cancel) = (c as CancellableClock).delayCancellable(ms);
      _cancel = cancel;
      unawaited(f.then((_) {
        if (!w.isCompleted) w.complete();
      }));
    } else {
      unawaited(c.delay(ms).then((_) {
        if (!w.isCompleted) w.complete();
      }));
    }
    await w.future;
    _cancel = null;
  }
}
