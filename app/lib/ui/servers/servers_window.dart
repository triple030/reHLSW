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

  /// 05 L17c, 08 G62: "This server's game is not in reHLSW yet. Add the game?", then Add a game at step 2.
  Future<void> _offerNewGame(FoundServer f, String address, String name) async {
    final lib = widget.library;
    if (lib == null || !mounted) {
      return;
    }
    final a = await AppJoinUi(() => context, iconOf: (_) => '').ask('Add a server', "This server's game is not in reHLSW yet. Add the game?", const ['Add', 'Cancel']);
    if (a != 'Add' || !mounted) {
      return;
    }
    await showAddGameWindow(context, addGameFlowOf(lib), server: f, address: address, name: name);
  }

  /// A further window opened or closed: the Games tool of reHLSW Retro follows (13 S100j).
  void _viewsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// The Games window inside this window where there is no runner (tests); null while none is open.
  OverlayEntry? _gamesHere;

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

  void _openTraceroute([ListRow? row]) {
    final host = (row ?? _m.selected)?.rec.host ?? '';
    unawaited(showTracerouteDialog(context, initialHost: host));
  }

  void _openExportDialog([List<ListRow>? rows]) {
    final listName = _m.tab == ServersTab.lists
        ? _m.lists.current
        : (_m.game.isNotEmpty ? _m.game : _m.tab.label);
    showExportDialog(
      context,
      model: _m,
      listName: listName,
      rows: rows ?? _m.view,
      files: widget.files,
      store: widget.store,
    );
  }

  void _copyRows(ListRow r) {
    final l = _rowsOf(r);
    final tsv = formatServerRowsTsv(l, _m, _list.currentColumns());
    unawaited(_copyNoted(tsv, l.length == 1 ? 'Copied row' : 'Copied ${l.length} rows'));
  }

  /// Copies [text]; [note] tells of it once it is on the clipboard.
  Future<void> _copyNoted(String text, String note) async {
    if (await copyText(text) && mounted) {
      _m.note = note;
      _m.noteOnly();
    }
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

  /// The Games window (08 G0) from the nav bar: its own top-level window of this process (kept place, else beside this
  /// one); where there is none (tests, other systems) inside this window.
  /// The Games window opens at its kept size ([gamesOpenSize], 13 S50).
  bool _openingGames = false;
  bool _openingSettings = false;
  final Set<String> _openingInfo = <String>{};

  Future<void> _openGames() async {
    final lib = widget.library;
    if (lib == null) {
      if (!widget.hasGames) {
        _openGamesDesktopNotice();
      }
      return;
    }
    if (_openingGames) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingGames = true;
      try {
        if (await NativeWindow.instance.openWindow('games', gamesOpenSize(_ui), at: _ui.windowPlace('games'), title: 'Games') != null) {
          return;
        }
      } finally {
        _openingGames = false;
      }
    }
    if (!mounted || _gamesHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      e.remove();
      e.dispose();
      if (identical(_gamesHere, e)) {
        _closeGamesHere = null;
        if (mounted) {
          setState(() => _gamesHere = null);
        } else {
          _gamesHere = null;
        }
      }
    }

    e = OverlayEntry(
      // 13 S28a, S28b: the theme of the opener as it is now; the keyboard is the panel's, Escape closes it
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) {
            final box = _boxed(
              key: const ValueKey<String>('games-window'),
              title: 'Games',
              onClose: close,
              width: metrics.px(290),
              height: metrics.px(640),
              theme: theme,
              metrics: metrics,
              ctx: ctx,
              child: GamesWindow(
                library: lib,
                ui: _ui,
                iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
                actions: gamesActions(
                  lib,
                  widget.launcher,
                  system: widget.system,
                  findServers: (name) {
                    close();
                    findServersOf(_m, name);
                  },
                ),
                onClose: close,
              ),
            );
            if (NativeWindow.canOpenFurther) {
              return FloatingPanel(width: metrics.px(290), height: metrics.px(640), shift: const Offset(-260, 0), child: box);
            }
            return Stack(
              children: <Widget>[
                Positioned.fill(child: ModalScrim(onTap: close)),
                Center(child: box),
              ],
            );
          },
        ),
      ),
    );
    overlay.insert(e);
    _closeGamesHere = close;
    setState(() => _gamesHere = e);
  }

  /// Web Lite fallback for the Games tab: opens a framed notice explaining that Games requires the desktop app.
  void _openGamesDesktopNotice() {
    if (!mounted || _gamesHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      e.remove();
      e.dispose();
      if (identical(_gamesHere, e)) {
        _closeGamesHere = null;
        if (mounted) {
          setState(() => _gamesHere = null);
        } else {
          _gamesHere = null;
        }
      }
    }

    e = OverlayEntry(
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) => LayoutBuilder(
            builder: (_, box) {
              final w = math.min(metrics.px(440), math.max(240.0, box.maxWidth.isFinite ? box.maxWidth - 20 : 440.0));
              final h = math.min(metrics.px(290), math.max(180.0, box.maxHeight.isFinite ? box.maxHeight - 20 : 290.0));
              final panel = _boxed(
                key: const ValueKey<String>('games-window'),
                title: 'Games',
                onClose: close,
                width: w,
                height: h,
                theme: theme,
                metrics: metrics,
                ctx: ctx,
                ownFrame: theme.kit != null || theme.hasSharpCorners,
                child: ColoredBox(
                  color: theme.content,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      TitleBar(title: 'Games', onClose: close),
                      Expanded(
                        child: DesktopAppNotice(
                          lead: SkinIcon(RehlswIcon.games, size: 24, color: theme.kit != null ? theme.text : theme.textSecondary),
                          headline: '${tr('Games')} requires the desktop app',
                          body: '',
                          inView: false,
                        ),
                      ),
                    ],
                  ),
                ),
              );
              return ScrimPanel(width: w, height: h, onScrim: close, child: panel);
            },
          ),
        ),
      ),
    );
    overlay.insert(e);
    _closeGamesHere = close;
    setState(() => _gamesHere = e);
  }

  /// Games > Add a game... of the classic menu bar (08 G50).
  void _addGame() {
    final lib = widget.library;
    if (lib == null) {
      return;
    }
    openAddGame(
      context,
      lib,
      iconOf: (k) => gameIconOf(_m.catalog, _m.iconOf, k),
      onAdded: (id) => _m.note = id == null ? '' : 'Game added to library.',
      say: (s) {
        _m.note = s;
        _m.touched();
      },
    );
  }

  /// 13 S98n: Games > Find installed games (08 G9 to G12) at once; the count goes to the footer's note.
  Future<void> _findGames() async {
    final lib = widget.library;
    if (lib == null || lib.finding) {
      return;
    }
    // 08 G12a: in steps, the note says it looks
    _m.note = 'Looking for installed games ...';
    _m.touched();
    final n = await lib.findInstalledAsync();
    _m.note = n > 0 ? '${counted(n, 'installed game')} found.' : 'No new installed games found.';
    _m.touched();
  }

  /// Settings top-level window (13 S19, S52: centred every time; overlay in tests without a runner).
  Future<void> _openSettings() async {
    OpenPopups.closeAll();
    if (_openingSettings) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingSettings = true;
      try {
        if (await NativeWindow.instance.openWindow(
              'settings',
              // 13 S19g: the size of the look's page at the text step in use
              SettingsWindow.openSizeFor(_ui),
              centre: true,
              title: 'Settings',
            ) !=
            null) {
          return;
        }
      } finally {
        _openingSettings = false;
      }
    }
    if (!mounted) {
      return;
    }
    if (_settingsHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      if (DebugLog.enabled) {
        DebugLog.log('win', 'close kind=settings overlay=true');
      }
      e.remove();
      e.dispose();
      if (identical(_settingsHere, e)) {
        _settingsHere = null;
        _closeSettingsHere = null;
      }
    }

    e = OverlayEntry(
      builder: (_) => ListenableBuilder(
        listenable: _ui,
        builder: (ctx, _) {
          final c = _ui.colors;
          final m = metricsFor(preset: _ui.preset, textPx: _ui.textPx);
          final want = SettingsWindow.visibleSizeFor(_ui);
          Widget buildAt(double w, double h, {required bool mobileFull}) {
            final settingsChild = SettingsHost(
              ui: _ui,
              catalog: _m.catalog,
              fs: _m.fs,
              userDir: _m.userDir,
              iconOf: (k) => gameIconOf(_m.catalog, _m.iconOf, k),
              library: widget.library,
              store: widget.store,
              saveNow: _m.settingsChanged,
              queryEnv: _m.net.queryEnv,
              servers: _m,
              onClose: close,
            );
            final Widget host = mobileFull
                ? SizedBox(
                    key: const ValueKey<String>('settings-floating'),
                    width: w,
                    height: h,
                    child: ColoredBox(color: c.content, child: settingsChild),
                  )
                : WindowPopIn(
                    enabled: _ui.smoothWindows,
                    child: _boxed(
                      key: const ValueKey<String>('settings-floating'),
                      title: 'Settings',
                      onClose: close,
                      width: w,
                      height: h,
                      theme: c,
                      metrics: m,
                      ctx: ctx,
                      ownFrame: true,
                      child: settingsChild,
                    ),
                  );
            final listExtra = (_ui.preset.text - 11).toDouble();
            final text = _ui.textStylesFor(m, colors: c);
            final theme = RehlswTheme(
              colors: c,
              metrics: m,
              text: text,
              listExtra: listExtra,
              smoothWindows: _ui.smoothWindows,
              child: mobileFull
                  ? ThemedModal(onEscape: close, builder: (_, _, _) => host)
                  : kIsWeb
                  ? ThemedModal(onEscape: close, builder: (_, _, _) => ScrimPanel(width: w, height: h, onScrim: close, child: host))
                  : NativeWindow.canOpenFurther
                  ? FloatingPanel(width: w, height: h, child: host)
                  : Center(child: host),
            );
            return DefaultTextStyle(
              style: theme.text.body.copyWith(color: c.text),
              child: theme,
            );
          }

          return LayoutBuilder(
            builder: (layoutCtx, box) {
              final isMobile = WebLayoutScope.maybeOf(layoutCtx)?.isMobile == true;
              if (isMobile && box.maxWidth.isFinite && box.maxHeight.isFinite) {
                return buildAt(box.maxWidth, box.maxHeight, mobileFull: true);
              }
              final maxW = box.maxWidth.isFinite ? math.max(320.0, box.maxWidth - 20) : want.width;
              final maxH = box.maxHeight.isFinite ? math.max(320.0, box.maxHeight - 20) : want.height;
              return buildAt(math.min(want.width, maxW), math.min(want.height, maxH), mobileFull: false);
            },
          );
        },
      ),
    );
    overlay.insert(e);
    _settingsHere = e;
    _closeSettingsHere = close;
    if (DebugLog.enabled) {
      DebugLog.log('win', 'open kind=settings overlay=true');
    }
  }

  OverlayEntry? _settingsHere;
  VoidCallback? _closeSettingsHere;
  VoidCallback? _closeGamesHere;

  /// 13 S53g: Games and Settings of the reHLSW nav bar and the classic icon bar: in multi-window mode bring an already
  /// open window to the front with one click; in overlay mode (Web / tests) toggle it closed.
  Future<void> _toggleWindow(String kind) async {
    final v = WindowViews.instance.viewOf(kind);
    if (NativeWindow.multiWindow && v != null) {
      await (kind == 'games' ? _openGames() : _openSettings());
      return;
    }
    final here = kind == 'games' ? _closeGamesHere : _closeSettingsHere;
    if (here != null) {
      here();
      return;
    }
    await (kind == 'games' ? _openGames() : _openSettings());
  }

  /// A window laid over this one without a runner (tests, other systems): the reHLSW box, or the frame of a program wide
  /// look (13 S100, W7) with the window's own title bar left out.
  Widget _boxed({
    required Key key,
    required String title,
    required VoidCallback onClose,
    required double width,
    required double height,
    required RehlswColors theme,
    required RehlswMetrics metrics,
    required Widget child,
    BuildContext? ctx,
    bool ownFrame = false,
  }) => Container(
    key: key,
    width: width,
    height: height,
    decoration: BoxDecoration(
      borderRadius: ownFrame ? null : BorderRadius.circular(metrics.px(8)),
      border: Border.all(color: theme.edge),
      boxShadow: dialogShadows(theme),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  /// The Server info panels inside this window by row key, where there is no runner.
  final Map<String, OverlayEntry> _infoHere = <String, OverlayEntry>{};
  final Map<String, VoidCallback> _closeInfoHere = <String, VoidCallback>{};

  /// Server info window of a row (06 S0): its own top-level window, one per server (the same server again: its window comes
  /// to the front), in the middle of the screen every time, size kept; where there is no runner (tests) inside this window.
  Future<void> _openInfo(ListRow r) async {
    final kind = WindowViews.instance.infoKind(r);
    final first = _ui.infoSize;
    final open = first + Offset(_ui.infoCvars ? UiSettings.infoCvarsWidth : 0, 0);
    final shift = WindowViews.instance.infoShift(kind);
    // not by the window kind: servers without an address share one
    final key = r.key;
    if (_openingInfo.contains(key)) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingInfo.add(key);
      try {
        if (await NativeWindow.instance.openWindow(kind, open, centre: true, shift: shift, title: infoWindowName, fill: infoWindowFill(r)) != null) {
          return;
        }
      } finally {
        _openingInfo.remove(key);
      }
    }
    if (!mounted || _infoHere.containsKey(key)) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      if (DebugLog.enabled) {
        DebugLog.log('win', 'close kind=$kind overlay=true');
      }
      if (identical(_infoHere[key], e)) {
        _infoHere.remove(key);
        _closeInfoHere.remove(key);
      }
      e.remove();
      e.dispose();
    }

    e = OverlayEntry(
      // 13 S28a, S28b: the theme of the opener as it is now; the keyboard is the panel's, Escape closes it
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) {
            final panel = ListenableBuilder(
              listenable: _ui,
              builder: (context, _) => _boxed(
                key: const ValueKey<String>('info-overlay'),
                title: 'Server info',
                onClose: close,
                width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                height: _ui.infoSize.height,
                theme: theme,
                metrics: metrics,
                ctx: context,
                child: ServerInfoWindow(
                  model: _m,
                  ui: _ui,
                  row: r,
                  paused: (row) => _join.quiet(row) || _m.isTrafficPaused,
                  autoRetry: () => _join.autoRetry,
                  setAutoRetry: hostHasGames ? _setAutoRetry : null,
                  isRetrying: (row) => _join.retrying?.key == row.key,
                  onConnect: (x) {
                    final fullAuto = x.row.full && _join.autoRetry;
                    if (!fullAuto && _join.retrying?.key != x.key) {
                      close();
                    }
                    _connect(x);
                  },
                  onConnectOther: (x) {
                    close();
                    unawaited(_join.otherClient(x));
                  },
                  canConnectOther: () => _join.choices.length >= 2,
                  compatibleClientActions: (x) => <(String, String, VoidCallback)>[
                    for (final (entry, label) in _join.compatibleClients(x))
                      (
                        label,
                        _entryIcon(entry),
                        () {
                          close();
                          unawaited(_join.connectWithEntry(x, entry));
                        },
                      ),
                  ],
                  onClose: close,
                ),
              ),
            );
            if (kIsWeb) {
              return ListenableBuilder(
                listenable: _ui,
                builder: (context, _) => ScrimPanel(
                  width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                  height: _ui.infoSize.height,
                  onScrim: close,
                  child: panel,
                ),
              );
            }
            if (NativeWindow.canOpenFurther) {
              return ListenableBuilder(
                listenable: _ui,
                builder: (context, _) => FloatingPanel(
                  width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                  height: _ui.infoSize.height,
                  shift: shift,
                  child: panel,
                ),
              );
            }
            return Stack(
              children: <Widget>[
                Positioned.fill(child: ModalScrim(onTap: close)),
                Center(child: panel),
              ],
            );
          },
        ),
      ),
    );
    overlay.insert(e);
    _infoHere[key] = e;
    _closeInfoHere[key] = close;
  }

  /// Check runs (`--show=view-stress`, offscreen only): further windows opened and closed 100 times, the same server
  /// twice, a double close and late calls on a closed window, Games between them; at the end the main window closes while
  /// a Server info window is open. Progress lines go to REHLSW_STRESS_LOG.
  Future<void> _viewStress(List<ListRow> v) async {
    final logPath = readEnv('REHLSW_STRESS_LOG');
    void log(String s) {
      if (logPath != null) {
        appendLogLine(logPath, s);
      }
    }

    final w = NativeWindow.instance;
    // the first window stays open this long (ms, REHLSW_STRESS_FIRST): a window that is only opened
    final stressFirst = int.tryParse(readEnv('REHLSW_STRESS_FIRST') ?? '') ?? 0;
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    for (var i = 0; i < 100 && mounted; i++) {
      final r = v[i % math.min(v.length, 3)];
      final kind = WindowViews.instance.infoKind(r);
      log('open $i');
      final id = await w.openWindow(kind, _ui.infoSize, centre: true, title: 'Server info');
      log('opened $i view $id');
      await pause(stressFirst);
      // the same server again: its window comes to the front
      final again = await w.openWindow(kind, _ui.infoSize, centre: true, title: 'Server info');
      log('again $i view $again');
      final games = i % 4 == 0 ? await w.openWindow('games', const Size(290, 640)) : null;
      log('games $i view $games');
      await pause(80 + (i % 5) * 40);
      if (id != null) {
        final view = NativeWindow.view(id);
        log('close $i');
        unawaited(view.close());
        if (stressFirst > 0 && i == 0) {
          // the first window: one plain close, then a long pause (a crash once came here)
          await pause(stressFirst);
          log('closed $i');
        }
        unawaited(view.close());
        await pause(i % 3 * 20);
        // late calls on a window that is gone
        unawaited(view.setFrame(EdgeInsets.zero, 6, min: const Size(600, 300)));
        unawaited(view.activate());
      }
      if (games != null) {
        unawaited(NativeWindow.view(games).close());
      }
      await pause(30);
      log('cycle $i view $id again $again games $games');
    }
    log('cycles done');
    if (v.isNotEmpty) {
      await w.openWindow(WindowViews.instance.infoKind(v.first), _ui.infoSize, centre: true, title: 'Server info');
      await pause(300);
      log('closing the main window with a view open');
      unawaited(w.close());
    }
  }

  /// Check runs (`--show=view-stress-all`, offscreen only, tools/perf/leak.ps1): Settings, Games and a
  /// Server info window opened and closed in turn (REHLSW_STRESS_CYCLES rounds, 60 by default); after each round the
  /// resident memory goes to REHLSW_STRESS_LOG, so a window that stays in memory shows as a rising line.
  Future<void> _viewStressAll(List<ListRow> v) async {
    final logPath = readEnv('REHLSW_STRESS_LOG');
    void log(String s) {
      if (logPath != null) {
        appendLogLine(logPath, s);
      }
    }

    final rounds = (int.tryParse(readEnv('REHLSW_STRESS_CYCLES') ?? '') ?? 60).clamp(1, 1000);
    final w = NativeWindow.instance;
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    final kinds = <(String, Size, String)>[
      ('settings', SettingsWindow.defaultSize, 'Settings'),
      ('games', const Size(290, 640), 'Games'),
      if (v.isNotEmpty) (WindowViews.instance.infoKind(v.first), _ui.infoSize, 'Server info'),
    ];
    for (var i = 0; i < rounds && mounted; i++) {
      for (final (kind, size, title) in kinds) {
        final id = await w.openWindow(kind, size, centre: true, title: title);
        await pause(250);
        if (id != null) {
          await NativeWindow.view(id).close();
        }
        await pause(100);
      }
      log('cycle $i rss ${residentBytes()}');
    }
    log('cycles done');
  }

  final GlobalKey<GamePickerState> _pickerKey = GlobalKey<GamePickerState>();

  String _entryIcon(JoinEntry entry) {
    final lib = widget.library?.lib;
    final g = _m.catalog.byKey(entry.gameKey)?.name ?? '';
    if (lib != null && entry.id.isNotEmpty) {
      final le = lib.byId(entry.id);
      if (le != null) {
        final own = userIconName(le.iconFile);
        if (own.isNotEmpty) {
          return own;
        }
        return _m.iconOf(g, iconModOf(lib, le), entry.id);
      }
    }
    final mod = modOfLaunch(entry.launchOptions);
    return _m.iconOf(g, mod, entry.id);
  }

  List<(String, String, VoidCallback)> _compatibleActions(ListRow r) => <(String, String, VoidCallback)>[
    for (final (entry, label) in _join.compatibleClients(r))
      (
        label,
        _entryIcon(entry),
        () {
          unawaited(_join.connectWithEntry(r, entry));
          unawaited(NativeWindow.instance.activate());
        },
      ),
  ];

  /// Connect menu (05 L0, design window-extra-connect-menu).
  void _connectMenu(Offset at, {bool iconModes = true}) {
    if (!hostHasGames) {
      // no clients to choose from: the icon modes are all there is
      if (iconModes) {
        showMenuAt(context, at, _iconModes(), minWidth: 140);
      }
      return;
    }
    final r = _m.selected;
    final compat = r == null ? const <(JoinEntry, String)>[] : _join.compatibleClients(r);
    showMenuAt(context, at, <MenuEntry>[
      if (r != null && compat.length >= 2)
        MenuEntry(
          'Join with',
          key: const ValueKey<String>('menu:join-with'),
          submenu: <MenuEntry>[
            for (final (entry, label) in compat)
              MenuEntry(label, raw: true, icon: GameIcon(_entryIcon(entry)), onTap: () => unawaited(_join.connectWithEntry(r, entry))),
            const MenuEntry.separator(),
            MenuEntry(
              'Connect using other client...',
              key: const ValueKey<String>('menu:other-client'),
              enabled: _join.choices.length >= 2,
              onTap: () => unawaited(_join.otherClient(r)),
            ),
          ],
        )
      else
        MenuEntry(
          'Connect using other client...',
          key: const ValueKey<String>('menu:other-client'),
          checked: false,
          enabled: r != null && _join.choices.length >= 2,
          onTap: r == null ? null : () => unawaited(_join.otherClient(r)),
        ),
      MenuEntry('Auto-retry', key: const ValueKey<String>('menu:auto-retry'), checked: _join.autoRetry, onTap: () => _setAutoRetry(!_join.autoRetry)),
      // the classic looks have no toolbar icon modes
      if (iconModes) ...<MenuEntry>[const MenuEntry.separator(), ..._iconModes()],
    ], minWidth: 210);
  }

  List<MenuEntry> _iconModes() => <MenuEntry>[
    MenuEntry('Icons only', key: const ValueKey<String>('menu:icons'), checked: _ui.toolbarIcons, onTap: () => _ui.setToolbarIcons(true)),
    MenuEntry('Icons + text', key: const ValueKey<String>('menu:icons-text'), checked: !_ui.toolbarIcons, onTap: () => _ui.setToolbarIcons(false)),
  ];

  void _toolbarMenu(Offset at) => showMenuAt(
    context,
    at,
    <MenuEntry>[
      ..._iconModes(),
      if (!_ui.oneWindow) ...<MenuEntry>[
        const MenuEntry.separator(),
        if (hostHasTraceroute) MenuEntry('Traceroute...', key: const ValueKey<String>('toolbar-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
        MenuEntry('Export list...', key: const ValueKey<String>('toolbar-menu:export'), enabled: _m.view.isNotEmpty, onTap: _openExportDialog),
        if (hostHasDesktop) MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('toolbar-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
      ],
    ],
    minWidth: _ui.oneWindow ? 140 : 190,
  );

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

  /// The rows an action of [r] applies to (L31): the selection when [r] is in it, else [r] alone.
  List<ListRow> _rowsOf(ListRow r) {
    final s = _m.selection;
    return s.length > 1 && s.any((x) => x.key == r.key) ? s : <ListRow>[r];
  }

  void _copy(ListRow r) {
    final l = _rowsOf(r);
    final text = [for (final x in l) x.address].join(String.fromCharCodes(const [13, 10]));
    unawaited(_copyNoted(text, l.length == 1 ? 'Copied ${r.address}' : 'Copied ${l.length} addresses'));
  }

  /// 05 L17f: every tab but History, into the list Add a server fills there; the tab stays.
  Future<void> _paste() async {
    if (_m.tab == ServersTab.history) {
      return;
    }
    final list = _m.addList;
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) {
      return;
    }
    if (_m.lists.current != list && _m.lists.names.contains(list)) {
      _m.useList(list);
    }
    _m.paste(d?.text ?? '');
  }

  void Function(ListRow r)? _deleteOf(ServersTab tab) => switch (tab) {
    ServersTab.lists => (r) => _m.removeFromList(_rowsOf(r)),
    ServersTab.history => (r) => _m.removeFromHistory(_rowsOf(r)),
    _ => null,
  };

  VoidCallback? _undoOf(ServersTab tab) => switch (tab) {
    ServersTab.lists => () => _m.undoRemove(),
    ServersTab.history => () => _m.undoHistoryRemove(),
    _ => null,
  };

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

  Future<void> _launchInstalledEntry(LibraryEntry e) async {
    final lib = widget.library;
    if (lib == null || !mounted) {
      return;
    }
    final flows = _flows;
    if (flows != null) {
      final missing = flows.checkMissingExecutable(e);
      if (missing != null) {
        await flows.showMissingExe(context, e, info: missing);
        return;
      }
      if (!mounted || !await flows.beforeLaunch(context, e)) {
        return;
      }
    }
    final err = await launchEntry(lib, widget.launcher, e);
    if (err != null && err.isNotEmpty) {
      if (flows != null && GamesFlows.isMissingExeError(err) && mounted) {
        await flows.showMissingExe(context, e);
      } else {
        _m.note = err;
        _m.touched();
      }
    }
  }

  /// Launch of the game menu (05 L28, 07 J10g): the game [g] without a server. The only install, else the version of
  /// Choose version... (`join.pick.<game>`), else the version question of the join (J14). The missing runtimes are
  /// asked first (08 G42, GD13); the start is the one planned start (07 J10b).
  Future<void> _launchGame(String g) async {
    final lib = widget.library;
    final d = _m.catalog.byName(ServersModel.realOf(g).$1);
    if (lib == null || d == null) {
      return;
    }
    final mine = gameMenuRows(lib, d.key);
    if (mine.isEmpty) {
      return;
    }
    final versions = lib.executableVersionsFor(d.key);
    var row = actRowOf(mine, versions, _m.settings.get('join.pick.${d.name}'));
    final chosen = versions.length < 2 || versions.any((v) => v.id == _m.settings.get('join.pick.${d.name}'));
    if (!chosen) {
      final pick = await _join.ui.choose(g, versions);
      row = pick == null ? null : mine.where((r) => r.id == pick.$1.id).firstOrNull;
    }
    // a Doom client installed for another Doom game starts the data of this one (07 J13c)
    final e = row?.entry == null ? null : launchRowFor(row!, d.key, folderFiles(row.entry!.exePath)).entry;
    if (e == null || !mounted) {
      return;
    }
    await _launchInstalledEntry(e);
  }

  /// Game menu (05 L28, design window-extra-game-menu-sidebar): right click on a game of the sidebar or the game popup.
  /// Entries without a handler are disabled.
  void _gameMenu(String g, Offset at, {bool sidebar = false, bool pin = true}) =>
      showMenuAt(context, at, _gameEntries(g, sidebar: sidebar, pin: pin), minWidth: 190);

  /// The entries of the game menu of [g] (05 L28). [servers] false: the game part alone, for the Games menu of
  /// reHLSW Retro (13 S100k: the server entries are in its Server list menu); an empty [g] disables them.
  List<MenuEntry> _gameEntries(String g, {bool sidebar = false, bool pin = true, bool servers = true}) {
    final lib = widget.library;
    final d = _m.catalog.byName(ServersModel.realOf(g).$1);
    final mine = lib == null || d == null ? const <GameRow>[] : gameMenuRows(lib, d.key);
    final base = lib == null ? null : gamesActions(lib, widget.launcher, system: widget.system, findServers: (_) {});
    final flows = _flows;
    final updateRow = mine.where((r) => r.update != null).firstOrNull;
    final installable = lib != null && d != null && lib.clientsOf(d.key).any((m) => m.steamApp == 0);
    final update = mine.map((r) => r.update).whereType<String>().firstOrNull;
    void note(String s) {
      if (s.isNotEmpty) {
        _m.note = s;
        _m.touched();
      }
    }

    final versions = lib == null || d == null ? const <JoinEntry>[] : lib.executableVersionsFor(d.key);
    // 07 J10g: the one entry the menu acts on: what Launch starts without asking, else the first
    final act = d == null ? null : actRowOf(mine, versions, _m.settings.get('join.pick.${d.name}'));
    // a Doom client installed for another Doom game starts the data of this one (07 J13c)
    final actEntry = act?.entry == null || d == null ? act?.entry : launchRowFor(act!, d.key, folderFiles(act.entry!.exePath)).entry;
    final plan = lib == null || actEntry == null ? null : launchPlanOf(lib, actEntry);
    final config = lib == null || act?.entry == null ? '' : configProgramOf(lib, act!.entry!);

    // Choose version...: the Choose a version dialog; the pick is the one joins and Launch start (join.pick.<game>)
    Future<void> chooseVersion() async {
      final ui = _join.ui;
      final pick = ui is AppJoinUi ? await ui.choose(g, versions, pickOnly: true) : await ui.choose(g, versions);
      final keep = pick == null ? null : rememberChoice(d!.name, pick.$1, versions, true);
      if (keep != null) {
        _m.settings.set(keep.key, keep.value);
        _m.settingsChanged();
      }
    }

    final pinned = _m.isPinned(g);
    void choose() {
      if (_m.tab != ServersTab.internet) {
        _m.setTab(ServersTab.internet);
      }
      if (_m.game != g) {
        _m.chooseGame(g);
      }
    }

    MenuEntry entry(String label, VoidCallback? onTap) => MenuEntry(label, key: ValueKey<String>('game-menu:$label'), enabled: onTap != null, onTap: onTap);
    void install({LibraryEntry? existing}) => unawaited(() async {
      final installedFlows = flows!;
      final installedLib = lib!;
      final launcher = widget.launcher;
      final gameKey = d!.key;
      await runInDialogWindow(
        context,
        title: 'Install',
        size: const Size(440, 556),
        modal: false,
        windowKey: existing == null ? 'install:$gameKey' : 'install:$gameKey:${existing.id}',
        run: (host) async {
          await installedFlows.install(
            host,
            gameKey,
            existing: existing,
            onLaunch: (g) async {
              final missing = installedFlows.checkMissingExecutable(g);
              if (missing != null) {
                if (host.mounted) {
                  await installedFlows.showMissingExe(host, g, info: missing);
                } else if (mounted) {
                  await installedFlows.showMissingExe(context, g, info: missing);
                }
                return;
              }
              if (!await installedFlows.beforeLaunch(host, g)) {
                return;
              }
              final err = await launchEntry(installedLib, launcher, g);
              if (err != null && err.isNotEmpty) {
                if (GamesFlows.isMissingExeError(err)) {
                  if (host.mounted) {
                    await installedFlows.showMissingExe(host, g);
                  } else if (mounted) {
                    await installedFlows.showMissingExe(context, g);
                  }
                } else if (mounted) {
                  _m.note = err;
                  _m.touched();
                } else if (host.mounted) {
                  await installedFlows.showLaunchError(host, g, err);
                }
              }
            },
          );
        },
      );
    }());
    // 05 L28c, 08 G0f: the game entries are actions of the core's table, each with its one handler, under the names of
    // this menu (gameMenuName). Launch and the shortcut are lit for a game with an entry: one that cannot start says why
    // at the click (07 J10a)
    VoidCallback? actOf(String label) => switch (label) {
      GameAct.launch => act?.entry == null ? null : () => unawaited(_launchGame(g)),
      GameAct.configure => base?.configure == null
          ? null
          : () async {
              if (flows != null && config.toLowerCase().endsWith('.exe') && !await flows.ensureLinuxRunner(context)) {
                return;
              }
              note(await base!.configure!(config) ?? '');
            },
      GameAct.chooseVersion => versions.length < 2 ? null : () => unawaited(chooseVersion()),
      GameAct.options =>
        lib == null || act?.entry == null
            ? null
            : () => openGameOptions(
                context,
                lib,
                act!.entry!,
                iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
                pickFile: base?.pickExe,
                pickImage: pickImageFile,
                settings: _m.settings.ini,
                onSettingsChanged: _m.settingsChanged,
                onSaved: () {
                  if (mounted) {
                    setState(() {});
                  }
                },
              ),
      GameAct.folder => actEntry == null || gameFolder(actEntry).isEmpty ? null : () async => note(await openGameFolder(actEntry, gameActionSys)),
      // the shortcut starts what Launch starts (07 J10h)
      GameAct.shortcut => plan == null ? null : () => note(addDesktopShortcut(plan, act!.title, gameActionSys)),
      GameAct.install => flows == null || d == null || !installable ? null : install,
      GameAct.masters => () {
        choose();
        showSources(context, _m);
      },
      _ when label.startsWith('Update to ') => flows == null || d == null || updateRow == null ? null : () => install(existing: updateRow.entry),
      _ => null,
    };
    return <MenuEntry>[
      if (servers) ...<MenuEntry>[
        entry('Refresh servers', () {
          choose();
          unawaited(_m.refreshAll());
        }),
        entry('Add a server...', () {
          choose();
          showAddServer(context, _m);
        }),
        const MenuEntry.separator(),
      ],
      // the Games menu of reHLSW Retro has its server entries in the Server list menu (13 S100k)
      for (final a in hostHasGames ? gameMenuActs(config: config.isNotEmpty, update: update, masters: servers) : <String>[if (servers) GameAct.masters])
        if (a.isEmpty) const MenuEntry.separator() else entry(gameMenuName(a), actOf(a)),
      if (pin || sidebar) const MenuEntry.separator(),
      // Pin lives in the reHLSW sidebar: the classic looks have none
      if (pin) entry(pinned ? 'Unpin' : 'Pin', () => _m.togglePin(g)),
      if (sidebar) entry('Remove from list', () => _m.removeFromSidebar(g)),
    ];
  }

  /// Row menu (design window-extra-row-menu, lists-row-menu).
  final GlobalKey _listKey = GlobalKey();

  /// The render box of the widget with [key] (check runs).
  RenderBox? find(Key key) {
    RenderBox? out;
    void visit(Element e) {
      if (out != null) {
        return;
      }
      if (e.widget.key == key && e.renderObject is RenderBox) {
        out = e.renderObject! as RenderBox;
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return out;
  }

  /// The state of the widget with [key] (check runs).
  T? stateOf<T extends State>(Key key) {
    T? out;
    void visit(Element e) {
      if (out != null) {
        return;
      }
      if (e.widget.key == key && e is StatefulElement && e.state is T) {
        out = e.state as T;
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return out;
  }

  /// The UX sweep (`--ux-repeat=N`): the state of `--show=` again and again, every further window closed in between.
  /// A state without a further window opens once.
  Future<void> _showAgain() async {
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    await pause(3000);
    for (var i = 1; i < UxSweep.repeat && mounted; i++) {
      // the window shows, then the frame timings of its opening arrive (WindowTiming.settle)
      await pause(1900);
      final d = WidgetsBinding.instance.platformDispatcher;
      final further = <int>[
        for (final v in d.views)
          if (v.viewId != d.implicitView?.viewId) v.viewId,
      ];
      if (further.isEmpty || !mounted) {
        return;
      }
      for (final id in further) {
        await NativeWindow.view(id).close();
      }
      await pause(500);
      if (mounted) {
        UxSweep.line(<Object>['again', i]);
        _showAtStart();
      }
    }
  }

  /// Check run `--show=start-check --start-log=FILE` (tools/app/start_check.ps1, 07 J10b, J1h): Launch of the game
  /// as its menu does, a join of the chosen (else the first) row as Connect does, then Game Options of the entry both
  /// started; the example that window draws goes into the log beside the starts.
  Future<void> _startCheck(List<ListRow> v) async {
    final l = widget.launcher;
    final lib = widget.library;
    if (l is! CheckLauncher || lib == null) {
      return;
    }
    await _launchGame(_m.game);
    if (v.isNotEmpty) {
      final out = await _join.connect(_m.selected ?? v.first);
      CheckLauncher.write(l.logFile, <String, Object?>{'kind': 'join', 'outcome': out.kind, 'detail': out.detail});
    }
    final e = actEntryOf(lib, _m.catalog.byName(ServersModel.realOf(_m.game).$1)?.key, _m.settings.get);
    if (e == null || !mounted) {
      return;
    }
    final asked = Lang.debugAsked = <String>[];
    showGameOptions(
      context,
      lib,
      e,
      iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
      settings: _m.settings.ini,
      onSettingsChanged: _m.settingsChanged,
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    Lang.debugAsked = null;
    CheckLauncher.write(l.logFile, <String, Object?>{
      'kind': 'options',
      'entry': e.title,
      'launchOptions': e.launchOptions,
      'shown': asked.where((s) => s.startsWith('Example: ')).toSet().toList(),
    });
  }

  /// Check runs: opens the asked state once the rows are there.
  void _showAtStart() {
    if (!mounted) {
      return;
    }
    final v = _m.view;
    if (widget.show == 'row-menu' && v.length > 6) {
      final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        return;
      }
      final m = RehlswTheme.metricsOf(context);
      final i = (_list.firstRow + 4).clamp(0, v.length - 1);
      _m.select(v[i]);
      _rowMenu(v[i], box.localToGlobal(Offset(m.px(300), m.rowHeader + (i - _list.firstRow + 2) * m.rowList)), openSub: 5);
    } else if (widget.show == 'list-streaming') {
      // design list-streaming: two silent rows, the numbers of the design (DemoNet streams the rows)
      final g = _m.internetList;
      if (g != null) {
        for (final r in g.rows) {
          if (r.rec.name == 'Clan Base CTF' || r.rec.name == 'North Duel League') {
            r.silent(at: _m.now(), mono: _m.mono());
          }
        }
        g
          ..listed = 1800
          ..answered = 420;
        _m.select(null);
        _m.rowsTouched();
      }
    } else if (widget.show == 'band-long-name' && v.isNotEmpty) {
      _m.select(v.first);
      _setInfo(true);
    } else if (widget.show == 'band-wide') {
      // design details-band: the info column dragged to 420, a Players row selected while the panel has no focus
      _ui.setBandColumn('info', 420);
      WidgetsBinding.instance.addPostFrameCallback((_) => stateOf<BandTableState>(const ValueKey<String>('table:players'))?.selectRows(const {1}));
    } else if (widget.show == 'band-row-menu') {
      final s = stateOf<BandTableState>(const ValueKey<String>('table:cvars'));
      final b = find(const ValueKey<String>('table:cvars'));
      if (s != null && b != null) {
        s
          ..selectRows(const {2, 3}, focus: true)
          ..openRowMenu(b.localToGlobal(const Offset(60, 79)));
      }
    } else if (widget.show == 'band-info-menu') {
      final s = stateOf<InfoTextState>(const ValueKey<String>('details:info'));
      final b = find(const ValueKey<String>('details:info'));
      if (s != null && b != null) {
        s.openMenu(b.localToGlobal(const Offset(200, 210)));
      }
    } else if (widget.show.startsWith('game-options') && widget.library != null) {
      // design extras game-options (Quake 3 Arena), -mod (Counter-Strike), -base (Half-Life with mods)
      final lib = widget.library!;
      final e = switch (widget.show) {
        'game-options-mod' => lib.lib.entries.where((x) => lib.lib.modOf(x) == 'cstrike').firstOrNull,
        'game-options-base' =>
          lib.lib.entries.where((x) => x.gameKey == 'halflife_won' && lib.lib.modOf(x).isEmpty && x.exePath.endsWith('hl.exe')).firstOrNull,
        _ => lib.lib.entries.where((x) => x.gameKey == 'quake3').firstOrNull,
      };
      if (e != null) {
        showGameOptions(
          context,
          lib,
          e,
          iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
          settings: _m.settings.ini,
          onSettingsChanged: _m.settingsChanged,
        );
      }
    } else if (widget.show.startsWith('dialog-') && widget.library != null && _flows != null) {
      // design extras window-extra-dialog-* (08 GD1 to GD13)
      showDialogShot(context, widget.show.substring(7), widget.library!, _flows);
    } else if (widget.show == 'game-popup' || widget.show == 'sidebar-picker-open') {
      // design extras sidebar-picker-open (filter "cou" typed) and the picker open
      _pickerKey.currentState?.open(filter: widget.show == 'sidebar-picker-open' ? 'cou' : '');
    } else if (widget.show == 'view-stress') {
      unawaited(_viewStress(v));
    } else if (widget.show == 'view-stress-all') {
      unawaited(_viewStressAll(v));
    } else if (widget.show == 'sidebar-sections') {
      // design sidebar-sections: the menu at 40, 496 of the window, under the sections
      final me = context.findRenderObject() as RenderBox?;
      if (me != null) {
        stateOf<ServersSidebarState>(const ValueKey<String>('servers-sidebar'))?.openSectionsMenu(me.localToGlobal(const Offset(40, 496)));
      }
    } else if (widget.show == 'list-end' && v.isNotEmpty) {
      // the last row chosen as End does it: it stands above the Preview tab (05 L34b)
      _list.moveSelection(_list.rows.length);
    } else if (widget.show == 'retro-games-menu' || widget.show == 'retro-view-menu') {
      // reHLSW Retro: the Games menu (13 S100k) or the View menu (13 S100c) of the menu bar
      stateOf<RetroServersViewState>(const ValueKey<String>('retro-shell'))?.openMenu(widget.show == 'retro-view-menu' ? 'View' : 'Games');
    } else if (widget.show == 'toolbar-menu') {
      final b = find(ServersToolbar.connectKey);
      if (b != null) {
        _toolbarMenu(b.localToGlobal(const Offset(560, 16)));
      }
    } else if (widget.show == 'band-column-menu' || widget.show == 'band-players-menu') {
      final s = stateOf<BandTableState>(const ValueKey<String>('table:players'));
      final b = find(const ValueKey<String>('table:players'));
      if (s != null && b != null) {
        if (widget.show == 'band-column-menu') {
          s.openColumnMenu(b.localToGlobal(const Offset(80, 10)));
        } else {
          s
            ..selectRows(const {1}, focus: true)
            ..openRowMenu(b.localToGlobal(const Offset(60, 45)));
        }
      }
    } else if (widget.show == 'sidebar-menu') {
      // design extra sidebar-menu: the game menu of Enemy Territory in the sidebar Servers list
      // the catalog's name of the game (the row key), whatever the catalog calls it
      final g = _m.catalog.byKey('wolfenstein_et')?.name ?? 'Enemy Territory';
      final b = find(ValueKey<String>('game:$g'));
      if (b != null) {
        final m = RehlswTheme.metricsOf(context);
        _gameMenu(g, b.localToGlobal(Offset(m.px(116), m.px(14))), sidebar: true);
      }
    } else if (widget.show == 'games-window' || widget.show.startsWith('open-')) {
      // open-*: the Games window then opens one of its dialog windows (check starts)
      unawaited(_openGames());
    } else if (widget.show == 'settings' || widget.show.startsWith('settings-')) {
      unawaited(_openSettings());
    } else if ((widget.show == 'info-window' || widget.show == 'server-info-cvars') && v.isNotEmpty) {
      // design window-04 (the selected server) and extra server-info-cvars (DemoNet: the long named CS2 server, no cvars)
      final r = _m.selected ?? v.first;
      unawaited(_openInfo(r));
    } else if (widget.show == 'connect-menu') {
      final b = find(ServersToolbar.connectKey);
      if (b != null) {
        _connectMenu(b.localToGlobal(const Offset(12, 18)));
      } else {
        // reHLSW Retro (its Connect tool) and the Original looks (the Connect button): the menu without icon modes
        final t = find(const ValueKey<String>('win-tool:connect'));
        final me = context.findRenderObject() as RenderBox?;
        final at = t?.localToGlobal(const Offset(12, 18)) ?? me?.localToGlobal(const Offset(400, 300));
        if (at != null) {
          _connectMenu(at, iconModes: false);
        }
      }
    } else if (widget.show == 'column-menu') {
      final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null) {
        // design: past the Players column, 13 below the list top
        showMenuAt(context, box.localToGlobal(const Offset(26 + 22 + 236 + 100 + 56 + 128 + 36, 13)), serverColumnMenu(_m.tab, _ui, joinCode: _m.isWardogsGame), minWidth: 190);
      }
    } else if (widget.show == 'panel-menu') {
      final b = find(const ValueKey<String>('table:players'));
      if (b != null) {
        showMenuAt(context, b.localToGlobal(const Offset(40, -12)), <MenuEntry>[
          MenuEntry('Players', checked: _ui.playersPanel, onTap: () => _ui.setPlayersPanel(!_ui.playersPanel)),
          MenuEntry('Cvars', checked: _ui.cvarsPanel, onTap: () => _ui.setCvarsPanel(!_ui.cvarsPanel)),
        ], minWidth: 150);
      }
    } else if (widget.show == 'password' && v.isNotEmpty) {
      final r = JoinController.rowOf(v.first);
      unawaited(_join.ui.password(JoinRow(host: r.host, port: r.port, game: r.game, title: r.title, locked: true), saveTicked: false));
    } else if (widget.show == 'tray-notice') {
      // check run: the notice of a close by the close button (13 S43a)
      unawaited(showTrayNotice(context));
    } else if (widget.show == 'start-check') {
      unawaited(_startCheck(v));
    } else if (widget.show == 'connect' && v.isNotEmpty) {
      // check run: Connect on the selected (else the first) row, the real join flow (07)
      _connect(_m.selected ?? v.first);
    } else if (widget.show == 'choose') {
      final d = _m.catalog.byName(_m.game) ?? _m.catalog.byKey('halflife_won');
      final all = widget.library?.joinEntries ?? widget.entries;
      final fit = [
        for (final e in all)
          if (e.gameKey == d?.key) e,
      ];
      unawaited(_join.ui.choose(d?.name ?? 'Half-Life', chooseRows(fit, all)));
    } else if (widget.show.startsWith('rcon') && v.isNotEmpty) {
      _showRcon(v);
    } else if (widget.show == 'server-lists') {
      _m.setTab(ServersTab.lists);
      unawaited(showServerLists(context, _m, widget.files));
    } else if (widget.show == 'sources') {
      showSources(context, _m);
    } else if (widget.show == 'add-server') {
      showAddServer(context, _m);
    } else if (widget.show == 'note') {
      // a note dialog of the lists (showNote), pictured in every skin
      showNote(context, 'Lists', 'The list file could not be read.');
    } else if (widget.show == 'options-window' && widget.library != null) {
      // Game Options as the Games window opens it: its own window (the UX sweep times it)
      PerfProbe.openOptions?.call('Quake 3 Arena');
    } else if (widget.show == 'ignored') {
      // check runs of additional dialog windows: made-up data, nothing sent or installed
      unawaited(showIgnoredServers(context, _m));
    } else if (widget.show == 'update-offer') {
      unawaited(showUpdateOffer(context, const plat.UpdateInfo('9.9.9', 'https://example.invalid/rehlsw-9.9.9-setup.exe', 48 << 20, ''), appVersion));
    } else if (widget.show == 'steam-key-hint') {
      unawaited(showSteamKeyHint(context, 10000));
    } else if (widget.show == 'whats-new') {
      unawaited(
        showWhatsNew(context, '9.9.9', const <plat.UpdateNote>[
          plat.UpdateNote('9.9.9', 'Faster server lists.\nGame Options opens at once.'),
          plat.UpdateNote('9.9.8', 'New free clients.'),
        ]),
      );
    } else if (widget.show == 'list-menu' && _m.tab == ServersTab.lists) {
      showListMenu(context, _m, _m.lists.current, const Offset(150, 158), widget.files);
    }
  }

  /// Check runs `--show=rcon[:TAB[:PORT]]`: the band on the row of PORT (else the first), connected with REHLSW_RCON_PW
  /// (fake servers only, tools/app/fake_rcon.py), status sent, Log and Stats start the live log.
  void _showRcon(List<ListRow> v) {
    final p = widget.show.split(':');
    final tab = p.length > 1 ? rconTabs.indexOf(p[1]) : 0;
    final host = p.length > 3 ? p[2] : null;
    final port = p.length > 3 ? int.tryParse(p[3]) : (p.length > 2 ? int.tryParse(p[2]) : null);
    final r = host != null && port != null
        ? v.firstWhere((x) => x.rec.host == host && x.rec.port == port, orElse: () => v.first)
        : v.firstWhere((x) => x.rec.port == port, orElse: () => v.first);
    _m.select(r);
    // check runs connect only to a server on this computer (tools/app/fake_rcon.py), unless --live-net is passed
    final pw = (r.rec.host == '127.0.0.1' || CheckRun.current.liveNet) ? plat.readEnvVar(readEnv, 'RCON_PW') ?? '' : '';
    _rcon
      ..follow(r)
      ..prefill(password: pw.isNotEmpty ? pw : _rcon.password, draft: tab == 0 && !CheckRun.current.liveNet ? 'kick Hex' : '', tab: tab < 0 ? 0 : tab);
    _setRcon(true);
    if (pw.isEmpty) {
      return;
    }
    unawaited(() async {
      await _rcon.connect();
      if (tab == 0) {
        await _rcon.send('status');
      } else if (tab == 1) {
        await _rcon.startLog();
      } else if (tab == 2) {
        await _rcon.loadPlayers();
      } else if (tab == 3) {
        await _rcon.loadMaps();
      } else if (tab == 4) {
        await _rcon.loadBans();
      } else if (tab >= 5) {
        await _rcon.startLog();
      }
    }());
  }

  // L19b: History: Export history..., Undo remove; else Add a server..., Add servers from clipboard (L17f), Undo remove.
  void _emptyMenu(Offset at) {
    const undo = ValueKey<String>('empty-menu:undo');
    if (_m.tab == ServersTab.history) {
      final steamHist = widget.files?.steamHistory() ?? const <String>[];
      showMenuAt(context, at, <MenuEntry>[
        MenuEntry(
          'Import Steam history',
          enabled: steamHist.isNotEmpty,
          onTap: () => showNote(
            context,
            'Import Steam history',
            [for (final f in steamHist) _m.importSteamHistoryToHistory(widget.files!.read(f))].join('\n'),
          ),
        ),
        MenuEntry('Export history...', enabled: _m.history.all.isNotEmpty, onTap: () => showExportHistory(context, _m, widget.files)),
        MenuEntry('Undo remove', key: undo, enabled: _m.canUndoHistoryRemove, onTap: _m.undoHistoryRemove),
        if (hostHasDesktop) ...<MenuEntry>[
          const MenuEntry.separator(),
          MenuEntry('Traceroute...', key: const ValueKey<String>('empty-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
          MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('empty-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
        ],
      ], minWidth: 190);
      return;
    }
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry('Add a server...', onTap: () => showAddServer(context, _m)),
      MenuEntry('Add servers from clipboard', key: const ValueKey<String>('empty-menu:paste'), onTap: () => unawaited(_paste())),
      MenuEntry('Export list...', key: const ValueKey<String>('empty-menu:export'), enabled: _m.view.isNotEmpty, onTap: _openExportDialog),
      MenuEntry('Undo remove', key: undo, enabled: _m.canUndoRemove, onTap: _m.undoRemove),
      if (hostHasDesktop) ...<MenuEntry>[
        const MenuEntry.separator(),
        MenuEntry('Traceroute...', key: const ValueKey<String>('empty-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
        MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('empty-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
      ],
    ], minWidth: 190);
  }

  void _rowMenu(ListRow r, Offset at, {int? openSub}) {
    final lists = _m.tab == ServersTab.lists;
    final rows = _rowsOf(r);
    final many = rows.length > 1;
    // 05 L36a: the Game Options of the row's game when the library has it
    final lib = widget.library;
    final options = lib == null ? null : actEntryOf(lib, _m.catalog.byName(r.rec.game)?.key, _m.settings.get);
    final compat = _join.compatibleClients(r);
    // a WARDOGS row has a join code in the place of an address
    final codes = rows.every(_m.isWardogsRow);
    bool canRefreshRow(ListRow x) {
      if (!hostHasDesktop) {
        return false;
      }
      if (_m.isWardogsRow(x)) {
        return true;
      }
      if (x.rec.invite.isNotEmpty || x.rec.host.isEmpty || x.rec.port <= 0) {
        return false;
      }
      final d = _m.catalog.byName(x.rec.game);
      return d != null && d.family.isNotEmpty && _m.net.canAsk(d);
    }

    final canRefresh = rows.any(canRefreshRow);
    showMenuAt(
      context,
      at,
      <MenuEntry>[
        MenuEntry('Connect', onTap: () => _connect(r)),
        if (compat.length >= 2)
          MenuEntry(
            'Join with',
            key: const ValueKey<String>('row-menu:join-with'),
            submenu: <MenuEntry>[
              for (final (entry, label) in compat)
                MenuEntry(label, raw: true, icon: GameIcon(_entryIcon(entry)), onTap: () => unawaited(_join.connectWithEntry(r, entry))),
              const MenuEntry.separator(),
              MenuEntry(
                'Connect using other client...',
                key: const ValueKey<String>('row-menu:other-client'),
                enabled: _join.choices.length >= 2,
                onTap: () => unawaited(_join.otherClient(r)),
              ),
            ],
          )
        else if (hostHasGames)
          MenuEntry('Connect using other client...', key: const ValueKey<String>('row-menu:other-client'), enabled: _join.choices.length >= 2, onTap: () => unawaited(_join.otherClient(r))),
        const MenuEntry.separator(),
        if (hostHasDesktop)
          MenuEntry(
            many ? 'Refresh ${rows.length} servers' : 'Refresh',
            key: const ValueKey<String>('row-menu:refresh'),
            enabled: canRefresh,
            onTap: many ? () => unawaited(_m.refreshRows(rows)) : () => unawaited(_m.refreshRow(r, force: true)),
          ),
        MenuEntry('Server info...', onTap: () => unawaited(_openInfo(r))),
        if (hostHasTraceroute) MenuEntry('Traceroute...', key: const ValueKey<String>('row-menu:traceroute'), shortcut: 'Ctrl+T', enabled: r.rec.host.isNotEmpty, onTap: () => _openTraceroute(r)),
        if (hostHasGames) MenuEntry(
          'Game options...',
          enabled: options != null,
          onTap: () => openGameOptions(
            context,
            widget.library!,
            options!,
            iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
            pickFile: widget.system?.pickExe,
            pickImage: pickImageFile,
            settings: _m.settings.ini,
            onSettingsChanged: _m.settingsChanged,
          ),
        ),
        if (lists)
          MenuEntry(many ? 'Remove ${rows.length} from list' : 'Remove from list', onTap: () => _m.removeFromList(rows))
        else
          MenuEntry(
            'Add to list',
            submenu: <MenuEntry>[
              for (final l in _m.lists.names) MenuEntry(l, raw: true, onTap: () => _addedTo(l, rows)),
              const MenuEntry.separator(),
              MenuEntry(
                'New list...',
                onTap: () {
                  final n = _m.newList();
                  if (n != null) {
                    _addedTo(n, rows);
                  }
                },
              ),
            ],
          ),
        const MenuEntry.separator(),
        if (codes)
          MenuEntry(many ? 'Copy ${rows.length} join codes' : 'Copy join code', key: const ValueKey<String>('row-menu:copy-code'), onTap: () => _copy(r))
        else
          MenuEntry(many ? 'Copy ${rows.length} IP addresses to clipboard' : 'Copy IP address', onTap: () => _copy(r)),
        MenuEntry(many ? 'Copy ${rows.length} rows' : 'Copy row', key: const ValueKey<String>('row-menu:copy-rows'), onTap: () => _copyRows(r)),
        MenuEntry('Copy server link', key: const ValueKey<String>('row-menu:copy-link'), onTap: () => _copyLink(r)),
        MenuEntry('Export list...', key: const ValueKey<String>('row-menu:export'), onTap: () => _openExportDialog(many ? rows : null)),
        // 05 L36: hidden for good on Internet, Lan and History
        if (!lists) MenuEntry(many ? 'Ignore ${rows.length} servers' : 'Ignore server', key: const ValueKey<String>('row-menu:ignore'), onTap: () => _m.ignore(rows)),
        // 05 L22a: out of the history
        if (_m.tab == ServersTab.history)
          MenuEntry(many ? 'Remove ${rows.length} servers' : 'Remove server', key: const ValueKey<String>('row-menu:remove-history'), onTap: () => _m.removeFromHistory(rows)),
        if (_join.hasPassword(r)) MenuEntry('Forget saved password', onTap: () => _join.forgetPassword(r)),
      ],
      minWidth: 200,
      openSub: openSub,
    );
  }

  /// 05 L32b: one link per chosen row, one per line; the footer says so. A WARDOGS server is joined by its web link.
  void _copyLink(ListRow r) {
    final l = _rowsOf(r);
    final links = <String>[
      for (final x in l)
        _m.isWardogsRow(x)
            ? x.rec.invite
            : DeepLink('join', x.rec.host, x.rec.port, _m.catalog.byName(x.rec.game)?.key ?? '').canonical,
    ];
    final text = links.join(String.fromCharCodes(const [13, 10]));
    unawaited(_copyNoted(text, l.length == 1 ? 'Server link copied' : '${l.length} server links copied'));
  }

  /// 05 L32b: Add to list of the row menu says what it did.
  void _addedTo(String list, List<ListRow> rows) {
    final n = _m.addToList(list, rows);
    _m.note = n == 0 ? 'Already in $list' : (n == 1 ? 'Added to $list' : '$n servers added to $list');
    _m.touched();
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

/// The last widget made for a key: the same widget again while the key is the same (Flutter then skips its build).
class _Memo {
  Object? _key;
  Widget? _widget;

  Widget of(Object key, Widget Function() make) {
    if (_widget == null || key != _key) {
      _key = key;
      _widget = make();
    }
    return _widget!;
  }
}

/// Decouples ServersSidebar from high-frequency rowsTick notifications (progress ticks, details tracker ticks)
/// by only rebuilding when visible sidebar game/mod counts actually change.
class _SidebarHost extends StatefulWidget {
  const _SidebarHost({required this.model, required this.builder});

  final ServersModel model;
  final WidgetBuilder builder;

  @override
  State<_SidebarHost> createState() => _SidebarHostState();
}

class _SidebarHostState extends State<_SidebarHost> {
  String _sig = '';

  void _appendSubSig(StringBuffer sb, ServersModel m, String parent) {
    final open = m.isOpen(parent);
    final children = m.childrenOf(parent);
    sb
      ..write(open ? '+' : '-')
      ..write(children.length);
    if (!open) return;
    for (final child in children) {
      sb
        ..write(',')
        ..write(child)
        ..write('=')
        ..write(m.countOf(child) ?? '');
      _appendSubSig(sb, m, child);
    }
  }

  String _computeSig() {
    final m = widget.model;
    final sb = StringBuffer()..write(m.tab.index);
    if (m.tab == ServersTab.internet) {
      for (final g in m.sidebarGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
        _appendSubSig(sb, m, g);
      }
    } else if (m.tab == ServersTab.lan) {
      sb
        ..write('|all=')
        ..write(m.lanCount);
      for (final g in m.lanGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
      }
    } else {
      sb
        ..write('|all=')
        ..write(m.entryCount);
      for (final g in m.listGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
      }
    }
    return sb.toString();
  }

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_SidebarHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.model, widget.model)) {
      old.model.rowsTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    super.dispose();
  }

  static const Duration _scanThrottle = Duration(seconds: 1);
  Duration? _lastScanTick;

  void _onTick() {
    final m = widget.model;
    if (m.scanning) {
      final now = m.mono();
      if (_lastScanTick != null && now - _lastScanTick! < _scanThrottle) {
        return;
      }
    } else {
      _lastScanTick = null;
    }
    final next = _computeSig();
    if (m.scanning) {
      _lastScanTick = m.mono();
    }
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Hosts [NavBar] and listens to [ServersModel.rowsTick], rebuilding only when the displayed listed count,
/// playing text, or Games update indicator actually changed.
class _NavBarHost extends StatefulWidget {
  const _NavBarHost({
    required this.model,
    required this.gamesSubOf,
    required this.builder,
  });

  final ServersModel model;
  final String? Function() gamesSubOf;
  final WidgetBuilder builder;

  @override
  State<_NavBarHost> createState() => _NavBarHostState();
}

class _NavBarHostState extends State<_NavBarHost> {
  Object? _sig;

  Object _computeSig() => (
    widget.model.view.length,
    widget.model.playing,
    widget.gamesSubOf(),
  );

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_NavBarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.rowsTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final next = _computeSig();
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Hosts [ButtonRow] and filters [ServersModel.rowsTick] / [ServersModel.progressTick] so in-place ping/player
/// updates that do not change footer counts, status, note, or selection skip rebuilding the footer bar.
class _ButtonRowHost extends StatefulWidget {
  const _ButtonRowHost({
    required this.model,
    required this.retryingOf,
    required this.builder,
  });

  final ServersModel model;
  final String Function() retryingOf;
  final WidgetBuilder builder;

  @override
  State<_ButtonRowHost> createState() => _ButtonRowHostState();
}

class _ButtonRowHostState extends State<_ButtonRowHost> {
  Object? _sig;

  Object _computeSig() {
    final m = widget.model;
    final g = m.tab == ServersTab.internet ? m.internetList : null;
    final (shown, fakes) = m.tab == ServersTab.lists ? (m.view.length, 0) : m.counts;
    final status = !m.scanning
        ? ''
        : switch (m.tab) {
            ServersTab.internet => g?.statusLine ?? '',
            ServersTab.lan => m.lan.statusLine,
            _ => 'Updating servers ...',
          };
    final atMs = switch (m.tab) {
      ServersTab.internet => g?.at?.millisecondsSinceEpoch ?? -1,
      ServersTab.lan => m.lan.at?.millisecondsSinceEpoch ?? -1,
      _ => m.viewStructureGen,
    };
    return (
      m.tab,
      m.game,
      m.scanning,
      status,
      g?.listed ?? 0,
      shown,
      fakes,
      m.ignoredHere,
      atMs,
      footerNote(m),
      m.noteLeft != null,
      widget.retryingOf(),
      m.selection.isEmpty,
      m.activeFilterSuffix,
    );
  }

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
    widget.model.progressTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_ButtonRowHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.rowsTick.removeListener(_onTick);
      oldWidget.model.progressTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
      widget.model.progressTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    widget.model.progressTick.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final next = _computeSig();
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
