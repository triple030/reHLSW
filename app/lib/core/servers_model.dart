import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:rehlsw_core/rehlsw_core.dart' hide internetList, sourcesOff;
import 'package:rehlsw_platform/pure.dart' as plat;

import 'cache_io.dart' if (dart.library.js_interop) 'cache_web.dart';
import 'found_server.dart';
import 'geo_service.dart';
import 'host_caps.dart';
import 'lang.dart' show trLimits;
import 'letter_jump.dart';
import 'queries_adapter.dart';
import 'rows.dart';
import 'server_net.dart';
import 'session_verdicts.dart';

part 'servers_model_cache.dart';
part 'servers_model_catalog.dart';
part 'servers_model_filter.dart';
part 'servers_model_icons.dart';
part 'servers_model_lifecycle.dart';
part 'servers_model_lists.dart';
part 'servers_model_meta.dart';
part 'servers_model_scan.dart';
part 'servers_model_selection.dart';
part 'servers_model_sources.dart';
part 'servers_model_storage.dart';
part 'servers_model_types.dart';
part 'servers_model_wardogs.dart';

/// Tabs of the Servers window (L24) with their setting ids.
enum ServersTab {
  internet('Internet', 0),
  lists('Lists', 1),
  history('History', 4),
  lan('LAN', 2);

  const ServersTab(this.label, this.id);
  final String label;
  final int id;
}

/// The line shown while the port of [host] is looked for (05 L18b, L18c).
String lookingLine(String host) => 'Looking for the port of $host ...';

/// Base state and core operations of [ServersModel]; domain operations live in cohesive mixin parts.
abstract class _ServersModelBase extends ChangeNotifier {
  _ServersModelBase({
    required this.catalog,
    required ServerNet net,
    required this.settings,
    required this.fs,
    required this.userDir,
    VoidCallback? save,
    DateTime Function()? now,
    Duration Function()? mono,
    this.queryResolve,
  }) : _save = save ?? (() {}),
       _mono = mono ?? _monoOf(now),
       now = now ?? DateTime.now,
       icons = GameIcons(catalog) {
    this.net = net.queries != null
        ? ChallengeReusingServerNet(net, adapter: queryAdapter, isTrafficPaused: () => isTrafficPaused)
        : net;
  }

  final Catalog catalog;
  late final JoinTemplates _joinTemplates = JoinTemplates(catalog);
  final GoldsrcQueryAdapter queryAdapter = GoldsrcQueryAdapter();
  late final ServerNet net;
  final plat.Settings settings;
  final plat.Fs fs;
  final String userDir;
  final VoidCallback _save;
  final DateTime Function() now;

  /// Time that only runs forward, for how long something lasts (a notice, a redraw gap): the system clock can be set
  /// back or forward while the program runs (05 L32a). [now] is for times of day and stored dates only.
  final Duration Function() _mono;

  /// The running time, for the parts of the window that stamp an answer or ask how old one is.
  Duration mono() => _mono();

  /// The running time: a stopwatch; under a test's own clock the time since the model was made.
  static Duration Function() _monoOf(DateTime Function()? now) {
    if (now == null) {
      final sw = Stopwatch()..start();
      return () => sw.elapsed;
    }
    final from = now();
    return () => now().difference(from);
  }

  final GameIcons icons;

  /// Host name to IPv4 for Steam joins (07 J5); null in tests.
  final Future<String?> Function(String host, int timeoutMs)? queryResolve;

  /// A server named by a link (J11): asked once (the game from the link or from its answer), shown selected in the
  /// Internet list of its game; null when it does not answer.
  Future<ListRow?> showServer(String host, int port, String gameKey) async {
    final d = gameKey.isEmpty ? null : catalog.byKey(GameKeys.norm(gameKey));
    ServerRecord? f;
    try {
      f = await net.probe(d, host, port, 0);
    } on Object {
      f = null;
    }
    if (_disposed) {
      return null;
    }
    final found = d?.name ?? (f == null ? null : catalog.byName(f.game)?.name);
    // a Doom carrier's answer shows under Doom or Doom II (03 rule 20a)
    final game = found == null ? null : shownGameName(catalog, found, f?.map ?? '', iwad: f?.raw?['iwad'] ?? '');
    if (f == null || game == null) {
      note = 'The server $host:$port did not answer.';
      _changed(view: false);
      return null;
    }
    setTab(ServersTab.internet);
    if (realOf(this.game).$1 != game) {
      chooseGame(game);
    }
    _loadDeferredGame(game);
    final g = _ensureInternet(game);
    final rec = f.copyWith(host: host, port: port, game: game);
    var row = g.rows.where((r) => r.key == rowKey(host, port)).firstOrNull;
    if (row == null) {
      row = ListRow(rec, query: queryOf(_families, catalog, rec), no: g.rows.length)
        ..answeredAt = now()
        ..answeredMono = _mono();
      if (rec.pingMs > 0) {
        row.pings.add(rec.pingMs);
      }
      g.rows.add(row);
      g.at ??= now();
    } else {
      row.answer(rec, at: now(), mono: _mono());
    }
    g._stream?.directRows.add(row);
    g.bump();
    _changed();
    select(row);
    return row;
  }

  /// 05 L24c: whether a Steam Web API key is saved (the app reads its protected store).
  bool Function() hasSteamKey = () => false;

  /// Whether a static Steam server list feed URL is active (built-in default or user setting).
  bool Function() hasFeedUrl = () => false;

  /// 05 L24c: the Steam key hint to show (game key, servers found); the window takes it once.
  (String, int)? steamKeyHint;

  /// The game started from here while it runs ("Quake 3 Arena on 1.2.3.4:27960"); empty when none (J12).
  String playing = '';

  /// True when "Minimize (no traffic)" (`Ctrl+M`) paused all live tracking and auto-refresh.
  bool _minimizedNoTraffic = false;
  bool _appHidden = false;
  bool _appInactive = false;
  bool _unfocusedPaused = false;
  Timer? _unfocusPauseTimer;
  bool _autoRefreshWanted = false;
  bool _autoRefreshActive = false;

  bool get minimizedNoTraffic => _minimizedNoTraffic;

  /// True while all background traffic is suspended (minimized no-traffic mode, OS minimize, or while playing unfocused).
  bool get isTrafficPaused => _minimizedNoTraffic || _appHidden || (playing.isNotEmpty && _appInactive);

  /// True while background viewport refresh is paused (minimized, unfocused for > 15 s, or playing unfocused).
  bool get isViewportRefreshPaused => isTrafficPaused || _unfocusedPaused;

  static const Duration unfocusPauseDelay = Duration(seconds: 15);
  static const Duration viewportScrollDebounce = Duration(milliseconds: 500);
  static const Duration viewportStaleAge = Duration(seconds: 60);
  static const Duration viewportDeadBackoff = Duration(seconds: 120);
  static const Duration viewportCacheFlushEvery = Duration(minutes: 5);
  static const Duration lanRediscoveryEmptyInterval = Duration(seconds: 15);
  static const Duration lanRediscoveryPopulatedInterval = Duration(seconds: 60);
  static const Duration lanBackgroundFullSweepInterval = Duration(seconds: 120);
  static const Duration lanResumeCooldown = Duration(seconds: 3);
  static const int viewportPerIpMax = 16;
  static const List<int> autoRefreshChoices = <int>[0, 30, 60, 120, 300];

  int _viewportFirst = 0;
  int _viewportVisible = 40;
  bool _viewportSet = false;
  Timer? _scrollViewportTimer;
  Timer? _periodicViewportTimer;
  bool _viewportRefreshing = false;
  int _viewportGen = 0;
  Duration? _reanchorGuardMono;
  final Map<String, int> _viewportIpOffset = <String, int>{};
  bool _viewportCacheDirty = false;
  Duration? _lastCacheSaveMono;
  Timer? _lanRediscoveryTimer;
  bool _lanBgScanning = false;
  int _lanBgGen = 0;
  bool _lanDiscoveryPending = false;
  bool _lanForcePending = false;
  bool _lanForegroundForced = false;
  Duration? _lastLanScanMono;
  Duration? _lastLanFullSweepMono;
  int _lastLanFullSweepEpoch = -1;
  Duration? _lastLanResumeMono;
  Future<void>? _lanSearchInFlight;
  bool _wasHiddenBeforeResume = false;

  @visibleForTesting
  bool get lanBackgroundScanning => _lanBgScanning;

  int _rowRefreshGen = 0;

  /// Minimum interval between automatic click-triggered single-row pings.
  static const Duration rowRefreshCooldown = Duration(seconds: 5);

  /// Active single-row refresh refcounts by [ListRow.key] to prevent overlapping auto pings.
  final Map<String, int> _rowRefreshInFlight = <String, int>{};

  /// Settings changed outside the model (joins): saved batched.
  void settingsChanged() => _save();

  /// 04 F7: the network's notes of this session (its recheck marks mirrors there); own notes without one.
  late final MirrorNotes mirrors = net.queryEnv?.mirrors ?? MirrorNotes(_WallClock());
  final Families _families = Families();

  static const int maxCachedGameLists = 24;

  final Map<String, GameList> _internet = <String, GameList>{};

  late NamedLists lists;

  /// Servers the user ignores (05 L36): never shown on Internet, Lan and History.
  IgnoredServers ignored = IgnoredServers();
  late History history;

  /// The rows of History and of every list ([_entryKey]), by address, query port and game of their entry.
  final Map<String, Map<String, ListRow>> _entryRows = <String, Map<String, ListRow>>{};

  /// The queries of a row: the number of the last one sent and of the last one whose result it took.
  final Expando<(int, int)> _rowAsks = Expando<(int, int)>();

  int _askSent(ListRow r) {
    final (sent, taken) = _rowAsks[r] ?? (0, 0);
    _rowAsks[r] = (sent + 1, taken);
    return sent + 1;
  }

  /// Whether the row takes the result of its query [n]: not when a later query already gave one.
  bool _askTaken(ListRow r, int n) {
    final (sent, taken) = _rowAsks[r] ?? (0, 0);
    if (n < taken) {
      return false;
    }
    _rowAsks[r] = (sent, n);
    return true;
  }

  ServersTab tab = ServersTab.internet;
  final Map<ServersTab, String> _game = <ServersTab, String>{};
  final Map<ServersTab, String?> _sel = <ServersTab, String?>{};
  final Map<ServersTab, int> scroll = <ServersTab, int>{};

  /// Incremented on game switch and filter changes so the server list resets its scroll offset to 0.
  int scrollResetGen = 0;

  // Filters (L2 to L11) plus global offline GeoIP region/country filter and WARDOGS modifier filters.
  String fName = '', fMap = '', fVersion = '', fMode = '', fGeoRegion = '', fGeoCountry = '';
  String _savedWardogsGeoRegion = '';

  /// Counts the times the filters were emptied (another game, Reset): a text still being typed goes with them.
  int filterClears = 0;

  /// The rows the filters choose from.
  int get sourceLength => _source.length;
  int fLatency = 0;
  int? fMinPlayers, fMaxPlayers;
  bool fNotFull = false, fNoPassword = false, fNoBots = false, hideDead = false, hideFake = true;
  bool fWdLimitedGear = false, fWdInfantryOnly = false, fWdHardcore = false;
  bool fL4d2Official = false;
  int _lastValveClusterVersion = -1;

  /// Cached live metadata (`Anti-Cheat`, `AddOns`, `Limits`) keyed by `ListRow.key`.
  final Map<String, ({String antiCheat, String addons, String limits, bool hasLive})> _liveMeta =
      <String, ({String antiCheat, String addons, String limits, bool hasLive})>{};

  final Expando<String> _baselineAntiCheatCache = Expando<String>();
  Expando<String> _baselineAddonsCache = Expando<String>();
  final Expando<String> _baselineLimitsCache = Expando<String>();
  /// The sort of the open tab (L15, L15d): every tab keeps its own. Internet `srv.sort`; Lists `srv.sort.1`, # ascending
  /// until chosen (the list's own order); Lan `srv.sort.2`, the Internet sort until chosen; History `srv.sort.4`,
  /// Last connected, newest first (L15c). WARDOGS defaults to Region (`mode`) ascending until the user picks a column.
  String get sortColumn => _sortOfTab(tab).$1;
  bool get sortAsc => _sortOfTab(tab).$2;
  (String, bool) _sort = sortDefault;
  (String, bool) _historySort = historySortDefault;
  (String, bool)? _listsSort, _lanSort, _wardogsSort;

  /// Setting key controlling whether fake/spoofed players are hidden across the list, details, and preview (`1` on by default).
  static const String hideFakePlayersKey = 'srv.hideFakePlayers';

  /// True when fake/spoofed players are hidden in occupancy and live preview player lists.
  bool hideFakePlayers = true;

  /// Narrow tick fired when [hideFakePlayers] changes so DetailsController and open info windows rebuild immediately.
  final ValueNotifier<int> hideFakePlayersTick = ValueNotifier<int>(0);

  /// Narrow tick fired when live-tracking pause policy changes (game start/exit, quiet lease, auto-retry, traffic pause).
  final ValueNotifier<int> trackingPolicyTick = ValueNotifier<int>(0);

  /// Notifies all active detail controllers to re-evaluate live tracking and timer-freeze policy immediately.
  void notifyTrackingPolicyChanged() {
    if (!_disposed) {
      trackingPolicyTick.value++;
    }
  }

  final Set<ListRow> _liveOverlayRows = Set<ListRow>.identity();
  Timer? _liveOverlayTimer;
  Duration? _overlayPauseStartedMono;
  String? _anchoredOccupancyKey;

  /// RAM-only 512-entry LRU cache of verified session verdicts and rejected stale feed generations.
  final SessionVerdictCache sessionVerdicts = SessionVerdictCache();

  /// Monotonic counter bumped whenever a newer static feed snapshot arrives.
  int _nextFeedGen = 0;

  /// Rows tracked for hard Unix-second `vx` or monotonic session/legacy verdict expiry invalidation.
  final Set<ListRow> _verdictExpiryRows = Set<ListRow>.identity();
  Timer? _verdictExpiryTimer;
  int? _scheduledVerdictWallSec;
  Duration? _scheduledVerdictMono;
  int? _scheduledVerdictDelayMs;

  @visibleForTesting
  bool get hasVerdictExpiryTimer => _verdictExpiryTimer != null;

  @visibleForTesting
  int? get scheduledVerdictDelayMs => _scheduledVerdictDelayMs;

  /// Canonical endpoint key in [sessionVerdicts] for [r].
  String sessionVerdictKeyOf(ListRow r) {
    final gk = r.rec.gameKey.isNotEmpty
        ? r.rec.gameKey
        : (catalog.byName(r.rec.game)?.key ?? r.rec.game);
    final qp = r.rec.queryPort > 0 ? r.rec.queryPort : r.query.port;
    return SessionVerdictCache.keyOf(game: gk, host: r.rec.host, port: r.rec.port, qport: qp);
  }

  /// Setting key controlling whether switching games resets all filters back to defaults (`0` off by default).
  static const String resetFiltersOnGameSwitchKey = 'srv.resetFiltersOnGameSwitch';

  /// Optional GeoIP lookup override for tests; production uses [GeoService.instance].
  @visibleForTesting
  GeoLocation? Function(String host)? geoLookupOverride;
  (String, bool) _sortOfTab(ServersTab t) => switch (t) {
    ServersTab.history => _historySort,
    ServersTab.lists => _listsSort ?? ('#', true),
    ServersTab.lan => _lanSort ?? _sort,
    ServersTab.internet => isWardogsGame ? (_wardogsSort ?? wardogsSortDefault) : _sort,
  };

  /// Most players first, fastest latency breaks ties.
  static const (String, bool) sortDefault = ('players', false);

  /// 05 L15c, L22d: the Last connected column (the Version column of History), descending.
  static const (String, bool) historySortDefault = ('version', false);

  /// Default sort for WARDOGS (no UDP latency): Region (`country`) ascending, populated servers first within each region.
  static const (String, bool) wardogsSortDefault = ('country', true);

  static String _sortKey(ServersTab t) => t == ServersTab.internet ? 'srv.sort' : 'srv.sort.${t.id}';

  void _setSort(String column, bool asc) {
    switch (tab) {
      case ServersTab.history:
        _historySort = (column, asc);
      case ServersTab.lists:
        _listsSort = (column, asc);
      case ServersTab.lan:
        _lanSort = (column, asc);
      case ServersTab.internet:
        if (isWardogsGame) {
          _wardogsSort = (column, asc);
          _setting('srv.sort.wardogs', '$column|${asc ? 1 : 0}');
          return;
        }
        _sort = (column, asc);
    }
    _setting(_sortKey(tab), '$column|${asc ? 1 : 0}');
  }

  static (String, bool) _sortOf(String text, (String, bool) or) {
    final p = text.split('|');
    return sortColumns.contains(p.first) ? (p.first, p.length < 2 || p[1] != '0') : or;
  }

  /// Games used, newest first (L28): name and time.
  final List<(String, DateTime)> _used = <(String, DateTime)>[];
  static const int _maxMruSeconds = 8640000000000;

  /// A short notice for the footer (paste results, copies, errors). L32: it goes after [noticeFor] of running time
  /// (L32a: never by the system clock); a new one starts the time again. The footer wakes itself when the time is over
  /// ([noteLeft]).
  String get note => noteLeft == null ? '' : _note;
  set note(String v) {
    if (_warning && noteLeft != null) {
      // a warning keeps its time: the result line of the action that met it must not hide it (13 S6b)
      return;
    }
    _warning = false;
    _note = v;
    _noteAt = _mono();
  }

  /// A notice no other notice replaces or clears while it shows (13 S6b); the window is redrawn.
  void warn(String v) {
    _warning = false;
    note = v;
    _warning = true;
    _changed(view: false);
  }

  bool _warning = false;

  static const Duration noticeFor = Duration(seconds: 4);
  String _note = '';
  Duration? _noteAt;

  /// Time the notice still shows; null: none.
  Duration? get noteLeft {
    if (_note.isEmpty || _noteAt == null) {
      return null;
    }
    final left = noticeFor - (_mono() - _noteAt!);
    return left > Duration.zero ? left : null;
  }

  List<ListRow> _view = const [];
  bool _viewDirty = true;

  /// 05 L0: rows a stream flush changed while the view was otherwise current; null: the next view is a whole build.
  Set<ListRow>? _patch;

  /// Checks (`stream_work_test`): rows the view builds and stream flushes filtered, keyed, indexed or compared.
  static int viewWork = 0;
  Timer? _auto;
  bool _disposed = false;
  int _enterAddressGen = 0;
  int _navRev = 0;

  /// True after [dispose] has been called.
  bool get isDisposed => _disposed;

  /// Files that were there but could not be read: moved to NAME.bad before the first save over them (05 L27a).
  final Set<String> _unreadable = <String>{};

  final Set<String> _held = <String>{};
  /// The sentence of 13 S6a and S6b.
  static const String notKept = 'The data folder cannot be written: changes are not kept.';

  /// Files of the data folder whose last save was refused (13 S6b).
  final Set<String> _refused = <String>{};
  bool _startRefused = false;
  bool _retrying = false;

  late final Map<String, void Function()> _again = <String, void Function()>{
    'favorites.json': saveLists,
    'history.json': saveHistory,
    'ignored.txt': _saveIgnored,
    'servers.cache.json': () {
      _saveCacheNow(syncWrite: true);
    },
  };

  /// [_filterValues] as last read or written here.
  Map<String, String> _filtersKept = const <String, String>{};

  /// The notice of a change the lists have no room for.
  static const String listsFull = 'No room left in the server lists: nothing was changed.';

  final Map<String, _SerializedGameSlice> _serializedCacheSlices = <String, _SerializedGameSlice>{};
  Timer? _cacheDebounceTimer;
  bool _cacheDebouncePending = false;
  /// Rows encoded per turn of a cache write.
  static const int cacheSlice = 2000;

  /// Checks: rows encoded by each turn of a cache write; null: not counted.
  static List<int>? cacheTurns;

  /// The cache file of the lists in one go (the bytes the slices give).
  @visibleForTesting
  static List<int> cacheBytes(List<(String, String, int, List<ServerRecord>)> lists) {
    final job = _CacheJob(lists)..step(-1);
    return job.out.takeBytes();
  }

  static Object? _recordJson(Object? o) {
    if (o is! ServerRecord) {
      return o;
    }
    final m = o.toCacheJson();
    if (o.listed >= 0 && !m.containsKey('listed')) {
      return <String, Object?>{...m, 'listed': o.listed};
    }
    return m;
  }

  final Map<String, Uint8List> _pendingCacheSlices = <String, Uint8List>{};
  final Map<String, Uint8List> _inFlightCacheSlices = <String, Uint8List>{};
  /// The catalog game and the mod filter of a chosen name: Counter-Strike 1.5 and 1.6 are Half-Life with a mod (L14).
  static (String, String) realOf(String name) {
    // a mod entry of the game list (L14c): "GAME<modSep>folder"
    final at = name.indexOf(modSep);
    if (at > 0) {
      return (name.substring(0, at), name.substring(at + 1));
    }
    for (final (v, g, mod) in virtualGames) {
      if (v.length == name.length && v.toLowerCase() == name.toLowerCase()) {
        return (g, mod);
      }
    }
    return (name, '');
  }

  /// Between the game and the mod folder in the name of a mod entry (L14c); never part of a game name.
  static const String modSep = '\u001f';

  Map<String, int> _modCounts = const <String, int>{};

  int _catalogSeen = 0;
  /// Installed games (the library); null: not known.
  Set<String>? Function()? installedGames;

  /// The sidebar Servers list (L28): pinned games in their own order (`games.pinned`), then the recent
  /// games newest first (`games.recent`, at most 10). A game enters only when picked in the footer game picker.
  static const int recentMax = 10;
  /// The first entry of the classic 2003 Game box (05 L14e).
  static const String allGamesChoice = 'All games';
  static final List<(String, ServerFilter)> _virtualFilters = <(String, ServerFilter)>[
    for (final (v, game, mod) in virtualGames)
      (
        v,
        ServerFilter()
          ..game = game
          ..mod = mod,
      ),
  ];
  /// 08 G62, 05 L17c: every answer of one address with its family (the detection's one pass); null: no network.
  Future<List<(ServerRecord, String)>> Function(String host, int port)? askAll;

  /// 08 G62: the window offers to add an answer no known game claims as a new game (set by the Servers window).
  void Function(FoundServer server, String address, String name)? onUnknownGame;

  /// The name an unknown answer proposes for its game (08 G62): its game text unless it is only the engine's.
  static String proposedName(ServerRecord r) {
    const generic = {'Quake 3 engine', 'GameSpy 3 game', 'id Tech 4', 'Unreal engine', 'All-Seeing Eye game'};
    final g = r.game.trim();
    return g.length < 2 || g.length > 60 || generic.contains(g) ? '' : g;
  }

  /// Which game pictures ship (set at start from the icon folder); null: names as the icon table gives them.
  static bool Function(String name)? iconExists;
  /// Cached game cell kind per game name (`0` = plain name, `1` = mod expansion, `2` = ase name rules).
  final Map<String, int> _gameCellKind = <String, int>{};

  static const List<String> _wardogsTierOrder = <String>['official', 'community'];

  /// A row of the cache file becomes its record while the file is parsed (list items without "Rows"; broken rows null).
  static Object? _cacheRow(Object? key, Object? value) =>
      key is int && value is Map && !value.containsKey('Rows') ? recordFromJson(value) : value;

  // L31: several rows. The focused row ([selected]) is the one the details and rcon follow; the selection holds it and the rest.
  final Map<ServersTab, Set<String>> _multi = {};
  final Map<ServersTab, String?> _anchor = {};

  void _showInternet(String name) {
    if (name.isEmpty) {
      return;
    }
    _loadDeferredGame(name);
    final g = _touchInternet(name);
    if (g == null || (!g.scanning && g.incomplete)) {
      unawaited(refreshAll());
      return;
    }
    final d = catalog.byName(name);
    if (!g.scanning && g.rows.isNotEmpty && supportsViewportRefresh(d)) {
      unawaited(refreshViewportIfStale(trigger: 'open'));
      return;
    }
    final since = g.lastAuto ?? g.at;
    final maxRows = hostHasQueries && d != null && _hasUdpCarrier(d) && !supportsViewportRefresh(d)
        ? autoQuickNonViewportRowsMax
        : autoQuickRowsMax;
    if (!g.scanning && since != null && autoQuickRefresh(g.rows.length, _age(since), maxRows: maxRows)) {
      g.lastAuto = now();
      unawaited(quickRefresh(auto: true));
    }
  }

  bool get scanning => switch (tab) {
    ServersTab.internet => internetList?.scanning ?? false,
    ServersTab.lists || ServersTab.history => _entryRuns[_entryKey(tab)]?.running ?? false,
    ServersTab.lan => lan.scanning,
  };

  // Lan (area 09).

  /// Rows of the LAN search (not cached, L27).
  final GameList lan = GameList('');

  /// The status of every LAN search step: one short text.
  static const String lanScanStatus = 'Scanning LAN network';

  /// LAN rows the list can show (ignored servers left out, 05 L36).
  Iterable<ListRow> get _lanShown => lan.rows.where((r) => !ignored.contains(r.key));

  /// LAN rows of All games (L24).
  int get lanCount => _lanShown.length;

  /// The sidebar games on Lan (L24): each game of a LAN row once, L14 order; a row an L14 mod entry
  /// takes (Counter-Strike 1.6 = Half-Life (Steam) `cstrike`) is listed under that entry.
  List<String> get lanGames => orderGames({
    for (final r in _lanShown)
      if (r.rec.game.isNotEmpty) entryOf(r),
  });

  /// The game choice entry of a row (L14): the first virtual entry whose game and mod filter take it, else its game.
  String entryOf(ListRow r) {
    for (var i = 0; i < _virtualFilters.length; i++) {
      final (v, f) = _virtualFilters[i];
      if (f.match(r.row, catalog)) {
        return v;
      }
    }
    return r.rec.game;
  }

  /// Lists and History (05 L24): the entries All games shows (ignored servers left out on History).
  Iterable<ListRow> get _entriesShown => tab == ServersTab.lists || tab == ServersTab.history ? _source.where((r) => !_hidesIgnored(r)) : const [];

  /// The entries of All games on Lists and History.
  int get entryCount => _entriesShown.length;

  /// The sidebar games on Lists and History: each game of an entry once, L14 order, mod entries as on Lan.
  List<String> get listGames => _listGames ??= orderGames({
    for (final r in _entriesShown)
      if (r.rec.game.isNotEmpty) entryOf(r),
  });
  List<String>? _listGames;

  /// Sets All games on [t] (Lan, Lists, History open on it).
  void _allGamesOn(ServersTab t) {
    if ((_game[t] ?? '').isNotEmpty) {
      _game[t] = '';
      _setting('srv.game.${t.id}', '');
    }
  }

  // State fields used by scan, filter, and lists mixins.
  Duration? _lastProgress;
  /// The refresh of each entries view: History, and every list of Lists by its name (05 L26).
  final Map<String, _EntryRun> _entryRuns = <String, _EntryRun>{};
  final Map<String, DateTime> _entryRefreshed = <String, DateTime>{};

  static const String _historyKey = 'history';
  static String _listKey(String list) => 'lists:$list';
  static String _entryRowKey(String host, int port, int qport, String game, {String invite = ''}) {
    final inv = canonicalInviteKey(invite);
    if (inv.isNotEmpty) {
      return 'inv:$inv|${game.toLowerCase()}';
    }
    return '${rowKey(host, port)}|$qport|${game.toLowerCase()}';
  }
  String _entryKey(ServersTab t) => t == ServersTab.lists ? _listKey(lists.current) : _historyKey;
  List<String>? _versions;
  List<String>? _modes;
  List<String>? _geoCountries;
  int _geoCountriesLookupGen = -1;
  (int, int)? _counts;
  int? _fakeMatchesCache;
  Set<ListRow>? _fakeMatchRows;
  final Set<ListRow> _touchedRows = Set<ListRow>.identity();
  static int _nextViewEpoch = 1;
  int _viewEpoch = 0;
  int _visibleLiveCount = 0;
  int _visiblePlayerCount = 0;
  int _visibleQueueCount = 0;
  bool _visibleStatsDirty = false;
  bool _sortOnly = false;
  bool _flipOnly = false;
  bool _orderDirty = false;
  String _viewRebuildReason = 'init';
  int _lastFilterMs = 0;
  int _lastSortMs = 0;

  int _bumpViewEpoch() => _viewEpoch = _nextViewEpoch++;

  static int _visibleRowPlayers(ListRow r) =>
      (r.liveHiddenFakes > 0 || r.hasBackendOrSessionOverride) ? r.total : r.rec.players;

  void _stampRowStats(ListRow r, int epoch, {int? visiblePlayers}) {
    r
      ..statsEpoch = epoch
      ..countedLive = !r.pending
      ..countedPlayers = visiblePlayers ?? _visibleRowPlayers(r)
      ..countedQueued = r.rec.queue > 0;
  }

  /// Updates cached visible totals in O(1) after an in-place row update.
  void _syncRowVisibleStats(ListRow r) {
    if (_visibleStatsDirty || r.statsEpoch != _viewEpoch) {
      return;
    }
    final nextLive = !r.pending;
    final nextPlayers = _visibleRowPlayers(r);
    final nextQueued = r.rec.queue > 0;
    if (nextLive != r.countedLive) {
      _visibleLiveCount += nextLive ? 1 : -1;
      r.countedLive = nextLive;
    }
    if (nextPlayers != r.countedPlayers) {
      _visiblePlayerCount += nextPlayers - r.countedPlayers;
      r.countedPlayers = nextPlayers;
    }
    if (nextQueued != r.countedQueued) {
      _visibleQueueCount += nextQueued ? 1 : -1;
      r.countedQueued = nextQueued;
    }
  }

  void _recomputeVisibleStats() {
    final epoch = _bumpViewEpoch();
    var live = 0;
    var players = 0;
    var queued = 0;
    for (var i = 0; i < _view.length; i++) {
      final r = _view[i];
      if (!r.pending) live++;
      final p = _visibleRowPlayers(r);
      players += p;
      if (r.rec.queue > 0) queued++;
      _stampRowStats(r, epoch, visiblePlayers: p);
    }
    _visibleLiveCount = live;
    _visiblePlayerCount = players;
    _visibleQueueCount = queued;
    _visibleStatsDirty = false;
  }

  /// Number of answered (non-pending) rows in [view], cached alongside [view] in O(1).
  int get visibleLiveCount {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visibleLiveCount;
  }

  /// Sum of reported players across rows in [view], cached alongside [view] in O(1).
  int get visiblePlayerCount {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visiblePlayerCount;
  }

  /// True when at least one row in [view] reports a player queue (`queue > 0`).
  bool get visibleHasQueue {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visibleQueueCount > 0;
  }

  /// Only the typed name or map got longer since the view was built: the next view is chosen from the one shown.
  bool _narrowOnly = false;
  Set<String>? _listKeysCache;
  String? _listKeysName;
  Set<String>? _favKeysCache;
  Map<String, HistoryItem>? _historyByKey;
  int _historyCacheLen = -1;
  HistoryItem? _historyCacheFirst;
  HistoryItem? _historyCacheLast;
  final List<(String, List<(int, ListEntry)>)> _undo = <(String, List<(int, ListEntry)>)>[];
  bool _classicBar = true;
  final List<List<(int, HistoryItem)>> _historyUndo = <List<(int, HistoryItem)>>[];

  int _listsRev = 0;
  int _entryMutRev = 0;

  void _invalidateListKeys() {
    _listsRev++;
    _listKeysCache = null;
    _listKeysName = null;
    _favKeysCache = null;
  }

  void _invalidateHistoryCache() {
    _historyByKey = null;
    _historyCacheLen = -1;
    _historyCacheFirst = null;
    _historyCacheLast = null;
  }

  /// Clears undo stacks, cached list/history rows, and history lookup state.
  void resetSessionState() {
    _undo.clear();
    _historyUndo.clear();
    _entryRows.clear();
    _invalidateHistoryCache();
    _invalidateListKeys();
    _entryMutRev++;
  }

  // Cross-mixin signatures implemented in the part mixins.
  ServerFilter get filter;
  List<ListRow> get _source;
  List<ListRow> get view;
  (int, int) get counts;
  ListRow _entryRow(String of, String host, int port, int qport, String game, String title, {String invite = '', String joinCode = ''});
  List<ListRow> _entriesOf(ServersTab t);
  Future<void> refreshAll({bool purge = true});
  Future<void> quickRefresh({bool auto = false});
  Future<void> refreshRow(ListRow r, {bool force = false});
  bool supportsViewportRefresh(GameDef? d);
  Future<void> refreshViewport({bool periodic = false, String trigger = 'manual'});
  Future<void> refreshViewportIfStale({String trigger = 'open'});
  bool _hasUdpCarrier(GameDef d);

  /// True when [d] (or one of its shared carriers) supports direct query protocols rather than HTTPS-list-only.
  bool hasUdpQuery(GameDef? d) => d != null && _hasUdpCarrier(d);

  void stopRefresh();
  void _stopRefresh({bool rearmLan = true});
  Future<void> refreshEntries({bool all = false});
  Future<void> searchLan({bool purge = true, bool includePingSweep = true, bool forcePingSweep = false});
  Future<void> _backgroundLanRediscovery();
  bool get quickAdd;
  bool get classicBar;

  // Cross-mixin signatures for extracted part mixins.
  bool _eligibleForNonSteamFeed(GameDef d);
  List<String> sourcesOf(String game);
  Set<String> sourcesOff(String game);
  void rejudgeInternet();

  int get autoRefreshSeconds;
  String get debugGameKey;
  void _cancelLanRediscovery({bool markPending = false});
  void _scheduleLanRediscovery();
  void _cancelViewportRefresh();
  void _syncPeriodicViewportTimer();
  void _markViewportCacheDirty();
  void stopAllRefreshes();

  String countryNameOf(ListRow r);
  String antiCheatCellOf(ListRow r);
  String addonsCellOf(ListRow r);
  String limitsCellOf(ListRow r);
  bool get isWardogsGame;
  bool get isL4d2Game;
  bool get isHllGame;
  bool get l4d2OfficialFilterAvailable;
  int l4d2ValveClusterCount(String host);
  bool get geoRegionFilterAvailable;
  bool get splitEuRegions;
  bool get filterByCountry;
  bool get geoCountryFilterActive;
  bool get resetFiltersOnGameSwitch;
  bool Function(String host)? _activeGeoProbeFilter(GameDef d);
  String _normalizeGeoRegion(String raw);
  String _normalizeWardogsRegionLabel(String raw);
  void _triggerGeoFilterViewportRefresh();
  void syncHideFakePlayers({bool persist = false});
  void syncGeoSettings({bool persist = true});
  void _scheduleLiveOverlayExpiry();
  void _pauseVerdictExpiryTimer();
  void trackVerdictExpiryRow(ListRow r);
  void syncSessionVerdictToRow(ListRow r);
  int expireStaleVerdicts({int? nowUnixSec});

  Uint8List? _readBytes(String name, int max);
  bool _writeBytes(String name, List<int> bytes);
  void saved(String name, bool ok);
  void retrySaves();
  void _setting(String key, String value);
  void _saveMru();
  Map<String, String> _filterValues();
  void _saveFilters();
  void saveLists();
  void _saveIgnored();
  void saveHistory();
  bool _hidesIgnored(ListRow r);

  GameList? _touchInternet(String name);
  GameList _ensureInternet(String name);
  void _evictOldInternetLists();
  void scheduleSaveCache({String? game, int dirtyRows = 0});
  void saveCache();
  void _saveCacheNow({required bool syncWrite});
  void flushCache();
  void _loadCache();
  bool _loadDeferredGame(String name);
  void _completeDeferredCacheLoad();

  void setTab(ServersTab t);
  String get game;
  (String tier, String region)? _wardogsPathOf(String entry);
  String realName(String name);
  GameList? get internetList;
  String? chosenNameOf(String name);
  void chooseGame(String name);
  void selectSidebarGame(String entry);
  String get activeSidebarGame;
  void setFilters({
    String? name,
    String? map,
    String? version,
    String? mode,
    String? geoRegion,
    String? geoCountry,
    int? latency,
    int? minPlayers,
    int? maxPlayers,
    bool clearMinPlayers = false,
    bool clearMaxPlayers = false,
    bool? notFull,
    bool? noPassword,
    bool? noBots,
    bool? wdLimitedGear,
    bool? wdInfantryOnly,
    bool? wdHardcore,
    bool? l4d2Official,
    bool? dead,
    bool? fake,
  });
  void catalogChanged();
  void used(String game);
  List<String> _keys(String setting);
  String? _keyOf(String game);
  void pickGame(String game);
  bool get scanInstalledOnly;

  List<MapEntry<String, int>> _modsOf(String real);
  void openOnly(String entry);
  String? countOf(String game);
  void _clearIconCaches();
  void _clearTurnIconCache();
  String iconOf(String game, [String folder = '', String entry = '']);
  String _cellOf(ServerRow row);

  bool get _isWardogsRateLimited;
  void _wakeWardogsWaiters();
  ServerRecord _mergeWardogsCachedDetail(ServerRecord f);
  bool isWardogsRow(ListRow r);
  WardogsDetail? _cachedWardogsDetail(String key);
  Future<WardogsDetail?> fetchWardogsDetail(
    ListRow r, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    bool Function()? cancelled,
  });
  Future<({int asked, int answered, bool rateLimited})> _runWardogsDetailBatch(
    Iterable<ListRow> rows, {
    required bool forceRefresh,
    bool Function(ListRow r)? forceRefreshFor,
    required bool Function() cancelled,
    void Function(int asked, int answered)? onProgress,
    void Function(ListRow r, WardogsDetail? detail)? onRowDone,
    bool setRateLimitNote = true,
  });

  ListRow? get selected;
  List<ListRow> get selection;
  void select(ListRow? r);
  void _pruneMulti();

  /// Seconds since the stored time [then]. A time ahead of the clock (the system clock was set back, L32a) counts as
  /// long ago: a refresh is then due once, never held back for the size of the correction.
  int _age(DateTime then, {DateTime? at}) {
    final s = (at ?? now()).difference(then).inSeconds;
    return s < 0 ? 1 << 31 : s;
  }

  final LinkedHashMap<String, (WardogsDetail, Duration)> _wardogsDetailCache =
      LinkedHashMap<String, (WardogsDetail, Duration)>();
  /// The detail lookups under way, each with the cancel checks of everyone who waits for it.
  final Map<String, _WardogsModelFlight> _wardogsDetailInFlight = <String, _WardogsModelFlight>{};
  Duration? _wardogsBlockedUntil;
  final Queue<Completer<void>> _wardogsFetchWaiters = Queue<Completer<void>>();
  static const int wardogsBatchMaxRows = 60;

  /// The first row the list shows on this tab (L24). The list tells every move: the wheel, the keys, the scroll bar, and
  /// when it follows the chosen row through a new sort, a filter or streaming rows. Saved with the next batch, so the next
  /// start shows the list where it stood, also after an end that was not clean.
  void setScroll(int first) {
    if (scroll[tab] == first) {
      return;
    }
    scroll[tab] = first;
    settings.set('srv.scroll.${tab.id}', '$first');
    _save();
  }

  void _changed({bool view = true, bool rows = true, bool sortOnly = false, bool flipOnly = false, bool narrow = false}) {
    if (_disposed) {
      return;
    }
    if (view) {
      _viewStructureGen++;
      _narrowOnly = narrow;
      if (sortOnly && !_viewDirty) {
        _sortOnly = true;
        _flipOnly = flipOnly;
        _viewDirty = true;
      } else {
        _sortOnly = false;
        _flipOnly = false;
        _viewDirty = true;
        _patch = null;
        _touchedRows.clear();
        _counts = null;
        _fakeMatchesCache = null;
        _fakeMatchRows = null;
        // the choices come from the rows alone (and the chosen version): a new sort or filter keeps them
        if (rows) {
          _versions = null;
          _modes = null;
          _geoCountries = null;
          _listGames = null;
        }
      }
      // the sorted view, counts and choices before the next frame, once per burst of changes (L0: a frame only draws)
      if (!_prepare) {
        _prepare = true;
        scheduleMicrotask(() {
          _prepare = false;
          if (!_disposed) {
            counts;
            _noteGames();
          }
        });
      }
    }
    notifyListeners();
  }

  bool _prepare = false;

  /// Redraws footer notices without rebuilding or re-sorting the server list view.
  void noteOnly({bool notify = true}) {
    if (_disposed) {
      return;
    }
    progressTick.value++;
    if (notify) {
      _changed(view: false);
    }
  }

  /// Rows changed in place (details answers).
  void touched() {
    _entryMutRev++;
    _clearTurnIconCache();
    // 08 G57a: the game files read again in place (01 rule 11c) are followed by whoever tells the model
    if (_catalogSeen != catalog.generation) {
      catalogChanged();
      return;
    }
    _viewRebuildReason = 'touched';
    _changed();
  }

  /// L0: the rows changed (stream flush, tracking answers): only the parts that show rows listen ([rowsTick]): the list,
  /// the count line, the nav count. The rest of the window is not rebuilt.
  final ValueNotifier<int> rowsTick = ValueNotifier<int>(0);

  /// L0: scan status, source progress, and probe progress ticks (decoupled from [rowsTick] so [ServerList] does not rebuild on progress updates).
  final ValueNotifier<int> progressTick = ValueNotifier<int>(0);

  int _viewStructureGen = 0;

  /// Monotonic counter bumped whenever view membership, ordering, or counts may have changed (not on pure in-place [rowTouched]).
  int get viewStructureGen => _viewStructureGen;

  int _touchGen = 0;

  /// Monotonic counter stamped onto [ListRow.touchGen] by [rowTouched].
  int get touchGen => _touchGen;

  void rowsTouched() => _rowsChanged(null);

  /// A single row changed in place (details tracker tick): when the active view already holds [r], updates it in place
  /// without re-sorting, moving, or evicting the selected row under the cursor.
  void rowTouched(ListRow r, {bool fakeChanged = false, bool occupancyChanged = false}) {
    if (_disposed) {
      return;
    }
    if (tab == ServersTab.internet) {
      final rows = internetList?.rows;
      if (rows == null) {
        return;
      }
      final at = r.no;
      final inList = (at >= 0 && at < rows.length && identical(rows[at], r)) || rows.any((x) => identical(x, r));
      if (!inList) {
        return;
      }
      if (fakeChanged) {
        internetList?.bump();
      }
    }
    final modeChanged = r.modeDirty;
    if (modeChanged) {
      r.modeDirty = false;
      _modes = null;
    }
    final versionChanged = r.versionDirty;
    if (versionChanged) {
      r.versionDirty = false;
      _versions = null;
    }
    final isSelectedRow = r.key == _sel[tab];
    if (occupancyChanged && isSelectedRow) {
      _anchoredOccupancyKey = r.key;
    }
    final reevalUnselectedOccupancy = occupancyChanged &&
        !isSelectedRow &&
        (fNoBots || fNotFull || fMinPlayers != null || fMaxPlayers != null || sortColumn == 'players');
    if (!fakeChanged && !reevalUnselectedOccupancy && !_viewDirty) {
      if (_visibleStatsDirty) {
        _recomputeVisibleStats();
      }
      if (r.statsEpoch == _viewEpoch) {
        _touchedRows.add(r);
        _syncRowVisibleStats(r);
        r.touchGen = ++_touchGen;
        rowsTick.value++;
        if (modeChanged || versionChanged) {
          notifyListeners();
        }
        return;
      }
    }
    _rowsChanged(<ListRow>[r]);
    if (modeChanged || versionChanged || fakeChanged) {
      notifyListeners();
    }
  }

  /// [changed]: the only rows that changed since the view was built (a stream flush); null: any row may have.
  void _rowsChanged(Iterable<ListRow>? changed, {String reason = 'scan'}) {
    if (_disposed) {
      return;
    }
    if (reason == 'viewport' || reason == 'scan' || reason == 'quickRefresh') {
      _reanchorGuardMono = _mono();
    }
    _viewRebuildReason = reason;
    _narrowOnly = false;
    _sortOnly = false;
    _flipOnly = false;
    if (changed == null) {
      _patch = null;
      _touchedRows.clear();
      _fakeMatchesCache = null;
      _fakeMatchRows = null;
    } else if (!_viewDirty) {
      _patch = Set<ListRow>.identity()..addAll(changed);
    } else {
      _patch?.addAll(changed);
    }
    _viewDirty = true;
    _viewStructureGen++;
    _counts = null;
    // the choices are made when a filter box asks (not per flush: rowsTick redraws no filter box)
    _versions = null;
    _modes = null;
    _geoCountries = null;
    // 05 L29c: an answer can move an entry to another game entry
    _listGames = null;
    if (tab == ServersTab.lists || tab == ServersTab.history) {
      _entryMutRev++;
    }
    if (!_prepare) {
      _prepare = true;
      scheduleMicrotask(() {
        _prepare = false;
        if (!_disposed) {
          counts;
        }
      });
    }
    rowsTick.value++;
    // 05 L29c: the sidebar listens to the whole model, not to rowsTick: tell it when its games or counts moved
    if (_gamesSig != null && _noteGames()) {
      notifyListeners();
    }
  }

  /// The sidebar games of Lists and History with their counts as one text; true when it changed since the last call.
  bool _noteGames() {
    if (tab != ServersTab.lists && tab != ServersTab.history) {
      _gamesSig = null;
      return false;
    }
    final sig = [for (final g in listGames) '$g=${countOf(g)}'].join('|');
    final changed = _gamesSig != null && sig != _gamesSig;
    _gamesSig = sig;
    return changed;
  }

  String? _gamesSig;

  @override
  void dispose() {
    flushCache();
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    _disposed = true;
    _rowRefreshGen++;
    _rowRefreshInFlight.clear();
    _pendingCacheSlices.clear();
    _inFlightCacheSlices.clear();
    _serializedCacheSlices.clear();
    _wardogsDetailCache.clear();
    _wardogsDetailInFlight.clear();
    _wardogsBlockedUntil = null;
    _wakeWardogsWaiters();
    _completeDeferredCacheLoad();
    _auto?.cancel();
    _auto = null;
    _autoRefreshActive = false;
    _cancelViewportRefresh();
    _cancelLanRediscovery(markPending: false);
    _unfocusPauseTimer?.cancel();
    _unfocusPauseTimer = null;
    _viewportIpOffset.clear();
    for (final g in _internet.values) {
      final s = g._stream;
      if (s != null) {
        s.timer?.cancel();
        s.timer = null;
        g._stream = null;
      }
    }
    final ls = lan._stream;
    if (ls != null) {
      ls.timer?.cancel();
      ls.timer = null;
      lan._stream = null;
    }
    _liveOverlayTimer?.cancel();
    _liveOverlayTimer = null;
    _overlayPauseStartedMono = null;
    _liveOverlayRows.clear();
    _verdictExpiryTimer?.cancel();
    _verdictExpiryTimer = null;
    _scheduledVerdictWallSec = null;
    _scheduledVerdictMono = null;
    _scheduledVerdictDelayMs = null;
    _verdictExpiryRows.clear();
    sessionVerdicts.clear();
    trackingPolicyTick.dispose();
    hideFakePlayersTick.dispose();
    rowsTick.dispose();
    progressTick.dispose();
    super.dispose();
  }
}

/// State of the Servers window: tabs, lists, filters, scans, history, sidebar. No widgets.
class ServersModel extends _ServersModelBase
    with
        _ServersModelStorage,
        _ServersModelCache,
        _ServersModelSources,
        _ServersModelLifecycle,
        _ServersModelMeta,
        _ServersModelCatalog,
        _ServersModelIcons,
        _ServersModelWardogs,
        _ServersModelSelection,
        _ServersModelFilter,
        _ServersModelScan,
        _ServersModelLists {
  ServersModel({
    required super.catalog,
    required super.net,
    required super.settings,
    required super.fs,
    required super.userDir,
    super.save,
    super.now,
    super.mono,
    super.queryResolve,
  }) {
    _load();
  }

  static const int maxCachedGameLists = _ServersModelBase.maxCachedGameLists;
  static const (String, bool) historySortDefault = _ServersModelBase.historySortDefault;
  static const Duration rowRefreshCooldown = _ServersModelBase.rowRefreshCooldown;
  static const Duration noticeFor = _ServersModelBase.noticeFor;
  static int get viewWork => _ServersModelBase.viewWork;
  static set viewWork(int v) => _ServersModelBase.viewWork = v;
  static const String notKept = _ServersModelBase.notKept;
  static const String hideFakePlayersKey = _ServersModelBase.hideFakePlayersKey;
  static const String resetFiltersOnGameSwitchKey = _ServersModelBase.resetFiltersOnGameSwitchKey;
  static const int cacheSlice = _ServersModelBase.cacheSlice;
  static List<int>? get cacheTurns => _ServersModelBase.cacheTurns;
  static set cacheTurns(List<int>? v) => _ServersModelBase.cacheTurns = v;
  static int get cacheFileMax => _CacheJob.fileMax;
  static set cacheFileMax(int v) => _CacheJob.fileMax = v;
  static List<int> cacheBytes(List<(String, String, int, List<ServerRecord>)> lists) => _ServersModelBase.cacheBytes(lists);
  static Object? _recordJson(Object? o) => _ServersModelBase._recordJson(o);
  static (String, String) realOf(String name) => _ServersModelBase.realOf(name);
  static const String modSep = _ServersModelBase.modSep;
  static const int recentMax = _ServersModelBase.recentMax;
  static const String allGamesChoice = _ServersModelBase.allGamesChoice;
  static String proposedName(ServerRecord r) => _ServersModelBase.proposedName(r);
  static bool Function(String name)? get iconExists => _ServersModelBase.iconExists;
  static set iconExists(bool Function(String name)? v) => _ServersModelBase.iconExists = v;
  static const String lanScanStatus = _ServersModelBase.lanScanStatus;
  static const Duration streamFlushEvery = Duration(milliseconds: 250);
  static const Duration streamFlushLargeEvery = Duration(milliseconds: 500);
  static const int streamFlushLargeThreshold = 5000;
  static List<int>? flushMicros;
  static Map<String, int>? endMicros;
  static const String favorites = 'Favorites';
  static const String listsFull = _ServersModelBase.listsFull;

  /// Formats an integer with comma thousands separators (for example 13,862).
  static String formatCount(int n) {
    final neg = n < 0;
    final s = '${neg ? -n : n}';
    if (s.length <= 3) {
      return neg ? '-$s' : s;
    }
    final sb = StringBuffer();
    if (neg) {
      sb.write('-');
    }
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) {
        sb.write(',');
      }
      sb.write(s[i]);
    }
    return sb.toString();
  }

  static String _countedGrouped(int n, String one) => '${formatCount(n)} ${n == 1 ? one : '${one}s'}';

  @override
  (String, String?) get countLine {
    final at = switch (tab) {
      ServersTab.internet => internetList?.at,
      ServersTab.lan => lan.at,
      _ => _entryRefreshed[_entryKey(tab)],
    };
    String two(int n) => n.toString().padLeft(2, '0');
    final time = at == null ? '-' : '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    if (tab == ServersTab.lists) {
      final l = view;
      final games = {
        for (final r in l)
          if (r.rec.game.isNotEmpty) r.rec.game.toLowerCase(),
      }.length;
      return ('${_countedGrouped(l.length, 'server')} in ${_countedGrouped(games, 'game')}   Last updated: $time', null);
    }
    final (shown, fakes) = counts;
    final link = fakes > 0 ? '${formatCount(fakes)} fake hidden' : null;
    return ('${_countedGrouped(shown, 'server')}${link != null ? ' ($link)' : ''}   Last updated: $time', link);
  }
}
