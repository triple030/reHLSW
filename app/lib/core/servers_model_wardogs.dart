part of 'servers_model.dart';

/// WARDOGS detail LRU cache, rate-limit backoff, semaphore, and batch enrichment for [ServersModel].
mixin _ServersModelWardogs on _ServersModelBase {
  static const Duration _wardogsDetailCacheTtl = Duration(seconds: 120);
  static const int _wardogsDetailCacheCap = 256;
  static const Duration wardogsRateLimitCooldown = Duration(seconds: 60);
  static const int wardogsMaxConcurrentFetches = 4;
  /// Delay between batches during manual WARDOGS Quick refresh weather enrichment.
  Duration wardogsQuickRefreshBatchGap = const Duration(milliseconds: 250);
  int _wardogsActiveFetches = 0;

  @override
  bool get _isWardogsRateLimited => _wardogsBlockedUntil != null && _mono() < _wardogsBlockedUntil!;

  void _noteWardogsHttpStatus(int status, {int? retryAfterSeconds}) {
    if (status != 429 && status != 403 && status != 503) {
      return;
    }
    final minSecs = wardogsRateLimitCooldown.inSeconds;
    final secs = retryAfterSeconds != null && retryAfterSeconds > minSecs
        ? retryAfterSeconds.clamp(minSecs, 600)
        : minSecs;
    final until = _mono() + Duration(seconds: secs);
    if (_wardogsBlockedUntil == null || until > _wardogsBlockedUntil!) {
      _wardogsBlockedUntil = until;
    }
    _wakeWardogsWaiters();
  }

  Future<bool> _acquireWardogsSlot(bool Function() cancelled) async {
    while (_wardogsActiveFetches >= wardogsMaxConcurrentFetches) {
      if (_disposed || cancelled() || _isWardogsRateLimited) {
        return false;
      }
      final waiter = Completer<void>();
      _wardogsFetchWaiters.addLast(waiter);
      await waiter.future;
    }
    if (_disposed || cancelled() || _isWardogsRateLimited) {
      _wakeWardogsWaiters();
      return false;
    }
    _wardogsActiveFetches++;
    return true;
  }

  void _releaseWardogsSlot() {
    if (_wardogsActiveFetches > 0) {
      _wardogsActiveFetches--;
    }
    _wakeWardogsWaiters();
  }

  @override
  void _wakeWardogsWaiters() {
    if (_wardogsFetchWaiters.isEmpty) {
      return;
    }
    if (_disposed || _isWardogsRateLimited) {
      while (_wardogsFetchWaiters.isNotEmpty) {
        final w = _wardogsFetchWaiters.removeFirst();
        if (!w.isCompleted) {
          w.complete();
        }
      }
      return;
    }
    final available = wardogsMaxConcurrentFetches - _wardogsActiveFetches;
    if (available > 0) {
      for (var i = 0; i < available && _wardogsFetchWaiters.isNotEmpty; i++) {
        final w = _wardogsFetchWaiters.removeFirst();
        if (!w.isCompleted) {
          w.complete();
        }
      }
      return;
    }
    // Also wake any waiter once on cancel/tab-switch so cancelled callers exit immediately.
    final count = _wardogsFetchWaiters.length;
    for (var i = 0; i < count; i++) {
      final w = _wardogsFetchWaiters.removeFirst();
      if (!w.isCompleted) {
        w.complete();
      }
    }
  }

  static String _wardogsBaseMap(String map) {
    final m = map.trim();
    final i = m.indexOf(' (');
    return (i > 0 && m.endsWith(')') ? m.substring(0, i) : m).trim().toLowerCase();
  }

  /// Preserves cached WARDOGS weather suffix and detail cvars across snapshot refreshes while
  /// `(invite, joinCode, baseMap)` match and detail cache age is under 120 s; resets to bare snapshot map otherwise.
  /// When [f.map] is empty (as in unasked Favorites/History rows), seeds from the valid cached entry instead of evicting it.
  @override
  ServerRecord _mergeWardogsCachedDetail(ServerRecord f) {
    if (f.invite.isEmpty || (f.gameKey != 'wardogs' && f.game.toLowerCase() != 'wardogs')) {
      return f;
    }
    final key = recKey(f);
    final cached = _cachedWardogsDetail(key);
    if (cached == null) {
      return f;
    }
    final cachedRec = cached.record;
    final sameInvite = cachedRec.invite.isEmpty || canonicalInviteKey(cachedRec.invite) == canonicalInviteKey(f.invite);
    final fJoin = wardogsJoinCodeOf(f.joinCode, f.invite);
    final cJoin = wardogsJoinCodeOf(cachedRec.joinCode, cachedRec.invite.isNotEmpty ? cachedRec.invite : f.invite);
    final sameJoin = fJoin.isEmpty || cJoin.isEmpty || fJoin == cJoin;
    final fBase = _wardogsBaseMap(f.map);
    final cBase = _wardogsBaseMap(cachedRec.map);
    final mapRotated = fBase.isNotEmpty && cBase.isNotEmpty && fBase != cBase;
    if (!sameInvite || !sameJoin || mapRotated) {
      _wardogsDetailCache.remove(key);
      net.evictWardogsDetail(f.invite);
      return f;
    }
    final cachedRaw = (cachedRec.raw != null && cachedRec.raw!.isNotEmpty) ? cachedRec.raw : cached.rules;
    if (fBase.isEmpty && f.max == 0) {
      return f.copyWith(
        name: f.name.isEmpty && cachedRec.name.isNotEmpty ? cachedRec.name : f.name,
        map: cachedRec.map.isNotEmpty ? cachedRec.map : f.map,
        players: cachedRec.players,
        max: cachedRec.max > 0 ? cachedRec.max : f.max,
        password: cachedRec.password,
        mode: f.mode.isEmpty && cachedRec.mode.isNotEmpty ? cachedRec.mode : f.mode,
        region: f.region.isEmpty && cachedRec.region.isNotEmpty ? cachedRec.region : f.region,
        queue: cachedRec.queue,
        version: f.version.isEmpty && cachedRec.version.isNotEmpty ? cachedRec.version : f.version,
        joinCode: f.joinCode.isEmpty && cachedRec.joinCode.isNotEmpty ? cachedRec.joinCode : f.joinCode,
        raw: (f.raw == null || f.raw!.isEmpty) && cachedRaw != null && cachedRaw.isNotEmpty ? cachedRaw : f.raw,
      );
    }
    final nextMap = (fBase.isEmpty || (!f.map.contains(' (') && cachedRec.map.contains(' ('))) && cachedRec.map.isNotEmpty
        ? cachedRec.map
        : f.map;
    final nextRaw = (f.raw == null || f.raw!.isEmpty) && cachedRaw != null && cachedRaw.isNotEmpty ? cachedRaw : f.raw;
    if (nextMap == f.map && identical(nextRaw, f.raw)) {
      return f;
    }
    return f.copyWith(map: nextMap, raw: nextRaw);
  }

  /// True when [r] is a WARDOGS invite-only row eligible for on-click HTTPS detail lookup.
  @override
  bool isWardogsRow(ListRow r) {
    final invite = r.rec.invite;
    if (invite.isEmpty || !validWardogsJoinUrl(invite)) {
      return false;
    }
    if (r.rec.gameKey == 'wardogs') {
      return true;
    }
    return catalog.byName(r.rec.game)?.key == 'wardogs';
  }

  @override
  WardogsDetail? _cachedWardogsDetail(String key) {
    final hit = _wardogsDetailCache[key];
    if (hit == null) {
      return null;
    }
    final age = _mono() - hit.$2;
    if (age < Duration.zero || age >= _wardogsDetailCacheTtl) {
      _wardogsDetailCache.remove(key);
      net.evictWardogsDetail(key);
      return null;
    }
    _wardogsDetailCache.remove(key);
    _wardogsDetailCache[key] = hit;
    return hit.$1;
  }

  /// Fetches live WARDOGS details once for [r] via HTTPS (cached for 120 s in memory), updates the row in place
  /// so the table Map column shows weather/time-of-day, and notifies row listeners. Silent fallback on error/404.
  /// An answer that comes after everyone who waits for it is [cancelled] changes neither the row nor the cache.
  @override
  Future<WardogsDetail?> fetchWardogsDetail(
    ListRow r, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    bool Function()? cancelled,
  }) async {
    final gone = cancelled ?? () => false;
    if (_disposed || gone() || !isWardogsRow(r)) {
      return null;
    }
    final d = catalog.byKey('wardogs') ?? catalog.byName(r.rec.game);
    if (d == null) {
      return null;
    }
    final key = r.key;

    void apply(WardogsDetail detail) {
      final incoming = detail.record;
      final prevMode = r.rec.mode;
      final prevRegion = r.rec.region;
      final prevVersion = r.rec.version;
      final nextRaw = incoming.raw != null && incoming.raw!.isNotEmpty
          ? incoming.raw
          : (detail.rules.isNotEmpty ? detail.rules : r.rec.raw);
      final updated = r.rec.copyWith(
        name: incoming.name.isNotEmpty ? incoming.name : r.rec.name,
        game: d.name,
        gameKey: d.key,
        map: incoming.map.isNotEmpty ? incoming.map : r.rec.map,
        players: incoming.players,
        max: incoming.max > 0 ? incoming.max : r.rec.max,
        password: incoming.password,
        mode: incoming.mode.isNotEmpty ? incoming.mode : r.rec.mode,
        region: incoming.region.isNotEmpty ? incoming.region : r.rec.region,
        queue: incoming.queue,
        version: incoming.version.isNotEmpty ? incoming.version : r.rec.version,
        joinCode: incoming.joinCode.isNotEmpty ? incoming.joinCode : r.rec.joinCode,
        raw: nextRaw,
      );
      final prevHumans = r.humans;
      final prevBots = r.bots;
      final prevSlots = r.slots;
      final prevAsked = r.asked;
      final at = now();
      final monoAt = _mono();
      r.rec = updated;
      r.asked = true;
      r.online = true;
      r.pending = false;
      r.consecutiveSilent = 0;
      r.askedAt = at;
      r.askedMono = monoAt;
      r.answeredAt = at;
      r.answeredMono = monoAt;
      if (updated.mode != prevMode || updated.region != prevRegion || updated.version != prevVersion) {
        _internet[d.name]?.bump();
      }
      final occChanged = r.humans != prevHumans || r.bots != prevBots || r.slots != prevSlots || r.asked != prevAsked;
      rowTouched(r, occupancyChanged: occChanged);
    }

    if (!forceRefresh) {
      final cached = _cachedWardogsDetail(key);
      if (cached != null) {
        final cur = r.rec;
        final inc = cached.record;
        final nextRaw = inc.raw != null && inc.raw!.isNotEmpty
            ? inc.raw
            : (cached.rules.isNotEmpty ? cached.rules : cur.raw);
        final needsApply = !r.asked ||
            r.pending ||
            (inc.map.isNotEmpty && cur.map != inc.map) ||
            cur.players != inc.players ||
            (inc.max > 0 && cur.max != inc.max) ||
            cur.queue != inc.queue ||
            cur.password != inc.password ||
            (inc.mode.isNotEmpty && cur.mode != inc.mode) ||
            (inc.region.isNotEmpty && cur.region != inc.region) ||
            (inc.joinCode.isNotEmpty && cur.joinCode != inc.joinCode) ||
            ((cur.raw == null || cur.raw!.isEmpty) && nextRaw != null && nextRaw.isNotEmpty);
        if (needsApply) {
          apply(cached);
        } else {
          r.askedAt = now();
          r.askedMono = _mono();
        }
        return cached;
      }
    }

    WardogsDetail? finishCaller(({WardogsDetail? detail, int? status, int? retryAfterSec}) result) {
      if (result.status != null) {
        onStatus?.call(result.status!);
      }
      if (_disposed || gone()) {
        return null;
      }
      if (result.detail == null) {
        r.pending = false;
        r.askedAt = now();
        r.askedMono = _mono();
        return null;
      }
      apply(result.detail!);
      return result.detail;
    }

    final existing = _wardogsDetailInFlight[key];
    if (existing != null) {
      existing.cancelledChecks.add(gone);
      return finishCaller(await existing.done.future);
    }

    if (_isWardogsRateLimited) {
      onStatus?.call(429);
      r.pending = false;
      r.askedAt = now();
      r.askedMono = _mono();
      return null;
    }

    final flight = _WardogsModelFlight()..cancelledChecks.add(gone);
    Future<({WardogsDetail? detail, int? status, int? retryAfterSec})> load() async {
      bool allGone() => _disposed || flight.cancelledChecks.every((c) => c());
      if (_wardogsActiveFetches < wardogsMaxConcurrentFetches) {
        _wardogsActiveFetches++;
      } else {
        final acquired = await _acquireWardogsSlot(allGone);
        if (!acquired) {
          return _isWardogsRateLimited
              ? const (detail: null, status: 429, retryAfterSec: null)
              : const (detail: null, status: null, retryAfterSec: null);
        }
      }
      int? seenStatus;
      int? seenRetryAfter;
      WardogsDetail? detail;
      try {
        // ServersModel is the single TTL authority on app/web: clear core cache before fetching to avoid
        // double-TTL stacking and stale map-rotation rollbacks.
        net.evictWardogsDetail(r.rec.invite);
        detail = await net.wardogsDetail(
          d,
          r.rec.invite,
          forceRefresh: forceRefresh,
          onStatus: (code) => seenStatus = code,
          onRetryAfter: (secs) => seenRetryAfter = secs,
        );
      } on Object {
        detail = null;
      } finally {
        _releaseWardogsSlot();
      }
      if (seenStatus != null) {
        _noteWardogsHttpStatus(seenStatus!, retryAfterSeconds: seenRetryAfter);
      }
      if (allGone()) {
        return (detail: null, status: seenStatus, retryAfterSec: seenRetryAfter);
      }
      if (detail != null) {
        _wardogsDetailCache.remove(key);
        _wardogsDetailCache[key] = (detail, _mono());
        while (_wardogsDetailCache.length > _wardogsDetailCacheCap) {
          _wardogsDetailCache.remove(_wardogsDetailCache.keys.first);
        }
      }
      return (detail: detail, status: seenStatus, retryAfterSec: seenRetryAfter);
    }

    _wardogsDetailInFlight[key] = flight;
    ({WardogsDetail? detail, int? status, int? retryAfterSec}) result =
        const (detail: null, status: null, retryAfterSec: null);
    try {
      result = await load();
      flight.done.complete(result);
    } on Object {
      if (!flight.done.isCompleted) {
        flight.done.complete(const (detail: null, status: null, retryAfterSec: null));
      }
    } finally {
      if (identical(_wardogsDetailInFlight[key], flight)) {
        _wardogsDetailInFlight.remove(key);
      }
    }
    return finishCaller(result);
  }

  static const int wardogsBatchConcurrency = 4;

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

  /// Rate-limited WARDOGS detail batch helper shared by Quick refresh, Lists/History refresh, and row-menu multi-refresh.
  /// Caps network lookups at 60 rows, concurrency at 4, batch spacing at [wardogsQuickRefreshBatchGap], and aborts
  /// immediately on HTTP 429/403/503.
  @override
  Future<({int asked, int answered, bool rateLimited})> _runWardogsDetailBatch(
    Iterable<ListRow> rows, {
    required bool forceRefresh,
    bool Function(ListRow r)? forceRefreshFor,
    required bool Function() cancelled,
    void Function(int asked, int answered)? onProgress,
    void Function(ListRow r, WardogsDetail? detail)? onRowDone,
    bool setRateLimitNote = true,
  }) async {
    final unique = <ListRow>[];
    final seen = <String>{};
    for (final r in rows) {
      if (isWardogsRow(r) && seen.add(r.key)) {
        unique.add(r);
      }
    }
    if (unique.isEmpty) {
      return (asked: 0, answered: 0, rateLimited: false);
    }

    var askedCount = 0;
    var answeredCount = 0;
    final networkTargets = <ListRow>[];

    for (final r in unique) {
      if (cancelled()) {
        return (asked: askedCount, answered: answeredCount, rateLimited: false);
      }
      final wantForce = forceRefreshFor != null ? forceRefreshFor(r) : forceRefresh;
      if (!wantForce) {
        final cached = _cachedWardogsDetail(r.key);
        if (cached != null) {
          final detail = await fetchWardogsDetail(r, forceRefresh: false, cancelled: cancelled);
          if (cancelled()) {
            return (asked: askedCount, answered: answeredCount, rateLimited: false);
          }
          askedCount++;
          if (detail != null) answeredCount++;
          onRowDone?.call(r, detail);
          onProgress?.call(askedCount, answeredCount);
          continue;
        }
      }
      if (networkTargets.length < _ServersModelBase.wardogsBatchMaxRows) {
        networkTargets.add(r);
      }
    }

    var rateLimited = false;
    if (networkTargets.isNotEmpty && _isWardogsRateLimited) {
      rateLimited = true;
      final at = now();
      final monoAt = _mono();
      for (final r in networkTargets) {
        r.pending = false;
        r.askedAt = at;
        r.askedMono = monoAt;
      }
    }
    for (var i = 0; i < networkTargets.length && !cancelled() && !rateLimited && !_isWardogsRateLimited; i += wardogsBatchConcurrency) {
      if (i > 0) {
        await _delayWardogsBatch(cancelled);
        if (cancelled() || rateLimited || _isWardogsRateLimited) break;
      }
      final batch = networkTargets.skip(i).take(wardogsBatchConcurrency).toList();
      await Future.wait(<Future<void>>[
        for (final r in batch)
          () async {
            if (cancelled() || rateLimited || _isWardogsRateLimited) return;
            final wantForce = forceRefreshFor != null ? forceRefreshFor(r) : forceRefresh;
            final detail = await fetchWardogsDetail(
              r,
              forceRefresh: wantForce,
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
            onRowDone?.call(r, detail);
            onProgress?.call(askedCount, answeredCount);
          }(),
      ]);
      if (_isWardogsRateLimited) {
        rateLimited = true;
      }
    }

    if (rateLimited && !cancelled() && setRateLimitNote) {
      note = 'Weather lookup paused (rate limit).';
      _changed(view: false);
    }
    return (asked: askedCount, answered: answeredCount, rateLimited: rateLimited);
  }
}
