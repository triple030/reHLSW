import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show GestureDisposition, OneSequenceGestureRecognizer, PointerScrollEvent, kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/host_caps.dart';
import '../../core/lang.dart' show tr;
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'server_list.dart';

/// A column of a band table: [width] 0 takes the rest.
class BandColumn {
  const BandColumn(this.title, this.width, {this.right = false, this.sorted = false, this.tip, this.fitMax, this.fill = false});
  final String title;

  /// Takes the width left in the panel unless dragged (Cvars Value).
  final bool fill;

  /// The width at start; with [fitMax] the least, grown to the longest text up to [fitMax] (06 S8, never stretched).
  final double width;
  final double? fitMax;
  final bool right;
  final bool sorted;
  final String? tip;
}

final RegExp _naturalRunsRx = RegExp(r'\d+|\D+');
final RegExp _startsWithDigitRx = RegExp(r'^\d');

/// Cells compared as a reader expects (06 S8b): runs of digits by their number, the rest without case; an empty cell
/// first.
int naturalCompare(String a, String b) {
  // two numbers (a score below zero too) by their value
  final an = double.tryParse(a.trim()), bn = double.tryParse(b.trim());
  if (an != null && bn != null) {
    return an.compareTo(bn);
  }
  final x = _naturalRunsRx.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final y = _naturalRunsRx.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    final pn = int.tryParse(p.length > 15 ? p.substring(0, 15) : p), qn = int.tryParse(q.length > 15 ? q.substring(0, 15) : q);
    final c = pn != null && qn != null && _startsWithDigitRx.hasMatch(p) && _startsWithDigitRx.hasMatch(q) ? pn.compareTo(qn) : p.compareTo(q);
    if (c != 0) {
      return c;
    }
  }
  return x.length.compareTo(y.length);
}

/// Per-row exit animation state for a collapsing row in [BandTable].
typedef BandRowExit = ({double opacity, double heightFactor});

/// Players and Cvars tables (06 S0, S8): ListHeader 18 and list rows 17 like the server list; one left edge (x 0) for header
/// text, row text and underline; the last column flush right, ending 14 px before the edge (6 px gap, the 8 px scroll
/// track); no separator after the last column; only whole rows, the rest scrolls; a scroll bar only when rows overflow.
/// Right click on the header: the column menu; on an empty part: [onPanelMenu].
class BandTable extends StatefulWidget {
  const BandTable({
    super.key,
    required this.id,
    required this.ui,
    required this.columns,
    required this.rows,
    this.rowKeys,
    this.rowExits,
    this.rowSuffixes,
    this.suffixColumn = 0,
    this.hint,
    this.copyRow,
    this.extraRowMenu,
    this.rowMenu = const [],
    this.onPanelMenu,
  });

  final String id;
  final UiSettings ui;
  final List<BandColumn> columns;

  /// Cells: text, dim, colour codes drawn.
  final List<List<(String, bool, bool)>> rows;

  /// Optional stable row keys parallel to [rows] (preserved across column sorting).
  final List<String>? rowKeys;

  /// Optional per-row exit animation state parallel to [rows] (null list outside animation; null entry = live row).
  final List<BandRowExit?>? rowExits;

  /// Optional display-only suffixes parallel to [rows] appended to [suffixColumn] without affecting sort or copy.
  final List<String?>? rowSuffixes;

  /// Column index that receives [rowSuffixes] visually.
  final int suffixColumn;

  final String? hint;

  /// Ctrl+C: the text of one row (cells without colour codes); the selected rows go one per line.
  final String Function(List<String> cells)? copyRow;

  /// Optional extra menu items prepended at the top of the row context menu (e.g. RCON inline CVAR editor).
  final List<MenuEntry> Function(List<List<String>> selectedRows)? extraRowMenu;

  /// Row menu (06 S8): label and the text of one row; on several selected rows each entry copies all, one per line.
  final List<(String, String Function(List<String> cells))> rowMenu;
  final ValueChanged<Offset>? onPanelMenu;

  @override
  State<BandTable> createState() => BandTableState();
}

class BandTableState extends State<BandTable> {
  /// 06 S8b: the column the rows are sorted by (a place in [BandTable.columns]; -1: the order given, the column marked
  /// sorted shows it) and its direction; a click on a title sorts by it, a second click turns the direction.
  int _sortCol = -1;
  bool _asc = true;

  /// The title of the sorted column: the columns of a table change with the server (Team, Deaths, Ping), so the place
  /// alone is not the column; a column that is no more there ends the sort.
  String _sortTitle = '';

  /// [_sortCol] kept on its column: the same title, else the order given.
  void _keepSort() {
    if (_sortCol < 0) {
      return;
    }
    final cols = widget.columns;
    if (_sortCol < cols.length && cols[_sortCol].title == _sortTitle) {
      return;
    }
    _sortCol = cols.indexWhere((c) => c.title == _sortTitle);
  }
  List<List<(String, bool, bool)>>? _sorted;
  List<int>? _sortedOrder;
  Object? _sortedOf;
  (int, bool)? _sortedBy;
  List<String> _lastNonExitKeys = const <String>[];
  Object? _lastNonExitRowsRef;
  Object? _lastNonExitRowKeysRef;
  List<int>? _lastNonExitOrderRef;
  Map<String, int>? _frozenExitOrder;
  List<String>? _cachedKeys;
  Object? _cachedKeysRowsRef;
  Object? _cachedKeysExplicitRef;
  List<int>? _cachedKeysOrderRef;
  bool _exitLayoutFrozen = false;
  double? _frozenExitW;
  double? _frozenExitH;
  double _frozenExitLane = 0.0;
  double _lastNonExitLane = 0.0;
  final Map<int, double> _frozenFitLongest = <int, double>{};

  List<String> _rawKeyList(List<List<(String, bool, bool)>> given, List<int>? order) {
    final explicit = widget.rowKeys;
    final n = <String, int>{};
    final len = order?.length ?? given.length;
    return <String>[
      for (var i = 0; i < len; i++)
        () {
          final orig = order == null ? i : order[i];
          final k = explicit != null && orig < explicit.length
              ? explicit[orig]
              : (given[orig].isEmpty ? '' : given[orig].first.$1);
          final c = (n[k] ?? 0) + 1;
          n[k] = c;
          return c == 1 ? k : '$k\u0000$c';
        }(),
    ];
  }

  void _ensureSorted() {
    final given = widget.rows;
    _keepSort();
    if (widget.rowExits != null) {
      if (_frozenExitOrder == null && _lastNonExitKeys.isNotEmpty) {
        _frozenExitOrder = <String, int>{
          for (var i = 0; i < _lastNonExitKeys.length; i++) _lastNonExitKeys[i]: i,
        };
      }
      final frozen = _frozenExitOrder;
      if (frozen != null && frozen.isNotEmpty) {
        if (_sorted != null && identical(_sortedOf, given) && _sortedBy == (-2, _asc)) {
          return;
        }
        final origKeys = _rawKeyList(given, null);
        final order = List<int>.generate(given.length, (i) => i)
          ..sort((a, b) {
            final pa = frozen[origKeys[a]] ?? (1000000 + a);
            final pb = frozen[origKeys[b]] ?? (1000000 + b);
            final cmp = pa.compareTo(pb);
            return cmp != 0 ? cmp : a.compareTo(b);
          });
        _sortedOrder = order;
        _sorted = <List<(String, bool, bool)>>[for (final i in order) given[i]];
        _sortedOf = given;
        _sortedBy = (-2, _asc);
        _frozenExitOrder = <String, int>{
          for (var i = 0; i < order.length; i++) origKeys[order[i]]: i,
        };
        return;
      }
    } else {
      _frozenExitOrder = null;
    }
    if (_sortCol < 0) {
      _sorted = null;
      _sortedOrder = null;
      _sortedOf = null;
      _sortedBy = null;
      if (widget.rowExits == null) {
        if (!identical(_lastNonExitRowsRef, given) ||
            !identical(_lastNonExitRowKeysRef, widget.rowKeys) ||
            _lastNonExitOrderRef != null) {
          _lastNonExitKeys = _rawKeyList(given, null);
          _lastNonExitRowsRef = given;
          _lastNonExitRowKeysRef = widget.rowKeys;
          _lastNonExitOrderRef = null;
        }
      } else {
        final origKeys = _rawKeyList(given, null);
        _frozenExitOrder = <String, int>{for (var i = 0; i < origKeys.length; i++) origKeys[i]: i};
      }
      return;
    }
    if (_sorted != null && identical(_sortedOf, given) && _sortedBy == (_sortCol, _asc)) {
      if (widget.rowExits == null &&
          (!identical(_lastNonExitRowsRef, given) ||
              !identical(_lastNonExitRowKeysRef, widget.rowKeys) ||
              !identical(_lastNonExitOrderRef, _sortedOrder))) {
        _lastNonExitKeys = _rawKeyList(given, _sortedOrder);
        _lastNonExitRowsRef = given;
        _lastNonExitRowKeysRef = widget.rowKeys;
        _lastNonExitOrderRef = _sortedOrder;
      }
      return;
    }
    final k = _sortCol;
    String cellOf(int idx) {
      final r = given[idx];
      return k < r.length ? Q3Text.plain(r[k].$1) : '';
    }
    final order = List<int>.generate(given.length, (i) => i);
    // a stable sort: rows of equal cells keep the order given
    order.sort((a, b) {
      final c = naturalCompare(cellOf(a), cellOf(b));
      return c != 0 ? (_asc ? c : -c) : a.compareTo(b);
    });
    _sortedOrder = order;
    _sorted = <List<(String, bool, bool)>>[for (final i in order) given[i]];
    _sortedOf = given;
    _sortedBy = (_sortCol, _asc);
    if (widget.rowExits == null) {
      _lastNonExitKeys = _rawKeyList(given, order);
      _lastNonExitRowsRef = given;
      _lastNonExitRowKeysRef = widget.rowKeys;
      _lastNonExitOrderRef = order;
    } else {
      final keysNow = _rawKeyList(given, order);
      _frozenExitOrder = <String, int>{for (var i = 0; i < keysNow.length; i++) keysNow[i]: i};
    }
  }

  /// The rows as shown: the given ones, or sorted by the chosen title.
  List<List<(String, bool, bool)>> get _rows {
    _ensureSorted();
    return _sorted ?? widget.rows;
  }

  int _origIndex(int shownIndex) {
    final order = _sortedOrder;
    return order == null ? shownIndex : order[shownIndex];
  }

  BandRowExit? _exitForShown(int shownIndex) {
    final exits = widget.rowExits;
    if (exits == null) {
      return null;
    }
    final orig = _origIndex(shownIndex);
    return orig < exits.length ? exits[orig] : null;
  }

  bool _isExitingShown(int shownIndex) => _exitForShown(shownIndex) != null;

  double _heightFactorShown(int shownIndex) => _exitForShown(shownIndex)?.heightFactor.clamp(0.0, 1.0) ?? 1.0;

  /// The column a title shows as sorted.
  bool _isSorted(int col) {
    _keepSort();
    return _sortCol < 0 ? widget.columns[col].sorted : col == _sortCol;
  }

  /// A click on the title of [col]: sort by it, or turn the direction (06 S8b).
  void sortBy(int col) => setState(() {
    if (_sortCol == col) {
      _asc = !_asc;
    } else {
      _sortCol = col;
      _sortTitle = widget.columns[col].title;
      _asc = true;
    }
    _first = 0;
    _exitingKeysAboveFirst.clear();
    _frozenExitOrder = null;
    _lastNonExitKeys = const <String>[];
  });

  /// Where the header's last press went down (a click sorts, a drag on a column edge sizes).
  Offset? _headDown;
  /// Check runs: rows selected by their place, with or without the keyboard focus.
  void selectRows(Set<int> rows, {bool focus = false}) {
    final keys = _keys;
    setState(() {
      _sel
        ..clear()
        ..addAll([
          for (final i in rows)
            if (i >= 0 && i < keys.length && !_isExitingShown(i)) keys[i],
        ]);
    });
    if (focus) {
      _focus.requestFocus();
    }
  }

  /// Check runs: the row menu at [at] (global).
  void openRowMenu(Offset at) =>
      showMenuAt(context, at, <MenuEntry>[for (final (label, f) in widget.rowMenu) MenuEntry(label, onTap: () => _copy(f))], minWidth: 190);

  int _first = 0;
  final Set<String> _exitingKeysAboveFirst = <String>{};

  /// Sideways offset when the columns are wider than the table (05 L25).
  double _x = 0;
  final Map<String, double> _drag = <String, double>{};

  /// Selected rows by their key (first cell, "#2" for a second of the same text), the anchor of Shift, the focus.
  final Set<String> _sel = <String>{};
  String? _anchor;

  /// The row the arrow keys go on from: the last one clicked or reached.
  String? _cursor;

  /// Whole rows shown by the last layout.
  int _fit = 0;
  late final FocusNode _focus = FocusNode(debugLabel: 'band ${widget.id}', onKeyEvent: _keyEvent)..addListener(_focusChanged);

  /// A right click a row or the header took (the panel menu takes only the rest).
  bool _taken = false;

  void _focusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(BandTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rowExits != null && (_sel.isNotEmpty || _anchor != null || _cursor != null)) {
      final keys = _keys;
      final exitingKeys = <String>{
        for (var i = 0; i < keys.length; i++)
          if (_isExitingShown(i)) keys[i],
      };
      if (exitingKeys.isNotEmpty) {
        _sel.removeAll(exitingKeys);
        if (_anchor != null && exitingKeys.contains(_anchor)) {
          _anchor = null;
        }
        if (_cursor != null && exitingKeys.contains(_cursor)) {
          _cursor = null;
        }
      }
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<String> get _keys {
    final rows = _rows;
    final explicit = widget.rowKeys;
    final order = _sortedOrder;
    if (_cachedKeys != null &&
        identical(_cachedKeysRowsRef, rows) &&
        identical(_cachedKeysExplicitRef, explicit) &&
        identical(_cachedKeysOrderRef, order)) {
      return _cachedKeys!;
    }
    final built = _rawKeyList(widget.rows, order);
    _cachedKeys = built;
    _cachedKeysRowsRef = rows;
    _cachedKeysExplicitRef = explicit;
    _cachedKeysOrderRef = order;
    return built;
  }

  /// The cells of the selected rows in the order shown, colour codes taken out.
  List<List<String>> get _selected {
    final rows = _rows;
    final keys = _keys;
    return [
      for (var i = 0; i < rows.length; i++)
        if (!_isExitingShown(i) && _sel.contains(keys[i])) [for (final c in rows[i]) Q3Text.plain(c.$1)],
    ];
  }

  /// The raw cells of the selected rows preserving game colour codes (used by inline CVAR editing).
  List<List<String>> get _selectedRaw {
    final rows = _rows;
    final keys = _keys;
    return [
      for (var i = 0; i < rows.length; i++)
        if (!_isExitingShown(i) && _sel.contains(keys[i])) [for (final c in rows[i]) c.$1],
    ];
  }

  void _copy(String Function(List<String> cells) f) {
    final rows = _selected;
    if (rows.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: rows.map(f).join(String.fromCharCodes(const [13, 10])))));
    }
  }

  /// Ctrl+C copies, Ctrl+A selects all, Up and Down move the selection; with Shift they stretch it from the anchor.
  KeyEventResult _keyEvent(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (commandPressed) {
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyC && widget.copyRow != null) {
        _copy(widget.copyRow!);
        return KeyEventResult.handled;
      }
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyA) {
        final keys = _keys;
        setState(() {
          for (var i = 0; i < keys.length; i++) {
            if (!_isExitingShown(i)) {
              _sel.add(keys[i]);
            }
          }
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      _step(k == LogicalKeyboardKey.arrowDown ? 1 : -1, stretch: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The selection one row further; the row it reaches comes into view.
  void _step(int by, {required bool stretch}) {
    final keys = _keys;
    if (keys.isEmpty) {
      return;
    }
    if (widget.rowExits == null) {
      final from = _cursor == null ? -1 : keys.indexOf(_cursor!);
      final to = from < 0 ? (by > 0 ? 0 : keys.length - 1) : (from + by).clamp(0, keys.length - 1);
      final anchor = _anchor == null ? -1 : keys.indexOf(_anchor!);
      setState(() {
        _sel.clear();
        if (stretch && anchor >= 0) {
          _sel.addAll(keys.sublist(math.min(anchor, to), math.max(anchor, to) + 1));
        } else {
          _sel.add(keys[to]);
          _anchor = keys[to];
        }
        _cursor = keys[to];
        if (to < _first) {
          _first = to;
        } else if (_fit > 0 && to >= _first + _fit) {
          _first = to - _fit + 1;
        }
      });
      return;
    }
    final liveIndices = <int>[
      for (var i = 0; i < keys.length; i++)
        if (!_isExitingShown(i)) i,
    ];
    if (liveIndices.isEmpty) {
      return;
    }
    final fromShown = _cursor == null ? -1 : keys.indexOf(_cursor!);
    final fromPos = fromShown < 0 ? -1 : liveIndices.indexOf(fromShown);
    final toPos = fromPos < 0 ? (by > 0 ? 0 : liveIndices.length - 1) : (fromPos + by).clamp(0, liveIndices.length - 1);
    final to = liveIndices[toPos];
    final anchorShown = _anchor == null ? -1 : keys.indexOf(_anchor!);
    setState(() {
      _sel.clear();
      if (stretch && anchorShown >= 0 && !_isExitingShown(anchorShown)) {
        final lo = math.min(anchorShown, to);
        final hi = math.max(anchorShown, to);
        for (var i = lo; i <= hi; i++) {
          if (!_isExitingShown(i)) {
            _sel.add(keys[i]);
          }
        }
      } else {
        _sel.add(keys[to]);
        _anchor = keys[to];
      }
      _cursor = keys[to];
      if (to < _first) {
        _first = to;
      } else if (_fit > 0) {
        var units = 0.0;
        for (var j = _first; j <= to; j++) {
          units += _heightFactorShown(j);
        }
        if (units > _fit + 1e-6) {
          var acc = 0.0;
          var nextFirst = to;
          for (var j = to; j >= 0; j--) {
            final nextAcc = acc + _heightFactorShown(j);
            if (nextAcc > _fit + 1e-6 && j < to) {
              break;
            }
            acc = nextAcc;
            nextFirst = j;
          }
          _first = nextFirst;
        }
      }
    });
  }

  /// Click, Ctrl+click, Shift+click (as the server list, L31); a right click outside the selection selects that row alone.
  void _press(int i, PointerDownEvent e) {
    final keys = _keys;
    if (i < 0 || i >= keys.length || _isExitingShown(i)) {
      return;
    }
    final right = e.buttons == kSecondaryMouseButton;
    _taken = right;
    _focus.requestFocus();
    final k = keys[i];
    setState(() {
      _cursor = k;
      if (right) {
        if (!_sel.contains(k)) {
          _sel
            ..clear()
            ..add(k);
          _anchor = k;
        }
      } else if (HardwareKeyboard.instance.isShiftPressed && _anchor != null && keys.contains(_anchor)) {
        final a = keys.indexOf(_anchor!);
        final lo = math.min(a, i);
        final hi = math.max(a, i);
        _sel.clear();
        for (var idx = lo; idx <= hi; idx++) {
          if (!_isExitingShown(idx)) {
            _sel.add(keys[idx]);
          }
        }
      } else if (commandPressed) {
        _sel.contains(k) ? _sel.remove(k) : _sel.add(k);
        _anchor = k;
      } else {
        _sel
          ..clear()
          ..add(k);
        _anchor = k;
      }
    });
    if (right && (widget.rowMenu.isNotEmpty || widget.extraRowMenu != null)) {
      final extra = widget.extraRowMenu?.call(_selectedRaw) ?? const <MenuEntry>[];
      showMenuAt(context, e.position, <MenuEntry>[
        ...extra,
        if (extra.isNotEmpty && widget.rowMenu.isNotEmpty) const MenuEntry.separator(),
        for (final (label, f) in widget.rowMenu) MenuEntry(label, key: ValueKey<String>('band-menu:${widget.id}:$label'), onTap: () => _copy(f)),
      ], minWidth: 190);
    }
  }

  String _key(String col) => '${widget.id}.$col';

  /// Shown columns with their widths; the rest column takes what the others leave, the last one gives up 14 px.
  /// 06 S8: every column keeps its own width (dragged, kept, or its start width; a fitting column grows to
  /// its longest text up to its cap); extra width stays empty after the last column. Only when the columns do not fit the
  /// last one ends flush before the scroll lane ([reserve], 05 L34) and the fitting column gives way.
  List<(int, BandColumn, double)> _layout(
    double w,
    TextStyle body,
    TextStyle headBold,
    TextStyle? headKitStyle,
    double pad,
    double edge,
    double sortPad,
    double reserve,
  ) {
    final shown = <(int, BandColumn)>[
      for (var i = 0; i < widget.columns.length; i++)
        if (i == 0 || !widget.ui.hiddenTableColumns.contains(_key(widget.columns[i].title))) (i, widget.columns[i]),
    ];
    final lastPad = reserve > 0 ? math.max(edge, pad) : edge;
    final widths = <double>[];
    for (var idx = 0; idx < shown.length; idx++) {
      final (i, col) = shown[idx];
      final kept = _drag[col.title] ?? widget.ui.tableColumns[_key(col.title)];
      if (kept != null) {
        widths.add(kept);
        continue;
      }
      final sorted = _isSorted(i);
      final hStyle = headKitStyle ?? (sorted ? headBold : body);
      final pl = idx == 0 ? edge : pad;
      final pr = sorted ? sortPad : (idx == shown.length - 1 ? lastPad : pad);
      final headMin = (_textWidth(tr(col.title), hStyle) + pl + pr + 1).ceilToDouble();
      if (col.fitMax != null) {
        final longest = _longestWidth(i, body);
        final minW = math.max(col.width, headMin);
        widths.add((longest + 2 * pad).ceilToDouble().clamp(minW, math.max(minW, col.fitMax!)));
      } else {
        widths.add(math.max(col.width, headMin));
      }
    }
    // too wide: the fitting column (names, values; they end with an ellipsis) gives way down to 40 px; what is still too
    // wide scrolls sideways (05 L25)
    final aw = w - reserve;
    final used = widths.fold<double>(0, (a, b) => a + b);
    final fill = shown.indexWhere((x) => x.$2.fill && (_drag[x.$2.title] ?? widget.ui.tableColumns[_key(x.$2.title)]) == null);
    if (fill >= 0 && used < aw) {
      widths[fill] += (aw - used).floorToDouble();
    }
    final fit = shown.indexWhere((x) => x.$2.fitMax != null);
    if (used > aw && fit >= 0) {
      final fixedSum = used - widths[fit];
      final minFit = math.max(56.0, math.min(110.0, aw - fixedSum));
      widths[fit] = math.max(minFit, widths[fit] - (used - aw));
    }
    return [for (var i = 0; i < shown.length; i++) (shown[i].$1, shown[i].$2, widths[i])];
  }

  final Map<(String, TextStyle, bool), double> _measured = <(String, TextStyle, bool), double>{};
  final Map<int, ({Object rowsRef, Object? exitsRef, TextStyle style, bool smooth, double width})> _fitLongestCache =
      <int, ({Object rowsRef, Object? exitsRef, TextStyle style, bool smooth, double width})>{};

  double _longestWidth(int colIndex, TextStyle body) {
    final exits = widget.rowExits;
    if (exits != null && _exitLayoutFrozen) {
      final frozen = _frozenFitLongest[colIndex];
      if (frozen != null) {
        return frozen;
      }
    }
    final rows = _rows;
    final smooth = PixelFont.smooth;
    final hit = _fitLongestCache[colIndex];
    if (hit != null && identical(hit.rowsRef, rows) && identical(hit.exitsRef, exits) && hit.style == body && hit.smooth == smooth) {
      if (exits != null && _exitLayoutFrozen) {
        _frozenFitLongest[colIndex] = hit.width;
      }
      return hit.width;
    }
    var longest = 0.0;
    final limit = math.min(rows.length, 300);
    for (var ri = 0; ri < limit; ri++) {
      final r = rows[ri];
      if (colIndex < r.length) {
        final orig = _origIndex(ri);
        final exit = exits != null && orig < exits.length ? exits[orig] : null;
        final suffix = exit == null &&
                colIndex == widget.suffixColumn &&
                widget.rowSuffixes != null &&
                orig < widget.rowSuffixes!.length
            ? (widget.rowSuffixes![orig] ?? '')
            : '';
        final text = suffix.isEmpty ? Q3Text.plain(r[colIndex].$1) : '${Q3Text.plain(r[colIndex].$1)}$suffix';
        longest = math.max(longest, _textWidth(text, body));
      }
    }
    _fitLongestCache[colIndex] = (rowsRef: rows, exitsRef: exits, style: body, smooth: smooth, width: longest);
    if (exits != null && _exitLayoutFrozen) {
      _frozenFitLongest[colIndex] = longest;
    }
    return longest;
  }

  double _textWidth(String s, TextStyle style) {
    final smooth = PixelFont.smooth;
    final key = (s, style, smooth);
    final hit = _measured[key];
    if (hit != null) {
      return hit;
    }
    if (_measured.length >= 4096) {
      _measured.clear();
    }
    final tp = TextPainter(
      text: TextSpan(text: s, style: PixelFont.resolve(style)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final x = tp.width;
    tp.dispose();
    return _measured[key] = x;
  }

  /// Check runs: the column menu at [at] (global).
  void openColumnMenu(Offset at) => _columnMenu(at);

  void _columnMenu(Offset at) {
    final ui = widget.ui;
    showMenuAt(context, at, <MenuEntry>[
      for (var i = 0; i < widget.columns.length; i++)
        MenuEntry(
          widget.columns[i].title,
          key: ValueKey<String>('column:${widget.id}:${widget.columns[i].title}'),
          checked: i == 0 || !ui.hiddenTableColumns.contains(_key(widget.columns[i].title)),
          enabled: i != 0,
          onTap: () => ui.setTableColumnShown(_key(widget.columns[i].title), ui.hiddenTableColumns.contains(_key(widget.columns[i].title))),
        ),
      const MenuEntry.separator(),
      MenuEntry(
        'Reset column width',
        key: ValueKey<String>('column:${widget.id}:reset'),
        enabled: ui.tableColumns.keys.any((k) => k.startsWith('${widget.id}.')),
        onTap: () => ui.resetTableColumns(widget.id),
      ),
    ], minWidth: 190);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final rowH = m.rowList;
        // the fitting column gives way to the width left of a row lane first
        final l0 = scrollLaneOf(context);
        final kit = c.kit;
        final headKit = kit?.pick('ListHeader', const <String, String>{'State': 'Rest'})?.text(c, 'Label');
        final headKitStyle = headKit != null ? kitTextStyle(context, headKit, t.list) : null;
        final edge = kit != null ? BandWell.inset : 0.0;
        final rows = _rows;
        final hasExits = widget.rowExits != null;
        var effectiveUnits = rows.length.toDouble();
        if (hasExits) {
          effectiveUnits = 0.0;
          for (var i = 0; i < rows.length; i++) {
            effectiveUnits += _heightFactorShown(i);
          }
        }
        final rowsFit = math.max(0, ((box.maxHeight - m.rowHeader) / rowH).floor());
        if (!hasExits) {
          _exitLayoutFrozen = false;
          _frozenFitLongest.clear();
          _frozenExitW = null;
          _frozenExitH = null;
          _frozenExitLane = 0.0;
        } else if (!_exitLayoutFrozen || _frozenExitW != w || _frozenExitH != box.maxHeight) {
          _exitLayoutFrozen = true;
          _frozenExitW = w;
          _frozenExitH = box.maxHeight;
          _frozenFitLongest.clear();
          _frozenExitLane = (_lastNonExitLane > 0 || effectiveUnits > rowsFit + 1e-6) ? l0 : 0.0;
        }
        final reserveLane = hasExits ? _frozenExitLane : (effectiveUnits > rowsFit + 1e-6 ? l0 : 0.0);
        final cols = _layout(
          w,
          t.list,
          t.listBold,
          headKitStyle,
          m.spaceCellPad,
          edge,
          m.px(20),
          reserveLane,
        );
        final total = cols.fold<double>(0, (a, b) => a + b.$3);
        // 05 L34 / L25: each bar has its own lane while its side overflows: rows at the right, columns at the bottom
        var hLane = total > w ? l0 : 0.0;
        var fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
        var maxFirst = math.max(0, rows.length - fit);
        var maxScrollUnits = math.max(0.0, effectiveUnits - fit);
        final needScrollBar = hasExits ? maxScrollUnits > 1e-6 : maxFirst > 0;
        final lane = hasExits ? _frozenExitLane : (needScrollBar ? l0 : 0.0);
        if (!hasExits) {
          _lastNonExitLane = lane;
        }
        if (hLane == 0 && total > w - lane) {
          hLane = l0;
          fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
          maxFirst = math.max(0, rows.length - fit);
          maxScrollUnits = math.max(0.0, effectiveUnits - fit);
        }
        final viewW = math.max(0.0, w - lane);
        final aw = math.min(total, viewW);
        final maxX = math.max(0.0, total - viewW);
        _x = _x.clamp(0.0, maxX);
        final keys = _keys;
        if (_exitingKeysAboveFirst.isNotEmpty) {
          final keySet = keys.toSet();
          var vanished = 0;
          for (final k in _exitingKeysAboveFirst) {
            if (!keySet.contains(k)) {
              vanished++;
            }
          }
          if (vanished > 0) {
            _first = math.max(0, _first - vanished);
          }
        }
        _first = hasExits ? _first.clamp(0, math.max(0, rows.length - 1)) : _first.clamp(0, maxFirst);
        if (hasExits) {
          _exitingKeysAboveFirst
            ..clear()
            ..addAll(<String>[
              for (var i = 0; i < _first && i < keys.length; i++)
                if (_isExitingShown(i)) keys[i],
            ]);
        } else {
          _exitingKeysAboveFirst.clear();
        }
        _fit = fit;
        final count = hasExits ? 0 : math.min(fit, rows.length - _first);
        final viewH = fit * rowH;
        var animatedOffset = 0.0;
        if (hasExits && rows.isNotEmpty) {
          var prefixH = 0.0;
          for (var i = 0; i < _first; i++) {
            prefixH += rowH * _heightFactorShown(i);
          }
          final maxOffset = maxScrollUnits * rowH;
          animatedOffset = math.min(prefixH, maxOffset);
        }
        int rowIndexForUnits(double targetUnits) {
          if (targetUnits <= 1e-6 || rows.isEmpty) {
            return 0;
          }
          var acc = 0.0;
          for (var i = 0; i < rows.length; i++) {
            if (acc >= targetUnits - 1e-6) {
              return i;
            }
            acc += _heightFactorShown(i);
          }
          return rows.length - 1;
        }
        void scrollByRows(int delta) {
          if (delta == 0) {
            return;
          }
          if (hasExits) {
            if (maxScrollUnits <= 1e-6) {
              return;
            }
            final curUnits = animatedOffset / rowH;
            final nextUnits = (curUnits + delta).clamp(0.0, maxScrollUnits);
            final nextFirst = rowIndexForUnits(nextUnits);
            if (nextFirst != _first) {
              setState(() => _first = nextFirst);
            }
          } else if (maxFirst > 0) {
            setState(() => _first = (_first + delta).clamp(0, maxFirst));
          }
        }
        Widget cell(int k, String s, bool head, {bool dim = false, bool bold = false, bool codes = false, bool sel = false}) {
          final rc = sel && strongSelection(c) ? onStrongSelection(c) : c;
          final col = cols[k].$2;
          final first = k == 0, last = k == cols.length - 1;
          final style = head ? (headKitStyle ?? (bold ? t.listBold : t.list)) : t.list;
          final color = head
              ? (headKitStyle != null ? (style.color ?? rc.text) : (bold ? rc.text : rc.textSecondary))
              : (dim ? rc.textMuted : (first ? rc.text : rc.textSecondary));
          // a kit skin: the well's room moves into the first and last cells (BandWell.insetOf)
          final lastPad = lane > 0 ? math.max(edge, m.spaceCellPad) : edge;
          final pl = first ? edge : m.spaceCellPad;
          final pr = last ? (_isSorted(cols[k].$1) && head ? m.px(20) : lastPad) : (_isSorted(cols[k].$1) && head ? m.px(20) : m.spaceCellPad);
          Widget text = head || !codes
              ? Label(s, style: style, color: color, align: col.right ? TextAlign.right : TextAlign.left, raw: !head, ellipsis: true)
              : ServerName(s, style: t.list, color: color, red: rc.q3red, tidy: true, ellipsis: true);
          if (head && col.tip != null) {
            text = HoverTip(message: () => col.tip, child: text);
          }
          return SizedBox(
            width: cols[k].$3,
            height: head ? m.rowHeader : rowH,
            child: Padding(
              padding: EdgeInsets.only(left: pl, right: pr),
              child: Align(
                alignment: col.right ? Alignment.centerRight : Alignment.centerLeft,
                child: ClipRect(child: text),
              ),
            ),
          );
        }

        final header = Listener(
          key: ValueKey<String>('header:${widget.id}'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton) {
              _taken = true;
              _columnMenu(e.position);
            } else if (e.buttons == kPrimaryMouseButton) {
              _headDown = e.localPosition;
            }
          },
          // a click on a title sorts by its column (06 S8b, as the server list's titles); not a drag on a column edge
          onPointerUp: (e) {
            final down = _headDown;
            _headDown = null;
            if (down == null || (e.localPosition - down).distance > 4) {
              return;
            }
            var x = down.dx + _x;
            for (final (i, _, cw) in cols) {
              if (x < cw - 4) {
                if (x >= 3 || i == cols.first.$1) {
                  sortBy(i);
                }
                return;
              }
              x -= cw;
            }
          },
          child: SizedBox(
            height: m.rowHeader,
            child: ClipRect(
              child: Transform.translate(
                offset: Offset(-_x, 0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (kit != null)
                      OverflowBox(
                        alignment: Alignment.topLeft,
                        maxWidth: double.infinity,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (var k = 0; k < cols.length; k++)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', <String, String>{'State': _isSorted(cols[k].$1) ? 'Sorted' : 'Rest'})!,
                                width: cols[k].$3,
                                height: m.rowHeader,
                              ),
                            // the header runs to the well's edge, over the scroll lane too; the filler's line marks the
                            // lane and is pushed out of sight at the edge (as the server list, 13 S92d)
                            if (w - lane > total)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: w - lane - total + (lane > 0 ? 0 : 1),
                                height: m.rowHeader,
                              ),
                            if (lane > 0)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: lane + 1,
                                height: m.rowHeader,
                              ),
                          ],
                        ),
                      ),
                    OverflowBox(alignment: Alignment.topLeft, maxWidth: double.infinity, child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[for (var k = 0; k < cols.length; k++) cell(k, cols[k].$2.title, true, bold: _isSorted(cols[k].$1))])),
                    // separators between columns, full header height (0 to 17), none after the last
                    if (kit == null)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 1,
                        top: 0,
                        width: 1,
                        height: m.rowHeader - 1,
                        child: ColoredBox(color: c.separator),
                      ),
                    for (var k = 0; k < cols.length; k++)
                      if (_isSorted(cols[k].$1) && kit == null)
                        Positioned(
                          left: cols.take(k + 1).fold<double>(0, (a, b) => a + b.$3) - m.px(15),
                          top: ((m.rowHeader - 10) / 2).floorToDouble(),
                          width: 10,
                          height: 10,
                          child: IgnorePointer(
                            child: FittedBox(
                              child: SkinIcon((_sortCol >= 0 ? _asc : false) ? RehlswIcon.chevronUp : RehlswIcon.chevronDown, color: c.text),
                            ),
                          ),
                        ),
                    // the underline runs to the well's edge, not only under the columns
                    if (kit == null)
                    Positioned(
                      left: 0,
                      width: math.max(total, w - lane),
                      top: m.rowHeader - 1,
                      height: 1,
                      child: ColoredBox(color: c.separator),
                    ),
                    // resize handles on the column edges (not the last)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 4,
                        top: 0,
                        width: 7,
                        height: m.rowHeader,
                        child: SplitHandle(
                          axis: Axis.horizontal,
                          onDrag: (dx) {
                            // the edge after a column sizes that column; the ones after it follow
                            final title = cols[k].$2.title;
                            final cur = _drag[title] ?? cols[k].$3;
                            setState(() => _drag[title] = math.max(minColumnWidth, cur + dx));
                          },
                          onEnd: () {
                            _drag.forEach((k2, v) => widget.ui.setTableColumn(_key(k2), v));
                            setState(_drag.clear);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        final focused = _focus.hasFocus;
        Widget buildRowContent(int shownIdx, {required bool exiting}) {
          final origIdx = _origIndex(shownIdx);
          final rowSuffix = widget.rowSuffixes != null && origIdx < widget.rowSuffixes!.length
              ? widget.rowSuffixes![origIdx]
              : null;
          final isSel = !exiting && _sel.contains(keys[shownIdx]);
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: exiting ? null : (e) => _press(shownIdx, e),
            child: Stack(
              children: <Widget>[
                // a kit skin: striped rows and the strong selection (13 S92)
                if (c.kit?.pick('ListRow', <String, String>{
                      'State': listRowState(selected: isSel && focused),
                    })
                    case final band?)
                  Positioned.fill(
                    key: isSel ? ValueKey<String>('band-sel:${widget.id}:${keys[shownIdx]}${focused ? '' : ':dim'}') : null,
                    child: KitBox(set: 'ListRow', pick: band),
                  )
                // selection (S8): the selection grey, the hover grey while the panel has no focus
                else if (isSel)
                  Positioned.fill(
                    child: DecoratedBox(
                      key: ValueKey<String>('band-sel:${widget.id}:${keys[shownIdx]}${focused ? '' : ':dim'}'),
                      decoration: BoxDecoration(color: focused ? c.selection : c.hover, borderRadius: BorderRadius.circular(m.radiusRow)),
                    ),
                  ),
                ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    maxWidth: double.infinity,
                    child: Transform.translate(
                      offset: Offset(-_x, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (var k = 0; k < cols.length; k++)
                            if (cols[k].$1 < rows[shownIdx].length)
                              () {
                                final rawCell = rows[shownIdx][cols[k].$1];
                                final displayText = (rowSuffix != null && rowSuffix.isNotEmpty && cols[k].$1 == widget.suffixColumn)
                                    ? '${rawCell.$1}$rowSuffix'
                                    : rawCell.$1;
                                return cell(
                                  k,
                                  displayText,
                                  false,
                                  dim: rawCell.$2,
                                  codes: rawCell.$3,
                                  sel: isSel && focused,
                                );
                              }()
                            else
                              cell(k, '', false),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton && (_taken || widget.onPanelMenu != null)) {
              // the table opens its own menu here: a selectable text around it (Server info) opens none
              InfoText.claim(e);
            }
            if (e.buttons == kSecondaryMouseButton && !_taken) {
              widget.onPanelMenu?.call(e.position);
            }
            _taken = false;
          },
          child: Focus(
            focusNode: _focus,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerPanZoomStart: (_) => trackpadReset(this),
              onPointerPanZoomEnd: (_) => trackpadReset(this),
              onPointerPanZoomUpdate: (e) {
                if ((hasExits ? maxScrollUnits > 1e-6 : maxFirst > 0) && e.panDelta.dy != 0) {
                  scrollByRows(trackpadRows(this, -e.panDelta.dy, rowH));
                }
              },
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && (hasExits ? maxScrollUnits > 1e-6 : maxFirst > 0)) {
                  scrollByRows(3 * e.scrollDelta.dy.sign.toInt());
                }
              },
              child: Stack(
                children: <Widget>[
                  Positioned(left: 0, right: 0, top: 0, child: header),
                  if (widget.hint != null)
                    // S9: the empty state, centred and dim, wraps
                    Positioned(
                      left: m.px(16),
                      right: m.px(16),
                      top: m.rowHeader,
                      bottom: 0,
                      child: Center(
                        // a page cannot ask the server: the hint links to the desktop app
                        child: widget.hint == needsDesktopQueriesNote
                            ? DesktopQueryHint(key: ValueKey<String>('hint:${widget.id}'))
                            : PText(
                                widget.hint!,
                                key: ValueKey<String>('hint:${widget.id}'),
                                textAlign: TextAlign.center,
                                style: t.body.copyWith(color: c.textMuted),
                              ),
                      ),
                    )
                  else if (hasExits)
                    Positioned(
                      left: 0,
                      width: aw,
                      top: m.rowHeader,
                      height: viewH,
                      child: ClipRect(
                        child: Stack(
                          children: <Widget>[
                            ...() {
                              final positioned = <Widget>[];
                              var y = -animatedOffset;
                              for (var shownIdx = 0; shownIdx < rows.length && y < viewH; shownIdx++) {
                                final exit = _exitForShown(shownIdx);
                                final hf = exit?.heightFactor.clamp(0.0, 1.0) ?? 1.0;
                                final nextY = y + rowH * hf;
                                final top = y.roundToDouble();
                                final bottom = nextY.roundToDouble();
                                if (bottom > 0 && top < viewH && bottom > top) {
                                  if (exit != null) {
                                    final h = bottom - top;
                                    final op = exit.opacity.clamp(0.0, 1.0);
                                    Widget rowWidget = IgnorePointer(
                                      child: ClipRect(
                                        child: OverflowBox(
                                          alignment: Alignment.topLeft,
                                          minHeight: rowH,
                                          maxHeight: rowH,
                                          child: buildRowContent(shownIdx, exiting: true),
                                        ),
                                      ),
                                    );
                                    if (op < 0.999) {
                                      rowWidget = Opacity(opacity: op, child: rowWidget);
                                    }
                                    positioned.add(
                                      Positioned(left: 0, width: aw, top: top, height: h, child: rowWidget),
                                    );
                                  } else {
                                    positioned.add(
                                      Positioned(
                                        left: 0,
                                        width: aw,
                                        top: top,
                                        height: rowH,
                                        child: buildRowContent(shownIdx, exiting: false),
                                      ),
                                    );
                                  }
                                }
                                y = nextY;
                              }
                              return positioned;
                            }(),
                          ],
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < count; i++)
                      Positioned(
                        left: 0,
                        width: aw,
                        top: m.rowHeader + i * rowH,
                        height: rowH,
                        child: buildRowContent(_first + i, exiting: false),
                      ),
                  if (hLane > 0)
                    Positioned(
                      left: 0,
                      right: math.min(lane, w),
                      bottom: 0,
                      height: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('hscroll:${widget.id}'),
                        axis: Axis.horizontal,
                        extent: total,
                        view: viewW,
                        offset: _x,
                        alwaysVisible: true,
                        onTo: (v) => setState(() => _x = v.roundToDouble().clamp(0.0, maxX)),
                      ),
                    ),
                  if (lane > 0 && (!hasExits || maxScrollUnits > 1e-6))
                    Positioned(
                      right: 0,
                      width: lane,
                      top: m.rowHeader,
                      bottom: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('scroll:${widget.id}'),
                        extent: hasExits ? effectiveUnits : rows.length.toDouble(),
                        view: fit.toDouble(),
                        offset: hasExits
                            ? (animatedOffset / rowH).clamp(0.0, maxScrollUnits)
                            : _first.toDouble(),
                        minThumb: 16,
                        alwaysVisible: true,
                        onTo: (v) => setState(() {
                          if (hasExits) {
                            _first = rowIndexForUnits(v.clamp(0.0, maxScrollUnits));
                          } else {
                            _first = v.round().clamp(0, maxFirst);
                          }
                        }),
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

/// Copied texts of the band rows (06 S8): the first cell, a whole Players row (cells by tabs), a cvar value, "key value".
String playerName(List<String> cells) => cells.isEmpty ? '' : cells.first;
String playerRowText(List<String> cells) => cells.where((x) => x.isNotEmpty).join('\t');
String cvarValue(List<String> cells) => cells.length > 1 ? cells[1] : '';
String cvarRowText(List<String> cells) => cells.length > 1 ? cvarCopy(cells[0], cells[1]) : playerName(cells);

/// The info column as selectable text (06 S8): drag selects, Ctrl+C copies, right click "Copy" / "Select all".
class InfoText extends StatefulWidget {
  const InfoText({super.key, required this.child, this.extraMenu, this.resetToken});

  final Widget child;
  final List<MenuEntry> Function()? extraMenu;

  /// When this changes (e.g. another server is selected), clears any active selection and closes an open menu.
  final Object? resetToken;

  static (int, Duration)? _claimed;

  /// A part inside takes this right click for its own menu (a players or cvars table): the text menu stays shut.
  static void claim(PointerDownEvent e) => _claimed = (e.pointer, e.timeStamp);

  /// True when [e] matches the exact pointer event claimed by a nested menu.
  static bool isClaimed(PointerDownEvent e) => _claimed == (e.pointer, e.timeStamp);

  @override
  State<InfoText> createState() => InfoTextState();
}

class InfoTextState extends State<InfoText> {
  final GlobalKey<SelectableRegionState> _region = GlobalKey<SelectableRegionState>();
  final FocusNode _focus = FocusNode(debugLabel: 'info text');
  String _selected = '';
  VoidCallback? _closeMenu;

  /// Currently selected plain text inside this region (empty when nothing is selected).
  String get selectedText => _selected;

  @override
  void didUpdateWidget(InfoText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetToken != oldWidget.resetToken) {
      _closeMenu?.call();
      _closeMenu = null;
      _selected = '';
      _region.currentState?.clearSelection();
    }
  }

  @override
  void dispose() {
    _closeMenu?.call();
    _closeMenu = null;
    _focus.dispose();
    super.dispose();
  }

  void _copyText(String fallback) {
    final text = _selected.isNotEmpty ? _selected : fallback;
    if (text.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
  }

  /// The text menu at [at] (global; check runs open it too).
  void openMenu(Offset at) {
    _closeMenu?.call();
    _closeMenu = null;
    final captured = _selected;
    final extra = widget.extraMenu?.call() ?? const <MenuEntry>[];
    late final VoidCallback close;
    close = showMenuAt(
      context,
      at,
      <MenuEntry>[
        MenuEntry(
          'Copy',
          key: const ValueKey<String>('info-menu:copy'),
          enabled: captured.isNotEmpty,
          onTap: () => _copyText(captured),
        ),
        MenuEntry(
          'Select all',
          key: const ValueKey<String>('info-menu:all'),
          onTap: () {
            if (!_focus.hasFocus) {
              _focus.requestFocus();
            }
            _region.currentState?.selectAll(SelectionChangedCause.keyboard);
          },
        ),
        if (extra.isNotEmpty) ...<MenuEntry>[const MenuEntry.separator(), ...extra],
      ],
      minWidth: extra.isNotEmpty ? 210 : 140,
      hostFocus: _focus,
      onClosed: () {
        if (identical(_closeMenu, close)) {
          _closeMenu = null;
        }
      },
    );
    _closeMenu = close;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton && !InfoText.isClaimed(e)) {
          openMenu(e.position);
        }
      },
      child: Actions(
        // Esc with no tool bar open: the region passes its DismissIntent up and throws when nobody above takes it
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            key: _region,
            focusNode: _focus,
            selectionControls: emptyTextSelectionControls,
            // the own menu above; no platform menu
            contextMenuBuilder: null,
            onSelectionChanged: (content) => _selected = content?.plainText ?? '',
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: <Type, GestureRecognizerFactory>{
                _SecondaryTapBlocker: GestureRecognizerFactoryWithHandlers<_SecondaryTapBlocker>(
                  _SecondaryTapBlocker.new,
                  (_) {},
                ),
              },
              child: ClipRect(child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Claims secondary mouse button clicks inside [InfoText] before [SelectableRegion]'s own right-click recognizer
/// can collapse an active selection (or replace it with a single word on macOS).
class _SecondaryTapBlocker extends OneSequenceGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) => event.buttons == kSecondaryMouseButton;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    stopTrackingPointer(event.pointer);
  }

  @override
  String get debugDescription => 'secondary tap blocker';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void handleEvent(PointerEvent event) {}
}

/// The band title (06 S0): 13 bold in the text colour, no underline; one line with "..."; the full name as tooltip.
class BandTitle extends StatelessWidget {
  const BandTitle({super.key, required this.name, this.caretCodes = true});

  final String name;
  final bool caretCodes;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return HoverTip(
      message: () => (caretCodes ? Q3Text.plain(name) : name).trim(),
      raw: true,
      child: ServerName(
        name,
        key: const ValueKey<String>('details:name'),
        style: t.name,
        color: c.text,
        red: c.q3red,
        ellipsis: true,
        caretCodes: caretCodes,
      ),
    );
  }
}

/// The sunken well behind a band table: the list background, a shadow edge top and left, a light
/// edge bottom and right.
class BandWell extends StatelessWidget {
  const BandWell({super.key});

  /// Room between each side of the well and the table text (the right aligned last column too).
  static const double inset = 6;

  /// The table's place in the well: [inset] under reHLSW; a kit skin fills its Panel inside the 1 px edge, the text room
  /// is in the cells, so the header reaches the frame on both sides.
  static double insetOf(BuildContext context) => RehlswTheme.of(context).kit != null ? 1 : inset;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    // a kit skin: the Panel List part (13 S87)
    final pick = c.kit?.pick('Panel', const <String, String>{'Kind': 'List'});
    if (pick != null) {
      return KitBox(key: const ValueKey<String>('band-well'), set: 'Panel', pick: pick);
    }
    return DecoratedBox(
      key: const ValueKey<String>('band-well'),
      decoration: BoxDecoration(
        color: c.list,
        border: Border(
          top: BorderSide(color: c.frame),
          left: BorderSide(color: c.frame),
          right: BorderSide(color: c.edge),
          bottom: BorderSide(color: c.edge),
        ),
      ),
    );
  }
}
