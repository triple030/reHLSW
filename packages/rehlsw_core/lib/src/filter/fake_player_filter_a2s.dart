part of 'fake_player_filter.dart';

extension _FakePlayerFilterA2s on FakePlayerFilter {
  static (double, bool)? _extractA2sDuration(PlayerInfo p) {
    final d = p.durationSec;
    if (d != null) {
      return d.isFinite && d >= 0.0 && d <= 1e9 ? (d, true) : null;
    }
    final secs = parseA2sPlayTimeSeconds(p.ping);
    return secs != null ? (secs.toDouble(), false) : null;
  }

  void _pushAnchor(int nowMs, Map<String, (double, bool)> timed) {
    _aAnchors.removeWhere((a) => nowMs - a.$1 > FakePlayerFilter._aAnchorPruneMs);
    _aAnchors.add((nowMs, timed));
    while (_aAnchors.length > FakePlayerFilter._aMaxAnchors) {
      _aAnchors.removeAt(0);
    }
  }

  bool _isA2sProvenActive(int nowMs) {
    if (!_aServerProven || _aLastEventMs == null) return false;
    final sinceEvent = nowMs - _aLastEventMs!;
    if (sinceEvent > FakePlayerFilter._aHardEventCapMs) return false;
    if (sinceEvent <= FakePlayerFilter._aWindowMs) return true;
    return _aLastCorrobMs != null && nowMs - _aLastCorrobMs! <= FakePlayerFilter._aWindowMs;
  }

  bool _isA2sMapSpoofActive(int nowMs) {
    if (!_aMapSpoofing) return false;
    if (_aMapSpoofSessionPinned && _isA2sProvenActive(nowMs)) return true;
    return _aLastMapSpoofMs != null &&
        nowMs - _aLastMapSpoofMs! <= FakePlayerFilter._aMapSpoofExpireMs;
  }

  void _resetA2sCleanWindow() {
    _aCleanStartMs = null;
    _aCleanTicks = 0;
    _aCleanAdvancingTicks = 0;
  }

  void _clearA2sHiddenStats() {
    _aVariableHidden = false;
    _aLastProvenHidden = 0;
    _aSameHiddenStreak = 0;
    _aRecentHiddenCounts.clear();
  }

  void _recordA2sHiddenCount(int count) {
    if (count <= 0) return;
    _aRecentHiddenCounts.add(count);
    while (_aRecentHiddenCounts.length > 12) {
      _aRecentHiddenCounts.removeAt(0);
    }
    if (_aLastProvenHidden > 0) {
      if (count != _aLastProvenHidden) {
        _aVariableHidden = true;
        _aSameHiddenStreak = 1;
      } else {
        _aSameHiddenStreak++;
        if (_aVariableHidden && _aSameHiddenStreak >= 8) {
          _aVariableHidden = false;
        }
      }
    } else {
      _aSameHiddenStreak = 1;
    }
    _aLastProvenHidden = count;
  }

  void _pruneA2s(int nowMs) {
    _aRecentVanished.removeWhere((_, v) => nowMs - v.lastSeenMs > FakePlayerFilter._aWindowMs);
    _aGhosts.removeWhere((_, g) => nowMs - g.lastSeenMs > FakePlayerFilter._aWindowMs);
    _aSwapTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aWindowMs);
    _aEventTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aWindowMs);
    _aDirectEvents.removeWhere((e) => nowMs - e.timestampMs > FakePlayerFilter._aWindowMs);
    _aCandidateWitnesses.removeWhere((_, ts) => nowMs - ts > FakePlayerFilter._aCandidateWitnessWindowMs);
    if (_aLastTwoClockSuspicionMs != null &&
        nowMs - _aLastTwoClockSuspicionMs! > FakePlayerFilter._aTwoClockSuspicionWindowMs) {
      _aTwoClockSuspicionHits = 0;
      _aLastTwoClockSuspicionMs = null;
    }
    _aAnchors.removeWhere((a) => nowMs - a.$1 > FakePlayerFilter._aAnchorPruneMs);
    _aMapSamples.removeWhere((s) => nowMs - s.$1 > FakePlayerFilter._aMapWindowMs);
    _aMapBounceTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aMapSpoofExpireMs);
    if (_aServerProven && !_isA2sProvenActive(nowMs)) {
      _aServerProven = false;
      _aMapSpoofSessionPinned = false;
      _aGhosts.clear();
      _aDirectEvents.clear();
      _aCandidateWitnesses.clear();
      _aTwoClockSuspicionHits = 0;
      _aLastTwoClockSuspicionMs = null;
      _aNewcomerHoldTicks.clear();
      _aRealStableStreak.clear();
      _aLastVisibleReal.clear();
      _aDepartureGrace.clear();
      _aLastEventMs = null;
      _aLastCorrobMs = null;
      _aSplitConfirmCount = 0;
      _aLastStrongSplitMs = null;
      _aFilteringTicks = 0;
      _clearA2sHiddenStats();
    }
    if (_aMapSpoofing && !_isA2sMapSpoofActive(nowMs)) {
      _aMapSpoofing = false;
      _aRotatingMaps = false;
      _aMapSpoofSessionPinned = false;
      _aLastMapSpoofMs = null;
    }
  }

  void _recordMapSample(String curMap, int nowMs, {required bool continuous}) {
    if (curMap.isEmpty) return;
    _aMapSamples.removeWhere((s) => nowMs - s.$1 > FakePlayerFilter._aMapWindowMs);
    final isTransition = _aMapSamples.isNotEmpty && _aMapSamples.last.$2 != curMap;
    _aMapSamples.add((nowMs, curMap, continuous && isTransition));
    while (_aMapSamples.length > FakePlayerFilter._aMapMaxSamples) {
      _aMapSamples.removeAt(0);
    }
    if (continuous && _aMapSamples.length >= 3) {
      final distinct = <String>{for (final s in _aMapSamples) s.$2};
      var transitions = 0;
      for (final s in _aMapSamples) {
        if (s.$3) transitions++;
      }
      if (distinct.length >= 3 && transitions >= 2) {
        _aMapSpoofing = true;
        _aRotatingMaps = true;
        _aLastMapSpoofMs = nowMs;
        if (_isA2sProvenActive(nowMs)) {
          _aMapSpoofSessionPinned = true;
        }
      }
    }
  }

  void _cleanupReconnectGhosts(Map<String, (double, bool)> curTimed) {
    for (final entry in curTimed.entries) {
      final prev = _aPrevTimed[entry.key];
      final absentFreshReturn =
          prev == null && !_aPrevInvalidNames.contains(entry.key) && entry.value.$1 < 15.0;
      final inTickReconnect = prev != null && prev.$1 >= 30.0 && entry.value.$1 < 15.0;
      if (absentFreshReturn || inTickReconnect) {
        _aCandidateWitnesses.remove(entry.key);
        if (_aGhosts.containsKey(entry.key)) {
          _aGhosts.remove(entry.key);
          _aNewcomerHoldTicks.remove(entry.key);
        }
      }
    }
  }

  void _applySplitClockPropagation(
    Set<String> ghostClass,
    Map<String, (double, bool)> curTimed,
    int nowMs, {
    bool allFloat = false,
    int directCount = 0,
  }) {
    _aSplitConfirmCount++;
    _aLastStrongSplitMs = nowMs;
    for (final nm in _aGhosts.keys.toList()) {
      if (ghostClass.contains(nm)) continue;
      final cur = curTimed[nm];
      final prev = _aPrevTimed[nm];
      if (cur == null || (prev != null && cur.$1 < prev.$1 - 0.5)) {
        _aGhosts[nm]!.freshSplitHits = 0;
      }
    }
    for (final nm in ghostClass) {
      final prevEntry = _aGhosts[nm];
      final cur = curTimed[nm];
      final prev = _aPrevTimed[nm];
      final canIncrementFresh =
          cur != null && cur.$2 && cur.$1 < 15.0 && prev != null && cur.$1 >= prev.$1 - 0.5;
      final nextFreshHits = canIncrementFresh
          ? ((prevEntry?.freshSplitHits ?? 0) + 1)
          : (cur != null && cur.$1 >= 15.0 ? 0 : (prevEntry?.freshSplitHits ?? 0));
      FakePlayerFilter._putCapped(
        _aGhosts,
        nm,
        _GhostEntry(0, nowMs, prevEntry?.directEvidenceMs, freshSplitHits: nextFreshHits),
      );
    }
    final hasQualifyingDirectEvent = _aEventTimes.isNotEmpty &&
        _aDirectEvents.any((e) {
          if (nowMs - e.timestampMs > FakePlayerFilter._aWindowMs || e.directCount < 3) {
            return false;
          }
          var matchedInClass = 0;
          for (final nm in e.directNames) {
            if (ghostClass.contains(nm)) {
              matchedInClass++;
            }
          }
          return matchedInClass >= 3;
        });
    final delayedStrongSplitProof = allFloat && directCount >= 3 && hasQualifyingDirectEvent;
    if (_aEventTimes.isNotEmpty &&
        (_aSplitConfirmCount >= 2 || _aEventTimes.length >= 2 || delayedStrongSplitProof)) {
      _aServerProven = true;
      _aLastCorrobMs = nowMs;
      if (!_aMapSpoofing && _aMapBounceTimes.isNotEmpty) {
        _aMapSpoofing = true;
        _aLastMapSpoofMs = _aMapBounceTimes.last;
        if (_aMapBounceTimes.length >= 2) {
          _aRotatingMaps = true;
        }
      }
      if (_isA2sMapSpoofActive(nowMs)) {
        _aMapSpoofSessionPinned = true;
      }
    } else if (_aServerProven) {
      _aLastCorrobMs = nowMs;
    }
  }

  void _updateNewcomerHoldTicks(
    Map<String, (double, bool)> curTimed, {
    required bool wasProvenBeforeTick,
    Set<String> matchedA = const <String>{},
    bool shortListRecovery = false,
  }) {
    if (!wasProvenBeforeTick || _aGhosts.isEmpty) {
      _aNewcomerHoldTicks.clear();
      return;
    }
    for (final nm in _aNewcomerHoldTicks.keys.toList()) {
      final cur = curTimed[nm];
      if (cur == null) {
        _aNewcomerHoldTicks.remove(nm);
        continue;
      }
      final g = _aGhosts[nm];
      final alreadyHiddenGhost = g != null && (cur.$1 >= 15.0 || (cur.$2 && g.freshSplitHits >= 2));
      if (alreadyHiddenGhost) {
        _aNewcomerHoldTicks.remove(nm);
        continue;
      }
      final maxHold = (cur.$1 < 15.0 && g != null && g.freshSplitHits >= 1) ? 3 : 2;
      final next = _aNewcomerHoldTicks[nm]! + 1;
      if (next > maxHold) {
        _aNewcomerHoldTicks.remove(nm);
      } else {
        _aNewcomerHoldTicks[nm] = next;
      }
    }
    if (shortListRecovery) {
      return;
    }
    for (final entry in curTimed.entries) {
      final nm = entry.key;
      if (_aNewcomerHoldTicks.containsKey(nm)) continue;
      if (_aPrevTimed.containsKey(nm) || _aPrevInvalidNames.contains(nm) || matchedA.contains(nm)) {
        continue;
      }
      // Steady real player returning immediately after a 1-tick departure grace must not be held as a newcomer.
      if (_aDepartureGrace.containsKey(nm) && !_aGhosts.containsKey(nm)) {
        continue;
      }
      final g = _aGhosts[nm];
      final alreadyHiddenGhost = g != null && (entry.value.$1 >= 15.0 || (entry.value.$2 && g.freshSplitHits >= 2));
      if (alreadyHiddenGhost) {
        continue;
      }
      FakePlayerFilter._putCapped(_aNewcomerHoldTicks, nm, 1);
    }
  }

  void _updateRealDepartureGrace(
    List<PlayerInfo> players,
    int nowMs, {
    required bool allowGrace,
  }) {
    final active = _isA2sProvenActive(nowMs);
    if (!active || _aGhosts.isEmpty || players.isEmpty) {
      _aRealStableStreak.clear();
      _aLastVisibleReal.clear();
      _aDepartureGrace.clear();
      return;
    }
    final nameCounts = <String, int>{};
    for (final p in players) {
      final nm = p.name.trim();
      if (nm.isNotEmpty) {
        nameCounts[nm] = (nameCounts[nm] ?? 0) + 1;
      }
    }
    final visibleReal = <String, PlayerInfo>{};
    for (final p in players) {
      final nm = p.name.trim();
      if (nm.isEmpty || nameCounts[nm] != 1) continue;
      final dur = _extractA2sDuration(p);
      if (dur == null) continue;
      final ghost = _aGhosts[nm];
      if (ghost != null && (dur.$1 >= 15.0 || (dur.$2 && ghost.freshSplitHits >= 2))) {
        continue;
      }
      final hold = _aNewcomerHoldTicks[nm] ?? 0;
      final maxHold = (dur.$1 < 15.0 && ghost != null && ghost.freshSplitHits >= 1) ? 3 : 2;
      if (hold >= 1 && hold <= maxHold) {
        continue;
      }
      visibleReal[nm] = p;
    }
    for (final nm in _aRealStableStreak.keys.toList()) {
      final curPlayer = visibleReal[nm];
      if (curPlayer != null) {
        final nextStreak = math.min(1000, (_aRealStableStreak[nm] ?? 0) + 1);
        FakePlayerFilter._putCapped(_aRealStableStreak, nm, nextStreak);
        FakePlayerFilter._putCapped(_aLastVisibleReal, nm, curPlayer);
        _aDepartureGrace.remove(nm);
        continue;
      }
      if (!allowGrace || _aGhosts.containsKey(nm) || nameCounts.containsKey(nm)) {
        _aRealStableStreak.remove(nm);
        _aLastVisibleReal.remove(nm);
        _aDepartureGrace.remove(nm);
        continue;
      }
      if (_aDepartureGrace.containsKey(nm)) {
        _aRealStableStreak.remove(nm);
        _aLastVisibleReal.remove(nm);
        _aDepartureGrace.remove(nm);
      } else if ((_aRealStableStreak[nm] ?? 0) >= 3 && _aLastVisibleReal.containsKey(nm)) {
        FakePlayerFilter._putCapped(_aDepartureGrace, nm, 1);
      } else {
        _aRealStableStreak.remove(nm);
        _aLastVisibleReal.remove(nm);
        _aDepartureGrace.remove(nm);
      }
    }
    for (final entry in visibleReal.entries) {
      if (!_aRealStableStreak.containsKey(entry.key)) {
        FakePlayerFilter._putCapped(_aRealStableStreak, entry.key, 1);
        FakePlayerFilter._putCapped(_aLastVisibleReal, entry.key, entry.value);
      }
    }
    _aLastVisibleReal.removeWhere((k, _) => !_aRealStableStreak.containsKey(k));
    _aDepartureGrace.removeWhere((k, _) => !_aRealStableStreak.containsKey(k));
  }

  ({
    bool hasCleanFloatTwoClock,
    Set<String>? names,
    int directCount,
    bool allFloat,
    bool fromCandidates,
    Map<String, int> promotedWitnesses,
  }) _analyzeSplitClock(
    Map<String, (double, bool)> curTimed,
    int nowMs,
    int dtMs,
  ) {
    final candidates = <(int, Map<String, (double, bool)>)>[];
    for (final anc in _aAnchors) {
      final age = nowMs - anc.$1;
      if (age >= FakePlayerFilter._aAnchorMinAgeMs && age <= FakePlayerFilter._aAnchorMaxAgeMs) {
        candidates.add(anc);
      }
    }
    if (candidates.isEmpty && dtMs >= FakePlayerFilter._aAnchorMinAgeMs && _lastCommitMs != null) {
      candidates.add((_lastCommitMs!, _aPrevTimed));
    }
    if (candidates.isEmpty) {
      return (
        hasCleanFloatTwoClock: false,
        names: null,
        directCount: 0,
        allFloat: false,
        fromCandidates: false,
        promotedWitnesses: const <String, int>{},
      );
    }

    var sawCleanFloatTwoClock = false;
    ({
      Set<String> names,
      int directCount,
      bool allFloat,
      bool fromCandidates,
      Map<String, int> promotedWitnesses,
    })? bestResult;
    var bestOverallGap = -1.0;

    for (final (_, ancTimed) in candidates) {
      final surv = <(String, double)>[];
      var allFloat = true;
      for (final entry in curTimed.entries) {
        final anc = ancTimed[entry.key];
        if (anc == null) continue;
        if (!entry.value.$2 || !anc.$2) {
          allFloat = false;
        }
        surv.add((entry.key, entry.value.$1 - anc.$1));
      }
      if (surv.length < 4) continue;
      surv.sort((a, b) {
        final cmp = a.$2.compareTo(b.$2);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
      if (surv.first.$2 < -0.5) continue;

      var bestGap = -1.0;
      var bestIdx = -1;
      for (var i = 0; i < surv.length - 1; i++) {
        final gap = surv[i + 1].$2 - surv[i].$2;
        if (gap > bestGap) {
          bestGap = gap;
          bestIdx = i;
        }
      }
      final minGap = allFloat ? 1.5 : 2.0;
      final maxSpread = allFloat ? 0.6 : 1.0;
      if (bestIdx < 0 || bestGap < minGap) continue;
      final leftSize = bestIdx + 1;
      final rightSize = surv.length - leftSize;
      if (leftSize < 2 || rightSize < 2) continue;
      final leftSpread = surv[bestIdx].$2 - surv[0].$2;
      final rightSpread = surv.last.$2 - surv[bestIdx + 1].$2;
      if (leftSpread > maxSpread || rightSpread > maxSpread) continue;

      if (allFloat) {
        sawCleanFloatTwoClock = true;
      }

      var directL = 0;
      var anyL = 0;
      final candL = <String, int>{};
      final witnessTicksL = <int>{};
      for (var i = 0; i <= bestIdx; i++) {
        final nm = surv[i].$1;
        final g = _aGhosts[nm];
        if (g != null) {
          anyL++;
          if (g.directEvidenceMs != null && nowMs - g.directEvidenceMs! <= FakePlayerFilter._aWindowMs) {
            directL++;
            if (nowMs - g.directEvidenceMs! <= FakePlayerFilter._aCandidateWitnessWindowMs) {
              witnessTicksL.add(g.directEvidenceMs!);
            }
          }
        } else {
          final candTs = _aCandidateWitnesses[nm];
          if (candTs != null && nowMs - candTs <= FakePlayerFilter._aCandidateWitnessWindowMs) {
            candL[nm] = candTs;
            witnessTicksL.add(candTs);
          }
        }
      }

      var directR = 0;
      var anyR = 0;
      final candR = <String, int>{};
      final witnessTicksR = <int>{};
      for (var i = bestIdx + 1; i < surv.length; i++) {
        final nm = surv[i].$1;
        final g = _aGhosts[nm];
        if (g != null) {
          anyR++;
          if (g.directEvidenceMs != null && nowMs - g.directEvidenceMs! <= FakePlayerFilter._aWindowMs) {
            directR++;
            if (nowMs - g.directEvidenceMs! <= FakePlayerFilter._aCandidateWitnessWindowMs) {
              witnessTicksR.add(g.directEvidenceMs!);
            }
          }
        } else {
          final candTs = _aCandidateWitnesses[nm];
          if (candTs != null && nowMs - candTs <= FakePlayerFilter._aCandidateWitnessWindowMs) {
            candR[nm] = candTs;
            witnessTicksR.add(candTs);
          }
        }
      }

      Set<String>? picked;
      var pickedDirect = 0;
      var fromCandidates = false;
      var promoted = const <String, int>{};

      if (directL >= 2 && anyR == 0 && candR.isEmpty) {
        picked = <String>{for (var i = 0; i <= bestIdx; i++) surv[i].$1};
        pickedDirect = directL;
      } else if (directR >= 2 && anyL == 0 && candL.isEmpty) {
        picked = <String>{for (var i = bestIdx + 1; i < surv.length; i++) surv[i].$1};
        pickedDirect = directR;
      } else if (allFloat) {
        final totalWitnessL = directL + candL.length;
        final totalWitnessR = directR + candR.length;
        if (totalWitnessL >= 2 && witnessTicksL.length >= 2 && anyR == 0 && candR.isEmpty) {
          picked = <String>{for (var i = 0; i <= bestIdx; i++) surv[i].$1};
          pickedDirect = totalWitnessL;
          fromCandidates = true;
          promoted = candL;
        } else if (totalWitnessR >= 2 && witnessTicksR.length >= 2 && anyL == 0 && candL.isEmpty) {
          picked = <String>{for (var i = bestIdx + 1; i < surv.length; i++) surv[i].$1};
          pickedDirect = totalWitnessR;
          fromCandidates = true;
          promoted = candR;
        }
      }

      if (picked != null) {
        final betterTier = bestResult == null || (bestResult.fromCandidates && !fromCandidates);
        final sameTier = bestResult != null && bestResult.fromCandidates == fromCandidates;
        if (betterTier || (sameTier && bestGap > bestOverallGap)) {
          bestOverallGap = bestGap;
          bestResult = (
            names: picked,
            directCount: pickedDirect,
            allFloat: allFloat,
            fromCandidates: fromCandidates,
            promotedWitnesses: promoted,
          );
        }
      }
    }

    return (
      hasCleanFloatTwoClock: sawCleanFloatTwoClock,
      names: bestResult?.names,
      directCount: bestResult?.directCount ?? 0,
      allFloat: bestResult?.allFloat ?? false,
      fromCandidates: bestResult?.fromCandidates ?? false,
      promotedWitnesses: bestResult?.promotedWitnesses ?? const <String, int>{},
    );
  }

  void _promoteCandidateWitnesses(Map<String, int> promoted, int nowMs, int directCount) {
    if (promoted.isEmpty) return;
    var latestTs = 0;
    for (final entry in promoted.entries) {
      final nm = entry.key;
      final ts = entry.value;
      FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(0, nowMs, ts));
      _aCandidateWitnesses.remove(nm);
      if (!_aEventTimes.contains(ts)) {
        _aEventTimes.add(ts);
      }
      if (ts > latestTs) {
        latestTs = ts;
      }
    }
    if (latestTs > 0) {
      if (_aLastEventMs == null || latestTs > _aLastEventMs!) {
        _aLastEventMs = latestTs;
      }
      _aDirectEvents.add(
        _A2sDirectEvent(
          timestampMs: latestTs,
          directCount: directCount,
          kind: 'candBootstrap',
          directNames: Set<String>.unmodifiable(promoted.keys),
        ),
      );
    }
  }

  FilteredPlayers _applyA2s(
    LiveResult res, {
    required String gameKey,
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
      if (!validPacket || _family != 'a2s' || !_initialized || _gameKey != gameKey) {
        return FilteredPlayers(res.players);
      }
      final curMap = FakePlayerFilter._normMap(res);
      if (maxSlots != _maxSlots || (curMap != _map && curMap != _aPendingMap && !_aMapSpoofing)) {
        return FilteredPlayers(res.players);
      }
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
    }

    if (_family != null && _family != 'a2s') {
      reset();
    }
    _lastCommitResetReason = FakeFilterResetReason.none;
    _lastCommitHadBaselineReset = false;
    _lastCommitBaselineResetReason = FakeFilterResetReason.none;
    if (!validPacket) {
      return FilteredPlayers(res.players);
    }
    _lastCommitPacketValid = true;

    // Duplicate-commit and non-increasing timestamp guards must run before any destructive resets.
    if (identical(res, _lastCommitted)) {
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
    }
    if (_lastCommitMs != null && nowMs - _lastCommitMs! <= 0) {
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
    }

    final rawDisplayMap = (res.info?.map ?? '').trim();
    final curMap = rawDisplayMap.toLowerCase();
    final hadSlotReset = _initialized && maxSlots != _maxSlots && _gameKey == gameKey;
    if (_initialized && (maxSlots != _maxSlots || _gameKey != gameKey)) {
      reset();
    }

    // Empty player list grace tick: survive 1 transient empty tick without resetting, then reset on the 2nd.
    if (res.players.isEmpty) {
      if (_initialized && !_aEmptyGraceUsed) {
        _aEmptyGraceUsed = true;
        _lastCommitted = res;
        _lastCommitAccepted = true;
        return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
      }
      final hadEmptyReset = _initialized || hadSlotReset;
      reset();
      _lastCommitHadBaselineReset = hadEmptyReset;
      _lastCommitPacketValid = true;
      _lastCommitAccepted = true;
      return FilteredPlayers(res.players);
    }
    _aEmptyGraceUsed = false;

    // Build unique timed rows, invalid-duration names, and full duration multiset for Stage 2 cancellation.
    final nameCounts = <String, int>{};
    for (final p in res.players) {
      final nm = p.name.trim();
      if (nm.isNotEmpty) {
        nameCounts[nm] = (nameCounts[nm] ?? 0) + 1;
      }
    }
    final curTimed = <String, (double, bool)>{};
    final curInvalidNames = <String>{};
    final curAllDurs = <double>[];
    for (final p in res.players) {
      final nm = p.name.trim();
      final dur = _extractA2sDuration(p);
      if (dur == null) {
        if (nm.isNotEmpty && nameCounts[nm] == 1) {
          curInvalidNames.add(nm);
        }
        continue;
      }
      curAllDurs.add(dur.$1);
      if (nm.isEmpty || nameCounts[nm] != 1) continue;
      curTimed[nm] = dur;
    }

    if (!_initialized || _lastCommitMs == null) {
      _family = 'a2s';
      _gameKey = gameKey;
      _initialized = true;
      _map = curMap;
      _aDisplayMap = rawDisplayMap;
      _aPendingMap = null;
      _aPendingMapTicks = 0;
      _maxSlots = maxSlots;
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aCommittedTicks = 1;
      _aMinClaimedInWindow = claimed > 0 ? claimed : -1;
      _aMaxClaimedInWindow = claimed > 0 ? claimed : -1;
      _aMinListedInWindow = listed > 0 ? listed : -1;
      _aMaxListedInWindow = listed > 0 ? listed : -1;
      _aCheckingStartupLatch = false;
      _resetA2sCleanWindow();
      _aCleanStartMs = nowMs;
      _aCleanTicks = listed >= claimed - 1 && curTimed.isNotEmpty ? 1 : 0;
      _recordMapSample(curMap, nowMs, continuous: false);
      _aAnchors
        ..clear()
        ..add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitHadBaselineReset = hadSlotReset;
      _lastCommitPacketValid = true;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
    }

    // Survivor deltas for bounce, identical-snapshot, and play-time restart checks.
    var surviving = 0;
    var restarted = 0;
    var actualRestarted = 0;
    final regShifts = <double>[];
    final survCurDurs = <double>[];
    var allIdentical = curTimed.length == _aPrevTimed.length && curTimed.isNotEmpty;
    for (final entry in curTimed.entries) {
      final prev = _aPrevTimed[entry.key];
      if (prev == null) {
        allIdentical = false;
        continue;
      }
      surviving++;
      final curSec = entry.value.$1;
      final prevSec = prev.$1;
      final shift = curSec - prevSec;
      survCurDurs.add(curSec);
      if (shift.abs() >= 1e-4) {
        allIdentical = false;
      }
      if (shift < -1.0) {
        regShifts.add(shift);
      }
      if (curSec < 10.0 || curSec < prevSec - 5.0) {
        restarted++;
      }
      if ((curSec < 10.0 && prevSec >= 10.0) ||
          curSec < prevSec - 5.0 ||
          (curSec < 10.0 && curSec < prevSec - 1.0)) {
        actualRestarted++;
      }
    }

    // Identical cached snapshot skip (up to 3 ticks without overwriting baseline or commit timestamp).
    // Never skip when curMap != _map so identical-duration players cannot indefinitely delay map confirmation.
    if (allIdentical && curMap == _map && _aIdenticalSkips < 3) {
      _aIdenticalSkips++;
      _lastCommitted = res;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
    }
    if (!allIdentical) {
      _aIdenticalSkips = 0;
    }

    // Uniform stale-cache bounce check (runs before isPlayTimeRestart).
    if (surviving >= 4 && regShifts.length * 4 >= surviving * 3) {
      var minReg = regShifts[0];
      var maxReg = regShifts[0];
      for (var i = 1; i < regShifts.length; i++) {
        final s = regShifts[i];
        if (s < minReg) minReg = s;
        if (s > maxReg) maxReg = s;
      }
      survCurDurs.sort();
      final medianCur = survCurDurs[survCurDurs.length ~/ 2];
      if (maxReg - minReg <= 1.0 && medianCur >= 10.0) {
        _aBounceSkips++;
        if (_aBounceSkips <= 3) {
          _lastCommitted = res;
          _lastCommitAccepted = true;
          return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
        }
        _aBounceSkips = 0;
        _aBounceRecovery = true;
        _aPrevTimed = curTimed;
        _aPrevInvalidNames = curInvalidNames;
        _aPrevAllDurs = curAllDurs;
        _aPrevClaimed = claimed;
        _aPrevListed = listed;
        _aAnchors
          ..clear()
          ..add((nowMs, curTimed));
        _lastCommitMs = nowMs;
        _lastCommitted = res;
        _lastCommitAccepted = true;
        return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed);
      }
      _aBounceSkips = 0;
    } else {
      _aBounceSkips = 0;
    }

    // Expire stale map-spoofing state before evaluating new map transitions so a genuine changelevel
    // after >60s of quiet play never revives an already-expired mapSpoofing flag.
    if (_aMapSpoofing && !_isA2sMapSpoofActive(nowMs)) {
      _aMapSpoofing = false;
      _aRotatingMaps = false;
      _aMapSpoofSessionPinned = false;
      _aLastMapSpoofMs = null;
    }

    // Play-time restart or confirmed map change (2 ticks ordinary, 3 ticks under active split-clock/map-spoof continuity).
    final dtMsRaw = nowMs - _lastCommitMs!;
    final isPlayTimeRestart = surviving >= 4 && restarted * 4 >= surviving * 3;
    final minLen = math.min(curTimed.length, _aPrevTimed.length);
    final backwardRegressionPre = (surviving >= 3 && regShifts.length >= 2) ||
        (surviving >= 1 && surviving < 3 && regShifts.length == surviving);
    final rosterContinuous = maxSlots == _maxSlots &&
        dtMsRaw > 0 &&
        dtMsRaw <= FakePlayerFilter._aMaxDtMs &&
        !isPlayTimeRestart &&
        !_aBounceRecovery &&
        !backwardRegressionPre &&
        surviving >= 4 &&
        minLen > 0 &&
        surviving * 4 >= minLen * 3;
    final anchorContinuous = maxSlots == _maxSlots &&
        dtMsRaw > 0 &&
        dtMsRaw <= FakePlayerFilter._aMaxDtMs &&
        !isPlayTimeRestart &&
        !_aBounceRecovery &&
        !backwardRegressionPre &&
        surviving >= 2 &&
        restarted == 0;
    final hasActiveSplitContinuity = _aPendingMapHadContinuity &&
        ((rosterContinuous &&
                _aSplitConfirmCount > 0 &&
                _aLastStrongSplitMs != null &&
                nowMs - _aLastStrongSplitMs! <= FakePlayerFilter._aWindowMs) ||
            (_aMapSpoofing && (rosterContinuous || anchorContinuous)));

    // Cold-start recovery & rotating-map detection: record continuous map samples on continuous
    // non-restarted survivors (anchorContinuous) so >= 3 distinct maps in 20s enables map-spoofing
    // protection without affecting clean map changes.
    // Cold-start adoption is strictly bounded to initial startup (_aCommittedTicks <= 6 && !_aServerProven && !_aMapSpoofing)
    // so mid-session map changes always go through mapChangeConfirmed.
    if (!isPlayTimeRestart && curMap != _map && (rosterContinuous || anchorContinuous) && curMap.isNotEmpty) {
      if (anchorContinuous) {
        _recordMapSample(curMap, nowMs, continuous: true);
        if (_aMapSpoofing) {
          _aLastMapSpoofMs = nowMs;
          if (_isA2sProvenActive(nowMs)) {
            _aMapSpoofSessionPinned = true;
          }
        }
      } else {
        _recordMapSample(curMap, nowMs, continuous: false);
      }
      if (rosterContinuous && _aCommittedTicks <= 6 && !_aServerProven && !_aMapSpoofing) {
        var curHits = 0;
        var baseHits = 0;
        for (final s in _aMapSamples) {
          if (s.$2 == curMap) curHits++;
          if (s.$2 == _map) baseHits++;
        }
        if (curHits >= 2 && curHits > baseHits && baseHits <= 1) {
          _map = curMap;
          _aDisplayMap = rawDisplayMap;
          _aPendingMap = null;
          _aPendingMapTicks = 0;
          _aPendingMapHadContinuity = false;
        }
      }
    } else if (!isPlayTimeRestart && curMap == _map && curMap.isNotEmpty) {
      _recordMapSample(curMap, nowMs, continuous: anchorContinuous);
      if (_aDisplayMap.isEmpty && rawDisplayMap.isNotEmpty) {
        _aDisplayMap = rawDisplayMap;
      }
      // Path 2: continuous bounce-back A -> B -> A on non-restarted survivors.
      if (_aPendingMap != null && _aPendingMap != curMap && _aPendingMapHadContinuity && anchorContinuous) {
        _aMapBounceTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aMapSpoofExpireMs);
        _aMapBounceTimes.add(nowMs);
        if (_aMapBounceTimes.length >= 2) {
          _aMapSpoofing = true;
          _aRotatingMaps = true;
          _aLastMapSpoofMs = nowMs;
          if (_isA2sProvenActive(nowMs)) {
            _aMapSpoofSessionPinned = true;
          }
        } else if (_aServerProven) {
          _aMapSpoofing = true;
          _aLastMapSpoofMs = nowMs;
          if (_isA2sProvenActive(nowMs)) {
            _aMapSpoofSessionPinned = true;
          }
        }
      }
    }

    final mapChangeConfirmed = curMap != _map &&
        _aPendingMap == curMap &&
        (!hasActiveSplitContinuity || _aPendingMapTicks >= 2);
    if (isPlayTimeRestart || mapChangeConfirmed) {
      final wasProven = _aServerProven && _aGhosts.isNotEmpty;
      final reason = isPlayTimeRestart ? FakeFilterResetReason.playTimeRestart : FakeFilterResetReason.mapChange;
      final reportBaselineReset = mapChangeConfirmed || (actualRestarted * 4 >= surviving * 3);
      reset();
      if (reportBaselineReset) {
        _lastCommitHadBaselineReset = true;
        _lastCommitBaselineResetReason = reason;
      }
      if (wasProven) {
        _lastCommitResetReason = reason;
      }
      _family = 'a2s';
      _gameKey = gameKey;
      _initialized = true;
      _map = curMap;
      _aDisplayMap = rawDisplayMap;
      _aPendingMap = null;
      _aPendingMapTicks = 0;
      _maxSlots = maxSlots;
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aCommittedTicks = 1;
      _aMinClaimedInWindow = claimed > 0 ? claimed : -1;
      _aMaxClaimedInWindow = claimed > 0 ? claimed : -1;
      _aMinListedInWindow = listed > 0 ? listed : -1;
      _aMaxListedInWindow = listed > 0 ? listed : -1;
      _aCheckingStartupLatch = false;
      _resetA2sCleanWindow();
      _aCleanStartMs = nowMs;
      _aCleanTicks = listed >= claimed - 1 && curTimed.isNotEmpty ? 1 : 0;
      _recordMapSample(curMap, nowMs, continuous: false);
      _aAnchors.add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitPacketValid = true;
      _lastCommitAccepted = true;
      return FilteredPlayers(res.players);
    }
    if (curMap != _map) {
      if (_aPendingMap == curMap) {
        _aPendingMapTicks++;
      } else {
        _aPendingMap = curMap;
        _aPendingMapTicks = 1;
        _aPendingMapHadContinuity = rosterContinuous || anchorContinuous;
      }
      _lastCommitMapPending = rosterContinuous || anchorContinuous;
      if (!(_aMapSpoofing && (rosterContinuous || anchorContinuous))) {
        // Unproven single-tick map flicker: preserve anchors when roster is continuous and run
        // split-clock corroboration without learning direct arrival/vanish events across the boundary.
        _aCommittedTicks++;
        _pruneA2s(nowMs);
        _cleanupReconnectGhosts(curTimed);
        final wasProvenBefore = _isA2sProvenActive(nowMs);
        if (rosterContinuous) {
          final splitInfo = _analyzeSplitClock(curTimed, nowMs, dtMsRaw);
          if (splitInfo.hasCleanFloatTwoClock) {
            _aTwoClockSuspicionHits++;
            _aLastTwoClockSuspicionMs = nowMs;
          }
          if (splitInfo.names != null) {
            if (splitInfo.fromCandidates) {
              _promoteCandidateWitnesses(splitInfo.promotedWitnesses, nowMs, splitInfo.directCount);
            }
            _applySplitClockPropagation(
              splitInfo.names!,
              curTimed,
              nowMs,
              allFloat: splitInfo.allFloat,
              directCount: splitInfo.directCount,
            );
          }
          _updateNewcomerHoldTicks(curTimed, wasProvenBeforeTick: wasProvenBefore);
          _updateRealDepartureGrace(res.players, nowMs, allowGrace: wasProvenBefore);
          _pushAnchor(nowMs, curTimed);
        } else {
          _aDepartureGrace.clear();
          _aAnchors
            ..clear()
            ..add((nowMs, curTimed));
        }
        _aPrevTimed = curTimed;
        _aPrevInvalidNames = curInvalidNames;
        _aPrevAllDurs = curAllDurs;
        _aPrevClaimed = claimed;
        _aPrevListed = listed;
        _lastCommitMs = nowMs;
        _lastCommitted = res;
        _lastCommitAccepted = true;
        return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed, commitHidden: true);
      }
    } else {
      _aPendingMap = null;
      _aPendingMapTicks = 0;
      _aPendingMapHadContinuity = false;
    }
    _aCommittedTicks++;
    if (claimed > 0) {
      if (_aMinClaimedInWindow < 0 || claimed < _aMinClaimedInWindow) {
        _aMinClaimedInWindow = claimed;
      }
      if (claimed > _aMaxClaimedInWindow) {
        _aMaxClaimedInWindow = claimed;
      }
    }
    if (listed > 0) {
      if (_aMinListedInWindow < 0 || listed < _aMinListedInWindow) {
        _aMinListedInWindow = listed;
      }
      if (listed > _aMaxListedInWindow) {
        _aMaxListedInWindow = listed;
      }
    }

    // Prune rolling 60s windows and check hard 180s expiry.
    _pruneA2s(nowMs);
    final wasProvenBeforeTick = _isA2sProvenActive(nowMs);

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > FakePlayerFilter._aMaxDtMs) {
      _aMapSamples.clear();
      _aDepartureGrace.clear();
      _resetA2sCleanWindow();
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aAnchors
        ..clear()
        ..add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed, commitHidden: true);
    }

    // Post-bounce recovery or backward regression guard: rebaseline cleanly without learning.
    if (_aBounceRecovery) {
      _aBounceRecovery = false;
      _aDepartureGrace.clear();
      _resetA2sCleanWindow();
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aAnchors
        ..clear()
        ..add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed, commitHidden: true);
    }
    final backwardRegression = (surviving >= 3 && regShifts.length >= 2) ||
        (surviving >= 1 && surviving < 3 && regShifts.length == surviving);
    if (backwardRegression) {
      _aBounceRecovery = true;
      _aDepartureGrace.clear();
      _resetA2sCleanWindow();
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aAnchors
        ..clear()
        ..add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs, claimed: claimed, listed: listed, commitHidden: true);
    }

    // Fresh reconnect identity cleanup: remove ghost label when a previously absent name returns with < 15s,
    // or when a surviving name reconnects within the same tick (prev >= 30s -> cur < 15s).
    _cleanupReconnectGhosts(curTimed);

    final dtSec = dtMs / 1000.0;
    // Detect uniform stepped-clock shift across surviving players (e.g. clean 5s query-cached HLDS polled
    // at 2.5s where all survivors advance 0.0s or +5.0s together) so synchronized renames cancel cleanly.
    double? uniformSurvShift;
    if (surviving >= 3) {
      final shifts = <double>[];
      for (final entry in curTimed.entries) {
        final prev = _aPrevTimed[entry.key];
        if (prev != null) {
          shifts.add(entry.value.$1 - prev.$1);
        }
      }
      if (shifts.length >= 3) {
        shifts.sort();
        if (shifts.last - shifts.first <= 0.6 && shifts.first >= -0.5 && shifts.last <= dtSec + 6.0) {
          uniformSurvShift = shifts[shifts.length ~/ 2];
        }
      }
    }
    // Exclude players whose duration was invalid on either tick so mixed-validity wire floats never manufacture ghosts.
    final vanished = <String>[
      for (final nm in _aPrevTimed.keys)
        if (!curTimed.containsKey(nm) && !curInvalidNames.contains(nm)) nm,
    ];
    final arriving = <String>[
      for (final nm in curTimed.keys)
        if (!_aPrevTimed.containsKey(nm) && !_aPrevInvalidNames.contains(nm)) nm,
    ];

    // Stage 1: optimal 1D two-pointer rename cancellation within |cur[a] - (prev[v] + dtSec)| <= 2.0s
    // (and uniform stepped-clock shift cancellation within +-1.5s when all survivors share one stepped clock).
    // When a uniform survivor shift is established, evaluate both pass orders and keep the one that cancels
    // more renames (breaking ties in favor of the uniform stepped-clock shift) so greedy dtSec matching
    // cannot mis-pair closely spaced stepped-clock players.
    final matchedA = <String>{};
    final matchedV = <String>{};
    if (arriving.isNotEmpty && vanished.isNotEmpty) {
      final sortedA = List<String>.of(arriving)
        ..sort((x, y) {
          final cmp = curTimed[x]!.$1.compareTo(curTimed[y]!.$1);
          return cmp != 0 ? cmp : x.compareTo(y);
        });
      final sortedV = List<String>.of(vanished)
        ..sort((x, y) {
          final cmp = _aPrevTimed[x]!.$1.compareTo(_aPrevTimed[y]!.$1);
          return cmp != 0 ? cmp : x.compareTo(y);
        });

      void runMatchPass(double shiftSec, double tolSec, Set<String> outA, Set<String> outV) {
        final remA = <String>[
          for (final a in sortedA)
            if (!outA.contains(a)) a,
        ];
        final remV = <String>[
          for (final v in sortedV)
            if (!outV.contains(v)) v,
        ];
        var ai = 0;
        var vi = 0;
        while (ai < remA.length && vi < remV.length) {
          final curSec = curTimed[remA[ai]]!.$1;
          final expectedSec = _aPrevTimed[remV[vi]]!.$1 + shiftSec;
          if (curSec < expectedSec - tolSec) {
            ai++;
          } else if (curSec > expectedSec + tolSec) {
            vi++;
          } else {
            outA.add(remA[ai]);
            outV.add(remV[vi]);
            ai++;
            vi++;
          }
        }
      }

      if (uniformSurvShift != null && (uniformSurvShift - dtSec).abs() > 0.5) {
        final stepA = <String>{};
        final stepV = <String>{};
        runMatchPass(uniformSurvShift, 1.5, stepA, stepV);
        runMatchPass(dtSec, 2.0, stepA, stepV);

        final dtA = <String>{};
        final dtV = <String>{};
        runMatchPass(dtSec, 2.0, dtA, dtV);
        runMatchPass(uniformSurvShift, 1.5, dtA, dtV);

        if (stepA.length >= dtA.length) {
          matchedA.addAll(stepA);
          matchedV.addAll(stepV);
        } else {
          matchedA.addAll(dtA);
          matchedV.addAll(dtV);
        }
      } else {
        runMatchPass(dtSec, 2.0, matchedA, matchedV);
      }
    }

    // Stage 2: cancel remaining arrivals against unmatched previous duplicate/blank row durations.
    if (arriving.length > matchedA.length && _aPrevAllDurs.length > _aPrevTimed.length) {
      final sortedPrevAll = List<double>.of(_aPrevAllDurs)..sort();
      final sortedPrevUnique = <double>[for (final v in _aPrevTimed.values) v.$1]..sort();
      final extraPrevDurs = <double>[];
      var ui = 0;
      for (final d in sortedPrevAll) {
        while (ui < sortedPrevUnique.length && sortedPrevUnique[ui] < d - 1e-9) {
          ui++;
        }
        if (ui < sortedPrevUnique.length && (sortedPrevUnique[ui] - d).abs() <= 1e-9) {
          ui++;
        } else {
          extraPrevDurs.add(d);
        }
      }
      if (extraPrevDurs.isNotEmpty) {
        final remA = <String>[
          for (final a in arriving)
            if (!matchedA.contains(a)) a,
        ]..sort((x, y) {
            final cmp = curTimed[x]!.$1.compareTo(curTimed[y]!.$1);
            return cmp != 0 ? cmp : x.compareTo(y);
          });
        var ai = 0;
        var ei = 0;
        while (ai < remA.length && ei < extraPrevDurs.length) {
          final curSec = curTimed[remA[ai]]!.$1;
          final expectedSec = extraPrevDurs[ei] + dtSec;
          if (curSec < expectedSec - 2.0) {
            ai++;
          } else if (curSec > expectedSec + 2.0) {
            ei++;
          } else {
            matchedA.add(remA[ai]);
            ai++;
            ei++;
          }
        }
      }
    }

    // Short-list omission-deficit guard: keep full tick-level protection when claimed is constant
    // (preserves clean 20->5->20 and 24->20->24 controls) or on tick 2 with no prior omission history,
    // while allowing shifting-claim impossible arrivals to prove promptly and excluding individually
    // verified continuous omitted-gap returns on mixed ticks.
    bool isContinuousOmittedReturn(String a) {
      final ve = _aRecentVanished[a];
      if (ve == null || !ve.omittedGap) return false;
      final dur = curTimed[a];
      if (dur == null) return false;
      final elapsedSec = (nowMs - ve.lastSeenMs) / 1000.0;
      if (elapsedSec <= 0.0) return false;
      final expected = ve.lastDurSec + elapsedSec;
      return (dur.$1 - expected).abs() <= 3.0;
    }

    final prevDeficit = math.max(0, _aPrevClaimed - _aPrevListed);
    final omittedReturns = <String>{
      for (final a in arriving)
        if (!matchedA.contains(a) && isContinuousOmittedReturn(a)) a,
    };
    final unmatchedLong = <String>[
      for (final a in arriving)
        if (!matchedA.contains(a) && curTimed[a]!.$1 >= dtSec + 60.0) a,
    ];
    final allLongAreOmittedReturns =
        unmatchedLong.isNotEmpty && unmatchedLong.every(omittedReturns.contains);
    final unmatchedVanishedCount = vanished.length - matchedV.length;
    final shortListRecovery = prevDeficit > 0 &&
        arriving.length <= prevDeficit + 1 &&
        (claimed == _aPrevClaimed ||
            _aCommittedTicks <= 2 ||
            unmatchedVanishedCount <= 1 ||
            allLongAreOmittedReturns);

    final impossible = shortListRecovery
        ? const <String>[]
        : <String>[
            for (final a in arriving)
              if (!matchedA.contains(a) && !omittedReturns.contains(a) && curTimed[a]!.$1 >= dtSec + 60.0) a,
          ];
    final returningImp = <String>[
      for (final a in impossible)
        if (_aRecentVanished[a] != null && !_aRecentVanished[a]!.omittedGap) a,
    ];
    var returningAll = 0;
    if (!shortListRecovery) {
      for (final a in arriving) {
        final ve = _aRecentVanished[a];
        if (!matchedA.contains(a) && !omittedReturns.contains(a) && ve != null && !ve.omittedGap) {
          returningAll++;
        }
      }
    }

    final isSwap = !shortListRecovery &&
        vanished.length >= 6 &&
        impossible.length >= 6 &&
        impossible.length * 2 >= arriving.length;
    final isAsyncImp = !shortListRecovery &&
        !isSwap &&
        impossible.length >= 3 &&
        impossible.length * 2 >= arriving.length;
    final isRetGhosts = !shortListRecovery && returningImp.length >= 2;
    final isGhostEvent = isSwap || isAsyncImp || isRetGhosts;

    // Label newly arrived ghosts on ghost events before multi-anchor corroboration,
    // or retain isolated unmatched long float arrivals as bounded candidate direct witnesses (RC1).
    final newlyLabeled = <String>{};
    if (isSwap) {
      for (final a in arriving) {
        if (!matchedA.contains(a) && !omittedReturns.contains(a) && curTimed[a]!.$1 >= dtSec + 15.0) {
          final isDirect = curTimed[a]!.$1 >= dtSec + 60.0;
          final prevDirect = _aGhosts[a]?.directEvidenceMs;
          FakePlayerFilter._putCapped(_aGhosts, a, _GhostEntry(0, nowMs, isDirect ? nowMs : prevDirect));
          _aCandidateWitnesses.remove(a);
          newlyLabeled.add(a);
        }
      }
    } else if (isAsyncImp || isRetGhosts) {
      for (final a in arriving) {
        if (!matchedA.contains(a) && !omittedReturns.contains(a) && curTimed[a]!.$1 >= dtSec + 60.0) {
          FakePlayerFilter._putCapped(_aGhosts, a, _GhostEntry(0, nowMs, nowMs));
          _aCandidateWitnesses.remove(a);
          newlyLabeled.add(a);
        }
      }
    } else if (!shortListRecovery && impossible.isNotEmpty) {
      for (final a in impossible) {
        final dur = curTimed[a];
        if (dur != null && dur.$2 && !_aGhosts.containsKey(a)) {
          FakePlayerFilter._putCapped(_aCandidateWitnesses, a, nowMs);
        }
      }
    }

    // Multi-anchor inverted split-clock analysis (read-only across anchors before any witness promotion).
    final splitInfo = _analyzeSplitClock(curTimed, nowMs, dtMs);
    if (splitInfo.hasCleanFloatTwoClock) {
      _aTwoClockSuspicionHits++;
      _aLastTwoClockSuspicionMs = nowMs;
    }
    final ghostClass = splitInfo.names;

    // Rehabilitation on ghost events (excluding active corroborated ghostClass and newly labeled names).
    if (isGhostEvent) {
      for (final nm in _aGhosts.keys.toList()) {
        if (newlyLabeled.contains(nm) || (ghostClass != null && ghostClass.contains(nm))) {
          continue;
        }
        final entry = _aGhosts[nm]!;
        final prev = _aPrevTimed[nm];
        final cur = curTimed[nm];
        if (prev != null &&
            cur != null &&
            cur.$1 >= prev.$1 - 2.0 &&
            cur.$1 <= prev.$1 + dtSec + 15.0) {
          final next = entry.streak + 1;
          if (next >= 2) {
            _aGhosts.remove(nm);
          } else {
            FakePlayerFilter._putCapped(
              _aGhosts,
              nm,
              _GhostEntry(next, nowMs, entry.directEvidenceMs, freshSplitHits: entry.freshSplitHits),
            );
          }
        } else if (cur != null) {
          FakePlayerFilter._putCapped(
            _aGhosts,
            nm,
            _GhostEntry(0, nowMs, entry.directEvidenceMs, freshSplitHits: entry.freshSplitHits),
          );
        } else {
          entry.streak = 0;
        }
      }
    } else if (_aGhosts.isNotEmpty) {
      for (final nm in _aGhosts.keys.toList()) {
        final entry = _aGhosts[nm]!;
        final prev = _aPrevTimed[nm];
        final cur = curTimed[nm];
        if (prev == null ||
            cur == null ||
            cur.$1 < prev.$1 - 2.0 ||
            cur.$1 > prev.$1 + dtSec + 15.0) {
          entry.streak = 0;
        }
        if (cur != null) {
          FakePlayerFilter._putCapped(
            _aGhosts,
            nm,
            _GhostEntry(entry.streak, nowMs, entry.directEvidenceMs, freshSplitHits: entry.freshSplitHits),
          );
        }
      }
    }

    // Apply corroborated split-clock propagation without self-renewing directEvidenceMs.
    if (ghostClass != null) {
      if (splitInfo.fromCandidates) {
        _promoteCandidateWitnesses(splitInfo.promotedWitnesses, nowMs, splitInfo.directCount);
      }
      _applySplitClockPropagation(
        ghostClass,
        curTimed,
        nowMs,
        allFloat: splitInfo.allFloat,
        directCount: splitInfo.directCount,
      );
    }

    // Update server proof state.
    if (isGhostEvent) {
      if (!_aEventTimes.contains(nowMs)) {
        _aEventTimes.add(nowMs);
      }
      _aLastEventMs = nowMs;
      _aDirectEvents.add(
        _A2sDirectEvent(
          timestampMs: nowMs,
          directCount: impossible.length,
          kind: isSwap ? 'swap' : (isAsyncImp ? 'asyncImp' : 'retGhosts'),
          directNames: Set<String>.unmodifiable(impossible),
        ),
      );
      if (isSwap) {
        _aSwapTimes.add(nowMs);
      }
      var discontinuousRet = 0;
      for (final a in returningImp) {
        final ve = _aRecentVanished[a]!;
        final elapsedSec = (nowMs - ve.lastSeenMs) / 1000.0;
        if ((curTimed[a]!.$1 - (ve.lastDurSec + elapsedSec)).abs() > 3.0) {
          discontinuousRet++;
        }
      }
      final strongSingleTickSplit = ghostClass != null &&
          splitInfo.allFloat &&
          splitInfo.directCount >= 3 &&
          (returningImp.length >= 3 || (isSwap && impossible.length >= 6));
      if (_aSwapTimes.length >= 3 ||
          (_aSwapTimes.length >= 2 && returningAll >= 4) ||
          _aEventTimes.length >= 3 ||
          (_aEventTimes.length >= 2 && (returningImp.length >= 2 || ghostClass != null || discontinuousRet >= 3)) ||
          strongSingleTickSplit) {
        _aServerProven = true;
        if (ghostClass != null) {
          _aLastCorrobMs = nowMs;
        }
        if (!_aMapSpoofing && _aMapBounceTimes.isNotEmpty) {
          _aMapSpoofing = true;
          _aLastMapSpoofMs = _aMapBounceTimes.last;
          if (_aMapBounceTimes.length >= 2) {
            _aRotatingMaps = true;
          }
        }
        if (_isA2sMapSpoofActive(nowMs)) {
          _aMapSpoofSessionPinned = true;
        }
      }
    }

    // Phase P2 conservative derived suffix-tail filter: catches 1-2 unmatched tail fake arrivals
    // (dur >= dtSec + 60s) and returning 15s..60s tail fakes on already-proven active split-clock
    // servers with zero omission deficit and strict packet-order suffix position. Derived-only
    // (directEvidenceMs = null) so it can never self-reinforce or extend proof expiry.
    if (wasProvenBeforeTick &&
        _aSplitConfirmCount >= 1 &&
        _aLastStrongSplitMs != null &&
        nowMs - _aLastStrongSplitMs! <= 30000 &&
        !shortListRecovery &&
        _aPrevClaimed == _aPrevListed &&
        claimed == listed &&
        curMap == _map &&
        !_aBounceRecovery &&
        !backwardRegression &&
        dtMs > 0 &&
        dtMs <= FakePlayerFilter._aMaxDtMs) {
      final tailCandidates = <String>[];
      for (final a in arriving) {
        if (matchedA.contains(a) || omittedReturns.contains(a) || _aGhosts.containsKey(a)) continue;
        final dur = curTimed[a];
        if (dur == null || !dur.$2) continue;
        final isLongImpossible = dur.$1 >= dtSec + 60.0;
        final ve = _aRecentVanished[a];
        final isReturningTail = dur.$1 >= dtSec + 15.0 && ve != null && !ve.omittedGap;
        if (isLongImpossible || isReturningTail) {
          tailCandidates.add(a);
        }
      }
      if (tailCandidates.isNotEmpty && tailCandidates.length <= 2) {
        var lastSurvivingRealIdx = -1;
        for (var i = 0; i < res.players.length; i++) {
          final nm = res.players[i].name.trim();
          if (nm.isEmpty || nameCounts[nm] != 1) continue;
          if (_aPrevTimed.containsKey(nm) && !_aGhosts.containsKey(nm)) {
            lastSurvivingRealIdx = i;
          }
        }
        var provenGhostsSeen = 0;
        final candidateSet = tailCandidates.toSet();
        for (var i = 0; i < res.players.length; i++) {
          final nm = res.players[i].name.trim();
          if (nm.isEmpty || nameCounts[nm] != 1) continue;
          if (_aGhosts.containsKey(nm)) {
            provenGhostsSeen++;
            continue;
          }
          if (candidateSet.contains(nm) && i > lastSurvivingRealIdx && provenGhostsSeen >= 2) {
            FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(0, nowMs, null));
          }
        }
      }
    }

    // Track unmatched non-ghost arrivals still visible on this tick (prevents premature settled state).
    var unmatchedVisibleArrivals = 0;
    for (final a in arriving) {
      if (!matchedA.contains(a) && !omittedReturns.contains(a) && !_aGhosts.containsKey(a)) {
        unmatchedVisibleArrivals++;
      }
    }
    _aLastUnmatchedVisibleArrivals = unmatchedVisibleArrivals;
    _updateNewcomerHoldTicks(
      curTimed,
      wasProvenBeforeTick: wasProvenBeforeTick,
      matchedA: omittedReturns.isEmpty ? matchedA : <String>{...matchedA, ...omittedReturns},
      shortListRecovery: shortListRecovery,
    );
    _updateRealDepartureGrace(res.players, nowMs, allowGrace: wasProvenBeforeTick);

    // Update rolling 60s vanished set after counting returns using the previous commit timestamp
    // when lastDurSec was actually observed.
    final prevSeenMs = _lastCommitMs!;
    for (final a in arriving) {
      _aRecentVanished.remove(a);
    }
    final curDeficit = math.max(0, claimed - listed);
    final omittedGap = curDeficit > 0 && curDeficit >= vanished.length;
    for (final v in vanished) {
      if (!matchedV.contains(v)) {
        FakePlayerFilter._putCapped(_aRecentVanished, v, _VanishedEntry(prevSeenMs, _aPrevTimed[v]!.$1, omittedGap));
      }
    }

    _pushAnchor(nowMs, curTimed);
    _aPrevTimed = curTimed;
    _aPrevInvalidNames = curInvalidNames;
    _aPrevAllDurs = curAllDurs;
    _aPrevClaimed = claimed;
    _aPrevListed = listed;
    _lastCommitMs = nowMs;
    _lastCommitted = res;
    _lastCommitAccepted = true;
    final claimedSpread = (_aMinClaimedInWindow > 0 && _aMaxClaimedInWindow >= _aMinClaimedInWindow)
        ? (_aMaxClaimedInWindow - _aMinClaimedInWindow)
        : 0;
    final listedSpread = (_aMinListedInWindow > 0 && _aMaxListedInWindow >= _aMinListedInWindow)
        ? (_aMaxListedInWindow - _aMinListedInWindow)
        : 0;
    final hasRawChurn = math.max(claimedSpread, listedSpread) >= 5 && _aCommittedTicks <= 8;
    if (_isA2sProvenActive(nowMs)) {
      _aCheckingStartupLatch = false;
      _resetA2sCleanWindow();
    } else if ((hasRawChurn || _aEventTimes.isNotEmpty) && _aCommittedTicks <= 8) {
      _aCheckingStartupLatch = true;
      _resetA2sCleanWindow();
    } else if (_aCommittedTicks > 8 && _aEventTimes.isEmpty) {
      _aCheckingStartupLatch = false;
    }
    if (!_isA2sProvenActive(nowMs) &&
        !isGhostEvent &&
        !shortListRecovery &&
        !_aMapSpoofing &&
        !splitInfo.hasCleanFloatTwoClock &&
        _aGhosts.isEmpty &&
        _aEventTimes.isEmpty &&
        _aCandidateWitnesses.isEmpty &&
        !a2sTwoClockSuspected &&
        curMap == _map &&
        !_lastCommitMapPending &&
        listed >= claimed - 1 &&
        curTimed.isNotEmpty) {
      _aCleanStartMs ??= prevSeenMs;
      _aCleanTicks++;
      final survShifts = <double>[];
      final prevAnchor = _aAnchors.length >= 2 ? _aAnchors[_aAnchors.length - 2].$2 : null;
      if (prevAnchor != null) {
        for (final entry in curTimed.entries) {
          final prev = prevAnchor[entry.key];
          if (prev != null) {
            survShifts.add(entry.value.$1 - prev.$1);
          }
        }
      }
      if (survShifts.isNotEmpty) {
        survShifts.sort();
        final median = survShifts[survShifts.length ~/ 2];
        final tol = math.max(1.5, dtSec * 0.35);
        if (median > 0.0 && (median - dtSec).abs() <= tol) {
          _aCleanAdvancingTicks++;
        }
      }
    } else if (_isA2sProvenActive(nowMs) ||
        isGhostEvent ||
        _aMapSpoofing ||
        splitInfo.hasCleanFloatTwoClock ||
        _aEventTimes.isNotEmpty ||
        _aCandidateWitnesses.isNotEmpty ||
        a2sTwoClockSuspected ||
        listed < claimed - 1) {
      _resetA2sCleanWindow();
    }
    final projected = _projectA2s(res.players, nowMs, claimed: claimed, listed: listed, commitHidden: true);
    if (projected.phase == VerificationPhase.filtering) {
      _aFilteringTicks++;
    } else if (projected.phase == VerificationPhase.stable || projected.phase == VerificationPhase.inconclusive) {
      _aFilteringTicks = 0;
    }
    return projected;
  }

  FilteredPlayers _projectA2s(
    List<PlayerInfo> players,
    int nowMs, {
    int claimed = 0,
    int listed = 0,
    bool commitHidden = false,
  }) {
    final active = _isA2sProvenActive(nowMs);
    final mapSpoof = _isA2sMapSpoofActive(nowMs);
    final rotating = mapSpoof && _aRotatingMaps;
    if (!active || _aGhosts.isEmpty || players.isEmpty) {
      final claimedSpread = (_aMinClaimedInWindow > 0 && _aMaxClaimedInWindow >= _aMinClaimedInWindow)
          ? (_aMaxClaimedInWindow - _aMinClaimedInWindow)
          : 0;
      final listedSpread = (_aMinListedInWindow > 0 && _aMaxListedInWindow >= _aMinListedInWindow)
          ? (_aMaxListedInWindow - _aMinListedInWindow)
          : 0;
      final hasRawChurn = math.max(claimedSpread, listedSpread) >= 5 && _aCommittedTicks <= 8;
      final startupLatched = _aCheckingStartupLatch && _aCommittedTicks <= 8;
      final hasTwoClockSuspicion = !active &&
          _aTwoClockSuspicionHits > 0 &&
          _aLastTwoClockSuspicionMs != null &&
          nowMs - _aLastTwoClockSuspicionMs! <= FakePlayerFilter._aTwoClockSuspicionWindowMs;
      final suspicious = !active &&
          (_aEventTimes.isNotEmpty ||
              hasTwoClockSuspicion ||
              (mapSpoof && _aCommittedTicks <= 6) ||
              hasRawChurn ||
              startupLatched);
      final isLiveClean = !active &&
          !suspicious &&
          !mapSpoof &&
          _aGhosts.isEmpty &&
          _aEventTimes.isEmpty &&
          _aCandidateWitnesses.isEmpty &&
          _aCleanTicks >= FakePlayerFilter._cleanMinTicks &&
          _aCleanAdvancingTicks >= FakePlayerFilter._cleanMinAdvancingTicks &&
          _aCleanStartMs != null &&
          nowMs - _aCleanStartMs! >= FakePlayerFilter._cleanMinWindowMs &&
          listed >= claimed - 1 &&
          players.isNotEmpty;
      return FilteredPlayers(
        players,
        filtering: active,
        checking: suspicious,
        phase: active
            ? VerificationPhase.stable
            : (suspicious
                ? VerificationPhase.checking
                : (isLiveClean ? VerificationPhase.clean : VerificationPhase.idle)),
        mapSpoofing: mapSpoof,
        rotatingMaps: rotating,
      );
    }
    final nameCounts = <String, int>{};
    for (final p in players) {
      final nm = p.name.trim();
      if (nm.isNotEmpty) {
        nameCounts[nm] = (nameCounts[nm] ?? 0) + 1;
      }
    }
    final hidden = <int>{};
    final provisional = <int>{};
    for (var i = 0; i < players.length; i++) {
      final p = players[i];
      final nm = p.name.trim();
      if (nm.isEmpty || nameCounts[nm] != 1) continue;
      final dur = _extractA2sDuration(p);
      if (dur == null) continue;
      final ghost = _aGhosts[nm];
      if (ghost != null && (dur.$1 >= 15.0 || (dur.$2 && ghost.freshSplitHits >= 2))) {
        hidden.add(i);
        continue;
      }
      final hold = _aNewcomerHoldTicks[nm] ?? 0;
      final maxHold = (dur.$1 < 15.0 && ghost != null && ghost.freshSplitHits >= 1) ? 3 : 2;
      if (hold >= 1 && hold <= maxHold) {
        provisional.add(i);
      }
    }
    final graced = <PlayerInfo>[];
    if (_aDepartureGrace.isNotEmpty) {
      for (final entry in _aDepartureGrace.entries) {
        if (entry.value != 1) continue;
        final nm = entry.key;
        if (_aGhosts.containsKey(nm) || nameCounts.containsKey(nm)) continue;
        final saved = _aLastVisibleReal[nm];
        if (saved != null) {
          graced.add(saved);
        }
      }
    }
    if (hidden.isEmpty && provisional.isEmpty && graced.isEmpty) {
      if (commitHidden) {
        _aSameHiddenStreak = 0;
      }
      return FilteredPlayers(
        players,
        filtering: true,
        checking: false,
        phase: VerificationPhase.stable,
        mapSpoofing: mapSpoof,
        rotatingMaps: rotating,
      );
    }
    if (commitHidden) {
      if (hidden.isNotEmpty) {
        _recordA2sHiddenCount(hidden.length);
      } else {
        _aSameHiddenStreak = 0;
      }
    }
    var hMin = hidden.length;
    var hMax = hidden.length;
    if (_aRecentHiddenCounts.isNotEmpty) {
      hMin = _aRecentHiddenCounts.first;
      hMax = _aRecentHiddenCounts.first;
      for (final v in _aRecentHiddenCounts) {
        if (v < hMin) hMin = v;
        if (v > hMax) hMax = v;
      }
    }
    final visible = <PlayerInfo>[
      for (var i = 0; i < players.length; i++)
        if (!hidden.contains(i) && !provisional.contains(i)) players[i],
      ...graced,
    ];
    final VerificationPhase phase;
    if (hidden.isEmpty) {
      phase = VerificationPhase.checking;
    } else if (_aSplitConfirmCount == 0 && _aLastUnmatchedVisibleArrivals >= 4 && _aFilteringTicks < 2) {
      phase = VerificationPhase.filtering;
    } else if (mapSpoof &&
        _aSplitConfirmCount == 0 &&
        visible.isNotEmpty &&
        visible.length <= 4 &&
        _aCommittedTicks >= 6) {
      phase = VerificationPhase.inconclusive;
    } else {
      phase = VerificationPhase.stable;
    }
    return FilteredPlayers(
      visible,
      hidden: hidden.length,
      hiddenIndices: hidden,
      filtering: true,
      checking: phase == VerificationPhase.filtering || phase == VerificationPhase.checking,
      detected: hidden.length,
      phase: phase,
      provisionalHidden: provisional.length,
      mapSpoofing: mapSpoof,
      rotatingMaps: rotating,
      variableFakeCount: hidden.isNotEmpty && _aVariableHidden,
      hiddenMin: hidden.isNotEmpty ? hMin : 0,
      hiddenMax: hidden.isNotEmpty ? hMax : 0,
    );
  }
}
