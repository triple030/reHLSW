import 'dart:math' as math;

import 'package:rehlsw_core/rehlsw_core.dart';

import 'session_verdicts.dart';

/// Backend-supplied verdict decoded from static feed `{h, vm, sf, vx}` (and optional legacy `f`).
/// Stored separately from [ListRow.rec] so live UDP answers never erase backend metadata.
class BackendVerdict {
  const BackendVerdict({
    this.verifiedHumans,
    this.verifiedMap = '',
    this.spoofFlags = 0,
    this.expiresAtSec,
    this.feedGen = 0,
    this.seedMaxSlots = 0,
    this.legacyExtraBots = 0,
    this.legacyBaselinePlayers = 0,
    this.legacyBaselineBots = 0,
    this.legacyBaselineMap = '',
    this.legacyMono,
  });

  final int? verifiedHumans;
  final String verifiedMap;
  final int spoofFlags;
  final int? expiresAtSec;
  final int feedGen;
  final int seedMaxSlots;
  final int legacyExtraBots;
  final int legacyBaselinePlayers;
  final int legacyBaselineBots;
  final String legacyBaselineMap;
  final Duration? legacyMono;

  bool get isKnownSpoofer => (spoofFlags & SpoofFlags.spoofer) != 0;
  bool get isMapSpoofed => (spoofFlags & SpoofFlags.mapSpoofed) != 0;
  bool get isNonA2sProof => (spoofFlags & SpoofFlags.nonA2sProof) != 0;

  bool isFreshAt(int nowUnixSec) => expiresAtSec != null && nowUnixSec < expiresAtSec!;
  bool hasFreshHumansAt(int nowUnixSec) => verifiedHumans != null && isFreshAt(nowUnixSec);
  bool hasFreshMapAt(int nowUnixSec) => verifiedMap.isNotEmpty && isFreshAt(nowUnixSec);
}

typedef _LiveOverlayVote = ({
  int hidden,
  int humansAtCommit,
  int declaredBotsAtCommit,
  int rawAtCommit,
  Duration mono,
  int seq,
  Duration? bridgeUntilMono,
  String map,
  String displayMap,
  int maxSlots,
  bool variableTail,
  bool exemptMapClear,
});

/// One server of a list as the window holds it: the last record, the address it is asked on, its fake reason.
class ListRow {
  ListRow(
    ServerRecord rec, {
    required this.query,
    int no = 0,
    this.asked = true,
    this.online = true,
    this.title = '',
    Duration? feedExtraBotsMono,
    DateTime? feedSnapshotStamp,
    int feedGen = 0,
    Duration Function()? monoClock,
  }) : _rec = rec,
       _monoClock = monoClock {
    _no = no;
    final hasNewVerdict = rec.verifiedHumans != null ||
        rec.verifiedMap.isNotEmpty ||
        rec.spoofFlags != 0 ||
        rec.verdictExpiresAt != null;
    if (hasNewVerdict) {
      _seedBackendVerdict(
        rec,
        mono: feedExtraBotsMono,
        snapshotStamp: feedSnapshotStamp,
        feedGen: feedGen,
      );
    } else if (rec.extraBots > 0 && feedExtraBotsMono != null && _isFreshFeedRecord(rec)) {
      _seedFeedExtraBots(rec, feedExtraBotsMono, snapshotStamp: feedSnapshotStamp, feedGen: feedGen);
    } else if (feedSnapshotStamp != null && _isFreshFeedRecord(rec)) {
      _feedSnapshotStamp = feedSnapshotStamp;
    }
    if (rec.pingMs > 0) {
      _hasLiveAnswer = true;
    }
  }

  /// How long feed-reported legacy extra bot counts stay valid across single-packet live re-pings.
  static const Duration feedExtraBotsTtl = Duration(minutes: 15);

  /// How long a live fake-player hidden count stays overlaid on this row after the last live commit.
  static const Duration liveHiddenFakesTtl = Duration(seconds: 60);

  /// Wall-clock Unix seconds provider used for hard `vx` verdict expiry checks (overridable in tests).
  static int Function() wallClockSec = () => DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

  static int _displayGen = 0;
  static bool _hideFakePlayersGlobal = true;

  /// Monotonic generation bumped whenever global fake-player display visibility changes.
  static int get displayGeneration => _displayGen;

  /// Whether fake/spoofed players are hidden in occupancy calculations (`srv.hideFakePlayers`).
  static bool get hideFakePlayersGlobal => _hideFakePlayersGlobal;

  /// Updates the global fake-player visibility flag and invalidates cached [ServerRow] views in O(1).
  static void setHideFakePlayersGlobal(bool value) {
    if (_hideFakePlayersGlobal == value) return;
    _hideFakePlayersGlobal = value;
    _displayGen++;
  }

  static final Stopwatch _monoFallback = Stopwatch()..start();
  static int _liveOverlaySeq = 0;
  Duration Function()? _monoClock;
  Duration get _nowMono => _monoClock?.call() ?? _monoFallback.elapsed;

  /// Binds an explicit monotonic clock (e.g. [ServersModel.mono]) for deterministic session/grace checks.
  void attachMonoClock(Duration Function() clock) {
    _monoClock = clock;
  }

  BackendVerdict? _backendVerdict;
  DateTime? _feedSnapshotStamp;
  bool _backendMapInvalidated = false;
  SessionVerdict? _sessionVerdict;
  int? _rejectedFeedGen;
  Set<Object>? _liveCleanVotes;
  bool get _liveCleanActive => _liveCleanVotes?.isNotEmpty ?? false;
  Duration? _clickGraceUntilMono;
  bool _clickGraceExpired = false;
  bool _hasLiveAnswer = false;
  int _rowVerdictSig = -1;
  int _liveHiddenFakes = 0;
  int _liveHumansAtCommit = -1;
  int _liveDeclaredBotsAtCommit = 0;
  bool _liveVariableTail = false;
  String _liveAcceptedMap = '';
  Duration? _liveHiddenFakesMono;
  Duration? _liveHiddenFakesExpiryMono;
  String _liveHiddenFakesMap = '';
  int _liveHiddenFakesMaxSlots = 0;
  bool _liveHiddenFakesExemptMapClear = false;
  Map<Object, _LiveOverlayVote>? _liveOverlayVotes;
  int _rowGen = -1;
  int _displayRevision = 0;

  /// Monotonic per-row revision bumped whenever cached [row] occupancy, map, ping, or metadata changes.
  int get displayRevision => _displayRevision;

  void _invalidateRow({bool bumpDisplay = true}) {
    _row = null;
    if (bumpDisplay) {
      _displayRevision++;
    }
  }

  /// Dedicated backend verdict slot decoded from static feed `{h, vm, sf, vx}` (or legacy `f`).
  BackendVerdict? get backendVerdict => _backendVerdict;

  /// Effective spoof flags bitmask (`SpoofFlags`) from the dedicated backend verdict or raw record.
  int get backendSpoofFlags => _backendVerdict?.spoofFlags ?? _rec.spoofFlags;

  /// True when backend metadata marks this server as a known spoofer (`sf & 1`).
  bool get isKnownSpoofer => (backendSpoofFlags & SpoofFlags.spoofer) != 0;

  /// True when backend metadata marks this server as map-spoofing (`sf & 2`).
  bool get isBackendMapSpoofed => (backendSpoofFlags & SpoofFlags.mapSpoofed) != 0;

  /// True when backend proof came from a non-A2S lane (`sf & 4`, P48/Q128) that client A2S live-clean cannot refute.
  bool get isBackendNonA2sProof => (backendSpoofFlags & SpoofFlags.nonA2sProof) != 0;

  /// Hard Unix-second expiry timestamp (`vx`) for backend `h`/`vm`, or null when none.
  int? get verdictExpiresAtSec => _backendVerdict?.expiresAtSec;

  /// Soonest monotonic expiry deadline among active session verdict and legacy `f` baseline, or null when none.
  Duration? get monoVerdictExpiryMono {
    Duration? soonest;
    final sv = _sessionVerdict;
    if (sv != null) {
      soonest = sv.observedMono + sv.ttl;
    }
    final bv = _backendVerdict;
    if (bv != null && bv.legacyExtraBots > 0 && bv.legacyMono != null) {
      final legExp = bv.legacyMono! + feedExtraBotsTtl;
      if (soonest == null || legExp < soonest) {
        soonest = legExp;
      }
    }
    return soonest;
  }

  /// Strictly future wall-clock (`vx > nowUnixSec`) and monotonic (`exp > nowMono`) verdict expiry deadlines.
  ({int? wallSec, Duration? mono}) nextFutureVerdictExpiry(int nowUnixSec, Duration nowMono) {
    int? wallSec;
    final bv = _backendVerdict;
    if (bv != null) {
      final vx = bv.expiresAtSec;
      if (vx != null && vx > nowUnixSec) {
        wallSec = vx;
      }
    }
    Duration? mono;
    final sv = _sessionVerdict;
    if (sv != null) {
      final svExp = sv.observedMono + sv.ttl;
      if (svExp > nowMono) {
        mono = svExp;
      }
    }
    if (bv != null && bv.legacyExtraBots > 0 && bv.legacyMono != null) {
      final legExp = bv.legacyMono! + feedExtraBotsTtl;
      if (legExp > nowMono && (mono == null || legExp < mono)) {
        mono = legExp;
      }
    }
    return (wallSec: wallSec, mono: mono);
  }

  /// True when this row has any wall-clock `vx` or monotonic session/legacy expiry deadline to track.
  bool get hasTrackableVerdictExpiry =>
      (verdictExpiresAtSec != null && verdictExpiresAtSec! > 0) || monoVerdictExpiryMono != null;

  int _verdictStateSigAt(int nowSec, Duration nowMono) {
    final bv = _backendVerdict;
    final freshH = (bv != null && _hasFreshBackendHumansAt(nowSec)) ? 1 : 0;
    final freshVm = (bv != null && _hasFreshBackendMapAt(nowSec)) ? 2 : 0;
    final sv = _activeSessionVerdictAt(nowMono);
    final svBits = sv == null ? 0 : ((sv.outcome.index + 1) << 2);
    final legBit = backendLegacyExtraBotsAt(nowMono) > 0 ? 16 : 0;
    return freshH | freshVm | svBits | legBit;
  }

  bool _isBackendFeedRejected(BackendVerdict bv) =>
      !bv.isNonA2sProof &&
      bv.feedGen > 0 &&
      _rejectedFeedGen != null &&
      bv.feedGen <= _rejectedFeedGen!;

  bool _isBackendMaxSlotsCompatible(BackendVerdict bv) =>
      bv.seedMaxSlots <= 0 || _rec.max <= 0 || bv.seedMaxSlots == _rec.max;

  bool _hasFreshBackendHumansAt(int nowSec) {
    final bv = _backendVerdict;
    if (bv == null || !bv.hasFreshHumansAt(nowSec)) return false;
    if (!_isBackendMaxSlotsCompatible(bv)) return false;
    if (_backendMapInvalidated && !bv.isMapSpoofed) return false;
    if (_isBackendFeedRejected(bv)) return false;
    return true;
  }

  bool _hasFreshBackendMapAt(int nowSec) {
    final bv = _backendVerdict;
    if (bv == null || !bv.hasFreshMapAt(nowSec)) return false;
    if (!_isBackendMaxSlotsCompatible(bv)) return false;
    if (_backendMapInvalidated && !bv.isMapSpoofed) return false;
    if (_isBackendFeedRejected(bv)) return false;
    return true;
  }

  /// True when an unexpired, non-rejected backend verified human count `h` is available.
  bool get hasFreshBackendHumans => _hasFreshBackendHumansAt(wallClockSec());

  /// True when an unexpired, non-rejected backend verified map `vm` is available.
  bool get hasFreshBackendMap => _hasFreshBackendMapAt(wallClockSec());

  /// Active session verdict cached on this row (if unexpired at [_nowMono]).
  SessionVerdict? get activeSessionVerdict => _activeSessionVerdictAt(_nowMono);

  SessionVerdict? _activeSessionVerdictAt(Duration nowMono) {
    final sv = _sessionVerdict;
    if (sv == null || !sv.isFreshAt(nowMono)) {
      return null;
    }
    if (sv.maxSlots > 0 && _rec.max > 0 && sv.maxSlots != _rec.max) {
      return null;
    }
    if (!sv.mapSpoofing && sv.map.isNotEmpty && _rec.map.isNotEmpty) {
      if (sv.map != _rec.map.trim().toLowerCase()) {
        return null;
      }
    }
    return sv;
  }

  /// True when this row currently displays a backend or session occupancy override (with hideFakePlayers ON).
  bool get hasBackendOrSessionOverride {
    if (!_hideFakePlayersGlobal) return false;
    if (_backendVerdict == null && _sessionVerdict == null && _rec.extraBots <= 0) return false;
    final nowMono = _nowMono;
    final sv = _activeSessionVerdictAt(nowMono);
    if (!_clickGraceExpired && sv != null && sv.outcome == SessionVerdictOutcome.positive && sv.humans != null) {
      return true;
    }
    if ((!_clickGraceExpired || isBackendNonA2sProof) && _hasFreshBackendHumansAt(wallClockSec())) {
      return true;
    }
    if (!_clickGraceExpired && backendLegacyExtraBotsAt(nowMono) > 0) {
      return true;
    }
    return false;
  }

  /// Active legacy `f` extra-bots deduction at [nowMono] (0 when absent, expired, or superseded by fresh `h`).
  int backendLegacyExtraBotsAt(Duration nowMono) {
    final bv = _backendVerdict;
    if (bv != null) {
      if (_hasFreshBackendHumansAt(wallClockSec())) return 0;
      if (bv.legacyExtraBots <= 0) return 0;
      if (!_isBackendMaxSlotsCompatible(bv)) return 0;
      if (_backendMapInvalidated) return 0;
      if (_isBackendFeedRejected(bv)) return 0;
      final at = bv.legacyMono;
      if (at == null) return 0;
      final age = nowMono - at;
      if (age < Duration.zero || age >= feedExtraBotsTtl) return 0;
      final base = serverOccupancy(_rec, online: online);
      final declaredBots = (base.bots - _rec.extraBots).clamp(0, base.bots);
      final incomingMap = _rec.map.trim().toLowerCase();
      if (incomingMap.isNotEmpty && bv.legacyBaselineMap.isNotEmpty && incomingMap != bv.legacyBaselineMap) {
        return 0;
      }
      if (!_hasLiveAnswer) {
        return bv.legacyExtraBots;
      }
      final targetBots = math.max(declaredBots, bv.legacyBaselineBots);
      if (base.total == 0 ||
          declaredBots > bv.legacyBaselineBots ||
          base.total < targetBots ||
          (bv.legacyBaselinePlayers > targetBots && base.total * 2 < bv.legacyBaselinePlayers)) {
        return 0;
      }
      return (targetBots - declaredBots).clamp(0, bv.legacyExtraBots);
    }
    // Undated record without BackendVerdict: valid while extraBots sits directly on _rec
    // (untouched feed rows or synthetic test rows; live UDP answer() clears _rec.extraBots to 0).
    if (_rec.extraBots > 0 && _feedSnapshotStamp == null) {
      return _rec.extraBots.clamp(0, _rec.bots);
    }
    return 0;
  }

  /// Effective map displayed for this row: respects [hideFakePlayersGlobal], verified live map,
  /// session verified map, and unexpired backend `vm` before falling back to raw advertised map.
  String get displayMap {
    if (!_hideFakePlayersGlobal) {
      return _rec.map;
    }
    if (_liveHiddenFakes > 0 && _liveVariableTail && _liveAcceptedMap.isNotEmpty) {
      return _liveAcceptedMap;
    }
    final sv = _activeSessionVerdictAt(_nowMono);
    if (sv != null && sv.mapSpoofing && sv.displayMap.isNotEmpty) {
      return sv.displayMap;
    }
    if (_hasFreshBackendMapAt(wallClockSec())) {
      return _backendVerdict!.verifiedMap;
    }
    return _rec.map;
  }

  /// Updates the cached RAM session verdict and optional rejected feed generation on this row.
  bool setSessionVerdict(SessionVerdict? verdict, {int? rejectedFeedGen}) {
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    _sessionVerdict = verdict;
    if (verdict != null && verdict.outcome == SessionVerdictOutcome.positive) {
      _clickGraceExpired = false;
    }
    if (rejectedFeedGen != null && rejectedFeedGen > 0) {
      if (_rejectedFeedGen == null || rejectedFeedGen > _rejectedFeedGen!) {
        _rejectedFeedGen = rejectedFeedGen;
      }
    }
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// Records conclusive live-clean status scoped to controller [source] (refutes older backend `h`/`f` unless `sf & 4`).
  bool setLiveClean({required bool active, Object? source, int? rejectedFeedGen}) {
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    if (active) {
      (_liveCleanVotes ??= Set<Object>.identity()).add(source ?? this);
    } else if (source == null) {
      _liveCleanVotes = null;
    } else {
      _liveCleanVotes?.remove(source);
      if (_liveCleanVotes != null && _liveCleanVotes!.isEmpty) {
        _liveCleanVotes = null;
      }
    }
    if (rejectedFeedGen != null && rejectedFeedGen > 0) {
      if (_rejectedFeedGen == null || rejectedFeedGen > _rejectedFeedGen!) {
        _rejectedFeedGen = rejectedFeedGen;
      }
    }
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// Starts or maintains the bounded 8-second click grace on this row without resetting an active deadline.
  void startClickGrace({required Duration untilMono}) {
    _clickGraceExpired = false;
    _clickGraceUntilMono ??= untilMono;
    _invalidateRow(bumpDisplay: false);
  }

  /// Ends the 8-second click grace; when [expired] is true (timed out without live proof), falls back to raw live occupancy.
  bool clearClickGrace({bool expired = false}) {
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    _clickGraceUntilMono = null;
    _clickGraceExpired = expired;
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// True while the bounded 8-second click grace is active at [nowMono].
  bool isClickGraceActiveAt(Duration nowMono) =>
      _clickGraceUntilMono != null && nowMono < _clickGraceUntilMono!;

  /// Shifts the cached RAM session verdict monotonic timestamp forward by [delta] on pause resume
  /// (matching [SessionVerdictCache.shiftMono]), without shifting entries recorded after pause started.
  bool shiftSessionVerdictMono(Duration delta, {Duration? pauseStartedMono, Duration? nowMono}) {
    if (delta <= Duration.zero) return false;
    final sv = _sessionVerdict;
    if (sv == null) return false;
    if (pauseStartedMono != null && sv.observedMono > pauseStartedMono) {
      return false;
    }
    final shift = (nowMono != null && sv.observedMono + delta > nowMono)
        ? (nowMono > sv.observedMono ? nowMono - sv.observedMono : Duration.zero)
        : delta;
    if (shift <= Duration.zero) return false;
    _sessionVerdict = sv.shifted(shift);
    return true;
  }

  /// Invalidates backend `h`/`vm` and legacy `f` on a confirmed real map change (no-op when `sf & 2` is fresh).
  bool invalidateBackendMapChange() {
    if (isBackendMapSpoofed && (_backendVerdict?.isFreshAt(wallClockSec()) ?? false)) {
      return false;
    }
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    _backendMapInvalidated = true;
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// Checks whether a hard `vx` or monotonic session/legacy deadline crossed [nowUnixSec]/[nowMono]
  /// since the last cached [ServerRow] build. Returns true when displayed occupancy or map changed.
  bool checkVerdictExpiry(int nowUnixSec, {Duration? nowMono}) {
    final m = nowMono ?? _nowMono;
    if (_sessionVerdict != null && !_sessionVerdict!.isFreshAt(m)) {
      _sessionVerdict = null;
    }
    final bv = _backendVerdict;
    if (bv != null && bv.legacyExtraBots > 0 && bv.legacyMono != null) {
      final age = m - bv.legacyMono!;
      if (age >= feedExtraBotsTtl) {
        // Keep a stripped BackendVerdict instead of setting null so an unstamped record's raw _rec.extraBots
        // never reactivates via the undated fallback after its dated 15-minute TTL expires.
        _backendVerdict = BackendVerdict(
          verifiedHumans: bv.verifiedHumans,
          verifiedMap: bv.verifiedMap,
          spoofFlags: bv.spoofFlags,
          expiresAtSec: bv.expiresAtSec,
          feedGen: bv.feedGen,
          seedMaxSlots: bv.seedMaxSlots,
        );
      }
    }
    final curSig = _verdictStateSigAt(nowUnixSec, m);
    if (_rowVerdictSig == curSig && _row != null) {
      return false;
    }
    final prevRow = _row;
    _rowVerdictSig = curSig;
    _invalidateRow();
    if (prevRow == null) {
      return true;
    }
    final nextRow = row;
    return prevRow.humans != nextRow.humans ||
        prevRow.players != nextRow.players ||
        prevRow.map != nextRow.map;
  }

  /// True when an unexpired variable-tail live projection is currently active on this row.
  bool get hasVariableTailOverlay => _liveHiddenFakes > 0 && _liveVariableTail;

  /// Last live fake-player hidden count overlaid on this row (0 when none).
  int get liveHiddenFakes => _liveHiddenFakes;

  /// Monotonic timestamp when [liveHiddenFakes] was last refreshed.
  Duration? get liveHiddenFakesMono => _liveHiddenFakesMono;

  /// Soonest monotonic expiry timestamp among active live-overlay votes on this row, or null when none.
  Duration? get liveHiddenFakesExpiryMono => _liveHiddenFakesExpiryMono;

  /// Returns the active live fake-player hidden count at [nowMono], or 0 when absent or expired.
  int liveHiddenFakesAt(Duration nowMono) {
    if (_liveHiddenFakes <= 0 || _liveHiddenFakesMono == null) return 0;
    final exp = _liveHiddenFakesExpiryMono;
    if (exp != null) {
      if (nowMono < _liveHiddenFakesMono! || nowMono >= exp) return 0;
      return _liveHiddenFakes;
    }
    final age = nowMono - _liveHiddenFakesMono!;
    if (age < Duration.zero || age >= liveHiddenFakesTtl) return 0;
    return _liveHiddenFakes;
  }

  static Duration _voteExpiry(_LiveOverlayVote v) => v.bridgeUntilMono ?? (v.mono + liveHiddenFakesTtl);

  void _recomputeLiveOverlay({Duration? nowMono}) {
    final votes = _liveOverlayVotes;
    if (votes == null || votes.isEmpty) {
      _liveHiddenFakes = 0;
      _liveHumansAtCommit = -1;
      _liveDeclaredBotsAtCommit = 0;
      _liveVariableTail = false;
      _liveAcceptedMap = '';
      _liveHiddenFakesMono = null;
      _liveHiddenFakesExpiryMono = null;
      _liveHiddenFakesMap = '';
      _liveHiddenFakesMaxSlots = 0;
      _liveHiddenFakesExemptMapClear = false;
      return;
    }
    if (nowMono != null) {
      votes.removeWhere((_, v) {
        if (v.hidden <= 0) return true;
        if (v.bridgeUntilMono != null) {
          return nowMono >= v.bridgeUntilMono!;
        }
        final age = nowMono - v.mono;
        return age < Duration.zero || age >= liveHiddenFakesTtl;
      });
    }
    if (votes.isEmpty) {
      _liveOverlayVotes = null;
      _liveHiddenFakes = 0;
      _liveHumansAtCommit = -1;
      _liveDeclaredBotsAtCommit = 0;
      _liveVariableTail = false;
      _liveAcceptedMap = '';
      _liveHiddenFakesMono = null;
      _liveHiddenFakesExpiryMono = null;
      _liveHiddenFakesMap = '';
      _liveHiddenFakesMaxSlots = 0;
      _liveHiddenFakesExemptMapClear = false;
      return;
    }
    _LiveOverlayVote? bestCoherent;
    _LiveOverlayVote? bestLegacy;
    Duration? soonestExpiry;
    var anyExempt = false;
    var anyVariableTail = false;
    for (final v in votes.values) {
      if (v.exemptMapClear) anyExempt = true;
      if (v.variableTail) anyVariableTail = true;
      final exp = _voteExpiry(v);
      if (soonestExpiry == null || exp < soonestExpiry) {
        soonestExpiry = exp;
      }
      if (v.humansAtCommit >= 0) {
        if (bestCoherent == null ||
            v.mono > bestCoherent.mono ||
            (v.mono == bestCoherent.mono && v.seq > bestCoherent.seq)) {
          bestCoherent = v;
        }
      } else {
        if (bestLegacy == null ||
            v.hidden > bestLegacy.hidden ||
            (v.hidden == bestLegacy.hidden &&
                (v.mono > bestLegacy.mono || (v.mono == bestLegacy.mono && v.seq > bestLegacy.seq)))) {
          bestLegacy = v;
        }
      }
    }
    final picked = bestCoherent ?? bestLegacy!;
    _liveHiddenFakes = picked.hidden;
    _liveHumansAtCommit = picked.humansAtCommit;
    _liveDeclaredBotsAtCommit = picked.declaredBotsAtCommit;
    _liveVariableTail = bestCoherent != null ? picked.variableTail : (anyVariableTail || picked.variableTail);
    _liveAcceptedMap = picked.displayMap;
    _liveHiddenFakesMono = picked.mono;
    _liveHiddenFakesExpiryMono = soonestExpiry;
    _liveHiddenFakesMap = picked.map;
    _liveHiddenFakesMaxSlots = picked.maxSlots;
    _liveHiddenFakesExemptMapClear = bestCoherent != null ? picked.exemptMapClear : anyExempt;
  }

  bool _clearLiveOverlayFields() {
    if (_liveHiddenFakes == 0 && _liveHiddenFakesMono == null && (_liveOverlayVotes?.isEmpty ?? true)) return false;
    _liveOverlayVotes = null;
    _liveHiddenFakes = 0;
    _liveHumansAtCommit = -1;
    _liveDeclaredBotsAtCommit = 0;
    _liveVariableTail = false;
    _liveAcceptedMap = '';
    _liveHiddenFakesMono = null;
    _liveHiddenFakesExpiryMono = null;
    _liveHiddenFakesMap = '';
    _liveHiddenFakesMaxSlots = 0;
    _liveHiddenFakesExemptMapClear = false;
    _invalidateRow();
    return true;
  }

  /// Shifts active live-overlay monotonic timestamps forward by [delta] (used to freeze overlay TTL while playing).
  /// When [pauseStartedMono] and [nowMono] are provided, votes recorded after pause started (e.g. while alt-tabbed
  /// on another server) are NOT shifted into the future.
  void shiftLiveOverlayMono(Duration delta, {Duration? pauseStartedMono, Duration? nowMono}) {
    if (delta <= Duration.zero) return;
    final votes = _liveOverlayVotes;
    if (votes == null || votes.isEmpty) return;
    var shiftedAny = false;
    for (final k in votes.keys.toList()) {
      final v = votes[k]!;
      if (pauseStartedMono != null && v.mono > pauseStartedMono) {
        continue;
      }
      final shift = (nowMono != null && v.mono + delta > nowMono)
          ? (nowMono > v.mono ? nowMono - v.mono : Duration.zero)
          : delta;
      if (shift <= Duration.zero) continue;
      shiftedAny = true;
      votes[k] = (
        hidden: v.hidden,
        humansAtCommit: v.humansAtCommit,
        declaredBotsAtCommit: v.declaredBotsAtCommit,
        rawAtCommit: v.rawAtCommit,
        mono: v.mono + shift,
        seq: v.seq,
        bridgeUntilMono: v.bridgeUntilMono == null ? null : v.bridgeUntilMono! + shift,
        map: v.map,
        displayMap: v.displayMap,
        maxSlots: v.maxSlots,
        variableTail: v.variableTail,
        exemptMapClear: v.exemptMapClear,
      );
    }
    if (shiftedAny) {
      _recomputeLiveOverlay();
    }
  }

  /// Sets or updates the transient live fake-player overlay on this row without mutating [rec].
  /// Keeps one vote per active controller [source]; coherent commits (`humansAtCommit >= 0`) select
  /// the newest coherent commit by `(mono, seq)` so sibling controllers never cross-subtract counts.
  /// Returns true when displayed occupancy or accepted map changed.
  bool setLiveHiddenFakes(
    int hidden, {
    required Duration mono,
    Object? source,
    String map = '',
    int maxSlots = 0,
    bool exemptMapClear = false,
    Duration? bridgeUntilMono,
    int humansAtCommit = -1,
    int declaredBotsAtCommit = 0,
    int rawAtCommit = -1,
    bool variableTail = false,
  }) {
    final next = hidden > 0 ? hidden : 0;
    if (next == 0) {
      return clearLiveHiddenFakes(source: source ?? this, nowMono: mono);
    }
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    final votes = _liveOverlayVotes ??= Map<Object, _LiveOverlayVote>.identity();
    final trimmedMap = map.trim();
    votes[source ?? this] = (
      hidden: next,
      humansAtCommit: humansAtCommit,
      declaredBotsAtCommit: declaredBotsAtCommit,
      rawAtCommit: rawAtCommit,
      mono: mono,
      seq: ++_liveOverlaySeq,
      bridgeUntilMono: bridgeUntilMono,
      map: trimmedMap.toLowerCase(),
      displayMap: trimmedMap,
      maxSlots: maxSlots,
      variableTail: variableTail,
      exemptMapClear: exemptMapClear,
    );
    _recomputeLiveOverlay(nowMono: mono);
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// Prunes only expired live-overlay votes at [nowMono], recomputing the surviving overlay.
  /// Returns true when effective occupancy or displayed map changed.
  bool pruneExpiredLiveOverlay(Duration nowMono) {
    if (_liveHiddenFakes == 0 && _liveHiddenFakesMono == null && (_liveOverlayVotes?.isEmpty ?? true)) {
      return false;
    }
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    _recomputeLiveOverlay(nowMono: nowMono);
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  /// Clears any transient live fake-player overlay on this row (or only [source]'s vote when provided).
  /// Returns true when effective occupancy or displayed map changed.
  bool clearLiveHiddenFakes({Object? source, Duration? nowMono}) {
    if (_liveHiddenFakes == 0 && _liveHiddenFakesMono == null && (_liveOverlayVotes?.isEmpty ?? true)) {
      return false;
    }
    final before = _effectiveOccupancy();
    final beforeMap = displayMap;
    if (source == null) {
      _clearLiveOverlayFields();
    } else {
      _liveOverlayVotes?.remove(source);
      _recomputeLiveOverlay(nowMono: nowMono);
    }
    final after = _effectiveOccupancy();
    final changed = before.humans != after.humans ||
        before.bots != after.bots ||
        before.total != after.total ||
        displayMap != beforeMap;
    if (changed) {
      _invalidateRow();
    }
    return changed;
  }

  static bool _isFreshFeedRecord(ServerRecord f, {bool? fromFeed}) =>
      fromFeed ?? (f.pingMs == 0 && (f.playersExcludeBots || !f.infoOnly));

  bool _isStaleFeedStamp(DateTime? snapshotStamp) =>
      snapshotStamp != null && _feedSnapshotStamp != null && !snapshotStamp.isAfter(_feedSnapshotStamp!);

  void _clearFeedExtraBots({DateTime? snapshotStamp, bool clearAllBackend = false}) {
    if (_isStaleFeedStamp(snapshotStamp)) return;
    if (snapshotStamp != null) {
      _feedSnapshotStamp = snapshotStamp;
    }
    final bv = _backendVerdict;
    if (!clearAllBackend && bv != null && (bv.verifiedHumans != null || bv.verifiedMap.isNotEmpty || bv.spoofFlags != 0)) {
      _backendVerdict = BackendVerdict(
        verifiedHumans: bv.verifiedHumans,
        verifiedMap: bv.verifiedMap,
        spoofFlags: bv.spoofFlags,
        expiresAtSec: bv.expiresAtSec,
        feedGen: bv.feedGen,
        seedMaxSlots: bv.seedMaxSlots,
      );
      _invalidateRow();
    } else if (bv != null) {
      _backendVerdict = null;
      _backendMapInvalidated = false;
      _rowVerdictSig = -1;
      _invalidateRow();
    }
  }

  void _seedBackendVerdict(
    ServerRecord f, {
    Duration? mono,
    DateTime? snapshotStamp,
    int feedGen = 0,
  }) {
    if (_isStaleFeedStamp(snapshotStamp)) {
      return;
    }
    final isNewerFeed = snapshotStamp != null &&
        (_feedSnapshotStamp == null || snapshotStamp.isAfter(_feedSnapshotStamp!));
    if (snapshotStamp != null) {
      _feedSnapshotStamp = snapshotStamp;
    }
    final hasVx = f.verdictExpiresAt != null && f.verdictExpiresAt! > 0;
    final h = hasVx ? f.verifiedHumans : null;
    final vm = hasVx ? f.verifiedMap : '';
    final sf = f.spoofFlags;
    // Retain independently timestamped legacy f even when h exists so vx expiry can fall back to still-valid f.
    final clampedExtra = f.bots > 0 ? f.extraBots.clamp(0, f.bots) : 0;
    final occ = serverOccupancy(f);
    final prev = _backendVerdict;
    final nextFeedGen = feedGen > 0 ? feedGen : (prev?.feedGen ?? 0);
    if (h == null && vm.isEmpty && sf == 0 && clampedExtra <= 0) {
      if (isNewerFeed || prev != null) {
        _backendVerdict = null;
        _backendMapInvalidated = false;
        _rowVerdictSig = -1;
        _invalidateRow();
      }
      return;
    }
    _backendVerdict = BackendVerdict(
      verifiedHumans: h,
      verifiedMap: vm,
      spoofFlags: sf,
      expiresAtSec: (h != null || vm.isNotEmpty) ? f.verdictExpiresAt : null,
      feedGen: nextFeedGen,
      seedMaxSlots: f.max > 0 ? f.max : 0,
      legacyExtraBots: clampedExtra,
      legacyBaselinePlayers: clampedExtra > 0 ? occ.total : 0,
      legacyBaselineBots: clampedExtra > 0 ? f.bots.clamp(0, occ.total) : 0,
      legacyBaselineMap: clampedExtra > 0 ? f.map.trim().toLowerCase() : '',
      legacyMono: clampedExtra > 0 ? (mono ?? prev?.legacyMono) : null,
    );
    if (isNewerFeed || prev == null || nextFeedGen > prev.feedGen) {
      _backendMapInvalidated = false;
      _clickGraceExpired = false;
      if (prev != null && nextFeedGen > prev.feedGen) {
        _liveCleanVotes = null;
      }
    }
    _rowVerdictSig = -1;
    _invalidateRow();
  }

  void _seedFeedExtraBots(ServerRecord f, Duration mono, {DateTime? snapshotStamp, int feedGen = 0}) {
    if (_isStaleFeedStamp(snapshotStamp)) {
      return;
    }
    final clampedExtra = f.bots > 0 ? f.extraBots.clamp(0, f.bots) : 0;
    if (clampedExtra <= 0) {
      _clearFeedExtraBots(snapshotStamp: snapshotStamp, clearAllBackend: true);
      return;
    }
    final occ = serverOccupancy(f);
    if (snapshotStamp != null) {
      _feedSnapshotStamp = snapshotStamp;
    }
    final prev = _backendVerdict;
    final nextFeedGen = feedGen > 0 ? feedGen : (prev?.feedGen ?? 0);
    // Replace the entire backend slot atomically on a fresh legacy-only feed snapshot.
    _backendVerdict = BackendVerdict(
      spoofFlags: f.spoofFlags,
      feedGen: nextFeedGen,
      seedMaxSlots: f.max > 0 ? f.max : 0,
      legacyExtraBots: clampedExtra,
      legacyBaselinePlayers: occ.total,
      legacyBaselineBots: f.bots.clamp(0, occ.total),
      legacyBaselineMap: f.map.trim().toLowerCase(),
      legacyMono: mono,
    );
    _backendMapInvalidated = false;
    _clickGraceExpired = false;
    if (prev != null && nextFeedGen > prev.feedGen) {
      _liveCleanVotes = null;
    }
    _rowVerdictSig = -1;
    _invalidateRow();
  }

  /// Seeds or clears backend verdict / legacy extra-bot baseline from a fresh feed snapshot without replacing [rec].
  void seedFeedExtraBots(ServerRecord f, Duration mono, {DateTime? snapshotStamp, int feedGen = 0}) {
    final hasNewVerdict = f.verifiedHumans != null ||
        f.verifiedMap.isNotEmpty ||
        f.spoofFlags != 0 ||
        f.verdictExpiresAt != null;
    if (hasNewVerdict) {
      _seedBackendVerdict(f, mono: mono, snapshotStamp: snapshotStamp, feedGen: feedGen);
    } else if (f.extraBots > 0 && _isFreshFeedRecord(f, fromFeed: true)) {
      _seedFeedExtraBots(f, mono, snapshotStamp: snapshotStamp, feedGen: feedGen);
    } else if (f.pingMs == 0 && (f.playersExcludeBots || snapshotStamp != null || feedGen > 0)) {
      _clearFeedExtraBots(snapshotStamp: snapshotStamp, clearAllBackend: true);
    }
  }

  ServerRecord _rec;

  /// Address of the query (game port or its own query port).
  Endpoint query;

  int _no = 0;

  /// Arrival order (sort ties keep it).
  int get no => _no;
  set no(int v) {
    if (_no != v) {
      _no = v;
      _invalidateRow();
    }
  }

  /// False until the first answer came (players "?").
  bool asked;

  /// False after a query failed.
  bool online;

  bool _pending = false;

  /// 05 L0: listed by a source in a running scan, no answer yet (latency "...", no version).
  bool get pending => _pending;
  set pending(bool v) {
    if (_pending != v) {
      _pending = v;
      _invalidateRow();
    }
  }

  /// Title of a list or history entry (search and export).
  String title;

  /// Reason of the fake rules; null = not fake.
  String? fake;

  /// Fake reason detected from a live A2S_PLAYER query (preserved across judgeRows passes).
  String? liveFakeReason;

  /// Last known connected player names (stripped of colour codes) for player/buddy filtering.
  List<String> playerNames = const <String>[];

  void setPlayers(Iterable<PlayerInfo> players, {int reportedCount = -1}) {
    final names = <String>[
      for (final p in players)
        if (p.name.trim().isNotEmpty) Q3Text.plain(p.name),
    ];
    if (names.isEmpty && reportedCount != 0) {
      return;
    }
    playerNames = names;
    _invalidateRow();
  }

  /// Answers of this session, newest last (latency graph, tooltip): 0 = no answer.
  final List<int> pings = <int>[];

  /// When this row was last asked (Lists and History auto refresh).
  DateTime? askedAt;

  /// When its server last answered (Zandronum detail, 06 S13a); null: not in this session.
  DateTime? answeredAt;

  /// The same two moments in running time (05 L32a): how old an answer is never hangs on the system clock.
  Duration? askedMono, answeredMono;

  /// Consecutive silent probes in the current session (used for dead-row backoff in viewport refresh).
  int consecutiveSilent = 0;

  /// Last stats snapshot counted into [ServersModel]'s visible totals (for O(1) incremental updates).
  int statsEpoch = -1;
  bool countedLive = false;
  int countedPlayers = 0;
  bool countedQueued = false;

  /// Monotonic stamp updated when [ServersModel.rowTouched] patches this row in place.
  int touchGen = 0;

  ServerRow? _row;
  FakeItem? _fakeItem;
  String? _fakeItemFamily;

  /// True when the last [rec] update changed [ServerRecord.mode] and mode dropdown choices should refresh.
  bool modeDirty = false;

  /// True when the last [rec] update changed [effectiveRecordVersion] and version dropdown choices should refresh.
  bool versionDirty = false;

  ServerRecord get rec => _rec;
  set rec(ServerRecord r) {
    if (r.mode != _rec.mode) {
      modeDirty = true;
    }
    if (effectiveRecordVersion(r) != effectiveRecordVersion(_rec)) {
      versionDirty = true;
    }
    if (r.host != _rec.host || r.port != _rec.port) {
      _key = null;
      _address = null;
    } else if (r.invite != _rec.invite) {
      _key = null;
      _address = null;
    } else if (r.joinCode != _rec.joinCode || r.game != _rec.game || r.gameKey != _rec.gameKey) {
      _address = null;
    }
    _rec = r;
    _invalidateRow();
    _fakeItem = null;
    _fakeItemFamily = null;
  }

  /// Cached [FakeItem] for the current [rec] and [family], cleared whenever [rec] changes.
  FakeItem fakeItem({String family = ''}) {
    final cached = _fakeItem;
    if (cached != null && _fakeItemFamily == family) {
      return cached;
    }
    _fakeItemFamily = family;
    return _fakeItem = fakeItemOf(_rec, family: family);
  }

  /// "host:port" (lower case), an invite only row its invite code (03 rule 23a); made once (L0: 10,000 rows look rows up by it every frame).
  String get key => _key ??= recKey(_rec);
  String? _key;

  /// Display and copyable server address: WARDOGS Join Code, OpenTTD invite code, or `host:port`.
  String get address => _address ??= _displayAddressOf(_rec);
  String? _address;

  /// The core row: filters, sorting, players text (L1, L12).
  ServerRow get row {
    final curVerdictSig = (_backendVerdict != null || _sessionVerdict != null)
        ? _verdictStateSigAt(wallClockSec(), _nowMono)
        : 0;
    final cached = _row;
    if (cached != null && _rowGen == _displayGen && _rowVerdictSig == curVerdictSig) {
      return cached;
    }
    _rowGen = _displayGen;
    _rowVerdictSig = curVerdictSig;
    return _row = _buildRow();
  }

  /// Single-source occupancy resolver (Blueprint Section 4.1):
  /// `live positive > live clean (unless sf & 4) > RAM session cache > fresh feed h (now < vx) > legacy f > raw`.
  /// Never sums or combines two sources via `math.max`.
  ({int humans, int bots, int total, bool full, bool certainBots}) _effectiveOccupancy({bool? hideFakePlayers}) {
    final hide = hideFakePlayers ?? _hideFakePlayersGlobal;
    final base = serverOccupancy(_rec, online: online);
    final declaredBots = (base.bots - _rec.extraBots).clamp(0, base.bots);
    final rawHumans = (base.total - declaredBots).clamp(0, base.total);
    final mx = _rec.max < 0 ? 0 : _rec.max;
    final int effectiveHumans;
    if (!hide) {
      effectiveHumans = rawHumans;
    } else if (_liveHiddenFakes > 0) {
      // Priority 2: Conclusive live positive (strictly single-source live).
      if (_liveHumansAtCommit >= 0 && (_liveVariableTail || _liveDeclaredBotsAtCommit == declaredBots)) {
        effectiveHumans = _liveVariableTail
            ? _liveHumansAtCommit.clamp(0, rawHumans)
            : (rawHumans - _liveHiddenFakes).clamp(0, rawHumans);
      } else {
        effectiveHumans = (rawHumans - _liveHiddenFakes).clamp(0, rawHumans);
      }
    } else if (_liveCleanActive && !isBackendNonA2sProof) {
      // Priority 3: Conclusive live clean (suppresses older backend h and legacy f unless sf & 4).
      effectiveHumans = rawHumans;
    } else {
      final nowMono = _nowMono;
      final sv = _activeSessionVerdictAt(nowMono);
      if (!_clickGraceExpired && sv != null && sv.outcome == SessionVerdictOutcome.positive && sv.humans != null) {
        // Priority 4a: Unexpired positive RAM session cache entry (suppressed if click grace expired unconfirmed).
        final cap = _hasLiveAnswer
            ? rawHumans
            : (mx > 0 ? math.max(0, mx - declaredBots) : math.max(rawHumans, sv.humans!));
        effectiveHumans = sv.humans!.clamp(0, cap);
      } else if (sv != null && sv.outcome == SessionVerdictOutcome.clean && !isBackendNonA2sProof) {
        // Priority 4b: Unexpired clean RAM session cache entry (unless sf & 4).
        effectiveHumans = rawHumans;
      } else if ((!_clickGraceExpired || isBackendNonA2sProof) && _hasFreshBackendHumansAt(wallClockSec())) {
        // Priority 5: Unexpired compatible backend h (now < vx).
        final h = _backendVerdict!.verifiedHumans!;
        if (_hasLiveAnswer) {
          effectiveHumans = math.min(h, rawHumans);
        } else {
          final cap = mx > 0 ? math.max(0, mx - declaredBots) : math.max(rawHumans, h);
          effectiveHumans = h.clamp(0, cap);
        }
      } else if (!_clickGraceExpired) {
        // Priority 6: Unexpired compatible legacy f (never combined with live or h).
        final legacyF = backendLegacyExtraBotsAt(nowMono);
        effectiveHumans = (rawHumans - legacyF).clamp(0, rawHumans);
      } else {
        // Priority 7: Raw live fallback after click grace expiry without live proof.
        effectiveHumans = rawHumans;
      }
    }
    final effectiveBots = declaredBots;
    final effectiveTotal = effectiveHumans + effectiveBots;
    final hasBots = effectiveBots > 0;
    final full = online &&
        mx > 0 &&
        effectiveTotal >= mx &&
        !(hasBots && effectiveHumans < mx && (effectiveTotal > mx || effectiveHumans == 0));
    final cert = effectiveBots > 0 && (botsCertain(_rec) || _rec.playersExcludeBots || _rec.bots > _rec.players);
    return (
      humans: effectiveHumans,
      bots: effectiveBots,
      total: effectiveTotal,
      full: full,
      certainBots: cert,
    );
  }

  ServerRow _buildRow() {
    final occ = _effectiveOccupancy();
    final mx = _rec.max < 0 ? 0 : _rec.max;
    final playersStr = occ.bots > 0 ? '${occ.humans} (${occ.total}) / $mx' : '${occ.humans} / $mx';
    int? slotsCur;
    int? slotsMax;
    int? humansVal;
    if (!asked) {
      slotsCur = 0;
      slotsMax = 0;
      humansVal = 0;
    } else if (_rec.players >= 0 &&
        _rec.bots >= 0 &&
        _rec.max >= 0 &&
        _rec.players <= 100000000 &&
        _rec.bots <= 100000000 &&
        _rec.max <= 100000000) {
      slotsMax = _rec.max;
      slotsCur = occ.total;
      humansVal = occ.humans;
    }
    final effectivePing = shownPing;
    final pingVal = effectivePing <= 0 ? -1 : (effectivePing <= 2147483647 ? effectivePing : null);
    return ServerRow(
      name: _rec.name.isEmpty ? address : _rec.name,
      game: _rec.game,
      players: asked ? playersStr : '?',
      map: displayMap,
      latency: effectivePing > 0 ? '$effectivePing' : '',
      online: online,
      pending: _pending,
      host: _rec.host,
      port: _rec.port,
      title: title,
      locked: _rec.password,
      mode: _rec.mode,
      region: _rec.region,
      queue: _rec.queue,
      qport: _rec.queryPort,
      version: effectiveRecordVersion(_rec),
      folder: _rec.folder,
      proto: _rec.proto,
      invite: _rec.invite,
      joinCode: _rec.joinCode,
      botsByServer: occ.certainBots,
      bots: asked ? occ.bots : 0,
      playerNames: playerNames,
      rehldsWon: _rec.rehldsWon,
      no: no,
      pingValue: pingVal,
      slotsCur: slotsCur,
      slotsMax: slotsMax,
      humansValue: humansVal,
    );
  }

  /// Players without bots, bots, slots (canonical occupancy with transient live fake-bot overlay).
  int get humans => _effectiveOccupancy().humans;
  int get bots => _effectiveOccupancy().bots;
  int get total => _effectiveOccupancy().total;
  int get slots => _rec.max;
  bool get empty => asked && total == 0;

  int _shownPing = -1;
  int _shownPingLen = 0;

  void _syncShownPing() {
    if (_shownPingLen == pings.length) return;
    var prev = -1;
    var p0 = 0;
    var p1 = 0;
    var p2 = 0;
    for (var i = 0; i < pings.length; i++) {
      p0 = p1;
      p1 = p2;
      p2 = pings[i];
      var best = 0;
      if (p0 > 0) best = p0;
      if (p1 > 0 && (best == 0 || p1 < best)) best = p1;
      if (p2 > 0 && (best == 0 || p2 < best)) best = p2;
      if (best > 0) prev = best;
    }
    _shownPing = prev;
    _shownPingLen = pings.length;
  }

  static final RegExp _bareProtoRx = RegExp(r'^\(?P\d+\)?$');

  void _recordPing(int ms) {
    if (_shownPingLen != pings.length) {
      _syncShownPing();
    }
    final prevShown = shownPing;
    pings.add(ms);
    if (pings.length > 200) {
      pings.removeRange(0, pings.length - 200);
    }
    final n = pings.length;
    var best = 0;
    final start = n > 3 ? n - 3 : 0;
    for (var i = n - 1; i >= start; i--) {
      final v = pings[i];
      if (v > 0 && (best == 0 || v < best)) {
        best = v;
      }
    }
    if (best > 0) {
      _shownPing = best;
    }
    _shownPingLen = n;
    if (shownPing != prevShown) {
      _invalidateRow();
    }
  }

  /// Smoothed latency matching the Preview pane: last [latencyShown] value once at least two samples exist, else [rec.pingMs].
  int get shownPing {
    if (pings.length >= 2) {
      if (_shownPingLen != pings.length) {
        _syncShownPing();
      }
      if (_shownPing > 0) {
        return _shownPing;
      }
    }
    return _rec.pingMs;
  }

  /// A new answer: keeps the shown fields of L26 (map and mode only when sent, ping only above 0).
  /// When [infoOnly] is true (single-packet viewport/quick refresh), unexpired variable-tail overlays and
  /// verified maps stay protected from spoofed raw swings without extending the overlay TTL.
  void answer(
    ServerRecord f, {
    DateTime? at,
    Duration? mono,
    bool recordPing = true,
    bool allowPortRebind = true,
    bool? fromFeed,
    Duration? feedExtraBotsMono,
    DateTime? feedSnapshotStamp,
    int feedGen = 0,
    bool infoOnly = false,
  }) {
    if (recordPing && f.pingMs > 0) {
      _recordPing(f.pingMs);
    }
    // A row listed by a master that names the query port (GameSpy and UT2004 games; 05 L0 pending rows) takes the game
    // port of its first answer: with the query port as its address, details and joins would go to the wrong port
    // (UT2004: "The server did not answer"). An answered row keeps its address.
    // Also a row kept in the cache whose address is the very query port the answer names.
    final byQuery = allowPortRebind && f.port > 0 && f.port != _rec.port && (f.queryPort == _rec.port || (pending && query.port == _rec.port));
    final nextVer = _resolveAnswerVersion(f, _rec);
    final sameForListed = f.players >= fakePlayerClaim &&
        f.players == _rec.players &&
        (f.map.isEmpty || _rec.map.isEmpty || f.map == _rec.map);
    final nextMode = _resolveAnswerMode(f, _rec);
    final sameFolder = f.folder.isEmpty || _rec.folder.isEmpty || f.folder.toLowerCase() == _rec.folder.toLowerCase();
    final sameGame = f.game.isEmpty || _rec.game.isEmpty || f.game.toLowerCase() == _rec.game.toLowerCase();
    final prevKeywords = _rec.raw?['keywords'] ?? '';
    final incomingKeywords = f.raw?['keywords'] ?? '';
    Map<String, String>? nextRaw = f.raw;
    if (incomingKeywords.isEmpty &&
        prevKeywords.isNotEmpty &&
        sameFolder &&
        sameGame &&
        recordUsesKeywordsForVersion(_rec)) {
      final merged = ciMap<String>();
      if (f.raw != null) {
        merged.addAll(f.raw!);
      }
      merged['keywords'] = prevKeywords;
      nextRaw = merged;
    }
    final nowMono = mono ?? _nowMono;
    final isFreshFeed = _isFreshFeedRecord(f, fromFeed: fromFeed);
    final hasIncomingVerdict = f.verifiedHumans != null ||
        f.verifiedMap.isNotEmpty ||
        f.spoofFlags != 0 ||
        f.verdictExpiresAt != null;
    var nextBots = f.bots;
    var nextExtraBots = f.bots > 0 ? f.extraBots.clamp(0, f.bots) : 0;
    var nextBotsByServer = f.botsByServer;
    if (isFreshFeed) {
      if (hasIncomingVerdict) {
        _seedBackendVerdict(f, mono: feedExtraBotsMono ?? nowMono, snapshotStamp: feedSnapshotStamp, feedGen: feedGen);
      } else if (nextExtraBots > 0) {
        _seedFeedExtraBots(f, feedExtraBotsMono ?? nowMono, snapshotStamp: feedSnapshotStamp, feedGen: feedGen);
      } else {
        _clearFeedExtraBots(snapshotStamp: feedSnapshotStamp, clearAllBackend: true);
      }
    } else {
      _hasLiveAnswer = true;
      if (hasIncomingVerdict && _backendVerdict == null) {
        _seedBackendVerdict(f, mono: feedExtraBotsMono ?? nowMono, snapshotStamp: feedSnapshotStamp, feedGen: feedGen);
      }
      // Keep live ServerRecord pure: never carry legacy feed extraBots into _rec.bots/_rec.extraBots.
      final declaredBots = nextExtraBots > 0 ? (f.bots - nextExtraBots).clamp(0, f.bots) : f.bots;
      final declaredBotsByServer = nextExtraBots > 0 ? (declaredBots > 0 && f.botsByServer) : f.botsByServer;
      nextBots = declaredBots;
      nextExtraBots = 0;
      nextBotsByServer = declaredBotsByServer;
      final bv = _backendVerdict;
      if (bv != null) {
        final incomingMap = f.map.trim().toLowerCase();
        final legacyActive = bv.verifiedHumans == null && bv.legacyExtraBots > 0;
        if (legacyActive) {
          final mapChanged = incomingMap.isNotEmpty && bv.legacyBaselineMap.isNotEmpty && incomingMap != bv.legacyBaselineMap;
          final age = bv.legacyMono != null ? (nowMono - bv.legacyMono!) : feedExtraBotsTtl;
          final ttlValid = bv.legacyMono != null && age >= Duration.zero && age < feedExtraBotsTtl;
          final targetBots = math.max(declaredBots, bv.legacyBaselineBots);
          final occupancyCollapsed =
              f.players < targetBots || (bv.legacyBaselinePlayers > targetBots && f.players * 2 < bv.legacyBaselinePlayers);
          if (f.players == 0 || mapChanged || declaredBots > bv.legacyBaselineBots || !ttlValid || occupancyCollapsed) {
            _clearFeedExtraBots();
          }
        }
      }
    }
    var preserveVerifiedMap = false;
    if (_liveHiddenFakes > 0) {
      final exp = _liveHiddenFakesExpiryMono;
      final expired = exp != null
          ? nowMono >= exp
          : (_liveHiddenFakesMono == null || nowMono < _liveHiddenFakesMono! || (nowMono - _liveHiddenFakesMono!) >= liveHiddenFakesTtl);
      if (expired) {
        _recomputeLiveOverlay(nowMono: nowMono);
      }
    }
    if (_liveHiddenFakes > 0) {
      final incomingMap = f.map.trim().toLowerCase();
      final maxChanged = f.max > 0 &&
          _liveHiddenFakesMaxSlots > 0 &&
          f.max != _liveHiddenFakesMaxSlots;
      if (f.players == 0 || maxChanged) {
        _clearLiveOverlayFields();
      } else if (infoOnly && _liveVariableTail) {
        // Unexpired variable-tail overlay: single-packet INFO probe must not wipe the overlay on
        // spoofed decoy maps or extend its 60s TTL; preserve verified map for display.
        preserveVerifiedMap = _liveAcceptedMap.isNotEmpty;
      } else {
        final mapChanged = !_liveHiddenFakesExemptMapClear &&
            incomingMap.isNotEmpty &&
            _liveHiddenFakesMap.isNotEmpty &&
            incomingMap != _liveHiddenFakesMap;
        if (mapChanged) {
          // Clear non-bridge votes on map change and keep bounded bridge votes until their deadline.
          _liveOverlayVotes?.removeWhere((_, v) => v.bridgeUntilMono == null);
          _recomputeLiveOverlay(nowMono: nowMono);
        }
      }
    }
    final mtaNoneMap = f.map.isEmpty && (f.raw?['map']?.trim().toLowerCase() == 'none');
    final nextMap = preserveVerifiedMap
        ? _liveAcceptedMap
        : (mtaNoneMap ? '' : (f.map.isEmpty ? _rec.map : f.map));
    rec = f.copyWith(
      host: _rec.host,
      port: byQuery ? f.port : _rec.port,
      name: f.name.isEmpty ? _rec.name : f.name,
      max: f.max,
      map: nextMap,
      mode: nextMode,
      region: f.region.isEmpty ? _rec.region : f.region,
      queue: f.queue,
      bots: nextBots,
      extraBots: nextExtraBots,
      botsByServer: nextBotsByServer,
      version: nextVer,
      raw: nextRaw,
      folder: f.folder.isEmpty ? _rec.folder : f.folder,
      desc: f.desc.isEmpty ? _rec.desc : f.desc,
      appId: f.appId > 0 ? f.appId : (sameFolder ? _rec.appId : 0),
      proto: f.proto > 0 ? f.proto : _rec.proto,
      pingMs: f.pingMs > 0 ? f.pingMs : _rec.pingMs,
      game: f.game.isEmpty ? _rec.game : f.game,
      gameKey: f.gameKey.isEmpty ? _rec.gameKey : f.gameKey,
      queryPort: f.queryPort > 0 ? f.queryPort : (byQuery ? query.port : _rec.queryPort),
      joinCode: f.joinCode.isEmpty ? _rec.joinCode : f.joinCode,
      listed: f.listed >= 0 ? f.listed : (sameForListed ? _rec.listed : -1),
      rehldsWon: f.rehldsWon ?? _rec.rehldsWon,
    );
    asked = true;
    online = true;
    pending = false;
    consecutiveSilent = 0;
    askedAt = at ?? askedAt;
    answeredAt = at ?? answeredAt;
    askedMono = mono ?? askedMono;
    answeredMono = mono ?? answeredMono;
  }

  static String _resolveAnswerVersion(ServerRecord f, ServerRecord cur) {
    final strippedNew = stripRehldsWonVersion(f.version).trim();
    final strippedCur = stripRehldsWonVersion(cur.version).trim();
    final degradedProto = strippedNew.isEmpty || _bareProtoRx.hasMatch(strippedNew);
    final isP0 = strippedNew == 'P0' || strippedNew == '(P0)';
    final curIsP0 = strippedCur == 'P0' || strippedCur == '(P0)';
    final hasRealVer = strippedCur.isNotEmpty && !_bareProtoRx.hasMatch(strippedCur);
    final keepCurVer = f.version.isEmpty ||
        (degradedProto && hasRealVer) ||
        (f.proto == 0 && isP0 && strippedCur.isNotEmpty && !curIsP0);
    return keepCurVer
        ? cur.version
        : (isRehldsWonVersion(cur.version) && !isRehldsWonVersion(f.version) && (f.proto == 0 || f.proto == cur.proto)
            ? markRehldsWonVersion(f.version)
            : f.version);
  }

  /// Updates ping and non-occupancy metadata from an in-flight A2S_INFO partial or trailing A2S_RULES
  /// completion without mutating committed player counts, verified map, or live-overlay votes.
  void answerLiveMetadata(
    ServerRecord f, {
    DateTime? at,
    Duration? mono,
    bool recordPing = true,
    bool preserveMap = true,
  }) {
    if (recordPing && f.pingMs > 0) {
      _recordPing(f.pingMs);
    }
    final nextPing = f.pingMs > 0 ? f.pingMs : _rec.pingMs;
    final nextMap = preserveMap ? _rec.map : (f.map.isEmpty ? _rec.map : f.map);
    final nextName = f.name.isEmpty ? _rec.name : f.name;
    final nextMode = _resolveAnswerMode(f, _rec);
    final nextVer = _resolveAnswerVersion(f, _rec);
    final nextDesc = f.desc.isEmpty ? _rec.desc : f.desc;
    final nextFolder = f.folder.isEmpty ? _rec.folder : f.folder;
    final nextRaw = (f.raw != null && f.raw!.isNotEmpty) ? f.raw : _rec.raw;
    final nextRehldsWon = f.rehldsWon ?? _rec.rehldsWon;
    final changed = nextPing != _rec.pingMs ||
        nextMap != _rec.map ||
        nextName != _rec.name ||
        nextMode != _rec.mode ||
        nextVer != _rec.version ||
        nextDesc != _rec.desc ||
        nextFolder != _rec.folder ||
        !identical(nextRaw, _rec.raw) ||
        nextRehldsWon != _rec.rehldsWon ||
        f.password != _rec.password ||
        !asked ||
        !online ||
        pending;
    if (changed) {
      rec = _rec.copyWith(
        name: nextName,
        map: nextMap,
        mode: nextMode,
        version: nextVer,
        desc: nextDesc,
        folder: nextFolder,
        raw: nextRaw,
        password: f.password,
        pingMs: nextPing,
        rehldsWon: nextRehldsWon,
      );
    }
    asked = true;
    online = true;
    pending = false;
    consecutiveSilent = 0;
    askedAt = at ?? askedAt;
    answeredAt = at ?? answeredAt;
    askedMono = mono ?? askedMono;
    answeredMono = mono ?? answeredMono;
  }

  /// First viewport miss keeps the row online without pushing a 0-ping bar; a second miss marks it silent.
  void viewportMiss({DateTime? at, Duration? mono}) {
    if (online && consecutiveSilent == 0) {
      consecutiveSilent = 1;
      askedAt = at ?? askedAt;
      askedMono = mono ?? askedMono;
      return;
    }
    silent(at: at, mono: mono);
  }

  /// A query that got no answer.
  void silent({DateTime? at, Duration? mono}) {
    _recordPing(0);
    online = false;
    pending = false;
    consecutiveSilent++;
    askedAt = at ?? askedAt;
    askedMono = mono ?? askedMono;
    _liveCleanVotes = null;
    _clearLiveOverlayFields();
    _invalidateRow();
  }
}

String _lowerHost(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if ((c >= 0x41 && c <= 0x5A) || c >= 0x80) {
      return s.toLowerCase();
    }
  }
  return s;
}

String rowKey(String host, int port) => '${_lowerHost(host)}:$port';

/// The key of a record: its canonical invite key when it has one (no address, 03 rule 23a), else host:port.
String recKey(ServerRecord f) => f.invite.isNotEmpty ? canonicalInviteKey(f.invite) : rowKey(f.host, f.port);

String _displayAddressOf(ServerRecord r) {
  if (r.host.isEmpty && r.port == 0 && r.invite.isNotEmpty) {
    if (r.gameKey == 'wardogs' || r.game.toLowerCase() == 'wardogs' || validWardogsJoinUrl(r.invite)) {
      final code = wardogsJoinCodeOf(r.joinCode, r.invite);
      if (code.isNotEmpty) return code;
    }
    return r.invite;
  }
  return '${r.host}:${r.port}';
}

/// The query address of a record when its game definition and family are already resolved.
Endpoint queryOfFor(GameDef? d, QueryFamily? fam, ServerRecord f) {
  if (f.queryPort > 0) {
    return Endpoint(f.host, f.queryPort);
  }
  return Endpoint(f.host, d == null || fam == null ? f.port : fam.queryPort(d, f.port));
}

/// The query address of a record: its own query port, else the family's port for the game port.
Endpoint queryOf(Families q, Catalog c, ServerRecord f) {
  if (f.queryPort > 0) {
    return Endpoint(f.host, f.queryPort);
  }
  final d = c.byName(f.game);
  final fam = q.of(d);
  return Endpoint(f.host, d == null || fam == null ? f.port : fam.queryPort(d, f.port));
}

const String _inflatedFarmVerdictMarker = 'inflated over Steam list';

/// True when [rec] is a low-player standard-protocol tenant on a shared IP whose farm verdict came only from
/// Steam-vs-UDP player inflation (for example, a real 0/30 proto=17 server sharing an IP with inflated proxies).
bool isProtectedSharedIpTenant(ServerRecord rec, String farmVerdict) =>
    farmVerdict.isNotEmpty && farmVerdict.contains(_inflatedFarmVerdictMarker) && rec.players <= 2 && rec.proto == 17;

/// Marks the fakes of a list (F1 to F8, light lists skip the farm rules), using [mirrors] for session answers.
void judgeRows(List<ListRow> rows, String game, MirrorNotes? mirrors, {BanList? bans, String gameKey = '', String family = '', bool persistFarms = true}) {
  final items = [for (final r in rows) r.fakeItem(family: family)];
  final why = judgeFakes(items, mirrors: mirrors, farm: !isDoomList(game), persistFarms: persistFarms, gameKey: gameKey);
  for (var i = 0; i < rows.length; i++) {
    final rec = rows[i].rec;
    String? reason;
    if (bans != null) {
      final chk = bans.check(rec.host, rec.port, game: gameKey, gamedir: rec.folder, appId: rec.appId);
      if (chk.allowed) {
        rows[i].fake = null;
        continue;
      }
      reason = chk.reason;
    }
    if (reason == null) {
      var judged = why[i];
      if (judged != null && judged.startsWith('farm') && mirrors != null) {
        final fv = mirrors.farms.of(rec.host, gameKey: gameKey);
        if (fv != null && isProtectedSharedIpTenant(rec, fv)) {
          judged = judgeSingleFake(items[i], mirrors: mirrors);
        }
      }
      reason = judged;
    }
    if (reason == null && playersNotBelievable(rec.players, rec.listed)) {
      reason = 'claims ${rec.players} players, player list has ${rec.listed}';
    }
    reason ??= rows[i].liveFakeReason;
    rows[i].fake = reason;
  }
}

const Map<String, (String, String)> _modeGameHints = <String, (String, String)>{
  'dayz': ('dayz', 'goldsrc'),
  'v rising': ('vrising', 'goldsrc'),
  'unturned': ('unturned', 'goldsrc'),
  'arma 3': ('arma3', 'goldsrc'),
  'multi theft auto': ('multitheftauto', 'ase'),
  'multi theft auto: san andreas': ('multitheftauto', 'ase'),
  'quake live': ('quakelive', 'goldsrc'),
  'half-life (xash3d)': ('halflife_xash3d', 'goldsrc'),
  'valheim': ('valheim', 'goldsrc'),
  'rust': ('rust', 'goldsrc'),
  '7 days to die': ('7daystodie', 'goldsrc'),
  'barotrauma': ('barotrauma', 'goldsrc'),
  'the forest': ('theforest', 'goldsrc'),
  'doom 3': ('doom3', 'd3'),
};

const Set<String> _caretKeyPrefixes = <String>{
  'callofduty',
  'quake',
  'et',
  'rtcw',
  'jk',
  'jediacademy',
  'xonotic',
  'warfork',
  'urbanterror',
  'openarena',
  'nexuiz',
  'warsow',
  'tremulous',
  'unvanquished',
  'eliteforce',
  'sof2',
};

GameDef? _modeGameDef(String game, String gameKey, int appId) {
  var key = gameKey.trim().toLowerCase();
  var family = '';
  final lowerGame = game.trim().toLowerCase();
  final hint = _modeGameHints[lowerGame];
  if (hint != null) {
    if (key.isEmpty) key = hint.$1;
    family = hint.$2;
  }
  if (family.isEmpty) {
    if (key == 'doom3' || lowerGame == 'doom 3') {
      family = 'd3';
    } else if (_caretKeyPrefixes.any((p) => key.startsWith(p)) ||
        lowerGame.startsWith('call of duty') ||
        lowerGame.startsWith('quake') ||
        lowerGame.startsWith('urban terror') ||
        lowerGame.startsWith('return to castle wolfenstein') ||
        lowerGame.startsWith('enemy territory')) {
      family = 'q3';
    }
  }
  if (key.isEmpty && family.isEmpty && appId <= 0) {
    return null;
  }
  return GameDef(key: key, name: game, family: family, steamApp: appId);
}

String _resolveAnswerMode(ServerRecord f, ServerRecord cur) {
  final mtaGenericMode = f.mode.isEmpty &&
      const {'mta', 'mta:sa', 'multi theft auto'}.contains((f.raw?['gametype'] ?? '').trim().toLowerCase());
  if (mtaGenericMode) {
    return '';
  }
  if (f.mode.isEmpty && cur.mode.isEmpty) {
    return '';
  }
  final modeDef = _modeGameDef(
    f.game.isNotEmpty ? f.game : cur.game,
    f.gameKey.isNotEmpty ? f.gameKey : cur.gameKey,
    f.appId > 0 ? f.appId : cur.appId,
  );
  final cleanNew = f.mode.isEmpty ? '' : sanitizeMode(modeDef, f.mode);
  if (cleanNew.isNotEmpty) {
    return cleanNew;
  }
  return cur.mode.isEmpty ? '' : sanitizeMode(modeDef, cur.mode);
}

/// A record from the cache file; null when broken. Every text cleaned and cut.
ServerRecord? recordFromJson(Object? j, {GameDef? gameDef}) {
  if (j is! Map) {
    return null;
  }
  String s(String k) => j[k] is String ? j[k] as String : '';
  int n(String k) => j[k] is int ? j[k] as int : 0;
  final host = s('host');
  final port = n('port');
  final invite = s('invite');
  final validInviteOnly = host.isEmpty && port == 0 && (validInviteCode(invite) || validWardogsJoinUrl(invite) || validSs14JoinUrl(invite));
  // a list row is an address a master named: an IPv4 or IPv6 text and nothing else (a host with a line feed would go
  // into Copy address, and any name would be asked again at Quick refresh), or a validated invite-only row.
  if (!validInviteOnly &&
      (host.isEmpty || host.length > 100 || port < 1 || port > 65535 || (v4Bytes(host) == null && parseIPv6(host) == null))) {
    return null;
  }
  final game = s('game');
  final gameKey = s('gameKey');
  final appId = n('appId');
  final rawMode = s('mode');
  final cleanMode = rawMode.isEmpty ? '' : sanitizeMode(gameDef ?? _modeGameDef(game, gameKey, appId), rawMode);
  final cleanBots = n('bots').clamp(0, 100000);
  final cachedKeywords = s('keywords');
  return ServerRecord(
    name: s('name'),
    game: game,
    players: n('players').clamp(0, 100000),
    max: n('max').clamp(0, 100000),
    map: s('map'),
    pingMs: n('pingMs').clamp(0, 100000),
    host: host,
    port: port,
    password: j['password'] == true,
    folder: s('folder'),
    proto: n('proto'),
    mode: cleanMode,
    region: s('region'),
    queue: n('queue').clamp(0, 999),
    queryPort: n('queryPort').clamp(0, 65535),
    bots: cleanBots,
    extraBots: n('extraBots').clamp(0, cleanBots),
    botsByServer: j['botsByServer'] == true,
    playersExcludeBots: j['playersExcludeBots'] == true,
    version: s('version'),
    appId: appId,
    raw: cachedKeywords.isEmpty ? null : (ciMap<String>()..['keywords'] = cachedKeywords),
    invite: s('invite'),
    joinCode: s('joinCode'),
    listed: j['listed'] is int ? (j['listed'] as int).clamp(-1, 100000) : -1,
    tv: j['tv'] == true,
    infoOnly: j['infoOnly'] == true,
    rosterHash: s('rosterHash'),
    gameKey: gameKey,
    rehldsWon: RehldsWonInfo.fromJson(j['rehldsWon']),
    verifiedHumans: j['verifiedHumans'] is int ? (j['verifiedHumans'] as int).clamp(0, 100000) : null,
    verifiedMap: s('verifiedMap'),
    spoofFlags: j['spoofFlags'] is int ? ((j['spoofFlags'] as int) & 0x7) : 0,
    verdictExpiresAt: j['verdictExpiresAt'] is int && (j['verdictExpiresAt'] as int) > 0
        ? j['verdictExpiresAt'] as int
        : null,
    punkBuster: j['punkBuster'] is bool ? j['punkBuster'] as bool : null,
  ).cleaned();
}

/// A name without Q3 colour codes (02 rule 37).
String plainText(String s) => Q3Text.plain(s);
