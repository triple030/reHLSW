import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show desktopAppDownloadUrl, openDesktopApp;
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import 'bottom_parts.dart' show FooterBuilder, footerParts;
import 'details_band.dart' show DetailsController;
import 'filter_typing.dart';
import 'mobile_details_sheet.dart';
import 'mobile_filter_sheet.dart';
import 'mobile_game_picker.dart'
    show CompactFilterGlyph, CompactIconButton, CompactMoreDots, MobileBottomNavTab, MobileGamePickerSheet, compactMutedInk, selectionInk;
import 'mobile_server_list.dart';

/// Responsive mobile (< 680px) Web Lite shell styled with the active [RehlswTheme].
class MobileServersShell extends StatefulWidget {
  const MobileServersShell({
    super.key,
    required this.model,
    required this.ui,
    required this.detailsController,
    required this.empty,
    required this.emptyOf,
    required this.onConnect,
    required this.onRefreshAll,
    required this.onStopRefresh,
    required this.onSources,
    required this.onAddServer,
    required this.onExportList,
    required this.onGames,
    required this.onSettings,
    required this.onAbout,
    required this.onCopyAddress,
    required this.onCopyLink,
    required this.onAddedToList,
    required this.onDetailsOpenChanged,
    this.onListMenu,
    this.hasGames = false,
  });

  final ServersModel model;
  final UiSettings ui;
  final DetailsController detailsController;
  final String empty;
  final String Function() emptyOf;
  final ValueChanged<ListRow> onConnect;
  final VoidCallback? onRefreshAll;
  final VoidCallback? onStopRefresh;
  final VoidCallback onSources;
  final VoidCallback onAddServer;
  final VoidCallback onExportList;
  final VoidCallback onGames;
  final VoidCallback onSettings;
  final VoidCallback onAbout;
  final ValueChanged<ListRow> onCopyAddress;
  final ValueChanged<ListRow> onCopyLink;
  final void Function(String list, List<ListRow> rows) onAddedToList;
  final ValueChanged<bool> onDetailsOpenChanged;
  final void Function(String list, Offset at)? onListMenu;
  final bool hasGames;

  @override
  State<MobileServersShell> createState() => _MobileServersShellState();
}

class _MobileServersShellState extends State<MobileServersShell> {
  late final FilterTyping _typing = FilterTyping(widget.model);
  final GlobalKey _moreKey = GlobalKey();
  final GlobalKey _sortKey = GlobalKey();
  final GlobalKey _listMenuKey = GlobalKey();
  final GlobalKey _listOptionsKey = GlobalKey();

  bool _pickerOpen = false;
  bool _filtersOpen = false;
  String? _detailsKey;
  ListRow? _detailsSnapshot;

  static const List<(String, String)> _sortChoices = <(String, String)>[
    ('players', 'Players'),
    ('servers', 'Name'),
    ('map', 'Map'),
    ('country', 'Country'),
  ];

  @override
  void dispose() {
    if (_detailsKey != null) {
      widget.onDetailsOpenChanged(false);
    }
    _typing.flush();
    _typing.dispose();
    super.dispose();
  }

  ListRow? _resolvedDetailsRow(ServersModel md) {
    final key = _detailsKey;
    if (key == null) {
      return null;
    }
    final sel = md.selected;
    if (sel != null && sel.key == key) {
      _detailsSnapshot = sel;
      return sel;
    }
    for (final row in md.view) {
      if (row.key == key) {
        _detailsSnapshot = row;
        return row;
      }
    }
    return _detailsSnapshot;
  }

  void _openDetails(ListRow row) {
    widget.model.select(row);
    setState(() {
      _detailsKey = row.key;
      _detailsSnapshot = row;
    });
    widget.onDetailsOpenChanged(true);
  }

  void _closeDetails() {
    if (_detailsKey != null) {
      setState(() {
        _detailsKey = null;
        _detailsSnapshot = null;
      });
      widget.onDetailsOpenChanged(false);
    }
  }

  void _openFilters() {
    _typing.flush();
    setState(() => _filtersOpen = true);
  }

  void _openListOptions() {
    final onListMenu = widget.onListMenu;
    final box = _listOptionsKey.currentContext?.findRenderObject() as RenderBox?;
    if (onListMenu == null || box == null) {
      return;
    }
    onListMenu(widget.model.lists.current, box.localToGlobal(Offset(box.size.width, box.size.height + 2)));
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
          key: const ValueKey<String>('mobile-menu:sources'),
          enabled: widget.model.game.isNotEmpty,
          onTap: widget.onSources,
        ),
        MenuEntry('Add a server', key: const ValueKey<String>('mobile-menu:add-server'), onTap: widget.onAddServer),
        MenuEntry(
          'Export list...',
          key: const ValueKey<String>('mobile-menu:export'),
          enabled: widget.model.view.isNotEmpty,
          onTap: widget.onExportList,
        ),
        const MenuEntry.separator(),
        MenuEntry('Games', key: const ValueKey<String>('mobile-menu:games'), dim: !widget.hasGames, onTap: widget.onGames),
        MenuEntry('Download', key: const ValueKey<String>('mobile-menu:download'), onTap: () => openDesktopApp(desktopAppDownloadUrl)),
        MenuEntry('About reHLSW', key: const ValueKey<String>('mobile-menu:about'), onTap: widget.onAbout),
      ],
      minWidth: 190,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: _moreKey,
    );
  }

  void _openSortMenu() {
    final box = _sortKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    final cur = widget.model.sortColumn;
    showMenuAt(
      context,
      box.localToGlobal(Offset(box.size.width, box.size.height + 2)),
      <MenuEntry>[
        for (final (col, label) in _sortChoices)
          MenuEntry(
            label,
            key: ValueKey<String>('mobile-sort:$col'),
            checked: cur == col,
            selected: cur == col,
            onTap: () => widget.model.sortBy(col),
          ),
      ],
      minWidth: 150,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: _sortKey,
    );
  }

  void _openListMenu() {
    final box = _listMenuKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    final md = widget.model;
    showMenuAt(
      context,
      box.localToGlobal(Offset(0, box.size.height + 2)),
      <MenuEntry>[
        for (final name in md.listNames)
          MenuEntry(name, raw: true, checked: name == md.lists.current, selected: name == md.lists.current, onTap: () => md.useList(name)),
        const MenuEntry.separator(),
        MenuEntry(
          'New list...',
          onTap: () {
            final created = md.newList();
            if (created != null) {
              md.useList(created);
            }
          },
        ),
      ],
      minWidth: 180,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: _listMenuKey,
    );
  }

  String _sortLabel(String col) {
    for (final (id, label) in _sortChoices) {
      if (id == col) {
        return label;
      }
    }
    return 'Players';
  }

  Widget _buildSearchBar(RehlswColors c, RehlswTextStyles t, ServersModel md) => Container(
    height: 40,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: c.sidebar,
      border: Border(bottom: BorderSide(color: c.separator)),
    ),
    child: Row(
      children: <Widget>[
        Expanded(
          child: Stack(
            alignment: Alignment.centerRight,
            children: <Widget>[
              SkinField(
                key: const ValueKey<String>('mobile:search'),
                controller: _typing.name,
                placeholder: 'Find',
                heightPx: 32,
                maxLength: 100,
                onChanged: _typing.typeName,
                onSubmitted: _typing.submitName,
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _typing.name,
                builder: (context, val, _) => val.text.isEmpty
                    ? const SizedBox.shrink()
                    : Interactive(
                        key: const ValueKey<String>('mobile:search-clear'),
                        onTap: () {
                          _typing.name.clear();
                          _typing.submitName('');
                        },
                        builder: (context, s) => SizedBox(
                          width: 32,
                          height: 32,
                          child: Center(
                            child: CaptionGlyphView(
                              CaptionGlyph.close,
                              color: s == Pointer.rest ? c.textMuted : c.text,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Interactive(
          key: _sortKey,
          onTap: _openSortMenu,
          builder: (context, s) => _sortBox(
            c,
            s,
            padH: 8,
            child: Label(
              _sortLabel(md.sortColumn),
              style: t.secondary,
              color: s == Pointer.pressed ? selectionInk(c) : c.onSecondary,
            ),
          ),
        ),
        const SizedBox(width: 2),
        Interactive(
          key: const ValueKey<String>('mobile:sort-dir'),
          onTap: () => md.sortBy(md.sortColumn),
          builder: (context, s) => _sortBox(
            c,
            s,
            width: 32,
            child: SkinIcon(
              md.sortAsc ? RehlswIcon.chevronUp : RehlswIcon.chevronDown,
              size: 12,
              color: s == Pointer.pressed ? selectionInk(c) : c.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _sortBox(RehlswColors c, Pointer s, {double? width, double padH = 0, required Widget child}) => Container(
    width: width,
    height: 32,
    padding: padH > 0 ? EdgeInsets.symmetric(horizontal: padH) : null,
    alignment: Alignment.center,
    decoration: c.themedBox(
      color: s == Pointer.pressed ? c.selection : (s == Pointer.hover ? c.hover : c.secondaryButton),
      radius: c.hasSharpCorners ? 0 : 4,
      borderColor: c.controlBorder,
      raised: s != Pointer.pressed,
    ),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    final busy = md.scanning;
    final hasGame = md.game.isNotEmpty;
    final gameTitle = hasGame
        ? md.gameLabel(md.game)
        : (md.tab == ServersTab.internet ? tr('Choose game') : tr('All games'));
    final detailsRow = _resolvedDetailsRow(md);

    return ColoredBox(
      key: const ValueKey<String>('mobile-shell'),
      color: c.content,
      child: Stack(
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                key: const ValueKey<String>('mobile:topbar'),
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: c.frame,
                  border: Border(bottom: BorderSide(color: c.separator)),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Interactive(
                        key: const ValueKey<String>('mobile:game-button'),
                        onTap: () => setState(() => _pickerOpen = true),
                        builder: (context, s) {
                          final pressed = s == Pointer.pressed;
                          final ink = selectionInk(c);
                          return Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: c.themedBox(
                              color: pressed ? c.selection : (s == Pointer.hover ? c.hover : c.input),
                              radius: c.hasSharpCorners ? 0 : 4,
                              borderColor: c.inputBorder,
                              raised: false,
                            ),
                            child: Row(
                              children: <Widget>[
                                if (hasGame)
                                  GameIcon(md.iconOf(md.game))
                                else
                                  SkinIcon(
                                    md.tab == ServersTab.internet ? RehlswIcon.search : RehlswIcon.globe,
                                    color: pressed ? ink : c.textSecondary,
                                  ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Label(
                                    gameTitle,
                                    style: t.bodyBold,
                                    color: pressed ? ink : (hasGame ? c.text : c.textSecondary),
                                    ellipsis: true,
                                    raw: true,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                SkinIcon(RehlswIcon.chevronDown, color: pressed ? ink : c.textSecondary),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    CompactIconButton(
                      key: const ValueKey<String>('mobile:refresh'),
                      tip: busy ? 'Stop refresh' : 'Refresh all',
                      onTap: busy ? widget.onStopRefresh : widget.onRefreshAll,
                      iconBuilder: (fg, _) => SkinIcon(busy ? RehlswIcon.stop : RehlswIcon.refreshAll, color: fg),
                    ),
                    CompactIconButton(
                      key: const ValueKey<String>('mobile:filters'),
                      tip: 'Filters',
                      dot: md.filtersNarrowing,
                      onTap: _openFilters,
                      iconBuilder: (fg, onSel) => CustomPaint(
                        size: const Size.square(16),
                        painter: CompactFilterGlyph(!onSel && md.filtersNarrowing ? c.indicator : fg),
                      ),
                    ),
                    CompactIconButton(
                      key: _moreKey,
                      tip: 'View',
                      onTap: _openMoreMenu,
                      iconBuilder: (fg, _) => CustomPaint(size: const Size.square(16), painter: CompactMoreDots(fg)),
                    ),
                  ],
                ),
              ),
              _buildSearchBar(c, t, md),
              if (md.tab == ServersTab.lists)
                Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: c.sidebar,
                    border: Border(bottom: BorderSide(color: c.separator)),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Interactive(
                          key: _listMenuKey,
                          onTap: _openListMenu,
                          builder: (context, s) => Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: c.themedBox(
                              color: s == Pointer.hover ? c.hover : c.input,
                              radius: c.hasSharpCorners ? 0 : 4,
                              borderColor: c.inputBorder,
                              raised: false,
                            ),
                            child: Row(
                              children: <Widget>[
                                SkinIcon(RehlswIcon.list, color: c.textSecondary),
                                const SizedBox(width: 6),
                                Expanded(child: Label(md.lists.current, style: t.body, color: c.text, ellipsis: true, raw: true)),
                                SkinIcon(RehlswIcon.chevronDown, color: c.textSecondary),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SkinButton(
                        key: const ValueKey<String>('mobile:lists-add'),
                        label: 'Add',
                        icon: RehlswIcon.add,
                        heightPx: 32,
                        onTap: widget.onAddServer,
                      ),
                      if (widget.onListMenu != null) ...<Widget>[
                        const SizedBox(width: 4),
                        KeyedSubtree(
                          key: _listOptionsKey,
                          child: CompactIconButton(
                            key: const ValueKey<String>('mobile:lists-options'),
                            size: 32,
                            tip: 'Lists',
                            onTap: _openListOptions,
                            iconBuilder: (fg, _) => CustomPaint(size: const Size.square(16), painter: CompactMoreDots(fg)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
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
                    key: const ValueKey<String>('mobile:scan-progress'),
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
                child: MobileServerList(
                  model: md,
                  onTapRow: _openDetails,
                  onChooseGame: () => setState(() => _pickerOpen = true),
                  empty: widget.empty,
                  emptyOf: widget.emptyOf,
                ),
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
              Container(
                key: const ValueKey<String>('mobile:bottom-nav'),
                height: 48,
                decoration: BoxDecoration(color: c.frame, border: Border(top: BorderSide(color: c.separator))),
                child: Row(
                  children: <Widget>[
                    MobileBottomNavTab(
                      key: const ValueKey<String>('mobile-nav:Internet'),
                      label: 'Internet',
                      icon: RehlswIcon.globe,
                      active: md.tab == ServersTab.internet,
                      onTap: () => md.setTab(ServersTab.internet),
                    ),
                    MobileBottomNavTab(
                      key: const ValueKey<String>('mobile-nav:Lists'),
                      label: 'Lists',
                      icon: RehlswIcon.list,
                      active: md.tab == ServersTab.lists,
                      onTap: () => md.setTab(ServersTab.lists),
                    ),
                    MobileBottomNavTab(
                      key: const ValueKey<String>('mobile-nav:History'),
                      label: 'History',
                      icon: RehlswIcon.clock,
                      active: md.tab == ServersTab.history,
                      onTap: () => md.setTab(ServersTab.history),
                    ),
                    MobileBottomNavTab(
                      key: const ValueKey<String>('mobile-nav:Settings'),
                      label: 'Settings',
                      icon: RehlswIcon.settings,
                      active: false,
                      onTap: widget.onSettings,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_pickerOpen)
            MobileGamePickerSheet(
              model: md,
              onPick: (g) {
                setState(() => _pickerOpen = false);
                g.isEmpty ? md.chooseGame('') : md.pickGame(g);
              },
              onClose: () => setState(() => _pickerOpen = false),
            ),
          if (_filtersOpen) MobileFilterSheet(model: md, onClose: () => setState(() => _filtersOpen = false)),
          if (detailsRow != null)
            MobileDetailsSheet(
              row: detailsRow,
              model: md,
              controller: widget.detailsController,
              onClose: _closeDetails,
              onConnect: widget.onConnect,
              onCopyAddress: widget.onCopyAddress,
              onCopyLink: widget.onCopyLink,
              onAddedToList: widget.onAddedToList,
            ),
        ],
      ),
    );
  }
}
