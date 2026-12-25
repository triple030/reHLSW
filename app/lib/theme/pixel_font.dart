import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import '../core/lang.dart';

/// Pixel text of the Original theme (13 S22): the Tahoma atlas of the old app as fonts (`tools/fonts/atlas2ttf.py`),
/// one family per face. A style asks with the marker family `Px2003`; [resolve] picks the face of
/// its size and weight and sets the font size to the face's pixels, so one font unit square is one screen pixel.
abstract final class PixelFont {
  static String marker(String look) => 'Px$look';

  static bool isPixel(TextStyle s) => s.fontFamily?.startsWith('Px') ?? false;

  /// The face of a page whose zoom lies between whole scales.
  static const String smoothFamily = 'Roboto';

  /// Test hooks: draw as a page does, and the device pixels of one logical pixel. null: the build and the view say.
  static bool? debugWeb;
  static double? debugRatio;

  /// Device pixels of one logical pixel in the first view.
  static double get ratio => debugRatio ?? PlatformDispatcher.instance.views.firstOrNull?.devicePixelRatio ?? 1;

  /// A page zoomed between whole scales (110 %, 125 %, 150 %): a browser stretches the pixel faces unevenly there, so
  /// the text takes [smoothFamily] in the same sizes and line heights. Never on the desktop.
  static bool get smooth {
    if (!(debugWeb ?? kIsWeb)) {
      return false;
    }
    final r = ratio;
    return (r - r.roundToDouble()).abs() > 0.01;
  }

  static _FaceWatch? _watch;

  /// Follows the zoom of a page: when [smooth] changes, every window is built and painted again.
  static void watch() {
    if (_watch == null) {
      WidgetsBinding.instance.addObserver(_watch = _FaceWatch());
    }
  }

  /// Face family, its pixel size, ascent + descent (cell), ascent and weight, for a look, text size and weight.
  static ({String family, int px, int cell, int ascent, FontWeight weight}) face(String look, double size, bool bold) {
    // a size without its own face: the nearest of 10, 11, 13, a tie goes up
    final s = size >= 12 ? 13 : (size >= 10.5 ? 11 : 10);
    final cell = s == 13 ? 15 : (s == 11 ? 13 : 12);
    final ascent = s == 13 ? 12 : s;
    if (smooth) {
      return (family: smoothFamily, px: s, cell: cell, ascent: ascent, weight: bold ? FontWeight.w700 : FontWeight.w400);
    }
    // a pixel face has its bold as a family of its own
    return (family: 'Px Tahoma $s${bold ? ' Bold' : ''}', px: s, cell: cell, ascent: ascent, weight: FontWeight.w400);
  }

  /// The style with its face: whole pixel size, the line height kept in whole pixels, no synthetic bold.
  static TextStyle resolve(TextStyle s) {
    final fam = s.fontFamily;
    if (fam == null || !fam.startsWith('Px') || fam.startsWith('Px ')) {
      return s;
    }
    final size = s.fontSize ?? 11;
    final f = face(fam.substring(2), size, (s.fontWeight ?? FontWeight.w400).value >= 600);
    final line = s.height == null ? null : (s.height! * size).roundToDouble();
    return s.copyWith(
      fontFamily: f.family,
      fontSize: f.px.toDouble(),
      fontWeight: f.weight,
      height: line == null ? null : line / f.px,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }

  /// [span] with every style that asks for a pixel face resolved ([parent]: the style around it).
  static InlineSpan span(InlineSpan span, TextStyle parent) {
    if (span is! TextSpan) {
      return span;
    }
    final own = span.style;
    final eff = own == null ? parent : parent.merge(own);
    return TextSpan(
      text: span.text,
      style: own == null ? null : resolve(eff),
      recognizer: span.recognizer,
      mouseCursor: span.mouseCursor,
      onEnter: span.onEnter,
      onExit: span.onExit,
      semanticsLabel: span.semanticsLabel,
      children: span.children == null ? null : <InlineSpan>[for (final c in span.children!) PixelFont.span(c, eff)],
    );
  }

  /// Half pixel the even leading leaves when line height minus cell is odd; [PixelSnap] takes it out (text sits lower).
  static double halfLead(TextStyle resolved) {
    final px = resolved.fontSize, h = resolved.height, fam = resolved.fontFamily;
    if (px == null || h == null || fam == null) {
      return 0;
    }
    final cell = _cells[fam] ?? (fam == smoothFamily ? _smoothCells[px.round()] : null);
    if (cell == null) {
      return 0;
    }
    return ((h * px).round() - cell).isOdd ? 0.5 : 0;
  }

  static const Map<String, int> _cells = <String, int>{
    'Px Tahoma 13': 15,
    'Px Tahoma 13 Bold': 15,
    'Px Tahoma 11': 13,
    'Px Tahoma 11 Bold': 13,
    'Px Tahoma 10': 12,
    'Px Tahoma 10 Bold': 12,
  };

  /// The cells of [smoothFamily] by its size, as [face] gives them.
  static const Map<int, int> _smoothCells = <int, int>{13: 15, 11: 13, 10: 12};
}

class _FaceWatch with WidgetsBindingObserver {
  bool _smooth = PixelFont.smooth;

  @override
  void didChangeMetrics() {
    final now = PixelFont.smooth;
    if (now != _smooth) {
      _smooth = now;
      Lang.redraw();
    }
  }
}

/// `Text` for every theme: a style that asks for a pixel face (the Original themes, 13 S22) gets the face of its size
/// and is painted on whole pixels; any other style is drawn as `Text` draws it.
class PText extends StatelessWidget {
  const PText(String this.data, {super.key, this.style, this.maxLines, this.softWrap, this.overflow, this.textAlign, this.raw = false}) : span = null;
  const PText.rich(InlineSpan this.span, {super.key, this.style, this.maxLines, this.softWrap, this.overflow, this.textAlign}) : data = null, raw = true;

  /// Foreign data (names, maps, player names): never translated (13 S65).
  final bool raw;

  final String? data;
  final InlineSpan? span;
  final TextStyle? style;
  final int? maxLines;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final eff = style == null || !style!.inherit ? (style ?? base) : base.merge(style);
    final pixel = PixelFont.isPixel(eff);
    final st = pixel ? PixelFont.resolve(eff) : style;
    final sp = span;
    final w = sp == null
        ? Text(raw ? data! : tr(data!), style: st, maxLines: maxLines, softWrap: softWrap, overflow: overflow, textAlign: textAlign)
        : Text.rich(
            pixel ? PixelFont.span(sp, eff) : sp,
            style: st,
            maxLines: maxLines,
            softWrap: softWrap,
            overflow: overflow,
            textAlign: textAlign,
          );
    return pixel ? PixelSnap(loose: false, down: PixelFont.halfLead(st!), child: w) : w;
  }
}

/// Puts its child on whole screen pixels: aligned in the given width with whole pixel gaps, and painted at a whole
/// device pixel of the window whatever its parents added (a scroll offset, a centred place, the display scale; 13 S22c,
/// S95b). Pixel text, pictures and menu rows are sharp only there.
class PixelSnap extends SingleChildRenderObjectWidget {
  const PixelSnap({super.key, this.align = TextAlign.left, this.down = 0, this.loose = true, super.child});

  /// false: the child keeps the given constraints and place; only the paint is put on whole pixels (boxes, pictures).
  final bool loose;

  final TextAlign align;

  /// The half pixel of an odd leading ([PixelFont.halfLead]).
  final double down;

  /// Each of [rows] on whole device pixels by itself (rows of a list whose height falls between device pixels).
  static List<Widget> each(List<Widget> rows) => <Widget>[for (final r in rows) PixelSnap(loose: false, child: r)];

  static double _ratio(BuildContext context) => MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;

  @override
  RenderPixelSnap createRenderObject(BuildContext context) => RenderPixelSnap(align, down)
    ..loose = loose
    ..ratio = _ratio(context);

  @override
  void updateRenderObject(BuildContext context, RenderPixelSnap renderObject) {
    renderObject
      ..align = align
      ..down = down
      ..loose = loose
      ..ratio = _ratio(context);
  }
}

class RenderPixelSnap extends RenderShiftedBox {
  RenderPixelSnap(this._align, this._down) : super(null);

  TextAlign _align;
  set align(TextAlign v) {
    if (v != _align) {
      _align = v;
      markNeedsLayout();
    }
  }

  bool _loose = true;
  set loose(bool v) {
    if (v != _loose) {
      _loose = v;
      markNeedsLayout();
    }
  }

  double _down;
  double get down => _down;
  set down(double v) {
    if (v != _down) {
      _down = v;
      markNeedsPaint();
    }
  }

  /// Device pixels per logical pixel: the grid the paint lands on.
  double _ratio = 1;
  set ratio(double v) {
    if (v > 0 && v != _ratio) {
      _ratio = v;
      markNeedsPaint();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) {
      return constraints.smallest;
    }
    return _loose ? constraints.constrain(c.getDryLayout(constraints.loosen())) : c.getDryLayout(constraints);
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    if (!_loose) {
      c.layout(constraints, parentUsesSize: true);
      size = c.size;
      (c.parentData! as BoxParentData).offset = Offset.zero;
      return;
    }
    c.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(c.size);
    final free = size.width - c.size.width;
    final dx = switch (_align) {
      TextAlign.center => (free / 2).floorToDouble(),
      TextAlign.right || TextAlign.end => free,
      _ => 0.0,
    };
    (c.parentData! as BoxParentData).offset = Offset(dx, ((size.height - c.size.height) / 2).floorToDouble());
  }

  static final Matrix4 _scratch = Matrix4.identity();
  static final List<RenderObject> _chain = <RenderObject>[];

  /// Computes global origin without allocating a Matrix4 or ancestor List.
  /// Ancestor RenderPixelSnaps compute their snap in O(1) from [transform] inside
  /// [applyPaintTransform], avoiding the exponential O(2^d) recursion of [localToGlobal].
  Offset _globalOrigin() {
    _chain.clear();
    RenderObject? cur = this;
    while (cur != null) {
      _chain.add(cur);
      cur = cur.parent;
    }
    _scratch.setIdentity();
    for (var i = _chain.length - 1; i > 0; i--) {
      _chain[i].applyPaintTransform(_chain[i - 1], _scratch);
    }
    _chain.clear();
    return _logical(_scratch);
  }

  /// The origin of [m] in logical pixels. The view at the root has scaled it by the device pixel ratio already, and
  /// [_snapAt] counts in logical pixels.
  static Offset _logical(Matrix4 m) {
    final s = m.storage;
    return Offset(s[12] / (s[0] == 0 ? 1 : s[0]), s[13] / (s[5] == 0 ? 1 : s[5]));
  }

  /// How far the child moves from its place to the next whole device pixel up and left. An odd leading goes to the lower
  /// half (the text sits half a pixel higher).
  Offset _snapAt(double x, double y) {
    final r = _ratio;
    final dx = (x * r + 0.001).floorToDouble() / r - x;
    final dy = ((y + _down) * r + 0.001).floorToDouble() / r - _down - y;
    return Offset(dx, dy);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) {
      return;
    }
    final at = _globalOrigin();
    context.paintChild(c, offset + (c.parentData! as BoxParentData).offset + _snapAt(at.dx, at.dy));
  }

  // the place the child is painted at: a PixelSnap inside this one measures from there in O(1)
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = _logical(transform);
    final o = (child.parentData! as BoxParentData).offset + _snapAt(at.dx, at.dy);
    transform.translateByDouble(o.dx, o.dy, 0, 1);
  }
}
