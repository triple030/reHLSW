import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show GestureDisposition, OneSequenceGestureRecognizer, PointerScrollEvent, kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/band_data.dart';
import '../../core/bands.dart';
import '../../core/clipboard.dart';
import '../../core/host_bridge.dart' show RconController, RconControllerAdmin;
import '../../core/host_caps.dart';
import '../../core/lang.dart' show Lang, tr, trValue;
import '../../core/map_preview.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../../web/web_layout.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'country_flag.dart';
import 'lists_parts.dart' show showSkinDialog;
import 'map_preview_panel.dart';
import 'server_list.dart';

/// True when [r] has a direct host:port endpoint (false for invite-only or hub URI rows like WARDOGS or SS14).
bool hasDirectEndpoint(ListRow r) => r.rec.host.isNotEmpty && r.rec.port > 0;

/// True when [d] only provides a player username roster without scores (e.g. Luanti HTTPS API).
bool rosterOnlyPlayers(GameDef? d) => d != null && d.key == 'luanti';

class _CachedDetail {
  const _CachedDetail(this.live, this.at, this.times, [this.livePings = const <int>[]]);
  final LiveResult live;
  final Duration at;
  final PlayerTimes? times;
  final List<int> livePings;
}

/// The server of the details band (area 06 S13): follows the selection and tracks it while the band is open and the window
/// shown: a tick 1 s after each answer (the core's [ServerTracker], through the gate), slower when silent, the rules every 30 s.
/// Nothing while [paused] says so (Auto-retry on the same server, a game started from here runs on it).
class DetailsController extends ChangeNotifier with WidgetsBindingObserver {
  DetailsController(this.model, {this.tick = const Duration(seconds: detailsTickSeconds), this.paused, this.queries = hostHasQueries}) {
    _active.add(this);
    WidgetsBinding.instance.addObserver(this);
    model.rowsTick.addListener(_onModelRowsTick);
  }

  void _onModelRowsTick() {
    if (_disposed) return;
    final r = row;
    if (r == null || !model.isWardogsRow(r)) return;
    final cur = r.rec;
    final prev = live?.info;
    final raw = cur.raw;
    final nextRules = <(String, String)>[
      if (raw != null)
        for (final kv in raw.entries)
          if (kv.key != 'wardogs_sky' && kv.key.trim().isNotEmpty && kv.value.trim().isNotEmpty) (kv.key, kv.value),
    ];
    final prevRules = live?.rules ?? const <(String, String)>[];
    var rulesChanged = false;
    if (nextRules.isNotEmpty) {
      if (prevRules.length != nextRules.length) {
        rulesChanged = true;
      } else {
        for (var i = 0; i < nextRules.length; i++) {
          if (prevRules[i].$1 != nextRules[i].$1 || prevRules[i].$2 != nextRules[i].$2) {
            rulesChanged = true;
            break;
          }
        }
      }
    }
    final changed = prev == null ||
        prev.map != cur.map ||
        prev.players != cur.players ||
        prev.max != cur.max ||
        prev.queue != cur.queue ||
        prev.password != cur.password ||
        prev.joinCode != cur.joinCode ||
        rulesChanged;
    if (!changed) return;
    final res = LiveResult()
      ..info = cur
      ..rules = nextRules.isNotEmpty ? nextRules : List<(String, String)>.of(live?.rules ?? const <(String, String)>[]);
    live = res;
    _setRoster(r, game, res, commit: false);
    answered = true;
    tried = true;
    _cachePut(r.key, res);
    _notify();
  }

  static final Set<DetailsController> _active = <DetailsController>{};
  static final Expando<LinkedHashMap<String, _CachedDetail>> _modelCaches = Expando<LinkedHashMap<String, _CachedDetail>>();

  static LinkedHashMap<String, _CachedDetail> _cacheFor(ServersModel m) =>
      _modelCaches[m] ??= LinkedHashMap<String, _CachedDetail>();

  /// Delivers an external live result (e.g. Auto-retry) to the shared cache and every active controller for [r.key].
  static void deliverExternal(ServersModel model, ListRow r, LiveResult res) {
    if (res.info != null) {
      final cache = _cacheFor(model);
      final prev = cache[r.key];
      final nextPings = <int>[...?prev?.livePings, if (res.info!.pingMs > 0) res.info!.pingMs];
      if (nextPings.length > 200) {
        nextPings.removeRange(0, nextPings.length - 200);
      }
      cache.remove(r.key);
      cache[r.key] = _CachedDetail(res, model.mono(), prev?.times, nextPings);
      while (cache.length > liveCacheCapacity) {
        cache.remove(cache.keys.first);
      }
    }
    for (final c in _active.toList()) {
      if (!c._disposed && identical(c.model, model) && c.row?.key == r.key && c.row != null) {
        c.took(c.row!, res);
      }
    }
  }

  final ServersModel model;

  /// The host sends queries of its own ([hostHasQueries]). A page does not: its rows come out of a feed.
  final bool queries;

  /// Ticks of a network without tracking (tests).
  final Duration tick;

  /// True: no query for this row now.
  final bool Function(ListRow row)? paused;
  ListRow? row;
  LiveResult? live;
  bool answered = false;

  /// The first query of the shown row has ended, answered or not (06 S9b); until then the tables say nothing.
  bool tried = false;

  /// Number of live query misses recorded for the currently selected row (reset on answer or row change).
  int misses = 0;
  bool asking = false;
  bool _polling = false;
  int _ticks = 0;
  Timer? _timer;
  Timer? _pauseTimer;
  Timer? _slowTimer;
  bool _slowPending = false;
  int _trackerSilentInRow = 0;
  int _trackerTicks = 0;
  int _syntheticRosterStreak = 0;
  int? _initialListedPlayers;
  bool _syntheticBannedThisRow = false;
  bool _reused = false;
  bool _resolvingCarrier = false;
  bool _carrierResolved = false;
  int _carrierGen = 0;
  bool _open = false;
  bool _shown = true;
  bool _disposed = false;
  ServerTracker? _tracker;
  PlayerTimes? _cachedTimes;
  final List<int> _livePings = <int>[];
  final RosterFilter _rosterFilter = RosterFilter();
  RosterView _roster = const RosterView(<PlayerInfo>[]);
  LiveResult? _rosterLive;
  LiveResult? _lastValidRosterSource;

  static bool _sameRosterScope(LiveResult a, LiveResult b) =>
      (a.info?.map.trim().toLowerCase() ?? '') == (b.info?.map.trim().toLowerCase() ?? '') &&
      (a.info?.max ?? 0) == (b.info?.max ?? 0);

  static bool _samePlayerList(List<PlayerInfo> a, List<PlayerInfo> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final pa = a[i];
      final pb = b[i];
      if (pa.name != pb.name || pa.score != pb.score || pa.ping != pb.ping || pa.kind != pb.kind) {
        return false;
      }
    }
    return true;
  }

  /// Filtered player roster for the currently selected server.
  RosterView get roster {
    final curLive = live;
    if (curLive == null) {
      return const RosterView(<PlayerInfo>[]);
    }
    if (!identical(curLive, _rosterLive)) {
      final r = row;
      if (r == null) {
        return RosterView(curLive.players);
      }
      return _rosterOf(r, game, curLive, commit: false);
    }
    return _roster;
  }

  void _clearRoster() {
    _roster = const RosterView(<PlayerInfo>[]);
    _rosterLive = null;
    _lastValidRosterSource = null;
  }

  void _setRoster(ListRow r, GameDef? d, LiveResult? res, {required bool commit}) {
    _rosterLive = res;
    if (res == null) {
      _roster = const RosterView(<PlayerInfo>[]);
      return;
    }
    final validSource = res.playersReceived && !res.infoOnlyFallback && !res.playersTruncated;
    if (validSource) {
      _roster = _rosterOf(r, d, res, commit: commit);
      _lastValidRosterSource = res;
      return;
    }
    final src = _lastValidRosterSource;
    if (src != null &&
        res.players.isNotEmpty &&
        _sameRosterScope(src, res) &&
        _samePlayerList(src.players, res.players)) {
      // Reused raw roster (consecutive info-only partials, Q3 infoOnlyFallback, or missing player reply):
      // re-project read-only against the last valid source without committing fallback evidence.
      _roster = _rosterOf(r, d, src, commit: false);
      return;
    }
    _roster = _rosterOf(r, d, res, commit: commit);
  }

  RosterView _rosterOf(ListRow r, GameDef? d, LiveResult? res, {required bool commit}) {
    if (res == null) {
      return const RosterView(<PlayerInfo>[]);
    }
    return _rosterFilter.apply(
      res,
      family: d?.family ?? '',
      gameKey: d?.key ?? r.rec.gameKey,
      nowMs: model.mono().inMilliseconds,
      tv: r.rec.tv || (res.info?.tv ?? false),
      commit: commit,
    );
  }

  static const int liveCacheCapacity = 64;
  static const Duration liveCacheTtl = Duration(seconds: 60);
  LinkedHashMap<String, _CachedDetail> get _cache => _cacheFor(model);
  bool _tickSampled = false;

  /// Live-measured ping samples for the currently selected row (excludes stale bulk-scan pings).
  List<int> get livePings => _livePings;

  /// True once at least one positive live ping has been measured for the selected row.
  bool get hasLivePing => _livePings.any((p) => p > 0);

  void _recordLivePing(int ms) {
    _livePings.add(ms);
    if (_livePings.length > 200) {
      _livePings.removeRange(0, _livePings.length - 200);
    }
  }

  /// True while the first live query is still genuinely in flight after a short grace period (~350 ms).
  bool get queryingSlow => _slowPending && !tried && !answered && misses == 0 && queries && row != null && _wanted;

  /// True when [r] supports live queries (direct UDP query on desktop, HTTPS live fallback, or WARDOGS detail fetch).
  bool canLiveQuery(ListRow r) {
    if (model.isWardogsRow(r)) {
      return true;
    }
    if (!queries) {
      return false;
    }
    if (!unpinged(r)) {
      return true;
    }
    final d = model.catalog.byName(r.rec.game);
    return d != null && hasDirectEndpoint(r) && hasHttpsLiveFallback(d);
  }

  void _clearSlowTimer() {
    _slowTimer?.cancel();
    _slowTimer = null;
    _slowPending = false;
  }

  void clearCache() => _cache.clear();
  void evictCache(String key) => _cache.remove(key);

  void _cachePut(String key, LiveResult res, {PlayerTimes? times}) {
    if (res.info == null) {
      return;
    }
    final keepTimes = times ?? _tracker?.times ?? _cachedTimes ?? _cache[key]?.times;
    final keepPings = _livePings.isNotEmpty ? List<int>.of(_livePings) : (_cache[key]?.livePings ?? const <int>[]);
    _cache.remove(key);
    _cache[key] = _CachedDetail(res, model.mono(), keepTimes, keepPings);
    while (_cache.length > liveCacheCapacity) {
      _cache.remove(_cache.keys.first);
    }
  }

  _CachedDetail? _cacheGet(String key) {
    final hit = _cache[key];
    if (hit == null) {
      return null;
    }
    final age = model.mono() - hit.at;
    if (age < Duration.zero || age > liveCacheTtl) {
      _cache.remove(key);
      return null;
    }
    _cache.remove(key);
    _cache[key] = hit;
    return hit;
  }

  GameDef? get game => row == null ? null : model.catalog.byName(row!.rec.game);

  static const Set<String> _multiPacketPlayerFamilies = <String>{'goldsrc', 'gs1', 'q3'};

  /// The hint of an empty Players table, or null while the first query is out (06 S9b).
  String? playersHint(int players) {
    if (!tried) {
      return queryingSlow ? 'Querying...' : null;
    }
    final rv = roster;
    if (rv.hidden > 0 && rv.visible.isEmpty) {
      return 'Nobody is playing.';
    }
    if (row != null && model.isWardogsRow(row!)) {
      return 'The server does not list its players.';
    }
    if (row != null && !hasDirectEndpoint(row!) && queries) {
      return players == 0 ? 'Nobody is playing.' : 'The server does not list its players.';
    }
    if (!queries) {
      return needsDesktopQueriesNote;
    }
    if (answered && players > 0 && live != null && !live!.playersReceived) {
      if (_reused) {
        return null;
      }
      final t = _tracker;
      final fam = t?.d.family ?? game?.family ?? '';
      if (t != null && _multiPacketPlayerFamilies.contains(fam)) {
        final seenTicks = math.max(t.ticks, _trackerTicks);
        if (seenTicks <= 1) {
          return null;
        }
      }
    }
    return playerListHint(answered: answered, players: players);
  }

  /// The hint of an empty Cvars table, null while the first query is out (06 S9b).
  String? cvarsHint() => !tried
      ? (queryingSlow ? 'Querying...' : null)
      : !queries && !(row != null && model.isWardogsRow(row!))
      ? needsDesktopQueriesNote
      : (!answered ? cvarHintNoAnswer : bandNoCvars);

  /// Nobody pings [r] here: a row of a page, WARDOGS, a hub-URI/invite row without host:port, or a non-UDP/HTTPS game.
  bool unpinged(ListRow r) {
    if (!queries || model.isWardogsRow(r) || !hasDirectEndpoint(r)) {
      return true;
    }
    final d = model.catalog.byName(r.rec.game);
    return d != null && !model.hasUdpQuery(d);
  }

  /// The player times of the tracked server (S13); falls back to the seeded cache while paused.
  PlayerTimes? get times => _tracker?.times ?? _cachedTimes;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // minimized or hidden: no tracking (S13); a window without focus stays tracked
    final shown = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (shown != _shown) {
      _shown = shown;
      _check();
    }
  }

  bool _pinned = false;

  String _lastDetailSig = '';

  void _logDetailUpdate(ListRow r, GameDef d, LiveResult res) {
    if (!DebugLog.enabled || res.info == null) return;
    final lines = detailLines(model.catalog, d, res);
    String pick(String key) => lines.where((x) => x.$1 == key).map((x) => x.$2).firstOrNull ?? '';
    final addons = DebugLog.safeVal('addons', pick('AddOns'), maxLen: 48);
    final limits = DebugLog.safeVal('limits', pick('Limits'), maxLen: 48);
    final sig = '${r.key}|${res.players.length}|${res.rules.length}|$addons|$limits';
    if (sig == _lastDetailSig) return;
    _lastDetailSig = sig;
    DebugLog.log(
      'detail',
      'update ${r.rec.host}:${r.rec.port} game=${d.key} players=${res.players.length} cvars=${res.rules.length} '
      'addons=${addons.isEmpty ? 'none' : addons} limits=${limits.isEmpty ? 'none' : limits}',
    );
  }

  void _logSilent(ListRow r, GameDef? d, String reason) {
    if (!DebugLog.enabled) return;
    final lastPing = r.pings.isNotEmpty ? r.pings.last : r.rec.pingMs;
    DebugLog.log(
      'ui',
      'silent ${r.rec.host}:${r.rec.port} game=${d?.key ?? r.rec.game} wasOnline=${r.online} lastPing=${lastPing}ms reason=$reason',
    );
  }

  static LiveResult _snapshotLiveResult(ServerRecord rec, {required bool includeRawRules}) {
    final res = LiveResult()..info = rec;
    if (!includeRawRules) {
      return res;
    }
    final raw = rec.raw;
    if (raw != null && raw.isNotEmpty) {
      final seen = <String>{};
      for (final kv in raw.entries) {
        final k = kv.key.trim();
        final v = kv.value.trim();
        if (k.isNotEmpty && v.isNotEmpty && seen.add(k.toLowerCase())) {
          res.rules.add((k, v));
        }
      }
      if (rec.region.isNotEmpty && seen.add('region')) {
        res.rules.add(('region', rec.region));
      }
      if (rec.queue > 0 && seen.add('queue')) {
        res.rules.add(('queue', '${rec.queue}'));
      }
      res.clean();
    }
    return res;
  }

  static int effectiveLiveBots(ListRow r, LiveResult res) {
    final info = res.info;
    if (info == null) {
      return r.rec.bots;
    }
    final liveBots = info.bots;
    if (r.rec.extraBots > 0 && r.rec.bots > liveBots && r.rec.bots <= info.players) {
      final liveMap = info.map.trim().toLowerCase();
      final recMap = r.rec.map.trim().toLowerCase();
      if (liveMap.isEmpty || recMap.isEmpty || liveMap == recMap) {
        return r.rec.bots;
      }
    }
    return liveBots;
  }

  bool _updateLiveRosterFake(ListRow r, GameDef d, LiveResult res, {bool isCompleteTick = true}) {
    final isTv = r.rec.tv || (res.info?.tv ?? false);
    if (d.family != 'goldsrc' || isTv || !res.playersReceived) {
      return false;
    }
    final claimed = res.info?.players ?? r.rec.players;
    final maxSlots = res.info?.max ?? r.rec.max;
    final playerState = classifyLiveA2sPlayers(res, max: maxSlots);
    final prev = r.liveRosterFake;
    if (playerState == A2sPlayerState.privacySummary) {
      _syntheticRosterStreak = 0;
      r.liveRosterFake = null;
      final before = r.fake;
      if (prev != null && r.fake == prev) {
        r.fake = null;
      }
      return r.fake != before;
    }
    final proto = res.protocol > 0 ? res.protocol : (res.info?.proto ?? r.rec.proto);
    final appId = res.info?.appId ?? r.rec.appId;
    final isGenuineGoldSrc = (proto >= 47 && proto <= 48) || goldSrcEngineApps.contains(appId);
    final next = livePlayerRosterFakeReason(
      claimed,
      res.players,
      playersReceived: res.playersReceived,
      checkCountMismatch: isGenuineGoldSrc,
      tv: isTv,
      bots: effectiveLiveBots(r, res),
    );
    r.liveRosterFake = next;
    final before = r.fake;
    final allowed = model.net.bans?.isAllowed(r.rec.host, r.rec.port) == true;
    if (next != null && !allowed) {
      r.fake ??= next;
    } else if (next == null && prev != null && r.fake == prev) {
      r.fake = null;
    }
    if (isCompleteTick) {
      if (next == syntheticRosterReason) {
        _syntheticRosterStreak++;
        final countDiscrepancy = claimed - res.players.length >= 10;
        final feedInflation = _initialListedPlayers != null && _initialListedPlayers! <= 2 && claimed >= 20;
        final corroborated = _syntheticRosterStreak >= 2 || countDiscrepancy || feedInflation;
        final bans = model.net.bans;
        if (!allowed && corroborated && !_syntheticBannedThisRow && bans != null) {
          final ev = 'live preview: $claimed/$maxSlots (${res.players.length} listed), streak=$_syntheticRosterStreak';
          final look = Look(
            r.rec.host,
            r.rec.port,
            syntheticRosterReason,
            ev,
            false,
            _syntheticRosterStreak,
            res.rules.length,
            res.players.length,
          );
          if (bans.record(look, model.now().toUtc(), game: d.key)) {
            bans.save();
          }
          _syntheticBannedThisRow = true;
        }
      } else {
        _syntheticRosterStreak = 0;
      }
    }
    return r.fake != before;
  }

  bool _sameRowTarget(ListRow a, ListRow? b) =>
      b != null && a.key == b.key && a.query == b.query && a.rec.game == b.rec.game;

  void _selectRow(ListRow? next) {
    _stopTracking();
    _clearSlowTimer();
    _refreshGen++;
    asking = false;
    misses = 0;
    _livePings.clear();
    _tickSampled = false;
    _trackerSilentInRow = 0;
    _trackerTicks = 0;
    _syntheticRosterStreak = 0;
    _initialListedPlayers = (next != null && next.asked && next.rec.pingMs == 0) ? next.rec.players : null;
    _syntheticBannedThisRow = false;
    _reused = false;
    _resolvingCarrier = false;
    _carrierResolved = false;
    _lastDetailSig = '';
    _rosterFilter.reset();
    _clearRoster();
    row = next;
    final noEndpoint = next != null && !hasDirectEndpoint(next);
    final wardogs = next != null && model.isWardogsRow(next);
    final cached = next == null ? null : _cacheGet(next.key);
    if (noEndpoint) {
      live = cached?.live ?? _snapshotLiveResult(next.rec, includeRawRules: !wardogs);
      _setRoster(next, game, live, commit: false);
      _cachedTimes = cached?.times;
      answered = true;
      tried = !wardogs || cached != null;
    } else if (cached != null) {
      live = cached.live;
      _setRoster(next!, game, live, commit: false);
      _cachedTimes = cached.times;
      _livePings.addAll(cached.livePings);
      answered = true;
      tried = true;
    } else {
      live = null;
      _cachedTimes = null;
      answered = false;
      tried = game == null;
    }
    _ticks = 0;
    if (next != null && !tried && queries && hasDirectEndpoint(next)) {
      _slowTimer = Timer(const Duration(milliseconds: 350), () {
        if (!_disposed && !tried && !answered && misses == 0 && _sameRowTarget(next, row)) {
          _slowPending = true;
          _notify();
        }
      });
    }
    if (next != null && hasDirectEndpoint(next) && DebugLog.enabled) {
      DebugLog.log(
        'live',
        'select ${next.rec.host}:${next.rec.port} qport=${next.rec.queryPort} game=${game?.key ?? next.rec.game} cached=${cached != null}',
      );
    }
    _notify();
    if (wardogs) {
      unawaited(_fetchWardogs(next, gen: _refreshGen));
    }
  }

  Future<void> _fetchWardogs(ListRow r, {required int gen, bool forceRefresh = false}) async {
    try {
      final detail = await model.fetchWardogsDetail(r, forceRefresh: forceRefresh);
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      if (detail != null) {
        final res = detail.toLiveResult()..info = cur.rec;
        live = res;
        _setRoster(cur, game, res, commit: false);
        answered = true;
        _cachePut(cur.key, res);
      }
    } finally {
      if (!_disposed && gen == _refreshGen && _sameRowTarget(r, row)) {
        tried = true;
        _clearSlowTimer();
        _notify();
      }
    }
  }

  /// A Server info window (06 S0): this row only, tracked while the window is open, the selection is not followed.
  void pin(ListRow r) {
    _pinned = true;
    if (!identical(r, row)) {
      _selectRow(r);
    }
    _open = true;
    _check();
  }

  /// Called when the selection or the band changes.
  int _refreshGen = 0;

  void follow(bool open) {
    if (_pinned) {
      return;
    }
    _open = open;
    final sel = open ? model.selected : null;
    if (!identical(sel, row)) {
      final cur = row;
      if (sel != null && cur != null && _sameRowTarget(cur, sel)) {
        row = sel;
        _notify();
      } else {
        _selectRow(sel);
      }
    }
    _check();
  }

  bool get _wanted =>
      _open && _shown && row != null && hasDirectEndpoint(row!) && paused?.call(row!) != true;

  /// Starts or stops the tracking as the state asks; a check every second sees pauses begin and end.
  void _check() {
    if (_disposed) {
      return;
    }
    final r = row;
    if (!_wanted) {
      _stopTracking();
      if (r != null && _open) {
        _pauseTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _check());
      } else {
        _pauseTimer?.cancel();
        _pauseTimer = null;
      }
      return;
    }
    _pauseTimer?.cancel();
    _pauseTimer = null;
    if (_tracker != null || _resolvingCarrier) {
      return;
    }
    final d = game;
    GameDef? targetDef = d;
    if (d != null && askedAs(model.catalog, d).length > 1) {
      final rowHint = r!.rec.gameKey.trim().toLowerCase();
      final knownHint = doomCarriers.contains(rowHint)
          ? rowHint
          : model.net.carrierOf(r.rec.host, r.rec.port);
      if (doomCarriers.contains(knownHint)) {
        targetDef = model.catalog.byKey(knownHint) ?? d;
      } else if (!_carrierResolved && model.net.queries != null) {
        _resolvingCarrier = true;
        unawaited(_resolveCarrierAndTrack(r, d, _refreshGen, _carrierGen));
        return;
      }
    }
    final bound = r!;
    final t = targetDef == null
        ? null
        : model.net.tracker(
            targetDef,
            bound.rec.host,
            bound.rec.port,
            bound.rec.queryPort,
            onPartial: (partial) {
              final cur = row;
              if (cur != null && _sameRowTarget(bound, cur)) {
                _tookPartial(cur, partial);
              }
            },
          );
    if (t != null) {
      _tracker = t;
      t.onPartial ??= (partial) {
        final cur = row;
        if (cur != null && _sameRowTarget(bound, cur)) {
          _tookPartial(cur, partial);
        }
      };
      t.onAnswer = (res, ok) {
        final cur = row;
        if (cur != null && _sameRowTarget(bound, cur)) {
          _took(cur, res, ok);
        }
      };
      unawaited(
        t.start().catchError((Object _) {
          if (!_disposed && identical(_tracker, t) && _sameRowTarget(bound, row) && !tried) {
            tried = true;
            answered = false;
            misses++;
            _clearSlowTimer();
            _notify();
          }
        }),
      );
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _check());
      return;
    }
    // a network without tracking: the old ticks
    if (_timer == null) {
      if (model.net.canAsk(d)) {
        unawaited(refresh());
      } else {
        tried = true;
        _clearSlowTimer();
        _notify();
      }
      // without queries the row is looked up once, its feed changes every few minutes
      _timer = queries ? Timer.periodic(tick, (_) => unawaited(_tick())) : Timer.periodic(const Duration(seconds: 1), (_) => _check());
    }
  }

  Future<void> _resolveCarrierAndTrack(ListRow r, GameDef d, int gen, int cgen) async {
    try {
      final f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed || gen != _refreshGen || cgen != _carrierGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      if (f != null) {
        final carrierKey = doomCarriers.contains(f.gameKey)
            ? f.gameKey
            : model.net.carrierOf(cur.rec.host, cur.rec.port);
        cur.answer(
          f.copyWith(
            game: d.name,
            gameKey: carrierKey.isNotEmpty ? carrierKey : f.gameKey,
          ),
          at: model.now(),
          mono: model.mono(),
        );
        model.rowTouched(cur);
      }
    } on Object {
      // Fall through and start the tracker with the default carrier.
    } finally {
      if (!_disposed && gen == _refreshGen && cgen == _carrierGen && _sameRowTarget(r, row)) {
        _resolvingCarrier = false;
        _carrierResolved = true;
        _check();
      }
    }
  }

  void _stopTracking() {
    _carrierGen++;
    _resolvingCarrier = false;
    _tracker?.stop();
    _tracker = null;
    _timer?.cancel();
    _timer = null;
    _pauseTimer?.cancel();
    _pauseTimer = null;
  }

  /// Zandronum answers one query per address in 10 s (06 S13a): a silent detail query within 10 s of the row's last
  /// answer shows that answer, no error and the row stays online.
  bool _reuse(ListRow r, GameDef? d) {
    // running time (05 L32a): a clock set back must not hold a detail back for the size of the correction
    final at = r.answeredMono;
    if (d == null || at == null || (model.mono() - at).inMilliseconds >= zanQuietMs) {
      return false;
    }
    final activeTracker = _tracker;
    if (activeTracker != null) {
      if (activeTracker.d.family != 'zandronum') {
        return false;
      }
    } else {
      final knownCarrier = doomCarriers.contains(r.rec.gameKey)
          ? r.rec.gameKey
          : model.net.carrierOf(r.rec.host, r.rec.port);
      if (knownCarrier.isNotEmpty && knownCarrier != 'zandronum') {
        return false;
      }
      if (!askedAs(model.catalog, d).any((g) => g.family == 'zandronum')) {
        return false;
      }
    }
    if (live == null) {
      live = LiveResult()
        ..info = r.rec
        ..playersReceived = false;
      _setRoster(r, d, live, commit: false);
      _reused = true;
    }
    answered = true;
    tried = true;
    _clearSlowTimer();
    return true;
  }

  void _tookPartial(ListRow r, LiveResult partial) {
    if (_disposed || !identical(r, row) || partial.info == null) {
      return;
    }
    final d = game;
    if (d == null) {
      return;
    }
    final prev = live;
    if (tried && prev != null) {
      if (partial.players.isEmpty && prev.players.isNotEmpty) {
        partial.players = prev.players;
      }
      if (partial.rules.isEmpty && prev.rules.isNotEmpty) {
        partial.rules = prev.rules;
      }
    }
    _clearSlowTimer();
    _trackerSilentInRow = 0;
    _reused = false;
    misses = 0;
    live = partial;
    _setRoster(r, d, partial, commit: false);
    answered = true;
    final recordPing = !_tickSampled;
    _tickSampled = true;
    if (recordPing && partial.info!.pingMs > 0) {
      _recordLivePing(partial.info!.pingMs);
    }
    final activeCarrier = _tracker != null && doomCarriers.contains(_tracker!.d.key) ? _tracker!.d.key : '';
    final keepGameKey = partial.info!.gameKey.isNotEmpty
        ? partial.info!.gameKey
        : (activeCarrier.isNotEmpty ? activeCarrier : r.rec.gameKey);
    r.answer(
      partial.info!.copyWith(
        game: d.name,
        gameKey: keepGameKey,
        rehldsWon: partial.info!.rehldsWon ?? partial.rehldsWon,
      ),
      at: model.now(),
      mono: model.mono(),
      recordPing: recordPing,
      fromFeed: false,
    );
    var fakeChanged = false;
    if (partial.players.isNotEmpty) {
      r.setPlayers(partial.players, reportedCount: partial.info!.players);
      fakeChanged = _updateLiveRosterFake(r, d, partial, isCompleteTick: false);
    }
    model.rowTouched(r, fakeChanged: fakeChanged);
    _notify();
  }

  void _took(ListRow r, LiveResult res, bool ok) {
    if (_disposed || !identical(r, row)) {
      return;
    }
    final wasTried = tried;
    final alreadySampled = _tickSampled;
    _tickSampled = false;
    _trackerTicks++;
    tried = true;
    _clearSlowTimer();
    final d = game;
    if (!ok && _reuse(r, d)) {
      _notify();
      return;
    }
    var fakeChanged = false;
    if (ok && d != null && res.info != null) {
      _trackerSilentInRow = 0;
      _reused = false;
      misses = 0;
      live = res;
      _setRoster(r, d, res, commit: queries);
      answered = true;
      if (!alreadySampled && res.info!.pingMs > 0) {
        _recordLivePing(res.info!.pingMs);
      }
      _cachePut(r.key, res);
      final activeCarrier = _tracker != null && doomCarriers.contains(_tracker!.d.key) ? _tracker!.d.key : '';
      final keepGameKey = res.info!.gameKey.isNotEmpty
          ? res.info!.gameKey
          : (activeCarrier.isNotEmpty ? activeCarrier : r.rec.gameKey);
      r.answer(
        res.info!.copyWith(
          game: d.name,
          gameKey: keepGameKey,
          rehldsWon: res.info!.rehldsWon ?? res.rehldsWon,
        ),
        at: model.now(),
        mono: model.mono(),
        recordPing: !alreadySampled,
        fromFeed: false,
      );
      r.setPlayers(res.players, reportedCount: res.info!.players);
      fakeChanged = _updateLiveRosterFake(r, d, res);
      _logDetailUpdate(r, d, res);
    } else {
      _trackerSilentInRow++;
      final answerAge = r.answeredMono == null ? null : (model.mono() - r.answeredMono!);
      final recentlyOnline = !wasTried &&
          r.online &&
          r.consecutiveSilent == 0 &&
          r.rec.pingMs > 0 &&
          answerAge != null &&
          answerAge >= Duration.zero &&
          answerAge.inSeconds < 60;
      // 1-tick transient miss guard: keep live data and online state intact on a single miss after a real answer
      // or right after a recent scan answer while waiting for tick 2.
      if (_trackerSilentInRow < 2 && ((wasTried && live != null) || recentlyOnline)) {
        if (recentlyOnline) {
          tried = false;
          _slowPending = true;
        }
        _notify();
        return;
      }
      misses++;
      if (!wasTried) {
        live = null;
        _clearRoster();
      }
      _cache.remove(r.key);
      answered = false;
      if (!alreadySampled) {
        _recordLivePing(0);
        if (r.online) {
          _logSilent(r, d, 'tracker');
        }
        r.silent(at: model.now(), mono: model.mono());
      }
    }
    model.rowTouched(r, fakeChanged: fakeChanged);
    _notify();
  }

  Future<void> _tick() async {
    final r = row;
    if (!_wanted || r == null || asking || _polling) {
      return;
    }
    _ticks++;
    if (fullDetailsAt(_ticks)) {
      await refresh();
    } else {
      _polling = true;
      try {
        await refreshRow(r, full: false);
      } finally {
        _polling = false;
      }
    }
  }

  /// Refresh: the full details at once (players, cvars); while tracking the next tick now, with the rules.
  Future<void> refresh() async {
    final r = row;
    final d = game;
    if (r == null || d == null) {
      return;
    }
    if (model.isWardogsRow(r)) {
      final gen = ++_refreshGen;
      asking = true;
      _notify();
      try {
        await _fetchWardogs(r, gen: gen, forceRefresh: true);
      } finally {
        if (!_disposed && gen == _refreshGen) {
          asking = false;
          _notify();
        }
      }
      return;
    }
    if (!hasDirectEndpoint(r)) {
      return;
    }
    final t = _tracker;
    if (t != null) {
      t.now();
      return;
    }
    final gen = ++_refreshGen;
    asking = true;
    _notify();
    try {
      final res = await model.net.live(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      final info = res.info;
      if (info == null && _reuse(cur, d)) {
        return;
      }
      tried = true;
      _clearSlowTimer();
      live = res;
      answered = info != null;
      var fakeChanged = false;
      if (info != null) {
        _trackerSilentInRow = 0;
        _reused = false;
        misses = 0;
        _setRoster(cur, d, res, commit: queries);
        if (info.pingMs > 0) {
          _recordLivePing(info.pingMs);
        }
        _cachePut(cur.key, res);
        cur.answer(
          info.copyWith(game: d.name, rehldsWon: info.rehldsWon ?? res.rehldsWon),
          at: model.now(),
          mono: model.mono(),
          fromFeed: !queries,
        );
        cur.setPlayers(res.players, reportedCount: info.players);
        fakeChanged = _updateLiveRosterFake(cur, d, res);
        _logDetailUpdate(cur, d, res);
      } else {
        misses++;
        _setRoster(cur, d, res, commit: false);
        _cache.remove(cur.key);
        if (queries) {
          _recordLivePing(0);
          if (cur.online) {
            _logSilent(cur, d, 'refresh');
          }
          cur.silent(at: model.now(), mono: model.mono());
        }
      }
      if (info != null || queries) {
        model.rowTouched(cur, fakeChanged: fakeChanged);
      }
    } on Object {
      if (_disposed || gen != _refreshGen || !_sameRowTarget(r, row)) {
        return;
      }
      final cur = row!;
      tried = true;
      _clearSlowTimer();
      // without queries the feed failed, not the server: its row stays as it was
      if (!_reuse(cur, d) && queries) {
        misses++;
        answered = false;
        _recordLivePing(0);
        if (cur.online) {
          _logSilent(cur, d, 'refresh_err');
        }
        cur.silent(at: model.now(), mono: model.mono());
      }
    } finally {
      if (!_disposed && gen == _refreshGen) {
        asking = false;
        _notify();
      }
    }
  }

  /// Another part asked the row's server (Auto-retry): its detail shows here without a query of its own.
  void took(ListRow r, LiveResult res) {
    if (!identical(r, row) || res.info == null) {
      return;
    }
    tried = true;
    _clearSlowTimer();
    _trackerSilentInRow = 0;
    _reused = false;
    misses = 0;
    live = res;
    _setRoster(r, game, res, commit: queries);
    answered = true;
    if (res.info!.pingMs > 0) {
      _recordLivePing(res.info!.pingMs);
    }
    _cachePut(r.key, res);
    r.setPlayers(res.players, reportedCount: res.info?.players ?? -1);
    final d = game;
    if (d != null && _updateLiveRosterFake(r, d, res)) {
      model.rowTouched(r, fakeChanged: true);
    }
    _notify();
  }

  /// A status query of one row (graph, Refresh server of the row menu).
  Future<void> refreshRow(ListRow r, {bool full = true}) async {
    if (full && identical(r, row)) {
      return refresh();
    }
    if (model.isWardogsRow(r)) {
      await model.fetchWardogsDetail(r, forceRefresh: true);
      _notify();
      return;
    }
    if (!hasDirectEndpoint(r)) {
      return;
    }
    final d = model.catalog.byName(r.rec.game);
    try {
      final f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed) {
        return;
      }
      if (f != null) {
        r.answer(f.copyWith(game: d?.name ?? f.game), at: model.now(), mono: model.mono(), fromFeed: !queries);
      } else if (queries) {
        if (r.online) {
          _logSilent(r, d, 'refresh');
        }
        r.silent(at: model.now(), mono: model.mono());
      }
    } on Object {
      if (_disposed) {
        return;
      }
      if (queries) {
        if (r.online) {
          _logSilent(r, d, 'refresh_err');
        }
        r.silent(at: model.now(), mono: model.mono());
      }
    }
    model.rowTouched(r);
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _active.remove(this);
    model.rowsTick.removeListener(_onModelRowsTick);
    _clearSlowTimer();
    WidgetsBinding.instance.removeObserver(this);
    _stopTracking();
    _rosterFilter.reset();
    _clearRoster();
    super.dispose();
  }
}

/// The collapsed Preview band (06 S0b): its tab at the list foot, the off state of the Preview button (design window-02).
class PreviewTab extends StatelessWidget {
  const PreviewTab({super.key, required this.onOpen});

  final VoidCallback onOpen;

  /// How high the tab stands over the list's foot (05 L34b).
  static double heightOf(BuildContext context) => RehlswTheme.metricsOf(context).heightInfoTab;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      key: const ValueKey<String>('info-tab'),
      onTap: onOpen,
      builder: (context, s) {
        final fg = switch (s) {
          Pointer.rest => c.toggleOffText,
          Pointer.hover => c.textSecondary,
          Pointer.pressed => c.text,
        };
        return Container(
          constraints: BoxConstraints(minWidth: m.px(100)),
          height: m.heightInfoTab,
          padding: EdgeInsets.only(left: m.px(4), right: m.px(8)),
          decoration: BoxDecoration(
            color: switch (s) {
              Pointer.rest => c.toggleOff,
              Pointer.hover => c.toggleOffHover,
              Pointer.pressed => c.toggleOffPressed,
            },
            borderRadius: BorderRadius.only(topRight: Radius.circular(m.px(4))),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.only(top: m.px(1)),
                child: SkinIcon(RehlswIcon.chevronUp, color: fg),
              ),
              SizedBox(width: m.px(2)),
              Padding(
                padding: EdgeInsets.only(top: m.px(1)),
                child: Label('Preview', style: t.secondary, color: fg),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Preview band (06 S0, S0b): splitter and header (toggle, Live mark), info column (name link, ping graph,
/// ping line, Game, Players, Map, Limits, Version, AddOns, Anticheat), Players and Cvars panels with column grips.
class DetailsBand extends StatelessWidget {
  const DetailsBand({
    super.key,
    required this.controller,
    required this.ui,
    required this.height,
    required this.onResize,
    this.onResizeEnd,
    required this.onCollapse,
    this.onJoin,
    this.rcon,
    this.gameDirs,
  });

  final DetailsController controller;
  final UiSettings ui;
  final double height;
  final ValueChanged<double> onResize;
  final VoidCallback? onResizeEnd;
  final VoidCallback onCollapse;

  /// Join of the quick actions (06 S12), as a double click on the row.
  final void Function(ListRow row)? onJoin;

  /// Optional explicit [RconController] (defaults to active controller for the selected server).
  final RconController? rcon;

  /// Optional resolver returning configured local install directories for a game key.
  final List<String> Function(String gameKey)? gameDirs;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      key: const ValueKey<String>('details-band'),
      height: height,
      // one step lighter than the list (sidebar grey), so the band does not sink into the list
      color: c.sidebar,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[controller, ui, if (rcon != null) rcon! else RconController.activeChanges]),
        builder: (context, _) {
          final r = controller.row;
          final live = r != null && controller.canLiveQuery(r);
          final header = Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              BandToggle('Preview', key: const ValueKey<String>('details:toggle'), onTap: onCollapse),
              if (r != null) ...<Widget>[
                SizedBox(width: m.px(6)),
                // rows out of a feed are minutes old
                if (live) ...<Widget>[
                  StatusDot(
                    controller.answered ? c.pingGood : (controller.tried ? c.pingBad : c.offline),
                    key: const ValueKey<String>('details:live'),
                  ),
                  SizedBox(width: m.px(4)),
                  if (controller.tried && !controller.answered)
                    Flexible(child: Label('No answer', style: t.secondary, color: c.textMuted, ellipsis: true))
                  else if (!controller.tried && !controller.answered)
                    Flexible(
                      child: Label(
                        'Querying...',
                        key: controller.queryingSlow ? const ValueKey<String>('details:querying') : null,
                        style: t.secondary,
                        color: c.textMuted,
                        ellipsis: true,
                      ),
                    )
                  else
                    Flexible(child: Label('Live', style: t.secondary, color: c.textMuted, ellipsis: true)),
                ] else
                  Flexible(
                    child: Label(
                      'Snapshot',
                      key: const ValueKey<String>('details:snapshot'),
                      style: t.secondary,
                      color: c.textMuted,
                      ellipsis: true,
                    ),
                  ),
              ],
            ],
          );
          return Stack(
            children: <Widget>[
              if (r == null) ...<Widget>[
                Positioned(left: m.px(4), top: m.px(6), child: header),
                Positioned(
                  left: m.px(12),
                  top: m.px(36),
                  child: Label('Choose a server in the list.', style: t.body, color: c.textMuted),
                ),
              ] else
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: DetailsBody(
                    controller: controller,
                    ui: ui,
                    onJoin: onJoin,
                    rcon: rcon,
                    gameDirs: gameDirs,
                    header: header,
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: BandSplitter(onDrag: onResize, onEnd: onResizeEnd),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The answers a ping graph [width] wide shows for [r]. Nobody pings a WARDOGS row, a non-UDP/HTTPS game, or any row
/// of a browser: the zeros such a row carries are no lost answers, its graph stays empty.
List<int> shownPings(ServersModel model, ListRow r, double width, {bool queries = hostHasQueries}) {
  if (!queries || model.isWardogsRow(r) || !hasDirectEndpoint(r)) {
    return const <int>[];
  }
  final d = model.catalog.byName(r.rec.game);
  if (d != null && !model.hasUdpQuery(d)) {
    return const <int>[];
  }
  return visiblePings(r.pings, width);
}

/// The band content (06 S0): info column, Players and Cvars with their grips; the band and the Server info window.
/// The Game row of the band (06 S0): "Game - mod" when the server runs a mod (the Mod line, else the Mode line, else the
/// row's mode), named by the mod table; the game's own folder is no mod.
String bandGameText(Catalog c, GameDef? d, String game, String mod, String mode, String rowMode) {
  if (d?.key == 'wardogs') return game;
  final rawPicked = mod.isNotEmpty ? mod : (mode.isNotEmpty ? mode : rowMode);
  final raw = Q3Text.plain(rawPicked).trim();
  final jt = JoinTemplates(c);
  if (raw.isEmpty || jt.isBaseFolder(d, raw)) return game;
  final sub = Q3Text.plain(jt.modNameFor(d, raw)).trim();
  final plainGame = Q3Text.plain(game).trim().toLowerCase();
  return sub.isEmpty || plainGame.contains(sub.toLowerCase()) ? game : '$game - $sub';
}

class DetailsBody extends StatefulWidget {
  const DetailsBody({super.key, required this.controller, required this.ui, this.onJoin, this.rcon, this.gameDirs, this.header});

  final DetailsController controller;
  final UiSettings ui;

  /// With it the info column ends with the quick actions Join, Copy address, Favorite (06 S12).
  final void Function(ListRow row)? onJoin;

  /// Optional explicit [RconController] for inline CVAR editing and RCON players fallback.
  final RconController? rcon;

  /// Optional resolver returning configured local install directories for a game key.
  final List<String> Function(String gameKey)? gameDirs;

  /// The band's header over the info column: never wider than it, so it ends before the Players panel.
  final Widget? header;

  @override
  State<DetailsBody> createState() => _BodyState();
}

class _BodyState extends State<DetailsBody> {
  // Raw widths while a grip is dragged.
  double? _dragInfo, _dragPlayers, _dragCvars;
  String _lastRulesSig = '';
  Object? _detailLinesKey;
  List<(String, String)> _detailLinesCache = const <(String, String)>[];
  Object? _cvarsCacheKey;
  List<(String, String)>? _cvarsCacheRawRules;
  List<List<String>> _cvarsCache = const <List<String>>[];
  Set<String> _metaNamesCache = const <String>{};
  List<List<(String, bool, bool)>> _cvarTableRowsCache = const <List<(String, bool, bool)>>[];
  int _compactTab = 0;
  ui.Image? _previewImage;
  String _previewKey = '';
  String _previewRowKey = '';
  int _previewGen = 0;
  bool _previewLoading = false;
  bool _canFitMap = false;
  bool _mapSyncScheduled = false;
  String _pendingMapGame = '';
  String _pendingMapName = '';
  String _pendingMapSky = '';

  UiSettings get _ui => widget.ui;

  String _previewGameId() {
    final d = widget.controller.game;
    if (d != null && d.key.isNotEmpty) return d.key;
    return widget.controller.row?.rec.game ?? '';
  }

  String _previewSky() => widget.controller.row?.rec.raw?['wardogs_sky'] ?? '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPreviewSourceChanged);
    widget.controller.model.rowsTick.addListener(_onPreviewSourceChanged);
    widget.ui.addListener(_onPreviewSourceChanged);
  }

  @override
  void didUpdateWidget(DetailsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onPreviewSourceChanged);
      oldWidget.controller.model.rowsTick.removeListener(_onPreviewSourceChanged);
      widget.controller.addListener(_onPreviewSourceChanged);
      widget.controller.model.rowsTick.addListener(_onPreviewSourceChanged);
    }
    if (oldWidget.ui != widget.ui) {
      oldWidget.ui.removeListener(_onPreviewSourceChanged);
      widget.ui.addListener(_onPreviewSourceChanged);
    }
  }

  void _onPreviewSourceChanged() {
    if (!mounted) return;
    final rec = widget.controller.row?.rec;
    if (rec == null || !_canFitMap || !_ui.mapPreviewPanel) {
      if (_previewKey.isNotEmpty || _previewImage != null || _previewLoading) {
        _syncMapPreview('', '');
      }
      return;
    }
    _syncMapPreview(_previewGameId(), rec.map, sky: _previewSky());
  }

  void _setPreviewImage(ui.Image? next) {
    if (identical(_previewImage, next)) return;
    _previewImage?.dispose();
    _previewImage = next;
  }

  void _scheduleMapPreviewSync(String game, String map, {String sky = '', required bool canFit}) {
    _canFitMap = canFit;
    _pendingMapGame = canFit ? game : '';
    _pendingMapName = canFit ? map : '';
    _pendingMapSky = canFit ? sky : '';
    final wantKey = canFit && hostHasGames && _ui.mapPreviewPanel && map.isNotEmpty && MapPreviewLoader.supportsGame(game)
        ? '${game.trim().toLowerCase()}|${map.trim().toLowerCase()}|${sky.trim().toLowerCase()}'
        : '';
    if (wantKey == _previewKey || _mapSyncScheduled) return;
    _mapSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mapSyncScheduled = false;
      if (!mounted) return;
      _syncMapPreview(_pendingMapGame, _pendingMapName, sky: _pendingMapSky);
    });
  }

  void _syncMapPreview(String game, String map, {String sky = ''}) {
    final eligible =
        hostHasGames && _ui.mapPreviewPanel && _canFitMap && map.isNotEmpty && MapPreviewLoader.supportsGame(game);
    final key = eligible ? '${game.trim().toLowerCase()}|${map.trim().toLowerCase()}|${sky.trim().toLowerCase()}' : '';
    if (key == _previewKey) return;
    final rowKeyNow = widget.controller.row?.key ?? '';
    final sameRowUpgrade = eligible && rowKeyNow.isNotEmpty && rowKeyNow == _previewRowKey && _previewImage != null;
    _previewKey = key;
    _previewRowKey = eligible ? rowKeyNow : '';
    final gen = ++_previewGen;
    if (!eligible) {
      if (_previewImage != null || _previewLoading) {
        setState(() {
          _previewLoading = false;
          _setPreviewImage(null);
        });
      }
      return;
    }
    final hit = MapPreviewLoader.cached(game, map, sky: sky);
    if (hit != null) {
      setState(() {
        _previewLoading = false;
        _setPreviewImage(hit);
      });
      return;
    }
    final keepLoadingSlot = MapPreviewLoader.hasLocalAssets(game);
    if (!sameRowUpgrade && (_previewImage != null || _previewLoading != keepLoadingSlot)) {
      setState(() {
        _previewLoading = keepLoadingSlot;
        _setPreviewImage(null);
      });
    } else if (sameRowUpgrade && !_previewLoading) {
      setState(() => _previewLoading = true);
    }
    final canonical = resolveMapshotGameKey(game) ?? game;
    final dirs = widget.gameDirs?.call(canonical) ?? const <String>[];
    unawaited(
      MapPreviewLoader.load(game, map, sky: sky, candidateDirs: dirs).then(
        (img) {
          if (!mounted || gen != _previewGen) {
            img?.dispose();
            return;
          }
          if (img != null) {
            setState(() {
              _previewLoading = false;
              _setPreviewImage(img);
            });
          } else if (_previewLoading || _previewImage != null) {
            setState(() {
              _previewLoading = false;
              _setPreviewImage(null);
            });
          }
        },
        onError: (Object _) {
          if (mounted && gen == _previewGen && _previewLoading) {
            setState(() => _previewLoading = false);
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onPreviewSourceChanged);
    widget.controller.model.rowsTick.removeListener(_onPreviewSourceChanged);
    widget.ui.removeListener(_onPreviewSourceChanged);
    _previewGen++;
    _setPreviewImage(null);
    super.dispose();
  }

  RconController? _activeRconFor(ListRow r) {
    final candidate = widget.rcon ?? RconController.controllerFor(r.key);
    if (candidate != null && candidate.connected && candidate.row?.key == r.key) {
      return candidate;
    }
    return null;
  }

  void _editCvar(RconController rcon, String name, String currentValue) {
    final ctl = TextEditingController(text: currentValue);
    showSkinDialog(
      context,
      title: 'Change CVAR value',
      width: 400,
      onClosed: ctl.dispose,
      body: (ctx, close) {
        final c = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Label(name, key: const ValueKey<String>('cvar-edit:name'), style: t.bodyBold, color: c.text, raw: true),
            SizedBox(height: m.px(6)),
            SkinField(
              key: const ValueKey<String>('cvar-edit:value'),
              controller: ctl,
              autofocus: true,
              maxLength: 256,
              onSubmitted: (v) {
                close();
                unawaited(_applyCvar(rcon, name, v));
              },
            ),
          ],
        );
      },
      submit: (close) {
        final v = ctl.text;
        close();
        unawaited(_applyCvar(rcon, name, v));
      },
      buttons: const <(String, bool, VoidCallback?)>[
        ('Save', true, null),
        ('Cancel', false, null),
      ],
    );
  }

  Future<void> _applyCvar(RconController rcon, String name, String value) async {
    final ok = await rcon.setCvar(name, value);
    if (ok && mounted) {
      await widget.controller.refresh();
    }
  }

  /// Server meta rows appended to the Cvars table when present on the server (`gamedir`, `steamid`, `game_id`).
  static List<(String, String)> _metaCvarRows(ListRow r, LiveResult? live, List<List<String>> realCvars) {
    final existing = <String>{for (final cv in realCvars) cv[1].toLowerCase()};
    final f = r.rec;
    final info = live?.info;
    final gamedir = (info?.folder ?? '').isNotEmpty
        ? info!.folder
        : (f.folder.isNotEmpty ? f.folder : (f.raw?['gamedir'] ?? ''));
    final steamid = info?.raw?['steamid'] ?? f.raw?['steamid'] ?? '';
    final appId = f.appId > 0 ? f.appId : (info?.appId ?? 0);
    final gameId = appId > 0 ? '$appId' : (info?.raw?['game_id'] ?? f.raw?['game_id'] ?? '');
    return <(String, String)>[
      if (gamedir.isNotEmpty && !existing.contains('gamedir')) ('gamedir', gamedir),
      if (steamid.isNotEmpty && !existing.contains('steamid')) ('steamid', steamid),
      if (gameId.isNotEmpty && !existing.contains('game_id')) ('game_id', gameId),
    ];
  }

  static const List<String> _infoKeys = <String>['Game', 'Players', 'Map', 'Limits', 'Version', 'Clients', 'AddOns', 'Mutators', 'Anticheat', 'Ranking'];

  Object? _keyWidthFor;
  double _keyWidthNow = 0;

  /// Width of the longest name of an info row in the language in use, the same for every server.
  double _keyWidth(TextStyle style) {
    final key = (style, Lang.changes.value, PixelFont.smooth);
    if (_keyWidthFor != key) {
      _keyWidthFor = key;
      _keyWidthNow = 0;
      for (final k in _infoKeys) {
        final tp = TextPainter(
          text: TextSpan(text: tr(k), style: PixelFont.resolve(style)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        _keyWidthNow = math.max(_keyWidthNow, tp.width.ceilToDouble());
        tp.dispose();
      }
    }
    return _keyWidthNow;
  }

  void _panelMenu(Offset at) {
    final p = _ui.playersPanel, cv = _ui.cvarsPanel, mp = _ui.mapPreviewPanel;
    final game = _previewGameId();
    final showMapToggle = hostHasGames && MapPreviewLoader.supportsGame(game);
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry('Players', key: const ValueKey<String>('panel:Players'), checked: p, enabled: !p || cv, onTap: () => _ui.setPlayersPanel(!p)),
      MenuEntry('Cvars', key: const ValueKey<String>('panel:Cvars'), checked: cv, enabled: !cv || p, onTap: () => _ui.setCvarsPanel(!cv)),
      if (showMapToggle)
        MenuEntry('Map', key: const ValueKey<String>('panel:Map'), checked: mp, onTap: () => _ui.setMapPreviewPanel(!mp)),
    ], minWidth: 150);
  }

  /// 06 S12: Connect, Copy IP address and Favorite at the foot of the info column.
  /// Compact fallbacks shorten Favorite to a star and Copy IP address to Copy IP or Copy so buttons never clip.
  Widget quickActions(ListRow r, RehlswMetrics m, {required bool starOnly, bool shortCopy = false, bool copyWordOnly = false}) {
    final model = widget.controller.model;
    final isWardogs = model.isWardogsRow(r);
    final direct = hasDirectEndpoint(r);
    final copyTarget = direct || r.rec.invite.isNotEmpty ? r.address : '';
    final fullCopyLabel = isWardogs ? 'Copy join code' : (direct ? 'Copy IP address' : 'Copy address');
    final copyLabel = copyWordOnly
        ? 'Copy'
        : (shortCopy ? (direct && !isWardogs ? 'Copy IP' : 'Copy') : fullCopyLabel);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SkinButton(
          key: const ValueKey<String>('details:join'),
          label: 'Connect',
          icon: RehlswIcon.connect,
          kind: ButtonKind.primary,
          height: 22,
          onTap: () => widget.onJoin!(r),
        ),
        SizedBox(width: m.px(6)),
        SkinButton(
          key: const ValueKey<String>('details:copy'),
          label: copyLabel,
          tip: copyLabel == fullCopyLabel ? null : fullCopyLabel,
          height: 22,
          onTap: copyTarget.isEmpty
              ? null
              : () async {
                  if (await copyText(copyTarget) && mounted) {
                    model
                      ..note = 'Copied $copyTarget'
                      ..noteOnly();
                  }
                },
        ),
        SizedBox(width: m.px(6)),
        SkinButton(
          key: const ValueKey<String>('details:favorite'),
          label: 'Favorite',
          icon: model.isFavorite(r) ? RehlswIcon.star : RehlswIcon.starOutline,
          height: 22,
          iconOnly: starOnly,
          onTap: () => setState(() => model.toggleFavorite(r)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final controller = widget.controller;
    final r = controller.row!;
    final d = controller.game;
    final live = controller.live;
    final f = r.rec;
    final family = d?.family ?? '';
    final wardogs = controller.model.isWardogsRow(r);
    final hasLiveRules = controller.queries || wardogs;
    final clusterCount = controller.model.l4d2ValveClusterCount(f.host);
    final detailKey = (
      r.key,
      hasLiveRules,
      d?.key ?? '',
      controller.model.catalog.generation,
      live,
      live?.info,
      live?.rules.length ?? 0,
      live?.os ?? '',
      live?.type ?? '',
      live?.protocol ?? 0,
      live?.wonProto ?? 0,
      live?.arma3,
      f,
      r.asked,
      clusterCount,
    );
    final List<(String, String)> details;
    if (_detailLinesKey == detailKey) {
      details = _detailLinesCache;
    } else {
      _detailLinesKey = detailKey;
      details = _detailLinesCache = d != null && hasLiveRules && live != null && live.info != null
          ? detailLines(controller.model.catalog, d, live, valveIpClusterCount: clusterCount)
          : (live?.info != null || r.asked || f.version.isNotEmpty || f.rehldsWon != null
              ? baselineDetailLines(
                  controller.model.catalog,
                  d,
                  live?.info ?? f,
                  answered: r.asked,
                  valveIpClusterCount: clusterCount,
                )
              : const <(String, String)>[]);
    }
    String? detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull;
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final game = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(controller.model.catalog, d, controller.model.gameCellOf(r), detail('Mod') ?? (d?.family == 'q3' ? f.folder : ''), detail('Mode') ?? '', f.mode);
    final rows = <(String, Widget)>[];
    final ls = RehlswTheme.listScaleOf(context);
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    final iconTop = ((m.rowList - 16) / 2).clamp(0.0, 8.0);
    // Same list text size as the rest of the app; scales with size preset and zoom.
    final valueStyle = t.list;
    // the server's data: only our own fixed words translated (13 S65)
    Widget value(String s) => PText(trValue(s), raw: true, style: valueStyle.copyWith(color: c.text), softWrap: true);
    rows
      ..add((
        'Game',
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.only(top: iconTop),
              child: GameIcon(controller.model.iconOfRow(r)),
            ),
            SizedBox(width: lx(5)),
            Flexible(child: value(game)),
          ],
        ),
      ))
      ..add((
        'Players',
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Flexible(child: value(r.row.playersWithQueue)),
            if (f.password) ...<Widget>[
              SizedBox(width: lx(5)),
              Padding(
                padding: EdgeInsets.only(top: iconTop),
                child: SkinIcon(RehlswIcon.lock, key: const ValueKey<String>('details:lock'), color: c.textMuted),
              ),
            ],
          ],
        ),
      ));
    if (f.map.isNotEmpty) {
      rows.add(('Map', value(detailMapName(f.game, f.map))));
    }
    for (final k in const ['Difficulty', 'Server', 'Limits', 'Anticheat', 'Version', 'Clients', 'AddOns', 'Mutators']) {
      final v = detail(k) ?? (k == 'Version' ? detail('Server version') : null);
      if (v != null && v.isNotEmpty) {
        if (k == 'Version' || k == 'AddOns') {
          final shown = trValue(v);
          rows.add((
            k,
            HoverTip(
              message: () => shown,
              raw: true,
              child: PText(
                shown,
                raw: true,
                style: valueStyle.copyWith(color: c.text),
                softWrap: true,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ));
        } else {
          rows.add((k, value(v)));
        }
      }
    }
    if (d != null && hasLiveRules && live != null && live.info != null) {
      final rank = rankingOf(controller.model.catalog, d, live);
      if (rank.isNotEmpty) {
        rows.add(('Ranking', value(rank)));
      }
    }
    final keyW = _keyWidth(t.list).clamp(lx(72), lx(112));
    final rawPlayers = live?.players ?? const <PlayerInfo>[];
    final roster = controller.roster;
    final players = roster.visible;
    final activeRcon = _activeRconFor(r);
    final useRconPlayers = rawPlayers.isEmpty && activeRcon != null && activeRcon.players.isNotEmpty;
    final cells = playerCells(family, players, times: controller.times, gameKey: d?.key ?? f.gameKey);
    final withTime = ownPlayTime(family);
    final withPing = pingColumn(family, players);
    // 06 S8: Team and Deaths only when the server sends them, the team line over the table
    final withTeam = teamColumn(cells), withDeaths = deathsColumn(cells);
    String trTeam(String name) => switch (name) {
      'Red' || 'Blue' || 'Green' || 'Gold' => tr(name),
      _ => name,
    };
    final teams = teamLine(cells, trTeam: trTeam);
    final listedHumans = cells.where((p) => p.kind == PlayerKind.human).length;
    final hasClassifiedNonHumans = listedHumans < cells.length;
    // 06 S8a: an empty list (no answer, players not listed) is no sign of anyone connecting
    final connecting = (rawPlayers.isEmpty || roster.hidden > 0)
        ? ''
        : connectingText(
            f.players,
            f.bots,
            listedHumans,
            playersExcludeBots: f.playersExcludeBots,
            listedExcludesBots: hasClassifiedNonHumans,
          );
    final rawRules = live?.rules ?? const <(String, String)>[];
    if (activeRcon != null && rawRules.isNotEmpty) {
      final sig = '${r.key}:${rawRules.length}:${Object.hashAll(rawRules)}';
      if (sig != _lastRulesSig) {
        _lastRulesSig = sig;
        final map = <String, String>{for (final kv in rawRules) kv.$1: kv.$2};
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            activeRcon.updateServerRules(r.key, map);
          }
        });
      }
    }
    final caretCodes = usesCaretColorCodes(d);
    final cvarColorCodes = family == 'q3' || family == 'd3' || family == 'qw';
    final infoForMeta = live?.info;
    final metaGamedir = (infoForMeta?.folder ?? '').isNotEmpty
        ? infoForMeta!.folder
        : (f.folder.isNotEmpty ? f.folder : (f.raw?['gamedir'] ?? ''));
    final metaSteamId = infoForMeta?.raw?['steamid'] ?? f.raw?['steamid'] ?? '';
    final metaAppId = f.appId > 0 ? f.appId : (infoForMeta?.appId ?? 0);
    final metaGameId = metaAppId > 0 ? '$metaAppId' : (infoForMeta?.raw?['game_id'] ?? f.raw?['game_id'] ?? '');
    final cvarKey = (r.key, family, metaGamedir, metaSteamId, metaGameId, caretCodes, cvarColorCodes);
    final bool sameRulesContent;
    final prevRules = _cvarsCacheRawRules;
    if (identical(prevRules, rawRules)) {
      sameRulesContent = true;
    } else if (prevRules != null && prevRules.length == rawRules.length) {
      var eq = true;
      for (var i = 0; i < rawRules.length; i++) {
        if (prevRules[i].$1 != rawRules[i].$1 || prevRules[i].$2 != rawRules[i].$2) {
          eq = false;
          break;
        }
      }
      sameRulesContent = eq;
    } else {
      sameRulesContent = false;
    }
    final List<List<String>> cvars;
    final Set<String> metaNames;
    final List<List<(String, bool, bool)>> cvarTableRows;
    if (sameRulesContent && _cvarsCacheKey == cvarKey) {
      cvars = _cvarsCache;
      metaNames = _metaNamesCache;
      cvarTableRows = _cvarTableRowsCache;
    } else {
      cvars = cvarRows(family, rawRules);
      final metaRows = _metaCvarRows(r, live, cvars);
      final showMeta = cvars.isNotEmpty && metaRows.isNotEmpty;
      metaNames = <String>{for (final mr in metaRows) mr.$1};
      cvarTableRows = <List<(String, bool, bool)>>[
        // Q3/D3/QW cvar values and caret-coded hostnames keep their colours (design: Q3 red)
        for (final cv in cvars)
          <(String, bool, bool)>[
            (cv[1], false, false),
            (cv[2], false, cvarColorCodes || (caretCodes && cv[1].toLowerCase().endsWith('hostname'))),
          ],
        if (showMeta)
          for (final mr in metaRows) <(String, bool, bool)>[(mr.$1, true, false), (mr.$2, true, false)],
      ];
      _cvarsCacheKey = cvarKey;
      _cvarsCacheRawRules = List<(String, String)>.of(rawRules);
      _cvarsCache = cvars;
      _metaNamesCache = metaNames;
      _cvarTableRowsCache = cvarTableRows;
    }
    // a page asked no server for its cvars: no count of them there
    final cvarsSub = cvars.isNotEmpty
        ? '${cvars.length}'
        : (controller.tried && controller.answered && (controller.queries || wardogs) ? '0' : '');
    final withScore = !rosterOnlyPlayers(d);
    final withPingLine = !controller.unpinged(r);
    final noPlayerProto = !useRconPlayers && rawPlayers.isEmpty && (family.isEmpty || !hasDirectEndpoint(r));
    final serverOffline = !r.online || (controller.tried && !controller.answered);
    final waitingFirstQuery = !controller.tried && controller.queries && controller.misses == 0 && !r.online && withPingLine;
    final shownHumans = f.bots == 0 && !hasClassifiedNonHumans && listedHumans > r.humans ? listedHumans : r.humans;
    final filteredHumans = (!hasClassifiedNonHumans && !f.playersExcludeBots && f.bots > 0)
        ? math.max(0, listedHumans - f.bots)
        : listedHumans;
    final playersHead = useRconPlayers
        ? '${activeRcon.players.length} (RCON)'
        : serverOffline
        ? ''
        : <String>[
            if (r.asked)
              roster.hidden > 0
                  ? (f.bots > 0
                      ? tr('$filteredHumans + ${counted(f.bots, 'bot')}')
                      : '$filteredHumans')
                  : (f.bots > 0
                      ? tr('${r.humans} + ${counted(f.bots, 'bot')}')
                      : '$shownHumans'),
            if (roster.hidden > 0) tr('${roster.hidden} fake hidden'),
            if (connecting.isNotEmpty) tr(connecting.replaceAll(RegExp(r' (are|is) connecting'), ' connecting')),
          ].join(', ');
    final gameKey = d?.key ?? '';
    Widget? teamSubWidget(TextStyle st, Color col) {
      final counts = <String, int>{};
      for (final p in cells) {
        if (p.team.isNotEmpty) {
          counts[p.team] = (counts[p.team] ?? 0) + 1;
        }
      }
      if (counts.length < 2) {
        return null;
      }
      final hasFlag = counts.keys.any((name) => bf2TeamFlagCode(gameKey, name).isNotEmpty);
      if (!hasFlag) {
        return null;
      }
      final sorted = counts.entries.toList()..sort((a, b) => a.value != b.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
      final spans = <InlineSpan>[];
      if (playersHead.isNotEmpty) {
        spans.add(TextSpan(text: '$playersHead   '));
      }
      void addFlag(String team, {bool before = true}) {
        final code = bf2TeamFlagCode(gameKey, team);
        if (code.isEmpty) {
          return;
        }
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(left: before ? 0 : 4, right: before ? 4 : 0),
              child: CountryFlag(
                key: ValueKey<String>('team-flag:$code'),
                code: code,
                width: 15,
                height: 10,
                collapseWhenMissing: true,
              ),
            ),
          ),
        );
      }

      if (sorted.length == 2) {
        addFlag(sorted[0].key, before: true);
        spans.add(TextSpan(text: '${trTeam(sorted[0].key)} ${sorted[0].value} : ${sorted[1].value} ${trTeam(sorted[1].key)}'));
        addFlag(sorted[1].key, before: false);
      } else {
        var first = true;
        for (final e in sorted.take(4)) {
          if (!first) {
            spans.add(const TextSpan(text: ', '));
          }
          first = false;
          addFlag(e.key, before: true);
          spans.add(TextSpan(text: '${trTeam(e.key)} ${e.value}'));
        }
      }
      return Text.rich(
        TextSpan(style: st.copyWith(color: col), children: spans),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final showP = _ui.playersPanel, showC = _ui.cvarsPanel;
        final isCompact = WebLayoutScope.maybeOf(context)?.isCompact == true;
        if (isCompact && box.maxWidth < 860) {
          final hasRight = showP || showC;
          final infoW = hasRight ? math.min(250.0, math.max(180.0, box.maxWidth * 0.38)) : box.maxWidth;
          final compactKeyW = math.min(keyW, lx(76));
          final compactGraphW = math.max(80.0, infoW - m.px(24));
          final pings = shownPings(controller.model, r, compactGraphW, queries: controller.queries);
          final displayPings = controller.hasLivePing ? visiblePings(controller.livePings, compactGraphW) : pings;
          final playersActive = showP && (_compactTab == 0 || !showC);
          Widget tabBtn(String title, String sub, bool active, VoidCallback onTap, {required Key key, bool rawSub = false, Widget? subWidget}) =>
              Expanded(
                child: Interactive(
                  key: key,
                  onTap: onTap,
                  builder: (context, s) => Container(
                    height: m.px(28),
                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: s == Pointer.hover ? c.hover : null,
                      border: Border(
                        bottom: BorderSide(color: active ? c.indicator : c.separator, width: active ? 2 : 1),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Label(title, style: active ? t.bodyBold : t.body, color: active ? c.text : c.textSecondary, ellipsis: true),
                        if (subWidget != null) ...<Widget>[
                          SizedBox(width: m.px(5)),
                          Flexible(child: subWidget),
                        ] else if (sub.isNotEmpty) ...<Widget>[
                          SizedBox(width: m.px(5)),
                          Flexible(
                            child: Label(sub, style: t.secondary, color: c.textMuted, ellipsis: true, raw: rawSub),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
          final playersWidget = BandTable(
            key: const ValueKey<String>('table:players'),
            id: 'players',
            ui: _ui,
            columns: useRconPlayers
                ? <BandColumn>[
                    BandColumn('Name', lx(140), fitMax: lx(240)),
                    BandColumn('ID', lx(120)),
                    BandColumn('Ping', lx(44), right: true),
                  ]
                : noPlayerProto
                ? <BandColumn>[BandColumn('Name', lx(140), fill: true)]
                : <BandColumn>[
                    BandColumn(
                      'Name',
                      lx(140),
                      fitMax: lx(240),
                      fill: !withScore && !withTeam && !withDeaths && !withTime && !withPing,
                    ),
                    if (withTeam) BandColumn('Team', lx(54)),
                    if (withScore) BandColumn('Score', lx(52), right: true, sorted: true),
                    if (withDeaths) BandColumn('Deaths', lx(50), right: true),
                    if (withTime) BandColumn('Time', lx(68), right: true, tip: timeTip),
                    if (withPing) BandColumn('Ping', lx(44), fitMax: lx(74), right: true),
                  ],
            rows: useRconPlayers
                ? <List<(String, bool, bool)>>[
                    for (final rp in activeRcon.players)
                      <(String, bool, bool)>[(rp.name, false, caretCodes), (rp.id, false, false), (rp.ping, false, false)],
                  ]
                : <List<(String, bool, bool)>>[
                    for (final p in cells)
                      () {
                        final dimRow = p.kind != PlayerKind.human;
                        final shownName = dimRow && caretCodes ? Q3Text.plain(p.name) : p.name;
                        return <(String, bool, bool)>[
                          (shownName, p.unnamed || dimRow, !p.unnamed && !dimRow && caretCodes),
                          if (withTeam) (p.team, dimRow, false),
                          if (withScore) (p.score, dimRow, false),
                          if (withDeaths) (p.deaths, dimRow, false),
                          if (withTime) (p.time, p.estimated || dimRow, false),
                          if (withPing) (p.ping, dimRow, false),
                        ];
                      }(),
                  ],
            hint: !useRconPlayers && players.isEmpty ? controller.playersHint(f.players) : null,
            copyRow: playerRowText,
            rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
            onPanelMenu: _panelMenu,
          );
          final compactCvarsW = math.max(0.0, box.maxWidth - infoW - m.px(14) - 2 * BandWell.insetOf(context));
          final cvarsWidget = BandTable(
            key: const ValueKey<String>('table:cvars'),
            id: 'cvars',
            ui: _ui,
            columns: <BandColumn>[
              BandColumn('Name', math.max(lx(110), (compactCvarsW * 0.60).floorToDouble())),
              BandColumn('Value', lx(60), fitMax: lx(360), fill: true),
            ],
            rows: cvarTableRows,
            hint: cvars.isEmpty ? controller.cvarsHint() : null,
            copyRow: cvarRowText,
            extraRowMenu: activeRcon == null
                ? null
                : (selectedRows) {
                    final one = selectedRows.length == 1 ? selectedRows.first : null;
                    final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]);
                    return <MenuEntry>[
                      MenuEntry(
                        'Change value...',
                        key: const ValueKey<String>('band-menu:cvars:Change value...'),
                        enabled: editable && !activeRcon.busy,
                        onTap: !editable ? null : () => _editCvar(activeRcon, one[0], one[1]),
                      ),
                    ];
                  },
            rowMenu: const <(String, String Function(List<String>))>[
              ('Copy name', playerName),
              ('Copy value', cvarValue),
              ('Copy name and value', cvarRowText),
            ],
            onPanelMenu: _panelMenu,
          );
          final infoWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (widget.header != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(m.px(4), m.px(6), m.px(6), m.px(4)),
                  child: widget.header!,
                )
              else
                SizedBox(height: m.px(8)),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: m.px(10)),
                  child: InfoText(
                    key: const ValueKey<String>('details:info'),
                    resetToken: r.key,
                    child: ScrollLane(
                      builder: (context, ctl) => SingleChildScrollView(
                        controller: ctl,
                        physics: const ClampingScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SizedBox(
                              height: lx(24),
                              child: BandTitle(name: r.row.name, caretCodes: caretCodes),
                            ),
                            if (withPingLine) ...<Widget>[
                              BandGraph(pings: displayPings, width: compactGraphW, height: m.heightPingGraphBand),
                              SizedBox(height: lx(4)),
                              Row(
                                children: <Widget>[
                                  Label('Ping:', style: t.list, color: c.textMuted),
                                  SizedBox(width: lx(4)),
                                  Flexible(
                                    child: Label(
                                      waitingFirstQuery ? '' : (serverOffline ? 'no answer' : pingLine(displayPings)),
                                      key: const ValueKey<String>('details:ping'),
                                      style: t.list,
                                      color: serverOffline ? c.textMuted : c.textSecondary,
                                      ellipsis: true,
                                      raw: waitingFirstQuery || !serverOffline,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: lx(6)),
                            ],
                            for (final (k, v) in rows)
                              ConstrainedBox(
                                constraints: BoxConstraints(minHeight: m.rowInfo),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    SizedBox(
                                      width: compactKeyW,
                                      child: PText(
                                        k,
                                        textAlign: TextAlign.right,
                                        maxLines: 1,
                                        style: t.list.copyWith(color: c.textMuted),
                                      ),
                                    ),
                                    SizedBox(width: lx(6)),
                                    Expanded(child: v),
                                  ],
                                ),
                              ),
                            if (!controller.queries && !wardogs) ...<Widget>[
                              if (rows.isNotEmpty)
                                Container(
                                  margin: EdgeInsets.only(top: lx(6), bottom: lx(6)),
                                  height: 1,
                                  color: c.separator,
                                ),
                              DesktopQueryHint(
                                key: const ValueKey<String>('details:snapshot-hint'),
                                text: snapshotDetailsDesktopNote,
                                align: TextAlign.left,
                                ground: c.sidebar,
                                style: t.secondary.copyWith(color: c.kit != null ? c.text : c.textMuted),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.onJoin != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(m.px(10), m.px(4), m.px(8), m.px(8)),
                  child: SizedBox(
                    height: m.px(22),
                    child: FitFirst(
                      key: ValueKey<Object>((controller.model.isWardogsRow(r), hasDirectEndpoint(r), Lang.changes.value)),
                      wide: quickActions(r, m, starOnly: false),
                      narrow: _FitNarrowActions(
                        maxWidth: math.max(0.0, infoW - m.px(18)),
                        first: quickActions(r, m, starOnly: true),
                        second: quickActions(r, m, starOnly: true, shortCopy: true),
                        third: quickActions(r, m, starOnly: true, copyWordOnly: true),
                      ),
                    ),
                  ),
                ),
            ],
          );
          return Row(
            key: const ValueKey<String>('details:two-pane'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (hasRight) SizedBox(width: infoW, child: infoWidget) else Expanded(child: infoWidget),
              if (hasRight) ...<Widget>[
                SizedBox(width: 1, child: ColoredBox(color: c.separator)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (showP)
                            tabBtn(
                              'Players',
                              <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   '),
                              playersActive,
                              () => setState(() => _compactTab = 0),
                              key: const ValueKey<String>('details:compact-tab-players'),
                              rawSub: true,
                              subWidget: teamSubWidget(t.secondary, c.textMuted),
                            ),
                          if (showC)
                            tabBtn(
                              'Cvars',
                              cvarsSub,
                              !playersActive,
                              () => setState(() => _compactTab = 1),
                              key: const ValueKey<String>('details:compact-tab-cvars'),
                              rawSub: true,
                            ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(m.px(6), m.px(4), m.px(8), m.px(8)),
                          child: Stack(
                            children: <Widget>[
                              const Positioned.fill(child: BandWell()),
                              Positioned.fill(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(horizontal: BandWell.insetOf(context), vertical: 1),
                                  child: playersActive ? playersWidget : cvarsWidget,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        }
        final gap = lx(18);
        final w = box.maxWidth - m.px(12) - m.px(8);
        final infoMin = (m.sizeBandInfoMin * ls).roundToDouble();
        final playersMin = (m.sizeBandPlayersMin * ls).roundToDouble();
        final cvarsMin = (m.sizeBandCvarsMin * ls).roundToDouble();
        final mapPreviewMin = lx(200);
        final mapPreviewDesign = lx(212);
        final previewGame = (d != null && d.key.isNotEmpty) ? d.key : f.game;
        final mapSupported = hostHasGames && _ui.mapPreviewPanel && f.map.isNotEmpty && MapPreviewLoader.supportsGame(previewGame);
        final previewImg = mapSupported ? _previewImage : null;
        final wantMapSlot = mapSupported && (previewImg != null || _previewLoading);
        final probeCols = mapSupported && !wantMapSlot
            ? bandColumns(
                w,
                players: showP,
                cvars: showC,
                mapPreview: true,
                info: _dragInfo ?? _ui.bandColumns['info'],
                playersW: _dragPlayers ?? _ui.bandColumns['players'],
                cvarsW: _dragCvars ?? _ui.bandColumns['cvars'],
                gap: gap,
                infoDesign: lx(316),
                playersDesign: lx(300),
                infoMin: infoMin,
                playersMin: playersMin,
                cvarsMin: cvarsMin,
                mapPreviewMin: mapPreviewMin,
                mapPreviewDesign: mapPreviewDesign,
                infoMax: bandGraphWidth(double.infinity),
              )
            : null;
        final cols = bandColumns(
          w,
          players: showP,
          cvars: showC,
          mapPreview: wantMapSlot,
          info: _dragInfo ?? _ui.bandColumns['info'],
          playersW: _dragPlayers ?? _ui.bandColumns['players'],
          cvarsW: _dragCvars ?? _ui.bandColumns['cvars'],
          gap: gap,
          infoDesign: lx(316),
          playersDesign: lx(300),
          infoMin: infoMin,
          playersMin: playersMin,
          cvarsMin: cvarsMin,
          mapPreviewMin: mapPreviewMin,
          mapPreviewDesign: mapPreviewDesign,
          // not wider than its graph (06 S10, 360 at most) unless dragged; no empty gap beside it
          infoMax: bandGraphWidth(double.infinity),
        );
        final canFitMap = mapSupported && (wantMapSlot ? cols.mapPreview > 2 : (probeCols?.mapPreview ?? 0) > 2);
        _scheduleMapPreviewSync(previewGame, f.map, sky: f.raw?['wardogs_sky'] ?? '', canFit: canFitMap);
        final activePlayersMin = cols.mapPreview > 0 ? math.min(playersMin, lx(200)) : playersMin;
        final activeCvarsMin = cols.mapPreview > 0 ? math.min(cvarsMin, lx(180)) : cvarsMin;
        final activeParts = 1 + (showP ? 1 : 0) + (showC ? 1 : 0) + (cols.mapPreview > 0 ? 1 : 0);
        final activeAvail = w - gap * (activeParts - 1);
        final activeMapMin = cols.mapPreview > 0 ? mapPreviewMin : 0.0;
        final maxDragInfo = math.max(
          infoMin,
          activeAvail - (showP ? activePlayersMin : 0.0) - (showC ? activeCvarsMin : 0.0) - activeMapMin,
        );
        final maxDragPlayers = math.max(
          activePlayersMin,
          activeAvail - infoMin - (showC ? activeCvarsMin : 0.0) - activeMapMin,
        );
        final maxDragCvars = math.max(
          activeCvarsMin,
          activeAvail - infoMin - (showP ? activePlayersMin : 0.0) - activeMapMin,
        );
        final graphW = bandGraphWidth(cols.info);
        final pings = shownPings(controller.model, r, cols.info, queries: controller.queries);
        final displayPings = controller.hasLivePing ? visiblePings(controller.livePings, graphW) : pings;
        final x0 = m.px(12);
        final px = x0 + cols.info + gap;
        final cx = (showP ? px + cols.players + gap : px);
        final mx = showC ? cx + cols.cvars + gap : (showP ? px + cols.players + gap : px);
        final tableTop = m.px(32);
        final actionsH = m.px(34);
        final tableH = math.max(0.0, box.maxHeight - tableTop - m.px(36));
        Widget grip(double x, ValueChanged<double> drag, VoidCallback end) => Positioned(
          left: x - m.px(9) - 3,
          top: 3,
          bottom: 0,
          child: ColumnGrip(onDrag: drag, onEnd: end),
        );
        Widget panelHead(String title, String sub, double left, double width, {bool rawSub = false, Widget? subWidget}) => Positioned(
          left: left,
          top: m.px(7),
          width: width,
          height: m.px(20),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 13 S34a: in a panel squeezed by the text step the title ends with "..."
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.max(0.0, width - m.px(6))),
                  child: Label(title, style: t.bodyBold, color: c.text, ellipsis: true),
                ),
                SizedBox(width: math.min(m.px(6), math.max(0.0, width))),
                Flexible(
                  child: Padding(
                    padding: EdgeInsets.only(top: m.px(1)),
                    child: subWidget ?? Label(sub, style: t.secondary, color: c.textMuted, ellipsis: true, raw: rawSub),
                  ),
                ),
              ],
            ),
          ),
        );
        final mapInfo = wantMapSlot && cols.mapPreview > 2 && isL4d2GameName(previewGame) ? l4d2MapInfo(f.map) : null;
        final mapInnerW = math.max(0.0, cols.mapPreview - 2);
        final mapWellH = wantMapSlot && cols.mapPreview > 2 ? tableH : 0.0;
        final infoTop = m.px(30);
        final infoBottom = widget.onJoin == null ? m.px(4) : actionsH;
        final rawInfoH = math.max(0.0, box.maxHeight - infoTop - infoBottom);
        final bandGraphH = math.max(28.0, m.heightPingGraphBand - m.px(8));
        final compactInfoRowH = math.max(m.rowList, m.rowInfo - m.px(2));
        return Stack(
          children: <Widget>[
            if (widget.header != null)
              Positioned(left: m.px(4), top: m.px(6), width: cols.info + m.px(8), child: widget.header!),
            // Info column: name link, ping graph, ping line, label and value rows; scrolls when the band is low.
            Positioned(
              left: x0,
              top: infoTop,
              width: cols.info,
              height: rawInfoH,
              child: InfoText(
                key: const ValueKey<String>('details:info'),
                resetToken: r.key,
                child: ScrollLane(
                  builder: (context, ctl) => SingleChildScrollView(
                    controller: ctl,
                    physics: const ClampingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(
                          height: lx(22),
                          child: Container(
                            alignment: Alignment.topLeft,
                            padding: EdgeInsets.only(top: m.px(1)),
                            // 06 S0: title style, no underline, one line with "...", the full name as tooltip
                            child: BandTitle(name: r.row.name, caretCodes: caretCodes),
                          ),
                        ),
                        if (withPingLine) ...<Widget>[
                          // S10: 3 px pitch, one bar a second, at most 360 px, left aligned under the name
                          BandGraph(pings: displayPings, width: graphW, height: bandGraphH),
                          SizedBox(height: lx(4)),
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: m.rowInfo),
                            child: Row(
                              children: <Widget>[
                                Label('Ping:', style: t.list, color: c.textMuted),
                                SizedBox(width: lx(5)),
                                Flexible(
                                  child: Label(
                                    waitingFirstQuery ? '' : (serverOffline ? 'no answer' : pingLine(displayPings)),
                                    key: const ValueKey<String>('details:ping'),
                                    style: t.list,
                                    color: serverOffline ? c.textMuted : c.textSecondary,
                                    ellipsis: true,
                                    raw: waitingFirstQuery || !serverOffline,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: lx(4)),
                        ],
                        for (final (k, v) in rows)
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: compactInfoRowH),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: keyW,
                                  child: Padding(
                                    padding: EdgeInsets.only(top: m.px(1)),
                                    child: PText(
                                      k,
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      style: t.list.copyWith(color: c.textMuted),
                                    ),
                                  ),
                                ),
                                SizedBox(width: lx(8)),
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(top: m.px(1)),
                                    child: v,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (!controller.queries && !wardogs) ...<Widget>[
                          if (rows.isNotEmpty)
                            Container(
                              margin: EdgeInsets.only(top: lx(6), bottom: lx(6)),
                              height: 1,
                              color: c.separator,
                            ),
                          DesktopQueryHint(
                            key: const ValueKey<String>('details:snapshot-hint'),
                            text: snapshotDetailsDesktopNote,
                            align: TextAlign.left,
                            ground: c.sidebar,
                            style: t.secondary.copyWith(color: c.kit != null ? c.text : c.textMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 06 S12: quick actions at the foot of the info column
            if (widget.onJoin != null)
              Positioned(
                left: x0,
                width: cols.info,
                bottom: m.px(8),
                height: m.px(22),
                // 06 S12a: where the names do not fit, fall back to star-only Favorite and shorter Copy IP labels
                child: FitFirst(
                  // another name on the copy button measures again
                  key: ValueKey<Object>((controller.model.isWardogsRow(r), hasDirectEndpoint(r), Lang.changes.value)),
                  wide: quickActions(r, m, starOnly: false),
                  narrow: _FitNarrowActions(
                    maxWidth: cols.info,
                    first: quickActions(r, m, starOnly: true),
                    second: quickActions(r, m, starOnly: true, shortCopy: true),
                    third: quickActions(r, m, starOnly: true, copyWordOnly: true),
                  ),
                ),
              ),
            if (showP && cols.players > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead(
                'Players',
                <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   '),
                px,
                cols.players,
                rawSub: true,
                subWidget: teamSubWidget(t.secondary, c.textMuted),
              ),
              // the table sits in a sunken well with the list background
              Positioned(left: px, top: tableTop, width: cols.players, height: tableH, child: const BandWell()),
              Positioned(
                left: px + BandWell.insetOf(context),
                top: tableTop + 1,
                width: cols.players - 2 * BandWell.insetOf(context),
                height: math.max(0.0, tableH - 2),
                child: BandTable(
                  key: const ValueKey<String>('table:players'),
                  id: 'players',
                  ui: _ui,
                  columns: useRconPlayers
                      ? <BandColumn>[
                          BandColumn('Name', lx(140), fitMax: lx(240)),
                          BandColumn('ID', lx(140)),
                          BandColumn('Ping', lx(44), right: true),
                        ]
                      : noPlayerProto
                      ? <BandColumn>[BandColumn('Name', lx(160), fill: true)]
                      : <BandColumn>[
                          BandColumn(
                            'Name',
                            lx(160),
                            fitMax: lx(260),
                            fill: !withScore && !withTeam && !withDeaths && !withTime && !withPing,
                          ),
                          if (withTeam) BandColumn('Team', lx(58)),
                          if (withScore) BandColumn('Score', lx(56), right: true, sorted: true),
                          if (withDeaths) BandColumn('Deaths', lx(54), right: true),
                          if (withTime) BandColumn('Time', lx(74), right: true, tip: timeTip),
                          if (withPing) BandColumn('Ping', lx(46), fitMax: lx(74), right: true),
                        ],
                  rows: useRconPlayers
                      ? <List<(String, bool, bool)>>[
                          for (final rp in activeRcon.players)
                            <(String, bool, bool)>[
                              (rp.name, false, caretCodes),
                              (rp.id, false, false),
                              (rp.ping, false, false),
                            ],
                        ]
                      : <List<(String, bool, bool)>>[
                          for (final p in cells)
                            () {
                              final dimRow = p.kind != PlayerKind.human;
                              final shownName = dimRow && caretCodes ? Q3Text.plain(p.name) : p.name;
                              return <(String, bool, bool)>[
                                (shownName, p.unnamed || dimRow, !p.unnamed && !dimRow && caretCodes),
                                if (withTeam) (p.team, dimRow, false),
                                if (withScore) (p.score, dimRow, false),
                                if (withDeaths) (p.deaths, dimRow, false),
                                if (withTime) (p.time, p.estimated || dimRow, false),
                                if (withPing) (p.ping, dimRow, false),
                              ];
                            }(),
                        ],
                  hint: !useRconPlayers && players.isEmpty ? controller.playersHint(f.players) : null,
                  copyRow: playerRowText,
                  rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
                  onPanelMenu: _panelMenu,
                ),
              ),
            ],
            if (showC && cols.cvars > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead('Cvars', cvarsSub, cx, cols.cvars, rawSub: true),
              // the table sits in a sunken well with the list background
              Positioned(left: cx, top: tableTop, width: cols.cvars, height: tableH, child: const BandWell()),
              Positioned(
                left: cx + BandWell.insetOf(context),
                top: tableTop + 1,
                width: cols.cvars - 2 * BandWell.insetOf(context),
                height: math.max(0.0, tableH - 2),
                child: BandTable(
                  key: const ValueKey<String>('table:cvars'),
                  id: 'cvars',
                  ui: _ui,
                  columns: <BandColumn>[
                    BandColumn(
                      'Name',
                      math.max(lx(96), ((cols.cvars - 2 * BandWell.insetOf(context)) * 0.62).floorToDouble()),
                    ),
                    BandColumn('Value', lx(60), fitMax: lx(420), fill: true),
                  ],
                  rows: cvarTableRows,
                  // S9: one centred dim line in the band
                  hint: cvars.isEmpty ? controller.cvarsHint() : null,
                  copyRow: cvarRowText,
                  extraRowMenu: activeRcon == null
                      ? null
                      : (selectedRows) {
                          final one = selectedRows.length == 1 ? selectedRows.first : null;
                          final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]);
                          return <MenuEntry>[
                            MenuEntry(
                              'Change value...',
                              key: const ValueKey<String>('band-menu:cvars:Change value...'),
                              enabled: editable && !activeRcon.busy,
                              onTap: !editable ? null : () => _editCvar(activeRcon, one[0], one[1]),
                            ),
                          ];
                        },
                  rowMenu: const <(String, String Function(List<String>))>[
                    ('Copy name', playerName),
                    ('Copy value', cvarValue),
                    ('Copy name and value', cvarRowText),
                  ],
                  onPanelMenu: _panelMenu,
                ),
              ),
            ],
            if (wantMapSlot && cols.mapPreview > 2) ...<Widget>[
              panelHead('Map', '', mx, cols.mapPreview),
              Positioned(
                left: mx,
                top: tableTop,
                width: cols.mapPreview,
                height: mapWellH,
                child: const BandWell(),
              ),
              Positioned(
                left: mx + 1,
                top: tableTop + 1,
                width: mapInnerW,
                height: math.max(0.0, mapWellH - 2),
                child: previewImg != null
                    ? MapPreviewPanel(
                        image: previewImg,
                        rawMap: f.map,
                        info: mapInfo,
                        onPanelMenu: _panelMenu,
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
                        child: const SizedBox.expand(),
                      ),
              ),
            ],
            if (showP)
              grip(px, (dx) {
                setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo));
              }, () {
                final clamped = (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo);
                _ui.setBandColumn('info', clamped);
                setState(() => _dragInfo = null);
              }),
            if (showC)
              grip(
                cx,
                showP
                    ? (dx) => setState(() => _dragPlayers = ((_dragPlayers ?? cols.players) + dx).clamp(activePlayersMin, maxDragPlayers))
                    : (dx) => setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo)),
                () {
                  if (showP) {
                    _ui.setBandColumn('players', (_dragPlayers ?? cols.players).clamp(activePlayersMin, maxDragPlayers));
                  } else {
                    _ui.setBandColumn('info', (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo));
                  }
                  setState(() => _dragPlayers = _dragInfo = null);
                },
              ),
            if (wantMapSlot && cols.mapPreview > 2)
              grip(
                mx,
                showC
                    ? (dx) => setState(() => _dragCvars = ((_dragCvars ?? cols.cvars) + dx).clamp(activeCvarsMin, maxDragCvars))
                    : showP
                    ? (dx) => setState(() => _dragPlayers = ((_dragPlayers ?? cols.players) + dx).clamp(activePlayersMin, maxDragPlayers))
                    : (dx) => setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo)),
                () {
                  if (showC) {
                    _ui.setBandColumn('cvars', (_dragCvars ?? cols.cvars).clamp(activeCvarsMin, maxDragCvars));
                  } else if (showP) {
                    _ui.setBandColumn('players', (_dragPlayers ?? cols.players).clamp(activePlayersMin, maxDragPlayers));
                  } else {
                    _ui.setBandColumn('info', (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo));
                  }
                  setState(() => _dragCvars = _dragPlayers = _dragInfo = null);
                },
              ),
          ],
        );
      },
    );
  }
}

/// A column of a band table: [width] 0 takes the rest.
class BandColumn {
  const BandColumn(this.title, this.width, {this.right = false, this.sorted = false, this.tip, this.fitMax, this.fill = false});
  final String title;

  /// Takes the width left in the panel unless dragged (Cvars Value).
  final bool fill;

  /// The width at start; with [fitMax] the least, grown to the longest text up to [fitMax] (06 S8, never stretched).
  final double width;
  final double? fitMax;
  final bool right;
  final bool sorted;
  final String? tip;
}

final RegExp _naturalRunsRx = RegExp(r'\d+|\D+');
final RegExp _startsWithDigitRx = RegExp(r'^\d');

/// Cells compared as a reader expects (06 S8b): runs of digits by their number, the rest without case; an empty cell
/// first.
int naturalCompare(String a, String b) {
  // two numbers (a score below zero too) by their value
  final an = double.tryParse(a.trim()), bn = double.tryParse(b.trim());
  if (an != null && bn != null) {
    return an.compareTo(bn);
  }
  final x = _naturalRunsRx.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final y = _naturalRunsRx.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    final pn = int.tryParse(p.length > 15 ? p.substring(0, 15) : p), qn = int.tryParse(q.length > 15 ? q.substring(0, 15) : q);
    final c = pn != null && qn != null && _startsWithDigitRx.hasMatch(p) && _startsWithDigitRx.hasMatch(q) ? pn.compareTo(qn) : p.compareTo(q);
    if (c != 0) {
      return c;
    }
  }
  return x.length.compareTo(y.length);
}

/// Players and Cvars tables (06 S0, S8): ListHeader 18 and list rows 17 like the server list; one left edge (x 0) for header
/// text, row text and underline; the last column flush right, ending 14 px before the edge (6 px gap, the 8 px scroll
/// track); no separator after the last column; only whole rows, the rest scrolls; a scroll bar only when rows overflow.
/// Right click on the header: the column menu; on an empty part: [onPanelMenu].
class BandTable extends StatefulWidget {
  const BandTable({
    super.key,
    required this.id,
    required this.ui,
    required this.columns,
    required this.rows,
    this.hint,
    this.copyRow,
    this.extraRowMenu,
    this.rowMenu = const [],
    this.onPanelMenu,
  });

  final String id;
  final UiSettings ui;
  final List<BandColumn> columns;

  /// Cells: text, dim, colour codes drawn.
  final List<List<(String, bool, bool)>> rows;
  final String? hint;

  /// Ctrl+C: the text of one row (cells without colour codes); the selected rows go one per line.
  final String Function(List<String> cells)? copyRow;

  /// Optional extra menu items prepended at the top of the row context menu (e.g. RCON inline CVAR editor).
  final List<MenuEntry> Function(List<List<String>> selectedRows)? extraRowMenu;

  /// Row menu (06 S8): label and the text of one row; on several selected rows each entry copies all, one per line.
  final List<(String, String Function(List<String> cells))> rowMenu;
  final ValueChanged<Offset>? onPanelMenu;

  @override
  State<BandTable> createState() => BandTableState();
}

class BandTableState extends State<BandTable> {
  /// 06 S8b: the column the rows are sorted by (a place in [BandTable.columns]; -1: the order given, the column marked
  /// sorted shows it) and its direction; a click on a title sorts by it, a second click turns the direction.
  int _sortCol = -1;
  bool _asc = true;

  /// The title of the sorted column: the columns of a table change with the server (Team, Deaths, Ping), so the place
  /// alone is not the column; a column that is no more there ends the sort.
  String _sortTitle = '';

  /// [_sortCol] kept on its column: the same title, else the order given.
  void _keepSort() {
    if (_sortCol < 0) {
      return;
    }
    final cols = widget.columns;
    if (_sortCol < cols.length && cols[_sortCol].title == _sortTitle) {
      return;
    }
    _sortCol = cols.indexWhere((c) => c.title == _sortTitle);
  }
  List<List<(String, bool, bool)>>? _sorted;
  Object? _sortedOf;
  (int, bool)? _sortedBy;

  /// The rows as shown: the given ones, or sorted by the chosen title.
  List<List<(String, bool, bool)>> get _rows {
    final given = widget.rows;
    _keepSort();
    if (_sortCol < 0) {
      return given;
    }
    if (_sorted != null && identical(_sortedOf, given) && _sortedBy == (_sortCol, _asc)) {
      return _sorted!;
    }
    final k = _sortCol;
    String cellOf(List<(String, bool, bool)> r) => k < r.length ? Q3Text.plain(r[k].$1) : '';
    final out = List<List<(String, bool, bool)>>.of(given);
    // a stable sort: rows of equal cells keep the order given
    final at = <List<(String, bool, bool)>, int>{for (var i = 0; i < given.length; i++) given[i]: i};
    out.sort((a, b) {
      final c = naturalCompare(cellOf(a), cellOf(b));
      return c != 0 ? (_asc ? c : -c) : at[a]!.compareTo(at[b]!);
    });
    _sorted = out;
    _sortedOf = given;
    _sortedBy = (_sortCol, _asc);
    return out;
  }

  /// The column a title shows as sorted.
  bool _isSorted(int col) {
    _keepSort();
    return _sortCol < 0 ? widget.columns[col].sorted : col == _sortCol;
  }

  /// A click on the title of [col]: sort by it, or turn the direction (06 S8b).
  void sortBy(int col) => setState(() {
    if (_sortCol == col) {
      _asc = !_asc;
    } else {
      _sortCol = col;
      _sortTitle = widget.columns[col].title;
      _asc = true;
    }
    _first = 0;
  });

  /// Where the header's last press went down (a click sorts, a drag on a column edge sizes).
  Offset? _headDown;
  /// Check runs: rows selected by their place, with or without the keyboard focus.
  void selectRows(Set<int> rows, {bool focus = false}) {
    final keys = _keys;
    setState(() {
      _sel
        ..clear()
        ..addAll([
          for (final i in rows)
            if (i >= 0 && i < keys.length) keys[i],
        ]);
    });
    if (focus) {
      _focus.requestFocus();
    }
  }

  /// Check runs: the row menu at [at] (global).
  void openRowMenu(Offset at) =>
      showMenuAt(context, at, <MenuEntry>[for (final (label, f) in widget.rowMenu) MenuEntry(label, onTap: () => _copy(f))], minWidth: 190);

  int _first = 0;

  /// Sideways offset when the columns are wider than the table (05 L25).
  double _x = 0;
  final Map<String, double> _drag = <String, double>{};

  /// Selected rows by their key (first cell, "#2" for a second of the same text), the anchor of Shift, the focus.
  final Set<String> _sel = <String>{};
  String? _anchor;

  /// The row the arrow keys go on from: the last one clicked or reached.
  String? _cursor;

  /// Whole rows shown by the last layout.
  int _fit = 0;
  late final FocusNode _focus = FocusNode(debugLabel: 'band ${widget.id}', onKeyEvent: _keyEvent)..addListener(_focusChanged);

  /// A right click a row or the header took (the panel menu takes only the rest).
  bool _taken = false;

  void _focusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<String> get _keys {
    final n = <String, int>{};
    return [
      for (final r in _rows)
        () {
          final k = r.isEmpty ? '' : r.first.$1;
          final c = (n[k] ?? 0) + 1;
          n[k] = c;
          return c == 1 ? k : '$k#$c';
        }(),
    ];
  }

  /// The cells of the selected rows in the order shown, colour codes taken out.
  List<List<String>> get _selected {
    final keys = _keys;
    return [
      for (var i = 0; i < _rows.length; i++)
        if (_sel.contains(keys[i])) [for (final c in _rows[i]) Q3Text.plain(c.$1)],
    ];
  }

  /// The raw cells of the selected rows preserving game colour codes (used by inline CVAR editing).
  List<List<String>> get _selectedRaw {
    final keys = _keys;
    return [
      for (var i = 0; i < _rows.length; i++)
        if (_sel.contains(keys[i])) [for (final c in _rows[i]) c.$1],
    ];
  }

  void _copy(String Function(List<String> cells) f) {
    final rows = _selected;
    if (rows.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: rows.map(f).join(String.fromCharCodes(const [13, 10])))));
    }
  }

  /// Ctrl+C copies, Ctrl+A selects all, Up and Down move the selection; with Shift they stretch it from the anchor.
  KeyEventResult _keyEvent(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (commandPressed) {
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyC && widget.copyRow != null) {
        _copy(widget.copyRow!);
        return KeyEventResult.handled;
      }
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyA) {
        setState(() => _sel.addAll(_keys));
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      _step(k == LogicalKeyboardKey.arrowDown ? 1 : -1, stretch: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The selection one row further; the row it reaches comes into view.
  void _step(int by, {required bool stretch}) {
    final keys = _keys;
    if (keys.isEmpty) {
      return;
    }
    final from = _cursor == null ? -1 : keys.indexOf(_cursor!);
    final to = from < 0 ? (by > 0 ? 0 : keys.length - 1) : (from + by).clamp(0, keys.length - 1);
    final anchor = _anchor == null ? -1 : keys.indexOf(_anchor!);
    setState(() {
      _sel.clear();
      if (stretch && anchor >= 0) {
        _sel.addAll(keys.sublist(math.min(anchor, to), math.max(anchor, to) + 1));
      } else {
        _sel.add(keys[to]);
        _anchor = keys[to];
      }
      _cursor = keys[to];
      if (to < _first) {
        _first = to;
      } else if (_fit > 0 && to >= _first + _fit) {
        _first = to - _fit + 1;
      }
    });
  }

  /// Click, Ctrl+click, Shift+click (as the server list, L31); a right click outside the selection selects that row alone.
  void _press(int i, PointerDownEvent e) {
    final right = e.buttons == kSecondaryMouseButton;
    _taken = right;
    _focus.requestFocus();
    final keys = _keys;
    if (i < 0 || i >= keys.length) {
      return;
    }
    final k = keys[i];
    setState(() {
      _cursor = k;
      if (right) {
        if (!_sel.contains(k)) {
          _sel
            ..clear()
            ..add(k);
          _anchor = k;
        }
      } else if (HardwareKeyboard.instance.isShiftPressed && _anchor != null && keys.contains(_anchor)) {
        final a = keys.indexOf(_anchor!);
        _sel
          ..clear()
          ..addAll(keys.sublist(math.min(a, i), math.max(a, i) + 1));
      } else if (commandPressed) {
        _sel.contains(k) ? _sel.remove(k) : _sel.add(k);
        _anchor = k;
      } else {
        _sel
          ..clear()
          ..add(k);
        _anchor = k;
      }
    });
    if (right && (widget.rowMenu.isNotEmpty || widget.extraRowMenu != null)) {
      final extra = widget.extraRowMenu?.call(_selectedRaw) ?? const <MenuEntry>[];
      showMenuAt(context, e.position, <MenuEntry>[
        ...extra,
        if (extra.isNotEmpty && widget.rowMenu.isNotEmpty) const MenuEntry.separator(),
        for (final (label, f) in widget.rowMenu) MenuEntry(label, key: ValueKey<String>('band-menu:${widget.id}:$label'), onTap: () => _copy(f)),
      ], minWidth: 190);
    }
  }

  String _key(String col) => '${widget.id}.$col';

  /// Shown columns with their widths; the rest column takes what the others leave, the last one gives up 14 px.
  /// 06 S8: every column keeps its own width (dragged, kept, or its start width; a fitting column grows to
  /// its longest text up to its cap); extra width stays empty after the last column. Only when the columns do not fit the
  /// last one ends flush before the scroll lane ([reserve], 05 L34) and the fitting column gives way.
  List<(int, BandColumn, double)> _layout(
    double w,
    TextStyle body,
    TextStyle headBold,
    TextStyle? headKitStyle,
    double pad,
    double edge,
    double sortPad,
    double reserve,
  ) {
    final shown = <(int, BandColumn)>[
      for (var i = 0; i < widget.columns.length; i++)
        if (i == 0 || !widget.ui.hiddenTableColumns.contains(_key(widget.columns[i].title))) (i, widget.columns[i]),
    ];
    final lastPad = reserve > 0 ? math.max(edge, pad) : edge;
    final widths = <double>[];
    for (var idx = 0; idx < shown.length; idx++) {
      final (i, col) = shown[idx];
      final kept = _drag[col.title] ?? widget.ui.tableColumns[_key(col.title)];
      if (kept != null) {
        widths.add(kept);
        continue;
      }
      final sorted = _isSorted(i);
      final hStyle = headKitStyle ?? (sorted ? headBold : body);
      final pl = idx == 0 ? edge : pad;
      final pr = sorted ? sortPad : (idx == shown.length - 1 ? lastPad : pad);
      final headMin = (_textWidth(tr(col.title), hStyle) + pl + pr + 1).ceilToDouble();
      if (col.fitMax != null) {
        final longest = _longestWidth(i, body);
        final minW = math.max(col.width, headMin);
        widths.add((longest + 2 * pad).ceilToDouble().clamp(minW, math.max(minW, col.fitMax!)));
      } else {
        widths.add(math.max(col.width, headMin));
      }
    }
    // too wide: the fitting column (names, values; they end with an ellipsis) gives way down to 40 px; what is still too
    // wide scrolls sideways (05 L25)
    final aw = w - reserve;
    final used = widths.fold<double>(0, (a, b) => a + b);
    final fill = shown.indexWhere((x) => x.$2.fill && (_drag[x.$2.title] ?? widget.ui.tableColumns[_key(x.$2.title)]) == null);
    if (fill >= 0 && used < aw) {
      widths[fill] += (aw - used).floorToDouble();
    }
    final fit = shown.indexWhere((x) => x.$2.fitMax != null);
    if (used > aw && fit >= 0) {
      final fixedSum = used - widths[fit];
      final minFit = math.max(56.0, math.min(110.0, aw - fixedSum));
      widths[fit] = math.max(minFit, widths[fit] - (used - aw));
    }
    return [for (var i = 0; i < shown.length; i++) (shown[i].$1, shown[i].$2, widths[i])];
  }

  final Map<(String, TextStyle, bool), double> _measured = <(String, TextStyle, bool), double>{};
  final Map<int, ({Object rowsRef, TextStyle style, bool smooth, double width})> _fitLongestCache =
      <int, ({Object rowsRef, TextStyle style, bool smooth, double width})>{};

  double _longestWidth(int colIndex, TextStyle body) {
    final rows = _rows;
    final smooth = PixelFont.smooth;
    final hit = _fitLongestCache[colIndex];
    if (hit != null && identical(hit.rowsRef, rows) && hit.style == body && hit.smooth == smooth) {
      return hit.width;
    }
    var longest = 0.0;
    final limit = math.min(rows.length, 300);
    for (var ri = 0; ri < limit; ri++) {
      final r = rows[ri];
      if (colIndex < r.length) {
        longest = math.max(longest, _textWidth(Q3Text.plain(r[colIndex].$1), body));
      }
    }
    _fitLongestCache[colIndex] = (rowsRef: rows, style: body, smooth: smooth, width: longest);
    return longest;
  }

  double _textWidth(String s, TextStyle style) {
    final smooth = PixelFont.smooth;
    final key = (s, style, smooth);
    final hit = _measured[key];
    if (hit != null) {
      return hit;
    }
    if (_measured.length >= 4096) {
      _measured.clear();
    }
    final tp = TextPainter(
      text: TextSpan(text: s, style: PixelFont.resolve(style)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final x = tp.width;
    tp.dispose();
    return _measured[key] = x;
  }

  /// Check runs: the column menu at [at] (global).
  void openColumnMenu(Offset at) => _columnMenu(at);

  void _columnMenu(Offset at) {
    final ui = widget.ui;
    showMenuAt(context, at, <MenuEntry>[
      for (var i = 0; i < widget.columns.length; i++)
        MenuEntry(
          widget.columns[i].title,
          key: ValueKey<String>('column:${widget.id}:${widget.columns[i].title}'),
          checked: i == 0 || !ui.hiddenTableColumns.contains(_key(widget.columns[i].title)),
          enabled: i != 0,
          onTap: () => ui.setTableColumnShown(_key(widget.columns[i].title), ui.hiddenTableColumns.contains(_key(widget.columns[i].title))),
        ),
      const MenuEntry.separator(),
      MenuEntry(
        'Reset column width',
        key: ValueKey<String>('column:${widget.id}:reset'),
        enabled: ui.tableColumns.keys.any((k) => k.startsWith('${widget.id}.')),
        onTap: () => ui.resetTableColumns(widget.id),
      ),
    ], minWidth: 190);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final rowH = m.rowList;
        // the fitting column gives way to the width left of a row lane first
        final l0 = scrollLaneOf(context);
        final kit = c.kit;
        final headKit = kit?.pick('ListHeader', const <String, String>{'State': 'Rest'})?.text(c, 'Label');
        final headKitStyle = headKit != null ? kitTextStyle(context, headKit, t.list) : null;
        final edge = kit != null ? BandWell.inset : 0.0;
        final rowsFit = math.max(0, ((box.maxHeight - m.rowHeader) / rowH).floor());
        final cols = _layout(
          w,
          t.list,
          t.listBold,
          headKitStyle,
          m.spaceCellPad,
          edge,
          m.px(20),
          _rows.length > rowsFit ? l0 : 0,
        );
        final total = cols.fold<double>(0, (a, b) => a + b.$3);
        // 05 L34 / L25: each bar has its own lane while its side overflows: rows at the right, columns at the bottom
        var hLane = total > w ? l0 : 0.0;
        var fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
        var maxFirst = math.max(0, _rows.length - fit);
        final lane = maxFirst > 0 ? l0 : 0.0;
        if (hLane == 0 && total > w - lane) {
          hLane = l0;
          fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
          maxFirst = math.max(0, _rows.length - fit);
        }
        final viewW = math.max(0.0, w - lane);
        final aw = math.min(total, viewW);
        final maxX = math.max(0.0, total - viewW);
        _x = _x.clamp(0.0, maxX);
        _first = _first.clamp(0, maxFirst);
        _fit = fit;
        final count = math.min(fit, _rows.length - _first);
        Widget cell(int k, String s, bool head, {bool dim = false, bool bold = false, bool codes = false, bool sel = false}) {
          final rc = sel && strongSelection(c) ? onStrongSelection(c) : c;
          final col = cols[k].$2;
          final first = k == 0, last = k == cols.length - 1;
          final style = head ? (headKitStyle ?? (bold ? t.listBold : t.list)) : t.list;
          final color = head
              ? (headKitStyle != null ? (style.color ?? rc.text) : (bold ? rc.text : rc.textSecondary))
              : (dim ? rc.textMuted : (first ? rc.text : rc.textSecondary));
          // a kit skin: the well's room moves into the first and last cells (BandWell.insetOf)
          final lastPad = lane > 0 ? math.max(edge, m.spaceCellPad) : edge;
          final pl = first ? edge : m.spaceCellPad;
          final pr = last ? (_isSorted(cols[k].$1) && head ? m.px(20) : lastPad) : (_isSorted(cols[k].$1) && head ? m.px(20) : m.spaceCellPad);
          Widget text = head || !codes
              ? Label(s, style: style, color: color, align: col.right ? TextAlign.right : TextAlign.left, raw: !head, ellipsis: true)
              : ServerName(s, style: t.list, color: color, red: rc.q3red, tidy: true, ellipsis: true);
          if (head && col.tip != null) {
            text = HoverTip(message: () => col.tip, child: text);
          }
          return SizedBox(
            width: cols[k].$3,
            height: head ? m.rowHeader : rowH,
            child: Padding(
              padding: EdgeInsets.only(left: pl, right: pr),
              child: Align(
                alignment: col.right ? Alignment.centerRight : Alignment.centerLeft,
                child: ClipRect(child: text),
              ),
            ),
          );
        }

        final header = Listener(
          key: ValueKey<String>('header:${widget.id}'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton) {
              _taken = true;
              _columnMenu(e.position);
            } else if (e.buttons == kPrimaryMouseButton) {
              _headDown = e.localPosition;
            }
          },
          // a click on a title sorts by its column (06 S8b, as the server list's titles); not a drag on a column edge
          onPointerUp: (e) {
            final down = _headDown;
            _headDown = null;
            if (down == null || (e.localPosition - down).distance > 4) {
              return;
            }
            var x = down.dx + _x;
            for (final (i, _, cw) in cols) {
              if (x < cw - 4) {
                if (x >= 3 || i == cols.first.$1) {
                  sortBy(i);
                }
                return;
              }
              x -= cw;
            }
          },
          child: SizedBox(
            height: m.rowHeader,
            child: ClipRect(
              child: Transform.translate(
                offset: Offset(-_x, 0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (kit != null)
                      OverflowBox(
                        alignment: Alignment.topLeft,
                        maxWidth: double.infinity,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (var k = 0; k < cols.length; k++)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', <String, String>{'State': _isSorted(cols[k].$1) ? 'Sorted' : 'Rest'})!,
                                width: cols[k].$3,
                                height: m.rowHeader,
                              ),
                            // the header runs to the well's edge, over the scroll lane too; the filler's line marks the
                            // lane and is pushed out of sight at the edge (as the server list, 13 S92d)
                            if (w - lane > total)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: w - lane - total + (lane > 0 ? 0 : 1),
                                height: m.rowHeader,
                              ),
                            if (lane > 0)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: lane + 1,
                                height: m.rowHeader,
                              ),
                          ],
                        ),
                      ),
                    OverflowBox(alignment: Alignment.topLeft, maxWidth: double.infinity, child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[for (var k = 0; k < cols.length; k++) cell(k, cols[k].$2.title, true, bold: _isSorted(cols[k].$1))])),
                    // separators between columns, full header height (0 to 17), none after the last
                    if (kit == null)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 1,
                        top: 0,
                        width: 1,
                        height: m.rowHeader - 1,
                        child: ColoredBox(color: c.separator),
                      ),
                    for (var k = 0; k < cols.length; k++)
                      if (_isSorted(cols[k].$1) && kit == null)
                        Positioned(
                          left: cols.take(k + 1).fold<double>(0, (a, b) => a + b.$3) - m.px(15),
                          top: ((m.rowHeader - 10) / 2).floorToDouble(),
                          width: 10,
                          height: 10,
                          child: IgnorePointer(
                            child: FittedBox(
                              child: SkinIcon((_sortCol >= 0 ? _asc : false) ? RehlswIcon.chevronUp : RehlswIcon.chevronDown, color: c.text),
                            ),
                          ),
                        ),
                    // the underline runs to the well's edge, not only under the columns
                    if (kit == null)
                    Positioned(
                      left: 0,
                      width: math.max(total, w - lane),
                      top: m.rowHeader - 1,
                      height: 1,
                      child: ColoredBox(color: c.separator),
                    ),
                    // resize handles on the column edges (not the last)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 4,
                        top: 0,
                        width: 7,
                        height: m.rowHeader,
                        child: SplitHandle(
                          axis: Axis.horizontal,
                          onDrag: (dx) {
                            // the edge after a column sizes that column; the ones after it follow
                            final title = cols[k].$2.title;
                            final cur = _drag[title] ?? cols[k].$3;
                            setState(() => _drag[title] = math.max(minColumnWidth, cur + dx));
                          },
                          onEnd: () {
                            _drag.forEach((k2, v) => widget.ui.setTableColumn(_key(k2), v));
                            setState(_drag.clear);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        final keys = _keys;
        final focused = _focus.hasFocus;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton && (_taken || widget.onPanelMenu != null)) {
              // the table opens its own menu here: a selectable text around it (Server info) opens none
              InfoText.claim(e);
            }
            if (e.buttons == kSecondaryMouseButton && !_taken) {
              widget.onPanelMenu?.call(e.position);
            }
            _taken = false;
          },
          child: Focus(
            focusNode: _focus,
            child: Listener(
              onPointerPanZoomStart: (_) => trackpadReset(this),
              onPointerPanZoomEnd: (_) => trackpadReset(this),
              onPointerPanZoomUpdate: (e) {
                if (maxFirst > 0 && e.panDelta.dy != 0) {
                  final step = trackpadRows(this, -e.panDelta.dy, rowH);
                  if (step != 0) {
                    setState(() => _first = (_first + step).clamp(0, maxFirst));
                  }
                }
              },
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && maxFirst > 0) {
                  setState(() => _first = (_first + 3 * e.scrollDelta.dy.sign.toInt()).clamp(0, maxFirst));
                }
              },
              child: Stack(
                children: <Widget>[
                  Positioned(left: 0, right: 0, top: 0, child: header),
                  if (widget.hint != null)
                    // S9: the empty state, centred and dim, wraps
                    Positioned(
                      left: m.px(16),
                      right: m.px(16),
                      top: m.rowHeader,
                      bottom: 0,
                      child: Center(
                        // a page cannot ask the server: the hint links to the desktop app
                        child: widget.hint == needsDesktopQueriesNote
                            ? DesktopQueryHint(key: ValueKey<String>('hint:${widget.id}'))
                            : PText(
                                widget.hint!,
                                key: ValueKey<String>('hint:${widget.id}'),
                                textAlign: TextAlign.center,
                                style: t.body.copyWith(color: c.textMuted),
                              ),
                      ),
                    )
                  else
                    for (var i = 0; i < count; i++)
                      Positioned(
                        left: 0,
                        width: aw,
                        top: m.rowHeader + i * rowH,
                        height: rowH,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) => _press(_first + i, e),
                          child: Stack(
                            children: <Widget>[
                              // a kit skin: striped rows and the strong selection (13 S92)
                              if (c.kit?.pick('ListRow', <String, String>{
                                    'State': listRowState(selected: _sel.contains(keys[_first + i]) && focused),
                                  })
                                  case final band?)
                                Positioned.fill(
                                  key: _sel.contains(keys[_first + i]) ? ValueKey<String>('band-sel:${widget.id}:${keys[_first + i]}${focused ? '' : ':dim'}') : null,
                                  child: KitBox(set: 'ListRow', pick: band),
                                )
                              // selection (S8): the selection grey, the hover grey while the panel has no focus
                              else if (_sel.contains(keys[_first + i]))
                                Positioned.fill(
                                  child: DecoratedBox(
                                    key: ValueKey<String>('band-sel:${widget.id}:${keys[_first + i]}${focused ? '' : ':dim'}'),
                                    decoration: BoxDecoration(color: focused ? c.selection : c.hover, borderRadius: BorderRadius.circular(m.radiusRow)),
                                  ),
                                ),
                              ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  maxWidth: double.infinity,
                                  child: Transform.translate(
                                    offset: Offset(-_x, 0),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        for (var k = 0; k < cols.length; k++)
                                          if (cols[k].$1 < _rows[_first + i].length)
                                            cell(
                                              k,
                                              _rows[_first + i][cols[k].$1].$1,
                                              false,
                                              dim: _rows[_first + i][cols[k].$1].$2,
                                              codes: _rows[_first + i][cols[k].$1].$3,
                                              sel: _sel.contains(keys[_first + i]) && focused,
                                            )
                                          else
                                            cell(k, '', false),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  if (hLane > 0)
                    Positioned(
                      left: 0,
                      right: math.min(lane, w),
                      bottom: 0,
                      height: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('hscroll:${widget.id}'),
                        axis: Axis.horizontal,
                        extent: total,
                        view: viewW,
                        offset: _x,
                        alwaysVisible: true,
                        onTo: (v) => setState(() => _x = v.roundToDouble().clamp(0.0, maxX)),
                      ),
                    ),
                  if (lane > 0)
                    Positioned(
                      right: 0,
                      width: lane,
                      top: m.rowHeader,
                      bottom: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('scroll:${widget.id}'),
                        extent: _rows.length.toDouble(),
                        view: fit.toDouble(),
                        offset: _first.toDouble(),
                        minThumb: 16,
                        alwaysVisible: true,
                        onTo: (v) => setState(() => _first = v.round().clamp(0, maxFirst)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Band ping graph (06 S10): full width, 40 high, one bar per answer at 3 px pitch, newest right, scale at
/// least 100 ms in 50 ms steps, green / amber / red at 60 / 120, a lost answer a 1 px mark; tooltip min, avg, max (S11).
class BandGraph extends StatelessWidget {
  const BandGraph({super.key, required this.pings, required this.width, required this.height});

  final List<int> pings;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final slots = bandGraphSlots(width);
    final last = pings.length > slots ? pings.sublist(pings.length - slots) : pings;
    return HoverTip(
      message: () => latencyTooltip(last),
      child: Container(
        key: const ValueKey<String>('latency-graph'),
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.input,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: c.inputBorder),
        ),
        child: CustomPaint(painter: BandGraphPainter(last, slots, c.pingGood, c.pingMedium, c.pingBad, c.raised)),
      ),
    );
  }
}

class BandGraphPainter extends CustomPainter {
  BandGraphPainter(this.pings, this.slots, this.good, this.medium, this.bad, this.mark);

  final List<int> pings;
  final int slots;
  final Color good, medium, bad, mark;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 3.0;
    final foot = size.height - 3;
    final marks = Paint()..color = mark;
    final goodPaint = Paint()..color = good;
    final medPaint = Paint()..color = medium;
    final badPaint = Paint()..color = bad;
    final scaleTop = bandGraphScale(pings);
    for (var k = 0; k < slots; k++) {
      final bx = size.width - 3 - (slots - k) * 3 + 1;
      final si = k - (slots - pings.length);
      if (si < 0) {
        canvas.drawRect(Rect.fromLTWH(bx, foot - 1, 2, 1), marks);
        continue;
      }
      if (pings[si] <= 0) {
        // Recorded timeout / packet loss: full-height visible red loss bar.
        canvas.drawRect(Rect.fromLTWH(bx, top, 2, math.max(1.0, foot - top)), badPaint);
        continue;
      }
      final ms = pings[si];
      final bh = bandGraphBar(ms, foot - top, top: scaleTop);
      final paint = switch (latencyColour(ms)) {
        'green' => goodPaint,
        'amber' => medPaint,
        _ => badPaint,
      };
      canvas.drawRect(Rect.fromLTWH(bx, foot - bh, 2, bh), paint);
    }
  }

  @override
  bool shouldRepaint(BandGraphPainter old) {
    if (old.slots != slots || old.good != good || old.medium != medium || old.bad != bad || old.mark != mark || old.pings.length != pings.length) {
      return true;
    }
    for (var i = 0; i < pings.length; i++) {
      if (old.pings[i] != pings[i]) {
        return true;
      }
    }
    return false;
  }
}

/// Copied texts of the band rows (06 S8): the first cell, a whole Players row (cells by tabs), a cvar value, "key value".
String playerName(List<String> cells) => cells.isEmpty ? '' : cells.first;
String playerRowText(List<String> cells) => cells.where((x) => x.isNotEmpty).join('\t');
String cvarValue(List<String> cells) => cells.length > 1 ? cells[1] : '';
String cvarRowText(List<String> cells) => cells.length > 1 ? cvarCopy(cells[0], cells[1]) : playerName(cells);

/// The info column as selectable text (06 S8): drag selects, Ctrl+C copies, right click "Copy" / "Select all".
class InfoText extends StatefulWidget {
  const InfoText({super.key, required this.child, this.extraMenu, this.resetToken});

  final Widget child;
  final List<MenuEntry> Function()? extraMenu;

  /// When this changes (e.g. another server is selected), clears any active selection and closes an open menu.
  final Object? resetToken;

  static (int, Duration)? _claimed;

  /// A part inside takes this right click for its own menu (a players or cvars table): the text menu stays shut.
  static void claim(PointerDownEvent e) => _claimed = (e.pointer, e.timeStamp);

  /// True when [e] matches the exact pointer event claimed by a nested menu.
  static bool isClaimed(PointerDownEvent e) => _claimed == (e.pointer, e.timeStamp);

  @override
  State<InfoText> createState() => InfoTextState();
}

class InfoTextState extends State<InfoText> {
  final GlobalKey<SelectableRegionState> _region = GlobalKey<SelectableRegionState>();
  final FocusNode _focus = FocusNode(debugLabel: 'info text');
  String _selected = '';
  VoidCallback? _closeMenu;

  /// Currently selected plain text inside this region (empty when nothing is selected).
  String get selectedText => _selected;

  @override
  void didUpdateWidget(InfoText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetToken != oldWidget.resetToken) {
      _closeMenu?.call();
      _closeMenu = null;
      _selected = '';
      _region.currentState?.clearSelection();
    }
  }

  @override
  void dispose() {
    _closeMenu?.call();
    _closeMenu = null;
    _focus.dispose();
    super.dispose();
  }

  void _copyText(String fallback) {
    final text = _selected.isNotEmpty ? _selected : fallback;
    if (text.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
  }

  /// The text menu at [at] (global; check runs open it too).
  void openMenu(Offset at) {
    _closeMenu?.call();
    _closeMenu = null;
    final captured = _selected;
    final extra = widget.extraMenu?.call() ?? const <MenuEntry>[];
    late final VoidCallback close;
    close = showMenuAt(
      context,
      at,
      <MenuEntry>[
        MenuEntry(
          'Copy',
          key: const ValueKey<String>('info-menu:copy'),
          enabled: captured.isNotEmpty,
          onTap: () => _copyText(captured),
        ),
        MenuEntry(
          'Select all',
          key: const ValueKey<String>('info-menu:all'),
          onTap: () {
            if (!_focus.hasFocus) {
              _focus.requestFocus();
            }
            _region.currentState?.selectAll(SelectionChangedCause.keyboard);
          },
        ),
        if (extra.isNotEmpty) ...<MenuEntry>[const MenuEntry.separator(), ...extra],
      ],
      minWidth: extra.isNotEmpty ? 210 : 140,
      hostFocus: _focus,
      onClosed: () {
        if (identical(_closeMenu, close)) {
          _closeMenu = null;
        }
      },
    );
    _closeMenu = close;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton && !InfoText.isClaimed(e)) {
          openMenu(e.position);
        }
      },
      child: Actions(
        // Esc with no tool bar open: the region passes its DismissIntent up and throws when nobody above takes it
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            key: _region,
            focusNode: _focus,
            selectionControls: emptyTextSelectionControls,
            // the own menu above; no platform menu
            contextMenuBuilder: null,
            onSelectionChanged: (content) => _selected = content?.plainText ?? '',
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: <Type, GestureRecognizerFactory>{
                _SecondaryTapBlocker: GestureRecognizerFactoryWithHandlers<_SecondaryTapBlocker>(
                  _SecondaryTapBlocker.new,
                  (_) {},
                ),
              },
              child: ClipRect(child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Claims secondary mouse button clicks inside [InfoText] before [SelectableRegion]'s own right-click recognizer
/// can collapse an active selection (or replace it with a single word on macOS).
class _SecondaryTapBlocker extends OneSequenceGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) => event.buttons == kSecondaryMouseButton;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    stopTrackingPointer(event.pointer);
  }

  @override
  String get debugDescription => 'secondary tap blocker';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void handleEvent(PointerEvent event) {}
}

/// The empty Cvars panel of the band (06 S9, design band-long-name).
const String bandNoCvars = 'This server sends no cvars.';

/// The band title (06 S0): 13 bold in the text colour, no underline; one line with "..."; the full name as tooltip.
class BandTitle extends StatelessWidget {
  const BandTitle({super.key, required this.name, this.caretCodes = true});

  final String name;
  final bool caretCodes;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return HoverTip(
      message: () => (caretCodes ? Q3Text.plain(name) : name).trim(),
      raw: true,
      child: ServerName(
        name,
        key: const ValueKey<String>('details:name'),
        style: t.name,
        color: c.text,
        red: c.q3red,
        ellipsis: true,
        caretCodes: caretCodes,
      ),
    );
  }
}

/// The sunken well behind a band table: the list background, a shadow edge top and left, a light
/// edge bottom and right.
class BandWell extends StatelessWidget {
  const BandWell({super.key});

  /// Room between each side of the well and the table text (the right aligned last column too).
  static const double inset = 6;

  /// The table's place in the well: [inset] under reHLSW; a kit skin fills its Panel inside the 1 px edge, the text room
  /// is in the cells, so the header reaches the frame on both sides.
  static double insetOf(BuildContext context) => RehlswTheme.of(context).kit != null ? 1 : inset;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    // a kit skin: the Panel List part (13 S87)
    final pick = c.kit?.pick('Panel', const <String, String>{'Kind': 'List'});
    if (pick != null) {
      return KitBox(key: const ValueKey<String>('band-well'), set: 'Panel', pick: pick);
    }
    return DecoratedBox(
      key: const ValueKey<String>('band-well'),
      decoration: BoxDecoration(
        color: c.list,
        border: Border(
          top: BorderSide(color: c.frame),
          left: BorderSide(color: c.frame),
          right: BorderSide(color: c.edge),
          bottom: BorderSide(color: c.edge),
        ),
      ),
    );
  }
}

/// Multi-step fallback inside [FitFirst.narrow]: tries [first], then [second], then [third] against [maxWidth].
class _FitNarrowActions extends StatefulWidget {
  const _FitNarrowActions({required this.maxWidth, required this.first, required this.second, required this.third});

  final double maxWidth;
  final Widget first;
  final Widget second;
  final Widget third;

  @override
  State<_FitNarrowActions> createState() => _FitNarrowActionsState();
}

class _FitNarrowActionsState extends State<_FitNarrowActions> {
  double? _w1;
  double? _w2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _w1 = null;
    _w2 = null;
  }

  void _noteW1(double w, double room) {
    if (_w1 == w) return;
    _w1 = w;
    if (w > room) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _noteW2(double w, double room) {
    if (_w2 == w) return;
    _w2 = w;
    if (w > room) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    RehlswTheme.metricsOf(context);
    final room = widget.maxWidth;
    if (_w1 != null && _w1! > room) {
      if (_w2 != null && _w2! > room) {
        return _MeasureActionWidth(onWidth: (_) {}, child: widget.third);
      }
      return _MeasureActionWidth(onWidth: (w) => _noteW2(w, room), child: widget.second);
    }
    return _MeasureActionWidth(onWidth: (w) => _noteW1(w, room), child: widget.first);
  }
}

class _MeasureActionWidth extends SingleChildRenderObjectWidget {
  const _MeasureActionWidth({required this.onWidth, super.child});

  final void Function(double width) onWidth;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderActionWidth(onWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderActionWidth renderObject) => renderObject.onWidth = onWidth;
}

class _RenderActionWidth extends RenderProxyBox {
  _RenderActionWidth(this.onWidth);

  void Function(double width) onWidth;

  @override
  void performLayout() {
    final c = child!;
    c.layout(BoxConstraints(maxHeight: constraints.maxHeight), parentUsesSize: true);
    onWidth(c.size.width);
    size = constraints.constrain(c.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushClipRect(needsCompositing, offset, Offset.zero & size, (pc, o) => pc.paintChild(child!, o));
  }
}
