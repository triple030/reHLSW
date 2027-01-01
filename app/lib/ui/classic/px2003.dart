import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart' show needsDesktopQueriesNote;
import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/scroll_lane.dart' show trackpadReset, trackpadRows;
import 'fit_prefix.dart';
import 'pixel_glyphs.dart';

/// 2003 Original parts drawn as the old app drew them (13 S97b): one palette, text by baseline, the 1 px bevel, and the
/// controls of its windows. Every number here is the old drawing code's.

/// True when [context] draws the 2003 Original theme (pixel faces, hard edges).
bool isPx2003(BuildContext context) {
  final kit = RehlswTheme.of(context).kit;
  return kit != null && kit.pixelArt && kit.classic == '2003';
}

/// The old palette by its names.
class S3 {
  S3(RehlswColors c)
    : window = c.content,
      list = c.list,
      light = c.role('frame/light') ?? c.etchLight,
      dark = c.role('frame/dark') ?? c.etchDark,
      frame = c.role('frame/default') ?? const Color(0xFF000001),
      white = c.role('text/white') ?? const Color(0xFFFFFFFF),
      base = c.text,
      dim = c.textSecondary,
      gold = c.role('accent/gold') ?? c.accent,
      dimList = c.textMuted,
      disabled = c.textDisabled,
      track = c.role('scroll/track') ?? c.scrollTrack,
      selection = c.selection,
      onSelection = c.role('on-selection') ?? (c.role('text/white') ?? const Color(0xFFFFFFFF)),
      error = c.caution;

  factory S3.of(BuildContext context) {
    Px.look = '2003';
    return S3(RehlswTheme.of(context));
  }

  final Color window, list, light, dark, frame, white, base, dim, gold, dimList, disabled, track, selection, onSelection, error;

  /// Equal by every colour: a picture keyed by the palette repaints at any slider step (13 S85e).
  @override
  bool operator ==(Object other) =>
      other is S3 &&
      other.window == window &&
      other.list == list &&
      other.light == light &&
      other.dark == dark &&
      other.frame == frame &&
      other.white == white &&
      other.base == base &&
      other.dim == dim &&
      other.gold == gold &&
      other.dimList == dimList &&
      other.disabled == disabled &&
      other.track == track &&
      other.selection == selection &&
      other.onSelection == onSelection &&
      other.error == error;

  @override
  int get hashCode => Object.hash(window, list, light, dark, frame, white, base, dim, gold, dimList, disabled, track, selection, onSelection, error);

  /// A colour moved toward black by [t] (the note of a game not installed).
  static Color darker(Color c, double t) => Color.fromARGB(
    255,
    (c.r * 255 * (1 - t)).round(),
    (c.g * 255 * (1 - t)).round(),
    (c.b * 255 * (1 - t)).round(),
  );
}

/// Text and shapes on a canvas at whole pixels.
abstract final class Px {
  static final Map<(String, int, int, bool, String, String), TextPainter> _cache = <(String, int, int, bool, String, String), TextPainter>{};

  /// The look whose faces the text takes: '2003'.
  static String look = '2003';

  /// The laid out texts kept now.
  @visibleForTesting
  static int get cached => _cache.length;

  /// Drops the laid out texts: they keep the faces they were laid out with.
  static void clearCache() {
    for (final p in _cache.values) {
      p.dispose();
    }
    _cache.clear();
  }

  static TextPainter _tp(String english, Color color, double size, bool bold, bool raw) {
    // 13 S65: painted texts in the chosen language too; [raw] = foreign data (names, maps), never translated
    final text = raw ? english : tr(english);
    final f = PixelFont.face(look, size, bold);
    // the family too: a page takes another face when its zoom changes
    final key = (text, color.toARGB32(), size.round(), bold, look, f.family);
    final hit = _cache[key];
    if (hit != null) {
      return hit;
    }
    if (_cache.length > 600) {
      clearCache();
    }
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: f.family,
          fontFamilyFallback: RehlswTextStyles.fallback,
          fontWeight: f.weight,
          fontSize: f.px.toDouble(),
          height: f.cell / f.px,
          leadingDistribution: TextLeadingDistribution.even,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return _cache[key] = tp;
  }

  /// Width of [text] in whole pixels.
  static double measure(String text, {double size = 13, bool bold = false, bool raw = false}) =>
      text.isEmpty ? 0 : _tp(text, const Color(0xFFFFFFFF), size, bold, raw).width.ceilToDouble();

  /// Draws [text] from [x] on [baseline]; returns its width.
  static double draw(Canvas canvas, String text, Color color, double x, double baseline, {double size = 13, bool bold = false, bool raw = false}) {
    if (text.isEmpty) {
      return 0;
    }
    final tp = _tp(text, color, size, bold, raw);
    tp.paint(canvas, Offset(x.roundToDouble(), baseline.roundToDouble() - PixelFont.face(look, size, bold).ascent));
    return tp.width.ceilToDouble();
  }

  /// [text] as shown (translated unless [raw]), cut with "..." to fit [width]; draw the result with `raw: true`.
  static String fit(String text, double width, {double size = 13, bool raw = false}) {
    // 13 S65b: the shown text is cut, not the English one
    final shown = raw ? text : tr(text);
    if (width <= 10 || measure(shown, size: size, raw: true) <= width) {
      return shown;
    }
    final n = shown.length < 2 ? shown.length : fitPrefix(shown.length - 1, (n) => measure('${shown.substring(0, wholeAt(shown, n))}...', size: size, raw: true) <= width);
    return '${shown.substring(0, wholeAt(shown, n)).trimRight()}...';
  }

  /// Rounds as the old code did (a half goes to the even number).
  static double round(double v) {
    final f = v.floorToDouble();
    final d = v - f;
    return d > 0.5 ? f + 1 : (d < 0.5 ? f : (f % 2 == 0 ? f : f + 1));
  }

  static final Paint _p = Paint()..isAntiAlias = false;

  static void fill(Canvas canvas, Color color, double x, double y, double w, double h) {
    if (w > 0 && h > 0) {
      canvas.drawRect(Rect.fromLTWH(x, y, w, h), _p..color = color);
    }
  }

  static void bevel(Canvas canvas, Rect r, S3 s, {required bool raised}) =>
      paintBevelRect(canvas, r, raised: raised, light: s.light, dark: s.dark);

  /// A sunken box on the list colour (fields, lists).
  static void well(Canvas canvas, Rect r, S3 s, {Color? color}) {
    fill(canvas, color ?? s.list, r.left, r.top, r.width, r.height);
    bevel(canvas, r, s, raised: false);
  }

  /// The 13 px check box with its tick.
  static void checkBox(Canvas canvas, double x, double y, S3 s, {required bool on}) {
    well(canvas, Rect.fromLTWH(x, y, 13, 13), s);
    if (!on) {
      return;
    }
    for (var i = 0; i < 3; i++) {
      fill(canvas, s.white, x + 3 + i, y + 5 + i, 1, 3);
    }
    for (var i = 0; i < 5; i++) {
      fill(canvas, s.white, x + 6 + i, y + 7 - i, 1, 3);
    }
  }

  /// The four row arrow of a combo box, 7 px wide.
  static void comboArrow(Canvas canvas, double x, double y, Color color) {
    for (var i = 0; i < 4; i++) {
      fill(canvas, color, x + i, y + i, 7.0 - 2 * i, 1);
    }
  }
}

/// 1 px bevel: raised = light at the top and left, dark at the bottom and right; sunken the reverse.
void paintBevelRect(Canvas canvas, Rect r, {required bool raised, required Color light, required Color dark}) {
  final tl = raised ? light : dark, br = raised ? dark : light;
  Px.fill(canvas, tl, r.left, r.top, r.width - 1, 1);
  Px.fill(canvas, tl, r.left, r.top, 1, r.height - 1);
  Px.fill(canvas, br, r.left, r.bottom - 1, r.width, 1);
  Px.fill(canvas, br, r.right - 1, r.top, 1, r.height);
}

/// Subtle 1 px dotted focus rectangle inside [r].
void paintFocusDotted(Canvas canvas, Rect r, Color color) {
  for (var x = r.left; x < r.right; x += 2) {
    Px.fill(canvas, color, x, r.top, 1, 1);
    Px.fill(canvas, color, x, r.bottom - 1, 1, 1);
  }
  for (var y = r.top + 2; y < r.bottom - 1; y += 2) {
    Px.fill(canvas, color, r.left, y, 1, 1);
    Px.fill(canvas, color, r.right - 1, y, 1, 1);
  }
}

/// A canvas drawn by [paint], put on whole pixels. [sig] changes when the picture does.
class PxCanvas extends StatelessWidget {
  const PxCanvas({super.key, required this.paint, required this.sig, this.size = Size.zero, this.child});

  final void Function(Canvas canvas, Size size) paint;
  final Object? sig;
  final Size size;
  final Widget? child;

  @override
  Widget build(BuildContext context) => PixelSnap(
    loose: false,
    child: CustomPaint(painter: _PxPainter(paint, sig), size: size, child: child),
  );
}

class _PxPainter extends CustomPainter {
  const _PxPainter(this.draw, this.sig);

  final void Function(Canvas canvas, Size size) draw;
  final Object? sig;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);

  @override
  bool shouldRepaint(_PxPainter old) => old.sig != sig;
}

/// One line of text by size in a box as high as the old label (16 for 13, else 14), baseline 12 or 10.
class PxLabel extends StatelessWidget {
  const PxLabel(this.text, {super.key, this.size = 13, this.color, this.width, this.raw = false});

  final String text;
  final double size;
  final Color? color;

  /// Cut with "..." at this width; null: as wide as the text.
  final double? width;
  final bool raw;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    final col = color ?? s.base;
    final t = width == null ? (raw ? text : tr(text)) : Px.fit(text, width!, size: size, raw: raw);
    final w = width ?? Px.measure(t, size: size, raw: true);
    return PxCanvas(
      sig: (t, col, size),
      size: Size(w, size >= 13 ? 16 : 14),
      paint: (canvas, _) => Px.draw(canvas, t, col, 0, size >= 13 ? 12 : 10, size: size, raw: true),
    );
  }
}

/// The push button: 24 high, at least [minWidth] and the label plus 10 px each side; the default button has the black
/// line around its bevel; pushed in while held or [latched]; unlit with a dim label and dark shadow when [onTap] is null.
class PxButton extends StatelessWidget {
  const PxButton(
    this.label, {
    super.key,
    this.onTap,
    this.isDefault = false,
    this.latched = false,
    this.gold = false,
    this.minWidth = 80,
    this.width,
    this.height = 24,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isDefault;
  final bool latched;
  final bool gold;
  final double minWidth;
  final double? width;
  final double height;

  static double widthOf(String label, {double minWidth = 80}) => math.max(minWidth, Px.measure(label) + 20);

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    // a given width is kept (a button stretched in a column): the label then starts at least 6 px in
    final w = width ?? math.max(minWidth, Px.measure(label) + 20);
    final Widget b = Interactive(
      onTap: onTap,
      builder: (context, st) {
        final pushed = latched || (onTap != null && st == Pointer.pressed);
        final focused = onTap != null && Interactive.focusedOf(context);
        return PxCanvas(
          sig: (label, pushed, focused, isDefault, onTap == null, gold, w, height, s, Lang.changes.value),
          size: Size(w, height),
          paint: (canvas, size) {
            final b = Offset.zero & size;
            Px.fill(canvas, s.window, 0, 0, b.width, b.height);
            if (isDefault) {
              Px.fill(canvas, s.frame, 0, 0, b.width, 1);
              Px.fill(canvas, s.frame, 0, b.height - 1, b.width, 1);
              Px.fill(canvas, s.frame, 0, 0, 1, b.height);
              Px.fill(canvas, s.frame, b.width - 1, 0, 1, b.height);
              Px.bevel(canvas, b.deflate(1), s, raised: !pushed);
            } else {
              Px.bevel(canvas, b, s, raised: !pushed);
            }
            if (focused) {
              paintFocusDotted(canvas, b.deflate(isDefault ? 4 : 3), s.light);
            }
            final dx = pushed ? 1.0 : 0.0;
            final tx = math.max(6.0, Px.round((b.width - Px.measure(label)) / 2));
            final base = height < 24 ? 15.0 : 16.0;
            if (onTap == null) {
              Px.draw(canvas, label, s.dark, tx + 1, base + 1);
            }
            Px.draw(canvas, label, onTap == null ? s.disabled : (gold ? s.gold : s.white), tx + dx, base + dx);
          },
        );
      },
    );
    // 13 S56e: the default button of a dialog takes Enter
    return isDefault && onTap != null ? DefaultButton(onTap: onTap, child: b) : b;
  }
}

/// The check box with its label: 16 high, the box at the top left, the label 21 px in on the baseline 11.
class PxCheck extends StatefulWidget {
  const PxCheck(this.label, {super.key, required this.checked, this.onChanged, this.enabled = true, this.raw = false});

  final String label;
  final bool checked;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final bool raw;

  @override
  State<PxCheck> createState() => _PxCheckState();
}

class _PxCheckState extends State<PxCheck> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    final active = widget.enabled && widget.onChanged != null;
    final w = 21 + Px.measure(widget.label, raw: widget.raw) + 2;
    return KeyTap(
      onTap: active ? () => widget.onChanged!(!widget.checked) : null,
      onFocus: (f) {
        if (mounted && f != _focused) {
          setState(() => _focused = f);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? () => widget.onChanged!(!widget.checked) : null,
        child: PxCanvas(
          sig: (widget.label, widget.checked, widget.enabled, _focused && active, widget.raw, s, Lang.changes.value),
          size: Size(w, 16),
          paint: (canvas, _) {
            if (widget.enabled) {
              Px.checkBox(canvas, 0, 0, s, on: widget.checked);
            } else {
              canvas.saveLayer(const Rect.fromLTWH(0, 0, 13, 13), Paint()..color = const Color(0x80000000));
              Px.checkBox(canvas, 0, 0, s, on: widget.checked);
              canvas.restore();
            }
            Px.draw(canvas, widget.label, widget.enabled ? s.base : s.disabled, 21, 11, raw: widget.raw);
            if (_focused && active) {
              paintFocusDotted(canvas, Rect.fromLTWH(19, 0, w - 19, 16), s.light);
            }
          },
        ),
      ),
    );
  }
}

/// A read only field: sunken, 22 high, the text dim 5 px in on the baseline 16; a right click copies it.
class PxValue extends StatelessWidget {
  const PxValue(this.text, {super.key, this.runs, this.lock = false});

  final String text;

  /// Colour runs drawn in place of [text] (a server name with colour codes).
  final List<(String, Color?)>? runs;

  /// The gold lock of a password server at the right.
  final bool lock;

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTap: () => Clipboard.setData(ClipboardData(text: text)),
      child: LayoutBuilder(
        builder: (context, box) => PxCanvas(
          sig: (text, runs?.length, lock, box.maxWidth, s),
          size: Size(box.maxWidth, 22),
          paint: (canvas, size) {
            final b = Offset.zero & size;
            Px.well(canvas, b, s);
            canvas
              ..save()
              ..clipRect(Rect.fromLTWH(1, 1, b.width - 2, b.height - 2));
            final r = runs;
            if (r != null) {
              var x = 5.0;
              for (final (seg, col) in r) {
                x += Px.draw(canvas, seg, col ?? s.dim, x, 16, raw: true);
              }
            } else {
              // a value is the server's data: never translated (13 S65)
              final room = b.width - 12;
              bool fits(int n) => Px.measure(text.substring(0, wholeAt(text, n)), raw: true) <= room;
              final vis = text.isEmpty || fits(text.length) ? text : (fits(1) ? text.substring(0, wholeAt(text, fitPrefix(text.length - 1, fits))) : '');
              Px.draw(canvas, vis, s.dim, 5, 16, raw: true);
            }
            canvas.restore();
            if (lock) {
              final x = b.width - 7 - 7, y = ((b.height - 10) / 2).floorToDouble();
              Px.fill(canvas, s.gold, x + 2, y, 3, 1);
              Px.fill(canvas, s.gold, x + 1, y + 1, 1, 3);
              Px.fill(canvas, s.gold, x + 5, y + 1, 1, 3);
              Px.fill(canvas, s.gold, x, y + 4, 7, 6);
            }
          },
        ),
      ),
    );
  }
}

/// One row of a [PxList]: its cells, each plain or in colour runs.
class PxRow {
  const PxRow(
    this.cells, {
    this.runs = const <int, List<(String, Color?)>>{},
    this.dimFirst = false,
    this.dimAll = false,
    this.opacity = 1.0,
    this.heightFactor = 1.0,
    this.exiting = false,
    this.stableKey = '',
    this.suffixes = const <int, String>{},
  });

  final List<String> cells;
  final Map<int, List<(String, Color?)>> runs;

  /// The first cell (the row number) in the dim colour.
  final bool dimFirst;

  /// All cells rendered in the dim colour (e.g. detected fake rows).
  final bool dimAll;

  /// Visual opacity in `0..1` for smooth fade-out transitions.
  final double opacity;

  /// Visual row height factor in `0..1` for smooth row-collapse transitions.
  final double heightFactor;

  /// True while the row is exiting and must ignore clicks and context menus.
  final bool exiting;

  /// Optional stable row key for preserving scroll and selection across exiting-row removals.
  final String stableKey;

  /// Optional display-only suffixes by column index (never affects sorting or copying).
  final Map<int, String> suffixes;
}

/// The small sunken list of the old app (players, server variables): the window colour title row of 18 px, rows 17
/// apart on the baseline 13, a thin thumb at the right while rows overflow. [colX] the left edge of each column
/// (8 px in); a negative value counts from the right edge.
class PxList extends StatefulWidget {
  const PxList({
    super.key,
    required this.headers,
    required this.colX,
    required this.rows,
    this.hint = '',
    this.hintBaseline = 38,
    this.selectable = false,
    this.thumbBevel = true,
    this.onRowMenu,
    this.rawCells = false,
    this.compare,
  });

  /// Titles sort by this order of two cells (06 S8b); null: the rows stay as given.
  final int Function(String a, String b)? compare;

  /// The cells are foreign data (player names, cvars): never translated (13 S65).
  final bool rawCells;

  final List<String> headers;
  final List<double> colX;
  final List<PxRow> rows;
  final String hint;
  final double hintBaseline;
  final bool selectable;

  /// The variables list: an 8 px thumb with a bevel; the players list: 7 px with a light top and dark right line.
  final bool thumbBevel;
  final void Function(int row, Offset at)? onRowMenu;

  @override
  State<PxList> createState() => _PxListState();
}

class _PxListState extends State<PxList> {
  int _top = 0;
  int _sel = -1;
  String? _selKey;
  double _h = 0;
  double? _grab;
  final Set<String> _exitingKeysAboveTop = <String>{};
  // 06 S8b: the sorted column (-1 none) and its way; the rows keep their own indexes
  int _col = -1;
  bool _desc = false;

  List<PxRow>? _orderRows;
  int _orderLen = -1;
  int _orderCol = -2;
  bool _orderDesc = false;
  int Function(String, String)? _orderCmp;
  List<int> _orderCache = const <int>[];
  List<String> _lastNonExitKeys = const <String>[];
  Map<String, int>? _frozenExitOrder;

  /// The shown order of the rows: indexes into [PxList.rows], equal cells in the order given.
  List<int> _order() {
    final rows = widget.rows;
    final cmp = widget.compare;
    final exitsNow = _hasExits;
    if (exitsNow) {
      if (_frozenExitOrder == null && _lastNonExitKeys.isNotEmpty) {
        _frozenExitOrder = <String, int>{
          for (var i = 0; i < _lastNonExitKeys.length; i++) _lastNonExitKeys[i]: i,
        };
      }
      final frozen = _frozenExitOrder;
      if (frozen != null && frozen.isNotEmpty) {
        if (identical(rows, _orderRows) && rows.length == _orderLen && _orderCol == -3) {
          return _orderCache;
        }
        _orderRows = rows;
        _orderLen = rows.length;
        _orderCol = -3;
        final identity = List<int>.generate(rows.length, (i) => i);
        final origKeys = _rowKeys(identity);
        identity.sort((a, b) {
          final pa = frozen[origKeys[a]] ?? (1000000 + a);
          final pb = frozen[origKeys[b]] ?? (1000000 + b);
          final c = pa.compareTo(pb);
          return c != 0 ? c : a.compareTo(b);
        });
        _frozenExitOrder = <String, int>{
          for (var i = 0; i < identity.length; i++) origKeys[identity[i]]: i,
        };
        return _orderCache = identity;
      }
    } else {
      _frozenExitOrder = null;
    }
    if (identical(rows, _orderRows) &&
        rows.length == _orderLen &&
        _col == _orderCol &&
        _desc == _orderDesc &&
        identical(cmp, _orderCmp)) {
      if (!exitsNow) {
        _lastNonExitKeys = _rowKeys(_orderCache);
      }
      return _orderCache;
    }
    _orderRows = rows;
    _orderLen = rows.length;
    _orderCol = _col;
    _orderDesc = _desc;
    _orderCmp = cmp;
    final idx = List<int>.generate(rows.length, (i) => i);
    if (cmp != null && _col >= 0) {
      String cell(int i) => _col < rows[i].cells.length ? rows[i].cells[_col] : '';
      idx.sort((a, b) {
        final c = cmp(cell(a), cell(b));
        return c != 0 ? (_desc ? -c : c) : a.compareTo(b);
      });
    }
    final keysNow = _rowKeys(idx);
    if (!exitsNow) {
      _lastNonExitKeys = keysNow;
    } else {
      _frozenExitOrder = <String, int>{for (var i = 0; i < keysNow.length; i++) keysNow[i]: i};
    }
    return _orderCache = idx;
  }

  bool get _hasExits {
    for (final r in widget.rows) {
      if (r.exiting || r.heightFactor < 0.999) {
        return true;
      }
    }
    return false;
  }

  double _effectiveUnits(List<int> order, {required bool hasExits}) {
    if (!hasExits) {
      return order.length.toDouble();
    }
    var units = 0.0;
    for (final idx in order) {
      units += widget.rows[idx].heightFactor.clamp(0.0, 1.0);
    }
    return units;
  }

  List<String> _rowKeys(List<int> order) {
    final seen = <String, int>{};
    return <String>[
      for (final idx in order)
        () {
          final r = widget.rows[idx];
          final base = r.stableKey.isNotEmpty
              ? r.stableKey
              : (r.cells.length > 1 ? r.cells[1] : (r.cells.isNotEmpty ? r.cells[0] : ''));
          final c = (seen[base] ?? 0) + 1;
          seen[base] = c;
          return c == 1 ? base : '$base\u0000$c';
        }(),
    ];
  }

  double _paintOffset(List<int> order, {required bool hasExits}) {
    if (!hasExits) {
      return _top * 17.0;
    }
    final viewH = _vis * 17.0;
    var prefixH = 0.0;
    var totalH = 0.0;
    for (var i = 0; i < order.length; i++) {
      final rh = 17.0 * widget.rows[order[i]].heightFactor.clamp(0.0, 1.0);
      if (i < _top) {
        prefixH += rh;
      }
      totalH += rh;
    }
    return math.min(prefixH, math.max(0.0, totalH - viewH));
  }

  int _visibleHash(List<int> order, {required bool hasExits, required double offset}) {
    var h = Object.hash(widget.rows.length, _top, _vis, _col, _desc, hasExits, offset.round());
    final maxY = math.max(0.0, _h - 20.0);
    if (!hasExits) {
      final end = math.min(widget.rows.length, _top + _vis + 1);
      for (var i = _top; i < end; i++) {
        final row = widget.rows[order[i]];
        h = Object.hash(
          h,
          row.dimFirst,
          row.dimAll,
          (row.opacity * 255).round(),
          row.suffixes.length,
          Object.hashAll(row.cells),
          row.runs.length,
        );
        if (row.runs.isNotEmpty) {
          for (final entry in row.runs.entries) {
            h = Object.hash(h, entry.key, Object.hashAll(entry.value));
          }
        }
      }
      return h;
    }
    var y = -offset;
    for (var i = 0; i < order.length && y < maxY; i++) {
      final row = widget.rows[order[i]];
      final nextY = y + 17.0 * row.heightFactor.clamp(0.0, 1.0);
      final top = y.roundToDouble();
      final bottom = nextY.roundToDouble();
      if (bottom > 0 && bottom > top) {
        h = Object.hash(
          h,
          top.toInt(),
          bottom.toInt(),
          row.dimFirst,
          row.dimAll,
          row.exiting,
          (row.opacity * 255).round(),
          row.suffixes.length,
          Object.hashAll(row.cells),
          row.runs.length,
        );
        if (row.runs.isNotEmpty) {
          for (final entry in row.runs.entries) {
            h = Object.hash(h, entry.key, Object.hashAll(entry.value));
          }
        }
      }
      y = nextY;
    }
    return h;
  }

  int get _vis => math.max(1, ((_h - 20) / 17).floor());
  int get _max => math.max(0, widget.rows.length - _vis);

  int _rowIndexForUnits(List<int> order, double targetUnits) {
    if (targetUnits <= 1e-6 || order.isEmpty) {
      return 0;
    }
    var acc = 0.0;
    for (var i = 0; i < order.length; i++) {
      if (acc >= targetUnits - 1e-6) {
        return i;
      }
      acc += widget.rows[order[i]].heightFactor.clamp(0.0, 1.0);
    }
    return order.length - 1;
  }

  void _scrollToUnits(List<int> order, double targetUnits, {required bool hasExits, required double maxUnits}) {
    if (!hasExits) {
      final n = targetUnits.round().clamp(0, _max);
      if (n != _top) {
        setState(() => _top = n);
      }
      return;
    }
    if (maxUnits <= 1e-6) {
      return;
    }
    final nextTop = _rowIndexForUnits(order, targetUnits.clamp(0.0, maxUnits));
    if (nextTop != _top) {
      setState(() => _top = nextTop);
    }
  }

  ({double ty, double th, double track}) _thumb({
    required double extentUnits,
    required double maxUnits,
    required double offsetUnits,
  }) {
    final track = math.max(0.0, _h - 22);
    final th = math.min(track, math.max(widget.thumbBevel ? 12.0 : 10.0, track * _vis / math.max(1.0, extentUnits)));
    final pos = offsetUnits.clamp(0.0, maxUnits);
    final ty = 20 + (track - th) * pos / math.max(1e-6, maxUnits);
    return (ty: ty, th: th, track: track);
  }

  int _rowAt(double y, List<int> order, {required bool hasExits, required double offset}) {
    if (y < 19) {
      return -1;
    }
    if (!hasExits) {
      final idx = _top + ((y - 19) / 17).floor();
      if (idx < 0 || idx >= order.length) {
        return -1;
      }
      return widget.rows[order[idx]].exiting ? -1 : idx;
    }
    final localY = y - 19.0;
    var cur = -offset;
    for (var i = 0; i < order.length; i++) {
      final row = widget.rows[order[i]];
      final next = cur + 17.0 * row.heightFactor.clamp(0.0, 1.0);
      final top = cur.roundToDouble();
      final bottom = next.roundToDouble();
      if (bottom > top && localY >= top && localY < bottom) {
        return row.exiting ? -1 : i;
      }
      cur = next;
    }
    return -1;
  }

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        _h = box.maxHeight;
        final w = box.maxWidth.floorToDouble();
        final order = _order();
        final hasExits = _hasExits;
        final rowKeys = (hasExits || _exitingKeysAboveTop.isNotEmpty || _selKey != null) ? _rowKeys(order) : const <String>[];
        if (_selKey != null) {
          final found = rowKeys.indexOf(_selKey!);
          if (found >= 0 && !widget.rows[order[found]].exiting) {
            _sel = found;
          } else {
            _sel = -1;
            _selKey = null;
          }
        } else if (_sel >= order.length || (_sel >= 0 && widget.rows[order[_sel]].exiting)) {
          _sel = -1;
        }
        if (_exitingKeysAboveTop.isNotEmpty) {
          final keySet = rowKeys.toSet();
          var vanished = 0;
          for (final k in _exitingKeysAboveTop) {
            if (!keySet.contains(k)) {
              vanished++;
            }
          }
          if (vanished > 0) {
            _top = math.max(0, _top - vanished);
          }
        }
        _top = hasExits ? _top.clamp(0, math.max(0, order.length - 1)) : _top.clamp(0, _max);
        if (hasExits) {
          _exitingKeysAboveTop
            ..clear()
            ..addAll(<String>[
              for (var i = 0; i < _top && i < rowKeys.length; i++)
                if (widget.rows[order[i]].exiting) rowKeys[i],
            ]);
        } else {
          _exitingKeysAboveTop.clear();
        }
        final extentUnits = _effectiveUnits(order, hasExits: hasExits);
        final maxUnits = math.max(0.0, extentUnits - _vis);
        final offset = _paintOffset(order, hasExits: hasExits);
        final offsetUnits = (offset / 17.0).clamp(0.0, maxUnits);
        final over = maxUnits > 1e-6;
        double cx(int c) => widget.colX[c] < 0 ? w + widget.colX[c] : 8 + widget.colX[c];
        final linked = widget.rows.isEmpty && widget.hint == needsDesktopQueriesNote;
        return Listener(
          onPointerPanZoomStart: (_) => trackpadReset(this),
          onPointerPanZoomEnd: (_) => trackpadReset(this),
          onPointerPanZoomUpdate: (e) {
            if (over && e.panDelta.dy != 0) {
              final step = trackpadRows(this, -e.panDelta.dy, 16);
              if (step != 0) {
                _scrollToUnits(order, offsetUnits + step, hasExits: hasExits, maxUnits: maxUnits);
              }
            }
          },
          onPointerSignal: (e) {
            if (over && e is PointerScrollEvent) {
              _scrollToUnits(order, offsetUnits + (e.scrollDelta.dy > 0 ? 3 : -3), hasExits: hasExits, maxUnits: maxUnits);
            }
          },
          onPointerDown: (e) {
            final p = e.localPosition;
            if (over && p.dx >= w - 18 && p.dy >= 19 && e.buttons == kPrimaryMouseButton) {
              final t = _thumb(extentUnits: extentUnits, maxUnits: maxUnits, offsetUnits: offsetUnits);
              if (p.dy >= t.ty && p.dy <= t.ty + t.th) {
                _grab = p.dy - t.ty;
              } else {
                _scrollToUnits(order, offsetUnits + (p.dy < t.ty ? -_vis : _vis), hasExits: hasExits, maxUnits: maxUnits);
              }
              return;
            }
            if (widget.compare != null && p.dy < 19 && e.buttons == kPrimaryMouseButton) {
              // a title sorts by its column, again the other way (06 S8b)
              var col = 0;
              for (var c = 0; c < widget.headers.length && c < widget.colX.length; c++) {
                if (p.dx >= cx(c) - 4) {
                  col = c;
                }
              }
              setState(() {
                _desc = _col == col && !_desc;
                _col = col;
                _sel = -1;
                _selKey = null;
                _top = 0;
                _exitingKeysAboveTop.clear();
                _frozenExitOrder = null;
                _lastNonExitKeys = const <String>[];
              });
              return;
            }
            final i = _rowAt(p.dy, order, hasExits: hasExits, offset: offset);
            if (i < 0 || i >= widget.rows.length) {
              return;
            }
            if (widget.selectable) {
              final keysNow = rowKeys.isNotEmpty ? rowKeys : _rowKeys(order);
              setState(() {
                _sel = i;
                _selKey = i < keysNow.length ? keysNow[i] : null;
              });
            }
            if (e.buttons == kSecondaryMouseButton) {
              widget.onRowMenu?.call(order[i], e.position);
            }
          },
          onPointerMove: (e) {
            final g = _grab;
            if (g != null && over) {
              final t = _thumb(extentUnits: extentUnits, maxUnits: maxUnits, offsetUnits: offsetUnits);
              final target = ((e.localPosition.dy - g - 20) / math.max(1, t.track - t.th)) * maxUnits;
              _scrollToUnits(order, target, hasExits: hasExits, maxUnits: maxUnits);
            }
          },
          onPointerUp: (_) => _grab = null,
          onPointerCancel: (_) => _grab = null,
          child: PxCanvas(
            sig: (
              w,
              _h,
              s,
              Px.look,
              Lang.changes.value,
              Object.hashAll(widget.headers),
              Object.hashAll(widget.colX),
              _visibleHash(order, hasExits: hasExits, offset: offset),
              (extentUnits * 17.0).round(),
              _top,
              _sel,
              _col,
              _desc,
              widget.hint,
              widget.hintBaseline,
              widget.thumbBevel,
              widget.rawCells,
              linked,
            ),
            size: Size(w, _h),
            // the hint of a page that cannot ask the server: a text with a link, in the place of the painted hint
            child: !linked
                ? null
                : SizedBox(
                    width: w,
                    height: _h,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(8, widget.hintBaseline - PixelFont.face(Px.look, 11, false).ascent, 12, 2),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: DesktopQueryHint(
                          align: TextAlign.left,
                          style: TextStyle(fontFamily: PixelFont.marker(Px.look), fontSize: 11, height: 13 / 11, color: s.dim),
                        ),
                      ),
                    ),
                  ),
            paint: (canvas, size) {
              final b = Offset.zero & size;
              Px.well(canvas, b, s);
              Px.fill(canvas, s.window, 1, 1, w - 2, 18);
              Px.fill(canvas, s.light, 1, 1, w - 2, 1);
              Px.fill(canvas, s.dark, 1, 18, w - 2, 1);
              double right(int c) => c + 1 < widget.colX.length ? cx(c + 1) - 6 : w - 12;
              for (var c = 0; c < widget.headers.length && c < widget.colX.length; c++) {
                final hx = cx(c), hr = right(c);
                canvas
                  ..save()
                  ..clipRect(Rect.fromLTWH(hx, 1, math.max(1, hr - hx), 18));
                Px.draw(canvas, widget.headers[c], s.white, hx, 15, size: 11);
                canvas.restore();
                // the old small triangle after the sorted title: up ascending
                if (c == _col) {
                  final ax = (hx + Px.measure(widget.headers[c], size: 11) + 4).floorToDouble();
                  for (var t = 0; t < 4; t++) {
                    Px.fill(canvas, s.white, ax + (_desc ? t : 3 - t), 7.0 + t, _desc ? 7.0 - 2 * t : 1.0 + 2 * t, 1);
                  }
                }
              }
              if (widget.rows.isEmpty && widget.hint.isNotEmpty && !linked) {
                // a painter draws no link: a text with marks is drawn without them
                final marked = widget.hint.contains('[[');
                Px.draw(canvas, marked ? trUnmarked(widget.hint) : widget.hint, s.dim, 8, widget.hintBaseline, size: 11, raw: marked);
              }
              canvas
                ..save()
                ..clipRect(Rect.fromLTWH(1, 19, math.max(0.0, w - 2), math.max(0.0, b.height - 20)));
              void paintRow(int i, double y, double clipH) {
                final row = widget.rows[order[i]];
                final sel = !row.exiting && i == _sel;
                if (sel) {
                  Px.fill(canvas, s.selection, 1, y, w - 2, clipH);
                }
                final rowAlpha = row.opacity.clamp(0.0, 1.0);
                Color withOpacity(Color col) =>
                    rowAlpha >= 0.999 ? col : col.withValues(alpha: col.a * rowAlpha);
                for (var c = 0; c < row.cells.length && c < widget.colX.length; c++) {
                  final x = cx(c), r = right(c);
                  final base = withOpacity(
                    sel ? s.onSelection : (row.dimAll || (c == 0 && row.dimFirst) ? s.dim : s.base),
                  );
                  canvas
                    ..save()
                    ..clipRect(Rect.fromLTWH(x, y, math.max(1, r - x), clipH));
                  final runs = row.dimAll ? null : row.runs[c];
                  final suffix = row.suffixes[c] ?? '';
                  if (runs != null) {
                    var px = x;
                    for (final (seg, col) in runs) {
                      px += Px.draw(canvas, seg, col == null ? base : withOpacity(col), px, y + 13, size: 11, raw: widget.rawCells);
                    }
                    if (suffix.isNotEmpty) {
                      Px.draw(canvas, suffix, base, px, y + 13, size: 11, raw: true);
                    }
                  } else {
                    final text = suffix.isEmpty ? row.cells[c] : '${row.cells[c]}$suffix';
                    Px.draw(canvas, text, base, x, y + 13, size: 11, raw: widget.rawCells || suffix.isNotEmpty);
                  }
                  canvas.restore();
                }
              }
              if (!hasExits) {
                for (var i = _top; i < widget.rows.length && i < _top + _vis + 1; i++) {
                  paintRow(i, 19.0 + 17 * (i - _top), 17.0);
                }
              } else {
                final viewH = math.max(0.0, b.height - 20.0);
                var y = -offset;
                for (var i = 0; i < order.length && y < viewH; i++) {
                  final row = widget.rows[order[i]];
                  final nextY = y + 17.0 * row.heightFactor.clamp(0.0, 1.0);
                  final top = y.roundToDouble();
                  final bottom = nextY.roundToDouble();
                  if (bottom > 0 && bottom > top) {
                    paintRow(i, 19.0 + top, bottom - top);
                  }
                  y = nextY;
                }
              }
              canvas.restore();
              if (over) {
                final t = _thumb(extentUnits: extentUnits, maxUnits: maxUnits, offsetUnits: offsetUnits);
                if (widget.thumbBevel) {
                  final r = Rect.fromLTWH(w - 10, t.ty.floorToDouble(), 8, t.th.floorToDouble());
                  Px.fill(canvas, s.window, r.left, r.top, r.width, r.height);
                  Px.bevel(canvas, r, s, raised: true);
                } else {
                  final ty = t.ty.floorToDouble(), th = t.th.floorToDouble();
                  Px.fill(canvas, s.window, w - 9, ty, 7, th);
                  Px.fill(canvas, s.light, w - 9, ty, 7, 1);
                  Px.fill(canvas, s.dark, w - 3, ty, 1, th);
                }
              }
            },
          ),
        );
      },
    );
  }
}

/// The sunken panel of the old lists (Games): list colour, 1 px sunken bevel, content of [contentHeight]
/// scrolled in whole pixels, and the 17 px scroll bar inside the bevel while the content is taller than the panel.
/// [builder] gets the width left for the content; its origin is the panel's top left.
class PxPanel extends StatefulWidget {
  const PxPanel({super.key, required this.contentHeight, required this.builder, this.step = 1, this.reveal});

  final double Function(double paintWidth) contentHeight;
  final Widget Function(BuildContext context, double paintWidth) builder;

  /// A list of equal rows stops at whole rows.
  final double step;

  /// A part of the content (top and height) that moves into view whenever it changes, e.g. the row a key chose.
  final ({double y, double h})? reveal;

  @override
  State<PxPanel> createState() => _PxPanelState();
}

class _PxPanelState extends State<PxPanel> {
  static const double _bar = 17;
  double _scroll = 0;
  double _h = 0, _content = 0;
  double? _dragY;
  double _dragScroll = 0;

  double get _view => math.max(0.0, _h - 2);
  double get _max => math.max(0.0, _content - _view);

  @override
  void didUpdateWidget(PxPanel old) {
    super.didUpdateWidget(old);
    final r = widget.reveal;
    if (r != null && r != old.reveal) {
      final view = _view;
      if (r.y < _scroll) {
        _scroll = r.y;
      } else if (r.y + r.h > _scroll + view) {
        _scroll = r.y + r.h - view;
      }
    }
  }

  double _snap(double v) {
    final max = _max.ceilToDouble();
    if (v <= 0) {
      return 0;
    }
    final s = widget.step > 1 ? (v / widget.step).roundToDouble() * widget.step : v.roundToDouble();
    return s >= _max - 0.5 ? max : s;
  }

  void _to(double v) {
    final n = _snap(v).clamp(0.0, _max.ceilToDouble());
    if (n != _scroll) {
      setState(() => _scroll = n);
    }
  }

  ({double y, double h}) _thumb() {
    final track = math.max(0.0, _h - 2 * _bar - 3);
    final th = _content <= 0 ? track : math.min(track, math.max(14.0, track * _view / _content));
    return (y: _bar + 2 + (track - th) * (_max > 0 ? _scroll / _max : 0), h: th);
  }

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth.floorToDouble();
        _h = box.maxHeight.floorToDouble();
        // the bar takes room: the content may then need more height
        var pw = w;
        _content = widget.contentHeight(pw);
        final hasBar = _view > 0 && _content > _view;
        if (hasBar) {
          pw = math.max(0.0, w - _bar - 1);
          _content = widget.contentHeight(pw);
        }
        _scroll = _snap(_scroll).clamp(0.0, _max.ceilToDouble());
        return Listener(
          onPointerPanZoomUpdate: (e) {
            if (hasBar && e.panDelta.dy != 0) {
              _to(_scroll - e.panDelta.dy);
            }
          },
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && hasBar) {
              final notch = widget.step > 1 ? math.max(1.0, (60 / widget.step).roundToDouble()) * widget.step : 60.0;
              _to(_scroll + (e.scrollDelta.dy / 100) * notch);
            }
          },
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: s.list.a < 0.999
                    ? PxCanvas(
                        sig: s.list,
                        paint: (canvas, size) => canvas.drawRect(
                          Offset.zero & size,
                          Paint()
                            ..color = s.list
                            ..blendMode = BlendMode.src,
                        ),
                      )
                    : ColoredBox(color: s.list),
              ),
              Positioned(
                left: 1,
                top: 1,
                width: math.max(0, pw - 2),
                height: math.max(0, _h - 2),
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: pw,
                    maxWidth: pw,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: Transform.translate(
                      offset: Offset(-1, -1 - _scroll),
                      child: SizedBox(width: pw, height: math.max(_content, _h), child: widget.builder(context, pw)),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: PxCanvas(
                    sig: (w, _h, s),
                    paint: (canvas, size) => Px.bevel(canvas, Rect.fromLTWH(0, 0, w, _h), s, raised: false),
                  ),
                ),
              ),
              if (hasBar)
                Positioned(
                  left: w - _bar - 1,
                  top: 0,
                  width: _bar + 1,
                  height: _h,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) {
                      final y = e.localPosition.dy;
                      final t = _thumb();
                      if (y < 1 + _bar) {
                        _to(_scroll - 20);
                      } else if (y > _h - 1 - _bar) {
                        _to(_scroll + 20);
                      } else if (y < t.y) {
                        _to(_scroll - (_h - 20));
                      } else if (y > t.y + t.h) {
                        _to(_scroll + (_h - 20));
                      } else {
                        _dragY = y;
                        _dragScroll = _scroll;
                      }
                    },
                    onPointerMove: (e) {
                      final from = _dragY;
                      final track = _h - 2 * _bar - 4, th = _thumb().h;
                      if (from != null && track - th > 0) {
                        _to(_dragScroll + (e.localPosition.dy - from) * _max / (track - th));
                      }
                    },
                    onPointerUp: (_) => _dragY = null,
                    onPointerCancel: (_) => _dragY = null,
                    child: PxCanvas(
                      sig: (_h, _scroll, _content, s),
                      paint: (canvas, size) {
                        final swap = PixelGlyphs.swapFor(RehlswTheme.of(context));
                        const x = 0.0;
                        Px.fill(canvas, s.track, x, 1, _bar, _h - 2);
                        Px.bevel(canvas, const Rect.fromLTWH(x, 1, _bar, _bar), s, raised: true);
                        Px.bevel(canvas, Rect.fromLTWH(x, _h - 1 - _bar, _bar, _bar), s, raised: true);
                        PixelGlyphs.paint(canvas, PixelGlyphs.arrowUp, const Offset(x + 3, 4), swap: swap);
                        PixelGlyphs.paint(canvas, PixelGlyphs.arrowDown, Offset(x + 3, _h - _bar + 3), swap: swap);
                        final t = _thumb();
                        final r = Rect.fromLTWH(x, t.y.floorToDouble(), _bar, t.h.floorToDouble());
                        Px.fill(canvas, s.window, r.left, r.top, r.width, r.height);
                        Px.bevel(canvas, r, s, raised: true);
                      },
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Lines of text of an old dialog: wrapped by words, 17 px each (14 in size 11), the baseline 12 (10).
class PxLines extends StatelessWidget {
  const PxLines(this.text, {super.key, this.size = 13, this.color, this.maxLines = 8, this.raw = false});

  final String text;

  /// Foreign data, never translated; else the whole text is translated before it is wrapped (13 S65).
  final bool raw;
  final double size;
  final Color? color;
  final int maxLines;

  static List<String> wrap(String text, double width, double size, int maxLines) {
    final res = <String>[];
    for (final para in text.split('\n')) {
      var cur = '';
      for (final w in para.split(' ')) {
        if (cur.isNotEmpty && Px.measure('$cur $w', size: size, raw: true) > width) {
          res.add(cur);
          cur = w;
        } else {
          cur = cur.isEmpty ? w : '$cur $w';
        }
      }
      res.add(cur);
    }
    return res.take(maxLines < 1 ? 1 : maxLines).toList();
  }

  @override
  Widget build(BuildContext context) {
    final col = color ?? S3.of(context).base;
    final lh = size >= 13 ? 17.0 : 14.0;
    return LayoutBuilder(
      builder: (context, box) {
        final shown = raw ? text : tr(text);
        final lines = wrap(shown, box.maxWidth, size, maxLines);
        return PxCanvas(
          sig: (shown, col, size, box.maxWidth),
          size: Size(box.maxWidth, lines.length * lh),
          paint: (canvas, _) {
            for (var i = 0; i < lines.length; i++) {
              Px.draw(canvas, lines[i], col, 0, (size >= 13 ? 12 : 10) + lh * i, size: size, raw: true);
            }
          },
        );
      },
    );
  }
}
