import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../../web/web_stage.dart';
import '../classic/pixel_glyphs.dart';
import '../classic/pixel_parts.dart';
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart' show HoverTip, OpenPopups;
import '../widgets/paint.dart';
import 'native_window.dart';


/// Room around the visible window for the shadow (the outer band is the resize edge).
const EdgeInsets shadowMargins = EdgeInsets.fromLTRB(40, 28, 40, 56);

/// Resize band across the visible edge (px each side of it).
const double resizeGrip = 6;

/// Smooth window rendering (`ui.smooth`): new windows pop in smoothly (150 ms ease-out expo from the bottom
/// middle, scaling X 0.01->1 and Y 0.05->1 with fade); dialogs unfold from their center (100 ms ease-out quad, Y 0->1).
class WindowPopIn extends StatefulWidget {
  const WindowPopIn({super.key, required this.enabled, this.dialog = false, this.replay, this.onReplayFrame, required this.child});

  final bool enabled;
  final bool dialog;

  /// Optional trigger (e.g. [NativeWindow.showCount]) to replay the pop-in when restored from minimize or tray.
  final Listenable? replay;

  /// Called right after the first transparent replay frame commits (e.g. to uncloak DWM before animating in).
  final VoidCallback? onReplayFrame;
  final Widget child;

  /// Easing curve value for normalized progress [p] in 0..1.
  static double ease(double p, {required bool dialog}) {
    final t = p.clamp(0.0, 1.0);
    if (dialog) {
      return 1.0 - (1.0 - t) * (1.0 - t);
    }
    return t >= 1.0 ? 1.0 : 1.0 - math.pow(2.0, -10.0 * t).toDouble();
  }

  @override
  State<WindowPopIn> createState() => _WindowPopInState();
}

class _WindowPopInState extends State<WindowPopIn> with SingleTickerProviderStateMixin {
  AnimationController? _ctl;
  bool _awaitingUncloak = false;

  AnimationController _ensureCtl() => _ctl ??=
      AnimationController(
        vsync: this,
        duration: Duration(milliseconds: widget.dialog ? 100 : 150),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() {});
        }
      });

  void _play() {
    if (!widget.enabled) {
      widget.onReplayFrame?.call();
      return;
    }
    final ctl = _ensureCtl();
    // Hold frame 0 at opacity 0 so the swapchain clears the stale pre-minimize buffer before DWM uncloaks.
    ctl.stop();
    ctl.value = 0.0;
    _awaitingUncloak = true;
    if (mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _awaitingUncloak = false;
      widget.onReplayFrame?.call();
      ctl.forward(from: 0.0);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.replay?.addListener(_play);
    if (widget.enabled) {
      _ctl =
          AnimationController(
              vsync: this,
              duration: Duration(milliseconds: widget.dialog ? 100 : 150),
            )
            ..addStatusListener((s) {
              if (s == AnimationStatus.completed && mounted) {
                setState(() {});
              }
            })
            ..forward();
    }
  }

  @override
  void didUpdateWidget(WindowPopIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replay != widget.replay) {
      oldWidget.replay?.removeListener(_play);
      widget.replay?.addListener(_play);
    }
  }

  @override
  void dispose() {
    widget.replay?.removeListener(_play);
    _ctl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctl = _ctl;
    if (ctl == null || (ctl.isCompleted && !_awaitingUncloak)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: ctl,
      child: widget.child,
      builder: (context, child) {
        final e = WindowPopIn.ease(ctl.value, dialog: widget.dialog);
        final sx = widget.dialog ? 1.0 : 0.01 + 0.99 * e;
        final sy = (widget.dialog ? 0.0 : 0.05) + (widget.dialog ? 1.0 : 0.95) * e;
        return Opacity(
          key: const ValueKey<String>('window-pop-in'),
          opacity: e.clamp(0.0, 1.0),
          child: Transform(
            alignment: widget.dialog ? Alignment.center : Alignment.bottomCenter,
            transform: Matrix4.diagonal3Values(sx, sy, 1.0),
            child: child,
          ),
        );
      },
    );
  }
}

/// Window per design: radius 8, shadows as on macOS (`theme/shadows.dart`); none when maximized.
/// The smallest size of a window under [colors]: [pixelMin] under the 2003 Original theme, else [min].
Size frameMinSize(Size min, Size? pixelMin, RehlswColors? colors) => pixelMin != null && (colors?.kit?.pixelArt ?? false) ? pixelMin : min;

class WindowFrame extends StatefulWidget {
  const WindowFrame({super.key, required this.child, this.minSize = const Size(1000, 600), this.minOf, this.minListen, this.pixelMinSize, this.onMinGrow, this.onPlace, this.allowSmooth = true, this.dialog = false, this.resizable = false, this.grip = true, this.paintFrame = true});

  /// The smallest visible window when it can change while the window is open (the Servers window of reHLSW Retro with
  /// and without its Games pane, 13 S53d): asked again whenever [minListen] tells; null: [minSize].
  final Size Function()? minOf;
  final Listenable? minListen;

  /// The window was moved: its visible top left (13 S50: Servers and Games keep their place).
  final ValueChanged<Offset>? onPlace;

  /// The smallest size grew (a live switch to an Original theme): the window may need to grow to it.
  final void Function(Size min)? onMinGrow;

  /// The smallest window under the 2003 Original theme, when it differs (13 S97k: Servers 1080 wide).
  final Size? pixelMinSize;

  /// false: a classic window without the resize grip (2003 Original Server info, as the old window).
  final bool grip;

  final Widget child;

  /// The smallest visible window (Games: 240 x 300).
  final Size minSize;

  /// Allows Smooth Window Rendering (`ui.smooth`) pop-in on open and restore (false in design-sample captures).
  final bool allowSmooth;

  /// True for dialog windows (100 ms vertical unfold from center instead of 150 ms bottom-center pop-in).
  final bool dialog;

  /// True for a user-resizable dialog window (enables resize edges and grip while keeping dialog pop-in).
  final bool resizable;

  /// When false and [RehlswColors.frame] is translucent, leaves the frame backing transparent so child panes
  /// paint their own non-overlapping RGBA surfaces without double-compounding alpha.
  final bool paintFrame;

  @override
  State<WindowFrame> createState() => _WindowFrameState();
}

class _WindowFrameState extends State<WindowFrame> {
  // Modals, menus and tips live in this overlay inside the visible frame: their dim never covers the shadow margin.
  late final OverlayEntry _content = OverlayEntry(builder: _contentOf);

  final GlobalKey _body = GlobalKey(debugLabel: 'frame body');

  Widget _contentOf(BuildContext context) => KeyedSubtree(key: _body, child: widget.child);
  final GlobalKey _overlay = GlobalKey(debugLabel: 'frame overlay');

  Size? _framed;
  bool? _lastSmooth;


  @override
  void initState() {
    super.initState();
    widget.minListen?.addListener(_frame);
  }

  /// The window this view is drawn in: margins, resize band and the smallest size (again when the theme or
  /// [WindowFrame.minOf] changes it).
  void _frame() {
    if (!mounted) {
      return;
    }
    final min = frameMinSize(widget.minOf?.call() ?? widget.minSize, widget.pixelMinSize, RehlswTheme.maybeOf(context)?.colors);
    if (_framed != min) {
      final grow = _framed != null && min.width > _framed!.width;
      _framed = min;
      // 13 S52n: a fixed dialog window keeps the size its dialog gives it; resizable dialogs keep the resize band
      NativeWindow.of(context).setFrame(shadowMargins, widget.dialog && !widget.resizable ? 0 : resizeGrip, min: min);
      if (grow && widget.onMinGrow != null) {
        widget.onMinGrow!(min);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final win = NativeWindow.of(context);
    _frame();
    final place = widget.onPlace;
    if (place != null) {
      win.onMoved = (x, y) => place(Offset(x, y));
    }
    final smooth = widget.allowSmooth && RehlswTheme.smoothOf(context);
    if (_lastSmooth != smooth) {
      _lastSmooth = smooth;
      win.setSmooth(smooth);
    }
  }

  @override
  void didUpdateWidget(WindowFrame old) {
    super.didUpdateWidget(old);
    if (!identical(old.minListen, widget.minListen)) {
      old.minListen?.removeListener(_frame);
      widget.minListen?.addListener(_frame);
    }
    if (!identical(old.child, widget.child)) {
      _content.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    widget.minListen?.removeListener(_frame);
    _content.remove();
    _content.dispose();
    super.dispose();
  }

  // 13 S52f: the second click of a double click never reaches a dialog the first one opened
  Widget get _inner => ClickEchoGuard(child: Overlay(key: _overlay, initialEntries: <OverlayEntry>[_content]));

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final frameBg = widget.paintFrame || c.frame.a >= 0.999 ? c.frame : const Color(0x00000000);
    final smooth = widget.allowSmooth && RehlswTheme.smoothOf(context);
    if (!NativeWindow.custom) {
      if (!NativeWindow.hasChannel) {
        final stage = WebStageScope.maybeOf(context);
        final classic = c.kit?.classic;
        return WindowPopIn(
          enabled: smooth,
          dialog: widget.dialog,
          child: ColoredBox(
            color: frameBg,
            // on a page the stage sizes the window: a classic look shows its grip in the corner while it floats
            child: stage == null
                ? _inner
                : Stack(
                    children: <Widget>[
                      Positioned.fill(child: _inner),
                      if (stage.floating && (!widget.dialog || widget.resizable) && widget.grip && classic != null)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: IgnorePointer(
                            child: CustomPaint(
                              key: const ValueKey<String>('stage-resize-grip'),
                              size: const Size(11, 11),
                              painter: ClassicResizeGripPainter(classic: classic, colors: c),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        );
      }
      final win = NativeWindow.of(context);
      return ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[win.maximized, win.composited]),
        builder: (context, _) {
          final max = win.maximized.value;
          final classic = c.kit?.classic;
          final rounded = !max && classic == null && !c.hasSharpCorners;
          final radius = rounded ? BorderRadius.circular(10) : BorderRadius.zero;
          final body = ColoredBox(
            color: frameBg,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: RepaintBoundary(child: _inner),
                ),
                if (!max)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: classic == '2003' || (classic == null && c.isBevel3d)
                          ? CustomPaint(
                              painter: _ClassicBevelPainter(
                                light: c.role('frame/light') ?? c.etchLight,
                                dark: c.role('frame/dark') ?? c.etchDark,
                              ),
                            )
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: radius,
                                border: Border.all(color: windowInnerEdge(c)),
                              ),
                            ),
                    ),
                  ),
              ],
            ),
          );
          return WindowPopIn(
            enabled: smooth,
            dialog: widget.dialog,
            // Non-composited X11 already clips corners via gdk_window_shape_combine_region at 0 GPU cost.
            child: rounded && win.composited.value ? ClipRRect(borderRadius: radius, child: body) : body,
          );
        },
      );
    }
    final win = NativeWindow.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[win.maximized, win.composited]),
      builder: (context, _) {
        final max = win.maximized.value;
        final comp = win.composited.value;
        // a kit skin: corners and shadows of its Window part, no reHLSW edge line (13 S87, S97)
        final kit = c.kit;
        final classic = kit?.classic;
        final part = kit?.pick('Window', const <String, String>{'State': 'Active'})?.root;
        final radius = max || !comp
            ? BorderRadius.zero
            : (classic != null || (part == null && c.hasSharpCorners)
                ? BorderRadius.zero
                : (part != null ? kitRadius(part) : BorderRadius.circular(RehlswSize.radiusWindow)));
        final shadows = classic == '2003'
            ? const <BoxShadow>[]
            : (part != null ? kitWindowShadows(part, c) : windowShadows(c));
        return Padding(
          padding: max || !comp ? EdgeInsets.zero : shadowMargins,
          child: WindowPopIn(
            enabled: smooth,
            dialog: widget.dialog,
            replay: win.showCount,
            onReplayFrame: win.uncloak,
            child: Stack(
              key: const ValueKey<String>('window-frame'),
              children: <Widget>[
                // Shadow sits in its own RepaintBoundary without c.frame so scroll, hover and hue drags never re-blur it;
                // clipped strictly outside the rounded frame so Bright corners stay crisp without a dark fringe.
                if (!max && comp && shadows.isNotEmpty)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const ValueKey<String>('window-shadow'),
                        painter: _WindowShadowPainter(radius: radius, shadows: shadows),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: frameBg),
                      child: Stack(
                        children: <Widget>[
                          // the content repaints alone: a hover or a scroll never draws the shadows and edge again
                          Positioned.fill(
                            child: RepaintBoundary(child: _inner),
                          ),
                          if (!max && (classic == '2003' || (part == null && c.isBevel3d)))
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _ClassicBevelPainter(
                                    light: c.role('frame/light') ?? c.etchLight,
                                    dark: c.role('frame/dark') ?? c.etchDark,
                                  ),
                                ),
                              ),
                            )
                          else if (!max && part == null)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: radius,
                                    border: Border.all(color: windowInnerEdge(c)),
                                  ),
                                ),
                              ),
                            ),
                          if (!max && (!widget.dialog || widget.resizable) && widget.grip && classic != null)
                            Positioned(
                              right: 4,
                              bottom: 4,
                              child: IgnorePointer(
                                child: CustomPaint(
                                  size: const Size(11, 11),
                                  painter: ClassicResizeGripPainter(classic: classic, colors: c),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Paints window drop shadows strictly outside the rounded frame (even-odd clip) so Bright corners stay crisp without dark fringe.
class _WindowShadowPainter extends CustomPainter {
  const _WindowShadowPainter({required this.radius, required this.shadows});

  final BorderRadius radius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = radius.toRRect(rect);
    final outer = Rect.fromLTRB(
      -shadowMargins.left,
      -shadowMargins.top,
      size.width + shadowMargins.right,
      size.height + shadowMargins.bottom,
    );
    final clip = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outer)
      ..addRRect(rr);
    canvas
      ..save()
      ..clipPath(clip);
    for (final s in shadows) {
      final spread = s.spreadRadius;
      final sr = spread == 0
          ? rr.shift(s.offset)
          : RRect.fromRectAndCorners(
              rect.inflate(spread).shift(s.offset),
              topLeft: rr.tlRadiusX > 0 ? Radius.circular(rr.tlRadiusX + spread) : Radius.zero,
              topRight: rr.trRadiusX > 0 ? Radius.circular(rr.trRadiusX + spread) : Radius.zero,
              bottomRight: rr.brRadiusX > 0 ? Radius.circular(rr.brRadiusX + spread) : Radius.zero,
              bottomLeft: rr.blRadiusX > 0 ? Radius.circular(rr.blRadiusX + spread) : Radius.zero,
            );
      canvas.drawRRect(sr, s.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WindowShadowPainter old) {
    if (old.radius != radius || old.shadows.length != shadows.length) {
      return true;
    }
    for (var i = 0; i < shadows.length; i++) {
      if (old.shadows[i] != shadows[i]) {
        return true;
      }
    }
    return false;
  }
}

/// Drag controller provided by [FloatingPanel] so [TitleBar] moves an in-window panel smoothly
/// in global coordinates without rebuilding the panel's child subtree.
class FloatingDragController {
  const FloatingDragController({
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  final void Function(Offset globalPosition) onStart;
  final void Function(Offset globalPosition) onUpdate;
  final VoidCallback onEnd;
}

/// Inherited hook provided by [FloatingPanel] so [TitleBar] moves an in-window panel.
class FloatingDrag extends InheritedWidget {
  const FloatingDrag({super.key, required this.controller, required super.child});

  final FloatingDragController controller;

  static FloatingDragController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FloatingDrag>()?.controller;

  @override
  bool updateShouldNotify(FloatingDrag oldWidget) => false;
}

/// Non-exclusive draggable floating panel inside the main window (fallback when native multi-window is unavailable).
class FloatingPanel extends StatefulWidget {
  const FloatingPanel({super.key, required this.width, required this.height, this.shift = Offset.zero, required this.child});

  final double width;
  final double height;
  final Offset shift;
  final Widget child;

  @override
  State<FloatingPanel> createState() => _FloatingPanelState();
}

class _FloatingPanelState extends State<FloatingPanel> {
  final ValueNotifier<Offset?> _pos = ValueNotifier<Offset?>(null);
  late final FloatingDragController _controller = FloatingDragController(
    onStart: _dragStart,
    onUpdate: _dragUpdate,
    onEnd: _dragEnd,
  );

  double _mw = 1080;
  double _mh = 660;
  double _w = 500;
  double _h = 400;
  Offset? _dragStartGlobal;
  Offset _dragStartPos = Offset.zero;

  Offset _clamped(Offset raw) => Offset(
    raw.dx.clamp(0.0, math.max(0.0, _mw - _w)).toDouble(),
    raw.dy.clamp(0.0, math.max(0.0, _mh - _h)).toDouble(),
  );

  Offset _defaultPos() => _clamped(
    Offset(
      ((_mw - _w) / 2 + widget.shift.dx).clamp(0.0, math.max(0.0, _mw - _w)).toDouble(),
      ((_mh - _h) / 2 + widget.shift.dy).clamp(0.0, math.max(0.0, _mh - _h)).toDouble(),
    ),
  );

  void _dragStart(Offset globalPosition) {
    OpenPopups.closeAll();
    _dragStartGlobal = globalPosition;
    _dragStartPos = _pos.value ?? _defaultPos();
  }

  void _dragUpdate(Offset globalPosition) {
    final start = _dragStartGlobal;
    if (start == null) {
      return;
    }
    _pos.value = _clamped(_dragStartPos + (globalPosition - start));
  }

  void _dragEnd() {
    _dragStartGlobal = null;
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep FloatingDrag outside RepaintBoundary so dialog shadows are not hard-clipped to the panel rect.
    final panel = FloatingDrag(
      controller: _controller,
      child: widget.child,
    );
    return LayoutBuilder(
      builder: (context, box) {
        _mw = box.maxWidth;
        _mh = box.maxHeight;
        _w = math.min(widget.width, math.max(200.0, _mw - 16));
        _h = math.min(widget.height, math.max(160.0, _mh - 16));
        return ValueListenableBuilder<Offset?>(
          valueListenable: _pos,
          child: panel,
          builder: (context, pos, child) {
            final p = pos == null ? _defaultPos() : _clamped(pos);
            return Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Positioned(
                  left: p.dx,
                  top: p.dy,
                  width: _w,
                  height: _h,
                  child: child!,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// A [FloatingPanel] over the dim of a modal: the windows of a browser tab. A click beside the panel is [onScrim].
class ScrimPanel extends StatelessWidget {
  const ScrimPanel({super.key, required this.width, required this.height, this.shift = Offset.zero, required this.onScrim, required this.child});

  final double width;
  final double height;
  final Offset shift;
  final VoidCallback onScrim;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: <Widget>[
      Positioned.fill(child: ModalScrim(onTap: onScrim)),
      Positioned.fill(child: FloatingPanel(width: width, height: height, shift: shift, child: child)),
    ],
  );
}

/// The dim behind a modal (dialogs, Server sources, Add a server); a click on it is [onTap]. When it appears it marks
/// the click that opened its dialog, so the second click of a double click never reaches either (13 S52f).
class ModalScrim extends StatefulWidget {
  const ModalScrim({super.key = const ValueKey<String>('modal-scrim'), required this.onTap});
  final VoidCallback onTap;

  @override
  State<ModalScrim> createState() => _ModalScrimState();
}

class _ModalScrimState extends State<ModalScrim> {
  int? _view;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_view == null) {
      _view = View.of(context).viewId;
      ClickEcho.opened(this, _view!);
    }
  }

  @override
  void dispose() {
    ClickEcho.closed(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // on a web stage child windows float over the parent like desktop windows, with no dark fog hiding live theme changes
    final dim = WebStageScope.maybeOf(context) == null ? RehlswTheme.of(context).smoke : const Color(0x00000000);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: ColoredBox(color: dim),
    );
  }
}

/// Title bar: logo, title, version, caption buttons. Drag moves the window.
class TitleBar extends StatelessWidget {
  const TitleBar({
    super.key,
    required this.title,
    this.version = '',
    this.onClose,
    this.onMaximize,
    this.closeOnly = false,
    this.draggable = false,
    this.onSwitcher,
  });

  /// Classic title bar window switcher arrow tap callback (2003).
  final void Function(Offset at)? onSwitcher;

  /// A dialog like window (Server info): only the close button, still dragged by the bar.
  final bool closeOnly;

  /// Allows dragging the native window even when [onClose] is provided (native dialog windows).
  final bool draggable;

  final String title;

  /// Shown after the title; empty: none (Games).
  final String version;

  /// A window inside the main one (Games from the nav bar): only a close button, no drag unless [draggable].
  final VoidCallback? onClose;

  /// Optional maximize toggle for resizable dialogs (shows Maximize next to Close and enables title bar double-click).
  final VoidCallback? onMaximize;

  /// The page around this bar's window. Dialogs move inside the window and have none.
  WebStageScope? _stageOf(BuildContext context) =>
      onClose != null || closeOnly || FloatingDrag.maybeOf(context) != null ? null : WebStageScope.maybeOf(context);

  /// What a drag and a double click of the bar do. [down] counts the clicks itself where a page has the window.
  ({
    DragStartBehavior from,
    GestureDragStartCallback? start,
    GestureDragUpdateCallback? update,
    VoidCallback? end,
    VoidCallback? twice,
    PointerDownEventListener? down,
  })
  _moveOf(BuildContext context, NativeWindow w, bool canDrag) {
    final floatDrag = FloatingDrag.maybeOf(context);
    if (floatDrag != null) {
      return (
        from: DragStartBehavior.start,
        start: (d) => floatDrag.onStart(d.globalPosition),
        update: (d) => floatDrag.onUpdate(d.globalPosition),
        end: floatDrag.onEnd,
        twice: onMaximize,
        down: null,
      );
    }
    final scope = _stageOf(context);
    if (scope != null) {
      final stage = scope.stage;
      // a window that fills the page takes no drag, so a finger scrolls the page there
      return (
        // the window stays under the pointer where it was taken
        from: DragStartBehavior.down,
        start: scope.floating ? (d) => stage.dragStart(d.globalPosition) : null,
        update: scope.floating ? (d) => stage.dragMove(d.globalPosition) : null,
        end: scope.floating ? stage.dragEnd : null,
        // the stage counts the clicks: a double tap beside the drag is lost when the hand moves 2 px
        twice: null,
        down: scope.wide ? stage.barDown : null,
      );
    }
    return (
      from: DragStartBehavior.start,
      start: canDrag ? (_) => w.startDrag() : null,
      update: null,
      end: null,
      twice: onMaximize ?? (onClose != null ? null : w.toggleMaximize),
      down: null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final w = NativeWindow.of(context);
    final floatDrag = FloatingDrag.maybeOf(context);
    // 13 S52j: a window of its own moves by its title bar whatever fills it
    final canDrag = floatDrag != null || onClose == null || draggable || w.further;
    final move = _moveOf(context, w, canDrag);
    final stage = _stageOf(context);
    final kit = c.kit;
    if (kit != null) {
      return _classicTitleBar(context, kit, w, canDrag);
    }
    return ColoredBox(
      color: c.frame,
      child: SizedBox(
        height: m.heightTitleBar,
        child: Row(
        children: <Widget>[
          Expanded(
            child: _counted(
              move.down,
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: move.from,
                onPanStart: move.start,
                onPanUpdate: move.update,
                onPanEnd: move.end == null ? null : (_) => move.end!(),
                onPanCancel: move.end,
                onDoubleTap: move.twice,
                child: ClipRow(
                  children: <Widget>[
                    SizedBox(width: m.px(12)),
                    LogoMark(head: c.logoHead, nine: c.logoNine),
                    SizedBox(width: m.px(8)),
                    Label(title, style: t.title, color: c.textSecondary),
                    if (version.isNotEmpty) ...<Widget>[
                      SizedBox(width: m.px(8)),
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Label(version, style: t.secondary, color: c.captionText),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (stage != null)
            _StageButtons(
              scope: stage,
              maximize: (restore, onTap) => _CaptionButton(CaptionGlyph.maximize, key: const ValueKey<String>('caption:stage'), restore: restore, onTap: onTap),
            )
          else if (onClose != null) ...<Widget>[
            if (onMaximize != null) _CaptionButton(CaptionGlyph.maximize, key: const ValueKey<String>('caption:Maximize'), onTap: onMaximize!),
            _CaptionButton(CaptionGlyph.close, onTap: onClose!),
          ]
          else if (closeOnly)
            _CaptionButton(CaptionGlyph.close, onTap: w.close)
          else if (NativeWindow.hasChannel) ...<Widget>[
            _CaptionButton(CaptionGlyph.minimize, onTap: w.minimize),
            _CaptionButton(CaptionGlyph.maximize, onTap: w.toggleMaximize),
            _CaptionButton(CaptionGlyph.close, onTap: w.close),
          ],
        ],
        ),
      ),
    );
  }
}

/// The right end of the title bar on a page: Maximize or Restore where the window can float.
class _StageButtons extends StatelessWidget {
  const _StageButtons({required this.scope, required this.maximize});

  final WebStageScope scope;
  final Widget Function(bool restore, VoidCallback onTap) maximize;

  @override
  Widget build(BuildContext context) {
    if (!scope.wide) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<({double left, double right})>(
      valueListenable: scope.stage.hiddenX,
      builder: (context, hidden, child) => Padding(padding: EdgeInsets.only(right: hidden.right), child: child),
      child: HoverTip(
        message: () => scope.floating ? 'Maximize' : 'Restore',
        child: Semantics(
          container: true,
          button: true,
          excludeSemantics: true,
          label: tr(scope.floating ? 'Maximize' : 'Restore'),
          onTap: scope.stage.toggleMaximized,
          child: maximize(!scope.floating, scope.stage.toggleMaximized),
        ),
      ),
    );
  }
}

/// [bar] with the clicks of a title bar on a page counted by [down] (`WebStageState.barDown`). Without it [bar] alone.
Widget _counted(PointerDownEventListener? down, Widget bar) => down == null ? bar : Listener(onPointerDown: down, child: bar);

class _CaptionButton extends StatelessWidget {
  const _CaptionButton(this.glyph, {super.key, this.restore = false, required this.onTap});

  final CaptionGlyph glyph;

  /// Draws the two squares of Restore in place of [glyph].
  final bool restore;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final close = glyph == CaptionGlyph.close;
    final h = m.heightCaptionButton;
    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final bg = switch (s) {
          Pointer.rest => c.fixedTransparent,
          Pointer.hover => close ? c.fixedCloseHover : c.hover,
          Pointer.pressed => close ? c.fixedClosePressed : c.captionPressed,
        };
        final fg = s == Pointer.rest ? c.captionGlyph : (close ? c.fixedWhite : c.captionGlyphHover);
        return Container(
          width: RehlswSize.sizeCaptionButton,
          height: h,
          color: bg,
          // Glyph 10 x 10 at x 18; the minimize line sits on the middle.
          padding: EdgeInsets.only(
            left: 18,
            top: glyph == CaptionGlyph.minimize ? (h / 2).floorToDouble() : ((h - 10) / 2).floorToDouble(),
          ),
          alignment: Alignment.topLeft,
          child: restore ? RestoreGlyphView(color: fg) : CaptionGlyphView(glyph, color: fg),
        );
      },
    );
  }
}

/// 1 px raised bevel around a 2003 window frame (top/left light, bottom/right dark).
class _ClassicBevelPainter extends CustomPainter {
  const _ClassicBevelPainter({required this.light, required this.dark});
  final Color light;
  final Color dark;

  @override
  void paint(Canvas canvas, Size size) {
    final pl = Paint()
      ..color = light
      ..isAntiAlias = false;
    final pd = Paint()
      ..color = dark
      ..isAntiAlias = false;
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, size.width, 1), pl)
      ..drawRect(Rect.fromLTWH(0, 0, 1, size.height), pl)
      ..drawRect(Rect.fromLTWH(0, size.height - 1, size.width, 1), pd)
      ..drawRect(Rect.fromLTWH(size.width - 1, 0, 1, size.height), pd);
  }

  @override
  bool shouldRepaint(_ClassicBevelPainter old) => old.light != light || old.dark != dark;
}

/// Classic 3-stripe diagonal resize grip at bottom-right (11x11 in 2003).
class ClassicResizeGripPainter extends CustomPainter {
  const ClassicResizeGripPainter({required this.classic, required this.colors});
  final String classic;
  final RehlswColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (colors.kit?.pixelArt ?? false) {
      // Original: the old app's grip, pixel for pixel (its table starts at 10, 9)
      PixelGlyphs.paint(canvas, PixelGlyphs.grip, const Offset(-10, -9), swap: PixelGlyphs.swapFor(colors));
      return;
    }
    void diag(double o, Color col) {
      final p = Paint()
        ..color = col
        ..strokeWidth = 1
        ..isAntiAlias = false;
      canvas.drawLine(Offset(o, size.height), Offset(size.width, o), p);
    }

    diag(0, colors.role('grip/stripe-1-shadow') ?? const Color(0xFF6C7564));
    diag(1, colors.role('frame/light') ?? const Color(0xFF889180));
    diag(2, colors.role('grip/stripe-1-mid') ?? const Color(0xFF798371));
    diag(4, colors.role('grip/stripe-2') ?? const Color(0xFF808978));
    diag(7, colors.role('grip/stripe-3-shadow') ?? const Color(0xFF767F6E));
    diag(8, colors.role('grip/stripe-3-light') ?? const Color(0xFF828B79));
  }

  @override
  bool shouldRepaint(ClassicResizeGripPainter old) => old.classic != classic || old.colors != colors;
}

class _ClassicSwitcherArrow extends CustomPainter {
  const _ClassicSwitcherArrow(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    canvas
      ..drawRect(const Rect.fromLTWH(0, 0, 7, 1), p)
      ..drawRect(const Rect.fromLTWH(1, 1, 5, 1), p)
      ..drawRect(const Rect.fromLTWH(2, 2, 3, 1), p)
      ..drawRect(const Rect.fromLTWH(3, 3, 1, 1), p);
  }

  @override
  bool shouldRepaint(_ClassicSwitcherArrow old) => old.color != color;
}

extension on TitleBar {
  /// Classic title bar for 2003 (13 S97): logo, title, optional switcher arrow, Minimize and Close only.
  Widget _classicTitleBar(BuildContext context, SkinKit kit, NativeWindow w, bool canDrag) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final move = _moveOf(context, w, canDrag);
    final stage = _stageOf(context);
    final showMin = stage == null && onClose == null && !closeOnly && NativeWindow.hasChannel;
    final showClose = stage == null && (onClose != null || closeOnly || NativeWindow.hasChannel);
    // the old app's title bar, pixel for pixel: mark 16 x 16 at 7, 8; title at 28 on the baseline 22; arrow 6 px after
    // it at y 15; Minimize 45 and Close 25 px from the right at y 8. An unlit window: dim title, no button bevels.
    final switcher = onSwitcher != null && onClose == null && !closeOnly;
    // Only show the window switcher arrow when a switcher menu is actually wired (top-level windows, not modal dialogs).
    final arrow = switcher;
    final min2003 = stage == null && NativeWindow.hasChannel && (kit.pixelArt ? showClose : showMin);
    final light = c.role('frame/light') ?? c.captionGlyph;
    AppActive.watch();
    Widget btn(bool close, VoidCallback onTap, bool active) => Interactive(
      key: ValueKey<String>('caption:${close ? 'Close' : 'Minimize'}'),
      onTap: onTap,
      builder: (context, s) => CaptionButton2003(close: close, active: active, pressed: s == Pointer.pressed),
    );
    return SizedBox(
      height: m.heightTitleBar,
      child: ValueListenableBuilder<bool>(
        valueListenable: AppActive.now,
        builder: (context, active, _) {
          final tc = active ? (c.role('text/white') ?? c.onAccent) : light;
          final title0 = Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              PxText(title, color: tc),
              if (arrow)
                Padding(
                  padding: const EdgeInsets.only(left: 6, top: 5),
                  child: CustomPaint(size: const Size(7, 4), painter: _ClassicSwitcherArrow(tc)),
                ),
            ],
          );
          return Stack(
            children: <Widget>[
              Positioned.fill(
                child: _counted(
                  move.down,
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: move.from,
                    onPanStart: move.start,
                    onPanUpdate: move.update,
                    onPanEnd: move.end == null ? null : (_) => move.end!(),
                    onPanCancel: move.end,
                    onDoubleTap: move.twice,
                  ),
                ),
              ),
              Positioned(
                left: 7,
                top: 8,
                child: IgnorePointer(
                  child: TitleMark(color: active ? mixColor(c.text, c.frame, 0.3) : mixColor(light, c.frame, 0.25)),
                ),
              ),
              Positioned(
                left: 28,
                top: 22.0 - PxText.ascent(context, 13),
                child: switcher
                    ? GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: move.from,
                        onPanStart: move.start,
                        onPanUpdate: move.update,
                        onPanEnd: move.end == null ? null : (_) => move.end!(),
                        onPanCancel: move.end,
                        onTapUp: (d) => onSwitcher!(d.globalPosition),
                        child: title0,
                      )
                    : IgnorePointer(child: title0),
              ),
              if (stage != null && stage.wide)
                Positioned(
                  right: 7,
                  top: 8,
                  child: _StageButtons(
                    scope: stage,
                    maximize: (restore, onTap) => Interactive(
                      key: const ValueKey<String>('caption:stage'),
                      onTap: onTap,
                      builder: (context, s) => MaximizeButton2003(restore: restore, active: active, pressed: s == Pointer.pressed),
                    ),
                  ),
                ),
              if (min2003) Positioned(right: 27, top: 8, child: btn(false, w.minimize, active)),
              if (showClose) Positioned(right: 7, top: 8, child: btn(true, onClose ?? w.close, active)),
            ],
          );
        },
      ),
    );
  }
}
