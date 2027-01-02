import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/widgets.dart';

import '../../core/host_bridge.dart' show RconController;
import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../host_ui_bridge.dart' show RconBand;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/two_lines.dart';
import '../window/window_frame.dart';
import 'bottom_parts.dart';
import 'filter_typing.dart';
import 'players_filter_box.dart';
import 'region_icon.dart';
import 'server_list.dart';

/// The width of [text] in [style] (its pixel face in the Original looks).
double _textWidth(String text, TextStyle style, {TextScaler textScaler = TextScaler.noScaling}) {
  final px = PixelFont.isPixel(style) ? PixelFont.resolve(style) : style;
  final tp = TextPainter(
    text: TextSpan(style: px, text: text),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

/// Classic unified Servers main window layout for 2003 (13 S97).
class ClassicServersView extends StatefulWidget {
  const ClassicServersView({
    super.key,
    required this.model,
    required this.ui,
    required this.listController,
    required this.listKey,
    required this.actions,
    required this.rcon,
    required this.emptyText,
    this.emptyOf,
    required this.onFiltersToggle,
    required this.onAddServer,
    required this.onSources,
    required this.onRconToggle,
    required this.onGames,
    this.hasGames = hostHasGames,
    this.onAddGame,
    this.onFindGames,
    required this.onSettings,
    required this.onConnect,
    required this.onQuickRefresh,
    required this.onRefreshAll,
    this.onStopRefresh,
    this.refreshing = false,
    this.onFakes,
    this.onIgnored,
    this.onLists,
    this.onGameMenu,
    this.onConnectMenu,
    this.onAbout,
    this.onTraceroute,
    this.onMinimizeNoTraffic,
    this.onExportList,
    this.filterNameFocus,
    this.retrying = '',
    this.retryingOf,
    this.onCancelRetry,
  });

  /// Optional actions for native Traceroute (`Ctrl+T`), Minimize no traffic (`Ctrl+M`), and customizable export.
  final VoidCallback? onTraceroute;
  final VoidCallback? onMinimizeNoTraffic;
  final VoidCallback? onExportList;

  /// Optional focus node for the Name field (Ctrl+F shortcut).
  final FocusNode? filterNameFocus;

  /// Active Auto-retry server address ('' when not retrying) and Cancel callback.
  final String retrying;
  final String Function()? retryingOf;
  final VoidCallback? onCancelRetry;

  String get _retryingNow => retryingOf?.call() ?? retrying;

  final ServersModel model;
  final UiSettings ui;
  final ServerListController listController;
  final GlobalKey listKey;
  final ServerListActions actions;
  final RconController rcon;
  final String emptyText;

  /// The hint asked again while rows change (a scan's progress).
  final String Function()? emptyOf;
  final VoidCallback onFiltersToggle;
  final VoidCallback onAddServer;
  final VoidCallback onSources;

  /// 05 L19a: the Server lists window (Favorites, where Sources stands on Internet).
  final VoidCallback? onLists;
  final VoidCallback onRconToggle;
  final VoidCallback onGames;
  final bool hasGames;

  /// 13 S98n: the Games menu as the old one (Add a game..., Find installed games).
  final VoidCallback? onAddGame;
  final VoidCallback? onFindGames;
  final VoidCallback onSettings;
  final VoidCallback onConnect;
  final VoidCallback? onQuickRefresh;
  final VoidCallback? onRefreshAll;
  final VoidCallback? onStopRefresh;
  final bool refreshing;

  /// "(M fake hidden)" and "N ignored" of the footer's line (04 F20, 05 L36).
  final VoidCallback? onFakes;
  final VoidCallback? onIgnored;

  /// Right click on the filter's Game box: the game menu at the global position (05 L28b).
  final ValueChanged<Offset>? onGameMenu;

  /// Right click on Connect: its menu at the global position (05 L0).
  final ValueChanged<Offset>? onConnectMenu;

  /// Connect with its right click menu.
  Widget _connect(double minWidth, double height) => Listener(
    onPointerDown: (e) {
      if (e.buttons == kSecondaryMouseButton) {
        onConnectMenu?.call(e.position);
      }
    },
    child: ListenableBuilder(
      listenable: model,
      // nothing chosen: unlit, as the old clients drew it
      builder: (context, _) => SkinButton(label: 'Connect', minWidth: minWidth, heightPx: height, onTap: model.selected == null ? null : onConnect),
    ),
  );
  final VoidCallback? onAbout;

  @override
  State<ClassicServersView> createState() => _ClassicServersViewState();
}

class _ClassicServersViewState extends State<ClassicServersView> {
  /// 05 L23b: the count line does not fit whole in the button row and stands under the list.
  bool _countBelow = false;

  /// The width of the count line's text in [style] (its pixel face in the Original looks).
  static double _countWidth(ServersModel md, TextStyle style, {TextScaler textScaler = TextScaler.noScaling}) =>
      _textWidth(footerParts(md, withNote: false).map((p) => p.$1).join(), style, textScaler: textScaler);

  late FilterTyping _typing;

  /// Quick add's own text (05 L18a): never the map filter.
  final TextEditingController _quick = TextEditingController();

  @override
  void initState() {
    super.initState();
    _typing = FilterTyping(widget.model);
  }

  @override
  void didUpdateWidget(ClassicServersView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model)) {
      _typing
        ..flush()
        ..dispose();
      _typing = FilterTyping(widget.model);
    }
  }

  @override
  void dispose() {
    _typing
      ..flush()
      ..dispose();
    _quick.dispose();
    super.dispose();
  }

  void _openSwitcher(BuildContext context, Offset at) {
    final box = context.findRenderObject() as RenderBox?;
    final barTop = box == null ? at.dy : box.localToGlobal(Offset.zero).dy;
    final barH = RehlswTheme.metricsOf(context).heightTitleBar;
    showMenuAt(
      context,
      at,
      <MenuEntry>[
        const MenuEntry('Servers', selected: true, checked: true),
        MenuEntry('Games', dim: !widget.hasGames, onTap: widget.onGames),
        const MenuEntry.separator(),
        if (widget.onTraceroute != null) MenuEntry('Traceroute...', shortcut: 'Ctrl+T', onTap: widget.onTraceroute),
        if (widget.onExportList != null) MenuEntry('Export list...', enabled: widget.model.view.isNotEmpty, onTap: widget.onExportList),
        if (widget.onMinimizeNoTraffic != null)
          MenuEntry('Minimize (no traffic)', shortcut: 'Ctrl+M', onTap: widget.onMinimizeNoTraffic),
        const MenuEntry.separator(),
        MenuEntry('Settings', onTap: widget.onSettings),
        if (widget.onAbout != null) MenuEntry('About reHLSW', key: const ValueKey<String>('switcher:about'), onTap: widget.onAbout),
      ],
      anchorRect: Rect.fromLTWH(at.dx, barTop, 1, barH),
      openerToken: this,
    );
  }

  /// Change filters: shows the filter bar; an open Rcon band closes for it.
  void _toggleFilters() {
    if (hostHasRcon && widget.ui.rcon) {
      widget.onRconToggle();
      if (!widget.ui.filters) {
        widget.onFiltersToggle();
      }
    } else {
      widget.onFiltersToggle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit!;
    final skin = kit.classic;
    final md = widget.model;
    // the Rcon band takes the place of the filter bar while it is open (old app: one of them under the list)
    final rconOn = hostHasRcon && widget.ui.rcon;
    final filtersOn = widget.ui.filters && !rconOn;

    // 13 S98n: four tabs in every Original look; Games is its own window (08 G0e)
    const tabs = <(String, ServersTab)>[
      ('Internet', ServersTab.internet),
      ('Favorites', ServersTab.lists),
      ('History', ServersTab.history),
      if (hostHasLan) ('Lan', ServersTab.lan),
    ];

    bool isActive((String, ServersTab) item) => md.tab == item.$2;

    void selectTab((String, ServersTab) item) => md.setTab(item.$2);

    final statusStyle = t.secondary.copyWith(fontSize: 11 + m.textSize, height: 14 / (11 + m.textSize), color: c.textSecondary);

    Widget buildTabRow() => SizedBox(
      height: 27,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            for (var i = 0; i < tabs.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 1),
              _Classic2003Tab(
                key: ValueKey<String>('classic-tab:${tabs[i].$1}'),
                label: tabs[i].$1,
                active: isActive(tabs[i]),
                onTap: () => selectTab(tabs[i]),
              ),
            ],
          ],
        ),
      ),
    );

    Widget buildPageContent() {
      final listBody = ServerList(
        key: widget.listKey,
        controller: widget.listController,
        actions: widget.actions,
        empty: widget.emptyText,
        emptyOf: widget.emptyOf,
        busy: md.scanning && (md.tab == ServersTab.lan || (md.tab == ServersTab.internet && md.game.isNotEmpty)),
      );
      final listBox = skin == '2003'
          ? CustomPaint(
              foregroundPainter: _ClassicSunkenPainter(
                dark: c.role('frame/dark') ?? c.etchDark,
                light: c.role('frame/light') ?? c.etchLight,
              ),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: c.list.a < 0.999
                    ? CustomPaint(painter: _SrcFillPainter(c.list), child: listBody)
                    : ColoredBox(color: c.list, child: listBody),
              ),
            )
          : listBody;

      final btnH = kit.sizeOf('Button/Default')?.height ?? 24.0;
      // 05 L23, old `ServersTable`: the count line under the list while the filter bar or the Rcon band is open, else in
      // the button row left of Quick refresh (L24d); the footer's parts and links of every skin (L32, L36)
      // 05 L23b: a line that does not fit whole in the button row stands under the list too
      final countUnder = filtersOn || rconOn || _countBelow;
      // the room of the count line in the button row, told after each layout: the line moves under the list when it
      // does not fit there and back when it does
      Widget countFit(Widget child) => LayoutBuilder(
        builder: (context, box) {
          final need = _countWidth(md, statusStyle, textScaler: MediaQuery.textScalerOf(context)) + 20;
          final below = need > box.maxWidth;
          if (below != _countBelow && !filtersOn && !rconOn) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _countBelow != below) {
                setState(() => _countBelow = below);
              }
            });
          }
          return child;
        },
      );
      Widget countRow() => SizedBox(
        height: skin == '2003' ? 17 : 18,
        child: Align(
          alignment: Alignment.centerRight,
          child: FooterBuilder(
            model: md,
            // 2003: ends 1 px before the list's edge, baseline 14 px below the list (old app)
            builder: (context) => Transform.translate(
              offset: skin == '2003' ? const Offset(-1, -1) : Offset.zero,
              child: FooterLineText(
                model: md,
                style: statusStyle,
                color: c.textSecondary,
                onFakes: widget.onFakes,
                onIgnored: widget.onIgnored,
                retrying: widget._retryingNow,
                onCancelRetry: widget.onCancelRetry,
              ),
            ),
          ),
        ),
      );
      // built once per window build, not at every step of a size drag (the row's LayoutBuilder reuses them)
      final Widget leftButtons = ClipRow(
                          children: <Widget>[
                            SkinButton(
                              key: const ValueKey<String>('button:filters'),
                              label: 'Change filters',
                              suffix: md.activeFilterSuffix,
                              toggle: true,
                              on: filtersOn,
                              highlight: md.filtersNarrowing,
                              minWidth: 110,
                              heightPx: btnH,
                              onTap: _toggleFilters,
                            ),
                            const SizedBox(width: 8),
                            SkinButton(label: 'Add a server', minWidth: 100, heightPx: btnH, onTap: widget.onAddServer),
                            const SizedBox(width: 8),
                            // 05 L24e: Sources only on Internet (disabled until a game is selected); Favorites: Lists button (05 L19a)
                            if (md.tab == ServersTab.internet) ...<Widget>[
                              SkinButton(label: 'Sources', minWidth: 80, heightPx: btnH, onTap: md.game.isEmpty ? null : widget.onSources),
                              const SizedBox(width: 8),
                            ] else if (md.tab == ServersTab.lists) ...<Widget>[
                              SkinButton(label: 'Lists', minWidth: 80, heightPx: btnH, onTap: widget.onLists),
                              const SizedBox(width: 8),
                            ],
                            if (hostHasRcon) ...<Widget>[
                              SkinButton(label: 'Rcon', toggle: true, on: rconOn, minWidth: 70, heightPx: btnH, onTap: widget.onRconToggle),
                              const SizedBox(width: 8),
                            ],
                            SkinButton(label: 'Games', key: const ValueKey<String>('classic-games'), minWidth: 70, heightPx: btnH, muted: !widget.hasGames, tip: widget.hasGames ? null : 'Only in the desktop app.', onTap: widget.onGames),
                            if (skin == '2003') ...<Widget>[
                              const SizedBox(width: 8),
                              SkinButton(label: 'Settings', minWidth: 80, heightPx: btnH, onTap: widget.onSettings),
                            ],
                            // 05 L18a: on Favorites the result of Quick add and other notices in gold after the buttons (old app)
                            if (md.tab == ServersTab.lists) ClassicNote(model: md),
                          ],
                        );
      final Widget countLine = countUnder
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: FooterBuilder(
                                    model: md,
                                    builder: (context) => FooterLineText(
                                      model: md,
                                      style: statusStyle,
                                      color: c.textSecondary,
                                      onFakes: widget.onFakes,
                                      onIgnored: widget.onIgnored,
                                      retrying: widget._retryingNow,
                                      onCancelRetry: widget.onCancelRetry,
                                    ),
                                  ),
                                ),
                              );
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: listBox),
            if (countUnder && !rconOn) countRow(),
            // the old panel: 290 high, 20 px in from the window, 15 under the list and 3 above the buttons (12 R17b); the
            // count line stays in its old place under the list, in the 15 px over the panel
            if (rconOn)
              SizedBox(
                height: 305,
                child: Stack(
                  children: <Widget>[
                    Positioned(left: 0, right: 0, top: 0, child: countRow()),
                    Positioned(
                      left: 4,
                      right: 4,
                      top: 15,
                      height: 290,
                      child: RconBand(
                        controller: widget.rcon,
                        height: 290,
                        onResize: (_) {},
                        onCollapse: widget.onRconToggle,
                      ),
                    ),
                  ],
                ),
              ),
            if (filtersOn) ...<Widget>[
              _ClassicFilterBar(
                key: const ValueKey<String>('classic-filters'),
                model: md,
                typing: _typing,
                quick: _quick,
                nameFocus: widget.filterNameFocus,
                skin: skin,
                onGameMenu: widget.onGameMenu,
              ),
              SizedBox(height: skin == '2003' ? 5 : 8),
            ] else
              SizedBox(height: rconOn ? 3 : 8),
            Padding(
              padding: EdgeInsets.only(left: 4, right: skin == '2003' ? 0 : 4),
              // the left buttons keep their width; the count line takes what is left and ends with "..." (05 L23); where
              // the buttons do not fit in one row (the largest text step, 13 S34) the right ones take a second row
              child: ButtonRows(
                gap: 8,
                lineHeight: btnH,
                // one Tab group: a row cut by a narrow window scrolls to its focused button, the order stays (13 S56a)
                left: FocusTraversalGroup(child: leftButtons),
                middle: countFit(countLine),
                right: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SkinButton(label: 'Quick refresh', minWidth: 100, heightPx: btnH, onTap: widget.onQuickRefresh),
                    const SizedBox(width: 8),
                    if (widget.refreshing)
                      SkinButton(label: 'Stop refresh', key: const ValueKey<String>('button:all'), minWidth: 84, heightPx: btnH, onTap: widget.onStopRefresh)
                    else
                      SkinButton(label: 'Refresh all', key: const ValueKey<String>('button:all'), minWidth: 84, heightPx: btnH, onTap: widget.onRefreshAll),
                    const SizedBox(width: 8),
                    widget._connect(68, btnH),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Active tab overlaps the page's top edge by 1 px so the active tab joins directly with the page.
    final activeIdx = tabs.indexWhere(isActive);
    // L32: the notice under the page, 20 px in, its baseline 9 px above the window's end, gold (old app)
    final notice = Positioned(
      left: 20,
      right: 20,
      bottom: 6,
      child: FooterBuilder(
        model: md,
        builder: (context) {
          // Favorites: the notice stands after the buttons (ClassicNote, old app)
          final n = md.tab == ServersTab.lists ? '' : footerNote(md);
          return n.isEmpty ? const SizedBox.shrink() : Label(footerTr(n), key: const ValueKey<String>('footer-note'), style: statusStyle, color: c.accent, ellipsis: true, raw: true);
        },
      ),
    );
    return Stack(
      children: <Widget>[
        Positioned.fill(child: _page2003(context, skin, tabs, activeIdx, buildTabRow, buildPageContent)),
        notice,
      ],
    );
  }

  Widget _page2003(
    BuildContext context,
    String skin,
    List<(String, ServersTab)> tabs,
    int activeIdx,
    Widget Function() buildTabRow,
    Widget Function() buildPageContent,
  ) {
    final c = RehlswTheme.of(context);
    // the page's top line is open under the chosen tab, between its two edges
    var gapStart = 1.0;
    for (var i = 0; i < activeIdx; i++) {
      gapStart += _Classic2003Tab.widthOf(context, tabs[i].$1) + 1;
    }
    return ColoredBox(
      color: c.frame,
      child: Column(
        key: const ValueKey<String>('classic-servers'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TitleBar(
            title: 'Servers',
            onSwitcher: (at) => _openSwitcher(context, at),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 25),
              child: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Positioned.fill(
                    top: 26,
                    left: 8,
                    right: 8,
                    child: CustomPaint(
                      foregroundPainter: _ClassicPageBevelPainter(
                        light: c.role('frame/light') ?? c.etchLight,
                        dark: c.role('frame/dark') ?? c.etchDark,
                        gapStart: activeIdx >= 0 ? gapStart : 0,
                        gapWidth: activeIdx >= 0 ? _Classic2003Tab.widthOf(context, tabs[activeIdx].$1) - 2 : 0,
                      ),
                      child: c.content == c.frame ? buildPageContent() : ColoredBox(color: c.content, child: buildPageContent()),
                    ),
                  ),
                  Positioned(left: 0, right: 0, top: 0, child: buildTabRow()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fills a sunken translucent 2003 list well with [BlendMode.src] so its RGBA alpha does not double-blend over the window surface.
class _SrcFillPainter extends CustomPainter {
  const _SrcFillPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color..blendMode = BlendMode.src);
  }

  @override
  bool shouldRepaint(_SrcFillPainter old) => old.color != color;
}

/// Pixel-accurate 2003 beveled folder tab: 72x27 when selected (merged into page), 72x24 2 px lower when inactive.
class _Classic2003Tab extends StatelessWidget {
  const _Classic2003Tab({super.key, required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  static TextStyle _style(BuildContext context) {
    final size = 13 + RehlswTheme.metricsOf(context).textSize;
    return RehlswTheme.textOf(context).body.copyWith(fontSize: size, height: 16 / size);
  }

  /// 72 wide as the old picture; a longer word of a language widens the tab instead of losing its end (13 S65).
  static double widthOf(BuildContext context, String label) =>
      math.max(72, _textWidth(tr(label), _style(context), textScaler: MediaQuery.textScalerOf(context)).ceilToDouble() + 10);

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final light = c.role('frame/light') ?? c.etchLight;
    final dark = c.role('frame/dark') ?? c.etchDark;
    final textStyle = _style(context);
    return Interactive(
      onTap: onTap,
      builder: (context, s) => Align(
        alignment: Alignment.bottomLeft,
        child: Container(
          width: widthOf(context, label),
          height: active ? 27 : 25,
          padding: EdgeInsets.only(left: 6, right: 4, top: active ? 5 : 4),
          foregroundDecoration: _Tab2003Edges(light: light, dark: dark, active: active),
          color: c.content,
          alignment: Alignment.topLeft,
          child: Label(
            label,
            style: textStyle,
            color: active ? c.accent : (c.role('text/white') ?? c.onAccent),
          ),
        ),
      ),
    );
  }
}

/// Edges of a 2003 tab as the old app drew them: light top and left, dark right from the second row to the row above the
/// page line; the page line itself runs light under a tab that is not chosen.
class _Tab2003Edges extends Decoration {
  const _Tab2003Edges({required this.light, required this.dark, required this.active});

  final Color light;
  final Color dark;
  final bool active;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _Tab2003EdgesPainter(this);
}

class _Tab2003EdgesPainter extends BoxPainter {
  const _Tab2003EdgesPainter(this.d);

  final _Tab2003Edges d;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final s = configuration.size!;
    final p = Paint()..isAntiAlias = false;
    void fill(Color c, double x, double y, double w, double h) => canvas.drawRect(Rect.fromLTWH(offset.dx + x, offset.dy + y, w, h), p..color = c);
    fill(d.light, 0, 0, s.width, 1);
    fill(d.light, 0, 0, 1, s.height);
    fill(d.dark, s.width - 1, 1, 1, s.height - 2);
    if (d.active) {
      // the page line goes on from the tab's last column
      fill(d.light, s.width - 1, s.height - 1, 1, 1);
    } else {
      fill(d.light, 0, s.height - 1, s.width, 1);
    }
  }
}

/// Classic flat 2-row filter bar (52 px): 4x2 fields + 3x2 checkboxes and Reset (2003).
class _ClassicFilterBar extends StatelessWidget {
  const _ClassicFilterBar({super.key, required this.model, required this.typing, required this.quick, this.nameFocus, required this.skin, this.onGameMenu});

  final ValueChanged<Offset>? onGameMenu;

  final ServersModel model;
  final FilterTyping typing;
  final TextEditingController quick;
  final FocusNode? nameFocus;
  final String skin;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final labelStyle = t.body.copyWith(
      fontSize: 13 + m.textSize,
      height: 16 / (13 + m.textSize),
      fontWeight: FontWeight.w400,
    );
    const fieldH = 22.0;
    const rowGap = 6.0;
    final latency = latencyChoices.firstWhere((x) => x.$2 == model.fLatency, orElse: () => latencyChoices.first).$1;
    // 05 L14e: the old app's Game box starts with All games, which stands in it while no game is chosen
    final gameChoices = model.boxChoices;
    final curGame = model.boxGame;

    // the old label columns; a longer word of a language widens its column, so the boxes stay in line
    final scaler = MediaQuery.textScalerOf(context);
    double column(double min, List<String> labels) =>
        labels.fold(min, (w, s) => math.max(w, _textWidth(tr(s), labelStyle, textScaler: scaler).ceilToDouble() + 6));
    final showGeo = model.geoRegionFilterAvailable;
    final byCountry = model.geoCountryFilterActive;
    final geoLabel = byCountry ? 'Country' : 'Region';

    Widget rowItem(String lbl, double lblW, Widget ctrl) => SizedBox(
      height: fieldH,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: lblW,
            // 2003: the label 1 px above the middle (old app)
            child: Transform.translate(offset: Offset(0, skin == '2003' ? -1 : 0), child: Label(lbl, style: labelStyle, color: c.text)),
          ),
          ctrl,
        ],
      ),
    );

    Widget check(String lbl, bool val, ValueChanged<bool> on, {bool raw = false}) => SizedBox(
      height: fieldH,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Interactive(
          onTap: () => on(!val),
          builder: (context, s) => Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // 2003: the box 1 px below the middle (old app)
              Transform.translate(
                offset: Offset(0, skin == '2003' ? 1 : 0),
                child: CheckBox(key: ValueKey<String>('check:$lbl'), checked: val, onChanged: on, visualState: s),
              ),
              const SizedBox(width: 6),
              Label(lbl, style: labelStyle, color: c.text, raw: raw),
            ],
          ),
        ),
      ),
    );

    final checkBoxW = c.kit?.sizeOf('Check')?.width ?? m.heightCheck;
    double checkW(String lbl, {bool raw = false}) =>
        checkBoxW + 6.0 + _textWidth(raw ? lbl : tr(lbl), labelStyle, textScaler: scaler).ceilToDouble();

    return LayoutBuilder(
      builder: (context, box) {
        final maxW = box.maxWidth.isFinite ? box.maxWidth : 1200.0;
        final tight = maxW < 1140;
        final padL = tight ? 6.0 : 12.0;
        final padR = tight ? 4.0 : 8.0;
        final avail = math.max(0.0, maxW - padL - padR);

        final gameMin = tight ? (model.tab == ServersTab.lists ? 56.0 : 38.0) : 50.0;
        final latMin = tight ? 42.0 : 50.0;
        final verMin = tight ? 42.0 : 50.0;
        final playersMin = tight ? 42.0 : 50.0;
        final gameW = column(gameMin, <String>['Game', if (model.tab != ServersTab.lists) 'Map']);
        final latencyW = column(latMin, const <String>['Latency', 'Name']);
        final versionW = column(verMin, const <String>['Version', 'Mode']);
        final playersW = column(playersMin, <String>['Players', if (showGeo) geoLabel]);

        final resetW = math.max(m.px(54.0), _textWidth(tr('Reset'), labelStyle, textScaler: scaler).ceilToDouble() + m.px(16.0));
        final col1W = math.max(checkW('Server not full'), checkW('Is not password protected'));
        final bool webNonInternet = !model.isWardogsGame && !hostHasGames && model.tab != ServersTab.internet;
        final String thirdCheckLabel = model.l4d2OfficialFilterAvailable ? 'Official Valve servers' : 'No bots';
        final double col2W;
        final double col3W;
        if (model.isWardogsGame) {
          col2W = math.max(checkW('Limited Gear', raw: true), checkW('Infantry Only', raw: true));
          col3W = math.max(checkW('Hardcore', raw: true), resetW);
        } else if (webNonInternet) {
          col2W = math.max(checkW('Hide unresponsive'), checkW(thirdCheckLabel));
          col3W = resetW;
        } else if (model.tab == ServersTab.internet) {
          col2W = math.max(checkW('Hide fake servers'), checkW('Hide unresponsive'));
          col3W = math.max(checkW(thirdCheckLabel), resetW);
        } else {
          col2W = math.max(checkW('Scan only installed games'), checkW('Hide unresponsive'));
          col3W = math.max(checkW(thirdCheckLabel), resetW);
        }

        var groupGap = tight ? 8.0 : 12.0;
        var checkLeadGap = tight ? 8.0 : 12.0;
        var checkMidGap = tight ? 6.0 : 8.0;
        var checkEndGap = tight ? 6.0 : 8.0;
        var gameFieldW = 156.0;
        var latFieldW = 140.0;
        var verFieldW = 140.0;
        var playersFieldW = 96.0;
        final scale = m.layout > 0 ? m.layout : 1.0;

        double totalNeeded() =>
            gameW +
            m.px(gameFieldW) +
            groupGap +
            latencyW +
            m.px(latFieldW) +
            groupGap +
            versionW +
            m.px(verFieldW) +
            groupGap +
            playersW +
            m.px(playersFieldW) +
            checkLeadGap +
            col1W +
            checkMidGap +
            col2W +
            checkEndGap +
            col3W;

        var excess = totalNeeded() - avail;
        if (excess > 0) {
          final cutGap = math.min(excess, math.max(0.0, (groupGap - 5.0) * 3));
          groupGap -= cutGap / 3;
          excess = totalNeeded() - avail;
        }
        void shrinkFields(double minGame, double minLat, double minVer, double minPlayers) {
          if (excess <= 0) return;
          final gSlack = math.max(0.0, m.px(gameFieldW) - m.px(minGame));
          final lSlack = math.max(0.0, m.px(latFieldW) - m.px(minLat));
          final vSlack = math.max(0.0, m.px(verFieldW) - m.px(minVer));
          final pSlack = math.max(0.0, m.px(playersFieldW) - m.px(minPlayers));
          final slack = gSlack + lSlack + vSlack + pSlack;
          if (slack <= 0) return;
          final take = math.min(excess, slack);
          final gCut = ((take * (gSlack / slack)) / scale).ceilToDouble();
          final lCut = ((take * (lSlack / slack)) / scale).ceilToDouble();
          final vCut = ((take * (vSlack / slack)) / scale).ceilToDouble();
          final pCut = (math.max(0.0, take - gCut * scale - lCut * scale - vCut * scale) / scale).ceilToDouble();
          gameFieldW = math.max(minGame, gameFieldW - gCut);
          latFieldW = math.max(minLat, latFieldW - lCut);
          verFieldW = math.max(minVer, verFieldW - vCut);
          playersFieldW = math.max(minPlayers, playersFieldW - pCut);
          excess = totalNeeded() - avail;
        }

        // Preserve comfortable Players [ Min | Max ] width (96 px) first, shrinking Game/Latency/Version first.
        shrinkFields(96.0, 82.0, 82.0, 96.0);
        if (excess > 0) {
          final cutLead = math.min(excess, math.max(0.0, checkLeadGap - 5.0));
          checkLeadGap -= cutLead;
          excess = totalNeeded() - avail;
        }
        if (excess > 0) {
          final cutMid = math.min(excess, math.max(0.0, checkMidGap - 4.0));
          checkMidGap -= cutMid;
          excess = totalNeeded() - avail;
        }
        if (excess > 0) {
          final cutEnd = math.min(excess, math.max(0.0, checkEndGap - 4.0));
          checkEndGap -= cutEnd;
          excess = totalNeeded() - avail;
        }
        shrinkFields(68.0, 56.0, 56.0, 76.0);
        if (excess > 0) {
          final cutGap2 = math.min(excess, math.max(0.0, (groupGap - 3.0) * 3));
          groupGap -= cutGap2 / 3;
          excess = totalNeeded() - avail;
        }
        shrinkFields(56.0, 48.0, 48.0, 72.0);

        final verSpanW = showGeo
            ? verFieldW
            : (verFieldW + (groupGap + playersW) / scale + playersFieldW).floorToDouble();

        final resetBtn = SkinButton(
          key: const ValueKey<String>('filter:reset'),
          label: 'Reset',
          minWidth: 54,
          heightPx: fieldH,
          onTap: model.filtersAtReset ? null : model.resetFilters,
        );

        final Widget col2Checks;
        final Widget col3Checks;
        if (model.isWardogsGame) {
          col2Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              check('Limited Gear', model.fWdLimitedGear, (v) => model.setFilters(wdLimitedGear: v), raw: true),
              const SizedBox(height: rowGap),
              check('Infantry Only', model.fWdInfantryOnly, (v) => model.setFilters(wdInfantryOnly: v), raw: true),
            ],
          );
          col3Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              check('Hardcore', model.fWdHardcore, (v) => model.setFilters(wdHardcore: v), raw: true),
              const SizedBox(height: rowGap),
              resetBtn,
            ],
          );
        } else if (webNonInternet) {
          col2Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              check('Hide unresponsive', model.hideDead, (v) => model.setFilters(dead: v)),
              const SizedBox(height: rowGap),
              if (model.l4d2OfficialFilterAvailable)
                check('Official Valve servers', model.fL4d2Official, (v) => model.setFilters(l4d2Official: v))
              else
                check('No bots', model.fNoBots, (v) => model.setFilters(noBots: v)),
            ],
          );
          col3Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[resetBtn],
          );
        } else {
          col2Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (model.tab == ServersTab.internet)
                check('Hide fake servers', model.hideFake, (v) => model.setFilters(fake: v))
              else
                check('Scan only installed games', model.scanInstalledOnly, model.setScanInstalledOnly),
              const SizedBox(height: rowGap),
              check('Hide unresponsive', model.hideDead, (v) => model.setFilters(dead: v)),
            ],
          );
          col3Checks = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (model.l4d2OfficialFilterAvailable)
                check('Official Valve servers', model.fL4d2Official, (v) => model.setFilters(l4d2Official: v))
              else
                check('No bots', model.fNoBots, (v) => model.setFilters(noBots: v)),
              const SizedBox(height: rowGap),
              resetBtn,
            ],
          );
        }

        final gameRow1 = rowItem(
          'Game',
          gameW,
          gameMenuOn(
            onGameMenu,
            ChoiceBox(
              key: const ValueKey<String>('filter:game'),
              value: curGame,
              choices: gameChoices,
              width: gameFieldW,
              above: true,
              gameIcon: model.game.isEmpty ? null : model.iconOf(curGame),
              iconOf: model.boxIconOf,
              labelOf: model.gameChoiceLabel,
              shownOf: model.gameLabel,
              // a mod stands 14 px in under its game
              indentOf: (g) => g.contains(ServersModel.modSep) ? 14 : 0,
              onChanged: model.chooseBoxGame,
            ),
          ),
        );
        final mapRow2 = model.tab == ServersTab.lists
            ? SizedBox(
                height: fieldH,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: gameW,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Transform.translate(
                          offset: Offset(0, skin == '2003' ? -1 : 0),
                          child: MapDropLabel(
                            model: model,
                            onSwitch: quick.clear,
                            arrowDy: skin == '2003' ? 1 : 0,
                            child: (text) => Label(text, style: labelStyle, color: c.text),
                          ),
                        ),
                      ),
                    ),
                    quickAddField(model, quick, typing, gameFieldW),
                  ],
                ),
              )
            : rowItem(
                'Map',
                gameW,
                SkinField(
                  key: const ValueKey<String>('filter:map'),
                  controller: typing.map,
                  width: gameFieldW,
                  maxLength: 100,
                  onChanged: typing.typeMap,
                  onSubmitted: typing.submitMap,
                ),
              );

        return Padding(
          padding: EdgeInsets.fromLTRB(padL, 2, padR, 0),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        gameRow1,
                        SizedBox(width: groupGap),
                        rowItem(
                          'Latency',
                          latencyW,
                          HoverTip(
                            message: () => !hostHasQueries && !model.isWardogsGame ? livePingDesktopTip : null,
                            child: ChoiceBox(
                              key: const ValueKey<String>('filter:latency'),
                              value: model.isWardogsGame || !hostHasQueries ? 'All' : latency,
                              choices: <String>[for (final l in latencyChoices) l.$1],
                              width: latFieldW,
                              enabled: hostHasQueries && !model.isWardogsGame,
                              above: true,
                              onChanged: model.isWardogsGame
                                  ? (_) {}
                                  : (v) => model.setFilters(latency: latencyChoices.firstWhere((x) => x.$1 == v).$2),
                            ),
                          ),
                        ),
                        SizedBox(width: groupGap),
                        rowItem(
                          'Version',
                          versionW,
                          ChoiceBox(
                            key: const ValueKey<String>('filter:version'),
                            value: model.fVersion.isEmpty ? 'All' : model.fVersion,
                            choices: model.versions,
                            width: verSpanW,
                            above: true,
                            onChanged: (v) => model.setFilters(version: v == 'All' ? '' : v),
                          ),
                        ),
                        if (showGeo) ...<Widget>[
                          SizedBox(width: groupGap),
                          rowItem(
                            geoLabel,
                            playersW,
                            ChoiceBox(
                              key: const ValueKey<String>('filter:region'),
                              value: byCountry ? model.selectedGeoCountry : model.selectedGeoRegion,
                              choices: byCountry ? model.geoCountries : model.geoRegions,
                              width: playersFieldW,
                              maxMenuHeight: byCountry ? 320 : null,
                              above: true,
                              leadingOf: (c) => geoFilterLeading(c, byCountry: byCountry),
                              rawOf: (model.isWardogsGame || byCountry) ? (c) => c != 'All' : null,
                              onChanged: byCountry
                                  ? (v) => model.setFilters(geoCountry: v == 'All' ? '' : v)
                                  : (v) => model.setFilters(geoRegion: v == 'All' ? '' : v),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: rowGap),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        mapRow2,
                        SizedBox(width: groupGap),
                        rowItem(
                          'Name',
                          latencyW,
                          SkinField(
                            key: const ValueKey<String>('filter:name'),
                            controller: typing.name,
                            focusNode: nameFocus,
                            width: latFieldW,
                            maxLength: 100,
                            onChanged: typing.typeName,
                            onSubmitted: typing.submitName,
                          ),
                        ),
                        SizedBox(width: groupGap),
                        rowItem(
                          'Mode',
                          versionW,
                          ChoiceBox(
                            key: const ValueKey<String>('filter:mode'),
                            value: model.fMode.isEmpty ? 'All' : model.fMode,
                            choices: model.modes,
                            width: verFieldW,
                            above: true,
                            rawOf: model.isWardogsGame ? (c) => c != 'All' : null,
                            onChanged: (v) => model.setFilters(mode: v == 'All' ? '' : v),
                          ),
                        ),
                        SizedBox(width: groupGap),
                        rowItem(
                          'Players',
                          playersW,
                          PlayersRangeField(
                            key: const ValueKey<String>('filter:players'),
                            range: typing.players,
                            width: playersFieldW,
                            heightPx: fieldH,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                SizedBox(width: checkLeadGap),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    check('Server not full', model.fNotFull, (v) => model.setFilters(notFull: v)),
                    const SizedBox(height: rowGap),
                    check('Is not password protected', model.fNoPassword, (v) => model.setFilters(noPassword: v)),
                  ],
                ),
                SizedBox(width: checkMidGap),
                col2Checks,
                SizedBox(width: checkEndGap),
                col3Checks,
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ClassicPageBevelPainter extends CustomPainter {
  const _ClassicPageBevelPainter({required this.light, required this.dark, required this.gapStart, required this.gapWidth});
  final Color light;
  final Color dark;
  final double gapStart;
  final double gapWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final pl = Paint()
      ..color = light
      ..isAntiAlias = false;
    final pd = Paint()
      ..color = dark
      ..isAntiAlias = false;
    // Top light edge with gap under active tab so tab merges cleanly with page.
    if (gapWidth > 0) {
      if (gapStart > 0) {
        canvas.drawRect(Rect.fromLTWH(0, 0, gapStart, 1), pl);
      }
      final rightStart = gapStart + gapWidth;
      if (rightStart < size.width) {
        canvas.drawRect(Rect.fromLTWH(rightStart, 0, size.width - rightStart, 1), pl);
      }
    } else {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, 1), pl);
    }
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, 1, size.height), pl)
      ..drawRect(Rect.fromLTWH(0, size.height - 1, size.width, 1), pd)
      ..drawRect(Rect.fromLTWH(size.width - 1, 0, 1, size.height), pd);
  }

  @override
  bool shouldRepaint(_ClassicPageBevelPainter old) =>
      old.light != light || old.dark != dark || old.gapStart != gapStart || old.gapWidth != gapWidth;
}

class _ClassicSunkenPainter extends CustomPainter {
  const _ClassicSunkenPainter({required this.dark, required this.light});
  final Color dark;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final pd = Paint()
      ..color = dark
      ..isAntiAlias = false;
    final pl = Paint()
      ..color = light
      ..isAntiAlias = false;
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, size.width, 1), pd)
      ..drawRect(Rect.fromLTWH(0, 0, 1, size.height), pd)
      ..drawRect(Rect.fromLTWH(0, size.height - 1, size.width, 1), pl)
      ..drawRect(Rect.fromLTWH(size.width - 1, 0, 1, size.height), pl);
  }

  @override
  bool shouldRepaint(_ClassicSunkenPainter old) => old.dark != dark || old.light != light;
}

/// The Map field of Lists (05 L18a): Quick add takes addresses, Enter adds them; else the map filter.
Widget quickAddField(ServersModel model, TextEditingController quick, FilterTyping typing, double width, {double? heightPx}) => model.quickAdd
    ? Builder(
        builder: (context) => SkinField(
          key: const ValueKey<String>('filter:quickadd'),
          controller: quick,
          width: width,
          heightPx: heightPx,
          maxLength: 4000,
          lines: true,
          onSubmitted: (v) async {
            // the port search can take seconds: the field may be gone or hold newer text by then
            if (await model.quickAddSubmit(v) && context.mounted && quick.text == v) {
              quick.clear();
            }
          },
        ),
      )
    : SkinField(
        key: const ValueKey<String>('filter:map'),
        controller: typing.map,
        width: width,
        heightPx: heightPx,
        maxLength: 100,
        onChanged: typing.typeMap,
        onSubmitted: typing.submitMap,
      );

/// The Map label of Lists with its small white arrow (05 L18a, old `DropLabel`): a click opens Map and Quick add.
class MapDropLabel extends StatelessWidget {
  const MapDropLabel({super.key, required this.model, required this.child, this.onSwitch, this.arrowDy = 0});

  /// 2003 lifts its label 1 px; the arrow keeps the old place (measured against the old picture).
  final double arrowDy;

  final ServersModel model;

  /// The label text as the skin draws it (16 px high, baseline 12).
  final Widget Function(String text) child;

  /// Called when the choice changes (the field's text goes).
  final VoidCallback? onSwitch;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final qa = model.quickAdd;
    void pick(bool on) {
      if (on != model.quickAdd) {
        onSwitch?.call();
        model.setQuickAdd(on);
      }
    }

    return Builder(
      builder: (context) => Interactive(
        key: const ValueKey<String>('filter:maplabel'),
        cursor: SystemMouseCursors.click,
        onTap: () {
          final box = context.findRenderObject() as RenderBox?;
          final at = box == null ? Offset.zero : box.localToGlobal(Offset(0, box.size.height + 2));
          showMenuAt(
            context,
            at,
            <MenuEntry>[
              MenuEntry('Map', key: const ValueKey<String>('maplabel:map'), checked: !model.quickAdd, onTap: () => pick(false)),
              MenuEntry('Quick add', key: const ValueKey<String>('maplabel:quickadd'), checked: model.quickAdd, onTap: () => pick(true)),
            ],
            minWidth: 120,
            anchorRect: box == null ? null : (box.localToGlobal(Offset.zero) & box.size),
            openerToken: const ValueKey<String>('filter:maplabel'),
          );
        },
        builder: (context, s) => SizedBox(
          height: 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(child: child(qa ? 'Quick add' : 'Map')),
              const SizedBox(width: 4),
              // a down arrow 5 px wide, 3 rows, 6 px under the line's top (old app)
              Padding(
                padding: EdgeInsets.only(top: arrowDy > 0 ? arrowDy : 0, bottom: arrowDy > 0 ? 0 : 1),
                child: CustomPaint(size: const Size(5, 3), painter: DropArrow(c.role('text/white') ?? const Color(0xFFFFFFFF))),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small down arrow of a drop label: rows 5, 3, 1 px wide (old app).
class DropArrow extends CustomPainter {
  DropArrow(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    for (var i = 0; i < 3; i++) {
      canvas.drawRect(Rect.fromLTWH(i.toDouble(), i.toDouble(), 5 - 2.0 * i, 1), p);
    }
  }

  @override
  bool shouldRepaint(DropArrow old) => old.color != color;
}

/// A notice of the model right of the left buttons in gold (old app `Note`, 05 L18a); gone with the L32 time.
class ClassicNote extends StatefulWidget {
  const ClassicNote({super.key, required this.model});

  final ServersModel model;

  @override
  State<ClassicNote> createState() => _ClassicNoteState();
}

class _ClassicNoteState extends State<ClassicNote> {
  Timer? _wake;

  @override
  void initState() {
    super.initState();
    widget.model
      ..addListener(_changed)
      ..rowsTick.addListener(_changed);
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _wake?.cancel();
    widget.model
      ..removeListener(_changed)
      ..rowsTick.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final text = widget.model.note;
    _wake?.cancel();
    final left = widget.model.noteLeft;
    _wake = left == null ? null : Timer(left + const Duration(milliseconds: 1), _changed);
    if (text.isEmpty) {
      return const SizedBox();
    }
    return Padding(
      key: const ValueKey<String>('quickadd-note'),
      padding: const EdgeInsets.only(left: 16),
      child: Center(
        child: Label(text, style: t.body, color: c.role('accent/gold') ?? c.accent),
      ),
    );
  }
}

/// The footer's line of 2003 Original (05 L23, L32, L36): the parts of every skin, links underlined and clickable.
/// The count line with its links (05 L23, L36) in a pixel face; right aligned under the list, [align] elsewhere.
class FooterLineText extends StatelessWidget {
  const FooterLineText({
    super.key,
    required this.model,
    required this.style,
    required this.color,
    this.onFakes,
    this.onIgnored,
    this.retrying = '',
    this.onCancelRetry,
    this.align = TextAlign.right,
  });

  final TextAlign align;
  final ServersModel model;
  final TextStyle style;
  final Color color;
  final VoidCallback? onFakes;
  final VoidCallback? onIgnored;
  final String retrying;
  final VoidCallback? onCancelRetry;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final px = PixelFont.isPixel(style) ? PixelFont.resolve(style) : style;
    final st = px.copyWith(color: color);
    final hoverCol = color == c.text ? c.accent : c.text;
    return PixelSnap(
      align: align,
      down: PixelFont.isPixel(style) ? PixelFont.halfLead(px) : 0,
      child: Text.rich(
        TextSpan(
          style: st,
          children: <InlineSpan>[
            if (retrying.isNotEmpty) ...<InlineSpan>[
              TextSpan(text: '${tr('Auto-retry')}: $retrying '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Interactive(
                  key: const ValueKey<String>('retry-cancel'),
                  cursor: SystemMouseCursors.click,
                  onTap: onCancelRetry,
                  builder: (context, s) {
                    final col = s == Pointer.rest ? color : hoverCol;
                    return Text(tr('Cancel'), style: st.copyWith(color: col, decoration: TextDecoration.underline, decorationColor: col));
                  },
                ),
              ),
              const TextSpan(text: '   '),
            ],
            for (final (text, link) in footerParts(model, withNote: false))
              if (link == null)
                TextSpan(text: text)
              else
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: Interactive(
                    key: ValueKey<String>(link == FooterLink.fakes ? 'fake-link' : 'ignored-link'),
                    cursor: SystemMouseCursors.click,
                    onTap: link == FooterLink.fakes ? onFakes : onIgnored,
                    builder: (context, s) {
                      final col = s == Pointer.rest ? color : hoverCol;
                      return Text(text, style: st.copyWith(color: col, decoration: TextDecoration.underline, decorationColor: col));
                    },
                  ),
                ),
          ],
        ),
        key: const ValueKey<String>('count-line'),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
      ),
    );
  }
}
