import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter/foundation.dart';
import 'package:rehlsw_core/io.dart' show FirewallDiagnosis, IoLibFs, UpnpIgdClient, UpnpLeaseManager, checkLocalFirewall;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'desktop_platform.dart';
import 'error_log.dart';
import 'mono.dart';
import 'rcon_link.dart';
import 'rcon_log_helper.dart';
import 'rows.dart';
import 'shutdown_hooks.dart';

export 'rcon_link.dart';
export 'rcon_log_helper.dart';

part 'rcon_admin_ext.dart';
part 'rcon_live_log_ext.dart';

enum RconState { off, connecting, connected }

/// The rcon band (12-rcon R15 to R34, R42): one server, its password, console, chat, players, maps, bans, live log, stats.
/// Whether two [RconPlayer] snapshots identify the same player on a server (survives renames when ID or address matches).
bool rconSamePlayer(RconPlayer a, RconPlayer b) {
  final aid = a.id.trim(), bid = b.id.trim();
  if (aid.startsWith('EA_') && bid.startsWith('EA_') && rconBannableId(aid) && rconBannableId(bid)) {
    return aid == bid;
  }
  if (a.slot != b.slot) {
    return false;
  }
  if (aid.isNotEmpty && bid.isNotEmpty && rconBannableId(aid) && rconBannableId(bid)) {
    return aid == bid;
  }
  final aa = a.address.trim(), ba = b.address.trim();
  if (aa.isNotEmpty && ba.isNotEmpty) {
    return aa == ba;
  }
  return a.name == b.name;
}

class RconController extends ChangeNotifier {
  RconController({
    required this.catalog,
    required ProtectedStore store,
    required this.open,
    this.matches,
    this.onVersion,
    this.onChanged,
    this.onAdminAlert,
    this.onRulesRefresh,
    this.isTrafficPausedCallback,
    String? dataDir,
    LibFs? fs,
    UpnpIgdClient? upnpClient,
    Future<FirewallDiagnosis> Function({required int port, String protocol})? firewallChecker,
    this.noLogTimeout = const Duration(seconds: 15),
    this.relogCooldown = const Duration(seconds: 5),
    this.adminAlertCooldown = const Duration(seconds: 5),
    RconDiskArchiver? archiver,
    RconHistoryStore? historyStore,
    this.openFolder,
  }) : passwords = RconPasswords(store),
       _dataDir = dataDir ?? (matches == null ? '' : rconParentDir(matches.folder)),
       _fs = fs ?? matches?.fs,
       _upnpClient = upnpClient ?? UpnpIgdClient(),
       _firewallChecker = firewallChecker ?? checkLocalFirewall {
    logAddress = passwords.logAddress();
    logBindPort = passwords.logBindPort();
    logMode = passwords.logMode();
    upnpEnabled = store.read(_kUpnp) == '1';
    relogOnMapChange = store.read(_kRelog) == '1';
    archiveLogs = store.read(_kArchive) == '1';
    startLogOnConnect = store.read(_kStartLogOnConnect) == '1';
    autoStatus = store.read(_kAutoStatus) == '1';
    final savedSec = int.tryParse(store.read(_kAutoStatusSec) ?? '');
    if (savedSec != null) {
      autoStatusSeconds = savedSec.clamp(5, 600);
    }
    final savedSplit = double.tryParse(store.read(_kUndockSplit) ?? '');
    if (savedSplit != null && savedSplit.isFinite) {
      undockedSplitRatio = savedSplit.clamp(0.20, 0.90);
    }
    _archiver = archiver ?? RconDiskArchiver.sharedFor(_dataDir, fs: _fs);
    _archiver.addWarningListener(_onArchiverWarning);
    _historyStore = historyStore ?? (RconHistoryStore(dataDir: _dataDir, fs: _fs)..load());
    logRedactors.add(_secretLog.redact);
    logRedactors.add(_redactSessionSecrets);
    _registry.register(this);
    _unregisterShutdown = ShutdownHooks.register(_onAppShutdown);
  }

  static const String _kUpnp = 'rconopt.upnp';
  static const String _kRelog = 'rconopt.relog';
  static const String _kArchive = 'rconopt.archive';
  static const String _kStartLogOnConnect = 'rconopt.start_log_on_connect';
  static const String _kAutoStatus = 'rconopt.autostatus';
  static const String _kAutoStatusSec = 'rconopt.autostatus_sec';
  static const String _kUndockSplit = 'rconopt.undock_split';

  static final _ActiveRconRegistry _registry = _ActiveRconRegistry();
  static bool _trafficPaused = false;

  /// Fires whenever any [RconController] updates (used by legacy listeners).
  static Listenable get activeChanges => _registry;

  /// Fires only when an [RconController] targeting [serverKey] changes connection or player-fallback state.
  static Listenable previewChangesFor(String serverKey) => _registry.previewChangesFor(serverKey);

  /// Returns the active [RconController] currently pointing at [serverKey], or null.
  static RconController? controllerFor(String serverKey) => _registry.forServer(serverKey);

  /// Global traffic pause state (set by Minimize without traffic / auto-pause while playing).
  static bool get isTrafficPaused => _trafficPaused;

  /// Updates the global traffic pause state and immediately pauses or resumes auto-status timers on all controllers.
  static void setTrafficPaused(bool paused) {
    if (_trafficPaused == paused) {
      return;
    }
    _trafficPaused = paused;
    _registry.onTrafficPauseChanged();
  }

  static const Set<String> _reconnectProtocols = <String>{'HL2', 'BF', 'BF2', 'BF3', 'HLL', 'WEBRCON', 'GBX'};
  static const int _maxChatMessages = 2000;
  static const int _maxSessionHistory = 100;
  static const int _maxServerRulesCache = 64;
  static const int _maxSessionSecrets = 16;

  final JoinLog _secretLog = JoinLog();
  final List<String> _sessionSecrets = <String>[];
  final Catalog catalog;
  final RconOpen open;
  final RconPasswords passwords;
  final String _dataDir;
  final LibFs? _fs;
  final UpnpIgdClient _upnpClient;
  final Future<FirewallDiagnosis> Function({required int port, String protocol}) _firewallChecker;

  /// Optional per-controller traffic pause check (defaults to [RconController.isTrafficPaused]).
  final bool Function()? isTrafficPausedCallback;

  /// Timeout before running the local firewall/NAT no-log diagnosis (15 s default).
  final Duration noLogTimeout;

  /// Minimum interval between automatic map-change `relog()` calls (5 s default).
  final Duration relogCooldown;

  /// Per-sender rate-limit cooldown for `@` admin chat alerts (5 s default).
  final Duration adminAlertCooldown;

  /// Optional folder opener override (defaults to [DesktopPlatform.current.openFolder]).
  final void Function(String path)? openFolder;

  /// Saved matches (`matches/` of the data folder); null: not saved.
  final MatchStore? matches;

  /// A version read by rcon (R16): the Preview band, Server info and the Version column.
  final void Function(ListRow row, String version)? onVersion;

  /// A command that may change the server: the list asks it again (R24).
  final void Function(ListRow row)? onChanged;

  /// Called when an `@`-prefixed admin alert arrives in the live chat stream.
  void Function(RconChatMessage msg)? onAdminAlert;

  /// Called after `setCvar` so an attached `DetailsController` refreshes A2S rules immediately for [row].
  void Function(ListRow row)? onRulesRefresh;

  late final RconDiskArchiver _archiver;
  late final RconHistoryStore _historyStore;

  /// Check runs: password, input line and tab put into the band (counted so an open band takes them too).
  String draft = '';
  int startTab = 0;
  int prefilled = 0;

  /// Monotonic counter incremented when a saved password is forgotten so bound fields clear immediately.
  int passwordSyncSeq = 0;

  int _consoleSearchSeq = 0;
  int _consoleSearchConsumed = 0;
  int _consoleSearchDelta = 0;

  /// Fires whenever the host window requests opening or stepping the RCON console search bar.
  final ValueNotifier<int> consoleSearchTick = ValueNotifier<int>(0);

  /// Fires only when connection state, target server key, or RCON player list changes (used by `DetailsBand`).
  final ValueNotifier<int> previewChanges = ValueNotifier<int>(0);
  (String, bool, int) _lastPreviewSig = const ('', false, 0);

  /// Monotonic sequence number of the latest console search request.
  int get consoleSearchSeq => _consoleSearchSeq;

  /// Step delta of the latest console search request (`0` open/focus, `+1` next, `-1` previous).
  int get consoleSearchDelta => _consoleSearchDelta;

  /// Requests opening/focusing the console search (`delta == 0`) or stepping next (`+1`) / previous (`-1`).
  void requestConsoleSearch({int delta = 0}) {
    if (_disposed) {
      return;
    }
    _consoleSearchSeq++;
    _consoleSearchDelta = delta;
    consoleSearchTick.value = _consoleSearchSeq;
  }

  /// Compatibility helper that consumes a pending console search request, returning its `delta`, or null.
  int? takeConsoleSearchRequest() {
    if (_consoleSearchConsumed == _consoleSearchSeq) {
      return null;
    }
    _consoleSearchConsumed = _consoleSearchSeq;
    return _consoleSearchDelta;
  }

  void prefill({required String password, required String draft, required int tab}) {
    this.password = password;
    if (password.isNotEmpty) {
      _secretLog.hide(password);
    }
    this.draft = draft;
    startTab = tab;
    prefilled++;
    _notify();
  }

  /// The server of the band (the list's selection).
  ListRow? row;
  String password = '';
  String user = '';
  String rconPort = '$rconDefaultExtraPort';
  bool get needsUser => _setOf(row)?.$1.username ?? false;
  bool get needsPort => _setOf(row)?.$1.extraPort ?? false;
  bool remember = false;
  bool pinned = false;
  RconState state = RconState.off;
  String status = '';
  bool statusBad = false;
  String version = '';
  bool busy = false;
  final RconConsole console = RconConsole();

  /// Monotonic revisions so console, live log, and chat auto-follow keep working after hitting line caps.
  int consoleRevision = 0;
  int logRevision = 0;
  int chatRevision = 0;

  /// Clean, non-secret session history for Up/Down arrow recall (never stores masked `****` lines).
  final List<String> _sessionHistory = <String>[];
  int _histIdx = 0;
  String _histDraft = '';

  List<RconPlayer> players = const [];
  List<(String, String)> maps = const [];
  List<RconBan> bans = const [];
  String playersHint = 'Press Refresh to load the players.';
  String mapsHint = _mapsUnasked;
  String bansHint = _bansUnasked;
  static const String _mapsUnasked = 'Press Update to load the maps.';
  static const String _bansUnasked = 'Press Refresh to load the ban list.';

  /// Live log lines (3000 at most) and where the server sends them.
  final List<String> log = <String>[];
  String logWhere = '';

  /// Parsed live chat messages (up to 2000).
  final List<RconChatMessage> chatMessages = <RconChatMessage>[];
  RconChatMessage? lastAdminAlert;
  int unreadAdminAlerts = 0;

  /// Live-log configuration (persisted via [ProtectedStore]).
  String logAddress = '';
  int logBindPort = 0;
  RconLogAddressMode logMode = RconLogAddressMode.lan;
  bool upnpEnabled = false;
  bool relogOnMapChange = false;
  bool archiveLogs = false;
  bool startLogOnConnect = false;
  bool logging = false;
  bool loggingHttp = false;
  bool _startingLog = false;
  bool _logWanted = false;
  bool _logPausedByUser = false;
  bool _logSuspendedByPopout = false;
  bool _logAutoFailed = false;
  int? _activeWorkspaceTab;
  bool? _logTabActive;
  bool _noLogTimedOut = false;
  bool _diagnosisShownForLog = false;
  int _startingLogSession = 0;
  final List<String> _pendingStartLogLines = <String>[];
  int logDroppedPackets = 0;
  String logLastDroppedHost = '';
  int? logPortInUseError;
  String logAutoSkipHint = '';
  int _listeningPort = 0;
  String _listeningProtocol = 'udp';
  int _logLinesReceived = 0;
  Duration? _lastRelogAt;
  Duration? _lastChatProbeAt;
  final Map<String, Duration> _adminAlertTimes = <String, Duration>{};
  Timer? _noLogTimer;
  Timer? _logNotifyTimer;
  Timer? _pendingMapRelogTimer;
  UpnpLeaseManager? _upnpLease;

  /// Persisted split ratio for the undocked Console + Chat window.
  double undockedSplitRatio = 0.65;

  /// Auto `status` polling configuration (persisted via [ProtectedStore]).
  bool autoStatus = false;
  int autoStatusSeconds = 30;
  Timer? _autoStatusTimer;

  /// Server-reported commands (`cmdlist`/`cvarlist`) and A2S rules by server key.
  final List<String> _serverCommands = <String>[];
  final Map<String, Map<String, String>> _serverRules = <String, Map<String, String>>{};

  MatchLog? _matchLog;
  GameMatch? _last;
  RconLink? _link;
  RconLink? _trying;
  Completer<void>? _idle;
  int _attempt = 0;
  int _session = 0;
  int _logSession = 0;
  String _key = '';
  String _connHost = '';
  int _connPort = 0;
  String _connPassword = '';
  RconSet? _connSet;
  String _connSetKey = '';
  String _connUser = '';
  String _connKey = '';
  String _connGameKey = '';
  String _connResolvedIp = '';
  String _serverReportedIp = '';
  bool _typing = false;
  bool _disposed = false;
  void Function()? _unregisterShutdown;

  bool get isDisposed => _disposed;
  bool get connected => state == RconState.connected;
  bool get startingLog => _startingLog;
  bool get logWanted => _logWanted;
  bool get logPausedByUser => _logPausedByUser;
  String get protocol => _link?.protocol ?? _setOf(row)?.$1.protocol ?? '';
  RconSet? get activeSet => _connSet ?? _setOf(row)?.$1;
  String get activeSetKey => _connSetKey.isNotEmpty ? _connSetKey : (_setOf(row)?.$2 ?? '');
  String get activeGameKey => _connGameKey.isNotEmpty ? _connGameKey : (catalog.byName(row?.rec.game ?? '')?.key ?? '');
  Map<String, String> get currentServerRules => _serverRules[row?.key ?? ''] ?? const <String, String>{};
  bool get canListPlayers => (activeSet?.cmd('listplayers') ?? '').isNotEmpty;
  bool get canListMaps => (activeSet?.cmd('listmaps') ?? '').isNotEmpty;
  bool get canListBans =>
      (activeSet?.cmd('listidbans') ?? '').isNotEmpty || (activeSet?.cmd('listipbans') ?? '').isNotEmpty;
  bool get canSay => (activeSet?.cmd('say') ?? '').isNotEmpty;
  bool get canKick => (activeSet?.cmd('kick') ?? '').isNotEmpty;
  bool get canBanId => (activeSet?.banId ?? false) && (activeSet?.cmd('banid') ?? '').isNotEmpty;
  bool get canBanIp => (activeSet?.banIp ?? false) && (activeSet?.cmd('banip') ?? '').isNotEmpty;
  bool get canBanTime => activeSet?.banTime ?? false;
  bool get canAddManualBan => canBanId || canBanIp;
  bool get canManualUnban =>
      protocol != 'BE' &&
      (((activeSet?.cmd('removebanid') ?? '').isNotEmpty) || ((activeSet?.cmd('removebanip') ?? '').isNotEmpty));
  bool get canSetServerPassword => (activeSet?.cmd('connectpassword:set') ?? '').isNotEmpty;
  bool get canClearServerPassword => (activeSet?.cmd('connectpassword:clear') ?? '').isNotEmpty;
  bool get canChangeMap => (activeSet?.cmd('changemap') ?? '').isNotEmpty;
  bool get canSaveWorld => (activeSet?.cmd('saveworld') ?? '').isNotEmpty;
  bool get canLog => _link?.canLog ?? false;
  bool get hasKickChange => _link?.hasKickChange ?? false;
  bool get isHttpLogTarget => RconLiveLog.shouldUseHttpLog(gameId: _gameIdOf(row), appId: row?.rec.appId ?? 0);
  bool get _effectiveTrafficPaused => _trafficPaused || (isTrafficPausedCallback?.call() ?? false);

  /// True when the active target server host or its resolved peer IP is loopback or an RFC 1918 / local network address.
  bool get isTargetLanOrLocal {
    if (_connResolvedIp.isNotEmpty && isOwnNetwork(_connResolvedIp)) {
      return true;
    }
    final host = (row?.rec.host ?? _connHost).trim();
    if (host.isEmpty) {
      return false;
    }
    return host.toLowerCase() == 'localhost' || isOwnNetwork(host);
  }

  /// Compact live-log status label for Chat and Log bars.
  String get logCompactStatus {
    if (_startingLog) {
      return 'Starting ...';
    }
    if (!logging) {
      return 'Log off';
    }
    if (_logLinesReceived > 0) {
      return 'Live';
    }
    if (logDroppedPackets > 0) {
      return 'Ignored $logDroppedPackets packets from $logLastDroppedHost';
    }
    if (_noLogTimedOut) {
      return 'No log data received';
    }
    return 'Listening';
  }

  /// Existing disk logs directory for the selected server (falling back to `<dataDir>/logs`), or empty if none exists.
  String get existingLogsFolderPath {
    if (_dataDir.isEmpty) {
      return '';
    }
    if (_fs != null && _fs is! IoLibFs) {
      return '';
    }
    final r = row;
    if (r != null) {
      final serverDir = _archiver.serverLogsDir(r.key);
      if (serverDir.isNotEmpty && Directory(serverDir).existsSync()) {
        return serverDir;
      }
    }
    final rootDir = pjoin(_dataDir, 'logs');
    if (Directory(rootDir).existsSync()) {
      return rootDir;
    }
    return '';
  }

  bool get logsFolderExists => existingLogsFolderPath.isNotEmpty;

  /// Opens the server's logs folder in the OS file manager when it exists on disk.
  void openLogsFolder() {
    final path = existingLogsFolderPath;
    if (path.isEmpty) {
      return;
    }
    (openFolder ?? DesktopPlatform.current.openFolder)(path);
  }

  void _onArchiverWarning(String warning) {
    if (_disposed) {
      return;
    }
    _say(warning, bad: true);
  }

  void markLogWanted() {
    _logWanted = true;
  }

  GameMatch? get match => _matchLog?.current ?? _last;
  int get matchSeconds => _matchLog?.current != null ? _matchLog!.matchSeconds : (match?.seconds ?? 0);
  int secondsOf(MatchPlayer p) => _matchLog?.current != null ? _matchLog!.secondsOf(p) : p.seconds;
  String get statsState => MatchesFormat.state(protocol, connected, logging);

  (RconSet, String)? _setOf(ListRow? r) => r == null ? null : rconSetFor(catalog, catalog.byName(r.rec.game));

  String _gameIdOf(ListRow? r) {
    if (r == null) {
      return '';
    }
    final def = catalog.byName(r.rec.game);
    if (def != null && def.key.isNotEmpty) {
      return def.key;
    }
    if (r.rec.folder.isNotEmpty) {
      return r.rec.folder;
    }
    return r.rec.game;
  }

  void setPinned(bool v) {
    if (pinned == v) {
      return;
    }
    pinned = v;
    _notify();
  }

  /// Creates an independent [RconController] pinned to [target] (defaulting to [row]) for an undocked
  /// popout window so multiple servers can be managed simultaneously without sharing mutable state.
  RconController spawnPopout([ListRow? target]) {
    final bound = target ?? row;
    final pop = RconController(
      catalog: catalog,
      store: passwords.store,
      open: open,
      matches: matches,
      onVersion: onVersion,
      onChanged: onChanged,
      onAdminAlert: onAdminAlert,
      onRulesRefresh: onRulesRefresh,
      isTrafficPausedCallback: isTrafficPausedCallback,
      dataDir: _dataDir,
      fs: _fs,
      upnpClient: _upnpClient,
      firewallChecker: _firewallChecker,
      noLogTimeout: noLogTimeout,
      relogCooldown: relogCooldown,
      adminAlertCooldown: adminAlertCooldown,
      archiver: _archiver,
      historyStore: _historyStore,
      openFolder: openFolder,
    );
    if (bound != null) {
      pop.follow(bound);
      final cachedRules = _serverRules[bound.key];
      if (cachedRules != null) {
        pop._serverRules[bound.key] = cachedRules;
      }
      if (row != null && bound.key == row!.key) {
        if (password.isNotEmpty) {
          pop.password = password;
        }
        if (user.isNotEmpty) {
          pop.user = user;
        }
        if (rconPort.isNotEmpty) {
          pop.rconPort = rconPort;
        }
        pop.remember = remember;
        pop.version = version;
        for (final line in console.lines) {
          pop.console.add(line);
        }
        pop.consoleRevision = pop.console.lines.length;
        pop.chatMessages.addAll(chatMessages);
        pop.chatRevision = pop.chatMessages.length;
        if (players.isNotEmpty) {
          pop.players = List<RconPlayer>.of(players);
        }
        if (maps.isNotEmpty) {
          pop.maps = List<(String, String)>.of(maps);
        }
        if (bans.isNotEmpty) {
          pop.bans = List<RconBan>.of(bans);
        }
      }
      pop.pinned = true;
    }
    return pop;
  }

  void setRemember(bool v) {
    if (remember == v) {
      return;
    }
    remember = v;
    final r = row;
    if (!v && r != null) {
      if (hasSavedPassword) {
        passwords.connected(r.rec.host, r.rec.port, '', remember: false);
      }
      _notify();
      _registry.onPasswordPolicyChanged(r.rec.host, r.rec.port, forgot: false, exclude: this);
      return;
    }
    _notify();
  }

  void setLogAddress(String value) {
    if (logAddress == value) {
      return;
    }
    logAddress = value;
    _logAutoFailed = false;
    logAutoSkipHint = '';
  }

  void setLogBindPort(int port) {
    final clamped = port <= 0 ? 0 : port.clamp(1, 65535);
    _logAutoFailed = false;
    logAutoSkipHint = '';
    if (clamped == 0) {
      logPortInUseError = null;
    }
    if (logBindPort == clamped) {
      _notify();
      return;
    }
    logBindPort = clamped;
    passwords.setLogBindPort(clamped);
    _notify();
  }

  void setLogMode(RconLogAddressMode mode) {
    _logAutoFailed = false;
    logAutoSkipHint = '';
    logPortInUseError = null;
    if (logMode == mode) {
      return;
    }
    logMode = mode;
    passwords.setLogMode(mode);
    _notify();
  }

  void setUpnpEnabled(bool v) {
    _logAutoFailed = false;
    logAutoSkipHint = '';
    logPortInUseError = null;
    if (upnpEnabled == v) {
      return;
    }
    upnpEnabled = v;
    passwords.store.write(_kUpnp, v ? '1' : '0');
    _notify();
  }

  void setRelogOnMapChange(bool v) {
    if (relogOnMapChange == v) {
      return;
    }
    relogOnMapChange = v;
    passwords.store.write(_kRelog, v ? '1' : '0');
    _notify();
  }

  void setArchiveLogs(bool v) {
    if (archiveLogs == v) {
      return;
    }
    archiveLogs = v;
    passwords.store.write(_kArchive, v ? '1' : '0');
    _notify();
  }

  void setStartLogOnConnect(bool v) {
    if (startLogOnConnect == v) {
      return;
    }
    startLogOnConnect = v;
    passwords.store.write(_kStartLogOnConnect, v ? '1' : '0');
    _notify();
  }

  void setUndockedSplitRatio(double ratio) {
    final clamped = ratio.clamp(0.20, 0.90);
    if ((undockedSplitRatio - clamped).abs() < 0.0001) {
      return;
    }
    undockedSplitRatio = clamped;
    passwords.store.write(_kUndockSplit, clamped.toStringAsFixed(4));
  }

  /// Refreshes the auto-status timer when traffic pause state changes.
  void refreshTrafficPause() => _onTrafficPauseChanged();

  void _onTrafficPauseChanged() {
    if (_disposed) {
      return;
    }
    if (_effectiveTrafficPaused) {
      _stopAutoStatusTimer();
    } else if (autoStatus && connected) {
      _restartAutoStatusTimer();
    }
  }

  bool get hasSavedPassword => row != null && passwords.get(row!.rec.host, row!.rec.port) != null;

  void forgetSavedPassword() {
    final r = row;
    if (r == null) {
      return;
    }
    passwords.connected(r.rec.host, r.rec.port, '', remember: false);
    password = '';
    remember = false;
    passwordSyncSeq++;
    _notify();
    _registry.onPasswordPolicyChanged(r.rec.host, r.rec.port, forgot: true, exclude: this);
  }

  void follow(ListRow? r) {
    final k = r?.key ?? '';
    if (k == _key) {
      row = r;
      return;
    }
    if (pinned && (_link != null || connected || logging)) {
      return;
    }
    if (_link != null || state != RconState.off) {
      disconnect();
    }
    _key = k;
    row = r;
    status = '';
    statusBad = false;
    version = '';
    if (players.isNotEmpty) {
      _playersRev++;
    }
    players = const [];
    maps = const [];
    bans = const [];
    playersHint = 'Press Refresh to load the players.';
    mapsHint = _mapsUnasked;
    bansHint = _bansUnasked;
    _serverCommands.clear();
    _serverReportedIp = '';
    _connResolvedIp = '';
    _lastRelogAt = null;
    _lastChatProbeAt = null;
    _cancelPendingMapRelog();
    _adminAlertTimes.clear();
    _logWanted = _activeWorkspaceTab == 1 || _activeWorkspaceTab == 5 || _activeWorkspaceTab == 6;
    _logPausedByUser = false;
    _logSuspendedByPopout = false;
    _logAutoFailed = false;
    _noLogTimedOut = false;
    _diagnosisShownForLog = false;
    _pendingStartLogLines.clear();
    logDroppedPackets = 0;
    logLastDroppedHost = '';
    logPortInUseError = null;
    logAutoSkipHint = '';
    console.lines.clear();
    consoleRevision++;
    log.clear();
    logRevision++;
    logWhere = '';
    _matchLog = null;
    _last = null;
    chatMessages.clear();
    chatRevision++;
    lastAdminAlert = null;
    unreadAdminAlerts = 0;
    final pw = r == null ? null : passwords.get(r.rec.host, r.rec.port);
    password = pw ?? '';
    if (password.isNotEmpty) {
      _secretLog.hide(password);
    }
    remember = pw != null;
    user = r == null ? '' : passwords.user(r.rec.host, r.rec.port) ?? '';
    final kept = r == null ? null : passwords.port(r.rec.host, r.rec.port);
    final s = _setOf(r);
    final defPort = r == null || s == null ? rconDefaultExtraPort : rconDefaultPortFor(catalog.byName(r.rec.game)?.key ?? '', s.$1);
    rconPort = '${kept ?? defPort}';
    _notify();
  }

  void _consoleAdd(String text) {
    console.add(_redactLine(text));
    consoleRevision++;
  }

  /// Appends a local informational line to the console (e.g. tab-completion matches) and notifies listeners.
  void addConsoleNote(String line) {
    _consoleAdd(line);
    _notify();
  }

  void clearConsole() {
    console.lines.clear();
    consoleRevision++;
    _notify();
  }

  void clearChat() {
    chatMessages.clear();
    chatRevision++;
    unreadAdminAlerts = 0;
    _notify();
  }

  /// Updates the controller status bar text cleanly without logging an error.
  void showStatusNote(String text) => _say(text, bad: false);

  void _say(String text, {bool bad = false}) {
    final safeText = _redactLine(text);
    status = safeText;
    statusBad = bad;
    if (bad) {
      _consoleAdd(safeText);
      if (autoStatus && _isAuthFailure(safeText)) {
        autoStatus = false;
        passwords.store.write(_kAutoStatus, '0');
        _stopAutoStatusTimer();
      }
    }
    _notify();
  }

  static bool _isAuthFailure(String msg) {
    final l = msg.toLowerCase();
    return l.contains('password') || l.contains('auth') || l.contains('not enabled');
  }

  void _rememberSessionSecret(String secret) {
    final s = secret.trim();
    if (!isStorableSessionSecret(s)) {
      return;
    }
    _sessionSecrets.remove(s);
    _sessionSecrets.add(s);
    while (_sessionSecrets.length > _maxSessionSecrets) {
      _sessionSecrets.removeAt(0);
    }
  }

  String _redactSessionSecrets(String line) {
    if (_sessionSecrets.isEmpty) {
      return line;
    }
    final sorted = List<String>.of(_sessionSecrets)..sort((a, b) => b.length.compareTo(a.length));
    var s = line;
    for (final sec in sorted) {
      s = s.replaceAll(sec, '****');
    }
    return s;
  }

  String _redactLine(String line) => redactRconSecrets(
    line,
    password: password,
    connPassword: _connPassword,
    extraSecrets: _sessionSecrets,
  );

  void _traffic(String dir, String text) {
    if (dir == '> ') {
      if (!_typing) {
        _consoleAdd('> ${_redactLine(text)}');
      }
    } else {
      final t = text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
      for (final line in t.replaceAll('\r', '').split('\n')) {
        _consoleAdd(_redactLine(line));
      }
    }
    _notify();
  }

  /// Ensures GoldSrc echo-sentinel, HL2->GoldSrc UDP fallback (only when `set.knowsStatus`), `gameKey`,
  /// and `setKey` are configured on real [CoreRconLink] instances while preserving private hooks (such as `openUcon`).
  RconLink _upgradeLinkIfNeeded(
    RconLink link,
    RconSet set,
    String pw,
    String usr, {
    String gameKey = '',
    String setKey = '',
  }) {
    if (link.runtimeType == CoreRconLink && link is CoreRconLink) {
      final isValve = set.protocol == 'HL' || set.protocol == 'HL2';
      final wantEcho = isValve ? true : link.client.hlEchoSentinel;
      final wantFallback = isValve ? set.knowsStatus : link.client.goldsrcFallback;
      final wantGame = gameKey.isNotEmpty ? gameKey : link.client.gameKey;
      final wantSet = setKey.isNotEmpty ? setKey : link.client.setKey;
      if (wantEcho != link.client.hlEchoSentinel ||
          wantFallback != link.client.goldsrcFallback ||
          wantGame != link.client.gameKey ||
          wantSet != link.client.setKey) {
        return CoreRconLink(
          link.client.copyWith(
            hlEchoSentinel: wantEcho,
            goldsrcFallback: wantFallback,
            gameKey: wantGame,
            setKey: wantSet,
          ),
          openLog: link.openLog,
          openLogOnPort: link.openLogOnPort,
          openHttpLog: link.openHttpLog,
          advertiseAddress: link.advertiseAddress,
        );
      }
    }
    return link;
  }

  Future<void> connect() async {
    final r = row;
    if (r == null) {
      _say(rconChoose, bad: true);
      return;
    }
    if (_link != null || busy) {
      return;
    }
    final set = _setOf(r);
    if (set == null) {
      _say(noRconData(r.rec.game.isNotEmpty ? r.rec.game : 'this game'), bad: true);
      return;
    }
    if (!set.$1.supported) {
      _say(notSupportedPanel(set.$1.protocol), bad: true);
      return;
    }
    if (set.$1.username && user.trim().isEmpty) {
      _say('Enter the rcon user name.', bad: true);
      return;
    }
    if (password.isEmpty) {
      _say('Enter the rcon password.', bad: true);
      return;
    }
    _secretLog.hide(password);
    final err = rconPasswordError(password, protocol: set.$1.protocol) ?? (set.$1.extraPort ? rconPortError(rconPort) : null);
    if (err != null) {
      _say(err, bad: true);
      return;
    }
    final port = set.$1.extraPort ? rconPortOf(rconPort)! : r.rec.port;
    final gameKey = catalog.byName(r.rec.game)?.key ?? '';
    final rconStart = DebugLog.enabled ? (Stopwatch()..start()) : null;
    if (DebugLog.enabled) {
      DebugLog.log('rcon', 'event=connect ${r.rec.host}:$port game=$gameKey proto=${set.$1.protocol}');
    }
    RconLink link;
    try {
      link = _upgradeLinkIfNeeded(
        open(r.rec.host, port, password, set.$1, user: user),
        set.$1,
        password,
        user,
        gameKey: gameKey,
        setKey: set.$2,
      );
    } on RconError catch (e) {
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=connect_err ${r.rec.host}:$port game=$gameKey ms=${rconStart?.elapsedMilliseconds ?? 0} err=${_redactLine(e.message)}');
      }
      _say(e.message, bad: true);
      return;
    }
    link.traffic = _traffic;
    state = RconState.connecting;
    busy = true;
    final mine = ++_attempt;
    _trying = link;
    _say('Connecting ...');
    try {
      final text = await link.connect();
      if (_disposed || r.key != _key || mine != _attempt) {
        link.close();
        return;
      }
      _trying = null;
      _link = link;
      _session++;
    _sessionSecrets.clear();
      _connHost = r.rec.host;
      _connPort = port;
      _connPassword = password;
      _connSet = set.$1;
      _connSetKey = set.$2;
      _connUser = user;
      _connKey = r.key;
      _connGameKey = gameKey;
      _connResolvedIp = link is RconResolvedPeer ? (link as RconResolvedPeer).resolvedIp : '';
      _serverReportedIp = parseRconStatusIp(text);
      _logPausedByUser = false;
      _logAutoFailed = false;
      logAutoSkipHint = '';
      logPortInUseError = null;
      state = RconState.connected;
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=connect_ok ${r.rec.host}:$port game=$gameKey proto=${set.$1.protocol} ms=${rconStart?.elapsedMilliseconds ?? 0}');
      }
      maps = const [];
      bans = const [];
      mapsHint = _mapsUnasked;
      bansHint = _bansUnasked;
      passwords.connected(r.rec.host, r.rec.port, password, remember: remember, rconPort: set.$1.extraPort ? port : null, user: set.$1.username ? user : '');
      _fillPlayers(
        set.$1.cmd('listplayers').isNotEmpty
            ? parseRconPlayers(text, protocol: link.protocol, setKey: set.$2)
            : const <RconPlayer>[],
      );
      _say('Connected');
      _restartAutoStatusTimer();
      try {
        if (!set.$1.knowsStatus) {
          return;
        }
        var statusText = text;
        if (set.$1.cmd('listplayers').toLowerCase() != 'status') {
          statusText = await link.exec('status');
        }
        if (_serverReportedIp.isEmpty) {
          _serverReportedIp = parseRconStatusIp(statusText);
        }
        var v = await link.version();
        if (v.isEmpty) {
          v = parseRconVersion(statusText);
        }
        if (v.isNotEmpty && identical(_link, link)) {
          version = v;
          _consoleAdd('Version: $v');
          onVersion?.call(r, v);
          _notify();
        }
      } on Object {
        // the version stays unknown
      }
    } on RconError catch (e) {
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=connect_err ${r.rec.host}:$port game=$gameKey ms=${rconStart?.elapsedMilliseconds ?? 0} err=${_redactLine(e.message)}');
      }
      link.close();
      if (mine == _attempt) {
        _trying = null;
        state = RconState.off;
        _say(e.message, bad: true);
      }
    } on Object catch (e) {
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=connect_err ${r.rec.host}:$port game=$gameKey ms=${rconStart?.elapsedMilliseconds ?? 0} err=${_redactLine('$e')}');
      }
      logFailure('Rcon connect', e);
      link.close();
      if (mine == _attempt) {
        _trying = null;
        state = RconState.off;
        _say('The connection could not be made.', bad: true);
      }
    } finally {
      if (mine == _attempt) {
        busy = false;
        _notify();
      }
    }
    if (!_disposed && connected && mine == _attempt && (_logWanted || startLogOnConnect)) {
      unawaited(ensureLog());
    }
  }

  void _clearSession() {
    _connHost = '';
    _connPort = 0;
    _connPassword = '';
    _connSet = null;
    _connSetKey = '';
    _connUser = '';
    _connKey = '';
    _connGameKey = '';
    _connResolvedIp = '';
    _serverReportedIp = '';
    _sessionSecrets.clear();
  }

  void _stopAutoStatusTimer() {
    _autoStatusTimer?.cancel();
    _autoStatusTimer = null;
  }

  void _restartAutoStatusTimer() {
    _stopAutoStatusTimer();
    if (_disposed || !autoStatus || !connected || _effectiveTrafficPaused) {
      return;
    }
    _autoStatusTimer = Timer.periodic(Duration(seconds: autoStatusSeconds), (_) {
      if (_disposed || !connected || !autoStatus || busy || _effectiveTrafficPaused) {
        return;
      }
      unawaited(loadPlayers());
    });
  }

  void _cancelNoLogTimer() {
    _noLogTimer?.cancel();
    _noLogTimer = null;
  }

  void _cancelPendingMapRelog() {
    _pendingMapRelogTimer?.cancel();
    _pendingMapRelogTimer = null;
  }

  void _closeUpnp() {
    final lease = _upnpLease;
    _upnpLease = null;
    if (lease != null) {
      unawaited(lease.close());
    }
  }

  void disconnect() {
    final l = _link;
    if (l != null && DebugLog.enabled) {
      DebugLog.log('rcon', 'event=disconnect $_connHost:$_connPort game=$_connGameKey');
    }
    _link = null;
    _session++;
    _sessionSecrets.clear();
    _logSession++;
    _attempt++;
    _clearSession();
    _stopAutoStatusTimer();
    _cancelNoLogTimer();
    _cancelPendingMapRelog();
    _closeUpnp();
    _trying?.close();
    _trying = null;
    if (logging) {
      _endMatch();
    }
    logging = false;
    loggingHttp = false;
    _startingLog = false;
    _startingLogSession = 0;
    _pendingStartLogLines.clear();
    _logPausedByUser = false;
    _logSuspendedByPopout = false;
    _logAutoFailed = false;
    _noLogTimedOut = false;
    _diagnosisShownForLog = false;
    logDroppedPackets = 0;
    logLastDroppedHost = '';
    logPortInUseError = null;
    logAutoSkipHint = '';
    _lastRelogAt = null;
    _lastChatProbeAt = null;
    _adminAlertTimes.clear();
    logWhere = '';
    _listeningPort = 0;
    l?.close();
    state = RconState.off;
    busy = false;
    status = '';
    statusBad = false;
    if (players.isNotEmpty) {
      _playersRev++;
    }
    players = const [];
    maps = const [];
    bans = const [];
    _notify();
  }

  int _playersRev = 0;

  bool _playerStillPresent(RconPlayer p) => players.any((x) => rconSamePlayer(x, p));

  void _fillPlayers(List<RconPlayer> l) {
    _playersRev++;
    players = l;
    playersHint = l.isEmpty ? noPlayersText : '';
  }

  Future<RconLink?> _tryReconnect(RconLink lost) async {
    final set = _connSet;
    if (!_reconnectProtocols.contains(lost.protocol) || set == null || _disposed || _key != _connKey) {
      disconnect();
      _say(rconLostMessage, bad: true);
      return null;
    }
    final host = _connHost, port = _connPort, pw = _connPassword, usr = _connUser, key = _connKey, gameKey = _connGameKey, setKey = _connSetKey;
    lost.close();
    if (logging) {
      _logSession++;
      _endMatch();
      logging = false;
      loggingHttp = false;
      logWhere = '';
      _cancelNoLogTimer();
      _closeUpnp();
    }
    final RconLink next;
    try {
      next = _upgradeLinkIfNeeded(open(host, port, pw, set, user: usr), set, pw, usr, gameKey: gameKey, setKey: setKey);
    } on Object {
      disconnect();
      _say(rconLostMessage, bad: true);
      return null;
    }
    final mine = ++_attempt;
    _trying = next;
    status = 'Reconnecting ...';
    statusBad = false;
    _consoleAdd('Connection lost, reconnecting ...');
    _notify();
    final rconSw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    try {
      final text = await next.connect();
      if (_disposed || mine != _attempt || _key != key || !identical(_link, lost)) {
        next.close();
        return null;
      }
      final rep = parseRconStatusIp(text);
      if (rep.isNotEmpty) {
        _serverReportedIp = rep;
      }
      _trying = null;
      next.traffic = _traffic;
      _link = next;
      _connResolvedIp = next is RconResolvedPeer ? (next as RconResolvedPeer).resolvedIp : _connResolvedIp;
      state = RconState.connected;
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=reconnect_ok $host:$port game=$gameKey ms=${rconSw?.elapsedMilliseconds ?? 0}');
      }
      status = 'Connected';
      statusBad = false;
      _consoleAdd('Reconnected.');
      _restartAutoStatusTimer();
      _notify();
      if (!_startingLog && (_logWanted || startLogOnConnect)) {
        unawaited(Future<void>.microtask(ensureLog));
      }
      return next;
    } on RconError catch (e) {
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=reconnect_err $host:$port game=$gameKey ms=${rconSw?.elapsedMilliseconds ?? 0} err=${_redactLine(e.message)}');
      }
      next.close();
      if (_disposed || mine != _attempt || !identical(_link, lost)) {
        return null;
      }
      _trying = null;
      disconnect();
      final authFail = e.message.toLowerCase().contains('password');
      _say(authFail ? e.message : rconLostMessage, bad: true);
      return null;
    } on Object catch (e) {
      if (DebugLog.enabled) {
        DebugLog.log('rcon', 'event=reconnect_err $host:$port game=$gameKey ms=${rconSw?.elapsedMilliseconds ?? 0} err=${_redactLine('$e')}');
      }
      logFailure('Rcon reconnect', e);
      next.close();
      if (_disposed || mine != _attempt || !identical(_link, lost)) {
        return null;
      }
      _trying = null;
      disconnect();
      _say(rconLostMessage, bad: true);
      return null;
    }
  }

  /// Runs [work] serialized on the active link. Only idempotent read operations should set [retryOnReconnect] to true;
  /// mutating commands never re-execute automatically after a reconnect.
  Future<bool> _guard(Future<void> Function(RconLink l) work, {bool retryOnReconnect = false}) async {
    final s = _session;
    while (busy && _link != null && _session == s) {
      await (_idle ??= Completer<void>()).future;
    }
    final l = _link;
    if (l == null || _session != s) {
      return false;
    }
    busy = true;
    _notify();
    var active = l;
    try {
      try {
        await work(active);
        return true;
      } on RconError catch (e) {
        if (!identical(_link, active)) {
          return false;
        }
        if (e.message == rconLostMessage) {
          final reconnected = await _tryReconnect(active);
          if (reconnected != null) {
            active = reconnected;
            if (retryOnReconnect) {
              await work(active);
              return true;
            }
            _say('Connection lost, reconnected. Command may have already run.', bad: true);
            return false;
          }
          return false;
        }
        _say(e.message, bad: true);
        return false;
      }
    } on RconError catch (e) {
      if (!identical(_link, active)) {
        return false;
      }
      if (e.message == rconLostMessage) {
        disconnect();
      }
      _say(e.message, bad: true);
      return false;
    } on Object catch (e) {
      logFailure('Rcon command', e);
      if (identical(_link, active)) {
        _say('The command could not be sent.', bad: true);
      }
      return false;
    } finally {
      if (identical(_link, active)) {
        busy = false;
      }
      _notify();
    }
  }

  void _changed() {
    final r = row;
    if (r != null) {
      onChanged?.call(r);
    }
  }

  Future<void> send(String command) async {
    final t = command.trim();
    if (t.isEmpty || _link == null) {
      return;
    }
    final proto = protocol;
    final redacted = _redactLine(t);
    final isSecret = isSecretCommandLine(t, password: password, connPassword: _connPassword, protocol: proto) || redacted != t;
    final isPwQuery = isPasswordQueryCommand(t, protocol: proto);
    if (isSecret) {
      for (final secret in extractSecretCommandValues(t, protocol: proto)) {
        _rememberSessionSecret(secret);
      }
      final clauses = splitRconConsoleClauses(t, protocol: proto);
      final sep = t.indexOf(RegExp(r'[\s=;]'));
      if (clauses.length == 1 && sep < 0 && !t.contains(r'\n')) {
        _consoleAdd('> $t');
      } else {
        final head = sep < 0 ? clauses.first : t.substring(0, sep);
        _consoleAdd('> $head ****');
      }
    } else {
      _consoleAdd('> $redacted');
      if (_sessionHistory.isEmpty || _sessionHistory.last != t) {
        _sessionHistory.add(t);
        if (_sessionHistory.length > _maxSessionHistory) {
          _sessionHistory.removeAt(0);
        }
      }
      _historyStore.record(t);
    }
    _histIdx = _sessionHistory.length;
    _histDraft = '';
    _notify();
    await _guard((l) async {
      final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
      _typing = true;
      final prevTraffic = isPwQuery ? l.traffic : null;
      if (isPwQuery) {
        l.traffic = null;
      }
      try {
        final a = await l.exec(t);
        if (DebugLog.enabled) {
          DebugLog.log('rcon', 'event=cmd $_connHost:$_connPort game=$_connGameKey ms=${sw?.elapsedMilliseconds ?? 0} respBytes=${a.length}');
        }
        if (a.isEmpty) {
          _consoleAdd('(no answer)');
        } else if (isPwQuery) {
          final replyText = a.trim();
          final quotedSecrets = extractQuotedSecretReplyValues(a);
          for (final v in quotedSecrets) {
            _rememberSessionSecret(v);
          }
          final isSingleLineReject = !replyText.contains('\n') &&
              (_sensitiveRejectRx.hasMatch(replyText) || replyText.toLowerCase().startsWith('fault '));
          if (quotedSecrets.isNotEmpty || isSingleLineReject) {
            for (final line in a.replaceAll('\r', '').split('\n')) {
              if (line.isNotEmpty) {
                _consoleAdd(_redactLine(line));
              }
            }
          } else {
            if (isStorableSessionSecret(replyText) && !replyText.contains('\n')) {
              _rememberSessionSecret(replyText);
            }
            _consoleAdd('****');
          }
        }
      } on Object catch (e) {
        if (DebugLog.enabled) {
          DebugLog.log('rcon', 'event=cmd_err $_connHost:$_connPort game=$_connGameKey ms=${sw?.elapsedMilliseconds ?? 0} err=${_redactLine('$e')}');
        }
        rethrow;
      } finally {
        if (isPwQuery && identical(_link, l)) {
          l.traffic = prevTraffic;
        }
        _typing = false;
      }
      _changed();
    });
  }

  bool get hasSessionHistory => _sessionHistory.isNotEmpty;

  String historyUp({String current = ''}) {
    if (_sessionHistory.isEmpty) {
      return current;
    }
    if (_histIdx >= _sessionHistory.length) {
      _histDraft = current;
    }
    _histIdx = (_histIdx - 1).clamp(0, _sessionHistory.length - 1);
    return _sessionHistory[_histIdx];
  }

  String historyDown({String current = ''}) {
    if (_sessionHistory.isEmpty) {
      return current;
    }
    if (_histIdx >= _sessionHistory.length) {
      _histDraft = current;
      return current;
    }
    _histIdx = (_histIdx + 1).clamp(0, _sessionHistory.length);
    return _histIdx >= _sessionHistory.length ? _histDraft : _sessionHistory[_histIdx];
  }

  void _playersOf(RconLink l, List<RconPlayer> p) {
    if (identical(_link, l)) {
      _fillPlayers(p);
    }
  }

  void _mapsOf(RconLink l, List<(String, String)> m) {
    if (identical(_link, l)) {
      maps = m;
      mapsHint = m.isEmpty ? noMapsText : '';
    }
  }

  void _bansOf(RconLink l, List<RconBan> b) {
    if (identical(_link, l)) {
      bans = b;
      bansHint = b.isEmpty ? noBansText : '';
    }
  }

  Future<void> loadPlayers() {
    if (!canListPlayers) {
      players = const [];
      playersHint = 'This game does not support this tab over RCON. Use the Console tab.';
      _notify();
      return Future<void>.value();
    }
    return _guard((l) async => _playersOf(l, await l.players()), retryOnReconnect: true);
  }

  Future<void> loadMaps() {
    if (!canListMaps) {
      maps = const [];
      mapsHint = 'This game does not support this tab over RCON. Use the Console tab.';
      _notify();
      return Future<void>.value();
    }
    return _guard((l) async => _mapsOf(l, await l.mapFiles()), retryOnReconnect: true);
  }

  Future<void> loadBans() {
    if (!canListBans) {
      bans = const [];
      bansHint = 'This game does not support this tab over RCON. Use the Console tab.';
      _notify();
      return Future<void>.value();
    }
    return _guard((l) async => _bansOf(l, await l.bans()), retryOnReconnect: true);
  }

  Future<void> kick(RconPlayer p, {String reason = ''}) {
    final rev0 = _playersRev;
    return _guard((l) async {
      if (_playersRev != rev0 && !_playerStillPresent(p)) {
        _say('Player left before command ran.', bad: true);
        return;
      }
      await l.kick(p, reason: reason);
      _consoleAdd('Kicked ${Q3Text.plain(p.name)}.');
      _changed();
      _playersOf(l, await l.players());
    });
  }

  static String _hhmmssNow() {
    final dt = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  Future<void> say(String text) {
    final t = text.trim();
    if (t.isEmpty || !canSay) {
      return Future<void>.value();
    }
    return _guard((l) async {
      await l.say(t);
      if (!logging && identical(_link, l)) {
        chatMessages.add(
          RconChatMessage(
            timestamp: _hhmmssNow(),
            sender: 'Server',
            text: t,
            isServer: true,
          ),
        );
        chatRevision++;
        if (chatMessages.length > _maxChatMessages) {
          chatMessages.removeRange(0, chatMessages.length - _maxChatMessages);
        }
        status = 'Sent via RCON (live log is off, player replies will not appear here).';
        statusBad = false;
      }
      _changed();
    });
  }

  Future<bool> ban(RconPlayer p, String minutes) async {
    final min = banMinutes(minutes);
    if (min == null) {
      _say(banMinutesHint, bad: true);
      return false;
    }
    if (!canBanTime && min != 0) {
      _say('This game only supports permanent bans.', bad: true);
      return false;
    }
    final rev0 = _playersRev;
    var executed = false;
    final set = activeSet;
    final autoKick = set != null && rconBanAutoKicks(set, setKey: activeSetKey);
    final ok = await _guard((l) async {
      if (_playersRev != rev0 && !_playerStillPresent(p)) {
        _say('Player left before command ran.', bad: true);
        return;
      }
      if (l is RconBanAdvanced && set != null) {
        final planned = planRconBan(
          set,
          p,
          min,
          kick: !autoKick,
          forceIp: null,
          protocolOverride: protocol,
          gameKey: activeGameKey,
        );
        if (planned == null) {
          throw const RconError('This game cannot ban this player from here (no ID or IP known).');
        }
        final adv = l as RconBanAdvanced;
        if (planned.$2) {
          await adv.banId(p, min, kick: !autoKick);
        } else {
          await adv.banIp(p, min, kick: !autoKick);
        }
        executed = true;
        _consoleAdd('Banned ${Q3Text.plain(p.name)} (${min == 0 ? 'permanent' : '$min min'}).');
        _changed();
        _playersOf(l, await l.players());
        return;
      }
      await l.ban(p, min);
      executed = true;
      _consoleAdd('Banned ${Q3Text.plain(p.name)} (${min == 0 ? 'permanent' : '$min min'}).');
      _changed();
      if (!autoKick) {
        try {
          await l.kick(p);
        } on RconError {
          // already gone
        }
      }
      _playersOf(l, await l.players());
    });
    return ok && executed;
  }

  Future<void> unban(RconBan b) => _guard((l) async {
    if (l.protocol == 'BE') {
      final fresh = await l.bans();
      _bansOf(l, fresh);
      final candidates = <RconBan>[
        for (final x in fresh)
          if (battleyeBanMatches(b, x)) x,
      ];
      RconBan? resolved;
      if (candidates.length == 1) {
        resolved = candidates.first;
      } else if (candidates.length > 1 && parseBattleyeBanInfo(b.info).permanent && b.removeKey.isNotEmpty) {
        final exactByKey = candidates.where((x) => x.info == b.info && x.removeKey == b.removeKey).toList();
        if (exactByKey.length == 1) {
          resolved = exactByKey.first;
        }
      }
      if (resolved == null || !RegExp(r'^\d+$').hasMatch(resolved.removeKey)) {
        _say('Ban list changed on the server. Refresh and select the ban again.', bad: true);
        return;
      }
      await l.unban(resolved);
      _consoleAdd('Removed ban ${resolved.value}.');
      _bansOf(l, await l.bans());
      return;
    }
    await l.unban(b);
    _consoleAdd('Removed ban ${b.value}.');
    _bansOf(l, await l.bans());
  });

  static final RegExp _sensitiveRejectRx = RegExp(
    r'(?:unknown command|bad rcon|write protected|read only|can.?t set|invalid argument|invalid password|commandisreadonly|invalidarguments|unknowncommand|passwordnotset|not authorized|access denied|permission denied)',
    caseSensitive: false,
  );

  /// Runs sensitive commands (such as `connectpassword:set/clear`) with raw `traffic` logging
  /// suppressed so plaintext passwords never reach console lines, command history, or debug logs.
  /// Checks server replies for explicit rejections (including Frostbite non-`OK` responses).
  Future<bool> _execSensitive(
    List<String> wireCommands, {
    required String maskedConsoleLine,
    required String successStatus,
    String secretToRedact = '',
  }) {
    if (secretToRedact.isNotEmpty) {
      _rememberSessionSecret(secretToRedact);
    }
    return _guard((l) async {
      final prevTraffic = l.traffic;
      l.traffic = null;
      try {
        for (final cmd in wireCommands) {
          final reply = await l.exec(cmd);
          final trimmed = reply.trim();
          final up = trimmed.toUpperCase();
          final bf3Rejected = l.protocol == 'BF3' && up != 'OK';
          final gbxRejected = l.protocol == 'GBX' &&
              (trimmed.isEmpty || trimmed.toLowerCase() == 'false' || trimmed.toLowerCase().contains('fault'));
          final hllRejected = l.protocol == 'HLL' && (up == 'FAIL' || up.startsWith('FAIL ') || up.startsWith('FAIL:'));
          if (bf3Rejected || gbxRejected || hllRejected || (trimmed.isNotEmpty && _sensitiveRejectRx.hasMatch(trimmed))) {
            throw const RconError('The server rejected the password change.');
          }
        }
      } on RconError catch (e) {
        final msg = secretToRedact.isEmpty ? e.message : e.message.replaceAll(secretToRedact, '****');
        throw RconError(msg);
      } on Object catch (e) {
        if (secretToRedact.isNotEmpty && '$e'.contains(secretToRedact)) {
          throw const RconError('The command could not be sent.');
        }
        rethrow;
      } finally {
        if (identical(_link, l)) {
          l.traffic = prevTraffic;
        }
      }
      if (identical(_link, l)) {
        _consoleAdd(maskedConsoleLine);
        status = successStatus;
        statusBad = false;
      }
      _changed();
    });
  }

  /// Sets the server join password via `connectpassword:set` through [_execSensitive].
  Future<bool> setServerPassword(String newPassword) async {
    final set = activeSet;
    if (!connected || set == null) {
      return false;
    }
    final err = rconServerPasswordError(newPassword, protocol: protocol, utf8: set.utf8);
    if (err != null) {
      _say(err, bad: true);
      return false;
    }
    final plan = planRconServerPassword(set, newPassword, protocolOverride: protocol);
    if (plan == null) {
      _say('This game does not support changing the server password over RCON.', bad: true);
      return false;
    }
    return _execSensitive(
      plan.wireCommands,
      maskedConsoleLine: '> ${plan.displayPreview}',
      successStatus: 'Server password updated.',
      secretToRedact: newPassword,
    );
  }

  /// Clears the server join password via `connectpassword:clear` through [_execSensitive].
  Future<bool> clearServerPassword() async {
    final set = activeSet;
    if (!connected || set == null) {
      return false;
    }
    final plan = planRconServerPassword(set, null, protocolOverride: protocol);
    if (plan == null) {
      _say('This game does not support clearing the server password over RCON.', bad: true);
      return false;
    }
    return _execSensitive(
      plan.wireCommands,
      maskedConsoleLine: '> ${plan.displayPreview}',
      successStatus: 'Server password cleared.',
    );
  }

  Future<void> changeLevel(String map, {bool kickAll = false}) => _guard((l) async {
    await l.changeLevel(map, kickAll: kickAll && l.hasKickChange);
    _consoleAdd('Changing the level to $map.');
    if (identical(_link, l)) {
      status = 'Level changed to $map';
      statusBad = false;
    }
    _changed();
  });

  void _notify() {
    _cancelLogNotify();
    if (!busy) {
      final w = _idle;
      _idle = null;
      w?.complete();
    }
    if (!_disposed) {
      notifyListeners();
      _registry.ping();
      final sig = (_key, connected, _playersRev);
      if (sig != _lastPreviewSig) {
        final prevKey = _lastPreviewSig.$1;
        _lastPreviewSig = sig;
        previewChanges.value++;
        _registry.pingPreview(prevKey, _key);
      }
    }
  }

  Future<void> _onAppShutdown() async {
    if (_disposed) {
      return;
    }
    _stopAutoStatusTimer();
    _cancelNoLogTimer();
    _cancelLogNotify();
    if (logging) {
      await stopLog(byUser: false);
    } else {
      final lease = _upnpLease;
      _upnpLease = null;
      if (lease != null) {
        try {
          await lease.close();
        } on Object {
          // ignore on shutdown
        }
      }
      final l = _link;
      if (l != null) {
        try {
          await l.stopLog();
        } on Object {
          // ignore on shutdown
        }
      }
    }
    try {
      await _archiver.flush();
    } on Object {
      // ignore on shutdown
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final prevKey = _lastPreviewSig.$1;
    final hadPreview = _lastPreviewSig.$2 || prevKey.isNotEmpty;
    _lastPreviewSig = const ('', false, 0);
    _unregisterShutdown?.call();
    _unregisterShutdown = null;
    _registry.unregister(this);
    if (hadPreview) {
      _registry.pingPreview(prevKey, '');
    }
    _archiver.removeWarningListener(_onArchiverWarning);
    _cancelLogNotify();
    _stopAutoStatusTimer();
    _cancelNoLogTimer();
    _cancelPendingMapRelog();
    _closeUpnp();
    unawaited(_archiver.flush());
    _session++;
    _sessionSecrets.clear();
    _logSession++;
    _attempt++;
    _clearSession();
    logRedactors.remove(_secretLog.redact);
    logRedactors.remove(_redactSessionSecrets);
    _trying?.close();
    _trying = null;
    if (logging) {
      _endMatch();
    }
    logging = false;
    loggingHttp = false;
    _startingLog = false;
    _link?.close();
    _link = null;
    busy = false;
    final w = _idle;
    _idle = null;
    if (w != null && !w.isCompleted) {
      w.complete();
    }
    consoleSearchTick.dispose();
    previewChanges.dispose();
    super.dispose();
  }
}
