/// Live tracking of the one server shown in the details band (06-server-info S13): a tick 1 s after each answer or timeout,
/// never two at once; slower when silent; the rules every 30 s; who joined when.
library;

import 'dart:async';

import '../catalog/game_def.dart';
import 'queries.dart';
import 'record.dart';
import 'transport.dart';

/// S13: the wait after a tick: 1 s; after 2 timeouts in a row 5 s, after 5 timeouts 15 s.
int trackWaitMs(int silentInRow) => silentInRow >= 5 ? 15000 : (silentInRow >= 2 ? 5000 : 1000);

/// S13: the rules (cvars) on the first tick and every 30 s.
const int trackRulesEveryMs = 30000;
bool trackRulesDue(int? lastRulesMs, int nowMs) => lastRulesMs == null || nowMs - lastRulesMs >= trackRulesEveryMs;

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

  bool _on = false;
  int silentInRow = 0;
  int? _rulesAt;
  LiveResult? last;
  Endpoint? _ep;
  Completer<void>? _wake;
  void Function()? _cancel;
  CancelToken? _tickCancel;

  /// Ticks asked (checks).
  int ticks = 0;

  bool get on => _on;
  Clock get _clock => q.env.clock;

  Future<void> start() async {
    if (_on) return;
    _on = true;
    final ep = await q.queryAddress(d, host, port, queryPort: queryPort);
    if (ep == null || !_on) {
      _on = false;
      return;
    }
    _ep = ep;
    q.env.gate.track(ep.host, ep.port);
    q.env.wire.track(ep.host, ep.port, true);
    unawaited(_loop());
  }

  void stop() {
    _on = false;
    final tc = _tickCancel;
    _tickCancel = null;
    tc?.cancel();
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
    _cancel?.call();
    _cancel = null;
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _loop() async {
    while (_on) {
      final at = _clock.nowMs();
      final rules = trackRulesDue(_rulesAt, at);
      final tickCancel = CancelToken();
      _tickCancel = tickCancel;
      final targetHost = _ep?.host ?? host;
      LiveResult res;
      try {
        res = await q.track(
          d,
          targetHost,
          port,
          queryPort: queryPort,
          rules: rules,
          cancel: tickCancel,
          onPartial: onPartial == null
              ? null
              : (partial) {
                  if (!_on || tickCancel.isCancelled) return;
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
      if (!_on || tickCancel.isCancelled) return;
      ticks++;
      final ok = res.info != null;
      if (ok) {
        silentInRow = 0;
        if (rules) {
          _rulesAt = at;
        } else if (res.rules.isEmpty && last != null) {
          res.rules = last!.rules;
        }
        times.see(res.players);
        last = res;
      } else {
        silentInRow++;
      }
      onAnswer?.call(res, ok);
      await _sleep(trackWaitMs(silentInRow));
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
