part of 'servers_model.dart';

/// Mod tree, tab counts, icon resolution caches, and game cell formatting for [ServersModel].
mixin _ServersModelIcons on _ServersModelBase {
  /// The mod entries of a catalog game with their server counts, biggest first, at most 20; excludes base folders.
  /// Internet: from the game's own list, so a game that is not the chosen one has them too.
  @override
  List<MapEntry<String, int>> _modsOf(String real) {
    final d = catalog.byName(real);
    if (d == null) {
      return const <MapEntry<String, int>>[];
    }
    if (tab == ServersTab.internet) {
      final g = _internet[real];
      if (g == null || g.rows.isEmpty) {
        return const <MapEntry<String, int>>[];
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      if (!hideFake) {
        return g._modsCache;
      }
      return <MapEntry<String, int>>[
        for (final e in g._modsCache)
          if (_visibleModCount(g, e.key) > 0) e,
      ];
    }
    final rows = _source;
    final counts = <String, int>{};
    var totalGameRows = 0;
    for (final r in rows) {
      if (r.rec.game != real) {
        continue;
      }
      totalGameRows++;
      final f = r.rec.folder.trim();
      if (f.isNotEmpty) {
        final fl = f.toLowerCase();
        counts[fl] = (counts[fl] ?? 0) + 1;
      }
    }
    counts.removeWhere((fl, _) => _joinTemplates.isBaseFolder(d, fl));
    return GameList._finalizeModEntries(real, d, catalog, _joinTemplates, counts, totalGameRows);
  }

  int _visibleModCount(GameList g, String entry) {
    final fl = _ServersModelBase.realOf(entry).$2.toLowerCase();
    final st = g._folderStats[fl];
    return st == null ? 0 : st.$1 - st.$2;
  }

  /// The mod entries under a sidebar game (L28a); a virtual entry (Counter-Strike 1.6) is a mod itself and has none.
  List<String> modsOf(String game) {
    if (game.contains(_ServersModelBase.modSep) || virtualGames.any((v) => v.$1 == game)) {
      return const <String>[];
    }
    final top = _modsOf(game);
    return top.isEmpty ? const <String>[] : <String>[for (final e in top) e.key];
  }

  /// Derived sidebar highlight entry: on WARDOGS Internet, mirrors `(game, fVersion, fGeoRegion)` so sidebar clicks
  /// and bottom Filter bar dropdowns stay synchronized in both directions.
  @override
  String get activeSidebarGame {
    if (!isWardogsGame || tab != ServersTab.internet) {
      return game;
    }
    final real = _ServersModelBase.realOf(game).$1;
    final tierLow = fVersion.trim().toLowerCase();
    if (tierLow != 'official' && tierLow != 'community') {
      return real;
    }
    final normGeo = _normalizeWardogsRegionLabel(fGeoRegion);
    if (normGeo.isEmpty) {
      return '$real${_ServersModelBase.modSep}$tierLow';
    }
    final regKey = wardogsRegionKeyOf(normGeo);
    if (regKey.isEmpty) {
      return '$real${_ServersModelBase.modSep}$tierLow';
    }
    return '$real${_ServersModelBase.modSep}$tierLow${_ServersModelBase.modSep}$regKey';
  }

  /// Aggregated WARDOGS region counts for [tier], collapsing EU sub-regions into `eu` when [splitEuRegions] is false.
  Map<String, (int, int)> _wardogsVisibleRegionStats(GameList g, String tier) {
    final raw = g._wardogsRegionStats[tier];
    if (raw == null || raw.isEmpty) {
      return const <String, (int, int)>{};
    }
    if (splitEuRegions) {
      return raw;
    }
    final collapsed = <String, (int, int)>{};
    for (final e in raw.entries) {
      final normLabel = _normalizeWardogsRegionLabel(formatWardogsRegion(e.key));
      final key = normLabel.isEmpty ? e.key : wardogsRegionKeyOf(normLabel);
      if (key.isEmpty) continue;
      final prev = collapsed[key];
      collapsed[key] = prev == null
          ? e.value
          : (prev.$1 + e.value.$1, prev.$2 + e.value.$2);
    }
    return collapsed;
  }

  /// Child sidebar entries under [entry]:
  /// normal games delegate to [modsOf]; `WARDOGS` lists available tiers (`official`, `community`);
  /// `WARDOGS\u001f<tier>` lists available regions (count desc, then label asc); leaf nodes return empty.
  List<String> childrenOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      if (wd.$2.isNotEmpty || tab != ServersTab.internet) {
        return const <String>[];
      }
      final real = _ServersModelBase.realOf(entry).$1;
      final g = _internet[real];
      if (g == null || g.rows.isEmpty) {
        return const <String>[];
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      int shownCount((int, int) st) => hideFake ? (st.$1 - st.$2).clamp(0, st.$1) : st.$1;
      if (wd.$1.isEmpty) {
        return <String>[
          for (final tier in _ServersModelBase._wardogsTierOrder)
            if (g._wardogsTierStats[tier] case final st? when shownCount(st) > 0) '$real${_ServersModelBase.modSep}$tier',
        ];
      }
      final regions = _wardogsVisibleRegionStats(g, wd.$1);
      if (regions.isEmpty) {
        return const <String>[];
      }
      final list = regions.entries.where((e) => shownCount(e.value) > 0).toList()
        ..sort((a, b) {
          final ca = shownCount(a.value), cb = shownCount(b.value);
          if (ca != cb) return cb.compareTo(ca);
          return formatWardogsRegion(a.key).toLowerCase().compareTo(formatWardogsRegion(b.key).toLowerCase());
        });
      return <String>[
        for (final e in list) '$real${_ServersModelBase.modSep}${wd.$1}${_ServersModelBase.modSep}${e.key}',
      ];
    }
    return modsOf(entry);
  }

  /// The display label of a sidebar sub-node (mod name, WARDOGS tier, or formatted WARDOGS region).
  String modName(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null && wd.$1.isNotEmpty) {
      if (wd.$2.isEmpty) {
        return wd.$1 == 'official' ? 'Official' : 'Community';
      }
      return formatWardogsRegion(wd.$2);
    }
    final (real, folder) = _ServersModelBase.realOf(entry);
    final shown = _joinTemplates.modNameFor(catalog.byName(real), folder);
    return shown.isEmpty ? folder : shown;
  }

  /// Returns the synthetic region badge token (`REG:<code>`) for a depth-2 WARDOGS region sidebar node
  /// (`WARDOGS\u001f<tier>\u001f<region>`), or `''` for other nodes.
  String wardogsRegionFlagOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd == null || wd.$2.isEmpty) {
      return '';
    }
    return wardogsRegionFlagCode(wd.$2);
  }

  /// Setting token stored in `games.open` for an expandable sidebar node.
  String? _openKeyOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      if (wd.$1.isEmpty) return 'wardogs';
      if (wd.$2.isEmpty) return 'wardogs/${wd.$1}';
      return null;
    }
    if (entry.contains(_ServersModelBase.modSep) || virtualGames.any((v) => v.$1 == entry)) {
      return null;
    }
    return _keyOf(entry);
  }

  /// Sidebar nodes whose children are shown (L28a, setting `games.open`).
  bool isOpen(String entry) {
    final k = _openKeyOf(entry);
    return k != null && _keys('games.open').contains(k);
  }

  /// Collapses any other open sidebar nodes and opens [entry]'s ancestor chain so restarts restore the exact branch.
  @override
  void openOnly(String entry) {
    final List<String> next;
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      next = wd.$1.isEmpty ? const <String>['wardogs'] : <String>['wardogs', 'wardogs/${wd.$1}'];
    } else {
      final target = entry.contains(_ServersModelBase.modSep) ? _ServersModelBase.realOf(entry).$1 : entry;
      final k = virtualGames.any((v) => v.$1 == target) ? null : _keyOf(target);
      next = k == null ? const <String>[] : <String>[k];
    }
    final cur = _keys('games.open');
    if (cur.length == next.length) {
      var same = true;
      for (var i = 0; i < cur.length; i++) {
        if (cur[i] != next[i]) {
          same = false;
          break;
        }
      }
      if (same) {
        return;
      }
    }
    _setting('games.open', next.join(','));
    _changed(view: false);
  }

  void toggleOpen(String entry) {
    final k = _openKeyOf(entry);
    if (k == null || childrenOf(entry).isEmpty) {
      return;
    }
    final open = _keys('games.open');
    open.contains(k) ? open.remove(k) : open.add(k);
    _setting('games.open', open.join(','));
    _changed(view: false);
  }


  (ServersTab, List<ListRow>, int, int, int, int, int)? _tabCountsKey;
  Map<String, int> _tabCountsByGame = const <String, int>{};
  Map<String, Map<String, int>> _tabCountsByFolder = const <String, Map<String, int>>{};

  void _ensureTabCounts(ServersTab t, List<ListRow> rows) {
    final key = (t, rows, rows.length, ignored.length, t == ServersTab.lan ? lan.version : 0, _entryMutRev, catalog.generation);
    if (_tabCountsKey == key) {
      return;
    }
    _tabCountsKey = key;
    final byGame = <String, int>{};
    final byFolder = <String, Map<String, int>>{};
    final hideIgn = t != ServersTab.lists && ignored.length > 0;
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (hideIgn && ignored.contains(r.key)) {
        continue;
      }
      final g = r.rec.game;
      if (g.isEmpty) {
        continue;
      }
      final gl = g.toLowerCase();
      byGame[gl] = (byGame[gl] ?? 0) + 1;
      final fl = r.rec.folder;
      if (fl.isNotEmpty) {
        final fm = byFolder[gl] ??= <String, int>{};
        final fll = fl.toLowerCase();
        fm[fll] = (fm[fll] ?? 0) + 1;
      }
    }
    _tabCountsByGame = byGame;
    _tabCountsByFolder = byFolder;
  }

  int _cachedTabCount(ServersTab t, List<ListRow> rows, String real, String mod) {
    _ensureTabCounts(t, rows);
    final gl = real.toLowerCase();
    if (mod.isEmpty) {
      return _tabCountsByGame[gl] ?? 0;
    }
    final fm = _tabCountsByFolder[gl];
    if (fm == null || fm.isEmpty) {
      return 0;
    }
    if (!mod.contains('|') && !mod.contains('*')) {
      return fm[mod.toLowerCase()] ?? 0;
    }
    var total = 0;
    final parts = <(String, bool)>[
      for (final part in mod.split('|'))
        if (part.isNotEmpty)
          part.endsWith('*') ? (part.substring(0, part.length - 1).toLowerCase(), true) : (part.toLowerCase(), false),
    ];
    for (final e in fm.entries) {
      final fl = e.key;
      for (var i = 0; i < parts.length; i++) {
        final (p, prefix) = parts[i];
        if (prefix ? fl.startsWith(p) : fl == p) {
          total += e.value;
          break;
        }
      }
    }
    return total;
  }

  /// Count pill of a game (L29): rows its list shows, fakes hidden; null until listed. On Lan the servers of that game
  /// found on the LAN (the Internet count there would mislead); on Lists and History its entries.
  @override
  String? countOf(String game) {
    final wd = _wardogsPathOf(game);
    if (wd != null && wd.$1.isNotEmpty) {
      if (tab != ServersTab.internet) {
        return null;
      }
      final g = _internet[_ServersModelBase.realOf(game).$1];
      if (g == null || g.at == null) {
        return null;
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      final st = wd.$2.isEmpty ? g._wardogsTierStats[wd.$1] : _wardogsVisibleRegionStats(g, wd.$1)[wd.$2];
      if (st == null) {
        return countPill(0, 0);
      }
      return countPill(st.$1, hideFake ? st.$2 : 0);
    }
    final (real, mod) = _ServersModelBase.realOf(game);
    if (tab == ServersTab.lan) {
      final n = _cachedTabCount(ServersTab.lan, lan.rows, real, mod);
      return n == 0 ? null : countPill(n, 0);
    }
    if (tab == ServersTab.lists || tab == ServersTab.history) {
      // 05 L24: the entries of that game
      final n = _cachedTabCount(tab, _source, real, mod);
      return n == 0 ? null : countPill(n, 0);
    }
    if (tab != ServersTab.internet) {
      return null;
    }
    final g = _internet[real];
    if (g == null || g.at == null) {
      return null;
    }
    g._ensureStats(catalog: catalog, templates: _joinTemplates);
    if (mod.isEmpty) {
      return countPill(g.rows.length, hideFake ? g._fakeCountCache : 0);
    }
    if (!mod.contains('|') && !mod.contains('*')) {
      final st = g._folderStats[mod.toLowerCase()];
      if (st == null) {
        return countPill(0, 0);
      }
      return countPill(st.$1, hideFake ? st.$2 : 0);
    }
    var total = 0;
    var fakes = 0;
    final parts = <(String, bool)>[
      for (final part in mod.split('|'))
        if (part.isNotEmpty)
          part.endsWith('*') ? (part.substring(0, part.length - 1).toLowerCase(), true) : (part.toLowerCase(), false),
    ];
    for (final e in g._folderStats.entries) {
      final fl = e.key;
      var matched = false;
      for (var i = 0; i < parts.length; i++) {
        final (p, prefix) = parts[i];
        if (prefix ? fl.startsWith(p) : fl == p) {
          matched = true;
          break;
        }
      }
      if (matched) {
        total += e.value.$1;
        if (hideFake) fakes += e.value.$2;
      }
    }
    return countPill(total, fakes);
  }

  int _iconCacheGen = -1;
  bool Function(String name)? _iconCacheExists;
  final Map<String, (String own, bool isBase, String shipped, String parent)> _shippedIconCache =
      <String, (String, bool, String, String)>{};
  final Map<String, String> _turnIconCache = <String, String>{};
  bool _turnIconClearScheduled = false;

  @override
  void _clearIconCaches() {
    _shippedIconCache.clear();
    _turnIconCache.clear();
  }

  @override
  void _clearTurnIconCache() {
    _turnIconCache.clear();
  }

  void _scheduleTurnIconClear() {
    if (_turnIconClearScheduled) return;
    _turnIconClearScheduled = true;
    scheduleMicrotask(() {
      _turnIconClearScheduled = false;
      _turnIconCache.clear();
    });
  }

  (String own, bool isBase, String shipped, String parent) _shippedIconEntry(String real, String f, bool Function(String name)? exists) {
    if (_iconCacheGen != catalog.generation || !identical(_iconCacheExists, exists)) {
      _iconCacheGen = catalog.generation;
      _iconCacheExists = exists;
      _shippedIconCache.clear();
      _turnIconCache.clear();
    }
    final key = f.isEmpty ? real : '$real\u0000$f';
    final cached = _shippedIconCache[key];
    if (cached != null) {
      return cached;
    }
    final own = icons.of(real, f);
    final baseOwn = f.isEmpty ? own : icons.of(real, '');
    final isBase = f.isEmpty || own == baseOwn;
    var shipped = '';
    var parent = '';
    if (exists != null) {
      if (f.isNotEmpty && own.isNotEmpty && exists(own)) {
        shipped = own;
      } else if (baseOwn.isNotEmpty && exists(baseOwn)) {
        shipped = baseOwn;
      } else {
        parent = icons.parentOf(real, exists);
      }
    }
    final entry = (own, isBase, shipped, parent);
    if (_shippedIconCache.length < 4096) {
      _shippedIconCache[key] = entry;
    }
    return entry;
  }

  /// Icon of a game (a virtual entry by its first mod folder) or of a row's mod; with [entry] (a library entry's id) the
  /// pictures of that install only (08 G19e).
  @override
  String iconOf(String game, [String folder = '', String entry = '']) {
    final (real, mod) = _ServersModelBase.realOf(game);
    final isWd = _wardogsPathOf(game) != null;
    final f = folder.isNotEmpty ? folder : (isWd || mod.isEmpty ? '' : mod.split('|').first.replaceAll('*', ''));
    final exists = _ServersModelBase.iconExists;
    if (entry.isEmpty) {
      if (_iconCacheGen != catalog.generation || !identical(_iconCacheExists, exists)) {
        _iconCacheGen = catalog.generation;
        _iconCacheExists = exists;
        _shippedIconCache.clear();
        _turnIconCache.clear();
      }
      final key = f.isEmpty ? real : '$real\u0000$f';
      final hit = _turnIconCache[key];
      if (hit != null) {
        return hit;
      }
      final resolved = _resolveIcon(real, f, '', exists);
      if (_turnIconCache.length < 2048) {
        _turnIconCache[key] = resolved;
        _scheduleTurnIconClear();
      }
      return resolved;
    }
    return _resolveIcon(real, f, entry, exists);
  }

  String _resolveIcon(String real, String f, String entry, bool Function(String name)? exists) {
    final (own, isBase, shipped, parent) = _shippedIconEntry(real, f, exists);
    // the user's picture of the game (Change icon, 08 G19): its mod's entry, else the base entry where the mod shows
    // the game's own icon
    final userCb = _userIconOf;
    if (userCb != null) {
      final user = userCb(real, f, isBase, entry);
      if (user.isNotEmpty) {
        return user;
      }
    }
    // a shipped picture: the mod's, the game's; then the installed program's own icon (08 G19c); else the parent, the
    // same in every list and window
    if (exists == null) {
      return own;
    }
    if (shipped.isNotEmpty) {
      return shipped;
    }
    final program = _programIconOf?.call(real, entry) ?? '';
    return program.isNotEmpty ? program : parent;
  }

  /// The game shows a shipped picture of its own (not a parent's): its program icon is not needed (08 G19c).
  bool ownIconShipped(String game) {
    final exists = _ServersModelBase.iconExists;
    final n = icons.of(game);
    return exists != null && n.isNotEmpty && exists(n);
  }

  String Function(String game, String entry)? _programIconOf;

  /// The icon of the installed program of a game (08 G19c), of the library entry [entry] when not '' (G19e), set by
  /// the window from the library; '' when none.
  String Function(String game, String entry)? get programIconOf => _programIconOf;
  set programIconOf(String Function(String game, String entry)? v) {
    _programIconOf = v;
    _clearTurnIconCache();
  }

  String Function(String game, String folder, bool base, String entry)? _userIconOf;

  /// The GameIcon name of the user's picture of (game, mod folder); [base]: the base entry's picture counts; [entry]:
  /// that library entry's only when not '' (G19e). Set by the window from the library; '' when none.
  String Function(String game, String folder, bool base, String entry)? get userIconOf => _userIconOf;
  set userIconOf(String Function(String game, String folder, bool base, String entry)? v) {
    _userIconOf = v;
    _clearTurnIconCache();
  }

  /// 05 L17c: Add a server with one address: its answer when it answers and no known game claims it; else null.
  Future<FoundServer?> unknownGameAt(String text) async {
    final a = parseServerAddress(text);
    final ask = askAll;
    if (a == null || ask == null) {
      return null;
    }
    List<(ServerRecord, String)> got;
    try {
      got = await ask(a.$1, a.$2);
    } on Object {
      return null;
    }
    if (got.isEmpty || got.any((x) => catalog.byName(x.$1.game) != null)) {
      return null;
    }
    return FoundServer(got.first.$1, got.first.$2, null);
  }


  static final RegExp _oldCsCellRx = RegExp(r'^Counter-?Strike\s+(?:Beta|1\.[0123]\b)', caseSensitive: false);

  /// Icon of a server list row: Counter-Strike versions up to 1.3 (including betas, even when their folder is `cstrike`)
  /// use the old red-black-green CS icon (`hl_csbeta`).
  String iconOfRow(ListRow r) {
    final cell = gameCellOf(r);
    if (cell.length >= 16) {
      final c0 = cell.codeUnitAt(0);
      if ((c0 == 0x43 || c0 == 0x63) && _oldCsCellRx.hasMatch(cell)) {
        return iconOf(r.rec.game, 'cstrike_beta');
      }
    }
    return iconOf(r.rec.game, r.rec.folder);
  }

  int _cellKindOf(String game) => _gameCellKind.putIfAbsent(game, () {
    if (game.startsWith('Half-Life (')) return 1;
    final d = catalog.byName(game);
    if (d == null) return 0;
    if (d.family == 'q3' || d.family == 'q2' || d.key == 'cs_source') return 1;
    if (d.family == 'ase' && d.names != null) return 2;
    return 0;
  });

  /// The Game column (L13); worked out once per row state (a row's [ListRow.row] is new after every answer).
  String gameCellOf(ListRow r) {
    final wonBase = r.rec.rehldsWon?.baseVersionNormalized ?? '';
    if (wonBase.isNotEmpty) return wonBase;
    final g = r.rec.game;
    if (g.isEmpty) return '';
    final kind = _cellKindOf(g);
    if (kind == 0 || (kind == 1 && r.rec.folder.isEmpty)) return g;
    return _cellOf(r.row);
  }

  @override
  String _cellOf(ServerRow row) {
    final wonBase = row.rehldsWon?.baseVersionNormalized ?? '';
    if (wonBase.isNotEmpty) return wonBase;
    final kind = _cellKindOf(row.game);
    if (kind == 0 || (kind == 1 && row.folder.isEmpty)) {
      return row.game;
    }
    return _cells[row] ??= gameCell(row, catalog);
  }
  final Expando<String> _cells = Expando<String>();
}
