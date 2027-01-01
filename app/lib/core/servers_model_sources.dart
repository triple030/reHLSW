part of 'servers_model.dart';

/// Master source discovery, source toggles, and scan summaries for [ServersModel].
mixin _ServersModelSources on _ServersModelBase {
  // Sources (03 rule 65).

  @override
  bool _eligibleForNonSteamFeed(GameDef d) {
    if (d.key == 'wardogs' || !hasFeedUrl()) {
      return false;
    }
    final source = scanSource(catalog, d);
    if (source != d.onlineSource) {
      return false;
    }
    final parts = sourceParts(source);
    if (parts.isEmpty || parts.any((p) => p == 'valve' || p.startsWith('valve:'))) {
      return false;
    }
    for (final part in parts) {
      final kind = part.split(':').first;
      if (kind == 'ddnet' || kind == 'openmp') {
        return false;
      }
      final slot = scanSlot(kind, d.key);
      if (slot != null && userSlotEntries(catalog, slot).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  bool _usesNonSteamFeed(GameDef d) => _eligibleForNonSteamFeed(d) && net.hasFeedGame(d.key);

  /// The sources of a game: master hosts of its source parts (the shared lists for dpmaster, won2, GameSpy,
  /// UT2004 and Steam), at most 50; "Steam" for a Valve source. Master servers of the user (03 rule 61a) stand in
  /// place of the built-in ones of their slot, as the scan asks them.
  @override
  List<String> sourcesOf(String game) {
    final d = catalog.byName(_ServersModelBase.realOf(game).$1);
    if (d == null) {
      return const [];
    }
    final out = <String>[];
    void add(String h) {
      final n = masterSlash(h.trim()).split('/').first;
      if (n.isNotEmpty && out.length < 50 && !out.any((x) => x.toLowerCase() == n.toLowerCase())) {
        out.add(n);
      }
    }

    if (_usesNonSteamFeed(d)) {
      add('reHLSW Master');
    }
    // 03 rule 63a: a game without a built-in source shows the source its own slot gives
    final source = scanSource(catalog, d);
    final ownSlot = source != d.onlineSource;
    for (final part in sourceParts(source)) {
      final kind = part.split(':').first;
      final shared = const {
        'dpmaster': 'dpmaster',
        'won2': 'won2',
        'gs1': 'gamespy',
        'gsm': 'gamespy',
        'ut2k4': 'ut2k4',
        'valve': 'steam',
        'steam': 'steam',
      }[kind];
      if (kind == 'valve' || kind == 'steam') {
        add('Steam');
      }
      final slot = ownSlot ? 'game:${d.key}' : scanSlot(kind, d.key);
      final own = slot == null ? const <String>[] : userSlotEntries(catalog, slot);
      if (own.isNotEmpty) {
        own.forEach(add);
      } else if (shared != null) {
        (catalog.masterLists[shared] ?? const <String>[]).forEach(add);
      } else {
        sourceHosts(part).forEach(add);
      }
    }
    return out;
  }

  /// True when an enabled source [name] will actually be queried during an active scan of [d].
  bool _isQueriedSource(GameDef? d, String name) {
    if (d == null) {
      return true;
    }
    final k = name.toLowerCase();
    if (k == 'rehlsw master') {
      return _usesNonSteamFeed(d);
    }
    final source = scanSource(catalog, d);
    final parts = sourceParts(source);
    final hasValve = parts.any((p) => p.startsWith('valve:'));
    if (k == 'steam') {
      return hasValve && (hasSteamKey() || hasFeedUrl());
    }
    if (!hasValve && _usesNonSteamFeed(d) && !sourcesOff(d.name).contains('rehlsw master')) {
      return false;
    }
    if (!hasValve || parts.any((p) => !p.startsWith('valve:') && !p.startsWith('steam:'))) {
      return true;
    }
    final filters = [
      for (final p in parts)
        if (p.startsWith('valve:')) ...valveFilters(p),
    ];
    if (filters.isEmpty) {
      return true;
    }
    final own = userSlotEntries(catalog, source != d.onlineSource ? 'game:${d.key}' : 'valve');
    final entries = own.isNotEmpty ? own : cleanMasterEntries(catalog.masterLists['steam'] ?? const <String>[]);
    final matching = [
      for (final e in entries)
        if (e.split('/').first.toLowerCase() == k) e,
    ];
    if (matching.isEmpty) {
      return true;
    }
    for (final e in matching) {
      for (final fl in filters) {
        if (valvePortFor(e, fl) != null) {
          return true;
        }
      }
    }
    return false;
  }

  /// The rows of the Server sources window: before a scan the names in catalog order; during or after it Listed, Fake
  /// and Provided by of each source, most servers first, then querying or silent ones, then the switched off ones.
  List<SourceRow> sourceRows(String game) {
    final real = _ServersModelBase.realOf(game).$1;
    final names = sourcesOf(game);
    final off = sourcesOff(game);
    final g = _internet[real];
    final scanning = g?.scanning ?? false;
    final seen = {for (final x in g?.sources ?? const <SourceSeen>[]) x.name.toLowerCase(): x};
    if (seen.isEmpty && !scanning) {
      return [for (final n in names) SourceRow(n, off.contains(n.toLowerCase()) ? '-' : '', '', off.contains(n.toLowerCase()) ? 'Off' : '')];
    }
    final d = scanning ? catalog.byName(real) : null;
    final all = <String>[
      ...names,
      for (final x in seen.values)
        if (!names.any((n) => n.toLowerCase() == x.name.toLowerCase())) x.name,
    ];
    int rank(String n) {
      final k = n.toLowerCase();
      final x = seen[k];
      if (off.contains(k) || x?.provider == 'off') {
        return 2;
      }
      if (x == null || x.provider == 'querying' || x.provider == 'no answer' || x.provider == 'refused') {
        return 1;
      }
      return 0;
    }

    final rows = [
      for (final n in all)
        if (off.contains(n.toLowerCase()) || seen[n.toLowerCase()]?.provider == 'off')
          SourceRow(n, '-', '', 'Off')
        else if (seen[n.toLowerCase()] case final x? when x.provider == 'querying')
          SourceRow(n, '...', '', 'Querying...')
        else if (seen[n.toLowerCase()] case final x?)
          SourceRow(n, '${x.count}', x.fakes > 0 ? '${x.fakes}' : '', switch (x.provider) {
            'backend' => 'reHLSW Master',
            'both' => 'Both',
            'no answer' => 'No answer',
            'refused' => 'Key refused',
            _ => 'Master',
          })
        else if (scanning && _isQueriedSource(d, n))
          SourceRow(n, '...', '', 'Querying...')
        else
          SourceRow(n, '', '', ''),
    ];
    final order = {for (var i = 0; i < all.length; i++) all[i]: i};
    rows.sort((a, b) {
      final ra = rank(a.name), rb = rank(b.name);
      if (ra != rb) {
        return ra.compareTo(rb);
      }
      final ca = int.tryParse(a.listed) ?? -1, cb = int.tryParse(b.listed) ?? -1;
      return ca != cb ? cb.compareTo(ca) : order[a.name]!.compareTo(order[b.name]!);
    });
    return rows;
  }

  /// Sources switched off for a game (`lists.off.GAME`, at most 50 names).
  @override
  Set<String> sourcesOff(String game) => {
    for (final x in settings.get('lists.off.${_ServersModelBase.realOf(game).$1}').split(','))
      if (x.trim().isNotEmpty) x.trim().toLowerCase(),
  };

  void setSourceOn(String game, String source, bool on) {
    final off = sourcesOff(game);
    on ? off.remove(source.toLowerCase()) : off.add(source.toLowerCase());
    _setting('lists.off.${_ServersModelBase.realOf(game).$1}', off.take(50).join(','));
    _changed(view: false);
  }

  /// Re-evaluates fake verdicts across all loaded Internet lists (e.g. after remote banlist toggle or refresh).
  @override
  void rejudgeInternet() {
    if (_disposed) return;
    var any = false;
    for (final g in _internet.values) {
      if (g.scanning || g.rows.isEmpty) continue;
      final d = catalog.byName(g.game);
      final key = d?.key ?? '';
      judgeRows(g.rows, g.game, mirrors, bans: net.bans, gameKey: key, family: d?.family ?? '', persistFarms: false);
      g.bump();
      any = true;
    }
    if (any) {
      _changed();
    }
  }

  /// The note line of the sources window: live scan progress while scanning, else "A asked, B answered, F fake, N in
  /// the list" of the last scan, or "Not listed yet." when never scanned.
  String sourcesNote(String game) {
    final g = _internet[_ServersModelBase.realOf(game).$1];
    if (g != null && g.scanning) {
      final line = g.statusLine;
      return line.isNotEmpty ? line : 'Asking the master servers';
    }
    if (g == null || g.at == null) {
      return 'Not listed yet.';
    }
    final fakes = g.rows.where((r) => r.fake != null).length + g.leftOut;
    final asked = g.asked > 0 ? g.asked : g.rows.length;
    final answered = g.asked > 0 ? g.answered : g.rows.length;
    return '$asked asked, $answered answered, $fakes fake, ${g.rows.length - g.rows.where((r) => r.fake != null).length} in the list';
  }
}
