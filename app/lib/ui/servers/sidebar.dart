import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior, GestureBinding, PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show countPill;

import '../../core/host_caps.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/dialog_window.dart' show ReportSize;
import '../window/native_popup.dart';
import 'country_flag.dart';

/// Sidebar: Games, Recent (Lists on the Lists tab); every group folds. Width from the splitter.
class ServersSidebar extends StatefulWidget {
  const ServersSidebar({
    super.key,
    required this.width,
    required this.model,
    required this.ui,
    this.freeGames = const <String>{},
    this.installed,
    this.onListMenu,
    this.onGameMenu,
    this.pickerKey,
    this.onPickerMenu,
    this.onRecent,
    this.onRecentJoin,
    this.designSample = false,
  });

  /// True only in visual design compares (`--design-sample`).
  final bool designSample;

  /// A Recent server was clicked (the model shows it in History): the window opens its details.
  final VoidCallback? onRecent;

  /// A Recent server was double-clicked: join that server directly.
  final ValueChanged<ListRow>? onRecentJoin;

  /// Right click on a game of the picker: the game menu without Remove from list.
  final void Function(String game, Offset at)? onPickerMenu;

  /// The game picker (check runs open it).
  final GlobalKey<GamePickerState>? pickerKey;

  /// Right click on a game (05 L28 game menu with Pin / Unpin and Remove from list): the game and the global position.
  final void Function(String game, Offset at)? onGameMenu;

  final double width;
  final ServersModel model;
  final UiSettings ui;

  /// Games (by name) with a free client (L29 " free").
  final Set<String> freeGames;

  /// Installed games; a game neither installed nor free is dim (L29). Null: not known, nothing dim.
  final Set<String>? installed;

  /// Right click on a list (Lists tab): the list and the global position.
  final void Function(String list, Offset at)? onListMenu;

  @override
  State<ServersSidebar> createState() => ServersSidebarState();
}

class ServersSidebarState extends State<ServersSidebar> {
  /// Check runs (`--show=sidebar-sections`): the sections menu at [at] (global; 05 L30c).
  void openSectionsMenu(Offset at) => _sectionsMenu(at);

  /// The list as shown when a star changed under the mouse (L28: a row never moves while the mouse is over it); the real
  /// order comes back when the mouse leaves the Servers list.
  List<String>? _frozen;

  void _star(String g, List<String> shown) {
    _frozen ??= List<String>.of(shown);
    _m.togglePin(g);
  }

  // Dragging a pinned row (L28): the game, the pointer's offset in the pinned block, the grab point inside the row.
  String? _dragGame;
  double _dragY = 0, _grabY = 0;

  /// [_dragY] before its limits: past an end of the block the row waits there until the pointer is back.
  double _dragRaw = 0;

  int _insertAt(int count, double rowH) => ((_dragY - _grabY + rowH / 2) / rowH).floor().clamp(0, count);

  ServersModel get _m => widget.model;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final rows = <Widget>[];
    if (_m.tab == ServersTab.lists) {
      rows.addAll(
        _group(context, 'Lists', <Widget>[
          for (final name in _m.listNames)
            _row(
              context,
              key: ValueKey<String>('list:$name'),
              selected: name == _m.lists.current,
              onTap: () => _m.useList(name),
              onSecondary: (at) => widget.onListMenu?.call(name, at),
              icon: SkinIcon(RehlswIcon.list, color: c.textSecondary),
              main: Label(name, style: t.list, color: c.text, ellipsis: true, raw: true),
              trailing: Badge('${_m.lists.entries(name).length}', selected: name == _m.lists.current),
            ),
          _row(
            context,
            key: const ValueKey<String>('list:new'),
            onTap: () => _m.newList(),
            icon: SkinIcon(RehlswIcon.add, color: c.textMuted),
            main: Label('New list', style: t.list, color: c.textMuted, ellipsis: true),
          ),
        ]),
      );
      // 05 L24: All games and the games of the open list's entries
      rows.addAll(
        _group(context, 'Games', <Widget>[
          _allGamesRow(context),
          for (final g in _m.listGames) _lanGameRow(context, g),
        ]),
      );
    } else {
      // L28: the Servers list: pinned games in their own order (dragged), then the recent ones; empty
      // by default (only the heading)
      // 05 L24: on Lan and History only All games and the games of the rows; no picker, pins or recent
      final lanTab = _m.tab == ServersTab.lan;
      final rowGames = lanTab || _m.tab == ServersTab.history;
      final games = rowGames ? const <String>[] : (_frozen ?? _m.sidebarGames);
      final pinnedCount = games.where(_m.isPinned).length;
      final rowH = m.rowSidebar;
      // 05 L28a: the children of an open pinned game stand under it; not while a row is dragged (the rows keep one height)
      final pinnedRows = <Widget>[
        for (final g in games.take(pinnedCount)) ...<Widget>[
          _gameRow(context, g, shown: games, pinnedCount: pinnedCount),
          if (_dragGame == null && _m.isOpen(g)) ..._subRows(context, g, depth: 1),
        ],
      ];
      final group = _group(context, 'Server lists', <Widget>[
        // the game picker (05 L28): a pick enters the list below
        if (!rowGames) GamePicker(key: widget.pickerKey, model: _m, onGameMenu: widget.onPickerMenu),
        // on Lan every game is searched; All games shows them all, a game below only filters the rows
        if (rowGames) ...<Widget>[
          _allGamesRow(context),
          for (final g in lanTab ? _m.lanGames : _m.listGames) _lanGameRow(context, g),
        ],
        if (pinnedCount > 0)
          SizedBox(
            height: _dragGame == null ? null : pinnedCount * rowH,
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: pinnedRows),
                if (_dragGame != null) ...<Widget>[
                  // the insert line (2 px indicator) and the dragged row floating on the menu colour
                  Positioned(
                    key: const ValueKey<String>('pin-insert'),
                    left: m.spaceRowInset,
                    right: m.spaceRowInset,
                    top: _insertAt(pinnedCount, rowH) * rowH - 1,
                    height: 2,
                    child: ColoredBox(color: c.indicator),
                  ),
                  Positioned(
                    left: m.spaceRowInset,
                    right: m.spaceRowInset,
                    top: _dragY - _grabY,
                    height: rowH,
                    child: IgnorePointer(
                      child: Container(
                        key: const ValueKey<String>('pin-float'),
                        decoration: BoxDecoration(
                          color: c.menu,
                          borderRadius: BorderRadius.circular(m.radiusRow),
                          boxShadow: menuShadows(c),
                        ),
                        padding: EdgeInsets.only(left: m.px(5), right: m.px(4)),
                        child: Row(
                          children: <Widget>[
                            GameIcon(_m.iconOf(_dragGame!)),
                            SizedBox(width: m.px(5)),
                            Expanded(
                              child: Label(_dragGame!, style: t.list, color: c.text, ellipsis: true),
                            ),
                            SkinIcon(RehlswIcon.star, color: c.textSecondary),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        for (final g in games.skip(pinnedCount)) _gameRow(context, g, shown: games, pinnedCount: pinnedCount),
      ]);
      rows.add(
        MouseRegion(
          onExit: (_) {
            if (_frozen != null) {
              setState(() => _frozen = null);
            }
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: group),
        ),
      );
    }
    // Recent on every tab
    // 05 L30: no joins, no Recent section
    final recent = _m.recent;
    if (recent.isNotEmpty) {
      rows.addAll(
        _group(context, 'Recent', <Widget>[
          for (final (i, r) in recent.indexed)
            _row(
              context,
              key: ValueKey<String>('recent:$i'),
              icon: SkinIcon(RehlswIcon.clock, color: c.textSecondary),
              main: Label(r.$1, style: t.list, color: c.text, ellipsis: true, raw: true),
              sub: r.$2,
              // 05 L22a: out of the history
              onSecondary: (at) => showMenuAt(context, at, <MenuEntry>[
                MenuEntry('Remove server', key: const ValueKey<String>('recent-menu:remove'), onTap: () => _m.removeRecent(i)),
                MenuEntry('Remove all', key: const ValueKey<String>('recent-menu:remove-all'), onTap: _m.clearRecent),
              ]),
              onTap: () {
                _m.openRecent(i);
                widget.onRecent?.call();
              },
              // a second click within the double click time joins (design rules: Interactive, never the wall clock)
              onDouble: () {
                final row = _m.recentRow(i);
                if (row != null) {
                  widget.onRecentJoin?.call(row);
                }
              },
            ),
        ]),
      );
    }
    return Container(
      width: widget.width,
      color: c.sidebar,
      child: ClipRect(
        child: ScrollLane(
          builder: (context, ctl) => CustomScrollView(
            controller: ctl,
            physics: const ClampingScrollPhysics(),
            slivers: <Widget>[
              SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows)),
              // 05 L30c: the empty part under the sections opens the sections menu
              SliverFillRemaining(
                hasScrollBody: false,
                child: GestureDetector(
                  key: const ValueKey<String>('sidebar-empty'),
                  behavior: HitTestBehavior.opaque,
                  onSecondaryTapUp: (d) => _sectionsMenu(d.globalPosition),
                  child: const SizedBox(height: 24),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The sections menu (05 L30c, design rehlsw `window-extra-sidebar-sections`).
  void _sectionsMenu(Offset at) {
    final hidden = widget.ui.hiddenSections;
    showMenuAt(context, at, <MenuEntry>[
      for (final s in const <String>['Server lists', 'Recent'])
        MenuEntry(s, checked: !hidden.contains(s), onTap: () => widget.ui.setSectionShown(s, hidden.contains(s))),
      const MenuEntry.separator(),
      MenuEntry('Show all', onTap: widget.ui.showAllSections),
    ]);
  }

  /// A folding section.
  List<Widget> _group(BuildContext context, String title, List<Widget> rows) {
    // 05 L30c: a section hidden by the sidebar menu ("Games" on Lists is the game part; the named lists stay)
    if (title != 'Lists' && widget.ui.hiddenSections.contains(title == 'Games' ? 'Server lists' : title)) {
      return const <Widget>[];
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final open = !widget.ui.closedSections.contains(title);
    return <Widget>[
      Interactive(
        key: ValueKey<String>('group:$title'),
        onTap: () => widget.ui.toggleSection(title),
        builder: (context, s) => Padding(
          padding: EdgeInsets.only(left: m.px(9), right: m.px(8), top: m.px(11), bottom: m.px(2)),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Label(title, style: t.body, color: s == Pointer.rest ? c.textSecondary : c.text),
              ),
              SkinIcon(open ? RehlswIcon.chevronUp : RehlswIcon.chevronDown, color: c.textSecondary),
            ],
          ),
        ),
      ),
      if (open) ...rows,
    ];
  }

  /// "All games" on Lan, Lists and History (05 L24): every row of the tab, with their count.
  Widget _allGamesRow(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final n = _m.tab == ServersTab.lan ? _m.lanCount : _m.entryCount;
    return _row(
      context,
      key: const ValueKey<String>('game:all'),
      selected: _m.game.isEmpty,
      onTap: () => _m.chooseGame(''),
      icon: SkinIcon(RehlswIcon.globe, color: c.textSecondary),
      main: Label('All games', style: t.list, color: c.text, ellipsis: true),
      trailing: n == 0 ? null : Badge(countPill(n, 0)!, selected: _m.game.isEmpty),
    );
  }

  /// A game of the tab's rows (05 L24: LAN search, list or history entries): icon, name, count; no star; the game
  /// menu without Remove from list.
  Widget _lanGameRow(BuildContext context, String g) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final sel = _m.game == g;
    final count = _m.countOf(g);
    final real = _m.realName(g);
    return _row(
      context,
      key: ValueKey<String>('game:$g'),
      selected: sel,
      onTap: () => _m.chooseGame(g),
      onSecondary: widget.onPickerMenu == null ? null : (at) => widget.onPickerMenu!(g, at),
      icon: GameIcon(_m.iconOf(g)),
      main: Label(
        g,
        style: t.list,
        color: widget.installed != null && !widget.installed!.contains(real) && !widget.freeGames.contains(real) ? c.textSecondary : c.text,
        ellipsis: true,
      ),
      trailing: count == null ? null : Badge(count, selected: sel),
    );
  }

  Widget _gameRow(BuildContext context, String g, {required List<String> shown, required int pinnedCount}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final sel = _m.tab != ServersTab.lists && _m.game == g;
    final count = _m.countOf(g);
    final pin = _m.isPinned(g);
    final rowH = m.rowSidebar;
    final at = shown.indexOf(g);
    // 05 L28a: child entries (mods or WARDOGS tiers/regions) shown under the game while open
    final children = _m.childrenOf(g);
    final open = children.isNotEmpty && _m.isOpen(g);
    final row = _row(
      context,
      key: ValueKey<String>('game:$g'),
      selected: sel,
      onTap: () {
        _m.chooseGame(g);
        _m.openOnly(g);
      },
      onSecondary: widget.onGameMenu == null ? null : (at) => widget.onGameMenu!(g, at),
      fold: children.isEmpty ? null : (open, () => _m.toggleOpen(g)),
      icon: GameIcon(_m.iconOf(g)),
      main: Label(
        g,
        style: t.list,
        color: widget.installed != null && !widget.installed!.contains(_m.realName(g)) && !widget.freeGames.contains(_m.realName(g))
            ? c.textSecondary
            : c.text,
        ellipsis: true,
      ),
      sub: widget.freeGames.contains(_m.realName(g)) ? 'free' : null,
      // L28: the star place before the count is always kept (names never shift): a pinned game shows its filled star, a
      // recent one a hollow star on hover; a click pins or unpins
      trailingFor: (hover) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 16,
            height: 16,
            child: pin || hover
                ? Interactive(
                    key: ValueKey<String>('star:$g'),
                    onTap: () => _star(g, shown),
                    builder: (context, s) =>
                        // a kit skin: a pinned star in the skin's star colour, white on the selection (design window-01)
                        SkinIcon(
                          pin ? RehlswIcon.star : RehlswIcon.starOutline,
                          color: s == Pointer.rest ? (c.kit != null && pin && !sel ? c.star : c.textSecondary) : c.text,
                        ),
                  )
                : null,
          ),
          SizedBox(width: m.px(4)),
          if (count != null) Badge(count, selected: sel),
        ],
      ),
    );
    if (!pin || at < 0 || at >= pinnedCount) {
      return open ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[row, ..._subRows(context, g, depth: 1)]) : row;
    }
    // a pinned row moves by dragging; its slot stays dim while it floats
    return GestureDetector(
      // the drag stays with its row while the rows of open games above it go
      key: ValueKey<String>('pin:$g'),
      // the grab point is where the button went down
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: (d) => setState(() {
        // the drop counts places in the real order
        _frozen = null;
        _dragGame = g;
        _grabY = d.localPosition.dy;
        _dragY = _dragRaw = _m.sidebarGames.indexOf(g) * rowH + _grabY;
      }),
      onVerticalDragUpdate: (d) => setState(() {
        _dragRaw += d.delta.dy;
        _dragY = _dragRaw.clamp(0.0, pinnedCount * rowH);
      }),
      onVerticalDragEnd: (_) {
        final to = _insertAt(pinnedCount, rowH);
        setState(() => _dragGame = null);
        _m.movePinned(g, to > at ? to - 1 : to);
      },
      onVerticalDragCancel: () => setState(() => _dragGame = null),
      child: Opacity(opacity: _dragGame == g ? 0.35 : 1, child: row),
    );
  }

  /// Child rows under an open sidebar node (05 L28a): depth 1 = 14 px indent, depth 2 = 28 px indent.
  List<Widget> _subRows(BuildContext context, String parent, {required int depth}) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final children = _m.childrenOf(parent);
    if (children.isEmpty) {
      return const <Widget>[];
    }
    final out = <Widget>[];
    for (final entry in children) {
      final sel = _m.tab != ServersTab.lists && _m.game == entry;
      final count = _m.countOf(entry);
      final rootGame = _m.realName(entry);
      final grandChildren = _m.childrenOf(entry);
      final open = grandChildren.isNotEmpty && _m.isOpen(entry);
      final flagCode = _m.wardogsRegionFlagOf(entry);
      out.add(
        _row(
          context,
          key: ValueKey<String>('game:$entry'),
          selected: sel,
          indent: 14.0 * depth,
          fold: grandChildren.isEmpty ? null : (open, () => _m.toggleOpen(entry)),
          onTap: () {
            _m.chooseGame(entry);
            _m.openOnly(entry);
          },
          onSecondary: widget.onGameMenu == null ? null : (at) => widget.onGameMenu!(rootGame, at),
          icon: flagCode.isNotEmpty
              ? Center(child: CountryFlag(code: flagCode, width: 15, height: 10))
              : GameIcon(_m.iconOf(entry)),
          main: Label(_m.modName(entry), style: t.list, color: c.text, ellipsis: true),
          trailing: count == null ? null : Badge(count, selected: sel),
        ),
      );
      if (open) {
        out.addAll(_subRows(context, entry, depth: depth + 1));
      }
    }
    return out;
  }

  Widget _row(
    BuildContext context, {
    Key? key,
    double indent = 0,
    (bool, VoidCallback)? fold,
    required Widget icon,
    required Widget main,
    String? sub,
    Widget? trailing,
    Widget Function(bool hover)? trailingFor,
    bool selected = false,
    VoidCallback? onTap,
    VoidCallback? onDouble,
    void Function(Offset at)? onSecondary,
  }) {
    final c0 = RehlswTheme.of(context);
    final kit = c0.kit;
    // a kit skin: the source row (ListRow Source) with white text, full width (13 S92)
    final c = strongSelection(c0) && selected ? onStrongSelection(c0) : c0;
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    Widget row = Interactive(
      key: key,
      onTap: onTap,
      onDoubleTap: onDouble,
      builder: (context, s) => sidebarRowBox(
        context,
        kit: kit,
        colors: c,
        selected: selected,
        hover: s != Pointer.rest && onTap != null,
        child: Row(
          children: <Widget>[
            if (indent > 0) SizedBox(width: indent),
            SizedBox(
              width: 16,
              child: Align(alignment: Alignment.centerLeft, child: icon),
            ),
            SizedBox(width: m.px(5)),
            // Name keeps its width; the second text takes what is left; both end with an ellipsis when cut (05 L34).
            Expanded(
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: <Widget>[
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth),
                        child: main,
                      ),
                      if (sub != null)
                        Flexible(
                          child: Padding(
                            padding: EdgeInsets.only(left: m.px(5), top: 1),
                            child: Label(sub, style: t.listSecondary, color: c.textSecondary, ellipsis: true),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // 05 L28a: opens and closes the mods under the game
            if (fold != null)
              Interactive(
                key: ValueKey<String>('fold:${(key as ValueKey<String>).value.substring(5)}'),
                onTap: fold.$2,
                builder: (context, fs) => SizedBox(
                  width: 14,
                  height: 16,
                  child: Center(
                    child: SkinIcon(fold.$1 ? RehlswIcon.chevronUp : RehlswIcon.chevronDown, color: fs == Pointer.rest ? c.textSecondary : c.text),
                  ),
                ),
              ),
            ?trailing,
            if (trailingFor != null) trailingFor(s != Pointer.rest),
          ],
        ),
      ),
    );
    if (onSecondary != null) {
      row = GestureDetector(onSecondaryTapUp: (d) => onSecondary(d.globalPosition), child: row);
    }
    return row;
  }
}

/// The game picker of the sidebar (05 L28, design sidebar-picker): a full width field with a search icon, "Choose game",
/// and a chevron; the field look only on hover or focus. It opens a popup below: a type-to-filter field, the pinned games
/// (star), a separator, all other games (installed first, then by name; not installed dim). A pick goes to the top of the
/// recent part; right click opens the game menu.
class GamePicker extends StatefulWidget {
  const GamePicker({super.key, required this.model, this.onGameMenu});

  final ServersModel model;
  final void Function(String game, Offset at)? onGameMenu;

  @override
  State<GamePicker> createState() => GamePickerState();
}

class GamePickerState extends State<GamePicker> {
  OverlayEntry? _popup;
  OverlayState? _overlay;
  OpenPopupHandle? _handle;
  bool _open = false;
  bool _openedNative = false;
  int? _nativeGen;
  double _nativeW = 280;
  double _nativeH = 420;
  bool _nativeRevealed = false;
  bool _nativeRevealPending = false;
  bool _nativeFlippedAbove = false;
  Rect _nativeAnchor = Rect.zero;
  final ValueNotifier<double> _nativeMaxH = ValueNotifier<double>(420);

  @override
  void dispose() {
    _close(disposing: true);
    _nativeMaxH.dispose();
    super.dispose();
  }

  void _close({bool fromNativeDismiss = false, bool dismissedOutside = false, bool disposing = false}) {
    final e = _popup;
    final o = _overlay;
    final wasOpen = _open || e != null;
    final wasNative = _openedNative;
    final gen = _nativeGen;
    _popup = null;
    _overlay = null;
    _open = false;
    _openedNative = false;
    _nativeGen = null;
    _nativeRevealed = false;
    _nativeRevealPending = false;
    _handle?.forget(dismissedOutside: dismissedOutside);
    _handle = null;
    if (e != null && o != null && o.mounted) {
      e.remove();
      e.dispose();
    }
    if (wasNative && !fromNativeDismiss) {
      unawaited(NativePopup.instance.hide(0, generation: gen));
    }
    if (!disposing && wasOpen && mounted) {
      setState(() {});
    }
  }

  void _onNativeSize(Size measured, int gen) {
    if (!mounted || !_open || _nativeGen != gen) {
      return;
    }
    final h = measured.height.ceilToDouble();
    if (h <= 0) {
      return;
    }
    if (!_nativeRevealed) {
      if (_nativeRevealPending) {
        return;
      }
      _nativeRevealPending = true;
      if ((h - _nativeH).abs() > 1) {
        _nativeH = h;
        unawaited(_resizeAndRevealNative(_nativeW, h, gen));
      } else {
        _scheduleRevealNative(gen);
      }
      return;
    }
    if ((h - _nativeH).abs() > 1) {
      _nativeH = h;
      unawaited(_resizeNative(_nativeW, h, gen));
    }
  }

  Future<void> _resizeNative(double w, double h, int gen) async {
    final res = await NativePopup.instance.resize(0, width: w, height: h, generation: gen);
    if (!mounted || !_open || _nativeGen != gen || res == null) {
      return;
    }
    _nativeFlippedAbove = res.flippedAbove;
    if (res.maxHeight > 0 && res.maxHeight < h - 1 && (res.maxHeight - _nativeMaxH.value).abs() > 1) {
      _nativeMaxH.value = res.maxHeight;
    }
  }

  Future<void> _resizeAndRevealNative(double w, double h, int gen) async {
    await _resizeNative(w, h, gen);
    if (!mounted || !_open || _nativeGen != gen) {
      return;
    }
    _scheduleRevealNative(gen);
  }

  void _scheduleRevealNative(int gen) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_open || _nativeGen != gen || _nativeRevealed) {
        return;
      }
      _nativeRevealed = true;
      unawaited(NativePopup.instance.reveal(0, generation: gen));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Opens the popup under the field (check runs too: [filter] typed in).
  void open({String filter = ''}) {
    if (_open || _popup != null) {
      return;
    }
    if (OpenPopups.consumeToggleGuard(this)) {
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    if (!PopupOverlayScope.isPresent(context) && NativePopup.instance.supported) {
      _openNative(box, filter: filter);
      return;
    }
    _openOverlay(box, filter: filter);
  }

  void _openNative(RenderBox box, {String filter = ''}) {
    final ownerViewId = View.maybeOf(context)?.viewId ?? 0;
    final metrics = RehlswTheme.metricsOf(context);
    const margins = EdgeInsets.fromLTRB(18, 12, 18, 22);
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final width = math.max(metrics.px(220), box.size.width + metrics.px(100));
    final estH = metrics.px(420);

    _open = true;
    _openedNative = false;
    _nativeGen = null;
    _nativeW = width;
    _nativeH = estH;
    _nativeRevealed = false;
    _nativeRevealPending = false;
    _nativeFlippedAbove = false;
    _nativeAnchor = anchor;
    _nativeMaxH.value = estH;
    _handle = OpenPopups.addHandle(ownerViewId, _close, openerToken: this, isNative: true);
    if (mounted) {
      setState(() {});
    }

    unawaited(() async {
      final result = await NativePopup.instance.open(
        slot: 0,
        ownerViewId: ownerViewId,
        parentSlot: -1,
        anchor: anchor,
        width: width,
        height: estH,
        margins: margins,
        preferAbove: false,
        isSubmenu: false,
        focusable: true,
        builder: (popupCtx) {
          final slotState = NativePopup.instance.stateForSlot(0);
          final gen = slotState?.generation ?? 0;
          return OpenerTheme(
            from: context,
            child: Builder(
              builder: (ctx) => DefaultTextStyle(
                style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
                child: Padding(
                  padding: margins,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ValueListenableBuilder<double>(
                      valueListenable: _nativeMaxH,
                      builder: (ctx, maxH, _) => OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: width,
                        maxWidth: width,
                        minHeight: 0,
                        maxHeight: maxH,
                        child: ReportSize(
                          onSize: (s) => _onNativeSize(s, gen),
                          child: _PickerPopup(
                            model: widget.model,
                            filter: filter,
                            maxHeight: maxH,
                            onPick: (g) {
                              _close();
                              widget.model.pickGame(g);
                            },
                            onAll: widget.model.tab == ServersTab.internet
                                ? null
                                : () {
                                    _close();
                                    widget.model.chooseGame('');
                                  },
                            onMenu: widget.onGameMenu == null
                                ? null
                                : (g, at) {
                                    final ownerAt = Offset(
                                      _nativeAnchor.left + (at.dx - margins.left),
                                      (_nativeFlippedAbove ? _nativeAnchor.top - _nativeH - 2 : _nativeAnchor.bottom + 2) + (at.dy - margins.top),
                                    );
                                    _close();
                                    widget.onGameMenu!(g, ownerAt);
                                  },
                            onClose: _close,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        onDismiss: () => _close(fromNativeDismiss: true, dismissedOutside: true),
      );
      if (!_open) {
        if (result != null && !result.superseded) {
          unawaited(NativePopup.instance.hide(0, generation: result.generation));
        }
        return;
      }
      if (result != null && result.superseded) {
        _close(fromNativeDismiss: true);
        return;
      }
      if (result == null) {
        _open = false;
        _handle?.forget();
        _handle = null;
        if (mounted) {
          final b = context.findRenderObject() as RenderBox?;
          if (b != null) {
            _openOverlay(b, filter: filter);
          } else {
            setState(() {});
          }
        }
        return;
      }
      _openedNative = true;
      _nativeGen = result.generation;
      _nativeFlippedAbove = result.flippedAbove;
      _handle?.addView(result.viewId);
      if (result.maxHeight > 0 && result.maxHeight < _nativeMaxH.value) {
        _nativeMaxH.value = result.maxHeight;
      }
    }());
  }

  void _openOverlay(RenderBox box, {String filter = ''}) {
    final overlay = popupOverlayOf(context);
    final ob = overlay.context.findRenderObject() as RenderBox?;
    if (ob == null) {
      return;
    }
    final at = ob.globalToLocal(box.localToGlobal(Offset(0, box.size.height + 2)));
    final metrics = RehlswTheme.metricsOf(context);
    // inside the window: narrower, further left or higher where the room ends
    final edge = metrics.px(4);
    final width = math.min(box.size.width + metrics.px(100), math.max(0.0, ob.size.width - 2 * edge));
    final left = math.max(0.0, math.min(at.dx, ob.size.width - width - edge));
    final maxHeight = math.max(metrics.px(120), ob.size.height - at.dy - metrics.px(40));
    final top = math.min(at.dy, math.max(0.0, ob.size.height - maxHeight - edge));
    late OverlayEntry e;
    e = OverlayEntry(
      // 13 S28a: the theme of the picker as it is now
      builder: (_) => OpenerTheme(
        from: context,
        child: Builder(
          builder: (ctx) => DefaultTextStyle(
          style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => _close(), onSecondaryTapDown: (_) => _close()),
              ),
              Positioned(
                left: left,
                top: top,
                width: width,
                child: _PickerPopup(
                  model: widget.model,
                  filter: filter,
                  maxHeight: maxHeight,
                  onPick: (g) {
                    _close();
                    widget.model.pickGame(g);
                  },
                  onAll: widget.model.tab == ServersTab.internet
                      ? null
                      : () {
                          _close();
                          widget.model.chooseGame('');
                        },
                  onMenu: widget.onGameMenu == null
                      ? null
                      : (g, at) {
                          _close();
                          widget.onGameMenu!(g, at);
                        },
                  onClose: _close,
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
    _open = true;
    _overlay = overlay;
    _popup = e;
    // 13 S95a: closes with its window's focus, as a menu does
    _handle = OpenPopups.addHandle(View.maybeOf(context)?.viewId ?? 0, _close, openerToken: this);
    overlay.insert(e);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      key: const ValueKey<String>('game-picker'),
      onTap: open,
      builder: (context, s) => Container(
        // rows 24 / 24 / 27 by size preset (design)
        height: math.max(m.px(24), m.rowList + 1),
        margin: EdgeInsets.symmetric(horizontal: m.spaceRowInset),
        padding: EdgeInsets.only(left: m.px(5), right: m.px(6)),
        decoration: BoxDecoration(
          color: s == Pointer.rest && !_open ? null : c.hover,
          borderRadius: BorderRadius.circular(m.radiusRow),
        ),
        child: Row(
          children: <Widget>[
            SkinIcon(RehlswIcon.search, color: c.textSecondary),
            SizedBox(width: m.px(5)),
            Expanded(
              child: Label(
                'Choose game',
                style: t.list,
                color: c.textSecondary,
                ellipsis: true,
              ),
            ),
            SkinIcon(RehlswIcon.chevronDown, color: c.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _PickerPopup extends StatefulWidget {
  const _PickerPopup({
    required this.model,
    required this.maxHeight,
    required this.onPick,
    required this.onClose,
    this.onAll,
    this.onMenu,
    this.filter = '',
  });

  final ServersModel model;
  final String filter;
  final double maxHeight;
  final ValueChanged<String> onPick;
  final VoidCallback? onAll;
  final void Function(String game, Offset at)? onMenu;
  final VoidCallback onClose;

  @override
  State<_PickerPopup> createState() => _PickerPopupState();
}

sealed class _PickerItem {
  const _PickerItem();
}

final class _PickerAll extends _PickerItem {
  const _PickerAll();
}

final class _PickerHeading extends _PickerItem {
  const _PickerHeading(this.title);
  final String title;
}

final class _PickerGame extends _PickerItem {
  const _PickerGame(this.game, {required this.pinned});
  final String game;
  final bool pinned;
}

final class _PickerEmpty extends _PickerItem {
  const _PickerEmpty(this.message);
  final String message;
}

class _PickerPopupState extends State<_PickerPopup> {
  late final TextEditingController _filter = TextEditingController(text: widget.filter);
  final ScrollController _scroll = ScrollController();

  /// The row chosen with Up and Down: an index of [_rows]; -1 none.
  int _at = -1;

  /// The rows as shown: '' All games, then the games.
  List<String> _rows = const <String>[];
  List<double> _rowOffsets = const <double>[];
  double _rowH = 19.0;

  void _step(int d) {
    if (_rows.isEmpty) {
      return;
    }
    final next = _at < 0 && d < 0 ? _rows.length - 1 : (_at + d).clamp(0, _rows.length - 1);
    setState(() => _at = next);
    if (_scroll.hasClients && _at < _rowOffsets.length) {
      final top = _rowOffsets[_at];
      final bottom = top + _rowH;
      final offset = _scroll.offset;
      final viewport = _scroll.position.viewportDimension;
      final max = _scroll.position.maxScrollExtent;
      if (top < offset) {
        _scroll.jumpTo(top.clamp(0.0, max));
      } else if (bottom > offset + viewport) {
        _scroll.jumpTo((bottom - viewport).clamp(0.0, max));
      }
    }
  }

  void _resetScroll() {
    if (_scroll.hasClients && _scroll.offset != 0) {
      _scroll.jumpTo(0);
    }
  }

  /// Enter: the chosen row, else the first game.
  void _enter() {
    final g = _at >= 0 && _at < _rows.length ? _rows[_at] : _rows.where((x) => x.isNotEmpty).firstOrNull;
    if (g == null) {
      return;
    }
    g.isEmpty ? widget.onAll?.call() : widget.onPick(g);
  }

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // 13 S95b: the popup on whole device pixels wherever its opener lies
  @override
  Widget build(BuildContext context) => PixelSnap(loose: false, child: _popup(context));

  Widget _popup(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final parts = widget.model.pickerSections(_filter.text);
    final all = widget.onAll != null && _filter.text.trim().isEmpty;
    final rowH = m.px(19);
    final secLineH = ((t.secondary.fontSize ?? 11) * (t.secondary.height ?? 1.2)).ceilToDouble();
    final headingH = m.px(6) + m.px(2) + secLineH;
    final emptyH = m.px(6) + m.px(6) + secLineH;
    _rowH = rowH;

    final items = <_PickerItem>[];
    final rows = <String>[];
    final offsets = <double>[];
    var y = 0.0;
    if (all) {
      items.add(const _PickerAll());
      rows.add('');
      offsets.add(y);
      y += rowH;
    }
    var gameCount = 0;
    for (final (heading, games) in parts) {
      if (heading.isNotEmpty) {
        items.add(_PickerHeading(heading));
        y += headingH;
      }
      for (final g in games) {
        items.add(_PickerGame(g, pinned: widget.model.isPinned(g)));
        rows.add(g);
        offsets.add(y);
        y += rowH;
        gameCount++;
      }
    }
    if (gameCount == 0) {
      items.add(_PickerEmpty(_filter.text.trim().isNotEmpty ? 'No matching games.' : 'No installed games.'));
      y += emptyH;
    }
    _rows = rows;
    _rowOffsets = offsets;
    if (_at >= _rows.length) {
      _at = -1;
    }
    final chosen = _at < 0 ? null : _rows[_at];
    final currentGame = widget.model.game.contains(ServersModel.modSep)
        ? widget.model.realName(widget.model.game)
        : widget.model.game;
    Widget row(String g, {bool pinned = false}) => GestureDetector(
      onSecondaryTapUp: widget.onMenu == null ? null : (d) => widget.onMenu!(g, d.globalPosition),
      child: Interactive(
        key: ValueKey<String>('popup:$g'),
        onTap: () => widget.onPick(g),
        builder: (context, s) {
          final hot = s != Pointer.rest || g == (chosen ?? currentGame);
          return Container(
            height: rowH,
            padding: EdgeInsets.only(left: m.px(6), right: m.px(8)),
            decoration: BoxDecoration(color: hot ? c.selection : null, borderRadius: BorderRadius.circular(m.px(4))),
            child: Row(
              children: <Widget>[
                GameIcon(widget.model.iconOf(g)),
                SizedBox(width: m.px(6)),
                Expanded(
                  child: Label(
                    widget.model.gameLabel(g),
                    style: t.body,
                    color: widget.model.notInstalled(g) && !hot ? c.textMuted : (hot ? c.onSelection : c.textSecondary),
                    ellipsis: true,
                  ),
                ),
                if (widget.model.desktopOnly(g)) ...<Widget>[
                  SizedBox(width: m.px(6)),
                  DesktopTag(color: hot ? c.onSelection : c.textSecondary),
                ],
                if (pinned) ...<Widget>[
                  // room between the mark of the desktop app and the star
                  if (widget.model.desktopOnly(g)) SizedBox(width: m.px(4)),
                  SkinIcon(RehlswIcon.star, color: hot ? c.onSelection : c.text),
                ],
              ],
            ),
          );
        },
      ),
    );
    // a scope: Tab stays in the open popup (13 S56a)
    return FocusScope(
      onKeyEvent: (n, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          widget.onClose();
          return KeyEventResult.handled;
        }
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) &&
            _at >= 0) {
          _enter();
          return KeyEventResult.handled;
        }
        final down = e.logicalKey == LogicalKeyboardKey.arrowDown;
        if (e is! KeyUpEvent && (down || e.logicalKey == LogicalKeyboardKey.arrowUp)) {
          _step(down ? 1 : -1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        key: const ValueKey<String>('game-picker-popup'),
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        padding: EdgeInsets.all(m.px(4) - 1),
        decoration: BoxDecoration(
          color: c.menu,
          borderRadius: BorderRadius.circular(m.radiusMenu),
          border: Border.all(color: c.menuBorder),
          boxShadow: menuShadows(c),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(m.px(2), m.px(2), m.px(2), m.px(4)),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerRight,
                      children: <Widget>[
                        SkinField(
                          key: const ValueKey<String>('game-picker:filter'),
                          controller: _filter,
                          autofocus: true,
                          maxLength: 60,
                          onChanged: (_) {
                            _resetScroll();
                            setState(() => _at = -1);
                          },
                          onSubmitted: (_) => _enter(),
                        ),
                        // the magnifier of the filter field (design sidebar-picker-open); a long text ends before it
                        IgnorePointer(
                          child: Container(
                            height: m.heightField - 2,
                            margin: const EdgeInsets.only(right: 1),
                            padding: EdgeInsets.only(left: m.px(5), right: m.px(5) - 1),
                            color: Color.alphaBlend(c.input, c.menu),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[SkinIcon(RehlswIcon.search, key: const ValueKey<String>('game-picker:search'), color: c.textMuted)],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (hostHasGames)
              Padding(
                padding: EdgeInsets.fromLTRB(m.px(6), 0, m.px(6), m.px(4)),
                child: CheckLabel(
                  'Installed only',
                  key: const ValueKey<String>('game-picker:installed-only'),
                  checked: widget.model.pickerInstalledOnly,
                  onChanged: (v) {
                    widget.model.setPickerInstalledOnly(v);
                    _resetScroll();
                    setState(() => _at = -1);
                  },
                ),
              ),
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: y),
                child: ScrollLane(
                  controller: _scroll,
                  builder: (context, ctl) => Listener(
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent && ctl.hasClients) {
                        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
                          if (!ctl.hasClients) {
                            return;
                          }
                          final max = ctl.position.maxScrollExtent;
                          if (max > 0) {
                            final dpr = MediaQuery.devicePixelRatioOf(context);
                            final next = ((ctl.offset + event.scrollDelta.dy).clamp(0.0, max) * dpr).roundToDouble() / dpr;
                            ctl.jumpTo(next.clamp(0.0, max));
                          }
                        });
                      }
                    },
                    child: RepaintBoundary(
                      child: ListView.builder(
                        controller: ctl,
                        padding: EdgeInsets.zero,
                        addRepaintBoundaries: false,
                        itemCount: items.length,
                        itemBuilder: (context, index) => PixelSnap(
                          loose: false,
                          child: switch (items[index]) {
                            _PickerAll() => Interactive(
                              key: const ValueKey<String>('popup:all'),
                              onTap: widget.onAll,
                              builder: (context, s) {
                                final hot = s != Pointer.rest || chosen == '';
                                return Container(
                                  height: rowH,
                                  padding: EdgeInsets.only(left: m.px(28)),
                                  alignment: Alignment.centerLeft,
                                  decoration: BoxDecoration(
                                    color: hot ? c.selection : null,
                                    borderRadius: BorderRadius.circular(m.px(4)),
                                  ),
                                  child: Label('All games', style: t.body, color: hot ? c.onSelection : c.textSecondary),
                                );
                              },
                            ),
                            _PickerHeading(:final title) => SizedBox(
                              height: headingH,
                              child: Padding(
                                key: ValueKey<String>('popup-heading:$title'),
                                padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), m.px(2)),
                                child: Label(title, style: t.secondary, color: c.textMuted),
                              ),
                            ),
                            _PickerGame(:final game, :final pinned) => row(game, pinned: pinned),
                            _PickerEmpty(:final message) => SizedBox(
                              height: emptyH,
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), m.px(6)),
                                child: Label(message, style: t.secondary, color: c.textMuted),
                              ),
                            ),
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The box of a sidebar row: reHLSW the inset soft band, a kit skin the ListRow part across the sidebar.
Widget sidebarRowBox(BuildContext context, {required SkinKit? kit, required RehlswColors colors, required bool selected, required bool hover, required Widget child}) {
  final c = colors;
  final m = RehlswTheme.metricsOf(context);
  if (kit == null) {
    return Container(
      height: m.rowSidebar,
      margin: EdgeInsets.symmetric(horizontal: m.spaceRowInset),
      decoration: BoxDecoration(
        color: selected ? c.selection : (hover ? c.hover : null),
        borderRadius: BorderRadius.circular(m.radiusRow),
      ),
      padding: EdgeInsets.only(left: m.px(5), right: m.px(4)),
      child: child,
    );
  }
  final pick = selected || hover ? kit.pick('ListRow', <String, String>{'State': selected ? 'Source' : 'Hover'}) : null;
  final inner = Padding(padding: EdgeInsets.only(left: m.spaceRowInset + m.px(5), right: m.spaceRowInset + m.px(4)), child: child);
  final body = selected
      ? RehlswTheme(colors: c, metrics: m, listExtra: RehlswTheme.listExtraOf(context), smoothWindows: RehlswTheme.smoothOf(context), child: inner)
      : inner;
  return SizedBox(
    height: m.rowSidebar,
    child: pick == null ? body : KitBox(set: 'ListRow', pick: pick, child: body),
  );
}
