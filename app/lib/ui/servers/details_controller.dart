import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/band_data.dart';
import '../../core/host_caps.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/session_verdicts.dart';

/// The empty Cvars panel of the band (06 S9, design band-long-name).
const String bandNoCvars = 'This server sends no cvars.';

/// True when [r] has a direct host:port endpoint (false for invite-only or hub URI rows like WARDOGS or SS14).
bool hasDirectEndpoint(ListRow r) => r.rec.host.isNotEmpty && r.rec.port > 0;

/// True when [d] only provides a player username list without scores (e.g. Luanti HTTPS API).
bool namesOnlyPlayers(GameDef? d) => d != null && d.key == 'luanti';

class _CommittedProjection {
  const _CommittedProjection({
    required this.source,
    required this.rawFiltered,
    required this.humans,
    required this.declaredBots,
    required this.hidden,
    required this.maxSlots,
    required this.acceptedMap,
    required this.variableTail,
    required this.committedAtMono,
  });

  final LiveResult source;
  final FilteredPlayers rawFiltered;
  final int humans;
  final int declaredBots;
  final int hidden;
  final int maxSlots;
  final String acceptedMap;
  final bool variableTail;
  final Duration committedAtMono;
}

class _CachedDetail {
  const _CachedDetail(
    this.live,
    this.at,
    this.times, [
    this.livePings = const <int>[],
    this.projection,
  ]);
  final LiveResult live;
  final Duration at;
  final PlayerTimes? times;
  final List<int> livePings;
  final _CommittedProjection? projection;
}

/// The server of the details band (area 06 S13): follows the selection and tracks it while the band is open and the window
/// shown: a tick 1 s after each answer (the core's [ServerTracker], through the gate), slower when silent, the rules every 30 s.
/// Nothing while [paused] says so (Auto-retry on the same server, a game started from here runs on it).
class DetailsController extends ChangeNotifier with WidgetsBindingObserver {
  DetailsController(this.model, {this.tick = const Duration(seconds: detailsTickSeconds), this.paused, this.queries = hostHasQueries}) {
    _active.add(this);
    WidgetsBinding.instance.addObserver(this);
    model.rowsTick.addListener(_onModelRowsTick);
    model.hideFakePlayersTick.addListener(_onHideFakePlayersChanged);
    model.trackingPolicyTick.addListener(_onTrackingPolicyChanged);
  }

  void _onTrackingPolicyChanged() {
    if (_disposed) return;
    final freezeCache = model.playing.isNotEmpty || model.isTrafficPaused;
    final nowMono = model.mono();
    if (freezeCache) {
      _modelCachePauseMono[model] ??= nowMono;
    } else {
      final cachePausedAt = _modelCachePauseMono[model];
      if (cachePausedAt != null) {
        _modelCachePauseMono[model] = null;
        final delta = nowMono - cachePausedAt;
        if (delta > Duration.zero) {
          final cache = _cache;
          for (final k in cache.keys.toList()) {
            final entry = cache[k]!;
            // Only shift cache entries recorded before pause started, and never past nowMono,
            // so alt-tabbed entries created while playing are never shifted into the future.
            final entryShift = entry.at <= cachePausedAt
                ? ((entry.at + delta > nowMono) ? (nowMono - entry.at) : delta)
                : Duration.zero;
            final p = entry.projection;
            final projShift = (p != null && p.committedAtMono <= cachePausedAt)
                ? ((p.committedAtMono + delta > nowMono) ? (nowMono - p.committedAtMono) : delta)
                : Duration.zero;
            if (entryShift > Duration.zero || projShift > Duration.zero) {
              cache[k] = _CachedDetail(
                entry.live,
                entry.at + entryShift,
                entry.times,
                entry.livePings,
                p == null
                    ? null
                    : _CommittedProjection(
                        source: p.source,
                        rawFiltered: p.rawFiltered,
                        humans: p.humans,
                        declaredBots: p.declaredBots,
                        hidden: p.hidden,
                        maxSlots: p.maxSlots,
                        acceptedMap: p.acceptedMap,
                        variableTail: p.variableTail,
                        committedAtMono: p.committedAtMono + projShift,
                      ),
              );
            }
          }
        }
      }
    }
    _check();
  }

  /// Freezes or resumes this controller's own filter/bridge clock strictly according to whether
  /// THIS controller is suspended (!nowWanted) for its current row, preventing alt-tabbed browsing
  /// on another server from rewinding timestamps when gameplay ends.
  void _syncPauseClock(bool nowWanted) {
    final nowMono = model.mono();
    final suspendThis = !nowWanted && row != null && _open && _shown && hasDirectEndpoint(row!);
    if (suspendThis) {
      _pauseStartedMono ??= nowMono;
      if (_bridgeUntilMono != null && _bridgePausedRemaining == null) {
        final rem = _bridgeUntilMono! - nowMono;
        _bridgePausedRemaining = rem > Duration.zero ? rem : Duration.zero;
        _bridgeTimer?.cancel();
        _bridgeTimer = null;
      }
      if (_clickGraceUntilMono != null && _clickGracePausedRemaining == null) {
        final rem = _clickGraceUntilMono! - nowMono;
        _clickGracePausedRemaining = rem > Duration.zero ? rem : Duration.zero;
        _clickGraceTimer?.cancel();
        _clickGraceTimer = null;
      }
    } else if (nowWanted) {
      final started = _pauseStartedMono;
      _pauseStartedMono = null;
      if (started != null) {
        final delta = nowMono - started;
        if (delta > Duration.zero) {
          final cp = _committedProjection;
          if (cp != null && cp.committedAtMono <= started) {
            final shift = (cp.committedAtMono + delta > nowMono) ? (nowMono - cp.committedAtMono) : delta;
            _committedProjection = _CommittedProjection(
              source: cp.source,
              rawFiltered: cp.rawFiltered,
              humans: cp.humans,
              declaredBots: cp.declaredBots,
              hidden: cp.hidden,
              maxSlots: cp.maxSlots,
              acceptedMap: cp.acceptedMap,
              variableTail: cp.variableTail,
              committedAtMono: cp.committedAtMono + shift,
            );
          }
          if (_fakeFilterLastFreshMono != null && _fakeFilterLastFreshMono! <= started) {
            final shift = (_fakeFilterLastFreshMono! + delta > nowMono)
                ? (nowMono - _fakeFilterLastFreshMono!)
                : delta;
            _fakeFilterLastFreshMono = _fakeFilterLastFreshMono! + shift;
          }
          _filterPauseOffsetMs += delta.inMilliseconds;
          if (_lastFilterNowMs >= 0) {
            final maxSafeOffset = math.max(0, nowMono.inMilliseconds - _lastFilterNowMs);
            if (_filterPauseOffsetMs > maxSafeOffset) {
              _filterPauseOffsetMs = maxSafeOffset;
            }
          }
        }
      }
      if (_bridgePausedRemaining != null) {
        final rem = _bridgePausedRemaining!;
        _bridgePausedRemaining = null;
        if (_bridgeUntilMono != null) {
          _bridgeUntilMono = nowMono + rem;
          _bridgeTimer?.cancel();
          _bridgeTimer = Timer(rem + const Duration(milliseconds: 50), _onBridgeExpired);
        }
      }
      if (_clickGracePausedRemaining != null) {
        final rem = _clickGracePausedRemaining!;
        _clickGracePausedRemaining = null;
        if (_clickGraceUntilMono != null) {
          _clickGraceUntilMono = nowMono + rem;
          _clickGraceTimer?.cancel();
          _clickGraceTimer = Timer(rem + const Duration(milliseconds: 50), _onClickGraceExpired);
          row?.startClickGrace(untilMono: _clickGraceUntilMono!);
        }
      }
      final curRow = row;
      if (curRow != null) {
        model.syncSessionVerdictToRow(curRow);
      }
    }
  }

  void _onHideFakePlayersChanged() {
    if (_disposed) return;
    final r = row;
    var occChanged = false;
    if (!model.hideFakePlayers) {
      occChanged = _clearBridge(clearRowVote: true);
      if (_clearClickGrace(expired: false, targetRow: r)) {
        occChanged = true;
      }
      _clearLastCalm();
      _clearPreProofHold(resetEpisode: true);
    }
    final curLive = _filteredEffectiveSource ?? live;
    if (r != null && curLive != null) {
      _filtered = _projectFilteredPlayers(_rawFiltered, r, game, curLive);
    }
    if (occChanged && r != null) {
      model.rowTouched(r, occupancyChanged: true);
    }
    _notify();
  }

  void _onModelRowsTick() {
    if (_disposed) return;
    final r = row;
    if (r == null || !model.isWardogsRow(r)) return;
    final cur = r.rec;
    final prev = live?.info;
    final raw = cur.raw;
    final nextRules = <(String, String)>[
      if (raw != null)
        for (final kv in raw.entries)
          if (kv.key != 'wardogs_sky' && kv.key.trim().isNotEmpty && kv.value.trim().isNotEmpty) (kv.key, kv.value),
    ];
    final prevRules = live?.rules ?? const <(String, String)>[];
    var rulesChanged = false;
    if (nextRules.isNotEmpty) {
      if (prevRules.length != nextRules.length) {
        rulesChanged = true;
      } else {
        for (var i = 0; i < nextRules.length; i++) {
          if (prevRules[i].$1 != nextRules[i].$1 || prevRules[i].$2 != nextRules[i].$2) {
            rulesChanged = true;
            break;
          }
        }
      }
    }
    final changed = prev == null ||
        prev.map != cur.map ||
        prev.players != cur.players ||
        prev.max != cur.max ||
        prev.queue != cur.queue ||
        prev.password != cur.password ||
        prev.joinCode != cur.joinCode ||
        rulesChanged;
    if (!changed) return;
    final res = LiveResult()
      ..info = cur
      ..rules = nextRules.isNotEmpty ? nextRules : List<(String, String)>.of(live?.rules ?? const <(String, String)>[]);
    live = res;
    _setFilteredPlayers(r, game, res, commit: false);
    answered = true;
    tried = true;
    _cachePut(r.key, res);
    _notify();
  }

  static final Set<DetailsController> _active = <DetailsController>{};
  static final Expando<LinkedHashMap<String, _CachedDetail>> _modelCaches = Expando<LinkedHashMap<String, _CachedDetail>>();
  static final Expando<Duration> _modelCachePauseMono = Expando<Duration>();

  static LinkedHashMap<String, _CachedDetail> _cacheFor(ServersModel m) =>
      _modelCaches[m] ??= LinkedHashMap<String, _CachedDetail>();

  /// Delivers an external live result (e.g. Auto-retry) to the shared cache and every active controller for [r.key].
  static void deliverExternal(ServersModel model, ListRow r, LiveResult res) {
    if (res.info != null) {
      final cache = _cacheFor(model);
      final prev = cache[r.key];
      final nextPings = <int>[...?prev?.livePings, if (res.info!.pingMs > 0) res.info!.pingMs];
      if (nextPings.length > 200) {
        nextPings.removeRange(0, nextPings.length - 200);
      }
      cache.remove(r.key);
      cache[r.key] = _CachedDetail(res, model.mono(), prev?.times, nextPings);
      while (cache.length > liveCacheCapacity) {
        cache.remove(cache.keys.first);
      }
    }
    for (final c in _active.toList()) {
      if (!c._disposed && identical(c.model, model) && c.row?.key == r.key && c.row != null) {
        c.took(c.row!, res);
      }
    }
  }

  final ServersModel model;

  /// The host sends queries of its own ([hostHasQueries]). A page does not: its rows come out of a feed.
  final bool queries;

  /// Ticks of a network without tracking (tests).
  final Duration tick;

  /// True: no query for this row now.
  final bool Function(ListRow row)? paused;
  ListRow? row;
  LiveResult? live;
  bool answered = false;

  /// The first query of the shown row has ended, answered or not (06 S9b); until then the tables say nothing.
  bool tried = false;

  /// Number of live query misses recorded for the currently selected row (reset on answer or row change).
  int misses = 0;
  bool asking = false;
  bool _polling = false;
  int _ticks = 0;
  Timer? _timer;
  Timer? _pauseTimer;
  Timer? _slowTimer;
  bool _slowPending = false;
  int _trackerSilentInRow = 0;
  int _trackerTicks = 0;
  Duration? _playersFreshAtMono;
  int _partialCarryStreak = 0;
  int _syntheticPlayersStreak = 0;
  int? _initialListedPlayers;
  bool _syntheticBannedThisRow = false;
  bool _reused = false;
  bool _resolvingCarrier = false;
  bool _carrierResolved = false;
  int _carrierGen = 0;
  bool _open = false;
  bool _shown = true;
  bool _disposed = false;
  ServerTracker? _tracker;
  PlayerTimes? _cachedTimes;
  final List<int> _livePings = <int>[];
  final FakePlayerFilter _fakeFilter = FakePlayerFilter();
  FilteredPlayers _rawFiltered = const FilteredPlayers(<PlayerInfo>[]);
  FilteredPlayers _filtered = const FilteredPlayers(<PlayerInfo>[]);
  LiveResult? _filteredLive;
  LiveResult? _filteredEffectiveSource;
  LiveResult? _lastValidFilterSource;
  _CommittedProjection? _committedProjection;
  bool _restoredFromCache = false;
  int _fakeFilterCommittedTicks = 0;
  Duration? _fakeFilterLastFreshMono;
  Timer? _checkingTimer;
  int _committedTrackerGen = 0;
  int _committedTickSeq = 0;
  int _minSeenRawPlayers = -1;
  int _maxSeenRawPlayers = -1;
  String _rawPlayersMap = '';
  bool _lastWanted = false;
  Duration? _pauseStartedMono;
  Duration? _bridgePausedRemaining;
  int _filterPauseOffsetMs = 0;
  int _lastFilterNowMs = -1;

  // Calm map-change / play-time-restart bridge: holds the last proven calm display up to 9s while
  // FakePlayerFilter cleanly re-proves from scratch on the new map.
  static const Duration _mapBridgeDuration = Duration(seconds: 9);
  List<PlayerInfo> _lastCalmVisible = const <PlayerInfo>[];
  int _lastCalmHidden = 0;
  int _lastCalmHumans = 0;
  int _lastCalmMaxSlots = 0;
  String _lastCalmMap = '';
  Duration? _bridgeUntilMono;
  List<PlayerInfo> _bridgeVisible = const <PlayerInfo>[];
  int _bridgeHidden = 0;
  int _bridgeCalmHumans = 0;
  int _bridgeMaxSlots = 0;
  bool _bridgeSawReset = false;
  Timer? _bridgeTimer;

  // Bounded presentational pre-proof hold: holds the initial player list calmly for at most 3.0s
  // on ordinary uncorroborated churn, or up to 6.0s from original hold start when strong A2S
  // pre-proof evidence (ghost events, pending split confirmation, or two-clock suspicion) is present.
  static const Duration _preProofHoldBaseDuration = Duration(seconds: 3);
  static const Duration _preProofHoldExtendedDuration = Duration(seconds: 6);
  List<PlayerInfo>? _preProofHoldPlayers;
  int? _preProofHoldCount;
  Duration? _preProofHoldStartedMono;
  Duration? _preProofHoldUntilMono;
  bool _preProofHoldUsedInEpisode = false;
  int _preProofNeutralReleaseGen = 0;
  Timer? _preProofHoldTimer;
  List<PlayerInfo> _lastShownPreProofPlayers = const <PlayerInfo>[];
  int _lastShownPreProofCount = 0;

  // Bounded 8-second click grace: keeps backend/session verified human count calm on click
  // while live verification confirms, preventing 7 -> 31 -> 7 twitching without extending vx.
  static const Duration clickGraceDuration = Duration(seconds: 8);
  Duration? _clickGraceUntilMono;
  Duration? _clickGracePausedRemaining;
  int _clickGraceMaxSlots = 0;
  Timer? _clickGraceTimer;

  // Dedicated 2-tick consecutive ordinary map-change tracker (decoupled from 8s click grace).
  String _ordinaryMapBase = '';
  String _ordinaryMapPending = '';
  int _ordinaryMapPendingTicks = 0;

  bool _isClickGraceActive(Duration nowMono) {
    if (_clickGraceUntilMono == null || !model.hideFakePlayers || !queries) {
      return false;
    }
    if (_clickGracePausedRemaining != null) {
      return true;
    }
    return nowMono < _clickGraceUntilMono! && _wanted;
  }

  /// True while the bounded 8-second click grace is actively holding verified counts during confirmation.
  bool get isClickGraceActive => _isClickGraceActive(model.mono());

  void _startClickGrace(ListRow r, Duration nowMono) {
    if (_clickGraceUntilMono != null || !model.hideFakePlayers || !queries) {
      return;
    }
    final sv = model.sessionVerdicts.get(model.sessionVerdictKeyOf(r), nowMono);
    final hasSessionPositive = sv != null && sv.outcome == SessionVerdictOutcome.positive && sv.humans != null;
    final hasFreshFeed = r.hasFreshBackendHumans;
    if (!hasFreshFeed && !hasSessionPositive) {
      return;
    }
    final until = nowMono + clickGraceDuration;
    _clickGraceUntilMono = until;
    _clickGracePausedRemaining = null;
    _clickGraceMaxSlots = r.rec.max;
    r.startClickGrace(untilMono: until);
    _clickGraceTimer?.cancel();
    if (!_wanted) {
      _clickGracePausedRemaining = clickGraceDuration;
      _clickGraceTimer = null;
    } else {
      _clickGraceTimer = Timer(clickGraceDuration + const Duration(milliseconds: 50), _onClickGraceExpired);
    }
  }

  bool _clearClickGrace({bool expired = false, ListRow? targetRow}) {
    _clickGraceTimer?.cancel();
    _clickGraceTimer = null;
    _clickGracePausedRemaining = null;
    final hadGrace = _clickGraceUntilMono != null;
    _clickGraceUntilMono = null;
    _clickGraceMaxSlots = 0;
    final r = targetRow ?? row;
    if (r != null && hadGrace) {
      return r.clearClickGrace(expired: expired);
    }
    return false;
  }

  void _onClickGraceExpired() {
    _clickGraceTimer = null;
    if (_disposed || _clickGraceUntilMono == null) {
      return;
    }
    final r = row;
    final occChanged = _clearClickGrace(expired: true, targetRow: r);
    final src = _filteredEffectiveSource ?? live;
    if (r != null && src != null) {
      _filtered = _projectFilteredPlayers(_rawFiltered, r, game, src);
    }
    if (occChanged && r != null) {
      model.rowTouched(r, occupancyChanged: true);
    }
    _notify();
  }

  static const Duration _checkingFreshTtl = Duration(seconds: 12);

  /// Monotonic counter incremented when a pre-proof hold expires without proof so UI fades
  /// missing held rows neutrally without claiming fake players.
  int get preProofNeutralReleaseGen => _preProofNeutralReleaseGen;

  /// True while a strictly presentational bounded pre-proof churn hold snapshot is active.
  bool get isPreProofHolding {
    final until = _preProofHoldUntilMono;
    if (_preProofHoldPlayers == null ||
        until == null ||
        !model.hideFakePlayers ||
        !answered ||
        !_wanted ||
        !_filtered.checking ||
        _filtered.filtering ||
        _filtered.bridging ||
        _filtered.hidden > 0) {
      return false;
    }
    return model.mono() < until;
  }

  /// Held pre-proof display player count (read-only presentational override, never mutates ListRow occupancy
  /// or overrides an authoritative backend/session occupancy verdict).
  int? get preProofHeldCount {
    if (!isPreProofHolding) return null;
    final r = row;
    if (r != null && r.hasBackendOrSessionOverride) return null;
    return _preProofHoldCount;
  }

  void _clearPreProofHold({required bool resetEpisode}) {
    _preProofHoldTimer?.cancel();
    _preProofHoldTimer = null;
    _preProofHoldPlayers = null;
    _preProofHoldCount = null;
    _preProofHoldStartedMono = null;
    _preProofHoldUntilMono = null;
    if (resetEpisode) {
      _preProofHoldUsedInEpisode = false;
      _lastShownPreProofPlayers = const <PlayerInfo>[];
      _lastShownPreProofCount = 0;
    }
  }

  void _expirePreProofHold() {
    if (_preProofHoldPlayers == null) {
      return;
    }
    _preProofNeutralReleaseGen++;
    _clearPreProofHold(resetEpisode: false);
  }

  void _onPreProofHoldExpired() {
    _preProofHoldTimer = null;
    if (_disposed || _preProofHoldPlayers == null) {
      return;
    }
    _expirePreProofHold();
    _notify();
  }

  void _updateHeldRowsInPlace(List<PlayerInfo> current) {
    final held = _preProofHoldPlayers;
    if (held == null || held.isEmpty || current.isEmpty) {
      return;
    }
    final curCounts = <String, int>{};
    final curByName = <String, PlayerInfo>{};
    for (final p in current) {
      final nm = p.name.trim();
      if (nm.isEmpty) continue;
      curCounts[nm] = (curCounts[nm] ?? 0) + 1;
      curByName[nm] = p;
    }
    final heldCounts = <String, int>{};
    for (final p in held) {
      final nm = p.name.trim();
      if (nm.isEmpty) continue;
      heldCounts[nm] = (heldCounts[nm] ?? 0) + 1;
    }
    for (var i = 0; i < held.length; i++) {
      final nm = held[i].name.trim();
      if (nm.isNotEmpty && heldCounts[nm] == 1 && curCounts[nm] == 1) {
        held[i] = curByName[nm]!;
      }
    }
  }

  void _syncPreProofHold(
    ListRow r,
    GameDef? d,
    LiveResult res,
    FilteredPlayers rawView, {
    required bool acceptedFresh,
  }) {
    final family = d?.family ?? '';
    final gameKey = d?.key ?? r.rec.gameKey;
    final infoPlayers = res.info?.players ?? res.players.length;
    final eligibleBase = model.hideFakePlayers &&
        FakePlayerFilter.supportsA2s(family, gameKey) &&
        _wanted &&
        answered &&
        r.online &&
        res.playersReceived &&
        !res.infoOnlyFallback &&
        !res.playersTruncated &&
        res.players.isNotEmpty &&
        infoPlayers > 0 &&
        !(r.rec.tv || (res.info?.tv ?? false)) &&
        !_isBridgeActive(model.mono());

    if (!eligibleBase || rawView.hidden > 0 || rawView.filtering || _filtered.bridging) {
      _clearPreProofHold(resetEpisode: true);
      if (!eligibleBase || rawView.hidden > 0 || rawView.filtering) {
        _lastShownPreProofPlayers = const <PlayerInfo>[];
        _lastShownPreProofCount = 0;
      }
      return;
    }

    if (!acceptedFresh) {
      if (_preProofHoldPlayers != null &&
          _preProofHoldUntilMono != null &&
          model.mono() >= _preProofHoldUntilMono!) {
        _expirePreProofHold();
      }
      return;
    }

    final nowMono = model.mono();
    final hasChurn = _fakeFilter.hasPreProofChurnEvidence;
    if (!_filtered.checking || !hasChurn) {
      if (_preProofHoldPlayers != null) {
        _expirePreProofHold();
      }
      _clearPreProofHold(resetEpisode: true);
      if (res.players.length >= infoPlayers) {
        _lastShownPreProofPlayers = List<PlayerInfo>.unmodifiable(res.players);
        _lastShownPreProofCount = infoPlayers;
      }
      return;
    }

    final targetDuration = _fakeFilter.hasStrongPreProofEvidence
        ? _preProofHoldExtendedDuration
        : _preProofHoldBaseDuration;

    if (_preProofHoldPlayers != null) {
      final started = _preProofHoldStartedMono;
      if (started != null) {
        final extendedUntil = started + targetDuration;
        if (_preProofHoldUntilMono == null || extendedUntil > _preProofHoldUntilMono!) {
          _preProofHoldUntilMono = extendedUntil;
          final rem = extendedUntil - nowMono;
          _preProofHoldTimer?.cancel();
          _preProofHoldTimer = rem > Duration.zero ? Timer(rem, _onPreProofHoldExpired) : null;
        }
      }
      if (_preProofHoldUntilMono == null || nowMono >= _preProofHoldUntilMono!) {
        _expirePreProofHold();
        return;
      }
      _updateHeldRowsInPlace(res.players);
      return;
    }

    if (_preProofHoldUsedInEpisode) {
      return;
    }

    final seedPlayers = _lastShownPreProofPlayers.isNotEmpty ? _lastShownPreProofPlayers : res.players;
    final seedCount = _lastShownPreProofPlayers.isNotEmpty ? _lastShownPreProofCount : infoPlayers;
    _preProofHoldPlayers = List<PlayerInfo>.of(seedPlayers);
    _preProofHoldCount = seedCount;
    _preProofHoldStartedMono = nowMono;
    _preProofHoldUntilMono = nowMono + targetDuration;
    _preProofHoldUsedInEpisode = true;
    _preProofHoldTimer?.cancel();
    _preProofHoldTimer = Timer(targetDuration, _onPreProofHoldExpired);
    if (_lastShownPreProofPlayers.isNotEmpty) {
      _updateHeldRowsInPlace(res.players);
    }
  }

  void _cancelCheckingTimer() {
    _checkingTimer?.cancel();
    _checkingTimer = null;
  }

  void _syncCheckingTimer(bool checking) {
    if (!checking || _disposed) {
      _cancelCheckingTimer();
      return;
    }
    final lastFresh = _fakeFilterLastFreshMono;
    if (lastFresh == null) {
      _cancelCheckingTimer();
      return;
    }
    final rem = _checkingFreshTtl - (model.mono() - lastFresh);
    _cancelCheckingTimer();
    if (rem <= Duration.zero) {
      return;
    }
    _checkingTimer = Timer(rem + const Duration(milliseconds: 50), () {
      _checkingTimer = null;
      if (_disposed) return;
      final r = row;
      final src = _filteredEffectiveSource ?? live;
      if (r != null && src != null && _filtered.checking) {
        _filtered = _projectFilteredPlayers(_rawFiltered, r, game, src);
        _notify();
      }
    });
  }

  void _dropCheckingIfNeeded() {
    _cancelCheckingTimer();
    final clearChecking = _filtered.checking ||
        _filtered.phase == VerificationPhase.checking ||
        _filtered.phase == VerificationPhase.filtering;
    if (clearChecking && !_filtered.bridging) {
      final nextPhase = switch (_filtered.phase) {
        VerificationPhase.checking => VerificationPhase.idle,
        VerificationPhase.filtering => VerificationPhase.stable,
        _ => _filtered.phase,
      };
      _filtered = FilteredPlayers(
        _filtered.visible,
        hidden: _filtered.hidden,
        detected: _filtered.detected,
        hiddenIndices: _filtered.hiddenIndices,
        filtering: _filtered.filtering,
        checking: false,
        phase: nextPhase,
        provisionalHidden: _filtered.provisionalHidden,
        mapSpoofing: _filtered.mapSpoofing,
        rotatingMaps: _filtered.rotatingMaps,
        variableFakeCount: _filtered.variableFakeCount,
        hiddenMin: _filtered.hiddenMin,
        hiddenMax: _filtered.hiddenMax,
      );
    }
  }

  bool _isBridgeActive(Duration nowMono) {
    if (_bridgeUntilMono == null || !model.hideFakePlayers || !answered) {
      return false;
    }
    if (_bridgePausedRemaining != null) {
      return true;
    }
    return nowMono < _bridgeUntilMono! && _wanted;
  }

  void _startBridge(Duration nowMono, {required int maxSlots, bool sawReset = false}) {
    if (_bridgeUntilMono != null) {
      if (sawReset) {
        _bridgeSawReset = true;
      }
      return;
    }
    if (!model.hideFakePlayers || _lastCalmHidden <= 0) {
      return;
    }
    if (maxSlots <= 0 || (_lastCalmMaxSlots > 0 && maxSlots != _lastCalmMaxSlots)) {
      return;
    }
    final until = nowMono + _mapBridgeDuration;
    _bridgeUntilMono = until;
    _bridgePausedRemaining = null;
    _bridgeVisible = _lastCalmVisible;
    _bridgeHidden = _lastCalmHidden;
    _bridgeCalmHumans = _lastCalmHumans;
    _bridgeMaxSlots = _lastCalmMaxSlots > 0 ? _lastCalmMaxSlots : maxSlots;
    _bridgeSawReset = sawReset;
    _bridgeTimer?.cancel();
    if (!_wanted) {
      _bridgePausedRemaining = _mapBridgeDuration;
      _bridgeTimer = null;
    } else {
      _bridgeTimer = Timer(_mapBridgeDuration + const Duration(milliseconds: 50), _onBridgeExpired);
    }
  }

  /// Projects a bridge hidden count that keeps list occupancy aligned with [_bridgeCalmHumans]
  /// even when the new map reports a different raw total than the previous map.
  int _bridgeHiddenFor(ListRow r, ServerRecord? info) {
    final rec = info ?? r.rec;
    final base = serverOccupancy(rec);
    final declaredBots = (base.bots - rec.extraBots).clamp(0, base.bots);
    final rawHumansAndFakes = (base.total - declaredBots).clamp(0, base.total);
    if (rawHumansAndFakes <= _bridgeCalmHumans) {
      return 0;
    }
    return rawHumansAndFakes - _bridgeCalmHumans;
  }

  void _onBridgeExpired() {
    _bridgeTimer = null;
    if (_disposed || _bridgeUntilMono == null) {
      return;
    }
    final r = row;
    var occChanged = _clearBridge(clearRowVote: true, targetRow: r);
    _clearLastCalm();
    final src = _filteredEffectiveSource ?? live;
    if (r != null && src != null) {
      if (_rawFiltered.hidden > 0) {
        if (!_fakeFilter.rapidMapMode) {
          _lastCalmVisible = List<PlayerInfo>.unmodifiable(_rawFiltered.visible);
          _lastCalmHidden = _rawFiltered.hidden;
          _lastCalmHumans = _rawFiltered.visible.where((p) => p.kind == PlayerKind.human).length;
          _lastCalmMaxSlots = src.info?.max ?? r.rec.max;
          _lastCalmMap = (src.info?.map ?? r.rec.map).trim().toLowerCase();
        }
        if (_publishLiveOverlay(r, src, acceptedFreshCommit: true, trackMapChange: false)) {
          occChanged = true;
        }
      }
      _filtered = _projectFilteredPlayers(_rawFiltered, r, game, src);
    }
    if (occChanged && r != null) {
      model.rowTouched(r, occupancyChanged: true);
    }
    _notify();
  }

  bool _clearBridge({bool clearRowVote = false, ListRow? targetRow, bool deferTrack = false}) {
    _bridgeTimer?.cancel();
    _bridgeTimer = null;
    _bridgePausedRemaining = null;
    final hadBridge = _bridgeUntilMono != null;
    _bridgeUntilMono = null;
    _bridgeVisible = const <PlayerInfo>[];
    _bridgeHidden = 0;
    _bridgeCalmHumans = 0;
    _bridgeMaxSlots = 0;
    _bridgeSawReset = false;
    if (clearRowVote && hadBridge) {
      final r = targetRow ?? row;
      if (r != null) {
        final changed = r.clearLiveHiddenFakes(source: this, nowMono: model.mono());
        if (!deferTrack) {
          model.trackLiveOverlayRow(r);
        }
        return changed;
      }
    }
    return false;
  }

  void _clearLastCalm() {
    _lastCalmVisible = const <PlayerInfo>[];
    _lastCalmHidden = 0;
    _lastCalmHumans = 0;
    _lastCalmMaxSlots = 0;
    _lastCalmMap = '';
  }

  static bool _sameFilterScope(LiveResult a, LiveResult b) =>
      (a.info?.map.trim().toLowerCase() ?? '') == (b.info?.map.trim().toLowerCase() ?? '') &&
      (a.info?.max ?? 0) == (b.info?.max ?? 0);

  static bool _samePlayerList(List<PlayerInfo> a, List<PlayerInfo> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final pa = a[i];
      final pb = b[i];
      if (pa.name != pb.name || pa.score != pb.score || pa.ping != pb.ping || pa.kind != pb.kind) {
        return false;
      }
    }
    return true;
  }

  /// Read-only snapshot of known A2S ghost names on the currently tracked server (for variable-tail fade-out).
  Set<String> get knownGhostNames => _fakeFilter.knownGhostNames;

  /// Raw player list that matches [filteredPlayers.hiddenIndices] 1:1.
  List<PlayerInfo> get filteredRawPlayers {
    final curLive = live;
    if (curLive == null) {
      return const <PlayerInfo>[];
    }
    if (!identical(curLive, _filteredLive)) {
      return curLive.players;
    }
    if (_filtered.bridging && _isBridgeActive(model.mono())) {
      return _bridgeVisible;
    }
    if (model.hideFakePlayers && isPreProofHolding) {
      return List<PlayerInfo>.unmodifiable(_preProofHoldPlayers!);
    }
    return (_filteredEffectiveSource ?? curLive).players;
  }

  /// True when an INFO-only observation without a matching carried player list must not overwrite
  /// the active displayed player list or fade baseline during verification, hold, or proven filtering.
  bool _shouldGuardInfoOnlySource(LiveResult incoming) {
    if (incoming.playersReceived) return false;
    final src = _lastValidFilterSource;
    if (src == null || src.players.isEmpty) return false;
    final pPlayers = incoming.info?.players ?? 0;
    if (pPlayers <= 0) return false;
    final srcMax = src.info?.max ?? 0;
    final pMax = incoming.info?.max ?? 0;
    if (pMax > 0 && srcMax > 0 && pMax != srcMax) return false;
    final activeVerify = isPreProofHolding ||
        _filtered.checking ||
        _rawFiltered.filtering ||
        _preProofHoldPlayers != null;
    if (!activeVerify) return false;
    final lastFresh = _fakeFilterLastFreshMono;
    if (lastFresh == null) return false;
    final age = model.mono() - lastFresh;
    final maxAge = isPreProofHolding
        ? _preProofHoldExtendedDuration
        : (_filtered.checking ? _checkingFreshTtl : ListRow.liveHiddenFakesTtl);
    if (age < Duration.zero || age > maxAge) return false;
    return incoming.players.isEmpty ||
        !_sameFilterScope(src, incoming) ||
        !_samePlayerList(src.players, incoming.players);
  }

  /// Filtered player list for the currently selected server.
  FilteredPlayers get filteredPlayers {
    final curLive = live;
    if (curLive == null) {
      if (model.hideFakePlayers && queries && _wanted && _isClickGraceActive(model.mono())) {
        return const FilteredPlayers(<PlayerInfo>[], checking: true, phase: VerificationPhase.checking);
      }
      return const FilteredPlayers(<PlayerInfo>[]);
    }
    if (!identical(curLive, _filteredLive)) {
      final r = row;
      if (r == null) {
        return FilteredPlayers(curLive.players);
      }
      final raw = _filterPlayersOf(r, game, curLive, commit: false);
      return _projectFilteredPlayers(raw, r, game, curLive, scheduleTimer: false);
    }
    if (_filtered.bridging) {
      if (!_isBridgeActive(model.mono())) {
        return _projectFilteredPlayers(_rawFiltered, row!, game, _filteredEffectiveSource ?? curLive, scheduleTimer: false);
      }
      return _filtered;
    }
    if (!model.hideFakePlayers) {
      return _filtered;
    }
    if (isPreProofHolding) {
      return FilteredPlayers(
        List<PlayerInfo>.unmodifiable(_preProofHoldPlayers!),
        checking: true,
        phase: VerificationPhase.checking,
        mapSpoofing: _filtered.mapSpoofing,
        rotatingMaps: _filtered.rotatingMaps,
      );
    }
    if (_filtered.checking) {
      final lastFresh = _fakeFilterLastFreshMono;
      final stale = lastFresh == null || (model.mono() - lastFresh) > _checkingFreshTtl;
      if (!_wanted || !answered || stale) {
        return FilteredPlayers(
          _filtered.visible,
          hidden: _filtered.hidden,
          detected: _filtered.detected,
          hiddenIndices: _filtered.hiddenIndices,
          filtering: _filtered.filtering,
          checking: false,
          mapSpoofing: _filtered.mapSpoofing,
          rotatingMaps: _filtered.rotatingMaps,
          variableFakeCount: _filtered.variableFakeCount,
          hiddenMin: _filtered.hiddenMin,
          hiddenMax: _filtered.hiddenMax,
        );
      }
    }
    return _filtered;
  }

  void _clearFilteredPlayers({bool clearRowBridgeVote = false, ListRow? prevRow, bool deferTrack = false}) {
    _cancelCheckingTimer();
    _clearBridge(clearRowVote: clearRowBridgeVote, targetRow: prevRow, deferTrack: deferTrack);
    _clearClickGrace(expired: false, targetRow: prevRow);
    final cleanTarget = prevRow ?? row;
    cleanTarget?.setLiveClean(active: false, source: this);
    _clearLastCalm();
    _clearPreProofHold(resetEpisode: true);
    _lastShownPreProofPlayers = const <PlayerInfo>[];
    _lastShownPreProofCount = 0;
    _rawFiltered = const FilteredPlayers(<PlayerInfo>[]);
    _filtered = const FilteredPlayers(<PlayerInfo>[]);
    _filteredLive = null;
    _filteredEffectiveSource = null;
    _lastValidFilterSource = null;
    _committedProjection = null;
    _restoredFromCache = false;
    _fakeFilterCommittedTicks = 0;
    _fakeFilterLastFreshMono = null;
    _minSeenRawPlayers = -1;
    _maxSeenRawPlayers = -1;
    _rawPlayersMap = '';
  }

  bool _computeChecking(FilteredPlayers rawView, ListRow r, GameDef? d, LiveResult res) {
    if (!model.hideFakePlayers || !queries || !answered || !_wanted) {
      return false;
    }
    if (rawView.phase == VerificationPhase.filtering) {
      return true;
    }
    // Never show Checking players... when fake players are already identified and stable.
    if (rawView.hidden > 0) {
      return false;
    }
    final family = d?.family ?? '';
    final gameKey = d?.key ?? r.rec.gameKey;
    if (!FakePlayerFilter.supports(family, gameKey)) {
      return false;
    }
    if (r.rec.tv || (res.info?.tv ?? false)) {
      return false;
    }
    if (!res.playersReceived || res.infoOnlyFallback || res.playersTruncated || res.players.isEmpty) {
      return false;
    }
    if (FakePlayerFilter.supportsA2s(family, gameKey) &&
        classifyLiveA2sPlayers(res, max: res.info?.max ?? r.rec.max) == A2sPlayerState.privacySummary) {
      return false;
    }
    final lastFresh = _fakeFilterLastFreshMono;
    if (lastFresh == null) {
      return false;
    }
    final age = model.mono() - lastFresh;
    if (age < Duration.zero || age > _checkingFreshTtl) {
      return false;
    }
    if (rawView.checking || rawView.phase == VerificationPhase.checking) {
      return true;
    }
    if (_isClickGraceActive(model.mono()) && rawView.hidden == 0 && rawView.phase != VerificationPhase.clean) {
      return true;
    }
    final legacyExtra = r.backendLegacyExtraBotsAt(model.mono());
    return (r.rec.extraBots > 0 || legacyExtra > 0) && rawView.hidden == 0 && _fakeFilterCommittedTicks < 6;
  }

  FilteredPlayers _projectFilteredPlayers(
    FilteredPlayers rawView,
    ListRow r,
    GameDef? d,
    LiveResult res, {
    bool scheduleTimer = true,
  }) {
    if (!model.hideFakePlayers) {
      if (scheduleTimer) _cancelCheckingTimer();
      return FilteredPlayers(
        res.players,
        hidden: 0,
        detected: rawView.hidden,
        hiddenIndices: rawView.hiddenIndices,
        filtering: rawView.filtering,
        checking: false,
        phase: rawView.phase,
        mapSpoofing: rawView.mapSpoofing,
        rotatingMaps: rawView.rotatingMaps,
        variableFakeCount: rawView.variableFakeCount,
        hiddenMin: rawView.hiddenMin,
        hiddenMax: rawView.hiddenMax,
      );
    }
    if (_isBridgeActive(model.mono())) {
      if (scheduleTimer) _cancelCheckingTimer();
      return FilteredPlayers(
        _bridgeVisible,
        hidden: 0,
        detected: 0,
        hiddenIndices: const <int>{},
        filtering: true,
        checking: true,
        bridging: true,
        phase: VerificationPhase.checking,
        mapSpoofing: rawView.mapSpoofing,
        rotatingMaps: rawView.rotatingMaps,
      );
    }
    if (rawView.hidden > 0) {
      final fresh = _fakeFilterLastFreshMono != null &&
          (model.mono() - _fakeFilterLastFreshMono!) < _checkingFreshTtl;
      final stillFiltering = rawView.phase == VerificationPhase.filtering && _wanted && answered && fresh;
      if (scheduleTimer) _syncCheckingTimer(stillFiltering);
      final nextPhase = rawView.phase == VerificationPhase.filtering
          ? (stillFiltering ? VerificationPhase.filtering : VerificationPhase.stable)
          : rawView.phase;
      return FilteredPlayers(
        rawView.visible,
        hidden: rawView.hidden,
        detected: rawView.hidden,
        hiddenIndices: rawView.hiddenIndices,
        filtering: rawView.filtering,
        checking: stillFiltering,
        phase: nextPhase,
        provisionalHidden: rawView.provisionalHidden,
        mapSpoofing: rawView.mapSpoofing,
        rotatingMaps: rawView.rotatingMaps,
        variableFakeCount: rawView.variableFakeCount,
        hiddenMin: rawView.hiddenMin,
        hiddenMax: rawView.hiddenMax,
      );
    }
    final checking = _computeChecking(rawView, r, d, res);
    if (scheduleTimer) _syncCheckingTimer(checking);
    final nextPhase = checking
        ? VerificationPhase.checking
        : (rawView.phase == VerificationPhase.checking ? VerificationPhase.idle : rawView.phase);
    if (!checking && !rawView.checking && nextPhase == rawView.phase) {
      return rawView;
    }
    return FilteredPlayers(
      rawView.visible,
      hidden: 0,
      detected: 0,
      hiddenIndices: const <int>{},
      filtering: rawView.filtering,
      checking: checking,
      phase: nextPhase,
      provisionalHidden: rawView.provisionalHidden,
      mapSpoofing: rawView.mapSpoofing,
      rotatingMaps: rawView.rotatingMaps,
      variableFakeCount: rawView.variableFakeCount,
      hiddenMin: rawView.hiddenMin,
      hiddenMax: rawView.hiddenMax,
    );
  }

  void _refreshProjectedPlayers(ListRow r, GameDef? d, LiveResult res) {
    _filtered = _projectFilteredPlayers(_rawFiltered, r, d, _filteredEffectiveSource ?? res);
  }

  bool _setFilteredPlayers(ListRow r, GameDef? d, LiveResult? res, {required bool commit}) {
    _filteredLive = res;
    if (res == null) {
      _rawFiltered = const FilteredPlayers(<PlayerInfo>[]);
      _filtered = const FilteredPlayers(<PlayerInfo>[]);
      _filteredEffectiveSource = null;
      return false;
    }
    final validSource = res.playersReceived && !res.infoOnlyFallback && !res.playersTruncated;
    if (validSource) {
      final rawView = _filterPlayersOf(r, d, res, commit: commit);
      final supportsFilter = FakePlayerFilter.supports(d?.family ?? '', d?.key ?? r.rec.gameKey);
      final validFresh = commit &&
          queries &&
          !identical(res, _lastValidFilterSource) &&
          (!supportsFilter || _fakeFilter.lastCommitPacketValid);
      final acceptedFresh = validFresh && (!supportsFilter || _fakeFilter.lastCommitAccepted);
      if (validFresh) {
        final nowMono = model.mono();
        _fakeFilterCommittedTicks++;
        _fakeFilterLastFreshMono = nowMono;
      }
      if (acceptedFresh) {
        final nowMono = model.mono();
        final infoPlayers = res.info?.players ?? res.players.length;
        final infoMax = res.info?.max ?? r.rec.max;
        final infoMap = (res.info?.map ?? r.rec.map).trim().toLowerCase();
        if (infoPlayers > 0 && !_fakeFilter.lastCommitMapPending) {
          if (_rawPlayersMap.isEmpty || _rawPlayersMap == infoMap) {
            _rawPlayersMap = infoMap;
            if (_minSeenRawPlayers < 0 || infoPlayers < _minSeenRawPlayers) {
              _minSeenRawPlayers = infoPlayers;
            }
            if (infoPlayers > _maxSeenRawPlayers) {
              _maxSeenRawPlayers = infoPlayers;
            }
          } else {
            _rawPlayersMap = infoMap;
            _minSeenRawPlayers = infoPlayers;
            _maxSeenRawPlayers = infoPlayers;
          }
        }
        final mapDiffersFromCalm = !_fakeFilter.rapidMapMode &&
            !_fakeFilter.a2sMapSpoofingDetected &&
            !_fakeFilter.lastCommitMapPending &&
            _lastCalmHidden > 0 &&
            _lastCalmMap.isNotEmpty &&
            infoMap.isNotEmpty &&
            infoMap != _lastCalmMap &&
            (infoMax == 0 || infoMax == _lastCalmMaxSlots);
        if (res.players.isEmpty || infoPlayers == 0) {
          _clearBridge();
          _clearLastCalm();
          _committedProjection = null;
          _restoredFromCache = false;
        } else if (_bridgeUntilMono != null && infoMax > 0 && _bridgeMaxSlots > 0 && infoMax != _bridgeMaxSlots) {
          _clearBridge();
          _clearLastCalm();
          _committedProjection = null;
          _restoredFromCache = false;
        } else if (_fakeFilter.lastCommitResetReason != FakeFilterResetReason.none) {
          if (model.hideFakePlayers) {
            _startBridge(nowMono, maxSlots: infoMax, sawReset: true);
          } else {
            _clearBridge();
            _clearLastCalm();
          }
          _committedProjection = null;
          _restoredFromCache = false;
        } else if (_bridgeUntilMono != null && nowMono >= _bridgeUntilMono! && _bridgePausedRemaining == null) {
          _clearBridge();
          _clearLastCalm();
          _restoredFromCache = false;
          if (rawView.hidden > 0 && !_fakeFilter.rapidMapMode) {
            _lastCalmVisible = List<PlayerInfo>.unmodifiable(rawView.visible);
            _lastCalmHidden = rawView.hidden;
            _lastCalmHumans = rawView.visible.where((p) => p.kind == PlayerKind.human).length;
            _lastCalmMaxSlots = infoMax;
            if (!_fakeFilter.lastCommitMapPending) {
              _lastCalmMap = _fakeFilter.acceptedMap.isNotEmpty ? _fakeFilter.acceptedMap : infoMap;
            }
          }
        } else if (_bridgeUntilMono != null && mapDiffersFromCalm && !_bridgeSawReset) {
          // Still on tick 1 of the new map (flicker guard before 2-tick reset): keep bridging without
          // letting stale old-map ghost names cancel the bridge early.
        } else if (_bridgeUntilMono == null && _restoredFromCache && rawView.hidden == 0 && _lastCalmHidden > 0 && model.hideFakePlayers) {
          // Reselected from a cached filtered snapshot: hold calm cached list briefly while fresh filter re-proves.
          _restoredFromCache = false;
          _startBridge(nowMono, maxSlots: infoMax > 0 ? infoMax : _lastCalmMaxSlots);
        } else if (_bridgeUntilMono == null && mapDiffersFromCalm && model.hideFakePlayers) {
          // First changed-map complete tick arrived without a prior partial: start bridge immediately so
          // new-map fake names do not flash before tick 2 confirms the map change.
          _startBridge(nowMono, maxSlots: infoMax > 0 ? infoMax : _lastCalmMaxSlots);
        } else if (rawView.hidden > 0) {
          _clearBridge();
          _restoredFromCache = false;
          if (_fakeFilter.rapidMapMode) {
            _clearLastCalm();
          } else {
            _lastCalmVisible = List<PlayerInfo>.unmodifiable(rawView.visible);
            _lastCalmHidden = rawView.hidden;
            _lastCalmHumans = rawView.visible.where((p) => p.kind == PlayerKind.human).length;
            _lastCalmMaxSlots = infoMax;
            if (!_fakeFilter.lastCommitMapPending) {
              _lastCalmMap = _fakeFilter.acceptedMap.isNotEmpty ? _fakeFilter.acceptedMap : infoMap;
            }
          }
        } else if (_fakeFilter.rapidMapMode) {
          _clearLastCalm();
          _restoredFromCache = false;
        } else if (_bridgeUntilMono == null && !rawView.filtering) {
          _clearLastCalm();
          _restoredFromCache = false;
        }
      }
      _rawFiltered = rawView;
      if (commit || _committedProjection == null || _committedProjection!.hidden == 0) {
        _lastValidFilterSource = res;
      }
      _filteredEffectiveSource = res;
      _filtered = _projectFilteredPlayers(rawView, r, d, res);
      _syncPreProofHold(r, d, res, rawView, acceptedFresh: acceptedFresh);
      return acceptedFresh;
    }
    final src = _lastValidFilterSource;
    if (src != null &&
        ((res.players.isNotEmpty && _sameFilterScope(src, res) && _samePlayerList(src.players, res.players)) ||
            _shouldGuardInfoOnlySource(res))) {
      // Reused raw players (consecutive info-only partials, Q3 infoOnlyFallback, or missing player reply),
      // or INFO-only packet during active verification/hold/filtering: keep last valid source intact.
      final rawView = _filterPlayersOf(r, d, src, commit: false);
      _rawFiltered = rawView;
      _filteredEffectiveSource = src;
      _filtered = _projectFilteredPlayers(rawView, r, d, src);
      return false;
    }
    final rawView = _filterPlayersOf(r, d, res, commit: commit);
    _rawFiltered = rawView;
    _filteredEffectiveSource = res;
    _filtered = _projectFilteredPlayers(rawView, r, d, res);
    return false;
  }

  ({bool confirmed, bool rowChanged}) _trackOrdinaryMapChange(ListRow r, ServerRecord? info) {
    final infoMapNorm = (info?.map ?? r.rec.map).trim().toLowerCase();
    if (infoMapNorm.isEmpty) {
      _ordinaryMapPending = '';
      _ordinaryMapPendingTicks = 0;
      return (confirmed: false, rowChanged: false);
    }
    final mapSpoofProtected = (r.isBackendMapSpoofed && (r.hasFreshBackendHumans || r.hasFreshBackendMap)) ||
        _fakeFilter.a2sMapSpoofingDetected ||
        _fakeFilter.rapidMapMode;
    if (mapSpoofProtected) {
      _ordinaryMapPending = '';
      _ordinaryMapPendingTicks = 0;
      return (confirmed: false, rowChanged: false);
    }
    if (_ordinaryMapBase.isEmpty) {
      _ordinaryMapBase = infoMapNorm;
      _ordinaryMapPending = '';
      _ordinaryMapPendingTicks = 0;
      return (confirmed: false, rowChanged: false);
    }
    if (infoMapNorm == _ordinaryMapBase) {
      _ordinaryMapPending = '';
      _ordinaryMapPendingTicks = 0;
      return (confirmed: false, rowChanged: false);
    }
    if (_ordinaryMapPending == infoMapNorm) {
      _ordinaryMapPendingTicks++;
    } else {
      _ordinaryMapPending = infoMapNorm;
      _ordinaryMapPendingTicks = 1;
    }
    if (_ordinaryMapPendingTicks >= 2) {
      _ordinaryMapBase = infoMapNorm;
      _ordinaryMapPending = '';
      _ordinaryMapPendingTicks = 0;
      final sKey = model.sessionVerdictKeyOf(r);
      final invRow = r.invalidateBackendMapChange();
      model.sessionVerdicts.invalidateMapChange(sKey, infoMapNorm);
      return (confirmed: true, rowChanged: invRow);
    }
    return (confirmed: false, rowChanged: false);
  }

  bool _checkClickGraceInvalidation(
    ListRow r,
    ServerRecord? info, {
    required Duration nowMono,
    bool confirmedRealMapChange = false,
  }) {
    if (_clickGraceUntilMono == null) {
      return false;
    }
    final infoRec = info ?? r.rec;
    final infoMax = infoRec.max;
    final sKey = model.sessionVerdictKeyOf(r);
    final expiredByClock = _clickGracePausedRemaining == null && nowMono >= _clickGraceUntilMono!;
    final maxChanged = infoMax > 0 && _clickGraceMaxSlots > 0 && infoMax != _clickGraceMaxSlots;
    final svNow = model.sessionVerdicts.get(sKey, nowMono);
    final hasSessionPos = svNow != null && svNow.outcome == SessionVerdictOutcome.positive && svNow.humans != null;
    final vxExpired = !r.hasFreshBackendHumans && !hasSessionPos;
    if (expiredByClock || maxChanged || vxExpired || confirmedRealMapChange) {
      return _clearClickGrace(expired: true, targetRow: r);
    }
    return false;
  }

  bool _publishLiveOverlay(
    ListRow r,
    LiveResult res, {
    required bool acceptedFreshCommit,
    bool trackMapChange = true,
  }) {
    final nowMono = model.mono();
    final infoRec = res.info ?? r.rec;
    final isEmptyNow = res.players.isEmpty && (res.info?.players ?? 0) == 0;
    final mapChange = (acceptedFreshCommit && trackMapChange)
        ? _trackOrdinaryMapChange(r, res.info)
        : (confirmed: false, rowChanged: false);
    final graceChanged = _checkClickGraceInvalidation(
      r,
      res.info,
      nowMono: nowMono,
      confirmedRealMapChange: mapChange.confirmed,
    );
    if (!acceptedFreshCommit) {
      if (isEmptyNow) {
        final cleanCleared = r.setLiveClean(active: false, source: this);
        return graceChanged || cleanCleared;
      }
      return graceChanged;
    }
    final sKey = model.sessionVerdictKeyOf(r);
    final infoMax = infoRec.max;
    final infoMapNorm = infoRec.map.trim().toLowerCase();
    if (isEmptyNow) {
      _committedProjection = null;
      final cleanCleared = r.setLiveClean(active: false, source: this);
      final changed = r.clearLiveHiddenFakes() || graceChanged || cleanCleared || mapChange.rowChanged;
      model.trackLiveOverlayRow(r);
      return changed;
    }
    if (_isBridgeActive(nowMono) && _bridgeHidden > 0) {
      final projectedHidden = _bridgeHiddenFor(r, res.info);
      final rec = res.info ?? r.rec;
      final base = serverOccupancy(rec);
      final declaredBots = (base.bots - rec.extraBots).clamp(0, base.bots);
      final changed = (projectedHidden > 0
              ? r.setLiveHiddenFakes(
                  projectedHidden,
                  mono: nowMono,
                  source: this,
                  map: rec.map,
                  maxSlots: _bridgeMaxSlots,
                  bridgeUntilMono: _bridgeUntilMono,
                  humansAtCommit: _bridgeCalmHumans,
                  declaredBotsAtCommit: declaredBots,
                  rawAtCommit: base.total,
                )
              : r.clearLiveHiddenFakes(source: this, nowMono: nowMono)) ||
          graceChanged ||
          mapChange.rowChanged;
      model.trackLiveOverlayRow(r);
      return changed;
    }
    if (_rawFiltered.phase == VerificationPhase.clean && _rawFiltered.hidden == 0) {
      _committedProjection = null;
      final graceCleared = _clearClickGrace(expired: false, targetRow: r);
      final rec = res.info ?? r.rec;
      final base = serverOccupancy(rec);
      final declaredBots = (base.bots - rec.extraBots).clamp(0, base.bots);
      final cleanVerdict = SessionVerdict(
        outcome: SessionVerdictOutcome.clean,
        declaredBots: declaredBots,
        map: infoMapNorm,
        displayMap: rec.map.trim(),
        maxSlots: infoMax,
        observedMono: nowMono,
        ttl: SessionVerdictCache.cleanTtl,
      );
      model.sessionVerdicts.put(sKey, cleanVerdict);
      final bv = r.backendVerdict;
      int? rejGen;
      if (bv != null && !bv.isNonA2sProof && bv.feedGen > 0) {
        model.sessionVerdicts.markFeedRejected(sKey, bv.feedGen);
        rejGen = bv.feedGen;
      }
      final svChanged = r.setSessionVerdict(cleanVerdict, rejectedFeedGen: rejGen);
      final cleanChanged = !r.isBackendNonA2sProof
          ? r.setLiveClean(active: true, source: this, rejectedFeedGen: rejGen)
          : false;
      final voteChanged = r.clearLiveHiddenFakes(source: this, nowMono: nowMono);
      model.trackVerdictExpiryRow(r);
      model.trackLiveOverlayRow(r);
      return graceChanged || graceCleared || svChanged || cleanChanged || voteChanged || mapChange.rowChanged;
    }
    if (!_rawFiltered.filtering && _rawFiltered.hidden == 0) {
      _committedProjection = null;
      final cleanCleared = r.setLiveClean(active: false, source: this);
      // Drop any prior vote owned by this controller (e.g. after a detector reset) without wiping other active controllers.
      final changed = r.clearLiveHiddenFakes(source: this, nowMono: nowMono) || graceChanged || cleanCleared || mapChange.rowChanged;
      model.trackLiveOverlayRow(r);
      return changed;
    }
    if (_rawFiltered.hidden > 0 || _rawFiltered.provisionalHidden > 0) {
      final graceCleared = _clearClickGrace(expired: false, targetRow: r);
      final cleanCleared = r.setLiveClean(active: false, source: this);
      final rec = res.info ?? r.rec;
      final base = serverOccupancy(rec);
      final declaredBots = (base.bots - rec.extraBots).clamp(0, base.bots);
      final listedHumans = _rawFiltered.visible.where((p) => p.kind == PlayerKind.human).length;
      final classifiedBots = _rawFiltered.visible.where((p) => p.kind == PlayerKind.bot).length;
      final subtractDeclared = (classifiedBots > 0 || rec.playersExcludeBots) ? 0 : declaredBots;
      final humansAtCommit = math.max(0, listedHumans - subtractDeclared);
      final rawCount = res.players.isNotEmpty ? res.players.length : base.total;
      final totalOverlayHidden = _rawFiltered.hidden + _rawFiltered.provisionalHidden;
      final variableTail = (_minSeenRawPlayers > 0 && _maxSeenRawPlayers - _minSeenRawPlayers >= 4) ||
          (_fakeFilter.a2sSplitClockActive && _minSeenRawPlayers > 0 && _maxSeenRawPlayers != _minSeenRawPlayers) ||
          _fakeFilter.a2sMapSpoofingDetected;
      final acceptedMapDisplay = (_fakeFilter.lastCommitMapPending && _fakeFilter.acceptedDisplayMap.isNotEmpty)
          ? _fakeFilter.acceptedDisplayMap
          : (_fakeFilter.acceptedDisplayMap.isNotEmpty && _fakeFilter.a2sMapSpoofingDetected
              ? _fakeFilter.acceptedDisplayMap
              : rec.map.trim());
      _committedProjection = _CommittedProjection(
        source: res,
        rawFiltered: _rawFiltered,
        humans: humansAtCommit,
        declaredBots: declaredBots,
        hidden: totalOverlayHidden,
        maxSlots: rec.max,
        acceptedMap: acceptedMapDisplay,
        variableTail: variableTail,
        committedAtMono: nowMono,
      );
      var svChanged = false;
      if (_rawFiltered.hidden > 0) {
        final mapSpoof = _fakeFilter.a2sMapSpoofingDetected || _fakeFilter.rapidMapMode;
        final posVerdict = SessionVerdict(
          outcome: SessionVerdictOutcome.positive,
          humans: humansAtCommit,
          declaredBots: declaredBots,
          map: acceptedMapDisplay.toLowerCase(),
          displayMap: acceptedMapDisplay,
          maxSlots: rec.max,
          observedMono: nowMono,
          ttl: SessionVerdictCache.positiveTtl,
          spoofFlags: SpoofFlags.spoofer | (mapSpoof ? SpoofFlags.mapSpoofed : 0),
          mapSpoofing: mapSpoof,
        );
        model.sessionVerdicts.put(sKey, posVerdict);
        svChanged = r.setSessionVerdict(posVerdict);
        model.trackVerdictExpiryRow(r);
      }
      final changed = r.setLiveHiddenFakes(
        totalOverlayHidden,
        mono: nowMono,
        source: this,
        map: acceptedMapDisplay,
        maxSlots: rec.max,
        exemptMapClear: _fakeFilter.rapidMapMode || _fakeFilter.a2sMapSpoofingDetected,
        humansAtCommit: humansAtCommit,
        declaredBotsAtCommit: declaredBots,
        rawAtCommit: rawCount,
        variableTail: variableTail,
      );
      model.trackLiveOverlayRow(r);
      return changed || svChanged || graceChanged || graceCleared || cleanCleared || mapChange.rowChanged;
    }
    _committedProjection = null;
    final changed = r.clearLiveHiddenFakes(source: this, nowMono: nowMono) || graceChanged || mapChange.rowChanged;
    model.trackLiveOverlayRow(r);
    return changed;
  }

  bool _releaseOverlayVoteIfSiblingActive(ListRow? prev, {bool deferTouch = false}) {
    if (prev == null) return false;
    final hasSibling = _active.any((c) => !c._disposed && !identical(c, this) && identical(c.row, prev));
    if (!hasSibling) return false;
    if (prev.clearLiveHiddenFakes(source: this, nowMono: model.mono())) {
      if (!deferTouch) {
        model.trackLiveOverlayRow(prev);
        model.rowTouched(prev, occupancyChanged: true);
      }
      return true;
    }
    return false;
  }

  FilteredPlayers _filterPlayersOf(ListRow r, GameDef? d, LiveResult? res, {required bool commit}) {
    if (res == null) {
      return const FilteredPlayers(<PlayerInfo>[]);
    }
    var adjustedNowMs = math.max(0, model.mono().inMilliseconds - _filterPauseOffsetMs);
    if (_filterPauseOffsetMs > 0 && _lastFilterNowMs >= 0 && adjustedNowMs < _lastFilterNowMs) {
      adjustedNowMs = _lastFilterNowMs;
    }
    final out = _fakeFilter.apply(
      res,
      family: d?.family ?? '',
      gameKey: d?.key ?? r.rec.gameKey,
      nowMs: adjustedNowMs,
      tv: r.rec.tv || (res.info?.tv ?? false),
      commit: commit,
    );
    if (commit && _fakeFilter.lastCommitAccepted) {
      if (adjustedNowMs > _lastFilterNowMs) {
        _lastFilterNowMs = adjustedNowMs;
      }
      if (_pauseStartedMono != null) {
        _pauseStartedMono = model.mono();
      }
    }
    return out;
  }

  static const int liveCacheCapacity = 64;
  static const Duration liveCacheTtl = Duration(seconds: 60);
  LinkedHashMap<String, _CachedDetail> get _cache => _cacheFor(model);
  bool _tickSampled = false;

  /// Live-measured ping samples for the currently selected row (excludes stale bulk-scan pings).
  List<int> get livePings => _livePings;

  /// True once at least one positive live ping has been measured for the selected row.
  bool get hasLivePing => _livePings.any((p) => p > 0);

  void _recordLivePing(int ms) {
    _livePings.add(ms);
    if (_livePings.length > 200) {
      _livePings.removeRange(0, _livePings.length - 200);
    }
  }

  /// True while the first live query is still genuinely in flight after a short grace period (~350 ms).
  bool get queryingSlow => _slowPending && !tried && !answered && misses == 0 && queries && row != null && _wanted;

  /// True when [r] supports live queries (direct UDP query on desktop, HTTPS live fallback, or WARDOGS detail fetch).
  bool canLiveQuery(ListRow r) {
    if (model.isWardogsRow(r)) {
      return true;
    }
    if (!queries) {
      return false;
    }
    if (!unpinged(r)) {
      return true;
    }
    final d = model.catalog.byName(r.rec.game);
    return d != null && hasDirectEndpoint(r) && hasHttpsLiveFallback(d);
  }

  void _clearSlowTimer() {
    _slowTimer?.cancel();
    _slowTimer = null;
    _slowPending = false;
  }

  void clearCache() => _cache.clear();
  void evictCache(String key) => _cache.remove(key);

  void _cachePut(String key, LiveResult res, {PlayerTimes? times}) {
    if (res.info == null) {
      return;
    }
    final keepTimes = times ?? _tracker?.times ?? _cachedTimes ?? _cache[key]?.times;
    final keepPings = _livePings.isNotEmpty ? List<int>.of(_livePings) : (_cache[key]?.livePings ?? const <int>[]);
    final keepProjection = (_committedProjection != null && _committedProjection!.hidden > 0)
        ? _committedProjection
        : null;
    _cache.remove(key);
    _cache[key] = _CachedDetail(res, model.mono(), keepTimes, keepPings, keepProjection);
    while (_cache.length > liveCacheCapacity) {
      _cache.remove(_cache.keys.first);
    }
  }

  _CachedDetail? _cacheGet(String key) {
    final hit = _cache[key];
    if (hit == null) {
      return null;
    }
    final age = model.mono() - hit.at;
    if (age < Duration.zero || age > liveCacheTtl) {
      _cache.remove(key);
      return null;
    }
    _cache.remove(key);
    _cache[key] = hit;
    return hit;
  }

  GameDef? get game => row == null ? null : model.catalog.byName(row!.rec.game);

  static const Set<String> _multiPacketPlayerFamilies = <String>{'goldsrc', 'gs1', 'q3'};

  /// The hint of an empty Players table, or null while the first query is out (06 S9b).
  String? playersHint(int players) {
    if (!tried) {
      return queryingSlow ? 'Querying...' : null;
    }
    final rv = filteredPlayers;
    if ((rv.hidden > 0 || rv.bridging) && rv.visible.isEmpty) {
      return rv.provisionalHidden > 0 ? null : 'Nobody is playing.';
    }
    if (row != null && model.isWardogsRow(row!)) {
      return 'The server does not list its players.';
    }
    if (row != null && !hasDirectEndpoint(row!) && queries) {
      return players == 0 ? 'Nobody is playing.' : 'The server does not list its players.';
    }
    if (!queries) {
      return needsDesktopQueriesNote;
    }
    if (answered && players > 0 && live != null && !live!.playersReceived) {
      if (_reused) {
        return null;
      }
      final t = _tracker;
      final fam = t?.d.family ?? game?.family ?? '';
      if (t != null && _multiPacketPlayerFamilies.contains(fam)) {
        final seenTicks = math.max(t.ticks, _trackerTicks);
        if (seenTicks <= 1) {
          return null;
        }
      }
    }
    return playerListHint(answered: answered, players: players);
  }

  /// The hint of an empty Cvars table, null while the first query is out (06 S9b).
  String? cvarsHint() => !tried
      ? (queryingSlow ? 'Querying...' : null)
      : !queries && !(row != null && model.isWardogsRow(row!))
      ? needsDesktopQueriesNote
      : (!answered ? cvarHintNoAnswer : bandNoCvars);

  /// Nobody pings [r] here: a row of a page, WARDOGS, a hub-URI/invite row without host:port, or a non-UDP/HTTPS game.
  bool unpinged(ListRow r) {
    if (!queries || model.isWardogsRow(r) || !hasDirectEndpoint(r)) {
      return true;
    }
    final d = model.catalog.byName(r.rec.game);
    return d != null && !model.hasUdpQuery(d);
  }

  /// The player times of the tracked server (S13); falls back to the seeded cache while paused.
  PlayerTimes? get times => _tracker?.times ?? _cachedTimes;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // minimized or hidden: no tracking (S13); a window without focus stays tracked
    final shown = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (shown != _shown) {
      _shown = shown;
      _check();
    }
  }

  bool _pinned = false;

  String _lastDetailSig = '';

  void _logDetailUpdate(ListRow r, GameDef d, LiveResult res) {
    if (!DebugLog.enabled || res.info == null) return;
    final lines = detailLines(model.catalog, d, res);
    String pick(String key) => lines.where((x) => x.$1 == key).map((x) => x.$2).firstOrNull ?? '';
    final addons = DebugLog.safeVal('addons', pick('AddOns'), maxLen: 48);
    final limits = DebugLog.safeVal('limits', pick('Limits'), maxLen: 48);
    final sig = '${r.key}|${res.players.length}|${res.rules.length}|$addons|$limits';
    if (sig == _lastDetailSig) return;
    _lastDetailSig = sig;
    DebugLog.log(
      'detail',
      'update ${r.rec.host}:${r.rec.port} game=${d.key} players=${res.players.length} cvars=${res.rules.length} '
      'addons=${addons.isEmpty ? 'none' : addons} limits=${limits.isEmpty ? 'none' : limits}',
    );
  }

  void _logSilent(ListRow r, GameDef? d, String reason) {
    if (!DebugLog.enabled) return;
    final lastPing = r.pings.isNotEmpty ? r.pings.last : r.rec.pingMs;
    DebugLog.log(
      'ui',
      'silent ${r.rec.host}:${r.rec.port} game=${d?.key ?? r.rec.game} wasOnline=${r.online} lastPing=${lastPing}ms reason=$reason',
    );
  }

  static LiveResult _snapshotLiveResult(ServerRecord rec, {required bool includeRawRules}) {
    final res = LiveResult()..info = rec;
    if (!includeRawRules) {
      return res;
    }
    final raw = rec.raw;
    if (raw != null && raw.isNotEmpty) {
      final seen = <String>{};
      for (final kv in raw.entries) {
        final k = kv.key.trim();
        final v = kv.value.trim();
        if (k.isNotEmpty && v.isNotEmpty && seen.add(k.toLowerCase())) {
          res.rules.add((k, v));
        }
      }
      if (rec.region.isNotEmpty && seen.add('region')) {
        res.rules.add(('region', rec.region));
      }
      if (rec.queue > 0 && seen.add('queue')) {
        res.rules.add(('queue', '${rec.queue}'));
      }
      res.clean();
    }
    return res;
  }

  static int effectiveLiveBots(ListRow r, LiveResult res, {Duration? nowMono}) {
    final info = res.info;
    if (info == null) {
      return r.rec.bots;
    }
    final liveBots = info.bots;
    final liveMap = info.map.trim().toLowerCase();
    final recMap = r.rec.map.trim().toLowerCase();
    final mapCompatible = liveMap.isEmpty || recMap.isEmpty || liveMap == recMap;
    if (mapCompatible) {
      final legacyExtra = nowMono != null ? r.backendLegacyExtraBotsAt(nowMono) : (r.backendVerdict?.legacyExtraBots ?? 0);
      if (legacyExtra > 0 && liveBots + legacyExtra <= info.players) {
        return liveBots + legacyExtra;
      }
      if (r.rec.extraBots > 0 && r.rec.bots > liveBots && r.rec.bots <= info.players) {
        return r.rec.bots;
      }
    }
    return liveBots;
  }

  bool _updateLivePlayerFake(ListRow r, GameDef d, LiveResult res, {bool isCompleteTick = true}) {
    final isTv = r.rec.tv || (res.info?.tv ?? false);
    if (d.family != 'goldsrc' || isTv || !res.playersReceived) {
      return false;
    }
    final claimed = res.info?.players ?? r.rec.players;
    final maxSlots = res.info?.max ?? r.rec.max;
    final playerState = classifyLiveA2sPlayers(res, max: maxSlots);
    final prev = r.liveFakeReason;
    if (playerState == A2sPlayerState.privacySummary) {
      _syntheticPlayersStreak = 0;
      r.liveFakeReason = null;
      final before = r.fake;
      if (prev != null && r.fake == prev) {
        r.fake = null;
      }
      return r.fake != before;
    }
    final proto = res.protocol > 0 ? res.protocol : (res.info?.proto ?? r.rec.proto);
    final appId = res.info?.appId ?? r.rec.appId;
    final isGenuineGoldSrc = (proto >= 47 && proto <= 48) || goldSrcEngineApps.contains(appId);
    final next = livePlayerRosterFakeReason(
      claimed,
      res.players,
      playersReceived: res.playersReceived,
      checkCountMismatch: isGenuineGoldSrc,
      checkSynthetic: FakePlayerFilter.supportsA2s(d.family, d.key),
      tv: isTv,
      bots: effectiveLiveBots(r, res, nowMono: model.mono()),
    );
    r.liveFakeReason = next;
    final before = r.fake;
    final allowed = model.net.bans?.isAllowed(r.rec.host, r.rec.port) == true;
    if (next != null && !allowed) {
      r.fake ??= next;
    } else if (next == null && prev != null && r.fake == prev) {
      r.fake = null;
    }
    if (isCompleteTick) {
      if (next == syntheticRosterReason) {
        _syntheticPlayersStreak++;
        final countDiscrepancy = claimed - res.players.length >= 10;
        final feedInflation = _initialListedPlayers != null && _initialListedPlayers! <= 2 && claimed >= 20;
        final corroborated = _syntheticPlayersStreak >= 2 || countDiscrepancy || feedInflation;
        final bans = model.net.bans;
        if (!allowed && corroborated && !_syntheticBannedThisRow && bans != null) {
          final ev = 'live preview: $claimed/$maxSlots (${res.players.length} listed), streak=$_syntheticPlayersStreak';
          final look = Look(
            r.rec.host,
            r.rec.port,
            syntheticRosterReason,
            ev,
            false,
            _syntheticPlayersStreak,
            res.rules.length,
            res.players.length,
          );
          if (bans.record(look, model.now().toUtc(), game: d.key)) {
            bans.save();
          }
          _syntheticBannedThisRow = true;
        }
      } else {
        _syntheticPlayersStreak = 0;
      }
    }
    return r.fake != before;
  }

  bool _sameRowTarget(ListRow a, ListRow? b) =>
      b != null && a.key == b.key && a.query == b.query && a.rec.game == b.rec.game;

  void _selectRow(ListRow? next) {
    final prevRow = row;
    _stopTracking();
    _releaseOverlayVoteIfSiblingActive(prevRow);
    _clearSlowTimer();
    _refreshGen++;
    asking = false;
    misses = 0;
    _livePings.clear();
    _tickSampled = false;
    _trackerSilentInRow = 0;
    _trackerTicks = 0;
    _playersFreshAtMono = null;
    _partialCarryStreak = 0;
    _syntheticPlayersStreak = 0;
    _initialListedPlayers = (next != null && next.asked && next.rec.pingMs == 0) ? next.rec.players : null;
    _syntheticBannedThisRow = false;
    _reused = false;
    _resolvingCarrier = false;
    _carrierResolved = false;
    _lastDetailSig = '';
    _pauseStartedMono = null;
    _filterPauseOffsetMs = 0;
    _lastFilterNowMs = -1;
    _fakeFilter.reset();
    final bridgeVoteCleared = _bridgeUntilMono != null;
    _clearFilteredPlayers(clearRowBridgeVote: true, prevRow: prevRow);
    if (bridgeVoteCleared && prevRow != null) {
      model.rowTouched(prevRow, occupancyChanged: true);
    }
    row = next;
    _ordinaryMapBase = next?.rec.map.trim().toLowerCase() ?? '';
    _ordinaryMapPending = '';
    _ordinaryMapPendingTicks = 0;
    if (next != null) {
      model.syncSessionVerdictToRow(next);
      _startClickGrace(next, model.mono());
    }
    final noEndpoint = next != null && !hasDirectEndpoint(next);
    final wardogs = next != null && model.isWardogsRow(next);
    final cached = next == null ? null : _cacheGet(next.key);
    final nextMapNorm = next?.displayMap.trim().toLowerCase() ?? '';
    final cachedMapNorm = (cached?.projection?.acceptedMap ?? cached?.live.info?.map ?? '').trim().toLowerCase();
    final cachedVarTail = cached?.projection?.variableTail ?? false;
    final cachedRowEmptyConflict = cached != null &&
        next != null &&
        next.asked &&
        next.rec.players == 0 &&
        cached.live.players.isNotEmpty;
    final cachedMapConflict = cached != null &&
        next != null &&
        !cachedVarTail &&
        cachedMapNorm.isNotEmpty &&
        nextMapNorm.isNotEmpty &&
        nextMapNorm != cachedMapNorm;
    final cachedUsable = cached != null && !cachedRowEmptyConflict && !cachedMapConflict;
    if (noEndpoint) {
      live = cached?.live ?? _snapshotLiveResult(next.rec, includeRawRules: !wardogs);
      _setFilteredPlayers(next, game, live, commit: false);
      _cachedTimes = cached?.times;
      answered = true;
      tried = !wardogs || cached != null;
    } else if (cachedUsable) {
      live = cached.live;
      final proj = cached.projection;
      final projMapNorm = proj?.acceptedMap.trim().toLowerCase() ?? '';
      final mapCompatible = proj == null ||
          proj.variableTail ||
          projMapNorm.isEmpty ||
          nextMapNorm.isEmpty ||
          nextMapNorm == projMapNorm;
      final projValid = proj != null &&
          proj.hidden > 0 &&
          (!next!.asked || next.rec.players > 0) &&
          mapCompatible &&
          (proj.maxSlots == 0 || next.rec.max == 0 || proj.maxSlots == next.rec.max) &&
          (model.mono() - proj.committedAtMono) >= Duration.zero &&
          (model.mono() - proj.committedAtMono) < liveCacheTtl;
      if (projValid) {
        _committedProjection = proj;
        _restoredFromCache = true;
        _rawFiltered = proj.rawFiltered;
        _filteredLive = live;
        _filteredEffectiveSource = proj.source;
        _lastValidFilterSource = proj.source;
        _lastCalmVisible = List<PlayerInfo>.unmodifiable(proj.rawFiltered.visible);
        _lastCalmHidden = proj.hidden;
        _lastCalmHumans = proj.humans;
        _lastCalmMaxSlots = proj.maxSlots;
        _lastCalmMap = projMapNorm;
        _filtered = _projectFilteredPlayers(_rawFiltered, next, game, proj.source, scheduleTimer: false);
      } else {
        _setFilteredPlayers(next!, game, live, commit: false);
      }
      _cachedTimes = cached.times;
      _livePings.addAll(cached.livePings);
      answered = true;
      tried = true;
    } else {
      live = null;
      _cachedTimes = null;
      answered = false;
      tried = game == null;
    }
    _ticks = 0;
    if (next != null && !tried && queries && hasDirectEndpoint(next)) {
      _slowTimer = Timer(const Duration(milliseconds: 350), () {
        if (!_disposed && !tried && !answered && misses == 0 && _sameRowTarget(next, row)) {
          _slowPending = true;
          _notify();
        }
      });
    }
    if (next != null && hasDirectEndpoint(next) && DebugLog.enabled) {
      DebugLog.log(
        'live',
        'select ${next.rec.host}:${next.rec.port} qport=${next.rec.queryPort} game=${game?.key ?? next.rec.game} cached=${cached != null}',
      );
    }
    _notify();
    if (wardogs) {
      unawaited(_fetchWardogs(next, gen: _refreshGen));
    }
  }

  Future<void> _fetchWardogs(ListRow r, {required int gen, bool forceRefresh = false}) async {
    try {
      final detail = await model.fetchWardogsDetail(r, forceRefresh: forceRefresh);
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      if (detail != null) {
        final res = detail.toLiveResult()..info = cur.rec;
        live = res;
        _setFilteredPlayers(cur, game, res, commit: false);
        answered = true;
        _cachePut(cur.key, res);
      }
    } finally {
      if (!_disposed && gen == _refreshGen && _sameRowTarget(r, row)) {
        tried = true;
        _clearSlowTimer();
        _notify();
      }
    }
  }

  /// A Server info window (06 S0): this row only, tracked while the window is open, the selection is not followed.
  void pin(ListRow r) {
    _pinned = true;
    if (!identical(r, row)) {
      _selectRow(r);
    }
    _open = true;
    _check();
  }

  /// Called when the selection or the band changes.
  int _refreshGen = 0;

  void follow(bool open) {
    if (_pinned) {
      return;
    }
    _open = open;
    final sel = open ? model.selected : null;
    if (!identical(sel, row)) {
      final cur = row;
      if (sel != null && cur != null && _sameRowTarget(cur, sel)) {
        row = sel;
        _notify();
      } else {
        _selectRow(sel);
      }
    }
    _check();
  }

  bool get _wanted =>
      _open && _shown && row != null && hasDirectEndpoint(row!) && paused?.call(row!) != true;

  /// True when live tracking is currently active and not paused by gameplay, quiet lease, or traffic pause.
  bool get trackingWanted => _wanted;

  /// Starts or stops the tracking as the state asks; a check every second sees pauses begin and end.
  void _check() {
    if (_disposed) {
      return;
    }
    final r = row;
    final nowWanted = _wanted;
    final wantedChanged = nowWanted != _lastWanted;
    _lastWanted = nowWanted;
    _syncPauseClock(nowWanted);
    if (!nowWanted) {
      _stopTracking();
      if (r != null && _open) {
        _pauseTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _check());
      } else {
        _pauseTimer?.cancel();
        _pauseTimer = null;
      }
      if (wantedChanged) {
        _notify();
      }
      return;
    }
    if (wantedChanged) {
      _notify();
    }
    _pauseTimer?.cancel();
    _pauseTimer = null;
    if (_tracker != null || _resolvingCarrier) {
      return;
    }
    final d = game;
    GameDef? targetDef = d;
    if (d != null && askedAs(model.catalog, d).length > 1) {
      final rowHint = r!.rec.gameKey.trim().toLowerCase();
      final knownHint = doomCarriers.contains(rowHint)
          ? rowHint
          : model.net.carrierOf(r.rec.host, r.rec.port);
      if (doomCarriers.contains(knownHint)) {
        targetDef = model.catalog.byKey(knownHint) ?? d;
      } else if (!_carrierResolved && model.net.queries != null) {
        _resolvingCarrier = true;
        unawaited(_resolveCarrierAndTrack(r, d, _refreshGen, _carrierGen));
        return;
      }
    }
    final bound = r!;
    final t = targetDef == null
        ? null
        : model.net.tracker(
            targetDef,
            bound.rec.host,
            bound.rec.port,
            bound.rec.queryPort,
            onPartial: (partial) {
              final cur = row;
              if (cur != null && _sameRowTarget(bound, cur)) {
                _tookPartial(cur, partial);
              }
            },
          );
    if (t != null) {
      _tracker = t;
      t.onPartial ??= (partial) {
        final cur = row;
        if (cur != null && _sameRowTarget(bound, cur)) {
          _tookPartial(cur, partial);
        }
      };
      t.onAnswer = (res, ok) {
        final cur = row;
        if (cur != null && _sameRowTarget(bound, cur)) {
          _took(cur, res, ok);
        }
      };
      unawaited(
        t.start().catchError((Object _) {
          if (!_disposed && identical(_tracker, t) && _sameRowTarget(bound, row) && !tried) {
            tried = true;
            answered = false;
            misses++;
            _clearSlowTimer();
            _notify();
          }
        }),
      );
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _check());
      return;
    }
    // a network without tracking: the old ticks
    if (_timer == null) {
      if (model.net.canAsk(d)) {
        unawaited(refresh());
      } else {
        tried = true;
        _clearSlowTimer();
        _notify();
      }
      // without queries the row is looked up once, its feed changes every few minutes
      _timer = queries ? Timer.periodic(tick, (_) => unawaited(_tick())) : Timer.periodic(const Duration(seconds: 1), (_) => _check());
    }
  }

  Future<void> _resolveCarrierAndTrack(ListRow r, GameDef d, int gen, int cgen) async {
    try {
      final f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed || gen != _refreshGen || cgen != _carrierGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      if (f != null) {
        final carrierKey = doomCarriers.contains(f.gameKey)
            ? f.gameKey
            : model.net.carrierOf(cur.rec.host, cur.rec.port);
        cur.answer(
          f.copyWith(
            game: d.name,
            gameKey: carrierKey.isNotEmpty ? carrierKey : f.gameKey,
          ),
          at: model.now(),
          mono: model.mono(),
        );
        model.rowTouched(cur);
      }
    } on Object {
      // Fall through and start the tracker with the default carrier.
    } finally {
      if (!_disposed && gen == _refreshGen && cgen == _carrierGen && _sameRowTarget(r, row)) {
        _resolvingCarrier = false;
        _carrierResolved = true;
        _check();
      }
    }
  }

  void _stopTracking() {
    _carrierGen++;
    _resolvingCarrier = false;
    _tracker?.stop();
    _tracker = null;
    _tickSampled = false;
    _committedTrackerGen = 0;
    _committedTickSeq = 0;
    _timer?.cancel();
    _timer = null;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    final wasHolding = _preProofHoldPlayers != null;
    _clearPreProofHold(resetEpisode: true);
    final wasChecking = _filtered.checking;
    _dropCheckingIfNeeded();
    if (wasChecking || wasHolding) {
      _notify();
    }
  }

  /// Zandronum answers one query per address in 10 s (06 S13a): a silent detail query within 10 s of the row's last
  /// answer shows that answer, no error and the row stays online.
  bool _reuse(ListRow r, GameDef? d) {
    // running time (05 L32a): a clock set back must not hold a detail back for the size of the correction
    final at = r.answeredMono;
    if (d == null || at == null || (model.mono() - at).inMilliseconds >= zanQuietMs) {
      return false;
    }
    final activeTracker = _tracker;
    if (activeTracker != null) {
      if (activeTracker.d.family != 'zandronum') {
        return false;
      }
    } else {
      final knownCarrier = doomCarriers.contains(r.rec.gameKey)
          ? r.rec.gameKey
          : model.net.carrierOf(r.rec.host, r.rec.port);
      if (knownCarrier.isNotEmpty && knownCarrier != 'zandronum') {
        return false;
      }
      if (!askedAs(model.catalog, d).any((g) => g.family == 'zandronum')) {
        return false;
      }
    }
    if (live == null) {
      live = LiveResult()
        ..info = r.rec
        ..playersReceived = false;
      _setFilteredPlayers(r, d, live, commit: false);
      _reused = true;
    }
    answered = true;
    tried = true;
    _clearSlowTimer();
    return true;
  }

  bool _hasActiveCommittedProjection(Duration nowMono, ServerRecord incoming) {
    final cp = _committedProjection;
    if (cp == null || cp.hidden <= 0 || !model.hideFakePlayers) return false;
    final age = nowMono - cp.committedAtMono;
    if (age < Duration.zero || age >= ListRow.liveHiddenFakesTtl) return false;
    if (incoming.players <= 0) return false;
    if (incoming.max > 0 && cp.maxSlots > 0 && incoming.max != cp.maxSlots) return false;
    return true;
  }

  void _commitLiveObservation(
    ListRow r,
    GameDef d,
    LiveResult res, {
    required bool alreadySampled,
    required bool fromPartial,
  }) {
    if (_shouldGuardInfoOnlySource(res)) {
      _trackerSilentInRow = 0;
      _reused = false;
      misses = 0;
      tried = true;
      _clearSlowTimer();
      answered = true;
      if (!alreadySampled && res.info!.pingMs > 0) {
        _recordLivePing(res.info!.pingMs);
      }
      final existing = live;
      if (existing != null && res.rules.isNotEmpty) {
        existing.rules = res.rules;
      }
      final preserveMap = _fakeFilter.a2sMapSpoofingDetected ||
          _fakeFilter.lastCommitMapPending ||
          isPreProofHolding ||
          _fakeFilter.hasStrongPreProofEvidence;
      r.answerLiveMetadata(
        res.info!,
        at: model.now(),
        mono: model.mono(),
        recordPing: !alreadySampled,
        preserveMap: preserveMap,
      );
      model.rowTouched(r);
      _notify();
      return;
    }
    _trackerSilentInRow = 0;
    _reused = false;
    misses = 0;
    tried = true;
    _clearSlowTimer();
    live = res;
    answered = true;
    final accepted = _setFilteredPlayers(r, d, res, commit: queries);
    if (!alreadySampled && res.info!.pingMs > 0) {
      _recordLivePing(res.info!.pingMs);
    }
    final activeCarrier = _tracker != null && doomCarriers.contains(_tracker!.d.key) ? _tracker!.d.key : '';
    final keepGameKey = res.info!.gameKey.isNotEmpty
        ? res.info!.gameKey
        : (activeCarrier.isNotEmpty ? activeCarrier : r.rec.gameKey);
    final nowMono = model.mono();
    if (res.playersReceived) {
      _playersFreshAtMono = nowMono;
      _partialCarryStreak = 0;
    } else if (res.players.isNotEmpty) {
      _partialCarryStreak++;
    } else {
      _partialCarryStreak = ServerTracker.maxPlayerCarryTicks;
    }
    final occBefore = (r.humans, r.bots, r.total);
    final overlayBefore = r.liveHiddenFakes;
    final stableMap = (_fakeFilter.lastCommitMapPending && _fakeFilter.acceptedDisplayMap.isNotEmpty)
        ? _fakeFilter.acceptedDisplayMap
        : res.info!.map;
    r.answer(
      res.info!.copyWith(
        game: d.name,
        gameKey: keepGameKey,
        map: stableMap,
        rehldsWon: res.info!.rehldsWon ?? res.rehldsWon,
      ),
      at: model.now(),
      mono: nowMono,
      recordPing: !alreadySampled,
      fromFeed: false,
    );
    final overlayChangedByAnswer = r.liveHiddenFakes != overlayBefore;
    if (overlayChangedByAnswer) {
      model.trackLiveOverlayRow(r);
    }
    final answerOccChanged = (r.humans, r.bots, r.total) != occBefore;
    final occChanged = _publishLiveOverlay(r, res, acceptedFreshCommit: accepted) || answerOccChanged;
    _refreshProjectedPlayers(r, d, res);
    if ((res.info!.raw?['keywords'] ?? '').isEmpty && (r.rec.raw?['keywords'] ?? '').isNotEmpty) {
      res.info = res.info!.copyWith(raw: r.rec.raw);
    }
    _cachePut(r.key, res);
    r.setPlayers(res.players, reportedCount: res.info!.players);
    final fakeChanged = _updateLivePlayerFake(r, d, res, isCompleteTick: !fromPartial);
    _logDetailUpdate(r, d, res);
    model.rowTouched(r, fakeChanged: fakeChanged, occupancyChanged: occChanged);
    _notify();
  }

  void _tookPartial(ListRow r, LiveResult partial) {
    if (_disposed || !identical(r, row) || partial.info == null) {
      return;
    }
    final d = game;
    if (d == null) {
      return;
    }
    final nowMono = model.mono();
    // Tagged A2S_INFO + A2S_PLAYER partial (before trailing A2S_RULES): commit immediately once!
    if (partial.playersReceived &&
        partial.liveTickSeq > 0 &&
        (partial.liveTrackerGen != _committedTrackerGen || partial.liveTickSeq != _committedTickSeq)) {
      final alreadySampled = _tickSampled;
      _tickSampled = true;
      _committedTrackerGen = partial.liveTrackerGen;
      _committedTickSeq = partial.liveTickSeq;
      _commitLiveObservation(r, d, partial, alreadySampled: alreadySampled, fromPartial: true);
      return;
    }

    final pInfo = partial.info!;
    final pPlayers = pInfo.players;
    final pMax = pInfo.max;
    final pMap = pInfo.map.trim().toLowerCase();

    // Once a valid committed filtered projection exists, never let INFO-only partials or untagged
    // PLAYER-before-RULES partials overwrite committed occupancy, verified map, or live.players.
    if (_hasActiveCommittedProjection(nowMono, pInfo)) {
      _clearSlowTimer();
      _trackerSilentInRow = 0;
      _reused = false;
      misses = 0;
      answered = true;
      final recordPing = !_tickSampled;
      _tickSampled = true;
      if (recordPing && pInfo.pingMs > 0) {
        _recordLivePing(pInfo.pingMs);
      }
      final ordinaryMapChange = !_fakeFilter.rapidMapMode &&
          !_fakeFilter.a2sSplitClockActive &&
          !_fakeFilter.a2sMapSpoofingDetected &&
          !_committedProjection!.variableTail &&
          _lastCalmHidden > 0 &&
          _lastCalmMap.isNotEmpty &&
          pMap.isNotEmpty &&
          pMap != _lastCalmMap &&
          (pMax == 0 || pMax == _lastCalmMaxSlots);
      if (ordinaryMapChange && _bridgeUntilMono == null) {
        _startBridge(nowMono, maxSlots: pMax > 0 ? pMax : _lastCalmMaxSlots);
        _refreshProjectedPlayers(r, d, live ?? partial);
        final occBefore = (r.humans, r.bots, r.total);
        r.answerLiveMetadata(
          pInfo,
          at: model.now(),
          mono: nowMono,
          recordPing: recordPing,
          preserveMap: false,
        );
        if (_isBridgeActive(nowMono) && _bridgeHidden > 0) {
          final projectedHidden = _bridgeHiddenFor(r, pInfo);
          final base = serverOccupancy(pInfo);
          final declaredBots = (base.bots - pInfo.extraBots).clamp(0, base.bots);
          if (projectedHidden > 0) {
            r.setLiveHiddenFakes(
              projectedHidden,
              mono: nowMono,
              source: this,
              map: pInfo.map,
              maxSlots: _bridgeMaxSlots,
              bridgeUntilMono: _bridgeUntilMono,
              humansAtCommit: _bridgeCalmHumans,
              declaredBotsAtCommit: declaredBots,
              rawAtCommit: base.total,
            );
          } else {
            r.clearLiveHiddenFakes(source: this, nowMono: nowMono);
          }
          model.trackLiveOverlayRow(r);
        }
        final occChanged = (r.humans, r.bots, r.total) != occBefore;
        model.rowTouched(r, occupancyChanged: occChanged);
        _notify();
        return;
      }
      r.answerLiveMetadata(
        pInfo,
        at: model.now(),
        mono: nowMono,
        recordPing: recordPing,
        preserveMap: true,
      );
      model.rowTouched(r);
      _notify();
      return;
    }

    if (_shouldGuardInfoOnlySource(partial)) {
      _clearSlowTimer();
      _trackerSilentInRow = 0;
      _reused = false;
      misses = 0;
      answered = true;
      final recordPing = !_tickSampled;
      _tickSampled = true;
      if (recordPing && pInfo.pingMs > 0) {
        _recordLivePing(pInfo.pingMs);
      }
      final preserveMap = _fakeFilter.a2sMapSpoofingDetected ||
          _fakeFilter.lastCommitMapPending ||
          isPreProofHolding ||
          _fakeFilter.hasStrongPreProofEvidence;
      r.answerLiveMetadata(
        pInfo,
        at: model.now(),
        mono: nowMono,
        recordPing: recordPing,
        preserveMap: preserveMap,
      );
      model.rowTouched(r);
      _notify();
      return;
    }

    final prev = live;
    if (partial.playersReceived) {
      _playersFreshAtMono = nowMono;
      _partialCarryStreak = 0;
    } else if (tried && prev != null) {
      final freshEnough = _playersFreshAtMono != null &&
          nowMono - _playersFreshAtMono! <= const Duration(milliseconds: ServerTracker.maxPlayerCarryMs);
      if (prev.players.isNotEmpty &&
          (partial.info?.players ?? 0) > 0 &&
          freshEnough &&
          _partialCarryStreak < ServerTracker.maxPlayerCarryTicks &&
          ServerTracker.sameTrackMap(prev.info, partial.info)) {
        partial.players = prev.players;
      }
    }
    if (tried && prev != null && partial.rules.isEmpty && prev.rules.isNotEmpty) {
      partial.rules = prev.rules;
    }
    _clearSlowTimer();
    _trackerSilentInRow = 0;
    _reused = false;
    misses = 0;
    live = partial;
    answered = true;
    final occBefore = (r.humans, r.bots, r.total);
    final overlayBefore = r.liveHiddenFakes;
    if (pMax > 0 && _clickGraceMaxSlots > 0 && pMax != _clickGraceMaxSlots) {
      _checkClickGraceInvalidation(r, pInfo, nowMono: nowMono);
    }
    if (pPlayers == 0 || (pMax > 0 && _bridgeMaxSlots > 0 && pMax != _bridgeMaxSlots)) {
      _committedProjection = null;
      _clearBridge(clearRowVote: true, targetRow: r);
      _clearLastCalm();
    } else if (model.hideFakePlayers &&
        !_fakeFilter.rapidMapMode &&
        !_fakeFilter.a2sSplitClockActive &&
        _bridgeUntilMono == null &&
        _lastCalmHidden > 0 &&
        _lastCalmMap.isNotEmpty &&
        pMap.isNotEmpty &&
        pMap != _lastCalmMap &&
        (pMax == 0 || pMax == _lastCalmMaxSlots)) {
      _startBridge(nowMono, maxSlots: pMax > 0 ? pMax : _lastCalmMaxSlots);
    }
    _setFilteredPlayers(r, d, partial, commit: false);
    final recordPing = !_tickSampled;
    _tickSampled = true;
    if (recordPing && pInfo.pingMs > 0) {
      _recordLivePing(pInfo.pingMs);
    }
    final activeCarrier = _tracker != null && doomCarriers.contains(_tracker!.d.key) ? _tracker!.d.key : '';
    final keepGameKey = pInfo.gameKey.isNotEmpty
        ? pInfo.gameKey
        : (activeCarrier.isNotEmpty ? activeCarrier : r.rec.gameKey);
    final partialMap = (_fakeFilter.a2sMapSpoofingDetected &&
            _fakeFilter.acceptedDisplayMap.isNotEmpty &&
            pMap != _fakeFilter.acceptedMap)
        ? _fakeFilter.acceptedDisplayMap
        : pInfo.map;
    r.answer(
      pInfo.copyWith(
        game: d.name,
        gameKey: keepGameKey,
        map: partialMap,
        rehldsWon: pInfo.rehldsWon ?? partial.rehldsWon,
      ),
      at: model.now(),
      mono: nowMono,
      recordPing: recordPing,
      fromFeed: false,
    );
    if (_isBridgeActive(nowMono) && _bridgeHidden > 0) {
      final projectedHidden = _bridgeHiddenFor(r, pInfo);
      final base = serverOccupancy(pInfo);
      final declaredBots = (base.bots - pInfo.extraBots).clamp(0, base.bots);
      if (projectedHidden > 0) {
        r.setLiveHiddenFakes(
          projectedHidden,
          mono: nowMono,
          source: this,
          map: pInfo.map,
          maxSlots: _bridgeMaxSlots,
          bridgeUntilMono: _bridgeUntilMono,
          humansAtCommit: _bridgeCalmHumans,
          declaredBotsAtCommit: declaredBots,
          rawAtCommit: base.total,
        );
      } else {
        r.clearLiveHiddenFakes(source: this, nowMono: nowMono);
      }
      model.trackLiveOverlayRow(r);
    } else if (r.liveHiddenFakes != overlayBefore) {
      model.trackLiveOverlayRow(r);
    }
    final occChanged = (r.humans, r.bots, r.total) != occBefore;
    var fakeChanged = false;
    if (partial.players.isNotEmpty) {
      r.setPlayers(partial.players, reportedCount: pInfo.players);
      fakeChanged = _updateLivePlayerFake(r, d, partial, isCompleteTick: false);
    }
    model.rowTouched(r, fakeChanged: fakeChanged, occupancyChanged: occChanged);
    _notify();
  }

  void _took(ListRow r, LiveResult res, bool ok) {
    if (_disposed || !identical(r, row)) {
      return;
    }
    final wasTried = tried;
    final alreadySampled = _tickSampled;
    _tickSampled = false;
    _trackerTicks++;
    tried = true;
    _clearSlowTimer();
    final d = game;
    if (!ok && _reuse(r, d)) {
      _notify();
      return;
    }
    var occChanged = false;
    if (ok && d != null && res.info != null) {
      // Trailing A2S_RULES completion for a tick already committed on its A2S_PLAYER partial:
      // merge cvars/metadata only and never double-commit the player list to FakePlayerFilter.
      if (res.liveTickSeq > 0 &&
          res.liveTrackerGen == _committedTrackerGen &&
          res.liveTickSeq == _committedTickSeq &&
          live != null) {
        final committed = live!;
        if (res.rules.isNotEmpty) {
          committed.rules = res.rules;
        }
        if (res.arma3 != null) {
          committed.arma3 = res.arma3;
        }
        if (res.rehldsWon != null) {
          committed.rehldsWon = res.rehldsWon;
        }
        if (res.wonProto > 0) {
          committed.wonProto = res.wonProto;
        }
        final finalInfo = res.info!;
        final mergedInfo = (committed.info ?? finalInfo).copyWith(
          mode: finalInfo.mode.isNotEmpty ? finalInfo.mode : null,
          version: finalInfo.version.isNotEmpty ? finalInfo.version : null,
          desc: finalInfo.desc.isNotEmpty ? finalInfo.desc : null,
          folder: finalInfo.folder.isNotEmpty ? finalInfo.folder : null,
          raw: (finalInfo.raw != null && finalInfo.raw!.isNotEmpty) ? finalInfo.raw : null,
          rehldsWon: finalInfo.rehldsWon ?? res.rehldsWon,
        );
        committed.info = mergedInfo;
        r.answerLiveMetadata(
          mergedInfo,
          at: model.now(),
          mono: model.mono(),
          recordPing: false,
          preserveMap: true,
        );
        _cachePut(r.key, committed);
        final fakeChanged = _updateLivePlayerFake(r, d, committed, isCompleteTick: true);
        _logDetailUpdate(r, d, committed);
        model.rowTouched(r, fakeChanged: fakeChanged);
        _notify();
        return;
      }
      if (res.liveTickSeq > 0) {
        _committedTrackerGen = res.liveTrackerGen;
        _committedTickSeq = res.liveTickSeq;
      }
      _commitLiveObservation(r, d, res, alreadySampled: alreadySampled, fromPartial: false);
      return;
    } else {
      _trackerSilentInRow++;
      final answerAge = r.answeredMono == null ? null : (model.mono() - r.answeredMono!);
      final recentlyOnline = !wasTried &&
          r.online &&
          r.consecutiveSilent == 0 &&
          r.rec.pingMs > 0 &&
          answerAge != null &&
          answerAge >= Duration.zero &&
          answerAge.inSeconds < 60;
      // 1-tick transient miss guard: keep live data and online state intact on a single miss after a real answer
      // or right after a recent scan answer while waiting for tick 2.
      if (_trackerSilentInRow < 2 && ((wasTried && live != null) || recentlyOnline)) {
        if (recentlyOnline) {
          tried = false;
          _slowPending = true;
        }
        _notify();
        return;
      }
      misses++;
      if (!wasTried) {
        live = null;
        _clearFilteredPlayers(clearRowBridgeVote: true, prevRow: r);
      } else {
        _committedProjection = null;
        _clearBridge(clearRowVote: true, targetRow: r);
        _clearLastCalm();
        _clearPreProofHold(resetEpisode: true);
      }
      _cache.remove(r.key);
      answered = false;
      _dropCheckingIfNeeded();
      if (!alreadySampled) {
        _recordLivePing(0);
        if (r.online) {
          _logSilent(r, d, 'tracker');
        }
        final hadOverlay = r.liveHiddenFakes > 0;
        r.silent(at: model.now(), mono: model.mono());
        if (hadOverlay) {
          model.trackLiveOverlayRow(r);
          occChanged = true;
        }
      }
    }
    model.rowTouched(r, occupancyChanged: occChanged);
    _notify();
  }

  Future<void> _tick() async {
    final r = row;
    if (!_wanted || r == null || asking || _polling) {
      return;
    }
    _ticks++;
    if (fullDetailsAt(_ticks)) {
      await refresh();
    } else {
      _polling = true;
      try {
        await refreshRow(r, full: false);
      } finally {
        _polling = false;
      }
    }
  }

  /// Refresh: the full details at once (players, cvars); while tracking the next tick now, with the rules.
  Future<void> refresh() async {
    final r = row;
    final d = game;
    if (r == null || d == null) {
      return;
    }
    if (model.isWardogsRow(r)) {
      final gen = ++_refreshGen;
      asking = true;
      _notify();
      try {
        await _fetchWardogs(r, gen: gen, forceRefresh: true);
      } finally {
        if (!_disposed && gen == _refreshGen) {
          asking = false;
          _notify();
        }
      }
      return;
    }
    if (!hasDirectEndpoint(r)) {
      return;
    }
    final t = _tracker;
    if (t != null) {
      t.now();
      return;
    }
    final gen = ++_refreshGen;
    asking = true;
    _notify();
    try {
      final res = await model.net.live(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      final info = res.info;
      if (info == null && _reuse(cur, d)) {
        return;
      }
      tried = true;
      _clearSlowTimer();
      if (info != null && _shouldGuardInfoOnlySource(res)) {
        _trackerSilentInRow = 0;
        _reused = false;
        misses = 0;
        answered = true;
        if (info.pingMs > 0) {
          _recordLivePing(info.pingMs);
        }
        final existing = live;
        if (existing != null && res.rules.isNotEmpty) {
          existing.rules = res.rules;
        }
        final preserveMap = _fakeFilter.a2sMapSpoofingDetected ||
            _fakeFilter.lastCommitMapPending ||
            isPreProofHolding ||
            _fakeFilter.hasStrongPreProofEvidence;
        cur.answerLiveMetadata(
          info,
          at: model.now(),
          mono: model.mono(),
          recordPing: true,
          preserveMap: preserveMap,
        );
        model.rowTouched(cur);
        return;
      }
      live = res;
      answered = info != null;
      var fakeChanged = false;
      var occChanged = false;
      if (info != null) {
        _trackerSilentInRow = 0;
        _reused = false;
        misses = 0;
        final accepted = _setFilteredPlayers(cur, d, res, commit: queries);
        if (info.pingMs > 0) {
          _recordLivePing(info.pingMs);
        }
        final nowMono = model.mono();
        if (res.playersReceived) {
          _playersFreshAtMono = nowMono;
          _partialCarryStreak = 0;
        } else if (res.players.isNotEmpty) {
          _partialCarryStreak++;
        } else {
          _partialCarryStreak = ServerTracker.maxPlayerCarryTicks;
        }
        final occBefore = (cur.humans, cur.bots, cur.total);
        final overlayBefore = cur.liveHiddenFakes;
        final stableMap = (_fakeFilter.lastCommitMapPending && _fakeFilter.acceptedDisplayMap.isNotEmpty)
            ? _fakeFilter.acceptedDisplayMap
            : info.map;
        cur.answer(
          info.copyWith(game: d.name, map: stableMap, rehldsWon: info.rehldsWon ?? res.rehldsWon),
          at: model.now(),
          mono: nowMono,
          fromFeed: !queries,
        );
        final overlayChangedByAnswer = cur.liveHiddenFakes != overlayBefore;
        if (overlayChangedByAnswer) {
          model.trackLiveOverlayRow(cur);
        }
        final answerOccChanged = (cur.humans, cur.bots, cur.total) != occBefore;
        occChanged = _publishLiveOverlay(cur, res, acceptedFreshCommit: accepted) || answerOccChanged;
        _refreshProjectedPlayers(cur, d, res);
        _cachePut(cur.key, res);
        cur.setPlayers(res.players, reportedCount: info.players);
        fakeChanged = _updateLivePlayerFake(cur, d, res);
        _logDetailUpdate(cur, d, res);
      } else {
        misses++;
        _committedProjection = null;
        _clearBridge(clearRowVote: true, targetRow: cur);
        _clearLastCalm();
        _clearPreProofHold(resetEpisode: true);
        _dropCheckingIfNeeded();
        _setFilteredPlayers(cur, d, res, commit: false);
        _cache.remove(cur.key);
        if (queries) {
          _recordLivePing(0);
          if (cur.online) {
            _logSilent(cur, d, 'refresh');
          }
          final hadOverlay = cur.liveHiddenFakes > 0;
          cur.silent(at: model.now(), mono: model.mono());
          if (hadOverlay) {
            model.trackLiveOverlayRow(cur);
            occChanged = true;
          }
        }
      }
      if (info != null || queries) {
        model.rowTouched(cur, fakeChanged: fakeChanged, occupancyChanged: occChanged);
      }
    } on Object {
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      tried = true;
      _clearSlowTimer();
      // without queries the feed failed, not the server: its row stays as it was
      if (!_reuse(cur, d) && queries) {
        misses++;
        answered = false;
        _committedProjection = null;
        _clearBridge(clearRowVote: true, targetRow: cur);
        _clearLastCalm();
        _clearPreProofHold(resetEpisode: true);
        _recordLivePing(0);
        if (cur.online) {
          _logSilent(cur, d, 'refresh_err');
        }
        final hadOverlay = cur.liveHiddenFakes > 0;
        cur.silent(at: model.now(), mono: model.mono());
        if (hadOverlay) {
          model.trackLiveOverlayRow(cur);
        }
        model.rowTouched(cur, occupancyChanged: hadOverlay);
      }
    } finally {
      if (!_disposed && gen == _refreshGen) {
        asking = false;
        _notify();
      }
    }
  }

  /// Another part asked the row's server (Auto-retry): its detail shows here without a query of its own.
  void took(ListRow r, LiveResult res) {
    if (!identical(r, row) || res.info == null) {
      return;
    }
    tried = true;
    _clearSlowTimer();
    _trackerSilentInRow = 0;
    _reused = false;
    misses = 0;
    live = res;
    answered = true;
    final d = game;
    final accepted = _setFilteredPlayers(r, d, res, commit: queries);
    final occChanged = _publishLiveOverlay(r, res, acceptedFreshCommit: accepted);
    _refreshProjectedPlayers(r, d, res);
    if (res.info!.pingMs > 0) {
      _recordLivePing(res.info!.pingMs);
    }
    _cachePut(r.key, res);
    r.setPlayers(res.players, reportedCount: res.info?.players ?? -1);
    final fakeChanged = d != null && _updateLivePlayerFake(r, d, res);
    if (fakeChanged || occChanged) {
      model.rowTouched(r, fakeChanged: fakeChanged, occupancyChanged: occChanged);
    }
    _notify();
  }

  /// A status query of one row (graph, Refresh server of the row menu).
  Future<void> refreshRow(ListRow r, {bool full = true}) async {
    if (full && identical(r, row)) {
      return refresh();
    }
    if (model.isWardogsRow(r)) {
      await model.fetchWardogsDetail(r, forceRefresh: true);
      if (identical(r, row) || r.key == row?.key) {
        _notify();
      }
      return;
    }
    if (!hasDirectEndpoint(r)) {
      return;
    }
    final d = model.catalog.byName(r.rec.game);
    try {
      final f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed) {
        return;
      }
      if (f != null) {
        r.answer(f.copyWith(game: d?.name ?? f.game), at: model.now(), mono: model.mono(), fromFeed: !queries);
      } else if (queries) {
        if (r.online) {
          _logSilent(r, d, 'refresh');
        }
        r.silent(at: model.now(), mono: model.mono());
      }
    } on Object {
      if (_disposed) {
        return;
      }
      if (queries) {
        if (r.online) {
          _logSilent(r, d, 'refresh_err');
        }
        r.silent(at: model.now(), mono: model.mono());
      }
    }
    model.rowTouched(r);
    if (identical(r, row) || r.key == row?.key) {
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    final prevRow = row;
    _disposed = true;
    _active.remove(this);
    final siblingVoteCleared = _releaseOverlayVoteIfSiblingActive(prevRow, deferTouch: true);
    final bridgeCleared = _bridgeUntilMono != null;
    _clearFilteredPlayers(clearRowBridgeVote: true, prevRow: prevRow, deferTrack: true);
    if ((siblingVoteCleared || bridgeCleared) && prevRow != null) {
      scheduleMicrotask(() {
        model.trackLiveOverlayRow(prevRow);
        model.rowTouched(prevRow, occupancyChanged: true);
      });
    }
    model.rowsTick.removeListener(_onModelRowsTick);
    model.hideFakePlayersTick.removeListener(_onHideFakePlayersChanged);
    model.trackingPolicyTick.removeListener(_onTrackingPolicyChanged);
    _clearSlowTimer();
    _cancelCheckingTimer();
    _clickGraceTimer?.cancel();
    _clickGraceTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    _stopTracking();
    _fakeFilter.reset();
    super.dispose();
  }
}

/// The answers a ping graph [width] wide shows for [r]. Nobody pings a WARDOGS row, a non-UDP/HTTPS game, or any row
/// of a browser: the zeros such a row carries are no lost answers, its graph stays empty.
List<int> shownPings(ServersModel model, ListRow r, double width, {bool queries = hostHasQueries}) {
  if (!queries || model.isWardogsRow(r) || !hasDirectEndpoint(r)) {
    return const <int>[];
  }
  final d = model.catalog.byName(r.rec.game);
  if (d != null && !model.hasUdpQuery(d)) {
    return const <int>[];
  }
  return visiblePings(r.pings, width);
}

/// The band content (06 S0): info column, Players and Cvars with their grips; the band and the Server info window.
/// The Game row of the band (06 S0): "Game - mod" when the server runs a mod (the Mod line, else the Mode line, else the
/// row's mode), named by the mod table; the game's own folder is no mod.
String bandGameText(Catalog c, GameDef? d, String game, String mod, String mode, String rowMode) {
  if (d?.key == 'wardogs') return game;
  final rawPicked = mod.isNotEmpty ? mod : (mode.isNotEmpty ? mode : rowMode);
  final raw = Q3Text.plain(rawPicked).trim();
  final jt = JoinTemplates(c);
  if (raw.isEmpty || jt.isBaseFolder(d, raw)) return game;
  final sub = Q3Text.plain(jt.modNameFor(d, raw)).trim();
  final plainGame = Q3Text.plain(game).trim().toLowerCase();
  return sub.isEmpty || plainGame.contains(sub.toLowerCase()) ? game : '$game - $sub';
}
