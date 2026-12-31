import 'dart:async';
import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'server_net.dart';

/// Check runs only (`--show=perf-stream`): a network that streams [count] made-up rows like a big scan (05 L0): the list after
/// 200 ms, then 25 answers every 16 ms. Nothing goes on the wire.
class PerfNet implements ServerNet {
  PerfNet({this.count = 10000});

  final int count;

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
    final rnd = Random(7);
    final rows = [
      for (var i = 0; i < count; i++)
        ServerRecord(
          name: 'Server ${i + 1} ${['CTF', 'FFA', 'Duel', 'Instagib'][i % 4]}',
          game: d.name,
          players: rnd.nextInt(17),
          max: 16,
          map: 'q3dm${1 + i % 19}',
          pingMs: 10 + rnd.nextInt(250),
          host: '10.${i ~/ 65000}.${(i ~/ 250) % 256}.${1 + i % 250}',
          port: 27960,
          mode: 'FFA',
          version: '1.32c',
        ),
    ];
    status?.call('Asking the master servers');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (cancelled?.call() ?? false) {
      return InternetResult(const []);
    }
    listed?.call(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
    var n = 0;
    while (n < rows.length) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (cancelled?.call() ?? false) {
        return InternetResult(rows.take(n).toList());
      }
      for (final f in rows.skip(n).take(25)) {
        found?.call(f);
      }
      n += 25;
      progress?.call(rows.length, min(n, rows.length));
    }
    return InternetResult(rows);
  }

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async => const [];

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) async => const [];
  @override
  void attachChallengeCache(A2sChallengeCache cache) {}
  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) async => null;
  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async => LiveResult();
  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => null;
  @override
  void clearMasters() {}
  @override
  Traffic? get traffic => null;
  @override
  BanList? get bans => null;
  @override
  Future<bool> refreshRemoteBanlist({bool force = false}) async => false;
  @override
  void setRemoteBanlistEnabled(bool enabled) {}
  @override
  Future<bool> refreshFeedIndex({bool force = false}) async => false;
  @override
  bool hasFeedGame(String gameKey) => false;
  @override
  DateTime? feedSnapshotUpdated(GameDef d) => null;
  @override
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) async => null;
  @override
  QueryEnv? get queryEnv => null;
  @override
  Queries? get queries => null;
  @override
  String carrierOf(String host, int port) => '';
  @override
  bool canAsk(GameDef? d) => true;

  @override
  bool desktopOnly(GameDef? d) => false;
  @override
  Future<RehldsWonInfo?> rehldsWonInfo(
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) async => null;
  @override
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    void Function(int seconds)? onRetryAfter,
  }) async => null;

  @override
  void evictWardogsDetail(String serverKey) {}
  @override
  bool hasSource(GameDef d) => true;
  @override
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  }) async => const [];
  @override
  (String, String) get lanKnown => ('', '');

  @override
  bool get lanNetworkDown => false;

  @override
  int get lanNetworkEpoch => 0;
}

/// Check runs only (`--show=list-streaming`, `--show=band-long-name`): the design's rows of a scan in progress, answers that
/// never finish, a long named CS2 server without cvars. Nothing goes on the wire.
class DemoNet extends PerfNet {
  DemoNet() : super(count: 0);

  static const List<(String, String, int, int, String, int, String)> rows = [
    ('Frag Fest #1', 'FFA', 0, 16, 'q3dm17', 18, '203.0.113.10:27960'), ('Quake Classics', 'CTF', 9, 16, 'q3ctf4', 21, '203.0.113.21:27962'),
    ('Old School Tourney', 'Tourney', 7, 16, 'q3tourney4', 31, '203.0.113.11:27961'), ('Midnight Duel', 'FFA', 16, 16, 'q3dm13', 34, '203.0.113.22:27960'),
    ('^1Red^7 Rail Arena', 'CTF', 12, 16, 'q3dm6', 44, '203.0.113.12:27962'), ('Team Arena Retro', 'Tourney', 6, 16, 'pro-q3tourney7', 47, '203.0.113.23:27961'),
    ('CPMA Duel EU', 'FFA', 4, 16, 'q3ctf4', 57, '203.0.113.13:27960'), ('q3 LAN Relay', 'CTF', 13, 16, 'q3dm1', 60, '203.0.113.24:27962'),
    ('Instagib Madness', 'Tourney', 11, 16, 'q3dm13', 70, '203.0.113.14:27961'), ('Weekend Warriors', 'FFA', 3, 16, 'ztn3tourney1', 73, '203.0.113.25:27960'),
    ('Clan Base CTF', 'CTF', 1, 16, 'pro-q3tourney7', 83, '203.0.113.15:27962'), ('Excessive Plus', 'Tourney', 10, 16, 'q3dm17', 86, '203.0.113.26:27961'),
    ('Newbie Friendly FFA', 'FFA', 8, 16, 'q3dm1', 96, '203.0.113.16:27960'), ('Vanilla Quake Only', 'CTF', 0, 16, 'q3tourney4', 99, '203.0.113.27:27962'),
    ('Rocket Arena 3', 'Tourney', 15, 16, 'ztn3tourney1', 109, '203.0.113.17:27961'), ('North Duel League', 'FFA', 7, 16, 'q3dm6', 112, '203.0.113.28:27960'),
    ('OSP TDM Night', 'CTF', 5, 16, 'q3dm17', 122, '203.0.113.18:27962'), ('Railgun Heaven', 'Tourney', 14, 16, 'q3ctf4', 125, '203.0.113.29:27961'),
    ('Defrag Run Server', 'FFA', 12, 16, 'q3tourney4', 135, '203.0.113.19:27960'), ('Freeze Tag Fun', 'Tourney', 2, 16, 'q3dm6', 148, '203.0.113.20:27961'),
  ];

  /// Rows (1-based, design order) that answer; 11 and 16 stay silent (no answer), the rest pending.
  static const Set<int> answering = {1, 3, 4, 6, 7, 9, 10, 12, 13};
  static const Set<int> silentRows = {11, 16};

  static ServerRecord record(GameDef d, int i) {
    final (name, mode, pl, mx, map, ping, ip) = rows[i];
    final p = ip.split(':');
    return ServerRecord(name: name, game: d.name, players: pl, max: mx, map: map, pingMs: ping, host: p[0], port: int.parse(p[1]), mode: mode, version: '1.32c',
        password: const {2, 11, 14}.contains(i + 1));
  }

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
    // the source list with its fields (as Steam rows), then the answers; the pass never ends (a scan in progress)
    listed?.call([
      for (var i = 0; i < rows.length; i++)
        if (!answering.contains(i + 1)) record(d, i).copyWith(pingMs: 0, version: ''),
    ]);
    for (var i = 0; i < rows.length; i++) {
      if (answering.contains(i + 1)) {
        found?.call(record(d, i));
      }
    }
    progress?.call(1800, 420);
    await Completer<void>().future;
    return InternetResult(const []);
  }

  static const String longName = 'CS2 SURF #27 [RU] - CYBERSHOKE.NET [TIER 1-2 EASY] 128 TICK';

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    final r = LiveResult()
      ..info = ServerRecord(name: longName, game: d.name, players: 10, max: 10, map: 'de_dust2', pingMs: 39, host: host, port: port, password: true, version: '1.40.8.6')
      ..players = const [
        PlayerInfo('Ben', 31, '2:51:55'), PlayerInfo('Dana', 27, '1:49:42'), PlayerInfo('Hex', 22, '1:12:08'), PlayerInfo('Mynx', 19, '0:58:31'),
        PlayerInfo('rawr', 17, '0:47:19'), PlayerInfo('Zero_Cool', 15, '0:41:03'), PlayerInfo('d3ath', 13, '0:33:47'), PlayerInfo('Otto', 6, '0:21:30'),
        PlayerInfo('plasmaboy', 8, '0:17:12'), PlayerInfo('Kaya', 11, '0:09:55'), PlayerInfo('Alex', 4, '0:02:41'),
      ];
    return r;
  }
}
