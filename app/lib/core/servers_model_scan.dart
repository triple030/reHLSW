part of 'servers_model.dart';

/// Scanning, LAN discovery, streaming master updates, and auto-refresh for [ServersModel].
mixin _ServersModelScan on _ServersModelBase {
  /// One LAN search over every game with LAN ports (L24), then every server asked once more alone, 16 at a time (L26).
  /// When [purge] is true (explicit Refresh all), existing LAN rows are cleared immediately so fresh answers stream in
  /// from zero while known LAN hosts and servers stay intact in [net] for unicast probing.
  @override
  Future<void> searchLan({
    bool purge = true,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  }) async {
    if (isTrafficPaused) {
      _lanDiscoveryPending = true;
      if (forcePingSweep) {
        _lanForcePending = true;
      }
      return;
    }
    if (lan.scanning) {
      return;
    }
    _cancelLanRediscovery(markPending: false);
    final gen = ++lan.scanGen;
    _lanForegroundForced = forcePingSweep;
    bool cancelled() => _disposed || lan.scanGen != gen;
    // the LAN search asks for every game with LAN ports; a game chosen on the left only filters the rows
    final games = [
      for (final g in catalog.games)
        if (g.lanPorts.isNotEmpty) g,
    ];
    if (purge) {
      lan
        ..rows.clear()
        ..bump();
    }
    lan
      ..scanning = true
      ..status = ServersModel.lanScanStatus
      ..asked = 0
      ..answered = 0
      ..listed = 0
      ..note = '';
    _changed();
    // When purge is false (tab switch), rows of the last search stay while this one runs; the ones it does not find
    // are asked once more at its end and go only when that gets no answer either (L24): one lost answer does not drop a row.
    final seen = <String>{};
    final rowIndex = <String, int>{
      for (var i = 0; i < lan.rows.length; i++) lan.rows[i].key: i,
    };
    try {
      while (_lanSearchInFlight != null) {
        await _lanSearchInFlight!.catchError((Object _) {});
        if (cancelled()) {
          return;
        }
      }
      rowIndex
        ..clear()
        ..addEntries([for (var i = 0; i < lan.rows.length; i++) MapEntry(lan.rows[i].key, i)]);
      // each server shows as soon as it answers; the end result settles the rows
      void put(ServerRecord found) {
        if (cancelled()) {
          return;
        }
        // a Doom carrier's answer shows under Doom or Doom II (03 rule 20a)
        final name = shownGameName(catalog, found.game, found.map, iwad: found.raw?['iwad'] ?? '');
        final f = name == found.game ? found : found.copyWith(game: name);
        final key = rowKey(f.host, f.port);
        seen.add(key);
        final idx = rowIndex[key];
        if (idx != null && idx < lan.rows.length && lan.rows[idx].key == key) {
          lan.rows[idx].answer(f, at: now(), mono: _mono());
        } else {
          rowIndex[key] = lan.rows.length;
          final row = ListRow(f, query: queryOf(_families, catalog, f), no: lan.rows.length)
            ..answeredAt = now()
            ..answeredMono = _mono();
          if (f.pingMs > 0) {
            row.pings.add(f.pingMs);
          }
          lan.rows.add(row);
        }
        lan.bump();
        _changed();
      }

      // every step reads ServersModel.lanScanStatus: the core's step texts are not shown
      final gate = Completer<void>();
      _lanSearchInFlight = gate.future;
      final List<ServerRecord> found;
      try {
        found = await net.lanSearch(
          games,
          found: put,
          cancelled: cancelled,
          includePingSweep: includePingSweep,
          forcePingSweep: forcePingSweep,
        );
      } finally {
        if (identical(_lanSearchInFlight, gate.future)) {
          _lanSearchInFlight = null;
        }
        if (!gate.isCompleted) {
          gate.complete();
        }
      }
      if (cancelled()) {
        return;
      }
      for (final f in found) {
        final key = rowKey(f.host, f.port);
        if (!rowIndex.containsKey(key)) {
          put(f);
        }
        seen.add(key);
      }
      final missed = [for (final x in lan.rows) if (!seen.contains(x.key)) x];
      final gone = <String>{};
      for (var i = 0; i < missed.length; i += lanRepingParallel) {
        if (cancelled()) {
          return;
        }
        final part = missed.skip(i).take(lanRepingParallel).toList();
        final ok = await Future.wait(part.map((r) => _askEntry(r, cancelled: cancelled)));
        if (cancelled()) {
          return;
        }
        for (var k = 0; k < part.length; k++) {
          if (!ok[k]) {
            gone.add(part[k].key);
          }
        }
      }
      if (cancelled()) {
        return;
      }
      if (gone.isNotEmpty) {
        lan.rows.removeWhere((x) => gone.contains(x.key));
        for (final (i, x) in lan.rows.indexed) {
          x.no = i;
        }
        lan.bump();
      }
      // a chosen game the search did not find falls back to All games
      final (real, mod) = ServersModel.realOf(_game[ServersTab.lan] ?? '');
      if (real.isNotEmpty) {
        final f = ServerFilter()
          ..game = real
          ..mod = mod;
        if (!_lanShown.any((r) => f.match(r.row, catalog))) {
          _game[ServersTab.lan] = '';
          _setting('srv.game.${ServersTab.lan.id}', '');
        }
      }
      _changed();
      final (hosts, servers) = net.lanKnown;
      if (settings.get('lan.knownHosts') != hosts || settings.get('lan.knownServers') != servers) {
        settings
          ..set('lan.knownHosts', hosts)
          ..set('lan.knownServers', servers);
        _save();
      }
      // every row the search found is asked once more alone (L26); the missed ones were just asked
      final again = [for (final x in lan.rows) if (seen.contains(x.key)) x];
      for (var i = 0; i < again.length; i += lanRepingParallel) {
        if (cancelled()) {
          return;
        }
        await Future.wait(again.skip(i).take(lanRepingParallel).map((r) => _askEntry(r, cancelled: cancelled)));
      }
      if (cancelled()) {
        return;
      }
      await _lanRehldsWonFollowUp(lan.rows, cancelled: cancelled);
      if (cancelled()) {
        return;
      }
      final doneMono = _mono();
      _lastLanScanMono = doneMono;
      if (includePingSweep && !net.lanNetworkDown) {
        _lastLanFullSweepMono = doneMono;
        _lastLanFullSweepEpoch = net.lanNetworkEpoch;
      }
      _lanDiscoveryPending = false;
      _lanForcePending = false;
      lan
        ..at = now()
        ..note = lan.rows.isEmpty ? (net.lanNetworkDown ? 'No network here.' : 'No servers found on the LAN.') : '';
    } on Object catch (e) {
      if (cancelled()) {
        return;
      }
      // 05 L24h: the exception's text is no sentence for a user; errors.log has it
      try {
        BoundLog.sink?.call('LAN search failed: $e');
      } on Object {
        // a log that cannot be written never hides the note
      }
      lan.note = 'The LAN search stopped. Search again.';
    } finally {
      if (!_disposed && lan.scanGen == gen) {
        _lanForegroundForced = false;
        lan
          ..scanning = false
          ..status = ''
          ..listed = 0;
        _changed();
        _scheduleLanRediscovery();
      }
    }
  }

  /// Silent background LAN rediscovery pass: never flips [lan.scanning], merges rows in place without purging,
  /// throttles background ICMP ping sweeps to once per 120 s, and serializes with foreground LAN scans.
  @override
  Future<void> _backgroundLanRediscovery() async {
    if (_disposed ||
        !_autoRefreshActive ||
        tab != ServersTab.lan ||
        isViewportRefreshPaused ||
        isTrafficPaused ||
        lan.scanning ||
        _lanBgScanning) {
      return;
    }
    _lanRediscoveryTimer?.cancel();
    _lanRediscoveryTimer = null;
    final games = [
      for (final g in catalog.games)
        if (g.lanPorts.isNotEmpty) g,
    ];
    if (games.isEmpty) {
      return;
    }
    final gen = ++_lanBgGen;
    _lanBgScanning = true;
    bool cancelled() =>
        _disposed ||
        !_autoRefreshActive ||
        _lanBgGen != gen ||
        tab != ServersTab.lan ||
        lan.scanning ||
        isViewportRefreshPaused ||
        isTrafficPaused;

    final monoStart = _mono();
    final forceSweep = _lanForcePending;
    final startEpoch = net.lanNetworkEpoch;
    final usePingSweep = forceSweep ||
        _lastLanFullSweepMono == null ||
        _lastLanFullSweepEpoch != startEpoch ||
        (monoStart - _lastLanFullSweepMono!) >= _ServersModelBase.lanBackgroundFullSweepInterval;

    final rowIndex = <String, int>{};
    final seenViaPut = <String>{};
    final addedRows = <ListRow>[];
    var rowsDirty = false;

    void put(ServerRecord found) {
      if (cancelled()) {
        return;
      }
      final name = shownGameName(catalog, found.game, found.map, iwad: found.raw?['iwad'] ?? '');
      final f = name == found.game ? found : found.copyWith(game: name);
      final key = rowKey(f.host, f.port);
      seenViaPut.add(key);
      final idx = rowIndex[key];
      if (idx != null && idx < lan.rows.length && lan.rows[idx].key == key) {
        lan.rows[idx].answer(f, at: now(), mono: _mono());
      } else {
        rowIndex[key] = lan.rows.length;
        final row = ListRow(f, query: queryOf(_families, catalog, f), no: lan.rows.length)
          ..answeredAt = now()
          ..answeredMono = _mono();
        if (f.pingMs > 0) {
          row.pings.add(f.pingMs);
        }
        lan.rows.add(row);
        addedRows.add(row);
      }
      if (lan.note.isNotEmpty) {
        lan.note = '';
      }
      rowsDirty = true;
      lan.bump();
      _changed();
    }

    try {
      while (_lanSearchInFlight != null) {
        await _lanSearchInFlight!.catchError((Object _) {});
        if (cancelled()) {
          return;
        }
      }
      rowIndex
        ..clear()
        ..addEntries([for (var i = 0; i < lan.rows.length; i++) MapEntry(lan.rows[i].key, i)]);

      final prevFullSweepMono = _lastLanFullSweepMono;
      final prevFullSweepEpoch = _lastLanFullSweepEpoch;
      var stampedAttempt = false;
      if (usePingSweep && !forceSweep && !net.lanNetworkDown) {
        _lastLanFullSweepMono = _mono();
        _lastLanFullSweepEpoch = net.lanNetworkEpoch;
        stampedAttempt = true;
      }

      final gate = Completer<void>();
      _lanSearchInFlight = gate.future;
      final List<ServerRecord> found;
      try {
        found = await net.lanSearch(
          games,
          found: put,
          cancelled: cancelled,
          includePingSweep: usePingSweep,
          forcePingSweep: forceSweep,
        );
      } finally {
        if (identical(_lanSearchInFlight, gate.future)) {
          _lanSearchInFlight = null;
        }
        if (!gate.isCompleted) {
          gate.complete();
        }
      }
      if (cancelled()) {
        return;
      }
      for (final f in found) {
        final name = shownGameName(catalog, f.game, f.map, iwad: f.raw?['iwad'] ?? '');
        final shaped = name == f.game ? f : f.copyWith(game: name);
        final key = rowKey(shaped.host, shaped.port);
        if (!seenViaPut.contains(key)) {
          put(shaped);
        }
      }
      final (hosts, servers) = net.lanKnown;
      if (settings.get('lan.knownHosts') != hosts || settings.get('lan.knownServers') != servers) {
        settings
          ..set('lan.knownHosts', hosts)
          ..set('lan.knownServers', servers);
        _save();
      }
      if (addedRows.isNotEmpty) {
        await _lanRehldsWonFollowUp(addedRows, cancelled: cancelled);
        if (cancelled()) {
          return;
        }
      }
      final doneMono = _mono();
      _lastLanScanMono = doneMono;
      if (usePingSweep) {
        if (net.lanNetworkDown) {
          if (stampedAttempt) {
            _lastLanFullSweepMono = prevFullSweepMono;
            _lastLanFullSweepEpoch = prevFullSweepEpoch;
          }
        } else {
          _lastLanFullSweepMono = doneMono;
          _lastLanFullSweepEpoch = net.lanNetworkEpoch;
        }
      }
      _lanDiscoveryPending = false;
      _lanForcePending = false;
      final nextNote = lan.rows.isEmpty
          ? (net.lanNetworkDown ? 'No network here.' : 'No servers found on the LAN.')
          : '';
      final noteChanged = lan.note != nextNote;
      if (noteChanged) {
        lan.note = nextNote;
      }
      if (rowsDirty || lan.at == null) {
        lan.at = now();
      }
      if (noteChanged) {
        _changed(view: false);
      }
    } on Object catch (e) {
      if (cancelled()) {
        return;
      }
      try {
        BoundLog.sink?.call('LAN background rediscovery failed: $e');
      } on Object {
        // ignore log failures
      }
    } finally {
      if (_lanBgGen == gen) {
        _lanBgScanning = false;
      }
      if (!_disposed && _lanBgGen == gen && !lan.scanning) {
        _scheduleLanRediscovery();
      }
    }
  }

  /// Refresh all (L26): Internet and Lan purge the current list and search again, while Lists and History re-query every entry.
  @override
  Future<void> refreshAll({bool purge = true}) async {
    note = '';
    if (tab == ServersTab.lan) {
      return searchLan(purge: purge, includePingSweep: true, forcePingSweep: purge);
    }
    if (tab != ServersTab.internet) {
      return refreshEntries(all: true);
    }
    final name = ServersModel.realOf(_game[ServersTab.internet] ?? '').$1;
    final d = catalog.byName(name);
    if (d == null) {
      return;
    }
    _pendingCacheSlices.remove(d.name);
    final g = _ensureInternet(d.name);
    if (g.scanning) {
      return;
    }
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;
    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen;
    final scanStartMono = _mono();
    if (DebugLog.enabled) {
      DebugLog.log('scan', 'refreshAll start game=${d.key} purge=$purge');
    }
    // Purge the previous ephemeral master list immediately so the user sees a clean fresh scan.
    final stream = _ScanStream(g);
    if (purge) {
      _multi.remove(ServersTab.internet);
      _anchor.remove(ServersTab.internet);
      g
        ..rows.clear()
        ..leftOut = 0
        ..log = const []
        ..note = ''
        ..sources = const []
        ..bump();
    }
    final sharedCarrier = d.family.isEmpty && askedAs(catalog, d).length > 1;
    g
      ..scanning = true
      ..quickScanning = false
      ..status = 'Asking the master servers'
      ..asked = 0
      ..answered = 0
      ..listed = 0
      ..probeTarget = 0
      ..sharedCarrierScan = sharedCarrier
      .._stream = stream;
    net.clearMasters();
    _changed();
    if (net.bans != null) {
      final banRefresh = net.refreshRemoteBanlist().then((changed) {
        if (changed && !_disposed) {
          rejudgeInternet();
        }
      }).catchError((Object _) {});
      if (d.onlineSource.contains('valve:')) {
        await banRefresh.timeout(const Duration(milliseconds: 1200), onTimeout: () {});
        if (cancelled()) {
          if (!_disposed && g.scanGen == gen) {
            g
              ..scanning = false
              ..status = ''
              ..listed = 0
              ..probeTarget = 0
              ..sharedCarrierScan = false;
            _changed();
          }
          return;
        }
      } else {
        unawaited(banRefresh);
      }
    }
    if (hasFeedUrl() &&
        _eligibleForNonSteamFeed(d) &&
        !sourcesOff(d.name).contains('rehlsw master')) {
      final feedRefresh = net.refreshFeedIndex().catchError((Object _) => false);
      await feedRefresh.timeout(const Duration(milliseconds: 1200), onTimeout: () => false);
      if (cancelled()) {
        if (!_disposed && g.scanGen == gen) {
          g
            ..scanning = false
            ..status = ''
            ..listed = 0
            ..probeTarget = 0
            ..sharedCarrierScan = false;
          _changed();
        }
        return;
      }
    }
    final probeHost = _activeGeoProbeFilter(d);
    final probeTargetKeys = <String>{};
    var seenMegaFeed = false;
    var megaFeedPop = 0;
    var megaFeedEmpty = 0;
    Future<List<ServerRecord>>? later;
    List<Seen> playerSnaps = const [];
    Map<String, int> steamPlayers = const {};
    var feedUsed = false;
    try {
      final r = await net.scan(
        d,
        off: sourcesOff(d.name),
        dropFakes: false,
        probeHost: probeHost,
        cancelled: cancelled,
        status: (s) {
          if (cancelled()) {
            return;
          }
          g.status = s;
          progressTick.value++;
        },
        progress: _progress(g, cancelled),
        listed: (rows) {
          if (cancelled()) {
            return;
          }
          final bans = net.bans;
          final checkFarms = !isDoomList(d.name);
          final isMegaBatch = d.onlineSource.contains('valve:') &&
              rows.length > megaFeedRowThreshold &&
              !hasSteamKey() &&
              hasFeedUrl();
          if (isMegaBatch || seenMegaFeed || probeHost != null) {
            if (isMegaBatch) {
              seenMegaFeed = true;
            }
            for (final f in rows) {
              if (probeHost != null && !probeHost(f.host)) {
                continue;
              }
              final allowed = bans?.isAllowed(f.host, f.port) == true;
              if (!allowed &&
                  bans != null &&
                  bans.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) != null) {
                continue;
              }
              if (!allowed && checkFarms) {
                final fv = mirrors.farms.of(f.host, gameKey: d.key);
                if (fv != null && fv.isNotEmpty) {
                  continue;
                }
              }
              final epKey = f.invite.isEmpty
                  ? '${f.host.toLowerCase()}:${f.queryPort > 0 ? f.queryPort : f.port}'
                  : f.invite;
              if (!probeTargetKeys.add(epKey)) {
                continue;
              }
              if (isMegaBatch) {
                if (f.players > 0) {
                  megaFeedPop++;
                } else {
                  megaFeedEmpty++;
                }
              } else if (seenMegaFeed) {
                // Community extras added after a mega-feed batch are probed without the empty cap.
                megaFeedPop++;
              }
            }
            g.probeTarget = seenMegaFeed
                ? megaFeedPop + math.min(megaFeedEmpty, megaFeedEmptyProbeCap)
                : probeTargetKeys.length;
          }
          _streamQueue(stream, listed: rows);
        },
        found: (f) {
          if (cancelled()) {
            return;
          }
          _streamQueue(stream, found: f);
        },
        sources: (s) {
          if (cancelled()) {
            return;
          }
          g.sources = s;
          if (sharedCarrier) {
            var carrierTotal = 0;
            for (final src in s) {
              if (src.count > 0) {
                carrierTotal += src.count;
              }
            }
            if (carrierTotal > g.probeTarget) {
              g.probeTarget = carrierTotal;
            }
          }
          progressTick.value++;
        },
      );
      if (cancelled()) {
        return;
      }
      final end = ServersModel.endMicros == null ? null : (Stopwatch()..start());
      void mark(String phase) {
        if (end != null) {
          ServersModel.endMicros![phase] = (ServersModel.endMicros![phase] ?? 0) + end.elapsedMicroseconds;
          end.reset();
        }
      }

      _streamFlush(stream, notify: false);
      mark('flush');
      // the result settles the rows: they keep their objects (selection, scroll)
      final q = _families;
      final fam = q.of(d);
      final at = now();
      final monoAt = _mono();
      final feedStamp = net.feedSnapshotUpdated(d);
      final feedMono = _feedMonoFor(g, feedStamp, monoAt);
      final Map<String, ListRow> byKey;
      final Map<String, ListRow> byQuery;
      if (stream.byKey != null &&
          stream.indexed == g.rows.length &&
          (g.rows.isEmpty || identical(g.rows.last, stream.last))) {
        byKey = stream.byKey!;
        byQuery = stream.byQuery!;
      } else {
        byKey = <String, ListRow>{};
        byQuery = <String, ListRow>{};
        for (var i = 0; i < g.rows.length; i++) {
          final x = g.rows[i];
          byKey[x.key] = x;
          if (x.rec.invite.isEmpty && (x.query.port != x.rec.port || x.query.host != x.rec.host)) {
            byQuery[rowKey(x.query.host, x.query.port)] = x;
          }
        }
      }
      final keep = <ListRow>[];
      final keptRows = Set<ListRow>.identity();
      final keptKeys = <String>{};
      var reusedCount = 0;
      final rRows = r.rows;
      final unprobed = r.unprobedKeys;
      final gRows = g.rows;
      final gLen = gRows.length;
      final udpProbed = hostHasQueries && _hasUdpCarrier(d) && g.asked > 0;
      final hasDirectHttps = d.onlineSource.contains('w3d:') ||
          d.onlineSource.contains('crymp') ||
          d.onlineSource.contains('ddnet') ||
          d.onlineSource.contains('t2m') ||
          d.onlineSource.contains('swat4') ||
          d.onlineSource.contains('bflist') ||
          d.onlineSource.contains('iw4x');
      for (var i = 0; i < rRows.length; i++) {
        final rawF = rRows[i];
        final f = d.key == 'wardogs' ? _mergeWardogsCachedDetail(rawF) : rawF;
        final isUnprobed = unprobed.isNotEmpty && f.invite.isEmpty && unprobed.contains(rowKey(f.host, f.port));
        ListRow? old;
        if (i < gLen) {
          final cand = gRows[i];
          final cr = cand.rec;
          if (f.invite.isEmpty
              ? (cr.invite.isEmpty && cr.port == f.port && cr.host == f.host)
              : cr.invite == f.invite) {
            old = cand;
          }
        }
        if (old == null) {
          if (f.invite.isEmpty && f.queryPort > 0 && f.queryPort != f.port) {
            final qk = rowKey(f.host, f.queryPort);
            old = (byQuery.isEmpty ? null : byQuery[qk]) ?? byKey[qk];
          }
          if (old == null) {
            final k = recKey(f);
            old = byKey[k] ?? (f.invite.isEmpty && byQuery.isNotEmpty ? byQuery[k] : null);
          }
        }
        if (old == null) {
          final silentNew = udpProbed && !isUnprobed && f.invite.isEmpty && f.pingMs <= 0 && !hasDirectHttps;
          final row = ListRow(
            f,
            query: queryOfFor(d, fam, f),
            no: keep.length,
            asked: f.max > 0 || f.name.isNotEmpty || !silentNew,
            online: !silentNew,
            feedExtraBotsMono: f.pingMs == 0 ? feedMono : null,
            feedSnapshotStamp: f.pingMs == 0 ? feedStamp : null,
            feedGen: g._feedGen,
            monoClock: _mono,
          );
          if (!keptKeys.add(row.key)) {
            continue;
          }
          syncSessionVerdictToRow(row);
          if (row.hasTrackableVerdictExpiry) {
            trackVerdictExpiryRow(row);
          }
          if (f.pingMs > 0) {
            row.pings.add(f.pingMs);
          }
          if (silentNew) {
            row
              ..consecutiveSilent = 1
              ..askedAt = at
              ..askedMono = monoAt;
          } else if (!isUnprobed) {
            row
              ..answeredAt = at
              ..answeredMono = monoAt;
          }
          keep.add(row);
          keptRows.add(row);
          continue;
        }
        if (!keptRows.add(old)) {
          continue;
        }
        reusedCount++;
        if (!stream.answeredRows.contains(old)) {
          if (isUnprobed) {
            old
              ..rec = f
              ..asked = f.max > 0 || f.name.isNotEmpty
              ..online = true
              ..pending = false
              ..askedAt = null
              ..askedMono = null
              ..answeredAt = null
              ..answeredMono = null;
            if (f.pingMs == 0) {
              old.seedFeedExtraBots(f, feedMono, snapshotStamp: feedStamp, feedGen: g._feedGen);
            }
            syncSessionVerdictToRow(old);
            if (old.hasTrackableVerdictExpiry) {
              trackVerdictExpiryRow(old);
            }
          } else if (udpProbed && f.invite.isEmpty && f.pingMs <= 0 && stream.seenRows.contains(old)) {
            old.rec = f;
            old.asked = f.max > 0 || f.name.isNotEmpty;
            old.seedFeedExtraBots(f, feedMono, snapshotStamp: feedStamp, feedGen: g._feedGen);
            syncSessionVerdictToRow(old);
            if (old.hasTrackableVerdictExpiry) {
              trackVerdictExpiryRow(old);
            }
            old.silent(at: at, mono: monoAt);
          } else {
            final targetKey = f.invite.isEmpty && f.port > 0 && f.port != old.rec.port ? rowKey(f.host, f.port) : '';
            final owner = targetKey.isEmpty ? null : byKey[targetKey];
            final canRebind = targetKey.isEmpty ||
                (!keptKeys.contains(targetKey) && (owner == null || identical(owner, old)));
            old.answer(
              f,
              at: at,
              mono: monoAt,
              allowPortRebind: canRebind,
              feedExtraBotsMono: f.pingMs == 0 ? feedMono : null,
              feedSnapshotStamp: f.pingMs == 0 ? feedStamp : null,
              feedGen: g._feedGen,
            );
            syncSessionVerdictToRow(old);
            if (old.hasTrackableVerdictExpiry) {
              trackVerdictExpiryRow(old);
            }
          }
        }
        if (keptKeys.add(old.key)) {
          old.no = keep.length;
          keep.add(old);
        }
      }
      // A listed server that never answered stays as a "no answer" row after the answered ones (05 L0): a list that
      // filled up never falls to a few rows. A row that answered but is not in the result was left out
      // (fake, wrong game) and goes. Hide unresponsive hides the silent rows. A row asked directly during the scan (a link,
      // 07 J11) keeps its own answer. Shared-carrier games (e.g. Doom / Doom II) drop unanswered pending rows because an
      // unanswered server cannot be attributed to one game.
      if (reusedCount < gLen) {
        for (var i = 0; i < gLen; i++) {
          final x = gRows[i];
          final direct = stream.directRows.contains(x);
          if (!keptRows.contains(x) && (direct || (!stream.answeredRows.contains(x) && !(sharedCarrier && x.pending)))) {
            if (!keptKeys.add(x.key)) {
              continue;
            }
            if (!direct) {
              x.silent(at: at, mono: monoAt);
            }
            x.no = keep.length;
            keep.add(x);
            keptRows.add(x);
          }
        }
      }
      g.rows
        ..clear()
        ..addAll(keep);
      mark('settle');
      final mirrorNow = mirrors.clock.nowMs();
      for (var i = 0; i < g.rows.length; i++) {
        final x = g.rows[i];
        if (!x.online || (x.answeredAt != at && !stream.answeredRows.contains(x))) {
          continue;
        }
        final rec = x.rec;
        if (rec.invite.isEmpty) {
          mirrors.noteKey(x.key, rec.name, rec.map, mirrorNow);
        } else {
          mirrors.note(rec.host, rec.port, rec.name, rec.map);
        }
      }
      mark('mirrors');
      judgeRows(g.rows, d.name, mirrors, bans: net.bans, gameKey: d.key, family: d.family);
      g.bump();
      mark('fakes');
      g
        ..leftOut = r.leftOut
        ..log = r.fakeLog
        ..note = r.note
        ..sources = r.sources
        ..incomplete = false
        ..at = now();
      scheduleSaveCache(game: d.name, dirtyRows: g.rows.length);
      mark('cache');
      later = r.later;
      playerSnaps = r.playerSnaps;
      steamPlayers = r.steamPlayers;
      feedUsed = r.feedUsed;
      if (DebugLog.enabled) {
        var answeredCount = 0;
        for (var i = 0; i < g.rows.length; i++) {
          if (g.rows[i].online) answeredCount++;
        }
        final silentCount = g.rows.length - answeredCount;
        final elapsedMs = (_mono() - scanStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'refreshAll done game=${d.key} listed=${g.rows.length} answered=$answeredCount silent=$silentCount elapsed=${elapsedMs}ms',
        );
      }
      // 05 L24c: once, a Steam game scanned without a local Steam Web API key and with static feed disabled
      if (d.onlineSource.startsWith('valve:') &&
          !settings.getBool('hint.steamKey', false) &&
          !hasSteamKey() &&
          !hasFeedUrl() &&
          g.rows.isNotEmpty) {
        _setting('hint.steamKey', '1');
        steamKeyHint = (d.key, g.rows.length);
      }
    } on Object catch (e) {
      if (cancelled()) {
        return;
      }
      // 05 L26a: the exception's text is no sentence for a user; errors.log has it
      try {
        BoundLog.sink?.call('Scan of ${d.name} failed: $e');
      } on Object {
        // a log that cannot be written never hides the note
      }
      g.note = 'The scan stopped. Refresh to try again.';
      // as Stop refresh: no row stays waiting for an answer that will not come
      _streamFlush(stream, notify: false);
      final stopAt = now();
      final stopMono = _mono();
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
      g
        ..incomplete = true
        ..bump();
      if (DebugLog.enabled) {
        var answeredCount = 0;
        for (var i = 0; i < g.rows.length; i++) {
          if (g.rows[i].online) answeredCount++;
        }
        final silentCount = g.rows.length - answeredCount;
        final elapsedMs = (_mono() - scanStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'refreshAll done game=${d.key} listed=${g.rows.length} answered=$answeredCount silent=$silentCount elapsed=${elapsedMs}ms error=$e',
        );
      }
    } finally {
      stream.timer?.cancel();
      if (identical(g._stream, stream)) {
        g._stream = null;
      }
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..quickScanning = false
          ..status = ''
          ..listed = 0
          ..probeTarget = 0
          ..sharedCarrierScan = false
          ..sources = [for (final s in g.sources) if (s.provider != 'querying') s];
        _evictOldInternetLists();
        _changed();
        if (ServersModel.endMicros != null) {
          // the view and counts the microtask makes before the next frame, timed here
          final sw = Stopwatch()..start();
          counts;
          ServersModel.endMicros!['view'] = (ServersModel.endMicros!['view'] ?? 0) + sw.elapsedMicroseconds;
        }
      }
    }
    if (cancelled()) {
      return;
    }
    // 02 rule 11: the follow ups run after the scan ended (04 F7 mirrors, F9 player list counts)
    final scanAt = g.at;
    if (later != null) {
      await _followUpsOf(g, d.name, later, scanAt);
    }
    // 04 P2-P6: local client observer runs asynchronously in the background after follow-ups settle.
    // When the R2 static feed delivered the list, run selectively for playerSnaps and bounded populated
    // farm-suspect CS2/CS:S ports.
    bool observerCancelled() =>
        _disposed ||
        g.scanning ||
        g.scanGen != gen ||
        !identical(g.at, scanAt) ||
        !identical(_internet[d.name], g) ||
        tab != ServersTab.internet ||
        ServersModel.realOf(game).$1 != d.name;
    if (!observerCancelled() && d.family == 'goldsrc' && g.rows.length >= 2) {
      final sourceCsFarmRows = feedUsed ? _sourceCsFarmObserverRows(g.rows, d) : const <ServerRecord>[];
      if (!feedUsed || playerSnaps.isNotEmpty || sourceCsFarmRows.isNotEmpty) {
        final List<ServerRecord> obsRows;
        if (feedUsed) {
          final included = <String>{for (final f in sourceCsFarmRows) rowKey(f.host, f.port)};
          final snapKeys = <String>{for (final s in playerSnaps) rowKey(s.host, s.port)};
          obsRows = <ServerRecord>[
            ...sourceCsFarmRows,
            for (final x in g.rows)
              if (snapKeys.contains(x.key) && included.add(x.key)) x.rec.copyWith(players: 0, max: 0, pingMs: 0),
          ];
        } else {
          obsRows = <ServerRecord>[for (final x in g.rows) x.rec];
        }
        unawaited(
          net
              .observe(
                obsRows,
                game: d.key,
                playerSnaps: playerSnaps,
                steamPlayers: steamPlayers,
                cancelled: observerCancelled,
                onUpdated: () {
                  if (observerCancelled()) {
                    return;
                  }
                  judgeRows(g.rows, d.name, mirrors, bans: net.bans, gameKey: d.key, family: d.family);
                  g.bump();
                  _changed();
                },
              )
              .catchError((Object _) => null),
        );
      }
    }
  }

  /// Stops an active refresh/scan on the current tab immediately, keeping rows received so far.
  @override
  void stopRefresh() => _stopRefresh(rearmLan: true);

  @override
  void _stopRefresh({bool rearmLan = true}) {
    if (tab == ServersTab.internet) {
      final g = internetList;
      if (g == null || !g.scanning) {
        return;
      }
      g.scanGen++;
      final s = g._stream;
      g._stream = null;
      if (s != null) {
        _streamFlush(s, notify: false);
      }
      final stopAt = now();
      final stopMono = _mono();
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
        final gameDef = catalog.byName(g.game);
        final key = gameDef?.key ?? '';
        judgeRows(g.rows, g.game, mirrors, bans: net.bans, gameKey: key, family: gameDef?.family ?? '', persistFarms: false);
        g.at = now();
      }
      g
        ..scanning = false
        ..quickScanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..sharedCarrierScan = false
        ..sources = [for (final s in g.sources) if (s.provider != 'querying') s]
        ..bump();
      _wakeWardogsWaiters();
      _changed();
      return;
    }
    if (tab == ServersTab.lan) {
      _cancelLanRediscovery(markPending: false);
      if (!lan.scanning) {
        if (rearmLan) {
          _scheduleLanRediscovery();
        }
        return;
      }
      lan.scanGen++;
      _lanForegroundForced = false;
      for (final r in lan.rows) {
        r.pending = false;
      }
      if (lan.rows.isNotEmpty) {
        lan.at = now();
      }
      lan
        ..scanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..bump();
      _changed();
      if (rearmLan) {
        _scheduleLanRediscovery();
      }
      return;
    }
    final run = _entryRuns[_entryKey(tab)];
    if (run == null || !run.running) {
      return;
    }
    run.running = false;
    for (final r in run.pending) {
      r.pending = false;
    }
    _wakeWardogsWaiters();
    _changed();
  }

  /// Queries reHLDSWON rules for up to 64 GoldSrc LAN rows so base version and crossplay status appear immediately.
  Future<void> _lanRehldsWonFollowUp(List<ListRow> rows, {required bool Function() cancelled}) async {
    const maxRows = 64;
    const maxParallel = 8;
    const timeoutMs = 500;
    final candidates = <ListRow>[
      for (final r in rows)
        if (catalog.byName(r.rec.game)?.family == 'goldsrc') r,
    ].take(maxRows).toList();
    if (candidates.isEmpty) {
      return;
    }
    var next = 0;
    var dirty = false;
    Future<void> worker() async {
      while (!cancelled()) {
        final i = next++;
        if (i >= candidates.length) {
          return;
        }
        final r = candidates[i];
        final f = r.rec;
        final port = f.queryPort > 0 ? f.queryPort : f.port;
        try {
          final rw = await net.rehldsWonInfo(
            f.host,
            port,
            tryA2s: f.proto == 48 || f.proto == 0,
            serverProto: f.proto,
            timeoutMs: timeoutMs,
          );
          if (cancelled()) {
            return;
          }
          if (rw != null && rw.isNotEmpty) {
            final cur = r.rec;
            final recovered = cur.proto == 0 ? recoverRehldsWonProto(rw) : 0;
            r.rec = cur.copyWith(
              proto: recovered > 0 ? recovered : cur.proto,
              version: markRehldsWonVersion(recovered > 0 ? catalog.goldVersion(recovered) : cur.version),
              rehldsWon: rw,
            );
            dirty = true;
          }
        } on Object {
          // unanswered rules probe leaves the row as is
        }
      }
    }

    final workers = candidates.length < maxParallel ? candidates.length : maxParallel;
    await Future.wait(<Future<void>>[for (var w = 0; w < workers; w++) worker()]);
    if (dirty && !cancelled()) {
      lan.bump();
      _changed();
    }
  }

  /// Applies the follow ups of the scan that ended at [at]; a newer scan of the game drops them.
  Future<void> _followUpsOf(GameList g, String game, Future<List<ServerRecord>> later, DateTime? at) async {
    final List<ServerRecord> got;
    try {
      got = await later;
    } on Object {
      return;
    }
    if (_disposed || g.scanning || !identical(g.at, at) || !identical(_internet[game], g)) {
      return;
    }
    var changed = false;
    final byKey = {for (final x in g.rows) x.key: x};
    for (final f in got) {
      final x = byKey[rowKey(f.host, f.port)];
      if (x == null) {
        continue;
      }
      final sameForListed = f.listed >= 0 &&
          f.players == x.rec.players &&
          (f.map.isEmpty || x.rec.map.isEmpty || f.map == x.rec.map);
      final nextListed = sameForListed ? f.listed : x.rec.listed;
      final nextProto = x.rec.proto == 0 && f.proto > 0 ? f.proto : x.rec.proto;
      final nextVersion = f.version.isNotEmpty && (isRehldsWonVersion(f.version) || x.rec.version.isEmpty) ? f.version : x.rec.version;
      final nextWon = f.rehldsWon ?? x.rec.rehldsWon;
      if (nextListed != x.rec.listed || nextProto != x.rec.proto || nextVersion != x.rec.version || nextWon != x.rec.rehldsWon) {
        x.rec = x.rec.copyWith(listed: nextListed, proto: nextProto, version: nextVersion, rehldsWon: nextWon);
        changed = true;
      }
    }
    final gameDef = catalog.byName(game);
    final key = gameDef?.key ?? '';
    final prevFakes = List<String?>.generate(g.rows.length, (i) => g.rows[i].fake, growable: false);
    judgeRows(g.rows, game, mirrors, bans: net.bans, gameKey: key, family: gameDef?.family ?? '');
    if (!changed) {
      for (var i = 0; i < g.rows.length; i++) {
        if (g.rows[i].fake != prevFakes[i]) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) {
      return;
    }
    g.bump();
    _changed();
  }

  static Duration _streamFlushInterval(int rowCount) =>
      rowCount > ServersModel.streamFlushLargeThreshold ? ServersModel.streamFlushLargeEvery : ServersModel.streamFlushEvery;

  /// 05 L0: an event of a streaming scan; rows coalesce at 250 ms initially, stretching to 500 ms past 5,000 rows.
  void _streamQueue(_ScanStream s, {List<ServerRecord>? listed, ServerRecord? found}) {
    if (listed != null) {
      s.listedRows.addAll(listed);
    }
    if (found != null) {
      s.foundRows.add(found);
    }
    s.timer ??= Timer(_streamFlushInterval(s.list.rows.length), () {
      s.timer = null;
      _streamFlush(s);
    });
  }


  /// Check runs (`--show=perf-stream`): the time of each stream flush in microseconds; null: not measured.

  /// Checks: microseconds of each step at the end of a scan (flush, settle, mirrors, fakes, cache); null: not measured.

  static const Duration _fullJudgeEvery = Duration(seconds: 4);
  static const Duration _fullJudgeLargeEvery = Duration(seconds: 9);
  static const int _largeListThreshold = 10000;
  static const int _immediateFullJudgeMaxRows = 2000;
  static const Set<String> _sourceCsFarmObsGames = <String>{'counterstrike2', 'cs_source'};
  static final Expando<int> _streamFarmsLen = Expando<int>();
  static final Expando<bool> _streamJudgedListed = Expando<bool>();

  List<ServerRecord> _sourceCsFarmObserverRows(List<ListRow> rows, GameDef d) {
    if (!_sourceCsFarmObsGames.contains(d.key)) {
      return const <ServerRecord>[];
    }
    final suspects = farmSuspects([for (final x in rows) x.fakeItem(family: d.family)]);
    if (suspects.isEmpty) {
      return const <ServerRecord>[];
    }
    final bans = net.bans;
    final byHost = <String, List<ServerRecord>>{};
    for (var i = 0; i < rows.length; i++) {
      final x = rows[i];
      final rec = x.rec;
      if (!x.online || rec.pingMs <= 0 || rec.tv || rec.players < farmObsMinPlayers) {
        continue;
      }
      final h = rec.host.toLowerCase();
      if (!suspects.contains(h)) {
        continue;
      }
      if (bans != null &&
          (bans.isAllowed(rec.host, rec.port) ||
              bans.isBanned(rec.host, rec.port, game: d.key, gamedir: rec.folder, appId: rec.appId))) {
        continue;
      }
      (byHost[h] ??= <ServerRecord>[]).add(rec);
    }
    if (byHost.isEmpty) {
      return const <ServerRecord>[];
    }
    final out = <ServerRecord>[];
    var ipCount = 0;
    for (final list in byHost.values) {
      if (ipCount >= clientObsMaxFarmIps) {
        break;
      }
      list.sort((a, b) => a.port.compareTo(b.port));
      final step = list.length > clientObsMaxFarmPortsPerIp ? list.length ~/ clientObsMaxFarmPortsPerIp : 1;
      var taken = 0;
      for (var j = 0; j < list.length && taken < clientObsMaxFarmPortsPerIp; j += step) {
        out.add(list[j]);
        taken++;
      }
      ipCount++;
    }
    return out;
  }

  String? _judgeStreamRow(
    ListRow r, {
    required String gameKey,
    required String family,
    required BanList? bans,
    required bool checkFarms,
  }) {
    final rec = r.rec;
    if (bans != null && bans.isAllowed(rec.host, rec.port)) {
      return null;
    }
    final farmVerdict = checkFarms ? mirrors.farms.of(rec.host, gameKey: gameKey) : null;
    final protectedTenant = farmVerdict != null && isProtectedSharedIpTenant(rec, farmVerdict);
    String? nextFake = bans?.why(rec.host, rec.port, game: gameKey, gamedir: rec.folder, appId: rec.appId);
    if (nextFake == null && farmVerdict != null && farmVerdict.isNotEmpty && !protectedTenant) {
      nextFake = 'farm ($farmVerdict)';
    }
    if (nextFake == null && (r.asked || !r.pending)) {
      nextFake = judgeSingleFake(r.fakeItem(family: family), mirrors: mirrors);
    }
    if (nextFake == null && playersNotBelievable(rec.players, rec.listed)) {
      nextFake = 'claims ${rec.players} players, player list has ${rec.listed}';
    }
    nextFake ??= r.liveFakeReason;
    if (nextFake == null && r.fake != null) {
      final clearedTenant = r.fake!.startsWith('farm') && protectedTenant;
      if (!clearedTenant) {
        // Preserve existing cluster/farm verdict between periodic full passes.
        nextFake = r.fake;
      }
    }
    return nextFake;
  }

  /// Applies newly recorded [mirrors.farms] verdicts to the active scanning Internet list immediately.
  /// Can be wired directly to an `onFarmsUpdated` callback from `sampleFarms`.
  void onFarmsUpdated([GameList? target]) {
    if (_disposed) {
      return;
    }
    final g = target ?? internetList;
    if (g == null || !g.scanning || g.rows.isEmpty || isDoomList(g.game)) {
      return;
    }
    final d = catalog.byName(g.game);
    final key = d?.key ?? '';
    final family = d?.family ?? '';
    final bans = net.bans;
    final flipped = <ListRow>[];
    for (var i = 0; i < g.rows.length; i++) {
      final r = g.rows[i];
      final nextFake = _judgeStreamRow(r, gameKey: key, family: family, bans: bans, checkFarms: true);
      if (r.fake != nextFake) {
        r.fake = nextFake;
        flipped.add(r);
      }
    }
    if (g._stream != null) {
      _streamFarmsLen[g._stream!] = mirrors.farms.length;
    }
    if (flipped.isEmpty) {
      return;
    }
    g.bump();
    if (tab == ServersTab.internet && identical(internetList, g)) {
      _rowsChanged(flipped);
    } else {
      rowsTick.value++;
    }
  }

  void _streamFlush(_ScanStream s, {bool notify = true}) {
    s.timer?.cancel();
    s.timer = null;
    if (_disposed || (s.listedRows.isEmpty && s.foundRows.isEmpty)) {
      return;
    }
    final hadListed = s.listedRows.isNotEmpty;
    final hadFound = s.foundRows.isNotEmpty;
    final sw = ServersModel.flushMicros == null ? null : (Stopwatch()..start());
    final List<ListRow> changed;
    var fakeFlipped = false;
    try {
      changed = _streamApply(s);
      final farmsLen = mirrors.farms.length;
      final prevFarmsLen = _streamFarmsLen[s] ?? -1;
      final farmsGrew = prevFarmsLen >= 0 && farmsLen != prevFarmsLen;
      _streamFarmsLen[s] = farmsLen;
      if (notify && (hadFound || hadListed || farmsGrew) && s.list.rows.isNotEmpty) {
        final g = s.list;
        final gameDef = catalog.byName(g.game);
        final key = gameDef?.key ?? '';
        final family = gameDef?.family ?? '';
        final bans = net.bans;
        final checkFarms = !isDoomList(g.game);
        var hadListedMeta = false;
        // O(batch) incremental judging for both pending feed rows and newly answered rows.
        for (var i = 0; i < changed.length; i++) {
          final r = changed[i];
          if (hadListed && r.pending && r.asked) {
            hadListedMeta = true;
          }
          final nextFake = _judgeStreamRow(r, gameKey: key, family: family, bans: bans, checkFarms: checkFarms);
          if (r.fake != nextFake) {
            r.fake = nextFake;
            fakeFlipped = true;
          }
        }
        // When sampleFarms records new farm verdicts mid-scan, propagate them across all existing rows immediately.
        if (farmsGrew && checkFarms) {
          for (var i = 0; i < g.rows.length; i++) {
            final r = g.rows[i];
            final nextFake = _judgeStreamRow(r, gameKey: key, family: family, bans: bans, checkFarms: true);
            if (r.fake != nextFake) {
              r.fake = nextFake;
              fakeFlipped = true;
              changed.add(r);
            }
          }
        }
        // Periodic full judgeRows across all rows with metadata (not only answered rows), capped to 9 s on > 10k lists.
        final nowMono = _mono();
        final cadence = g.rows.length > _largeListThreshold ? _fullJudgeLargeEvery : _fullJudgeEvery;
        final initialFeedMeta = hadListedMeta && _streamJudgedListed[s] != true;
        final runFull = initialFeedMeta ||
            (s.lastFullJudge == null
                ? g.rows.length <= _immediateFullJudgeMaxRows
                : nowMono - s.lastFullJudge! >= cadence);
        s.lastFullJudge ??= nowMono;
        if (runFull) {
          if (initialFeedMeta) {
            _streamJudgedListed[s] = true;
          }
          s.lastFullJudge = nowMono;
          final withMeta = <ListRow>[
            for (var i = 0; i < g.rows.length; i++)
              if (g.rows[i].asked || !g.rows[i].pending) g.rows[i],
          ];
          if (withMeta.isNotEmpty) {
            final before = [for (var i = 0; i < withMeta.length; i++) withMeta[i].fake];
            judgeRows(withMeta, g.game, mirrors, bans: bans, gameKey: key, family: family, persistFarms: false);
            for (var i = 0; i < withMeta.length; i++) {
              if (withMeta[i].fake != before[i]) {
                fakeFlipped = true;
                changed.add(withMeta[i]);
              }
            }
          }
        }
        if (fakeFlipped) {
          g.bump();
        }
      }
    } finally {
      if (sw != null) {
        ServersModel.flushMicros!.add(sw.elapsedMicroseconds);
      }
    }
    if (notify) {
      if (tab == ServersTab.internet && identical(internetList, s.list)) {
        _rowsChanged(changed);
      } else {
        // a list not shown (another tab or game): its count and progress only
        rowsTick.value++;
      }
      // the sorted view and the counts now, between frames: the next frame only draws (L0, 4 ms a frame)
      final sw2 = ServersModel.flushMicros == null ? null : (Stopwatch()..start());
      counts;
      if (sw2 != null) {
        ServersModel.flushMicros!.add(sw2.elapsedMicroseconds);
      }
    }
  }

  Duration _feedMonoFor(GameList g, DateTime? feedStamp, Duration monoAt) {
    if (feedStamp == null) {
      if (g._feedGen == 0) {
        g._feedGen = ++_nextFeedGen;
      }
      return monoAt;
    }
    if (g._feedSnapshotStamp != null && !feedStamp.isAfter(g._feedSnapshotStamp!) && g._feedSnapshotMono != null) {
      return g._feedSnapshotMono!;
    }
    g._feedSnapshotStamp = feedStamp;
    g._feedSnapshotMono = monoAt;
    g._feedGen = ++_nextFeedGen;
    return monoAt;
  }

  /// The queued rows into the list; gives the rows that changed or came. The address index lives as long as the scan and
  /// is made again only when someone else changed the list.
  List<ListRow> _streamApply(_ScanStream s) {
    final g = s.list;
    final q = _families;
    final d = catalog.byName(g.game);
    final fam = q.of(d);
    final at = now();
    final monoAt = _mono();
    final feedStamp = d == null ? null : net.feedSnapshotUpdated(d);
    final feedMono = _feedMonoFor(g, feedStamp, monoAt);
    if (s.byKey == null || s.indexed != g.rows.length || (g.rows.isNotEmpty && !identical(g.rows.last, s.last))) {
      final bk = <String, ListRow>{};
      final bq = <String, ListRow>{};
      for (var i = 0; i < g.rows.length; i++) {
        final x = g.rows[i];
        bk[x.key] = x;
        if (x.rec.invite.isEmpty && (x.query.port != x.rec.port || x.query.host != x.rec.host)) {
          bq[rowKey(x.query.host, x.query.port)] = x;
        }
      }
      s
        ..byKey = bk
        ..byQuery = bq;
      ServersModel.viewWork += g.rows.length;
    }
    final byKey = s.byKey!, byQuery = s.byQuery!;
    final changed = <ListRow>[];
    // rule 23a: an invite only row is found by its code, never by an address
    ListRow? findListed(ServerRecord f) {
      final k = recKey(f);
      final hit = byKey[k];
      if (hit != null || f.invite.isNotEmpty) {
        return hit;
      }
      if (f.queryPort > 0 && f.queryPort != f.port) {
        final qk = rowKey(f.host, f.queryPort);
        return byKey[qk] ?? (byQuery.isEmpty ? null : byQuery[qk]);
      }
      return byQuery.isEmpty ? null : byQuery[k];
    }

    ListRow? findFound(ServerRecord f) {
      if (f.invite.isNotEmpty) {
        return byKey[f.invite];
      }
      if (f.queryPort > 0 && f.queryPort != f.port) {
        final qk = rowKey(f.host, f.queryPort);
        final byQ = (byQuery.isEmpty ? null : byQuery[qk]) ?? byKey[qk];
        if (byQ != null) {
          return byQ;
        }
      }
      final k = recKey(f);
      return byKey[k] ?? (byQuery.isEmpty ? null : byQuery[k]);
    }

    for (var i = 0; i < s.listedRows.length; i++) {
      final rawF = s.listedRows[i];
      final f = d?.key == 'wardogs' ? _mergeWardogsCachedDetail(rawF) : rawF;
      final have = findListed(f);
      if (have != null) {
        if (f.pingMs == 0) {
          have.seedFeedExtraBots(f, feedMono, snapshotStamp: feedStamp, feedGen: g._feedGen);
        }
        syncSessionVerdictToRow(have);
        if (have.hasTrackableVerdictExpiry) {
          trackVerdictExpiryRow(have);
        }
        if (s.seenRows.add(have)) {
          g.listed++;
        }
        continue;
      }
      // the source's fields (Steam rows: name, map, players); an address alone shows "?" players
      final x = ListRow(
        f,
        query: queryOfFor(d, fam, f),
        no: g.rows.length,
        asked: f.max > 0 || f.name.isNotEmpty,
        feedExtraBotsMono: f.pingMs == 0 ? feedMono : null,
        feedSnapshotStamp: f.pingMs == 0 ? feedStamp : null,
        feedGen: g._feedGen,
        monoClock: _mono,
      )..pending = true;
      syncSessionVerdictToRow(x);
      if (x.hasTrackableVerdictExpiry) {
        trackVerdictExpiryRow(x);
      }
      g.rows.add(x);
      changed.add(x);
      byKey[x.key] = x;
      if (x.rec.invite.isEmpty && (x.query.port != x.rec.port || x.query.host != x.rec.host)) {
        byQuery[rowKey(x.query.host, x.query.port)] = x;
      }
      s.seenRows.add(x);
      g.listed++;
    }
    for (var i = 0; i < s.foundRows.length; i++) {
      final rawF = s.foundRows[i];
      final f = d?.key == 'wardogs' ? _mergeWardogsCachedDetail(rawF) : rawF;
      final have = findFound(f);
      if (have != null) {
        final was = have.key;
        final targetKey = f.invite.isEmpty && f.port > 0 && f.port != have.rec.port ? rowKey(f.host, f.port) : '';
        final owner = targetKey.isEmpty ? null : byKey[targetKey];
        final canRebind = owner == null || identical(owner, have);
        have.answer(f, at: at, mono: monoAt, allowPortRebind: canRebind, fromFeed: false);
        changed.add(have);
        final hk = have.key;
        if (hk != was) {
          // the row took the game port of its answer: found by that address from now on
          if (identical(byKey[was], have)) {
            byKey.remove(was);
          }
          byKey[hk] = have;
          if (have.rec.invite.isEmpty && (have.query.port != have.rec.port || have.query.host != have.rec.host)) {
            byQuery[rowKey(have.query.host, have.query.port)] = have;
          }
        }
        s.answeredRows.add(have);
      } else {
        final x = ListRow(f, query: queryOfFor(d, fam, f), no: g.rows.length)
          ..answeredAt = at
          ..answeredMono = monoAt;
        if (f.pingMs > 0) {
          x.pings.add(f.pingMs);
        }
        g.rows.add(x);
        changed.add(x);
        byKey[x.key] = x;
        if (x.rec.invite.isEmpty && (x.query.port != x.rec.port || x.query.host != x.rec.host)) {
          byQuery[rowKey(x.query.host, x.query.port)] = x;
        }
        s.answeredRows.add(x);
        if (s.seenRows.add(x)) {
          g.listed++;
        }
      }
    }
    if (changed.isNotEmpty) {
      g.bump();
    }
    ServersModel.viewWork += s.listedRows.length + s.foundRows.length;
    s.listedRows.clear();
    s.foundRows.clear();
    s
      ..indexed = g.rows.length
      ..last = g.rows.isEmpty ? null : g.rows.last;
    return changed;
  }


  /// Progress of a probe pass into the list's count, redrawn at most every 200 ms.
  ProbeProgress _progress(GameList g, [bool Function()? cancelled]) {
    var progressDone = false;
    return (asked, answered) {
      if (_disposed || (cancelled?.call() ?? false)) {
        return;
      }
      g
        ..asked = asked
        ..answered = answered;
      if (answered < asked) {
        progressDone = false;
      }
      final t = _mono();
      final doneNow = asked > 0 && answered >= asked && !progressDone;
      if (_lastProgress == null || (t - _lastProgress!).inMilliseconds >= 200 || doneNow) {
        if (doneNow) {
          progressDone = true;
        }
        _lastProgress = t;
        progressTick.value++;
      }
    };
  }

  /// 05 L2e: Refresh all has something to do: a game chosen on Internet, an entry on Favorites or History; Lan searches.
  bool get canRefreshAll => switch (tab) {
    ServersTab.internet => catalog.byName(ServersModel.realOf(_game[ServersTab.internet] ?? '').$1) != null,
    ServersTab.lists => lists.entries(lists.current).isNotEmpty,
    ServersTab.history => history.all.isNotEmpty,
    ServersTab.lan => true,
  };

  /// 05 L2e: Quick refresh has something to do: listed rows on Internet and Lan, an entry on Favorites or History.
  bool get canQuickRefresh => switch (tab) {
    ServersTab.internet => canRefreshAll && (internetList?.rows.isNotEmpty ?? false),
    ServersTab.lan => lan.rows.isNotEmpty,
    _ => canRefreshAll,
  };

  @override
  bool _hasUdpCarrier(GameDef d) => d.family.isNotEmpty || askedAs(catalog, d).any((c) => c.family.isNotEmpty);

  /// True when [d] is eligible for rate-limit-safe desktop UDP viewport refresh.
  @override
  bool supportsViewportRefresh(GameDef? d) {
    if (!hostHasQueries || d == null || !net.canAsk(d) || net.desktopOnly(d)) {
      return false;
    }
    if (d.family.isNotEmpty) {
      final fam = _families.of(d);
      return fam != null && fam.usesUdp && fam.probes(d).isNotEmpty && quickFamily(fam.name);
    }
    return askedAs(catalog, d).any((c) {
      final fam = _families.of(c);
      return fam != null && fam.usesUdp && fam.probes(c).isNotEmpty && quickFamily(fam.name);
    });
  }

  /// Builds a static-only filter for manual Quick refresh scoping.
  /// Excludes volatile live-state filters (Has players, Not full, Max latency, Hide unresponsive, Mode, Map, Not passworded, No bots).
  ServerFilter _staticQuickRefreshFilter(ServerFilter active) => ServerFilter()
    ..game = active.game
    ..mod = active.mod
    ..wardogsTier = active.wardogsTier
    ..wardogsRegion = active.wardogsRegion
    ..name = active.name
    ..version = active.version
    ..geoRegion = active.geoRegion
    ..geoCountry = active.geoCountry
    ..l4d2OfficialOnly = active.l4d2OfficialOnly
    ..valveClusterIps = active.valveClusterIps;

  static const Duration _quickRefreshFlushEvery = Duration(milliseconds: 150);
  static const Duration _viewportFlushEvery = Duration(milliseconds: 130);

  /// True when an in-place row update changed the active sort column's key.
  bool _sortKeyChanged(ServerRow before, ServerRow after) => switch (sortColumn) {
    'players' => before.humans != after.humans || before.slots.$1 != after.slots.$1 || before.ping != after.ping || before.online != after.online,
    'latency' => before.ping != after.ping || before.online != after.online,
    'servers' => before.plainFold != after.plainFold,
    'map' => before.mapFold != after.mapFold,
    'mode' => before.modeFold != after.modeFold,
    'version' => before.versionFold != after.versionFold,
    'game' => before.gameLower != after.gameLower || before.folderLower != after.folderLower,
    'anticheat' => before.antiCheatFold != after.antiCheatFold,
    'addons' => before.addonsFold != after.addonsFold,
    'limits' => before.limitsFold != after.limitsFold,
    _ => false,
  };

  /// Quick refresh (L26): the listed servers again, at most 5000; on Lists and History every entry.
  @override
  Future<void> quickRefresh({bool auto = false}) async {
    if (!auto) {
      note = '';
    }
    if (tab == ServersTab.lan) {
      // 05 L24j: a scan like the others: status, busy row, one at a time, the time it ended
      if (lan.scanning || lan.rows.isEmpty) {
        return;
      }
      _cancelLanRediscovery(markPending: false);
      final gen = ++lan.scanGen;
      bool cancelled() => _disposed || lan.scanGen != gen;
      final rows = List.of(lan.rows);
      lan
        ..scanning = true
        ..status = 'Asking ${counted(rows.length, 'server')}';
      _changed();
      var lanSortDirty = false;
      try {
        while (_lanSearchInFlight != null) {
          await _lanSearchInFlight!.catchError((Object _) {});
          if (cancelled()) {
            return;
          }
        }
        for (var i = 0; i < rows.length; i += lanRepingParallel) {
          if (cancelled()) {
            return;
          }
          final chunk = rows.skip(i).take(lanRepingParallel).toList();
          final beforeRows = <ServerRow>[for (final r in chunk) r.row];
          await Future.wait(chunk.map((r) => _askEntry(r, cancelled: cancelled)));
          if (cancelled()) {
            return;
          }
          for (var k = 0; k < chunk.length; k++) {
            final r = chunk[k];
            if (!lanSortDirty && _sortKeyChanged(beforeRows[k], r.row)) {
              lanSortDirty = true;
            }
            _syncRowVisibleStats(r);
          }
          rowsTick.value++;
        }
        if (!cancelled()) {
          lan.at = now();
        }
      } finally {
        if (!_disposed && lan.scanGen == gen) {
          lan
            ..scanning = false
            ..status = '';
          _versions = null;
          _modes = null;
          _geoCountries = null;
          if (filter.active || hideDead) {
            if (lanSortDirty) {
              _orderDirty = true;
            }
            _viewRebuildReason = 'quickRefresh';
            _changed(rows: false);
            rowsTick.value++;
          } else if (lanSortDirty) {
            _orderDirty = true;
            _viewRebuildReason = 'quickRefresh';
            _changed(rows: false, sortOnly: true);
            rowsTick.value++;
          } else {
            _changed(view: false);
            rowsTick.value++;
          }
          _scheduleLanRediscovery();
        }
      }
      return;
    }
    if (tab != ServersTab.internet) {
      return refreshEntries(all: true);
    }
    final g = internetList;
    final d = g == null ? null : catalog.byName(g.game);
    if (g == null || d == null || g.scanning || g.rows.isEmpty) {
      return;
    }
    if (d.family.isEmpty && g.rows.every((r) => r.rec.host.isEmpty && r.rec.invite.isNotEmpty)) {
      if (d.key == 'wardogs' && !auto) {
        return _wardogsQuickRefresh(g, d);
      }
      return refreshAll(purge: false);
    }
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;

    final filteredView = List<ListRow>.of(view);
    final staticFilter = _staticQuickRefreshFilter(filter);
    final bans = net.bans;
    bool isConfirmedBan(ListRow r) {
      if (bans == null) return false;
      final rec = r.rec;
      if (bans.isAllowed(rec.host, rec.port)) return false;
      return bans.why(rec.host, rec.port, game: d.key, gamedir: rec.folder, appId: rec.appId) != null;
    }

    final geoFilterActive = staticFilter.geoRegion.isNotEmpty || staticFilter.geoCountry.isNotEmpty;
    final geoProbeHost = _activeGeoProbeFilter(d);
    List<ListRow>? staticMatched;
    if ((!auto && staticFilter.active) || (auto && geoFilterActive)) {
      final scopeFilter = auto
          ? (ServerFilter()
            ..geoRegion = staticFilter.geoRegion
            ..geoCountry = staticFilter.geoCountry)
          : staticFilter;
      final matched = <ListRow>[
        for (var i = 0; i < g.rows.length; i++)
          if (scopeFilter.match(g.rows[i].row, catalog, pending: g.rows[i].pending) &&
              (geoProbeHost == null || geoProbeHost(g.rows[i].rec.host)))
            g.rows[i],
      ];
      if (matched.isEmpty && geoFilterActive) {
        return;
      }
      if (matched.isNotEmpty && matched.length < g.rows.length) {
        staticMatched = matched;
      }
    }
    final scoped = staticMatched != null;

    final candidates = <ListRow>[];
    final seen = Set<ListRow>.identity();
    var skippedBanned = 0;
    void addCandidate(ListRow r, {bool skipFake = false}) {
      if (hideFake && isConfirmedBan(r)) {
        skippedBanned++;
        return;
      }
      if (skipFake && r.fake != null) return;
      if (seen.add(r)) {
        candidates.add(r);
      }
    }

    // Wave 0: currently visible viewport + small buffer (-10 above / +15 below) in display order.
    final vLen = filteredView.length;
    final visStart = vLen > 0 ? _viewportFirst.clamp(0, vLen) : 0;
    final visEnd = vLen > 0 ? (visStart + _viewportVisible).clamp(0, vLen) : 0;
    if (vLen > 0) {
      final bufStart = (visStart - 10).clamp(0, vLen);
      final bufEnd = (visEnd + 15).clamp(0, vLen);
      for (var i = visStart; i < visEnd; i++) {
        addCandidate(filteredView[i], skipFake: hideFake);
      }
      for (var i = visEnd; i < bufEnd; i++) {
        addCandidate(filteredView[i], skipFake: hideFake);
      }
      for (var i = bufStart; i < visStart; i++) {
        addCandidate(filteredView[i], skipFake: hideFake);
      }
      // Wave 1 (display order): remaining rows in view top-to-bottom.
      for (var i = 0; i < bufStart; i++) {
        addCandidate(filteredView[i], skipFake: hideFake);
      }
      for (var i = bufEnd; i < vLen; i++) {
        addCandidate(filteredView[i], skipFake: hideFake);
      }
    }

    // Wave 1 (static pool / full list): rows hidden by volatile filters (e.g. full/empty/unresponsive) still refresh.
    final pool = scoped ? staticMatched : g.rows;
    if (hideFake) {
      for (final r in pool) {
        addCandidate(r, skipFake: true);
      }
      for (final r in pool) {
        addCandidate(r);
      }
    } else {
      for (final r in pool) {
        addCandidate(r);
      }
    }

    final gate = net.queryEnv?.gate;
    final byQuery = <Endpoint, List<ListRow>>{};
    final byGameRow = <String, List<ListRow>>{};
    var queued = 0;
    var skippedInvite = 0;
    var skippedTracked = 0;
    final trackedAt = now();
    final trackedMono = _mono();
    final trackedChanged = Set<ListRow>.identity();
    var trackedSortDirty = false;
    for (final r in candidates) {
      if (queued >= quickRefreshMax) {
        break;
      }
      // Skip invite-only or hostless rows (e.g. OpenTTD invite rows) so UDP requery never marks them silent.
      if (r.rec.invite.isNotEmpty || r.rec.host.isEmpty || r.rec.port <= 0) {
        skippedInvite++;
        continue;
      }
      // Skip live-tracked servers so bulkProbe endpoint count matches queued count exactly.
      if (gate != null && gate.tracked(r.query.host, r.query.port)) {
        skippedTracked++;
        final t = gate.trackedAnswer(r.query.host, r.query.port);
        if (t is LiveResult && t.info != null) {
          final beforeRow = r.row;
          r.answer(
            t.info!.game == d.name ? t.info! : t.info!.copyWith(game: d.name),
            at: trackedAt,
            mono: trackedMono,
          );
          if (_sortKeyChanged(beforeRow, r.row)) {
            trackedSortDirty = true;
            _touchedRows.add(r);
          }
          trackedChanged.add(r);
          _syncRowVisibleStats(r);
        }
        continue;
      }
      final group = byQuery[r.query];
      if (group != null) {
        group.add(r);
      } else {
        byQuery[r.query] = <ListRow>[r];
        queued++;
      }
      (byGameRow[r.key] ??= <ListRow>[]).add(r);
    }
    if (byQuery.isEmpty) {
      if (trackedChanged.isNotEmpty) {
        g.at = now();
        if (trackedSortDirty || filter.active || hideDead) {
          _rowsChanged(trackedChanged, reason: 'quickRefresh');
        } else {
          rowsTick.value++;
        }
      }
      return;
    }
    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen;
    final qrStartMono = _mono();
    if (DebugLog.enabled) {
      final lastVis = visEnd > visStart ? visEnd - 1 : visStart;
      DebugLog.log(
        'scan',
        'quickRefresh start game=${d.key} trigger=${auto ? 'auto' : 'manual'} scoped=$scoped '
        'total=${g.rows.length} staticMatch=${staticMatched?.length ?? g.rows.length} view=$vLen '
        'queued=${byQuery.length} skippedBanned=$skippedBanned skippedInvite=$skippedInvite skippedTracked=$skippedTracked '
        'first=$visStart last=$lastVis',
      );
    }
    final askCount = byQuery.length;
    g
      ..scanning = true
      ..quickScanning = true
      ..status = auto ? 'Updating servers ...' : 'Asking ${ServersModel.formatCount(askCount)} ${askCount == 1 ? 'server' : 'servers'}'
      ..asked = 0
      ..answered = 0
      ..listed = askCount
      ..probeTarget = askCount
      ..sharedCarrierScan = false;
    _changed(view: false);

    final answeredRows = Set<ListRow>.identity();
    final answeredEps = <Endpoint>{};
    final batchChanged = Set<ListRow>.identity()..addAll(trackedChanged);
    Timer? flushTimer;
    var flushDirty = trackedChanged.isNotEmpty;
    var batchSortDirty = trackedSortDirty;
    var sortDirty = trackedSortDirty;
    var fakeFlipped = false;

    final flushInterval = g.rows.length > ServersModel.streamFlushLargeThreshold
        ? ServersModel.streamFlushLargeEvery
        : _quickRefreshFlushEvery;

    void flushNow() {
      flushTimer?.cancel();
      flushTimer = null;
      if (!flushDirty || cancelled()) {
        flushDirty = false;
        return;
      }
      flushDirty = false;
      if (batchChanged.isNotEmpty &&
          (batchSortDirty || filter.active || hideDead) &&
          tab == ServersTab.internet &&
          identical(internetList, g)) {
        final changed = Set<ListRow>.identity()..addAll(batchChanged);
        batchChanged.clear();
        batchSortDirty = false;
        _rowsChanged(changed, reason: 'quickRefresh');
        return;
      }
      batchChanged.clear();
      batchSortDirty = false;
      rowsTick.value++;
    }

    void scheduleFlush() {
      flushDirty = true;
      flushTimer ??= Timer(flushInterval, flushNow);
    }

    void applyAnswer(ServerRecord f, DateTime at, Duration monoAt, int mirrorNow) {
      final shaped = f.game == d.name ? f : f.copyWith(game: d.name);
      final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
      final k = rowKey(f.host, f.port);
      final byQ = byQuery[ep];
      final exact = byGameRow[k];
      final matched = (byQ != null && byQ.length == 1)
          ? byQ
          : (exact != null && exact.isNotEmpty ? exact : byQ);
      if (matched == null || matched.isEmpty) {
        return;
      }
      for (final r in matched) {
        final beforeRow = r.row;
        final targetKey = shaped.invite.isEmpty && shaped.port > 0 && shaped.port != r.rec.port ? rowKey(shaped.host, shaped.port) : '';
        var canRebind = true;
        if (targetKey.isNotEmpty) {
          final existing = byGameRow[targetKey];
          if (existing != null && existing.any((x) => !identical(x, r))) {
            canRebind = false;
          } else {
            for (var i = 0; i < g.rows.length; i++) {
              final x = g.rows[i];
              if (!identical(x, r) && x.key == targetKey) {
                canRebind = false;
                break;
              }
            }
          }
        }
        r.answer(shaped, at: at, mono: monoAt, allowPortRebind: canRebind, infoOnly: true);
        final keyChanged = _sortKeyChanged(beforeRow, r.row);
        if (keyChanged) {
          sortDirty = true;
          batchSortDirty = true;
        }
        if (keyChanged || filter.active || hideDead) {
          _touchedRows.add(r);
        }
        answeredRows.add(r);
        answeredEps.add(r.query);
        batchChanged.add(r);
        _syncRowVisibleStats(r);
        if (r.rec.invite.isEmpty) {
          mirrors.noteKey(r.key, r.rec.name, r.rec.map, mirrorNow);
        } else {
          mirrors.note(r.rec.host, r.rec.port, r.rec.name, r.rec.map);
        }
      }
      scheduleFlush();
    }

    try {
      final got = await net.requery(
        d,
        byQuery.keys.toList(),
        progress: _progress(g, cancelled),
        found: (f) {
          if (cancelled()) {
            return;
          }
          applyAnswer(f, now(), _mono(), mirrors.clock.nowMs());
        },
        cancelled: cancelled,
      );
      flushTimer?.cancel();
      flushTimer = null;
      if (cancelled()) {
        if (!_disposed) {
          if (batchChanged.isNotEmpty &&
              (batchSortDirty || filter.active || hideDead) &&
              tab == ServersTab.internet &&
              identical(internetList, g)) {
            _rowsChanged(batchChanged, reason: 'quickRefresh');
          } else if (flushDirty) {
            rowsTick.value++;
          }
        }
        return;
      }
      final at = now();
      final monoAt = _mono();
      final mirrorNow = mirrors.clock.nowMs();
      final byGame = <String, ServerRecord>{for (final f in got) rowKey(f.host, f.port): f};
      final byQ = <Endpoint, ServerRecord>{for (final f in got) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port): f};
      for (final group in byQuery.values) {
        for (final r in group) {
          if (answeredRows.contains(r)) {
            continue;
          }
          final beforeRow = r.row;
          final f = (byQuery[r.query]?.length == 1 ? byQ[r.query] : null) ?? byGame[r.key] ?? byQ[r.query];
          if (f != null) {
            final shaped = f.game == d.name ? f : f.copyWith(game: d.name);
            final targetKey = shaped.invite.isEmpty && shaped.port > 0 && shaped.port != r.rec.port ? rowKey(shaped.host, shaped.port) : '';
            var canRebind = true;
            if (targetKey.isNotEmpty) {
              for (var i = 0; i < g.rows.length; i++) {
                final x = g.rows[i];
                if (!identical(x, r) && x.key == targetKey) {
                  canRebind = false;
                  break;
                }
              }
            }
            r.answer(shaped, at: at, mono: monoAt, allowPortRebind: canRebind, infoOnly: true);
            answeredRows.add(r);
            answeredEps.add(r.query);
            _syncRowVisibleStats(r);
            if (r.rec.invite.isEmpty) {
              mirrors.noteKey(r.key, r.rec.name, r.rec.map, mirrorNow);
            } else {
              mirrors.note(r.rec.host, r.rec.port, r.rec.name, r.rec.map);
            }
          } else {
            r.silent(at: at, mono: monoAt);
            _syncRowVisibleStats(r);
          }
          batchChanged.add(r);
          final keyChanged = _sortKeyChanged(beforeRow, r.row);
          if (keyChanged) {
            sortDirty = true;
            batchSortDirty = true;
          }
          if (keyChanged || filter.active || hideDead) {
            _touchedRows.add(r);
          }
        }
      }
      final fakeBefore = List<bool>.generate(g.rows.length, (i) => g.rows[i].fake != null, growable: false);
      judgeRows(g.rows, d.name, mirrors, bans: net.bans, gameKey: d.key, family: d.family);
      for (var i = 0; i < g.rows.length; i++) {
        if ((g.rows[i].fake != null) != fakeBefore[i]) {
          fakeFlipped = true;
          break;
        }
      }
      g.bump();
      g.at = now();
      scheduleSaveCache(game: d.name, dirtyRows: answeredRows.length);
      if (DebugLog.enabled) {
        final answeredCount = answeredEps.length;
        final silentCount = byQuery.length - answeredCount;
        final elapsedMs = (_mono() - qrStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'quickRefresh done game=${d.key} answered=$answeredCount silent=$silentCount elapsed=${elapsedMs}ms',
        );
      }
    } on Object catch (e) {
      flushTimer?.cancel();
      flushTimer = null;
      if (cancelled()) {
        return;
      }
      if (DebugLog.enabled) {
        final elapsedMs = (_mono() - qrStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'quickRefresh done game=${d.key} answered=${answeredEps.length} silent=${byQuery.length - answeredEps.length} elapsed=${elapsedMs}ms error=$e',
        );
      }
      try {
        BoundLog.sink?.call('Quick refresh of ${d.name} failed: $e');
      } on Object {
        // log failure never hides the recovery
      }
    } finally {
      flushTimer?.cancel();
      flushTimer = null;
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..quickScanning = false
          ..status = ''
          ..listed = 0
          ..probeTarget = 0;
        if (fakeFlipped && hideFake) {
          _viewRebuildReason = 'quickRefresh';
          _changed();
        } else if (tab == ServersTab.internet &&
            identical(internetList, g) &&
            (batchSortDirty || sortDirty || _orderDirty || _touchedRows.isNotEmpty || filter.active || hideDead)) {
          _versions = null;
          _modes = null;
          _geoCountries = null;
          if (batchChanged.isNotEmpty && !_orderDirty && !fakeFlipped) {
            _rowsChanged(batchChanged, reason: 'quickRefresh');
            _changed(view: false);
          } else {
            _viewRebuildReason = 'quickRefresh';
            _changed(rows: false);
            rowsTick.value++;
          }
        } else {
          _versions = null;
          _modes = null;
          _geoCountries = null;
          _changed(view: false);
          rowsTick.value++;
        }
      }
    }
  }

  /// Event-driven stale-viewport refresh: queries visible + buffer rows older than 60 s on desktop UDP games.
  @override
  Future<void> refreshViewportIfStale({String trigger = 'open'}) => refreshViewport(periodic: false, trigger: trigger);

  /// Dedicated rate-limit-safe viewport refresh for visible desktop UDP servers.
  /// Updates rows in place without setting scanning state, hijacking toolbar buttons, or re-sorting mid-reading.
  @override
  Future<void> refreshViewport({bool periodic = false, String trigger = 'manual'}) async {
    if (_disposed || !hostHasQueries || tab != ServersTab.internet || isViewportRefreshPaused) {
      return;
    }
    if (_viewportRefreshing) {
      return;
    }
    final g = internetList;
    final d = g == null ? null : catalog.byName(g.game);
    if (g == null || d == null || g.scanning || g.rows.isEmpty || !supportsViewportRefresh(d)) {
      return;
    }
    final currentView = view;
    if (currentView.isEmpty) {
      return;
    }
    final vLen = currentView.length;
    final first = _viewportFirst.clamp(0, vLen);
    final visCount = _viewportVisible.clamp(1, vLen);
    final visEnd = (first + visCount).clamp(0, vLen);
    final belowEnd = (visEnd + 15).clamp(0, vLen);
    final aboveStart = (first - 5).clamp(0, vLen);
    final hardCap = _viewportVisible > 60 ? 80 : 60;

    final intervalSecs = autoRefreshSeconds;
    final baseCooldown = periodic
        ? Duration(seconds: math.max(10, (intervalSecs * 0.8).round()))
        : _ServersModelBase.viewportStaleAge;
    final nowWall = now();
    final nowMono = _mono();
    final gate = net.queryEnv?.gate;

    Duration rowAge(ListRow r) {
      final asked = r.askedMono;
      final answered = r.answeredMono;
      final lastMono = asked != null && answered != null
          ? (asked > answered ? asked : answered)
          : (asked ?? answered);
      if (lastMono != null) {
        final diff = nowMono - lastMono;
        return diff < Duration.zero ? const Duration(days: 1) : diff;
      }
      if (r.askedAt == null && r.answeredAt == null && r.online && r.rec.pingMs <= 0) {
        return const Duration(days: 1);
      }
      final ref = r.askedAt ?? r.answeredAt ?? g.at;
      if (ref != null) {
        return Duration(seconds: _age(ref, at: nowWall));
      }
      return const Duration(days: 1);
    }

    // Priority order: visible rows top-to-bottom first, then below buffer (+15), then above buffer (-5).
    final windowRows = <ListRow>[];
    final seenEps = <Endpoint>{};
    var skippedCooldown = 0;
    var skippedTracked = 0;
    var skippedInvite = 0;
    var skippedPending = 0;
    void consider(ListRow r) {
      if (r.pending) {
        skippedPending++;
        return;
      }
      if (r.rec.invite.isNotEmpty || r.rec.host.isEmpty || r.rec.port <= 0) {
        skippedInvite++;
        return;
      }
      if ((_rowRefreshInFlight[r.key] ?? 0) > 0) {
        skippedCooldown++;
        return;
      }
      if (gate != null && gate.tracked(r.query.host, r.query.port)) {
        skippedTracked++;
        return;
      }
      final need = r.consecutiveSilent >= 2 && _ServersModelBase.viewportDeadBackoff > baseCooldown
          ? _ServersModelBase.viewportDeadBackoff
          : baseCooldown;
      if (rowAge(r) < need) {
        skippedCooldown++;
        return;
      }
      if (seenEps.add(r.query)) {
        windowRows.add(r);
      }
    }

    for (var i = first; i < visEnd; i++) {
      consider(currentView[i]);
    }
    for (var i = visEnd; i < belowEnd; i++) {
      consider(currentView[i]);
    }
    for (var i = aboveStart; i < first; i++) {
      consider(currentView[i]);
    }
    if (windowRows.isEmpty) {
      return;
    }

    // Enforce max 16 ports per IP per tick with rotating offset so multi-port Valve hosts trickle cleanly.
    final indicesByIp = <String, List<int>>{};
    for (var i = 0; i < windowRows.length; i++) {
      (indicesByIp[windowRows[i].query.host] ??= <int>[]).add(i);
    }
    final allowedIndices = <int>{};
    indicesByIp.forEach((ip, idxs) {
      if (idxs.length <= _ServersModelBase.viewportPerIpMax) {
        allowedIndices.addAll(idxs);
      } else {
        if (_viewportIpOffset.length >= 512 && !_viewportIpOffset.containsKey(ip)) {
          _viewportIpOffset.remove(_viewportIpOffset.keys.first);
        }
        final off = (_viewportIpOffset[ip] ?? 0) % idxs.length;
        for (var k = 0; k < _ServersModelBase.viewportPerIpMax; k++) {
          allowedIndices.add(idxs[(off + k) % idxs.length]);
        }
        _viewportIpOffset[ip] = (off + _ServersModelBase.viewportPerIpMax) % idxs.length;
      }
    });

    final selected = <ListRow>[];
    for (var i = 0; i < windowRows.length && selected.length < hardCap; i++) {
      if (allowedIndices.contains(i)) {
        selected.add(windowRows[i]);
      }
    }
    if (selected.isEmpty) {
      return;
    }

    final byQuery = <Endpoint, ListRow>{for (final r in selected) r.query: r};
    final byGameRow = <String, ListRow>{for (final r in selected) r.key: r};
    final gen = ++_viewportGen;
    final scanGenAtStart = g.scanGen;
    bool cancelled() =>
        _disposed ||
        _viewportGen != gen ||
        g.scanning ||
        g.scanGen != scanGenAtStart ||
        tab != ServersTab.internet ||
        !identical(internetList, g) ||
        isViewportRefreshPaused;

    _viewportRefreshing = true;
    final vpStartMono = _mono();
    if (DebugLog.enabled) {
      final lastVis = visEnd > first ? visEnd - 1 : first;
      DebugLog.log(
        'scan',
        'refreshViewport start game=${d.key} trigger=$trigger total=${g.rows.length} view=$vLen '
        'queued=${selected.length} skippedCooldown=$skippedCooldown skippedTracked=$skippedTracked '
        'skippedInvite=$skippedInvite skippedPending=$skippedPending first=$first last=$lastVis visible=$visCount',
      );
    }
    final answeredRows = Set<ListRow>.identity();
    final mutatedRows = Set<ListRow>.identity();
    Timer? flushTimer;
    var flushDirty = false;
    var anyUpdated = false;
    var sortDirty = false;

    void flushNow() {
      flushTimer?.cancel();
      flushTimer = null;
      if (!flushDirty || cancelled()) {
        flushDirty = false;
        return;
      }
      flushDirty = false;
      rowsTick.value++;
    }

    void scheduleFlush() {
      flushDirty = true;
      flushTimer ??= Timer(_viewportFlushEvery, flushNow);
    }

    void applyAnswer(ServerRecord f, DateTime at, Duration monoAt, int mirrorNow) {
      final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
      final r = byQuery[ep] ?? byGameRow[rowKey(f.host, f.port)];
      if (r == null) {
        return;
      }
      final beforeRow = r.row;
      final prevKey = r.key;
      final targetKey = f.invite.isEmpty && f.port > 0 && f.port != r.rec.port ? rowKey(f.host, f.port) : '';
      var canRebind = true;
      if (targetKey.isNotEmpty) {
        final owner = byGameRow[targetKey];
        if (owner != null && !identical(owner, r)) {
          canRebind = false;
        } else {
          for (var i = 0; i < g.rows.length; i++) {
            final x = g.rows[i];
            if (!identical(x, r) && x.key == targetKey) {
              canRebind = false;
              break;
            }
          }
        }
      }
      r.answer(f.game == d.name ? f : f.copyWith(game: d.name), at: at, mono: monoAt, allowPortRebind: canRebind, infoOnly: true);
      if (r.key != prevKey) {
        if (identical(byGameRow[prevKey], r)) {
          byGameRow.remove(prevKey);
        }
        byGameRow[r.key] = r;
      }
      final keyChanged = _sortKeyChanged(beforeRow, r.row);
      if (keyChanged) {
        sortDirty = true;
      }
      if (keyChanged || filter.active || hideDead) {
        _touchedRows.add(r);
      }
      answeredRows.add(r);
      mutatedRows.add(r);
      _syncRowVisibleStats(r);
      if (r.rec.invite.isEmpty) {
        mirrors.noteKey(r.key, r.rec.name, r.rec.map, mirrorNow);
      } else {
        mirrors.note(r.rec.host, r.rec.port, r.rec.name, r.rec.map);
      }
      anyUpdated = true;
      scheduleFlush();
    }

    bool consumeChoicesDirty() {
      var changed = false;
      for (final r in mutatedRows) {
        if (r.modeDirty) {
          r.modeDirty = false;
          _modes = null;
          changed = true;
        }
        if (r.versionDirty) {
          r.versionDirty = false;
          _versions = null;
          changed = true;
        }
      }
      return changed;
    }

    try {
      final got = await net.viewportRequery(
        d,
        byQuery.keys.toList(),
        found: (f) {
          if (cancelled()) {
            return;
          }
          applyAnswer(f, now(), _mono(), mirrors.clock.nowMs());
        },
        cancelled: cancelled,
      );
      flushTimer?.cancel();
      flushTimer = null;
      if (cancelled()) {
        if (!_disposed) {
          final choicesChanged = consumeChoicesDirty();
          if (mutatedRows.isNotEmpty &&
              (sortDirty || filter.active || hideDead) &&
              tab == ServersTab.internet &&
              identical(internetList, g)) {
            _rowsChanged(mutatedRows, reason: 'viewport');
            if (choicesChanged) {
              notifyListeners();
            }
          } else {
            if (flushDirty) {
              rowsTick.value++;
            }
            if (choicesChanged) {
              notifyListeners();
            }
          }
        }
        return;
      }
      final at = now();
      final monoAt = _mono();
      final mirrorNow = mirrors.clock.nowMs();
      for (final f in got) {
        final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
        final r = byGameRow[rowKey(f.host, f.port)] ?? byQuery[ep];
        if (r != null && !answeredRows.contains(r)) {
          final beforeRow = r.row;
          r.answer(f.game == d.name ? f : f.copyWith(game: d.name), at: at, mono: monoAt, infoOnly: true);
          final keyChanged = _sortKeyChanged(beforeRow, r.row);
          if (keyChanged) {
            sortDirty = true;
          }
          if (keyChanged || filter.active || hideDead) {
            _touchedRows.add(r);
          }
          answeredRows.add(r);
          mutatedRows.add(r);
          _syncRowVisibleStats(r);
          if (r.rec.invite.isEmpty) {
            mirrors.noteKey(r.key, r.rec.name, r.rec.map, mirrorNow);
          } else {
            mirrors.note(r.rec.host, r.rec.port, r.rec.name, r.rec.map);
          }
          anyUpdated = true;
          flushDirty = true;
        }
      }
      for (final r in selected) {
        if (!answeredRows.contains(r)) {
          final beforeRow = r.row;
          r.viewportMiss(at: at, mono: monoAt);
          final keyChanged = _sortKeyChanged(beforeRow, r.row);
          if (keyChanged) {
            sortDirty = true;
          }
          if (keyChanged || filter.active || hideDead) {
            _touchedRows.add(r);
          }
          mutatedRows.add(r);
          _syncRowVisibleStats(r);
          anyUpdated = true;
          flushDirty = true;
        }
      }
      // Only refresh Last updated when a non-scroll viewport refresh covers at least half the list.
      if (answeredRows.isNotEmpty && !_disposed && trigger != 'scroll' && answeredRows.length * 2 >= g.rows.length) {
        g.at = at;
        flushDirty = true;
      }
      final choicesChanged = consumeChoicesDirty();
      if (!_disposed && (sortDirty || _orderDirty || (anyUpdated && (filter.active || hideDead)))) {
        _reanchorGuardMono = _mono();
        if (mutatedRows.isNotEmpty && !_orderDirty) {
          _rowsChanged(mutatedRows, reason: 'viewport');
          if (choicesChanged) {
            notifyListeners();
          }
        } else {
          _viewRebuildReason = 'viewport';
          if (filter.active || hideDead) {
            _changed(rows: false);
          } else {
            _changed(rows: false, sortOnly: true);
          }
          if (flushDirty) {
            rowsTick.value++;
          }
        }
      } else if (!_disposed) {
        if (flushDirty) {
          rowsTick.value++;
        }
        if (choicesChanged) {
          notifyListeners();
        }
      }
      if (anyUpdated && !_disposed) {
        _markViewportCacheDirty();
      }
      if (DebugLog.enabled) {
        final answeredCount = answeredRows.length;
        final missedCount = selected.length - answeredCount;
        final elapsedMs = (_mono() - vpStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'refreshViewport done game=${d.key} answered=$answeredCount missed=$missedCount elapsed=${elapsedMs}ms',
        );
      }
    } on Object catch (e) {
      if (!_disposed && consumeChoicesDirty()) {
        notifyListeners();
      }
      if (DebugLog.enabled) {
        final elapsedMs = (_mono() - vpStartMono).inMilliseconds;
        DebugLog.log(
          'scan',
          'refreshViewport done game=${d.key} answered=${answeredRows.length} missed=${selected.length - answeredRows.length} elapsed=${elapsedMs}ms error=$e',
        );
      }
      // Background viewport refresh failures never disturb the list or show intrusive errors.
    } finally {
      flushTimer?.cancel();
      flushTimer = null;
      _viewportRefreshing = false;
    }
  }


  /// Live single-row query on Desktop (click with Preview closed or row-menu Refresh).
  @override
  Future<void> refreshRow(ListRow r, {bool force = false}) async {
    if (!hostHasDesktop || _disposed || (!force && isTrafficPaused)) {
      return;
    }
    if (isWardogsRow(r)) {
      final gen = _rowRefreshGen;
      await fetchWardogsDetail(
        r,
        forceRefresh: force,
        cancelled: () => _disposed || _rowRefreshGen != gen,
      );
      return;
    }
    if (r.rec.invite.isNotEmpty || r.rec.host.isEmpty || r.rec.port <= 0) {
      return;
    }
    final d = catalog.byName(r.rec.game);
    if (d == null || !_hasUdpCarrier(d) || !net.canAsk(d)) {
      return;
    }
    final key = r.key;
    if (!force) {
      final g = _internet[d.name];
      if ((g != null && g.scanning) || (tab == ServersTab.lan && lan.scanning)) {
        return;
      }
      if ((_rowRefreshInFlight[key] ?? 0) > 0) {
        return;
      }
      final asked = r.askedMono;
      final answered = r.answeredMono;
      final last = asked != null && answered != null
          ? (asked > answered ? asked : answered)
          : (asked ?? answered);
      if (last != null) {
        final elapsed = _mono() - last;
        if (elapsed >= Duration.zero && elapsed < _ServersModelBase.rowRefreshCooldown) {
          return;
        }
      }
    }
    final gen = _rowRefreshGen;
    bool cancelled() => _disposed || _rowRefreshGen != gen;
    final ask = _askSent(r);
    _rowRefreshInFlight[key] = (_rowRefreshInFlight[key] ?? 0) + 1;
    try {
      final f = await net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (cancelled() || !_askTaken(r, ask)) {
        return;
      }
      final prevHumans = r.humans;
      final prevBots = r.bots;
      final prevSlots = r.slots;
      final prevAsked = r.asked;
      final at = now();
      final monoAt = _mono();
      if (f != null) {
        r.answer(f.copyWith(game: d.name), at: at, mono: monoAt);
      } else {
        r.silent(at: at, mono: monoAt);
      }
      final occChanged = r.humans != prevHumans || r.bots != prevBots || r.slots != prevSlots || r.asked != prevAsked;
      rowTouched(r, occupancyChanged: occChanged);
    } on Object {
      if (cancelled() || !_askTaken(r, ask)) {
        return;
      }
      r.silent(at: now(), mono: _mono());
      rowTouched(r);
    } finally {
      final left = (_rowRefreshInFlight[key] ?? 1) - 1;
      if (left <= 0) {
        _rowRefreshInFlight.remove(key);
      } else {
        _rowRefreshInFlight[key] = left;
      }
    }
  }

  /// Manual Quick refresh for WARDOGS: refreshes `/v1/snapshot` (ETag 304), then enriches rows in wave order:
  /// Wave 0: selected WARDOGS row(s) in `filtered` + visible viewport rows (`_viewportFirst .. _viewportFirst + _viewportVisible + 10`),
  /// including 0-player rows visible on screen regardless of list size.
  /// Wave 1: remaining filtered populated rows sorted by players DESC (empty rows only when `filtered.length <= 25`).
  /// When Wave 0 has no un-enriched rows left on a manual click, force-refreshes selected/visible viewport rows
  /// (bounded to viewport count). Capped at 60 rows, concurrency 4, 250 ms batch spacing, aborting on 429/403/503.
  Future<void> _wardogsQuickRefresh(GameList g, GameDef d) async {
    final preGen = g.scanGen;
    await refreshAll(purge: false);
    if (_disposed || g.scanGen != preGen + 1 || g.scanning || g.rows.isEmpty) {
      return;
    }
    if (g.incomplete || g.note.isNotEmpty) {
      return;
    }
    if (tab != ServersTab.internet || !identical(internetList, g)) {
      return;
    }
    if (_isWardogsRateLimited) {
      note = 'Weather lookup paused (rate limit).';
      _changed(view: false);
      return;
    }
    final filtered = List<ListRow>.of(view);
    if (filtered.isEmpty) {
      return;
    }
    final filteredSet = Set<ListRow>.identity()..addAll(filtered);
    final vLen = filtered.length;
    final rawFirst = _viewportSet ? _viewportFirst : (scroll[ServersTab.internet] ?? 0);
    final visStart = rawFirst.clamp(0, vLen);
    final visCount = _viewportVisible.clamp(1, _ServersModelBase.wardogsBatchMaxRows);
    final visEnd = (visStart + _viewportVisible).clamp(0, vLen);
    final bufEnd = (visEnd + 10).clamp(0, vLen);

    bool needsFetch(ListRow r) => _cachedWardogsDetail(r.key) == null;

    final wave0Visible = <ListRow>[];
    final wave0Seen = Set<ListRow>.identity();
    void addWave0Visible(ListRow r) {
      if (isWardogsRow(r) && filteredSet.contains(r) && wave0Seen.add(r)) {
        wave0Visible.add(r);
      }
    }

    final sel = selected;
    if (sel != null) {
      addWave0Visible(sel);
    }
    for (final r in selection) {
      addWave0Visible(r);
    }
    for (var i = visStart; i < visEnd; i++) {
      addWave0Visible(filtered[i]);
    }

    final wave0Buf = <ListRow>[];
    for (var i = visEnd; i < bufEnd; i++) {
      final r = filtered[i];
      if (isWardogsRow(r) && wave0Seen.add(r)) {
        wave0Buf.add(r);
      }
    }

    final wave0VisibleNeed = <ListRow>[
      for (final r in wave0Visible)
        if (needsFetch(r)) r,
    ];
    final wave0BufNeed = <ListRow>[
      for (final r in wave0Buf)
        if (needsFetch(r)) r,
    ];

    final includeEmpty = filtered.length <= 25;
    final wave1Pool = <ListRow>[
      for (final r in filtered)
        if (isWardogsRow(r) && !wave0Seen.contains(r) && (r.rec.players > 0 || includeEmpty) && needsFetch(r)) r,
    ]..sort((a, b) {
      final ap = a.rec.players > 0;
      final bp = b.rec.players > 0;
      if (ap != bp) return ap ? -1 : 1;
      return b.rec.players.compareTo(a.rec.players);
    });

    final forcedRows = Set<ListRow>.identity();
    final List<ListRow> combined;
    if (wave0VisibleNeed.isNotEmpty) {
      combined = <ListRow>[...wave0VisibleNeed, ...wave0BufNeed, ...wave1Pool];
    } else {
      final forced = wave0Visible.take(visCount).toList();
      forcedRows.addAll(forced);
      combined = <ListRow>[...forced, ...wave0BufNeed, ...wave1Pool];
    }

    final targets = combined.take(_ServersModelBase.wardogsBatchMaxRows).toList();
    if (targets.isEmpty) {
      return;
    }

    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen || tab != ServersTab.internet || !identical(internetList, g);
    g
      ..scanning = true
      ..quickScanning = true
      ..status = 'Fetching weather ...'
      ..asked = 0
      ..answered = 0
      ..listed = targets.length
      ..probeTarget = targets.length
      ..sharedCarrierScan = false;
    _changed();
    try {
      final res = await _runWardogsDetailBatch(
        targets,
        forceRefresh: false,
        forceRefreshFor: (r) => forcedRows.contains(r) || _cachedWardogsDetail(r.key) == null,
        cancelled: cancelled,
        onProgress: (asked, answered) {
          g
            ..asked = asked
            ..answered = answered;
          progressTick.value++;
        },
        setRateLimitNote: false,
      );
      if (!cancelled()) {
        if (res.rateLimited) {
          note = 'Weather lookup paused (rate limit).';
        }
        g.at = now();
        scheduleSaveCache(game: d.name, dirtyRows: res.answered);
      }
    } finally {
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..quickScanning = false
          ..status = ''
          ..listed = 0
          ..probeTarget = 0;
        _changed();
      }
    }
  }

  /// The row of an entry of the list or history [of] ([_entryKey]); an asked row keeps its answers across tabs.
  @override
  ListRow _entryRow(
    String of,
    String host,
    int port,
    int qport,
    String game,
    String title, {
    String invite = '',
    String joinCode = '',
  }) {
    final rows = _entryRows[of] ??= <String, ListRow>{};
    final cleanInvite = invite.trim();
    final row = rows.putIfAbsent(_ServersModelBase._entryRowKey(host, port, qport, game, invite: cleanInvite), () {
      // a saved entry of a Doom carrier shows under Doom until its answer tells the map (03 rule 20a)
      final shownGame = shownGameName(catalog, game, '');
      final isWd = cleanInvite.isNotEmpty &&
          validWardogsJoinUrl(cleanInvite) &&
          (shownGame.isEmpty || shownGame.toLowerCase() == 'wardogs' || catalog.byName(shownGame)?.key == 'wardogs');
      final rec = ServerRecord(
        name: title,
        game: isWd && shownGame.isEmpty ? 'WARDOGS' : shownGame,
        gameKey: isWd ? 'wardogs' : '',
        players: 0,
        max: 0,
        map: '',
        pingMs: 0,
        host: host,
        port: port,
        queryPort: qport,
        invite: cleanInvite,
        joinCode: joinCode,
      );
      final seeded = isWd ? _mergeWardogsCachedDetail(rec) : rec;
      return ListRow(
        seeded,
        query: Endpoint(host, qport > 0 ? qport : port),
        asked: isWd && seeded.max > 0,
        title: title,
      );
    });
    if (row.title != title) {
      row
        ..title = title
        ..rec = row.asked ? row.rec : row.rec.copyWith(name: title);
    }
    if (joinCode.isNotEmpty && row.rec.joinCode.isEmpty) {
      row.rec = row.rec.copyWith(joinCode: joinCode);
    }
    return row;
  }

  (String, int, ListEntry?, ListEntry?, int, int)? _listsEntriesKey;
  List<ListRow> _listsEntriesCache = const <ListRow>[];
  (int, HistoryItem?, HistoryItem?, int)? _historyEntriesKey;
  List<ListRow> _historyEntriesCache = const <ListRow>[];

  @override
  List<ListRow> _entriesOf(ServersTab t) {
    if (t == ServersTab.lists) {
      final cur = lists.current;
      final l = lists.entries(cur);
      final len = l.length;
      final first = len == 0 ? null : l[0];
      final last = len == 0 ? null : l[len - 1];
      final key = (cur, len, first, last, _listsRev, _entryMutRev);
      if (_listsEntriesKey == key) {
        return _listsEntriesCache;
      }
      _listsEntriesKey = key;
      final of = _entryKey(t);
      return _listsEntriesCache = [
        for (var i = 0; i < len; i++)
          _entryRow(of, l[i].host, l[i].port, l[i].qport, l[i].game, l[i].title, invite: l[i].invite, joinCode: l[i].joinCode)..no = i,
      ];
    }
    if (t == ServersTab.history) {
      final l = history.all;
      final len = l.length;
      final first = len == 0 ? null : l[0];
      final last = len == 0 ? null : l[len - 1];
      final key = (len, first, last, _entryMutRev);
      if (_historyEntriesKey == key) {
        return _historyEntriesCache;
      }
      _historyEntriesKey = key;
      return _historyEntriesCache = [
        for (var i = 0; i < len; i++)
          _entryRow(
            _ServersModelBase._historyKey,
            l[i].host,
            l[i].port,
            l[i].qport,
            l[i].game,
            l[i].title,
            invite: l[i].invite,
            joinCode: l[i].joinCode,
          )..no = i,
      ];
    }
    return const [];
  }

  /// Asks the entries of the open list (L26): [all] every entry, else those not asked within `servers.refreshSeconds`,
  /// 400 at most: the next check asks the rest.
  @override
  Future<void> refreshEntries({bool all = false}) async {
    if (tab != ServersTab.lists && tab != ServersTab.history) {
      return;
    }
    final key = _entryKey(tab);
    if (_entryRuns[key]?.running ?? false) {
      return;
    }
    final from = tab;
    final listName = from == ServersTab.lists ? lists.current : null;
    final gap = refreshSeconds(settings.get('servers.refreshSeconds'));
    final t = now();
    bool isAskableEntry(ListRow r) {
      if (isWardogsRow(r)) return true;
      if (r.rec.invite.isNotEmpty && r.rec.host.isEmpty) return true;
      return net.canAsk(catalog.byName(r.rec.game));
    }

    final entries = _entriesOf(tab);
    final due = <ListRow>[];
    for (final r in entries) {
      if (!isAskableEntry(r)) {
        if (all) r.pending = false;
        continue;
      }
      if (!all && r.askedAt != null && _age(r.askedAt!, at: t) < gap) {
        continue;
      }
      due.add(r);
      if (!all && due.length >= refreshEntriesMax) {
        break;
      }
    }
    if (due.isEmpty) {
      return;
    }
    final run = _EntryRun(due);
    bool cancelled() => _disposed || !run.running;
    bool wdCancelled() =>
        cancelled() || tab != from || (from == ServersTab.lists && lists.current != listName);
    if (all) {
      for (final r in due) {
        r.pending = true;
      }
    }
    _entryRuns[key] = run;
    _changed();
    const refreshEntriesParallel = 24;
    Map<String, List<ListEntry>>? missingByKey;
    if (from == ServersTab.lists && listName != null) {
      final entries = lists.entries(listName);
      for (var i = 0; i < entries.length; i++) {
        final e = entries[i];
        if (e.game.isEmpty) {
          (missingByKey ??= <String, List<ListEntry>>{}).putIfAbsent(rowKey(e.host, e.port), () => <ListEntry>[]).add(e);
        }
      }
    }
    var listsDirty = false;
    final udpDue = <ListRow>[];
    final wdDue = <ListRow>[];
    final monoNow = _mono();
    for (final r in due) {
      if (isWardogsRow(r)) {
        wdDue.add(r);
      } else if (r.rec.invite.isNotEmpty && r.rec.host.isEmpty) {
        // Non-WARDOGS invite-only rows (SS14, OpenTTD) cannot be UDP-probed; keep online and skip.
        r
          ..pending = false
          ..askedAt = t
          ..askedMono = monoNow;
      } else {
        udpDue.add(r);
      }
    }
    try {
      Future<void> runUdp() async {
        if (udpDue.isEmpty) {
          return;
        }
        var next = 0;
        final workers = udpDue.length < refreshEntriesParallel ? udpDue.length : refreshEntriesParallel;
        Future<void> worker() async {
          while (true) {
            if (cancelled()) {
              return;
            }
            final i = next++;
            if (i >= udpDue.length) {
              return;
            }
            await _askEntry(
              udpDue[i],
              cancelled: cancelled,
              within: from,
              listName: listName,
              missingByKey: missingByKey,
              onListDirty: () => listsDirty = true,
            );
            if (cancelled()) {
              return;
            }
            final m = _mono();
            if (_lastProgress == null || (m - _lastProgress!).inMilliseconds >= 200) {
              _lastProgress = m;
              rowsTick.value++;
            }
          }
        }

        await Future.wait(<Future<void>>[for (var i = 0; i < workers; i++) worker()]);
      }

      Future<void> runWardogs() async {
        if (wdDue.isEmpty) {
          return;
        }
        if (_isWardogsRateLimited) {
          final at = now();
          final m = _mono();
          for (final r in wdDue) {
            r
              ..pending = false
              ..askedAt = at
              ..askedMono = m;
          }
          return;
        }
        await _runWardogsDetailBatch(
          wdDue,
          forceRefresh: all,
          cancelled: wdCancelled,
          onRowDone: (r, detail) {
            if (detail != null) {
              _orderDirty = true;
              _entryMutRev++;
            }
          },
          onProgress: (_, _) {
            final m = _mono();
            if (_lastProgress == null || (m - _lastProgress!).inMilliseconds >= 200) {
              _lastProgress = m;
              rowsTick.value++;
            }
          },
        );
      }

      if (udpDue.isNotEmpty && wdDue.isNotEmpty) {
        await Future.wait(<Future<void>>[runUdp(), runWardogs()]);
      } else if (wdDue.isNotEmpty) {
        await runWardogs();
      } else {
        await runUdp();
      }
    } finally {
      if (listsDirty && !_disposed) {
        saveLists();
      }
      if (!_disposed && run.running) {
        run.running = false;
        for (final r in due) {
          r.pending = false;
        }
        _entryRefreshed[key] = now();
        _changed();
      }
      if (identical(_entryRuns[key], run) && !run.running) {
        _entryRuns.remove(key);
      }
    }
  }

  /// Asks one row's server; true when it answered.
  Future<bool> _askEntry(
    ListRow r, {
    bool Function()? cancelled,
    void Function()? onListDirty,
    ServersTab? within,
    String? listName,
    Map<String, List<ListEntry>>? missingByKey,
  }) async {
    if (cancelled?.call() ?? false) {
      return false;
    }
    if (r.rec.invite.isNotEmpty && r.rec.host.isEmpty) {
      r.pending = false;
      return false;
    }
    final d = catalog.byName(r.rec.game);
    if (!net.canAsk(d)) {
      r
        ..pending = false
        ..askedAt = now()
        ..askedMono = _mono();
      return false;
    }
    final ask = _askSent(r);
    try {
      final f = await net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (cancelled?.call() ?? false) {
        return false;
      }
      if (!_askTaken(r, ask)) {
        return r.online;
      }
      if (f == null) {
        r.silent(at: now(), mono: _mono());
        _orderDirty = true;
        return false;
      }
      final hadGame = r.rec.game.isNotEmpty;
      final game = shownGameName(catalog, catalog.byName(f.game)?.name ?? d?.name ?? f.game, f.map, iwad: f.raw?['iwad'] ?? '');
      r.answer(f.copyWith(game: game), at: now(), mono: _mono());
      _orderDirty = true;
      _entryMutRev++;
      // An entry without its game takes the game of its answer.
      if (!hadGame && (within ?? tab) == ServersTab.lists && game.isNotEmpty) {
        var dirty = false;
        final list = listName ?? lists.current;
        final rows = _entryRows[_ServersModelBase._listKey(list)];
        final targets = missingByKey != null
            ? (missingByKey[r.key] ?? const <ListEntry>[])
            : lists.entries(list);
        for (final e in targets) {
          if (e.game.isEmpty && rowKey(e.host, e.port) == r.key) {
            final was = _ServersModelBase._entryRowKey(e.host, e.port, e.qport, e.game);
            if (!lists.fill(e, game: game, title: e.title.isEmpty ? plainText(f.name) : e.title)) {
              continue;
            }
            // the row goes on with the entry it belongs to
            if (rows != null && identical(rows[was], r)) {
              rows
                ..remove(was)
                ..[_ServersModelBase._entryRowKey(e.host, e.port, e.qport, e.game)] = r;
            }
            dirty = true;
          }
        }
        if (dirty) {
          if (onListDirty != null) {
            onListDirty();
          } else {
            saveLists();
          }
        }
      }
      return true;
    } on Object {
      if (cancelled?.call() ?? false) {
        return false;
      }
      if (!_askTaken(r, ask)) {
        return r.online;
      }
      if (!hostHasQueries) {
        // the feed could not be asked: that says nothing about the server, the row stays as it was
        r.pending = false;
        return false;
      }
      r.silent(at: now(), mono: _mono());
      _orderDirty = true;
      return false;
    }
  }

  void stopAutoRefresh() {
    _autoRefreshWanted = false;
    _autoRefreshActive = false;
    _auto?.cancel();
    _auto = null;
    _cancelViewportRefresh();
    _cancelLanRediscovery(markPending: false);
    _unfocusPauseTimer?.cancel();
    _unfocusPauseTimer = null;
  }

  /// Starts the 10 s check of Lists and History (L26).
  /// The first look at the saved tab: a start on Lan searches at once, on All games.
  void openSavedTab() {
    if (tab == ServersTab.lists || tab == ServersTab.history) {
      // 05 L24: Lists and History start on All games
      _allGamesOn(tab);
      _changed();
      return;
    }
    if (tab == ServersTab.internet) {
      if (game.isNotEmpty && internetList != null) {
        final g = internetList!;
        final d = catalog.byName(ServersModel.realOf(game).$1);
        if (supportsViewportRefresh(d)) {
          unawaited(refreshViewportIfStale());
        } else {
          final since = g.lastAuto ?? g.at;
          final maxRows = hostHasQueries && d != null && _hasUdpCarrier(d) ? autoQuickNonViewportRowsMax : autoQuickRowsMax;
          if (!g.scanning && since != null && autoQuickRefresh(g.rows.length, _age(since), maxRows: maxRows)) {
            g.lastAuto = now();
            unawaited(quickRefresh(auto: true));
          }
        }
      }
      return;
    }
    if (tab != ServersTab.lan || lan.scanning) {
      return;
    }
    _allGamesOn(ServersTab.lan);
    unawaited(searchLan(purge: false));
  }

  void startAutoRefresh() {
    _autoRefreshActive = true;
    _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
    _syncPeriodicViewportTimer();
    _scheduleLanRediscovery();
  }

}
