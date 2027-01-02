import 'dart:collection';

/// Session verdict outcome recorded for one server endpoint during the current app run.
enum SessionVerdictOutcome { positive, clean, warningOnly }

/// One RAM-only session verdict cached for fast, calm switching between already-inspected servers.
/// Never persisted to disk.
class SessionVerdict {
  const SessionVerdict({
    required this.outcome,
    this.humans,
    this.declaredBots = 0,
    this.map = '',
    this.displayMap = '',
    this.maxSlots = 0,
    required this.observedMono,
    required this.ttl,
    this.spoofFlags = 0,
    this.mapSpoofing = false,
  });

  final SessionVerdictOutcome outcome;
  final int? humans;
  final int declaredBots;

  /// Normalized lowercase map name where this verdict was observed.
  final String map;

  /// Original-case display map (verified real map when [mapSpoofing] is true).
  final String displayMap;

  final int maxSlots;
  final Duration observedMono;
  final Duration ttl;
  final int spoofFlags;
  final bool mapSpoofing;

  /// True while this entry is within its monotonic TTL at [nowMono].
  bool isFreshAt(Duration nowMono) {
    final age = nowMono - observedMono;
    return age >= Duration.zero && age < ttl;
  }

  /// Returns a copy with [observedMono] shifted forward by [shift].
  SessionVerdict shifted(Duration shift) => SessionVerdict(
    outcome: outcome,
    humans: humans,
    declaredBots: declaredBots,
    map: map,
    displayMap: displayMap,
    maxSlots: maxSlots,
    observedMono: observedMono + shift,
    ttl: ttl,
    spoofFlags: spoofFlags,
    mapSpoofing: mapSpoofing,
  );
}

/// 512-entry RAM-only LRU session verdict cache shared by Preview, Info window, and server list rows.
///
/// Tracks per-endpoint live outcomes ([SessionVerdict]) and rejected stale feed generations
/// (`rejectedFeedGeneration`) so a stale feed snapshot cannot resurrect overridden `h` values
/// after the live-clean TTL expires.
class SessionVerdictCache {
  /// Hard LRU cap on tracked endpoints in RAM.
  static const int maxEntries = 512;

  /// Default TTL for conclusive live-positive verdicts (5-10 min range).
  static const Duration positiveTtl = Duration(minutes: 8);

  /// Default TTL for conclusive live-clean verdicts (3-5 min range).
  static const Duration cleanTtl = Duration(minutes: 4);

  /// Default TTL for warning-only verdicts (60 min or app exit).
  static const Duration warningTtl = Duration(minutes: 60);

  final LinkedHashMap<String, SessionVerdict> _entries = LinkedHashMap<String, SessionVerdict>();
  final LinkedHashMap<String, int> _rejectedFeedGens = LinkedHashMap<String, int>();

  /// Canonical endpoint key `(game, host, port, qport)`.
  static String keyOf({
    required String game,
    required String host,
    required int port,
    int qport = 0,
  }) {
    final effQport = qport > 0 ? qport : port;
    return '${game.trim().toLowerCase()}|${host.trim().toLowerCase()}:$port:$effQport';
  }

  /// Number of currently cached verdict entries (bounded by [maxEntries]).
  int get length => _entries.length;

  /// Number of tracked rejected feed-generation entries (bounded by [maxEntries]).
  int get rejectedFeedCount => _rejectedFeedGens.length;

  /// Looks up an unexpired verdict for [key] at [nowMono], updating LRU order on hit.
  SessionVerdict? get(String key, Duration nowMono) {
    final hit = _entries[key];
    if (hit == null) {
      return null;
    }
    if (!hit.isFreshAt(nowMono)) {
      _entries.remove(key);
      return null;
    }
    _entries.remove(key);
    _entries[key] = hit;
    return hit;
  }

  /// Inserts or updates [verdict] for [key], evicting the least-recently-used entry past [maxEntries].
  void put(String key, SessionVerdict verdict) {
    _entries.remove(key);
    _entries[key] = verdict;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// Removes any cached verdict for [key].
  void remove(String key) {
    _entries.remove(key);
  }

  /// Records that backend feed generation [feedGen] was refuted by conclusive live-clean verification.
  void markFeedRejected(String key, int feedGen) {
    if (feedGen <= 0) return;
    final prev = _rejectedFeedGens.remove(key);
    final next = (prev != null && prev > feedGen) ? prev : feedGen;
    _rejectedFeedGens[key] = next;
    while (_rejectedFeedGens.length > maxEntries) {
      _rejectedFeedGens.remove(_rejectedFeedGens.keys.first);
    }
  }

  /// Returns the latest rejected feed generation for [key], or null if none.
  int? rejectedFeedGeneration(String key) {
    final hit = _rejectedFeedGens[key];
    if (hit == null) return null;
    _rejectedFeedGens.remove(key);
    _rejectedFeedGens[key] = hit;
    return hit;
  }

  /// True when [feedGen] was previously refuted by live-clean verification for [key].
  bool isFeedRejected(String key, int feedGen) {
    if (feedGen <= 0) return false;
    final rejected = _rejectedFeedGens[key];
    return rejected != null && feedGen <= rejected;
  }

  /// Invalidates a non-map-spoofing cached entry when the server confirms a genuine map change.
  bool invalidateMapChange(String key, String newMapNorm) {
    final hit = _entries[key];
    if (hit == null || hit.mapSpoofing) return false;
    if (hit.map.isEmpty || newMapNorm.isEmpty || hit.map == newMapNorm) return false;
    _entries.remove(key);
    return true;
  }

  /// Shifts monotonic observation timestamps forward by [delta] when gameplay or traffic pause resumes.
  void shiftMono(Duration delta, {Duration? pauseStartedMono, Duration? nowMono}) {
    if (delta <= Duration.zero || _entries.isEmpty) return;
    for (final k in _entries.keys.toList()) {
      final v = _entries[k]!;
      if (pauseStartedMono != null && v.observedMono > pauseStartedMono) {
        continue;
      }
      final shift = (nowMono != null && v.observedMono + delta > nowMono)
          ? (nowMono > v.observedMono ? nowMono - v.observedMono : Duration.zero)
          : delta;
      if (shift > Duration.zero) {
        _entries[k] = v.shifted(shift);
      }
    }
  }

  /// Clears all cached session verdicts and rejected feed generations.
  void clear() {
    _entries.clear();
    _rejectedFeedGens.clear();
  }
}
