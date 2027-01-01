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
import '../classic/pixel_parts.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/resize_watch.dart';
import 'country_flag.dart';

/// Column of the list: id, title, design width, sort key of the core (null: not sortable).
class ColumnSpec {
  const ColumnSpec(this.id, this.title, this.width, [this.sort]);
  final String id;
  final String title;
  final double width;
  final String? sort;
}

const List<ColumnSpec> serverColumns = <ColumnSpec>[
  ColumnSpec('#', '#', 26, '#'),
  ColumnSpec('lock', '', 22),
  ColumnSpec('Servers', 'Servers', 236, 'servers'),
  ColumnSpec('Game', 'Game', 100, 'game'),
  ColumnSpec('Mode', 'Mode', 56, 'mode'),
  ColumnSpec('Players', 'Players', 154, 'players'),
  ColumnSpec('Map', 'Map', 104, 'map'),
  ColumnSpec('Latency', 'Latency', 70, 'latency'),
  ColumnSpec('Country', 'Country', 118, 'country'),
  ColumnSpec('Version', 'Version', 54, 'version'),
  ColumnSpec('IP address', 'IP address', 136, 'ip'),
  ColumnSpec('Anti-Cheat', 'Anti-Cheat', 88, 'anticheat'),
  ColumnSpec('AddOns', 'AddOns', 120, 'addons'),
  ColumnSpec('Limits', 'Limits', 110, 'limits'),
];

/// Optional metadata columns toggleable in the column context menu (never Ranking or Comment).
const Set<String> optionalColumnIds = UiSettings.optionalColumns;

/// Movable columns including optional GeoIP and server metadata columns.
const List<String> allMovableColumns = <String>[
  'Servers',
  'Game',
  'Mode',
  'Players',
  'Map',
  'Latency',
  'Country',
  'Version',
  'IP address',
  'Anti-Cheat',
  'AddOns',
  'Limits',
];

const String _extraColsKey = UiSettings.extraColsKey;
const String _allOrderKey = 'srv.order.all';

/// Enabled optional columns from settings (`Country` defaults on, others opt-in via column menu).
Set<String> enabledOptionalColumns(UiSettings ui) => ui.enabledOptionalColumns;

/// Persists visibility of an optional column (`Country`, `Anti-Cheat`, `AddOns`, `Limits`).
void setOptionalColumnShown(UiSettings ui, String id, bool shown, {VoidCallback? onSave}) {
  if (!optionalColumnIds.contains(id)) {
    return;
  }
  ui.setOptionalColumnShown(id, shown);
  onSave?.call();
}

/// Effective movable column order combining core `srv.order` and optional column ordering.
List<String> effectiveColumnOrder(UiSettings ui) {
  final rawAll = ui.settings.get(_allOrderKey);
  if (rawAll.isEmpty) {
    final legacy = List<String>.of(ui.columnOrder);
    if (legacy.isNotEmpty && !legacy.contains('Country')) {
      final lat = legacy.indexOf('Latency');
      if (lat >= 0) {
        legacy.insert(lat + 1, 'Country');
      } else {
        final ver = legacy.indexOf('Version');
        if (ver >= 0) {
          legacy.insert(ver, 'Country');
        }
      }
    }
    return legacy;
  }
  final out = <String>[];
  for (final id in rawAll.split(',').take(40)) {
    if (allMovableColumns.contains(id) && !out.contains(id)) {
      out.add(id);
    }
  }
  return out;
}

/// Moves any movable column (core or optional) to [target]'s position.
void moveAnyColumn(UiSettings ui, String id, String target, {VoidCallback? onSave}) {
  if (id == target || !allMovableColumns.contains(id) || !allMovableColumns.contains(target)) {
    return;
  }
  final cur = effectiveColumnOrder(ui);
  final order = <String>[...cur, for (final c in allMovableColumns) if (!cur.contains(c)) c];
  final to = order.indexOf(target);
  order
    ..remove(id)
    ..insert(to, id);
  ui.settings.set(_allOrderKey, order.join(','));
  ui.setColumnOrder(<String>[for (final c in order) if (UiSettings.movableColumns.contains(c)) c]);
  onSave?.call();
}

/// History's Version column (05 L22d, old app): the last join.
const ColumnSpec lastConnectedColumn = ColumnSpec('Version', 'Last connected', 54, 'version');

/// WARDOGS' IP address column: shows server Join Codes instead of IP:port.
const ColumnSpec joinCodeColumn = ColumnSpec('IP address', 'Join Code', 136, 'ip');

/// Columns a tab has: the Lists tab has no lock column (design window-extra-lists; Version shows there, 05 L25b);
/// History names its Version column Last connected (05 L22d); WARDOGS names its IP address column Join Code.
/// Without [queries] of its own (a page) the host measures no latency or live rules, so Latency, AddOns, and Limits are left out.
List<ColumnSpec> tabColumns(ServersTab tab, {bool includeOptional = false, bool joinCode = false, bool queries = hostHasQueries}) => <ColumnSpec>[
  for (final c in serverColumns)
    if ((includeOptional || !optionalColumnIds.contains(c.id)) &&
        !(tab == ServersTab.lists && c.id == 'lock') &&
        (queries || (c.id != 'Latency' && c.id != 'AddOns' && c.id != 'Limits')))
      tab == ServersTab.history && c.id == 'Version'
          ? lastConnectedColumn
          : (joinCode && c.id == 'IP address' ? joinCodeColumn : c),
];

/// Columns shown: the tab's columns without the hidden ones (column menu), in the user's [order] (L25: # and the lock
/// first, the rest as dragged, columns the order does not name in their own order after it); Servers always shows.
List<ColumnSpec> columnsFor(
  ServersTab tab, {
  Set<String> hidden = const <String>{},
  Set<String> extraShown = const <String>{},
  List<String> order = const <String>[],
  bool joinCode = false,
  bool queries = hostHasQueries,
}) {
  final shown = <ColumnSpec>[
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode, queries: queries))
      if (c.id == 'Servers' ||
          (!hidden.contains(c.id) && (!optionalColumnIds.contains(c.id) || extraShown.contains(c.id))))
        c,
  ];
  int rank(ColumnSpec c) {
    if (c.id == '#' || c.id == 'lock') {
      return -1;
    }
    final i = order.indexOf(c.id);
    // by id: a tab's own column (History's Last connected) is not the object of the table
    return i < 0 ? order.length + serverColumns.indexWhere((s) => s.id == c.id) : i;
  }

  // List.sort is not stable: ties (# and the lock) keep their place by their index
  final ranks = {for (var i = 0; i < shown.length; i++) shown[i].id: rank(shown[i]) * 100 + i};
  return shown..sort((a, b) => ranks[a.id]!.compareTo(ranks[b.id]!));
}

/// Names of the columns in the column menu (06 S0): the lock column is "Password".
String columnMenuName(ColumnSpec c) => c.id == 'lock' ? 'Password' : c.title;

/// The column menu of the server list (design window-extra-column-menu): every column of the tab with a check mark,
/// Servers stays (disabled), plus Fit column(s) to content and Reset column width.
List<MenuEntry> serverColumnMenu(
  ServersTab tab,
  UiSettings ui, {
  bool joinCode = false,
  bool queries = hostHasQueries,
  String? clickedColumn,
  VoidCallback? onFitColumn,
  VoidCallback? onFitAll,
  VoidCallback? onSave,
}) {
  final hidden = ui.hiddenColumns;
  final extra = enabledOptionalColumns(ui);
  return <MenuEntry>[
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode, queries: queries))
      MenuEntry(
        columnMenuName(c),
        key: ValueKey<String>('column:${c.id}'),
        checked: c.id == 'Servers' || (optionalColumnIds.contains(c.id) ? extra.contains(c.id) : !hidden.contains(c.id)),
        enabled: c.id != 'Servers',
        onTap: () {
          if (optionalColumnIds.contains(c.id)) {
            setOptionalColumnShown(ui, c.id, !extra.contains(c.id), onSave: onSave);
          } else {
            ui.setColumnShown(c.id, hidden.contains(c.id));
          }
        },
      ),
    const MenuEntry.separator(),
    MenuEntry(
      'Fit column to content',
      key: const ValueKey<String>('column:fit-one'),
      enabled: clickedColumn != null && onFitColumn != null,
      onTap: onFitColumn,
    ),
    MenuEntry(
      'Fit all columns to content',
      key: const ValueKey<String>('column:fit-all'),
      enabled: onFitAll != null,
      onTap: onFitAll,
    ),
    MenuEntry('Reset column width', key: const ValueKey<String>('column:reset'), onTap: ui.resetColumnWidths),
  ];
}

/// Formats [rows] as tab-separated values (TSV) across the visible data columns (for multi-row clipboard copy).
String formatServerRowsTsv(List<ListRow> rows, ServersModel model, List<ColumnSpec> cols) {
  final dataCols = <ColumnSpec>[
    for (final c in cols)
      if (c.id != '#' && c.id != 'lock') c,
  ];
  String cellOf(ListRow r, ColumnSpec col) => switch (col.id) {
    'Servers' => Q3Text.plain(r.row.name).trim(),
    'Game' => model.gameCellOf(r),
    'Mode' => listModeFor(r.rec),
    'Players' => r.row.playersWithQueue,
    'Map' => r.row.displayMap,
    'Latency' => r.shownPing > 0 ? '${r.shownPing} ms' : (r.online ? '-' : 'no answer'),
    'Version' => model.tab == ServersTab.history ? model.lastConnectedOf(r) : listVersionFor(r.rec),
    'IP address' => r.address,
    'Country' => model.countryCellOf(r),
    'Anti-Cheat' => model.antiCheatCellOf(r),
    'AddOns' => model.addonsCellOf(r),
    'Limits' => model.limitsCellOf(r),
    _ => '',
  };
  final sb = StringBuffer();
  for (final r in rows) {
    sb.writeln([for (final col in dataCols) cellOf(r, col).replaceAll('\t', ' ').replaceAll('\r', '').replaceAll('\n', ' ')].join('\t'));
  }
  return sb.toString().trimRight();
}

const double minColumnWidth = 20;

/// Marks the hover and selection band of a row (one shape across all cells).
const Key rowBandKey = ValueKey<String>('row-band');

/// Tooltip of the Players header (design window-extra-players-tooltip).
const String playersTip = 'Bright: humans, dim: bots';

/// View state of the list: first row, rows that fit, column widths while dragging.
class ServerListController extends ChangeNotifier {
  ServerListController(this.model, this.ui)
      : _seenScrollResetGen = model.scrollResetGen,
        _lastTabGame = (model.tab, model.game) {
    last = this;
  }

  /// The newest controller (measurement runs scroll it, `core/perf_probe.dart`).
  static ServerListController? last;

  /// Rows built so far (the resize guard test counts them per drag step).
  static int rowBuilds = 0;

  final ServersModel model;
  final UiSettings ui;
  int firstRow = 0;
  int visibleRows = 1;

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    if (identical(last, this)) {
      last = null;
    }
    super.dispose();
  }
  double _textScale = 1;
  double _zoom = 1;

  /// Horizontal offset of header and rows when the columns are wider than the list (05 L25).
  double scrollX = 0;

  /// Farthest [scrollX] of the last layout.
  double maxX = 0;

  /// Width of every column plus the empty room after them.
  double contentWidth(List<ColumnSpec> cols, double room) => cols.fold<double>(room, (a, c) => a + width(c.id));

  void scrollXTo(double x, double max) {
    final v = x.clamp(0.0, math.max(0.0, max)).roundToDouble();
    if (v != scrollX) {
      scrollX = v;
      notifyListeners();
    }
  }

  double _numberMin = 0;

  /// Widths the shown texts need (Mode, Version, Game, Map), measured once per list and text size.
  Map<String, double> _fit = const {};
  Object? _fitFor;

  /// Width of the list and its columns (L25: Servers takes what the others leave, at least 160 px times the list scale).
  double _viewWidth = 0;
  List<ColumnSpec> _cols = serverColumns;

  /// While the window's size is dragged: the width the columns keep (rows are not built again at every step); null else.
  double? frozenView;

  /// The width the rows and columns are laid out for now.
  double get viewWidth => _viewWidth;

  (ServersTab, String, String, String, String, String, bool, bool)? _colsCacheKey;
  List<ColumnSpec>? _colsCacheVal;

  /// Cached columns for the current tab and UiSettings column configuration.
  List<ColumnSpec> currentColumns() {
    final s = ui.settings;
    final extraHas = s.ini.containsKey(_extraColsKey);
    final isWardogs = model.isWardogsGame;
    final key = (
      model.tab,
      s.get('srv.hide'),
      s.get('srv.ip'),
      s.get('srv.order'),
      s.get(_allOrderKey),
      s.get(_extraColsKey),
      extraHas,
      isWardogs,
    );
    if (_colsCacheVal != null && _colsCacheKey == key) {
      return _colsCacheVal!;
    }
    _colsCacheKey = key;
    return _colsCacheVal = columnsFor(
      model.tab,
      hidden: ui.hiddenColumns,
      extraShown: enabledOptionalColumns(ui),
      order: effectiveColumnOrder(ui),
      joinCode: isWardogs,
    );
  }

  String? _uiColsRaw;
  Map<String, double> _uiColsMap = const <String, double>{};

  Map<String, double> _currentUiWidths() {
    final raw = ui.settings.get('srv.cols');
    if (_uiColsRaw == raw) {
      return _uiColsMap;
    }
    _uiColsRaw = raw;
    return _uiColsMap = ui.columnWidths;
  }

  String? _widthCacheColsRaw;
  ServersTab? _widthCacheTab;

  void layout(double width, List<ColumnSpec> cols) {
    final double nextViewWidth;
    if (ResizeWatch.instance.active.value && _viewWidth > 0) {
      frozenView ??= _viewWidth;
      nextViewWidth = frozenView!;
    } else {
      frozenView = null;
      nextViewWidth = width;
    }
    final colsRaw = ui.settings.get('srv.cols');
    if (_widthCache != null &&
        nextViewWidth == _viewWidth &&
        identical(cols, _cols) &&
        colsRaw == _widthCacheColsRaw &&
        model.tab == _widthCacheTab) {
      return;
    }
    _viewWidth = nextViewWidth;
    _cols = cols;
    _widthCache = null;
  }

  Map<String, double>? _drag;

  List<ListRow> get rows => model.view;
  int get maxFirst => math.max(0, rows.length - visibleRows);

  /// Classic look (2003): the old app's fixed column widths, Servers takes the rest, and the scroll bar
  /// always stands beside the rows.
  bool classic = false;

  /// 2003: one bar from the top of the column titles to the bottom of the list, drawn by the list itself.
  bool barOutside = false;

  /// The scroll bar's lane is there: rows overflow, or always in a classic look.
  bool get laneOn => classic || maxFirst > 0;

  static const Map<String, double> classicWidths = <String, double>{
    '#': 27,
    'lock': 14,
    'Game': 95,
    'Mode': 102,
    'Players': 75,
    'Map': 110,
    'Latency': 53,
    'Version': 79,
    'IP address': 139,
  };

  /// [textScale]: default widths (zoom times the preset's list text); [zoom]: the empty room after the last column.
  void configure({
    required double textScale,
    required double numberMin,
    double zoom = 1,
    bool classic = false,
    bool barOutside2003 = false,
  }) {
    if (this.classic == classic &&
        barOutside == barOutside2003 &&
        _textScale == textScale &&
        _zoom == zoom &&
        _numberMin == numberMin) {
      return;
    }
    this.classic = classic;
    barOutside = barOutside2003;
    _textScale = textScale;
    _zoom = zoom;
    _numberMin = numberMin;
    _widthCache = null;
  }

  final Map<String, double> _widths = <String, double>{};
  final Map<String, double> _fitWide = <String, double>{};
  Expando<bool> _fitSeen = Expando<bool>();
  (double?, String?, FontWeight?)? _widthStyleKey;

  /// Caps of the fitted widths (design px).
  static const Map<String, double> fitMax = {'Mode': 150, 'Version': 210, 'Game': 200, 'Map': 160};

  /// Measures the distinct texts of the fitted columns (at most 5000 rows) when the list or the text changed.
  void fitTo(TextStyle style, double pad, double scale) {
    // the face a zoomed page draws in place of the pixel face has other widths
    final styleKey = (style.fontSize, PixelFont.isPixel(style) && PixelFont.smooth ? PixelFont.smoothFamily : style.fontFamily, style.fontWeight);
    final key = (identityHashCode(rows), rows.length, styleKey, model.tab, model.game, pad, scale, classic);
    if (key == _fitFor) {
      return;
    }
    // L0 (4 ms a frame with 10,000 rows): while the same rows grow (a streaming scan, answers) or a filter shortens them, only
    // records not seen yet are measured; keep measured string widths whenever the font style did not change.
    final old = _fitFor;
    final sameStyle = styleKey == _widthStyleKey;
    final grow =
        old is (int, int, (double?, String?, FontWeight?), ServersTab, String, double, double, bool) &&
        sameStyle &&
        old.$4 == model.tab &&
        old.$5 == model.game &&
        old.$6 == pad &&
        old.$7 == scale &&
        old.$8 == classic;
    _fitFor = key;
    if (!sameStyle || _widths.length > 20000) {
      _widthStyleKey = styleKey;
      _widths.clear();
    }
    if (!grow) {
      _fitWide.clear();
      _fitSeen = Expando<bool>();
    }
    final isHistory = model.tab == ServersTab.history;
    final needMode = !classic;
    final needMap = !classic || model.isL4d2Game || model.isHllGame || model.tab != ServersTab.internet;
    const needGame = true;
    final modeCap = (fitMax['Mode']! * scale).roundToDouble() - pad;
    final verCap = ((isHistory ? 160.0 : fitMax['Version']!) * scale).roundToDouble() - pad;
    final classicGameMax = classic && !isHistory ? 136.0 : fitMax['Game']!;
    final gameCap = (classicGameMax * scale).roundToDouble() - pad;
    final mapCap = (fitMax['Map']! * scale).roundToDouble() - pad;

    var modeW = _fitWide['Mode'] ?? 0.0;
    var verW = _fitWide['Version'] ?? 0.0;
    var gameW = _fitWide['Game'] ?? 0.0;
    var mapW = _fitWide['Map'] ?? 0.0;
    var playersW = _fitWide['Players'] ?? 0.0;
    final playersCap = (196.0 * scale).roundToDouble();

    final resolved = PixelFont.resolve(style);
    double measure(String s) {
      if (s.isEmpty) {
        return 0.0;
      }
      final cached = _widths[s];
      if (cached != null) {
        return cached;
      }
      final tp = TextPainter(
        // a pixel look: its own face, as the rows draw it (13 S22)
        text: TextSpan(text: s, style: resolved),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final x = tp.width;
      tp.dispose();
      return _widths[s] = x;
    }

    if ((needMode && modeW < modeCap) ||
        verW < verCap ||
        (needGame && gameW < gameCap) ||
        (needMap && mapW < mapCap) ||
        playersW < playersCap) {
      final limit = math.min(rows.length, 5000);
      for (var i = 0; i < limit; i++) {
        final r = rows[i];
        final rec = r.rec;
        if (_fitSeen[rec] == true) {
          continue;
        }
        _fitSeen[rec] = true;
        if (needMode && modeW < modeCap) {
          final w = measure(listModeFor(rec));
          if (w > modeW) {
            modeW = w;
          }
        }
        if (verW < verCap) {
          final w = measure(isHistory ? model.lastConnectedOf(r) : listVersionFor(rec));
          if (w > verW) {
            verW = w;
          }
        }
        if (needGame && gameW < gameCap) {
          final w = measure(model.gameCellOf(r));
          if (w > gameW) {
            gameW = w;
          }
        }
        if (needMap && mapW < mapCap && (!classic || r.row.displayMap != rec.map)) {
          final w = measure(r.row.displayMap);
          if (w > mapW) {
            mapW = w;
          }
        }
        if ((rec.queue > 0 || rec.bots > 0) && playersW < playersCap) {
          // the room beside the text: the capacity bar, in a classic look the cell's edges only
          final w = measure(r.row.playersWithQueue) + (classic ? 10.0 : (56.0 * scale).roundToDouble());
          if (w > playersW) {
            playersW = w;
          }
        }
        if ((!needMode || modeW >= modeCap) &&
            verW >= verCap &&
            (!needGame || gameW >= gameCap) &&
            (!needMap || mapW >= mapCap) &&
            playersW >= playersCap) {
          break;
        }
      }
    }
    // 05 L22d: Last connected ("Yesterday 18:15 (12x)") may grow wider than a version; its title shows whole too, with the
    // room of the sort mark (05 L22e)
    if (isHistory) {
      verW = math.max(verW, measure(tr(lastConnectedColumn.title)) + 14);
    }
    _fitWide['Mode'] = modeW;
    _fitWide['Version'] = verW;
    _fitWide['Game'] = gameW;
    _fitWide['Map'] = mapW;
    _fitWide['Players'] = playersW;
    double cap(String k) {
      if (k == 'Version' && isHistory) return 160;
      if (k == 'Game' && classic && !isHistory) return 136;
      return fitMax[k]!;
    }
    final nextFit = <String, double>{
      for (final k in fitMax.keys)
        if (!classic || (_fitWide[k] ?? 0) > 0)
          k: math.min(((_fitWide[k] ?? 0) + pad).ceilToDouble(), (cap(k) * scale).roundToDouble()),
      if (playersW > 0) 'Players': math.min(playersW.ceilToDouble(), playersCap),
    };
    var fitChanged = nextFit.length != _fit.length;
    if (!fitChanged) {
      for (final e in nextFit.entries) {
        if (_fit[e.key] != e.value) {
          fitChanged = true;
          break;
        }
      }
    }
    if (fitChanged) {
      _fit = nextFit;
      _widthCache = null;
    }
  }

  /// Share of extra horizontal window width given to each flexible, un-dragged column.
  static const Map<String, double> _growWeight = <String, double>{
    'Servers': 0.40,
    'Game': 0.18,
    'Map': 0.16,
    'Mode': 0.10,
    'IP address': 0.10,
    'Players': 0.06,
  };

  static const Map<String, double> _designWidths = <String, double>{
    '#': 26,
    'lock': 22,
    'Servers': 236,
    'Game': 100,
    'Mode': 56,
    'Players': 154,
    'Map': 104,
    'Latency': 70,
    'Version': 54,
    'IP address': 136,
    'Country': 118,
    'Anti-Cheat': 88,
    'AddOns': 120,
    'Limits': 110,
  };

  Map<String, double>? _widthCache;
  bool _narrowViewport = false;

  /// True when the current modern viewport is narrower than the un-shrunk columns plus trailing filler.
  bool get narrowViewport {
    _ensureWidthCache();
    return _narrowViewport;
  }

  double _baseWidth(String id) {
    final specW = _designWidths[id] ?? serverColumns.firstWhere((s) => s.id == id).width;
    final design = (specW * _textScale).roundToDouble();
    final kept = _drag?[id] ?? _currentUiWidths()[id];
    final w = kept ?? math.max(design, _fit[id] ?? 0);
    return id == '#' ? math.max(w, _numberMin) : w;
  }

  Map<String, double> _ensureWidthCache() {
    final colsRaw = ui.settings.get('srv.cols');
    final existing = _widthCache;
    if (existing != null && _widthCacheColsRaw == colsRaw && _widthCacheTab == model.tab) {
      return existing;
    }
    _widthCacheColsRaw = colsRaw;
    _widthCacheTab = model.tab;
    final uiWidths = _currentUiWidths();
    final out = <String, double>{};
    if (classic) {
      _narrowViewport = false;
      var others = 0.0;
      for (final c in _cols) {
        final id = c.id;
        if (id == 'Servers') {
          continue;
        }
        final kept = _drag?[id] ?? uiWidths[id];
        var w = kept ?? classicWidths[id] ?? _baseWidth(id);
        // Allow Version, Players (waiting queues), Map, and Game (capped at 136 px on classic Internet) to fit cleanly.
        if (kept == null &&
            (id == 'Version' ||
                id == 'Players' ||
                (id == 'Map' && (_fit['Map'] ?? 0) > 0) ||
                (id == 'Game' && (_fit['Game'] ?? 0) > 0))) {
          w = math.max(w, _fit[id] ?? 0);
        }
        out[id] = w;
        others += w;
      }
      final keptServers = _drag?['Servers'] ?? uiWidths['Servers'];
      out['Servers'] = keptServers != null || _viewWidth <= 0 ? (keptServers ?? 236) : math.max(60, _viewWidth - others);
      return _widthCache = out;
    }
    final bases = <String, double>{};
    var rawTotal = 0.0;
    var wSum = 0.0;
    for (final c in _cols) {
      final id = c.id;
      final b = _baseWidth(id);
      bases[id] = b;
      rawTotal += b;
      final gw = _growWeight[id];
      if (gw != null && (_drag?[id] ?? uiWidths[id]) == null) {
        wSum += gw;
      }
    }
    final trailPad = (78 * _zoom).roundToDouble();
    final extra = _viewWidth - (rawTotal + trailPad);
    _narrowViewport = _viewWidth > 0 && extra < 0;
    if (extra >= 0 || _viewWidth <= 0) {
      for (final c in _cols) {
        final id = c.id;
        final base = bases[id]!;
        final kept = _drag?[id] ?? uiWidths[id];
        if (kept != null || _viewWidth <= 0) {
          out[id] = base;
        } else {
          final weight = _growWeight[id];
          out[id] = weight == null || wSum <= 0 ? base : (base + extra * (weight / wSum)).floorToDouble();
        }
      }
    } else {
      // Narrow viewport: omit trailing filler and shrink flexible un-dragged Servers, Game, and Mode proportionally
      // down to readable floors so Players stays visible at 1020 px.
      final deficit = math.max(0.0, rawTotal - _viewWidth);
      final floors = <String, double>{
        'Servers': (160 * _textScale).roundToDouble(),
        'Game': (96 * _textScale).roundToDouble(),
        'Mode': (56 * _textScale).roundToDouble(),
      };
      final slack = <String, double>{};
      var totalSlack = 0.0;
      if (deficit > 0) {
        for (final entry in floors.entries) {
          final id = entry.key;
          final base = bases[id];
          if (base != null && (_drag?[id] ?? uiWidths[id]) == null && base > entry.value) {
            final s = base - entry.value;
            slack[id] = s;
            totalSlack += s;
          }
        }
      }
      for (final c in _cols) {
        final id = c.id;
        final base = bases[id]!;
        final s = slack[id];
        if (s != null && totalSlack > 0) {
          final cut = math.min(s, (deficit * (s / totalSlack)).ceilToDouble());
          out[id] = math.max(floors[id]!, base - cut).floorToDouble();
        } else {
          out[id] = base;
        }
      }
    }
    return _widthCache = out;
  }

  /// Width a column is drawn with: dragged, kept (`srv.cols`), or the scaled design/fitted width plus a proportional
  /// share of extra window width when resized wider.
  double width(String id) {
    final cached = _ensureWidthCache()[id];
    if (cached != null) {
      return cached;
    }
    return _baseWidth(id);
  }

  // L25: a column title dragged onto another (old app: 6 px of travel starts it; # and the lock never move)
  String? _dragFrom;
  double _dragStart = 0;
  bool _swallowTap = false;

  /// The title being dragged and the pointer's x in the header, while a drag runs (skins draw the mark).
  String? dragColumn;
  double dragX = 0;

  /// The column whose title lies under [x] (header coordinates, the sideways scroll counted); null: none.
  String? columnAt(double x, List<ColumnSpec> cols) {
    var left = -scrollX;
    for (final c in cols) {
      final w = width(c.id);
      if (x >= left && x < left + w) {
        return c.id;
      }
      left += w;
    }
    return null;
  }

  /// Where a drop at [x] puts the dragged column: the movable column under it, else the first or the last one.
  String? dropTarget(double x, List<ColumnSpec> cols) {
    final movable = <ColumnSpec>[for (final c in cols) if (allMovableColumns.contains(c.id)) c];
    if (movable.isEmpty) {
      return null;
    }
    final at = columnAt(x, cols);
    if (at != null && allMovableColumns.contains(at)) {
      return at;
    }
    return at == null && x > 0 ? movable.last.id : movable.first.id;
  }

  /// The left edge of [id]'s title in the header.
  double leftOf(String id, List<ColumnSpec> cols) {
    var left = -scrollX;
    for (final c in cols) {
      if (c.id == id) {
        return left;
      }
      left += width(c.id);
    }
    return left;
  }

  /// Where the mark of a drop on [to] stands: the dragged column takes [to]'s place, so a move to the right lands after it.
  double dropMark(String to, List<ColumnSpec> cols) {
    final ids = <String>[for (final c in cols) c.id];
    final from = dragColumn;
    final right = from != null && ids.indexOf(from) < ids.indexOf(to);
    return leftOf(to, cols) + (right ? width(to) : 0);
  }

  void titleDown(double x, List<ColumnSpec> cols) {
    _swallowTap = false;
    final at = columnAt(x, cols);
    // a press on a column edge is the width drag
    final edge = cols.any((c) => (leftOf(c.id, cols) + width(c.id) - x).abs() <= 4);
    _dragFrom = at != null && !edge && allMovableColumns.contains(at) ? at : null;
    _dragStart = x;
  }

  void titleMove(double x) {
    final from = _dragFrom;
    if (from == null || (dragColumn == null && (x - _dragStart).abs() <= 6)) {
      return;
    }
    dragColumn = from;
    dragX = x;
    notifyListeners();
  }

  void titleUp(double x, List<ColumnSpec> cols) {
    final from = dragColumn;
    _dragFrom = null;
    if (from == null) {
      return;
    }
    dragColumn = null;
    _swallowTap = true;
    final to = dropTarget(x, cols);
    if (to != null) {
      moveAnyColumn(ui, from, to, onSave: model.settingsChanged);
    }
    notifyListeners();
  }

  void titleCancel() {
    _dragFrom = null;
    if (dragColumn != null) {
      dragColumn = null;
      notifyListeners();
    }
  }

  /// A click on a title sorts by it; the click that ends a drag does not.
  void sortTap(String sort) {
    if (_swallowTap) {
      _swallowTap = false;
      return;
    }
    model.sortBy(sort);
  }

  void resize(String id, double w) {
    _drag ??= Map<String, double>.of(ui.columnWidths);
    _drag![id] = math.max(minColumnWidth, w);
    _widthCache = null;
    notifyListeners();
  }

  void endResize() {
    final d = _drag;
    if (d != null) {
      _drag = null;
      _widthCache = null;
      ui.setColumnWidths(d);
    }
  }

  /// Measures the fitted width of [colId] from its header title and up to [maxSample] visible/loaded rows.
  double measureColumnContentWidth(String colId, TextStyle style, {double pad = 16, int maxSample = 500}) {
    if (colId == 'lock') {
      return classic ? 18.0 : 22.0;
    }
    final resolved = PixelFont.resolve(style);
    double measure(String s) {
      if (s.isEmpty) {
        return 0.0;
      }
      final tp = TextPainter(
        text: TextSpan(text: s, style: resolved),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final w = tp.width;
      tp.dispose();
      return w;
    }

    final col = currentColumns().where((c) => c.id == colId).firstOrNull ??
        serverColumns.where((c) => c.id == colId).firstOrNull;
    // Reserve space for header title + sort arrow.
    var maxW = col == null ? 0.0 : measure(tr(col.title)) + 18.0;
    final limit = math.min(rows.length, maxSample);
    final start = rows.length > maxSample ? math.max(0, firstRow - 50) : 0;
    final end = math.min(rows.length, start + limit);

    double extraLeading = 0.0;
    if (colId == 'Servers') {
      extraLeading = 26.0;
    } else if (colId == 'Country') {
      extraLeading = 24.0;
    } else if (colId == 'Players' && !classic) {
      extraLeading = 48.0;
    } else if (colId == 'Latency' && !classic) {
      extraLeading = 14.0;
    }

    if (colId == '#') {
      maxW = math.max(maxW, measure('${rows.length}'));
    } else {
      for (var i = start; i < end; i++) {
        final r = rows[i];
        final text = switch (colId) {
          'Servers' => Q3Text.plain(r.row.name).trim(),
          'Game' => model.gameCellOf(r),
          'Mode' => listModeFor(r.rec),
          'Players' => r.row.playersWithQueue,
          'Map' => r.row.displayMap,
          'Latency' => r.pending ? '...' : (!r.online ? 'no answer' : (r.shownPing > 0 ? '${r.shownPing} ms' : '-')),
          'Version' => model.tab == ServersTab.history ? model.lastConnectedOf(r) : listVersionFor(r.rec),
          'IP address' => r.address,
          'Country' => model.countryCellOf(r),
          'Anti-Cheat' => model.antiCheatCellOf(r),
          'AddOns' => model.addonsCellOf(r),
          'Limits' => model.limitsCellOf(r),
          _ => '',
        };
        if (text.isNotEmpty) {
          final w = measure(text) + extraLeading;
          if (w > maxW) {
            maxW = w;
          }
        }
      }
    }
    return (maxW + pad).ceilToDouble().clamp(minColumnWidth, 420.0);
  }

  /// Auto-fits a single column [colId] to its header and visible row contents.
  void fitColumnToContent(String colId, TextStyle style, {double pad = 16, int maxSample = 500}) {
    final next = Map<String, double>.of(ui.columnWidths);
    next[colId] = measureColumnContentWidth(colId, style, pad: pad, maxSample: maxSample);
    _widthCache = null;
    ui.setColumnWidths(next);
    notifyListeners();
  }

  /// Auto-fits every visible column to its header and visible row contents.
  void fitAllColumnsToContent(TextStyle style, {double pad = 16, int maxSample = 500}) {
    final next = Map<String, double>.of(ui.columnWidths);
    for (final col in currentColumns()) {
      next[col.id] = measureColumnContentWidth(col.id, style, pad: pad, maxSample: maxSample);
    }
    _widthCache = null;
    ui.setColumnWidths(next);
    notifyListeners();
  }

  bool _pendingScrollSelected = false;

  int _firstRowFor(int index) {
    var f = firstRow;
    if (index < f) {
      f = index;
    } else if (index >= f + visibleRows) {
      f = index - visibleRows + 1;
    }
    return f.clamp(0, maxFirst);
  }

  /// Scrolls so row [index] is within the visible viewport.
  void ensureVisible(int index) {
    final l = rows;
    if (l.isEmpty || index < 0 || index >= l.length) {
      return;
    }
    final f = _firstRowFor(index);
    if (f != firstRow) {
      firstRow = f;
      model.setScroll(f);
      model.setViewport(firstRow, visibleRows);
      rememberAnchor();
      notifyListeners();
    }
  }

  /// Scrolls the selected row into view now and after the next layout.
  void scrollToSelected() {
    _pendingScrollSelected = true;
    final sel = model.selected;
    if (sel != null) {
      final i = rows.indexOf(sel);
      if (i >= 0) {
        ensureVisible(i);
      }
    }
  }

  void scrollRows(int delta) => scrollTo(firstRow + delta);

  void scrollTo(int first) {
    final f = first.clamp(0, maxFirst);
    if (f != firstRow) {
      firstRow = f;
      model.setScroll(f);
      model.setViewport(firstRow, visibleRows);
      // the new place is the anchor at once: rows changing before the next layout keep it (05 L0)
      rememberAnchor();
      notifyListeners();
    }
  }

  void setVisible(int n) {
    final lane = maxFirst > 0;
    visibleRows = math.max(1, n);
    if ((maxFirst > 0) != lane) {
      // known only in the rows' layout: the columns gain or lose the lane's room in the next frame (05 L34)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_gone) {
          notifyListeners();
        }
      });
    }
    if (_pendingScrollSelected) {
      _pendingScrollSelected = false;
      final sel = model.selected;
      if (sel != null) {
        final i = rows.indexOf(sel);
        if (i >= 0) {
          final f = _firstRowFor(i);
          if (f != firstRow) {
            firstRow = f;
            model.setScroll(f);
          }
          model.setViewport(firstRow, visibleRows);
          return;
        }
      }
    }
    firstRow = firstRow.clamp(0, maxFirst);
    model.setViewport(firstRow, visibleRows);
  }

  // 05 L0: while rows stream in and the order changes, the selected row (else the top row) stays where it is on the screen.
  List<ListRow>? _lastView;
  ListRow? _anchor;
  int _anchorOffset = 0;
  int _seenScrollResetGen;
  (ServersTab, String) _lastTabGame;

  /// The order the last view had (tab, column, direction): another one on the same tab is a sort by the user.
  (ServersTab, String, bool)? _lastSort;

  /// A new view: the first row follows the anchor row (rows keep their objects through a scan). After a sort by the
  /// user (05 L25c) the chosen row stays on screen, and with none chosen the list shows the start of the new order.
  void reanchor() {
    final v = rows;
    final sort = (model.tab, model.sortColumn, model.sortAsc);
    final tabGame = (model.tab, model.game);
    final resetGen = model.scrollResetGen;
    if (resetGen != _seenScrollResetGen) {
      final gameChanged = tabGame != _lastTabGame;
      _seenScrollResetGen = resetGen;
      _lastTabGame = tabGame;
      _lastView = v;
      _lastSort = sort;
      if (!gameChanged) {
        final sel = model.selected;
        final a = _anchor;
        final selIdx = sel == null ? -1 : v.indexOf(sel);
        if (selIdx >= 0) {
          firstRow = identical(a, sel) ? math.max(0, selIdx - _anchorOffset) : _firstRowFor(selIdx);
          return;
        }
        if (a != null) {
          final aIdx = v.indexOf(a);
          if (aIdx >= 0) {
            firstRow = math.max(0, aIdx - _anchorOffset);
            return;
          }
        }
      }
      firstRow = 0;
      _anchor = null;
      _anchorOffset = 0;
      model.setScroll(0);
      model.setViewport(0, visibleRows);
      return;
    }
    if (tabGame.$1 != _lastTabGame.$1) {
      _lastTabGame = tabGame;
      _lastView = v;
      _lastSort = sort;
      _anchor = null;
      _anchorOffset = 0;
      return;
    }
    _lastTabGame = tabGame;
    final old = _lastSort;
    final sorted = old != null && old.$1 == sort.$1 && old != sort;
    _lastSort = sort;
    if (identical(v, _lastView) && !sorted) {
      return;
    }
    final had = _lastView != null;
    _lastView = v;
    if (_pendingScrollSelected) {
      return;
    }
    final prevFirst = firstRow;
    final a = _anchor;
    if (sorted) {
      final sel = model.selected;
      final i = sel == null ? -1 : v.indexOf(sel);
      if (i < 0) {
        firstRow = 0;
      } else if (identical(a, sel)) {
        // it was on screen: it keeps its place there
        firstRow = math.max(0, i - _anchorOffset);
      } else {
        firstRow = _firstRowFor(i);
      }
      if (DebugLog.enabled && firstRow != prevFirst) {
        DebugLog.log(
          'ui',
          'reanchor game=${model.debugGameKey} first=$prevFirst->$firstRow anchor=${(sel ?? a)?.key ?? 'none'} reason=sort',
        );
      }
      return;
    }
    if (!had || a == null) {
      return;
    }
    if (firstRow == 0 && model.selected == null) {
      return;
    }
    final guess = firstRow + _anchorOffset;
    final int i;
    if (guess >= 0 && guess < v.length && identical(v[guess], a)) {
      i = guess;
    } else {
      i = v.indexOf(a);
    }
    if (i >= 0) {
      firstRow = math.max(0, i - _anchorOffset);
      if (DebugLog.enabled && firstRow != prevFirst) {
        DebugLog.log(
          'ui',
          'reanchor game=${model.debugGameKey} first=$prevFirst->$firstRow anchor=${a.key} reason=anchor',
        );
      }
    }
  }

  /// After a layout: the place the list stands at is the tab's kept position (05 L25d), whatever moved the list; an
  /// empty list (a start before its rows, a filter with no match) says nothing about the place.
  void keepPlace() {
    if (rows.isNotEmpty && model.scroll[model.tab] != firstRow) {
      model.setScroll(firstRow);
    }
  }

  /// After a layout: the selected row when it is on the screen, else the top row (or no anchor at row 0).
  void rememberAnchor() {
    final v = rows;
    final sel = model.selected;
    if (sel != null) {
      for (var i = firstRow; i < firstRow + visibleRows && i < v.length; i++) {
        if (identical(v[i], sel)) {
          _anchor = sel;
          _anchorOffset = i - firstRow;
          return;
        }
      }
    }
    if (firstRow == 0) {
      _anchor = null;
      _anchorOffset = 0;
      return;
    }
    _anchor = firstRow < v.length ? v[firstRow] : null;
    _anchorOffset = 0;
  }

  /// A typed letter or digit: the next row whose name starts with it, after the chosen one, round (05 L31a, one rule
  /// with menus and lists: [ServersModel.nextByLetter]); false: none.
  bool jumpTo(String ch) {
    final r = model.nextByLetter(ch);
    final i = r == null ? -1 : rows.indexOf(r);
    if (i < 0) {
      return false;
    }
    model.select(r!);
    ensureVisible(i);
    rememberAnchor();
    return true;
  }

  /// Moves the selection by [delta] rows and keeps it in view; [extend] (Shift) selects from the anchor to there (L31).
  void moveSelection(int delta, {bool extend = false}) {
    final l = rows;
    if (l.isEmpty) {
      return;
    }
    final sel = model.selected;
    final cur = sel == null ? -1 : l.indexOf(sel);
    final next = (cur + delta).clamp(0, l.length - 1);
    firstRow = _firstRowFor(next);
    model.setScroll(firstRow);
    model.setViewport(firstRow, visibleRows);
    if (extend) {
      model.selectRange(l[next]);
    } else {
      model.select(l[next]);
    }
    // a row answering before the next layout (the details band asks the new row) must not pull the list back
    rememberAnchor();
  }
}

/// What the list asks the window to do.
class ServerListActions {
  const ServerListActions({this.onSelect, this.onOpen, this.onMenu, this.onCopy, this.onPaste, this.onDelete, this.onUndo, this.onEmptyMenu});

  /// Primary click on a row (used on Desktop to refresh when Preview is closed).
  final void Function(ListRow row)? onSelect;

  /// Right click below the rows (L19b): the list menu at the global position.
  final void Function(Offset at)? onEmptyMenu;

  /// Double click or Enter: connect.
  final void Function(ListRow row)? onOpen;

  /// Right click: the row menu at the global position.
  final void Function(ListRow row, Offset at)? onMenu;
  final void Function(ListRow row)? onCopy;
  final VoidCallback? onPaste;
  final void Function(ListRow row)? onDelete;
  final VoidCallback? onUndo;
}

/// Compact column subset for tablet viewports (680..1023px) so rows fit cleanly inside 768px.
List<ColumnSpec> tabletColumnsFor(ServersTab tab, {bool joinCode = false}) {
  final showGame = tab == ServersTab.lists || tab == ServersTab.history;
  final allowed = <String>{
    'lock',
    'Servers',
    if (showGame) 'Game',
    'Map',
    'Players',
    'Country',
    'Version',
  };
  final byId = <String, ColumnSpec>{
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode))
      if (allowed.contains(c.id)) c.id: c,
  };
  const order = <String>['lock', 'Servers', 'Game', 'Map', 'Players', 'Country', 'Version'];
  return <ColumnSpec>[
    for (final id in order)
      if (byId[id] case final ColumnSpec col) col,
  ];
}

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
                      child: IgnorePointer(
                        child: ListenableBuilder(
                          listenable: controller.model.progressTick,
                          builder: (context, _) {
                            final hint = emptyOf?.call() ?? empty;
                            if ((hint ?? '').isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Center(
                              child: Padding(
                                padding: EdgeInsets.all(m.px(24)),
                                child: (busy || (controller.model.scanning && (controller.model.tab == ServersTab.lan || (controller.model.tab == ServersTab.internet && controller.model.game.isNotEmpty))))
                                    ? BusyText(hint!, style: t.body.copyWith(color: c.textMuted))
                                    // 13 S22c: the look's face, a pixel face on whole pixels
                                    : PText(
                                        hint!,
                                        textAlign: TextAlign.center,
                                        style: t.body.copyWith(color: c.textMuted),
                                      ),
                              ),
                            );
                          },
                        ),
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

/// Server name with its red colour runs (^1); one line clipped, or wrapped ([wrap], details band).
class ServerName extends StatelessWidget {
  const ServerName(
    this.raw, {
    super.key,
    required this.style,
    required this.color,
    required this.red,
    this.white,
    this.wrap = false,
    this.tidy = false,
    this.ellipsis = false,
    this.caretCodes = true,
    this.wholeWidth = true,
  });

  /// One line ending in "..." when long (the band title, 06 S0).
  final bool ellipsis;

  /// List form: padding trimmed, blank runs collapsed (the details keep the full name).
  final bool tidy;

  /// Parse Quake-style caret color codes (`^1`..`^7`, `^xRGB`); false preserves literal `^` characters.
  final bool caretCodes;

  /// Rounds width up to whole pixels for sibling alignment; false in fixed-width row cells.
  final bool wholeWidth;

  final String raw;
  final TextStyle style;
  final Color color;
  final Color red;

  /// Colour of text after the code 7 (classic looks: white as the old app drew it); null: [color].
  final Color? white;
  final bool wrap;

  static final Map<(String, bool, bool, bool), List<(String, String?)>> _runCache = <(String, bool, bool, bool), List<(String, String?)>>{};
  static const int _runCacheMax = 4096;

  static bool _isCleanPlain(String s) {
    final len = s.length;
    if (len == 0) {
      return true;
    }
    var prevBlank = true;
    for (var i = 0; i < len; i++) {
      final ch = s.codeUnitAt(i);
      if (ch == 0x09 || ch == 0xA0) {
        return false;
      }
      final blank = ch == 0x20;
      if (blank && prevBlank) {
        return false;
      }
      prevBlank = blank;
    }
    return !prevBlank;
  }

  static List<(String, String?)> _cachedRuns(String raw, {required bool keepWhite, required bool tidy, required bool caretCodes}) {
    final key = (raw, keepWhite, tidy, caretCodes);
    final hit = _runCache[key];
    if (hit != null) {
      return hit;
    }
    final safe = TextSafe.stripControls(raw);
    final List<(String, String?)> res;
    if (!caretCodes || !safe.contains('^')) {
      if (safe.isEmpty) {
        res = const <(String, String?)>[];
      } else if (!tidy || _isCleanPlain(safe)) {
        res = <(String, String?)>[(safe, null)];
      } else {
        res = tidyRuns(<(String, String?)>[(safe, null)]);
      }
    } else {
      final all = nameRuns(safe, keepWhite: keepWhite);
      res = tidy ? tidyRuns(all) : all;
    }
    if (_runCache.length >= _runCacheMax) {
      _runCache.remove(_runCache.keys.first);
    }
    return _runCache[key] = res;
  }

  @override
  Widget build(BuildContext context) {
    final runs = _cachedRuns(raw, keepWhite: white != null, tidy: tidy, caretCodes: caretCodes);
    final pixel = PixelFont.isPixel(style);
    final st = pixel ? PixelFont.resolve(style) : style;
    final overflow = ellipsis ? TextOverflow.ellipsis : TextOverflow.clip;
    final Widget text;
    if (runs.isEmpty) {
      text = Text(
        '',
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: color),
      );
    } else if (runs.length == 1) {
      final r = runs[0];
      final runColor = r.$2 == '1' ? red : (r.$2 == '7' && white != null ? white! : color);
      text = Text(
        r.$1,
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: runColor),
      );
    } else {
      text = Text.rich(
        TextSpan(
          children: <InlineSpan>[
            for (final r in runs)
              TextSpan(
                text: r.$1,
                style: r.$2 == '1'
                    ? TextStyle(color: red)
                    : (r.$2 == '7' && white != null ? TextStyle(color: white) : null),
              ),
          ],
        ),
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: color),
      );
    }
    // 13 S95c: a whole number of pixels wide, as a Label
    return pixel ? PixelSnap(down: PixelFont.halfLead(st), child: text) : (wholeWidth ? WholeWidth(child: text) : text);
  }
}

/// The list form of a name: leading and trailing blanks gone, runs of blanks as one (colours kept).
List<(String, String?)> tidyRuns(List<(String, String?)> runs) {
  final out = <(String, String?)>[];
  var lastBlank = true;
  for (final (text, code) in runs) {
    final sb = StringBuffer();
    for (final ch in text.runes) {
      final blank = ch == 0x20 || ch == 0x09 || ch == 0xA0;
      if (blank && lastBlank) {
        continue;
      }
      sb.writeCharCode(blank ? 0x20 : ch);
      lastBlank = blank;
    }
    if (sb.isNotEmpty) {
      out.add((sb.toString(), code));
    }
  }
  while (out.isNotEmpty && out.last.$1.endsWith(' ')) {
    final (t, c) = out.removeLast();
    final cut = t.trimRight();
    if (cut.isNotEmpty) {
      out.add((cut, c));
      break;
    }
  }
  return out;
}

final RegExp _listVersionProtoRx = RegExp(r'\s*\(P\d{1,9}\)$');
final RegExp _listVersionRehldsWonRx = RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false);

/// The Version column: the version without its protocol ("1.36 (P71)" -> "1.36", any length: L25a); the details show it in full.
String listVersion(String v) {
  if (v.isEmpty || v.codeUnitAt(v.length - 1) != 0x29) {
    return v;
  }
  final s = v.replaceFirst(_listVersionProtoRx, '');
  return s.isEmpty ? v : s;
}

/// Consistent Version cell text for a server record.
/// Always shows the announced server version (never `reHLDSWON ...`),
/// stripping GoldSrc `/Stdio`, cleaning recognized Quake 2 compiler banners,
/// and appending `(WON/Steam)` only when crossplay is active.
String listVersionFor(ServerRecord f) {
  final v = effectiveRecordVersion(f);
  final String rawClean;
  if (!v.contains('(')) {
    rawClean = v.trim();
  } else {
    final stripped = listVersion(v).replaceAll(_listVersionRehldsWonRx, '').trim();
    rawClean = listVersion(stripped);
  }
  var clean = stripStdioVersion(rawClean);
  if (f.game == 'Quake 2' || f.gameKey == 'quake2') {
    clean = cleanQ2Version(clean);
  }
  final display = (clean == 'P0' || clean == '(P0)') ? '' : clean;
  final rw = f.rehldsWon;
  if (rw != null && rw.isCrossplay) {
    return display.isNotEmpty ? '$display (WON/Steam)' : 'WON/Steam';
  }
  return display;
}

/// Mode cell text: suppresses redundant `sv_won_gamedesc` strings that only repeat `sv_won_baseversion`.
String listModeFor(ServerRecord f) {
  final m = f.mode.trim();
  if (m.isEmpty) {
    return '';
  }
  final rw = f.rehldsWon;
  if (rw != null && rw.baseVersion.isNotEmpty) {
    final low = m.toLowerCase();
    if (low == rw.baseVersion.trim().toLowerCase() ||
        low == rw.baseVersionNormalized.toLowerCase() ||
        low == formatWonBaseVersion(rw.baseVersion).toLowerCase()) {
      return '';
    }
  }
  return f.mode;
}

/// Splits a Q3 name into colour runs (`^N` starts a run, `^^` is not a code): text and colour digit (null = default).
List<(String, String?)> nameRuns(String name, {bool keepWhite = false}) {
  // a doubled code (^^77) is cleaned once first, as the Quake 3 browser draws it (02 rule 37a)
  final raw = Q3Text.shown(TextSafe.stripControls(name));
  final runs = <(String, String?)>[];
  final buf = StringBuffer();
  String? code;
  var i = 0;
  while (i < raw.length) {
    final ch = raw[i];
    // 02 rule 37: "^" and a printable character other than "^" is a code.
    final n = Q3Text.codeLength(raw, i);
    if (n > 0) {
      if (buf.isNotEmpty) {
        runs.add((buf.toString(), code));
        buf.clear();
      }
      final c = raw[i + 1];
      // [keepWhite]: code 7 stays a run of its own (classic looks draw it white, the old app did); ^xRGB the default
      code = (n > 2 || c == '0' || (c == '7' && !keepWhite)) ? null : c;
      i += n;
      continue;
    }
    if (i == raw.length - 1 && raw.length > 1 && raw.codeUnitAt(i) == 0x5E && raw.codeUnitAt(i - 1) != 0x5E) {
      i++;
      continue;
    }
    buf.write(ch);
    i++;
  }
  if (buf.isNotEmpty) {
    runs.add((buf.toString(), code));
  }
  return runs;
}

/// A text with one to three dots after it, moving while a search runs. The room of three dots is kept, so the text
/// stands still. Tests draw three dots (no timer).
class BusyText extends StatefulWidget {
  const BusyText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<BusyText> createState() => _BusyTextState();
}

class _BusyTextState extends State<BusyText> {
  static const bool _test = bool.fromEnvironment('FLUTTER_TEST');
  Timer? _timer;
  int _n = _test ? 3 : 1;

  @override
  void initState() {
    super.initState();
    if (!_test) {
      _timer = Timer.periodic(const Duration(milliseconds: 450), (_) => setState(() => _n = _n % 3 + 1));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = tr(widget.text).replaceFirst(RegExp(r'[ .]+$'), '');
    return PText.rich(
      TextSpan(
        text: t,
        children: <InlineSpan>[
          TextSpan(text: '.' * _n),
          TextSpan(text: '.' * (3 - _n), style: const TextStyle(color: Color(0x00000000))),
        ],
      ),
      textAlign: TextAlign.center,
      style: widget.style,
    );
  }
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
