import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show counted;

import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/rows.dart' show plainText;
import '../../core/servers_model.dart';
import '../../core/traffic.dart';
import '../../core/ui_settings.dart';
import '../../core/version.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart' show RehlswIcon;
import '../window/window_views.dart';
import 'bottom_parts.dart';
import 'classic_servers.dart' show FooterLineText;
import 'retro_look.dart';

/// True while the keyboard is in a text input: a command key there never acts on the window or the list.
bool editingText() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  return ctx != null && (ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null);
}

/// The Servers window of reHLSW Retro (13 S100b, S100e): classic main window layout
/// (client area from 4, 22) with menu bar, Server list and Game,
/// IP/Port, tool bar, the shared list with its bands (Preview, Rcon, Filters), and status bar. One shell for every theme:
/// behaviour comes from the shared model and parts, while places and parts come from the [RetroLook] of the theme.
class RetroServersView extends StatefulWidget {
  const RetroServersView({
    super.key,
    required this.model,
    required this.ui,
    required this.body,
    required this.traffic,
    required this.onConnect,
    required this.onConnectMenu,
    required this.onQuickRefresh,
    required this.onRefreshAll,
    this.onStopRefresh,
    this.refreshing = false,
    required this.onRconToggle,
    required this.onInfoToggle,
    required this.onFiltersToggle,
    required this.onAddServer,
    required this.onSources,
    required this.onLists,
    this.onNewList,
    this.onDeleteList,
    required this.onGames,
    this.gamesOn = false,
    this.hasGames = hostHasGames,
    required this.onSettings,
    required this.onAbout,
    required this.onProperties,
    required this.onDelete,
    required this.onFakes,
    required this.onIgnored,
    this.onGameMenu,
    this.gameEntries,
    this.onAddGame,
    this.onFindGames,
    this.toolbarModes,
    this.onToolbarMenu,
    this.retrying = '',
    this.retryingOf,
    this.onCancelRetry,
    this.onTraceroute,
    this.onMinimizeNoTraffic,
    this.onExportList,
    this.onStepped,
  });

  /// Optional actions for Traceroute (`Ctrl+T`), Minimize no traffic (`Ctrl+M`), and customizable export.
  final VoidCallback? onTraceroute;
  final VoidCallback? onMinimizeNoTraffic;
  final VoidCallback? onExportList;

  /// The spin buttons chose another row: the list brings it into view.
  final VoidCallback? onStepped;

  /// Active Auto-retry server address ('' when not retrying) and Cancel callback.
  final String retrying;
  final String Function()? retryingOf;
  final VoidCallback? onCancelRetry;

  String get _retryingNow => retryingOf?.call() ?? retrying;

  /// 13 S100p: the radio pair Icons only, Icons + text (05 L0) at the end of View; null: none.
  final List<MenuEntry> Function()? toolbarModes;

  /// 13 S100p: a right click on an empty part of the tool bar: the pair as a menu at the global position.
  final ValueChanged<Offset>? onToolbarMenu;

  final ServersModel model;
  final UiSettings ui;
  final TrafficMeter traffic;

  /// The list with its bands (Preview, Rcon, Filters) as the reHLSW window stacks them.
  final Widget Function(BoxConstraints area) body;
  final VoidCallback onConnect;
  final ValueChanged<Offset> onConnectMenu;
  final VoidCallback? onQuickRefresh;
  final VoidCallback? onRefreshAll;
  final VoidCallback? onStopRefresh;
  final bool refreshing;
  final VoidCallback onRconToggle;
  final VoidCallback onInfoToggle;
  final VoidCallback onFiltersToggle;
  final VoidCallback onAddServer;
  final VoidCallback onSources;
  final VoidCallback onLists;
  final VoidCallback? onNewList;
  final VoidCallback? onDeleteList;
  final VoidCallback onGames;

  /// The Games window is open (13 S100j): its tool drawn on.
  final bool gamesOn;
  final bool hasGames;

  final VoidCallback onSettings;
  final VoidCallback onAbout;

  /// Server info of the chosen server (old Server Properties).
  final VoidCallback onProperties;

  /// Del on Favorites and History (null elsewhere).
  final VoidCallback? onDelete;
  final VoidCallback onFakes;
  final VoidCallback onIgnored;
  final ValueChanged<Offset>? onGameMenu;

  /// 13 S100k: the game part of the game menu (05 L28) for the game of the Game box; disabled without one.
  final List<MenuEntry> Function()? gameEntries;

  /// 13 S100k: Games > Add a game... (08 G50) and Find installed games (08 G9 to G12); null without a library.
  final VoidCallback? onAddGame;
  final VoidCallback? onFindGames;

  /// The source names of the Server list box (05 tabs).
  static const Map<ServersTab, String> sources = <ServersTab, String>{
    ServersTab.internet: 'Internet',
    if (hostHasLan) ServersTab.lan: 'LAN',
    ServersTab.history: 'History',
    ServersTab.lists: 'Favorites',
  };

  @override
  State<RetroServersView> createState() => RetroServersViewState();
}

class RetroServersViewState extends State<RetroServersView> {
  late final TextEditingController _addr = TextEditingController();
  final FocusNode _addrFocus = FocusNode(debugLabel: 'win ip/port');
  int _spin = 0;

  ServersModel get _m => widget.model;

  @override
  void initState() {
    super.initState();
    _m.addListener(_syncAddr);
    _addrFocus.addListener(_onAddrFocus);
    _syncAddr();
  }

  @override
  void didUpdateWidget(RetroServersView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.removeListener(_syncAddr);
      widget.model.addListener(_syncAddr);
      _addrShown = null;
      _syncAddr();
    }
  }

  @override
  void dispose() {
    _m.removeListener(_syncAddr);
    _addrFocus.removeListener(_onAddrFocus);
    _addr.dispose();
    _addrFocus.dispose();
    _bar.dispose();
    super.dispose();
  }

  void _onAddrFocus() {
    if (!_addrFocus.hasFocus && _m.selected != null) {
      _addrShown = null;
      _syncAddr();
    }
  }

  /// The box shows the chosen server unless the user types in it (old `Fill`). Written only when the shown line
  /// changes: news of the model never touch what the user marks or types (13 S100i).
  String? _addrShown;
  void _syncAddr() {
    if (_addrFocus.hasFocus) {
      return;
    }
    final r = _m.selected;
    // 13 S100l: the name without colour codes
    final t = r == null ? '' : '${r.address} ${plainText(r.rec.name)}';
    if (t != _addrShown) {
      _addrShown = t;
      if (_addr.text != t) {
        _addr.text = t;
      }
    }
  }

  /// An address entered in IP/Port (13 S100i): Favorites opens at once with the server in it, chosen.
  Future<void> _addrEntered(String text) async {
    if (text.trim().isEmpty) {
      return;
    }
    _addrFocus.unfocus();
    _addrShown = null;
    await _m.enterAddress(text);
    if (!mounted) {
      return;
    }
    _addrShown = null;
    _syncAddr();
  }

  /// The spin buttons: the row before or after the chosen one (old `Step`).
  void _stepRow(int d) {
    final v = _m.view;
    if (v.isEmpty) {
      return;
    }
    final cur = _m.selected;
    final i = cur == null ? -1 : v.indexWhere((x) => x.key == cur.key);
    _m.select(v[(i + d).clamp(0, v.length - 1)]);
    widget.onStepped?.call();
  }

  List<(String, List<MenuEntry> Function())> _menus() {
    final m = _m;
    final ui = widget.ui;
    final sel = m.selected != null;
    final hasSel = m.selection.isNotEmpty;
    final canDeleteList = m.tab == ServersTab.lists && m.lists.names.length > 1;
    final others = <String>[for (final n in m.listNames) if (n != m.lists.current || m.tab != ServersTab.lists) n];
    List<MenuEntry> to(bool move) => others.isEmpty
        ? const <MenuEntry>[MenuEntry('(none)', enabled: false)]
        : <MenuEntry>[
            for (final n in others)
              MenuEntry(n, raw: true, onTap: () {
                final rows = m.selection;
                m.addToList(n, rows);
                if (move && m.tab == ServersTab.lists) {
                  m.removeFromList(rows);
                }
              }),
          ];
    return <(String, List<MenuEntry> Function())>[
      // the program's own menu: About, Settings, Minimize (no traffic), Exit (13 S100t: no ? menu)
      ('reHLSW', () => <MenuEntry>[
        MenuEntry('About reHLSW...', key: const ValueKey<String>('win-entry:about'), onTap: widget.onAbout),
        MenuEntry('Settings...', key: const ValueKey<String>('win-entry:settings'), onTap: widget.onSettings),
        if (widget.onMinimizeNoTraffic != null) ...<MenuEntry>[
          const MenuEntry.separator(),
          MenuEntry(
            'Minimize (no traffic)',
            key: const ValueKey<String>('win-entry:minimize-no-traffic'),
            shortcut: 'Ctrl+M',
            onTap: widget.onMinimizeNoTraffic,
          ),
        ],
        if (hostHasDesktop) ...<MenuEntry>[
          const MenuEntry.separator(),
          MenuEntry('Exit', key: const ValueKey<String>('menu:exit'), onTap: WindowViews.instance.exitApp),
        ],
      ]),
      ('Server list', () => <MenuEntry>[
        MenuEntry('New...', key: const ValueKey<String>('win-entry:new-list'), onTap: widget.onNewList ?? widget.onLists),
        MenuEntry(
          'Open...',
          key: const ValueKey<String>('win-entry:open-list'),
          submenu: <MenuEntry>[
            for (final n in m.listNames)
              MenuEntry(
                n,
                raw: true,
                checked: m.tab == ServersTab.lists && m.lists.current == n,
                onTap: () {
                  m.useList(n);
                  m.setTab(ServersTab.lists);
                },
              ),
            const MenuEntry.separator(),
            MenuEntry('Manage lists...', onTap: widget.onLists),
          ],
        ),
        MenuEntry(
          'Delete',
          key: const ValueKey<String>('win-entry:delete-list'),
          enabled: canDeleteList,
          onTap: canDeleteList
              ? (widget.onDeleteList ??
                  () {
                    final cur = m.lists.current;
                    if (m.deleteList(cur)) {
                      m.note = 'Deleted $cur';
                      m.touched();
                    }
                  })
              : null,
        ),
        const MenuEntry.separator(),
        MenuEntry('Multi Server Insert...', key: const ValueKey<String>('win-entry:add'), shortcut: 'Ctrl+I', onTap: widget.onAddServer),
        const MenuEntry.separator(),
        // 05 L2e: off with nothing to refresh; switches to Stop refresh while scanning; F5/F6 are the window's (05 L2f)
        MenuEntry(
          widget.refreshing ? 'Stop refresh' : 'Refresh all',
          shortcut: 'F5',
          enabled: widget.refreshing ? widget.onStopRefresh != null : widget.onRefreshAll != null,
          onTap: widget.refreshing ? widget.onStopRefresh : widget.onRefreshAll,
        ),
        MenuEntry('Quick refresh', shortcut: 'F6', enabled: widget.onQuickRefresh != null, onTap: widget.onQuickRefresh),
        const MenuEntry.separator(),
        // 05 L24b: Sources only on Internet and when a game is selected
        MenuEntry('Sources...', key: const ValueKey<String>('win-entry:sources'), enabled: m.tab == ServersTab.internet && m.game.isNotEmpty, onTap: widget.onSources),
        if (widget.onExportList != null)
          MenuEntry('Export list...', key: const ValueKey<String>('win-entry:export-list'), enabled: m.view.isNotEmpty, onTap: widget.onExportList),
        MenuEntry('Properties...', key: const ValueKey<String>('win-entry:lists'), shortcut: 'Ctrl+O', onTap: widget.onLists),
      ]),
      ('Server', () => <MenuEntry>[
        MenuEntry('Connect', shortcut: 'Ctrl+G', enabled: sel, onTap: widget.onConnect),
        if (widget.onTraceroute != null)
          MenuEntry('Traceroute...', key: const ValueKey<String>('win-entry:traceroute'), shortcut: 'Ctrl+T', onTap: widget.onTraceroute),
        const MenuEntry.separator(),
        MenuEntry('Delete', shortcut: 'Ctrl+D', enabled: hasSel && widget.onDelete != null, onTap: widget.onDelete),
        MenuEntry('Move to server list', enabled: hasSel && m.tab == ServersTab.lists, submenu: to(true)),
        MenuEntry('Copy to server list', enabled: hasSel, submenu: to(false)),
        MenuEntry('Select all', shortcut: 'Ctrl+A', onTap: m.selectAll),
        const MenuEntry.separator(),
        MenuEntry('Server info...', shortcut: 'Ctrl+P', enabled: sel, onTap: widget.onProperties),
      ]),
      // 13 S100k: the game of the Game box, then the library; never an entry that repeats the menu's name
      if (hostHasGames) ('Games', () => <MenuEntry>[
        ...?widget.gameEntries?.call(),
        if (widget.gameEntries != null) const MenuEntry.separator(),
        MenuEntry('Add a game...', key: const ValueKey<String>('win-entry:add-game'), enabled: widget.onAddGame != null, onTap: widget.onAddGame),
        MenuEntry('Find installed games', key: const ValueKey<String>('win-entry:find-games'), enabled: widget.onFindGames != null, onTap: widget.onFindGames),
      ]),
      ('View', () => <MenuEntry>[
        if (hostHasRcon) MenuEntry('Rcon Section', key: const ValueKey<String>('win-entry:rcon'), checked: ui.rcon, onTap: widget.onRconToggle),
        MenuEntry('Preview', key: const ValueKey<String>('win-entry:info'), checked: ui.info, onTap: widget.onInfoToggle),
        MenuEntry('Filters', key: const ValueKey<String>('win-entry:filters'), checked: ui.filters, onTap: widget.onFiltersToggle),
        // 13 S100m: the Games window
        const MenuEntry.separator(),
        MenuEntry('Games', key: const ValueKey<String>('win-entry:games'), dim: !widget.hasGames, onTap: widget.onGames),
        if (widget.toolbarModes != null) ...<MenuEntry>[const MenuEntry.separator(), ...widget.toolbarModes!()],
      ]),
    ];
  }

  /// Menu shortcuts (old `OnKeys`): Ctrl+I/N, Ctrl+O, Ctrl+G, Ctrl+D, Ctrl+P, Ctrl+R, Ctrl+T, Ctrl+M.
  /// Ignored whenever an [EditableText] has keyboard focus so typing in IP/Port, Filters, or RCON never deletes rows.
  KeyEventResult _handleShortcut(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || editingText()) {
      return KeyEventResult.ignored;
    }
    final kb = HardwareKeyboard.instance;
    if (!commandPressed || kb.isAltPressed || (kb.isMetaPressed && !commandIsMeta) || kb.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final VoidCallback? action = switch (k) {
      LogicalKeyboardKey.keyI || LogicalKeyboardKey.keyN => widget.onAddServer,
      LogicalKeyboardKey.keyO => widget.onLists,
      LogicalKeyboardKey.keyG => widget.onConnect,
      LogicalKeyboardKey.keyP => widget.onProperties,
      LogicalKeyboardKey.keyR when hostHasRcon => widget.onRconToggle,
      LogicalKeyboardKey.keyT => widget.onTraceroute,
      LogicalKeyboardKey.keyM => widget.onMinimizeNoTraffic,
      LogicalKeyboardKey.keyD => widget.onDelete,
      _ => null,
    };
    if (action == null) {
      return KeyEventResult.ignored;
    }
    action();
    return KeyEventResult.handled;
  }

  // one menu of the bar at a time; the mouse over another word opens that one; Left and Right go along the bar
  final MenuBarHover _bar = MenuBarHover();

  /// Check runs (`--show=retro-games-menu`): the menu of [word] open.
  void openMenu(String word) {
    final build = _bar.menus[word];
    if (build != null && _bar.open != word) {
      _bar.toggle(context, word, build, changed: () => setState(() {}), minWidth: 0);
    }
  }

  /// The tools; [labels]: each one's word in the tool bar mode (13 S100p), null for the picture alone.
  List<RetroTool> _tools(List<String?> labels) => <RetroTool>[
    RetroTool('connect', 0, RehlswIcon.connect, 'Connect', widget.onConnect, label: labels[0]),
    RetroTool('rcon', 1, RehlswIcon.server, 'Toggle Rcon Section', widget.onRconToggle, toggle: true, checked: widget.ui.rcon, label: labels[1]),
    // Update stands left of Refresh; the i is Preview (About is in the reHLSW menu)
    RetroTool('update', 4, RehlswIcon.refresh, 'Quick refresh', widget.onQuickRefresh, label: labels[2]),
    widget.refreshing
        ? RetroTool('refresh', 9, RehlswIcon.stop, 'Stop refresh', widget.onStopRefresh, label: labels[3])
        : RetroTool('refresh', 5, RehlswIcon.refreshAll, 'Refresh all', widget.onRefreshAll, label: labels[3]),
    // 13 S100j: opens the Games window or brings it to the front; on while it is open
    RetroTool('games', 8, RehlswIcon.games, 'Games', widget.onGames, toggle: true, checked: widget.gamesOn, muted: !widget.hasGames, label: labels[4]),
    RetroTool('properties', 6, RehlswIcon.list, 'Server info', widget.onProperties, label: labels[5]),
    RetroTool('info', 7, RehlswIcon.info, 'Toggle Preview', widget.onInfoToggle, toggle: true, checked: widget.ui.info, label: labels[6]),
  ];

  @override
  Widget build(BuildContext context) {
    final base = RetroScope.of(context);
    if (base == null) {
      return const SizedBox.shrink();
    }
    final m = _m;
    final menus = _menus();
    _bar.menus = <String, List<MenuEntry> Function()>{for (final e in menus) e.$1: e.$2};
    final count = m.view.length;
    final source = RetroServersView.sources[m.tab] ?? 'Internet';
    final second = switch (m.tab) {
      ServersTab.internet || ServersTab.lan => m.game.isEmpty ? '' : m.gameLabel(m.game),
      // the list's name, unless it is the source's own name (Favorites): never "Favorites   Favorites"
      ServersTab.lists => m.lists.current == source ? '' : m.lists.current,
      ServersTab.history => '',
    };
    final r = m.selected;
    final title = r == null ? 'reHLSW v$appVersion' : 'reHLSW v$appVersion  ${plainText(r.rec.name)}';
    final rects = <Rect>[];
    var mx = 0.0;
    for (final e in menus) {
      final rect = base.menuItemRect(context, e.$1, mx);
      rects.add(rect);
      mx = rect.right;
    }
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: _handleShortcut,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          base.caption(context, title: title, version: appVersion),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth, h = box.maxHeight;
                // the tool bar shows its words only where they fit
                final look = base.fitted(context, w);
                final p = look.places(context, refreshing: widget.refreshing);
                final statusTop = h - p.statusH;
                final comboW = math.max(60.0, w - p.rightGap - p.comboX);
                // 13 S100b: the Game box first, the Server list box in the rest of the row
                final row = RetroRow.of(p, w);
                return Stack(
                  children: <Widget>[
                    // the still parts: lines, labels, grips, separators
                    Positioned.fill(child: look.ground(context, Size(w, h), p, row)),
                    // menu bar
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      height: p.menuH,
                      child: Stack(
                        children: <Widget>[
                          for (var i = 0; i < menus.length; i++)
                            Positioned.fromRect(
                              rect: rects[i],
                              child: MouseRegion(
                                onEnter: (_) => _bar.hoverWord(context, menus[i].$1, changed: () => setState(() {}), minWidth: 0),
                                child: Interactive(
                                  key: ValueKey<String>('win-menu:${menus[i].$1}'),
                                  onTap: () => _bar.toggle(context, menus[i].$1, menus[i].$2, changed: () => setState(() {}), minWidth: 0),
                                  builder: (context, s) => KeyedSubtree(
                                    key: _bar.keyOf(menus[i].$1),
                                    child: look.menuItem(context, menus[i].$1, open: _bar.open == menus[i].$1, state: s),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: p.comboX,
                      top: p.comboY,
                      width: row.gameW,
                      height: p.comboH,
                      child: gameMenuOn(
                        widget.onGameMenu,
                        ChoiceBox(
                          key: const ValueKey<String>('filter:game'),
                          value: m.boxGame,
                          choices: m.boxChoices,
                          width: row.gameW / RehlswTheme.metricsOf(context).layout,
                          gameIcon: m.game.isEmpty ? null : m.iconOf(m.game),
                          iconOf: m.boxIconOf,
                          labelOf: m.gameChoiceLabel,
                          shownOf: m.gameLabel,
                          indentOf: (g) => g.contains(ServersModel.modSep) ? 14 : 0,
                          onChanged: m.chooseBoxGame,
                        ),
                      ),
                    ),
                    // Server list: the source with its game or list and the count (old: name, file, count)
                    Positioned(
                      left: row.listX,
                      top: p.comboY,
                      width: row.listW,
                      height: p.comboH,
                      child: _SourceBox(model: m, look: look, source: source, second: second, count: count),
                    ),
                    // IP/Port: the chosen server; an address and Enter chooses or adds it
                    Positioned(
                      left: p.comboX,
                      top: p.addrY,
                      width: comboW,
                      height: p.comboH,
                      child: SkinField(
                        key: const ValueKey<String>('win-address'),
                        controller: _addr,
                        focusNode: _addrFocus,
                        heightPx: p.comboH,
                        onSubmitted: (String v) => unawaited(_addrEntered(v)),
                      ),
                    ),
                    Positioned(
                      left: w - p.rightGap + 6,
                      top: p.addrY + ((p.comboH - p.spinH) / 2).floorToDouble(),
                      width: p.spinW,
                      height: p.spinH,
                      child: Listener(
                        key: const ValueKey<String>('win-spin'),
                        onPointerDown: (e) => setState(() => _spin = e.localPosition.dy < p.spinH / 2 ? 1 : 2),
                        onPointerCancel: (_) {
                          if (_spin != 0) {
                            setState(() => _spin = 0);
                          }
                        },
                        onPointerUp: (e) {
                          final k = _spin;
                          if (k == 0) {
                            return;
                          }
                          setState(() => _spin = 0);
                          final inside = e.localPosition.dx >= 0 && e.localPosition.dx <= p.spinW && e.localPosition.dy >= 0 && e.localPosition.dy <= p.spinH;
                          if (inside) {
                            _stepRow(k == 1 ? -1 : 1);
                          }
                        },
                        child: look.spin(context, _spin),
                      ),
                    ),
                    // tool bar: a right click beside the tools gives the tool bar mode (13 S100p)
                    if (widget.onToolbarMenu != null)
                      Positioned(
                        left: 0,
                        top: p.toolTop,
                        width: w,
                        height: p.toolH,
                        child: Listener(
                          key: const ValueKey<String>('win-toolbar'),
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) {
                            if (e.buttons == kSecondaryMouseButton) {
                              widget.onToolbarMenu!(e.position);
                            }
                          },
                        ),
                      ),
                    for (final (i, t) in _tools(look.toolLabelsFor(refreshing: widget.refreshing)).indexed)
                      if (!RetroPlaces.hidden.contains(i)) Positioned(
                        left: p.toolXs[i],
                        top: p.toolTop,
                        // a tool with a word is as wide as its look draws it
                        width: t.label == null ? p.toolW : null,
                        height: p.toolH,
                        child: _secondary(
                          t.id == 'connect' ? widget.onConnectMenu : null,
                          KeyedSubtree(key: ValueKey<String>('win-tool:${t.id}'), child: look.toolButton(context, t, Offset(p.toolXs[i], p.toolTop))),
                        ),
                      ),
                    // the list and its bands in the look's list box
                    Positioned(
                      left: 0,
                      top: p.tableTop,
                      width: w,
                      height: math.max(0, statusTop - p.tableTop),
                      child: look.listWell(context, LayoutBuilder(builder: (context, a) => widget.body(a))),
                    ),
                    // status bar
                    Positioned(
                      left: 0,
                      top: statusTop,
                      width: w,
                      height: p.statusH,
                      child: _RetroStatus(
                        model: m,
                        look: look,
                        places: p,
                        traffic: widget.traffic,
                        onFakes: widget.onFakes,
                        onIgnored: widget.onIgnored,
                        retryingOf: () => widget._retryingNow,
                        onCancelRetry: widget.onCancelRetry,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// A right click on [child] opens [menu] at the pointer (the Connect button's menu).
  static Widget _secondary(ValueChanged<Offset>? menu, Widget child) => menu == null
      ? child
      : Listener(
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton) {
              menu(e.position);
            }
          },
          child: child,
        );
}

/// The Server list box: the source, its game or list, the count at the right (old `DrawList`); a click opens the sources.
class _SourceBox extends StatelessWidget {
  const _SourceBox({required this.model, required this.look, required this.source, required this.second, required this.count});

  final ServersModel model;
  final RetroLook look;
  final String source;
  final String second;
  final int count;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (boxCtx) => Interactive(
      key: const ValueKey<String>('win-source'),
      onTap: () {
        final b = boxCtx.findRenderObject() as RenderBox?;
        if (b == null) {
          return;
        }
        showMenuAt(
          boxCtx,
          b.localToGlobal(Offset(0, b.size.height)),
          <MenuEntry>[
            for (final e in RetroServersView.sources.entries)
              MenuEntry(e.value, key: ValueKey<String>('win-source:${e.value}'), checked: model.tab == e.key, onTap: () => model.setTab(e.key)),
            if (model.listNames.length > 1) ...<MenuEntry>[
              const MenuEntry.separator(),
              for (final n in model.listNames)
                MenuEntry(n, raw: true, checked: model.tab == ServersTab.lists && model.lists.current == n, onTap: () {
                  model.useList(n);
                  model.setTab(ServersTab.lists);
                }),
            ],
          ],
          minWidth: b.size.width / RehlswTheme.metricsOf(boxCtx).layout,
          anchorRect: b.localToGlobal(Offset.zero) & b.size,
          openerToken: const ValueKey<String>('win-source'),
        );
      },
      builder: (context, s) => look.sourceBox(context, source: source, second: second, count: counted(count, 'server'), state: s),
    ),
  );
}

/// The status bar (old `ClassicStatus`, 18 px under Windows): the notice or the count line at the left, the panes Users,
/// Send, Receive at the right, the size grip.
class _RetroStatus extends StatefulWidget {
  const _RetroStatus({
    required this.model,
    required this.look,
    required this.places,
    required this.traffic,
    required this.onFakes,
    required this.onIgnored,
    required this.retryingOf,
    this.onCancelRetry,
  });

  final ServersModel model;
  final RetroLook look;
  final RetroPlaces places;
  final TrafficMeter traffic;
  final VoidCallback onFakes;
  final VoidCallback onIgnored;
  final String Function() retryingOf;
  final VoidCallback? onCancelRetry;

  @override
  State<_RetroStatus> createState() => _RetroStatusState();
}

class _RetroStatusState extends State<_RetroStatus> {
  late Listenable _merged;

  @override
  void initState() {
    super.initState();
    _merged = Listenable.merge(<Listenable>[widget.traffic, widget.model.rowsTick, widget.model]);
  }

  @override
  void didUpdateWidget(_RetroStatus old) {
    super.didUpdateWidget(old);
    if (old.model != widget.model || old.traffic != widget.traffic) {
      _merged = Listenable.merge(<Listenable>[widget.traffic, widget.model.rowsTick, widget.model]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.look.statusStyle(context);
    final ink = widget.look.statusInk(context);
    final lineH = (style.fontSize ?? 11) * (style.height ?? 1.2);
    return ListenableBuilder(
      listenable: _merged,
      builder: (context, _) {
        final users = widget.model.visiblePlayerCount;
        return Stack(
          children: <Widget>[
            Positioned.fill(child: widget.look.statusGround(context, users: users, send: widget.traffic.outText, receive: widget.traffic.inText)),
            // the notice, else the count line with its links (05 L23, L32, L36)
            Positioned(
              left: widget.places.statusTextLeft,
              top: math.max(0, ((widget.places.statusH - lineH) / 2).floorToDouble()),
              height: lineH,
              right: widget.places.statusTextRight + widget.look.statusExtra(context, users: users),
              child: FooterBuilder(
              model: widget.model,
              builder: (context) {
                final retry = widget.retryingOf();
                final n = footerNote(widget.model);
                if (n.isNotEmpty && retry.isEmpty) {
                  return Align(alignment: Alignment.centerLeft, child: Label(footerTr(n), key: const ValueKey<String>('footer-note'), style: style, color: ink, ellipsis: true, raw: true));
                }
                if (n.isNotEmpty && retry.isNotEmpty) {
                  final c = RehlswTheme.of(context);
                  final hoverCol = ink == c.text ? c.accent : c.text;
                  final st = style.copyWith(color: ink);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(
                        style: st,
                        children: <InlineSpan>[
                          TextSpan(text: '${tr('Auto-retry')}: $retry '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: Interactive(
                              key: const ValueKey<String>('retry-cancel'),
                              cursor: SystemMouseCursors.click,
                              onTap: widget.onCancelRetry,
                              builder: (context, s) {
                                final col = s == Pointer.rest ? ink : hoverCol;
                                return Text(tr('Cancel'), style: st.copyWith(color: col, decoration: TextDecoration.underline, decorationColor: col));
                              },
                            ),
                          ),
                          TextSpan(text: '   ${footerTr(n)}'),
                        ],
                      ),
                      key: const ValueKey<String>('footer-note'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }
                return Align(
                  alignment: Alignment.centerLeft,
                  child: FooterLineText(
                    model: widget.model,
                    style: style,
                    color: ink,
                    align: TextAlign.left,
                    onFakes: widget.onFakes,
                    onIgnored: widget.onIgnored,
                    retrying: retry,
                    onCancelRetry: widget.onCancelRetry,
                  ),
                );
              },
            ),
          ),
        ],
      );
      },
    );
  }
}
