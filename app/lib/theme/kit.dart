/// The kit of a skin (13 S86 to S88): every part and state of the skin's components as data, generated
/// from design exports. A part is a tree of layers placed by their constraints, and [paintKit] draws it
/// into any size. Text and icons are not drawn here: the widget draws its label with [KitVariant.text].
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'tokens.g.dart';

/// A colour: a role of the skin (resolved per mode through [RehlswColors.role]) or a fixed value.
@immutable
class KitColor {
  const KitColor(this.role) : argb = 0;
  const KitColor.fixed(this.argb) : role = null;

  final String? role;
  final int argb;

  Color of(RehlswColors c) => role == null ? Color(argb) : (c.role(role!) ?? const Color(0x00000000));
}

/// One stop of a linear gradient.
@immutable
class KitStop {
  const KitStop(this.at, this.color);
  final double at;
  final KitColor color;
}

/// A fill or stroke paint: solid ([color]), a linear gradient ([stops] from x0,y0 to x1,y1 in the box, 0..1) or a radial
/// one (centre x0,y0; x1,y1 and x2,y2 end its two axes).
@immutable
class KitPaint {
  const KitPaint(KitColor this.color, {this.opacity = 1})
    : stops = const <KitStop>[],
      x0 = 0,
      y0 = 0,
      x1 = 0,
      y1 = 0,
      x2 = 0,
      y2 = 0,
      radial = false;
  const KitPaint.linear(this.stops, {required this.x0, required this.y0, required this.x1, required this.y1, this.opacity = 1})
    : color = null,
      x2 = 0,
      y2 = 0,
      radial = false;
  const KitPaint.radial(
    this.stops, {
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.opacity = 1,
  }) : color = null,
       radial = true;

  final KitColor? color;
  final List<KitStop> stops;
  final double x0, y0, x1, y1, x2, y2;
  final double opacity;
  final bool radial;

  Paint paint(RehlswColors c, Rect r, [double extraAlpha = 1]) {
    final p = Paint()..isAntiAlias = true;
    final op = opacity * extraAlpha;
    if (color != null) {
      final col = color!.of(c);
      return p..color = op < 1 ? col.withValues(alpha: col.a * op) : col;
    }
    final cols = <Color>[
      for (final s in stops)
        () {
          final sc = s.color.of(c);
          return op < 1 ? sc.withValues(alpha: sc.a * op) : sc;
        }(),
    ];
    final at = <double>[for (final s in stops) s.at.clamp(0.0, 1.0)];
    Offset at01(double x, double y) => Offset(r.left + x * r.width, r.top + y * r.height);
    if (radial) {
      // the unit circle onto the ellipse: columns are the two axes, then the centre
      final c0 = at01(x0, y0), a = at01(x1, y1) - c0, b = at01(x2, y2) - c0;
      final m = Float64List.fromList(<double>[a.dx, a.dy, 0, 0, b.dx, b.dy, 0, 0, 0, 0, 1, 0, c0.dx, c0.dy, 0, 1]);
      p.shader = Gradient.radial(Offset.zero, 1, cols, at, TileMode.clamp, m);
      return p;
    }
    p.shader = Gradient.linear(at01(x0, y0), at01(x1, y1), cols, at);
    return p;
  }

  /// Covers fully: every colour opaque, no opacity.
  bool opaqueIn(RehlswColors c) =>
      opacity >= 1 && (color != null ? color!.of(c).a >= 1 : stops.isNotEmpty && stops.every((s) => s.color.of(c).a >= 1));

  /// The colour a widget uses where it needs one (the middle stop of a gradient).
  Color solid(RehlswColors c) => color?.of(c) ?? (stops.isEmpty ? const Color(0x00000000) : stops[stops.length ~/ 2].color.of(c));
}

enum KitAlign { inside, center, outside }

/// Strokes of a layer; [sides] top, right, bottom, left weights (null: all sides [weight]).
@immutable
class KitStroke {
  const KitStroke(
    this.paints, {
    this.weight = 1,
    this.align = KitAlign.inside,
    this.sides,
    this.round = false,
    this.dashes = const <double>[],
  });
  final List<KitPaint> paints;
  final double weight;
  final KitAlign align;
  final List<double>? sides;

  /// Round caps and joins (glyph strokes).
  final bool round;

  /// Dash pattern (e.g. `[1, 1]` for classic VGUI focus dots); empty: solid stroke.
  final List<double> dashes;
}

/// Mask mode of a layer (a mask child clips or luminance-masks all following siblings).
enum KitMask { none, vector, luminance }

/// A drop or inner shadow (Figma radius is the blur; sigma = radius / 2).
@immutable
class KitEffect {
  const KitEffect({required this.inner, required this.color, this.dx = 0, this.dy = 0, this.blur = 0, this.spread = 0});
  final bool inner;
  final KitColor color;
  final double dx, dy, blur, spread;
}

enum KitKind { frame, ellipse, vector, text }

/// Label style of a text layer: colour, size, bold, shadows.
@immutable
class KitText {
  const KitText({
    required this.color,
    required this.size,
    this.bold = false,
    this.stroke,
    this.shadows = const <KitEffect>[],
    this.x = 0,
    this.y = 0,
  });
  final KitColor color;
  final double size;
  final bool bold;

  /// The 0.5 px stroke that makes the regular face bold where its colour shows (reHLSW toggle-on-bold).
  final KitColor? stroke;
  final List<KitEffect> shadows;

  /// Place of the text in its part (design px).
  final double x, y;

  bool boldIn(RehlswColors c) => bold || (stroke != null && stroke!.of(c).a > 0);

  List<Shadow> shadowsOf(RehlswColors c) => <Shadow>[
    for (final e in shadows)
      if (!e.inner) Shadow(color: e.color.of(c), offset: Offset(e.dx, e.dy), blurRadius: e.blur / 2),
  ];
}

/// One layer: box, ellipse, vector path or text, placed in its parent by constraints ([h], [v]: min, max, stretch,
/// center, scale).
@immutable
class KitNode {
  const KitNode({
    this.name = '',
    this.kind = KitKind.frame,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.h0 = 'min',
    this.v0 = 'min',
    this.fills = const <KitPaint>[],
    this.stroke,
    this.effects = const <KitEffect>[],
    this.radii = const <double>[0, 0, 0, 0],
    this.opacity = 1,
    this.clip = false,
    this.path = '',
    this.evenOdd = false,
    this.mask = KitMask.none,
    this.text,
    this.mode = 0,
    this.children = const <KitNode>[],
  });

  /// Shown in every mode (0), only Dark (1), only Bright (2).
  final int mode;

  bool shownIn(RehlswColors c) => mode == 0 || (mode == 1) == c.isDark;

  final String name;
  final KitKind kind;
  final double x, y, w, h;

  /// Constraints: horizontal and vertical.
  final String h0, v0;
  final List<KitPaint> fills;
  final KitStroke? stroke;
  final List<KitEffect> effects;

  /// Corner radii: top left, top right, bottom right, bottom left.
  final List<double> radii;
  final double opacity;
  final bool clip;

  /// Vector: SVG like path (M, L, C, Z, absolute) in the layer's w x h box.
  final String path;
  final bool evenOdd;

  /// When not [KitMask.none], this node masks all following siblings in its parent.
  final KitMask mask;
  final KitText? text;
  final List<KitNode> children;

  /// The first layer named [n] (depth first), this one included.
  KitNode? find(String n) {
    if (name == n) {
      return this;
    }
    for (final c in children) {
      final f = c.find(n);
      if (f != null) {
        return f;
      }
    }
    return null;
  }

  /// The first text layer shown in [c]'s mode (the label), depth first; [name] narrows it (case-insensitive).
  KitText? labelIn(RehlswColors c, [String? name]) {
    if (!shownIn(c)) {
      return null;
    }
    if (text != null && (name == null || this.name == name || this.name.toLowerCase() == name.toLowerCase())) {
      return text;
    }
    for (final ch in children) {
      final t = ch.labelIn(c, name);
      if (t != null) {
        return t;
      }
    }
    return null;
  }

  Size get size => Size(w, h);
}

/// One variant of a component set: its properties ("State=Rest, Checked=Yes") and its layers.
@immutable
class KitVariant {
  const KitVariant(this.props, this.root);
  final Map<String, String> props;
  final KitNode root;
}

/// A component set (Button/Default, ListRow ...).
@immutable
class KitSet {
  const KitSet(this.variants);
  final List<KitVariant> variants;

  /// The variant for [want] (13 S88): exact, else with the state falling back (Pressed to Hover to Rest, Focus and
  /// Disabled to Rest; Disabled then draws at half opacity, [KitPick.dim]), other properties as given or the first.
  KitPick? pick(Map<String, String> want) {
    final state = want['State'];
    if (want.length == 1 && state != null) {
      return _pickStateOnly(state);
    }
    final chain = <String?>[state, if (state == 'Pressed') 'Hover', if (state != null && state != 'Rest') 'Rest'];
    for (final s in chain) {
      final w = <String, String>{...want, 'State': ?s};
      final v = _match(w);
      if (v != null) {
        return KitPick(v, dim: state == 'Disabled' && s != 'Disabled');
      }
    }
    return variants.isEmpty ? null : KitPick(variants.first);
  }

  KitVariant? _matchState(String s) {
    KitVariant? fallback;
    for (var i = 0; i < variants.length; i++) {
      final v = variants[i];
      final have = v.props['State'];
      if (have == s) {
        return v;
      }
      if (have == null && fallback == null) {
        fallback = v;
      }
    }
    return fallback;
  }

  KitPick? _pickStateOnly(String state) {
    var v = _matchState(state);
    if (v != null) {
      return KitPick(v);
    }
    if (state == 'Pressed') {
      v = _matchState('Hover');
      if (v != null) {
        return KitPick(v);
      }
    }
    if (state != 'Rest') {
      v = _matchState('Rest');
      if (v != null) {
        return KitPick(v, dim: state == 'Disabled');
      }
    }
    return variants.isEmpty ? null : KitPick(variants.first);
  }

  KitVariant? _match(Map<String, String> want) {
    KitVariant? best;
    var score = -1;
    for (final v in variants) {
      var ok = true;
      var n = 0;
      for (final e in want.entries) {
        final have = v.props[e.key];
        if (have == null) {
          continue;
        }
        if (have != e.value) {
          ok = false;
          break;
        }
        n++;
      }
      // the state must match when the variant has one
      if (ok && (want['State'] == null || v.props['State'] == null || v.props['State'] == want['State']) && n > score) {
        best = v;
        score = n;
      }
    }
    return best;
  }

  Size get size => variants.isEmpty ? Size.zero : variants.first.root.size;
}

/// A picked variant; [dim]: drawn at half opacity (a Disabled state the kit lacks).
@immutable
class KitPick {
  const KitPick(this.variant, {this.dim = false});
  final KitVariant variant;
  final bool dim;
  KitNode get root => variant.root;

  /// The label style in [c]'s mode ([name]: of that text layer).
  KitText? text(RehlswColors c, [String? name]) => variant.root.labelIn(c, name);
}

/// The kit of a classic skin: component sets by name, plus the skin's chrome code switches (13 S96).
@immutable
class SkinKit {
  const SkinKit({required this.name, required this.sets, required this.classic, this.pixelArt = false, this.fontFamily});

  final String name;
  final Map<String, KitSet> sets;

  /// Classic unified skin id (`'2003'`).
  final String classic;

  /// Sharp pixel-crisp edges (2003 Original; 13 S22, S96).
  final bool pixelArt;

  /// Skin font family (classic skins: Tahoma).
  final String? fontFamily;

  /// Family of the text styles: the pixel marker of the look in Original themes ([PixelFont]), else [fontFamily].
  String? get textFamily => pixelArt ? 'Px$classic' : fontFamily;

  KitSet? operator [](String set) => sets[set];

  /// Variant of [set] for [props] (13 S88), null when the kit has no such set.
  KitPick? pick(String set, [Map<String, String> props = const <String, String>{}]) => sets[set]?.pick(props);

  /// Design size of a set's first variant (chrome sizes, 13 S90); null when missing.
  Size? sizeOf(String set) => sets[set]?.size;

  /// Chrome sizes of the skin over [m] (13 S90): title bar, caption buttons, buttons, menu rows, list header, fields;
  /// the content layout stays.
  RehlswMetrics chrome(RehlswMetrics m) {
    final title = sizeOf('TitleBar')?.height;
    return m.copyWith(
      heightTitleBar: switch (classic) {
        '2003' => 31.0,
        _ => title,
      },
      heightCaptionButton: title,
      heightButton: sizeOf('Button/Default')?.height,
      heightButtonSmall: sizeOf('Button/Small')?.height,
      heightMenuRow: sizeOf('MenuItem')?.height,
      heightTooltip: sizeOf('Tooltip')?.height,
      rowHeader: sizeOf('ListHeader')?.height,
      heightField: sizeOf('Field')?.height,
      heightCombo: sizeOf('Combo')?.height,
    );
  }

  /// Width of the scroll lane (the ScrollBar part, 15).
  double? get scrollLane => sizeOf('ScrollBar')?.width;
}

/// Where [n] lies in a parent of design size [parent] drawn into [into] (Figma constraints).
Rect kitPlace(KitNode n, Size parent, Rect into) {
  (double, double) axis(String c, double pos, double len, double pLen, double start, double size) => switch (c) {
    'max' => (start + size - (pLen - pos - len) - len, len),
    'stretch' => (start + pos, math.max(0, size - (pLen - len))),
    'center' => (start + (size - len) / 2 + (pos + len / 2 - pLen / 2), len),
    'scale' => pLen <= 0 ? (start + pos, len) : (start + pos * size / pLen, len * size / pLen),
    _ => (start + pos, len),
  };
  final (x, w) = axis(n.h0, n.x, n.w, parent.width, into.left, into.width);
  final (y, h) = axis(n.v0, n.y, n.h, parent.height, into.top, into.height);
  return Rect.fromLTWH(x, y, w, h);
}

final Map<String, Path> _paths = <String, Path>{};

/// A vector's outline in its own design box.
Path kitPath(String d, {bool evenOdd = false}) => _paths.putIfAbsent('$evenOdd$d', () {
  final p = Path()..fillType = evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
  final t = d.split(' ');
  var i = 0;
  double n() => double.parse(t[i++]);
  while (i < t.length) {
    switch (t[i++]) {
      case 'M':
        p.moveTo(n(), n());
      case 'L':
        p.lineTo(n(), n());
      case 'C':
        p.cubicTo(n(), n(), n(), n(), n(), n());
      case 'Z':
        p.close();
      default:
        break;
    }
  }
  return p;
});

RRect _kitRRect(KitNode n, Rect r) {
  final rr = n.radii;
  final half = math.min(r.width, r.height) / 2;
  double cap(double v) => math.min(v, half);
  return RRect.fromRectAndCorners(
    r,
    topLeft: Radius.circular(cap(rr[0])),
    topRight: Radius.circular(cap(rr[1])),
    bottomRight: Radius.circular(cap(rr[2])),
    bottomLeft: Radius.circular(cap(rr[3])),
  );
}

/// The outline of [n] drawn at [r].
Path kitShape(KitNode n, Rect r) {
  switch (n.kind) {
    case KitKind.ellipse:
      return Path()..addOval(r);
    case KitKind.vector:
      final m = Matrix4Lite.fit(n.w, n.h, r);
      return kitPath(n.path, evenOdd: n.evenOdd).transform(m);
    case KitKind.frame:
    case KitKind.text:
      return Path()..addRRect(_kitRRect(n, r));
  }
}

final class _GeomKey {
  _GeomKey(this.node, this.w, this.h);
  final KitNode node;
  final double w, h;

  @override
  bool operator ==(Object o) => o is _GeomKey && identical(o.node, node) && o.w == w && o.h == h;

  @override
  int get hashCode => Object.hash(identityHashCode(node), w, h);
}

/// Cached local-space paths for (KitNode, Size) so repeated direct draws during colour drags reuse the same
/// Skia Path generation IDs and hit Skia's GPU blur mask cache instead of re-blurring on CPU every frame.
final class _KitGeom {
  _KitGeom(this.node, this.rect)
    : isPlainRect = node.kind == KitKind.frame && node.radii.every((v) => v == 0),
      rrect = node.kind == KitKind.frame && !node.radii.every((v) => v == 0) ? _kitRRect(node, rect) : null;

  final KitNode node;
  final Rect rect;
  final bool isPlainRect;
  final RRect? rrect;
  Path? _shape;
  Path? _insetShape;
  List<Path?>? _outerPaths;
  List<RRect?>? _outerRRects;
  List<Path?>? _outerClips;
  List<Path?>? _innerRings;

  Path get shape => _shape ??= kitShape(node, rect);

  Path insetShape(KitStroke s) {
    final existing = _insetShape;
    if (existing != null) {
      return existing;
    }
    final d = s.align == KitAlign.inside ? s.weight / 2 : -s.weight / 2;
    return _insetShape = kitShape(_inset(node, d), rect.deflate(d));
  }

  RRect? outerRRect(int i, KitEffect e) {
    if (node.kind != KitKind.frame) {
      return null;
    }
    final list = _outerRRects ??= List<RRect?>.filled(node.effects.length, null);
    final n = e.spread == 0 ? node : _spread(node, e.spread);
    return list[i] ??= _kitRRect(n, rect.inflate(e.spread)).shift(Offset(e.dx, e.dy));
  }

  Path outerPath(int i, KitEffect e) {
    final list = _outerPaths ??= List<Path?>.filled(node.effects.length, null);
    return list[i] ??= (e.spread == 0
        ? shape.shift(Offset(e.dx, e.dy))
        : kitShape(_spread(node, e.spread), rect.inflate(e.spread)).shift(Offset(e.dx, e.dy)));
  }

  Path outerClip(int i, KitEffect e) {
    final list = _outerClips ??= List<Path?>.filled(node.effects.length, null);
    return list[i] ??= Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(e.blur * 2 + e.spread + e.dx.abs() + e.dy.abs() + 2))
      ..addPath(shape, Offset.zero);
  }

  Path innerRing(int i, KitEffect e) {
    final list = _innerRings ??= List<Path?>.filled(node.effects.length, null);
    final existing = list[i];
    if (existing != null) {
      return existing;
    }
    final hole = kitShape(e.spread == 0 ? node : _spread(node, -e.spread), rect.deflate(e.spread)).shift(Offset(e.dx, e.dy));
    return list[i] = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(e.blur * 2 + e.spread + e.dx.abs() + e.dy.abs() + 8))
      ..addPath(hole, Offset.zero);
  }
}

final LinkedHashMap<_GeomKey, _KitGeom> _geomCache = LinkedHashMap<_GeomKey, _KitGeom>();
const int _geomCap = 512;

_KitGeom _geomOf(KitNode n, Size size) {
  final key = _GeomKey(n, size.width, size.height);
  var g = _geomCache.remove(key);
  if (g == null) {
    g = _KitGeom(n, Offset.zero & size);
    if (_geomCache.length >= _geomCap) {
      _geomCache.remove(_geomCache.keys.first);
    }
  }
  _geomCache[key] = g;
  return g;
}

final class _ShadowMaskKey {
  _ShadowMaskKey(this.node, this.effectIndex, this.w, this.h, this.dpr, this.opaque);
  final KitNode node;
  final int effectIndex;
  final double w, h, dpr;
  final bool opaque;

  @override
  bool operator ==(Object o) =>
      o is _ShadowMaskKey &&
      identical(o.node, node) &&
      o.effectIndex == effectIndex &&
      o.w == w &&
      o.h == h &&
      o.dpr == dpr &&
      o.opaque == opaque;

  @override
  int get hashCode => Object.hash(identityHashCode(node), effectIndex, w, h, dpr, opaque);
}

final class _ShadowMask {
  _ShadowMask(this.image, this.left, this.top, this.dpr);
  final Image image;
  final double left, top, dpr;
  int get bytes => image.width * image.height * 4;
}

/// Colour-independent alpha masks for blurred kit shadows: baked once in pure white and tinted with
/// BlendMode.modulate on every colour-slider frame so Skia never re-runs CPU/GPU Gaussian blur passes.
final LinkedHashMap<_ShadowMaskKey, _ShadowMask> _shadowMasks = LinkedHashMap<_ShadowMaskKey, _ShadowMask>();
int _shadowMaskBytes = 0;
const int _shadowMaskCap = 8 << 20;
const int _shadowMaskMaxPixels = 400000;

_ShadowMask? _shadowMaskOf(_KitGeom g, int i, KitEffect e, double dpr, {required bool opaque}) {
  final pad = e.inner ? 1.0 : (e.blur * 1.5 + e.spread + math.max(e.dx.abs(), e.dy.abs()) + 1).ceilToDouble();
  final w = g.rect.width + 2 * pad, h = g.rect.height + 2 * pad;
  final pw = (w * dpr).ceil(), ph = (h * dpr).ceil();
  if (pw <= 0 || ph <= 0 || pw * ph > _shadowMaskMaxPixels) {
    return null;
  }
  final key = _ShadowMaskKey(g.node, i, g.rect.width, g.rect.height, dpr, opaque);
  var m = _shadowMasks.remove(key);
  if (m == null) {
    final rec = PictureRecorder();
    final c = Canvas(rec)
      ..scale(dpr)
      ..translate(pad, pad);
    final p = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, e.blur / 2);
    if (e.inner) {
      c.save();
      _clipGeom(c, g);
      c
        ..drawPath(g.innerRing(i, e), p)
        ..restore();
    } else if (opaque) {
      final rr = g.outerRRect(i, e);
      if (rr != null) {
        c.drawRRect(rr, p);
      } else {
        c.drawPath(g.outerPath(i, e), p);
      }
    } else {
      c
        ..save()
        ..clipPath(g.outerClip(i, e))
        ..drawPath(g.outerPath(i, e), p)
        ..restore();
    }
    final pic = rec.endRecording();
    m = _ShadowMask(pic.toImageSync(pw, ph), -pad, -pad, dpr);
    pic.dispose();
    _shadowMaskBytes += m.bytes;
    while (_shadowMaskBytes > _shadowMaskCap && _shadowMasks.isNotEmpty) {
      final old = _shadowMasks.remove(_shadowMasks.keys.first)!;
      _shadowMaskBytes -= old.bytes;
      old.image.dispose();
    }
  }
  _shadowMasks[key] = m;
  return m;
}

void _drawShadowMask(Canvas canvas, _ShadowMask m, Color col) {
  final img = m.image;
  canvas.drawImageRect(
    img,
    Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
    Rect.fromLTWH(m.left, m.top, img.width / m.dpr, img.height / m.dpr),
    Paint()
      ..colorFilter = ColorFilter.mode(col, BlendMode.modulate)
      ..filterQuality = FilterQuality.medium,
  );
}

/// A scale and move from a w x h design box into [r] as a column major 4 x 4 matrix.
abstract final class Matrix4Lite {
  static Float64List fit(double w, double h, Rect r) {
    final sx = w <= 0 ? 1.0 : r.width / w, sy = h <= 0 ? 1.0 : r.height / h;
    return Float64List.fromList(<double>[sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, 1, 0, r.left, r.top, 0, 1]);
  }
}

void _clipGeom(Canvas canvas, _KitGeom g) {
  if (g.isPlainRect) {
    canvas.clipRect(g.rect);
  } else if (g.rrect != null) {
    canvas.clipRRect(g.rrect!);
  } else {
    canvas.clipPath(g.shape);
  }
}

/// Draws [n] into [r]: drop shadows, fills, inner shadows, children, strokes (the order of the design tool). Layers named
/// in [skip] and every text layer are left out (the widget draws them). [maskBlurs]: cache blurred shadows as
/// colour-independent alpha masks at [dpr] (used during direct draws so colour drags skip Gaussian blurs).
void paintKit(
  Canvas canvas,
  KitNode n,
  Rect r,
  RehlswColors c, {
  Set<String> skip = const <String>{},
  double opacity = 1,
  double dpr = 1,
  bool maskBlurs = false,
}) {
  if (n.kind == KitKind.text || skip.contains(n.name) || !n.shownIn(c)) {
    return;
  }
  final alpha = n.opacity * opacity;
  if (alpha <= 0) {
    return;
  }
  final moved = r.left != 0 || r.top != 0;
  if (moved) {
    canvas
      ..save()
      ..translate(r.left, r.top);
  }
  final lr = Offset.zero & r.size;
  // A leaf node with a single fill applies alpha directly to its fill paint instead of allocating an offscreen saveLayer.
  final leafAlpha = alpha < 1 && n.children.isEmpty && n.effects.isEmpty && n.stroke == null && n.fills.length <= 1;
  final layer = alpha < 1 && !leafAlpha;
  final fillAlpha = leafAlpha ? alpha : 1.0;
  if (layer) {
    // as tight as the part draws (a 64 px margin made every row's layer 8 times its size)
    canvas.saveLayer(lr.inflate(kitBleed(n) + 1), Paint()..color = Color.fromARGB((alpha * 255).round(), 0, 0, 0));
  }
  final hasShape = n.fills.isNotEmpty || n.stroke != null || n.effects.isNotEmpty;
  final g = (hasShape || (n.children.isNotEmpty && n.clip)) ? _geomOf(n, r.size) : null;
  final opaque = n.effects.isNotEmpty && n.fills.any((f) => f.opaqueIn(c));
  for (var i = 0; i < n.effects.length; i++) {
    final e = n.effects[i];
    if (e.inner) {
      continue;
    }
    final col = e.color.of(c);
    if (col.a == 0) {
      continue;
    }
    if (opaque && e.blur == 0 && e.spread <= 0 && e.dx == 0 && e.dy == 0) {
      continue;
    }
    if (maskBlurs && e.blur > 0) {
      final mask = _shadowMaskOf(g!, i, e, dpr, opaque: opaque);
      if (mask != null) {
        _drawShadowMask(canvas, mask, col);
        continue;
      }
    }
    final p = Paint()..color = col;
    if (e.blur > 0) {
      p.maskFilter = MaskFilter.blur(BlurStyle.normal, e.blur / 2);
    }
    if (opaque) {
      // behind an opaque fill: the fill hides the shadow inside the shape; drawRRect hits Skia's analytic GPU blur
      final rr = g!.outerRRect(i, e);
      if (rr != null) {
        canvas.drawRRect(rr, p);
      } else {
        canvas.drawPath(g.outerPath(i, e), p);
      }
      continue;
    }
    // the shadow shows outside the shape only (even odd: the rect without the shape, no path operation)
    canvas
      ..save()
      ..clipPath(g!.outerClip(i, e))
      ..drawPath(g.outerPath(i, e), p)
      ..restore();
  }
  if (hasShape) {
    for (final f in n.fills) {
      final paint = f.paint(c, lr, fillAlpha);
      if (g!.isPlainRect) {
        canvas.drawRect(lr, paint);
      } else if (g.rrect != null) {
        canvas.drawRRect(g.rrect!, paint);
      } else if (n.kind == KitKind.ellipse) {
        canvas.drawOval(lr, paint);
      } else {
        canvas.drawPath(g.shape, paint);
      }
    }
  }
  for (var i = 0; i < n.effects.length; i++) {
    final e = n.effects[i];
    if (!e.inner) {
      continue;
    }
    final col = e.color.of(c);
    if (col.a == 0) {
      continue;
    }
    if (maskBlurs && e.blur > 0) {
      final mask = _shadowMaskOf(g!, i, e, dpr, opaque: false);
      if (mask != null) {
        _drawShadowMask(canvas, mask, col);
        continue;
      }
    }
    final p = Paint()..color = col;
    if (e.blur > 0) {
      p.maskFilter = MaskFilter.blur(BlurStyle.normal, e.blur / 2);
    }
    canvas.save();
    _clipGeom(canvas, g!);
    canvas
      ..drawPath(g.innerRing(i, e), p)
      ..restore();
  }
  if (n.children.isNotEmpty) {
    if (n.clip) {
      canvas.save();
      _clipGeom(canvas, g!);
    }
    var maskIdx = -1;
    for (var i = 0; i < n.children.length; i++) {
      final ch = n.children[i];
      if (ch.mask != KitMask.none && ch.shownIn(c) && !skip.contains(ch.name)) {
        maskIdx = i;
        break;
      }
    }
    if (maskIdx < 0) {
      for (final ch in n.children) {
        paintKit(canvas, ch, kitPlace(ch, n.size, lr), c, skip: skip, dpr: dpr, maskBlurs: maskBlurs);
      }
    } else {
      for (var i = 0; i < maskIdx; i++) {
        final ch = n.children[i];
        paintKit(canvas, ch, kitPlace(ch, n.size, lr), c, skip: skip, dpr: dpr, maskBlurs: maskBlurs);
      }
      final maskNode = n.children[maskIdx];
      final mr = kitPlace(maskNode, n.size, lr);
      if (maskNode.mask == KitMask.vector) {
        canvas.save();
        canvas.clipPath(kitShape(maskNode, mr));
        for (var i = maskIdx + 1; i < n.children.length; i++) {
          final ch = n.children[i];
          paintKit(canvas, ch, kitPlace(ch, n.size, lr), c, skip: skip, dpr: dpr, maskBlurs: maskBlurs);
        }
        canvas.restore();
      } else {
        // Luminance mask: fill opaque black under the mask so anti-aliased edges keep exact fractional luminance.
        final bounds = lr.inflate(kitBleed(n) + 4);
        canvas.saveLayer(bounds, Paint());
        for (var i = maskIdx + 1; i < n.children.length; i++) {
          final ch = n.children[i];
          paintKit(canvas, ch, kitPlace(ch, n.size, lr), c, skip: skip, dpr: dpr, maskBlurs: maskBlurs);
        }
        canvas.saveLayer(
          bounds,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..colorFilter = const ColorFilter.matrix(<double>[
              0, 0, 0, 0, 0, //
              0, 0, 0, 0, 0,
              0, 0, 0, 0, 0,
              0.2126, 0.7152, 0.0722, 0, 0,
            ]),
        );
        canvas.drawRect(bounds, Paint()..color = const Color(0xFF000000));
        paintKit(canvas, maskNode, mr, c, skip: skip, dpr: dpr, maskBlurs: maskBlurs);
        canvas
          ..restore()
          ..restore();
      }
    }
    if (n.clip) {
      canvas.restore();
    }
  }
  final s = n.stroke;
  if (s != null && s.weight > 0) {
    final aa = !(c.kit?.pixelArt ?? false);
    for (final sp in s.paints) {
      final paint = sp.paint(c, lr)..isAntiAlias = aa;
      final sides = s.sides;
      if (sides != null && n.kind == KitKind.frame) {
        // single sides: bars inside the box
        final w = s.weight;
        if (sides[0] > 0) canvas.drawRect(Rect.fromLTWH(0, 0, lr.width, sides[0] * w), paint);
        if (sides[1] > 0) canvas.drawRect(Rect.fromLTWH(lr.width - sides[1] * w, 0, sides[1] * w, lr.height), paint);
        if (sides[2] > 0) canvas.drawRect(Rect.fromLTWH(0, lr.height - sides[2] * w, lr.width, sides[2] * w), paint);
        if (sides[3] > 0) canvas.drawRect(Rect.fromLTWH(0, 0, sides[3] * w, lr.height), paint);
        continue;
      }
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.weight
        ..strokeCap = s.round ? StrokeCap.round : StrokeCap.butt
        ..strokeJoin = s.round ? StrokeJoin.round : StrokeJoin.miter;
      final base = (n.kind == KitKind.vector || s.align == KitAlign.center) ? g!.shape : g!.insetShape(s);
      canvas.drawPath(s.dashes.isEmpty ? base : _dashPath(base, s.dashes), paint);
    }
  }
  if (layer) {
    canvas.restore();
  }
  if (moved) {
    canvas.restore();
  }
}

/// Splits [src] into dash segments following [pattern] (e.g. `[1, 1]` for VGUI focus dots).
Path _dashPath(Path src, List<double> pattern) {
  final out = Path();
  if (pattern.isEmpty) {
    return src;
  }
  for (final metric in src.computeMetrics()) {
    var d = 0.0;
    var i = 0;
    while (d < metric.length) {
      final len = math.max(0.5, pattern[i % pattern.length]);
      if (i.isEven) {
        out.addPath(metric.extractPath(d, math.min(d + len, metric.length)), Offset.zero);
      }
      d += len;
      i++;
    }
  }
  return out;
}

/// How far [n] draws outside its box: outer shadows, outside strokes, layers past the edge (design px).
double kitBleed(KitNode n) => _bleeds[n] ??= _bleedOf(n);

final Expando<double> _bleeds = Expando<double>('kit bleed');

double _bleedOf(KitNode n) {
  var m = 0.0;
  for (final e in n.effects) {
    if (!e.inner) {
      m = math.max(m, e.blur * 1.5 + e.spread + math.max(e.dx.abs(), e.dy.abs()));
    }
  }
  final s = n.stroke;
  if (s != null) {
    m = math.max(m, s.align == KitAlign.outside ? s.weight : (s.align == KitAlign.center ? s.weight / 2 : 0));
  }
  for (final ch in n.children) {
    final over = <double>[-ch.x, -ch.y, ch.x + ch.w - n.w, ch.y + ch.h - n.h].fold<double>(0, math.max);
    m = math.max(m, _bleedOf(ch) + over);
  }
  return m;
}

/// [n] with its radii made smaller by [d] (a stroke drawn inside).
KitNode _inset(KitNode n, double d) => KitNode(
  kind: n.kind,
  x: n.x,
  y: n.y,
  w: n.w,
  h: n.h,
  radii: <double>[for (final v in n.radii) math.max(0, v - d)],
  path: n.path,
  evenOdd: n.evenOdd,
);

/// [n] with its non-zero radii expanded by [d] (outer shadow spread; negative [d] shrinks inner shadow spread).
KitNode _spread(KitNode n, double d) => KitNode(
  kind: n.kind,
  x: n.x,
  y: n.y,
  w: n.w,
  h: n.h,
  radii: <double>[for (final v in n.radii) v > 0 ? math.max(0, v + d) : 0],
  path: n.path,
  evenOdd: n.evenOdd,
);
