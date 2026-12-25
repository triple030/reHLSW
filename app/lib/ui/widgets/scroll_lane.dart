import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../theme/theme.dart';
import '../classic/pixel_parts.dart' show ScrollBar2003;
import 'kit_box.dart';

/// Accumulates trackpad two-finger scroll deltas (PointerPanZoomUpdateEvent or smooth PointerScrollEvent)
/// into whole-row steps so custom virtualized lists scroll smoothly on Linux, Windows, and macOS trackpads.
class TrackpadScrollAccumulator {
  double _y = 0;

  void reset() => _y = 0;

  int addPixels(double dy, double rowHeight) {
    if (rowHeight <= 0 || dy == 0) {
      return 0;
    }
    _y += dy;
    final steps = (_y / rowHeight).truncate();
    if (steps != 0) {
      _y -= steps * rowHeight;
    }
    return steps;
  }
}

final Expando<TrackpadScrollAccumulator> _trackpadByState = Expando<TrackpadScrollAccumulator>('trackpad');

/// Accumulates trackpad vertical pan delta (positive = scroll down) per [owner] into whole-row steps.
int trackpadRows(Object owner, double dy, double rowHeight) =>
    (_trackpadByState[owner] ??= TrackpadScrollAccumulator()).addPixels(dy, rowHeight);

/// Resets the trackpad scroll accumulator for [owner].
void trackpadReset(Object owner) => _trackpadByState[owner]?.reset();

/// Wraps a custom virtualized list to add trackpad two-finger scroll (PointerPanZoomUpdateEvent).
class TrackpadScroll extends StatefulWidget {
  const TrackpadScroll({super.key, this.onRows, this.onPixels, this.onX, this.rowHeight = 20, required this.child});

  final void Function(int rows)? onRows;
  final void Function(double dy)? onPixels;
  final void Function(double dx)? onX;
  final double rowHeight;
  final Widget child;

  @override
  State<TrackpadScroll> createState() => _TrackpadScrollState();
}

class _TrackpadScrollState extends State<TrackpadScroll> {
  final TrackpadScrollAccumulator _acc = TrackpadScrollAccumulator();

  @override
  Widget build(BuildContext context) => Listener(
    onPointerPanZoomStart: (_) => _acc.reset(),
    onPointerPanZoomEnd: (_) => _acc.reset(),
    onPointerPanZoomUpdate: (e) {
      if (e.panDelta.dx != 0) {
        widget.onX?.call(-e.panDelta.dx);
      }
      if (e.panDelta.dy != 0) {
        final dy = -e.panDelta.dy;
        final px = widget.onPixels;
        if (px != null) {
          px(dy);
        } else {
          final step = _acc.addPixels(dy, widget.rowHeight);
          if (step != 0) {
            widget.onRows?.call(step);
          }
        }
      }
    },
    child: widget.child,
  );
}

/// Width of a scroll bar's lane (05 L34): 10 px at Compact (row 17), 11 at Default (20), 13 at Large (23); half a pixel
/// per pixel of row height, so it grows with the size preset and the zoom. A kit skin: its ScrollBar width (13 S90).
double scrollLane(RehlswMetrics m, [SkinKit? kit]) =>
    kit?.scrollLane ?? math.max(10.0, (10 + (m.rowList - RehlswSize.rowList) / 2).floorToDouble());

/// The lane where [context] draws (05 L34).
double scrollLaneOf(BuildContext context) =>
    scrollLane(RehlswTheme.metricsOf(context), RehlswTheme.of(context).kit);

/// A scroll bar in its own lane (05 L34): the whole lane takes the mouse, a drag on the thumb moves it, a click on the
/// track pages. Units are the caller's (rows or pixels): [extent] in all, [view] shown, [offset] the first shown.
/// [axis] horizontal: a lane at the bottom (wide tables, 05 L25).
class LaneBar extends StatefulWidget {
  const LaneBar({super.key, required this.extent, required this.view, required this.offset, required this.onTo, this.minThumb = 24, this.axis = Axis.vertical});

  final Axis axis;

  final double extent;
  final double view;
  final double offset;
  final ValueChanged<double> onTo;
  final double minThumb;

  @override
  State<LaneBar> createState() => _LaneBarState();
}

class _LaneBarState extends State<LaneBar> {
  bool _hover = false;
  bool _drag = false;
  double _grab = 0;

  double get _max => math.max(0, widget.extent - widget.view);

  ({double top, double size}) _thumb(double h) {
    if (_max <= 0 || h <= 0) {
      return (top: 0, size: 0);
    }
    final size = math.min(h, math.max(widget.minThumb, h * widget.view / widget.extent));
    final top = (h - size) * (widget.offset / _max).clamp(0.0, 1.0);
    return (top: top, size: size);
  }

  void _dragTo(double y, double h) {
    final t = _thumb(h);
    final span = h - t.size;
    if (span > 0) {
      widget.onTo(((y - _grab) / span * _max).clamp(0.0, _max));
    }
  }

  /// A classic skin's vertical bar (13 S96): arrow buttons at the top and the bottom (`Arrow up`, `Arrow down`), the thumb
  /// sliding in the track between them.
  Widget _kit(BuildContext context, SkinKit kit) {
    final c = RehlswTheme.of(context);
    final pick = kit.pick('ScrollBar', <String, String>{'State': _drag ? 'Pressed' : (_hover ? 'Hover' : 'Rest')})!;
    final root = pick.root;
    final thumb = root.find('Thumb');
    final upArrow = root.find('Arrow up');
    final downArrow = root.find('Arrow down');
    final splitArrows = upArrow != null && downArrow != null;
    // one arrow at the top (0..startRoom) and one at the bottom (len-endRoom..len)
    final startRoom = splitArrows ? (upArrow.y + upArrow.h).clamp(0.0, 24.0) : 0.0;
    final endRoom = splitArrows ? (root.h - downArrow.y).clamp(0.0, 24.0) : 0.0;
    return LayoutBuilder(
      builder: (context, box) {
        final len = box.maxHeight;
        final track = math.max(0.0, len - startRoom - endRoom);
        final t = _thumb(track);
        void step(double d) => widget.onTo((widget.offset + d * math.max(1, widget.view / 10)).clamp(0.0, _max));
        return MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) {
              final y = d.localPosition.dy;
              if (y < startRoom || y > startRoom + track) {
                return;
              }
              final ty = y - startRoom;
              _grab = (ty >= t.top && ty <= t.top + t.size) ? ty - t.top : t.size / 2;
              setState(() => _drag = true);
              _dragTo(ty, track);
            },
            onPanUpdate: (d) {
              if (_drag) {
                _dragTo(d.localPosition.dy - startRoom, track);
              }
            },
            onPanEnd: (_) => setState(() => _drag = false),
            onPanCancel: () => setState(() => _drag = false),
            onTapUp: (d) {
              final y = d.localPosition.dy;
              if (splitArrows && y < startRoom) {
                step(-1);
              } else if (splitArrows && y > startRoom + track) {
                step(1);
              } else {
                final ty = y - startRoom;
                if (ty < t.top) {
                  widget.onTo(math.max(0, widget.offset - widget.view));
                } else if (ty > t.top + t.size) {
                  widget.onTo(math.min(_max, widget.offset + widget.view));
                }
              }
            },
            child: Builder(
              builder: (context) {
                final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
                return CustomPaint(
                  size: Size(box.maxWidth, box.maxHeight),
                  painter: KitPainter(pick, c, skip: const <String>{'Thumb'}, dpr: dpr),
                  foregroundPainter: thumb == null || t.size == 0
                      ? null
                      : KitLayerPainter(
                          thumb,
                          c,
                          (size) => splitArrows
                              ? Rect.fromLTWH(thumb.x, startRoom + t.top, thumb.w, t.size)
                              : Rect.fromLTWH(thumb.x, t.top + thumb.y, thumb.w, t.size - 2 * thumb.y),
                          dpr: dpr,
                          stamp: (startRoom, t.top, t.size),
                        ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final kit = c.kit;
    // 2003 Original: the bar of the old lists laid on its side (buttons left and right, the same edges), in pixels
    if (kit != null && kit.pixelArt && kit.classic == '2003' && widget.axis == Axis.horizontal) {
      return Transform.flip(
        flipY: true,
        child: RotatedBox(
          quarterTurns: 3,
          child: ScrollBar2003(
            rows: widget.extent.round(),
            visible: widget.view.round(),
            first: widget.offset.round(),
            step: 40,
            onTo: (v) => widget.onTo(v.toDouble()),
          ),
        ),
      );
    }
    if (kit != null && widget.axis == Axis.vertical && kit['ScrollBar'] != null) {
      return _kit(context, kit);
    }
    return LayoutBuilder(
      builder: (context, box) {
        final across = widget.axis == Axis.horizontal;
        final h = across ? box.maxWidth : box.maxHeight;
        final thick = across ? box.maxHeight : box.maxWidth;
        final t = _thumb(h);
        if (t.size == 0) {
          return const SizedBox();
        }
        final wide = _hover || _drag;
        return MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) {
              final y = across ? d.localPosition.dx : d.localPosition.dy;
              // a grab on the thumb keeps its offset; elsewhere the thumb centres under the pointer
              _grab = (y >= t.top && y <= t.top + t.size) ? y - t.top : t.size / 2;
              setState(() => _drag = true);
              _dragTo(y, h);
            },
            onPanUpdate: (d) => _dragTo(across ? d.localPosition.dx : d.localPosition.dy, h),
            onPanEnd: (_) => setState(() => _drag = false),
            onPanCancel: () => setState(() => _drag = false),
            onTapUp: (d) {
              final y = across ? d.localPosition.dx : d.localPosition.dy;
              if (y < t.top) {
                widget.onTo(math.max(0, widget.offset - widget.view));
              } else if (y > t.top + t.size) {
                widget.onTo(math.min(_max, widget.offset + widget.view));
              }
            },
            child: Stack(
              children: <Widget>[
                if (wide) Positioned.fill(child: ColoredBox(color: c.scrollTrack)),
                // the 4 px thumb 1 px from the lane start; wider while hovered or dragged
                Positioned(
                  left: across ? t.top : 1,
                  width: across ? t.size : (wide ? thick - 2 : RehlswSize.sizeScrollThin),
                  top: across ? 1 : t.top,
                  height: across ? (wide ? thick - 2 : RehlswSize.sizeScrollThin) : t.size,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: _drag ? c.thumbPressed : (wide ? c.thumbHover : c.thumb), borderRadius: BorderRadius.circular(4)),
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

/// A scrolling view with its bar in its own lane (05 L34): the content ends before the lane while there is something to
/// scroll; with nothing to scroll the lane is not reserved. [builder] gets the controller for its scrollable.
class ScrollLane extends StatefulWidget {
  const ScrollLane({super.key, required this.builder, this.controller, this.barKey});

  final Widget Function(BuildContext context, ScrollController controller) builder;
  final ScrollController? controller;
  final Key? barKey;

  @override
  State<ScrollLane> createState() => _ScrollLaneState();
}

class _ScrollLaneState extends State<ScrollLane> {
  ScrollController? _own;
  bool _need = false;
  bool _checkedInitial = false;

  ScrollController get _ctl => widget.controller ?? (_own ??= ScrollController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  bool _metrics(ScrollMetricsNotification n) {
    if (n.metrics.axis == Axis.vertical && n.depth == 0) {
      final need = n.metrics.maxScrollExtent > 0;
      if (need != _need) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && need != _need) {
            setState(() => _need = need);
          }
        });
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final lane = scrollLaneOf(context);
    final ctl = _ctl;
    // the first layout sends no metrics notice: look once it is done
    if (!_checkedInitial) {
      _checkedInitial = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ctl.hasClients && ctl.positions.length == 1 && ctl.position.hasContentDimensions) {
          final need = ctl.position.maxScrollExtent > 0;
          if (need != _need) {
            setState(() => _need = need);
          }
        }
      });
    }
    // the content sizes the view (a shrink wrapped list stays small); the bar lies in the lane beside it
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.only(right: _need ? lane : 0),
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _metrics,
            child: ScrollConfiguration(
              // the platform bar is never drawn; ours lives in the lane
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: ClipRect(child: widget.builder(context, ctl)),
            ),
          ),
        ),
        if (_need)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: lane,
            child: RepaintBoundary(
              child: ListenableBuilder(
                listenable: ctl,
                builder: (context, _) {
                  if (!ctl.hasClients || ctl.positions.length != 1) {
                    return const SizedBox();
                  }
                  final p = ctl.position;
                  if (!p.hasContentDimensions || !p.hasViewportDimension) {
                    return const SizedBox();
                  }
                  return LaneBar(
                    key: widget.barKey,
                    extent: p.maxScrollExtent + p.viewportDimension,
                    view: p.viewportDimension,
                    offset: p.pixels,
                    onTo: (v) => ctl.jumpTo(v.clamp(p.minScrollExtent, p.maxScrollExtent)),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}
