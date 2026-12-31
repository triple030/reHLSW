import 'package:rehlsw_core/rehlsw_core.dart';

/// Everything the Servers window asks of the network (tests give a fake).
abstract class ServerNet {
  /// Internet list of a game (masters, then the servers); [progress] gets asked and answered servers.
  /// [off]: sources the user switched off for the game (not asked, 03 rule 65).
  /// [listed] and [found] stream the rows (05 L0): the source lists as they come, then each answer.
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
  });

  /// Local ban/allow list of proven fake servers; null in test fakes.
  BanList? get bans => null;

  /// Refreshes the shared remote banlist asynchronously (fail-open); returns true when loaded entries changed.
  Future<bool> refreshRemoteBanlist({bool force = false}) async => false;

  /// Enables or disables the shared remote banlist layer immediately.
  void setRemoteBanlistEnabled(bool enabled) {}

  /// Refreshes the static feed index asynchronously (fail-open); returns true when the set of feed games changed.
  Future<bool> refreshFeedIndex({bool force = false}) async => false;

  /// True when the static feed index lists [gameKey] as available.
  bool hasFeedGame(String gameKey) => false;

  /// Returns the cached static feed snapshot timestamp for [d], or null when none is loaded.
  DateTime? feedSnapshotUpdated(GameDef d) => null;

  /// Runs the local client observer (P2-P6) after a scan finishes, no-op in test fakes.
  Future<ClientObserveResult?> observe(
    List<ServerRecord> rows, {
    String game = '',
    List<Seen> playerSnaps = const [],
    Map<String, int> steamPlayers = const {},
    bool Function()? cancelled,
    void Function()? onUpdated,
  }) async => null;

  /// The listed servers again, without the masters (L26).
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  });

  /// Rate-limit-safe viewport refresh for visible desktop UDP servers.
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) => requery(d, eps, found: found, cancelled: cancelled);

  /// Attaches a shared A2S challenge cache for bulk and viewport requeries (no-op when unused).
  void attachChallengeCache(A2sChallengeCache cache) {}

  /// One server, identified by its answer when the game is not known.
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport);

  /// Details: info, players, rules (area 06).
  Future<LiveResult> live(GameDef d, String host, int port, int qport);

  /// The details band's tracking of one server (06 S13); null: this network has none (the band ticks instead).
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  });

  /// Refresh all: clears cached master answers so the next scan fetches a fresh list.
  void clearMasters();

  /// Bytes and packets of every query, master, list and rcon call (03 rule 70); null in tests without a network.
  Traffic? get traffic;

  /// Core query environment for live master server tests; null in fake test networks.
  QueryEnv? get queryEnv => null;

  /// This network can ask a server of [d]; false: its rows keep what is known of them.
  bool canAsk(GameDef? d) => true;

  /// The servers of [d] cannot be listed here and need the desktop app. Never on the desktop itself.
  bool desktopOnly(GameDef? d) => false;

  /// Single server queries of this network; null: it has none (fakes, a browser).
  Queries? get queries => null;

  /// The Doom carrier that answered an address, '' when not known (07 J13b).
  String carrierOf(String host, int port) => '';

  /// Fetches reHLDSWON rules metadata for a GoldSrc server; null if absent or unsupported.
  Future<RehldsWonInfo?> rehldsWonInfo(
    String host,
    int port, {
    bool tryA2s = false,
    int serverProto = 0,
    int timeoutMs = 500,
  }) async => null;

  /// Fetches detail metadata (weather, rules, fresh player counts) for one WARDOGS server via HTTPS; null on failure.
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    void Function(int seconds)? onRetryAfter,
  }) async => null;

  /// Evicts any core-level cached detail for one WARDOGS server key so the next fetch reads fresh data.
  void evictWardogsDetail(String serverKey) {}

  bool hasSource(GameDef d);

  /// One LAN search (area 09) over [games]; the rows found.
  /// [found] gets each row as soon as it is known.
  Future<List<ServerRecord>> lanSearch(
    List<GameDef> games, {
    void Function(String)? status,
    void Function(ServerRecord row)? found,
    bool Function()? cancelled,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  });

  /// Computers and servers the LAN search remembers (`lan.knownHosts`, `lan.knownServers`).
  (String, String) get lanKnown;

  /// True when this computer has no usable own network after the last search (05 L24i).
  bool get lanNetworkDown;

  /// Monotonic counter incremented when local LAN network interfaces change.
  int get lanNetworkEpoch => 0;
}

/// The Steam Web API key as a scan uses it (03 rule 48): 32 hex characters, else none.
String steamKeyOf(String? raw) {
  final k = (raw ?? '').trim();
  return RegExp(r'^[0-9A-Fa-f]{32}$').hasMatch(k) ? k : '';
}

/// REHLSW_STEAM_KEY (fallback LB_STEAM_KEY) when it is a key, else the saved one (03 rule 48).
String steamKeyFrom(String? environment, String? saved) {
  final e = steamKeyOf(environment);
  return e.isNotEmpty ? e : steamKeyOf(saved);
}

/// Returns true when [raw] explicitly disables the built-in static feed (`off` or `none`).
bool isFeedDisabled(String? raw) {
  final t = (raw ?? '').trim().toLowerCase();
  return t == 'off' || t == 'none';
}

/// Validates a static Steam server list feed URL; returns empty string when blank, disabled, or invalid.
String feedUrlOf(String? raw) => normalizeFeedUrl(raw ?? '') ?? '';

/// REHLSW_STEAM_FEED_URL (fallback LB_STEAM_FEED_URL) when valid (or disabled via `off`/`none`), else the saved setting, else [defaultSteamFeedUrl].
String feedUrlFrom(String? environment, String? saved) {
  final envTrim = (environment ?? '').trim();
  if (envTrim.isNotEmpty) {
    if (isFeedDisabled(envTrim)) return '';
    final e = feedUrlOf(envTrim);
    if (e.isNotEmpty) return e;
  }
  final savedTrim = (saved ?? '').trim();
  if (savedTrim.isNotEmpty) {
    if (isFeedDisabled(savedTrim)) return '';
    final s = feedUrlOf(savedTrim);
    if (s.isNotEmpty) return s;
  }
  return feedUrlOf(defaultSteamFeedUrl);
}
