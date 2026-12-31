/// Live preview fake-name roster filter for rotating A2S ghost names and randomized Q3 fake scores.
library;

import '../query/follow_ups.dart' show A2sPlayerState, classifyLiveA2sPlayers;
import '../query/q3.dart' show Q3Text;
import '../query/record.dart' show LiveResult, PlayerInfo, PlayerKind;
import 'fake_rules.dart' show parseA2sPlayTimeSeconds;

/// Filtered projection of one live server player list.
class RosterView {
  const RosterView(
    this.visible, {
    this.hidden = 0,
    this.hiddenIndices = const <int>{},
    this.filtering = false,
  });

  final List<PlayerInfo> visible;
  final int hidden;
  final Set<int> hiddenIndices;
  final bool filtering;
}

class _SecondaryDrop {
  const _SecondaryDrop(this.ts, this.curPositive);
  final int ts;
  final bool curPositive;
}

class _DupSnapshot {
  const _DupSnapshot(this.totalCount, this.inRangeSorted);
  final int totalCount;
  final List<int> inRangeSorted;
}

class _GhostEntry {
  _GhostEntry(this.streak, this.lastSeenMs);
  int streak;
  int lastSeenMs;
}

/// Stateful per-server live roster filter for the Preview band, Info window, and Mobile details.
///
/// Supports two independent algorithms:
/// - Algorithm A (`family == 'goldsrc'`): detects bulk rotating fake names with impossible play times.
/// - Algorithm B (`family == 'q3'`): detects randomized fake scores in `0..20` with non-penalty score drops.
class RosterFilter {
  static const int _aMaxDtMs = 15000;
  static const int _aWindowMs = 60000;
  static const int _bMaxDtMs = 10000;
  static const int _bProofWindowMs = 45000;
  static const int _bHistoryWindowMs = 60000;
  static const int _bProofExpireMs = 90000;

  /// Hard per-server cap for rolling name maps so hostile servers cannot grow memory unboundedly.
  static const int maxTrackedNames = 512;

  String? _family;
  bool _initialized = false;
  String _map = '';
  int _maxSlots = 0;
  LiveResult? _lastCommitted;
  int? _lastCommitMs;

  // Algorithm A (GoldSrc / A2S) state.
  String? _aPendingMap;
  Map<String, int> _aPrevTimed = <String, int>{};
  final Map<String, int> _aRecentVanished = <String, int>{};
  final List<int> _aSwapTimes = <int>[];
  final Map<String, _GhostEntry> _aGhosts = <String, _GhostEntry>{};
  bool _aServerProven = false;
  int? _aLastSwapMs;

  // Algorithm B (Quake 3) state.
  Map<String, int> _bPrevUnique = <String, int>{};
  Map<String, _DupSnapshot> _bPrevDups = <String, _DupSnapshot>{};
  final Map<String, int> _bExemptNames = <String, int>{};
  final Map<String, List<int>> _bUnambigDrops = <String, List<int>>{};
  final Map<String, List<_SecondaryDrop>> _bSecondaryDrops = <String, List<_SecondaryDrop>>{};
  final Map<String, List<int>> _bRises = <String, List<int>>{};
  final Map<String, List<int>> _bDupUnambigDrops = <String, List<int>>{};
  final Map<String, List<int>> _bDupSumDrops = <String, List<int>>{};
  final Map<String, int> _bDupStableCount = <String, int>{};
  bool _bServerProven = false;
  int? _bLastProofTickMs;

  /// Number of currently tracked GoldSrc ghost names (bounded by [maxTrackedNames]).
  int get trackedGhostCount => _aGhosts.length;

  /// Number of currently tracked recently vanished GoldSrc names (bounded by [maxTrackedNames]).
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
    _initialized = false;
    _map = '';
    _maxSlots = 0;
    _lastCommitted = null;
    _lastCommitMs = null;

    _aPendingMap = null;
    _aPrevTimed = <String, int>{};
    _aRecentVanished.clear();
    _aSwapTimes.clear();
    _aGhosts.clear();
    _aServerProven = false;
    _aLastSwapMs = null;

    _bPrevUnique = <String, int>{};
    _bPrevDups = <String, _DupSnapshot>{};
    _bExemptNames.clear();
    _bUnambigDrops.clear();
    _bSecondaryDrops.clear();
    _bRises.clear();
    _bDupUnambigDrops.clear();
    _bDupSumDrops.clear();
    _bDupStableCount.clear();
    _bServerProven = false;
    _bLastProofTickMs = null;
  }

  /// Applies the filter to [res].
  ///
  /// When [commit] is false, performs a strict read-only projection without mutating any internal state.
  RosterView apply(
    LiveResult res, {
    required String family,
    required String gameKey,
    required int nowMs,
    required bool tv,
    required bool commit,
  }) {
    if (family == 'goldsrc') {
      return _applyGoldSrc(res, nowMs: nowMs, tv: tv, commit: commit);
    }
    if (family == 'q3') {
      return _applyQ3(res, nowMs: nowMs, commit: commit);
    }
    if (commit && _family != null && _family != family) {
      reset();
    }
    return RosterView(res.players);
  }

  static String _normMap(LiveResult res) => (res.info?.map ?? '').trim().toLowerCase();

  static bool _isUnambiguousQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 1 || cur > 20) return false;
    final diff = prev - cur;
    return diff == 3 || diff == 4 || diff == 7 || diff == 8 || diff == 9;
  }

  static bool _isSecondaryQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 0 || cur > 20) return false;
    final diff = prev - cur;
    return diff >= 2 && diff != 5 && diff != 10;
  }

  // ---------------------------------------------------------------------------
  // Algorithm A: GoldSrc / A2S rotating fake-name filter
  // ---------------------------------------------------------------------------

  RosterView _applyGoldSrc(
    LiveResult res, {
    required int nowMs,
    required bool tv,
    required bool commit,
  }) {
    final maxSlots = res.info?.max ?? 0;
    final claimed = res.info?.players ?? 0;
    final listed = res.players.length;
    final state = classifyLiveA2sPlayers(res, max: maxSlots);
    final validPacket = res.playersReceived &&
        !res.infoOnlyFallback &&
        !res.playersTruncated &&
        !tv &&
        (state == A2sPlayerState.complete || state == A2sPlayerState.empty) &&
        !(claimed > 32 && listed < claimed - 2);

    if (!commit) {
      if (!validPacket || _family != 'goldsrc' || !_initialized) {
        return RosterView(res.players);
      }
      final curMap = _normMap(res);
      if (maxSlots != _maxSlots || (curMap != _map && curMap != _aPendingMap)) {
        return RosterView(res.players);
      }
      return _projectGoldSrc(res.players, nowMs);
    }

    if (_family != null && _family != 'goldsrc') {
      reset();
    }
    if (!validPacket) {
      return RosterView(res.players);
    }

    // Duplicate-commit and non-increasing timestamp guards must run before any destructive resets.
    if (identical(res, _lastCommitted)) {
      return _projectGoldSrc(res.players, nowMs);
    }
    if (_lastCommitMs != null && nowMs - _lastCommitMs! <= 0) {
      return _projectGoldSrc(res.players, nowMs);
    }

    final curMap = _normMap(res);
    if (_initialized && maxSlots != _maxSlots) {
      reset();
    }

    if (res.players.isEmpty) {
      reset();
      return RosterView(res.players);
    }

    // Build unique timed rows (blank and duplicate names excluded from swap evidence).
    final nameCounts = <String, int>{};
    for (final p in res.players) {
      final nm = p.name.trim();
      if (nm.isNotEmpty) {
        nameCounts[nm] = (nameCounts[nm] ?? 0) + 1;
      }
    }
    final curTimed = <String, int>{};
    for (final p in res.players) {
      final nm = p.name.trim();
      if (nm.isEmpty || nameCounts[nm] != 1) continue;
      final secs = parseA2sPlayTimeSeconds(p.ping);
      if (secs != null) {
        curTimed[nm] = secs;
      }
    }

    if (!_initialized || _lastCommitMs == null) {
      _family = 'goldsrc';
      _initialized = true;
      _map = curMap;
      _aPendingMap = null;
      _maxSlots = maxSlots;
      _aPrevTimed = curTimed;
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectGoldSrc(res.players, nowMs);
    }

    // Play-time restart check: >= 4 surviving timed players and >= 75% drop to < 10s or regress > 5s.
    var surviving = 0;
    var restarted = 0;
    for (final entry in curTimed.entries) {
      final prevSec = _aPrevTimed[entry.key];
      if (prevSec == null) continue;
      surviving++;
      if (entry.value < 10 || entry.value < prevSec - 5) {
        restarted++;
      }
    }
    final isPlayTimeRestart = surviving >= 4 && restarted * 4 >= surviving * 3;

    // Map change, play-time restart, or single-tick map flicker:
    // Reset immediately on play-time restart (even across >15s polling gaps) or 2 consecutive commits
    // on the new map; ignore a single transient map mismatch so swap/ghost state survives 1-tick flickers.
    if (isPlayTimeRestart || (curMap != _map && _aPendingMap == curMap)) {
      reset();
      _family = 'goldsrc';
      _initialized = true;
      _map = curMap;
      _aPendingMap = null;
      _maxSlots = maxSlots;
      _aPrevTimed = curTimed;
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return RosterView(res.players);
    }
    if (curMap != _map) {
      _aPendingMap = curMap;
    } else {
      _aPendingMap = null;
    }

    // Expire old proof and prune rolling 60s windows.
    _pruneGoldSrc(nowMs);

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > _aMaxDtMs) {
      _aPrevTimed = curTimed;
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectGoldSrc(res.players, nowMs);
    }

    final dtSec = dtMs / 1000.0;
    final vanished = <String>[
      for (final nm in _aPrevTimed.keys)
        if (!curTimed.containsKey(nm)) nm,
    ];
    final arriving = <String>[
      for (final nm in curTimed.keys)
        if (!_aPrevTimed.containsKey(nm)) nm,
    ];

    // Mass-rename cancellation: optimal 1D two-pointer maximum-cardinality matching
    // within |cur[a] - (prev[v] + dtSec)| <= 2.
    final matchedA = <String>{};
    final matchedV = <String>{};
    if (arriving.isNotEmpty && vanished.isNotEmpty) {
      final sortedA = List<String>.of(arriving)
        ..sort((x, y) {
          final cmp = curTimed[x]!.compareTo(curTimed[y]!);
          return cmp != 0 ? cmp : x.compareTo(y);
        });
      final sortedV = List<String>.of(vanished)
        ..sort((x, y) {
          final cmp = _aPrevTimed[x]!.compareTo(_aPrevTimed[y]!);
          return cmp != 0 ? cmp : x.compareTo(y);
        });
      var ai = 0;
      var vi = 0;
      while (ai < sortedA.length && vi < sortedV.length) {
        final curSec = curTimed[sortedA[ai]]!.toDouble();
        final expectedSec = _aPrevTimed[sortedV[vi]]! + dtSec;
        if (curSec < expectedSec - 2.0) {
          ai++;
        } else if (curSec > expectedSec + 2.0) {
          vi++;
        } else {
          matchedA.add(sortedA[ai]);
          matchedV.add(sortedV[vi]);
          ai++;
          vi++;
        }
      }
    }

    final impossible = <String>[
      for (final a in arriving)
        if (!matchedA.contains(a) && curTimed[a]! >= dtSec + 60.0) a,
    ];
    final isSwap = vanished.length >= 6 &&
        impossible.length >= 6 &&
        impossible.length * 2 >= arriving.length;

    var returningCount = 0;
    for (final a in arriving) {
      if (!matchedA.contains(a) && _aRecentVanished.containsKey(a)) {
        returningCount++;
      }
    }

    if (isSwap) {
      // Rehabilitation on subsequent swap events for already-labeled ghosts.
      for (final nm in _aGhosts.keys.toList()) {
        final entry = _aGhosts[nm]!;
        final prevSec = _aPrevTimed[nm];
        final curSec = curTimed[nm];
        if (prevSec != null &&
            curSec != null &&
            curSec >= prevSec - 2.0 &&
            curSec <= prevSec + dtSec + 15.0) {
          final next = entry.streak + 1;
          if (next >= 2) {
            _aGhosts.remove(nm);
          } else {
            _putCapped(_aGhosts, nm, _GhostEntry(next, nowMs));
          }
        } else if (curSec != null) {
          _putCapped(_aGhosts, nm, _GhostEntry(0, nowMs));
        } else {
          entry.streak = 0;
        }
      }

      // Label arriving players with cur[a] >= dtSec + 15 (not rename-matched); never label on V.
      for (final a in arriving) {
        if (!matchedA.contains(a) && curTimed[a]! >= dtSec + 15.0) {
          _putCapped(_aGhosts, a, _GhostEntry(0, nowMs));
        }
      }

      _aSwapTimes.add(nowMs);
      _aLastSwapMs = nowMs;
      if (_aSwapTimes.length >= 3 || (_aSwapTimes.length >= 2 && returningCount >= 4)) {
        _aServerProven = true;
      }
    } else if (_aGhosts.isNotEmpty) {
      // Maintain continuous-presence streak across non-swap ticks.
      for (final nm in _aGhosts.keys.toList()) {
        final entry = _aGhosts[nm]!;
        final prevSec = _aPrevTimed[nm];
        final curSec = curTimed[nm];
        if (prevSec == null ||
            curSec == null ||
            curSec < prevSec - 2.0 ||
            curSec > prevSec + dtSec + 15.0) {
          entry.streak = 0;
        }
        if (curSec != null) {
          _putCapped(_aGhosts, nm, _GhostEntry(entry.streak, nowMs));
        }
      }
    }

    // Update rolling 60s vanished set after counting returns.
    for (final a in arriving) {
      _aRecentVanished.remove(a);
    }
    for (final v in vanished) {
      if (!matchedV.contains(v)) {
        _putCapped(_aRecentVanished, v, nowMs);
      }
    }

    _aPrevTimed = curTimed;
    _lastCommitMs = nowMs;
    _lastCommitted = res;
    return _projectGoldSrc(res.players, nowMs);
  }

  void _pruneGoldSrc(int nowMs) {
    _aRecentVanished.removeWhere((_, ts) => nowMs - ts > _aWindowMs);
    _aGhosts.removeWhere((_, g) => nowMs - g.lastSeenMs > _aWindowMs);
    _aSwapTimes.removeWhere((ts) => nowMs - ts > _aWindowMs);
    if (_aLastSwapMs != null && nowMs - _aLastSwapMs! > _aWindowMs) {
      _aServerProven = false;
      _aGhosts.clear();
      _aLastSwapMs = null;
    }
  }

  RosterView _projectGoldSrc(List<PlayerInfo> players, int nowMs) {
    final active = _aServerProven && _aLastSwapMs != null && nowMs - _aLastSwapMs! <= _aWindowMs;
    if (!active || _aGhosts.isEmpty || players.isEmpty) {
      return RosterView(players, filtering: active);
    }
    final nameCounts = <String, int>{};
    for (final p in players) {
      final nm = p.name.trim();
      if (nm.isNotEmpty) {
        nameCounts[nm] = (nameCounts[nm] ?? 0) + 1;
      }
    }
    final hidden = <int>{};
    for (var i = 0; i < players.length; i++) {
      final p = players[i];
      final nm = p.name.trim();
      if (nm.isEmpty || nameCounts[nm] != 1 || !_aGhosts.containsKey(nm)) continue;
      final secs = parseA2sPlayTimeSeconds(p.ping);
      if (secs != null && secs >= 15) {
        hidden.add(i);
      }
    }
    if (hidden.isEmpty) {
      return RosterView(players, filtering: true);
    }
    final visible = <PlayerInfo>[
      for (var i = 0; i < players.length; i++)
        if (!hidden.contains(i)) players[i],
    ];
    return RosterView(visible, hidden: hidden.length, hiddenIndices: hidden, filtering: true);
  }

  // ---------------------------------------------------------------------------
  // Algorithm B: Quake 3 randomized fake-score filter
  // ---------------------------------------------------------------------------

  RosterView _applyQ3(
    LiveResult res, {
    required int nowMs,
    required bool commit,
  }) {
    final maxSlots = res.info?.max ?? 0;
    final validPacket = res.playersReceived && !res.infoOnlyFallback;
    if (!commit) {
      if (!validPacket || _family != 'q3' || !_initialized) {
        return RosterView(res.players);
      }
      if (_normMap(res) != _map || maxSlots != _maxSlots) {
        return RosterView(res.players);
      }
      return _projectQ3(res.players, nowMs);
    }

    if (_family != null && _family != 'q3') {
      reset();
    }
    if (!validPacket) {
      return RosterView(res.players);
    }

    // Duplicate-commit and non-increasing timestamp guards must run before any destructive resets.
    if (identical(res, _lastCommitted)) {
      return _projectQ3(res.players, nowMs);
    }
    if (_lastCommitMs != null && nowMs - _lastCommitMs! <= 0) {
      return _projectQ3(res.players, nowMs);
    }

    final curMap = _normMap(res);
    if (_initialized && (curMap != _map || maxSlots != _maxSlots)) {
      reset();
    }
    if (_initialized && _lastCommitMs != null) {
      _pruneQ3(nowMs);
    }

    // Group human players by stripped trimmed Q3 name.
    final groups = <String, List<(int, int)>>{};
    for (var i = 0; i < res.players.length; i++) {
      final p = res.players[i];
      if (p.kind != PlayerKind.human) continue;
      final key = Q3Text.plain(p.name).trim();
      if (key.isEmpty) continue;
      (groups[key] ??= <(int, int)>[]).add((i, p.score));
    }

    final curUnique = <String, int>{};
    final curDups = <String, _DupSnapshot>{};
    groups.forEach((key, rows) {
      if (rows.length == 1) {
        final score = rows[0].$2;
        curUnique[key] = score;
        if (score < 0 || score > 20) {
          _putCapped(_bExemptNames, key, nowMs);
          _bUnambigDrops.remove(key);
          _bSecondaryDrops.remove(key);
          _bRises.remove(key);
        } else if (_bExemptNames.containsKey(key)) {
          _putCapped(_bExemptNames, key, nowMs);
        }
      } else {
        final inRange = <int>[
          for (final r in rows)
            if (r.$2 >= 0 && r.$2 <= 20) r.$2,
        ]..sort();
        curDups[key] = _DupSnapshot(rows.length, inRange);
      }
    });

    if (!_initialized || _lastCommitMs == null) {
      _family = 'q3';
      _initialized = true;
      _map = curMap;
      _maxSlots = maxSlots;
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectQ3(res.players, nowMs);
    }

    // Clear per-name evidence for unique names no longer present on the scoreboard
    // (must run even across polling gaps > _bMaxDtMs so departed names never keep stale evidence).
    _bUnambigDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bSecondaryDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bRises.removeWhere((k, _) => !curUnique.containsKey(k));

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > _bMaxDtMs) {
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _bDupStableCount.clear();
      _bDupUnambigDrops.clear();
      _bDupSumDrops.clear();
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectQ3(res.players, nowMs);
    }

    // Clear duplicate group tracking when a name is no longer duplicated or its copy count changed.
    for (final key in _bDupStableCount.keys.toList()) {
      final snap = curDups[key];
      if (snap == null || snap.totalCount != _bDupStableCount[key]) {
        _bDupStableCount.remove(key);
        _bDupUnambigDrops.remove(key);
        _bDupSumDrops.remove(key);
      }
    }

    // Comparable unique humans present on both ticks.
    final comparable = <String>[
      for (final k in curUnique.keys)
        if (_bPrevUnique.containsKey(k)) k,
    ];

    // Global round/match reset guard before counting drops.
    var isGlobalReset = false;
    if (comparable.isNotEmpty) {
      var allZero = true;
      var prevSum = 0;
      var curSum = 0;
      var prevPos = 0;
      var dropToZero = 0;
      for (final k in comparable) {
        final prev = _bPrevUnique[k]!;
        final cur = curUnique[k]!;
        if (cur != 0) allZero = false;
        prevSum += prev;
        curSum += cur;
        if (prev > 0) {
          prevPos++;
          if (cur == 0) dropToZero++;
        }
      }
      isGlobalReset = allZero ||
          (comparable.length >= 3 && prevSum > 0 && curSum * 100 <= prevSum * 35) ||
          (prevPos >= 4 && dropToZero * 4 >= prevPos * 3);
    }

    if (isGlobalReset) {
      _bUnambigDrops.clear();
      _bSecondaryDrops.clear();
      _bRises.clear();
      _bDupUnambigDrops.clear();
      _bDupSumDrops.clear();
      _bDupStableCount.clear();
      _bServerProven = false;
      _bLastProofTickMs = null;
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectQ3(res.players, nowMs);
    }

    var tickHadQualifyingDrop = false;
    for (final k in comparable) {
      if (_bExemptNames.containsKey(k)) continue;
      final prev = _bPrevUnique[k]!;
      final cur = curUnique[k]!;
      if (prev < 0 || prev > 20 || cur < 0 || cur > 20) continue;
      if (_isUnambiguousQ3Drop(prev, cur)) {
        (_bUnambigDrops[k] ??= <int>[]).add(nowMs);
        (_bSecondaryDrops[k] ??= <_SecondaryDrop>[]).add(_SecondaryDrop(nowMs, true));
        tickHadQualifyingDrop = true;
      } else if (_isSecondaryQ3Drop(prev, cur)) {
        final pos = cur >= 1;
        (_bSecondaryDrops[k] ??= <_SecondaryDrop>[]).add(_SecondaryDrop(nowMs, pos));
        if (pos) {
          tickHadQualifyingDrop = true;
        }
      } else if (cur > prev) {
        (_bRises[k] ??= <int>[]).add(nowMs);
      }
    }

    // Evaluate server proof across >= 2 distinct ticks within 45s.
    final dropTicks45 = <int>{};
    final secNames45 = <String>{};
    final unambigNames45 = <String>{};
    final oscillatingNames = <String>{};

    _bSecondaryDrops.forEach((k, list) {
      if (_bExemptNames.containsKey(k)) return;
      var hasPos45 = false;
      var totalCount60 = 0;
      for (final d in list) {
        if (nowMs - d.ts <= _bHistoryWindowMs) {
          totalCount60++;
        }
        if (d.curPositive && nowMs - d.ts <= _bProofWindowMs) {
          hasPos45 = true;
          dropTicks45.add(d.ts);
        }
      }
      if (hasPos45) {
        secNames45.add(k);
        final hasRise = _bRises[k]?.any((ts) => nowMs - ts <= _bHistoryWindowMs) ?? false;
        if (hasRise || totalCount60 >= 2) {
          oscillatingNames.add(k);
        }
      }
    });
    _bUnambigDrops.forEach((k, list) {
      if (_bExemptNames.containsKey(k)) return;
      if (list.any((ts) => nowMs - ts <= _bProofWindowMs)) {
        unambigNames45.add(k);
      }
    });

    if (dropTicks45.length >= 2 &&
        secNames45.length >= 3 &&
        unambigNames45.length >= 2 &&
        oscillatingNames.length >= 2) {
      var latestDropTs = 0;
      for (final ts in dropTicks45) {
        if (ts > latestDropTs) latestDropTs = ts;
      }
      if (!_bServerProven) {
        _bServerProven = true;
        _bLastProofTickMs = latestDropTs;
      } else if (tickHadQualifyingDrop) {
        _bLastProofTickMs = nowMs;
      }
    } else if (_bServerProven && tickHadQualifyingDrop) {
      _bLastProofTickMs = nowMs;
    }

    // Duplicate-name groups (countPrev == countCur == k >= 2, only when serverProven == true).
    if (_bServerProven) {
      curDups.forEach((key, curSnap) {
        final prevSnap = _bPrevDups[key];
        if (prevSnap == null || prevSnap.totalCount != curSnap.totalCount) {
          _bDupStableCount.remove(key);
          _bDupUnambigDrops.remove(key);
          _bDupSumDrops.remove(key);
          return;
        }
        _bDupStableCount[key] = curSnap.totalCount;
        final prevList = prevSnap.inRangeSorted;
        final curList = curSnap.inRangeSorted;
        if (prevList.isEmpty || prevList.length != curList.length) return;

        var hasSortedUnambig = false;
        var prevSum = 0;
        var curSum = 0;
        for (var j = 0; j < curList.length; j++) {
          prevSum += prevList[j];
          curSum += curList[j];
          if (_isUnambiguousQ3Drop(prevList[j], curList[j])) {
            hasSortedUnambig = true;
          }
        }
        if (hasSortedUnambig) {
          (_bDupUnambigDrops[key] ??= <int>[]).add(nowMs);
        }
        final sumDiff = prevSum - curSum;
        if (sumDiff >= 3 && curSum >= 1 && sumDiff != 5 && sumDiff != 10) {
          (_bDupSumDrops[key] ??= <int>[]).add(nowMs);
        }
      });
    }

    _bPrevUnique = curUnique;
    _bPrevDups = curDups;
    _lastCommitMs = nowMs;
    _lastCommitted = res;
    return _projectQ3(res.players, nowMs);
  }

  void _pruneQ3(int nowMs) {
    void pruneInts(Map<String, List<int>> m) {
      m.removeWhere((_, list) {
        list.removeWhere((ts) => nowMs - ts > _bHistoryWindowMs);
        return list.isEmpty;
      });
    }

    pruneInts(_bUnambigDrops);
    pruneInts(_bRises);
    pruneInts(_bDupUnambigDrops);
    pruneInts(_bDupSumDrops);
    _bExemptNames.removeWhere((_, ts) => nowMs - ts > _bHistoryWindowMs);
    _bSecondaryDrops.removeWhere((_, list) {
      list.removeWhere((d) => nowMs - d.ts > _bHistoryWindowMs);
      return list.isEmpty;
    });
    if (_bServerProven && (_bLastProofTickMs == null || nowMs - _bLastProofTickMs! > _bProofExpireMs)) {
      _bServerProven = false;
      _bLastProofTickMs = null;
    }
  }

  RosterView _projectQ3(List<PlayerInfo> players, int nowMs) {
    final active = _bServerProven && _bLastProofTickMs != null && nowMs - _bLastProofTickMs! <= _bProofExpireMs;
    if (!active || players.isEmpty) {
      return RosterView(players, filtering: active);
    }

    final groups = <String, List<(int, int)>>{};
    for (var i = 0; i < players.length; i++) {
      final p = players[i];
      if (p.kind != PlayerKind.human) continue;
      final key = Q3Text.plain(p.name).trim();
      if (key.isEmpty) continue;
      (groups[key] ??= <(int, int)>[]).add((i, p.score));
    }

    final hidden = <int>{};
    groups.forEach((key, rows) {
      if (rows.length == 1) {
        final (idx, score) = rows[0];
        if (_bExemptNames.containsKey(key) || score < 0 || score > 20) return;
        final hasUnambig = _bUnambigDrops[key]?.any((ts) => nowMs - ts <= _bHistoryWindowMs) ?? false;
        if (hasUnambig) {
          hidden.add(idx);
          return;
        }
        final secList = _bSecondaryDrops[key];
        if (secList != null) {
          final validSec = [for (final d in secList) if (nowMs - d.ts <= _bHistoryWindowMs) d.ts];
          if (validSec.length >= 2) {
            final hasRise = _bRises[key]?.any((ts) => nowMs - ts <= _bHistoryWindowMs) ?? false;
            final distinctTicks = validSec.toSet().length;
            if (hasRise || distinctTicks >= 2) {
              hidden.add(idx);
            }
          }
        }
      } else {
        if (_bDupStableCount[key] != rows.length) return;
        final hasDupUnambig = _bDupUnambigDrops[key]?.any((ts) => nowMs - ts <= _bHistoryWindowMs) ?? false;
        final dupSumCount = _bDupSumDrops[key]?.where((ts) => nowMs - ts <= _bHistoryWindowMs).length ?? 0;
        if (hasDupUnambig || dupSumCount >= 2) {
          for (final (idx, score) in rows) {
            if (score >= 0 && score <= 20) {
              hidden.add(idx);
            }
          }
        }
      }
    });

    if (hidden.isEmpty) {
      return RosterView(players, filtering: true);
    }
    final visible = <PlayerInfo>[
      for (var i = 0; i < players.length; i++)
        if (!hidden.contains(i)) players[i],
    ];
    return RosterView(visible, hidden: hidden.length, hiddenIndices: hidden, filtering: true);
  }
}
