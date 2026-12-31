import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog;

import '../../theme/theme.dart';
import '../generated/icons.g.dart';
import 'icon_atlas.dart';
import 'paint_io.dart' if (dart.library.js_interop) 'paint_web.dart';

export '../generated/icons.g.dart';

/// Draws a skin icon (16 px grid) at [size] with [color].
class SkinIcon extends StatelessWidget {
  const SkinIcon(this.icon, {super.key, required this.color, this.size = 16});

  final RehlswIcon icon;
  final Color color;
  final double size;

  // 13 S95c: drawn on whole device pixels, wherever a text width or a centring puts it (its 1 px strokes stay sharp)
  @override
  Widget build(BuildContext context) => PixelSnap(
    loose: false,
    child: CustomPaint(size: Size.square(size), painter: _IconPainter(icon, color, size)),
  );
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.icon, this.color, this.size);

  final RehlswIcon icon;
  final Color color;
  final double size;

  @override
  void paint(Canvas canvas, Size s) {
    final k = size / 16;
    Paint? stroke;
    Paint? fill;
    canvas.save();
    canvas.scale(k);
    for (final p in iconParts(icon)) {
      if (p.fill) {
        fill ??= Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        canvas.drawPath(p.path, fill);
      } else {
        stroke ??= Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = (size <= 16 ? 1.0 : 1.25) / k
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true;
        canvas.drawPath(p.path, stroke);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.icon != icon || old.color != color || old.size != size;
}

/// The reHLSW logo mark, 16 px.
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, required this.head, required this.nine});

  final Color head;
  final Color nine;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(16),
    painter: LogoMarkPainter(head: head, nine: nine),
  );
}

/// The reHLSW app badge: flat vector mark centred on a dark rounded plate.
class RehlswAppBadge extends StatelessWidget {
  const RehlswAppBadge({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: const LogoMarkPainter(
      head: Color(0xFFFFB020),
      nine: Color(0xFFFFFFFF),
      plate: Color(0xFF1E1E22),
    ),
  );
}

/// Draws the two-part reHLSW logo mark, optionally centred inside a rounded plate.
class LogoMarkPainter extends CustomPainter {
  const LogoMarkPainter({required this.head, required this.nine, this.plate});

  final Color head;
  final Color nine;
  final Color? plate;

  static final List<Path> _paths = logoPaths();
  static final Rect _bounds = _paths[0].getBounds().expandToInclude(_paths[1].getBounds());

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final plateColor = plate;
    if (plateColor != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.shortestSide * 0.14)),
        Paint()
          ..color = plateColor
          ..isAntiAlias = true,
      );
    }
    final headPaint = Paint()
      ..color = head
      ..isAntiAlias = true;
    final ninePaint = Paint()
      ..color = nine
      ..isAntiAlias = true;
    if (plateColor == null && size == const Size.square(16)) {
      canvas
        ..drawPath(_paths[0], headPaint)
        ..drawPath(_paths[1], ninePaint);
      return;
    }
    final inset = plateColor != null ? size.shortestSide * 0.06 : 0.0;
    final target = Rect.fromLTWH(inset, inset, size.width - inset * 2, size.height - inset * 2);
    if (target.isEmpty) {
      return;
    }
    final scale = math.min(target.width / _bounds.width, target.height / _bounds.height);
    final dx = target.left + (target.width - _bounds.width * scale) / 2;
    final dy = target.top + (target.height - _bounds.height * scale) / 2;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale)
      ..translate(-_bounds.left, -_bounds.top)
      ..drawPath(_paths[0], headPaint)
      ..drawPath(_paths[1], ninePaint)
      ..restore();
  }

  @override
  bool shouldRepaint(LogoMarkPainter old) => old.head != head || old.nine != nine || old.plate != plate;
}

/// Windows 11 caption glyph, 10 x 10.
class CaptionGlyphView extends StatelessWidget {
  const CaptionGlyphView(this.glyph, {super.key, required this.color});

  final CaptionGlyph glyph;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size.square(10), painter: _GlyphPainter(glyph, color));
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);

  final CaptionGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      captionGlyph(glyph),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// The Restore button's two squares, 10 x 10, drawn as [CaptionGlyphView] draws Maximize.
class RestoreGlyphView extends StatelessWidget {
  const RestoreGlyphView({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size.square(10), painter: _RestorePainter(color));
}

class _RestorePainter extends CustomPainter {
  const _RestorePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas
      ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(0.5, 2.5, 7.5, 9.5), const Radius.circular(0.5)), p)
      ..drawPath(
        Path()
          ..moveTo(2.5, 2.5)
          ..lineTo(2.5, 0.5)
          ..lineTo(9.5, 0.5)
          ..lineTo(9.5, 7.5)
          ..lineTo(7.5, 7.5),
        p,
      );
  }

  @override
  bool shouldRepaint(_RestorePainter old) => old.color != color;
}

/// Every game icon decoded once at the start (icons never pop in): read and decoded in the background,
/// published at once as one map; every list, picker and menu draws from it in the same frame. Bounded: PNG files only, at
/// most 4000, each at most 64 KB.
abstract final class GameIconCache {
  static final ValueNotifier<Map<String, ui.Image>> images = ValueNotifier<Map<String, ui.Image>>(const <String, ui.Image>{});

  /// The web version has all icons in this one picture instead of [images]; null on the desktop. Never disposed while it is
  /// here: every [GameIcon] draws from it.
  static IconAtlas? atlas;

  /// Directory that was warmed into [images] (avoids per-icon sync disk existsSync checks).
  static String warmedDir = '';

  /// Microseconds from the start of [warm] to the published map (the cold start cost).
  static int? warmMicros;

  /// Decodes the icons of [dir].
  static Future<void> warm(String dir) async {
    if (dir.isEmpty) {
      return;
    }
    if (warmedDir == dir && (atlas != null || images.value.isNotEmpty)) {
      return;
    }
    final sw = Stopwatch()..start();
    final (out, sheet) = await loadIcons(dir);
    final prevImages = images.value;
    warmedDir = dir;
    atlas = sheet;
    images.value = Map<String, ui.Image>.unmodifiable(out);
    warmMicros = sw.elapsedMicroseconds;
    if (prevImages.isNotEmpty) {
      final keep = Set<ui.Image>.identity()..addAll(out.values);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final img in prevImages.values) {
          if (!keep.contains(img)) {
            img.dispose();
          }
        }
      });
    }
  }
}

/// A 16 px game icon from the icon folder, drawn 1:1 (pixel art is never scaled); empty when missing.
class GameIcon extends StatelessWidget {
  const GameIcon(this.name, {super.key, this.size = 16, this.placeholder = false, this.opacity = 1.0});

  /// No picture: a neutral mark instead of an empty place (Games window).
  final bool placeholder;

  /// Opacity applied directly to the image/placeholder without an offscreen Opacity saveLayer.
  final double opacity;

  static final RegExp _safeIconNameRx = RegExp(r'^[A-Za-z0-9_.\-]+$');

  static bool _isSafeIconName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('..') &&
      _safeIconNameRx.hasMatch(name);

  /// The picture of [name] exists.
  static bool exists(String name) {
    if (name.startsWith('file:')) {
      final p = '${name.substring(5)}-16.png';
      return _checkHave(p);
    }
    if (!_isSafeIconName(name) || dir.isEmpty) {
      return false;
    }
    if (GameIconCache.images.value.containsKey(name) || (GameIconCache.atlas?.places.containsKey(name) ?? false)) {
      return true;
    }
    if (GameIconCache.warmedDir == dir) {
      return false;
    }
    final path = '$dir/$name.png';
    return _checkHave(path);
  }

  /// A new import under [name] ("file:..."): forget what was known and drawn of its two files.
  static void forget(String name) {
    if (!name.startsWith('file:')) {
      return;
    }
    for (final s in const ['-16.png', '-32.png']) {
      final p = '${name.substring(5)}$s';
      _have.remove(p);
      evictIconFile(p);
    }
  }

  /// Icon name (file name without `.png`), or "file:" and the path of an imported picture without "-16.png" (Change
  /// icon, 08 G19: its own 16 and 32 px files).
  final String name;

  /// 16, or 32 (never scaled): 16 px built-in icons sit centred in a 32 px place; imported `file:` icons use `-32.png`.
  final int size;

  /// Folder of the icons (set at start).
  static String dir = '';
  static const int _maxHaveEntries = 2048;
  static final Map<String, bool> _have = <String, bool>{};

  @visibleForTesting
  static int get cachedExistCount => _have.length;

  @visibleForTesting
  static void clearExistCache() => _have.clear();

  static bool _checkHave(String path) {
    final hit = _have.remove(path);
    if (hit != null) {
      _have[path] = hit;
      return hit;
    }
    final ok = iconFileExists(path);
    if (_have.length >= _maxHaveEntries) {
      _have.remove(_have.keys.first);
    }
    _have[path] = ok;
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    // on whole device pixels, else the picture blurs (13 S22c, S95b: centred in a row of odd height, a scroll offset);
    // Original themes also align it in its place by whole pixels
    final w = _build(context);
    if (w is SizedBox && w.child == null) {
      return w;
    }
    return (RehlswTheme.maybeOf(context)?.colors.kit?.pixelArt ?? false) ? PixelSnap(child: w) : PixelSnap(loose: false, child: w);
  }

  Widget _missingIcon(BuildContext context) {
    if (DebugLog.enabled && name.isNotEmpty) {
      DebugLog.logOnce('asset:icon:$name', 'asset', 'miss kind=icon key=$name');
    }
    final base = RehlswTheme.of(context).textDisabled;
    return SizedBox(
      key: placeholder ? const ValueKey<String>('icon-placeholder') : null,
      width: size.toDouble(),
      height: size.toDouble(),
      child: placeholder ? CustomPaint(painter: _NoIconPainter(opacity >= 1.0 ? base : base.withValues(alpha: base.a * opacity))) : null,
    );
  }

  Widget _build(BuildContext context) {
    final op = opacity >= 1.0 ? null : AlwaysStoppedAnimation<double>(opacity);
    if (name.startsWith('file:')) {
      final s = size < 32 ? 16 : 32;
      final p = '${name.substring(5)}-$s.png';
      if (_checkHave(p)) {
        return iconFile(p, size: s.toDouble(), opacity: op, filterQuality: FilterQuality.medium);
      }
      return _missingIcon(context);
    }
    if (!_isSafeIconName(name)) {
      return _missingIcon(context);
    }
    // Check warmed memory cache before falling back to synchronous File.existsSync() on the UI thread.
    final cache = GameIconCache.images.value;
    final warmed = dir.isNotEmpty && GameIconCache.warmedDir == dir;
    final atlas = GameIconCache.atlas;
    final place = atlas?.places[name];
    if (atlas != null && place != null) {
      final icon = AtlasIcon(atlas: atlas.image, place: place, size: 16, opacity: opacity);
      return size < 32 ? icon : SizedBox(width: 32, height: 32, child: Center(child: icon));
    }
    final path = '$dir/$name.png';
    final ok = dir.isNotEmpty && (cache.containsKey(name) || (!warmed && _checkHave(path)));
    if (!ok) {
      return _missingIcon(context);
    }
    Widget image(String key, String p, double s) {
      final img = cache[key];
      if (img != null) {
        // Avoid mipmap generation (FilterQuality.medium) on 1:1 or upscaled icons.
        final fq = img.width > s || img.height > s ? FilterQuality.medium : FilterQuality.low;
        return RawImage(image: img, width: s, height: s, opacity: op, fit: BoxFit.contain, filterQuality: fq, isAntiAlias: true);
      }
      return iconFile(p, size: s, opacity: op, filterQuality: FilterQuality.low);
    }

    if (size < 32) {
      return image(name, path, 16);
    }
    return SizedBox(width: 32, height: 32, child: Center(child: image(name, path, 16)));
  }
}

/// Neutral mark of a game without a picture: a rounded square outline with a dot.
class _NoIconPainter extends CustomPainter {
  _NoIconPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 16;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(2.5 * k, 2.5 * k, 11 * k, 11 * k), Radius.circular(2 * k)), p);
    p.style = PaintingStyle.fill;
    canvas.drawCircle(Offset(8 * k, 8 * k), 1.5 * k, p);
  }

  @override
  bool shouldRepaint(_NoIconPainter old) => old.color != color;
}
