part of 'servers_model.dart';

/// Named lists, quick-add address entry, history, and undo for [ServersModel].
mixin _ServersModelLists on _ServersModelBase {
  // Named lists (L19, D4).

  /// Adds rows to a list; returns how many were new.
  int addToList(String list, Iterable<ListRow> rows) {
    final n = lists.add(list, [
      for (final r in rows)
        ListEntry(
          game: r.rec.game,
          host: r.rec.host,
          port: r.rec.port,
          qport: r.rec.queryPort,
          title: plainText(r.rec.name),
          invite: r.rec.invite,
          joinCode: r.rec.joinCode,
        ),
    ]);
    saveLists();
    _changed();
    return n;
  }

  /// Lists in the sidebar: Favorites first, then by name (design window-extra-lists).
  List<String> get listNames {
    final l = lists.names;
    final fav = l.where((n) => n.toLowerCase() == 'favorites').toList();
    return [...fav, ...l.where((n) => !fav.contains(n))];
  }

  bool inAnyList(ListRow r) => _listKeys.contains(r.key);

  /// The favorites list (05, always there): the band's Favorite action (06 S12).
  bool isFavorite(ListRow r) {
    final cached = _favKeysCache ??= <String>{
      for (final e in lists.entries(ServersModel.favorites)) listEntryKey(e),
    };
    return cached.contains(r.key);
  }

  void toggleFavorite(ListRow r) {
    if (isFavorite(r)) {
      lists.remove(ServersModel.favorites, [serverId(r.rec.host, r.rec.port, invite: r.rec.invite)]);
      saveLists();
      _changed();
    } else {
      addToList(ServersModel.favorites, [r]);
    }
  }

  Set<String> get _listKeys {
    final cur = lists.current;
    final cached = _listKeysCache;
    if (cached != null && _listKeysName == cur) {
      return cached;
    }
    _listKeysName = cur;
    return _listKeysCache = <String>{
      for (final e in lists.entries(cur)) listEntryKey(e),
    };
  }

  void useList(String name) {
    _navRev++;
    lists.use(name);
    // 05 L24: another list opens on All games
    _allGamesOn(ServersTab.lists);
    saveLists();
    _changed();
    unawaited(refreshEntries());
  }

  /// [base] as a name no list has: "NAME", "NAME 2" ..., at most 40 characters with the number.
  String _freeName(String base) {
    final taken = {for (final n in lists.names) n.toLowerCase()};
    var name = NamedLists.cleanName(base);
    for (var i = 2; taken.contains(name.toLowerCase()); i++) {
      name = NamedLists.nameWith(base, ' $i');
    }
    return name;
  }

  /// "+ New list": a free name "New list", "New list 2" ...
  String? newList([String base = 'New list']) {
    final name = _freeName(base);
    if (!lists.create(name)) {
      return null;
    }
    saveLists();
    _changed();
    return name;
  }

  /// The name of a list as it is written, for any case of [name].
  String _asKept(String name) => lists.names.firstWhere((n) => n.toLowerCase() == name.toLowerCase(), orElse: () => name);

  bool renameList(String from, String to) {
    final was = _asKept(from);
    final ok = lists.rename(from, to);
    if (ok) {
      final named = NamedLists.cleanName(to);
      final rows = _entryRows.remove(_ServersModelBase._listKey(was));
      if (rows != null) {
        _entryRows[_ServersModelBase._listKey(named)] = rows;
      }
      for (var i = 0; i < _undo.length; i++) {
        if (_undo[i].$1.toLowerCase() == from.toLowerCase()) {
          _undo[i] = (named, _undo[i].$2);
        }
      }
      saveLists();
      _changed();
    }
    return ok;
  }

  String? duplicateList(String name) {
    final n = lists.duplicate(name);
    if (n != null) {
      saveLists();
      _changed();
    }
    return n;
  }

  /// A typed name for a new list (Server lists, L19): false when taken or at the limit (no "NAME 2" as [newList]).
  bool createList(String name) {
    final ok = lists.create(name);
    if (ok) {
      saveLists();
      _changed();
    }
    return ok;
  }

  /// The ServersModel.favorites hold nothing that another list does not (L19 "saved").
  bool get favoritesSaved => lists.currentIsSaved();

  /// Save ServersModel.favorites as [name] (L19).
  bool saveFavoritesAs(String name) => createListFrom(() => lists.saveCurrentAs(name));

  /// Double click in Server lists (05 L19a): the ServersModel.favorites hold [source]'s servers in its order;
  /// how many, -1 when it failed.
  int replaceFavoritesWith(String source) {
    final n = lists.replaceCurrentWith(source);
    if (n >= 0) {
      final listKey = _ServersModelBase._listKey(lists.current);
      final listRows = _entryRows[listKey];
      if (listRows != null) {
        final keep = <String>{
          for (final e in lists.entries(lists.current))
            _ServersModelBase._entryRowKey(e.host, e.port, e.qport, e.game, invite: e.invite),
        };
        listRows.removeWhere((k, _) => !keep.contains(k));
        if (listRows.isEmpty) {
          _entryRows.remove(listKey);
        }
      }
      saveLists();
      _changed();
      unawaited(refreshEntries());
    }
    return n;
  }

  bool createListFrom(bool Function() make) {
    final ok = make();
    if (ok) {
      saveLists();
      _changed();
    }
    return ok;
  }

  bool deleteList(String name) {
    final prevCur = lists.current;
    final was = _asKept(name);
    final ok = lists.delete(name);
    if (ok) {
      if (lists.current != prevCur) {
        _navRev++;
      }
      _entryRows.remove(_ServersModelBase._listKey(was));
      _undo.removeWhere((u) => u.$1.toLowerCase() == name.toLowerCase());
      saveLists();
      _changed();
    }
    return ok;
  }


  /// Remove from list (Del); Ctrl+Z puts the entries back at their places (50 steps).
  void removeFromList(Iterable<ListRow> rows) {
    final l = lists.current;
    final all = lists.entries(l);
    final keys = {for (final r in rows) r.key};
    final gone = [
      for (var i = 0; i < all.length; i++)
        if (keys.contains(listEntryKey(all[i]))) (i, all[i].copy()),
    ];
    if (gone.isEmpty) {
      return;
    }
    lists.remove(l, [for (final (_, e) in gone) listEntryId(e)]);
    final listRows = _entryRows[_ServersModelBase._listKey(l)];
    if (listRows != null) {
      for (final (_, e) in gone) {
        listRows.remove(_ServersModelBase._entryRowKey(e.host, e.port, e.qport, e.game, invite: e.invite));
      }
      if (listRows.isEmpty) {
        _entryRows.remove(_ServersModelBase._listKey(l));
      }
    }
    _undo.add((l, gone));
    if (_undo.length > 50) {
      _undo.removeAt(0);
    }
    saveLists();
    _changed();
  }

  /// A Lists row dropped at [to] (05 L15b): the order on screen with [row] moved becomes the list's own
  /// order, entries the filters hide stay at their places; # ascending from now on.
  void moveEntry(ListRow row, int to) {
    if (tab != ServersTab.lists) {
      return;
    }
    final keys = [for (final r in view) r.key]..remove(row.key);
    keys.insert(to.clamp(0, keys.length), row.key);
    final l = lists.current;
    final old = lists.entries(l);
    final byKey = {for (final e in old) listEntryKey(e): e};
    final shown = keys.toSet();
    final moved = <ListEntry>[for (final k in keys) ?byKey[k]];
    var at = 0;
    final next = <ListEntry>[
      for (final e in old)
        if (!shown.contains(listEntryKey(e))) e else if (at < moved.length) moved[at++],
    ];
    if (!lists.replace(l, next)) {
      return;
    }
    saveLists();
    _setSort('#', true);
    _changed();
  }

  /// Ctrl+Z on Lists: the last removed entries back at their places, those added again since stay as they are. False when
  /// there is no room for all of them; they can come back later then.
  bool undoRemove() {
    if (_undo.isEmpty) {
      return false;
    }
    final (l, gone) = _undo.last;
    final next = List<ListEntry>.of(lists.entries(l));
    final have = {for (final e in next) listEntryKey(e)};
    for (final (i, e) in gone) {
      if (have.add(listEntryKey(e))) {
        next.insert(i.clamp(0, next.length), e);
      }
    }
    if (!lists.replace(l, next)) {
      return false;
    }
    _undo.removeLast();
    saveLists();
    _changed();
    return true;
  }

  /// Quick add (05 L18a): on the Lists tab the Map field takes addresses (`srv.quickadd.fav`, on by default).
  @override
  bool get quickAdd => tab == ServersTab.lists && settings.getBool('srv.quickadd.fav', true);

  /// The window's look has the classic 2003 filter bar: the Quick add label (05 L18a) and Scan only
  /// installed games (L24a). Elsewhere the Map field always filters the map (05 L2c) and the installed switch hides
  /// nothing (L24f). Set by the Servers window as it builds.
  @override
  bool get classicBar => _classicBar;
  set classicBar(bool on) {
    if (on != _classicBar) {
      _classicBar = on;
      _narrowOnly = false;
      _sortOnly = false;
      _flipOnly = false;
      _viewDirty = true;
      _patch = null;
      _touchedRows.clear();
      _counts = null;
      _fakeMatchesCache = null;
      _fakeMatchRows = null;
    }
  }

  void setQuickAdd(bool on) {
    _setting('srv.quickadd.fav', on ? '1' : '0');
    _changed();
  }

  /// Enter in Quick add: every address of [text] into the open list, hosts without a port by L18; true when one was added.
  Future<bool> quickAddSubmit(String text) async {
    if (text.trim().isEmpty) {
      return false;
    }
    // the list open at Enter: the port search can take seconds, another list may be open by then
    final list = lists.current;
    final t = await _withPorts(text.trim());
    if (_disposed) {
      return false;
    }
    if (!lists.names.contains(list)) {
      // renamed or deleted meanwhile: it does not come back
      note = 'The list is gone: nothing was added.';
      _changed(view: false);
      return false;
    }
    final before = {for (final e in lists.entries(list)) listEntryKey(e)};
    final (added, existing, _) = pasteInto(lists, list, t);
    if (added > 0) {
      saveLists();
      _narrowOnly = false;
      _sortOnly = false;
      _flipOnly = false;
      _viewDirty = true;
      _patch = null;
      _touchedRows.clear();
      _counts = null;
      _fakeMatchesCache = null;
      _fakeMatchRows = null;
      // another tab or list open by now keeps its own chosen row
      final open = tab == ServersTab.lists && lists.current == list;
      final newest = open ? view.where((r) => !before.contains(r.key)).firstOrNull : null;
      if (newest != null) {
        select(newest);
      }
      unawaited(refreshEntries());
    }
    note = added > 0
        ? 'Added to ${list.toLowerCase() == 'favorites' ? 'favorites' : list}'
        : (existing > 0 ? 'These servers are already in the favorites.' : noAddressTyped);
    _changed();
    return added > 0;
  }

  /// 13 S100i: an address entered in IP/Port: ServersModel.favorites opens at once, the server is added there when new and chosen.
  /// The text is read by the one reader of typed addresses (05 L16a): its first address counts.
  Future<bool> enterAddress(String text) async {
    final t = text.trim();
    final (valid, _) = parseAddresses(t);
    if (valid.isEmpty) {
      return false;
    }
    final gen = ++_enterAddressGen;
    final nav0 = _navRev;
    final (host, typedPort, qport) = valid.first;
    final port = noPortHosts(t).contains(host)
        ? await findPort(
            host,
            each: () {
              if (!_disposed && _enterAddressGen == gen && _navRev == nav0) {
                _looking(host);
              }
            },
          )
        : typedPort;
    if (_disposed || _enterAddressGen != gen || _navRev != nav0) {
      return false;
    }
    if (port == null) {
      note = noAddressTyped;
      _changed(view: false);
      return false;
    }
    final addr = qport > 0 ? '$host:$port:$qport' : '$host:$port';
    final targetKey = rowKey(host, port);
    setTab(ServersTab.lists);
    if (lists.current.toLowerCase() != ServersModel.favorites.toLowerCase()) {
      useList(ServersModel.favorites);
    }
    final navAfter = _navRev;
    await addServers(ServersModel.favorites, addr, resolvePorts: false);
    if (_disposed || _enterAddressGen != gen || _navRev != navAfter) {
      return false;
    }
    ListRow? hit;
    for (final r in view) {
      if (r.key == targetKey) {
        hit = r;
        break;
      }
    }
    if (hit != null) {
      select(hit);
    }
    return hit != null;
  }

  /// 05 L18, L18c: [text] with a port for every host written without one (1 to 5 of them); the notice says which host
  /// is looked for, for as long as its ports are tried. Hosts that cannot resolve or answer stay portless and are rejected.
  Future<String> _withPorts(String text, {bool? queries}) async {
    final hosts = noPortHosts(text);
    if (hosts.isEmpty || hosts.length > 5) {
      return text;
    }
    var t = text;
    for (final h in hosts) {
      if (_disposed) {
        return t;
      }
      final port = await findPort(h, each: () => _looking(h), queries: queries);
      if (port != null) {
        t = withPort(t, h, port);
      }
    }
    return t;
  }

  void _looking(String host) {
    note = lookingLine(host);
    _changed(view: false);
  }

  /// L18: the first of the usual game ports at which [host] answers (1.8 s each).
  /// Falls back to 27015 only for valid IPv4 literals, `localhost`, or hostnames that actually resolve via DNS;
  /// returns null for unresolvable names (or non-IPv4 hosts without ports on Web where DNS/UDP are unavailable).
  /// [each] hears every port before it is tried.
  Future<int?> findPort(String host, {void Function()? each, bool? queries}) async {
    final canQuery = queries ?? hostHasQueries;
    if (!canQuery) {
      return isIpv4Address(host) ? 27015 : null;
    }
    for (final p in noPortCandidates) {
      if (_disposed) {
        return isIpv4Address(host) ? 27015 : null;
      }
      each?.call();
      try {
        if (await net.probe(null, host, p, 0).timeout(const Duration(milliseconds: 1800)) != null) {
          return p;
        }
      } on Object {
        // no answer on this port
      }
    }
    if (_disposed) {
      return isIpv4Address(host) ? 27015 : null;
    }
    if (isIpv4Address(host) || host.toLowerCase() == 'localhost') {
      return 27015;
    }
    final resolver = queryResolve ?? net.queryEnv?.net.resolve;
    if (resolver != null) {
      try {
        final resolved = await resolver(host, 1500);
        if (!_disposed && resolved != null && resolved.trim().isNotEmpty) {
          return 27015;
        }
      } on Object {
        // DNS resolution failed
      }
    }
    return null;
  }

  /// Add a server (05 L17b): every address of [text] into [list], hosts without a port by
  /// L18, the new entries with [game] (a game to join with; '' = none); the note.
  Future<String> addServers(String list, String text, {String game = '', bool resolvePorts = true, bool? queries}) async {
    final t = resolvePorts ? await _withPorts(text, queries: queries) : text;
    if (_disposed) {
      return '';
    }
    final (added, existing, _) = pasteInto(lists, list, t, game: game);
    if (added > 0) {
      saveLists();
      unawaited(refreshEntries());
    }
    // 05 L17d: typed text (Add a server, the Lists paste field, IP/Port)
    note = pasteNote(added, existing, typed: true);
    _changed();
    return note;
  }

  /// The list Add a server and a paste fill (L17b, L17f): the open list on Favorites, else the list named Favorites
  /// (the open list when there is none).
  String get addList => tab == ServersTab.lists ? lists.current : lists.names.firstWhere((n) => n.toLowerCase() == 'favorites', orElse: () => lists.current);

  /// The paste field (L17, D4): every address of [text] into the open list.
  String paste(String text) {
    final (added, existing, _) = pasteInto(lists, lists.current, text);
    saveLists();
    note = pasteNote(added, existing);
    _changed();
    unawaited(refreshEntries());
    return note;
  }

  String _finishListImport(ImportResult r, String baseName) {
    if (r.error != null) {
      return note = r.error!;
    }
    if (r.items.isEmpty) {
      return note = r.skipped > 0 ? 'No servers in the file, ${counted(r.skipped, 'line')} skipped.' : 'No servers in the file.';
    }
    final name = _freeName(NamedLists.cleanName(baseName).isEmpty ? 'Imported' : baseName);
    if (!lists.createWith(name, r.items)) {
      // the notice of a full file stands before this one
      note = 'No room for another list.';
      return note;
    }
    final n = lists.entries(name).length;
    lists.use(name);
    _navRev++;
    saveLists();
    note = '${counted(n, 'server')} imported${r.skipped > 0 ? ', ${r.skipped} skipped' : ''}';
    _changed();
    return note;
  }

  /// Import (L21) of a file's bytes into a new list named after the file.
  String importBytes(String fileName, Uint8List? bytes) {
    final base = fileName.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
    return _finishListImport(importList(fileName, bytes, catalog), base);
  }

  /// Read-only import of Steam `serverbrowser_hist.vdf` `history` block into a new named list.
  String importSteamHistoryBytes(Uint8List? bytes, {String listName = 'Steam history'}) =>
      _finishListImport(importSteamHistory(bytes, catalog), listName);

  /// Read-only merge of Steam `serverbrowser_hist.vdf` `history` block into reHLSW History.
  String importSteamHistoryToHistory(Uint8List? bytes) {
    if (bytes == null) return note = 'File not found.';
    if (bytes.length > maxListFile) return note = 'File is too large.';
    var raw = bytes;
    if (raw.length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) {
      raw = Uint8List.sublistView(raw, 3);
    }
    final hist = readSteamBrowserLists(utf8.decode(raw, allowMalformed: true), catalog)?.history;
    if (hist == null) return note = 'Not a Steam history file.';
    if (hist.isEmpty) return note = 'No servers in the file.';
    final before = <(String, int, String, String, DateTime, int)>[
      for (final h in history.all) (h.host.toLowerCase(), h.port, h.title, h.game, h.last, h.count),
    ];
    final added = history.importEntries(hist);
    var changed = before.length != history.all.length;
    if (!changed) {
      for (var i = 0; i < before.length; i++) {
        final h = history.all[i];
        if (before[i] != (h.host.toLowerCase(), h.port, h.title, h.game, h.last, h.count)) {
          changed = true;
          break;
        }
      }
    }
    note = '${counted(added, 'server')} imported';
    if (changed) {
      _invalidateHistoryCache();
      saveHistory();
      _changed();
    } else {
      noteOnly();
    }
    if (added > 0 && tab == ServersTab.history) {
      unawaited(refreshEntries());
    }
    return note;
  }

  /// Export (L20) of a list as the file's text.
  (String, int) exportText(String list, String ext) => exportList(list, lists.entries(list), ext, catalog);

  /// Export history... (L22): every joined server, newest first, in the list formats of L20.
  (String, int) exportHistoryText(String ext) => exportList(
    'history',
    [
      for (final h in history.all)
        ListEntry(
          game: h.game,
          host: h.host,
          port: h.port,
          qport: h.qport,
          title: h.title,
          invite: h.invite,
          joinCode: h.joinCode,
        ),
    ],
    ext,
    catalog,
  );

  /// Whether Undo remove has something to bring back (L19).
  bool get canUndoRemove => _undo.isNotEmpty;

  /// A server taken out of the history can come back (05 L19b, L22a).
  bool get canUndoHistoryRemove => _historyUndo.isNotEmpty;

  /// The Hidden servers report (F20) of the open Internet list.
  (String, String) fakeReport() {
    final g = internetList;
    if (g == null) {
      return hiddenReport(0, null, game);
    }
    final family = catalog.byName(g.game)?.family ?? '';
    final seen = <String>{};
    final log = <FakeEntry>[];
    for (final e in g.log) {
      final key = e.item.host.isEmpty ? '' : rowKey(e.item.host, e.item.port);
      if (key.isEmpty || seen.add(key)) {
        log.add(e);
      }
    }
    for (final r in g.rows) {
      if (r.fake != null) {
        final key = r.rec.host.isEmpty ? '' : rowKey(r.rec.host, r.rec.port);
        if (key.isEmpty || seen.add(key)) {
          log.add(FakeEntry(r.fakeItem(family: family), r.fake!));
        }
      }
    }
    return hiddenReport(counts.$2, log, g.game);
  }

  /// Recent (L30): the 10 newest History entries.
  List<(String, String)> get recent {
    final t = now();
    return [
      for (final h in history.all.take(10))
        (
          h.title.isEmpty
              ? (h.invite.isNotEmpty ? (h.joinCode.isNotEmpty ? h.joinCode : h.invite) : '${h.host}:${h.port}')
              : h.title,
          sinceText(h.last.toLocal(), t),
        ),
    ];
  }

  /// A Recent row clicked (L30): the History tab with that server selected, so the details follow it.
  /// The History row of sidebar Recent entry [i] (for direct double-click join).
  ListRow? recentRow(int i) {
    final l = history.all;
    if (i < 0 || i >= l.length) {
      return null;
    }
    return _entryRow(
      _ServersModelBase._historyKey,
      l[i].host,
      l[i].port,
      l[i].qport,
      l[i].game,
      l[i].title,
      invite: l[i].invite,
      joinCode: l[i].joinCode,
    )..no = i;
  }

  Map<String, HistoryItem> _historyLookup() {
    final all = history.all;
    final len = all.length;
    final first = len == 0 ? null : all[0];
    final last = len == 0 ? null : all[len - 1];
    final cached = _historyByKey;
    if (cached != null && _historyCacheLen == len && identical(_historyCacheFirst, first) && identical(_historyCacheLast, last)) {
      return cached;
    }
    final map = <String, HistoryItem>{};
    for (var i = 0; i < len; i++) {
      final h = all[i];
      map.putIfAbsent(historyItemKey(h), () => h);
    }
    _historyByKey = map;
    _historyCacheLen = len;
    _historyCacheFirst = first;
    _historyCacheLast = last;
    return map;
  }

  /// Last connected (05 L22d): the L22 text of [r]'s history entry; '' on other tabs.
  String lastConnectedOf(ListRow r) {
    if (tab != ServersTab.history) {
      return '';
    }
    final h = _historyLookup()[r.key];
    if (h == null) {
      return '';
    }
    return historyWhen(h.last.toLocal(), h.count, now().toLocal());
  }

  /// Remove server (L22a): [rows] leave the history, file and lists follow.
  void removeFromHistory(Iterable<ListRow> rows) {
    // L19: Ctrl+Z puts them back at their places
    final keys = {for (final r in rows) r.key};
    final all = history.all;
    final gone = <(int, HistoryItem)>[
      for (var i = 0; i < all.length; i++)
        if (keys.contains(historyItemKey(all[i]))) (i, all[i]),
    ];
    if (gone.isEmpty) {
      return;
    }
    for (final (_, e) in gone) {
      history.remove(e.host, e.port, invite: e.invite);
    }
    final histRows = _entryRows[_ServersModelBase._historyKey];
    if (histRows != null) {
      for (final (_, e) in gone) {
        histRows.remove(_ServersModelBase._entryRowKey(e.host, e.port, e.qport, e.game, invite: e.invite));
      }
      if (histRows.isEmpty) {
        _entryRows.remove(_ServersModelBase._historyKey);
      }
    }
    _invalidateHistoryCache();
    _historyUndo.add(gone);
    if (_historyUndo.length > 50) {
      _historyUndo.removeAt(0);
    }
    saveHistory();
    _changed();
  }


  /// Ctrl+Z on History (L19): the last removed entries back at their places; a server joined since keeps its new entry.
  bool undoHistoryRemove() {
    if (_historyUndo.isEmpty) {
      return false;
    }
    final gone = _historyUndo.removeLast();
    final all = history.all;
    final have = <String>{for (final x in all) historyItemKey(x)};
    for (final (i, e) in gone) {
      if (have.add(historyItemKey(e))) {
        all.insert(i.clamp(0, all.length), e);
      }
    }
    _invalidateHistoryCache();
    saveHistory();
    _changed();
    return true;
  }

  /// Remove server on sidebar Recent entry [i] (L22a).
  void removeRecent(int i) {
    final r = recentRow(i);
    if (r != null) {
      removeFromHistory([r]);
    }
  }

  /// Remove all entries from the history (and sidebar Recent).
  void clearRecent() {
    final all = <ListRow>[
      for (var i = 0; i < history.all.length; i++)
        ?recentRow(i),
    ];
    if (all.isNotEmpty) {
      removeFromHistory(all);
    }
  }

  void openRecent(int i) {
    final all = history.all;
    if (i < 0 || i >= all.length) {
      return;
    }
    final key = historyItemKey(all[i]);
    setTab(ServersTab.history);
    _sel[tab] = key;
    _multi[tab] = {key};
    _anchor[tab] = key;
    _setting('srv.sel.${tab.id}', key);
    _changed(view: false);
  }

}
