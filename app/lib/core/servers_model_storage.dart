part of 'servers_model.dart';

/// Local file persistence, filter/list/history saving, and ignore rules for [ServersModel].
mixin _ServersModelStorage on _ServersModelBase {
  String _read(String name, int max, {bool Function(String text)? readable}) {
    final b = _readBytes(name, max);
    final text = b == null ? '' : utf8.decode(b, allowMalformed: true);
    if (b != null && readable != null && !readable(text) && (fs.size(plat.joinPath(userDir, name)) ?? 0) > 0) {
      _unreadable.add(name);
    }
    return text;
  }

  /// The bytes of a file; a file that is there but over [max] counts as unreadable (L27a).
  @override
  Uint8List? _readBytes(String name, int max) {
    final path = plat.joinPath(userDir, name);
    final b = fs.read(path, max: max);
    final size = fs.size(path) ?? 0;
    if (b == null && size > max) {
      _unreadable.add(name);
    } else if (b == null && size > 0) {
      // L27b: there and not too big, yet not read: another program holds it; never written over this run
      _held.add(name);
    }
    return b;
  }

  /// Files another program held at load (L27b): not written this run.
  bool get heldAny => _held.isNotEmpty;

  void _write(String name, String text) => _writeBytes(name, utf8.encode(text));

  @override
  bool _writeBytes(String name, List<int> bytes) {
    if (_held.contains(name)) {
      return false;
    }
    var ok = true;
    try {
      fs.mkdirs(userDir);
      final path = plat.joinPath(userDir, name);
      if (_unreadable.contains(name) && fs.exists(path)) {
        // not kept aside (the move throws): never written over
        fs.move(path, '$path.bad', overwrite: true);
      }
      _unreadable.remove(name);
      fs.writeAtomic(path, bytes);
    } on Object {
      // a folder that takes no file keeps the data for this run; said once (13 S6b)
      ok = false;
    }
    saved(name, ok);
    return ok;
  }

  /// A save into the data folder was refused and not taken since.
  bool get saveRefused => _refused.isNotEmpty;

  /// 13 S6a: the start found the folder unwritable and says so itself; refused saves then say nothing more.
  void refusedAtStart() => _startRefused = true;

  /// 13 S6b: every save into the data folder ends here (the model's files, settings, the library): [name] was written
  /// ([ok]) or refused (full disk, folder read only, file locked). Said once, by [warn], when the first file is refused;
  /// nothing more until every refused file was taken again. A file taken again writes the refused files again.
  @override
  void saved(String name, bool ok) {
    if (!ok) {
      final first = _refused.isEmpty;
      _refused.add(name);
      if (first && !_startRefused && !_disposed) {
        warn(_ServersModelBase.notKept);
      }
      return;
    }
    _refused.remove(name);
    _startRefused = false;
    if (_refused.isNotEmpty && !_disposed) {
      retrySaves();
    }
  }

  /// How a refused file is written again: the model's own files, and what the program adds (settings, the library).
  /// [save] writes the file [name] again after a refused save of it.
  void retryWith(String name, void Function() save) => _again[name] = save;

  /// Every file a save was refused for is written again (a file taken again, the program's end).
  @override
  void retrySaves() {
    if (_retrying) {
      return;
    }
    _retrying = true;
    try {
      for (final name in _refused.toList()) {
        _again[name]?.call();
      }
    } finally {
      _retrying = false;
    }
  }

  static final RegExp _digitsOnlyRx = RegExp(r'^\d+$');

  static int? _parsePlayerBound(String raw) {
    final t = raw.trim();
    if (t.isEmpty || !_digitsOnlyRx.hasMatch(t)) {
      return null;
    }
    final v = int.tryParse(t, radix: 10);
    return v == null ? 999 : v.clamp(0, 999);
  }

  void _load() {
    final t = settings.getInt('srv.tab', -1);
    tab = ServersTab.values.firstWhere((x) => x.id == t && (hostHasLan || x != ServersTab.lan), orElse: () => ServersTab.internet);
    var migratedWdTier = '';
    var migratedWdRegion = '';
    var migratedWdGame = false;
    for (final x in ServersTab.values) {
      final g = shownGameName(catalog, settings.get('srv.game.${x.id}'), '');
      // 08 G57a: a start never opens on a game the catalog does not know
      final chosen = g.isEmpty ? null : chosenNameOf(g);
      if (chosen != null && chosen.isNotEmpty) {
        final wd = _wardogsPathOf(chosen);
        if (wd != null && wd.$1.isNotEmpty) {
          final base = _ServersModelBase.realOf(chosen).$1;
          _game[x] = base;
          settings.set('srv.game.${x.id}', base);
          migratedWdGame = true;
          if (x == tab) {
            migratedWdTier = wd.$1 == 'official' ? 'Official' : 'Community';
            migratedWdRegion = wd.$2.isEmpty ? '' : formatWardogsRegion(wd.$2);
          }
        } else {
          _game[x] = chosen;
        }
      }
      final s = settings.get('srv.sel.${x.id}');
      _sel[x] = s.isEmpty ? null : s;
      scroll[x] = int.tryParse(settings.get('srv.scroll.${x.id}')) ?? 0;
    }
    // Hide fake servers and hide fake players default to on; other server-list filter checkboxes default to off.
    hideDead = settings.getBool('srv.hideDead', false);
    hideFake = settings.getBool('srv.hideFake', true);
    hideFakePlayers = settings.getBool(_ServersModelBase.hideFakePlayersKey, true);
    ListRow.setHideFakePlayersGlobal(hideFakePlayers);
    fName = settings.get('srv.f.name');
    fMap = settings.get('srv.f.map');
    final savedVer = settings.get('srv.f.version');
    if (savedVer.isEmpty) {
      fVersion = '';
    } else {
      final selectedGame = _ServersModelBase.realOf(_game[tab] ?? '').$1;
      final effSavedVer = effectiveServerVersion('', savedVer, game: selectedGame);
      fVersion = effSavedVer.isEmpty ? '' : normalizeFilterVersion(effSavedVer, catalog, game: selectedGame);
    }
    fMode = settings.get('srv.f.mode');
    fGeoRegion = settings.get('srv.f.geoRegion');
    fGeoCountry = settings.get('srv.f.geoCountry').trim();
    if (migratedWdTier.isNotEmpty) {
      if (fVersion.isEmpty) {
        fVersion = migratedWdTier;
      }
      if (migratedWdRegion.isNotEmpty && fGeoRegion.isEmpty) {
        fGeoRegion = migratedWdRegion;
      }
    }
    fLatency = settings.getInt('srv.f.latency', 0).clamp(0, 250);
    fMinPlayers = _parsePlayerBound(settings.get('srv.f.minPlayers'));
    fMaxPlayers = _parsePlayerBound(settings.get('srv.f.maxPlayers'));
    if (settings.getBool('srv.f.players', false)) {
      fMinPlayers = fMinPlayers == null ? 1 : math.max(1, fMinPlayers!);
      settings
        ..set('srv.f.minPlayers', '$fMinPlayers')
        ..set('srv.f.players', '0');
    }
    fNotFull = settings.getBool('srv.f.notFull', false);
    fNoPassword = settings.getBool('srv.f.noPass', false);
    fNoBots = settings.getBool('srv.f.noBots', false);
    fWdLimitedGear = settings.getBool('srv.f.wdLimitedGear', false);
    fWdInfantryOnly = settings.getBool('srv.f.wdInfantryOnly', false);
    fWdHardcore = settings.getBool('srv.f.wdHardcore', false);
    fL4d2Official = settings.getBool('srv.f.l4d2Official', false);
    _filtersKept = _filterValues();
    _sort = _ServersModelBase._sortOf(settings.get('srv.sort'), _sort);
    final (wc, wa) = _ServersModelBase._sortOf(settings.get('srv.sort.wardogs'), ('', true));
    if (wc.isNotEmpty) {
      _wardogsSort = (wc, wa);
    }
    _historySort = _ServersModelBase._sortOf(settings.get(_ServersModelBase._sortKey(ServersTab.history)), _historySort);
    for (final t in const [ServersTab.lists, ServersTab.lan]) {
      final (c, a) = _ServersModelBase._sortOf(settings.get(_ServersModelBase._sortKey(t)), ('', true));
      if (c.isNotEmpty) {
        t == ServersTab.lists ? _listsSort = (c, a) : _lanSort = (c, a);
      }
    }
    for (final line in settings.get('srv.mru').split('\n')) {
      final p = line.split('\t');
      // 13 S15b: seconds a date can hold (8.64e12 either side of 1970); out of it the line is left out
      final at = p.length == 2 ? int.tryParse(p[1]) : null;
      if (at != null && (at > _ServersModelBase._maxMruSeconds || at < -_ServersModelBase._maxMruSeconds)) {
        continue;
      }
      final used = catalog.byName(_ServersModelBase.realOf(p[0]).$1);
      if (at != null && p[0].isNotEmpty && used != null && isListedGame(used) && _used.length < 50) {
        _used.add((p[0], DateTime.fromMillisecondsSinceEpoch(at * 1000)));
      }
    }
    final favPath = plat.joinPath(userDir, 'favorites.json');
    final listFile = fs.exists(favPath) || !fs.exists(plat.joinPath(userDir, 'lists.json')) ? 'favorites.json' : 'lists.json';
    final rawLists = _read(listFile, maxListFile, readable: NamedLists.readable);
    final loadedLists = NamedLists.fromTextChecked(rawLists, pruneBareHosts: !hostHasQueries);
    lists = loadedLists.lists
      ..changed = _invalidateListKeys
      ..refused = () => warn(_ServersModelBase.listsFull);
    _invalidateListKeys();
    if (loadedLists.pruned > 0 && rawLists.trim().isNotEmpty) {
      saveLists();
    }
    ignored = IgnoredServers.fromText(_read('ignored.txt', IgnoredServers.maxFile));
    history = History.fromText(_read('history.json', historyFileMax, readable: History.readable), now: now);
    _invalidateHistoryCache();
    if (filterByCountry && !isWardogsGame) {
      fGeoRegion = '';
    } else {
      fGeoCountry = '';
      fGeoRegion = _normalizeGeoRegion(fGeoRegion);
    }
    if (migratedWdGame) {
      _saveFilters();
      _save();
    } else {
      _filtersKept = _filterValues();
    }
    _loadCache();
  }

  @override
  void _setting(String key, String value) {
    final prev = settings.ini[key];
    settings.set(key, value);
    if (DebugLog.enabled &&
        prev != value &&
        !key.startsWith('srv.scroll.') &&
        !key.startsWith('srv.sel.') &&
        key != 'srv.mru') {
      DebugLog.log('cfg', 'set key=$key val=${DebugLog.safeVal(key, value)}');
    }
    _save();
  }

  @override
  void _saveMru() => _setting('srv.mru', [for (final (g, at) in _used) '$g\t${at.millisecondsSinceEpoch ~/ 1000}'].join('\n'));

  @override
  Map<String, String> _filterValues() {
    String on(bool v) => v ? '1' : '0';
    return <String, String>{
      'srv.f.name': fName,
      'srv.f.map': fMap,
      'srv.f.version': fVersion,
      'srv.f.mode': fMode,
      'srv.f.geoRegion': fGeoRegion,
      'srv.f.geoCountry': fGeoCountry,
      'srv.f.latency': '$fLatency',
      'srv.f.minPlayers': fMinPlayers == null ? '' : '$fMinPlayers',
      'srv.f.maxPlayers': fMaxPlayers == null ? '' : '$fMaxPlayers',
      'srv.f.notFull': on(fNotFull),
      'srv.f.noPass': on(fNoPassword),
      'srv.f.noBots': on(fNoBots),
      'srv.f.wdLimitedGear': on(fWdLimitedGear),
      'srv.f.wdInfantryOnly': on(fWdInfantryOnly),
      'srv.f.wdHardcore': on(fWdHardcore),
      'srv.f.l4d2Official': on(fL4d2Official),
      'srv.hideDead': on(hideDead),
      'srv.hideFake': on(hideFake),
    };
  }

  /// Writes the filters that changed here. The others stay as they are: another tab of the web version can have set them.
  @override
  void _saveFilters() {
    final values = _filterValues();
    for (final e in values.entries) {
      if (_filtersKept[e.key] != e.value) {
        settings.set(e.key, e.value);
      }
    }
    _filtersKept = values;
    _save();
  }

  @override
  void saveLists() {
    final text = netJson(lists.toJson());
    // a file over this size is not read back (L27a): the one written before stays
    if (text.length > maxListFile) {
      warn(_ServersModelBase.listsFull);
      return;
    }
    _write('favorites.json', text);
  }

  /// Ignores [rows] for good (05 L36); the note says how many.
  void ignore(Iterable<ListRow> rows) {
    final n = ignored.add([for (final r in rows) r.key]);
    if (n > 0) {
      _entryMutRev++;
      _saveIgnored();
      note = n == 1 ? 'Ignored ${rows.first.address}' : 'Ignored $n servers';
      _changed();
    }
  }

  /// Shows [keys] again (Ignored servers, Stop ignoring).
  void unignore(Iterable<String> keys) {
    if (ignored.remove(keys) > 0) {
      _entryMutRev++;
      _saveIgnored();
      _changed();
    }
  }

  @override
  void _saveIgnored() => _write('ignored.txt', ignored.toText());

  @override
  bool _hidesIgnored(ListRow r) => tab != ServersTab.lists && ignored.length > 0 && ignored.contains(r.key);

  (ServersTab, List<ListRow>, int, int, int, int)? _ignoredHereKey;
  int _ignoredHereVal = 0;

  /// Ignored servers of this tab's rows (the "(N ignored)" link, 05 L36).
  int get ignoredHere {
    if (tab == ServersTab.lists || ignored.length == 0) return 0;
    final src = _source;
    final key = (tab, src, src.length, ignored.length, tab == ServersTab.lan ? lan.version : 0, _entryMutRev);
    if (_ignoredHereKey == key) return _ignoredHereVal;
    _ignoredHereKey = key;
    var count = 0;
    for (var i = 0; i < src.length; i++) {
      if (ignored.contains(src[i].key)) count++;
    }
    _ignoredHereVal = count;
    return count;
  }
  @override
  void saveHistory() => _write('history.json', netJson(history.toJson()));

  /// Reloads named server lists after another browser tab updates `favorites.json`.
  void takeOverLists() {
    if (_disposed || _held.contains('favorites.json')) {
      return;
    }
    final path = plat.joinPath(userDir, 'favorites.json');
    if (!fs.exists(path)) {
      lists = NamedLists()
        ..changed = _invalidateListKeys
        ..refused = () => warn(_ServersModelBase.listsFull);
      _invalidateListKeys();
      _changed();
      return;
    }
    final b = fs.read(path, max: maxListFile);
    if (b == null) {
      return;
    }
    final text = utf8.decode(b, allowMalformed: true);
    if (!NamedLists.readable(text)) {
      return;
    }
    final loaded = NamedLists.fromTextChecked(text, pruneBareHosts: !hostHasQueries);
    lists = loaded.lists
      ..changed = _invalidateListKeys
      ..refused = () => warn(_ServersModelBase.listsFull);
    _invalidateListKeys();
    if (loaded.pruned > 0) {
      saveLists();
    }
    _changed();
  }

  /// Reloads join history after another browser tab updates `history.json`.
  void takeOverHistory() {
    if (_disposed || _held.contains('history.json')) {
      return;
    }
    final path = plat.joinPath(userDir, 'history.json');
    if (!fs.exists(path)) {
      history = History(now: now);
      _invalidateHistoryCache();
      _changed();
      return;
    }
    final b = fs.read(path, max: historyFileMax);
    if (b == null) {
      return;
    }
    final text = utf8.decode(b, allowMalformed: true);
    if (!History.readable(text)) {
      return;
    }
    history = History.fromText(text, now: now);
    _invalidateHistoryCache();
    _changed();
  }

  /// Reloads ignored servers after another browser tab updates `ignored.txt`.
  void takeOverIgnored() {
    if (_disposed || _held.contains('ignored.txt')) {
      return;
    }
    final path = plat.joinPath(userDir, 'ignored.txt');
    if (!fs.exists(path)) {
      ignored = IgnoredServers();
    } else {
      final b = fs.read(path, max: IgnoredServers.maxFile);
      if (b == null) {
        return;
      }
      ignored = IgnoredServers.fromText(utf8.decode(b, allowMalformed: true));
    }
    _entryMutRev++;
    _changed();
  }
}
