/// Kit parts drawn once per size and kept as pictures (13 S89a): a part's shadows, layers and gradients cost up to 45 ms
/// a frame when drawn again for every row, whereas a kept picture is one image draw.
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'kit.dart';
import 'tokens.g.dart';

final class _Key {
  _Key(this.node, this.colors, this.w, this.h, this.dpr, this.dim, this.skip);
  final KitNode node;
  final RehlswColors colors;
  final double w, h, dpr;
  final bool dim;
  final String skip;

  @override
  bool operator ==(Object o) =>
      o is _Key &&
      identical(o.node, node) &&
      identical(o.colors, colors) &&
      o.w == w &&
      o.h == h &&
      o.dpr == dpr &&
      o.dim == dim &&
      o.skip == skip;

  @override
  int get hashCode => Object.hash(identityHashCode(node), identityHashCode(colors), w, h, dpr, dim, skip);
}

final class _Entry {
  _Entry(this.image, this.margin);
  final ui.Image image;
  final double margin;
  int get bytes => image.width * image.height * 4;
}

/// The kept pictures, least recently used first; bounded by bytes.
abstract final class KitRaster {
  static final LinkedHashMap<_Key, _Entry> _kept = LinkedHashMap<_Key, _Entry>();
  static int _bytes = 0;

  /// Bytes all kept pictures take at most (a resize makes new sizes; the oldest go).
  static int cap = 32 << 20;

  /// A part larger than this (device pixels) is drawn directly: one big part a frame is cheap, its picture is not.
  static int maxPixels = 2500000;

  static int hits = 0, misses = 0;

  /// Colours seen first less than this ago are drawn directly: a dragged colour slider makes new colours every frame,
  /// and a picture of every part per step cost 70 ms (13 S89a).
  static int settleMs = 400;

  static final Stopwatch _clock = Stopwatch()..start();
  static final Expando<int> _born = Expando<int>('kit colours seen');
  static final List<RehlswColors> _recentColors = <RehlswColors>[];
  static bool _any = false;

  /// True while [c] is new: first seen within [settleMs] (a slider in motion). The first colours of a run are no change.
  static bool _changing(RehlswColors c) {
    final born = _born[c] ??= _any ? _clock.elapsedMilliseconds : -settleMs;
    _any = true;
    return _clock.elapsedMilliseconds - born < settleMs;
  }

  /// Flat solid rectangle with no children, effects, stroke or rounded corners (e.g. ListRow): faster as drawRect with zero image memory.
  static bool _isFlatSolid(KitNode n) =>
      n.kind == KitKind.frame &&
      n.children.isEmpty &&
      n.effects.isEmpty &&
      n.stroke == null &&
      n.fills.length == 1 &&
      n.fills.first.color != null &&
      n.opacity == 1 &&
      n.radii.every((v) => v == 0);

  /// Keeps at most the two most recently settled colour sets (active theme plus strong-selection copy) and frees older ones.
  static void _trackColors(RehlswColors c) {
    if (_recentColors.any((x) => identical(x, c))) {
      return;
    }
    _recentColors.add(c);
    if (_recentColors.length <= 2) {
      return;
    }
    _recentColors.removeAt(0);
    final drop = <_Key>[
      for (final k in _kept.keys)
        if (!_recentColors.any((x) => identical(x, k.colors))) k,
    ];
    for (final k in drop) {
      final old = _kept.remove(k)!;
      _bytes -= old.bytes;
      old.image.dispose();
    }
  }

  static int get bytes => _bytes;
  static int get length => _kept.length;

  /// Drops every kept picture (tests, a skin change frees the old ones by age).
  static void clear() {
    for (final e in _kept.values) {
      e.image.dispose();
    }
    _kept.clear();
    _recentColors.clear();
    _bytes = 0;
  }

  /// Draws [pick] into [size] at the canvas origin, from a kept picture when one fits.
  static void paint(ui.Canvas canvas, KitPick pick, ui.Size size, RehlswColors colors, double dpr, {Set<String> skip = const <String>{}}) =>
      paintNode(canvas, pick.root, ui.Offset.zero & size, colors, dpr, skip: skip, dim: pick.dim);

  /// Draws the layer [n] into [r], from a kept picture when one fits ([dim]: at half opacity).
  static void paintNode(
    ui.Canvas canvas,
    KitNode n,
    ui.Rect r,
    RehlswColors colors,
    double dpr, {
    Set<String> skip = const <String>{},
    bool dim = false,
  }) {
    final size = r.size;
    if (size.isEmpty || !size.isFinite) {
      return;
    }
    if (!dim && _isFlatSolid(n)) {
      if (!skip.contains(n.name) && n.shownIn(colors)) {
        final f = n.fills.first;
        final col = f.color!.of(colors);
        canvas.drawRect(r, ui.Paint()..color = f.opacity < 1 ? col.withValues(alpha: col.a * f.opacity) : col);
      }
      return;
    }
    final opacity = dim ? 0.5 : 1.0;
    if (size.width * size.height * dpr * dpr > maxPixels || _changing(colors)) {
      paintKit(canvas, n, r, colors, skip: skip, opacity: opacity, dpr: dpr, maskBlurs: true);
      return;
    }
    final key = _Key(n, colors, size.width, size.height, dpr, dim, skip.isEmpty ? '' : (skip.toList()..sort()).join(','));
    var e = _kept.remove(key);
    if (e != null) {
      hits++;
    } else {
      misses++;
      _trackColors(colors);
      final m = bleed(n);
      final pw = ((size.width + 2 * m) * dpr).ceil(), ph = ((size.height + 2 * m) * dpr).ceil();
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec)
        ..scale(dpr)
        ..translate(m, m);
      paintKit(c, n, ui.Offset.zero & size, colors, skip: skip, opacity: opacity);
      final pic = rec.endRecording();
      e = _Entry(pic.toImageSync(pw, ph), m);
      pic.dispose();
      _bytes += e.bytes;
      while (_bytes > cap && _kept.isNotEmpty) {
        final old = _kept.remove(_kept.keys.first)!;
        _bytes -= old.bytes;
        old.image.dispose();
      }
    }
    _kept[key] = e;
    final img = e.image;
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      ui.Rect.fromLTWH(r.left - e.margin, r.top - e.margin, img.width / dpr, img.height / dpr),
      // the picture has one pixel per device pixel. Between two of them a pixel look takes the nearest: its 1 px
      // bevels stay sharp at every zoom
      ui.Paint()..filterQuality = (colors.kit?.pixelArt ?? false) ? ui.FilterQuality.none : ui.FilterQuality.medium,
    );
  }

  /// How far [n] draws outside its box (outer shadows, outside strokes, layers past the edge), whole px, at most 64.
  static double bleed(KitNode n) => math.min(64, (kitBleed(n) + 1).ceilToDouble());
}
