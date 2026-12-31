import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// A test that shows an open finding: skipped with [why], run (and failing) with QA_FINDINGS=1.
Object finding(String why) => Platform.environment['QA_FINDINGS'] == '1' ? false : 'finding $why';

/// The same for testWidgets (its skip takes no reason: the test name carries the finding id).
final bool skipFinding = Platform.environment['QA_FINDINGS'] != '1';

/// The real catalog of the repository.
final Catalog catalog = Catalog.build(DirCatalogFiles('../data'));

ServerRecord rec(String name, String host, int port, {String game = 'Quake 3 Arena', int players = 4, int max = 16, int ping = 40, int bots = 0, String map = 'q3dm6', String mode = 'FFA', bool password = false, String version = '1.32c'}) =>
    ServerRecord(name: name, game: game, players: players, max: max, map: map, pingMs: ping, host: host, port: port, bots: bots, mode: mode, password: password, version: version);

/// A network that answers from tables.
class FakeNet implements ServerNet {
  FakeNet({
    this.internet = const {},
    this.answers = const {},
    this.lan = const [],
    this.rehldsWon = const {},
    this.wardogsDetails = const {},
    this.onWardogsDetail,
    this.feedUsed = false,
    this.feedGames = const <String>{},
    this.onRefreshFeedIndex,
    this.onFeedSnapshotUpdated,
  });

  final bool feedUsed;
  Set<String> feedGames;
  Future<bool> Function(bool force)? onRefreshFeedIndex;
  DateTime? Function(GameDef d)? onFeedSnapshotUpdated;

  /// "host:port" to reHLDSWON metadata returned by [rehldsWonInfo] (LAN follow-up tests).
  final Map<String, RehldsWonInfo> rehldsWon;

  /// WARDOGS invite URL or server ID to detail payload returned by [wardogsDetail].
  final Map<String, WardogsDetail?> wardogsDetails;

  /// Optional custom handler for [wardogsDetail] (errors, delays, call counting).
  Future<WardogsDetail?> Function(String serverKey, bool forceRefresh)? onWardogsDetail;

  /// Optional HTTP status code callback for [wardogsDetail] (e.g. 429/403/503 rate-limit simulation).
  int? Function(String serverKey)? onWardogsDetailStatus;

  /// Optional Retry-After seconds callback for [wardogsDetail].
  int? Function(String serverKey)? onWardogsDetailRetryAfter;

  /// WARDOGS server keys requested via [wardogsDetail], in order.
  final List<String> wardogsDetailCalls = <String>[];

  /// WARDOGS server keys evicted via [evictWardogsDetail].
  final List<String> evictedWardogsKeys = <String>[];

  /// Count of [observe] calls made on this fake network.
  int observeCalls = 0;

  /// Thrown by [scan] when set.
  Object? scanError;

  /// Rows the LAN search finds.
  List<ServerRecord> lan;
  int lanSearches = 0;
  List<String> lanGames = const [];

  /// Game name to the rows of its Internet list.
  final Map<String, List<ServerRecord>> internet;

  /// "host:port" to the answer of a single query.
  final Map<String, ServerRecord> answers;
  int scans = 0, requeries = 0, viewportRequeries = 0, cleared = 0;
  List<Endpoint> lastViewportEndpoints = const <Endpoint>[];

  /// The per source report of every scan (03 rule 65), and what the last scan was given.
  List<SourceSeen> sources = const [];
  Set<String> lastOff = const {};
  String lastSource = '';
  final List<String> probed = <String>[];

  /// The game each probe was asked as ("" = detect).
  final List<String> probedAs = <String>[];
  Completer<void>? hold;

  /// Single queries (probe) wait for this.
  Completer<void>? probeHold;

  /// Further rules of every live answer (add-on cvars).
  List<(String, String)> moreRules = const <(String, String)>[];

  /// Live answers without rules (06 S9 empty Cvars).
  bool noRules = false;

  /// Servers asked for their live details, in order.
  final List<String> lives = <String>[];

  /// Live answers with this many players (scroll checks, 05 L34); 0: the two of the design.
  int players = 0;

  /// Streaming scans (05 L0): the list at once, the first half answers, the rest after [hold] (or [answerRest]).
  bool stream = false;

  /// Streaming scans: this many servers at the end of the list are listed by the master but never answer.
  int silentLast = 0;
  RowSink? _found;
  SourcesSink? _sourcesSink;
  ProbeProgress? _progressSink;
  final Set<String> _answered = <String>{};
  List<ServerRecord> _streamRows = const [];

  /// Emits live source status updates while [hold] is pending.
  void emitSources(List<SourceSeen> list) {
    sources = list;
    _sourcesSink?.call(list);
  }

  /// Emits live scan progress while [hold] is pending.
  void emitProgress(int asked, int answered) => _progressSink?.call(asked, answered);

  /// The rows not answered yet answer now; [fast]: with 1 ms.
  void answerRest({bool fast = false}) {
    for (final f in _streamRows) {
      if (_answered.add('${f.host}:${f.port}')) {
        _found?.call(fast ? f.copyWith(pingMs: 1) : f);
      }
    }
  }

  @override
  BanList? get bans => null;

  @override
  Future<bool> refreshRemoteBanlist({bool force = false}) async => false;

  @override
  void setRemoteBanlistEnabled(bool enabled) {}

  @override
  Future<bool> refreshFeedIndex({bool force = false}) =>
      onRefreshFeedIndex != null ? onRefreshFeedIndex!(force) : Future<bool>.value(false);

  @override
  bool hasFeedGame(String gameKey) => feedGames.contains(gameKey.trim().toLowerCase());

  @override
  DateTime? feedSnapshotUpdated(GameDef d) => onFeedSnapshotUpdated?.call(d);

  @override
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) async {
    observeCalls++;
    return null;
  }

  /// Cancellation predicate of the last [scan] call (for tests verifying Stop refresh).
  bool Function()? lastScanCancelled;

  /// Host filter predicate of the last [scan] call (for tests verifying region-filtered probing).
  bool Function(String host)? lastProbeHost;

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    scans++;
    lastOff = off;
    lastSource = d.onlineSource;
    lastScanCancelled = cancelled;
    lastProbeHost = probeHost;
    _sourcesSink = sources;
    _progressSink = progress;
    status?.call('Asking master.example.org');
    if (scanError != null) {
      throw scanError!;
    }
    var rows = List.of(internet[d.name] ?? const <ServerRecord>[]);
    if (this.sources.isNotEmpty) {
      sources?.call(this.sources);
    }
    if (stream) {
      listed?.call(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
      rows = rows.sublist(0, rows.length - silentLast);
      _found = found;
      _streamRows = rows;
      _answered.clear();
      for (final f in rows.take(rows.length ~/ 2)) {
        _answered.add('${f.host}:${f.port}');
        found?.call(f);
      }
      progress?.call(rows.length, rows.length ~/ 2);
      if (hold != null) {
        await hold!.future;
      }
      if (cancelled?.call() ?? false) {
        return InternetResult(const [], sources: this.sources);
      }
      answerRest();
      progress?.call(rows.length, rows.length);
      return InternetResult(rows, sources: this.sources, feedUsed: feedUsed);
    }
    progress?.call(rows.length + 5, 0);
    if (hold != null) {
      await hold!.future;
    }
    if (cancelled?.call() ?? false) {
      return InternetResult(const [], sources: this.sources);
    }
    progress?.call(rows.length + 5, rows.length);
    return InternetResult(rows, leftOut: 3, sources: this.sources, feedUsed: feedUsed);
  }

  @override
  void attachChallengeCache(A2sChallengeCache cache) {}

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    requeries++;
    final out = <ServerRecord>[];
    for (final e in eps) {
      final f = answers['${e.host}:${e.port}'];
      if (f != null) {
        out.add(f);
        found?.call(f);
      }
    }
    return out;
  }

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    viewportRequeries++;
    lastViewportEndpoints = List<Endpoint>.of(eps);
    final out = <ServerRecord>[];
    for (final e in eps) {
      final f = answers['${e.host}:${e.port}'];
      if (f != null) {
        out.add(f);
        found?.call(f);
      }
    }
    return out;
  }

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) async {
    probed.add('$host:$port');
    if (probeHold != null) {
      await probeHold!.future;
    }
    probedAs.add(d?.name ?? '');
    return answers['$host:$port'];
  }

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    lives.add('$host:$port');
    final r = LiveResult()..info = answers['$host:$port'];
    if (r.info != null) {
      r.players = players > 0
          ? [for (var i = 0; i < players; i++) PlayerInfo('Player $i', 40 - i % 40, '${i % 60}')]
          : [const PlayerInfo('Ben', 31, '28'), const PlayerInfo('Dana', 27, '35')];
      r.rules = noRules ? [] : [('sv_hostname', r.info!.name), ('timelimit', '15'), ('fraglimit', '30'), ('protocol', '68'), ...moreRules];
    }
    return r;
  }

  @override
  void clearMasters() => cleared++;

  @override
  Traffic? get traffic => null;

  @override
  QueryEnv? get queryEnv => null;

  @override
  Queries? get queries => null;

  @override
  String carrierOf(String host, int port) => '';
  @override
  bool canAsk(GameDef? d) => true;

  /// Games a page cannot list, as the web version tells them. None by default, as on the desktop.
  bool Function(GameDef d)? onDesktopOnly;

  @override
  bool desktopOnly(GameDef? d) => d != null && (onDesktopOnly?.call(d) ?? false);

  @override
  Future<RehldsWonInfo?> rehldsWonInfo(
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) async => rehldsWon['$host:$port'];

  @override
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    void Function(int seconds)? onRetryAfter,
  }) async {
    wardogsDetailCalls.add(serverKey);
    final status = onWardogsDetailStatus?.call(serverKey);
    if (status != null) {
      onStatus?.call(status);
      final retry = onWardogsDetailRetryAfter?.call(serverKey);
      if (retry != null) {
        onRetryAfter?.call(retry);
      }
      if (status < 200 || status > 299) {
        return null;
      }
    }
    if (onWardogsDetail != null) {
      return onWardogsDetail!(serverKey, forceRefresh);
    }
    return wardogsDetails[serverKey] ?? wardogsDetails[wardogsServerDetailId(serverKey)];
  }

  @override
  void evictWardogsDetail(String serverKey) {
    evictedWardogsKeys.add(serverKey);
  }

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => null;

  /// Cancellation predicate of the last [lanSearch] call (for tests verifying Stop refresh).
  bool Function()? lastLanCancelled;
  void Function(ServerRecord row)? _lanFound;

  /// Recorded two-tier parameters of every [lanSearch] call.
  final List<({bool includePingSweep, bool forcePingSweep})> lanSearchCalls =
      <({bool includePingSweep, bool forcePingSweep})>[];

  /// Active and peak concurrent [lanSearch] calls (verifies strict serialization).
  int _activeLanSearches = 0;
  int maxConcurrentLanSearches = 0;

  /// Emits one LAN server row while [lanHold] is pending.
  void emitLan(ServerRecord row) => _lanFound?.call(row);

  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  }) async {
    lanSearches++;
    lanSearchCalls.add((includePingSweep: includePingSweep, forcePingSweep: forcePingSweep));
    _activeLanSearches++;
    if (_activeLanSearches > maxConcurrentLanSearches) {
      maxConcurrentLanSearches = _activeLanSearches;
    }
    lanGames = [for (final g in games) g.name];
    lastLanCancelled = cancelled;
    _lanFound = found;
    status?.call('Looking for computers');
    try {
      final hold = lanHold;
      if (hold != null) {
        await hold.future;
      }
      if (cancelled?.call() ?? false) {
        return const [];
      }
      for (final r in lan) {
        found?.call(r);
      }
      if (lanError != null) {
        throw lanError!;
      }
      return lanEndEmpty ? const [] : List.of(lan);
    } finally {
      _activeLanSearches--;
    }
  }

  /// The search reports its rows only through found.
  bool lanEndEmpty = false;

  /// The LAN search waits for this, then fails with [lanError] when set.
  Completer<void>? lanHold;
  Object? lanError;

  /// No usable own network (05 L24i).
  bool lanDown = false;

  @override
  bool get lanNetworkDown => lanDown;

  int lanEpoch = 0;

  @override
  int get lanNetworkEpoch => lanEpoch;

  @override
  (String, String) get lanKnown => ('192.168.1.20', 'q3@192.168.1.20:27960');

  @override
  bool hasSource(GameDef d) => d.onlineSource.isNotEmpty;
}

/// A model on memory files and the fake network.
ServersModel model({FakeNet? net, plat.Settings? settings, plat.MemFs? fs, DateTime Function()? now, Duration Function()? mono}) => ServersModel(
  catalog: catalog,
  net: net ?? FakeNet(),
  // tests measure the design 1:1: the Compact preset (13 S75);
  // Hide unresponsive off (its default is on, 05 L9): the fixtures hold silent and ping 0 rows the tests count
  settings: settings ??
      (plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false)),
  fs: fs ?? plat.MemFs(),
  userDir: '/user',
  now: now,
  mono: mono,
);

/// The whole app window at 1200 x 744.
Future<void> pumpApp(WidgetTester tester, ServersModel m, {UiSettings? ui, FakeLauncher? launcher, MemStore? store, List<JoinEntry> entries = const [], JoinSystem? system, Stream<String>? links, RconOpen? rconOpen, Size size = const Size(1200, 744), bool startNotices = false, AppLibrary? library}) async {
  GameIcon.dir = '../assets/icons/games';
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RehlswApp(
      ui: ui ?? UiSettings(m.settings),
      model: m,
      launcher: launcher ?? FakeLauncher(),
      store: store ?? MemStore(),
      entries: entries,
      system: system ?? FakeSystem(),
      links: links,
      rconOpen: rconOpen,
      startNotices: startNotices,
      library: library,
    ),
  );
  await tester.pump();
}

/// A widget alone in the dark theme with an overlay (tooltips, menus).
class RehlswHost extends StatelessWidget {
  const RehlswHost({super.key, required this.child, this.colors});
  final Widget child;

  /// The skin's colours (null: reHLSW Dark).
  final RehlswColors? colors;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: RehlswTheme(
      colors: colors ?? RehlswColors.dark,
      child: Overlay(initialEntries: [OverlayEntry(builder: (_) => Center(child: child))]),
    ),
  );
}

/// The file dialog answer, job objects and running names by hand.
class FakeSystem implements JoinSystem {
  String? picked;
  final FakeJob job = FakeJob();
  bool withJob = true;
  Set<String> names = <String>{};
  bool? Function(int appId, String exePath, String modFolder)? steamRunning;
  @override
  Future<String?> pickExe(String title) async => picked;
  @override
  JobObject? jobFor(int pid) => withJob ? job : null;
  @override
  Set<String> runningNames() => names;
  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) =>
      steamRunning?.call(appId, exePath, modFolder);
}

class FakeJob implements JobObject {
  int active = 1;
  bool closed = false;
  @override
  int activeProcesses() => active;
  @override
  void close() => closed = true;
}

/// Records starts and links instead of running anything.
class FakeLauncher implements PidLauncher {
  @override
  int? lastPid = 4242;

  final List<LaunchSpec> started = <LaunchSpec>[];
  final List<String> opened = <String>[];
  String? fail;

  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return fail;
  }

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return fail;
  }
}

class MemStore implements ProtectedStore {
  final Map<String, String> data = <String, String>{};
  @override
  String? read(String name) => data[name];
  @override
  bool write(String name, String value) {
    data[name] = value;
    return true;
  }

  @override
  void remove(String name) => data.remove(name);
}
