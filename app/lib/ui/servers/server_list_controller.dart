part of 'server_list.dart';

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
        if ((rec.queue > 0 || r.bots > 0) && playersW < playersCap) {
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
