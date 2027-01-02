import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show Arma3JoinDecision, DebugLog, FileProblem, ProcessLauncher, ProtectedStore, GameAct, GameKeys, counted, JoinEntry, StartPlan, LibraryEntry, JoinRow, chooseRows, gameMenuActs, gameMenuName, rememberChoice, DeepLink, DeepLinkGate, MatchStore, RconError, modOfLaunch;
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/bands.dart';
import '../../core/clipboard.dart';
import '../../core/feed_auth.dart';
import '../../core/found_server.dart';
import '../../core/geo_service.dart';
import '../../core/host_bridge.dart';
import '../../core/lang.dart';
import '../../core/map_preview.dart' show MapPreviewLoader, libraryInstallDirsFor;
import '../../core/mono.dart';
import '../../core/rows.dart';
import '../../core/server_net.dart' show feedUrlFrom;
import '../../core/servers_model.dart';
import '../../core/steam_key.dart';
import '../../core/traffic.dart';
import '../../core/ui_settings.dart';
import '../../core/version.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../../web/web_layout.dart';
import '../../web/web_links.dart' show webFeedUrlFrom;
import '../games/game_file_problems.dart';
import '../games/game_icon_of.dart';
import '../games/whats_new.dart';
import '../home/about_windows.dart';
import '../host_ui_bridge.dart';
import '../settings/settings_window.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopAppNotice;
import '../widgets/menus.dart';
import '../widgets/paint.dart' show GameIcon, RehlswIcon, SkinIcon;
import '../widgets/scroll_lane.dart' show ScrollLane;
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import '../window/window_keys.dart';
import '../window/window_views.dart';
import 'bands.dart';
import 'bottom_parts.dart';
import 'classic_servers.dart';
import 'details_band.dart';
import 'export_dialog.dart';
import 'info_window.dart';
import 'join_dialogs.dart';
import 'lists_parts.dart';
import 'mobile_servers_shell.dart';
import 'retro_look.dart';
import 'retro_servers.dart';
import 'server_list.dart';
import 'sidebar.dart';
import 'sources_window.dart';
import 'tablet_servers_shell.dart';
import 'toolbar.dart';

part 'servers_window_dialogs.dart';
part 'servers_window_hosts.dart';
part 'servers_window_menus.dart';
part 'servers_window_qa.dart';

/// Servers main window (design window-01-servers and its extras).
class ServersWindow extends StatefulWidget {
  const ServersWindow({
    super.key,
    required this.model,
    required this.ui,
    this.freeGames = const <String>{},
    this.files,
    this.show = '',
    required this.launcher,
    required this.store,
    this.entries = const [],
    this.system,
    this.links,
    this.library,
    this.rconOpen,
    this.matches,
    this.startNotices = false,
    this.designSample = false,
    this.hasGames = hostHasGames,
    this.webLite = !hostHasDesktop,
  });

  /// True on Desktop; false on Web Lite where the Games tab stays visible in muted style and opens a desktop notice.
  final bool hasGames;

  /// True on Web Lite builds (overridable in tests to inspect Web Lite shell indicators).
  final bool webLite;

  /// True only when visual design compares pass `--design-sample`.
  final bool designSample;

  /// Rcon links to a server (null: none, the band says so); saved matches of the live log.
  final RconOpen? rconOpen;
  final MatchStore? matches;

  /// The start notices show (What's New, crash report, game file problems, Steam key hint); never in check runs.
  final bool startNotices;

  /// The library (08): installed games, free clients, join entries; null in tests.
  final AppLibrary? library;

  /// File dialog, job objects, program names (null: Windows).
  final JoinSystem? system;

  /// rehlsw:// links handed in (first start and from a second start); null: none.
  final Stream<String>? links;

  /// Join (07): program starts, saved passwords, library entries (area 08).
  final ProcessLauncher launcher;
  final ProtectedStore store;
  final List<JoinEntry> entries;

  /// A state shown at once for check runs: `row-menu`, `game-popup`, `list-menu`.
  final String show;

  final ServersModel model;
  final UiSettings ui;
  final Set<String> freeGames;

  /// Import and export files (null: the dialogs say so).
  final ListFiles? files;

  @override
  State<ServersWindow> createState() => _ServersWindowState();
}

class _ServersWindowState extends State<ServersWindow> with WidgetsBindingObserver {
  /// The Games dialogs of the game menu (install, update, runtimes).
  late final GamesFlows? _flows = widget.library == null ? null : GamesFlows(widget.library!, widget.model.settings, save: widget.model.settingsChanged);
  late final ServerListController _list = ServerListController(widget.model, widget.ui);
  bool _startupDefer = false;
  late final DetailsController _details = DetailsController(
    widget.model,
    paused: (r) => _startupDefer || _join.quiet(r) || _m.isTrafficPaused,
  );
  late final JoinController _join = JoinController(
    model: widget.model,
    ui: AppJoinUi(
      () => context,
      iconOf: (g) => widget.model.iconOf(g),
      entryIconOf: (g, id) {
        final lib = widget.library?.lib;
        if (lib != null && id.isNotEmpty) {
          final e = lib.byId(id);
          if (e != null) {
            final own = userIconName(e.iconFile);
            if (own.isNotEmpty) {
              return own;
            }
            return widget.model.iconOf(g, iconModOf(lib, e), id);
          }
        }
        return widget.model.iconOf(g, '', id);
      },
    )
      ..nameOfKey = ((k) => widget.model.catalog.byKey(k)?.name)
      ..rememberStart = (String game, String mode) {
        final d = widget.model.catalog.byName(game);
        if (d != null) {
          widget.model.settings.set('join.mode.${d.key}', mode);
          widget.model.settingsChanged();
        }
      },
    launcher: widget.launcher,
    store: widget.store,
    entries: widget.entries,
    system: widget.system,
    library: widget.library,
  )
    ..carrierOf = ((h, p) => widget.model.net.carrierOf(h, p))
    ..installCod2x = (widget.library == null || !isWindowsCod2xHost)
        ? null
        : (entry, info) async {
            if (!mounted) {
              return false;
            }
            final libEntry = widget.library!.lib.byId(entry.id);
            if (libEntry == null || libEntry.gameKey != 'callofduty2') {
              return false;
            }
            return runCod2xInstallUi(context, widget.library!, libEntry);
          }
    ..installCod4x = (widget.library == null || !isWindowsCod4xHost)
        ? null
        : (entry, info) async {
            if (!mounted) {
              return false;
            }
            final libEntry = widget.library!.lib.byId(entry.id);
            if (libEntry == null || libEntry.gameKey != 'callofduty4') {
              return false;
            }
            return runCod4xInstallUi(context, widget.library!, libEntry);
          }
    ..armaModDialog = (row, plan, {required nonStandardQport, required windows}) {
      if (!mounted) {
        return Future<Arma3JoinDecision>.value(const Arma3JoinDecision.cancel());
      }
      return showArma3ModDialog(
        context,
        row: row,
        plan: plan,
        nonStandardQport: nonStandardQport,
        windows: windows,
        openUrl: (url) async => (await widget.launcher.open(url)) == null,
      );
    };
  late final RconController _rcon = RconController(
    catalog: widget.model.catalog,
    store: widget.store,
    open: widget.rconOpen ?? (h, p, pw, s, {user = ''}) => throw const RconError('Rcon is not available in this build.'),
    matches: widget.matches,
    onVersion: (r, v) {
      r.rec = r.rec.copyWith(version: v);
      _m.touched();
    },
    onChanged: (r) => unawaited(_details.refreshRow(r, full: false)),
    onRulesRefresh: (r) => unawaited(_details.refreshRow(r, full: true)),
    onAdminAlert: (msg) {
      _m.note = 'Admin alert from ${msg.sender}: ${msg.text}';
      _m.noteOnly(notify: false);
    },
  );
  late final DeepLinkGate _gate = DeepLinkGate(
    widget.model.catalog,
    // 05 L32a: the links of the last minute are counted in running time
    monoMs,
    resolve: (h) async => await widget.model.queryResolve?.call(h, 3000) ?? (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(h) ? h : null),
  );
  StreamSubscription<String>? _linkSub;

  /// A link (J11): the core gate decides; a join or a server of the own network asks first.
  Future<void> _link(String text) async {
    final d = await _gate.handle(text);
    if (!mounted) {
      return;
    }
    final l = d.link;
    switch (d.kind) {
      case 'show':
        if (l != null) {
          await _m.showServer(l.host, l.port, l.game);
          if (mounted) {
            _setInfo(true);
          }
        }
      case 'ask' || 'notFound':
        final String? b;
        try {
          b = await _join.ui.ask(d.question, d.text, d.buttons);
        } finally {
          _gate.answered();
        }
        if (l == null || !mounted) {
          break;
        }
        if (b == 'Show server' || b == 'Connect') {
          final r = await _m.showServer(l.host, l.port, l.game);
          if (!mounted) {
            break;
          }
          _setInfo(true);
          if (b == 'Connect' && r != null) {
            await _join.connect(r);
          }
        }
      case 'install':
        // 07 J11a: the Install window of the game's free client; it loads nothing before the user says so there (16 X71)
        final d = l == null ? null : _m.catalog.byKey(GameKeys.norm(l.game));
        final install = _join.installClient;
        if (d == null || !(widget.library?.freeToGet(d.key) ?? false)) {
          _m.note = 'This link was refused.';
          _m.touched();
        } else if (install == null) {
          _m.note = 'Install the client of ${d.name} in the Games window.';
          _m.touched();
        } else if (_linkInstall) {
          _m.note = 'Another link is waiting for your answer: this one was dropped.';
          _m.touched();
        } else {
          _linkInstall = true;
          try {
            await install(d);
          } finally {
            _linkInstall = false;
          }
        }
      default:
        _m.note = d.kind == 'dropped' ? d.text : 'This link was refused.';
        _m.touched();
    }
  }

  /// 07 J11a: an Install window opened by a link is open.
  bool _linkInstall = false;

  // Raw splitter values while dragging (the shown value is clamped).
  double? _dragSide;
  double _sideMin = 0, _sideMax = double.infinity;

  /// Band heights while a band splitter is dragged, and the limits of the last layout.
  final Map<Band, double> _dragBand = <Band, double>{};
  final Map<Band, (double, double)> _bandLimits = <Band, (double, double)>{};

  late final TrafficMeter _traffic = TrafficMeter(widget.model.net.traffic);

  ServersModel get _m => widget.model;
  UiSettings get _ui => widget.ui;

  /// Forwarding helper so part-file extensions can call [setState] cleanly.
  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    if (hostHasGames && !kIsWeb && _m.userDir.isNotEmpty) {
      MapPreviewLoader.setDefaultUserDataDir(_m.userDir);
    }
    WidgetsBinding.instance.addObserver(this);
    NativeWindow.instance.showCount.addListener(_onWindowRestored);
    GeoService.instance.setEnabled(_m.settings.getBool(GeoService.enabledSettingKey, true));
    void loadGeo() => unawaited(GeoService.instance.ensureLoaded().then((_) {
      if (!mounted || !GeoService.instance.hasDatabase) {
        return;
      }
      // countries change which rows show and their order only with a region chosen or the list sorted by country
      if (_m.fGeoRegion.isEmpty && _m.sortColumn != 'country') {
        _m.rowsTouched();
      } else {
        _m.touched();
      }
    }));
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // the country data is the largest file of the page: the window is there first
        loadGeo();
        // a first visit has no game in the sidebar: it starts with the choice of one
        if (mounted &&
            widget.show.isEmpty &&
            WebLayoutScope.peekOf(context)?.isMobile != true &&
            _m.tab == ServersTab.internet &&
            _m.game.isEmpty &&
            _m.sidebarGames.isEmpty) {
          _pickerKey.currentState?.open();
        }
      });
    } else {
      loadGeo();
    }
    _details.addListener(_syncDetailsMeta);
    // --perf=options: Game Options of the entry named TITLE (else the first one), as the Games window opens it
    PerfProbe.openOptions = (String title) {
      final lib = widget.library;
      final all = lib?.lib.entries ?? const <LibraryEntry>[];
      final e = all.where((x) => x.title == title).firstOrNull ?? all.firstOrNull;
      if (lib != null && e != null && mounted) {
        openGameOptions(
          context,
          lib,
          e,
          iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
          settings: _m.settings.ini,
          onSettingsChanged: _m.settingsChanged,
        );
      }
    };
    PerfProbe.openGames = () => unawaited(_openGames());
    _hooksOf = this;
    // 14 U33a: the notes of an update through the services' hook, once
    if (widget.startNotices && widget.show.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        WindowViews.instance.whatsNewWindow?.call((v, notes) {
          if (mounted) {
            unawaited(showWhatsNew(context, v, [for (final n in notes) plat.UpdateNote(n.version, n.text)]));
          }
        });
      });
    }
    // 01 rule 11: problems of the game files show once after the start, never in check runs
    if (widget.startNotices && widget.show.isEmpty && _m.catalog.problems.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(showGameFileProblems(context, _m.catalog.problems, openFolder: GameOptionsBody.openUserGames));
        }
      });
    }
    // 01 rule 11c: a reload with new problems shows the window again
    if (widget.startNotices && widget.show.isEmpty) {
      _problemsHook = (ps) {
        if (mounted) {
          unawaited(showGameFileProblems(context, ps, openFolder: GameOptionsBody.openUserGames));
        }
      };
      gameFileProblemsHook = _problemsHook;
    }
    _list.firstRow = _m.scroll[_m.tab] ?? 0;
    // 07 J13a: "Install Client" of the Game required dialog opens the install window
    final flows = _flows;
    if (flows != null) {
      _join.installClient = (d, {String client = ''}) => runInDialogWindow(
        context,
        title: 'Install',
        size: const Size(440, 556),
        modal: false,
        windowKey: 'install:${d.key}',
        awaitExisting: true,
        run: (host) async {
          await flows.install(host, d.key, client: client);
        },
      );
    }
    _m.startAutoRefresh();
    final deferStartupNet = widget.show.isEmpty && !widget.designSample;
    final startTab = _m.tab;
    final startGame = _m.game;
    if (deferStartupNet) {
      _startupDefer = true;
      if (startTab == ServersTab.lists || startTab == ServersTab.history) {
        _m.openSavedTab();
      }
      unawaited(_finishStartupDefer(startTab: startTab, startGame: startGame));
    }
    _m.addListener(_follow);
    _m.rowsTick.addListener(_followRows);
    RconController.setTrafficPaused(_m.isTrafficPaused);
    _ui.addListener(_followUi);
    // 05 L29b: what shows the library (sidebar, picker, Game boxes, row icons) follows it at once
    widget.library?.changed.addListener(_m.touched);
    // 05 L24c: the Steam key hint checks REHLSW_STEAM_KEY (fallback LB_STEAM_KEY), session-only RAM key, and saved store (32-hex validated)
    _m.hasSteamKey = () => SteamKeySession.resolve(
      environment: plat.readEnvVar(readEnv, 'STEAM_KEY'),
      saved: widget.store.read('steam.key'),
    ).isNotEmpty;
    _m.hasFeedUrl = () => kIsWeb
        ? webFeedUrlFrom(_m.settings.get('masters.feedUrl')).isNotEmpty
        : hasEffectiveDesktopFeedUrl(
            feedUrlFrom(
              plat.readEnvVar(readEnv, 'STEAM_FEED_URL'),
              _m.settings.get('masters.feedUrl'),
            ),
          );
    _details.follow(_detailsShown);
    // Keep an active Rcon session alive while Refresh all purges and refills the Internet list.
    final sel = _m.selected;
    _lastSelectedRow = sel;
    if (sel != null || !_m.scanning) {
      _rcon.follow(sel);
    }
    (_join.ui as AppJoinUi)
      ..chooseExe = _join.chooseExe
      ..removeEntry = _join.removeEntry;
    _join.onRetryDetail = (r, res) {
      DetailsController.deliverExternal(_m, r, res);
      _m.updateLiveMeta(r, res);
    };
    _join.onAutoRetryStart = (r) {
      WindowViews.instance.notifyRetryChanged();
      unawaited(_openInfo(r));
    };
    _join.onRetryChanged = WindowViews.instance.notifyRetryChanged;
    _join.onGameLaunched = () {
      if (_ui.settings.getBool('app.closeOnLaunch', false)) {
        // 13 S41a: every window goes; closing for a game keeps the remembered windows (S41)
        unawaited(NativeWindow.closeForGame());
      }
    };
    // 07 J10f: a game started by Launch is a game start too (the Games window, every game menu)
    onGameStarted = _gameStarted;
    // 07 J10f: the missing runtimes are asked before a join starts a program, as before Launch (08 G42)
    if (flows != null && widget.library != null) {
      _join.flow.beforeStart = (e) async {
        final entry = widget.library!.lib.entries.where((x) => x.id == e.id).firstOrNull;
        if (entry != null) {
          return !mounted || await flows.beforeLaunch(context, entry);
        }
        if (e.exe.toLowerCase().endsWith('.exe')) {
          return !mounted || await flows.ensureLinuxRunner(context);
        }
        return true;
      };
    }
    _m.installedGames = () => widget.library?.installed;
    // 08 G57a: a removed game or library entry leaves no trace in the lists and settings
    widget.library?.onRemoved = (key, name, entries) => _m.forgetGame(key, name, entries: entries);
    _m.userIconOf = (game, folder, base, entry) => widget.library?.userIcon(game, folder, base: base, entry: entry) ?? '';
    _m.programIconOf = (game, entry) => widget.library?.programIcon(game, entry: entry) ?? '';
    // 08 G62: an answer no known game claims is offered as a new game
    _m.onUnknownGame = (f, address, name) => unawaited(_offerNewGame(f, address, name));
    // Server info windows (06 S0) connect through this window's join flow
    WindowViews.instance
      ..connect = (r) {
        final fullAuto = r.row.full && _join.autoRetry;
        _connect(r);
        if (!fullAuto && _join.retrying?.key != r.key) {
          unawaited(NativeWindow.instance.activate());
        }
      }
      ..connectOther = (r) {
        unawaited(_join.otherClient(r));
        unawaited(NativeWindow.instance.activate());
      }
      ..canConnectOther = (() => _join.choices.length >= 2)
      ..compatibleClientActions = _compatibleActions
      ..quiet = ((r) => _join.quiet(r) || _m.isTrafficPaused)
      ..autoRetry = (() => _join.autoRetry)
      ..setAutoRetry = _setAutoRetry
      ..isRetrying = ((r) => _join.retrying?.key == r.key)
      ..openGames = (() => unawaited(_openGames()))
      ..openSettings = (() => unawaited(_openSettings()))
      ..trayNotice = (() => showTrayNotice(context))
      ..addListener(_viewsChanged);
    _linkSub = widget.links?.listen((l) => unawaited(_link(l)));
    if (widget.show.isNotEmpty) {
      _showTimer = Timer(const Duration(seconds: 3), _showAtStart);
      if (UxSweep.repeat > 1) {
        unawaited(_showAgain());
      }
    }
    // The cache shows at once; a game without a cached list is scanned.
    if (_m.tab == ServersTab.internet && _m.game.isNotEmpty && _m.internetList == null) {
      unawaited(_m.refreshAll());
    } else if (_m.tab != ServersTab.internet) {
      unawaited(_m.refreshEntries());
    }
  }

  Future<void> _finishStartupDefer({required ServersTab startTab, required String startGame}) async {
    await SchedulerBinding.instance.endOfFrame;
    if (!mounted) {
      return;
    }
    final pending = _m.pendingCacheLoad;
    if (pending != null) {
      await pending;
      if (!mounted) {
        return;
      }
    }
    _startupDefer = false;
    _details.follow(_detailsShown);
    if (widget.show.isEmpty &&
        !widget.designSample &&
        (startTab == ServersTab.internet || startTab == ServersTab.lan) &&
        _m.tab == startTab &&
        _m.game == startGame) {
      _m.openSavedTab();
    }
  }

  ServersTab? _lastTab;
  ListRow? _lastSelectedRow;

  void _maybeRefreshOnSelect(ListRow? row) {
    if (!hostHasDesktop || row == null || _detailsShown) {
      return;
    }
    if (_join.quiet(row) || _m.isTrafficPaused) {
      return;
    }
    unawaited(_m.refreshRow(row));
  }

  /// A tab change restores that tab's scroll position; the details follow the selection.
  plat.UpdateInfo? _offered;

  bool _keepBoundDuringScan(ListRow? current) =>
      current != null &&
      _m.scanning &&
      _m.tab == ServersTab.internet &&
      _m.isSelected(current) &&
      current.rec.game == ServersModel.realOf(_m.game).$1;

  void _followRows() {
    if (!mounted) {
      return;
    }
    final sel = _m.selected;
    if (sel != null) {
      if (_detailsShown && !identical(sel, _details.row)) {
        _details.follow(true);
      }
      if (!identical(sel, _rcon.row)) {
        _rcon.follow(sel);
      }
      _lastSelectedRow = sel;
    } else if (!_m.scanning && _detailsShown && _details.row != null) {
      _details.follow(true);
    }
  }

  void _follow() {
    RconController.setTrafficPaused(_m.isTrafficPaused);
    // 14 U39: an update offer shows once
    final offer = _m.updateOffer;
    if (offer != null && !identical(offer, _offered)) {
      _offered = offer;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) {
          return;
        }
        final now = await showUpdateOffer(context, offer, appVersion, badBefore: _m.updateBadBefore, canReplace: _m.updateCanReplace);
        await _m.answerUpdate(now);
      });
    }
    if (_lastTab != _m.tab) {
      _lastTab = _m.tab;
      _list.firstRow = _m.scroll[_m.tab] ?? 0;
    }
    final sel = _m.selected;
    if (!_detailsShown || sel != null || !_keepBoundDuringScan(_details.row)) {
      _details.follow(_detailsShown);
    }
    // Keep an active Rcon session alive while Refresh all purges and refills the Internet list.
    if (!identical(sel, _lastSelectedRow)) {
      _lastSelectedRow = sel;
      _maybeRefreshOnSelect(sel);
    }
    if (sel != null || !_m.scanning) {
      _rcon.follow(sel);
    }
    if (kIsWeb && sel != null) {
      // after a double click could have ended: the band never opens under its second click
      _previewTimer ??= Timer(kDoubleTapTimeout, _ui.serverChosen);
    }
    // 05 L24c: once, never in check runs
    final hint = _m.steamKeyHint;
    if (hint != null) {
      _m.steamKeyHint = null;
      if (widget.startNotices && widget.show.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (mounted && await showSteamKeyHint(context, hint.$2)) {
            final open = openMasterServers;
            open != null ? open(hint.$1) : unawaited(_openSettings());
          }
        });
      }
    }
  }

  /// A further window opened or closed: the Games tool of reHLSW Retro follows (13 S100j).
  void _viewsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// The Games, Settings, and Server info panels inside this window where there is no runner (tests).
  OverlayEntry? _gamesHere;
  VoidCallback? _closeGamesHere;
  bool _openingGames = false;
  OverlayEntry? _settingsHere;
  VoidCallback? _closeSettingsHere;
  bool _openingSettings = false;
  final Map<String, OverlayEntry> _infoHere = <String, OverlayEntry>{};
  final Map<String, VoidCallback> _closeInfoHere = <String, VoidCallback>{};
  final Set<String> _openingInfo = <String>{};

  final GlobalKey<GamePickerState> _pickerKey = GlobalKey<GamePickerState>();
  final GlobalKey _listKey = GlobalKey();

  /// The Games window is open (13 S100j).
  bool get _gamesOpen => _gamesHere != null || WindowViews.instance.isOpen('games');

  /// The keys of this window's view (05 L2f); cleared when the window goes.
  WindowKeys? _keys;
  final FocusNode _filterNameFocus = FocusNode(debugLabel: 'filter name');

  void _focusFilterName() {
    if (_ui.colors.kit != null && _ui.rcon) {
      _setRcon(false);
    }
    if (!_ui.filters) {
      _setFilters(true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _filterNameFocus.requestFocus();
      }
    });
  }

  bool get _rconConsoleSearchActive => hostHasRcon && _ui.rcon;

  void _onCtrlShiftF() {
    if (_rconConsoleSearchActive) {
      _rcon.requestConsoleSearch(delta: 0);
    } else {
      _focusFilterName();
    }
  }

  void _onF3() {
    if (_rconConsoleSearchActive) {
      _rcon.requestConsoleSearch(delta: 1);
    } else {
      _focusFilterName();
    }
  }

  void _onShiftF3() {
    if (_rconConsoleSearchActive) {
      _rcon.requestConsoleSearch(delta: -1);
    }
  }

  Timer? _showTimer;
  void Function(List<FileProblem>)? _problemsHook;

  /// The window the hooks of [PerfProbe] and [WindowViews] lead into: the one built last.
  static _ServersWindowState? _hooksOf;

  /// The hooks go with their window, those of a later window stay.
  void _clearHooks() {
    if (!identical(_hooksOf, this)) {
      return;
    }
    _hooksOf = null;
    PerfProbe.openOptions = null;
    PerfProbe.openGames = null;
    WindowViews.instance
      ..connect = null
      ..connectOther = null
      ..canConnectOther = null
      ..compatibleClientActions = null
      ..quiet = null
      ..autoRetry = null
      ..setAutoRetry = null
      ..isRetrying = null
      ..openGames = null
      ..openSettings = null
      ..trayNotice = null;
  }

  void _syncDetailsMeta() {
    final r = _details.row;
    final live = _details.live;
    if (r != null && live != null && live.info != null) {
      _m.updateLiveMeta(r, live, queries: _details.queries);
    }
  }

  void _onWindowRestored() {
    _m.setAppLifecycle(hidden: false, inactive: false, stateName: 'window_restored');
    RconController.setTrafficPaused(_m.isTrafficPaused);
    _details.follow(_detailsShown);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _m.setAppLifecycle(hidden: true, inactive: false, stateName: state.name);
        RconController.setTrafficPaused(_m.isTrafficPaused);
      case AppLifecycleState.inactive:
        _m.setAppLifecycle(hidden: false, inactive: true, stateName: state.name);
        RconController.setTrafficPaused(_m.isTrafficPaused);
      case AppLifecycleState.resumed:
        _m.setAppLifecycle(hidden: false, inactive: false, stateName: state.name);
        RconController.setTrafficPaused(_m.isTrafficPaused);
        _details.follow(_detailsShown);
    }
  }

  void _minimizeNoTraffic() {
    _m.setMinimizedNoTraffic(true);
    RconController.setTrafficPaused(_m.isTrafficPaused);
    _details.follow(false);
    _m.note = 'Minimized (no traffic).';
    _m.noteOnly(notify: false);
    unawaited(NativeWindow.of(context).minimize());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NativeWindow.instance.showCount.removeListener(_onWindowRestored);
    _details.removeListener(_syncDetailsMeta);
    _showTimer?.cancel();
    _showTimer = null;
    _previewTimer?.cancel();
    final closeGames = _closeGamesHere;
    _gamesHere = null;
    _closeGamesHere = null;
    closeGames?.call();
    final closeSettings = _closeSettingsHere;
    _settingsHere = null;
    _closeSettingsHere = null;
    closeSettings?.call();
    final closeInfos = _closeInfoHere.values.toList();
    _closeInfoHere.clear();
    _infoHere.clear();
    for (final close in closeInfos) {
      close();
    }
    if (_problemsHook != null && identical(gameFileProblemsHook, _problemsHook)) {
      gameFileProblemsHook = null;
    }
    _keys?.clear();
    WindowViews.instance.removeListener(_viewsChanged);
    _clearHooks();
    // the hook of this window goes with it (a later window sets its own)
    if (onGameStarted == _gameStarted) {
      onGameStarted = null;
    }
    RconController.setTrafficPaused(false);
    closeUndockedConsoleWindow(_rcon);
    _rcon.dispose();
    _filterNameFocus.dispose();
    _m.removeListener(_follow);
    _m.rowsTick.removeListener(_followRows);
    _ui.removeListener(_followUi);
    widget.library?.changed.removeListener(_m.touched);
    _m.stopAutoRefresh();
    unawaited(_linkSub?.cancel());
    _join.dispose();
    _details.dispose();
    _list.dispose();
    _traffic.dispose();
    super.dispose();
  }

  void _endSide() {
    final v = _dragSide;
    if (v != null) {
      _ui.setSidebarWidth(v.clamp(_sideMin, _sideMax));
    }
    setState(() => _dragSide = null);
  }

  /// The Games button, the GAMES symbol and View > Games: the Games window opens or comes to the front (08 G0e).
  void _gamesTap() => unawaited(_openGames());

  /// A band splitter let go: the height kept (srv.detailsH, srv.rconH, srv.bandH), within the limits of the layout.
  void _endBand(Band b) {
    final v = _dragBand.remove(b);
    final lim = _bandLimits[b];
    if (v != null && lim != null) {
      final h = v.clamp(lim.$1, lim.$2);
      switch (b) {
        case Band.info:
          _ui.setDetailsHeight(h);
        case Band.rcon:
          _ui.setRconHeight(h);
        case Band.filters:
          break;
      }
    }
    setState(() {});
  }

  void _stopRetry() {
    _join.stopRetry();
    WindowViews.instance.notifyRetryChanged();
  }

  void _setAutoRetry(bool v) => setState(() {
    _join.autoRetry = v;
    if (!v) {
      _join.stopRetry();
    }
    WindowViews.instance.notifyRetryChanged();
  });

  /// Games with a free client that is not installed (not dimmed in sidebar).
  Set<String> _free() {
    final l = widget.library;
    if (l == null) {
      return widget.freeGames;
    }
    final inst = l.installed;
    return {
      for (final g in l.freeClients)
        if (!inst.contains(g)) g,
    };
  }

  /// Connect, double click, Enter, row menu: the core join flow (07).
  void _connect([ListRow? r]) {
    final row = r ?? _m.selected;
    if (row == null) {
      // 07 J16a: never nothing without a word
      _m.note = 'Choose a server first.';
      // the footer alone: a whole rebuild would take the keyboard focus off the Connect button
      _m.noteOnly(notify: false);
      return;
    }
    unawaited(_join.connect(row));
  }

  bool _mobileDetailsOpen = false;
  bool _webLiteStripDismissed = false;
  WebViewport? _lastViewport;

  /// Classic 2003 views have no Preview band, except inside the responsive tablet shell.
  bool get _detailsShown =>
      _mobileDetailsOpen || (_ui.info && (_lastViewport == WebViewport.tablet || _ui.oneWindow || _ui.colors.kit == null));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final vp = WebLayoutScope.maybeOf(context)?.viewport;
    if (vp != _lastViewport) {
      _lastViewport = vp;
      _details.follow(_detailsShown);
    }
  }

  void _followUi() => _details.follow(_detailsShown);

  /// Preview, Change filters and Rcon open and close their own band; the bands stack (06 S0: Preview, Rcon, Filters).
  void _setInfo(bool on) {
    _ui.setInfo(on);
    _details.follow(_detailsShown);
  }

  /// Opens the Preview band of a browser with the first chosen server ([UiSettings.serverChosen]).
  Timer? _previewTimer;

  /// "2 updates" under Games when clients of the library have a newer release, else none.
  String? _updatesLine() {
    final n = widget.library?.updateVersions.length ?? 0;
    return n == 0 ? null : (n == 1 ? '1 update' : '$n updates');
  }

  /// Tooltip for the Games nav item listing the games with an available client update.
  String? _updatesTip() {
    final lib = widget.library;
    if (lib == null) {
      return null;
    }
    final updates = lib.updateVersions;
    if (updates.isEmpty) {
      return null;
    }
    final items = <String>[];
    for (final r in lib.lib.listRows().take(2000)) {
      if (r.entry.incomplete || !updates.containsKey(r.entry.id)) {
        continue;
      }
      final note = r.note;
      items.add(note.isNotEmpty && !r.title.contains(note) ? '${r.title} ($note)' : r.title);
    }
    if (items.isEmpty) {
      for (final id in updates.keys) {
        final e = lib.lib.byId(id);
        if (e != null && !e.incomplete) {
          final title = entryName(lib.lib, e);
          if (title.isNotEmpty) {
            items.add(title);
          }
        }
      }
    }
    if (items.isEmpty) {
      return null;
    }
    final head = items.length == 1 ? tr('1 update') : tr('${items.length} updates');
    return items.length == 1 ? '$head: ${items.first}' : '$head:\n${items.join('\n')}';
  }

  void _setFilters(bool on) => _ui.setFilters(on);

  void _setRcon(bool on) {
    if (_ui.rcon != on && DebugLog.enabled) {
      DebugLog.log('win', '${on ? 'open' : 'close'} kind=rcon');
    }
    _ui.setRcon(on);
  }

  /// 07 J10f: a game started by Launch is a game start too (the Games window, every game menu): it moves up in the
  /// recent games and "Close all windows when a game starts" applies.
  void _gameStarted(LibraryEntry e, StartPlan plan) {
    final name = _m.catalog.byKey(e.gameKey)?.name ?? '';
    if (name.isNotEmpty) {
      _m.used(name);
      _m.settingsChanged();
    }
    // 07 J12a: followed like a joined game, shown by its title while it runs
    final lib = widget.library;
    final shown = lib == null ? '' : entryName(lib.lib, e);
    _join.followLaunch(shown.isNotEmpty ? shown : name, e.exePath, bySteam: plan.bySteam);
    _join.onGameLaunched?.call();
  }

  /// Counts the window's builds: parts kept over the steps of a size drag are made again when it changes.
  int _built = 0;
  final _Memo _sidebarMemo = _Memo();

  /// The hint of an empty list (05 L24); asked again while a scan runs (its progress).
  String _emptyText() {
    final c = RehlswTheme.of(context);
    final tab = _m.tab;
    return switch (tab) {
      // L24, L24b: the hint names where the game choice is: the filter bar of the classic looks, the sidebar of reHLSW
      ServersTab.internet when _m.game.isEmpty => RetroScope.of(context) != null
          ? 'Choose a game in the Game box above to list its internet servers.'
          : c.kit != null
          ? 'Choose a game in the filter below to list its internet servers.'
          : _ui.sidebar
          ? 'Choose a game in the sidebar to list its internet servers.'
          : 'Show the sidebar and choose a game to list its internet servers.',
      ServersTab.internet when _m.scanning => _m.internetList?.statusLine ?? '',
      ServersTab.internet => _m.internetList?.note.isNotEmpty ?? false ? shownNote(_m.internetList!.note) : 'No servers match the filters.',
      // L24g: entries the filters hide are no empty list
      ServersTab.lists || ServersTab.history when _m.entryCount > 0 => 'No servers match the filters.',
      // the classic looks have no paste field above the list: Ctrl+V does it there (05 L17); Retro has IP/Port above
      ServersTab.lists => c.kit != null
          ? 'This list is empty. Paste IP:port with Ctrl+V or use Add to list in the row menu.'
          : 'This list is empty. Paste IP:port above or use Add to list in the row menu.',
      ServersTab.history => 'Servers you join show here.',
      ServersTab.lan when _m.scanning => _m.lan.statusLine,
      ServersTab.lan => _m.lan.note.isNotEmpty ? _m.lan.note : 'No servers match the filters.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[_ui, _m]),
      builder: (context, _) {
        _built++;
        final tab = _m.tab;
        // 05 L2c: Quick add is the Map label's choice of the classic 2003 skin only
        _m.classicBar = RetroScope.of(context) == null && c.kit != null;
        final empty = _emptyText();
        // 05 L2e: off with nothing to refresh; while scanning Refresh all flips to Stop refresh and Quick refresh is off
        final busy = _m.scanning;
        final VoidCallback? quick = !busy && _m.canQuickRefresh ? () => unawaited(_m.quickRefresh()) : null;
        final VoidCallback? all = !busy && _m.canRefreshAll ? () => unawaited(_m.refreshAll()) : null;
        final VoidCallback? stop = busy ? _m.stopRefresh : null;
        // 05 L2f: consistent reHLSW shortcuts in every look (F5/F6, F3/Ctrl+F/Ctrl+Shift+F, Ctrl+T, Ctrl+M, Ctrl+N, Ctrl+R).
        void addServer() => showAddServer(context, _m);
        void toggleRcon() => _setRcon(!_ui.rcon);
        // Ctrl+T, Ctrl+M, Ctrl+N and Ctrl+R do nothing while a text field has the keyboard
        VoidCallback unlessTyping(VoidCallback f) => () {
          if (!editingText()) {
            f();
          }
        };
        final keyT = unlessTyping(_openTraceroute), keyM = unlessTyping(_minimizeNoTraffic);
        final keyN = unlessTyping(addServer), keyR = hostHasRcon ? unlessTyping(toggleRcon) : null;
        SingleActivator command(LogicalKeyboardKey key, {bool shift = false}) =>
            SingleActivator(key, control: !commandIsMeta, meta: commandIsMeta, shift: shift, includeRepeats: false);
        _keys = WindowKeys.of(context)
          // in a browser F5 is always this window's: nothing to refresh never reloads the page
          ?..set(LogicalKeyboardKey.f5, (busy ? stop : all) ?? (kIsWeb ? () {} : null))
          ..set(LogicalKeyboardKey.f6, quick)
          ..set(LogicalKeyboardKey.f3, _onF3)
          ..setShift(LogicalKeyboardKey.f3, _onShiftF3)
          ..setCtrl(LogicalKeyboardKey.keyF, _focusFilterName)
          ..setCtrlShift(LogicalKeyboardKey.keyF, _onCtrlShiftF);
        // Ctrl+T, Ctrl+M, Ctrl+N and Ctrl+R are the browser's own there
        if (hostHasDesktop) {
          _keys
            ?..setCtrl(LogicalKeyboardKey.keyT, keyT)
            ..setCtrl(LogicalKeyboardKey.keyM, keyM)
            ..setCtrl(LogicalKeyboardKey.keyN, keyN)
            ..setCtrl(LogicalKeyboardKey.keyR, keyR);
        }

        Widget wrapShortcuts(Widget child) => CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            if (hostHasDesktop) ...<ShortcutActivator, VoidCallback>{
              command(LogicalKeyboardKey.keyT): keyT,
              command(LogicalKeyboardKey.keyM): keyM,
              command(LogicalKeyboardKey.keyN): keyN,
              command(LogicalKeyboardKey.keyR): ?keyR,
            },
            command(LogicalKeyboardKey.keyF): _focusFilterName,
            command(LogicalKeyboardKey.keyF, shift: true): _onCtrlShiftF,
            const SingleActivator(LogicalKeyboardKey.f3, includeRepeats: false): _onF3,
            const SingleActivator(LogicalKeyboardKey.f3, shift: true, includeRepeats: false): _onShiftF3,
            const SingleActivator(LogicalKeyboardKey.f5, includeRepeats: false): ?(busy ? stop : all),
            const SingleActivator(LogicalKeyboardKey.f6, includeRepeats: false): ?quick,
          },
          child: child,
        );

        final viewport = WebLayoutScope.maybeOf(context)?.viewport;
        if (viewport == WebViewport.mobile) {
          return wrapShortcuts(
            MobileServersShell(
              model: _m,
              ui: _ui,
              detailsController: _details,
              empty: empty,
              emptyOf: _emptyText,
              onConnect: _connect,
              onRefreshAll: all,
              onStopRefresh: stop,
              onSources: () => showSources(context, _m),
              onAddServer: addServer,
              onExportList: _openExportDialog,
              onGames: _gamesTap,
              onSettings: () => unawaited(_openSettings()),
              onAbout: () => unawaited(showCredits(context)),
              onCopyAddress: _copy,
              onCopyLink: _copyLink,
              onAddedToList: _addedTo,
              onListMenu: (l, at) => showListMenu(context, _m, l, at, widget.files),
              onDetailsOpenChanged: (open) {
                if (_mobileDetailsOpen != open) {
                  _mobileDetailsOpen = open;
                  if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.idle) {
                    _details.follow(_detailsShown);
                  } else {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _details.follow(_detailsShown);
                      }
                    });
                  }
                }
              },
              hasGames: widget.hasGames,
              webLite: widget.webLite,
              webLiteStripDismissed: _webLiteStripDismissed,
              onDismissWebLiteStrip: () => setState(() => _webLiteStripDismissed = true),
            ),
          );
        }
        if (viewport == WebViewport.tablet) {
          final actions = ServerListActions(
            onSelect: _maybeRefreshOnSelect,
            onOpen: _connect,
            onMenu: _rowMenu,
            onCopy: _copy,
            onPaste: tab == ServersTab.history ? null : () => unawaited(_paste()),
            onDelete: _deleteOf(tab),
            onUndo: _undoOf(tab),
            onEmptyMenu: _emptyMenu,
          );
          return wrapShortcuts(
            TabletServersShell(
              model: _m,
              ui: _ui,
              listController: _list,
              listKey: _listKey,
              detailsController: _details,
              actions: actions,
              empty: empty,
              emptyOf: _emptyText,
              freeGames: _free(),
              installed: widget.library?.installed,
              onConnect: _connect,
              onRefreshAll: all,
              onStopRefresh: stop,
              onInfoToggle: () => _setInfo(!_ui.info),
              onFiltersToggle: () => _setFilters(!_ui.filters),
              onSources: () => showSources(context, _m),
              onAddServer: addServer,
              onExportList: _openExportDialog,
              onGames: _gamesTap,
              onSettings: () => unawaited(_openSettings()),
              onAbout: () => unawaited(showCredits(context)),
              onListMenu: (l, at) => showListMenu(context, _m, l, at, widget.files),
              onGameMenu: (g, at) => _gameMenu(g, at, sidebar: true),
              onPickerMenu: _gameMenu,
              filterNameFocus: _filterNameFocus,
              designSample: widget.designSample,
              hasGames: widget.hasGames,
              webLite: widget.webLite,
              webLiteStripDismissed: _webLiteStripDismissed,
              onDismissWebLiteStrip: () => setState(() => _webLiteStripDismissed = true),
            ),
          );
        }

        // reHLSW Retro (13 S100b, S100e): the old Classic window around the shared list and bands, drawn by the theme's look
        if (RetroScope.of(context) != null) {
          final actions = ServerListActions(
            onSelect: _maybeRefreshOnSelect,
            onOpen: _connect,
            onMenu: _rowMenu,
            onCopy: _copy,
            onPaste: tab == ServersTab.history ? null : () => unawaited(_paste()),
            onDelete: _deleteOf(tab),
            onUndo: _undoOf(tab),
            onEmptyMenu: _emptyMenu,
          );
          final del = _deleteOf(tab);
          return wrapShortcuts(
            RetroServersView(
                key: const ValueKey<String>('retro-shell'),
                model: _m,
                ui: _ui,
                traffic: _traffic,
                body: (area) => _listAndBands(area, actions, empty),
                onConnect: _connect,
                // 13 S100p: the tool bar mode on Connect, beside the tools and under View, as 05 L0
                onConnectMenu: _connectMenu,
                toolbarModes: _iconModes,
                onToolbarMenu: _toolbarMenu,
                onQuickRefresh: quick,
                onRefreshAll: all,
                onStopRefresh: stop,
                refreshing: busy,
                onRconToggle: toggleRcon,
                onInfoToggle: () => _setInfo(!_ui.info),
                onFiltersToggle: () => _setFilters(!_ui.filters),
                onAddServer: addServer,
                onSources: () => showSources(context, _m),
                onLists: () => unawaited(showServerLists(context, _m, widget.files)),
                onTraceroute: hostHasTraceroute ? _openTraceroute : null,
                onMinimizeNoTraffic: hostHasDesktop ? _minimizeNoTraffic : null,
                onExportList: _openExportDialog,
                onNewList: () => showTextDialog(
                  context,
                  title: 'New list',
                  label: 'Name of the new list:',
                  ok: 'Create',
                  onOk: (v) {
                    final n = v.trim();
                    if (n.isEmpty || !_m.createList(n)) {
                      _m.note = 'Could not create the list (name taken or limit reached).';
                      _m.touched();
                      return;
                    }
                    final kept = _m.lists.names.lastWhere((x) => x.toLowerCase() == n.toLowerCase(), orElse: () => _m.lists.names.last);
                    _m.useList(kept);
                    _m.setTab(ServersTab.lists);
                    _m.note = '"$kept" created.';
                    _m.touched();
                  },
                ),
                onDeleteList: () {
                  final cur = _m.lists.current;
                  showSkinDialog(
                    context,
                    title: 'Delete list',
                    body: (ctx, _) => Label(
                      'Delete the list "$cur" and all its servers?',
                      style: RehlswTheme.textOf(ctx).body,
                      color: RehlswTheme.of(ctx).text,
                    ),
                    buttons: <(String, bool, VoidCallback?)>[
                      ('Cancel', false, null),
                      (
                        'OK',
                        true,
                        () {
                          if (_m.deleteList(cur)) {
                            _m.note = 'Deleted $cur';
                            _m.touched();
                          }
                        },
                      ),
                    ],
                  );
                },
                onGames: _gamesTap,
                gamesOn: _gamesOpen,
                hasGames: widget.hasGames,
                onSettings: () => unawaited(_openSettings()),
                onAbout: () => unawaited(showCredits(context)),
                onProperties: () {
                  final r = _m.selected;
                  if (r != null) {
                    unawaited(_openInfo(r));
                  } else {
                    // as Connect (07 J16a): never nothing without a word
                    _m.note = 'Choose a server first.';
                    _m.noteOnly(notify: false);
                  }
                },
                onDelete: del == null
                    ? null
                    : () {
                        final s = _m.selection;
                        if (s.isNotEmpty) {
                          del(s.first);
                        }
                      },
                retryingOf: () => _join.retrying?.address ?? '',
                onCancelRetry: _stopRetry,
                onFakes: () => showFakeReport(context, _m),
                onIgnored: () => unawaited(showIgnoredServers(context, _m)),
                onGameMenu: (at) {
                  if (_m.game.isNotEmpty) {
                    _gameMenu(_m.game, at, pin: false);
                  }
                },
                // 13 S100k: the Games menu of the menu bar
                gameEntries: () => _gameEntries(_m.game, pin: false, servers: false),
                onStepped: _list.scrollToSelected,
                onAddGame: widget.library == null ? null : _addGame,
                onFindGames: widget.library == null ? null : _findGames,
              ),
            );
        }
        if (c.kit != null) {
          final actions = ServerListActions(
            onSelect: _maybeRefreshOnSelect,
            onOpen: _connect,
            onMenu: _rowMenu,
            onCopy: _copy,
            onPaste: tab == ServersTab.history ? null : () => unawaited(_paste()),
            // L19, L22a: Del takes rows out of the open list or the history, Ctrl+Z puts them back
            onDelete: _deleteOf(tab),
            onUndo: _undoOf(tab),
            onEmptyMenu: _emptyMenu,
          );
          return wrapShortcuts(
            ClassicServersView(
              model: _m,
              ui: _ui,
              listController: _list,
              listKey: _listKey,
              actions: actions,
              rcon: _rcon,
              emptyText: empty,
              emptyOf: _emptyText,
              onFiltersToggle: () => _setFilters(!_ui.filters),
              onAddServer: addServer,
              onSources: () => showSources(context, _m),
              onLists: () => unawaited(showServerLists(context, _m, widget.files)),
              onRconToggle: toggleRcon,
              onTraceroute: hostHasTraceroute ? _openTraceroute : null,
              onMinimizeNoTraffic: hostHasDesktop ? _minimizeNoTraffic : null,
              onExportList: _openExportDialog,
              onGames: _gamesTap,
              hasGames: widget.hasGames,
              onAddGame: widget.library == null ? null : _addGame,
              onFindGames: widget.library == null ? null : _findGames,
              onSettings: () => unawaited(_openSettings()),
              onAbout: () => unawaited(showCredits(context)),
              filterNameFocus: _filterNameFocus,
              retryingOf: () => _join.retrying?.address ?? '',
              onCancelRetry: _stopRetry,
              onConnect: _connect,
              onQuickRefresh: quick,
              onRefreshAll: all,
              onStopRefresh: stop,
              refreshing: busy,
              // 05 L0: Connect using other client and Auto-retry on a right click, as in reHLSW
              onConnectMenu: (at) => _connectMenu(at, iconModes: false),
              onFakes: () => showFakeReport(context, _m),
              onIgnored: () => unawaited(showIgnoredServers(context, _m)),
              // 05 L28b: the game menu on a right click of the filter's Game box
              onGameMenu: (at) {
                if (_m.game.isNotEmpty) {
                  _gameMenu(_m.game, at, pin: false);
                }
              },
            ),
          );
        }
        return wrapShortcuts(
          Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TitleBar(title: (kIsWeb || widget.webLite) ? 'reHLSW Web' : 'reHLSW', version: appVersion),
            // 05 L0: the names show where they fit
            LayoutBuilder(
              builder: (context, box) => ServersToolbar(
                width: box.maxWidth,
                onSidebar: () => _ui.setSidebar(!_ui.sidebar),
                tab: ServersTab.values.indexOf(tab),
                onTab: (i) => _m.setTab(ServersTab.values[i]),
                autoRetry: _join.autoRetry,
                onQuickRefresh: quick,
                onRefreshAll: all,
                onStopRefresh: stop,
                onInfo: () => _setInfo(!_ui.info),
                refreshing: busy,
                onConnect: _connect,
                iconsOnly: _ui.toolbarIcons,
                onConnectMenu: hostHasGames ? _connectMenu : null,
                onToolbarMenu: _toolbarMenu,
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Sidebar splitter: the design gives 190, scaled with the list text preset and zoom;
                  // cap at 40% at extreme text steps so the server list and bands keep enough width (13 S34).
                  final ls = RehlswTheme.listScaleOf(context);
                  final sideCap = (box.maxWidth * 0.43).roundToDouble();
                  final sideDefault = math.min((m.sizeSidebar * ls).roundToDouble(), sideCap);
                  final sideMin = math.min((m.px(150) * ls).roundToDouble(), (box.maxWidth * 0.37).roundToDouble());
                  final sideMax = math.max(sideMin, math.min((m.px(400) * ls).roundToDouble(), box.maxWidth - m.px(600)));
                  final side = (_dragSide ?? _ui.sidebarWidth ?? sideDefault).clamp(sideMin, sideMax);
                  _sideMin = sideMin;
                  _sideMax = sideMax;
                  final actions = ServerListActions(
                    onSelect: _maybeRefreshOnSelect,
                    onOpen: _connect,
                    onMenu: _rowMenu,
                    onCopy: _copy,
                    onPaste: tab == ServersTab.history ? null : () => unawaited(_paste()),
                    // L19, L22a: Del takes rows out of the open list or the history, Ctrl+Z puts them back
                    onDelete: _deleteOf(tab),
                    onUndo: _undoOf(tab),
                    onEmptyMenu: _emptyMenu,
                  );
                  return Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (_ui.sidebar)
                              // a size drag rebuilds this LayoutBuilder at every step: the sidebar is the same widget
                              // while its width and the window's state are (ResizeWatch); _SidebarHost listens to
                              // rowsTick and only rebuilds when visible sidebar game counts or mod lists change.
                              _sidebarMemo.of((_built, side), () => _SidebarHost(
                                model: _m,
                                builder: (context) => ServersSidebar(
                                  key: const ValueKey<String>('servers-sidebar'),
                                  width: side,
                                  model: _m,
                                  ui: _ui,
                                  freeGames: _free(),
                                  installed: widget.library?.installed,
                                  onListMenu: (l, at) => showListMenu(context, _m, l, at, widget.files),
                                  onGameMenu: (g, at) => _gameMenu(g, at, sidebar: true),
                                  pickerKey: _pickerKey,
                                  onPickerMenu: _gameMenu,
                                  onRecent: () {
                                    _setInfo(true);
                                    _list.scrollToSelected();
                                  },
                                  onRecentJoin: _connect,
                                  designSample: widget.designSample,
                                ),
                              )),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  if (tab == ServersTab.lists) PasteBar(model: _m),
                                  Expanded(child: LayoutBuilder(builder: (context, area) => _listAndBands(area, actions, empty))),
                                  // rows/progress changing redraw the count/progress line only when footer state actually changes
                                  _ButtonRowHost(
                                    model: _m,
                                    retryingOf: () => _join.retrying?.address ?? '',
                                    builder: (context) => ButtonRow(
                                      model: _m,
                                      filtersOn: _ui.filters,
                                      onFilters: () => _setFilters(!_ui.filters),
                                      onAddServer: () => showAddServer(context, _m),
                                      onRemove: () {
                                        final s = _m.selection;
                                        if (s.isNotEmpty) {
                                          _m.removeFromList(s);
                                        }
                                      },
                                      onFakes: () => showFakeReport(context, _m),
                                      onIgnored: () => unawaited(showIgnoredServers(context, _m)),
                                      onSources: () => showSources(context, _m),
                                      rconOn: _ui.rcon,
                                      onRcon: () => _setRcon(!_ui.rcon),
                                      retryingOf: () => _join.retrying?.address ?? '',
                                      onCancelRetry: _stopRetry,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Etched top edge of the list area under the toolbar, meeting the sidebar edge at the corner.
                      if (_ui.sidebar)
                        Positioned(
                          left: side - 1,
                          top: 0,
                          bottom: 0,
                          width: 2,
                          child: const EtchLine(axis: Axis.vertical),
                        ),
                      // L0: 2 px progress line on the list's top edge while rows stream in
                      Positioned(
                        left: _ui.sidebar ? side + 1 : 0,
                        right: 0,
                        top: 2,
                        height: 2,
                        child: ListenableBuilder(
                          listenable: Listenable.merge(<Listenable>[_m.rowsTick, _m.progressTick]),
                          builder: (context, _) {
                            final g = _m.tab == ServersTab.internet ? _m.internetList : null;
                            final total = g?.scanTotal ?? 0;
                            if (g == null || !g.scanning || total <= 0) {
                              return const SizedBox.shrink();
                            }
                            return IgnorePointer(
                              child: ColoredBox(
                                key: const ValueKey<String>('scan-progress'),
                                color: c.track,
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: (g.answered / total).clamp(0.0, 1.0),
                                  child: ColoredBox(color: c.indicator),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Positioned(
                        left: _ui.sidebar ? side - 1 : 0,
                        right: 0,
                        top: 0,
                        height: 1,
                        child: IgnorePointer(child: ColoredBox(color: c.etchDark)),
                      ),
                      Positioned(
                        left: _ui.sidebar ? side : 0,
                        right: 0,
                        top: 1,
                        height: 1,
                        child: IgnorePointer(child: ColoredBox(color: c.etchLight)),
                      ),
                      if (_ui.sidebar)
                        Positioned(
                          left: side - 3,
                          top: 0,
                          bottom: 0,
                          width: 7,
                          child: SplitHandle(axis: Axis.horizontal, onDrag: (dx) => setState(() => _dragSide = (_dragSide ?? side) + dx), onEnd: _endSide),
                        ),
                    ],
                  );
                },
              ),
            ),
            _NavBarHost(
              model: _m,
              gamesSubOf: () => widget.hasGames ? (widget.designSample ? '1 update' : _updatesLine()) : 'Desktop',
              builder: (context) => NavBar(
                selected: 1,
                onSelect: (i) {
                  if (i == 0) {
                    unawaited(_toggleWindow('games'));
                  } else if (i == 2) {
                    unawaited(_toggleWindow('settings'));
                  }
                },
                serversSub: '${grouped(_m.view.length)} listed',
                playing: _m.playing,
                traffic: _traffic,
                gamesSub: widget.hasGames ? (widget.designSample ? '1 update' : _updatesLine()) : 'Desktop',
                gamesTip: widget.hasGames && !widget.designSample ? _updatesTip : null,
                hasGames: widget.hasGames,
                built: const <int>{0, 1, 2},
              ),
            ),
          ],
        ),
        );
      },
    );
  }

  /// The list over the stacked bands (06 S0): Preview, Rcon, Filters, each open by itself; the list keeps at least its
  /// header and five rows; a closed band gives its height to the list; the Preview tab at the list foot while that band
  /// is closed.
  Widget _listAndBands(BoxConstraints area, ServerListActions actions, String empty) {
    final m = RehlswTheme.metricsOf(context);
    final tab = _m.tab;
    // 13 S100q: a folded band of reHLSW Retro leaves its opener in its place (Preview under the list, Filters at the
    // bottom); there the Preview band has no tab at the list foot
    final retro = RetroScope.of(context) != null;
    final opener = retro && !_ui.filters;
    final infoOpener = retro && !_ui.info;
    final openerH = (opener ? BandOpener.heightOf(context) : 0.0) + (infoOpener ? BandOpener.heightOf(context) : 0.0);
    // the Filters band's cards under each other where it is narrow (13 S34a); the band scroll handles overflow when
    // the stacked height exceeds the list floor
    final filtersH = FilterBand.heightFor(m, area.maxWidth, compact: WebLayoutScope.maybeOf(context)?.isCompact == true);
    final asks = <BandAsk>[
      if (_ui.info) BandAsk(Band.info, _dragBand[Band.info] ?? _ui.detailsHeight ?? m.heightBandDetails, m.px(150)),
      if (hostHasRcon && _ui.rcon) BandAsk(Band.rcon, _dragBand[Band.rcon] ?? _ui.rconHeight ?? m.heightBandRcon, m.heightBandRcon - m.px(64)),
      // Filters keeps its design height: never resized, never squeezed
      // (with a second row of cards where the band is narrow, 13 S34, S53d)
      if (_ui.filters) BandAsk(Band.filters, filtersH, filtersH),
    ];
    // 13 S34: where the bands' least heights do not fit beside the list's five rows (the largest text step), the list
    // gives up rows first: never a band over the window's edge
    final mins = asks.fold<double>(0, (a, b) => a + b.min);
    // 13 S34b: where even the list's header and one row do not fit beside the bands' least heights, the bands keep
    // them and scroll under the list
    final listFloor = math.min(area.maxHeight, m.rowHeader + m.rowList);
    final scroll = asks.isNotEmpty && mins > area.maxHeight - openerH - listFloor;
    final room = math.min(area.maxHeight - openerH, math.max(area.maxHeight - openerH - (m.rowHeader + 5 * m.rowList), mins));
    final heights = stackBands(scroll ? 0.0 : math.max(0.0, room), asks);
    _bandLimits.clear();
    for (var i = 0; i < asks.length; i++) {
      _bandLimits[asks[i].band] = (asks[i].min, bandMax(room, heights, i));
    }
    double height(Band b) => heights[asks.indexWhere((a) => a.band == b)];
    void drag(Band b, double dy) {
      final lim = _bandLimits[b]!;
      setState(() => _dragBand[b] = ((_dragBand[b] ?? height(b)) - dy).clamp(lim.$1, lim.$2));
    }

    final c = RehlswTheme.of(context);
    final list = ColoredBox(
      color: c.list,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            // the Preview tab sits on the rows' foot, above a sideways scroll lane (05 L34: nothing covers a lane)
            child: ServerList(
              key: _listKey,
              controller: _list,
              actions: actions,
              empty: empty,
              emptyOf: _emptyText,
              busy: _m.scanning && (tab == ServersTab.lan || (tab == ServersTab.internet && _m.game.isNotEmpty)),
              foot: _ui.info || retro ? null : PreviewTab(onOpen: () => _setInfo(true)),
              footHeight: PreviewTab.heightOf(context),
            ),
          ),
        ],
      ),
    );
    final under = <Widget>[
      if (infoOpener) BandOpener('Preview', key: const ValueKey<String>('info:opener'), onOpen: () => _setInfo(true)),
        for (final a in asks)
          switch (a.band) {
            Band.info => DetailsBand(
              controller: _details,
              ui: _ui,
              height: height(Band.info),
              onResize: (dy) => drag(Band.info, dy),
              onResizeEnd: () => _endBand(Band.info),
              onCollapse: () => _setInfo(false),
              onJoin: _connect,
              gameDirs: widget.library == null ? null : (k) => libraryInstallDirsFor(widget.library!.lib.entries, k),
            ),
            Band.rcon => RconBand(
              controller: _rcon,
              height: height(Band.rcon),
              onResize: (dy) => drag(Band.rcon, dy),
              onResizeEnd: () => _endBand(Band.rcon),
              onCollapse: () => _setRcon(false),
              onConnectServer: _connect,
            ),
            Band.filters => FilterBand(
              model: _m,
              height: height(Band.filters),
              mayStack: true,
              nameFocus: _filterNameFocus,
              onCollapse: () => _setFilters(false),
            ),
          },
        if (opener)
          ListenableBuilder(
            listenable: _m,
            builder: (context, _) => BandOpener(
              'Filters',
              key: const ValueKey<String>('filters:opener'),
              marked: _m.filtersNarrowing,
              suffix: _m.activeFilterSuffix,
              onOpen: () => _setFilters(true),
            ),
          ),
    ];
    if (scroll) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(height: listFloor, child: list),
          Expanded(
            child: ScrollLane(
              barKey: const ValueKey<String>('vscroll:bands'),
              builder: (context, sc) => SingleChildScrollView(
                controller: sc,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: under),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[Expanded(child: list), ...under],
    );
  }
}
