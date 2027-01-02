import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, ValueListenable, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show BoxParentData, RenderShiftedBox;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show DebugLog, Q3Text, ServerRecord, TextSafe, cleanQ2Version, detailMapName, effectiveRecordVersion, formatWonBaseVersion, l4d1MapInfo, l4d2MapInfo, rehldsWonTooltip, rowDim, stripStdioVersion, usesCaretColorCodes;

import '../../core/geo_service.dart';
import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart' show OldButton, oldLook;
import '../classic/pixel_parts.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/resize_watch.dart';
import 'country_flag.dart';

part 'server_list_columns.dart';
part 'server_list_controller.dart';
part 'server_list_format.dart';

/// Server list: header with sort and resize, rows scrolled by whole rows, thin scroll bar; a hint when empty.
class ServerList extends StatelessWidget {
  const ServerList({
    super.key,
    required this.controller,
    this.actions = const ServerListActions(),
    this.empty,
    this.emptyOf,
    this.foot,
    this.footHeight = 0,
    this.busy = false,
    this.compactTablet = false,
  });

  /// Uses the compact tablet column subset fitting cleanly within 768px and enables touch-drag scrolling on all tabs.
  final bool compactTablet;

  /// The hint asked again whenever the rows change (a scan's progress), else [empty].
  final String? Function()? emptyOf;

  /// The hint of the empty list is a search still running: dots move after it.
  final bool busy;

  /// Drawn at the bottom left of the rows (the Preview tab), above a sideways scroll lane.
  final Widget? foot;

  /// Height of [foot]: rows count as shown only above it, so the list scrolls until the last row is clear (05 L34b).
  final double footHeight;

  final ServerListController controller;
  final ServerListActions actions;

  /// Text in the middle when no row is shown.
  final String? empty;

  static Object? _numMinKey;
  static double _numMinVal = 24;

  static double _numberMin(int digits, TextStyle style, double pad) {
    final key = (digits, style.fontSize, style.fontFamily, style.fontWeight, pad);
    if (key == _numMinKey) {
      return _numMinVal;
    }
    final tp = TextPainter(
      text: TextSpan(text: '8' * digits, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = (tp.width + pad).ceilToDouble();
    tp.dispose();
    _numMinKey = key;
    return _numMinVal = w;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final body = _ServerListHost(
        controller: controller,
        builder: (context) {
          // The # column fits the longest number: 5 px inset left, 6 px right (design).
          final digits = math.max(1, controller.rows.length.toString().length);
          final numberMin = _numberMin(digits, t.listSecondary, m.spaceCellPad + m.px(6));
          // default column widths grow with the zoom and the preset's list text (13 S75, S76); user set
          // widths stay as set
          final scale = m.layout * RehlswTheme.listScaleOf(context);
          controller.configure(
            textScale: scale,
            numberMin: numberMin,
            zoom: m.layout,
            classic: c.kit != null,
            barOutside2003: c.kit?.classic == '2003',
          );
          controller.fitTo(t.list, m.spaceCellPad + m.px(6), scale);
          final cols = compactTablet
              ? tabletColumnsFor(controller.model.tab, joinCode: controller.model.isWardogsGame)
              : controller.currentColumns();
          final needsDesktop = controller.rows.isEmpty && controller.model.listNeedsDesktop;
          return LayoutBuilder(
            builder: (context, box) {
              // 05 L25 / L34: columns wider than the list scroll sideways; the bar has its own lane at the bottom
              final lane = scrollLaneOf(context);
              final visible = box.maxWidth - (controller.laneOn ? lane : 0);
              // the columns share the room beside the vertical lane, else they always overflow by the lane
              controller.layout(visible, cols);
              final content = controller.contentWidth(cols, (controller.classic || controller.narrowViewport) ? 0 : m.px(78));
              final maxX = math.max(0.0, content - controller.viewWidth);
              controller.maxX = maxX;
              if (controller.scrollX > maxX) {
                controller.scrollX = maxX;
              }
              final rowsArea = Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: _Rows(
                        controller: controller,
                        cols: cols,
                        actions: actions,
                        footHeight: foot == null ? 0 : footHeight,
                        compactTablet: compactTablet,
                      ),
                    ),
                  ),
                  if (needsDesktop)
                    Positioned.fill(
                      bottom: foot == null ? 0 : footHeight,
                      // the menu of the empty list stays under a right click
                      child: GestureDetector(
                        onSecondaryTapUp: actions.onEmptyMenu == null ? null : (d) => actions.onEmptyMenu!(d.globalPosition),
                        child: DesktopAppNotice(game: controller.model.gameLabel(controller.model.game), icon: controller.model.iconOf(controller.model.game)),
                      ),
                    ),
                  if (foot != null) Positioned(left: 0, bottom: 0, child: foot!),
                  if (controller.rows.isEmpty && !needsDesktop)
                    Positioned.fill(
                      child: ListenableBuilder(
                        listenable: controller.model.progressTick,
                        builder: (context, _) {
                          final md = controller.model;
                          final hint = emptyOf?.call() ?? empty;
                          if ((hint ?? '').isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final isBusy = busy ||
                              (md.scanning &&
                                  (md.tab == ServersTab.lan ||
                                      (md.tab == ServersTab.internet && md.game.isNotEmpty)));
                          final canReset = !isBusy &&
                              (md.tab == ServersTab.lists || md.tab == ServersTab.history) &&
                              md.entryCount > 0 &&
                              (!md.filtersAtReset || md.game.isNotEmpty);
                          final label = isBusy
                              ? BusyText(hint!, style: t.body.copyWith(color: c.textMuted))
                              // 13 S22c: the look's face, a pixel face on whole pixels
                              : PText(
                                  hint!,
                                  textAlign: TextAlign.center,
                                  style: t.body.copyWith(color: c.textMuted),
                                );
                          if (!canReset) {
                            return IgnorePointer(
                              child: Center(
                                child: Padding(padding: EdgeInsets.all(m.px(24)), child: label),
                              ),
                            );
                          }
                          final old = oldLook(context);
                          return GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onSecondaryTapUp: actions.onEmptyMenu == null
                                ? null
                                : (d) => actions.onEmptyMenu!(d.globalPosition),
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.all(m.px(24)),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    label,
                                    SizedBox(height: m.px(10)),
                                    if (old != null)
                                      OldButton(
                                        'Reset filters',
                                        key: const ValueKey<String>('empty:reset-filters'),
                                        look: old,
                                        onTap: () {
                                          if (md.game.isNotEmpty) md.chooseGame('');
                                          if (!md.filtersAtReset) md.resetFilters();
                                        },
                                      )
                                    else
                                      SkinButton(
                                        key: const ValueKey<String>('empty:reset-filters'),
                                        label: 'Reset filters',
                                        kind: ButtonKind.subtle,
                                        onTap: () {
                                          if (md.game.isNotEmpty) md.chooseGame('');
                                          if (!md.filtersAtReset) md.resetFilters();
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
              final listColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _CachedHeader(controller: controller, cols: cols),
                  Expanded(child: rowsArea),
                  if (maxX > 0)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.isDark && c.kit == null ? c.frame : null,
                        border: c.isDark && c.kit == null
                            ? Border(top: BorderSide(color: c.separator.withValues(alpha: 0.55)))
                            : null,
                      ),
                      child: SizedBox(
                        height: lane,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Expanded(
                              child: c.isDark && c.kit == null
                                  ? RehlswTheme(
                                      colors: c.copyWith(
                                        thumb: Color.lerp(c.separator, c.textMuted, 0.35),
                                        scrollTrack: c.frame,
                                      ),
                                      metrics: m,
                                      text: t,
                                      listExtra: RehlswTheme.listExtraOf(context),
                                      smoothWindows: RehlswTheme.smoothOf(context),
                                      child: LaneBar(
                                        key: const ValueKey<String>('hscroll:servers'),
                                        axis: Axis.horizontal,
                                        extent: content,
                                        view: controller.viewWidth,
                                        offset: controller.scrollX,
                                        onTo: (x) => controller.scrollXTo(x, maxX),
                                      ),
                                    )
                                  : LaneBar(
                                      key: const ValueKey<String>('hscroll:servers'),
                                      axis: Axis.horizontal,
                                      extent: content,
                                      view: controller.viewWidth,
                                      offset: controller.scrollX,
                                      onTo: (x) => controller.scrollXTo(x, maxX),
                                    ),
                            ),
                            if (controller.laneOn) SizedBox(width: lane),
                          ],
                        ),
                      ),
                    ),
                ],
              );
              if (!controller.barOutside) {
                return listColumn;
              }
              return Stack(
                children: <Widget>[
                  Positioned.fill(child: listColumn),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: maxX > 0 ? lane : 0,
                    width: 17,
                    child: ScrollBar2003(
                      key: const ValueKey<String>('scroll:servers'),
                      rows: controller.rows.length,
                      visible: controller.visibleRows,
                      first: controller.firstRow,
                      onTo: controller.scrollTo,
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
    return (c.kit?.pixelArt == true && c.list.a < 0.999) ? body : ColoredBox(color: c.list, child: body);
  }
}

/// Live header label for a column: appends ` (N)` to the Servers column whenever a count is active.
(String, bool) _headerTitle(ColumnSpec col, int? liveCount) {
  if (col.id == 'Servers' && liveCount != null) {
    return ('${tr(col.title)} ($liveCount)', true);
  }
  return (col.title, false);
}

/// Caches the header widget across vertical scrolls and scan flushes where columns, widths, sort, and live count did not change.
class _CachedHeader extends StatefulWidget {
  const _CachedHeader({required this.controller, required this.cols});

  final ServerListController controller;
  final List<ColumnSpec> cols;

  @override
  State<_CachedHeader> createState() => _CachedHeaderState();
}

class _CachedHeaderState extends State<_CachedHeader> {
  List<Object?>? _sig;
  Widget? _child;

  @override
  Widget build(BuildContext context) {
    final ctl = widget.controller;
    final cols = widget.cols;
    int? liveCount;
    if (ctl.model.scanning) {
      liveCount = ctl.model.visibleLiveCount;
    } else if (ctl.rows.isNotEmpty ||
        ctl.model.game.isNotEmpty ||
        ctl.model.tab != ServersTab.internet ||
        ctl.model.filtersNarrowing) {
      liveCount = ctl.rows.length;
    }
    final sig = <Object?>[
      ctl,
      ctl.model.sortColumn,
      ctl.model.sortAsc,
      ctl.model.tab,
      liveCount,
      ctl.scrollX,
      ctl.viewWidth,
      ctl.laneOn,
      ctl.maxFirst > 0,
      ctl.dragColumn,
      ctl.dragX,
      ctl.classic,
      scrollLaneOf(context),
      RehlswTheme.of(context),
      RehlswTheme.metricsOf(context),
      RehlswTheme.textOf(context),
      RehlswTheme.listScaleOf(context),
      Lang.changes.value,
      for (final c in cols) c.id,
      for (final c in cols) c.title,
      for (final c in cols) ctl.width(c.id),
    ];
    if (_child != null && _sig != null && _sameHeader(_sig!, sig)) {
      return _child!;
    }
    _sig = sig;
    return _child = RepaintBoundary(child: _Header(controller: ctl, cols: cols, liveCount: liveCount));
  }

  static bool _sameHeader(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (!(identical(x, y) || x == y)) {
        return false;
      }
    }
    return true;
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.cols, this.liveCount});

  final ServerListController controller;
  final List<ColumnSpec> cols;
  final int? liveCount;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final lane = controller.laneOn ? scrollLaneOf(context) : 0.0;
    // what the columns leave of the list's width
    final rest = math.max(0.0, controller.viewWidth - controller.contentWidth(cols, 0));
    return Listener(
      key: const ValueKey<String>('header:servers'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if ((e.buttons & kSecondaryMouseButton) != 0) {
          final clicked = controller.columnAt(e.localPosition.dx, cols);
          final listStyle = RehlswTheme.textOf(context).list;
          showMenuAt(
            context,
            e.position,
            serverColumnMenu(
              controller.model.tab,
              controller.ui,
              joinCode: controller.model.isWardogsGame,
              clickedColumn: clicked,
              onFitColumn: clicked == null ? null : () => controller.fitColumnToContent(clicked, listStyle),
              onFitAll: () => controller.fitAllColumnsToContent(listStyle),
              onSave: controller.model.settingsChanged,
            ),
            minWidth: 210,
          );
        } else if (e.buttons == kPrimaryMouseButton) {
          controller.titleDown(e.localPosition.dx, cols);
        }
      },
      onPointerMove: (e) => controller.titleMove(e.localPosition.dx),
      onPointerUp: (e) => controller.titleUp(e.localPosition.dx, cols),
      onPointerCancel: (_) => controller.titleCancel(),
      child: SizedBox(
        height: m.rowHeader,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // underline at y 17 from 4 to width - 4: the selection's edges
            // 05 L34: ends before the scroll lane while the rows scroll
            if (c.kit == null)
              Positioned(
                left: m.spaceRowInset,
                right: m.spaceRowInset + (controller.maxFirst > 0 ? scrollLaneOf(context) : 0),
                bottom: 0,
                height: 1,
                child: ColoredBox(color: c.separator),
              ),
            ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxWidth: double.infinity,
                child: Transform.translate(
                  offset: Offset(-controller.scrollX, 0),
                  child: Row(
                    children: <Widget>[
                      for (var i = 0; i < cols.length; i++)
                        _HeaderCell(controller: controller, col: cols[i], width: controller.width(cols[i].id), last: i == cols.length - 1, liveCount: liveCount),
                      // Filler: empty rest of the header, no separator after it.
                      if (c.kit == null)
                        _HeaderCell(controller: controller, col: const ColumnSpec('filler', '', 78), width: m.px(78))
                      else ...<Widget>[
                        // a kit skin: the filler's line marks the scroll lane (design); at the list's edge it is pushed out
                        // of sight (no stray line 2 px before the window edge)
                        // 05 L25b: columns narrower than the list (kept widths): the rest is one title cell up to the lane
                        if (lane > 0 || rest > 0) _HeaderCell(controller: controller, col: const ColumnSpec('filler', '', 78), width: math.max(lane > 0 ? m.px(78) - lane : 0.0, rest)),
                        _HeaderCell(controller: controller, col: const ColumnSpec('filler', '', 78), width: (lane > 0 ? lane : (rest > 0 ? 0 : m.px(78))) + 1),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            // scrolled sideways they end at the list's edge, never over the part beside it
            Positioned.fill(
              child: ClipRect(
                child: Stack(
                  children: <Widget>[
                    // Resize handles above the cells, 7 px across each column edge.
                    ..._handles(),
                    // L25: while a title is dragged, a 2 px mark at the place it will take
                    if (controller.dragColumn != null)
                      if (controller.dropTarget(controller.dragX, cols) case final to?)
                        Positioned(
                          key: const ValueKey<String>('column-drop'),
                          left: controller.dropMark(to, cols) - 1,
                          top: 0,
                          bottom: 0,
                          width: 2,
                          child: IgnorePointer(child: ColoredBox(color: c.accent)),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _handles() {
    final out = <Widget>[];
    var x = -controller.scrollX;
    for (final col in cols) {
      x += controller.width(col.id);
      out.add(
        Positioned(
          key: ValueKey<String>('resize:${col.id}'),
          left: x - 4,
          top: 0,
          width: 7,
          bottom: 0,
          child: SplitHandle(axis: Axis.horizontal, onDrag: (dx) => controller.resize(col.id, controller.width(col.id) + dx), onEnd: controller.endResize),
        ),
      );
    }
    return out;
  }
}

class _HeaderCell extends StatelessWidget {
  const _HeaderCell({required this.controller, required this.col, required this.width, this.last = false, this.liveCount});

  final ServerListController controller;
  final ColumnSpec col;
  final double width;

  /// The last shown column: no separator after it.
  final bool last;

  /// Non-null while scanning: live server count appended to the Servers column header.
  final int? liveCount;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ls = RehlswTheme.listScaleOf(context);
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    final w = width;
    final h = m.rowHeader;
    final sorted = col.sort != null && controller.model.sortColumn == col.sort;
    final (title, isRaw) = _headerTitle(col, liveCount);
    final kit = c.kit;
    // Text columns stay left-aligned even when sorted; numeric columns align right in reHLSW, left in classic skins.
    final right = kit == null && (col.id == '#' || col.id == 'Players' || col.id == 'Latency');
    if (kit != null) {
      // a kit skin: the ListHeader part of the state, its label and sort arrow (13 S87, S97)
      Widget cell = Interactive(
        key: ValueKey<String>('header:${col.id}'),
        onTap: col.sort == null ? null : () => controller.sortTap(col.sort!),
        builder: (context, s) {
          final state = col.id == 'filler'
              ? 'Filler'
              : sorted
              ? 'Sorted'
              : (s == Pointer.rest || col.sort == null ? 'Rest' : (s == Pointer.hover ? 'Hover' : 'Pressed'));
          final pick = kit.pick('ListHeader', <String, String>{'State': state})!;
          final text = pick.text(c, 'Label');
          final style = text == null ? t.list : kitTextStyle(context, text, t.list);
          return KitBox(
            set: 'ListHeader',
            pick: pick,
            // 2003: the design's arrow pixels stand at a fixed place, over long titles; ours follows the title
            skip: const <String>{'sort arrow', 'arrow', 'px', 'Arrow'},
            padding: const EdgeInsets.only(left: 5, right: 4),
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  // 2003: the title's baseline 12 px below the top of the cell (old app)
                  child: Transform.translate(
                    offset: Offset(0, kit.classic == '2003' ? -1 : 0),
                    child: Label(title, style: style, color: style.color ?? c.text, ellipsis: true, raw: isRaw),
                  ),
                ),
                if (sorted) ...<Widget>[
                  const SizedBox(width: 4),
                  CustomPaint(
                    size: const Size(7, 4),
                    painter: _ClassicSortArrow(
                      ascending: controller.model.sortAsc,
                      color: c.accent,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
      if (col.id == 'Players') {
        cell = HoverTip(message: () => playersTip, child: cell);
      }
      return SizedBox(width: w, height: h, child: cell);
    }
    Widget cell = Interactive(
      key: ValueKey<String>('header:${col.id}'),
      onTap: col.sort == null ? null : () => controller.sortTap(col.sort!),
      builder: (context, s) => Container(
        color: s == Pointer.rest || col.sort == null ? null : (s == Pointer.hover ? c.hover : c.selection),
        padding: EdgeInsets.only(left: m.spaceCellPad, right: right ? lx(6) : m.spaceCellPad),
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Label(title, style: sorted ? t.listBold : t.list, color: sorted ? c.text : c.textSecondary, ellipsis: true, raw: isRaw),
            ),
            if (sorted) ...<Widget>[
              // 05 L25e: in a cell too narrow for title, gap and arrow, the gap and then the arrow give way
              SizedBox(width: math.max(0, math.min(lx(4), w - m.spaceCellPad - (right ? lx(6) : m.spaceCellPad) - 10))),
              SizedBox(
                width: math.max(0, math.min(10, w - m.spaceCellPad - (right ? lx(6) : m.spaceCellPad))),
                height: 10,
                child: FittedBox(child: SkinIcon(controller.model.sortAsc ? RehlswIcon.chevronUp : RehlswIcon.chevronDown, color: c.text)),
              ),
            ],
          ],
        ),
      ),
    );
    if (col.id == 'Players') {
      cell = HoverTip(message: () => playersTip, child: cell);
    }
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        children: <Widget>[
          Positioned.fill(child: cell),
          // separator over the full header height (0 to 17, ending on the underline); none after the last column
          if (col.id != 'filler' && !last)
            Positioned(
              left: w - 1,
              top: 0,
              width: 1,
              bottom: 1,
              child: ColoredBox(color: c.separator),
            ),
        ],
      ),
    );
  }
}

class _Rows extends StatefulWidget {
  const _Rows({
    required this.controller,
    required this.cols,
    required this.actions,
    this.footHeight = 0,
    this.compactTablet = false,
  });

  /// The room the list's foot (the Preview tab) takes from the last rows (05 L34b).
  final double footHeight;
  final bool compactTablet;

  final ServerListController controller;
  final List<ColumnSpec> cols;
  final ServerListActions actions;

  @override
  State<_Rows> createState() => _RowsState();
}

typedef _RowSig = (
  ServerRecord rec,
  int displayRevision,
  int displayGeneration,
  bool asked,
  bool online,
  bool pending,
  String? fake,
  int shownPing,
  bool selected,
  bool starred,
  String icon,
  String lastConnected,
  String countryCode,
  String countryName,
  String antiCheat,
  String addons,
  String limits,
  int epoch,
);

class _RowsState extends State<_Rows> {
  final FocusNode _focus = FocusNode(debugLabel: 'server rows');
  final ValueNotifier<ListRow?> _hoverRow = ValueNotifier<ListRow?>(null);

  /// L0 (4 ms a frame with 10,000 rows): a row whose record, place and state did not change keeps its widget, so Flutter
  /// skips it; only the rows that changed are built again.
  Map<ListRow, (_RowSig, Widget)> _built = <ListRow, (_RowSig, Widget)>{};
  Map<ListRow, (_RowSig, Widget)> _next = <ListRow, (_RowSig, Widget)>{};

  int _layoutEpoch = 0;
  List<Object?>? _layoutSig;
  int _caretCatalogGen = -1;
  final Map<String, bool> _caretCache = <String, bool>{};

  bool _caretCodesFor(ServersModel model, String game) {
    final gen = model.catalog.generation;
    if (_caretCatalogGen != gen) {
      _caretCatalogGen = gen;
      _caretCache.clear();
    }
    return _caretCache[game] ??= usesCaretColorCodes(model.catalog.byName(game));
  }

  void _syncLayoutEpoch(
    String colsKey,
    RehlswColors colors,
    RehlswMetrics metrics,
    RehlswTextStyles text,
    double listScale,
    ServersTab tab,
    Map<String, double> widths,
  ) {
    final sig = <Object?>[
      colsKey,
      colors,
      metrics,
      text,
      listScale,
      tab,
      Lang.changes.value,
      GeoService.instance.enabled,
      GeoService.instance.isLoaded,
      GeoService.instance.hasAtlas,
      for (final c in widget.cols) widths[c.id],
    ];
    final prev = _layoutSig;
    if (prev == null || !_same(prev, sig)) {
      _layoutSig = sig;
      _layoutEpoch++;
    }
  }

  Widget _row(
    ListRow e,
    bool selected,
    Map<String, double> widths,
    RehlswColors colors,
    RehlswMetrics metrics,
    RehlswTextStyles text,
    double listScale, {
    required bool showCountry,
    required bool showAntiCheat,
    required bool showAddons,
    required bool showLimits,
  }) {
    final ctl = widget.controller;
    final model = ctl.model;
    final starred = model.tab == ServersTab.internet && model.inAnyList(e);
    // 05 L29b: a picture the library got later (Change icon, a program icon)
    final icon = model.iconOfRow(e);
    final lastConnected = model.tab == ServersTab.history ? model.lastConnectedOf(e) : '';
    final countryCode = showCountry ? model.countryCodeOf(e) : '';
    final countryName = showCountry ? model.countryCellOf(e) : '';
    final antiCheat = showAntiCheat ? model.antiCheatCellOf(e) : '';
    final addons = showAddons ? model.addonsCellOf(e) : '';
    final limits = showLimits ? model.limitsCellOf(e) : '';
    final sig = (
      e.rec,
      e.displayRevision,
      ListRow.displayGeneration,
      e.asked,
      e.online,
      e.pending,
      e.fake,
      e.shownPing,
      selected,
      starred,
      icon,
      lastConnected,
      countryCode,
      countryName,
      antiCheat,
      addons,
      limits,
      _layoutEpoch,
    );
    final old = _built[e];
    if (old != null && old.$1 == sig) {
      _next[e] = old;
      return old.$2;
    }
    // Single viewport RepaintBoundary on _Rows avoids 35 per-row offscreen layers and 70 layer splits.
    final w = _ServerRow(
      entry: e,
      model: model,
      cols: widget.cols,
      widths: widths,
      colors: colors,
      metrics: metrics,
      text: text,
      listScale: listScale,
      caretCodes: _caretCodesFor(model, e.rec.game),
      selected: selected,
      starred: starred,
      icon: icon,
      lastConnected: lastConnected,
      countryCode: countryCode,
      countryName: countryName,
      antiCheat: antiCheat,
      addons: addons,
      limits: limits,
    );
    _next[e] = (sig, w);
    return w;
  }

  /// 05 L0c: a visible row: its kept widget and its number on top, so a row that only moves keeps its widget.
  Widget _slot(
    ListRow e,
    int i,
    Key slotKey,
    ListRow? sel,
    Map<String, double> widths,
    double viewWidth,
    bool overflowsX,
    double rowH,
    bool hasNum,
    double numX,
    double numW,
    RehlswColors colors,
    RehlswMetrics metrics,
    RehlswTextStyles text,
    double listScale, {
    required bool showCountry,
    required bool showAntiCheat,
    required bool showAddons,
    required bool showLimits,
  }) {
    final ctl = widget.controller;
    final selected = identical(e, sel) || ctl.model.isSelected(e);
    final row = _row(
      e,
      selected,
      widths,
      colors,
      metrics,
      text,
      listScale,
      showCountry: showCountry,
      showAntiCheat: showAntiCheat,
      showAddons: showAddons,
      showLimits: showLimits,
    );
    final Widget cells = overflowsX
        ? OverflowBox(
            alignment: Alignment.topLeft,
            maxWidth: double.infinity,
            child: Transform.translate(
              offset: Offset(-ctl.scrollX, 0),
              child: row,
            ),
          )
        : row;
    return KeyedSubtree(
      key: slotKey,
      child: SizedBox(
        key: ValueKey<String>('row:${e.key}'),
        width: viewWidth,
        height: rowH,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned.fill(
              child: _RowBand(
                entry: e,
                hoverRow: _hoverRow,
                selected: selected,
              ),
            ),
            Positioned.fill(child: cells),
            if (hasNum && numX - ctl.scrollX + numW > 0)
              Positioned(
                left: numX - ctl.scrollX,
                top: 0,
                width: numW,
                height: rowH,
                child: _RowNumber(
                  entry: e,
                  number: i + 1,
                  selected: selected,
                  colors: colors,
                  metrics: metrics,
                  text: text,
                  listScale: listScale,
                  width: numW,
                  height: rowH,
                ),
              ),
          ],
        ),
      ),
    );
  }

  static bool _same(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (!(identical(x, y) || x == y)) {
        return false;
      }
    }
    return true;
  }

  String? _lastRowKey;
  Duration? _lastDown;
  final TrackpadScrollAccumulator _trackpad = TrackpadScrollAccumulator();

  /// 05 L15b: the key of a Lists row held down ([_dragFrom]), dragged past 5 px, its insert place ([_dropAt]).
  /// The row is found again by its key at the drop: the rows may change during the drag.
  String? _dragFrom;
  double _dragDownY = 0;
  bool _dragging = false;
  int? _dropAt;

  /// Vertical touch-drag scroll tracking (does not affect desktop mouse click-drag reorder).
  int? _touchPointer;
  double _touchDownY = 0;
  double _touchLastY = 0;
  double _touchAccumY = 0;
  bool _touchScrolled = false;
  ListRow? _touchRow;
  String? _touchRowKey;
  Duration? _touchDownTime;

  void _dragEnd() {
    _dragFrom = null;
    _dragging = false;
    _dropAt = null;
  }

  void _touchEnd() {
    _touchPointer = null;
    _touchScrolled = false;
    _touchAccumY = 0;
    _touchRow = null;
    _touchRowKey = null;
    _touchDownTime = null;
  }

  @override
  void dispose() {
    _hoverRow.dispose();
    _focus.dispose();
    super.dispose();
  }

  // L31a: one letter or digit, as the old list took them.

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final ctl = widget.controller;
    final a = widget.actions;
    final k = e.logicalKey;
    final ctrl = commandPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final sel = ctl.model.selected;
    if (k == LogicalKeyboardKey.arrowDown) {
      ctl.moveSelection(1, extend: shift);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      ctl.moveSelection(-1, extend: shift);
    } else if (k == LogicalKeyboardKey.pageDown) {
      ctl.moveSelection(ctl.visibleRows, extend: shift);
    } else if (k == LogicalKeyboardKey.pageUp) {
      ctl.moveSelection(-ctl.visibleRows, extend: shift);
    } else if (k == LogicalKeyboardKey.home) {
      ctl.moveSelection(-ctl.rows.length, extend: shift);
    } else if (k == LogicalKeyboardKey.end) {
      ctl.moveSelection(ctl.rows.length, extend: shift);
    } else if (ctrl && k == LogicalKeyboardKey.keyA) {
      ctl.model.selectAll();
    } else if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && sel != null && a.onOpen != null) {
      a.onOpen!(sel);
    } else if (k == LogicalKeyboardKey.delete && sel != null && a.onDelete != null) {
      a.onDelete!(sel);
    } else if (ctrl && k == LogicalKeyboardKey.keyC && sel != null && a.onCopy != null) {
      a.onCopy!(sel);
    } else if (ctrl && k == LogicalKeyboardKey.keyV && a.onPaste != null) {
      a.onPaste!();
    } else if (ctrl && k == LogicalKeyboardKey.keyZ && a.onUndo != null) {
      a.onUndo!();
    } else if (k == LogicalKeyboardKey.escape && ctl.model.selection.length > 1) {
      ctl.model.clearMulti();
    } else if (!ctrl && !HardwareKeyboard.instance.isAltPressed && (e.character ?? '').length == 1 && ctl.jumpTo(e.character!)) {
      // a letter jumps (05 L31a)
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final ctl = widget.controller;
    final colors = RehlswTheme.of(context);
    final metrics = RehlswTheme.metricsOf(context);
    final text = RehlswTheme.textOf(context);
    final listScale = RehlswTheme.listScaleOf(context);
    final rowH = metrics.rowList;
    final widths = <String, double>{for (final c in widget.cols) c.id: ctl.width(c.id)};
    var totalWidth = 0.0;
    var hasNum = false;
    var numX = 0.0;
    var numW = 0.0;
    var showCountry = false;
    var showAntiCheat = false;
    var showAddons = false;
    var showLimits = false;
    for (final c in widget.cols) {
      final w = widths[c.id]!;
      switch (c.id) {
        case '#':
          if (!hasNum) {
            hasNum = true;
            numX = totalWidth;
            numW = w;
          }
        case 'Country':
          showCountry = true;
        case 'Anti-Cheat':
          showAntiCheat = true;
        case 'AddOns':
          showAddons = true;
        case 'Limits':
          showLimits = true;
      }
      totalWidth += w;
    }
    ctl.reanchor();
    final rows = ctl.rows;
    final sel = ctl.model.selected;
    return LayoutBuilder(
      builder: (context, box) {
        // 05 L34b: a row under the foot is not shown yet: the list scrolls until the last one stands above it
        ctl.setVisible((math.max(rowH, box.maxHeight - widget.footHeight) / rowH).floor());
        ctl.rememberAnchor();
        ctl.keepPlace();
        // Swap cache maps instead of allocating a new Map per frame.
        final prev = _built;
        _built = _next;
        _next = prev..clear();
        final colsKey = widget.cols.map((c) => c.id).join(',');
        final count = math.max(0, math.min(rows.length - ctl.firstRow, (box.maxHeight / rowH).ceil()));
        // 05 L34: the bar has its own lane while rows overflow; rows end before it
        final lane = ctl.laneOn ? scrollLaneOf(context) : 0.0;
        final rowViewWidth = ctl.frozenView ?? math.max(0.0, box.maxWidth - lane);
        final overflowsX = ctl.scrollX > 0 || totalWidth > rowViewWidth;
        _syncLayoutEpoch(colsKey, colors, metrics, text, listScale, ctl.model.tab, widths);
        int? at(Offset p, int rowCount) {
          // beside the foot (the Preview tab) no row is drawn: nothing to hit there
          if (widget.footHeight > 0 && p.dy >= box.maxHeight - widget.footHeight) {
            return null;
          }
          final i = ctl.firstRow + p.dy ~/ rowH;
          return i >= 0 && i < rowCount ? i : null;
        }
        final showBusy = ctl.model.scanning &&
            rows.isNotEmpty &&
            ctl.firstRow + count >= rows.length &&
            (ctl.model.tab != ServersTab.internet ||
                ctl.model.internetList == null ||
                ctl.model.internetList!.listed == 0 ||
                ctl.model.internetList!.asked < ctl.model.internetList!.listed ||
                rows.any((r) => r.pending));
        final seenSlots = Set<ListRow>.identity();

        return Focus(
          focusNode: _focus,
          onKeyEvent: _key,
          child: Listener(
            onPointerPanZoomStart: (_) => _trackpad.reset(),
            onPointerPanZoomEnd: (_) => _trackpad.reset(),
            onPointerPanZoomUpdate: (e) {
              if (e.panDelta.dx != 0 && ctl.maxX > 0) {
                ctl.scrollXTo(ctl.scrollX - e.panDelta.dx, ctl.maxX);
              }
              if (e.panDelta.dy != 0) {
                final step = _trackpad.addPixels(-e.panDelta.dy, rowH);
                if (step != 0) {
                  ctl.scrollRows(step);
                }
              }
            },
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                if (e.scrollDelta.dx != 0 || HardwareKeyboard.instance.isShiftPressed) {
                  // sideways (tilt wheel or Shift + wheel) when the columns are wider than the list
                  ctl.scrollXTo(ctl.scrollX + (e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy), ctl.maxX);
                } else if (e.kind == PointerDeviceKind.trackpad || e.scrollDelta.dy.abs() < 20) {
                  // Smooth trackpad scroll event (sub-notch pixel deltas)
                  final step = _trackpad.addPixels(e.scrollDelta.dy, rowH);
                  if (step != 0) {
                    ctl.scrollRows(step);
                  }
                } else {
                  // One wheel event = one notch = three whole rows.
                  ctl.scrollRows(3 * e.scrollDelta.dy.sign.toInt());
                }
              }
            },
            child: MouseRegion(
              onHover: (e) {
                final curRows = ctl.rows;
                final i = at(e.localPosition, curRows.length);
                final next = i == null ? null : curRows[i];
                if (!identical(_hoverRow.value, next)) {
                  _hoverRow.value = next;
                }
              },
              onExit: (_) {
                if (_hoverRow.value != null) {
                  _hoverRow.value = null;
                }
              },
              child: Stack(
                children: <Widget>[
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    right: math.min(lane, box.maxWidth),
                    // Pointer down selects at once; a second press on the same row within 500 ms opens it.
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (d) {
                        _focus.requestFocus();
                        final curRows = ctl.rows;
                        final i = at(d.localPosition, curRows.length);
                        if (d.buttons == kSecondaryMouseButton) {
                          if (i != null) {
                            // L31: a right click inside the selection keeps it; outside it selects that row alone
                            if (!ctl.model.isSelected(curRows[i])) {
                              ctl.model.select(curRows[i]);
                              ctl.rememberAnchor();
                            }
                            widget.actions.onMenu?.call(curRows[i], d.position);
                          } else {
                            widget.actions.onEmptyMenu?.call(d.position);
                          }
                          return;
                        }
                        if (d.buttons != kPrimaryMouseButton) {
                          return;
                        }
                        final keys = HardwareKeyboard.instance;
                        final togglePressed = commandPressed || (defaultTargetPlatform == TargetPlatform.macOS && keys.isMetaPressed);
                        if (i != null && (keys.isShiftPressed || togglePressed)) {
                          // L31: Shift+click a range from the anchor, Ctrl/Cmd+click one row in or out
                          if (keys.isShiftPressed) {
                            ctl.model.selectRange(curRows[i]);
                          } else {
                            ctl.model.toggleSelect(curRows[i]);
                          }
                          ctl.rememberAnchor();
                          _lastRowKey = null;
                          _lastDown = null;
                          return;
                        }
                        final row = i == null ? null : curRows[i];
                        final touchScroll = d.kind == PointerDeviceKind.touch && (widget.compactTablet || ctl.model.tab != ServersTab.lists);
                        if (touchScroll) {
                          if (_touchPointer != null) {
                            return;
                          }
                          _touchPointer = d.pointer;
                          _touchDownY = d.localPosition.dy;
                          _touchLastY = d.localPosition.dy;
                          _touchAccumY = 0;
                          _touchScrolled = false;
                          _touchRow = row;
                          _touchRowKey = row?.key;
                          _touchDownTime = d.timeStamp;
                          return;
                        }
                        final now = d.timeStamp;
                        final key = row?.key;
                        final again = key != null && _lastRowKey == key && _lastDown != null && now - _lastDown! < const Duration(milliseconds: 500);
                        _lastRowKey = key;
                        _lastDown = again ? null : now;
                        ctl.model.select(row);
                        ctl.rememberAnchor();
                        if (row != null) {
                          widget.actions.onSelect?.call(row);
                        }
                        if (again && row != null) {
                          widget.actions.onOpen?.call(row);
                        }
                        // 05 L15b: a Lists row may be dragged into the list's own order
                        if (i != null && ctl.model.tab == ServersTab.lists) {
                          _dragFrom = curRows[i].key;
                          _dragDownY = d.localPosition.dy;
                          _dragging = false;
                        }
                      },
                      onPointerMove: (d) {
                        if (d.kind == PointerDeviceKind.touch && _touchPointer != null) {
                          if (d.pointer != _touchPointer) {
                            return;
                          }
                          final dy = d.localPosition.dy - _touchLastY;
                          _touchLastY = d.localPosition.dy;
                          if (!_touchScrolled && (d.localPosition.dy - _touchDownY).abs() > 6) {
                            _touchScrolled = true;
                            _lastRowKey = null;
                            _lastDown = null;
                          }
                          if (_touchScrolled) {
                            _touchAccumY += dy;
                            final step = (-_touchAccumY / rowH).truncate();
                            if (step != 0) {
                              _touchAccumY += step * rowH;
                              ctl.scrollRows(step);
                            }
                          }
                          return;
                        }
                        final from = _dragFrom;
                        if (from == null) {
                          return;
                        }
                        if (!_dragging && (d.localPosition.dy - _dragDownY).abs() <= 5) {
                          return;
                        }
                        _dragging = true;
                        // the list scrolls at its edges (old app)
                        if (d.localPosition.dy < 0) {
                          ctl.scrollRows(-1);
                        } else if (d.localPosition.dy > box.maxHeight - 8) {
                          ctl.scrollRows(1);
                        }
                        final curRows = ctl.rows;
                        setState(() => _dropAt = (ctl.firstRow + (d.localPosition.dy / rowH).round()).clamp(0, curRows.length));
                      },
                      onPointerUp: (d) {
                        if (_touchPointer != null) {
                          if (d.pointer != _touchPointer) {
                            return;
                          }
                          final scrolled = _touchScrolled;
                          final touchedKey = _touchRowKey;
                          final touchedRow = _touchRow;
                          final downTime = _touchDownTime ?? d.timeStamp;
                          _touchEnd();
                          if (!scrolled) {
                            final curRows = ctl.rows;
                            final liveRow = touchedKey == null
                                ? null
                                : curRows.where((r) => r.key == touchedKey).firstOrNull ?? touchedRow;
                            final key = liveRow?.key;
                            final again = key != null && _lastRowKey == key && _lastDown != null && downTime - _lastDown! < const Duration(milliseconds: 500);
                            _lastRowKey = key;
                            _lastDown = again ? null : downTime;
                            ctl.model.select(liveRow);
                            ctl.rememberAnchor();
                            if (liveRow != null) {
                              widget.actions.onSelect?.call(liveRow);
                            }
                            if (again && liveRow != null) {
                              widget.actions.onOpen?.call(liveRow);
                            }
                          }
                          return;
                        }
                        final held = _dragFrom, at = _dropAt;
                        final moved = _dragging;
                        setState(_dragEnd);
                        final curRows = ctl.rows;
                        final from = held == null ? -1 : curRows.indexWhere((r) => r.key == held);
                        if (moved && from >= 0 && at != null) {
                          final rawTo = at > from ? at - 1 : at;
                          final to = rawTo.clamp(0, curRows.length - 1);
                          if (to != from) {
                            ctl.model.moveEntry(curRows[from], to);
                          }
                        }
                      },
                      onPointerCancel: (d) {
                        if (d.pointer == _touchPointer) {
                          _touchEnd();
                        }
                        setState(_dragEnd);
                      },
                      child: ClipRect(
                        // The last row may be cut by the bottom edge; no row is drawn under the list's foot (the Server
                        // info tab): the rows end at its top line (05 L34b)
                        clipper: widget.footHeight > 0 ? _AboveFoot(widget.footHeight) : null,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          maxWidth: double.infinity,
                          maxHeight: double.infinity,
                          child: (count == 0 && !showBusy)
                              ? const SizedBox.shrink()
                              : Column(
                                  key: ValueKey<(ServersTab, String)>((ctl.model.tab, ctl.model.game)),
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    for (var i = 0; i < count; i++)
                                      () {
                                        final idx = ctl.firstRow + i;
                                        final e = rows[idx];
                                        final Key slotKey = seenSlots.add(e)
                                            ? ObjectKey(e)
                                            : ValueKey<String>('slot-dup:$idx');
                                        return _slot(
                                          e,
                                          idx,
                                          slotKey,
                                          sel,
                                          widths,
                                          rowViewWidth,
                                          overflowsX,
                                          rowH,
                                          hasNum,
                                          numX,
                                          numW,
                                          colors,
                                          metrics,
                                          text,
                                          listScale,
                                          showCountry: showCountry,
                                          showAntiCheat: showAntiCheat,
                                          showAddons: showAddons,
                                          showLimits: showLimits,
                                        );
                                      }(),
                                    // while servers are actively being probed, "..." under the last row, starting where the names do
                                    if (showBusy)
                                      SizedBox(
                                        key: const ValueKey<String>('rows:busy'),
                                        width: math.max(0.0, box.maxWidth - lane),
                                        height: rowH,
                                        child: ClipRect(
                                          child: Stack(
                                            children: <Widget>[
                                              Positioned(
                                                left: _ServerRow.nameX(context, widget.cols, widths) - ctl.scrollX,
                                                top: 0,
                                                bottom: 0,
                                                child: Align(
                                                  alignment: Alignment.centerLeft,
                                                  child: BusyText('', style: RehlswTheme.textOf(context).list.copyWith(color: RehlswTheme.of(context).textMuted)),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                  // 05 L15b: the insert line while a Lists row is dragged (2 px, gold in the classic looks)
                  if (_dragging && _dropAt != null && _dropAt! >= ctl.firstRow && _dropAt! <= ctl.firstRow + count)
                    Positioned(
                      key: const ValueKey<String>('row-insert'),
                      left: 0,
                      right: lane,
                      top: (_dropAt! - ctl.firstRow) * rowH - 1,
                      height: 2,
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: RehlswTheme.of(context).kit != null
                              ? (RehlswTheme.of(context).role('accent/gold') ?? RehlswTheme.of(context).indicator)
                              : RehlswTheme.of(context).indicator,
                        ),
                      ),
                    ),
                  if (lane > 0 && !ctl.barOutside)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: lane,
                      child: LaneBar(
                        key: const ValueKey<String>('scroll:servers'),
                        extent: rows.length.toDouble(),
                        view: ctl.visibleRows.toDouble(),
                        offset: ctl.firstRow.toDouble(),
                        onTo: (v) => ctl.scrollTo(v.round()),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ServerRow extends StatelessWidget {
  const _ServerRow({
    required this.entry,
    required this.model,
    required this.cols,
    required this.widths,
    required this.colors,
    required this.metrics,
    required this.text,
    required this.listScale,
    required this.caretCodes,
    required this.selected,
    required this.starred,
    required this.icon,
    required this.lastConnected,
    required this.countryCode,
    required this.countryName,
    required this.antiCheat,
    required this.addons,
    required this.limits,
  });

  final ListRow entry;
  final ServersModel model;
  final List<ColumnSpec> cols;
  final Map<String, double> widths;
  final RehlswColors colors;
  final RehlswMetrics metrics;
  final RehlswTextStyles text;
  final double listScale;
  final bool caretCodes;
  final bool selected;
  final bool starred;
  final String icon;
  final String lastConnected;
  final String countryCode;
  final String countryName;
  final String antiCheat;
  final String addons;
  final String limits;

  /// Gaps of the Servers cell: before the game icon and between icon and name.
  static (double, double) _nameGapsOf(RehlswColors c, RehlswMetrics m, double ls) {
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    // classic looks: the icon 1 px after the column edge, the name 3 px after it (old app)
    return c.kit != null ? (1, 3) : (lx(3), lx(4));
  }

  /// Where the server name text starts in a row, before the sideways scroll (05 L24: the busy dots start there).
  static double nameX(BuildContext context, List<ColumnSpec> cols, Map<String, double> widths) {
    var x = 0.0;
    for (final col in cols) {
      if (col.id == 'Servers') {
        break;
      }
      x += widths[col.id] ?? 0;
    }
    final (before, after) = _nameGapsOf(
      RehlswTheme.of(context),
      RehlswTheme.metricsOf(context),
      RehlswTheme.listScaleOf(context),
    );
    return x + before + 16 + after;
  }

  @override
  Widget build(BuildContext context) {
    ServerListController.rowBuilds++;
    final c0 = colors;
    final kit = c0.kit;
    // strong selection ink for kit skins and TrackerScheme themes (13 S92)
    final c = strongSelection(c0) && selected ? onStrongSelection(c0) : c0;
    final m = metrics;
    final t = text;
    final ls = listScale;
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    final (iconGap, nameGap) = _nameGapsOf(c0, m, ls);
    final e = entry;
    final f = e.rec;
    // L1: no answer dims the whole row; an empty server only its players text
    final (dimRow, dimPlayers) = rowDim(online: e.online, asked: e.asked, players: e.total, slots: f.max);
    final textColor = dimRow ? c.textMuted : c.text;
    final h = m.rowList;
    final floorW = lx(64);
    final kitClassic = kit != null;
    final classic = kitClassic;
    final leftPad = kitClassic ? 6.0 : m.spaceCellPad;
    final rightPad = classic ? 2.0 : lx(4);
    final yOff = kitClassic ? 1.0 : 0.0;
    final lx4 = lx(4);
    final lx5 = lx(5);
    final lx6 = lx(6);

    Widget textCell(double w, String s, {Color? color}) => _CellBox(
      width: w,
      height: h,
      padLeft: leftPad,
      padRight: rightPad,
      yOffset: yOff,
      // row cells are server data (map, mode, game, version, address): never translated (13 S65)
      child: Label(s, style: t.list, color: color ?? textColor, ellipsis: true, raw: true, wholeWidth: false),
    );

    final shown = e.shownPing;
    final ping = shown > 0 ? shown : null;
    final pingColor = ping == null ? c.offline : (ping < 60 ? c.pingGood : (ping <= 120 ? c.pingMedium : c.pingBad));

    Widget buildCell(ColumnSpec col) {
      final id = col.id;
      final w = widths[id]!;
      switch (id) {
        // drawn on top by _RowNumber: a row that only moves keeps this widget (05 L0c)
        case '#':
          return SizedBox(width: w, height: h);
        case 'lock':
          if (!f.password) {
            return SizedBox(width: w, height: h);
          }
          final isPx = classic && kit.pixelArt;
          final needClip = w < (isPx ? 14.0 : lx(19));
          return _CellBox(
            width: w,
            height: h,
            padLeft: isPx ? 3.0 : lx(3),
            padTop: isPx ? 3.0 : 0.0,
            alignTop: isPx,
            clip: needClip,
            child: isPx ? PixelLock(color: c0.accent) : SkinIcon(RehlswIcon.lock, color: classic ? c.accent : c.textSecondary),
          );
        case 'Servers':
          final srvRow = Row(
            children: <Widget>[
              GameIcon(icon),
              SizedBox(width: nameGap),
              Flexible(
                child: kitClassic
                    ? Transform.translate(
                        offset: const Offset(0, 1),
                        child: ServerName(
                          e.row.name,
                          style: t.list,
                          color: textColor,
                          red: c.q3red,
                          white: !dimRow ? (c.role('text/white') ?? c.onAccent) : null,
                          tidy: true,
                          ellipsis: true,
                          caretCodes: caretCodes,
                          wholeWidth: false,
                        ),
                      )
                    : ServerName(
                        e.row.name,
                        style: t.list,
                        color: textColor,
                        red: c.q3red,
                        white: null,
                        tidy: true,
                        ellipsis: true,
                        caretCodes: caretCodes,
                        wholeWidth: false,
                      ),
              ),
              if (starred) ...<Widget>[SizedBox(width: lx5), SkinIcon(RehlswIcon.star, color: c.star)],
            ],
          );
          return _CellBox(
            width: w,
            height: h,
            padLeft: iconGap,
            padRight: lx4,
            expandWidth: true,
            minChildWidth: w < floorW ? floorW : null,
            clip: w < floorW,
            child: srvRow,
          );
        case 'Game':
          return textCell(w, model.gameCellOf(e));
        case 'Mode':
          return textCell(w, listModeFor(f));
        case 'Players':
          if (classic) {
            return textCell(w, e.row.playersWithQueue, color: textColor);
          }
          return SizedBox(
            width: w,
            height: h,
            child: Stack(
              clipBehavior: w < floorW ? Clip.hardEdge : Clip.none,
              children: <Widget>[
                Positioned(
                  left: 0,
                  width: math.max(0, w - (f.max > 0 ? lx(50) : lx5)),
                  top: 0,
                  bottom: 0,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Label(e.row.playersWithQueue, style: t.list, color: dimPlayers ? c.textMuted : textColor, raw: true, ellipsis: true),
                  ),
                ),
                if (f.max > 0)
                  Positioned(
                    left: w - lx(43),
                    top: ((h - RehlswSize.heightCapacityBar) / 2).ceilToDouble(),
                    child: CapacityBar(humans: e.humans, bots: e.bots, max: f.max),
                  ),
              ],
            ),
          );
        case 'Map':
          if (e.row.isProjectZomboidRow || e.row.displayMap.isEmpty) {
            return textCell(w, e.row.displayMap);
          }
          if (e.row.displayMap != f.map) {
            return HoverTip(
              message: () {
                if (e.row.isL4d2Row) {
                  final info = l4d2MapInfo(f.map);
                  if (info != null) {
                    return '${info.label} - ${info.chapterTitle} (${f.map})';
                  }
                }
                if (e.row.isL4d1Row) {
                  final info = l4d1MapInfo(f.map);
                  if (info != null) {
                    return '${info.label} - ${info.chapterTitle} (${f.map})';
                  }
                }
                if (e.row.isHllRow) {
                  return detailMapName(f.game, f.map);
                }
                return f.map;
              },
              child: _CellBox(
                width: w,
                height: h,
                padLeft: leftPad,
                padRight: rightPad,
                yOffset: yOff,
                child: Label(e.row.displayMap, style: t.list, color: textColor, ellipsis: true, raw: true, wholeWidth: false),
              ),
            );
          }
          return textCell(w, f.map);
        case 'Latency':
          if (classic) {
            return textCell(
              w,
              e.pending ? '...' : (!e.online ? '' : (ping == null ? (e.asked ? '-' : '...') : '$ping')),
              color: e.pending || !e.online ? c.textMuted : textColor,
            );
          }
          if (e.pending || !e.online) {
            return _CellBox(
              width: w,
              height: h,
              padRight: lx6,
              alignRight: true,
              yOffset: e.pending ? 0.0 : m.px(1) / 2,
              minChildWidth: w < floorW ? floorW : null,
              clip: w < floorW,
              child: e.pending
                  ? Label('...', key: const ValueKey<String>('latency-pending'), style: t.list, color: c.textMuted, raw: true)
                  : Label('no answer', style: t.listSecondary, color: c.textMuted, ellipsis: true),
            );
          }
          return _CellBox(
            width: w,
            height: h,
            padRight: lx6,
            expandWidth: true,
            minChildWidth: w < floorW ? floorW : null,
            clip: w < floorW,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                StatusDot(pingColor),
                SizedBox(width: lx4),
                Flexible(
                  child: Label(ping == null ? (e.asked ? '-' : '...') : '$ping ms', style: t.list, color: textColor, ellipsis: true, raw: true),
                ),
              ],
            ),
          );
        case 'Version':
          if (model.tab == ServersTab.history) {
            return textCell(w, lastConnected);
          }
          final vText = e.pending ? '' : listVersionFor(f);
          final rw = f.rehldsWon;
          if (vText.isEmpty || rw == null || rw.isEmpty) {
            return textCell(w, vText);
          }
          return HoverTip(
            message: () => rehldsWonTooltip(rw),
            child: _CellBox(
              width: w,
              height: h,
              padLeft: leftPad,
              padRight: rightPad,
              yOffset: yOff,
              child: Label(vText, style: t.list, color: textColor, ellipsis: true, raw: true, wholeWidth: false),
            ),
          );
        case 'Country':
          if (countryCode.isEmpty && countryName.isEmpty) {
            return SizedBox(width: w, height: h);
          }
          final countryLabel = Label(countryName, style: t.list, color: textColor, ellipsis: true, raw: true, wholeWidth: false);
          return _CellBox(
            width: w,
            height: h,
            padLeft: leftPad,
            padRight: rightPad,
            expandWidth: true,
            minChildWidth: w < floorW ? floorW : null,
            clip: w < floorW,
            child: Row(
              children: <Widget>[
                if (countryCode.isNotEmpty) ...<Widget>[
                  CountryFlag(code: countryCode, width: 18, height: 12, listen: false),
                  SizedBox(width: lx5),
                ],
                Flexible(
                  child: kitClassic ? Transform.translate(offset: const Offset(0, 1), child: countryLabel) : countryLabel,
                ),
              ],
            ),
          );
        case 'Anti-Cheat':
          return textCell(w, antiCheat);
        case 'AddOns':
          return textCell(w, addons);
        case 'Limits':
          return textCell(w, limits);
        default:
          // IP address column stays strictly clean without any flag.
          return textCell(w, e.address);
      }
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[for (final col in cols) buildCell(col)],
    );
  }
}

/// Isolated row background band: listens to [hoverRow] so pointer hover repaints
/// only the previous and newly hovered rows without rebuilding [_Rows] or [_ServerRow].
class _RowBand extends StatefulWidget {
  const _RowBand({
    required this.entry,
    required this.hoverRow,
    required this.selected,
  });

  final ListRow entry;
  final ValueListenable<ListRow?> hoverRow;
  final bool selected;

  @override
  State<_RowBand> createState() => _RowBandState();
}

class _RowBandState extends State<_RowBand> {
  bool _hover = false;

  bool _computeHover() => !widget.selected && identical(widget.hoverRow.value, widget.entry);

  @override
  void initState() {
    super.initState();
    _hover = _computeHover();
    widget.hoverRow.addListener(_onHoverChanged);
  }

  @override
  void didUpdateWidget(_RowBand old) {
    super.didUpdateWidget(old);
    if (!identical(old.hoverRow, widget.hoverRow)) {
      old.hoverRow.removeListener(_onHoverChanged);
      widget.hoverRow.addListener(_onHoverChanged);
    }
    _hover = _computeHover();
  }

  @override
  void dispose() {
    widget.hoverRow.removeListener(_onHoverChanged);
    super.dispose();
  }

  void _onHoverChanged() {
    final next = _computeHover();
    if (next != _hover) {
      setState(() => _hover = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c0 = RehlswTheme.of(context);
    final kit = c0.kit;
    final selected = widget.selected;
    final hover = _hover;
    final band = selected || hover;
    // a kit skin: the ListRow part across the whole row (skip Rest in 2003 so translucent lists never double-composite)
    if (kit != null) {
      if (!band && kit.pixelArt) {
        return const SizedBox.shrink();
      }
      return KitBox(
        key: band ? rowBandKey : null,
        set: 'ListRow',
        pick: kit.pick('ListRow', <String, String>{'State': listRowState(selected: selected, hover: hover)})!,
      );
    }
    // One band across the whole row, inset like the design (ListRow: fill inset 4, radius 4).
    if (band) {
      final m = RehlswTheme.metricsOf(context);
      return Padding(
        key: rowBandKey,
        padding: EdgeInsets.symmetric(horizontal: m.spaceRowInset),
        child: DecoratedBox(
          decoration: BoxDecoration(color: selected ? c0.selection : c0.hover, borderRadius: BorderRadius.circular(m.radiusRow)),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// The number cell of a row (05 L0c), at the place of the # column and drawn as the row draws its cells.
class _RowNumber extends StatelessWidget {
  const _RowNumber({
    required this.entry,
    required this.number,
    required this.selected,
    required this.colors,
    required this.metrics,
    required this.text,
    required this.listScale,
    required this.width,
    required this.height,
  });

  final ListRow entry;
  final int number;
  final bool selected;
  final RehlswColors colors;
  final RehlswMetrics metrics;
  final RehlswTextStyles text;
  final double listScale;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c0 = colors;
    final kit = c0.kit;
    final c = strongSelection(c0) && selected ? onStrongSelection(c0) : c0;
    final m = metrics;
    final t = text;
    final lx6 = (m.px(6) * listScale).roundToDouble();
    final f = entry.rec;
    final (dimRow, _) = rowDim(online: entry.online, asked: entry.asked, players: entry.total, slots: f.max);
    final textColor = dimRow ? c.textMuted : c.text;
    final classic = kit != null;
    return IgnorePointer(
      child: _CellBox(
        width: width,
        height: height,
        padLeft: classic ? 4.0 : m.spaceCellPad,
        padRight: classic ? 2.0 : lx6,
        alignRight: !classic,
        yOffset: classic ? 1.0 : 0.0,
        child: Label(
          '$number',
          style: classic ? t.list : t.listSecondary,
          color: selected ? textColor : c.textSecondary,
          raw: true,
        ),
      ),
    );
  }
}

class _ClassicSortArrow extends CustomPainter {
  const _ClassicSortArrow({required this.ascending, required this.color});
  static final Paint _paint = Paint();
  static final Path _path = Path();
  final bool ascending;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    _path.reset();
    if (ascending) {
      _path
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
    } else {
      _path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close();
    }
    _paint.color = color;
    canvas.drawPath(_path, _paint);
  }

  @override
  bool shouldRepaint(_ClassicSortArrow old) => old.ascending != ascending || old.color != color;
}

/// The rows' clip above the list's foot (05 L34b): nothing is drawn under the Preview tab.
class _AboveFoot extends CustomClipper<Rect> {
  const _AboveFoot(this.foot);
  final double foot;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width, math.max(0, size.height - foot));

  @override
  bool shouldReclip(_AboveFoot old) => old.foot != foot;
}

/// Hosts [ServerList] and filters [ServersModel.rowsTick] so pure in-place [ServersModel.rowTouched]
/// updates on off-screen rows do not rebuild the list, header, or visible rows.
class _ServerListHost extends StatefulWidget {
  const _ServerListHost({required this.controller, required this.builder});

  final ServerListController controller;
  final WidgetBuilder builder;

  @override
  State<_ServerListHost> createState() => _ServerListHostState();
}

class _ServerListHostState extends State<_ServerListHost> {
  int _seenStructureGen = -1;
  int _seenTouchGen = -1;

  void _attach(ServerListController ctl) {
    ctl.addListener(_onGeneral);
    ctl.model.addListener(_onGeneral);
    ctl.ui.addListener(_onGeneral);
    GeoService.instance.addListener(_onGeneral);
    ResizeWatch.instance.active.addListener(_onGeneral);
    ctl.model.rowsTick.addListener(_onRowsTick);
  }

  void _detach(ServerListController ctl) {
    ctl.removeListener(_onGeneral);
    ctl.model.removeListener(_onGeneral);
    ctl.ui.removeListener(_onGeneral);
    GeoService.instance.removeListener(_onGeneral);
    ResizeWatch.instance.active.removeListener(_onGeneral);
    ctl.model.rowsTick.removeListener(_onRowsTick);
  }

  @override
  void initState() {
    super.initState();
    _seenStructureGen = widget.controller.model.viewStructureGen;
    _seenTouchGen = widget.controller.model.touchGen;
    _attach(widget.controller);
  }

  @override
  void didUpdateWidget(_ServerListHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _detach(oldWidget.controller);
      _attach(widget.controller);
      _seenStructureGen = widget.controller.model.viewStructureGen;
      _seenTouchGen = widget.controller.model.touchGen;
    }
  }

  @override
  void dispose() {
    _detach(widget.controller);
    super.dispose();
  }

  void _onGeneral() {
    if (!mounted) return;
    _seenStructureGen = widget.controller.model.viewStructureGen;
    _seenTouchGen = widget.controller.model.touchGen;
    setState(() {});
  }

  void _onRowsTick() {
    if (!mounted) return;
    final ctl = widget.controller;
    final m = ctl.model;
    final structGen = m.viewStructureGen;
    if (structGen != _seenStructureGen) {
      _seenStructureGen = structGen;
      _seenTouchGen = m.touchGen;
      setState(() {});
      return;
    }
    final curTouchGen = m.touchGen;
    if (curTouchGen == _seenTouchGen) {
      // Direct rowsTick from viewport/quick refresh or cancel without rowTouched: always repaint.
      setState(() {});
      return;
    }
    final rows = ctl.rows;
    final start = ctl.firstRow.clamp(0, rows.length);
    final end = math.min(rows.length, start + ctl.visibleRows + 2);
    var anyVisible = false;
    for (var i = start; i < end; i++) {
      if (rows[i].touchGen > _seenTouchGen) {
        anyVisible = true;
        break;
      }
    }
    _seenTouchGen = curTouchGen;
    if (anyVisible) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    _seenStructureGen = widget.controller.model.viewStructureGen;
    _seenTouchGen = widget.controller.model.touchGen;
    return widget.builder(context);
  }
}

/// Flattened single-RenderObject table cell combining fixed sizing, padding, alignment, vertical pixel offset,
/// narrow-column minimum layout width, and optional clipping without 4-5 nested wrapper widgets.
class _CellBox extends SingleChildRenderObjectWidget {
  const _CellBox({
    required this.width,
    required this.height,
    this.padLeft = 0.0,
    this.padRight = 0.0,
    this.padTop = 0.0,
    this.alignRight = false,
    this.alignTop = false,
    this.expandWidth = false,
    this.yOffset = 0.0,
    this.minChildWidth,
    this.clip = false,
    super.child,
  });

  final double width;
  final double height;
  final double padLeft;
  final double padRight;
  final double padTop;
  final bool alignRight;
  final bool alignTop;
  final bool expandWidth;
  final double yOffset;
  final double? minChildWidth;
  final bool clip;

  @override
  _RenderCellBox createRenderObject(BuildContext context) => _RenderCellBox(
    width,
    height,
    padLeft,
    padRight,
    padTop,
    alignRight,
    alignTop,
    expandWidth,
    yOffset,
    minChildWidth,
    clip,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderCellBox renderObject) {
    renderObject
      ..cellWidth = width
      ..cellHeight = height
      ..padLeft = padLeft
      ..padRight = padRight
      ..padTop = padTop
      ..alignRight = alignRight
      ..alignTop = alignTop
      ..expandWidth = expandWidth
      ..yOffset = yOffset
      ..minChildWidth = minChildWidth
      ..clip = clip;
  }
}

class _RenderCellBox extends RenderShiftedBox {
  _RenderCellBox(
    this._width,
    this._height,
    this._padLeft,
    this._padRight,
    this._padTop,
    this._alignRight,
    this._alignTop,
    this._expandWidth,
    this._yOffset,
    this._minChildWidth,
    this._clip,
  ) : super(null);

  double _width;
  double _height;
  double _padLeft;
  double _padRight;
  double _padTop;
  bool _alignRight;
  bool _alignTop;
  bool _expandWidth;
  double _yOffset;
  double? _minChildWidth;
  bool _clip;

  set cellWidth(double v) {
    if (_width != v) {
      _width = v;
      markNeedsLayout();
    }
  }

  set cellHeight(double v) {
    if (_height != v) {
      _height = v;
      markNeedsLayout();
    }
  }

  set padLeft(double v) {
    if (_padLeft != v) {
      _padLeft = v;
      markNeedsLayout();
    }
  }

  set padRight(double v) {
    if (_padRight != v) {
      _padRight = v;
      markNeedsLayout();
    }
  }

  set padTop(double v) {
    if (_padTop != v) {
      _padTop = v;
      markNeedsLayout();
    }
  }

  set alignRight(bool v) {
    if (_alignRight != v) {
      _alignRight = v;
      markNeedsLayout();
    }
  }

  set alignTop(bool v) {
    if (_alignTop != v) {
      _alignTop = v;
      markNeedsLayout();
    }
  }

  set expandWidth(bool v) {
    if (_expandWidth != v) {
      _expandWidth = v;
      markNeedsLayout();
    }
  }

  set yOffset(double v) {
    if (_yOffset != v) {
      _yOffset = v;
      markNeedsLayout();
    }
  }

  set minChildWidth(double? v) {
    if (_minChildWidth != v) {
      _minChildWidth = v;
      markNeedsLayout();
    }
  }

  set clip(bool v) {
    if (_clip != v) {
      _clip = v;
      markNeedsPaint();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(Size(_width, _height));

  @override
  void performLayout() {
    size = constraints.constrain(Size(_width, _height));
    final c = child;
    if (c == null) {
      return;
    }
    final contentW = _minChildWidth != null && size.width < _minChildWidth! ? _minChildWidth! : size.width;
    final innerW = math.max(0.0, contentW - _padLeft - _padRight);
    final innerH = math.max(0.0, size.height - _padTop);
    c.layout(
      BoxConstraints(
        minWidth: _expandWidth ? innerW : 0.0,
        maxWidth: innerW,
        minHeight: 0.0,
        maxHeight: innerH,
      ),
      parentUsesSize: true,
    );
    final dx = _alignRight ? (contentW - _padRight - c.size.width) : _padLeft;
    final dy = _alignTop ? _padTop : ((size.height - c.size.height) / 2.0 + _yOffset);
    (c.parentData! as BoxParentData).offset = Offset(dx, dy);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) {
      return;
    }
    if (_clip) {
      context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        (ctx, off) => ctx.paintChild(c, off + (c.parentData! as BoxParentData).offset),
      );
    } else {
      context.paintChild(c, offset + (c.parentData! as BoxParentData).offset);
    }
  }
}
