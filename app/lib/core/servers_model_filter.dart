part of 'servers_model.dart';

/// Filtering, sorting, and incremental view updates for [ServersModel].
mixin _ServersModelFilter on _ServersModelBase {
  @override
  ServerFilter get filter {
    final (real, rawMod) = _ServersModelBase.realOf(game);
    final wd = _wardogsPathOf(game);
    return ServerFilter()
      ..game = tab == ServersTab.internet ? '' : real
      ..mod = wd != null ? '' : rawMod
      ..wardogsTier = wd?.$1 ?? ''
      ..wardogsRegion = wd?.$2 ?? ''
      ..name = fName
      // 05 L18a: behind Quick add the field filters no map
      ..map = quickAdd && classicBar ? '' : fMap
      ..version = fVersion
      ..mode = fMode
      ..geoRegion = geoRegionFilterAvailable ? fGeoRegion : ''
      ..maxLatency = isWardogsGame || !hostHasQueries ? 0 : fLatency
      ..notFull = fNotFull
      ..hasPlayers = fHasPlayers
      ..noPassword = fNoPassword
      ..noBots = fNoBots
      ..wdLimitedGear = isWardogsGame && fWdLimitedGear
      ..wdInfantryOnly = isWardogsGame && fWdInfantryOnly
      ..wdHardcore = isWardogsGame && fWdHardcore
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
    if (_sortOnly) {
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
      _orderDirty = false;
      _touchedRows.clear();
      _viewDirty = false;
      return _view;
    }
    final f = filter;
    if (_narrowOnly) {
      _narrowOnly = false;
      final old = _view;
      final next = <ListRow>[];
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < old.length; i++) {
        final r = old[i];
        if (f.match(r.row, catalog, pending: r.pending)) {
          next.add(r);
          if (!r.pending) live++;
          players += r.rec.players;
          if (r.rec.queue > 0) queued++;
        }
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
    final patch = _patch;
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
    var live = 0;
    var players = 0;
    var queued = 0;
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
        players += r.rec.players;
        if (r.rec.queue > 0) queued++;
      }
    }
    ServersModel.viewWork += source.length + rows.length;
    final sorted = _sortList(rows, alreadyInSourceOrder: true);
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
        _visibleLiveCount = 0;
        _visiblePlayerCount = 0;
        _visibleQueueCount = 0;
        _visibleStatsDirty = false;
        return const <ListRow>[];
      }
      final out = List<ListRow>.filled(keptLen, old[0]);
      var pos = 0;
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < oldLen; i++) {
        final r = old[i];
        if (!changed.contains(r)) {
          out[pos++] = r;
          if (!r.pending) live++;
          players += r.rec.players;
          if (r.rec.queue > 0) queued++;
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
      var live = 0;
      var players = 0;
      var queued = 0;
      for (var i = 0; i < sorted.length; i++) {
        final r = sorted[i];
        if (!r.pending) live++;
        players += r.rec.players;
        if (r.rec.queue > 0) queued++;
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
        addPlayers += r.rec.players;
        if (r.rec.queue > 0) addQueued++;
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
          players += o.rec.players;
          if (o.rec.queue > 0) queued++;
        }
      }
      out[outPos++] = r;
      if (!r.pending) live++;
      players += r.rec.players;
      if (r.rec.queue > 0) queued++;
      from = lo;
    }
    for (var k = from; k < oldLen; k++) {
      final o = old[k];
      if (!changed.contains(o)) {
        out[outPos++] = o;
        if (!o.pending) live++;
        players += o.rec.players;
        if (o.rec.queue > 0) queued++;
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
    g._ensureStats();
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
    final rawUnique = <String>[];
    final seenClients = <String>{};
    final clientTokens = <String>[];
    for (var i = 0; i < source.length; i++) {
      final rec = source[i].rec;
      final v = rec.version;
      if (v.isNotEmpty && seenRaw.add(v)) {
        rawUnique.add(v);
      }
      final clients = rec.rehldsWon?.clients;
      if (clients != null) {
        for (final t in clients) {
          if (seenClients.add(t)) clientTokens.add(t);
        }
      }
    }
    final base = versionChoices(rawUnique.map((v) => stripRehldsWonVersion(oneVersion(v, catalog))), fVersion);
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

  /// Geographic region choices: WARDOGS lists its server regions; other games use offline GeoIP regions.
  List<String> get geoRegions {
    if (isWardogsGame) {
      final seen = <String>{};
      final keys = <String, String>{};
      final out = <String>[];
      final source = _source;
      for (var i = 0; i < source.length; i++) {
        final reg = source[i].row.effectiveWardogsRegion;
        if (reg.isNotEmpty) {
          final lower = reg.toLowerCase();
          if (seen.add(lower)) {
            keys[reg] = lower;
            out.add(reg);
          }
        }
      }
      if (fGeoRegion.isNotEmpty) {
        final lower = fGeoRegion.toLowerCase();
        if (seen.add(lower)) {
          keys[fGeoRegion] = lower;
          out.add(fGeoRegion);
        }
      }
      out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      return <String>['All', ...out];
    }
    final out = <String>['All', ...GeoService.regionLabels];
    if (fGeoRegion.isNotEmpty && !out.any((x) => x.toLowerCase() == fGeoRegion.toLowerCase())) {
      out.add(fGeoRegion);
    }
    return out;
  }

  /// The rows [now] keeps are all among those [old] kept: plain text that holds the old one, without `-word`, `@player`
  /// and `player:`.
  static bool _narrows(String old, String now) {
    final n = now.trim().toLowerCase();
    return !n.contains('-') && !n.contains('@') && !n.contains('player:') && n.contains(old.trim().toLowerCase());
  }

  void setFilters({
    String? name,
    String? map,
    String? version,
    String? mode,
    String? geoRegion,
    int? latency,
    bool? notFull,
    bool? hasPlayers,
    bool? noPassword,
    bool? noBots,
    bool? wdLimitedGear,
    bool? wdInfantryOnly,
    bool? wdHardcore,
    bool? dead,
    bool? fake,
  }) {
    // read before the change: the view shown must be whole and in order, and nothing but the two texts may change
    final onlyText = version == null &&
        mode == null &&
        geoRegion == null &&
        latency == null &&
        notFull == null &&
        hasPlayers == null &&
        noPassword == null &&
        noBots == null &&
        wdLimitedGear == null &&
        wdInfantryOnly == null &&
        wdHardcore == null &&
        dead == null &&
        fake == null;
    final narrows = onlyText && !_viewDirty && !_orderDirty && _touchedRows.isEmpty && _narrows(fName, name ?? fName) && _narrows(fMap, map ?? fMap);
    fName = name ?? fName;
    fMap = map ?? fMap;
    fVersion = version ?? fVersion;
    fMode = mode ?? fMode;
    fGeoRegion = geoRegion ?? fGeoRegion;
    fLatency = latency ?? fLatency;
    fNotFull = notFull ?? fNotFull;
    fHasPlayers = hasPlayers ?? fHasPlayers;
    fNoPassword = noPassword ?? fNoPassword;
    fNoBots = noBots ?? fNoBots;
    fWdLimitedGear = wdLimitedGear ?? fWdLimitedGear;
    fWdInfantryOnly = wdInfantryOnly ?? fWdInfantryOnly;
    fWdHardcore = wdHardcore ?? fWdHardcore;
    hideDead = dead ?? hideDead;
    hideFake = fake ?? hideFake;
    _saveFilters();
    if (version != null) {
      _versions = null;
    }
    if (mode != null) {
      _modes = null;
    }
    _changed(rows: false, narrow: narrows);
  }

  /// Filters that hide servers of the chosen game are set (05 L2a: Change filters gold).
  bool get filtersNarrowing => filter.narrowing;

  /// The filters stand as [resetFilters] leaves them: Reset has nothing to do and is off (05 L2b). Hide fake servers
  /// counts on Internet only, the one tab that shows it (05 L2d, 04 F11); Scan only installed games counts on non-Internet tabs.
  bool get filtersAtReset =>
      fName.isEmpty &&
      fMap.isEmpty &&
      fVersion.isEmpty &&
      fMode.isEmpty &&
      (!geoRegionFilterAvailable || fGeoRegion.isEmpty) &&
      (isWardogsGame || fLatency == 0) &&
      !fNotFull &&
      !fHasPlayers &&
      !fNoPassword &&
      !fNoBots &&
      (!isWardogsGame || (!fWdLimitedGear && !fWdInfantryOnly && !fWdHardcore)) &&
      !hideDead &&
      (!hideFake || tab != ServersTab.internet) &&
      (!scanInstalledOnly || tab == ServersTab.internet);

  /// The filters the open tab shows back at their defaults (all checkboxes inactive, dropdowns All, text fields empty).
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
      latency: 0,
      notFull: false,
      hasPlayers: false,
      noPassword: false,
      noBots: false,
      wdLimitedGear: false,
      wdInfantryOnly: false,
      wdHardcore: false,
      dead: false,
      fake: tab == ServersTab.internet ? false : null,
    );
  }

  void sortBy(String column) {
    final sameCol = sortColumn == column;
    _setSort(column, sameCol ? !sortAsc : true);
    _changed(rows: false, sortOnly: !_viewDirty, flipOnly: !_viewDirty && sameCol && !_orderDirty && _touchedRows.isEmpty);
  }

}
