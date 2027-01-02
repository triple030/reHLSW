part of 'servers_model.dart';

/// Filtering, sorting, and incremental view updates for [ServersModel].
mixin _ServersModelFilter on _ServersModelBase {
  GameList? _l4d2ClusterSource() => tab == ServersTab.internet ? internetList : _internet['Left 4 Dead 2'];

  @override
  ServerFilter get filter {
    final (real, rawMod) = _ServersModelBase.realOf(game);
    final isWd = isWardogsGame;
    final wdTier = isWd ? _wardogsTierFilterValue(fVersion) : '';
    final l4d2Official = l4d2OfficialFilterAvailable && fL4d2Official;
    final inet = l4d2Official ? _l4d2ClusterSource() : null;
    inet?._ensureStats(catalog: catalog, templates: _joinTemplates);
    return ServerFilter()
      ..game = tab == ServersTab.internet ? '' : real
      ..mod = isWd ? '' : rawMod
      ..wardogsTier = wdTier
      ..wardogsRegion = ''
      ..name = fName
      // 05 L18a: behind Quick add the field filters no map
      ..map = quickAdd && classicBar ? '' : fMap
      ..version = wdTier.isNotEmpty ? '' : fVersion
      ..mode = fMode
      ..geoRegion = geoRegionFilterAvailable && !geoCountryFilterActive ? fGeoRegion : ''
      ..geoCountry = geoCountryFilterActive ? fGeoCountry : ''
      ..maxLatency = isWardogsGame || !hostHasQueries ? 0 : fLatency
      ..minPlayers = fMinPlayers
      ..maxPlayers = fMaxPlayers
      ..notFull = fNotFull
      ..noPassword = fNoPassword
      ..noBots = !isWardogsGame && !l4d2OfficialFilterAvailable && fNoBots
      ..wdLimitedGear = isWardogsGame && fWdLimitedGear
      ..wdInfantryOnly = isWardogsGame && fWdInfantryOnly
      ..wdHardcore = isWardogsGame && fWdHardcore
      ..l4d2OfficialOnly = l4d2Official
      ..valveClusterIps = inet?._valveClusterIps ?? const <String>{}
      // 05 L9: every tab
      ..hideDead = hideDead
      ..noPingIsDead = hostHasQueries && tab == ServersTab.internet;
  }

  @override
  List<ListRow> get _source => switch (tab) {
    ServersTab.internet => internetList?.rows ?? const [],
    ServersTab.lists || ServersTab.history => _entriesOf(tab),
    ServersTab.lan => lan.rows,
  };

  static ServerRow _rowOfListRow(ListRow r) => r.row;

  List<ListRow> _sortByNo(List<ListRow> rows, {required bool asc}) {
    final n = rows.length;
    if (n <= 1) return List<ListRow>.of(rows);
    var alreadyAsc = true;
    var minNo = rows[0].no;
    var maxNo = minNo;
    var prev = minNo;
    for (var i = 1; i < n; i++) {
      final v = rows[i].no;
      if (v < prev) alreadyAsc = false;
      if (v < minNo) minNo = v;
      if (v > maxNo) maxNo = v;
      prev = v;
    }
    if (alreadyAsc) {
      return asc ? List<ListRow>.of(rows) : rows.reversed.toList();
    }
    if (minNo >= 0 && maxNo < n * 2 + 64) {
      final slots = List<ListRow?>.filled(maxNo + 1, null);
      var unique = true;
      for (var i = 0; i < n; i++) {
        final r = rows[i];
        if (slots[r.no] != null) {
          unique = false;
          break;
        }
        slots[r.no] = r;
      }
      if (unique) {
        final out = List<ListRow>.filled(n, rows[0]);
        var pos = 0;
        if (asc) {
          for (var i = minNo; i <= maxNo; i++) {
            final r = slots[i];
            if (r != null) out[pos++] = r;
          }
        } else {
          for (var i = maxNo; i >= minNo; i--) {
            final r = slots[i];
            if (r != null) out[pos++] = r;
          }
        }
        return out;
      }
    }
    final by = List<ListRow>.of(rows)..sort((a, b) => a.no.compareTo(b.no));
    return asc ? by : by.reversed.toList();
  }

  int _compareWardogsRegion(ListRow a, ListRow b, {required bool asc}) {
    final ra = a.row.wardogsRegionFold;
    final rb = b.row.wardogsRegionFold;
    if (ra.isEmpty != rb.isEmpty) {
      return ra.isEmpty ? 1 : -1;
    }
    final byRegion = asc ? ra.compareTo(rb) : rb.compareTo(ra);
    if (byRegion != 0) return byRegion;
    final byPlayers = b.rec.players.compareTo(a.rec.players);
    if (byPlayers != 0) return byPlayers;
    final byName = compareNatural(a.row.plainFold, b.row.plainFold);
    if (byName != 0) return byName;
    return a.no.compareTo(b.no);
  }

  static int _compareEmptyLast(String a, String b, int sign) {
    final ae = a.isEmpty, be = b.isEmpty;
    if (ae != be) return ae ? 1 : -1;
    return a.compareTo(b) * sign;
  }

  String Function(ListRow) _metaCellGetter(String column) => switch (column) {
    'anticheat' => antiCheatCellOf,
    'addons' => addonsCellOf,
    _ => limitsCellOf,
  };

  List<ListRow> _sortMetaList(List<ListRow> rows, String column, bool asc) {
    final n = rows.length;
    if (n <= 1) return List<ListRow>.of(rows);
    final sign = asc ? 1 : -1;
    final getter = _metaCellGetter(column);
    final foldCache = <String, String>{};
    final keys = List<String>.filled(n, '', growable: false);
    final nos = List<int>.filled(n, 0, growable: false);
    for (var i = 0; i < n; i++) {
      final r = rows[i];
      final v = getter(r);
      keys[i] = foldCache[v] ??= sortFold(v);
      nos[i] = r.no;
    }
    final idx = List<int>.generate(n, (i) => i, growable: false);
    idx.sort((i, j) {
      final v = _compareEmptyLast(keys[i], keys[j], sign);
      if (v != 0) return v;
      final t = nos[i].compareTo(nos[j]);
      return t != 0 ? t : i - j;
    });
    return List<ListRow>.generate(n, (i) => rows[idx[i]]);
  }

  int Function(ListRow a, ListRow b) _metaRowComparator(String column, bool asc) {
    final sign = asc ? 1 : -1;
    final getter = _metaCellGetter(column);
    final foldCache = <String, String>{};
    String keyOf(ListRow r) {
      final v = getter(r);
      return foldCache[v] ??= sortFold(v);
    }

    return (a, b) {
      final v = _compareEmptyLast(keyOf(a), keyOf(b), sign);
      return v != 0 ? v : a.no.compareTo(b.no);
    };
  }

  List<ListRow> _sortList(List<ListRow> rows, {bool alreadyInSourceOrder = false}) {
    if (sortColumn == '#') {
      // 05 L15b: arrival order, on Lists the list's own order
      return _sortByNo(rows, asc: sortAsc);
    }
    if (tab == ServersTab.history && sortColumn == 'version') {
      // 05 L22d: the Last connected column sorts by the last join; the entries come newest first
      if (alreadyInSourceOrder) {
        return sortAsc ? rows.reversed.toList() : rows;
      }
      return _sortByNo(rows, asc: !sortAsc);
    }
    if (isWardogsGame && sortColumn == 'country') {
      return List<ListRow>.of(rows)..sort((a, b) => _compareWardogsRegion(a, b, asc: sortAsc));
    }
    if (sortColumn == 'anticheat' || sortColumn == 'addons' || sortColumn == 'limits') {
      return _sortMetaList(rows, sortColumn, sortAsc);
    }
    return sortByRows<ListRow>(
      rows,
      _rowOfListRow,
      sortColumn,
      sortAsc,
      catalog,
      gameOf: _cellOf,
    );
  }

  /// The rows shown: filters, fakes hidden on Internet, sorted (L15); Lists keep the list order unless sorted.
  @override
  List<ListRow> get view {
    if (!_viewDirty) {
      return _view;
    }
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final reason = _viewRebuildReason;
    _lastFilterMs = 0;
    _lastSortMs = 0;
    final out = _buildView();
    if (DebugLog.enabled && sw != null) {
      final ms = sw.elapsedMilliseconds;
      if (ms >= 8 || _lastFilterMs > 0 || _lastSortMs > 0) {
        final fPart = _lastFilterMs > 0 ? ' filterMs=$_lastFilterMs' : '';
        final sPart = _lastSortMs > 0 ? ' sortMs=$_lastSortMs' : '';
        DebugLog.log(
          'ui',
          'rebuild game=$debugGameKey reason=$reason rows=${out.length}/${_source.length} ms=$ms$fPart$sPart',
        );
      }
    }
    return out;
  }

  List<ListRow> _buildView() {
    if (_sortOnly) {
      final sortSw = DebugLog.enabled ? (Stopwatch()..start()) : null;
      final flip = _flipOnly;
      _sortOnly = false;
      _flipOnly = false;
      if (flip) {
        if (sortColumn == '#' || (tab == ServersTab.history && sortColumn == 'version')) {
          _view = _view.reversed.toList();
        } else if (isWardogsGame && sortColumn == 'country') {
          _view = _sortList(_view);
        } else if (sortColumn == 'anticheat' || sortColumn == 'addons' || sortColumn == 'limits') {
          _view = _sortMetaList(_view, sortColumn, sortAsc);
        } else {
          _view = reverseSortedByRows<ListRow>(
            _view,
            _rowOfListRow,
            sortColumn,
            catalog,
            gameOf: _cellOf,
          );
        }
      } else {
        _view = _sortList(_view);
      }
      if (sortSw != null) {
        _lastSortMs = sortSw.elapsedMilliseconds;
      }
      _orderDirty = false;
      _touchedRows.clear();
      _viewDirty = false;
      return _view;
    }
    final f = filter;
    final clusterVer = f.l4d2OfficialOnly ? (_l4d2ClusterSource()?._valveClusterVersion ?? -1) : -1;
    final valveClustersChanged = f.l4d2OfficialOnly && clusterVer != _lastValveClusterVersion;
    _lastValveClusterVersion = clusterVer;
    if (_narrowOnly && !valveClustersChanged) {
      final filterSw = DebugLog.enabled ? (Stopwatch()..start()) : null;
      _narrowOnly = false;
      final old = _view;
      final next = <ListRow>[];
      final epoch = _bumpViewEpoch();
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < old.length; i++) {
        final r = old[i];
        if (f.match(r.row, catalog, pending: r.pending)) {
          next.add(r);
          if (!r.pending) live++;
          final p = _ServersModelBase._visibleRowPlayers(r);
          players += p;
          if (r.rec.queue > 0) queued++;
          _stampRowStats(r, epoch, visiblePlayers: p);
        }
      }
      if (filterSw != null) {
        _lastFilterMs = filterSw.elapsedMilliseconds;
      }
      _view = next;
      _visibleLiveCount = live;
      _visiblePlayerCount = players;
      _visibleQueueCount = queued;
      _visibleStatsDirty = false;
      ServersModel.viewWork += old.length + _view.length;
      _viewDirty = false;
      // Narrow cached fake matches when available; otherwise [counts] recomputes lazily.
      if (tab == ServersTab.internet && hideFake && _fakeMatchRows != null) {
        _fakeMatchRows!.removeWhere((r) => !f.match(r.row, catalog, pending: r.pending));
        _fakeMatchesCache = _fakeMatchRows!.length;
        final g = internetList;
        _counts = (_view.length, g == null ? 0 : _fakeMatchesCache! + g.leftOut);
      }
      return _view;
    }
    if (valveClustersChanged) {
      _narrowOnly = false;
      _orderDirty = true;
    }
    final patch = valveClustersChanged ? null : _patch;
    _patch = null;
    final source = _source;
    // a few changed rows go in by binary search; many (a whole source list at once) take the whole sort
    if (!_orderDirty && patch != null && tab == ServersTab.internet && (patch.length + _touchedRows.length) * 8 <= source.length) {
      if (_touchedRows.isNotEmpty) {
        patch.addAll(_touchedRows);
        _touchedRows.clear();
      }
      _view = _merged(_view, patch, f);
      _viewDirty = false;
      if (!hideFake) {
        _fakeMatchRows = null;
        _fakeMatchesCache = 0;
        _counts = (_view.length, 0);
      } else if (_fakeMatchRows != null) {
        final fastHideDead = hideDead;
        final fakeRows = _fakeMatchRows!;
        for (final r in patch) {
          if (r.fake != null) {
            final pendingWithMeta = r.pending && (r.rec.name.isNotEmpty || r.rec.map.isNotEmpty);
            final deadHidden = fastHideDead && (!r.online || (hostHasQueries && r.rec.pingMs <= 0 && r.rec.invite.isEmpty && !pendingWithMeta));
            if (!deadHidden && f.match(r.row, catalog, pending: r.pending)) {
              fakeRows.add(r);
            } else {
              fakeRows.remove(r);
            }
          } else {
            fakeRows.remove(r);
          }
        }
        _fakeMatchesCache = fakeRows.length;
        final g = internetList;
        _counts = (_view.length, g == null ? 0 : _fakeMatchesCache! + g.leftOut);
      } else {
        _counts = null;
        _fakeMatchesCache = null;
      }
      return _view;
    }
    final internet = tab == ServersTab.internet;
    final countFakes = internet && hideFake;
    final checkIgnored = tab != ServersTab.lists && ignored.length > 0;
    final checkInstalled = !internet && scanInstalledOnly;
    final inst = checkInstalled ? installedGames?.call() : null;
    final fastHideDead = hideDead;
    final rows = <ListRow>[];
    final fakeRows = countFakes ? Set<ListRow>.identity() : null;
    final epoch = _bumpViewEpoch();
    var live = 0;
    var players = 0;
    var queued = 0;
    final phaseSw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    for (var i = 0; i < source.length; i++) {
      final r = source[i];
      final pendingWithMeta = r.pending && (r.rec.name.isNotEmpty || r.rec.map.isNotEmpty);
      if (fastHideDead && (!r.online || (hostHasQueries && internet && r.rec.pingMs <= 0 && r.rec.invite.isEmpty && !pendingWithMeta))) {
        continue;
      }
      if (countFakes && r.fake != null) {
        if (f.match(r.row, catalog, pending: r.pending)) {
          fakeRows!.add(r);
        }
        continue;
      }
      if (checkIgnored && ignored.contains(r.key)) {
        continue;
      }
      if (inst != null && !inst.contains(_ServersModelBase.realOf(r.rec.game).$1)) {
        continue;
      }
      if (f.match(r.row, catalog, pending: r.pending)) {
        rows.add(r);
        if (!r.pending) live++;
        final p = _ServersModelBase._visibleRowPlayers(r);
        players += p;
        if (r.rec.queue > 0) queued++;
        _stampRowStats(r, epoch, visiblePlayers: p);
      }
    }
    if (phaseSw != null) {
      _lastFilterMs = phaseSw.elapsedMilliseconds;
      phaseSw.reset();
    }
    ServersModel.viewWork += source.length + rows.length;
    final sorted = _sortList(rows, alreadyInSourceOrder: true);
    if (phaseSw != null) {
      _lastSortMs = phaseSw.elapsedMilliseconds;
    }
    _view = sorted;
    _visibleLiveCount = live;
    _visiblePlayerCount = players;
    _visibleQueueCount = queued;
    _visibleStatsDirty = false;
    _orderDirty = false;
    _touchedRows.clear();
    _viewDirty = false;
    if (internet) {
      _fakeMatchRows = fakeRows;
      final fakeMatches = fakeRows?.length ?? 0;
      _fakeMatchesCache = countFakes ? fakeMatches : 0;
      final g = internetList;
      _counts = (sorted.length, !countFakes || g == null ? 0 : fakeMatches + g.leftOut);
    } else {
      _fakeMatchRows = null;
      _fakeMatchesCache = null;
      _counts = (sorted.length, 0);
    }
    return _view;
  }

  /// 05 L0: the view after a stream flush without a whole sort or intermediate kept copy: the changed rows leave it,
  /// those the filters keep go back in by skip-aware binary search directly over [old].
  List<ListRow> _merged(List<ListRow> old, Set<ListRow> changed, ServerFilter f) {
    final oldLen = old.length;
    var removed = 0;
    for (var i = 0; i < oldLen; i++) {
      if (changed.contains(old[i])) {
        removed++;
      }
    }
    final keptLen = oldLen - removed;
    final checkIgnored = ignored.length > 0;
    final add = <ListRow>[];
    for (final r in changed) {
      if (hideFake && r.fake != null) continue;
      if (checkIgnored && ignored.contains(r.key)) continue;
      if (f.match(r.row, catalog, pending: r.pending)) add.add(r);
    }
    ServersModel.viewWork += changed.length + add.length;
    if (add.isEmpty) {
      if (removed == 0) {
        return old;
      }
      if (keptLen == 0) {
        _bumpViewEpoch();
        _visibleLiveCount = 0;
        _visiblePlayerCount = 0;
        _visibleQueueCount = 0;
        _visibleStatsDirty = false;
        return const <ListRow>[];
      }
      final out = List<ListRow>.filled(keptLen, old[0]);
      final epoch = _bumpViewEpoch();
      var pos = 0;
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < oldLen; i++) {
        final r = old[i];
        if (!changed.contains(r)) {
          out[pos++] = r;
          if (!r.pending) live++;
          final p = _ServersModelBase._visibleRowPlayers(r);
          players += p;
          if (r.rec.queue > 0) queued++;
          _stampRowStats(r, epoch, visiblePlayers: p);
        }
      }
      _visibleLiveCount = live;
      _visiblePlayerCount = players;
      _visibleQueueCount = queued;
      _visibleStatsDirty = false;
      return out;
    }
    final List<ListRow> sorted;
    final int Function(ListRow a, ListRow b) cmp;
    if (sortColumn == '#') {
      sorted = List<ListRow>.of(add)..sort((a, b) => sortAsc ? a.no.compareTo(b.no) : b.no.compareTo(a.no));
      cmp = (a, b) {
        ServersModel.viewWork++;
        return sortAsc ? a.no.compareTo(b.no) : b.no.compareTo(a.no);
      };
    } else if (isWardogsGame && sortColumn == 'country') {
      sorted = List<ListRow>.of(add)..sort((a, b) => _compareWardogsRegion(a, b, asc: sortAsc));
      cmp = (a, b) {
        ServersModel.viewWork++;
        return _compareWardogsRegion(a, b, asc: sortAsc);
      };
    } else if (sortColumn == 'anticheat' || sortColumn == 'addons' || sortColumn == 'limits') {
      final metaCmp = _metaRowComparator(sortColumn, sortAsc);
      sorted = _sortMetaList(add, sortColumn, sortAsc);
      cmp = (a, b) {
        ServersModel.viewWork++;
        return metaCmp(a, b);
      };
    } else {
      sorted = sortByRows<ListRow>(
        add,
        _rowOfListRow,
        sortColumn,
        sortAsc,
        catalog,
        gameOf: _cellOf,
      );
      final rowCmp = rowComparator(
        sortColumn,
        sortAsc,
        catalog,
        gameOf: _cellOf,
      );
      cmp = (a, b) {
        ServersModel.viewWork++;
        return rowCmp(a.row, b.row);
      };
    }
    ServersModel.viewWork += add.length;
    if (keptLen == 0) {
      final epoch = _bumpViewEpoch();
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < sorted.length; i++) {
        final r = sorted[i];
        if (!r.pending) live++;
        final p = _ServersModelBase._visibleRowPlayers(r);
        players += p;
        if (r.rec.queue > 0) queued++;
        _stampRowStats(r, epoch, visiblePlayers: p);
      }
      _visibleLiveCount = live;
      _visiblePlayerCount = players;
      _visibleQueueCount = queued;
      _visibleStatsDirty = false;
      return sorted;
    }
    final out = List<ListRow>.filled(keptLen + sorted.length, sorted[0]);
    var outPos = 0;
    var from = 0;
    if (removed == 0) {
      final curEpoch = _viewEpoch;
      var addLive = 0;
      var addPlayers = 0;
      var addQueued = 0;
      for (var si = 0; si < sorted.length; si++) {
        final r = sorted[si];
        var lo = from, hi = oldLen;
        while (lo < hi) {
          final mid = (lo + hi) >> 1;
          if (cmp(old[mid], r) <= 0) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        final run = lo - from;
        if (run > 0) {
          out.setRange(outPos, outPos + run, old, from);
          outPos += run;
        }
        out[outPos++] = r;
        if (!r.pending) addLive++;
        final p = _ServersModelBase._visibleRowPlayers(r);
        addPlayers += p;
        if (r.rec.queue > 0) addQueued++;
        if (!_visibleStatsDirty) {
          _stampRowStats(r, curEpoch, visiblePlayers: p);
        }
        from = lo;
      }
      final tail = oldLen - from;
      if (tail > 0) {
        out.setRange(outPos, outPos + tail, old, from);
      }
      if (!_visibleStatsDirty) {
        _visibleLiveCount += addLive;
        _visiblePlayerCount += addPlayers;
        _visibleQueueCount += addQueued;
      }
      return out;
    }
    final epoch = _bumpViewEpoch();
    var live = 0;
    var players = 0;
    var queued = 0;
    for (var si = 0; si < sorted.length; si++) {
      final r = sorted[si];
      // Skip-aware binary search over [old]: elements in [changed] have mutated keys and are bypassed.
      var lo = from, hi = oldLen;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        var probe = mid;
        while (probe < hi && changed.contains(old[probe])) {
          probe++;
        }
        if (probe == hi) {
          hi = mid;
        } else if (cmp(old[probe], r) <= 0) {
          lo = probe + 1;
        } else {
          hi = mid;
        }
      }
      for (var k = from; k < lo; k++) {
        final o = old[k];
        if (!changed.contains(o)) {
          out[outPos++] = o;
          if (!o.pending) live++;
          final p = _ServersModelBase._visibleRowPlayers(o);
          players += p;
          if (o.rec.queue > 0) queued++;
          _stampRowStats(o, epoch, visiblePlayers: p);
        }
      }
      out[outPos++] = r;
      if (!r.pending) live++;
      final rp = _ServersModelBase._visibleRowPlayers(r);
      players += rp;
      if (r.rec.queue > 0) queued++;
      _stampRowStats(r, epoch, visiblePlayers: rp);
      from = lo;
    }
    for (var k = from; k < oldLen; k++) {
      final o = old[k];
      if (!changed.contains(o)) {
        out[outPos++] = o;
        if (!o.pending) live++;
        final p = _ServersModelBase._visibleRowPlayers(o);
        players += p;
        if (o.rec.queue > 0) queued++;
        _stampRowStats(o, epoch, visiblePlayers: p);
      }
    }
    _visibleLiveCount = live;
    _visiblePlayerCount = players;
    _visibleQueueCount = queued;
    _visibleStatsDirty = false;
    return out;
  }

  /// "N servers (M fake hidden)" numbers (L23, F11): shown rows and the fakes matching the filters plus the left out ones.
  @override
  (int, int) get counts {
    final v = view.length;
    final have = _counts;
    if (have != null) {
      return have;
    }
    if (tab != ServersTab.internet) {
      return _counts = (v, 0);
    }
    final f = filter;
    final g = internetList;
    if (!hideFake || g == null) {
      _fakeMatchRows = null;
      _fakeMatchesCache = 0;
      return _counts = (v, 0);
    }
    g._ensureStats(catalog: catalog, templates: _joinTemplates);
    if (g._fakeCountCache == 0) {
      _fakeMatchRows = Set<ListRow>.identity();
      _fakeMatchesCache = 0;
      return _counts = (v, g.leftOut);
    }
    final fakeRows = Set<ListRow>.identity();
    for (var i = 0; i < g.rows.length; i++) {
      final r = g.rows[i];
      if (r.fake != null && f.match(r.row, catalog, pending: r.pending)) {
        fakeRows.add(r);
      }
    }
    _fakeMatchRows = fakeRows;
    _fakeMatchesCache = fakeRows.length;
    return _counts = (v, fakeRows.length + g.leftOut);
  }

  /// The right part of the button row (L23 vector).
  (String, String?) get countLine {
    final at = switch (tab) {
      ServersTab.internet => internetList?.at,
      ServersTab.lan => lan.at,
      _ => _entryRefreshed[_entryKey(tab)],
    };
    String two(int n) => n.toString().padLeft(2, '0');
    final time = at == null ? '-' : '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    if (tab == ServersTab.lists) {
      final l = view;
      final games = {
        for (final r in l)
          if (r.rec.game.isNotEmpty) r.rec.game.toLowerCase(),
      }.length;
      return countTextVector(tab: 'Lists', entries: l.length, games: games, at: time);
    }
    final (shown, fakes) = counts;
    return countTextVector(tab: tab.label, shown: shown, fakeHidden: fakes, at: time);
  }

  /// Version choices of the rows (L10), plus `Client: <label>` entries for reHLDSWON joinable clients; kept until the rows change.
  List<String> get versions => _versions ??= _versionChoices();

  List<String> _versionChoices() {
    final source = _source;
    final seenRaw = <String>{};
    final normalized = <String>[];
    final seenClients = <String>{};
    final clientTokens = <String>[];
    var hasQuake2 = false;
    for (var i = 0; i < source.length; i++) {
      final row = source[i];
      final rec = row.rec;
      final isQ2 = rec.game == 'Quake 2' || rec.gameKey == 'quake2';
      if (isQ2) hasQuake2 = true;
      var v = effectiveRecordVersion(rec);
      if (v.isEmpty && isWardogsGame) {
        final t = row.row.wardogsTier;
        if (t == 'official') {
          v = 'Official';
        } else if (t == 'community') {
          v = 'Community';
        }
      }
      if (v.isNotEmpty && seenRaw.add(isQ2 ? 'q2\u0000$v' : v)) {
        normalized.add(normalizeFilterVersion(v, catalog, game: isQ2 ? 'Quake 2' : ''));
      }
      final clients = rec.rehldsWon?.clients;
      if (clients != null) {
        for (final t in clients) {
          if (seenClients.add(t)) clientTokens.add(t);
        }
      }
    }
    final selectedGame = _ServersModelBase.realOf(game).$1;
    final String curVer;
    if (fVersion.isEmpty) {
      curVer = '';
    } else if (selectedGame == 'Quake 2') {
      curVer = normalizeFilterVersion(fVersion, catalog, game: 'Quake 2');
    } else {
      final nonQ2 = normalizeFilterVersion(fVersion, catalog);
      final q2Norm = hasQuake2 ? cleanQ2Version(nonQ2) : nonQ2;
      if (q2Norm != nonQ2) {
        final nonQ2Low = nonQ2.toLowerCase();
        final q2NormLow = q2Norm.toLowerCase();
        final hasNonQ2 = normalized.any((v) => v.toLowerCase() == nonQ2Low);
        final hasQ2Norm = normalized.any((v) => v.toLowerCase() == q2NormLow);
        curVer = (!hasNonQ2 && hasQ2Norm) ? q2Norm : nonQ2;
      } else {
        curVer = nonQ2;
      }
    }
    final base = versionChoices(normalized, curVer);
    if (clientTokens.isEmpty) return base;
    // Order known tokens by canonical spec order (CS 1.6 -> CS 1.0 -> Betas -> Steam/HL), unknowns alphabetically after.
    final specOrder = wonClientSpecs.keys.toList();
    clientTokens.sort((a, b) {
      final ia = specOrder.indexOf(a);
      final ib = specOrder.indexOf(b);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return a.compareTo(b);
    });
    final clientOpts = [for (final t in clientTokens) '$clientFilterPrefix${wonClientLabel(t)}'];
    final out = <String>['All', ...clientOpts];
    final lowerSeen = {for (final x in out) x.toLowerCase()};
    for (final v in base.skip(1)) {
      if (lowerSeen.add(v.toLowerCase())) out.add(v);
    }
    return out;
  }

  /// Mode choices: WARDOGS offers canonical modifier filters; other games list row modes (L11).
  List<String> get modes {
    if (isWardogsGame) {
      return const <String>['All', 'Standard', 'Limited Gear', 'Infantry Only', 'Hardcore'];
    }
    return _modes ??= _modeChoices();
  }

  List<String> _modeChoices() {
    final source = _source;
    final seenRaw = <String>{};
    final seen = <String>{};
    final keys = <String, String>{};
    final out = <String>[];
    for (var i = 0; i < source.length; i++) {
      final raw = source[i].rec.mode;
      if (raw.isEmpty || !seenRaw.add(raw)) continue;
      final m = raw.trim();
      if (m.isNotEmpty) {
        final lower = m.toLowerCase();
        if (seen.add(lower)) {
          keys[m] = lower;
          out.add(m);
        }
      }
    }
    // 05 L11a
    if (fMode.isNotEmpty) {
      final lower = fMode.toLowerCase();
      if (seen.add(lower)) {
        keys[fMode] = lower;
        out.add(fMode);
      }
    }
    out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
    return ['All', ...out.take(200)];
  }

  /// Geographic region choices: WARDOGS lists its server regions (collapsing EU sub-regions to `EU` when
  /// [splitEuRegions] is false); other games use offline GeoIP regions.
  List<String> get geoRegions {
    if (isWardogsGame) {
      final seen = <String>{};
      final keys = <String, String>{};
      final out = <String>[];
      void addRegion(String raw) {
        final norm = _normalizeGeoRegion(raw);
        if (norm.isEmpty) return;
        final lower = norm.toLowerCase();
        if (seen.add(lower)) {
          keys[norm] = lower;
          out.add(norm);
        }
      }

      final source = _source;
      for (var i = 0; i < source.length; i++) {
        final reg = source[i].row.effectiveWardogsRegion;
        if (reg.isNotEmpty) {
          addRegion(reg);
        }
      }
      if (fGeoRegion.isNotEmpty) {
        addRegion(fGeoRegion);
      }
      out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      return <String>['All', ...out];
    }
    return <String>['All', ...GeoService.regionLabelsFor(splitEu: splitEuRegions)];
  }

  /// Active Region dropdown value, guaranteed to be present in [geoRegions].
  String get selectedGeoRegion {
    if (fGeoRegion.isEmpty) return 'All';
    final choices = geoRegions;
    if (choices.contains(fGeoRegion)) return fGeoRegion;
    final norm = _normalizeGeoRegion(fGeoRegion);
    if (norm.isNotEmpty && choices.contains(norm)) return norm;
    return 'All';
  }

  /// Distinct country names present in the current tab rows (sorted A..Z), cached until rows or GeoIP generation change.
  List<String> get geoCountries {
    final gen = ServerRow.geoLookupGeneration;
    if (_geoCountries != null && _geoCountriesLookupGen == gen) {
      return _geoCountries!;
    }
    _geoCountriesLookupGen = gen;
    return _geoCountries = _geoCountryChoices();
  }

  List<String> _geoCountryChoices() {
    if (isWardogsGame) {
      return const <String>['All'];
    }
    final source = _source;
    final seen = <String>{};
    final keys = <String, String>{};
    final out = <String>[];
    for (var i = 0; i < source.length; i++) {
      final name = countryNameOf(source[i]).trim();
      if (name.isEmpty) continue;
      final lower = name.toLowerCase();
      if (seen.add(lower)) {
        keys[name] = lower;
        out.add(name);
      }
    }
    if (fGeoCountry.isNotEmpty) {
      final lower = fGeoCountry.toLowerCase();
      if (seen.add(lower)) {
        keys[fGeoCountry] = lower;
        out.add(fGeoCountry);
      }
    }
    out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
    return <String>['All', ...out];
  }

  /// Active Country dropdown value, guaranteed to be present in [geoCountries].
  String get selectedGeoCountry {
    if (fGeoCountry.isEmpty) return 'All';
    final choices = geoCountries;
    if (choices.contains(fGeoCountry)) return fGeoCountry;
    final lower = fGeoCountry.toLowerCase();
    for (final c in choices) {
      if (c.toLowerCase() == lower) return c;
    }
    return 'All';
  }

  /// The rows [now] keeps are all among those [old] kept: plain text that holds the old one, without `-word`, `@player`
  /// and `player:`.
  static bool _narrows(String old, String now) {
    final n = now.trim().toLowerCase();
    return !n.contains('-') && !n.contains('@') && !n.contains('player:') && n.contains(old.trim().toLowerCase());
  }

  @override
  void setFilters({
    String? name,
    String? map,
    String? version,
    String? mode,
    String? geoRegion,
    String? geoCountry,
    int? latency,
    int? minPlayers,
    int? maxPlayers,
    bool clearMinPlayers = false,
    bool clearMaxPlayers = false,
    bool? notFull,
    bool? noPassword,
    bool? noBots,
    bool? wdLimitedGear,
    bool? wdInfantryOnly,
    bool? wdHardcore,
    bool? l4d2Official,
    bool? dead,
    bool? fake,
  }) {
    if (_disposed) {
      return;
    }
    // read before the change: the view shown must be whole and in order, and nothing but the two texts may change
    final onlyText = version == null &&
        mode == null &&
        geoRegion == null &&
        geoCountry == null &&
        latency == null &&
        minPlayers == null &&
        maxPlayers == null &&
        !clearMinPlayers &&
        !clearMaxPlayers &&
        notFull == null &&
        noPassword == null &&
        noBots == null &&
        wdLimitedGear == null &&
        wdInfantryOnly == null &&
        wdHardcore == null &&
        l4d2Official == null &&
        dead == null &&
        fake == null;
    final narrows = onlyText && !_viewDirty && !_orderDirty && _touchedRows.isEmpty && _narrows(fName, name ?? fName) && _narrows(fMap, map ?? fMap);
    final nextName = name ?? fName;
    final nextMap = map ?? fMap;
    final nextVersion = version ?? fVersion;
    final nextMode = mode ?? fMode;
    final nextGeoRegion = geoRegion != null ? _normalizeGeoRegion(geoRegion) : fGeoRegion;
    final nextGeoCountry = geoCountry != null ? geoCountry.trim() : fGeoCountry;
    final nextLatency = latency ?? fLatency;
    final nextMinPlayers = clearMinPlayers ? null : (minPlayers != null ? minPlayers.clamp(0, 999) : fMinPlayers);
    final nextMaxPlayers = clearMaxPlayers ? null : (maxPlayers != null ? maxPlayers.clamp(0, 999) : fMaxPlayers);
    final nextNotFull = notFull ?? fNotFull;
    final nextNoPassword = noPassword ?? fNoPassword;
    final nextNoBots = noBots ?? fNoBots;
    final nextWdLimitedGear = wdLimitedGear ?? fWdLimitedGear;
    final nextWdInfantryOnly = wdInfantryOnly ?? fWdInfantryOnly;
    final nextWdHardcore = wdHardcore ?? fWdHardcore;
    final nextL4d2Official = l4d2Official ?? fL4d2Official;
    final nextHideDead = dead ?? hideDead;
    final nextHideFake = fake ?? hideFake;
    final geoChanged = nextGeoRegion != fGeoRegion || nextGeoCountry != fGeoCountry;
    if (geoRegion != null || geoCountry != null) {
      _savedWardogsGeoRegion = '';
    }
    final anyChanged = nextName != fName ||
        nextMap != fMap ||
        nextVersion != fVersion ||
        nextMode != fMode ||
        geoChanged ||
        nextLatency != fLatency ||
        nextMinPlayers != fMinPlayers ||
        nextMaxPlayers != fMaxPlayers ||
        nextNotFull != fNotFull ||
        nextNoPassword != fNoPassword ||
        nextNoBots != fNoBots ||
        nextWdLimitedGear != fWdLimitedGear ||
        nextWdInfantryOnly != fWdInfantryOnly ||
        nextWdHardcore != fWdHardcore ||
        nextL4d2Official != fL4d2Official ||
        nextHideDead != hideDead ||
        nextHideFake != hideFake;
    fName = nextName;
    fMap = nextMap;
    fVersion = nextVersion;
    fMode = nextMode;
    fGeoRegion = nextGeoRegion;
    fGeoCountry = nextGeoCountry;
    fLatency = nextLatency;
    fMinPlayers = nextMinPlayers;
    fMaxPlayers = nextMaxPlayers;
    fNotFull = nextNotFull;
    fNoPassword = nextNoPassword;
    fNoBots = nextNoBots;
    fWdLimitedGear = nextWdLimitedGear;
    fWdInfantryOnly = nextWdInfantryOnly;
    fWdHardcore = nextWdHardcore;
    fL4d2Official = nextL4d2Official;
    hideDead = nextHideDead;
    hideFake = nextHideFake;
    if (anyChanged) {
      scrollResetGen++;
    }
    _saveFilters();
    if (version != null) {
      _versions = null;
    }
    if (mode != null) {
      _modes = null;
    }
    if (geoCountry != null) {
      _geoCountries = null;
    }
    _viewRebuildReason = 'filter';
    _lastFilterMs = 0;
    _lastSortMs = 0;
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    _changed(rows: false, narrow: narrows);
    if ((_multi[tab]?.length ?? 0) > 1) {
      _pruneMulti();
    }
    if (geoChanged) {
      _triggerGeoFilterViewportRefresh();
    }
    if (DebugLog.enabled && sw != null) {
      final vRows = _view.length;
      final parts = <String>[
        if (fName.isNotEmpty) 'name=${DebugLog.safeVal('name', fName, maxLen: 32)}',
        if (fMap.isNotEmpty) 'map=${DebugLog.safeVal('map', fMap, maxLen: 32)}',
        if (fVersion.isNotEmpty) 'ver=${DebugLog.safeVal('ver', fVersion, maxLen: 24)}',
        if (fMode.isNotEmpty) 'mode=${DebugLog.safeVal('mode', fMode, maxLen: 24)}',
        if (fGeoRegion.isNotEmpty) 'region=$fGeoRegion',
        if (fGeoCountry.isNotEmpty) 'country=$fGeoCountry',
        if (fLatency > 0) 'lat=<$fLatency',
        if (fMinPlayers != null) 'minP=$fMinPlayers',
        if (fMaxPlayers != null) 'maxP=$fMaxPlayers',
        if (fNotFull) 'notFull=1',
        if (fNoPassword) 'noPass=1',
        if (fNoBots) 'noBots=1',
        if (fWdLimitedGear) 'wdLim=1',
        if (fWdInfantryOnly) 'wdInf=1',
        if (fWdHardcore) 'wdHc=1',
        if (fL4d2Official) 'l4d2Off=1',
        if (hideDead) 'hideDead=1',
        if (!hideFake) 'hideFake=0',
      ];
      final detail = parts.isEmpty ? '' : ' ${parts.join(' ')}';
      final fPart = _lastFilterMs > 0 ? ' filterMs=$_lastFilterMs' : '';
      final sPart = _lastSortMs > 0 ? ' sortMs=$_lastSortMs' : '';
      DebugLog.log(
        'ui',
        'filter game=$debugGameKey active=${filter.active} viewRows=$vRows totalRows=${_source.length} ms=${sw.elapsedMilliseconds}$fPart$sPart$detail',
      );
    }
  }

  /// Filters that hide servers of the chosen game are set (05 L2a: Change filters gold).
  bool get filtersNarrowing => filter.narrowing || (isWardogsGame && fVersion.isNotEmpty);

  static String _shortGeoRegionLabel(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return '';
    if (euSubRegionKeyOf(trimmed).isNotEmpty) {
      return trimmed;
    }
    return switch (geoRegionKeyOf(trimmed)) {
      'eu' => 'EU',
      'russia_east' => 'RU/East',
      'north_america' => 'NA',
      'south_america' => 'SA',
      'asia' => 'AS',
      'oceania' => 'OC',
      'middle_east' => 'ME',
      'africa' => 'AF',
      _ => trimmed,
    };
  }

  static String _shortGeoCountryLabel(String country) {
    final want = country.trim().toLowerCase();
    if (want.isEmpty) return '';
    if (want.length == 2 && isoCountryTable.containsKey(want.toUpperCase())) {
      return want.toUpperCase();
    }
    for (final entry in isoCountryTable.entries) {
      if (entry.value.$1.toLowerCase() == want) {
        return entry.key;
      }
    }
    return '1';
  }

  /// Number of active user narrowing filters (excluding default `hideFake`).
  int get activeFilterCount {
    var n = 0;
    if (fName.trim().isNotEmpty) n++;
    if (!(quickAdd && classicBar) && fMap.trim().isNotEmpty) n++;
    if (fVersion.isNotEmpty) n++;
    if (fMode.isNotEmpty) n++;
    if (geoRegionFilterAvailable && (geoCountryFilterActive ? fGeoCountry.isNotEmpty : fGeoRegion.isNotEmpty)) n++;
    if (!isWardogsGame && hostHasQueries && fLatency > 0) n++;
    if (fMinPlayers != null || fMaxPlayers != null) n++;
    if (fNotFull) n++;
    if (fNoPassword) n++;
    if (hideDead) n++;
    if (!isWardogsGame && !l4d2OfficialFilterAvailable && fNoBots) n++;
    if (l4d2OfficialFilterAvailable && fL4d2Official) n++;
    if (isWardogsGame && fWdLimitedGear) n++;
    if (isWardogsGame && fWdInfantryOnly) n++;
    if (isWardogsGame && fWdHardcore) n++;
    return n;
  }

  /// Compact active-filter label (`EU`, `NA`, `2`, etc.) or empty when no narrowing filters are active.
  String get activeFilterIndicator {
    final count = activeFilterCount;
    if (count == 0) {
      return '';
    }
    final geoActive =
        geoRegionFilterAvailable && (geoCountryFilterActive ? fGeoCountry.isNotEmpty : fGeoRegion.isNotEmpty);
    if (count == 1 && geoActive) {
      if (geoCountryFilterActive) {
        return _shortGeoCountryLabel(fGeoCountry);
      }
      return isWardogsGame ? selectedGeoRegion : _shortGeoRegionLabel(selectedGeoRegion);
    }
    return '$count';
  }

  /// Parenthesized suffix for `Filters` / `Change filters` headers (` (EU)`, ` (2)`), or empty when none are active.
  String get activeFilterSuffix {
    final ind = activeFilterIndicator;
    return ind.isEmpty ? '' : ' ($ind)';
  }

  /// The filters stand as [resetFilters] leaves them: Reset has nothing to do and is off (05 L2b). Hide fake servers
  /// counts on Internet only, the one tab that shows it (05 L2d, 04 F11); Scan only installed games counts on non-Internet tabs.
  bool get filtersAtReset =>
      fName.isEmpty &&
      fMap.isEmpty &&
      fVersion.isEmpty &&
      fMode.isEmpty &&
      (!geoRegionFilterAvailable || (geoCountryFilterActive ? fGeoCountry.isEmpty : fGeoRegion.isEmpty)) &&
      (isWardogsGame || fLatency == 0) &&
      fMinPlayers == null &&
      fMaxPlayers == null &&
      !fNotFull &&
      !fNoPassword &&
      ((isWardogsGame || l4d2OfficialFilterAvailable) || !fNoBots) &&
      (!isWardogsGame || (!fWdLimitedGear && !fWdInfantryOnly && !fWdHardcore)) &&
      (!l4d2OfficialFilterAvailable || !fL4d2Official) &&
      !hideDead &&
      (hideFake || tab != ServersTab.internet) &&
      (!scanInstalledOnly || tab == ServersTab.internet);

  /// The filters the open tab shows back at their defaults (Hide fake servers on on Internet, other checkboxes off, dropdowns All, text fields empty).
  void resetFilters() {
    if (tab != ServersTab.internet && scanInstalledOnly) {
      settings.setBool('lan.installedOnly', false);
    }
    filterClears++;
    setFilters(
      name: '',
      map: '',
      version: '',
      mode: '',
      geoRegion: '',
      geoCountry: '',
      latency: 0,
      clearMinPlayers: true,
      clearMaxPlayers: true,
      notFull: false,
      noPassword: false,
      noBots: false,
      wdLimitedGear: false,
      wdInfantryOnly: false,
      wdHardcore: false,
      l4d2Official: false,
      dead: false,
      fake: tab == ServersTab.internet ? true : null,
    );
  }

  void sortBy(String column) {
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final sameCol = sortColumn == column;
    _setSort(column, sameCol ? !sortAsc : true);
    _viewRebuildReason = 'sort';
    _changed(rows: false, sortOnly: !_viewDirty, flipOnly: !_viewDirty && sameCol && !_orderDirty && _touchedRows.isEmpty);
    if (DebugLog.enabled && sw != null) {
      final vRows = _view.length;
      DebugLog.log(
        'ui',
        'sort game=$debugGameKey col=$sortColumn asc=$sortAsc viewRows=$vRows ms=${sw.elapsedMilliseconds}',
      );
    }
  }

}
