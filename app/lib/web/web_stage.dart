import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior, kPrimaryButton;
import 'package:flutter/widgets.dart';

import '../core/lang.dart';
import '../theme/theme.dart';
import '../ui/classic/pixel_parts.dart' show paintBevel;
import '../ui/servers/retro_look.dart' show RetroScope;
import '../ui/widgets/controls.dart' show ClickEcho, KeyTap, doubleClickTime;
import '../ui/widgets/desktop_app.dart'
    show DesktopAppBlue, desktopAppAddress, desktopAppDownloadAddress, desktopAppDownloadUrl, desktopAppUrl, discordAddress, discordUrl, openDesktopApp;
import '../ui/widgets/menus.dart' show HoverTip, OpenPopups, PopupOverlayScope;
import '../ui/window/resize_watch.dart';
import 'web_layout.dart';

/// An edge or a corner of the window that sizes it: -1 is left or top, 1 is right or bottom, 0 stays.
enum StageGrip {
  left(-1, 0, SystemMouseCursors.resizeLeftRight),
  right(1, 0, SystemMouseCursors.resizeLeftRight),
  top(0, -1, SystemMouseCursors.resizeUpDown),
  bottom(0, 1, SystemMouseCursors.resizeUpDown),
  topLeft(-1, -1, SystemMouseCursors.resizeUpLeftDownRight),
  bottomRight(1, 1, SystemMouseCursors.resizeUpLeftDownRight),
  topRight(1, -1, SystemMouseCursors.resizeUpRightDownLeft),
  bottomLeft(-1, 1, SystemMouseCursors.resizeUpRightDownLeft);

  const StageGrip(this.x, this.y, this.cursor);

  final int x, y;
  final MouseCursor cursor;

  bool get corner => x != 0 && y != 0;
}

/// Where the window lies on the page.
abstract final class StagePlace {
  /// A page smaller than this shows the window edge to edge.
  static const Size wide = Size(1120, 680);

  /// The largest window leaves this much of the page free.
  static const double free = 16;

  /// Width of the zone of an edge and of a corner, and how much of it lies outside the window. Most of a zone lies
  /// outside, so the buttons in a corner of the window keep their clicks.
  static const double edge = 6;
  static const double edgeOut = 4;
  static const double corner = 12;
  static const double cornerOut = 8;

  /// Room at the left for the shortcuts on the ground, and what the window leaves free beside it in all.
  static const double gutter = 104;
  static const double beside = gutter + free;

  static bool isWide(Size page) => page.width >= wide.width && page.height >= wide.height;

  static double _between(double v, double low, double high) => math.max(low, math.min(high, v));

  static Size _largest(Size page) => Size(math.max(0, page.width - free), math.max(0, page.height - free));

  static Size _smallest(Size page, Size min) {
    final max = _largest(page);
    return Size(math.min(min.width, max.width), math.min(min.height, max.height));
  }

  /// The place at the start: in the middle, never smaller than [min] where the page has room for it. It leaves [gutter]
  /// at the left where the smallest window fits beside the shortcuts.
  static Rect first(Size page, [Size min = Size.zero]) {
    final low = _smallest(page, min);
    var w = math.max(low.width, math.min(1440.0, page.width - 64)).floorToDouble();
    final h = math.max(low.height, math.min(880.0, page.height - 56)).floorToDouble();
    var left = ((page.width - w) / 2).floorToDouble();
    if (left < gutter && page.width >= low.width + beside) {
      left = gutter;
      w = math.min(1440.0, page.width - beside).floorToDouble();
    }
    return Rect.fromLTWH(left, ((page.height - h) / 2).floorToDouble(), w, h);
  }

  /// [r] as [page] has room for it. A window the page made smaller lies in its middle.
  static Rect within(Rect r, Size page, Size min) {
    final low = _smallest(page, min), high = _largest(page);
    final w = _between(r.width, low.width, high.width), h = _between(r.height, low.height, high.height);
    return Rect.fromLTWH(
      r.width > high.width ? ((page.width - w) / 2).floorToDouble() : _between(r.left, 0, page.width - w),
      r.height > high.height ? ((page.height - h) / 2).floorToDouble() : _between(r.top, 0, page.height - h),
      w,
      h,
    );
  }

  static Rect moved(Rect from, Offset by, Size page) => Rect.fromLTWH(
    _between(from.left + by.dx, 0, page.width - from.width).roundToDouble(),
    _between(from.top + by.dy, 0, page.height - from.height).roundToDouble(),
    from.width,
    from.height,
  );

  /// [from] with [grip] dragged [by]. The sides across from it stay where they are.
  static Rect sized(Rect from, StageGrip grip, Offset by, Size page, Size min) {
    final low = _smallest(page, min), high = _largest(page);
    var Rect(:left, :top, :right, :bottom) = from;
    final dx = by.dx.roundToDouble(), dy = by.dy.roundToDouble();
    if (grip.x < 0) {
      left = _between(left + dx, math.max(0, right - high.width), right - low.width);
    } else if (grip.x > 0) {
      right = _between(right + dx, left + low.width, math.min(page.width, left + high.width));
    }
    if (grip.y < 0) {
      top = _between(top + dy, math.max(0, bottom - high.height), bottom - low.height);
    } else if (grip.y > 0) {
      bottom = _between(bottom + dy, top + low.height, math.min(page.height, top + high.height));
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// The zone of [grip] at the edge of [r]: [edgeOut] or [cornerOut] of it lie outside the window, the rest inside.
  static Rect zone(Rect r, StageGrip grip) {
    (double, double) across(double at, int side, double size, double out) => side < 0 ? (at - out, at - out + size) : (at + out - size, at + out);
    if (grip.corner) {
      final (l, rr) = across(grip.x < 0 ? r.left : r.right, grip.x, corner, cornerOut);
      final (t, b) = across(grip.y < 0 ? r.top : r.bottom, grip.y, corner, cornerOut);
      return Rect.fromLTRB(l, t, rr, b);
    }
    if (grip.x != 0) {
      final (l, rr) = across(grip.x < 0 ? r.left : r.right, grip.x, edge, edgeOut);
      return Rect.fromLTRB(l, r.top, rr, r.bottom);
    }
    final (t, b) = across(grip.y < 0 ? r.top : r.bottom, grip.y, edge, edgeOut);
    return Rect.fromLTRB(r.left, t, r.right, b);
  }
}

/// The page around the program's window: on a wide page the window lies on a desktop ground, moves by its title bar
/// and is sized by its edges. Maximized, or on a small page, it fills the page. The overlay of the window belongs
/// inside [child], so its menus and dialogs move and end with the window.
class WebStage extends StatefulWidget {
  const WebStage({super.key, this.minSize = const Size(920, 560), this.minOf, this.responsive = false, required this.child});

  /// The smallest floating window, where the page has room for it.
  final Size minSize;

  /// The smallest window of the look in use. null: [minSize].
  final Size Function()? minOf;

  /// Enables responsive mobile and tablet shells below [WebBreakpoints.tabletMax].
  final bool responsive;
  final Widget child;

  @override
  State<WebStage> createState() => WebStageState();
}

class WebStageState extends State<WebStage> {
  /// Keeps the window's state when it is maximized and back.
  final GlobalKey _window = GlobalKey(debugLabel: 'stage window');

  /// Stage-level overlay spanning the full browser viewport above the floating window.
  final GlobalKey<OverlayState> _popupOverlay = GlobalKey<OverlayState>(debugLabel: 'stage popup overlay');

  Size _page = Size.zero;

  /// The place the user gave the window, null for [StagePlace.first].
  Rect? _placed;
  bool _maximized = false;

  /// The window and the pointer as a drag began.
  (Rect, Offset)? _from;

  /// The grip a drag holds, null while the title bar moves the window or nothing is dragged.
  StageGrip? _held;

  /// The first click of a double click on the title bar, until [doubleClickTime] is over.
  Offset? _clicked;
  Timer? _clickWait;

  /// The window on the page as it was built last.
  Rect _shown = Rect.zero;

  /// Width of the window beyond the left and the right end of the page, while a small page scrolls it. The title bar
  /// keeps its buttons before the right one, and the notice of a game stands between both.
  final ValueNotifier<({double left, double right})> hiddenX = ValueNotifier<({double left, double right})>((left: 0, right: 0));

  bool get wide => StagePlace.isWide(_page);
  bool get floating => wide && !_maximized;

  Size get _min => widget.minOf?.call() ?? widget.minSize;

  /// The floating window's place on the page as it is now.
  Rect get place => StagePlace.within(_placed ?? StagePlace.first(_page, _min), _page, _min);

  /// The window in the coordinates of the view.
  Rect get view {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.localToGlobal(_shown.topLeft) & _shown.size : _shown;
  }

  void toggleMaximized() {
    if (wide) {
      OpenPopups.closeAll();
      _from = null;
      _forgetClick();
      setState(() {
        _held = null;
        _maximized = !_maximized;
      });
    }
  }

  /// The title bar is dragged from [at]. A drag that runs is not begun again by another pointer.
  void dragStart(Offset at) {
    if (_from == null && floating) {
      OpenPopups.closeAll();
      _from = (place, at);
    }
  }

  void dragMove(Offset at) {
    final first = _clicked;
    if (first != null && (at - first).distance > ClickEcho.slop) {
      // the window went along: the next click is no second one
      _forgetClick();
    }
    if (_held == null) {
      _drag(at, (from, by) => StagePlace.moved(from, by, _page));
    }
  }

  /// The drag of the title bar ended. One of an edge ends by itself.
  void dragEnd() {
    if (_held == null) {
      _from = null;
    }
  }

  void _drag(Offset at, Rect Function(Rect from, Offset by) to) {
    final from = _from;
    if (from != null && floating) {
      setState(() => _placed = to(from.$1, at - from.$2));
    }
  }

  void _gripStart(StageGrip g, Offset at) {
    if (_from == null && floating) {
      OpenPopups.closeAll();
      _from = (place, at);
      setState(() => _held = g);
    }
  }

  void _gripMove(StageGrip g, Offset at) {
    if (_held == g) {
      // the list keeps its layout until the size stands still
      ResizeWatch.instance.touch();
      _drag(at, (from, by) => StagePlace.sized(from, g, by, _page, _min));
    }
  }

  void _gripEnd(StageGrip g) {
    if (_held == g) {
      _from = null;
      setState(() => _held = null);
    }
  }

  void _forgetClick() {
    _clickWait?.cancel();
    _clickWait = null;
    _clicked = null;
  }

  /// A button went down on an empty place of the title bar. The second one within [doubleClickTime] at the same
  /// place maximizes the window or brings it back. No double tap recognizer does this: beside the drag of the bar it
  /// loses as soon as the hand moves 2 px.
  void barDown(PointerDownEvent e) {
    final mouse = e.kind == ui.PointerDeviceKind.mouse;
    if (!wide || (mouse && e.buttons != kPrimaryButton)) {
      return;
    }
    final first = _clicked;
    _forgetClick();
    if (first != null && (e.position - first).distance <= (mouse ? ClickEcho.slop : 4 * ClickEcho.slop)) {
      toggleMaximized();
      return;
    }
    _clicked = e.position;
    _clickWait = Timer(doubleClickTime, _forgetClick);
  }

  @override
  void dispose() {
    _clickWait?.cancel();
    hiddenX.dispose();
    super.dispose();
  }

  /// The ground under the window: a tone of the look in use.
  static Color groundOf(BuildContext context, RehlswColors c) {
    if (c.kit != null) {
      return const Color(0xFF252A22);
    }
    if (!c.isDark) {
      return const Color(0xFFB9BEC6);
    }
    return RetroScope.of(context) != null ? const Color(0xFF171D26) : const Color(0xFF111317);
  }

  static const List<BoxShadow> _shadows = <BoxShadow>[
    BoxShadow(color: Color(0x59000000), offset: Offset(0, 20), blurRadius: 48),
    BoxShadow(color: Color(0x40000000), offset: Offset(0, 6), blurRadius: 16),
    BoxShadow(color: Color(0x40000000), offset: Offset(0, 1), blurRadius: 3),
  ];

  Widget _grip(StageGrip g, Rect r) => Positioned.fromRect(
    key: ValueKey<String>('stage-grip:${g.name}'),
    rect: StagePlace.zone(r, g),
    child: MouseRegion(
      cursor: g.cursor,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => OpenPopups.closeAll(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (d) => _gripStart(g, d.globalPosition),
          onPanUpdate: (d) => _gripMove(g, d.globalPosition),
          onPanEnd: (_) => _gripEnd(g),
          onPanCancel: () => _gripEnd(g),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final media = MediaQuery.of(context);
    final dpr = media.devicePixelRatio;
    // whole device pixels, else the frame line blurs
    double snap(double v) => (v * dpr + 0.001).floorToDouble() / dpr;
    final ground = groundOf(context, c);
    final dark = ground.computeLuminance() < 0.4;
    return PopupOverlayScope(
      overlayKey: _popupOverlay,
      child: LayoutBuilder(
        builder: (context, box) {
          final prevPage = _page;
          _page = box.biggest;
          if (prevPage != Size.zero && prevPage != _page && OpenPopups.count > 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) => OpenPopups.closeAll());
          }
          final float = floating;
          if (!float) {
            // the page became small in the middle of a drag: its edge is gone and tells no end
            _from = null;
            _held = null;
          }
          final p = float ? place : Offset.zero & _page;
          final r = float ? Rect.fromLTWH(snap(p.left), snap(p.top), snap(p.width), snap(p.height)) : p;
          _shown = r;
          final compactResponsive = widget.responsive && box.maxWidth < WebBreakpoints.tabletMax;
          if (compactResponsive && (hiddenX.value.left != 0 || hiddenX.value.right != 0)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                hiddenX.value = (left: 0, right: 0);
              }
            });
          }
          final Widget stageChild = widget.responsive
              ? WebLayoutScope(
                  viewport: WebBreakpoints.ofWidth(box.maxWidth),
                  child: KeyedSubtree(key: _window, child: widget.child),
                )
              : KeyedSubtree(key: _window, child: widget.child);
          final radius = BorderRadius.circular(!float || c.kit != null || c.hasSharpCorners ? 0 : 6);
          final held = _held;
          return Stack(
            children: <Widget>[
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => OpenPopups.closeAll(),
                  child: ColoredBox(
                    key: const ValueKey<String>('stage-ground'),
                    color: ground,
                    // dots and shade are drawn once for a size: a moved window draws neither again
                    child: RepaintBoundary(
                      child: CustomPaint(painter: StageGroundPainter(dark: dark, dpr: dpr), child: const SizedBox.expand()),
                    ),
                  ),
                ),
              ),
              // behind the window: the window glides over it, and a maximized one covers its place
              if (float) Positioned(left: _ShortcutColumn.at.dx, top: _ShortcutColumn.at.dy, child: _ShortcutColumn(window: r, dark: dark)),
              if (float)
                Positioned(
                  right: _StageWatermark.right,
                  top: _StageWatermark.top,
                  child: _StageWatermark(key: const ValueKey<String>('stage-watermark'), dark: dark),
                ),
              Positioned.fromRect(
                key: const ValueKey<String>('stage-window'),
                rect: r,
                // the shadow is blurred once for a size, not at every step of a move
                child: RepaintBoundary(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.frame, borderRadius: radius, boxShadow: float ? _shadows : null),
                    child: ClipRRect(
                      borderRadius: radius,
                      child: CustomPaint(
                        key: const ValueKey<String>('stage-frame'),
                        // 1 px in whole device pixels at every zoom
                        foregroundPainter: float ? _FramePainter.of(c, radius, math.max(1, dpr.floor()) / dpr) : null,
                        child: RepaintBoundary(
                          child: MediaQuery(
                            data: media.copyWith(size: r.size),
                            child: WebStageScope(
                              stage: this,
                              wide: wide,
                              floating: float,
                              child: stageChild,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (float)
                for (final g in StageGrip.values) _grip(g, r),
              // over all while an edge is dragged: its cursor stays and no row lights up under a fast pointer
              if (float && held != null) Positioned.fill(child: MouseRegion(key: const ValueKey<String>('stage-held'), cursor: held.cursor)),
              // popups, menus, dropdowns, and tips live above the floating window across the full stage viewport
              Positioned.fill(
                child: Overlay(key: _popupOverlay),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The desktop ground of the stage over its tone: a grid of fine dots and a shade toward the edges.
class StageGroundPainter extends CustomPainter {
  const StageGroundPainter({required this.dark, required this.dpr});

  /// The tone under it is a dark one.
  final bool dark;
  final double dpr;

  /// Logical pixels from dot to dot.
  static const double pitch = 20;

  Color get dot => dark ? const Color(0x12FFFFFF) : const Color(0x14000000);
  Color get shade => dark ? const Color(0x47000000) : const Color(0x24000000);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    // each dot one whole device pixel (two from a scale of 200 %) at a whole device pixel
    final d = math.max(1, dpr.floor()) / dpr;
    final nx = (size.width / pitch).ceil(), ny = (size.height / pitch).ceil();
    final at = Float32List(nx * ny * 2);
    var i = 0;
    for (var y = 0; y < ny; y++) {
      final py = ((y * pitch + pitch / 2) * dpr).floorToDouble() / dpr + d / 2;
      for (var x = 0; x < nx; x++) {
        at[i++] = ((x * pitch + pitch / 2) * dpr).floorToDouble() / dpr + d / 2;
        at[i++] = py;
      }
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      at,
      Paint()
        ..color = dot
        ..strokeWidth = d
        ..strokeCap = StrokeCap.square
        ..isAntiAlias = false,
    );
    // clear in the middle, darker toward the corners
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.width / 2, size.height / 2)
      ..drawRect(
        const Rect.fromLTRB(-1, -1, 1, 1),
        Paint()
          ..shader = ui.Gradient.radial(Offset.zero, math.sqrt2, <Color>[const Color(0x00000000), const Color(0x00000000), shade], const <double>[0, 0.5, 1]),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(StageGroundPainter old) => old.dark != dark || old.dpr != dpr;
}

/// Subtle reHLSW mark and wordmark in the top-right corner of the desktop ground.
class _StageWatermark extends StatelessWidget {
  const _StageWatermark({super.key, required this.dark});

  final bool dark;

  static const double right = 22;
  static const double top = 20;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? const Color(0xFFFFFFFF) : const Color(0xFF1F2328);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: Opacity(
            opacity: dark ? 0.24 : 0.28,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CustomPaint(size: const Size(32, 28), painter: _RehlswMarkPainter(ink: ink)),
                const SizedBox(width: 9),
                Text(
                  'reHLSW',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontFamily: RehlswTextStyles.family,
                    fontFamilyFallback: RehlswTextStyles.fallback,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    height: 1,
                    color: ink,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The two-part reHLSW logo mark drawn from the SVG paths of `readme-logo-*.svg`.
class _RehlswMarkPainter extends CustomPainter {
  const _RehlswMarkPainter({required this.ink});

  final Color ink;

  static const double _minX = 33.438;
  static const double _minY = 58.647;
  static const double _rawW = 523.855 - _minX;
  static const double _rawH = 498.646 - _minY;

  static final Path _left = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(74.023, 58.647)
    ..cubicTo(51.496, 58.647, 33.438, 76.706, 33.438, 99.232)
    ..lineTo(33.438, 360.442)
    ..cubicTo(33.438, 382.969, 51.496, 401.028, 74.023, 401.028)
    ..lineTo(155.193, 401.028)
    ..lineTo(192.202, 327.724)
    ..lineTo(114.965, 274.981)
    ..cubicTo(94.457, 261.106, 90.958, 234.282, 126.587, 233.502)
    ..lineTo(239.760, 233.502)
    ..lineTo(327.903, 58.647)
    ..lineTo(74.023, 58.647)
    ..close()
    ..moveTo(99.947, 88.862)
    ..cubicTo(117.493, 88.862, 131.593, 103.141, 131.593, 120.687)
    ..cubicTo(131.593, 138.233, 117.493, 152.511, 99.947, 152.511)
    ..cubicTo(82.401, 152.511, 68.123, 138.233, 68.123, 120.687)
    ..cubicTo(68.123, 103.141, 82.401, 88.862, 99.947, 88.862)
    ..close();

  static final Path _right = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(311.812, 155.372)
    ..lineTo(202.572, 376.533)
    ..lineTo(330.406, 376.533)
    ..lineTo(349.179, 337.379)
    ..lineTo(413.364, 337.379)
    ..lineTo(382.255, 418.370)
    ..lineTo(182.011, 418.370)
    ..lineTo(142.320, 498.646)
    ..lineTo(487.740, 498.646)
    ..cubicTo(507.830, 498.646, 523.855, 482.442, 523.855, 462.352)
    ..lineTo(523.855, 191.666)
    ..cubicTo(523.855, 171.576, 507.830, 155.372, 487.740, 155.372)
    ..lineTo(311.812, 155.372)
    ..close()
    ..moveTo(350.788, 200.248)
    ..lineTo(448.764, 200.248)
    ..lineTo(425.522, 247.090)
    ..lineTo(327.367, 247.090)
    ..lineTo(350.788, 200.248)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final scale = math.min(size.width / _rawW, size.height / _rawH);
    final dx = (size.width - _rawW * scale) / 2;
    final dy = (size.height - _rawH * scale) / 2;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale)
      ..translate(-_minX, -_minY)
      ..drawPath(_left, Paint()..color = const Color(0xFFFFB020))
      ..drawPath(_right, Paint()..color = ink)
      ..restore();
  }

  @override
  bool shouldRepaint(_RehlswMarkPainter old) => old.ink != ink;
}

/// The shortcuts on the ground of the stage, one below the other: the desktop app, the project's page and its Discord.
class _ShortcutColumn extends StatefulWidget {
  const _ShortcutColumn({required this.window, required this.dark});

  /// The floating window on the page.
  final Rect window;

  /// The ground is a dark one.
  final bool dark;

  /// Its place on the page.
  static const Offset at = Offset(18, 20);

  @override
  State<_ShortcutColumn> createState() => _ShortcutColumnState();
}

class _ShortcutColumnState extends State<_ShortcutColumn> {
  static const double _gap = 13;

  final List<GlobalKey> _slots = <GlobalKey>[for (var i = 0; i < 3; i++) GlobalKey(debugLabel: 'stage shortcut $i')];

  /// The places of the shortcuts on the page. Known after the first layout: a name takes one line or two.
  List<Rect> _places = const <Rect>[];

  void _measure(Duration _) {
    final own = mounted ? context.findRenderObject() : null;
    if (own is! RenderBox || !own.hasSize) {
      return;
    }
    final places = <Rect>[
      for (final k in _slots)
        if (k.currentContext?.findRenderObject() case final RenderBox box) box.localToGlobal(_ShortcutColumn.at, ancestor: own) & box.size,
    ];
    if (!listEquals(places, _places)) {
      setState(() => _places = places);
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    final dark = widget.dark;
    final shortcuts = <Widget>[
      StageShortcut(
        key: const ValueKey<String>('stage-desktop-shortcut'),
        label: StageShortcut.name,
        url: desktopAppDownloadUrl,
        address: desktopAppDownloadAddress,
        semanticsLabel: tr(StageShortcut.says),
        dark: dark,
        icon: (_) => const Image(
          image: AssetImage('pixel/credits-logo.png'),
          width: 32,
          height: 32,
          filterQuality: FilterQuality.high,
        ),
      ),
      StageShortcut(
        key: const ValueKey<String>('stage-github-shortcut'),
        label: 'GitHub',
        rawLabel: true,
        url: desktopAppUrl,
        address: desktopAppAddress,
        semanticsLabel: 'GitHub',
        dark: dark,
        icon: (_) => const CustomPaint(size: Size(32, 32), painter: GitHubIconPainter()),
      ),
      StageShortcut(
        key: const ValueKey<String>('stage-discord-shortcut'),
        label: 'Discord',
        rawLabel: true,
        url: discordUrl,
        address: discordAddress,
        semanticsLabel: 'Discord',
        dark: dark,
        icon: (_) => const CustomPaint(size: Size(32, 32), painter: DiscordIconPainter()),
      ),
    ];
    return Listener(
      onPointerDown: (_) => OpenPopups.closeAll(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final (i, s) in shortcuts.indexed) ...<Widget>[
            if (i > 0) const SizedBox(height: _gap),
            // one the window lies over takes no focus: nobody would see where it is
            ExcludeFocus(key: _slots[i], excluding: i < _places.length && widget.window.overlaps(_places[i]), child: s),
          ],
        ],
      ),
    );
  }
}

/// A shortcut on the ground of the stage: an icon with the arrow of a link and a name. A click opens its address.
class StageShortcut extends StatefulWidget {
  const StageShortcut({
    super.key,
    required this.label,
    this.rawLabel = false,
    required this.url,
    required this.address,
    required this.semanticsLabel,
    required this.icon,
    required this.dark,
  });

  /// The name under the icon (translated unless [rawLabel] is true for brand names).
  final String label;

  /// True for proper brand names (GitHub, Discord) that stay unchanged in every language.
  final bool rawLabel;

  /// Where a click goes, and how the tip names it.
  final String url, address;

  /// What a screen reader says of it, in the language in use.
  final String semanticsLabel;

  /// Its picture of 32 px. Its argument is the colour of the name.
  final Widget Function(Color ink) icon;

  /// The ground under it is a dark one.
  final bool dark;

  /// The name of the first one.
  static const String name = 'Download';

  /// What a screen reader says of the first one.
  static const String says = 'Download reHLSW desktop app on GitHub';

  @override
  State<StageShortcut> createState() => _StageShortcutState();
}

class _StageShortcutState extends State<StageShortcut> {
  bool _hover = false;
  bool _focus = false;

  void _open() => openDesktopApp(widget.url);

  @override
  Widget build(BuildContext context) {
    final t = RehlswTheme.textOf(context);
    final ink = widget.dark ? const Color(0xFFFFFFFF) : const Color(0xFF16181C);
    final lit = _hover || _focus;
    return HoverTip(
      message: () => widget.address,
      child: KeyTap(
        onTap: _open,
        onFocus: (v) => setState(() => _focus = v),
        // inside the focus of KeyTap: one node that is a link and takes the keyboard
        child: Semantics(
          link: true,
          excludeSemantics: true,
          label: widget.semanticsLabel,
          onTap: _open,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _open,
              child: Container(
                width: 76,
                padding: const EdgeInsets.fromLTRB(3, 5, 3, 4),
                // the frame of a chosen icon, as a desktop draws it
                decoration: BoxDecoration(
                  color: lit ? DesktopAppBlue.fill.withValues(alpha: 0.26) : null,
                  border: Border.all(color: lit ? DesktopAppBlue.fill.withValues(alpha: 0.85) : const Color(0x00000000)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 32,
                      height: 32,
                      child: Stack(
                        children: <Widget>[
                          widget.icon(ink),
                          const Positioned(left: 0, bottom: 0, child: CustomPaint(size: Size(11, 11), painter: _LinkArrowPainter())),
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    PText(
                      widget.label,
                      raw: widget.rawLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: t.secondary.copyWith(
                        color: ink,
                        // one hard pixel under the letters, no glow
                        shadows: widget.dark ? const <Shadow>[Shadow(color: Color(0xE6000000), offset: Offset(0, 1))] : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The square with round corners under the icon of a site.
void _paintBadge(Canvas canvas, Size size, Color color) =>
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)), Paint()..color = color);

/// GitHub's cat, white on charcoal, drawn from its outline.
class GitHubIconPainter extends CustomPainter {
  const GitHubIconPainter();

  /// The cat in the 16 px square of its outline, from the right foot around the head to the left one.
  static final Path _cat = Path()
    ..moveTo(10, 15.6)
    ..lineTo(10, 13.01)
    ..relativeCubicTo(0, -0.75, -0.25, -1.23, -0.54, -1.48)
    ..relativeCubicTo(1.78, -0.2, 3.65, -0.88, 3.65, -3.95)
    ..relativeCubicTo(0, -0.88, -0.31, -1.59, -0.82, -2.15)
    ..relativeCubicTo(0.08, -0.2, 0.36, -1.02, -0.08, -2.12)
    ..relativeCubicTo(0, 0, -0.67, -0.22, -2.2, 0.82)
    ..relativeCubicTo(-0.64, -0.18, -1.32, -0.27, -2, -0.27)
    ..relativeCubicTo(-0.68, 0, -1.36, 0.09, -2, 0.27)
    ..relativeCubicTo(-1.53, -1.03, -2.2, -0.82, -2.2, -0.82)
    ..relativeCubicTo(-0.44, 1.1, -0.16, 1.92, -0.08, 2.12)
    ..relativeCubicTo(-0.51, 0.56, -0.82, 1.28, -0.82, 2.15)
    ..relativeCubicTo(0, 3.06, 1.86, 3.75, 3.64, 3.95)
    ..relativeCubicTo(-0.23, 0.2, -0.44, 0.55, -0.51, 1.07)
    ..relativeCubicTo(-0.46, 0.21, -1.61, 0.55, -2.33, -0.66)
    ..relativeCubicTo(-0.15, -0.24, -0.6, -0.83, -1.23, -0.82)
    ..relativeCubicTo(-0.67, 0.01, -0.27, 0.38, 0.01, 0.53)
    ..relativeCubicTo(0.34, 0.19, 0.73, 0.9, 0.82, 1.13)
    ..relativeCubicTo(0.16, 0.45, 0.68, 1.31, 2.69, 0.94)
    ..lineTo(6, 15.6)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    _paintBadge(canvas, size, const Color(0xFF1F2328));
    // a hairline: the badge is nearly as dark as the ground of a dark look
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), const Radius.circular(5.5)),
        Paint()
          ..color = const Color(0x33FFFFFF)
          ..style = PaintingStyle.stroke,
      )
      ..save()
      ..scale(size.width / 32)
      // the outline is 13 high from y 3: 23 px high, in the middle
      ..translate(1.6, -1)
      ..scale(1.8)
      ..drawPath(_cat, Paint()..color = const Color(0xFFFFFFFF))
      ..restore();
  }

  @override
  bool shouldRepaint(GitHubIconPainter old) => false;
}

/// Discord's face, white on its blue, drawn from its outline.
class DiscordIconPainter extends CustomPainter {
  const DiscordIconPainter();

  /// The face in the 24 px square of its outline, clockwise from its right ear. The eyes are holes.
  static final Path _face = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(20.317, 4.37)
    ..relativeCubicTo(-1.53, -0.7, -3.17, -1.22, -4.885, -1.515)
    ..relativeCubicTo(-0.24, 0.38, -0.51, 0.88, -0.687, 1.286)
    ..relativeCubicTo(-1.845, -0.276, -3.68, -0.276, -5.487, 0)
    ..relativeCubicTo(-0.164, -0.393, -0.446, -0.9, -0.696, -1.286)
    ..relativeCubicTo(-1.714, 0.294, -3.354, 0.814, -4.885, 1.515)
    ..cubicTo(0.533, 9.046, -0.319, 13.58, 0.099, 18.114)
    ..relativeCubicTo(2.053, 1.508, 4.073, 2.423, 6.077, 3.03)
    ..relativeCubicTo(0.49, -0.66, 0.92, -1.36, 1.26, -2.1)
    ..relativeCubicTo(-0.68, -0.25, -1.33, -0.56, -1.96, -0.93)
    ..relativeCubicTo(0.16, -0.12, 0.32, -0.25, 0.48, -0.38)
    ..relativeCubicTo(3.928, 1.793, 8.18, 1.793, 12.061, 0)
    ..relativeCubicTo(0.16, 0.13, 0.32, 0.26, 0.48, 0.38)
    ..relativeCubicTo(-0.63, 0.37, -1.28, 0.68, -1.96, 0.93)
    ..relativeCubicTo(0.36, 0.74, 0.78, 1.44, 1.26, 2.1)
    ..relativeCubicTo(2.004, -0.607, 4.024, -1.522, 6.077, -3.03)
    ..cubicTo(24.374, 12.88, 23.027, 8.38, 20.317, 4.37)
    ..close()
    ..addOval(Rect.fromCenter(center: const Offset(8.02, 12.912), width: 4.314, height: 4.838))
    ..addOval(Rect.fromCenter(center: const Offset(15.995, 12.912), width: 4.314, height: 4.838));

  @override
  void paint(Canvas canvas, Size size) {
    _paintBadge(canvas, size, const Color(0xFF5865F2));
    canvas
      ..save()
      ..scale(size.width / 32)
      ..translate(4, 4)
      ..drawPath(_face, Paint()..color = const Color(0xFFFFFFFF))
      ..restore();
  }

  @override
  bool shouldRepaint(DiscordIconPainter old) => false;
}

/// The arrow in the corner of a shortcut's icon: a light square of 11 px with an arrow up and to the right.
class _LinkArrowPainter extends CustomPainter {
  const _LinkArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false;
    void fill(Color c, double x, double y, double w, double h) => canvas.drawRect(Rect.fromLTWH(x, y, w, h), p..color = c);
    fill(const Color(0xFF7B8087), 0, 0, 11, 11);
    fill(const Color(0xFFF1F2F4), 1, 1, 9, 9);
    const arrow = Color(0xFF16181C);
    // the head: a corner at the top right
    fill(arrow, 4, 2, 5, 1);
    fill(arrow, 8, 2, 1, 5);
    // the shaft, down to the left
    for (var i = 0; i < 5; i++) {
      fill(arrow, 7.0 - i, 3.0 + i, 1, 1);
    }
    fill(arrow, 6, 3, 1, 1);
    fill(arrow, 7, 4, 1, 1);
  }

  @override
  bool shouldRepaint(_LinkArrowPainter old) => false;
}

/// The 1 px line around the floating window, in the looks with a bevel a raised edge.
class _FramePainter extends CustomPainter {
  const _FramePainter(this.radius, this.light, this.dark, this.line);

  factory _FramePainter.of(RehlswColors c, BorderRadius radius, double line) {
    if (c.kit != null || c.isBevel3d) {
      return _FramePainter(radius, c.role('frame/light') ?? c.etchLight, c.role('frame/dark') ?? c.etchDark, line);
    }
    final edge = c.isDark ? const Color(0xFF3A3F4A) : const Color(0xFF8E949E);
    return _FramePainter(radius, edge, edge, line);
  }

  final BorderRadius radius;
  final Color light, dark;

  /// Its width: whole device pixels.
  final double line;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    if (light != dark) {
      paintBevel(canvas, r, raised: true, light: light, dark: dark, line: line);
    } else {
      Border.all(color: light, width: line).paint(canvas, r, borderRadius: radius);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.radius != radius || old.light != light || old.dark != dark || old.line != line;
}

/// The stage as the window on it sees it. There is none on the desktop.
class WebStageScope extends InheritedWidget {
  const WebStageScope({super.key, required this.stage, required this.wide, required this.floating, required super.child});

  final WebStageState stage;

  /// The page has room for a floating window.
  final bool wide;
  final bool floating;

  static WebStageScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WebStageScope>();

  @override
  bool updateShouldNotify(WebStageScope old) => old.stage != stage || old.wide != wide || old.floating != floating;
}

/// The room of the window on its stage. Where that is smaller than the smallest window, the window keeps its size and
/// scrolls. It belongs inside the window's overlay: dialogs and menus then stand in the part of the window in view.
class StageScroll extends StatefulWidget {
  const StageScroll({super.key, required this.minOf, this.responsive = false, required this.child});

  /// The smallest window of the look in use.
  final Size Function() minOf;

  /// Disables 1000px min-width clamping below [WebBreakpoints.tabletMax] when responsive shells are active.
  final bool responsive;
  final Widget child;

  @override
  State<StageScroll> createState() => _StageScrollState();
}

class _StageScrollState extends State<StageScroll> {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'stage scroll child');
  final ScrollController _x = ScrollController();
  final ScrollController _y = ScrollController();

  @override
  void initState() {
    super.initState();
    _x.addListener(_tellHidden);
  }

  /// Tells the stage how much of the window lies beyond each end. Called by the scroll, so it only reads the stage.
  void _tellHidden() {
    if (mounted && _x.hasClients && _x.position.hasContentDimensions) {
      final at = _x.position;
      context.getInheritedWidgetOfExactType<WebStageScope>()?.stage.hiddenX.value = (
        left: math.max(0, at.extentBefore),
        right: math.max(0, at.extentAfter),
      );
    }
  }

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final min = widget.minOf();
    final thumb = RehlswTheme.of(context).textDisabled;
    final layoutCompact = widget.responsive ? WebLayoutScope.maybeOf(context)?.isCompact : null;
    return LayoutBuilder(
      builder: (context, box) {
        final content = KeyedSubtree(key: _childKey, child: widget.child);
        if (widget.responsive && (layoutCompact ?? box.maxWidth < WebBreakpoints.tabletMax)) {
          return SizedBox(width: box.maxWidth, height: box.maxHeight, child: content);
        }
        return RawScrollbar(
          controller: _y,
          thumbVisibility: true,
          thumbColor: thumb,
          // the lists inside have their own scroll bars
          notificationPredicate: (n) => n.depth == 0,
          child: RawScrollbar(
            controller: _x,
            thumbVisibility: true,
            thumbColor: thumb,
            notificationPredicate: (n) => n.depth == 1 && n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: _y,
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _tellHidden();
                  return false;
                },
                child: SingleChildScrollView(
                  controller: _x,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(width: math.max(min.width, box.maxWidth), height: math.max(min.height, box.maxHeight), child: content),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
