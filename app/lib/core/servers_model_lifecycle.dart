part of 'servers_model.dart';

/// App lifecycle, update offers, viewport tracking timers, and LAN background rediscovery for [ServersModel].
mixin _ServersModelLifecycle on _ServersModelBase {
  /// Optional periodic viewport auto-refresh interval in seconds (0 = Off, 30, 60 [default], 120, 300).
  @override
  int get autoRefreshSeconds => plat.parseAutoRefreshSeconds(settings.ini['srv.autoRefreshSeconds']);

  void setAutoRefreshSeconds(int seconds) {
    final clamped = (seconds > 0 && seconds < 30) ? 30 : seconds;
    final next = _ServersModelBase.autoRefreshChoices.contains(clamped) ? clamped : 0;
    if (autoRefreshSeconds == next && settings.ini.containsKey('srv.autoRefreshSeconds')) {
      return;
    }
    _setting('srv.autoRefreshSeconds', '$next');
    _syncPeriodicViewportTimer();
    _changed(view: false);
  }

  /// Updates the current non-persisted visible row range from the server list widget.
  void setViewport(int first, int visible, {bool userScroll = true}) {
    final f = first < 0 ? 0 : first;
    final v = visible < 1 ? 40 : visible;
    if (_viewportSet && _viewportFirst == f && _viewportVisible == v) {
      return;
    }
    final scrolled = _viewportSet && _viewportFirst != f;
    final autoReanchor = !userScroll ||
        (scrolled &&
            scroll[tab] != f &&
            (_viewportRefreshing ||
                _viewportVisible != v ||
                (_reanchorGuardMono != null &&
                    (_mono() - _reanchorGuardMono!) < const Duration(milliseconds: 1500))));
    _viewportFirst = f;
    _viewportVisible = v;
    _viewportSet = true;
    if (scrolled && !autoReanchor && !_disposed && hostHasQueries && tab == ServersTab.internet && !isViewportRefreshPaused) {
      _scheduleScrollViewportRefresh();
    }
  }

  /// Diagnostic game key for `--debug-log` lines (`counterstrike16`, `all`, etc.).
  @override
  String get debugGameKey {
    final real = _ServersModelBase.realOf(game).$1;
    if (real.isEmpty) return 'all';
    return catalog.byName(real)?.key ?? real;
  }

  void _syncOverlayPauseState({required bool wasFrozen}) {
    final nowFrozen = playing.isNotEmpty || isTrafficPaused;
    if (nowFrozen && !wasFrozen) {
      _overlayPauseStartedMono ??= _mono();
      _liveOverlayTimer?.cancel();
      _liveOverlayTimer = null;
      _pauseVerdictExpiryTimer();
    } else if (!nowFrozen && wasFrozen) {
      _resumeLiveOverlayExpiryAfterPause();
    }
  }

  /// Updates OS window lifecycle state (hidden/paused/inactive/resumed) for background refresh pausing.
  void setAppLifecycle({required bool hidden, required bool inactive, String stateName = ''}) {
    if (_disposed) {
      return;
    }
    final prevHidden = _appHidden;
    final prevPaused = isTrafficPaused;
    final prevFrozen = playing.isNotEmpty || prevPaused;
    if (hidden) {
      _unfocusPauseTimer?.cancel();
      _unfocusPauseTimer = null;
      _appInactive = false;
      _wasHiddenBeforeResume = true;
      if (!_appHidden) {
        _appHidden = true;
        if (_auto != null) {
          _autoRefreshWanted = true;
          _auto?.cancel();
          _auto = null;
        }
        _cancelViewportRefresh();
        stopAllRefreshes();
      }
      _syncOverlayPauseState(wasFrozen: prevFrozen);
      if (DebugLog.enabled && (!prevHidden || prevPaused != isTrafficPaused)) {
        DebugLog.log(
          'app',
          'lifecycle state=${stateName.isNotEmpty ? stateName : 'hidden'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
        );
      }
      if (prevPaused != isTrafficPaused) {
        notifyTrackingPolicyChanged();
        _changed(view: false);
      }
      return;
    }
    if (inactive) {
      _appHidden = false;
      _appInactive = true;
      if (!prevPaused && isTrafficPaused) {
        if (_auto != null) {
          _autoRefreshWanted = true;
          _auto?.cancel();
          _auto = null;
        }
        _cancelViewportRefresh();
        stopAllRefreshes();
      }
      _syncOverlayPauseState(wasFrozen: prevFrozen);
      if (!_unfocusedPaused && _unfocusPauseTimer == null) {
        _unfocusPauseTimer = Timer(_ServersModelBase.unfocusPauseDelay, () {
          _unfocusPauseTimer = null;
          if (_disposed) {
            return;
          }
          _unfocusedPaused = true;
          _cancelViewportRefresh();
          _cancelLanRediscovery(markPending: _lanBgScanning);
          if (DebugLog.enabled) {
            DebugLog.log('app', 'lifecycle state=unfocused_timeout trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused');
          }
        });
      }
      if (DebugLog.enabled && (prevHidden || prevPaused != isTrafficPaused)) {
        DebugLog.log(
          'app',
          'lifecycle state=${stateName.isNotEmpty ? stateName : 'inactive'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
        );
      }
      if (prevPaused != isTrafficPaused) {
        notifyTrackingPolicyChanged();
        _changed(view: false);
      }
      return;
    }
    _unfocusPauseTimer?.cancel();
    _unfocusPauseTimer = null;
    final wasPaused = prevPaused || _appHidden || _wasHiddenBeforeResume || _unfocusedPaused || _minimizedNoTraffic;
    _appHidden = false;
    _wasHiddenBeforeResume = false;
    _appInactive = false;
    _unfocusedPaused = false;
    if (_minimizedNoTraffic) {
      _minimizedNoTraffic = false;
      if (_note == 'Minimized (no traffic).') {
        _note = '';
        _noteAt = null;
      }
    }
    _syncOverlayPauseState(wasFrozen: prevFrozen);
    if (!isTrafficPaused && _autoRefreshWanted && !_disposed) {
      _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
    }
    if (DebugLog.enabled && (wasPaused || prevPaused != isTrafficPaused)) {
      DebugLog.log(
        'app',
        'lifecycle state=${stateName.isNotEmpty ? stateName : 'resumed'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    if (_periodicViewportTimer == null) {
      _syncPeriodicViewportTimer();
    }
    if (wasPaused && hostHasQueries && tab == ServersTab.internet && !isViewportRefreshPaused) {
      unawaited(refreshViewportIfStale(trigger: 'resume'));
    }
    if (tab == ServersTab.lan && !isViewportRefreshPaused && !isTrafficPaused) {
      if (wasPaused || _lanDiscoveryPending) {
        _maybeResumeLanDiscovery();
      } else if (_lanRediscoveryTimer == null) {
        _scheduleLanRediscovery();
      }
    }
    if (prevPaused != isTrafficPaused) {
      notifyTrackingPolicyChanged();
      _changed(view: false);
    }
  }

  @override
  void _cancelLanRediscovery({bool markPending = false, bool markForcePending = false}) {
    _lanRediscoveryTimer?.cancel();
    _lanRediscoveryTimer = null;
    _lanBgGen++;
    _lanBgScanning = false;
    if (markPending) {
      _lanDiscoveryPending = true;
    }
    if (markForcePending) {
      _lanForcePending = true;
    }
  }

  Duration _lanRediscoveryInterval() =>
      lan.rows.isEmpty ? _ServersModelBase.lanRediscoveryEmptyInterval : _ServersModelBase.lanRediscoveryPopulatedInterval;

  bool _isLanScanStale(Duration monoNow) {
    final last = _lastLanScanMono;
    if (last == null) {
      return true;
    }
    return (monoNow - last) >= _lanRediscoveryInterval();
  }

  @override
  void _scheduleLanRediscovery() {
    _lanRediscoveryTimer?.cancel();
    _lanRediscoveryTimer = null;
    if (_disposed ||
        !_autoRefreshActive ||
        tab != ServersTab.lan ||
        isViewportRefreshPaused ||
        isTrafficPaused ||
        lan.scanning ||
        _lanBgScanning) {
      return;
    }
    final interval = _lanRediscoveryInterval();
    var delay = interval;
    final last = _lastLanScanMono;
    if (last != null) {
      final elapsed = _mono() - last;
      if (elapsed > Duration.zero && elapsed < interval) {
        delay = interval - elapsed;
      }
    }
    _lanRediscoveryTimer = Timer(delay, () {
      _lanRediscoveryTimer = null;
      unawaited(_backgroundLanRediscovery());
    });
  }

  void _maybeResumeLanDiscovery() {
    if (_disposed || !_autoRefreshActive || tab != ServersTab.lan || isViewportRefreshPaused || isTrafficPaused) {
      return;
    }
    if (lan.scanning || _lanBgScanning) {
      return;
    }
    final monoNow = _mono();
    final lastResume = _lastLanResumeMono;
    if (lastResume != null && (monoNow - lastResume) < _ServersModelBase.lanResumeCooldown) {
      if (_lanDiscoveryPending) {
        final remaining = _ServersModelBase.lanResumeCooldown - (monoNow - lastResume);
        _lanRediscoveryTimer?.cancel();
        _lanRediscoveryTimer = Timer(remaining, () {
          _lanRediscoveryTimer = null;
          _maybeResumeLanDiscovery();
        });
      } else if (_lanRediscoveryTimer == null) {
        _scheduleLanRediscovery();
      }
      return;
    }
    if (_lanDiscoveryPending || _isLanScanStale(monoNow)) {
      _lastLanResumeMono = monoNow;
      unawaited(_backgroundLanRediscovery());
      return;
    }
    _scheduleLanRediscovery();
  }

  @override
  void _cancelViewportRefresh() {
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;
    _periodicViewportTimer?.cancel();
    _periodicViewportTimer = null;
  }

  void _scheduleScrollViewportRefresh() {
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = Timer(_ServersModelBase.viewportScrollDebounce, () {
      _scrollViewportTimer = null;
      if (!_disposed && !isViewportRefreshPaused && tab == ServersTab.internet) {
        if (DebugLog.enabled) {
          DebugLog.log('ui', 'viewport game=$debugGameKey first=$_viewportFirst visible=$_viewportVisible');
        }
        unawaited(refreshViewportIfStale(trigger: 'scroll'));
      }
    });
  }

  @override
  void _syncPeriodicViewportTimer() {
    _periodicViewportTimer?.cancel();
    _periodicViewportTimer = null;
    final secs = autoRefreshSeconds;
    if (_disposed || !hostHasQueries || secs <= 0 || isViewportRefreshPaused || playing.isNotEmpty || !_autoRefreshActive) {
      return;
    }
    _periodicViewportTimer = Timer(Duration(seconds: secs), _onPeriodicViewportTick);
  }

  Future<void> _onPeriodicViewportTick() async {
    _periodicViewportTimer = null;
    if (_disposed || !hostHasQueries || autoRefreshSeconds <= 0 || playing.isNotEmpty || !_autoRefreshActive) {
      return;
    }
    try {
      if (!isViewportRefreshPaused && playing.isEmpty && tab == ServersTab.internet) {
        await refreshViewport(periodic: true, trigger: 'timer');
      }
    } finally {
      // Fixed-delay: start the next countdown only after the current wave finishes.
      _syncPeriodicViewportTimer();
    }
  }

  @override
  void _markViewportCacheDirty() {
    _viewportCacheDirty = true;
    final m = _mono();
    final last = _lastCacheSaveMono;
    if (last == null) {
      _lastCacheSaveMono = m;
      return;
    }
    if (m - last >= _ServersModelBase.viewportCacheFlushEvery) {
      saveCache();
    }
  }
  /// Stops active refreshes and background scans across every tab (Internet games, LAN, Lists, History).
  @override
  void stopAllRefreshes() {
    final hadLanScan = lan.scanning || _lanBgScanning;
    final hadForcedLan = lan.scanning && _lanForegroundForced;
    _cancelViewportRefresh();
    _cancelLanRediscovery(markPending: hadLanScan, markForcePending: hadForcedLan);
    _rowRefreshGen++;
    _wakeWardogsWaiters();
    _stopRefresh(rearmLan: false);
    var stoppedAny = false;
    final stopAt = now();
    final stopMono = _mono();
    for (final g in _internet.values) {
      if (!g.scanning) {
        // Also bump scanGen so post-scan follow-ups / observers cancel immediately.
        g.scanGen++;
        continue;
      }
      g.scanGen++;
      final wasQuick = g.quickScanning;
      final s = g._stream;
      g._stream = null;
      s?.timer?.cancel();
      if (!wasQuick) {
        g.rows.removeWhere((r) => r.pending && !r.asked);
        for (var i = 0; i < g.rows.length; i++) {
          final row = g.rows[i];
          if (row.pending && row.rec.pingMs <= 0) {
            row.silent(at: stopAt, mono: stopMono);
          } else {
            row.pending = false;
          }
          row.no = i;
        }
        if (g.rows.isNotEmpty) {
          g.at ??= stopAt;
        }
        g.incomplete = true;
      }
      g
        ..scanning = false
        ..quickScanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..sharedCarrierScan = false
        ..sources = [for (final src in g.sources) if (src.provider != 'querying') src]
        ..bump();
      stoppedAny = true;
    }
    if (lan.scanning) {
      lan.scanGen++;
      for (final r in lan.rows) {
        r.pending = false;
      }
      if (lan.rows.isNotEmpty) {
        lan.at = stopAt;
      }
      lan
        ..scanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..bump();
      stoppedAny = true;
    } else {
      lan.scanGen++;
    }
    for (final run in _entryRuns.values) {
      if (!run.running) {
        continue;
      }
      run.running = false;
      for (final r in run.pending) {
        r.pending = false;
      }
      stoppedAny = true;
    }
    if (stoppedAny) {
      _changed();
    }
  }

  void setMinimizedNoTraffic(bool paused) {
    if (_minimizedNoTraffic == paused) {
      return;
    }
    _minimizedNoTraffic = paused;
    if (paused) {
      _overlayPauseStartedMono ??= _mono();
      _liveOverlayTimer?.cancel();
      _liveOverlayTimer = null;
      _pauseVerdictExpiryTimer();
      if (_auto != null) {
        _autoRefreshWanted = true;
        _auto?.cancel();
        _auto = null;
      }
      _cancelViewportRefresh();
      stopAllRefreshes();
    } else {
      if (_note == 'Minimized (no traffic).') {
        _note = '';
        _noteAt = null;
      }
      if (!isTrafficPaused && playing.isEmpty) {
        _resumeLiveOverlayExpiryAfterPause();
      }
      if (!isTrafficPaused && _autoRefreshWanted && !_disposed) {
        _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
      }
      _syncPeriodicViewportTimer();
      if (!isTrafficPaused && !isViewportRefreshPaused && tab == ServersTab.lan) {
        _maybeResumeLanDiscovery();
      }
    }
    if (DebugLog.enabled) {
      DebugLog.log(
        'app',
        'lifecycle state=${paused ? 'minimized_no_traffic' : 'restored_traffic'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    notifyTrackingPolicyChanged();
    _changed(view: false);
  }

  void _resumeLiveOverlayExpiryAfterPause() {
    final started = _overlayPauseStartedMono;
    _overlayPauseStartedMono = null;
    var shiftedAnySession = false;
    if (started != null) {
      final now = _mono();
      final delta = now - started;
      if (delta > Duration.zero) {
        for (final r in _liveOverlayRows) {
          r.shiftLiveOverlayMono(delta, pauseStartedMono: started, nowMono: now);
        }
        sessionVerdicts.shiftMono(delta, pauseStartedMono: started, nowMono: now);
        for (final r in _verdictExpiryRows) {
          if (r.shiftSessionVerdictMono(delta, pauseStartedMono: started, nowMono: now)) {
            shiftedAnySession = true;
          }
        }
      }
    }
    if (shiftedAnySession) {
      _visibleStatsDirty = true;
    }
    if (_liveOverlayRows.isNotEmpty) {
      _scheduleLiveOverlayExpiry();
    }
    if (_verdictExpiryRows.isNotEmpty) {
      expireStaleVerdicts();
    }
  }

  void setPlaying(String v) {
    final wasPlaying = playing.isNotEmpty;
    final wasPaused = isTrafficPaused;
    playing = v;
    final nowPlaying = v.isNotEmpty;
    final nowPaused = isTrafficPaused;
    final freezeOverlayNow = nowPlaying || nowPaused;
    final wasFrozen = wasPlaying || wasPaused;
    if (freezeOverlayNow && !wasFrozen) {
      _overlayPauseStartedMono ??= _mono();
      _liveOverlayTimer?.cancel();
      _liveOverlayTimer = null;
      _pauseVerdictExpiryTimer();
    } else if (!freezeOverlayNow && wasFrozen) {
      _resumeLiveOverlayExpiryAfterPause();
    }
    if (nowPlaying && !wasPlaying) {
      _periodicViewportTimer?.cancel();
      _periodicViewportTimer = null;
    } else if (!nowPlaying && wasPlaying) {
      _syncPeriodicViewportTimer();
    }
    if (nowPaused && !wasPaused) {
      if (_auto != null) {
        _autoRefreshWanted = true;
        _auto?.cancel();
        _auto = null;
      }
      _cancelViewportRefresh();
      stopAllRefreshes();
    } else if (!nowPaused && wasPaused) {
      if (_autoRefreshWanted && !_disposed) {
        _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
      }
      _syncPeriodicViewportTimer();
      if (!isViewportRefreshPaused && tab == ServersTab.lan) {
        _maybeResumeLanDiscovery();
      }
    }
    if (DebugLog.enabled && (wasPlaying != nowPlaying || wasPaused != nowPaused)) {
      DebugLog.log(
        'app',
        'lifecycle state=${nowPlaying ? 'playing' : 'stopped_playing'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    if (wasPlaying != nowPlaying || wasPaused != nowPaused) {
      notifyTrackingPolicyChanged();
    }
    _changed(view: false);
  }

  /// 14 U39: an update a look found, offered once in the Update dialog of the Servers window; null = none.
  plat.UpdateInfo? updateOffer;

  /// The offered version did not start last time (U31).
  bool updateBadBefore = false;

  /// Whether this copy can replace itself in place; false for portable ZIP / tar.gz builds.
  bool updateCanReplace = true;

  /// "Update now": the platform's install (null when the program ends, else the failure line); null in check runs.
  Future<String?> Function(plat.UpdateInfo info, void Function(String line) progress)? installUpdate;

  /// An install runs: no second offer and no second install (two would write one `.new`).
  bool updating = false;

  void offerUpdate(plat.UpdateInfo info, {bool badBefore = false, bool canReplace = true}) {
    if (updating) {
      return;
    }
    updateOffer = info;
    updateBadBefore = badBefore;
    updateCanReplace = canReplace;
    _changed(view: false);
  }

  /// The answer of the Update dialog: Later drops the offer; Update now installs, its lines go to the note.
  Future<void> answerUpdate(bool now) async {
    final info = updateOffer;
    updateOffer = null;
    final run = installUpdate;
    if (!now || info == null || run == null || updating) {
      _changed(view: false);
      return;
    }
    void line(String l) {
      note = l;
      _changed(view: false);
    }

    updating = true;
    try {
      final why = await run(info, line);
      if (why != null) {
        line(why);
      }
    } on Object catch (e) {
      line(plat.UpdateFlow.failed(plat.UpdateFlow.reasonOf(e, plat.UpdateFlow.notDone)));
    } finally {
      updating = false;
    }
  }
}
