part of 'servers_model.dart';

/// Single and multi-row selection, letter jump, and targeted row refresh for [ServersModel].
mixin _ServersModelSelection on _ServersModelBase {
  @override
  ListRow? get selected {
    final k = _sel[tab];
    if (k == null) {
      return null;
    }
    final v = view;
    final c = _selCache;
    if (c != null && identical(c.$1, v) && c.$2 == k) {
      return c.$3;
    }
    ListRow? out;
    for (final r in v) {
      if (r.key == k) {
        out = r;
        break;
      }
    }
    _selCache = (v, k, out);
    return out;
  }

  bool _releaseAnchoredOccupancyIfMoved(String? nextFocusKey) {
    final prevAnchored = _anchoredOccupancyKey;
    final releaseAnchored = prevAnchored != null && prevAnchored != nextFocusKey;
    if (releaseAnchored) {
      _anchoredOccupancyKey = null;
    }
    return releaseAnchored;
  }

  /// The selected row of a view, looked up once per view and key.
  (List<ListRow>, String, ListRow?)? _selCache;
  @override
  void select(ListRow? r) {
    final releaseAnchored = _releaseAnchoredOccupancyIfMoved(r?.key);
    _sel[tab] = r?.key;
    _multi[tab] = {?r?.key};
    _anchor[tab] = r?.key;
    _setting('srv.sel.${tab.id}', r?.key ?? '');
    if (releaseAnchored) {
      _viewRebuildReason = 'occupancy';
      _changed(rows: false);
    } else {
      _changed(view: false);
    }
    if (r != null && isWardogsRow(r)) {
      unawaited(fetchWardogsDetail(r));
    }
  }

  /// Every selected row of the tab, in the order shown.
  @override
  List<ListRow> get selection {
    final m = _multi[tab];
    final f = _sel[tab];
    if (m == null || m.length <= 1) {
      final s = selected;
      return s == null ? const [] : [s];
    }
    return [
      for (final r in view)
        if (m.contains(r.key) || r.key == f) r,
    ];
  }

  bool isSelected(ListRow r) => r.key == _sel[tab] || (_multi[tab]?.contains(r.key) ?? false);

  void _focusOnly(ListRow? r) {
    _sel[tab] = r?.key;
    _setting('srv.sel.${tab.id}', r?.key ?? '');
  }

  /// Ctrl+click: the row in or out of the selection; in, it gets the focus.
  void toggleSelect(ListRow r) {
    final m = _multi[tab] ??= {?_sel[tab]};
    if (m.contains(r.key)) {
      m.remove(r.key);
      if (_sel[tab] == r.key) {
        _focusOnly(m.isEmpty ? null : view.where((x) => m.contains(x.key)).firstOrNull);
      }
    } else {
      m.add(r.key);
      _focusOnly(r);
    }
    _anchor[tab] = r.key;
    if (_releaseAnchoredOccupancyIfMoved(_sel[tab])) {
      _viewRebuildReason = 'occupancy';
      _changed(rows: false);
    } else {
      _changed(view: false);
    }
  }

  /// Shift+click, Shift+arrows: every row from the anchor to [r] (the order shown); [r] gets the focus.
  void selectRange(ListRow r) {
    final v = view;
    final a = _anchor[tab] ?? _sel[tab];
    final i = a == null ? -1 : v.indexWhere((x) => x.key == a);
    final j = v.indexOf(r);
    if (i < 0 || j < 0) {
      select(r);
      return;
    }
    final lo = i < j ? i : j, hi = i < j ? j : i;
    _multi[tab] = {for (var k = lo; k <= hi; k++) v[k].key};
    _focusOnly(r);
    if (_releaseAnchoredOccupancyIfMoved(_sel[tab])) {
      _viewRebuildReason = 'occupancy';
      _changed(rows: false);
    } else {
      _changed(view: false);
    }
  }

  /// Ctrl+A: every row shown; the focus stays (else the first row).
  void selectAll() {
    final v = view;
    if (v.isEmpty) {
      return;
    }
    _multi[tab] = {for (final r in v) r.key};
    if (selected == null) {
      _focusOnly(v.first);
      _anchor[tab] = v.first.key;
    }
    _changed(view: false);
  }

  /// Esc (L31a): a selection of several rows drops to the focused row.
  void clearMulti() {
    if ((_multi[tab]?.length ?? 0) <= 1) {
      return;
    }
    _multi[tab] = {?_sel[tab]};
    _anchor[tab] = _sel[tab];
    _changed(view: false);
  }

  /// Drops multi-selection keys that are no longer present in [view].
  @override
  void _pruneMulti() {
    final m = _multi[tab];
    if (m == null || m.isEmpty) {
      return;
    }
    final v = view;
    final visible = <String>{for (final r in v) r.key};
    m.removeWhere((k) => !visible.contains(k));
    final f = _sel[tab];
    if (f != null && !visible.contains(f) && m.isNotEmpty) {
      final next = v.where((r) => m.contains(r.key)).firstOrNull;
      if (next != null) {
        _focusOnly(next);
      }
    }
    final a = _anchor[tab];
    if (a != null && !visible.contains(a)) {
      final cur = _sel[tab];
      _anchor[tab] = cur != null && visible.contains(cur) ? cur : (m.isEmpty ? null : m.first);
    }
  }

  /// A typed letter or digit (L31a): the next row after the focused one whose plain name starts with it, or null.
  ListRow? nextByLetter(String ch) {
    final v = view;
    if (v.isEmpty || ch.isEmpty) {
      return null;
    }
    final s = selected;
    // one rule with menus and the Games list
    final i = letterJump(v.length, s == null ? -1 : v.indexOf(s), ch, (i) => plainText(v[i].rec.name).trimLeft());
    return i == null ? null : v[i];
  }

  /// Refresh of the selected rows (L31): one list pass per game through the core's gates, the rows' answers kept.
  Future<void> refreshRows(List<ListRow> rows) async {
    if (!hostHasDesktop || _disposed || rows.isEmpty) {
      return;
    }
    final gen = _rowRefreshGen;
    bool cancelled() => _disposed || _rowRefreshGen != gen;
    final byGame = <String, List<ListRow>>{};
    final wardogsRows = <ListRow>[];
    for (final r in rows.take(quickRefreshMax)) {
      if (isWardogsRow(r)) {
        wardogsRows.add(r);
        continue;
      }
      if (r.rec.invite.isNotEmpty || r.rec.host.isEmpty || r.rec.port <= 0) {
        continue;
      }
      (byGame[r.rec.game] ??= []).add(r);
    }
    if (byGame.isEmpty && wardogsRows.isEmpty) {
      return;
    }
    Future<void> runGame(String game, List<ListRow> l) async {
      if (cancelled()) {
        return;
      }
      final d = catalog.byName(game);
      if (d == null || !_hasUdpCarrier(d) || !net.canAsk(d)) {
        return;
      }
      final byQuery = <Endpoint, List<ListRow>>{};
      for (final r in l) {
        (byQuery[r.query] ??= <ListRow>[]).add(r);
      }
      final asks = <(ListRow, int)>[
        for (final group in byQuery.values)
          for (final r in group) (r, _askSent(r)),
      ];
      final List<ServerRecord> got;
      try {
        got = await net.requery(d, byQuery.keys.toList(), cancelled: cancelled);
      } on Object {
        return;
      }
      if (cancelled()) {
        return;
      }
      final at = now();
      final monoAt = _mono();
      final byKey = {for (final f in got) rowKey(f.host, f.port): f};
      final byQ = <Endpoint, ServerRecord>{for (final f in got) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port): f};
      for (final (r, ask) in asks) {
        if (!_askTaken(r, ask)) {
          continue;
        }
        final f = byKey[r.key] ?? byQ[r.query];
        if (f != null) {
          r.answer(f.copyWith(game: d.name), at: at, mono: monoAt);
        } else {
          r.silent(at: at, mono: monoAt);
        }
        r.modeDirty = false;
        r.versionDirty = false;
      }
    }

    final tasks = <Future<void>>[
      for (final e in byGame.entries) runGame(e.key, e.value),
      if (wardogsRows.isNotEmpty)
        _runWardogsDetailBatch(wardogsRows, forceRefresh: true, cancelled: cancelled).then((_) {}),
    ];
    if (tasks.length == 1) {
      await tasks.first;
    } else {
      await Future.wait(tasks);
    }
    if (cancelled()) {
      return;
    }
    _entryMutRev++;
    _changed();
  }
}
