/// Live preview fake-player filter for rotating/split-clock A2S ghost names and randomized Q3 fake scores.
library;

import 'dart:math' as math;

import '../query/follow_ups.dart' show A2sPlayerState, classifyLiveA2sPlayers;
import '../query/q3.dart' show Q3Text;
import '../query/record.dart' show LiveResult, PlayerInfo, PlayerKind;
import 'fake_rules.dart' show parseA2sPlayTimeSeconds;
import 'game_capabilities.dart' show gameCapabilityOf;

part 'fake_player_filter_a2s.dart';
part 'fake_player_filter_q3.dart';

/// Reason a committed [FakePlayerFilter] tick reset previously proven state.
enum FakeFilterResetReason { none, mapChange, playTimeRestart }

/// Verification lifecycle phase of the live fake-player filter.
enum VerificationPhase { idle, checking, filtering, stable, clean, inconclusive }

/// Filtered projection of one live server player list.
class FilteredPlayers {
  const FilteredPlayers(
    this.visible, {
    this.hidden = 0,
    this.hiddenIndices = const <int>{},
    this.filtering = false,
    this.checking = false,
    this.detected = 0,
    this.bridging = false,
    this.phase = VerificationPhase.idle,
    this.provisionalHidden = 0,
    this.mapSpoofing = false,
    this.rotatingMaps = false,
    this.variableFakeCount = false,
    this.hiddenMin = 0,
    this.hiddenMax = 0,
  });

  final List<PlayerInfo> visible;
  final int hidden;
  final Set<int> hiddenIndices;
  final bool filtering;
  final bool checking;

  /// Number of detected fake players in the current live player list (populated in both Hide ON and OFF modes).
  final int detected;

  /// True while holding the last calm filtered view across a map change or play-time restart.
  final bool bridging;

  /// Explicit verification phase (`idle`, `checking`, `filtering`, `stable`, `inconclusive`).
  final VerificationPhase phase;

  /// Number of newly arrived non-ghost players currently held provisionally for 2 ticks on an already-proven fake server.
  final int provisionalHidden;

  /// True when continuous-player map spoofing (rapid map cycling or bounce-back) is active.
  final bool mapSpoofing;

  /// True when the server is actively rotating across multiple fake maps (2+ transitions, 2+ bounces, or Q3 rapid mode).
  final bool rotatingMaps;

  /// True when an active proven A2S session has fluctuating hidden fake-player counts across ticks.
  final bool variableFakeCount;

  /// Minimum recently observed non-zero hidden count on the current proven session (for tooltip inspection).
  final int hiddenMin;

  /// Maximum recently observed non-zero hidden count on the current proven session (for tooltip inspection).
  final int hiddenMax;
}

class _DupSnapshot {
  const _DupSnapshot(this.totalCount, this.inRangeSorted);
  final int totalCount;
  final List<int> inRangeSorted;
}

class _GhostEntry {
  _GhostEntry(this.streak, this.lastSeenMs, this.directEvidenceMs, {this.freshSplitHits = 0});
  int streak;
  int lastSeenMs;
  int? directEvidenceMs;
  int freshSplitHits;
}

class _VanishedEntry {
  const _VanishedEntry(this.lastSeenMs, this.lastDurSec, this.omittedGap);
  final int lastSeenMs;
  final double lastDurSec;
  final bool omittedGap;
}

class _A2sDirectEvent {
  const _A2sDirectEvent({
    required this.timestampMs,
    required this.directCount,
    required this.kind,
    required this.directNames,
  });
  final int timestampMs;
  final int directCount;
  final String kind;
  final Set<String> directNames;
}

/// Stateful per-server live fake-player filter for the Preview band, Info window, and Mobile details.
///
/// Supports two independent algorithms:
/// - Algorithm A (`supportsA2s`): detects rotating fake names, impossible arrivals, and corroborated split-clock ghosts.
/// - Algorithm B (`family == 'q3'`): detects randomized fake scores in `0..20` and isolated rapid map+score rerollers.
class FakePlayerFilter {
  static const int _aMaxDtMs = 15000;
  static const int _aWindowMs = 60000;
  static const int _aHardEventCapMs = 180000;
  static const int _aAnchorMinAgeMs = 1700;
  static const int _aAnchorMaxAgeMs = 3600;
  static const int _aAnchorPruneMs = 6000;
  static const int _aMaxAnchors = 8;
  static const int _aMapWindowMs = 20000;
  static const int _aMapMaxSamples = 12;
  static const int _aMapSpoofExpireMs = 60000;
  static const int _aCandidateWitnessWindowMs = 15000;
  static const int _aTwoClockSuspicionWindowMs = 15000;

  static const int _bMaxDtMs = 10000;
  static const int _bProofWindowMs = 45000;
  static const int _bHistoryWindowMs = 60000;
  static const int _bProofExpireMs = 90000;
  static const int _bMaxSnapshots = 8;
  static const int _bHiMinKnown = 5;
  static const int _bHiMinArrivalScore = 11;

  /// Hard per-server cap for rolling name maps so hostile servers cannot grow memory unboundedly.
  static const int maxTrackedNames = 512;

  static const int _cleanMinTicks = 6;
  static const int _cleanMinAdvancingTicks = 5;
  static const int _cleanMinWindowMs = 15000;

  /// True when [family] and [gameKey] are eligible for A2S live fake-player filtering via [gameCapabilityOf].
  static bool supportsA2s(String family, String gameKey) =>
      (family == 'goldsrc' || family == 'source') && gameCapabilityOf(gameKey).allowClientA2s;

  /// True when [family] and [gameKey] are eligible for Q3 live fake-player filtering via [gameCapabilityOf].
  static bool supportsQ3(String family, String gameKey) =>
      family == 'q3' && gameCapabilityOf(gameKey).allowClientQ3;

  /// True when [family] and [gameKey] are supported by any live fake-player filter algorithm.
  static bool supports(String family, String gameKey) =>
      supportsA2s(family, gameKey) || supportsQ3(family, gameKey);

  String? _family;
  String _gameKey = '';
  bool _initialized = false;
  String _map = '';
  int _maxSlots = 0;
  LiveResult? _lastCommitted;
  int? _lastCommitMs;
  FakeFilterResetReason _lastCommitResetReason = FakeFilterResetReason.none;
  bool _lastCommitHadBaselineReset = false;
  FakeFilterResetReason _lastCommitBaselineResetReason = FakeFilterResetReason.none;
  bool _lastCommitAccepted = false;
  bool _lastCommitPacketValid = false;
  bool _lastCommitMapPending = false;

  // Algorithm A (GoldSrc / Source A2S) state.
  String? _aPendingMap;
  int _aPendingMapTicks = 0;
  bool _aPendingMapHadContinuity = false;
  String _aDisplayMap = '';
  final List<(int, String, bool)> _aMapSamples = <(int, String, bool)>[];
  final List<int> _aMapBounceTimes = <int>[];
  bool _aMapSpoofing = false;
  bool _aRotatingMaps = false;
  bool _aMapSpoofSessionPinned = false;
  int? _aLastMapSpoofMs;
  Map<String, (double, bool)> _aPrevTimed = <String, (double, bool)>{};
  Set<String> _aPrevInvalidNames = <String>{};
  List<double> _aPrevAllDurs = <double>[];
  int _aPrevClaimed = 0;
  int _aPrevListed = 0;
  bool _aEmptyGraceUsed = false;
  int _aBounceSkips = 0;
  int _aIdenticalSkips = 0;
  bool _aBounceRecovery = false;
  final List<(int, Map<String, (double, bool)>)> _aAnchors = <(int, Map<String, (double, bool)>)>[];
  final Map<String, _VanishedEntry> _aRecentVanished = <String, _VanishedEntry>{};
  final List<int> _aSwapTimes = <int>[];
  final List<int> _aEventTimes = <int>[];
  final List<_A2sDirectEvent> _aDirectEvents = <_A2sDirectEvent>[];
  final Map<String, int> _aCandidateWitnesses = <String, int>{};
  int _aTwoClockSuspicionHits = 0;
  int? _aLastTwoClockSuspicionMs;
  final Map<String, _GhostEntry> _aGhosts = <String, _GhostEntry>{};
  final Map<String, int> _aNewcomerHoldTicks = <String, int>{};
  final Map<String, int> _aRealStableStreak = <String, int>{};
  final Map<String, PlayerInfo> _aLastVisibleReal = <String, PlayerInfo>{};
  final Map<String, int> _aDepartureGrace = <String, int>{};
  int _aSplitConfirmCount = 0;
  int? _aLastStrongSplitMs;
  bool _aServerProven = false;
  int? _aLastEventMs;
  int? _aLastCorrobMs;
  int _aCommittedTicks = 0;
  int _aFilteringTicks = 0;
  int _aMinClaimedInWindow = -1;
  int _aMaxClaimedInWindow = -1;
  int _aMinListedInWindow = -1;
  int _aMaxListedInWindow = -1;
  bool _aCheckingStartupLatch = false;
  bool _aVariableHidden = false;
  int _aLastProvenHidden = 0;
  int _aSameHiddenStreak = 0;
  final List<int> _aRecentHiddenCounts = <int>[];
  int _aLastUnmatchedVisibleArrivals = 0;
  int? _aCleanStartMs;
  int _aCleanTicks = 0;
  int _aCleanAdvancingTicks = 0;

  // Algorithm B (Quake 3) shared baselines.
  Map<String, int> _bPrevUnique = <String, int>{};
  Set<String> _bPrevAllNames = <String>{};
  Map<String, _DupSnapshot> _bPrevDups = <String, _DupSnapshot>{};
  Map<int, int> _bPrevScoreCounts = <int, int>{};
  int? _bCleanStartMs;
  int _bCleanTicks = 0;

  // Algorithm B ordinary 0..20 state.
  final Map<String, int> _bExemptNames = <String, int>{};
  final Map<String, List<int>> _bUnambigDrops = <String, List<int>>{};
  final Map<String, List<int>> _bStrongPosDrops = <String, List<int>>{};
  final Map<String, List<int>> _bSecPosDrops = <String, List<int>>{};
  final Map<String, List<int>> _bSecZeroDrops = <String, List<int>>{};
  final Map<String, List<int>> _bOneDrops = <String, List<int>>{};
  final Map<String, List<int>> _bRises = <String, List<int>>{};
  final Map<String, int> _bNoDropStreak = <String, int>{};
  final Map<String, List<int>> _bDupStrongPosDrops = <String, List<int>>{};
  final Map<String, List<int>> _bDupSecPosDrops = <String, List<int>>{};
  final Map<String, List<int>> _bDupSumDrops = <String, List<int>>{};
  final Map<String, List<int>> _bDupOneDrops = <String, List<int>>{};
  final Map<String, int> _bDupStableCount = <String, int>{};
  final Map<String, int> _bDupInRangeCount = <String, int>{};
  bool _bServerProven = false;
  int? _bLastProofTickMs;

  // Algorithm B isolated rapid map+score reroller state.
  final List<(int, String, String)> _bFakeMapTransitions = <(int, String, String)>[];
  final List<String> _bSeenSnapshots = <String>[];
  final Map<String, (int, int)> _bHiSeen = <String, (int, int)>{};
  final Map<String, List<int>> _bHiDrops = <String, List<int>>{};
  final Map<String, List<int>> _bHiAnyDrops = <String, List<int>>{};
  bool _bHiServerProven = false;
  int? _bHiLastProofMs;
  int? _bHiLastTransitionMs;

  /// True when the active Q3 server is proven in rapid map-rotation mode (so map changes should not clear row overlays).
  bool get rapidMapMode => _family == 'q3' && _bHiServerProven;

  /// True when the active A2S server has active corroborated split-clock detection.
  bool get a2sSplitClockActive => _family == 'a2s' && _aSplitConfirmCount > 0;

  /// Authoritative normalized map currently accepted by the filter.
  String get acceptedMap => _map;

  /// Original-case accepted display map for A2S servers (falls back to [acceptedMap]).
  String get acceptedDisplayMap => _aDisplayMap.isNotEmpty ? _aDisplayMap : _map;

  /// True when continuous-roster A2S map spoofing (>= 3 distinct maps in 7 continuous ticks) was detected.
  bool get a2sMapSpoofingDetected => _family == 'a2s' && _aMapSpoofing;

  /// True when clean native-float32 two-clock separation was observed recently on an unproven A2S server.
  bool get a2sTwoClockSuspected =>
      _family == 'a2s' && !_aServerProven && _aTwoClockSuspicionHits > 0 && _aLastTwoClockSuspicionMs != null;

  /// True when active A2S ghost events, pending split confirmation, or sustained two-clock suspicion is present.
  bool get hasStrongPreProofEvidence =>
      _family == 'a2s' &&
      !_aServerProven &&
      (_aEventTimes.isNotEmpty || _aSplitConfirmCount > 0 || a2sTwoClockSuspected);

  /// True when unproven A2S startup commits have churn, ghost-event, or two-clock evidence warranting a calm pre-proof hold.
  bool get hasPreProofChurnEvidence =>
      _family == 'a2s' &&
      !_aServerProven &&
      (_aCheckingStartupLatch || _aEventTimes.isNotEmpty || _aSplitConfirmCount > 0 || a2sTwoClockSuspected);

  /// Read-only snapshot of proven A2S ghost names (used to fade ghosts that vanish off a variable tail).
  Set<String> get knownGhostNames =>
      _family == 'a2s' && _aServerProven && _aGhosts.isNotEmpty
          ? Set<String>.unmodifiable(_aGhosts.keys)
          : const <String>{};

  /// True when the most recent `apply(..., commit: true)` call accepted and committed a valid non-duplicate tick.
  bool get lastCommitAccepted => _lastCommitAccepted;

  /// True when the most recent `apply(..., commit: true)` call passed detector packet-validity checks (TV, privacy, >32 guard).
  bool get lastCommitPacketValid => _lastCommitPacketValid;

  /// True when the most recent committed tick saw a map change on a continuous roster (likely spoofed map flicker).
  bool get lastCommitMapPending => _lastCommitMapPending;

  /// Reason the most recent committed tick reset previously proven state, if any.
  FakeFilterResetReason get lastCommitResetReason => _lastCommitResetReason;

  /// True when the most recent committed tick performed a baseline reset (real map change, play-time restart,
  /// max-slot change, or 2nd consecutive empty tick), regardless of whether the server was already proven.
  bool get lastCommitHadBaselineReset => _lastCommitHadBaselineReset;

  /// Reason for the most recent committed baseline reset (`mapChange` or `playTimeRestart`), even when unproven.
  FakeFilterResetReason get lastCommitBaselineResetReason => _lastCommitBaselineResetReason;

  /// Number of currently tracked A2S ghost names (bounded by [maxTrackedNames]).
  int get trackedGhostCount => _aGhosts.length;

  /// Number of currently tracked recently vanished A2S names (bounded by [maxTrackedNames]).
  int get trackedVanishedCount => _aRecentVanished.length;

  /// Number of currently tracked Q3 exempt human names (bounded by [maxTrackedNames]).
  int get trackedExemptCount => _bExemptNames.length;

  static void _putCapped<V>(Map<String, V> map, String key, V value) {
    map.remove(key);
    map[key] = value;
    while (map.length > maxTrackedNames) {
      map.remove(map.keys.first);
    }
  }

  /// Clears all per-server filter state.
  void reset() {
    _family = null;
    _gameKey = '';
    _initialized = false;
    _map = '';
    _maxSlots = 0;
    _lastCommitted = null;
    _lastCommitMs = null;
    _lastCommitResetReason = FakeFilterResetReason.none;
    _lastCommitHadBaselineReset = false;
    _lastCommitBaselineResetReason = FakeFilterResetReason.none;
    _lastCommitAccepted = false;
    _lastCommitPacketValid = false;
    _lastCommitMapPending = false;

    _aPendingMap = null;
    _aPendingMapTicks = 0;
    _aPendingMapHadContinuity = false;
    _aDisplayMap = '';
    _aMapSamples.clear();
    _aMapBounceTimes.clear();
    _aMapSpoofing = false;
    _aRotatingMaps = false;
    _aMapSpoofSessionPinned = false;
    _aLastMapSpoofMs = null;
    _aPrevTimed = <String, (double, bool)>{};
    _aPrevInvalidNames = <String>{};
    _aPrevAllDurs = <double>[];
    _aPrevClaimed = 0;
    _aPrevListed = 0;
    _aEmptyGraceUsed = false;
    _aBounceSkips = 0;
    _aIdenticalSkips = 0;
    _aBounceRecovery = false;
    _aAnchors.clear();
    _aRecentVanished.clear();
    _aSwapTimes.clear();
    _aEventTimes.clear();
    _aDirectEvents.clear();
    _aCandidateWitnesses.clear();
    _aTwoClockSuspicionHits = 0;
    _aLastTwoClockSuspicionMs = null;
    _aGhosts.clear();
    _aNewcomerHoldTicks.clear();
    _aRealStableStreak.clear();
    _aLastVisibleReal.clear();
    _aDepartureGrace.clear();
    _aSplitConfirmCount = 0;
    _aLastStrongSplitMs = null;
    _aServerProven = false;
    _aLastEventMs = null;
    _aLastCorrobMs = null;
    _aCommittedTicks = 0;
    _aFilteringTicks = 0;
    _aMinClaimedInWindow = -1;
    _aMaxClaimedInWindow = -1;
    _aMinListedInWindow = -1;
    _aMaxListedInWindow = -1;
    _aCheckingStartupLatch = false;
    _aVariableHidden = false;
    _aLastProvenHidden = 0;
    _aSameHiddenStreak = 0;
    _aRecentHiddenCounts.clear();
    _aLastUnmatchedVisibleArrivals = 0;
    _aCleanStartMs = null;
    _aCleanTicks = 0;
    _aCleanAdvancingTicks = 0;

    _bPrevUnique = <String, int>{};
    _bPrevAllNames = <String>{};
    _bPrevDups = <String, _DupSnapshot>{};
    _bPrevScoreCounts = <int, int>{};
    _bCleanStartMs = null;
    _bCleanTicks = 0;
    _resetOrdinaryQ3();
    _resetRapidQ3();
  }

  void _resetOrdinaryQ3() {
    _bExemptNames.clear();
    _bUnambigDrops.clear();
    _bStrongPosDrops.clear();
    _bSecPosDrops.clear();
    _bSecZeroDrops.clear();
    _bOneDrops.clear();
    _bRises.clear();
    _bNoDropStreak.clear();
    _bDupStrongPosDrops.clear();
    _bDupSecPosDrops.clear();
    _bDupSumDrops.clear();
    _bDupOneDrops.clear();
    _bDupStableCount.clear();
    _bDupInRangeCount.clear();
    _bServerProven = false;
    _bLastProofTickMs = null;
  }

  void _resetRapidQ3() {
    _bFakeMapTransitions.clear();
    _bSeenSnapshots.clear();
    _bHiSeen.clear();
    _bHiDrops.clear();
    _bHiAnyDrops.clear();
    _bHiServerProven = false;
    _bHiLastProofMs = null;
    _bHiLastTransitionMs = null;
  }

  /// Applies the filter to [res].
  ///
  /// When [commit] is false, performs a strict read-only projection without mutating any internal state.
  FilteredPlayers apply(
    LiveResult res, {
    required String family,
    required String gameKey,
    required int nowMs,
    required bool tv,
    required bool commit,
  }) {
    if (commit) {
      _lastCommitAccepted = false;
      _lastCommitPacketValid = false;
      _lastCommitMapPending = false;
      _lastCommitHadBaselineReset = false;
      _lastCommitBaselineResetReason = FakeFilterResetReason.none;
    }
    final gk = gameKey.trim().toLowerCase();
    if (supportsA2s(family, gk)) {
      return _applyA2s(res, gameKey: gk, nowMs: nowMs, tv: tv, commit: commit);
    }
    if (supportsQ3(family, gk)) {
      return _applyQ3(res, gameKey: gk, nowMs: nowMs, commit: commit);
    }
    if (commit && (_family != null || _gameKey.isNotEmpty)) {
      reset();
    }
    return FilteredPlayers(res.players);
  }

  static String _normMap(LiveResult res) => (res.info?.map ?? '').trim().toLowerCase();
}
