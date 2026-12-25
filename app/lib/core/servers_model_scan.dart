part of 'servers_model.dart';

/// Scanning, LAN discovery, streaming master updates, and auto-refresh for [ServersModel].
mixin _ServersModelScan on _ServersModelBase {
  /// One LAN search over every game with LAN ports (L24), then every server asked once more alone, 16 at a time (L26).
  /// When [purge] is true (explicit Refresh all), existing LAN rows are cleared immediately so fresh answers stream in
  /// from zero while known LAN hosts and servers stay intact in [net] for unicast probing.
  @override
  Future<void> searchLan({bool purge = true}) async {
    if (lan.scanning) {
      return;
    }
    final gen = ++lan.scanGen;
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
          lan.rows.add(ListRow(f, query: queryOf(_families, catalog, f), no: lan.rows.length)
            ..pings.add(f.pingMs > 0 ? f.pingMs : 0)
            ..answeredAt = now()
            ..answeredMono = _mono());
        }
        lan.bump();
        _changed();
      }

      // every step reads ServersModel.lanScanStatus: the core's step texts are not shown
      final found = await net.lanSearch(games, found: put, cancelled: cancelled);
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
      settings
        ..set('lan.knownHosts', hosts)
        ..set('lan.knownServers', servers);
      _save();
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
        lan
          ..scanning = false
          ..status = ''
          ..listed = 0;
        _changed();
      }
    }
  }

  /// Refresh all (L26): Internet and Lan purge the current list and search again, while Lists and History re-query every entry.
  @override
  Future<void> refreshAll({bool purge = true}) async {
    note = '';
    if (tab == ServersTab.lan) {
      return searchLan(purge: purge);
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
    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen;
    // Purge the previous ephemeral master list immediately so the user sees a clean fresh scan.
    final stream = _ScanStream(g);
    if (purge) {
      g
        ..rows.clear()
        ..leftOut = 0
        ..log = const []
        ..note = ''
        ..sources = const []
        ..bump();
    }
    g
      ..scanning = true
      ..status = 'Asking the master servers'
      ..asked = 0
      ..answered = 0
      ..listed = 0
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
              ..listed = 0;
            _changed();
          }
          return;
        }
      } else {
        unawaited(banRefresh);
      }
    }
    Future<List<ServerRecord>>? later;
    List<Seen> playerSnaps = const [];
    Map<String, int> steamPlayers = const {};
    var feedUsed = false;
    try {
      final r = await net.scan(
        d,
        off: sourcesOff(d.name),
        dropFakes: false,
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
      final rRows = r.rows;
      final gRows = g.rows;
      final gLen = gRows.length;
      for (var i = 0; i < rRows.length; i++) {
        final rawF = rRows[i];
        final f = d.key == 'wardogs' ? _mergeWardogsCachedDetail(rawF) : rawF;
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
          final k = recKey(f);
          old = byKey[k];
          if (old == null && f.invite.isEmpty) {
            if (f.queryPort > 0 && f.queryPort != f.port) {
              final qk = rowKey(f.host, f.queryPort);
              old = byKey[qk] ?? (byQuery.isEmpty ? null : byQuery[qk]);
            } else if (byQuery.isNotEmpty) {
              old = byQuery[k];
            }
          }
        }
        if (old == null) {
          final row = ListRow(f, query: queryOfFor(d, fam, f), no: i)
            ..pings.add(f.pingMs > 0 ? f.pingMs : 0)
            ..answeredAt = at
            ..answeredMono = monoAt;
          keep.add(row);
          continue;
        }
        if (!stream.answeredRows.contains(old)) {
          old.answer(f, at: at, mono: monoAt);
        }
        old.no = i;
        keep.add(old);
        keptRows.add(old);
      }
      // A listed server that never answered stays as a "no answer" row after the answered ones (05 L0): a list that
      // filled up never falls to a few rows. A row that answered but is not in the result was left out
      // (fake, wrong game) and goes. Hide unresponsive hides the silent rows. A row asked directly during the scan (a link,
      // 07 J11) keeps its own answer.
      if (keptRows.length < gLen) {
        for (var i = 0; i < gLen; i++) {
          final x = gRows[i];
          final direct = stream.directRows.contains(x);
          if (!keptRows.contains(x) && (direct || !stream.answeredRows.contains(x))) {
            if (!direct) {
              x.silent(at: at, mono: monoAt);
            }
            x.no = keep.length;
            keep.add(x);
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
      _applyCrossGameBans(g.rows, d.key);
      g.bump();
      mark('fakes');
      g
        ..leftOut = r.leftOut
        ..log = r.fakeLog
        ..note = r.note
        ..sources = r.sources
        ..at = now();
      saveCache();
      mark('cache');
      later = r.later;
      playerSnaps = r.playerSnaps;
      steamPlayers = r.steamPlayers;
      feedUsed = r.feedUsed;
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
      g.bump();
    } finally {
      stream.timer?.cancel();
      if (identical(g._stream, stream)) {
        g._stream = null;
      }
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..status = ''
          ..listed = 0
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
    // 04 P2-P6: local client observer runs asynchronously in the background after follow-ups settle;
    // skipped only when the R2 static feed actually delivered the list (avoids 50 s UDP tail and shared-hoster false positives).
    if (!cancelled() && !g.scanning && identical(g.at, scanAt) && identical(_internet[d.name], g) && !feedUsed && d.family == 'goldsrc' && g.rows.length >= 2) {
      unawaited(
        net
            .observe(
              [for (final x in g.rows) x.rec],
              game: d.key,
              playerSnaps: playerSnaps,
              steamPlayers: steamPlayers,
              cancelled: () => _disposed || g.scanning || !identical(g.at, scanAt) || !identical(_internet[d.name], g),
              onUpdated: () {
                if (_disposed || g.scanning || !identical(g.at, scanAt) || !identical(_internet[d.name], g)) {
                  return;
                }
                judgeRows(g.rows, d.name, mirrors, bans: net.bans, gameKey: d.key, family: d.family);
                _applyCrossGameBans(g.rows, d.key);
                g.bump();
                _changed();
              },
            )
            .catchError((Object _) => null),
      );
    }
  }

  /// Stops an active refresh/scan on the current tab immediately, keeping rows received so far.
  @override
  void stopRefresh() {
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
        _applyCrossGameBans(g.rows, key);
        g.at = now();
      }
      g
        ..scanning = false
        ..status = ''
        ..listed = 0
        ..sources = [for (final s in g.sources) if (s.provider != 'querying') s]
        ..bump();
      _changed();
      return;
    }
    if (tab == ServersTab.lan) {
      if (!lan.scanning) {
        return;
      }
      lan.scanGen++;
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
        ..bump();
      _changed();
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
    final byKey = {for (final x in g.rows) x.key: x};
    for (final f in got) {
      final x = byKey[rowKey(f.host, f.port)];
      if (x == null) {
        continue;
      }
      final nextListed = f.listed >= 0 ? f.listed : x.rec.listed;
      final nextProto = x.rec.proto == 0 && f.proto > 0 ? f.proto : x.rec.proto;
      final nextVersion = f.version.isNotEmpty && (isRehldsWonVersion(f.version) || x.rec.version.isEmpty) ? f.version : x.rec.version;
      final nextWon = f.rehldsWon ?? x.rec.rehldsWon;
      if (nextListed != x.rec.listed || nextProto != x.rec.proto || nextVersion != x.rec.version || nextWon != x.rec.rehldsWon) {
        x.rec = x.rec.copyWith(listed: nextListed, proto: nextProto, version: nextVersion, rehldsWon: nextWon);
      }
    }
    final gameDef = catalog.byName(game);
    final key = gameDef?.key ?? '';
    judgeRows(g.rows, game, mirrors, bans: net.bans, gameKey: key, family: gameDef?.family ?? '');
    _applyCrossGameBans(g.rows, key);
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
  static const int _immediateFullJudgeMaxRows = 2000;

  void _streamFlush(_ScanStream s, {bool notify = true}) {
    s.timer?.cancel();
    s.timer = null;
    if (_disposed || (s.listedRows.isEmpty && s.foundRows.isEmpty)) {
      return;
    }
    final hadFound = s.foundRows.isNotEmpty;
    final sw = ServersModel.flushMicros == null ? null : (Stopwatch()..start());
    final List<ListRow> changed;
    var fakeFlipped = false;
    try {
      changed = _streamApply(s);
      if (notify && hadFound && s.list.rows.isNotEmpty) {
        final g = s.list;
        final gameDef = catalog.byName(g.game);
        final key = gameDef?.key ?? '';
        final family = gameDef?.family ?? '';
        final bans = net.bans;
        // O(batch) incremental live judging for newly arrived/changed answered rows.
        for (var i = 0; i < changed.length; i++) {
          final r = changed[i];
          if (r.pending) continue;
          final rec = r.rec;
          String? nextFake;
          if (bans != null && bans.isAllowed(rec.host, rec.port)) {
            nextFake = null;
          } else {
            nextFake = bans?.why(rec.host, rec.port, game: key, gamedir: rec.folder, appId: rec.appId) ??
                judgeSingleFake(r.fakeItem(family: family), mirrors: mirrors);
            if (nextFake == null && playersNotBelievable(rec.players, rec.listed)) {
              nextFake = 'claims ${rec.players} players, player list has ${rec.listed}';
            }
            if (nextFake == null && r.fake != null) {
              // Preserve existing cluster/farm verdict between periodic full passes.
              nextFake = r.fake;
            }
          }
          if (r.fake != nextFake) {
            r.fake = nextFake;
            fakeFlipped = true;
          }
        }
        // Periodic full judgeRows (farm/clone clusters) every 4 s (or immediately for small lists <= 2,000 rows).
        final nowMono = _mono();
        final runFull = s.lastFullJudge == null
            ? g.rows.length <= _immediateFullJudgeMaxRows
            : nowMono - s.lastFullJudge! >= _fullJudgeEvery;
        s.lastFullJudge ??= nowMono;
        if (runFull) {
          s.lastFullJudge = nowMono;
          final answered = <ListRow>[
            for (var i = 0; i < g.rows.length; i++)
              if (!g.rows[i].pending) g.rows[i],
          ];
          if (answered.isNotEmpty) {
            final before = [for (var i = 0; i < answered.length; i++) answered[i].fake];
            judgeRows(answered, g.game, mirrors, bans: bans, gameKey: key, family: family, persistFarms: false);
            _applyCrossGameBans(answered, key);
            for (var i = 0; i < answered.length; i++) {
              if (answered[i].fake != before[i]) {
                fakeFlipped = true;
                changed.add(answered[i]);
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

  /// The queued rows into the list; gives the rows that changed or came. The address index lives as long as the scan and
  /// is made again only when someone else changed the list.
  List<ListRow> _streamApply(_ScanStream s) {
    final g = s.list;
    final q = _families;
    final d = catalog.byName(g.game);
    final fam = q.of(d);
    final at = now();
    final monoAt = _mono();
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
    ListRow? find(ServerRecord f) {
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

    for (var i = 0; i < s.listedRows.length; i++) {
      final rawF = s.listedRows[i];
      final f = d?.key == 'wardogs' ? _mergeWardogsCachedDetail(rawF) : rawF;
      final have = find(f);
      if (have != null) {
        if (s.seenRows.add(have)) {
          g.listed++;
        }
        continue;
      }
      // the source's fields (Steam rows: name, map, players); an address alone shows "?" players
      final x = ListRow(f, query: queryOfFor(d, fam, f), no: g.rows.length, asked: f.max > 0 || f.name.isNotEmpty)..pending = true;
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
      final have = find(f);
      if (have != null) {
        final was = have.key;
        have.answer(f, at: at, mono: monoAt);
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
          ..pings.add(f.pingMs > 0 ? f.pingMs : 0)
          ..answeredAt = at
          ..answeredMono = monoAt;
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
      final gen = ++lan.scanGen;
      bool cancelled() => _disposed || lan.scanGen != gen;
      final rows = List.of(lan.rows);
      lan
        ..scanning = true
        ..status = 'Asking ${counted(rows.length, 'server')}';
      _changed();
      try {
        for (var i = 0; i < rows.length; i += lanRepingParallel) {
          if (cancelled()) {
            return;
          }
          await Future.wait(rows.skip(i).take(lanRepingParallel).map((r) => _askEntry(r, cancelled: cancelled)));
        }
        if (!cancelled()) {
          lan.at = now();
        }
      } finally {
        if (!_disposed && lan.scanGen == gen) {
          lan
            ..scanning = false
            ..status = '';
          _changed();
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
    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen;
    g
      ..scanning = true
      ..status = auto ? 'Updating servers ...' : 'Asking ${counted(g.rows.length, 'server')}';
    _changed();
    try {
      final bans = net.bans;
      final candidates = <ListRow>[];
      if (hideFake) {
        final seen = Set<ListRow>.identity();
        bool isConfirmedBan(ListRow r) {
          if (bans == null) return false;
          final rec = r.rec;
          if (bans.isAllowed(rec.host, rec.port)) return false;
          return bans.why(rec.host, rec.port, game: d.key, gamedir: rec.folder, appId: rec.appId) != null;
        }

        for (final r in view) {
          if (r.fake == null && !isConfirmedBan(r) && seen.add(r)) {
            candidates.add(r);
          }
        }
        for (final r in g.rows) {
          if (r.fake == null && !isConfirmedBan(r) && seen.add(r)) {
            candidates.add(r);
          }
        }
        for (final r in g.rows) {
          if (r.fake != null && !isConfirmedBan(r) && seen.add(r)) {
            candidates.add(r);
          }
        }
      } else {
        candidates.addAll(g.rows);
      }
      final byQuery = <Endpoint, List<ListRow>>{};
      var queued = 0;
      for (final r in candidates) {
        if (queued >= quickRefreshMax) {
          break;
        }
        final group = byQuery[r.query];
        if (group != null) {
          group.add(r);
        } else {
          byQuery[r.query] = <ListRow>[r];
          queued++;
        }
      }
      g
        ..asked = 0
        ..answered = 0;
      final got = await net.requery(d, byQuery.keys.toList(), progress: _progress(g, cancelled), cancelled: cancelled);
      if (cancelled()) {
        return;
      }
      final byGame = <String, ServerRecord>{for (final f in got) rowKey(f.host, f.port): f};
      final byQ = <Endpoint, ServerRecord>{for (final f in got) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port): f};
      final at = now();
      final monoAt = _mono();
      final mirrorNow = mirrors.clock.nowMs();
      for (final group in byQuery.values) {
        for (final r in group) {
          final f = byGame[r.key] ?? byQ[r.query];
          if (f != null) {
            r.answer(f.copyWith(game: d.name), at: at, mono: monoAt);
            if (r.rec.invite.isEmpty) {
              mirrors.noteKey(r.key, r.rec.name, r.rec.map, mirrorNow);
            } else {
              mirrors.note(r.rec.host, r.rec.port, r.rec.name, r.rec.map);
            }
          } else {
            r.silent(at: at, mono: monoAt);
          }
        }
      }
      judgeRows(g.rows, d.name, mirrors, bans: net.bans, gameKey: d.key, family: d.family);
      _applyCrossGameBans(g.rows, d.key);
      g.bump();
      g.at = now();
      saveCache();
    } on Object catch (e) {
      if (cancelled()) {
        return;
      }
      try {
        BoundLog.sink?.call('Quick refresh of ${d.name} failed: $e');
      } on Object {
        // log failure never hides the recovery
      }
    } finally {
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..status = '';
        _changed();
      }
    }
  }


  Future<void> _delayWardogsBatch(bool Function() cancelled) async {
    final totalMs = wardogsQuickRefreshBatchGap.inMilliseconds;
    if (totalMs <= 0) return;
    var left = totalMs;
    while (left > 0 && !cancelled()) {
      final step = left > 50 ? 50 : left;
      await Future<void>.delayed(Duration(milliseconds: step));
      left -= step;
    }
  }

  /// Manual Quick refresh for WARDOGS: refreshes `/v1/snapshot` (ETag 304), then enriches currently visible/filtered
  /// rows missing or with expired weather (populated prioritized; empty included only when filtered <= 25),
  /// capped at 60 rows, concurrency 4, 250 ms batch spacing, cancellable via Stop refresh, aborting on 429/403/503.
  Future<void> _wardogsQuickRefresh(GameList g, GameDef d) async {
    final preGen = g.scanGen;
    await refreshAll(purge: false);
    if (_disposed || g.scanGen != preGen + 1 || g.scanning || g.rows.isEmpty) {
      return;
    }
    if (tab != ServersTab.internet || !identical(internetList, g)) {
      return;
    }
    final filtered = List<ListRow>.of(view);
    if (filtered.isEmpty) {
      return;
    }
    final includeEmpty = filtered.length <= 25;
    final candidates = <ListRow>[
      for (final r in filtered)
        if (isWardogsRow(r) &&
            (r.rec.players > 0 || includeEmpty) &&
            (!r.rec.map.contains(' (') || _cachedWardogsDetail(r.key) == null))
          r,
    ];
    if (candidates.isEmpty) {
      return;
    }
    candidates.sort((a, b) {
      final ap = a.rec.players > 0;
      final bp = b.rec.players > 0;
      if (ap != bp) return ap ? -1 : 1;
      return b.rec.players.compareTo(a.rec.players);
    });
    const maxRows = 60;
    const concurrency = 4;
    final targets = candidates.take(maxRows).toList();
    final gen = ++g.scanGen;
    bool cancelled() => _disposed || g.scanGen != gen;
    var rateLimited = false;
    var askedCount = 0;
    var answeredCount = 0;
    g
      ..scanning = true
      ..status = 'Fetching weather ...'
      ..asked = 0
      ..answered = 0
      ..listed = 0;
    _changed();
    try {
      for (var i = 0; i < targets.length && !cancelled() && !rateLimited; i += concurrency) {
        if (i > 0) {
          await _delayWardogsBatch(cancelled);
          if (cancelled() || rateLimited) break;
        }
        final batch = targets.skip(i).take(concurrency).toList();
        await Future.wait(<Future<void>>[
          for (final r in batch)
            () async {
              if (cancelled() || rateLimited) return;
              final detail = await fetchWardogsDetail(
                r,
                onStatus: (code) {
                  if (code == 429 || code == 403 || code == 503) {
                    rateLimited = true;
                  }
                },
                cancelled: cancelled,
              );
              if (cancelled()) return;
              askedCount++;
              if (detail != null) answeredCount++;
              g
                ..asked = askedCount
                ..answered = answeredCount;
              progressTick.value++;
            }(),
        ]);
      }
      if (!cancelled()) {
        if (rateLimited) {
          note = 'Weather lookup paused (rate limit).';
        }
        g.at = now();
        saveCache();
      }
    } finally {
      if (!_disposed && g.scanGen == gen) {
        g
          ..scanning = false
          ..status = '';
        _changed();
      }
    }
  }

  /// The row of an entry of the list or history [of] ([_entryKey]); an asked row keeps its answers across tabs.
  @override
  ListRow _entryRow(String of, String host, int port, int qport, String game, String title) {
    final rows = _entryRows[of] ??= <String, ListRow>{};
    final row = rows.putIfAbsent(_ServersModelBase._entryRowKey(host, port, qport, game), () {
      // a saved entry of a Doom carrier shows under Doom until its answer tells the map (03 rule 20a)
      final rec = ServerRecord(name: title, game: shownGameName(catalog, game, ''), players: 0, max: 0, map: '', pingMs: 0, host: host, port: port, queryPort: qport);
      return ListRow(rec, query: Endpoint(host, qport > 0 ? qport : port), asked: false, title: title);
    });
    if (row.title != title) {
      row
        ..title = title
        ..rec = row.asked ? row.rec : row.rec.copyWith(name: title);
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
        for (var i = 0; i < len; i++) _entryRow(of, l[i].host, l[i].port, l[i].qport, l[i].game, l[i].title)..no = i,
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
        for (var i = 0; i < len; i++) _entryRow(_ServersModelBase._historyKey, l[i].host, l[i].port, l[i].qport, l[i].game, l[i].title)..no = i,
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
    final due = all
        ? List.of(_entriesOf(tab))
        : _entriesOf(tab).where((r) => r.askedAt == null || _age(r.askedAt!, at: t) >= gap).take(refreshEntriesMax).toList();
    if (due.isEmpty) {
      return;
    }
    final run = _EntryRun(due);
    bool cancelled() => _disposed || !run.running;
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
    try {
      var next = 0;
      final workers = due.length < refreshEntriesParallel ? due.length : refreshEntriesParallel;
      Future<void> worker() async {
        while (true) {
          if (cancelled()) {
            return;
          }
          final i = next++;
          if (i >= due.length) {
            return;
          }
          await _askEntry(
            due[i],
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
    final d = catalog.byName(r.rec.game);
    if (!net.canAsk(d)) {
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
    _auto?.cancel();
    _auto = null;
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
    if (tab != ServersTab.lan || lan.scanning) {
      return;
    }
    _allGamesOn(ServersTab.lan);
    unawaited(searchLan(purge: false));
  }

  void startAutoRefresh() {
    _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
  }

}
