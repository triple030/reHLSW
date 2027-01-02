part of 'servers_model.dart';

/// Normalizes a WARDOGS tier filter value (`'Official'`/`'Community'` -> `'official'`/`'community'`, else `''`).
String _wardogsTierFilterValue(String raw) {
  final low = raw.trim().toLowerCase();
  return (low == 'official' || low == 'community') ? low : '';
}

/// Display label for a WARDOGS tier slug (`'official'` -> `'Official'`, `'community'` -> `'Community'`).
String _wardogsTierDisplayLabel(String tier) => switch (tier.trim().toLowerCase()) {
  'official' => 'Official',
  'community' => 'Community',
  _ => '',
};

/// Tab/game navigation, sidebar pinned/recent lists, and game picker choices for [ServersModel].
mixin _ServersModelCatalog on _ServersModelBase {
  @override
  void setTab(ServersTab t) {
    if (t == tab) {
      return;
    }
    _navRev++;
    if (tab == ServersTab.lan && t != ServersTab.lan) {
      _cancelLanRediscovery(markPending: false);
    }
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;
    final prevTab = tab;
    final leavingWardogsInternet = prevTab == ServersTab.internet && isWardogsGame;
    if (leavingWardogsInternet) {
      _savedWardogsGeoRegion = fGeoRegion;
    }
    _multi.remove(tab);
    _anchor.remove(tab);
    tab = t;
    _viewportFirst = scroll[t] ?? 0;
    _wakeWardogsWaiters();
    _multi.remove(t);
    _anchor.remove(t);
    _setting('srv.tab', '${t.id}');
    if (t == ServersTab.internet) {
      final active = _ServersModelBase.realOf(game).$1;
      _loadDeferredGame(active);
      if (active.isNotEmpty) {
        _touchInternet(active);
      }
      if (isWardogsGame && _savedWardogsGeoRegion.isNotEmpty) {
        fGeoRegion = _normalizeWardogsRegionLabel(_savedWardogsGeoRegion);
        _savedWardogsGeoRegion = '';
        _saveFilters();
      }
    } else {
      // Lists, History, and Lan open on All games: a game left chosen there would hide entries
      _allGamesOn(t);
    }
    if (filterByCountry && !isWardogsGame) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        _saveFilters();
      }
    } else {
      final normGeo = _normalizeGeoRegion(fGeoRegion);
      if (normGeo != fGeoRegion || fGeoCountry.isNotEmpty) {
        fGeoRegion = normGeo;
        fGeoCountry = '';
        _saveFilters();
      }
    }
    _geoCountries = null;
    _viewRebuildReason = 'tab';
    _changed();
    if (DebugLog.enabled) {
      DebugLog.log('ui', 'tab tab=${t.label.toLowerCase()} game=$debugGameKey');
    }
    if (t == ServersTab.internet) {
      _showInternet(_ServersModelBase.realOf(game).$1);
    } else if (t == ServersTab.lists || t == ServersTab.history) {
      unawaited(refreshEntries());
    } else if (t == ServersTab.lan) {
      unawaited(searchLan(purge: false));
    }
  }

  /// The game of the current tab as chosen ("" = all games, not on Internet); may be a virtual entry (L14). On Lists
  /// and History a game without entries counts as All games (05 L24).
  @override
  String get game {
    final g = _game[tab] ?? '';
    if (g.isNotEmpty && (tab == ServersTab.lists || tab == ServersTab.history) && !listGames.contains(g)) {
      return '';
    }
    return g;
  }


  /// Parses a WARDOGS sidebar path (`WARDOGS`, `WARDOGS\u001ftier`, `WARDOGS\u001ftier\u001fregion`)
  /// into `(tier, regionKey)`. Returns null for non-WARDOGS entries or invalid paths.
  @override
  (String tier, String region)? _wardogsPathOf(String entry) {
    final parts = entry.split(_ServersModelBase.modSep);
    if (parts.isEmpty) return null;
    final d = catalog.byName(parts[0]);
    if (d == null || d.key != 'wardogs') return null;
    if (parts.length == 1) return ('', '');
    if (parts.length > 3) return null;
    final tier = parts[1].trim().toLowerCase();
    if (tier != 'official' && tier != 'community') return null;
    if (parts.length == 2) return (tier, '');
    final region = wardogsRegionKeyOf(parts[2]);
    if (region.isEmpty) return null;
    return (tier, region);
  }

  /// What a game choice shows: a mod entry as "Mod name (folder)", WARDOGS paths as "WARDOGS - Tier - Region".
  String gameLabel(String name) {
    final wd = _wardogsPathOf(name);
    if (wd != null) {
      final real = _ServersModelBase.realOf(name).$1;
      if (wd.$1.isEmpty) return real;
      final tier = wd.$1 == 'official' ? 'Official' : 'Community';
      if (wd.$2.isEmpty) return '$real - $tier';
      return '$real - $tier - ${formatWardogsRegion(wd.$2)}';
    }
    final at = name.indexOf(_ServersModelBase.modSep);
    if (at <= 0) {
      return name;
    }
    final folder = name.substring(at + 1);
    final shown = JoinTemplates(catalog).modNameFor(catalog.byName(name.substring(0, at)), folder);
    // a name that is its folder shows as the name ("Heretic", not "heretic")
    return shown.isEmpty ? folder : (shown.toLowerCase() == folder.toLowerCase() ? shown : '$shown ($folder)');
  }

  /// A row of the open game list: a mod entry with its servers in square brackets (L14c).
  String gameChoiceLabel(String name) {
    final n = _modCounts[name];
    return n == null ? gameLabel(name) : '${gameLabel(name)}  [$n]';
  }
  /// The catalog name of a sidebar entry (Counter-Strike 1.6 is Half-Life (Steam)).
  @override
  String realName(String name) => _ServersModelBase.realOf(name).$1;

  @override
  GameList? get internetList => _internet[_ServersModelBase.realOf(_game[ServersTab.internet] ?? '').$1];

  /// The name [chooseGame] keeps for [name] (a virtual entry, a mod entry, a WARDOGS tier/region path, Doom for a Doom carrier); null: no such game.
  @override
  String? chosenNameOf(String name) {
    final v = virtualGames.where((x) => x.$1.toLowerCase() == name.toLowerCase()).firstOrNull;
    final isMod = name.indexOf(_ServersModelBase.modSep) > 0;
    var d = catalog.byName(isMod ? _ServersModelBase.realOf(name).$1 : (v?.$2 ?? name));
    if (name.isNotEmpty && d == null) {
      return null;
    }
    if (isMod && d != null) {
      if (d.key == 'wardogs') {
        final wd = _wardogsPathOf(name);
        if (wd == null) {
          return null;
        }
        if (wd.$1.isEmpty) return d.name;
        return wd.$2.isEmpty
            ? '${d.name}${_ServersModelBase.modSep}${wd.$1}'
            : '${d.name}${_ServersModelBase.modSep}${wd.$1}${_ServersModelBase.modSep}${wd.$2}';
      }
      final seg = name.substring(name.indexOf(_ServersModelBase.modSep) + 1);
      if (seg.isEmpty || seg.contains(_ServersModelBase.modSep)) {
        return null;
      }
      return '${d.name}${_ServersModelBase.modSep}$seg';
    }
    // a Doom carrier (Find servers of an Odamex entry) chooses Doom (03 rule 20a)
    if (d != null && !isMod && v == null && !isListedGame(d)) {
      d = catalog.byName(shownGameName(catalog, d.name, ''));
    }
    return v?.$1 ?? d?.name ?? '';
  }

  /// Selects a sidebar game/mod/WARDOGS entry: for WARDOGS nodes, keeps `game == 'WARDOGS'` and syncs
  /// Tier -> [fVersion] and Region -> [fGeoRegion] while preserving unrelated filters when already on WARDOGS.
  @override
  void selectSidebarGame(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      final real = _ServersModelBase.realOf(entry).$1;
      final tierLabel = _wardogsTierDisplayLabel(wd.$1);
      final regionLabel = wd.$2.isEmpty ? '' : _normalizeWardogsRegionLabel(formatWardogsRegion(wd.$2));
      if (!isWardogsGame || _ServersModelBase.realOf(game).$1 != real) {
        chooseGame(real);
      }
      setFilters(version: tierLabel, geoRegion: regionLabel);
      openOnly(entry);
      return;
    }
    chooseGame(entry);
    openOnly(entry);
  }

  /// Chooses a game (L14): another game clears Version, Mode, Map and Name; Internet shows the cache or scans.
  @override
  void chooseGame(String name) {
    final rawChosen = chosenNameOf(name);
    if (rawChosen == null) {
      return;
    }
    final wd = _wardogsPathOf(rawChosen);
    final wdHasSub = wd != null && wd.$1.isNotEmpty;
    final real = wdHasSub ? _ServersModelBase.realOf(rawChosen).$1 : rawChosen;
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final isMod = real.indexOf(_ServersModelBase.modSep) > 0;
    if (real != game) {
      _navRev++;
      _viewportGen++;
      _scrollViewportTimer?.cancel();
      _scrollViewportTimer = null;
      scroll[tab] = 0;
      settings.set('srv.scroll.${tab.id}', '0');
      _viewportFirst = 0;
      scrollResetGen++;
      _multi.remove(tab);
      _anchor.remove(tab);
      final prevReal = _ServersModelBase.realOf(game).$1;
      final nextReal = _ServersModelBase.realOf(real).$1;
      final switchedGame = nextReal != prevReal;
      if (switchedGame) {
        _savedWardogsGeoRegion = '';
      }
      if (tab == ServersTab.internet && switchedGame) {
        final stopAt = now();
        final stopMono = _mono();
        final dropEmpty = <String>[];
        for (final entry in _internet.entries) {
          final other = entry.value;
          if (entry.key == nextReal || !other.scanning) {
            continue;
          }
          other.scanGen++;
          final wasQuick = other.quickScanning;
          final s = other._stream;
          other._stream = null;
          s?.timer?.cancel();
          if (!wasQuick) {
            other.rows.removeWhere((r) => r.pending && !r.asked);
            for (var i = 0; i < other.rows.length; i++) {
              final row = other.rows[i];
              if (row.pending && row.rec.pingMs <= 0) {
                row.silent(at: stopAt, mono: stopMono);
              } else {
                row.pending = false;
              }
              row.no = i;
            }
            if (other.rows.isNotEmpty) {
              other.at ??= stopAt;
              other.incomplete = true;
            } else {
              dropEmpty.add(entry.key);
            }
          }
          other
            ..scanning = false
            ..quickScanning = false
            ..status = ''
            ..listed = 0
            ..probeTarget = 0
            ..sharedCarrierScan = false
            ..sources = [for (final src in other.sources) if (src.provider != 'querying') src]
            ..bump();
        }
        for (final key in dropEmpty) {
          _internet.remove(key);
        }
      }
      fVersion = '';
      fMode = '';
      fMap = '';
      fName = '';
      filterClears++;
      if (resetFiltersOnGameSwitch) {
        fGeoRegion = '';
        fGeoCountry = '';
        fLatency = 0;
        fMinPlayers = null;
        fMaxPlayers = null;
        fNotFull = false;
        fNoPassword = false;
        fNoBots = false;
        fWdLimitedGear = false;
        fWdInfantryOnly = false;
        fWdHardcore = false;
        fL4d2Official = false;
        hideDead = false;
        if (tab == ServersTab.internet) {
          hideFake = true;
        } else if (scanInstalledOnly) {
          settings.setBool('lan.installedOnly', false);
        }
      } else {
        final prevWardogs = prevReal.isNotEmpty && catalog.byName(prevReal)?.key == 'wardogs';
        final nextWardogs = nextReal.isNotEmpty && catalog.byName(nextReal)?.key == 'wardogs';
        if (switchedGame) {
          if (prevWardogs || nextWardogs) {
            fGeoRegion = '';
            fGeoCountry = '';
          }
          fWdLimitedGear = false;
          fWdInfantryOnly = false;
          fWdHardcore = false;
          if (!(prevReal.isEmpty && isL4d2GameName(nextReal))) {
            fL4d2Official = false;
          }
        }
      }
      _saveFilters();
    }
    _game[tab] = real;
    _setting('srv.game.${tab.id}', real);
    if (real.isNotEmpty) {
      // a mod entry counts as its game in the recent games
      used(isMod ? _ServersModelBase.realOf(real).$1 : real);
      if (tab == ServersTab.internet) {
        final realGame = _ServersModelBase.realOf(real).$1;
        _loadDeferredGame(realGame);
        _touchInternet(realGame);
      }
    }
    if (wdHasSub) {
      final tierLabel = _wardogsTierDisplayLabel(wd.$1);
      final regionLabel = wd.$2.isEmpty ? '' : _normalizeWardogsRegionLabel(formatWardogsRegion(wd.$2));
      if (fVersion != tierLabel || fGeoRegion != regionLabel) {
        fVersion = tierLabel;
        fGeoRegion = regionLabel;
        scrollResetGen++;
        _versions = null;
        _saveFilters();
      }
    }
    _viewRebuildReason = 'game';
    _changed();
    if (DebugLog.enabled && sw != null) {
      final (catGame, mod) = _ServersModelBase.realOf(real);
      final d = catalog.byName(catGame);
      final cachedRows = tab == ServersTab.internet ? (_internet[catGame]?.rows.length ?? 0) : _source.length;
      final viewRows = view.length;
      DebugLog.log(
        'ui',
        'game name=${catGame.isEmpty ? 'all' : catGame} key=${d?.key ?? 'all'} mod=$mod cachedRows=$cachedRows viewRows=$viewRows loadMs=${sw.elapsedMilliseconds}',
      );
      if (tab == ServersTab.internet) {
        DebugLog.log('ui', 'viewport game=${d?.key ?? 'all'} first=$_viewportFirst visible=$_viewportVisible');
      }
    }
    if (tab == ServersTab.internet && real.isNotEmpty) {
      _showInternet(_ServersModelBase.realOf(real).$1);
    }
  }

  /// 08 G57a: the game files were read again (01 rule 11c): a tab whose chosen game is gone shows All games (Internet:
  /// no game) and the kept lists of games that left go; the other settings stay for a block put back.
  @override
  void catalogChanged() {
    _catalogSeen = catalog.generation;
    for (final t in ServersTab.values) {
      final g = _game[t] ?? '';
      if (g.isNotEmpty && chosenNameOf(g) == null) {
        _game[t] = '';
        settings.set('srv.game.${t.id}', '');
        if (t == tab) {
          fVersion = '';
          fMode = '';
          fMap = '';
          fName = '';
          filterClears++;
          fGeoRegion = '';
          fGeoCountry = '';
          fWdLimitedGear = false;
          fWdInfantryOnly = false;
          fWdHardcore = false;
          fL4d2Official = false;
          _saveFilters();
        }
      }
    }
    _pendingCacheSlices.removeWhere((g, _) => catalog.byName(g) == null);
    _inFlightCacheSlices.removeWhere((g, _) => catalog.byName(g) == null);
    if (_pendingCacheSlices.isEmpty && _inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
    _entryMutRev++;
    final gone = [
      for (final g in _internet.keys)
        if (catalog.byName(g) == null) g,
    ];
    if (gone.isNotEmpty) {
      for (final name in gone) {
        _serializedCacheSlices.remove(name);
        final g = _internet.remove(name);
        if (g != null) {
          g.scanGen++;
          final s = g._stream;
          if (s != null) {
            s.timer?.cancel();
            s.timer = null;
            g._stream = null;
          }
        }
      }
      saveCache();
    }
    _modCounts = const <String, int>{};
    _allGamesGen = -1;
    _gameCellKind.clear();
    _baselineAddonsCache = Expando<String>();
    _clearIconCaches();
    _save();
    _changed();
  }

  /// 08 G57a: Remove game took [key] (shown as [name]) out of the game files: no setting, list or row names it any
  /// more. [entries]: the ids of its library entries that went. Nothing for a game the catalog still has (a shipped
  /// game whose own block went).
  void forgetGame(String key, String name, {Iterable<String> entries = const <String>[]}) {
    for (final id in entries) {
      settings.ini.remove('redist.skip.$id');
    }
    if (key.isEmpty || catalog.byKey(key) != null) {
      catalogChanged();
      return;
    }
    bool named(String g) => _ServersModelBase.realOf(g).$1.toLowerCase() == name.toLowerCase();
    for (final list in const ['games.pinned', 'games.recent']) {
      final keys = _keys(list);
      if (keys.remove(key)) {
        settings.set(list, keys.join(','));
      }
    }
    _used.removeWhere((x) => named(x.$1));
    _saveMru();
    settings.ini.remove('join.mode.$key');
    if (name.isNotEmpty) {
      settings.ini
        ..remove('join.pick.$name')
        ..remove('lists.off.$name');
      // saved servers stay, without the game: they take the game of their next answer (05 L26)
      var inLists = false, inHistory = false;
      for (final l in lists.names) {
        for (final e in lists.entries(l)) {
          if (e.game.toLowerCase() == name.toLowerCase()) {
            e.game = '';
            inLists = true;
          }
        }
      }
      for (final h in history.all) {
        if (h.game.toLowerCase() == name.toLowerCase()) {
          h.game = '';
          inHistory = true;
        }
      }
      if (inLists) {
        saveLists();
      }
      if (inHistory) {
        saveHistory();
      }
      for (final rows in _entryRows.values) {
        rows.removeWhere((_, r) => named(r.rec.game));
      }
      _entryMutRev++;
      final n = lan.rows.length;
      lan.rows.removeWhere((r) => named(r.rec.game));
      if (lan.rows.length != n) {
        for (final (i, x) in lan.rows.indexed) {
          x.no = i;
        }
      }
    }
    catalogChanged();
  }

  /// A game chosen or joined (L28).
  @override
  void used(String game) {
    _used.removeWhere((x) => x.$1 == game);
    _used.insert(0, (game, now()));
    if (_used.length > 50) {
      _used.removeRange(50, _used.length);
    }
    _saveMru();
  }


  @override
  List<String> _keys(String setting) => settings.get(setting).split(',').where((k) => k.isNotEmpty).toList();

  // a Doom carrier of an old setting is no game of its own (03 rule 20a)
  String? _nameOfKey(String k) {
    final d = catalog.byKey(k);
    return d != null ? (isListedGame(d) ? d.name : null) : (virtualGames.any((v) => v.$1 == k) ? k : null);
  }

  /// A game of the tab's game list (L14): Internet only games with an online source.
  bool _inTab(String game) {
    if (tab != ServersTab.internet) {
      return true;
    }
    final d = catalog.byName(_ServersModelBase.realOf(game).$1);
    return d != null && net.hasSource(d);
  }

  @override
  String? _keyOf(String game) {
    final k = virtualGames.any((v) => v.$1 == game) ? game : catalog.byName(game)?.key;
    return k == null || k.contains(',') ? null : k;
  }

  List<String> _names(String setting) => [
    for (final k in _keys(setting))
      ?_nameOfKey(k),
  ];

  String? _pinnedRaw;
  int _pinnedGen = -1;
  List<String> _pinnedList = const <String>[];
  Set<String> _pinnedSet = const <String>{};

  void _ensurePinned() {
    final raw = settings.get('games.pinned');
    final gen = catalog.generation;
    if (_pinnedRaw == raw && _pinnedGen == gen) {
      return;
    }
    _pinnedRaw = raw;
    _pinnedGen = gen;
    final list = List<String>.unmodifiable(_names('games.pinned'));
    _pinnedList = list;
    _pinnedSet = Set<String>.unmodifiable(list);
  }

  List<String> get pinned {
    _ensurePinned();
    return _pinnedList;
  }

  Set<String> get _pinnedNames {
    _ensurePinned();
    return _pinnedSet;
  }

  List<String> get recentGames {
    final p = _pinnedNames;
    return [
      for (final g in _names('games.recent'))
        if (!p.contains(g)) g,
    ];
  }

  /// The sidebar Servers list: pinned, then recent; on Internet only games with an online source (the settings keep the
  /// others for the Lists tab).
  List<String> get sidebarGames => [...pinned, ...recentGames].where(_inTab).toList();

  bool isPinned(String game) => _pinnedNames.contains(game);

  void _saveLists(List<String> pin, List<String> recent) {
    final r = [
      for (final k in recent)
        if (!pin.contains(k)) k,
    ];
    _setting('games.pinned', pin.join(','));
    _setting('games.recent', r.take(_ServersModelBase.recentMax).join(','));
    _changed(view: false);
  }

  /// A game picked in the sidebar game picker: chosen, expanded for its mods (collapsing others), and at the top of the recent part unless pinned.
  @override
  void pickGame(String game) {
    chooseGame(game);
    openOnly(game);
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    final pin = _keys('games.pinned');
    if (pin.contains(k)) {
      return;
    }
    final recent = _keys('games.recent')..remove(k);
    _saveLists(pin, [k, ...recent]);
  }

  /// Pins a game (end of the pinned part) or unpins it (top of the recent part).
  void togglePin(String game) {
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    final pin = _keys('games.pinned');
    final recent = _keys('games.recent')..remove(k);
    if (pin.remove(k)) {
      _saveLists(pin, [k, ...recent]);
    } else {
      _saveLists([...pin, k], recent);
    }
  }

  /// "Remove from list": the game leaves the pinned and the recent part.
  void removeFromSidebar(String game) {
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    _saveLists(_keys('games.pinned')..remove(k), _keys('games.recent')..remove(k));
  }

  /// Moves a pinned game to [index] of the pinned part (drag).
  void movePinned(String game, int index) {
    final k = _keyOf(game);
    final pin = _keys('games.pinned');
    if (k == null || !pin.remove(k)) {
      return;
    }
    // [index] counts the pinned rows shown (Internet hides games without an online source)
    final shown = [for (final g in sidebarGames) if (g != game && isPinned(g)) ?_keyOf(g)];
    final i = index.clamp(0, shown.length);
    final at = i < shown.length ? pin.indexOf(shown[i]) : (shown.isEmpty ? pin.length : pin.indexOf(shown.last) + 1);
    pin.insert(at < 0 ? pin.length : at, k);
    _saveLists(pin, _keys('games.recent'));
  }

  /// The games a single server can be looked up in here: in a browser those with a feed, and WARDOGS with its own service.
  List<String> get askableGames => <String>[
    for (final g in catalog.games)
      if (isListedGame(g) && (net.canAsk(g) || g.key == 'wardogs')) g.name,
  ];

  /// The servers of [game] are listed by the desktop app only: a page has no UDP and there is no feed of them.
  bool desktopOnly(String game) => game.isNotEmpty && net.desktopOnly(catalog.byName(_ServersModelBase.realOf(game).$1));

  /// The Internet list in front stays empty here because its game needs the desktop app.
  bool get listNeedsDesktop =>
      tab == ServersTab.internet && game.isNotEmpty && (desktopOnly(game) || internetList?.note == needsDesktopNote);

  /// Whether the sidebar game picker lists only installed games (05 L28, `games.picker.installedOnly`).
  bool get pickerInstalledOnly => hostHasGames && settings.getBool('games.picker.installedOnly', false);

  void setPickerInstalledOnly(bool on) {
    if (pickerInstalledOnly == on) {
      return;
    }
    _setting('games.picker.installedOnly', on ? '1' : '0');
    _changed(view: false);
  }

  /// The game picker's parts (05 L28): without a filter and with `Installed only` off, "Pinned" and
  /// "All games" (all non-pinned games together in alphabetical order, installed games not pulled into a separate group
  /// at the top); with `Installed only` on, only installed games ("Pinned" for installed pinned games and "Installed");
  /// with a filter one flat list by match (starts, word start, inside), then by name, heading "".
  List<(String, List<String>)> pickerSections(String filter, {bool? installedOnly}) {
    final f = filter.trim().toLowerCase();
    final only = installedOnly ?? pickerInstalledOnly;
    final pins = pinned.where(_inTab).toList();
    final inst = installedGames?.call() ?? const <String>{};
    bool installed(String g) => inst.contains(_ServersModelBase.realOf(g).$1);
    if (f.isEmpty) {
      if (only) {
        final shownPins = pins.where(installed).toList();
        final rest = orderGames(allGames.where((g) => !shownPins.contains(g) && installed(g)));
        return [
          if (shownPins.isNotEmpty) ('Pinned', shownPins),
          if (rest.isNotEmpty) ('Installed', rest),
        ];
      }
      final rest = orderGames(allGames.where((g) => !pins.contains(g)));
      return [
        if (pins.isNotEmpty) ('Pinned', pins),
        ('All games', rest),
      ];
    }
    final wordStart = RegExp(r'[\s:(\-]' + RegExp.escape(f));
    int quality(String g) {
      final n = g.toLowerCase();
      if (n.startsWith(f)) return 0;
      if (wordStart.hasMatch(n)) return 1;
      return n.contains(f) ? 2 : 3;
    }

    final pool = [...pins, ...allGames.where((g) => !pins.contains(g))];
    final scores = <String, int>{};
    final hits = <String>[];
    for (final g in pool) {
      if (only && !installed(g)) continue;
      final q = quality(g);
      if (q < 3) {
        scores[g] = q;
        hits.add(g);
      }
    }
    final byName = orderGames(hits);
    final at = {for (var i = 0; i < byName.length; i++) byName[i]: i};
    byName.sort((a, b) => scores[a]! != scores[b]! ? scores[a]!.compareTo(scores[b]!) : at[a]!.compareTo(at[b]!));
    return [('', byName)];
  }

  /// "Scan only installed games" (05 L24, `lan.installedOnly`): Lists, History and Lan show only servers of
  /// installed games.
  @override
  bool get scanInstalledOnly => settings.getBool('lan.installedOnly', false);

  void setScanInstalledOnly(bool on) {
    _setting('lan.installedOnly', on ? '1' : '0');
    _changed();
  }

  /// A game that is not installed (dim in the long list and the popup); false while the library is not known.
  bool notInstalled(String g) {
    final inst = installedGames?.call();
    return inst != null && !inst.contains(_ServersModelBase.realOf(g).$1);
  }

  int _allGamesGen = -1;
  List<String>? _allGamesInternet;
  List<String>? _allGamesOther;

  /// Every game with an online source (Internet) or every game (other tabs), in list order (L14).
  List<String> get allGames {
    if (_allGamesGen != catalog.generation) {
      _allGamesGen = catalog.generation;
      _allGamesInternet = null;
      _allGamesOther = null;
    }
    if (tab == ServersTab.internet) {
      return _allGamesInternet ??= orderGames([
        ...catalog.games.where((g) => isListedGame(g) && net.hasSource(g)).map((g) => g.name),
        for (final v in virtualGames) v.$1,
      ]);
    }
    return _allGamesOther ??= orderGames([
      ...catalog.games.where(isListedGame).map((g) => g.name),
      for (final v in virtualGames) v.$1,
    ]);
  }

  /// The games of the filter's Game box (05 L14b): the games of the tab's list in list order (Internet: only games
  /// with an online source).
  /// Under the chosen game, whatever game it is, while its rows hold 2 or more mod folders: its 20 biggest mods (L14c).
  List<String> get gameChoices {
    final all = allGames;
    final real = _ServersModelBase.realOf(game).$1;
    final at = all.indexOf(real);
    final top = at < 0 ? const <MapEntry<String, int>>[] : _modsOf(real);
    _modCounts = top.isEmpty ? const <String, int>{} : <String, int>{for (final e in top) e.key: e.value};
    return top.isEmpty ? all : <String>[...all.sublist(0, at + 1), for (final e in top) e.key, ...all.sublist(at + 1)];
  }


  /// The Game box of the classic 2003 filter (05 L14e): All games first, then [gameChoices].
  List<String> get boxChoices => <String>[_ServersModelBase.allGamesChoice, ...gameChoices];

  /// What the Game box shows: the chosen game, else All games (never the first game of the list).
  String get boxGame => game.isEmpty ? _ServersModelBase.allGamesChoice : game;

  /// A choice of the Game box: All games clears the game.
  void chooseBoxGame(String g) => chooseGame(g == _ServersModelBase.allGamesChoice ? '' : g);

  /// The icon of a Game box entry; none for All games.
  String boxIconOf(String g) => g == _ServersModelBase.allGamesChoice ? '' : iconOf(g);
}
