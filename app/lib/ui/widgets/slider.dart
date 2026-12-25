import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../theme/theme.dart';

/// State of a [SkinSlider] as the design kit names it.
enum SliderState { rest, hover, pressed, focus, disabled }

/// Knob colours of the design kit (`slider-knob`, `-ring`, `-pressed`) until the token export has them.
extension SliderKnob on RehlswColors {
  Color get sliderKnob => isDark ? const Color(0xFFF2F3F5) : const Color(0xFFFFFFFF);
  Color get sliderKnobRing => isDark ? const Color(0x80000000) : const Color(0x59000000);
  Color get sliderKnobPressed => isDark ? const Color(0xFFC9CCD1) : const Color(0xFFE1E3E6);
}

/// Slider (design kit Slider, 13 S85): 16 high, 6 px track radius 3, 12 px knob with a 1 px ring; Hover and Pressed 14 px,
/// Pressed darker; Focus ring outside the knob; Disabled at 50 %. [stops]: a colour track, else Plain (`track` with an
/// `indicator` fill). Drag moves the knob, a click on the track jumps; arrows step [step], Page keys 10 steps, Home and End.
class SkinSlider extends StatefulWidget {
  const SkinSlider({super.key, required this.value, required this.onChanged, this.stops, this.step = 0.01});

  /// 0..1.
  final double value;
  final ValueChanged<double>? onChanged;
  final List<Color>? stops;
  final double step;

  @override
  State<SkinSlider> createState() => _SkinSliderState();
}

class _SkinSliderState extends State<SkinSlider> {
  final FocusNode _focus = FocusNode(debugLabel: 'slider');
  bool _hover = false, _down = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _on => widget.onChanged != null;

  /// The value last sent, until the parent rebuilds with it (two keys within one frame step twice).
  double? _sent;

  /// Latest drag value waiting for the next VSync frame (coalesces high-rate mouse moves to 1 recolour/frame).
  double? _pending;
  bool _frameScheduled = false;

  double get _value => _sent ?? widget.value;

  @override
  void didUpdateWidget(SkinSlider old) {
    super.didUpdateWidget(old);
    if (_pending == null) {
      _sent = null;
    }
  }

  void _set(double v, {bool coalesce = false}) {
    final x = v.clamp(0.0, 1.0);
    if (x == _value) {
      return;
    }
    _sent = x;
    if (!coalesce) {
      _pending = null;
      widget.onChanged?.call(x);
      return;
    }
    _pending = x;
    setState(() {});
    if (!_frameScheduled) {
      _frameScheduled = true;
      SchedulerBinding.instance.scheduleFrameCallback(_flushDrag);
    }
  }

  void _flushDrag(Duration _) {
    _frameScheduled = false;
    if (!mounted) {
      return;
    }
    final p = _pending;
    if (p != null) {
      _pending = null;
      widget.onChanged?.call(p);
    }
  }

  void _endDrag() {
    final p = _pending;
    _pending = null;
    if (p != null) {
      widget.onChanged?.call(p);
    }
    setState(() => _down = false);
  }

  void _at(double dx, double width, double knob, {bool coalesce = false}) =>
      _set(width <= knob ? 0 : (dx - knob / 2) / (width - knob), coalesce: coalesce);

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (!_on || (e is! KeyDownEvent && e is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey, s = widget.step;
    final double? to = switch (k) {
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => _value + s,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => _value - s,
      LogicalKeyboardKey.pageUp => _value + 10 * s,
      LogicalKeyboardKey.pageDown => _value - 10 * s,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => 1,
      _ => null,
    };
    if (to == null) {
      return KeyEventResult.ignored;
    }
    _set(to);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final h = m.px(16), knob = m.px(12);
    final state = !_on
        ? SliderState.disabled
        : _down
        ? SliderState.pressed
        : _hover
        ? SliderState.hover
        : _focus.hasFocus
        ? SliderState.focus
        : SliderState.rest;
    Widget body = LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: !_on
              ? null
              : (e) {
                  if (e.buttons & kPrimaryButton == 0) {
                    return;
                  }
                  _focus.requestFocus();
                  setState(() => _down = true);
                  _at(e.localPosition.dx, w, knob);
                },
          onPointerMove: !_on ? null : (e) => _down ? _at(e.localPosition.dx, w, knob, coalesce: true) : null,
          onPointerUp: !_on ? null : (_) => _endDrag(),
          onPointerCancel: !_on ? null : (_) => _endDrag(),
          child: CustomPaint(
            key: const ValueKey<String>('slider:paint'),
            size: Size(w, h),
            painter: SliderPainter(
              value: _value.clamp(0.0, 1.0),
              state: state,
              stops: widget.stops,
              track: c.track,
              fill: c.indicator,
              knobFill: state == SliderState.pressed ? c.sliderKnobPressed : c.sliderKnob,
              ring: c.sliderKnobRing,
              focusRing: c.focus,
              unit: m.px(1),
            ),
          ),
        );
      },
    );
    body = MouseRegion(
      onEnter: _on ? (_) => setState(() => _hover = true) : null,
      onExit: (_) => setState(() => _hover = false),
      child: SizedBox(height: h, child: body),
    );
    body = Focus(focusNode: _focus, canRequestFocus: _on, onKeyEvent: _key, child: body);
    return Opacity(opacity: _on ? 1 : 0.5, child: body);
  }
}

/// Draws one slider; its fields are the look (tests read [state] and [knob]).
class SliderPainter extends CustomPainter {
  SliderPainter({
    required this.value,
    required this.state,
    required this.stops,
    required this.track,
    required this.fill,
    required this.knobFill,
    required this.ring,
    required this.focusRing,
    required this.unit,
  });

  final double value;
  final SliderState state;
  final List<Color>? stops;
  final Color track, fill, knobFill, ring, focusRing;

  /// One design px in logical px.
  final double unit;

  /// Knob size in design px: 14 under the mouse and pressed, else 12.
  double get knob => state == SliderState.hover || state == SliderState.pressed ? 14 : 12;

  @override
  void paint(Canvas canvas, Size size) {
    final u = unit, w = size.width;
    final k = 12 * u;
    final kx = (value * (w - k)).roundToDouble();
    final centre = Offset(kx + k / 2, size.height / 2);
    final bar = RRect.fromRectAndRadius(Rect.fromLTWH(0, (size.height - 6 * u) / 2, w, 6 * u), Radius.circular(3 * u));
    final s = stops;
    if (s == null || s.length < 2) {
      canvas.drawRRect(bar, Paint()..color = track);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, bar.top, kx + k / 2, 6 * u), Radius.circular(3 * u)),
        Paint()..color = fill,
      );
    } else {
      canvas.drawRRect(
        bar,
        Paint()
          ..shader = LinearGradient(
            colors: s,
            stops: <double>[for (var i = 0; i < s.length; i++) i / (s.length - 1)],
          ).createShader(bar.outerRect),
      );
    }
    final r = knob * u / 2;
    canvas.drawCircle(centre, r, Paint()..color = knobFill);
    canvas.drawCircle(
      centre,
      r - u / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u
        ..color = ring,
    );
    if (state == SliderState.focus) {
      canvas.drawCircle(
        centre,
        9 * u - 0.75 * u,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * u
          ..color = focusRing,
      );
    }
  }

  @override
  bool shouldRepaint(SliderPainter old) =>
      old.value != value ||
      old.state != state ||
      old.stops != stops ||
      old.track != track ||
      old.fill != fill ||
      old.knobFill != knobFill ||
      old.ring != ring ||
      old.focusRing != focusRing ||
      old.unit != unit;
}
