import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../theme/theme.dart';
import 'pixel_glyphs.dart';

/// The program has the keyboard (a focused window). Classic title bars draw lit or unlit by it, as the old clients did.
abstract final class AppActive {
  static final ValueNotifier<bool> now = ValueNotifier<bool>(_of(WidgetsBinding.instance.lifecycleState));
  static AppLifecycleListener? _listener;

  // unknown at the start (and in check runs, which never take the keyboard): unlit. A page tells no state until its
  // tab is left for the first time, and it is in front when it loads
  static bool _of(AppLifecycleState? s) => s == AppLifecycleState.resumed || (kIsWeb && s == null);

  static void watch() => _listener ??= AppLifecycleListener(onStateChange: (s) => now.value = _of(s));
}

/// One line of text of a classic look by size (13, 11, 10) in a box as high as the face: the top is the baseline minus
/// [ascent]. Original themes draw the pixel face, vector themes the skin's font in the same box.
class PxText extends StatelessWidget {
  const PxText(this.text, {super.key, this.size = 13, this.bold = false, required this.color, this.ellipsis = false, this.raw = false});

  /// Foreign data (names, maps): never translated.
  final bool raw;

  final String text;
  final double size;
  final bool bold;
  final Color color;
  final bool ellipsis;

  /// Pixels from the top of the box to the baseline.
  static int ascent(BuildContext context, double size, {bool bold = false}) {
    final look = RehlswTheme.of(context).kit?.classic ?? '2003';
    return PixelFont.face(look, size, bold).ascent;
  }

  /// At [x] with the baseline at [baseline], inside a Stack (the old app's draw calls).
  static Widget at(BuildContext context, double x, double baseline, String text, {double size = 13, bool bold = false, required Color color}) =>
      Positioned(
        left: x,
        top: baseline - ascent(context, size, bold: bold),
        child: PxText(text, size: size, bold: bold, color: color),
      );

  @override
  Widget build(BuildContext context) {
    final kit = RehlswTheme.of(context).kit;
    final f = PixelFont.face(kit?.classic ?? '2003', size, bold);
    final pixel = kit?.pixelArt ?? false;
    final style = pixel
        ? TextStyle(fontFamily: f.family, fontWeight: f.weight, fontSize: f.px.toDouble(), height: f.cell / f.px, color: color)
        : TextStyle(
            fontFamily: kit?.fontFamily,
            fontFamilyFallback: RehlswTextStyles.fallback,
            fontSize: size,
            height: f.cell / size,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            color: color,
          );
    final t = Text(
      raw ? text : tr(text),
      maxLines: 1,
      softWrap: false,
      overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.clip,
      style: style.copyWith(leadingDistribution: TextLeadingDistribution.even),
    );
    return pixel ? PixelSnap(child: t) : t;
  }
}

/// 1 px bevel of the 2003 look: raised = light at the top and left, dark at the bottom and right; sunken the reverse.
/// [line] is its width where 1 px is no whole number of device pixels.
void paintBevel(Canvas canvas, Rect r, {required bool raised, required Color light, required Color dark, double line = 1}) {
  final tl = Paint()
    ..color = raised ? light : dark
    ..isAntiAlias = false;
  final br = Paint()
    ..color = raised ? dark : light
    ..isAntiAlias = false;
  canvas
    ..drawRect(Rect.fromLTWH(r.left, r.top, r.width - line, line), tl)
    ..drawRect(Rect.fromLTWH(r.left, r.top, line, r.height - line), tl)
    ..drawRect(Rect.fromLTWH(r.left, r.bottom - line, r.width, line), br)
    ..drawRect(Rect.fromLTWH(r.right - line, r.top, line, r.height), br);
}

/// Minimize or Close of the 2003 title bar, 18 x 18: the bevel only in a lit window or while pressed (then sunken, the
/// glyph 1 px down and right).
class CaptionButton2003 extends StatelessWidget {
  const CaptionButton2003({super.key, required this.close, required this.active, required this.pressed});

  final bool close;
  final bool active;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return CustomPaint(
      size: const Size(18, 18),
      painter: _CaptionPainter(
        close,
        active,
        pressed,
        c.role('frame/light') ?? c.etchLight,
        c.role('frame/dark') ?? c.etchDark,
        PixelGlyphs.swapFor(c),
      ),
    );
  }
}

class _CaptionPainter extends CustomPainter {
  const _CaptionPainter(this.close, this.active, this.pressed, this.light, this.dark, this.swap);

  final bool close;
  final bool active;
  final bool pressed;
  final Color light;
  final Color dark;
  final Map<int, int>? swap;

  @override
  void paint(Canvas canvas, Size size) {
    if (active || pressed) {
      paintBevel(canvas, Offset.zero & size, raised: !pressed, light: light, dark: dark);
    }
    final d = pressed ? 1.0 : 0.0;
    PixelGlyphs.paint(canvas, close ? PixelGlyphs.close : PixelGlyphs.minimize, close ? Offset(4 + d, 3 + d) : Offset(3 + d, 11 + d), swap: swap);
  }

  @override
  bool shouldRepaint(_CaptionPainter old) =>
      old.close != close || old.active != active || old.pressed != pressed || old.light != light || old.dark != dark || old.swap != swap;
}

/// Maximize or Restore of the 2003 title bar on a page, 18 x 18, with the bevel of [CaptionButton2003].
class MaximizeButton2003 extends StatelessWidget {
  const MaximizeButton2003({super.key, required this.restore, required this.active, required this.pressed});

  final bool restore;
  final bool active;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return CustomPaint(
      size: const Size(18, 18),
      painter: _MaximizePainter(restore, active, pressed, c.role('frame/light') ?? c.etchLight, c.role('frame/dark') ?? c.etchDark),
    );
  }
}

class _MaximizePainter extends CustomPainter {
  const _MaximizePainter(this.restore, this.active, this.pressed, this.light, this.dark);

  final bool restore, active, pressed;
  final Color light, dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (active || pressed) {
      paintBevel(canvas, Offset.zero & size, raised: !pressed, light: light, dark: dark);
    }
    final p = Paint()
      ..color = light
      ..isAntiAlias = false;
    final d = pressed ? 1.0 : 0.0;
    void fill(double x, double y, double w, double h) => canvas.drawRect(Rect.fromLTWH(x + d, y + d, w, h), p);
    // a small window: a title line of 2 px, the other sides 1 px
    void box(double x, double y, double s) {
      fill(x, y, s, 2);
      fill(x, y, 1, s);
      fill(x + s - 1, y, 1, s);
      fill(x, y + s - 1, s, 1);
    }

    if (!restore) {
      box(4, 4, 10);
      return;
    }
    box(4, 7, 7);
    // the window behind it: only what the front one leaves free
    fill(7, 4, 7, 2);
    fill(7, 4, 1, 3);
    fill(13, 4, 1, 7);
    fill(11, 10, 3, 1);
  }

  @override
  bool shouldRepaint(_MaximizePainter old) =>
      old.restore != restore || old.active != active || old.pressed != pressed || old.light != light || old.dark != dark;
}

/// The program's mark in one colour, 16 x 16 (`pixel/logo-mark-16.png` as a mask). A larger [size] shows its pixels
/// larger, each one sharp.
class TitleMark extends StatefulWidget {
  const TitleMark({super.key, required this.color, this.size = 16});

  final Color color;
  final double size;

  @override
  State<TitleMark> createState() => _TitleMarkState();
}

class _TitleMarkState extends State<TitleMark> {
  static ui.Image? _mask;
  static Future<void>? _loading;

  @override
  void initState() {
    super.initState();
    if (_mask == null) {
      _loading ??= _load();
      _loading!.then((_) {
        if (mounted) {
          setState(() {});
        }
      });
    }
  }

  static Future<void> _load() async {
    try {
      final data = await rootBundle.load('pixel/logo-mark-16.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      _mask = (await codec.getNextFrame()).image;
    } on Object {
      // no mark: the place stays empty
    }
  }

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(widget.size), painter: _MarkPainter(_mask, widget.color));
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.mask, this.color);

  final ui.Image? mask;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final m = mask;
    if (m == null) {
      return;
    }
    final p = Paint()
      ..filterQuality = FilterQuality.none
      ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn);
    if (size.width == m.width && size.height == m.height) {
      canvas.drawImage(m, Offset.zero, p);
    } else {
      canvas.drawImageRect(m, Rect.fromLTWH(0, 0, m.width.toDouble(), m.height.toDouble()), Offset.zero & size, p);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mask != mask || old.color != color;
}

/// Colour between [a] and [b], channels cut to whole numbers as the old app did.
Color mixColor(Color a, Color b, double t) {
  int ch(double x, double y) {
    final from = (x * 255.0).round(), to = (y * 255.0).round();
    return (from + (to - from) * t).truncate();
  }

  return Color.fromARGB(255, ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b));
}

/// The lock of a password server in the 2003 list, 7 x 10 pixels.
class PixelLock extends StatelessWidget {
  const PixelLock({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size(7, 10), painter: _LockPainter(color));
}

class _LockPainter extends CustomPainter {
  const _LockPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    canvas
      ..drawRect(const Rect.fromLTWH(2, 0, 3, 1), p)
      ..drawRect(const Rect.fromLTWH(1, 1, 1, 3), p)
      ..drawRect(const Rect.fromLTWH(5, 1, 1, 3), p)
      ..drawRect(const Rect.fromLTWH(0, 4, 7, 6), p);
  }

  @override
  bool shouldRepaint(_LockPainter old) => old.color != color;
}

/// The scroll bar of a 2003 list, 17 px wide, from the top of the column titles to the bottom of the list (old app): an
/// 18 px arrow button at each end, the track between them, the thumb only while rows overflow.
/// Where a dragged slider was taken, kept while its bar is built again (each step of a drag builds it).
class GrabHold extends StatefulWidget {
  const GrabHold({super.key, required this.builder});

  final Widget Function(BuildContext context, GrabAt grab) builder;

  @override
  State<GrabHold> createState() => _GrabHoldState();
}

class GrabAt {
  /// Pixels from the slider's top to the pointer.
  double y = 0;
}

class _GrabHoldState extends State<GrabHold> {
  final GrabAt _grab = GrabAt();

  @override
  Widget build(BuildContext context) => widget.builder(context, _grab);
}

class ScrollBar2003 extends StatelessWidget {
  const ScrollBar2003({super.key, required this.rows, required this.visible, required this.first, required this.onTo, this.step = 1});

  /// What a click on a button moves (a bar counted in pixels moves more than 1).
  final int step;
  final int rows;
  final int visible;
  final int first;
  final ValueChanged<int> onTo;

  int get _max => rows > visible ? rows - visible : 0;

  ({double top, double size}) _thumb(double h) {
    final track = h - 36;
    if (_max == 0 || track <= 0) {
      return (top: 18, size: track < 0 ? 0 : track);
    }
    final minTh = track < 16.0 ? track : 16.0;
    final th = (track * visible / rows).clamp(minTh, track);
    return (top: 18 + (track - th) * first / _max, size: th);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return GrabHold(
      builder: (context, grab) => LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight;
        final t = _thumb(h);
        void to(double y) {
          final room = h - 36 - t.size;
          if (_max > 0 && room > 0) {
            onTo((((y - grab.y - 18) / room) * _max).round().clamp(0, _max));
          }
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final y = d.localPosition.dy;
            if (y < 18) {
              onTo((first - step).clamp(0, _max));
            } else if (y >= h - 18) {
              onTo((first + step).clamp(0, _max));
            } else if (y < t.top) {
              onTo((first - visible).clamp(0, _max));
            } else if (y >= t.top + t.size) {
              onTo((first + visible).clamp(0, _max));
            }
          },
          onVerticalDragStart: (d) {
            final y = d.localPosition.dy;
            grab.y = y >= t.top && y < t.top + t.size ? y - t.top : t.size / 2;
          },
          onVerticalDragUpdate: (d) => to(d.localPosition.dy),
          child: CustomPaint(
            size: Size(17, h),
            painter: _Scroll2003Painter(
              thumb: _max > 0 ? t : null,
              window: c.content,
              track: c.role('scroll/track') ?? c.raised,
              light: c.role('frame/light') ?? c.etchLight,
              dark: c.role('frame/dark') ?? c.etchDark,
              swap: PixelGlyphs.swapFor(c),
            ),
          ),
        );
      },
      ),
    );
  }
}

class _Scroll2003Painter extends CustomPainter {
  const _Scroll2003Painter({required this.thumb, required this.window, required this.track, required this.light, required this.dark, required this.swap});

  final ({double top, double size})? thumb;
  final Color window;
  final Color track;
  final Color light;
  final Color dark;
  final Map<int, int>? swap;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final p = Paint()..isAntiAlias = false;
    void fill(Color c, double x, double y, double w, double hh) => canvas.drawRect(Rect.fromLTWH(x, y, w, hh), p..color = c);
    final sb = h - 18;
    fill(track, 0, 18, 16, h - 36);
    fill(window, 0, 0, 17, 18);
    fill(window, 0, sb, 17, 18);
    fill(light, 0, 0, 17, 1);
    fill(light, 0, 0, 1, 17);
    fill(dark, 16, 1, 1, 17);
    fill(light, 0, sb, 17, 1);
    fill(light, 0, sb, 1, 17);
    fill(dark, 0, sb + 17, 17, 1);
    fill(dark, 16, sb + 1, 1, 17);
    PixelGlyphs.paint(canvas, PixelGlyphs.arrowUp, const Offset(1, 1), swap: swap);
    PixelGlyphs.paint(canvas, PixelGlyphs.arrowDown, Offset(1, sb + 1), swap: swap);
    final t = thumb;
    if (t != null) {
      final ty = t.top.floorToDouble(), by = (t.top + t.size).floorToDouble() - 1;
      fill(window, 0, t.top, 16, t.size);
      fill(light, 0, ty, 16, 1);
      fill(light, 0, ty, 1, by - ty + 1);
      fill(dark, 0, by, 16, 1);
      fill(dark, 15, ty, 1, by - ty + 1);
    }
  }

  @override
  bool shouldRepaint(_Scroll2003Painter old) =>
      old.thumb != thumb || old.window != window || old.track != track || old.light != light || old.dark != dark || old.swap != swap;
}
