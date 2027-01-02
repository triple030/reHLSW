part of 'servers_model.dart';

/// Live and baseline cell metadata, GeoIP filter settings, and fake-player overlay controls for [ServersModel].
mixin _ServersModelMeta on _ServersModelBase {
  /// Updates cached Anti-Cheat, AddOns, and Limits table values from a live detail query (consistent with DetailsBand).
  void updateLiveMeta(ListRow r, LiveResult live, {bool queries = hostHasQueries}) {
    if (live.info == null) {
      return;
    }
    if (!queries && !isWardogsRow(r)) {
      return;
    }
    final d = catalog.byName(r.rec.game) ?? (r.rec.gameKey.isNotEmpty ? catalog.byKey(r.rec.gameKey) : null);
    if (d == null) {
      return;
    }
    final lines = detailLines(catalog, d, live);
    String pick(String key) => lines.where((x) => x.$1 == key).map((x) => x.$2).firstOrNull ?? '';
    final acRaw = pick('Anticheat');
    final ac = _shortAntiCheat(acRaw);
    final addonsRaw = pick('AddOns');
    final addons = addonsRaw == 'None' ? '' : addonsRaw;
    final limitsRaw = pick('Limits');
    final limits = limitsRaw == 'None' ? '' : limitsRaw;
    final hasLive = addonsRaw.isNotEmpty || limitsRaw.isNotEmpty || acRaw.isNotEmpty;
    final prev = _liveMeta[r.key];
    final next = (antiCheat: ac, addons: addons, limits: limits, hasLive: hasLive);
    if (prev == next) {
      return;
    }
    if (_liveMeta.length >= 2048) {
      _liveMeta.remove(_liveMeta.keys.first);
    }
    _liveMeta[r.key] = next;
    rowTouched(r);
  }

  static String _shortAntiCheat(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t.toLowerCase() == 'none') {
      return t.isEmpty ? '' : 'None';
    }
    return t
        .replaceAll('Valve Anti-Cheat', 'VAC')
        .replaceAll('Easy Anti-Cheat', 'EAC')
        .replaceAll('PunkBuster', 'PB');
  }

  /// Country flag or region badge code (ISO-3166-1 alpha-2 or `REG:<code>`) for [r]: WARDOGS region or offline GeoIP.
  String countryCodeOf(ListRow r) {
    if (isWardogsRow(r)) {
      final wd = wardogsRegionFlagCode(r.rec.region.isNotEmpty ? r.rec.region : r.row.wardogsRegionKey);
      if (wd.isNotEmpty) {
        return wd;
      }
    }
    final c = r.row.effectiveCountryCode;
    if (c.isNotEmpty) {
      return c;
    }
    return GeoService.instance.lookup(r.rec.host)?.countryCode ?? '';
  }

  /// Country or WARDOGS region display name for [r], or empty string when unknown/disabled.
  @override
  String countryNameOf(ListRow r) {
    if (isWardogsRow(r)) {
      final wd = r.row.effectiveWardogsRegion;
      if (wd.isNotEmpty) {
        return wd;
      }
    }
    final n = r.row.effectiveCountryName;
    if (n.isNotEmpty) {
      return n;
    }
    return GeoService.instance.lookup(r.rec.host)?.countryName ?? '';
  }

  /// Country column text for [r] (country name or WARDOGS region, falling back to plain code without `REG:` prefix).
  String countryCellOf(ListRow r) {
    final n = countryNameOf(r);
    if (n.isNotEmpty) {
      return n;
    }
    final cc = countryCodeOf(r);
    return isRegionBadgeCode(cc) ? regionBadgeLabelOf(cc) : cc;
  }

  /// Anti-Cheat column text for [r] (`VAC`, `PB`, `BattlEye`, `EAC`, `Yes`, `None`, or empty).
  @override
  String antiCheatCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    if (live != null && live.hasLive) {
      return live.antiCheat;
    }
    if (r.row.antiCheat.isNotEmpty) {
      return _shortAntiCheat(r.row.antiCheat);
    }
    return _baselineAntiCheat(r.rec);
  }

  /// AddOns column text for [r] (e.g. `AMX Mod X`, `SourceMod`, `MetaMod`).
  @override
  String addonsCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    if (live != null && live.hasLive) {
      return live.addons;
    }
    if (r.row.addons.isNotEmpty) {
      return r.row.addons;
    }
    return _baselineAddons(r.rec);
  }

  /// Limits column text for [r] (e.g. `30 min, 30 rounds`).
  @override
  String limitsCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    final raw = live != null && live.hasLive
        ? live.limits
        : (r.row.limits.isNotEmpty ? r.row.limits : _baselineLimits(r.rec));
    return raw.isEmpty ? '' : trLimits(raw);
  }


  String _baselineAntiCheat(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineAntiCheatCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    final out = _shortAntiCheat(antiCheatOf(d, info: f));
    return _baselineAntiCheatCache[f] = out;
  }

  String _baselineAddons(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineAddonsCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    if (d != null) {
      final live = LiveResult()
        ..info = f
        ..protocol = f.proto
        ..rules = <(String, String)>[for (final e in raw.entries) (e.key, e.value)];
      final found = addOnsOf(catalog, d, live)['Plugin'];
      if (found != null && found.isNotEmpty) {
        return _baselineAddonsCache[f] = found.join(', ');
      }
    }
    final out = <String>[];
    void check(String key, String label) {
      final v = raw[key]?.trim() ?? '';
      if (v.isNotEmpty && v != '0' && v.toLowerCase() != 'false') {
        out.add(label);
      }
    }
    check('amxmodx_version', 'AMX Mod X');
    check('amx_version', 'AMX Mod');
    check('sourcemod_version', 'SourceMod');
    check('metamod_version', 'MetaMod');
    check('rehlds_version', 'ReHLDS');
    return _baselineAddonsCache[f] = out.join(', ');
  }

  String _baselineLimits(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineLimitsCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    return _baselineLimitsCache[f] = baselineLimitsOf(d, f);
  }

  /// True when WARDOGS is the active game on the current tab.
  @override
  bool get isWardogsGame {
    final real = _ServersModelBase.realOf(game).$1;
    return real.isNotEmpty && catalog.byName(real)?.key == 'wardogs';
  }

  /// True when Left 4 Dead 2 is the active game on the current tab.
  @override
  bool get isL4d2Game {
    final real = _ServersModelBase.realOf(game).$1;
    return real.isNotEmpty && isL4d2Server(game: catalog.byName(real)?.key ?? real);
  }

  /// True when Hell Let Loose is the active game on the current tab.
  @override
  bool get isHllGame {
    final real = _ServersModelBase.realOf(game).$1;
    return real.isNotEmpty && isHllServer(catalog.byName(real)?.key ?? real);
  }

  /// True when the `Official Valve servers` filter applies and is shown (never on LAN).
  @override
  bool get l4d2OfficialFilterAvailable => tab != ServersTab.lan && isL4d2Game;

  /// Effective official Valve L4D2 cluster count for [host] from the active Internet list (0 when unknown).
  @override
  int l4d2ValveClusterCount(String host) {
    if (host.isEmpty) return 0;
    final inet = tab == ServersTab.internet ? internetList : _internet['Left 4 Dead 2'];
    return inet != null && inet._valveClusterIps.contains(host) ? l4d2ValveClusterMinCount : 0;
  }

  /// True when the region filter dropdown is active and visible on the current tab/game.
  @override
  bool get geoRegionFilterAvailable => isWardogsGame || (tab != ServersTab.lan && GeoService.instance.enabled);

  /// True when non-WARDOGS Region filter splits `EU` into `EU West`, `EU Central`, `EU East`, `EU North`, `EU South`.
  @override
  bool get splitEuRegions => settings.getBool(GeoService.splitEuRegionsSettingKey, false);

  /// True when non-WARDOGS Region filter filters by individual country instead of region.
  @override
  bool get filterByCountry => settings.getBool(GeoService.filterByCountrySettingKey, false);
  /// Updates `srv.hideFakePlayers` (`1` / `0`), persists it immediately, and updates all list and preview views.
  void setHideFakePlayers(bool value) {
    if (_disposed) {
      return;
    }
    final changed = hideFakePlayers != value || ListRow.hideFakePlayersGlobal != value;
    hideFakePlayers = value;
    ListRow.setHideFakePlayersGlobal(value);
    _setting(_ServersModelBase.hideFakePlayersKey, value ? '1' : '0');
    if (!changed) {
      return;
    }
    hideFakePlayersTick.value++;
    _anchoredOccupancyKey = null;
    _viewRebuildReason = 'hideFakePlayers';
    _changed(rows: false);
  }

  /// Re-syncs [hideFakePlayers] from [settings] (used after global reset-to-defaults).
  @override
  void syncHideFakePlayers({bool persist = false}) {
    if (_disposed) {
      return;
    }
    final next = settings.getBool(_ServersModelBase.hideFakePlayersKey, true);
    final changed = hideFakePlayers != next || ListRow.hideFakePlayersGlobal != next;
    hideFakePlayers = next;
    ListRow.setHideFakePlayersGlobal(next);
    if (persist) {
      _setting(_ServersModelBase.hideFakePlayersKey, next ? '1' : '0');
    }
    if (!changed) {
      return;
    }
    hideFakePlayersTick.value++;
    _anchoredOccupancyKey = null;
    _viewRebuildReason = 'hideFakePlayers';
    _changed(rows: false);
  }

  /// Registers or unregisters [r] for shared 60s transient live fake-bot overlay expiry.
  void trackLiveOverlayRow(ListRow r) {
    if (_disposed) {
      return;
    }
    if (r.liveHiddenFakes > 0 && r.liveHiddenFakesMono != null) {
      _liveOverlayRows.add(r);
      _scheduleLiveOverlayExpiry();
    } else {
      _liveOverlayRows.remove(r);
      if (_liveOverlayRows.isEmpty) {
        _liveOverlayTimer?.cancel();
        _liveOverlayTimer = null;
      }
    }
  }

  @override
  void _scheduleLiveOverlayExpiry() {
    _liveOverlayTimer?.cancel();
    _liveOverlayTimer = null;
    if (_disposed || _liveOverlayRows.isEmpty) {
      return;
    }
    if (playing.isNotEmpty || isTrafficPaused) {
      return;
    }
    final now = _mono();
    Duration? soonest;
    final candidates = _liveOverlayRows.toList();
    for (final r in candidates) {
      final at = r.liveHiddenFakesMono;
      if (r.liveHiddenFakes <= 0 || at == null) {
        _liveOverlayRows.remove(r);
        continue;
      }
      final exp = r.liveHiddenFakesExpiryMono ?? (at + ListRow.liveHiddenFakesTtl);
      final age = now - at;
      final rem = exp - now;
      if (age < Duration.zero || rem <= Duration.zero) {
        final changed = r.pruneExpiredLiveOverlay(now);
        final nextAt = r.liveHiddenFakesMono;
        if (r.liveHiddenFakes <= 0 || nextAt == null) {
          _liveOverlayRows.remove(r);
        } else {
          final nextExp = r.liveHiddenFakesExpiryMono ?? (nextAt + ListRow.liveHiddenFakesTtl);
          final nextRem = nextExp - now;
          if (nextRem > Duration.zero && (soonest == null || nextRem < soonest)) {
            soonest = nextRem;
          }
        }
        if (changed) {
          rowTouched(r, occupancyChanged: true);
        }
      } else if (soonest == null || rem < soonest) {
        soonest = rem;
      }
    }
    if (soonest != null && _liveOverlayRows.isNotEmpty) {
      _liveOverlayTimer = Timer(soonest + const Duration(milliseconds: 50), _scheduleLiveOverlayExpiry);
    }
  }

  /// Syncs any fresh RAM session verdict and rejected feed generation onto [r] and binds [mono].
  @override
  void syncSessionVerdictToRow(ListRow r) {
    r.attachMonoClock(_mono);
    final skey = sessionVerdictKeyOf(r);
    final sv = sessionVerdicts.get(skey, _mono());
    final rej = sessionVerdicts.rejectedFeedGeneration(skey);
    if (sv != null || rej != null) {
      r.setSessionVerdict(sv, rejectedFeedGen: rej);
      if (sv != null) {
        trackVerdictExpiryRow(r);
      }
    }
  }

  @override
  void _pauseVerdictExpiryTimer() {
    _verdictExpiryTimer?.cancel();
    _verdictExpiryTimer = null;
    _scheduledVerdictWallSec = null;
    _scheduledVerdictMono = null;
    _scheduledVerdictDelayMs = null;
  }

  /// Registers [r] for hard Unix-second `vx` and monotonic session/legacy verdict expiry invalidation
  /// in O(1) amortized time (only rescheduling the timer when [r] has an earlier strictly-future deadline).
  @override
  void trackVerdictExpiryRow(ListRow r) {
    if (_disposed) {
      return;
    }
    r.attachMonoClock(_mono);
    if (playing.isNotEmpty || isTrafficPaused) {
      if (r.hasTrackableVerdictExpiry) {
        _verdictExpiryRows.add(r);
      } else {
        _verdictExpiryRows.remove(r);
      }
      return;
    }
    final nowSec = ListRow.wallClockSec();
    final nowMono = _mono();
    final next = r.nextFutureVerdictExpiry(nowSec, nowMono);
    final vx = next.wallSec;
    final monoExp = next.mono;
    if (vx == null && monoExp == null) {
      if (_verdictExpiryRows.contains(r) && r.hasTrackableVerdictExpiry) {
        // Row was already tracked and its final deadline just elapsed before the callback ran:
        // keep it queued for the pending sweep (or arm one immediate sweep) so listeners are notified.
        if (_verdictExpiryTimer == null) {
          _scheduledVerdictDelayMs = 50;
          _verdictExpiryTimer = Timer(const Duration(milliseconds: 50), expireStaleVerdicts);
        }
        return;
      }
      _verdictExpiryRows.remove(r);
      if (_verdictExpiryRows.isEmpty) {
        _pauseVerdictExpiryTimer();
      }
      return;
    }
    _verdictExpiryRows.add(r);
    final needsReschedule = _verdictExpiryTimer == null ||
        (vx != null && (_scheduledVerdictWallSec == null || vx < _scheduledVerdictWallSec!)) ||
        (monoExp != null && (_scheduledVerdictMono == null || monoExp < _scheduledVerdictMono!));
    if (needsReschedule) {
      var remMs = 30000;
      if (vx != null) {
        final wRem = (vx - nowSec) * 1000;
        if (wRem < remMs) remMs = wRem;
        if (_scheduledVerdictWallSec == null || vx < _scheduledVerdictWallSec!) {
          _scheduledVerdictWallSec = vx;
        }
      }
      if (_scheduledVerdictWallSec != null) {
        final sRem = (_scheduledVerdictWallSec! - nowSec) * 1000;
        if (sRem < remMs) remMs = sRem;
      }
      if (monoExp != null) {
        final mRem = (monoExp - nowMono).inMilliseconds;
        if (mRem < remMs) remMs = mRem;
        if (_scheduledVerdictMono == null || monoExp < _scheduledVerdictMono!) {
          _scheduledVerdictMono = monoExp;
        }
      }
      if (_scheduledVerdictMono != null) {
        final sRem = (_scheduledVerdictMono! - nowMono).inMilliseconds;
        if (sRem < remMs) remMs = sRem;
      }
      if (remMs < 0) remMs = 0;
      final delayMs = remMs + 50;
      _verdictExpiryTimer?.cancel();
      _scheduledVerdictDelayMs = delayMs;
      _verdictExpiryTimer = Timer(Duration(milliseconds: delayMs), expireStaleVerdicts);
    }
  }

  /// Evaluates all tracked `vx` and monotonic session/legacy rows (including rows currently excluded
  /// by active filters), invalidates newly expired rows, prunes dropped rows, and rebuilds views when needed.
  @override
  int expireStaleVerdicts({int? nowUnixSec}) {
    if (_disposed) return 0;
    final nowSec = nowUnixSec ?? ListRow.wallClockSec();
    final nowMono = _mono();
    final expired = <ListRow>[];
    final activeSource = Set<ListRow>.identity()..addAll(_source);
    final liveRows = Set<ListRow>.identity()..addAll(activeSource);
    for (final g in _internet.values) {
      liveRows.addAll(g.rows);
    }
    liveRows.addAll(lan.rows);
    for (final entries in _entryRows.values) {
      liveRows.addAll(entries.values);
    }
    for (final r in _verdictExpiryRows.toList()) {
      if (!liveRows.contains(r)) {
        _verdictExpiryRows.remove(r);
        continue;
      }
      final vx = r.verdictExpiresAtSec;
      final hasWall = vx != null && vx > 0;
      final monoExp = r.monoVerdictExpiryMono;
      if (!hasWall && monoExp == null) {
        _verdictExpiryRows.remove(r);
        continue;
      }
      final wallDue = hasWall && nowSec >= vx;
      final monoDue = monoExp != null && nowMono >= monoExp;
      if (wallDue || monoDue) {
        final changed = r.checkVerdictExpiry(nowSec, nowMono: nowMono);
        final next = r.nextFutureVerdictExpiry(nowSec, nowMono);
        if (next.wallSec == null && next.mono == null) {
          _verdictExpiryRows.remove(r);
        }
        if (changed && activeSource.contains(r)) {
          expired.add(r);
        }
      }
    }
    if (expired.isNotEmpty) {
      _visibleStatsDirty = true;
      _rowsChanged(expired, reason: 'verdictExpiry');
    }
    _scheduleVerdictExpiry(nowUnixSec: nowSec, nowMono: nowMono);
    return expired.length;
  }

  void _scheduleVerdictExpiry({int? nowUnixSec, Duration? nowMono}) {
    _pauseVerdictExpiryTimer();
    if (_disposed || _verdictExpiryRows.isEmpty || playing.isNotEmpty || isTrafficPaused) {
      return;
    }
    final nowSec = nowUnixSec ?? ListRow.wallClockSec();
    final mNow = nowMono ?? _mono();
    int? soonestWall;
    Duration? soonestMono;
    int? soonestRemMs;
    for (final r in _verdictExpiryRows.toList()) {
      final next = r.nextFutureVerdictExpiry(nowSec, mNow);
      final vx = next.wallSec;
      final mExp = next.mono;
      if (vx == null && mExp == null) {
        _verdictExpiryRows.remove(r);
        continue;
      }
      if (vx != null) {
        if (soonestWall == null || vx < soonestWall) soonestWall = vx;
        final remMs = (vx - nowSec) * 1000;
        if (soonestRemMs == null || remMs < soonestRemMs) soonestRemMs = remMs;
      }
      if (mExp != null) {
        if (soonestMono == null || mExp < soonestMono) soonestMono = mExp;
        final remMs = (mExp - mNow).inMilliseconds;
        if (soonestRemMs == null || remMs < soonestRemMs) soonestRemMs = remMs;
      }
    }
    if (soonestRemMs == null || _verdictExpiryRows.isEmpty) {
      return;
    }
    _scheduledVerdictWallSec = soonestWall;
    _scheduledVerdictMono = soonestMono;
    final delayMs = (soonestRemMs < 0 ? 0 : (soonestRemMs > 30000 ? 30000 : soonestRemMs)) + 50;
    _scheduledVerdictDelayMs = delayMs;
    _verdictExpiryTimer = Timer(
      Duration(milliseconds: delayMs),
      expireStaleVerdicts,
    );
  }

  /// True when switching to another game resets all server list filters back to defaults.
  @override
  bool get resetFiltersOnGameSwitch => settings.getBool(_ServersModelBase.resetFiltersOnGameSwitchKey, false);

  /// Updates `srv.resetFiltersOnGameSwitch` and persists it immediately.
  void setResetFiltersOnGameSwitch(bool enabled) {
    if (resetFiltersOnGameSwitch == enabled && settings.ini.containsKey(_ServersModelBase.resetFiltersOnGameSwitchKey)) {
      return;
    }
    _setting(_ServersModelBase.resetFiltersOnGameSwitchKey, enabled ? '1' : '0');
    _changed(view: false);
  }

  /// True when the active tab/game uses individual country filtering (never active for WARDOGS or LAN).
  @override
  bool get geoCountryFilterActive => geoRegionFilterAvailable && !isWardogsGame && filterByCountry;


  GeoLocation? _lookupGeoHost(String host) {
    final override = geoLookupOverride;
    if (override != null) {
      return override(host);
    }
    return GeoService.instance.lookup(host);
  }

  bool get _hasGeoLookup => geoLookupOverride != null || GeoService.instance.hasDatabase;

  /// Returns a local GeoIP host predicate when a specific region or country filter is active, else null.
  @override
  bool Function(String host)? _activeGeoProbeFilter(GameDef d) {
    if (d.key == 'wardogs' || !geoRegionFilterAvailable || !_hasGeoLookup) {
      return null;
    }
    if (geoCountryFilterActive) {
      final want = fGeoCountry.trim().toLowerCase();
      if (want.isEmpty) {
        return null;
      }
      return (String host) {
        if (host.isEmpty) return false;
        final loc = _lookupGeoHost(host);
        if (loc == null) return false;
        return loc.countryName.toLowerCase() == want || loc.countryCode.toLowerCase() == want;
      };
    }
    final reg = fGeoRegion.trim();
    if (reg.isEmpty) {
      return null;
    }
    final euSubKey = euSubRegionKeyOf(reg);
    final regionKey = geoRegionKeyOf(reg);
    final regionLower = reg.toLowerCase();
    return (String host) {
      if (host.isEmpty) return false;
      final loc = _lookupGeoHost(host);
      if (loc == null) return false;
      if (euSubKey.isNotEmpty) {
        return loc.subRegionKey == euSubKey;
      }
      return (regionKey.isNotEmpty && loc.regionKey == regionKey) ||
          (loc.regionLabel.isNotEmpty && loc.regionLabel.toLowerCase() == regionLower);
    };
  }

  /// Updates `srv.splitEuRegions`, normalizes the active region filter cleanly, and refreshes listeners live.
  void setSplitEuRegions(bool enabled) {
    if (splitEuRegions == enabled && settings.ini.containsKey(GeoService.splitEuRegionsSettingKey)) {
      return;
    }
    settings.setBool(GeoService.splitEuRegionsSettingKey, enabled);
    final norm = _normalizeGeoRegion(fGeoRegion);
    final geoChanged = norm != fGeoRegion;
    if (geoChanged) {
      fGeoRegion = norm;
      _saveFilters();
    } else {
      _save();
    }
    _changed();
    if (geoChanged) {
      _triggerGeoFilterViewportRefresh();
    }
  }

  /// Updates `srv.filterByCountry`, clears the stale filter of the previous mode, and refreshes listeners live.
  void setFilterByCountry(bool enabled) {
    if (filterByCountry == enabled && settings.ini.containsKey(GeoService.filterByCountrySettingKey)) {
      return;
    }
    settings.setBool(GeoService.filterByCountrySettingKey, enabled);
    var filtersChanged = false;
    if (enabled) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        filtersChanged = true;
      }
    } else {
      if (fGeoCountry.isNotEmpty) {
        fGeoCountry = '';
        filtersChanged = true;
      }
      final norm = _normalizeGeoRegion(fGeoRegion);
      if (norm != fGeoRegion) {
        fGeoRegion = norm;
        filtersChanged = true;
      }
    }
    _geoCountries = null;
    if (filtersChanged) {
      _saveFilters();
    } else {
      _save();
    }
    _changed();
    if (filtersChanged) {
      _triggerGeoFilterViewportRefresh();
    }
  }

  @override
  void _triggerGeoFilterViewportRefresh() {
    if (_disposed || !hostHasQueries || tab != ServersTab.internet || isViewportRefreshPaused) {
      return;
    }
    final g = internetList;
    if (g == null || g.scanning || g.rows.isEmpty) {
      return;
    }
    final d = catalog.byName(g.game);
    if (!supportsViewportRefresh(d)) {
      return;
    }
    _viewportFirst = 0;
    unawaited(refreshViewport(trigger: 'filter'));
  }

  /// Re-normalizes the active region/country filter after external GeoIP setting changes (such as Reset to defaults).
  @override
  void syncGeoSettings({bool persist = true}) {
    var filtersChanged = false;
    if (filterByCountry && !isWardogsGame) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        filtersChanged = true;
      }
    } else {
      if (fGeoCountry.isNotEmpty) {
        fGeoCountry = '';
        filtersChanged = true;
      }
      final norm = _normalizeGeoRegion(fGeoRegion);
      if (norm != fGeoRegion) {
        fGeoRegion = norm;
        filtersChanged = true;
      }
    }
    _geoCountries = null;
    if (filtersChanged) {
      if (persist) {
        _saveFilters();
      } else {
        _filtersKept = _filterValues();
      }
    }
    _changed();
  }

  @override
  String _normalizeWardogsRegionLabel(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final sub = euSubRegionLabelOf(trimmed);
    if (sub.isNotEmpty) {
      return splitEuRegions ? sub : GeoRegion.eu.label;
    }
    final lower = trimmed.toLowerCase();
    if (lower == 'eu' || lower == 'europe') {
      return splitEuRegions ? '' : GeoRegion.eu.label;
    }
    return trimmed;
  }

  /// Normalizes a region filter value for the active game/tab.
  /// - On WARDOGS: collapses EU sub-regions to `EU` when [splitEuRegions] is false, keeps native EU sub-regions and
  ///   maps broad `EU`/`Europe` to `''` (`All`) when [splitEuRegions] is true, and preserves non-EU labels verbatim.
  /// - On non-WARDOGS tabs: maps EU sub-regions to `EU` when [splitEuRegions] is false, or keeps EU sub-regions and
  ///   maps broad `EU`/`Europe` to `''` (`All`) when [splitEuRegions] is true.
  @override
  String _normalizeGeoRegion(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (isWardogsGame) {
      return _normalizeWardogsRegionLabel(trimmed);
    }
    if (splitEuRegions) {
      final sub = euSubRegionLabelOf(trimmed);
      if (sub.isNotEmpty) return sub;
      final broad = geoRegionLabelOf(trimmed);
      if (broad == GeoRegion.eu.label) return '';
      return broad;
    }
    return geoRegionLabelOf(trimmed);
  }
}
