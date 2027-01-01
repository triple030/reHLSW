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

  void _pruneA2s(int nowMs) {
    _aRecentVanished.removeWhere((_, v) => nowMs - v.lastSeenMs > FakePlayerFilter._aWindowMs);
    _aGhosts.removeWhere((_, g) => nowMs - g.lastSeenMs > FakePlayerFilter._aWindowMs);
    _aSwapTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aWindowMs);
    _aEventTimes.removeWhere((ts) => nowMs - ts > FakePlayerFilter._aWindowMs);
    _aAnchors.removeWhere((a) => nowMs - a.$1 > FakePlayerFilter._aAnchorPruneMs);
    if (_aServerProven && !_isA2sProvenActive(nowMs)) {
      _aServerProven = false;
      _aGhosts.clear();
      _aLastEventMs = null;
      _aLastCorrobMs = null;
      _aSplitConfirmCount = 0;
    }
  }

  Set<String>? _findCorroboratedSplitGhostClass(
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
    if (candidates.isEmpty) return null;

    Set<String>? bestClass;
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

      var directL = 0;
      var anyL = 0;
      for (var i = 0; i <= bestIdx; i++) {
        final g = _aGhosts[surv[i].$1];
        if (g != null) {
          anyL++;
          if (g.directEvidenceMs != null && nowMs - g.directEvidenceMs! <= FakePlayerFilter._aWindowMs) {
            directL++;
          }
        }
      }
      var directR = 0;
      var anyR = 0;
      for (var i = bestIdx + 1; i < surv.length; i++) {
        final g = _aGhosts[surv[i].$1];
        if (g != null) {
          anyR++;
          if (g.directEvidenceMs != null && nowMs - g.directEvidenceMs! <= FakePlayerFilter._aWindowMs) {
            directR++;
          }
        }
      }

      Set<String>? picked;
      if (directL >= 2 && anyR == 0) {
        picked = <String>{for (var i = 0; i <= bestIdx; i++) surv[i].$1};
      } else if (directR >= 2 && anyL == 0) {
        picked = <String>{for (var i = bestIdx + 1; i < surv.length; i++) surv[i].$1};
      }
      if (picked != null && bestGap > bestOverallGap) {
        bestOverallGap = bestGap;
        bestClass = picked;
      }
    }

    return bestClass;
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
      if (maxSlots != _maxSlots || (curMap != _map && curMap != _aPendingMap)) {
        return FilteredPlayers(res.players);
      }
      return _projectA2s(res.players, nowMs);
    }

    if (_family != null && _family != 'a2s') {
      reset();
    }
    _lastCommitResetReason = FakeFilterResetReason.none;
    if (!validPacket) {
      return FilteredPlayers(res.players);
    }
    _lastCommitPacketValid = true;

    // Duplicate-commit and non-increasing timestamp guards must run before any destructive resets.
    if (identical(res, _lastCommitted)) {
      return _projectA2s(res.players, nowMs);
    }
    if (_lastCommitMs != null && nowMs - _lastCommitMs! <= 0) {
      return _projectA2s(res.players, nowMs);
    }

    final curMap = FakePlayerFilter._normMap(res);
    if (_initialized && (maxSlots != _maxSlots || _gameKey != gameKey)) {
      reset();
    }

    // Empty player list grace tick: survive 1 transient empty tick without resetting, then reset on the 2nd.
    if (res.players.isEmpty) {
      if (_initialized && !_aEmptyGraceUsed) {
        _aEmptyGraceUsed = true;
        _lastCommitted = res;
        _lastCommitAccepted = true;
        return _projectA2s(res.players, nowMs);
      }
      reset();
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
      _aPendingMap = null;
      _maxSlots = maxSlots;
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
      return _projectA2s(res.players, nowMs);
    }

    // Survivor deltas for bounce, identical-snapshot, and play-time restart checks.
    var surviving = 0;
    var restarted = 0;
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
    }

    // Identical cached snapshot skip (up to 3 ticks without overwriting baseline or commit timestamp).
    if (allIdentical && _aIdenticalSkips < 3) {
      _aIdenticalSkips++;
      _lastCommitted = res;
      _lastCommitAccepted = true;
      return _projectA2s(res.players, nowMs);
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
          return _projectA2s(res.players, nowMs);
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
        return _projectA2s(res.players, nowMs);
      }
      _aBounceSkips = 0;
    } else {
      _aBounceSkips = 0;
    }

    // Play-time restart or confirmed 2-tick map change.
    final isPlayTimeRestart = surviving >= 4 && restarted * 4 >= surviving * 3;
    if (isPlayTimeRestart || (curMap != _map && _aPendingMap == curMap)) {
      final wasProven = _aServerProven && _aGhosts.isNotEmpty;
      final reason = isPlayTimeRestart ? FakeFilterResetReason.playTimeRestart : FakeFilterResetReason.mapChange;
      reset();
      if (wasProven) {
        _lastCommitResetReason = reason;
      }
      _family = 'a2s';
      _gameKey = gameKey;
      _initialized = true;
      _map = curMap;
      _aPendingMap = null;
      _maxSlots = maxSlots;
      _aPrevTimed = curTimed;
      _aPrevInvalidNames = curInvalidNames;
      _aPrevAllDurs = curAllDurs;
      _aPrevClaimed = claimed;
      _aPrevListed = listed;
      _aAnchors.add((nowMs, curTimed));
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      _lastCommitPacketValid = true;
      _lastCommitAccepted = true;
      return FilteredPlayers(res.players);
    }
    if (curMap != _map) {
      // Single-tick map flicker: preserve existing proof, rebaseline cleanly, and skip learning new spoof evidence.
      final minLen = math.min(curTimed.length, _aPrevTimed.length);
      final continuousRoster = surviving >= 4 && minLen > 0 && surviving * 4 >= minLen * 3;
      _aPendingMap = curMap;
      _lastCommitMapPending = continuousRoster;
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
      return _projectA2s(res.players, nowMs);
    }
    _aPendingMap = null;

    // Prune rolling 60s windows and check hard 180s expiry.
    _pruneA2s(nowMs);

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > FakePlayerFilter._aMaxDtMs) {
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
      return _projectA2s(res.players, nowMs);
    }

    // Post-bounce recovery or backward regression guard: rebaseline cleanly without learning.
    if (_aBounceRecovery) {
      _aBounceRecovery = false;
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
      return _projectA2s(res.players, nowMs);
    }
    final backwardRegression = (surviving >= 3 && regShifts.length >= 2) ||
        (surviving >= 1 && surviving < 3 && regShifts.length == surviving);
    if (backwardRegression) {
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
      return _projectA2s(res.players, nowMs);
    }

    // Fresh reconnect identity cleanup: remove ghost label when a previously absent name returns with < 15s.
    for (final entry in curTimed.entries) {
      if (!_aPrevTimed.containsKey(entry.key) &&
          !_aPrevInvalidNames.contains(entry.key) &&
          _aGhosts.containsKey(entry.key) &&
          entry.value.$1 < 15.0) {
        _aGhosts.remove(entry.key);
      }
    }

    final dtSec = dtMs / 1000.0;
    // Exclude players whose duration was invalid on either tick so mixed-validity wire floats never manufacture ghosts.
    final vanished = <String>[
      for (final nm in _aPrevTimed.keys)
        if (!curTimed.containsKey(nm) && !curInvalidNames.contains(nm)) nm,
    ];
    final arriving = <String>[
      for (final nm in curTimed.keys)
        if (!_aPrevTimed.containsKey(nm) && !_aPrevInvalidNames.contains(nm)) nm,
    ];

    // Stage 1: optimal 1D two-pointer rename cancellation within |cur[a] - (prev[v] + dtSec)| <= 2.0s.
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
      var ai = 0;
      var vi = 0;
      while (ai < sortedA.length && vi < sortedV.length) {
        final curSec = curTimed[sortedA[ai]]!.$1;
        final expectedSec = _aPrevTimed[sortedV[vi]]!.$1 + dtSec;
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

    // Short-list omission-deficit guard (blocks clean 20->5->20 and 24->20->24 short-list recoveries).
    final prevDeficit = math.max(0, _aPrevClaimed - _aPrevListed);
    final shortListRecovery = prevDeficit > 0 && arriving.length <= prevDeficit + 1;

    final impossible = shortListRecovery
        ? const <String>[]
        : <String>[
            for (final a in arriving)
              if (!matchedA.contains(a) && curTimed[a]!.$1 >= dtSec + 60.0) a,
          ];
    final returningImp = <String>[
      for (final a in impossible)
        if (_aRecentVanished[a] != null && !_aRecentVanished[a]!.omittedGap) a,
    ];
    var returningAll = 0;
    if (!shortListRecovery) {
      for (final a in arriving) {
        final ve = _aRecentVanished[a];
        if (!matchedA.contains(a) && ve != null && !ve.omittedGap) {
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

    // Label newly arrived ghosts on ghost events before multi-anchor corroboration.
    final newlyLabeled = <String>{};
    if (isSwap) {
      for (final a in arriving) {
        if (!matchedA.contains(a) && curTimed[a]!.$1 >= dtSec + 15.0) {
          final isDirect = curTimed[a]!.$1 >= dtSec + 60.0;
          final prevDirect = _aGhosts[a]?.directEvidenceMs;
          FakePlayerFilter._putCapped(_aGhosts, a, _GhostEntry(0, nowMs, isDirect ? nowMs : prevDirect));
          newlyLabeled.add(a);
        }
      }
    } else if (isAsyncImp || isRetGhosts) {
      for (final a in arriving) {
        if (!matchedA.contains(a) && curTimed[a]!.$1 >= dtSec + 60.0) {
          FakePlayerFilter._putCapped(_aGhosts, a, _GhostEntry(0, nowMs, nowMs));
          newlyLabeled.add(a);
        }
      }
    }

    // Multi-anchor inverted split-clock corroboration (zero guessing: requires direct ghosts exclusively in one class).
    final ghostClass = _findCorroboratedSplitGhostClass(curTimed, nowMs, dtMs);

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
            FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(next, nowMs, entry.directEvidenceMs));
          }
        } else if (cur != null) {
          FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(0, nowMs, entry.directEvidenceMs));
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
          FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(entry.streak, nowMs, entry.directEvidenceMs));
        }
      }
    }

    // Apply corroborated split-clock propagation without self-renewing directEvidenceMs.
    if (ghostClass != null) {
      _aSplitConfirmCount++;
      for (final nm in ghostClass) {
        final prevDirect = _aGhosts[nm]?.directEvidenceMs;
        FakePlayerFilter._putCapped(_aGhosts, nm, _GhostEntry(0, nowMs, prevDirect));
      }
    }

    // Update server proof state.
    if (isGhostEvent) {
      _aEventTimes.add(nowMs);
      _aLastEventMs = nowMs;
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
      if (_aSwapTimes.length >= 3 ||
          (_aSwapTimes.length >= 2 && returningAll >= 4) ||
          _aEventTimes.length >= 3 ||
          (_aEventTimes.length >= 2 && (returningImp.length >= 2 || ghostClass != null || discontinuousRet >= 3))) {
        _aServerProven = true;
      }
    }
    if (ghostClass != null) {
      if (_aEventTimes.isNotEmpty && (_aSplitConfirmCount >= 2 || _aEventTimes.length >= 2)) {
        _aServerProven = true;
        _aLastCorrobMs = nowMs;
      } else if (_aServerProven) {
        _aLastCorrobMs = nowMs;
      }
    }

    // Update rolling 60s vanished set after counting returns.
    for (final a in arriving) {
      _aRecentVanished.remove(a);
    }
    final curDeficit = math.max(0, claimed - listed);
    final omittedGap = curDeficit > 0 && curDeficit >= vanished.length;
    for (final v in vanished) {
      if (!matchedV.contains(v)) {
        FakePlayerFilter._putCapped(_aRecentVanished, v, _VanishedEntry(nowMs, _aPrevTimed[v]!.$1, omittedGap));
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
    return _projectA2s(res.players, nowMs);
  }

  FilteredPlayers _projectA2s(List<PlayerInfo> players, int nowMs) {
    final active = _isA2sProvenActive(nowMs);
    if (!active || _aGhosts.isEmpty || players.isEmpty) {
      return FilteredPlayers(players, filtering: active);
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
      final dur = _extractA2sDuration(p);
      if (dur != null && dur.$1 >= 15.0) {
        hidden.add(i);
      }
    }
    if (hidden.isEmpty) {
      return FilteredPlayers(players, filtering: true);
    }
    final visible = <PlayerInfo>[
      for (var i = 0; i < players.length; i++)
        if (!hidden.contains(i)) players[i],
    ];
    return FilteredPlayers(visible, hidden: hidden.length, hiddenIndices: hidden, filtering: true, detected: hidden.length);
  }
}
