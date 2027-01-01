part of 'roster_filter.dart';

extension _RosterFilterQ3 on RosterFilter {
  static bool _isUnambiguousQ3Drop(int prev, int cur) {
    if (prev < 0 || prev > 20 || cur < 1 || cur > 20) return false;
    final diff = prev - cur;
    return diff == 3 || diff == 4 || diff == 7 || diff == 8 || diff == 9;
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
      _bServerProven && _bLastProofTickMs != null && nowMs - _bLastProofTickMs! <= RosterFilter._bProofExpireMs;

  bool _isQ3RapidProvenActive(int nowMs) =>
      _bHiServerProven && _bHiLastProofMs != null && nowMs - _bHiLastProofMs! <= RosterFilter._bProofExpireMs;

  void _recordSnapshot(String sig) {
    _bSeenSnapshots.remove(sig);
    _bSeenSnapshots.add(sig);
    while (_bSeenSnapshots.length > RosterFilter._bMaxSnapshots) {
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

  RosterView _applyQ3(
    LiveResult res, {
    required String gameKey,
    required int nowMs,
    required bool commit,
  }) {
    final maxSlots = res.info?.max ?? 0;
    final validPacket = res.playersReceived && !res.infoOnlyFallback && !res.playersTruncated;

    if (!commit) {
      if (!validPacket || _family != 'q3' || !_initialized || _gameKey != gameKey) {
        return RosterView(res.players);
      }
      final curMap = RosterFilter._normMap(res);
      if (curMap != _map || maxSlots != _maxSlots) {
        if (!_isQ3RapidProvenActive(nowMs)) {
          return RosterView(res.players);
        }
        final names = <String, int>{};
        for (final p in res.players) {
          if (p.kind != PlayerKind.human) continue;
          final key = Q3Text.plain(p.name).trim();
          if (key.isNotEmpty) {
            names[key] = (names[key] ?? 0) + 1;
          }
        }
        var overlap = 0;
        for (final e in names.entries) {
          if (e.value == 1 && _bPrevUnique.containsKey(e.key)) {
            overlap++;
          }
        }
        if (overlap < 5) {
          return RosterView(res.players);
        }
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

    if (_initialized && _gameKey != gameKey) {
      reset();
    }

    // Group human players by stripped trimmed Q3 name.
    final groups = <String, List<(int, int)>>{};
    final curScoreCounts = <int, int>{};
    for (var i = 0; i < res.players.length; i++) {
      final p = res.players[i];
      if (p.kind != PlayerKind.human) continue;
      final key = Q3Text.plain(p.name).trim();
      if (key.isEmpty) continue;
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

    final curMap = RosterFilter._normMap(res);
    final snapSig = _snapshotSignature(curMap, maxSlots, groups);
    final isExactReplay = _bSeenSnapshots.contains(snapSig);

    // Map or max-slot change: distinguish genuine map changes from rapid map+score rerollers.
    var suppressOrdinaryThisTick = false;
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
        if (nzSurv < 5) {
          reset();
        } else {
          if (validMapTransition) {
            _resetOrdinaryQ3();
            suppressOrdinaryThisTick = true;
            if (!isExactReplay) {
              _bFakeMapTransitions.add(nowMs);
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
        RosterFilter._putCapped(_bExemptNames, key, nowMs);
        _bUnambigDrops.remove(key);
        _bSecPosDrops.remove(key);
        _bSecZeroDrops.remove(key);
        _bOneDrops.remove(key);
        _bRises.remove(key);
        _bNoDropStreak.remove(key);
      } else if (_bExemptNames.containsKey(key)) {
        RosterFilter._putCapped(_bExemptNames, key, nowMs);
      }
    });

    if (!_initialized || _lastCommitMs == null) {
      _family = 'q3';
      _gameKey = gameKey;
      _initialized = true;
      _map = curMap;
      _maxSlots = maxSlots;
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _bPrevScoreCounts = curScoreCounts;
      _recordSnapshot(snapSig);
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectQ3(res.players, nowMs);
    }

    // Clear per-name ordinary evidence for unique names no longer present on the scoreboard.
    _bUnambigDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bSecPosDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bSecZeroDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bOneDrops.removeWhere((k, _) => !curUnique.containsKey(k));
    _bRises.removeWhere((k, _) => !curUnique.containsKey(k));
    _bNoDropStreak.removeWhere((k, _) => !curUnique.containsKey(k));

    final dtMs = nowMs - _lastCommitMs!;
    if (dtMs > RosterFilter._bMaxDtMs) {
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _bPrevScoreCounts = curScoreCounts;
      _bDupStableCount.clear();
      _bDupInRangeCount.clear();
      _bDupSecPosDrops.clear();
      _bDupSumDrops.clear();
      _bDupOneDrops.clear();
      _recordSnapshot(snapSig);
      _lastCommitMs = nowMs;
      _lastCommitted = res;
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
        _bDupSecPosDrops.remove(key);
        _bDupSumDrops.remove(key);
        _bDupOneDrops.remove(key);
      }
    }

    final comparable = <String>[
      for (final k in curUnique.keys)
        if (_bPrevUnique.containsKey(k)) k,
    ];

    // Global round/match reset guard over both unique humans and stable-cardinality in-range duplicate groups.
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

    if (isGlobalReset) {
      _resetOrdinaryQ3();
      _resetRapidQ3();
      _bPrevUnique = curUnique;
      _bPrevDups = curDups;
      _bPrevScoreCounts = curScoreCounts;
      _recordSnapshot(snapSig);
      _lastCommitMs = nowMs;
      _lastCommitted = res;
      return _projectQ3(res.players, nowMs);
    }

    // Ordinary 0..20 score drops, proof gate, self-heal, and duplicate groups (skipped across genuine map transitions).
    if (!suppressOrdinaryThisTick) {
      var tickHadQualifyingDrop = false;
      final droppedThisTick = <String>{};
      for (final k in comparable) {
        if (_bExemptNames.containsKey(k)) continue;
        final prev = _bPrevUnique[k]!;
        final cur = curUnique[k]!;
        if (prev < 0 || prev > 20 || cur < 0 || cur > 20) continue;
        final diff = prev - cur;
        if (_isUnambiguousQ3Drop(prev, cur)) {
          (_bUnambigDrops[k] ??= <int>[]).add(nowMs);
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
      final unambigNames45 = <String>{};
      final oscillatingNames = <String>{};

      _bSecPosDrops.forEach((k, list) {
        if (_bExemptNames.containsKey(k)) return;
        var hasPos45 = false;
        var posCount60 = 0;
        for (final ts in list) {
          if (nowMs - ts <= RosterFilter._bHistoryWindowMs) {
            posCount60++;
          }
          if (nowMs - ts <= RosterFilter._bProofWindowMs) {
            hasPos45 = true;
            dropTicks45.add(ts);
          }
        }
        if (hasPos45) {
          secNames45.add(k);
          final hasRise = _bRises[k]?.any((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs) ?? false;
          if (hasRise || posCount60 >= 2) {
            oscillatingNames.add(k);
          }
        }
      });
      _bUnambigDrops.forEach((k, list) {
        if (_bExemptNames.containsKey(k)) return;
        if (list.any((ts) => nowMs - ts <= RosterFilter._bProofWindowMs)) {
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
          if (_isSecondaryPosQ3Drop(p, c)) {
            hasSortedSecPos = true;
          } else if (d == 1) {
            hasOneDrop = true;
          }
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
    if (_bFakeMapTransitions.isNotEmpty && !isExactReplay) {
      var tickHiQual = false;
      for (final k in comparable) {
        final prev = _bPrevUnique[k]!;
        final cur = curUnique[k]!;
        if (prev < 1 || prev > 200 || cur < 1 || cur > 200) continue;
        final diff = prev - cur;
        if (diff >= 11 && _bPrevScoreCounts[prev] == 1 && curScoreCounts[cur] == 1) {
          final list = _bHiDrops[k] ?? <int>[];
          list.add(nowMs);
          RosterFilter._putCapped(_bHiDrops, k, list);
          tickHiQual = true;
        }
        if (diff >= 2 && diff != 5 && diff != 10) {
          final list = _bHiAnyDrops[k] ?? <int>[];
          list.add(nowMs);
          RosterFilter._putCapped(_bHiAnyDrops, k, list);
        }
      }
      var hiNames45 = 0;
      _bHiDrops.forEach((_, list) {
        if (list.any((ts) => nowMs - ts <= RosterFilter._bProofWindowMs)) {
          hiNames45++;
        }
      });
      if (_bFakeMapTransitions.length >= 2 && hiNames45 >= 3) {
        if (!_bHiServerProven) {
          _bHiServerProven = true;
          _bHiLastProofMs = nowMs;
        } else if (tickHiQual) {
          _bHiLastProofMs = nowMs;
        }
      } else if (_bHiServerProven && tickHiQual) {
        _bHiLastProofMs = nowMs;
      }
    }

    _bPrevUnique = curUnique;
    _bPrevDups = curDups;
    _bPrevScoreCounts = curScoreCounts;
    _recordSnapshot(snapSig);
    _lastCommitMs = nowMs;
    _lastCommitted = res;
    return _projectQ3(res.players, nowMs);
  }

  void _pruneQ3(int nowMs) {
    void pruneInts(Map<String, List<int>> m, int windowMs) {
      m.removeWhere((_, list) {
        list.removeWhere((ts) => nowMs - ts > windowMs);
        return list.isEmpty;
      });
    }

    pruneInts(_bUnambigDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bSecPosDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bSecZeroDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bOneDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bRises, RosterFilter._bHistoryWindowMs);
    pruneInts(_bDupSecPosDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bDupSumDrops, RosterFilter._bHistoryWindowMs);
    pruneInts(_bDupOneDrops, RosterFilter._bHistoryWindowMs);
    _bExemptNames.removeWhere((_, ts) => nowMs - ts > RosterFilter._bHistoryWindowMs);
    if (_bServerProven && !_isQ3OrdinaryProvenActive(nowMs)) {
      _bServerProven = false;
      _bLastProofTickMs = null;
    }

    _bFakeMapTransitions.removeWhere((ts) => nowMs - ts > RosterFilter._bProofWindowMs);
    pruneInts(_bHiDrops, RosterFilter._bProofWindowMs);
    pruneInts(_bHiAnyDrops, RosterFilter._bHistoryWindowMs);
    if (_bHiServerProven && !_isQ3RapidProvenActive(nowMs)) {
      _bHiServerProven = false;
      _bHiLastProofMs = null;
    }
  }

  RosterView _projectQ3(List<PlayerInfo> players, int nowMs) {
    final ordActive = _isQ3OrdinaryProvenActive(nowMs);
    final hiActive = _isQ3RapidProvenActive(nowMs);
    final active = ordActive || hiActive;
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
        if (ordActive && !_bExemptNames.containsKey(key) && score >= 0 && score <= 20) {
          final hasSecPos =
              _bSecPosDrops[key]?.any((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs) ?? false;
          if (hasSecPos) {
            hidden.add(idx);
          } else {
            final secZeroCount =
                _bSecZeroDrops[key]?.where((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs).length ?? 0;
            final oneTicks = _bOneDrops[key]
                    ?.where((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs)
                    .toSet()
                    .length ??
                0;
            if (secZeroCount >= 2 || (secZeroCount >= 1 && oneTicks >= 1) || oneTicks >= 3) {
              hidden.add(idx);
            }
          }
        }
        if (hiActive && score >= 1 && score <= 200) {
          final hasHi = _bHiAnyDrops[key]?.any((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs) ?? false;
          if (hasHi) {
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
        final secPosTicks = <int>{
          ...?_bDupSecPosDrops[key]?.where((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs),
        };
        final sumTicks = <int>{
          ...?_bDupSumDrops[key]?.where((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs),
        };
        final oneTicks = <int>{
          ...?_bDupOneDrops[key]?.where((ts) => nowMs - ts <= RosterFilter._bHistoryWindowMs),
        };
        final allTicks = <int>{...secPosTicks, ...sumTicks, ...oneTicks};
        if (secPosTicks.isNotEmpty || sumTicks.length >= 2 || allTicks.length >= 3) {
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
