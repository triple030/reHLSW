part of 'fake_player_filter.dart';

extension _FakePlayerFilterQ3 on FakePlayerFilter {
  static bool _isUnambiguousQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 1 || cur > 20) return false;
    final diff = prev - cur;
    return diff == 4 || diff == 7 || diff == 8 || diff == 9 || diff >= 11;
  }

  static bool _isStrongPosQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 1 || cur > 20) return false;
    final diff = prev - cur;
    return diff >= 4 && diff != 5 && diff != 10;
  }

  static bool _isSecondaryPosQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 1 || cur > 20) return false;
    final diff = prev - cur;
    return diff >= 2 && diff != 5 && diff != 10;
  }

  static bool _isSecondaryZeroQ3Drop(int prev, int cur) {
    if (prev < 2 || prev > 20 || cur != 0) return false;
    return prev != 5 && prev != 10;
  }

  bool _isQ3OrdinaryProvenActive(int nowMs) =>
      _bServerProven && _bLastProofTickMs != null && nowMs - _bLastProofTickMs! <= FakePlayerFilter._bProofExpireMs;

  bool _isQ3RapidProvenActive(int nowMs) =>
      _bHiServerProven && _bHiLastProofMs != null && nowMs - _bHiLastProofMs! <= FakePlayerFilter._bProofExpireMs;

  int _knownRapidPositives(Map<String, int> unique, int nowMs) {
    var n = 0;
    unique.forEach((k, s) {
      final seen = _bHiSeen[k];
      if (s >= 1 &&
          s <= 200 &&
          seen != null &&
          seen.$2 > 0 &&
          nowMs - seen.$1 <= FakePlayerFilter._bHistoryWindowMs) {
        n++;
      }
    });
    return n;
  }

  void _commitQ3Baseline(
    LiveResult res,
    Map<String, int> curUnique,
    Set<String> curAllNames,
    Map<String, _DupSnapshot> curDups,
    Map<int, int> curScoreCounts,
    String snapSig,
    int nowMs,
  ) {
    _bPrevUnique = curUnique;
    _bPrevAllNames = curAllNames;
    _bPrevDups = curDups;
    _bPrevScoreCounts = curScoreCounts;
    curUnique.forEach((k, s) {
      if (s >= 1 && s <= 200) {
        FakePlayerFilter._putCapped(_bHiSeen, k, (nowMs, s));
      }
    });
    _recordSnapshot(snapSig);
    _lastCommitMs = nowMs;
    _lastCommitted = res;
    _lastCommitPacketValid = true;
    _lastCommitAccepted = true;
  }

  void _recordSnapshot(String sig) {
    _bSeenSnapshots.remove(sig);
    _bSeenSnapshots.add(sig);
    while (_bSeenSnapshots.length > FakePlayerFilter._bMaxSnapshots) {
      _bSeenSnapshots.removeAt(0);
    }
  }

  static String _snapshotSignature(String curMap, int maxSlots, Map<String, List<(int, int)>> groups) {
    final keys = groups.keys.toList()..sort();
    final sb = StringBuffer(curMap)
      ..write('|')
      ..write(maxSlots);
    for (final k in keys) {
      final rows = groups[k]!;
      final scores = <int>[for (final r in rows) r.$2]..sort();
      sb
        ..write('\u0000')
        ..write(k)
        ..write('=')
        ..write(scores.join(','));
    }
    return sb.toString();
  }

  FilteredPlayers _applyQ3(
    LiveResult res, {
    required String gameKey,
    required int nowMs,
    required bool commit,
  }) {
    final maxSlots = res.info?.max ?? 0;
    final validPacket = res.playersReceived && !res.infoOnlyFallback && !res.playersTruncated;

    if (!commit) {
      if (!validPacket || _family != 'q3' || !_initialized || _gameKey != gameKey) {
        return FilteredPlayers(res.players);
      }
      final curMap = FakePlayerFilter._normMap(res);
      if (curMap != _map || maxSlots != _maxSlots) {
        if (!_isQ3RapidProvenActive(nowMs)) {
          return FilteredPlayers(res.players);
        }
        final roGroups = <String, List<(int, int)>>{};
        for (var i = 0; i < res.players.length; i++) {
          final p = res.players[i];
          if (p.kind != PlayerKind.human) continue;
          final key = Q3Text.plain(p.name).trim();
          if (key.isNotEmpty) {
            (roGroups[key] ??= <(int, int)>[]).add((i, p.score));
          }
        }
        final roUnique = <String, int>{};
        var overlap = 0;
        var roHighCount = 0;
        var roComp = 0;
        var roAllZero = true;
        var roPrevSum = 0;
        var roCurSum = 0;
        var roPrevPos = 0;
        var roDropZero = 0;
        roGroups.forEach((key, rows) {
          if (rows.length == 1) {
            final s = rows[0].$2;
            roUnique[key] = s;
            if (s >= FakePlayerFilter._bHiMinArrivalScore && s <= 200) {
              roHighCount++;
            }
            final prev = _bPrevUnique[key];
            if (prev != null) {
              roComp++;
              if (s != 0) roAllZero = false;
              roPrevSum += prev;
              roCurSum += s;
              if (prev > 0) {
                roPrevPos++;
                if (s == 0) roDropZero++;
                if (s > 0) overlap++;
              }
            }
          }
        });
        final roMapChanged = curMap != _map && curMap.isNotEmpty && _map.isNotEmpty;
        final roGapMs = _lastCommitMs == null ? -1 : nowMs - _lastCommitMs!;
        final roHiTransition = roMapChanged &&
            roGapMs > 0 &&
            roGapMs <= FakePlayerFilter._bMaxDtMs &&
            !_bSeenSnapshots.contains(_snapshotSignature(curMap, maxSlots, roGroups));
        final roReset = roComp > 0 &&
            (roAllZero ||
                (roComp >= 3 && roPrevSum > 0 && roCurSum * 100 <= roPrevSum * 35) ||
                (roPrevPos >= 4 && roDropZero * 4 >= roPrevPos * 3));
        if ((overlap < 5 && _knownRapidPositives(roUnique, nowMs) < FakePlayerFilter._bHiMinKnown) ||
            (roReset && (!roHiTransition || roHighCount < 3))) {
          return FilteredPlayers(res.players);
        }
        return _projectQ3(res.players, nowMs, rapidOnly: true);
      }
      return _projectQ3(res.players, nowMs);
    }

    if (_family != null && _family != 'q3') {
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
      return _projectQ3(res.players, nowMs);
    }
    if (_lastCommitMs != null && nowMs - _lastCommitMs! <= 0) {
      return _projectQ3(res.players, nowMs);
    }

    if (_initialized && _gameKey != gameKey) {
      reset();
    }

    // Group human players by stripped trimmed Q3 name; collect all names across every kind for rename/bot-flip guards.
    final curAllNames = <String>{};
    final groups = <String, List<(int, int)>>{};
    final curScoreCounts = <int, int>{};
    for (var i = 0; i < res.players.length; i++) {
      final p = res.players[i];
      final key = Q3Text.plain(p.name).trim();
      if (key.isEmpty) continue;
      curAllNames.add(key);
      if (p.kind != PlayerKind.human) continue;
      (groups[key] ??= <(int, int)>[]).add((i, p.score));
      curScoreCounts[p.score] = (curScoreCounts[p.score] ?? 0) + 1;
    }

    final curUnique = <String, int>{};
    final curDups = <String, _DupSnapshot>{};
    groups.forEach((key, rows) {
      if (rows.length == 1) {
        curUnique[key] = rows[0].$2;
      } else {
        final inRange = <int>[
          for (final r in rows)
            if (r.$2 >= 0 && r.$2 <= 20) r.$2,
        ]..sort();
        curDups[key] = _DupSnapshot(rows.length, inRange);
      }
    });

    final curMap = FakePlayerFilter._normMap(res);
    final snapSig = _snapshotSignature(curMap, maxSlots, groups);
    final isExactReplay = _bSeenSnapshots.contains(snapSig);

    // Map or max-slot change: distinguish genuine map changes from rapid map+score rerollers.
    final gapMs = _lastCommitMs == null ? -1 : nowMs - _lastCommitMs!;
    var suppressOrdinaryThisTick = false;
    var rapidContinuity = false;
    var hiTransition = false;
    if (_initialized) {
      final mapChanged = curMap != _map;
      final slotsChanged = maxSlots != _maxSlots;
      final validMapTransition = mapChanged && curMap.isNotEmpty && _map.isNotEmpty;
      if (mapChanged || slotsChanged) {
        var nzSurv = 0;
        for (final entry in curUnique.entries) {
          final prev = _bPrevUnique[entry.key];
          if (prev != null && prev > 0 && entry.value > 0) {
            nzSurv++;
          }
        }
        rapidContinuity = _isQ3RapidProvenActive(nowMs) &&
            _knownRapidPositives(curUnique, nowMs) >= FakePlayerFilter._bHiMinKnown;
        if (nzSurv < 5 && !rapidContinuity) {
          final wasProven = _bServerProven || _bHiServerProven;
          reset();
          _lastCommitHadBaselineReset = true;
          if (validMapTransition && !slotsChanged) {
            _lastCommitBaselineResetReason = FakeFilterResetReason.mapChange;
          }
          if (wasProven && mapChanged && !slotsChanged) {
            _lastCommitResetReason = FakeFilterResetReason.mapChange;
          }
        } else {
          if (validMapTransition || rapidContinuity) {
            _resetOrdinaryQ3();
            suppressOrdinaryThisTick = true;
          }
          hiTransition =
              validMapTransition && !isExactReplay && gapMs > 0 && gapMs <= FakePlayerFilter._bMaxDtMs;
          if (hiTransition) {
            _bHiLastTransitionMs = nowMs;
            if (nzSurv >= 5) {
              _bFakeMapTransitions.add((nowMs, _map, curMap));
            }
          }
          if (curMap.isNotEmpty) {
            _map = curMap;
          }
          if (maxSlots > 0) {
            _maxSlots = maxSlots;
          }
        }
      }
    }

    if (_initialized && _lastCommitMs != null) {
      _pruneQ3(nowMs);
    }

    // Maintain 0..20 exemption table for out-of-range scores.
    curUnique.forEach((key, score) {
      if (score < 0 || score > 20) {
        FakePlayerFilter._putCapped(_bExemptNames, key, nowMs);
        _bUnambigDrops.remove(key);
        _bStrongPosDrops.remove(key);
        _bSecPosDrops.remove(key);
        _bSecZeroDrops.remove(key);
        _bOneDrops.remove(key);
        _bRises.remove(key);
        _bNoDropStreak.remove(key);
      } else if (_bExemptNames.containsKey(key)) {
        FakePlayerFilter._putCapped(_bExemptNames, key, nowMs);
      }
    });

    if (!_initialized || _lastCommitMs == null) {
      _family = 'q3';
      _gameKey = gameKey;
      _initialized = true;
      _map = curMap;
      _maxSlots = maxSlots;
      _bCleanStartMs = curUnique.isNotEmpty ? nowMs : null;
      _bCleanTicks = curUnique.isNotEmpty ? 1 : 0;
      _commitQ3Baseline(res, curUnique, curAllNames, curDups, curScoreCounts, snapSig, nowMs);
      return _projectQ3(res.players, nowMs);
    }

    // Clear per-name ordinary evidence for unique names no longer present on the scoreboard.
    _bUnambigDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bStrongPosDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bSecPosDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bSecZeroDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bOneDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bRises.removeWhere((k, _) => !curUnique.containsKey(k));
    _bNoDropStreak.removeWhere((k, _) => !curUnique.containsKey(k));

    final comparable = <String>[
      for (final k in curUnique.keys)
        if (_bPrevUnique.containsKey(k)) k,
    ];

    // Global round/match reset guard over both unique humans and stable-cardinality in-range duplicate groups.
    // Evaluated before the >10s polling-gap return so genuine resets across gaps also clear stale proof.
    var comparableCount = 0;
    var allZero = true;
    var prevSum = 0;
    var curSum = 0;
    var prevPos = 0;
    var dropToZero = 0;
    for (final k in comparable) {
      final prev = _bPrevUnique[k]!;
      final cur = curUnique[k]!;
      comparableCount++;
      if (cur != 0) allZero = false;
      prevSum += prev;
      curSum += cur;
      if (prev > 0) {
        prevPos++;
        if (cur == 0) dropToZero++;
      }
    }
    curDups.forEach((key, curSnap) {
      final prevSnap = _bPrevDups[key];
      if (prevSnap == null ||
          prevSnap.totalCount != curSnap.totalCount ||
          prevSnap.inRangeSorted.length != curSnap.inRangeSorted.length ||
          curSnap.inRangeSorted.isEmpty) {
        return;
      }
      for (var j = 0; j < curSnap.inRangeSorted.length; j++) {
        final prev = prevSnap.inRangeSorted[j];
        final cur = curSnap.inRangeSorted[j];
        comparableCount++;
        if (cur != 0) allZero = false;
        prevSum += prev;
        curSum += cur;
        if (prev > 0) {
          prevPos++;
          if (cur == 0) dropToZero++;
        }
      }
    });
    final isGlobalReset = comparableCount > 0 &&
        (allZero ||
            (comparableCount >= 3 && prevSum > 0 && curSum * 100 <= prevSum * 35) ||
            (prevPos >= 4 && dropToZero * 4 >= prevPos * 3));

    final highScoreCount = curUnique.values.where((s) => s >= FakePlayerFilter._bHiMinArrivalScore && s <= 200).length;
    final skipResetForRapid = rapidContinuity && hiTransition && highScoreCount >= 3;
    if (isGlobalReset && !skipResetForRapid) {
      _resetOrdinaryQ3();
      _resetRapidQ3();
      if (prevPos > 0) {
        _lastCommitHadBaselineReset = true;
        _lastCommitBaselineResetReason = FakeFilterResetReason.playTimeRestart;
      }
      _bCleanStartMs = null;
      _bCleanTicks = 0;
      _commitQ3Baseline(res, curUnique, curAllNames, curDups, curScoreCounts, snapSig, nowMs);
      return _projectQ3(res.players, nowMs);
    }

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > FakePlayerFilter._bMaxDtMs) {
      _bCleanStartMs = null;
      _bCleanTicks = 0;
      _bDupStableCount.clear();
      _bDupInRangeCount.clear();
      _bDupStrongPosDrops.clear();
      _bDupSecPosDrops.clear();
      _bDupSumDrops.clear();
      _bDupOneDrops.clear();
      _commitQ3Baseline(res, curUnique, curAllNames, curDups, curScoreCounts, snapSig, nowMs);
      return _projectQ3(res.players, nowMs);
    }

    // Clear duplicate group tracking when totalCount or inRange count changes.
    for (final key in _bDupStableCount.keys.toList()) {
      final snap = curDups[key];
      if (snap == null ||
          snap.totalCount != _bDupStableCount[key] ||
          snap.inRangeSorted.length != _bDupInRangeCount[key]) {
        _bDupStableCount.remove(key);
        _bDupInRangeCount.remove(key);
        _bDupStrongPosDrops.remove(key);
        _bDupSecPosDrops.remove(key);
        _bDupSumDrops.remove(key);
        _bDupOneDrops.remove(key);
      }
    }

    // Ordinary 0..20 score drops, proof gate, self-heal, and duplicate groups (skipped across genuine map transitions).
    if (!suppressOrdinaryThisTick) {
      // Quake 3 spectators in follow-cam copy the followed player's score and drop to 0 or another
      // player's score when switching targets. Track scores of non-dropping players so follow-cam
      // transitions on `quake3` never count as fake score drops.
      Set<int>? q3NonDropPrev;
      Set<int>? q3NonDropCur;
      if (gameKey == 'quake3') {
        q3NonDropPrev = <int>{};
        q3NonDropCur = <int>{};
        _bPrevUnique.forEach((other, prevScore) {
          final curScore = curUnique[other];
          if (curScore == null || curScore >= prevScore) {
            q3NonDropPrev!.add(prevScore);
          }
        });
        curUnique.forEach((other, curScore) {
          final prevScore = _bPrevUnique[other];
          if (prevScore == null || curScore >= prevScore) {
            q3NonDropCur!.add(curScore);
          }
        });
      }
      var tickHadQualifyingDrop = false;
      final droppedThisTick = <String>{};
      for (final k in comparable) {
        if (_bExemptNames.containsKey(k)) continue;
        final prev = _bPrevUnique[k]!;
        final cur = curUnique[k]!;
        if (prev < 0 || prev > 20 || cur < 0 || cur > 20) continue;
        final diff = prev - cur;
        if (q3NonDropPrev != null &&
            diff > 0 &&
            prev > 0 &&
            q3NonDropPrev.contains(prev) &&
            (cur == 0 || q3NonDropCur!.contains(cur))) {
          continue;
        }
        if (_isUnambiguousQ3Drop(prev, cur)) {
          (_bUnambigDrops[k] ??= <int>[]).add(nowMs);
          (_bStrongPosDrops[k] ??= <int>[]).add(nowMs);
          (_bSecPosDrops[k] ??= <int>[]).add(nowMs);
          tickHadQualifyingDrop = true;
          droppedThisTick.add(k);
        } else if (_isStrongPosQ3Drop(prev, cur)) {
          (_bStrongPosDrops[k] ??= <int>[]).add(nowMs);
          (_bSecPosDrops[k] ??= <int>[]).add(nowMs);
          tickHadQualifyingDrop = true;
          droppedThisTick.add(k);
        } else if (_isSecondaryPosQ3Drop(prev, cur)) {
          (_bSecPosDrops[k] ??= <int>[]).add(nowMs);
          tickHadQualifyingDrop = true;
          droppedThisTick.add(k);
        } else if (_isSecondaryZeroQ3Drop(prev, cur)) {
          (_bSecZeroDrops[k] ??= <int>[]).add(nowMs);
          droppedThisTick.add(k);
        } else if (diff == 1) {
          (_bOneDrops[k] ??= <int>[]).add(nowMs);
          droppedThisTick.add(k);
        } else if (cur > prev) {
          (_bRises[k] ??= <int>[]).add(nowMs);
        }
      }

      // Evaluate strict 0..20 server proof gate across >= 2 distinct ticks within 45s (zero-drops strictly isolated).
      final dropTicks45 = <int>{};
      final secNames45 = <String>{};
      final strongNames45 = <String>{};
      final unambigNames45 = <String>{};
      final oscillatingNames = <String>{};

      _bSecPosDrops.forEach((k, list) {
        if (_bExemptNames.containsKey(k)) return;
        var hasPos45 = false;
        var posCount60 = 0;
        for (final ts in list) {
          if (nowMs - ts <= FakePlayerFilter._bHistoryWindowMs) {
            posCount60++;
          }
          if (nowMs - ts <= FakePlayerFilter._bProofWindowMs) {
            hasPos45 = true;
            dropTicks45.add(ts);
          }
        }
        if (hasPos45) {
          secNames45.add(k);
          final hasRise = _bRises[k]?.any((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs) ?? false;
          if (hasRise || posCount60 >= 2) {
            oscillatingNames.add(k);
          }
        }
      });
      _bStrongPosDrops.forEach((k, list) {
        if (_bExemptNames.containsKey(k)) return;
        if (list.any((ts) => nowMs - ts <= FakePlayerFilter._bProofWindowMs)) {
          strongNames45.add(k);
        }
      });
      _bUnambigDrops.forEach((k, list) {
        if (_bExemptNames.containsKey(k)) return;
        if (list.any((ts) => nowMs - ts <= FakePlayerFilter._bProofWindowMs)) {
          unambigNames45.add(k);
        }
      });

      final strongProof = unambigNames45.length >= 2 || (unambigNames45.length >= 1 && strongNames45.length >= 3);
      if (dropTicks45.length >= 2 &&
          secNames45.length >= 3 &&
          strongProof &&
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

      // 8-reroll-tick self-healing for mixed humans on proven 0..20 servers.
      if (_bServerProven && tickHadQualifyingDrop) {
        for (final k in comparable) {
          if (_bExemptNames.containsKey(k)) continue;
          if (droppedThisTick.contains(k)) {
            _bNoDropStreak[k] = 0;
          } else {
            final next = (_bNoDropStreak[k] ?? 0) + 1;
            if (next >= 8) {
              _bUnambigDrops.remove(k);
              _bStrongPosDrops.remove(k);
              _bSecPosDrops.remove(k);
              _bSecZeroDrops.remove(k);
              _bOneDrops.remove(k);
              _bNoDropStreak[k] = 0;
            } else {
              _bNoDropStreak[k] = next;
            }
          }
        }
      }

      // Duplicate-name groups: collect evidence from tick 1 (projection remains strictly gated on _bServerProven).
      // Cancel exact unchanged scores first so leave/join replacements like [3,9]->[0,3] do not fabricate positive drops.
      curDups.forEach((key, curSnap) {
        final prevSnap = _bPrevDups[key];
        if (prevSnap == null ||
            prevSnap.totalCount != curSnap.totalCount ||
            prevSnap.inRangeSorted.length != curSnap.inRangeSorted.length) {
          _bDupStableCount.remove(key);
          _bDupInRangeCount.remove(key);
          _bDupSecPosDrops.remove(key);
          _bDupSumDrops.remove(key);
          _bDupOneDrops.remove(key);
          return;
        }
        _bDupStableCount[key] = curSnap.totalCount;
        _bDupInRangeCount[key] = curSnap.inRangeSorted.length;
        final prevList = prevSnap.inRangeSorted;
        final curList = curSnap.inRangeSorted;
        if (prevList.isEmpty) return;

        final prevRem = <int>[];
        final curRem = <int>[];
        var pi = 0;
        var ci = 0;
        while (pi < prevList.length && ci < curList.length) {
          if (prevList[pi] == curList[ci]) {
            pi++;
            ci++;
          } else if (prevList[pi] < curList[ci]) {
            prevRem.add(prevList[pi++]);
          } else {
            curRem.add(curList[ci++]);
          }
        }
        while (pi < prevList.length) {
          prevRem.add(prevList[pi++]);
        }
        while (ci < curList.length) {
          curRem.add(curList[ci++]);
        }
        if (prevRem.isEmpty) return;

        var hasSortedStrongPos = false;
        var hasSortedSecPos = false;
        var hasOneDrop = false;
        var maxElementDrop = 0;
        var prevRemSum = 0;
        var curRemSum = 0;
        for (var j = 0; j < prevRem.length; j++) {
          final p = prevRem[j];
          final c = curRem[j];
          prevRemSum += p;
          curRemSum += c;
          final d = p - c;
          if (d > maxElementDrop) maxElementDrop = d;
          if (_isStrongPosQ3Drop(p, c)) {
            hasSortedStrongPos = true;
            hasSortedSecPos = true;
          } else if (_isSecondaryPosQ3Drop(p, c)) {
            hasSortedSecPos = true;
          } else if (d == 1) {
            hasOneDrop = true;
          }
        }
        if (hasSortedStrongPos) {
          (_bDupStrongPosDrops[key] ??= <int>[]).add(nowMs);
        }
        if (hasSortedSecPos) {
          (_bDupSecPosDrops[key] ??= <int>[]).add(nowMs);
        }
        final sumDiff = prevRemSum - curRemSum;
        if (sumDiff >= 2 && curRemSum >= 1 && sumDiff != 5 && sumDiff != 10 && maxElementDrop >= 2) {
          (_bDupSumDrops[key] ??= <int>[]).add(nowMs);
        }
        if (!hasSortedSecPos && hasOneDrop) {
          (_bDupOneDrops[key] ??= <int>[]).add(nowMs);
        }
      });
    }

    // Isolated rapid map+score high-score reroller mode.
    final recentRapidTransition =
        hiTransition || (_bHiLastTransitionMs != null && nowMs - _bHiLastTransitionMs! <= FakePlayerFilter._bProofWindowMs);
    if ((_bFakeMapTransitions.isNotEmpty || _isQ3RapidProvenActive(nowMs)) && !isExactReplay) {
      var tickHiQual = false;
      for (final k in comparable) {
        final prev = _bPrevUnique[k]!;
        final cur = curUnique[k]!;
        if (prev < 1 || prev > 200 || cur < 0 || cur > 200) continue;
        if (cur == 0) {
          if (hiTransition && prev >= FakePlayerFilter._bHiMinArrivalScore) {
            final list = _bHiAnyDrops[k] ?? <int>[];
            list.add(nowMs);
            FakePlayerFilter._putCapped(_bHiAnyDrops, k, list);
          }
          continue;
        }
        final diff = prev - cur;
        if (diff >= 11 && _bPrevScoreCounts[prev] == 1 && curScoreCounts[cur] == 1) {
          final list = _bHiDrops[k] ?? <int>[];
          list.add(nowMs);
          FakePlayerFilter._putCapped(_bHiDrops, k, list);
          tickHiQual = true;
        }
        if ((diff >= 2 && diff != 5 && diff != 10) || (hiTransition && cur - prev >= 20)) {
          final list = _bHiAnyDrops[k] ?? <int>[];
          list.add(nowMs);
          FakePlayerFilter._putCapped(_bHiAnyDrops, k, list);
        }
      }
      // Track rolling-window non-consecutive drops/jumps across rapid map changes (never tags previously unseen humans).
      if (hiTransition) {
        curUnique.forEach((k, cur) {
          if (cur < 0 || cur > 200 || _bPrevAllNames.contains(k)) return;
          final seen = _bHiSeen[k];
          if (seen == null || nowMs - seen.$1 > FakePlayerFilter._bHistoryWindowMs || seen.$2 < 1 || seen.$2 > 200) return;
          final diff = seen.$2 - cur;
          if ((cur >= 1 && diff >= 2 && diff != 5 && diff != 10) ||
              (cur == 0 && seen.$2 >= 11) ||
              (nowMs - seen.$1 <= 15000 && cur - seen.$2 >= 20)) {
            final list = _bHiAnyDrops[k] ?? <int>[];
            list.add(nowMs);
            FakePlayerFilter._putCapped(_bHiAnyDrops, k, list);
          }
        });
      }
      var hiNames45 = 0;
      _bHiDrops.forEach((_, list) {
        if (list.any((ts) => nowMs - ts <= FakePlayerFilter._bProofWindowMs)) {
          hiNames45++;
        }
      });
      final distinctMaps = <String>{
        for (final tr in _bFakeMapTransitions) ...<String>[tr.$2, tr.$3],
      };
      if (_bFakeMapTransitions.length >= 2 && distinctMaps.length >= 3 && hiNames45 >= 3) {
        if (!_bHiServerProven) {
          _bHiServerProven = true;
          _bHiLastProofMs = nowMs;
        } else if (tickHiQual && recentRapidTransition) {
          _bHiLastProofMs = nowMs;
        }
      } else if (_bHiServerProven && tickHiQual && recentRapidTransition) {
        _bHiLastProofMs = nowMs;
      }
    }

    final cleanQ3Tick = !_isQ3OrdinaryProvenActive(nowMs) &&
        !_isQ3RapidProvenActive(nowMs) &&
        !suppressOrdinaryThisTick &&
        !hiTransition &&
        !isExactReplay &&
        _bFakeMapTransitions.isEmpty &&
        _bUnambigDrops.isEmpty &&
        _bStrongPosDrops.isEmpty &&
        _bSecPosDrops.isEmpty &&
        curUnique.isNotEmpty;
    if (cleanQ3Tick) {
      _bCleanStartMs ??= _lastCommitMs;
      _bCleanTicks++;
    } else if (_isQ3OrdinaryProvenActive(nowMs) ||
        _isQ3RapidProvenActive(nowMs) ||
        hiTransition ||
        _bFakeMapTransitions.isNotEmpty ||
        _bUnambigDrops.isNotEmpty ||
        _bStrongPosDrops.isNotEmpty ||
        _bSecPosDrops.isNotEmpty) {
      _bCleanStartMs = null;
      _bCleanTicks = 0;
    }

    _commitQ3Baseline(res, curUnique, curAllNames, curDups, curScoreCounts, snapSig, nowMs);
    return _projectQ3(res.players, nowMs);
  }

  void _pruneQ3(int nowMs) {
    void pruneInts(Map<String, List<int>> m, int windowMs) {
      m.removeWhere((_, list) {
        list.removeWhere((ts) => nowMs - ts > windowMs);
        return list.isEmpty;
      });
    }

    pruneInts(_bUnambigDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bStrongPosDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bSecPosDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bSecZeroDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bOneDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bRises, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bDupStrongPosDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bDupSecPosDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bDupSumDrops, FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bDupOneDrops, FakePlayerFilter._bHistoryWindowMs);
    _bExemptNames.removeWhere((_, ts) => nowMs - ts > FakePlayerFilter._bHistoryWindowMs);
    if (_bServerProven && !_isQ3OrdinaryProvenActive(nowMs)) {
      _bServerProven = false;
      _bLastProofTickMs = null;
    }

    _bFakeMapTransitions.removeWhere((tr) => nowMs - tr.$1 > FakePlayerFilter._bProofWindowMs);
    _bHiSeen.removeWhere((_, entry) => nowMs - entry.$1 > FakePlayerFilter._bHistoryWindowMs);
    pruneInts(_bHiDrops, FakePlayerFilter._bProofWindowMs);
    pruneInts(_bHiAnyDrops, FakePlayerFilter._bHistoryWindowMs);
    if (_bHiServerProven && !_isQ3RapidProvenActive(nowMs)) {
      _bHiServerProven = false;
      _bHiLastProofMs = null;
      _bHiLastTransitionMs = null;
    }
  }

  FilteredPlayers _projectQ3(List<PlayerInfo> players, int nowMs, {bool rapidOnly = false}) {
    final ordActive = !rapidOnly && _isQ3OrdinaryProvenActive(nowMs);
    final hiActive = _isQ3RapidProvenActive(nowMs);
    final active = ordActive || hiActive;
    if (!active || players.isEmpty) {
      final isLiveClean = !active &&
          players.isNotEmpty &&
          _bCleanTicks >= FakePlayerFilter._cleanMinTicks &&
          _bCleanStartMs != null &&
          nowMs - _bCleanStartMs! >= FakePlayerFilter._cleanMinWindowMs;
      return FilteredPlayers(
        players,
        filtering: active,
        phase: active
            ? VerificationPhase.stable
            : (isLiveClean ? VerificationPhase.clean : VerificationPhase.idle),
        mapSpoofing: hiActive,
        rotatingMaps: hiActive,
      );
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
        if (ordActive && !_bExemptNames.containsKey(key) && score >= 0 && score <= 20) {
          final hasStrongPos =
              _bStrongPosDrops[key]?.any((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs) ?? false;
          if (hasStrongPos) {
            hidden.add(idx);
          } else {
            final secPosTicks = _bSecPosDrops[key]
                    ?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs)
                    .toSet()
                    .length ??
                0;
            final secZeroCount =
                _bSecZeroDrops[key]?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs).length ?? 0;
            final oneTicks = _bOneDrops[key]
                    ?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs)
                    .toSet()
                    .length ??
                0;
            if (secPosTicks >= 2 ||
                (secPosTicks >= 1 && (secZeroCount >= 1 || oneTicks >= 1)) ||
                secZeroCount >= 2 ||
                (secZeroCount >= 1 && oneTicks >= 1) ||
                oneTicks >= 3) {
              hidden.add(idx);
            }
          }
        }
        if (hiActive && score >= 0 && score <= 200) {
          final dropHits = _bHiAnyDrops[key]
                  ?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs)
                  .length ??
              0;
          if (dropHits >= (score == 0 ? 2 : 1)) {
            hidden.add(idx);
          }
        }
      } else if (ordActive) {
        var inRangeCount = 0;
        for (final (_, score) in rows) {
          if (score >= 0 && score <= 20) inRangeCount++;
        }
        if (_bDupStableCount[key] != rows.length || _bDupInRangeCount[key] != inRangeCount) {
          return;
        }
        final strongPosTicks = <int>{
          ...?_bDupStrongPosDrops[key]?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs),
        };
        final secPosTicks = <int>{
          ...?_bDupSecPosDrops[key]?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs),
        };
        final sumTicks = <int>{
          ...?_bDupSumDrops[key]?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs),
        };
        final oneTicks = <int>{
          ...?_bDupOneDrops[key]?.where((ts) => nowMs - ts <= FakePlayerFilter._bHistoryWindowMs),
        };
        final allTicks = <int>{...secPosTicks, ...sumTicks, ...oneTicks};
        if (strongPosTicks.isNotEmpty || secPosTicks.length >= 2 || sumTicks.length >= 2 || allTicks.length >= 3) {
          for (final (idx, score) in rows) {
            if (score >= 0 && score <= 20) {
              hidden.add(idx);
            }
          }
        }
      }
    });

    if (hidden.isEmpty) {
      return FilteredPlayers(players, filtering: true, mapSpoofing: hiActive, rotatingMaps: hiActive);
    }
    final visible = <PlayerInfo>[
      for (var i = 0; i < players.length; i++)
        if (!hidden.contains(i)) players[i],
    ];
    return FilteredPlayers(
      visible,
      hidden: hidden.length,
      hiddenIndices: hidden,
      filtering: true,
      detected: hidden.length,
      mapSpoofing: hiActive,
      rotatingMaps: hiActive,
    );
  }
}
