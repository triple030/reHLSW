part of 'servers_model.dart';

/// Internet list LRU cache, debounced disk cache serialization, and deferred cache hydration for [ServersModel].
mixin _ServersModelCache on _ServersModelBase {
  @visibleForTesting
  int get cachedGameListCount => _internet.length;

  @visibleForTesting
  bool hasCachedGameList(String game) => _internet.containsKey(game);

  @visibleForTesting
  int entryRowCountOf(String listName) => _entryRows[_ServersModelBase._listKey(listName)]?.length ?? 0;

  @visibleForTesting
  int get entryRowBucketCount => _entryRows.length;

  @override
  GameList? _touchInternet(String name) {
    final g = _internet.remove(name);
    if (g != null) {
      _internet[name] = g;
    }
    return g;
  }

  @override
  GameList _ensureInternet(String name) {
    final existing = _internet.remove(name);
    if (existing != null) {
      _internet[name] = existing;
      return existing;
    }
    final g = GameList(name);
    _internet[name] = g;
    _evictOldInternetLists();
    return g;
  }

  void _putInternet(String name, GameList g) {
    _internet.remove(name);
    _internet[name] = g;
    _evictOldInternetLists();
  }

  @override
  void _evictOldInternetLists() {
    if (_internet.length <= _ServersModelBase.maxCachedGameLists) {
      return;
    }
    final keep = <String>{
      for (final v in _game.values)
        if (v.isNotEmpty) _ServersModelBase.realOf(v).$1,
    };
    final cur = _ServersModelBase.realOf(game).$1;
    if (cur.isNotEmpty) {
      keep.add(cur);
    }
    final victims = <String>[];
    var excess = _internet.length - _ServersModelBase.maxCachedGameLists;
    for (final entry in _internet.entries) {
      if (excess <= 0) {
        break;
      }
      final name = entry.key;
      final g = entry.value;
      if (g.scanning || keep.contains(name)) {
        continue;
      }
      victims.add(name);
      excess--;
    }
    for (final name in victims) {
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
  }
  /// Default debounce for disk cache saves after scans finish, coalescing rapid browsing.
  static const Duration defaultCacheSaveDebounce = Duration(milliseconds: 2500);

  /// Longer coalesce window when a large cache (> 2 MB) receives a small game update (< 1,000 rows).
  static const Duration largeCacheSmallDeltaDebounce = Duration(seconds: 30);

  /// Optional test override for post-scan cache save debounce.
  @visibleForTesting
  Duration? cacheSaveDebounce;

  /// Number of games with pre-serialized UTF-8 cache slices currently held in memory.
  @visibleForTesting
  int get serializedCacheSliceCount => _serializedCacheSlices.length;

  /// True when a debounced cache save is waiting to flush.
  @visibleForTesting
  bool get hasPendingDebouncedCacheSave => _cacheDebounceTimer != null || _cacheDebouncePending;
  final Set<String> _writtenCacheGames = <String>{};
  int _lastWrittenCacheBytes = 0;
  int _dirtyCacheRows = 0;

  /// Schedules a debounced cache save after a scan or refresh. Skips completely when [game] has 0 rows and was never
  /// persisted in cache, avoiding multi-megabyte no-op rewrites.
  @override
  void scheduleSaveCache({String? game, int dirtyRows = 0}) {
    if (_disposed) {
      return;
    }
    if (game != null) {
      final g = _internet[game];
      if (g != null && g.rows.isEmpty && !_writtenCacheGames.contains(game) && !_serializedCacheSlices.containsKey(game)) {
        return;
      }
      _serializedCacheSlices.remove(game);
    }
    final delta = dirtyRows > 0 ? dirtyRows : (game != null ? (_internet[game]?.rows.length ?? 0) : 0);
    _dirtyCacheRows += delta;
    final Duration delay;
    if (cacheSaveDebounce != null) {
      delay = cacheSaveDebounce!;
    } else if (!writesCacheAway(fs)) {
      delay = Duration.zero;
    } else if (_lastWrittenCacheBytes >= (2 << 20) && _dirtyCacheRows > 0 && _dirtyCacheRows < 1000) {
      delay = largeCacheSmallDeltaDebounce;
    } else {
      delay = defaultCacheSaveDebounce;
    }
    if (delay <= Duration.zero) {
      _saveCacheNow(syncWrite: false);
      return;
    }
    _cacheDebouncePending = true;
    _cacheWriteDone ??= Completer<void>();
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = Timer(delay, () {
      _cacheDebounceTimer = null;
      _cacheDebouncePending = false;
      if (!_disposed) {
        _saveCacheNow(syncWrite: false);
      }
    });
  }

  /// servers.cache.json (L27): Internet lists of up to 16 games, newest scan first; Lan rows are not kept. Written in
  /// slices of [cacheSlice] rows, one per event loop turn, so the end of a big scan never stops the window for the whole
  /// file (05 L27c); the bytes are those of one whole write. A newer save replaces one still running; [flushCache] ends it.
  @override
  void saveCache() => _saveCacheNow(syncWrite: false);

  @override
  void _saveCacheNow({required bool syncWrite}) {
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    _viewportCacheDirty = false;
    _lastCacheSaveMono = _mono();
    if (_pendingCacheSlices.isNotEmpty || _inFlightCacheSlices.isNotEmpty) {
      _hydrateAllPendingCache();
    }
    final l = _internet.values.where((g) => g.at != null && !g.incomplete && g.rows.isNotEmpty).toList()..sort((a, b) => b.at!.compareTo(a.at!));
    _serializedCacheSlices.removeWhere((name, _) => !_internet.containsKey(name));
    final entries = <(String, String, int, List<ServerRecord>, Uint8List?)>[];
    var rowsToEncode = 0;
    for (final g in l.take(cacheListsMax)) {
      final atIso = g.at!.toUtc().toIso8601String();
      final cached = _serializedCacheSlices[g.game];
      final hit = cached != null && cached.matches(atIso, g.leftOut, g.rows);
      final recs = hit ? cached.recs : <ServerRecord>[for (final r in g.rows) r.rec];
      if (!hit) {
        rowsToEncode += recs.length;
      }
      entries.add((g.game, atIso, g.leftOut, recs, hit ? cached.bytes : null));
    }
    final job = _CacheJob.withSlices(entries, startMono: _mono());
    _cacheJob = job;
    if (syncWrite || rowsToEncode <= _ServersModelBase.cacheSlice) {
      // a small file or exit flush in one go
      _cacheStep(job, all: true, syncWrite: syncWrite);
    } else {
      Timer.run(() => _cacheStep(job));
    }
  }


  _CacheJob? _cacheJob;
  bool _cacheWriteInFlight = false;
  Uint8List? _inFlightCacheBytes;
  Uint8List? _pendingCacheBytes;
  int _cacheWriteSeq = 0;
  int _cacheGen = 0;
  Completer<void>? _cacheWriteDone;

  /// Resolves when any in-flight or debounced off-thread cache write finishes.
  @visibleForTesting
  Future<void>? get pendingCacheWrite => _cacheWriteDone?.future;

  /// A cache write still running or debounced is finished now (exit, tests); refused saves get their last try (13 S6b).
  @override
  void flushCache() {
    final hadDebounce = _cacheDebounceTimer != null || _cacheDebouncePending;
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    if ((hadDebounce || _viewportCacheDirty) && _cacheJob == null) {
      _saveCacheNow(syncWrite: true);
    } else {
      final job = _cacheJob;
      if (job != null) {
        _cacheStep(job, all: true, syncWrite: true);
      } else {
        final fromPending = _pendingCacheBytes != null;
        final pending = _pendingCacheBytes ?? _inFlightCacheBytes;
        if (pending != null) {
          final gamesCount = fromPending ? _pendingCacheGames : _inFlightCacheGames;
          final rowsCount = fromPending ? _pendingCacheRows : _inFlightCacheRows;
          final startMono = fromPending ? _pendingCacheStartMono : _inFlightCacheStartMono;
          final gameNames = fromPending ? _pendingCacheGameNames : _inFlightCacheGameNames;
          _cacheGen++;
          _pendingCacheBytes = null;
          _inFlightCacheBytes = null;
          final ok = _writeBytes('servers.cache.json', pending);
          if (ok) {
            _lastWrittenCacheBytes = pending.length;
            _dirtyCacheRows = 0;
            _writtenCacheGames
              ..clear()
              ..addAll(gameNames);
          }
          if (DebugLog.enabled) {
            final ms = startMono == null ? 0 : (_mono() - startMono).inMilliseconds;
            DebugLog.log('cache', 'save games=$gamesCount rows=$rowsCount bytes=${pending.length} ms=$ms ok=$ok sync=true');
          }
        }
      }
    }
    if (!_cacheWriteInFlight) {
      final done = _cacheWriteDone;
      if (done != null) {
        _cacheWriteDone = null;
        if (!done.isCompleted) {
          done.complete();
        }
      }
    }
    retrySaves();
  }

  int _pendingCacheGames = 0;
  int _pendingCacheRows = 0;
  Duration? _pendingCacheStartMono;
  List<String> _pendingCacheGameNames = const <String>[];
  int _inFlightCacheGames = 0;
  int _inFlightCacheRows = 0;
  Duration? _inFlightCacheStartMono;
  List<String> _inFlightCacheGameNames = const <String>[];

  void _cacheStep(_CacheJob job, {bool all = false, bool syncWrite = false}) {
    if (!identical(job, _cacheJob)) {
      return;
    }
    final before = job.encoded;
    final done = job.step(all ? -1 : _ServersModelBase.cacheSlice);
    _ServersModelBase.cacheTurns?.add(job.encoded - before);
    if (!done) {
      Timer.run(() => _cacheStep(job));
      return;
    }
    _cacheJob = null;
    if (job.truncated) {
      BoundLog.sink?.call('servers.cache.json reached ${_CacheJob.fileMax} bytes: older rows and lists are not kept');
    } else if (job.completedSlices.isNotEmpty) {
      for (final e in job.completedSlices.entries) {
        if (_internet.containsKey(e.key)) {
          _serializedCacheSlices[e.key] = e.value;
        }
      }
    }
    final bytes = job.out.takeBytes();
    final gamesCount = job.lists.length;
    final rowsCount = job.totalRows;
    final startMono = job.startMono;
    final gameNames = job.gameNames;
    if (syncWrite || !writesCacheAway(fs)) {
      _cacheGen++;
      _pendingCacheBytes = null;
      _inFlightCacheBytes = null;
      final ok = _writeBytes('servers.cache.json', bytes);
      if (ok) {
        _lastWrittenCacheBytes = bytes.length;
        _dirtyCacheRows = 0;
        _writtenCacheGames
          ..clear()
          ..addAll(gameNames);
      }
      if (DebugLog.enabled) {
        final ms = startMono == null ? 0 : (_mono() - startMono).inMilliseconds;
        DebugLog.log('cache', 'save games=$gamesCount rows=$rowsCount bytes=${bytes.length} ms=$ms ok=$ok sync=true');
      }
      if (!_cacheWriteInFlight) {
        final doneWaiter = _cacheWriteDone;
        if (doneWaiter != null) {
          _cacheWriteDone = null;
          if (!doneWaiter.isCompleted) {
            doneWaiter.complete();
          }
        }
      }
      return;
    }
    _writeCacheAsync(bytes, games: gamesCount, rows: rowsCount, startMono: startMono, gameNames: gameNames);
  }

  void _writeCacheAsync(
    Uint8List bytes, {
    int games = 0,
    int rows = 0,
    Duration? startMono,
    List<String> gameNames = const <String>[],
  }) {
    if (_held.contains('servers.cache.json')) {
      final done = _cacheWriteDone;
      if (!_cacheWriteInFlight && done != null) {
        _cacheWriteDone = null;
        if (!done.isCompleted) {
          done.complete();
        }
      }
      return;
    }
    if (_cacheWriteInFlight) {
      _pendingCacheBytes = bytes;
      _pendingCacheGames = games;
      _pendingCacheRows = rows;
      _pendingCacheStartMono = startMono;
      _pendingCacheGameNames = gameNames;
      return;
    }
    _startCacheWrite(bytes, games: games, rows: rows, startMono: startMono, gameNames: gameNames);
  }

  void _startCacheWrite(
    Uint8List bytes, {
    int games = 0,
    int rows = 0,
    Duration? startMono,
    List<String> gameNames = const <String>[],
  }) {
    _cacheWriteInFlight = true;
    _inFlightCacheBytes = bytes;
    _inFlightCacheGames = games;
    _inFlightCacheRows = rows;
    _inFlightCacheStartMono = startMono;
    _inFlightCacheGameNames = gameNames;
    final done = _cacheWriteDone ??= Completer<void>();
    final seq = ++_cacheWriteSeq;
    final gen = ++_cacheGen;
    final dir = userDir;
    final path = plat.joinPath(dir, 'servers.cache.json');
    final moveBad = _unreadable.contains('servers.cache.json');
    unawaited(
      writeCacheTemp(dir, path, bytes, seq)
          .then<String?>((tmp) => tmp, onError: (_) => null)
          .then((tmp) {
        final stale = gen != _cacheGen || _disposed || _held.contains('servers.cache.json');
        var ok = false;
        if (tmp != null) {
          if (stale) {
            dropCacheTemp(tmp);
          } else {
            try {
              if (moveBad) {
                keepBadCache(path);
                _unreadable.remove('servers.cache.json');
              }
              commitCacheTemp(tmp, path);
              ok = true;
            } on Object {
              dropCacheTemp(tmp);
            }
          }
        }
        final loggedGames = _inFlightCacheGames;
        final loggedRows = _inFlightCacheRows;
        final loggedStart = _inFlightCacheStartMono;
        final loggedNames = _inFlightCacheGameNames;
        _cacheWriteInFlight = false;
        _inFlightCacheBytes = null;
        if (!stale && ok) {
          _lastWrittenCacheBytes = bytes.length;
          _dirtyCacheRows = 0;
          _writtenCacheGames
            ..clear()
            ..addAll(loggedNames);
        }
        if (!stale && DebugLog.enabled) {
          final ms = loggedStart == null ? 0 : (_mono() - loggedStart).inMilliseconds;
          DebugLog.log('cache', 'save games=$loggedGames rows=$loggedRows bytes=${bytes.length} ms=$ms ok=$ok');
        }
        final next = _pendingCacheBytes;
        final nextGames = _pendingCacheGames;
        final nextRows = _pendingCacheRows;
        final nextStart = _pendingCacheStartMono;
        final nextNames = _pendingCacheGameNames;
        _pendingCacheBytes = null;
        if (next != null && !_disposed && !_held.contains('servers.cache.json')) {
          _startCacheWrite(next, games: nextGames, rows: nextRows, startMono: nextStart, gameNames: nextNames);
          return;
        }
        if (!stale) {
          saved('servers.cache.json', ok);
        }
        if (identical(_cacheWriteDone, done)) {
          _cacheWriteDone = null;
        }
        if (!done.isCompleted) {
          done.complete();
        }
      }),
    );
  }

  Timer? _deferredCacheTimer;
  bool _deferredCacheScheduled = false;
  Completer<void>? _deferredCacheDone;

  /// Resolves when all deferred background cache slices finish loading (or on dispose).
  Future<void>? get pendingCacheLoad => _deferredCacheDone?.future;

  /// Number of cached games still queued for deferred background hydration.
  @visibleForTesting
  int get pendingCacheGames => _pendingCacheSlices.length + _inFlightCacheSlices.length;

  static const int _isolateCacheSliceMinBytes = 16384;

  Duration? _cacheLoadStartMono;

  @override
  void _loadCache() {
    final startMono = _mono();
    _cacheLoadStartMono = startMono;
    _lastCacheSaveMono = startMono;
    final b = _readBytes('servers.cache.json', _CacheJob.fileMax);
    if (b == null || b.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    final slices = _splitCacheLists(b);
    if (slices == null) {
      _unreadable.add('servers.cache.json');
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    if (slices.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    _lastWrittenCacheBytes = b.length;
    for (final (rawGame, slice) in slices) {
      final d = catalog.byName(rawGame);
      if (d != null) {
        _pendingCacheSlices[d.name] = slice;
        _writtenCacheGames.add(d.name);
      }
    }
    if (_pendingCacheSlices.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    final active = _ServersModelBase.realOf(_game[ServersTab.internet] ?? '').$1;
    if (active.isNotEmpty) {
      _loadDeferredGame(active);
    }
    if (DebugLog.enabled) {
      var rows = 0;
      for (final g in _internet.values) {
        rows += g.rows.length;
      }
      DebugLog.log(
        'cache',
        'load games=${_internet.length} pending=${_pendingCacheSlices.length} rows=$rows ms=${(_mono() - startMono).inMilliseconds}',
      );
    }
    if (_pendingCacheSlices.isNotEmpty) {
      _scheduleDeferredCacheLoad();
    }
  }

  bool _applyParsedCache(String name, DateTime at, int leftOut, List<ServerRecord> recs, {Uint8List? rawSlice}) {
    if (_internet.containsKey(name)) {
      return false;
    }
    final d = catalog.byName(name);
    if (d == null) {
      return false;
    }
    final g = GameList(d.name)
      ..at = at
      ..leftOut = leftOut;
    final q = _families;
    final fam = q.of(d);
    var sliceClean = rawSlice != null;
    for (var i = 0; i < recs.length; i++) {
      final rawRec = recs[i];
      final cleanMode = rawRec.mode.isEmpty ? '' : sanitizeMode(d, rawRec.mode);
      if (cleanMode != rawRec.mode || rawRec.game != d.name) {
        sliceClean = false;
      }
      final x = rawRec.copyWith(game: d.name, mode: cleanMode);
      final row = ListRow(x, query: queryOfFor(d, fam, x), no: g.rows.length, monoClock: _mono);
      syncSessionVerdictToRow(row);
      if (row.verdictExpiresAtSec != null) {
        trackVerdictExpiryRow(row);
      }
      g.rows.add(row);
    }
    judgeRows(g.rows, d.name, null, bans: net.bans, gameKey: d.key, family: d.family);
    g.bump();
    _putInternet(d.name, g);
    if (sliceClean && g.rows.isNotEmpty) {
      _serializedCacheSlices[d.name] = _SerializedGameSlice(
        at.toUtc().toIso8601String(),
        leftOut,
        <ServerRecord>[for (final r in g.rows) r.rec],
        Uint8List.fromList(rawSlice!),
      );
    }
    return true;
  }

  bool _hydrateCacheSlice(String name, Uint8List slice) {
    if (_internet.containsKey(name)) {
      return false;
    }
    if (catalog.byName(name) == null) {
      return false;
    }
    final parsed = _parseCacheSliceSync(slice);
    if (parsed == null) {
      return false;
    }
    return _applyParsedCache(name, parsed.$1, parsed.$2, parsed.$3, rawSlice: slice);
  }

  @override
  bool _loadDeferredGame(String name) {
    if (name.isEmpty) {
      return false;
    }
    final slice = _pendingCacheSlices.remove(name) ?? _inFlightCacheSlices.remove(name);
    if (slice == null) {
      return false;
    }
    final loaded = _hydrateCacheSlice(name, slice);
    if (_pendingCacheSlices.isEmpty && _inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
    return loaded;
  }

  void _hydrateAllPendingCache() {
    while (_pendingCacheSlices.isNotEmpty) {
      final key = _pendingCacheSlices.keys.first;
      final slice = _pendingCacheSlices.remove(key)!;
      _hydrateCacheSlice(key, slice);
    }
    while (_inFlightCacheSlices.isNotEmpty) {
      final key = _inFlightCacheSlices.keys.first;
      final slice = _inFlightCacheSlices.remove(key)!;
      _hydrateCacheSlice(key, slice);
    }
    _completeDeferredCacheLoad();
  }

  static SchedulerBinding? _schedulerBindingOrNull() {
    try {
      return SchedulerBinding.instance;
    } on Object {
      return null;
    }
  }

  static bool _isSameOrChildZone(Zone current, Zone ancestor) {
    Zone? z = current;
    while (z != null) {
      if (identical(z, ancestor)) {
        return true;
      }
      z = z.parent;
    }
    return false;
  }

  void _scheduleDeferredCacheLoad() {
    if (_disposed || _deferredCacheScheduled || _pendingCacheSlices.isEmpty) {
      return;
    }
    _deferredCacheScheduled = true;
    _deferredCacheDone ??= Completer<void>();
    final zone = Zone.current;
    var started = false;
    void begin({required bool fromFrame}) {
      if (started) {
        return;
      }
      started = true;
      _deferredCacheTimer?.cancel();
      _deferredCacheTimer = null;
      if (_disposed) {
        _pendingCacheSlices.clear();
        _inFlightCacheSlices.clear();
        _completeDeferredCacheLoad();
        return;
      }
      _stepDeferredCache(zone: zone, fromFrame: fromFrame);
    }

    final binding = _schedulerBindingOrNull();
    if (binding != null) {
      binding.addPostFrameCallback((_) {
        // Keep deferred hydration inside the model's creation zone so a frame pumped
        // by a later widget test never creates timers in that test's FakeAsync zone.
        final sameZone = _isSameOrChildZone(Zone.current, zone);
        zone.run(() => begin(fromFrame: sameZone));
      });
      // Fallback for headless tests or tray-hidden starts where no frame is pumped,
      // cancelled immediately when Frame 1 finishes or on dispose().
      _deferredCacheTimer = Timer(const Duration(milliseconds: 50), () => begin(fromFrame: false));
    } else {
      _deferredCacheTimer = Timer(Duration.zero, () => begin(fromFrame: false));
    }
  }

  void _scheduleNextDeferredCache({required Zone zone, required bool fromFrame}) {
    if (_pendingCacheSlices.isNotEmpty && !_disposed) {
      final binding = fromFrame ? _schedulerBindingOrNull() : null;
      if (binding != null) {
        binding.addPostFrameCallback((_) {
          final sameZone = _isSameOrChildZone(Zone.current, zone);
          zone.run(() => _stepDeferredCache(zone: zone, fromFrame: sameZone));
        });
        binding.scheduleFrame();
      } else {
        _deferredCacheTimer = Timer(Duration.zero, () => _stepDeferredCache(zone: zone, fromFrame: false));
      }
    } else if (_inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
  }

  void _stepDeferredCache({required Zone zone, required bool fromFrame}) {
    _deferredCacheTimer = null;
    if (_disposed) {
      _pendingCacheSlices.clear();
      _inFlightCacheSlices.clear();
      _completeDeferredCacheLoad();
      return;
    }
    String? loadedName;
    while (_pendingCacheSlices.isNotEmpty) {
      final key = _pendingCacheSlices.keys.first;
      final slice = _pendingCacheSlices.remove(key)!;
      if (_internet.containsKey(key) || catalog.byName(key) == null) {
        continue;
      }
      if (slice.length > _isolateCacheSliceMinBytes) {
        _inFlightCacheSlices[key] = slice;
        unawaited(
          parseCacheAway(slice, _parseCacheSliceSync)
              .then<(DateTime, int, List<ServerRecord>)?>(
                (v) => v,
                onError: (Object err, StackTrace st) {
                  assert(false, 'Off-thread cache slice parse failed for $key: $err\n$st');
                  BoundLog.sink?.call('servers.cache.json off-thread parse failed for $key: $err');
                  if (_disposed) {
                    return null;
                  }
                  try {
                    return _parseCacheSliceSync(slice);
                  } on Object {
                    return null;
                  }
                },
              )
              .then((parsed) {
            _inFlightCacheSlices.remove(key);
            if (_disposed) {
              _pendingCacheSlices.clear();
              _inFlightCacheSlices.clear();
              _completeDeferredCacheLoad();
              return;
            }
            if (parsed != null && _applyParsedCache(key, parsed.$1, parsed.$2, parsed.$3, rawSlice: slice)) {
              if (tab == ServersTab.internet && _ServersModelBase.realOf(game).$1 == key) {
                _changed();
              } else {
                notifyListeners();
              }
            }
            _scheduleNextDeferredCache(zone: zone, fromFrame: fromFrame);
          }),
        );
        return;
      }
      if (_hydrateCacheSlice(key, slice)) {
        loadedName = key;
        break;
      }
    }
    if (loadedName != null && !_disposed) {
      if (tab == ServersTab.internet && _ServersModelBase.realOf(game).$1 == loadedName) {
        _changed();
      } else {
        notifyListeners();
      }
    }
    _scheduleNextDeferredCache(zone: zone, fromFrame: fromFrame);
  }

  @override
  void _completeDeferredCacheLoad() {
    final wasScheduled = _deferredCacheScheduled;
    _deferredCacheScheduled = false;
    _deferredCacheTimer?.cancel();
    _deferredCacheTimer = null;
    if (wasScheduled && !_disposed && DebugLog.enabled) {
      var rows = 0;
      for (final g in _internet.values) {
        rows += g.rows.length;
      }
      final ms = _cacheLoadStartMono == null ? 0 : (_mono() - _cacheLoadStartMono!).inMilliseconds;
      DebugLog.log('cache', 'load_done games=${_internet.length} rows=$rows ms=$ms');
    }
    final done = _deferredCacheDone;
    _deferredCacheDone = null;
    if (done != null && !done.isCompleted) {
      done.complete();
    }
  }
}
