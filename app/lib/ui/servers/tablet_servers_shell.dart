import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/bands.dart';
import '../../core/host_caps.dart' show hostHasDesktop;
import '../../core/lang.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show WebLiteStrip, desktopAppDownloadUrl, desktopAppUrl, openDesktopApp;
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../window/window_frame.dart' show ModalScrim;
import 'bottom_parts.dart' show FilterBand, FooterBuilder, footerParts;
import 'details_band.dart' show DetailsBand, DetailsController, PreviewTab;
import 'lists_parts.dart' show PasteBar;
import 'mobile_game_picker.dart' show CompactFilterGlyph, CompactIconButton, CompactMoreDots, compactMutedInk, selectionInk;
import 'server_list.dart';
import 'sidebar.dart';

/// Responsive tablet (680..1023px) Web Lite shell styled with the active [RehlswTheme].
class TabletServersShell extends StatefulWidget {
  const TabletServersShell({
    super.key,
    required this.model,
    required this.ui,
    required this.listController,
    required this.listKey,
    required this.detailsController,
    required this.actions,
    required this.empty,
    required this.emptyOf,
    required this.freeGames,
    required this.installed,
    required this.onConnect,
    required this.onRefreshAll,
    required this.onStopRefresh,
    required this.onInfoToggle,
    required this.onFiltersToggle,
    required this.onSources,
    required this.onAddServer,
    required this.onExportList,
    required this.onGames,
    required this.onSettings,
    required this.onAbout,
    required this.onListMenu,
    required this.onGameMenu,
    required this.onPickerMenu,
    required this.filterNameFocus,
    this.designSample = false,
    this.hasGames = false,
    this.webLite = !hostHasDesktop,
    this.webLiteStripDismissed = false,
    this.onDismissWebLiteStrip,
  });

  final ServersModel model;
  final UiSettings ui;
  final ServerListController listController;
  final GlobalKey listKey;
  final DetailsController detailsController;
  final ServerListActions actions;
  final String empty;
  final String Function() emptyOf;
  final Set<String> freeGames;
  final Set<String>? installed;
  final void Function([ListRow? r]) onConnect;
  final VoidCallback? onRefreshAll;
  final VoidCallback? onStopRefresh;
  final VoidCallback onInfoToggle;
  final VoidCallback onFiltersToggle;
  final VoidCallback onSources;
  final VoidCallback onAddServer;
  final VoidCallback onExportList;
  final VoidCallback onGames;
  final VoidCallback onSettings;
  final VoidCallback onAbout;
  final void Function(String list, Offset at) onListMenu;
  final void Function(String game, Offset at) onGameMenu;
  final void Function(String game, Offset at) onPickerMenu;
  final FocusNode filterNameFocus;
  final bool designSample;
  final bool hasGames;
  final bool webLite;
  final bool webLiteStripDismissed;
  final VoidCallback? onDismissWebLiteStrip;

  @override
  State<TabletServersShell> createState() => _TabletServersShellState();
}

class _TabletServersShellState extends State<TabletServersShell> {
  final GlobalKey _moreKey = GlobalKey();
  bool _drawerOpen = false;
  bool _stripDismissed = false;
  double? _dragDetails;
  (double, double) _detailsLimits = (150, 420);
  String _lastDrawerGame = '';
  String _lastDrawerList = '';

  @override
  void initState() {
    super.initState();
    _lastDrawerGame = widget.model.activeSidebarGame;
    _lastDrawerList = widget.model.lists.current;
    widget.model.addListener(_watchDrawerSelection);
  }

  @override
  void didUpdateWidget(TabletServersShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model)) {
      oldWidget.model.removeListener(_watchDrawerSelection);
      _lastDrawerGame = widget.model.activeSidebarGame;
      _lastDrawerList = widget.model.lists.current;
      widget.model.addListener(_watchDrawerSelection);
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_watchDrawerSelection);
    super.dispose();
  }

  void _watchDrawerSelection() {
    final g = widget.model.activeSidebarGame;
    final l = widget.model.lists.current;
    if (_drawerOpen && (g != _lastDrawerGame || l != _lastDrawerList)) {
      _lastDrawerGame = g;
      _lastDrawerList = l;
      if (mounted) {
        setState(() => _drawerOpen = false);
      }
      return;
    }
    _lastDrawerGame = g;
    _lastDrawerList = l;
  }

  void _openMoreMenu() {
    final box = _moreKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    showMenuAt(
      context,
      box.localToGlobal(Offset(box.size.width, box.size.height + 2)),
      <MenuEntry>[
        MenuEntry(
          'Sources',
          key: const ValueKey<String>('tablet-menu:sources'),
          enabled: widget.model.game.isNotEmpty,
          onTap: widget.onSources,
        ),
        MenuEntry('Add a server', key: const ValueKey<String>('tablet-menu:add-server'), onTap: widget.onAddServer),
        MenuEntry(
          'Export list...',
          key: const ValueKey<String>('tablet-menu:export'),
          enabled: widget.model.view.isNotEmpty,
          onTap: widget.onExportList,
        ),
        const MenuEntry.separator(),
        MenuEntry('Games', key: const ValueKey<String>('tablet-menu:games'), dim: !widget.hasGames, onTap: widget.onGames),
        MenuEntry('Download', key: const ValueKey<String>('tablet-menu:download'), onTap: () => openDesktopApp(desktopAppDownloadUrl)),
        MenuEntry('${tr('Source')} (GitHub)', key: const ValueKey<String>('tablet-menu:source'), raw: true, onTap: () => openDesktopApp(desktopAppUrl)),
        MenuEntry('About reHLSW', key: const ValueKey<String>('tablet-menu:about'), onTap: widget.onAbout),
      ],
      minWidth: 190,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: _moreKey,
    );
  }

  Widget _buildSidebar(double width, {required bool docked}) => ServersSidebar(
    key: const ValueKey<String>('tablet-sidebar'),
    width: width,
    model: widget.model,
    ui: widget.ui,
    freeGames: widget.freeGames,
    installed: widget.installed,
    onListMenu: widget.onListMenu,
    onGameMenu: widget.onGameMenu,
    onPickerMenu: widget.onPickerMenu,
    onRecent: () {
      if (!docked && _drawerOpen) {
        setState(() => _drawerOpen = false);
      }
      if (!widget.ui.info) {
        widget.onInfoToggle();
      }
      widget.listController.scrollToSelected();
    },
    onRecentJoin: (r) {
      if (!docked && _drawerOpen) {
        setState(() => _drawerOpen = false);
      }
      widget.onConnect(r);
    },
    designSample: widget.designSample,
  );

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    final ui = widget.ui;
    final busy = md.scanning;
    final tab = md.tab;

    return LayoutBuilder(
      builder: (context, outer) {
        final docked = outer.maxWidth >= 900;
        if (docked && _drawerOpen) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _drawerOpen) {
              setState(() => _drawerOpen = false);
            }
          });
        }
        return ColoredBox(
          key: const ValueKey<String>('tablet-shell'),
          color: c.content,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                key: const ValueKey<String>('tablet:toolbar'),
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: c.toolbar,
                  border: Border(bottom: BorderSide(color: c.separator)),
                ),
                child: Row(
                  children: <Widget>[
                    CompactIconButton(
                      key: const ValueKey<String>('tablet:sidebar-toggle'),
                      size: 36,
                      tip: 'Sidebar',
                      active: docked ? ui.sidebar : _drawerOpen,
                      onTap: () => docked ? ui.setSidebar(!ui.sidebar) : setState(() => _drawerOpen = !_drawerOpen),
                      iconBuilder: (fg, _) => SkinIcon(RehlswIcon.sidebar, color: fg),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (final entry in const <(ServersTab, String)>[
                              (ServersTab.internet, 'Internet'),
                              (ServersTab.lists, 'Lists'),
                              (ServersTab.history, 'History'),
                            ]) ...<Widget>[
                              _TabletTabBtn(
                                key: ValueKey<String>('tablet-tab:${entry.$2}'),
                                label: entry.$2,
                                selected: tab == entry.$1,
                                onTap: () => md.setTab(entry.$1),
                              ),
                              const SizedBox(width: 4),
                            ],
                            const SizedBox(width: 4),
                            SkinButton(
                              key: const ValueKey<String>('tablet:connect'),
                              label: 'Connect',
                              icon: RehlswIcon.connect,
                              kind: ButtonKind.primary,
                              heightPx: 36,
                              onTap: () => widget.onConnect(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: const ValueKey<String>('tablet:refresh'),
                      size: 36,
                      tip: busy ? 'Stop refresh' : 'Refresh all',
                      onTap: busy ? widget.onStopRefresh : widget.onRefreshAll,
                      iconBuilder: (fg, _) => SkinIcon(busy ? RehlswIcon.stop : RehlswIcon.refreshAll, color: fg),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: const ValueKey<String>('tablet:filters'),
                      size: 36,
                      tip: 'Filters',
                      active: ui.filters,
                      dot: md.filtersNarrowing,
                      onTap: widget.onFiltersToggle,
                      iconBuilder: (fg, onSel) => CustomPaint(
                        size: const Size.square(16),
                        painter: CompactFilterGlyph(!onSel && md.filtersNarrowing ? c.indicator : fg),
                      ),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: const ValueKey<String>('tablet:preview'),
                      size: 36,
                      tip: 'Preview',
                      active: ui.info,
                      onTap: widget.onInfoToggle,
                      iconBuilder: (fg, _) => SkinIcon(RehlswIcon.info, color: fg),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: const ValueKey<String>('tablet:settings'),
                      size: 36,
                      tip: 'Settings',
                      onTap: widget.onSettings,
                      iconBuilder: (fg, _) => SkinIcon(RehlswIcon.settings, color: fg),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: _moreKey,
                      size: 36,
                      tip: 'View',
                      onTap: _openMoreMenu,
                      iconBuilder: (fg, _) => CustomPaint(size: const Size.square(16), painter: CompactMoreDots(fg)),
                    ),
                  ],
                ),
              ),
              if (widget.webLite && !widget.webLiteStripDismissed && !_stripDismissed)
                WebLiteStrip(
                  onDismiss: () {
                    setState(() => _stripDismissed = true);
                    widget.onDismissWebLiteStrip?.call();
                  },
                ),
              Expanded(
                child: Stack(
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (docked && ui.sidebar) ...<Widget>[
                          _buildSidebar(184, docked: true),
                          SizedBox(width: 1, child: ColoredBox(color: c.separator)),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              if (tab == ServersTab.lists) PasteBar(model: md),
                              ListenableBuilder(
                                listenable: Listenable.merge(<Listenable>[md.rowsTick, md.progressTick]),
                                builder: (context, _) {
                                  if (!md.scanning) {
                                    return const SizedBox.shrink();
                                  }
                                  final g = md.tab == ServersTab.internet ? md.internetList : null;
                                  final known = g != null && g.listed > 0;
                                  final factor = known ? (g.answered / g.listed).clamp(0.0, 1.0) : 1.0;
                                  return SizedBox(
                                    key: const ValueKey<String>('tablet:scan-progress'),
                                    height: 2,
                                    child: ColoredBox(
                                      color: c.track,
                                      child: FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: factor,
                                        child: ColoredBox(color: known ? c.indicator : c.indicator.withValues(alpha: 0.45)),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              Expanded(
                                child: LayoutBuilder(builder: (context, area) => _buildListAndBands(context, area, m)),
                              ),
                              Container(
                                height: 24,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: c.frame,
                                  border: Border(top: BorderSide(color: c.separator)),
                                ),
                                alignment: Alignment.centerLeft,
                                child: FooterBuilder(
                                  model: md,
                                  builder: (context) => Label(
                                    <String>[for (final (s, _) in footerParts(md)) s].join(),
                                    style: t.secondary,
                                    color: compactMutedInk(c),
                                    ellipsis: true,
                                    raw: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (!docked && _drawerOpen)
                      ThemedModal(
                        onEscape: () => setState(() => _drawerOpen = false),
                        builder: (context, theme, metrics) => Stack(
                          children: <Widget>[
                            Positioned.fill(child: IgnorePointer(child: ColoredBox(color: c.smoke))),
                            Positioned.fill(child: ModalScrim(onTap: () => setState(() => _drawerOpen = false))),
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: 240,
                              child: DecoratedBox(
                                key: const ValueKey<String>('tablet:drawer'),
                                decoration: BoxDecoration(
                                  color: c.sidebar,
                                  border: Border(right: BorderSide(color: c.edge)),
                                ),
                                child: _buildSidebar(240, docked: false),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildListAndBands(BuildContext context, BoxConstraints area, RehlswMetrics m) {
    final md = widget.model;
    final ui = widget.ui;
    final tab = md.tab;
    final filtersH = FilterBand.heightFor(m, area.maxWidth, compact: true);
    final asks = <BandAsk>[
      if (ui.info) BandAsk(Band.info, _dragDetails ?? ui.detailsHeight ?? math.min(260.0, area.maxHeight * 0.42), 150.0),
      if (ui.filters) BandAsk(Band.filters, filtersH, filtersH),
    ];
    final mins = asks.fold<double>(0, (a, b) => a + b.min);
    final listFloor = math.min(area.maxHeight, m.rowHeader + 4 * m.rowList);
    final room = math.max(0.0, math.min(area.maxHeight - listFloor, math.max(area.maxHeight - (m.rowHeader + 5 * m.rowList), mins)));
    final heights = stackBands(room, asks);
    final infoIdx = asks.indexWhere((a) => a.band == Band.info);
    if (infoIdx >= 0) {
      _detailsLimits = (asks[infoIdx].min, bandMax(room, heights, infoIdx));
    }
    double heightOf(Band b) => heights[asks.indexWhere((a) => a.band == b)];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ServerList(
            key: widget.listKey,
            controller: widget.listController,
            actions: widget.actions,
            compactTablet: true,
            empty: widget.empty,
            emptyOf: widget.emptyOf,
            busy: md.scanning && (tab == ServersTab.lan || (tab == ServersTab.internet && md.game.isNotEmpty)),
            foot: ui.info ? null : PreviewTab(onOpen: widget.onInfoToggle),
            footHeight: PreviewTab.heightOf(context),
          ),
        ),
        for (final a in asks)
          switch (a.band) {
            Band.info => DetailsBand(
              controller: widget.detailsController,
              ui: ui,
              height: heightOf(Band.info),
              onResize: (dy) {
                final lim = _detailsLimits;
                setState(() => _dragDetails = ((_dragDetails ?? heightOf(Band.info)) - dy).clamp(lim.$1, lim.$2));
              },
              onResizeEnd: () {
                final v = _dragDetails;
                if (v != null) {
                  ui.setDetailsHeight(v.clamp(_detailsLimits.$1, _detailsLimits.$2));
                }
                setState(() => _dragDetails = null);
              },
              onCollapse: widget.onInfoToggle,
              onJoin: widget.onConnect,
            ),
            Band.filters => FilterBand(
              model: md,
              height: heightOf(Band.filters),
              mayStack: true,
              nameFocus: widget.filterNameFocus,
              onCollapse: widget.onFiltersToggle,
            ),
            Band.rcon => const SizedBox.shrink(),
          },
      ],
    );
  }
}

class _TabletTabBtn extends StatelessWidget {
  const _TabletTabBtn({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final onSel = selected || s == Pointer.pressed;
        return Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: c.themedBox(
            color: onSel ? c.selection : (s == Pointer.hover ? c.hover : null),
            radius: c.hasSharpCorners ? 0 : 4,
            borderColor: selected ? c.edge : null,
            raised: selected,
          ),
          child: Label(
            label,
            style: selected ? t.bodyBold : t.body,
            color: onSel ? selectionInk(c) : (s == Pointer.hover ? c.text : c.textSecondary),
          ),
        );
      },
    );
  }
}
