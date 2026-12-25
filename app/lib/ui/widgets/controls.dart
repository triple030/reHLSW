import 'dart:async';

import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/rendering.dart' show BoxHitTestEntry, BoxHitTestResult, RenderProxyBox;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey, PhysicalKeyboardKey;
import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart' show PxCheck;
import '../classic/px_paint.dart';
import 'kit_box.dart';
import 'menus.dart';
import 'paint.dart';

/// Pointer state of a control.
enum Pointer { rest, hover, pressed }

/// A second click on the same control within this time is its double click (design rules: a click acts at once).
const Duration doubleClickTime = Duration(milliseconds: 500);

/// The click that opened a dialog and its echo (13 S52f): a control acts at the first click, so the second click of a
/// double click would land on whatever the first one put under the pointer: the dim of a dialog (which closes it) or one
/// of its buttons. The dim of a dialog marks the last click when it appears ([opened]); until the double click time of
/// that click is over, [ClickEchoGuard] (around the overlay of every window) takes a click at its place. No timer: a
/// steady clock is read at the clicks. A key pressed in between ends it.
abstract final class ClickEcho {
  /// How far apart the two clicks of a double click may lie (logical px; the system's own rectangle is 4 px).
  static const double slop = 6;

  static bool _watching = false;
  static final Stopwatch _clock = Stopwatch()..start();

  // the last click: its place, its view, its time
  static Offset? _last;
  static int _lastView = 0;
  static Duration _lastAt = Duration.zero;

  // the click a dialog opened at, while its second click may still come
  static Offset? _open;
  static int _openView = 0;
  static Duration _openAt = Duration.zero;
  static Object? _openBy;

  /// Sees every click and key from now on (asked by every guard).
  static void watch() {
    // (a test run clears the keyboard's handlers between tests: asked for again each time)
    HardwareKeyboard.instance
      ..removeHandler(_key)
      ..addHandler(_key);
    if (_watching) {
      return;
    }
    _watching = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_seen);
  }

  // a key after the click: what opens next was opened by the keyboard (Enter on a row), and a click after it is a new one
  static bool _key(KeyEvent e) {
    if (e is KeyDownEvent) {
      forget();
    }
    return false;
  }

  /// A second click is waited for (asked before the place of a click is worked out).
  static bool get waiting => _open != null;

  static void _seen(PointerEvent e) {
    if (e is! PointerDownEvent) {
      return;
    }
    if (takes(e.position, e.viewId)) {
      // the echo itself: the time of the first click goes on
      return;
    }
    _last = e.position;
    _lastView = e.viewId;
    _lastAt = _clock.elapsed;
    _open = null;
    _openBy = null;
  }

  /// A dialog (its dim [by]) appeared in the view [viewId]: a click made there just before opened it.
  static void opened(Object by, int viewId) {
    if (_last != null && _lastView == viewId && _clock.elapsed - _lastAt <= doubleClickTime) {
      _open = _last;
      _openView = viewId;
      _openAt = _lastAt;
      _openBy = by;
    }
  }

  /// The dialog of [by] went: a click at the place is a plain click again (a dialog that followed it keeps its own mark).
  static void closed(Object by) {
    if (identical(_openBy, by)) {
      _open = null;
      _openBy = null;
    }
  }

  /// A click at [at] (the view's coordinates) is the second click of the double click that opened a dialog.
  static bool takes(Offset at, int viewId) {
    final o = _open;
    return o != null && _openView == viewId && (at - o).distance <= slop && _clock.elapsed - _openAt <= doubleClickTime;
  }

  /// No click is remembered (a key was pressed; before each test).
  static void forget() {
    _last = null;
    _open = null;
    _openBy = null;
  }
}

/// Takes the second click of a double click that opened a dialog under it ([ClickEcho], 13 S52f); every other click
/// goes through.
class ClickEchoGuard extends SingleChildRenderObjectWidget {
  const ClickEchoGuard({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) {
    ClickEcho.watch();
    return _RenderClickEchoGuard(View.of(context).viewId);
  }

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderClickEchoGuard).viewId = View.of(context).viewId;
  }
}

class _RenderClickEchoGuard extends RenderProxyBox {
  _RenderClickEchoGuard(this.viewId);
  int viewId;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (ClickEcho.waiting && size.contains(position) && ClickEcho.takes(localToGlobal(position), viewId)) {
      // nothing under it is asked: the click ends here
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return super.hitTest(result, position: position);
  }
}

/// Tracks hover and press and rebuilds with the state. [onTap] runs at the click, never held back for a possible
/// double click; [onDoubleTap] runs at a second click within [doubleClickTime] (the first has already acted).
class Interactive extends StatefulWidget {
  const Interactive({super.key, required this.builder, this.onTap, this.onDoubleTap, this.cursor = MouseCursor.defer});

  final Widget Function(BuildContext context, Pointer state) builder;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final MouseCursor cursor;

  /// True when the enclosing [Interactive] currently displays keyboard focus highlight.
  static bool focusedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InteractiveFocus>()?.focused ?? false;

  @override
  State<Interactive> createState() => _InteractiveState();
}

class _InteractiveFocus extends InheritedWidget {
  const _InteractiveFocus({required this.focused, required super.child});

  final bool focused;

  @override
  bool updateShouldNotify(_InteractiveFocus oldWidget) => oldWidget.focused != focused;
}

class _InteractiveState extends State<Interactive> {
  bool _hover = false;
  bool _down = false;

  /// The keyboard focus is here (shown as hover: no own focus look yet, 13 S56a).
  bool _focus = false;

  static const Map<ShortcutActivator, Intent> _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  };

  /// Runs while a second click counts as the double click. No double tap recognizer here: beside a tap it holds
  /// pressed and the tap back until its 300 ms are over.
  Timer? _again;

  @override
  void didUpdateWidget(Interactive oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && widget.onDoubleTap == null) {
      _hover = false;
      _down = false;
      _focus = false;
      _again?.cancel();
      _again = null;
    }
  }

  void _up(TapUpDetails _) {
    setState(() => _down = false);
    final twice = widget.onDoubleTap;
    if (twice != null && _again != null) {
      _again!.cancel();
      _again = null;
      twice();
      return;
    }
    widget.onTap?.call();
    if (twice != null && mounted) {
      _again?.cancel();
      _again = Timer(doubleClickTime, () => _again = null);
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null || widget.onDoubleTap != null;
    final state = !active ? Pointer.rest : (_down ? Pointer.pressed : (_hover || _focus ? Pointer.hover : Pointer.rest));
    Widget body(BuildContext ctx) => MouseRegion(
      cursor: active ? widget.cursor : MouseCursor.defer,
      onEnter: active ? (_) => setState(() => _hover = true) : null,
      onExit: active ? (_) => setState(() => _hover = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: active ? (_) => setState(() => _down = true) : null,
        onTapUp: active ? _up : null,
        onTapCancel: active ? () => setState(() => _down = false) : null,
        child: widget.builder(ctx, state),
      ),
    );
    if (widget.onTap == null) {
      return body(context);
    }
    // keyboard alone (13 S56a): Tab reaches it, Enter or Space presses it
    return FocusableActionDetector(
      shortcuts: _keys,
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      onShowFocusHighlight: (v) {
        if (mounted && v != _focus) {
          setState(() => _focus = v);
        }
      },
      child: _InteractiveFocus(focused: _focus, child: Builder(builder: body)),
    );
  }
}

/// Keyboard reach for a control that is not an [Interactive] (check boxes, switches, tabs; 13 S56a): Tab focuses it,
/// Enter or Space runs [onTap]. Without [onTap] the child alone.
class KeyTap extends StatelessWidget {
  const KeyTap({super.key, required this.onTap, required this.child, this.onFocus});

  final VoidCallback? onTap;
  final Widget child;

  /// The keyboard focus came or went (a part that draws it as hover).
  final ValueChanged<bool>? onFocus;

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
    if (tap == null) {
      return child;
    }
    // no mouse region of its own: a stop laid over a part that takes the clicks itself must let them through (13 S97o)
    return Shortcuts(
      shortcuts: _InteractiveState._keys,
      child: Actions(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            tap();
            return null;
          }),
        },
        child: Focus(onFocusChange: onFocus, child: child),
      ),
    );
  }
}

/// One line of text in a box of the style's line height.
class Label extends StatelessWidget {
  const Label(
    this.text, {
    super.key,
    required this.style,
    required this.color,
    this.align = TextAlign.left,
    this.ellipsis = false,
    this.raw = false,
    this.wholeWidth = true,
  });

  /// Foreign data (server names, maps, player names): never translated (13 S65).
  final bool raw;

  /// Ends with "..." when cut (list cells); else clipped.
  final bool ellipsis;

  /// Rounds width up to whole pixels for sibling alignment; false in fixed-width single-child cells.
  final bool wholeWidth;

  final String text;
  final TextStyle style;
  final Color color;
  final TextAlign align;

  @override
  Widget build(BuildContext context) {
    // 13 S65: the chosen language, by the English text
    final text = raw ? this.text : tr(this.text);
    if (PixelFont.isPixel(style)) {
      // Original themes: the face of the size, left set and put on whole pixels (13 S22)
      final px = PixelFont.resolve(style);
      return PixelSnap(
        align: align,
        down: PixelFont.halfLead(px),
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.clip,
          style: px.copyWith(color: color),
        ),
      );
    }
    Text t(TextStyle s) => Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.clip,
      textAlign: align,
      style: s,
    );
    if (style.fontWeight != FontWeight.w700 || (style.fontFamily != null && style.fontFamily != RehlswTextStyles.family)) {
      final w = t(style.copyWith(color: color));
      return wholeWidth ? WholeWidth(child: w) : w;
    }
    // Bold as in the design: regular face plus a 0.5 px stroke (the face has no bold).
    final regular = style.copyWith(fontWeight: FontWeight.w400);
    return WholeWidth(
      child: Stack(
        children: <Widget>[
          t(regular.copyWith(color: color)),
          t(
            regular.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 0.5
                ..color = color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Its child with the width rounded up to whole pixels (13 S95c): a button, tab or cell sized by its text never ends
/// between pixels, nor puts the parts after it there.
class WholeWidth extends SingleChildRenderObjectWidget {
  const WholeWidth({super.key, super.child});

  @override
  RenderWholeWidth createRenderObject(BuildContext context) => RenderWholeWidth();
}

class RenderWholeWidth extends RenderProxyBox {
  // the text engine's widths carry float noise: 40.0000001 is 40
  static double _up(double w) => w.isFinite ? (w - 1e-4).ceilToDouble() : w;

  @override
  double computeMinIntrinsicWidth(double height) => _up(super.computeMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) => _up(super.computeMaxIntrinsicWidth(height));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) {
      return constraints.smallest;
    }
    final s = c.getDryLayout(constraints);
    return constraints.constrain(Size(_up(s.width), s.height));
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(Size(_up(c.size.width), c.size.height));
  }
}

enum ButtonKind { normal, primary, subtle }

/// A control of height [h] in the middle of a bar [bar] high (design "Button centring"): equal whole
/// pixel gaps above and below, the bar's [line] at the top not counted; when the rest is odd the control grows by 1 px.
({double top, double height}) centreIn(double bar, double h, {double line = 0}) {
  final hh = h.roundToDouble() + ((bar - line - h.roundToDouble()) % 2 == 0 ? 0 : 1);
  return (top: line + (bar - line - hh) / 2, height: hh);
}

/// The button height of a bar for every [SkinButton] below it without its own ([centreIn]).
class ButtonBarHeight extends InheritedWidget {
  const ButtonBarHeight({super.key, required this.height, required super.child});

  final double height;

  static double? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ButtonBarHeight>()?.height;

  @override
  bool updateShouldNotify(ButtonBarHeight old) => old.height != height;
}

/// Button/Default, Button/Primary, Button/Subtle: radius 4, padding 13; [minWidth] in design px.
/// [toggle]: a button that is on or off (Info, Change filters, Rcon): off a dim fill and dim text, on the toggle-on fill.
/// [iconOnly]: a square icon button ([size] px) with [label] as its tooltip (toolbar icon mode, 05 L0).
class SkinButton extends StatelessWidget {
  const SkinButton({
    super.key,
    this.label,
    this.icon,
    this.kind = ButtonKind.normal,
    this.minWidth,
    this.onTap,
    this.on = false,
    this.toggle = false,
    this.iconOnly = false,
    this.size = 24,
    this.badge = false,
    this.height,
    this.heightPx,
    this.defaultAction = false,
    this.highlight = false,
    this.muted = false,
    this.tip,
  });

  /// Muted disabled-like styling while keeping [onTap] active (e.g. desktop-only entry on Web Lite).
  final bool muted;

  /// Optional tooltip override shown on hover.
  final String? tip;

  /// Gold label (05 L2a): uses the classic 2003 palette's gold highlight.
  final bool highlight;

  /// The window's default action: the Primary part of a kit skin (13 S94); reHLSW draws [kind].
  final bool defaultAction;

  final String? label;
  final RehlswIcon? icon;
  final ButtonKind kind;
  final double? minWidth;
  final VoidCallback? onTap;
  final bool on;
  final bool toggle;
  final bool iconOnly;
  final double size;

  /// The small retry mark at the icon's lower right (Connect while Auto-retry is on).
  final bool badge;

  /// Height in design px (null: the button height).
  final double? height;

  /// Height in logical px as given (a bar centres its buttons, [centreIn]); wins over [height].
  final double? heightPx;

  /// The kit set of this button (13 S96): the default action, the small push button below the button height; toggles and
  /// icon buttons are the plain push button.
  String _kitSet(double h, RehlswMetrics m) {
    if (toggle || (kind == ButtonKind.subtle && !defaultAction && (label == null || iconOnly))) {
      return 'Button/Default';
    }
    if (defaultAction || kind == ButtonKind.primary) {
      return 'Button/Primary';
    }
    return h < m.heightButton ? 'Button/Small' : 'Button/Default';
  }

  /// A classic skin's button: the part of the state, its label style, its padding (13 S96).
  Widget _kit(BuildContext context, SkinKit kit) {
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final c = RehlswTheme.of(context);
    Widget b = Interactive(
      onTap: onTap,
      builder: (context, s) {
        // a height given in reHLSW design px is the skin's button (21 and up) or its small button (below) (13 S90)
        final h =
            heightPx ??
            (height == null
                ? (ButtonBarHeight.of(context) ?? m.heightButton)
                : (height! >= RehlswSize.heightButton ? m.heightButton : m.heightButtonSmall));
        final boxH = iconOnly ? (heightPx ?? (height == null ? m.px(size) : m.px(height!))) : h;
        final wantSet = _kitSet(boxH, m);
        final classicToggleOn = toggle && on;
        // 2003: a button that cannot act (or is muted) is unlit, its label dim with a dark shadow 1 px down and right (old app)
        final off2003 = kit.classic == '2003' && (onTap == null || muted) && label != null && !iconOnly;
        final set = kit[wantSet] != null ? wantSet : 'Button/Default';
        final pick = kit.pick(set, <String, String>{
          // a toggle that is on: 2003 pushed in (old app)
          'State': off2003 ? 'Disabled' : (classicToggleOn ? 'Pressed' : _state(s)),
          'Icon': icon != null && label != null && !iconOnly ? 'Yes' : 'No',
        })!;
        final text = pick.text(c, 'Label');
        final style = text == null ? t.body : kitTextStyle(context, text, t.body);
        // 05 L2a: 2003 draws a highlighted label gold (old app)
        final fg = highlight && kit.classic == '2003' && !off2003 ? (c.role('accent/gold') ?? c.accent) : (style.color ?? c.text);
        final pad = set == 'Button/Small' ? m.spaceButtonPadSmall : m.px(10);
        final glyph = buttonGlyph(icon ?? RehlswIcon.connect, boxH);
        final dy = glyph == null ? 0.0 : glyph.$2 - (boxH - 16) / 2;
        final iconW = Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Transform.translate(
              offset: Offset(0, dy),
              child: SkinIcon(glyph?.$1 ?? icon ?? RehlswIcon.connect, color: fg),
            ),
            if (badge)
              Positioned(
                left: 8.5,
                top: 8.5,
                child: RetryBadge(back: pick.root.fills.isEmpty ? c.toolbar : pick.root.fills.first.solid(c), color: fg),
              ),
          ],
        );
        if (iconOnly) {
          return KitBox(set: set, pick: pick, width: m.px(size), height: boxH, alignment: Alignment.center, child: iconW);
        }
        return ConstrainedBox(
          constraints: BoxConstraints(minWidth: minWidth == null ? 0 : m.px(minWidth!)),
          child: KitBox(
            set: set,
            pick: pick,
            height: h,
            padding: EdgeInsets.symmetric(horizontal: pad),
            alignment: Alignment.center,
            // 2003: a pushed button moves its content 1 px down and right (old app)
            child: Transform.translate(
              offset: kit.classic == '2003' && (classicToggleOn || s == Pointer.pressed) ? const Offset(1, 1) : Offset.zero,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[iconW, if (label != null) SizedBox(width: m.spaceIconGap)],
                  if (label != null)
                    Flexible(
                      child: off2003
                          ? Label(
                              label!,
                              style: style.copyWith(shadows: <Shadow>[Shadow(color: c.role('frame/dark') ?? c.etchDark, offset: const Offset(1, 1))]),
                              color: c.textDisabled,
                              ellipsis: true,
                            )
                          : Label(label!, style: style, color: fg, ellipsis: true),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (tip != null && tip!.isNotEmpty) {
      b = HoverTip(message: () => tip, child: b);
    } else if (iconOnly && label != null) {
      b = HoverTip(message: () => label, child: b);
    }
    return b;
  }

  @override
  Widget build(BuildContext context) {
    final b = _build(context);
    // 13 S56e: the default button of a dialog takes Enter
    return onTap != null && !toggle && (defaultAction || kind == ButtonKind.primary) ? DefaultButton(onTap: onTap, child: b) : b;
  }

  Widget _build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit;
    if (kit != null) {
      return _kit(context, kit);
    }
    Widget b = Interactive(
      onTap: onTap,
      builder: (context, s) {
        Color? border;
        var bold = false;
        final Color bg;
        Color fg;
        if (toggle && on) {
          bg = s == Pointer.rest ? c.toggleOn : c.toggleOnHover;
          fg = c.toggleOnText;
          border = c.toggleOnBorder;
          bold = c.toggleOnIsBold;
        } else if (toggle) {
          bg = switch (s) {
            Pointer.rest => c.toggleOff,
            Pointer.hover => c.toggleOffHover,
            Pointer.pressed => c.toggleOffPressed,
          };
          fg = switch (s) {
            Pointer.rest => c.toggleOffText,
            Pointer.hover => c.textSecondary,
            Pointer.pressed => c.text,
          };
        } else {
          (bg, fg) = switch (kind) {
            ButtonKind.primary => (
              switch (s) {
                Pointer.rest => c.accent,
                Pointer.hover => c.accentHover,
                Pointer.pressed => c.accentPressed,
              },
              c.onPrimary,
            ),
            ButtonKind.normal => (
              switch (s) {
                Pointer.rest => c.secondaryButton,
                Pointer.hover => c.secondaryHover,
                Pointer.pressed => c.secondaryPressed,
              },
              c.onSecondary,
            ),
            ButtonKind.subtle => (
              switch (s) {
                Pointer.rest => c.fixedTransparent,
                Pointer.hover => c.hover,
                Pointer.pressed => c.selection,
              },
              c.text,
            ),
          };
          if (kind == ButtonKind.normal) {
            border = c.controlBorder;
          }
        }
        if (muted && !(toggle && on)) {
          fg = c.textDisabled;
        }
        final h = heightPx ?? (height == null ? (ButtonBarHeight.of(context) ?? m.heightButton) : m.px(height!));
        final boxH = iconOnly ? (heightPx ?? (height == null ? m.px(size) : m.px(height!))) : h;
        // design "Button centring": the glyph (or its -even / -odd twin) with its visible ink centred on whole pixels
        final glyph = buttonGlyph(icon ?? RehlswIcon.connect, boxH);
        final dy = glyph == null ? 0.0 : glyph.$2 - (boxH - 16) / 2;
        final iconW = Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Transform.translate(
              offset: Offset(0, dy),
              child: SkinIcon(glyph?.$1 ?? icon ?? RehlswIcon.connect, color: fg),
            ),
            if (badge)
              Positioned(
                left: 8.5,
                top: 8.5,
                child: RetryBadge(back: bg, color: fg),
              ),
          ],
        );
        final BoxDecoration boxDeco;
        if (c.isBevel3d && (kind != ButtonKind.subtle || (toggle && on) || border != null)) {
          final pushed = s == Pointer.pressed || (toggle && on);
          boxDeco = BoxDecoration(
            color: bg,
            border: c.bevelBorder(raised: !pushed),
          );
        } else if (c.isWireframe1px && (kind != ButtonKind.subtle || (toggle && on) || border != null)) {
          boxDeco = BoxDecoration(
            color: bg,
            border: Border.all(color: border ?? c.edge),
          );
        } else {
          boxDeco = BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(m.radiusButton),
            border: border == null ? null : Border.all(color: border),
          );
        }
        if (iconOnly) {
          return Container(
            width: m.px(size),
            height: boxH,
            decoration: boxDeco,
            alignment: Alignment.center,
            child: iconW,
          );
        }
        return Container(
          constraints: BoxConstraints(minWidth: minWidth == null ? 0 : m.px(minWidth!)),
          height: h,
          padding: EdgeInsets.symmetric(horizontal: h >= m.heightButton ? m.spaceButtonPad : m.spaceButtonPadSmall),
          decoration: boxDeco,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[iconW, if (label != null) SizedBox(width: m.spaceIconGap)],
              if (label != null)
                Flexible(
                  child: Label(label!, style: bold ? t.bodyBold : t.body, color: fg, ellipsis: true),
                ),
            ],
          ),
        );
      },
    );
    if (onTap == null) {
      // a button that cannot act: faded by the design's disabled opacity, as the plain field (design rules, states)
      b = Opacity(opacity: RehlswSize.opacityDisabled, child: b);
    }
    if (tip != null && tip!.isNotEmpty) {
      b = HoverTip(message: () => tip, child: b);
    } else if (iconOnly && label != null) {
      b = HoverTip(message: () => label, child: b);
    }
    return b;
  }
}

/// Retry mark (05 L0): a 7 px circular arrow at 75 % on a cut-out of the button colour.
class RetryBadge extends StatelessWidget {
  const RetryBadge({super.key, required this.back, required this.color});

  final Color back;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey<String>('retry-badge'),
    width: 8,
    height: 8,
    child: CustomPaint(painter: _RetryPainter(back, color)),
  );
}

class _RetryPainter extends CustomPainter {
  _RetryPainter(this.back, this.color);
  final Color back, color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawOval(const Rect.fromLTWH(0, 0, 8, 8), Paint()..color = back);
    canvas
      ..save()
      ..translate(0.5, 0.5)
      ..scale(7 / 16);
    final stroke = Paint()
      ..color = color.withValues(alpha: color.a * 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16 / 7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = stroke.color
      ..isAntiAlias = true;
    for (final part in iconParts(RehlswIcon.refresh)) {
      canvas.drawPath(part.path, part.fill ? fill : stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RetryPainter old) => old.back != back || old.color != color;
}

/// Segmented pill: radius 4, padding 10; [minWidth] in design px. A toggle: off no fill and dim
/// text, on the toggle-on fill.
class Segment extends StatelessWidget {
  const Segment(this.label, {super.key, required this.selected, this.onTap, this.minWidth});

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final double? minWidth;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final bg = selected
            ? (s == Pointer.rest ? c.accent : c.accentHover)
            : switch (s) {
                Pointer.rest => c.fixedTransparent,
                Pointer.hover => c.hover,
                Pointer.pressed => c.selection,
              };
        final fg = selected
            ? c.onAccent
            : switch (s) {
                Pointer.rest => c.textMuted,
                Pointer.hover => c.text,
                Pointer.pressed => c.text,
              };
        return Container(
          constraints: BoxConstraints(minWidth: minWidth == null ? 0 : m.px(minWidth!)),
          height: m.heightSegmented,
          padding: EdgeInsets.symmetric(horizontal: m.px(10)),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(m.radiusSegmented)),
          alignment: Alignment.center,
          child: Label(label, style: selected && c.toggleOnIsBold ? t.bodyBold : t.body, color: fg),
        );
      },
    );
  }
}

/// Check box, 13 px, radius 3.
class CheckBox extends StatelessWidget {
  const CheckBox({super.key, required this.checked, this.onChanged, this.visualState});

  final bool checked;
  final ValueChanged<bool>? onChanged;

  /// When non-null, renders the visual box using this pointer state without creating a nested Tab stop.
  final Pointer? visualState;

  Widget _box(BuildContext context, Pointer s) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final kit = c.kit;
    final enabled = onChanged != null;
    final effective = enabled ? s : Pointer.rest;
    Widget w;
    if (kit != null && kit['Check'] != null) {
      final size = kit.sizeOf('Check') ?? Size.square(m.heightCheck);
      final pick =
          kit.pick('Check', <String, String>{'Checked': checked ? 'Yes' : 'No', 'State': enabled ? _state(effective) : 'Disabled'}) ??
          kit.pick('Check', <String, String>{'Checked': checked ? 'Yes' : 'No', 'State': 'Rest'})!;
      w = KitBox(set: 'Check', pick: pick, width: size.width, height: size.height);
    } else {
      w = Container(
        width: m.heightCheck,
        height: m.heightCheck,
        decoration: BoxDecoration(
          color: checked
              ? switch (effective) {
                  Pointer.rest => c.checkOn,
                  Pointer.hover => c.checkHover,
                  Pointer.pressed => c.checkPressed,
                }
              : null,
          borderRadius: BorderRadius.circular(m.radiusCheck),
          border: checked ? null : Border.all(color: effective == Pointer.rest ? c.textMuted : c.text),
        ),
        child: checked ? CustomPaint(painter: _CheckMark(c.checkMark)) : null,
      );
    }
    return enabled ? w : Opacity(opacity: RehlswSize.opacityDisabled, child: w);
  }

  @override
  Widget build(BuildContext context) {
    if (visualState != null) {
      return _box(context, visualState!);
    }
    return Interactive(
      onTap: onChanged == null ? null : () => onChanged!(!checked),
      builder: _box,
    );
  }
}

class _CheckMark extends CustomPainter {
  _CheckMark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Design: 7 x 5 mark at (3, 4).
    final p = Path()
      ..moveTo(3, 6.5)
      ..lineTo(5.5, 9)
      ..lineTo(10, 4);
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_CheckMark old) => old.color != color;
}

/// Check box with its label.
class CheckLabel extends StatelessWidget {
  const CheckLabel(this.label, {super.key, required this.checked, this.onChanged, this.raw = false});

  final String label;
  final bool checked;
  final ValueChanged<bool>? onChanged;
  final bool raw;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    // 2003 Original: the old check box with its label (13 S97b)
    final kit = c.kit;
    if (kit != null && kit.pixelArt && kit.classic == '2003') {
      return PxCheck(label, checked: checked, onChanged: onChanged, enabled: onChanged != null, raw: raw);
    }
    final enabled = onChanged != null;
    return Interactive(
      onTap: enabled ? () => onChanged!(!checked) : null,
      builder: (context, s) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          CheckBox(checked: checked, onChanged: onChanged, visualState: s),
          SizedBox(width: m.spaceCheckGap),
          Flexible(
            child: Label(label, style: t.body, color: enabled ? c.text : c.textDisabled, ellipsis: true, raw: raw),
          ),
        ],
      ),
    );
  }
}

class _OldSegmentPainter extends CustomPainter {
  const _OldSegmentPainter(this.look, this.labels, this.at, this.focused, this.trough, this.dark, this.light, this.window, this.gold, this.dim);
  final String look;
  final List<String> labels;
  final int at;
  final int focused;
  final Color trough, dark, light, window, gold, dim;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false;
    void fill(Color col, double x, double y, double w, double h) => canvas.drawRect(Rect.fromLTWH(x, y, w, h), p..color = col);
    void bevel(Rect r, {required bool raised}) {
      final tl = raised ? light : dark, br = raised ? dark : light;
      fill(tl, r.left, r.top, r.width - 1, 1);
      fill(tl, r.left, r.top, 1, r.height - 1);
      fill(br, r.left, r.bottom - 1, r.width, 1);
      fill(br, r.right - 1, r.top, 1, r.height);
    }

    final b = Offset.zero & size;
    fill(trough, 0, 0, size.width, size.height);
    bevel(b, raised: false);
    final w = (size.width / (labels.isEmpty ? 1 : labels.length)).floorToDouble();
    for (var i = 0; i < labels.length; i++) {
      final r = Rect.fromLTWH(i * w + 2, 2, w - 4, size.height - 4);
      if (i == at) {
        fill(window, r.left, r.top, r.width, r.height);
        bevel(r, raised: true);
      }
      if (i == focused) {
        final fr = r.deflate(2);
        for (var x = fr.left; x < fr.right; x += 2) {
          fill(light, x, fr.top, 1, 1);
          fill(light, x, fr.bottom - 1, 1, 1);
        }
        for (var y = fr.top + 2; y < fr.bottom - 1; y += 2) {
          fill(light, fr.left, y, 1, 1);
          fill(light, fr.right - 1, y, 1, 1);
        }
      }
      final tw = PxPaint.width(look, labels[i]);
      PxPaint.text(canvas, look, labels[i], i == at ? gold : dim, (r.left + (r.width - tw) / 2).floorToDouble(), r.top + 14);
    }
  }

  @override
  bool shouldRepaint(_OldSegmentPainter old) =>
      old.at != at ||
      old.focused != focused ||
      old.labels.join('|') != labels.join('|') ||
      old.look != look ||
      old.trough != trough ||
      old.dark != dark ||
      old.light != light ||
      old.window != window ||
      old.gold != gold ||
      old.dim != dim;
}

/// A section title of a page: reHLSW bold secondary; the Original looks the old title, size 13 gold in capitals (as the Interface page).
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit;
    if (kit != null && kit.pixelArt) {
      final look = kit.classic;
      final s = tr(text).toUpperCase();
      final gold = c.role('accent/gold') ?? c.accent;
      return SizedBox(
        width: PxPaint.width(look, s, raw: true) + 1,
        height: 16,
        child: PixelSnap(
          loose: false,
          child: CustomPaint(painter: _HeadingPainter(look, s, gold)),
        ),
      );
    }
    return Label(text, style: t.bodyBold, color: c.textSecondary);
  }
}

class _HeadingPainter extends CustomPainter {
  const _HeadingPainter(this.look, this.text, this.color);
  final String look;
  final String text;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => PxPaint.text(canvas, look, text, color, 0, 12, raw: true);

  @override
  bool shouldRepaint(_HeadingPainter old) => old.text != text || old.color != color || old.look != look;
}

/// Pill switch (28 x 16) with optional right-side label (design kit switch).
class ToggleSwitch extends StatelessWidget {
  const ToggleSwitch({super.key, required this.value, this.onChanged, this.label});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;

  Widget _track(BuildContext context, Pointer s) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final w = m.px(28), h = m.px(16), knob = m.px(12);
    final enabled = onChanged != null;
    final effective = enabled ? s : Pointer.rest;
    // Keep clear neutral monochrome contrast between ON and OFF states in both Dark and Bright themes.
    final bg = value
        ? (c.isDark
              ? switch (effective) {
                  Pointer.rest => c.checkOn,
                  Pointer.hover => c.checkHover,
                  Pointer.pressed => c.switchPressedOn,
                }
              : switch (effective) {
                  Pointer.rest => c.switchOn,
                  Pointer.hover => c.checkHover,
                  Pointer.pressed => c.switchPressedOn,
                })
        : (c.isDark
              ? switch (effective) {
                  Pointer.rest => c.input,
                  Pointer.hover => c.hover,
                  Pointer.pressed => c.selection,
                }
              : switch (effective) {
                  Pointer.rest => c.switchOff,
                  Pointer.hover => c.switchHoverOff,
                  Pointer.pressed => c.switchPressedOff,
                });
    final knobColor = value
        ? c.knobOn
        : (c.isDark ? Color.lerp(c.textDisabled, c.textMuted, 0.35)! : c.knobOff);
    final pill = Container(
      width: w,
      height: h,
      padding: EdgeInsets.all(m.px(2)),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(h / 2),
        border: value ? null : Border.all(color: c.separator),
      ),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        width: knob,
        height: knob,
        decoration: BoxDecoration(color: knobColor, shape: BoxShape.circle),
      ),
    );
    return enabled ? pill : Opacity(opacity: RehlswSize.opacityDisabled, child: pill);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit;
    // 2003 Original had no switch: the old check box with its label (13 S97b)
    if (kit != null && kit.pixelArt && label != null) {
      return CheckLabel(label!, checked: value, onChanged: onChanged);
    }
    final enabled = onChanged != null;
    if (label == null) {
      return Interactive(
        onTap: enabled ? () => onChanged!(!value) : null,
        builder: _track,
      );
    }
    return Interactive(
      onTap: enabled ? () => onChanged!(!value) : null,
      builder: (context, s) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _track(context, s),
          SizedBox(width: m.px(8)),
          Flexible(
            child: Label(label!, style: t.body, color: enabled ? c.text : c.textDisabled, ellipsis: true),
          ),
        ],
      ),
    );
  }
}

/// Circular radio button (14 px) with optional status dot and label (design kit radio).
class RadioOption extends StatelessWidget {
  const RadioOption({super.key, required this.selected, required this.label, this.dotColor, this.onTap});

  final bool selected;
  final String label;
  final Color? dotColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final sz = m.px(14);
    final kit = c.kit;
    final ks = kit?.sizeOf('Radio');
    final enabled = onTap != null;
    final body = Interactive(
      onTap: onTap,
      builder: (context, s) {
        final focused = Interactive.focusedOf(context);
        return Container(
          foregroundDecoration: focused
              ? BoxDecoration(
                  border: Border.all(color: c.inputBorderFocus),
                  borderRadius: BorderRadius.circular(m.px(3)),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (kit != null && ks != null)
                KitBox(
                  set: 'Radio',
                  pick:
                      kit.pick('Radio', <String, String>{'Checked': selected ? 'Yes' : 'No', 'State': enabled ? _state(s) : 'Rest'}) ??
                      kit.pick('Radio', <String, String>{'Checked': selected ? 'Yes' : 'No', 'State': 'Rest'})!,
                  width: ks.width,
                  height: ks.height,
                )
              else
                Container(
                  width: sz,
                  height: sz,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? c.checkOn : null,
                    border: selected ? null : Border.all(color: s == Pointer.rest ? c.textMuted : c.text),
                  ),
                  alignment: Alignment.center,
                  child: selected
                      ? Container(
                          width: m.px(5),
                          height: m.px(5),
                          decoration: BoxDecoration(color: c.checkMark, shape: BoxShape.circle),
                        )
                      : null,
                ),
              SizedBox(width: m.px(6)),
              if (dotColor != null) ...<Widget>[StatusDot(dotColor!), SizedBox(width: m.px(5))],
              Flexible(
                child: Label(
                  label,
                  style: t.body,
                  color: !enabled ? c.textDisabled : (selected || s != Pointer.rest ? c.text : c.textSecondary),
                  ellipsis: true,
                ),
              ),
            ],
          ),
        );
      },
    );
    return enabled ? body : Opacity(opacity: RehlswSize.opacityDisabled, child: body);
  }
}

/// Equal-width pill segmented control (design settings Size).
class SegmentedBar<T> extends StatelessWidget {
  const SegmentedBar({super.key, required this.items, required this.selected, required this.onChanged});

  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onChanged;

  /// The Original looks: the old bar, 24 high, sunken in the dark colour; the chosen part raised in the window colour
  /// with its text gold, the others dim, centred on the baseline 16 (13 S97b, S98c).
  Widget _old(BuildContext context, String look) {
    final c = RehlswTheme.of(context);
    final light = c.role('frame/light') ?? c.etchLight;
    final dark = c.role('frame/dark') ?? c.etchDark;
    final window = c.content;
    final gold = c.role('accent/gold') ?? c.accent;
    final dim = c.textSecondary;
    final at = items.indexWhere((e) => e.$1 == selected);
    final trough = (c.borderStyle != null && !c.isBevel3d) ? c.list : dark;
    var focused = -1;
    return StatefulBuilder(
      builder: (context, setFocus) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final part = w / (items.isEmpty ? 1 : items.length);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final i = (d.localPosition.dx / part).floor();
              if (i >= 0 && i < items.length && i != at) {
                onChanged(items[i].$1);
              }
            },
            child: SizedBox(
              height: 24,
              child: Stack(
                children: <Widget>[
                  for (var i = 0; i < items.length; i++)
                    Positioned(
                      left: part * i,
                      width: part,
                      top: 0,
                      bottom: 0,
                      // keyboard alone (13 S56a): Tab reaches each part, Enter or Space chooses it
                      child: KeyTap(
                        onTap: i == at ? () {} : () => onChanged(items[i].$1),
                        onFocus: (f) => setFocus(() => focused = f ? i : (focused == i ? -1 : focused)),
                        child: SizedBox(key: ValueKey<String>('seg:${items[i].$2}')),
                      ),
                    ),
                  Positioned.fill(
                    child: PixelSnap(
                      loose: false,
                      child: CustomPaint(
                        painter: _OldSegmentPainter(look, <String>[for (final e in items) e.$2], at, focused, trough, dark, light, window, gold, dim),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit;
    if (kit != null && kit.pixelArt) {
      return _old(context, kit.classic);
    }
    return Container(
      height: m.px(22),
      padding: EdgeInsets.all(m.px(1.5)),
      decoration: c.themedBox(
        color: c.list,
        radius: m.radiusControl,
        borderColor: c.isWireframe1px ? c.edge : c.separator,
        raised: false,
      ),
      child: Row(
        children: <Widget>[
          for (final (val, lab) in items)
            Expanded(
              child: Interactive(
                key: ValueKey<String>('seg:$lab'),
                onTap: () => onChanged(val),
                builder: (context, s) {
                  final on = val == selected;
                  final bg = on ? c.selection : (s == Pointer.hover ? c.hover : null);
                  final fg = on ? c.onSelection : (s == Pointer.hover ? c.text : c.textSecondary);
                  final BoxDecoration itemDeco;
                  if (on && c.isBevel3d) {
                    itemDeco = BoxDecoration(color: bg, border: c.bevelBorder(raised: true));
                  } else if (on && c.isWireframe1px) {
                    itemDeco = BoxDecoration(color: bg, border: Border.all(color: c.edge));
                  } else if (c.hasSharpCorners) {
                    itemDeco = BoxDecoration(color: bg);
                  } else {
                    itemDeco = BoxDecoration(color: bg, borderRadius: BorderRadius.circular(m.px(3)));
                  }
                  return Container(
                    alignment: Alignment.center,
                    decoration: itemDeco,
                    child: Label(lab, style: on ? t.bodyBold : t.body, color: fg, ellipsis: true),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Count badge, radius 7; [critical]: the red attention badge.
class Badge extends StatelessWidget {
  const Badge(this.text, {super.key, this.selected = false, this.critical = false});

  final String text;
  final bool selected;
  final bool critical;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      height: m.heightBadge,
      // at least 18 wide, as the design's badge (one digit counts)
      constraints: BoxConstraints(minWidth: m.px(18)),
      padding: EdgeInsets.symmetric(horizontal: m.px(5)),
      decoration: BoxDecoration(
        color: critical ? c.danger : (selected ? c.accentHover : c.input),
        borderRadius: BorderRadius.circular(m.radiusBadge),
      ),
      alignment: Alignment.center,
      child: Label(text, style: t.count, color: critical ? const Color(0xFFFFFFFF) : (selected ? c.onAccent : c.textSecondary)),
    );
  }
}

/// Status dot, 8 px.
class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key});
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(RehlswSize.sizeStatusDot),
    painter: _StatusDotPainter(color),
  );
}

class _StatusDotPainter extends CustomPainter {
  const _StatusDotPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.drawCircle(
      Offset(r, size.height / 2),
      r,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_StatusDotPainter old) => old.color != color;
}

/// Capacity bar, 38 x 5: humans over bots over the track; full in caution.
class CapacityBar extends StatelessWidget {
  const CapacityBar({super.key, required this.humans, required this.bots, required this.max});

  final int humans;
  final int bots;
  final int max;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return CustomPaint(
      size: const Size(RehlswSize.sizeCapacityBar, RehlswSize.heightCapacityBar),
      painter: _CapacityBarPainter(
        humans: humans,
        bots: bots,
        max: max,
        track: c.track,
        botsColor: c.bots,
        bar: c.bar,
        caution: c.caution,
      ),
    );
  }
}

class _CapacityBarPainter extends CustomPainter {
  const _CapacityBarPainter({
    required this.humans,
    required this.bots,
    required this.max,
    required this.track,
    required this.botsColor,
    required this.bar,
    required this.caution,
  });

  final int humans;
  final int bots;
  final int max;
  final Color track;
  final Color botsColor;
  final Color bar;
  final Color caution;

  static const Radius _radius = Radius.circular(2.5);

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    final full = max > 0 && humans + bots >= max;
    double w(int n) => max <= 0 ? 0 : (width * n / max).clamp(0, width).roundToDouble();
    final paint = Paint()
      ..color = track
      ..isAntiAlias = true;
    canvas.drawRRect(RRect.fromLTRBR(0, 0, width, height, _radius), paint);
    if (bots > 0 && !full) {
      final bw = w(humans + bots);
      if (bw > 0) {
        paint.color = botsColor;
        canvas.drawRRect(RRect.fromLTRBR(0, 0, bw, height, _radius), paint);
      }
    }
    if (humans > 0 || full) {
      final hw = full ? width : w(humans);
      if (hw > 0) {
        paint.color = full ? caution : bar;
        canvas.drawRRect(RRect.fromLTRBR(0, 0, hw, height, _radius), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_CapacityBarPainter old) =>
      old.humans != humans ||
      old.bots != bots ||
      old.max != max ||
      old.track != track ||
      old.botsColor != botsColor ||
      old.bar != bar ||
      old.caution != caution;
}

/// Combo box look (radius 4, input fill, chevron right); [width] in design px.
class ComboBox extends StatelessWidget {
  const ComboBox(this.value, {super.key, required this.width, this.gameIcon, this.onTap, this.heightPx});

  /// Height in logical px (a bar's button height, design: the game popup 21 like the buttons); null: the combo height.
  final double? heightPx;

  final String value;
  final double width;
  final String? gameIcon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final kit = c.kit;
    final enabled = onTap != null;
    if (kit != null && kit['Combo'] != null) {
      final Widget w = Interactive(
        onTap: onTap,
        builder: (context, s) {
          final pick = kit.pick('Combo', <String, String>{
            'Content': gameIcon != null ? 'Icon' : 'Text',
            'State': _state(s),
          })!;
          final text = pick.text(c, 'Value') ?? pick.text(c, 'Label');
          final style = text == null ? t.body : kitTextStyle(context, text, t.body);
          final arrow = pick.root.find('Chevron')?.w ?? 18;
          return KitBox(
            set: 'Combo',
            pick: pick,
            width: m.px(width),
            height: heightPx ?? (kit.sizeOf('Combo')?.height ?? m.heightCombo),
            child: Row(
              children: <Widget>[
                // 2003: the icon 4 px in (old app)
                SizedBox(width: gameIcon != null ? (kit.classic == '2003' ? 4 : m.px(3)) : m.px(6)),
                if (gameIcon != null) ...<Widget>[
                  GameIcon(gameIcon!),
                  SizedBox(width: m.px(4)),
                ],
                Expanded(
                  // 2003: the value sits 1 px below the middle (old app)
                  child: Transform.translate(
                    offset: Offset(0, kit.classic == '2003' ? 1 : 0),
                    child: Label(value, style: style, color: enabled ? (style.color ?? c.text) : c.textDisabled),
                  ),
                ),
                SizedBox(width: arrow + 2),
              ],
            ),
          );
        },
      );
      return enabled ? w : Opacity(opacity: RehlswSize.opacityDisabled, child: w);
    }
    final Widget w = Interactive(
      onTap: onTap,
      builder: (context, s) => Container(
        width: m.px(width),
        height: heightPx ?? m.heightCombo,
        decoration: c.themedBox(
          color: c.input,
          radius: m.radiusCombo,
          borderColor: s == Pointer.rest ? c.inputBorder : c.inputBorderHover,
          raised: false,
        ),
        child: Row(
          children: <Widget>[
            SizedBox(width: gameIcon != null ? m.px(3) : m.px(6)),
            if (gameIcon != null) ...<Widget>[GameIcon(gameIcon!), SizedBox(width: m.px(4))],
            Expanded(
              child: Label(value, style: t.body, color: enabled ? c.text : c.textDisabled),
            ),
            SizedBox(
              width: 12,
              height: 12,
              child: FittedBox(child: SkinIcon(RehlswIcon.chevronDown, color: enabled ? c.textSecondary : c.textDisabled)),
            ),
            SizedBox(width: m.px(6)),
          ],
        ),
      ),
    );
    return enabled ? w : Opacity(opacity: RehlswSize.opacityDisabled, child: w);
  }
}

/// Text field look (radius 4, input fill); [width] in design px.
class FieldBox extends StatelessWidget {
  const FieldBox(this.placeholder, {super.key, required this.width});

  final String placeholder;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final pick = c.kit?.pick('Field', const <String, String>{'State': 'Rest'});
    if (pick != null) {
      final text = pick.text(c, 'Value');
      final style = text == null ? t.body : kitTextStyle(context, text, t.body);
      return KitBox(
        set: 'Field',
        pick: pick,
        width: m.px(width),
        height: m.heightField,
        padding: EdgeInsets.symmetric(horizontal: m.spaceFieldPad),
        alignment: Alignment.centerLeft,
        child: Label(placeholder, style: style, color: c.textMuted),
      );
    }
    return Container(
      width: m.px(width),
      height: m.heightField,
      padding: EdgeInsets.symmetric(horizontal: m.spaceFieldPad),
      decoration: c.themedBox(
        color: c.input,
        radius: m.radiusField,
        borderColor: c.inputBorder,
        raised: false,
      ),
      alignment: Alignment.centerLeft,
      child: Label(placeholder, style: t.body, color: c.textMuted),
    );
  }
}

/// Drag handle of a splitter: resize cursor, reports the drag delta along [axis].
class SplitHandle extends StatelessWidget {
  const SplitHandle({super.key, required this.axis, required this.onDrag, this.onEnd, this.child});

  final Axis axis;
  final ValueChanged<double> onDrag;
  final VoidCallback? onEnd;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final h = axis == Axis.horizontal;
    return MouseRegion(
      cursor: h ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: h ? (d) => onDrag(d.delta.dx) : null,
        onHorizontalDragEnd: h ? (_) => onEnd?.call() : null,
        onVerticalDragUpdate: h ? null : (d) => onDrag(d.delta.dy),
        onVerticalDragEnd: h ? null : (_) => onEnd?.call(),
        child: child ?? const SizedBox.expand(),
      ),
    );
  }
}

/// A row that keeps its natural width and is clipped at the edge when there is less room (never squeezed).
class ClipRow extends StatelessWidget {
  const ClipRow({super.key, required this.children, this.crossAxisAlignment = CrossAxisAlignment.center});

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: crossAxisAlignment, children: children),
    ),
  );
}

/// A row of named buttons that takes its short form where the names do not fit (13 S34a: never a cut name). Only one
/// form is in the tree: the wide one reports its natural width, and a room under it builds [narrow] until the room
/// reaches that width again.
class FitFirst extends StatefulWidget {
  const FitFirst({super.key, required this.wide, required this.narrow});

  final Widget wide;
  final Widget narrow;

  @override
  State<FitFirst> createState() => _FitFirstState();
}

class _FitFirstState extends State<FitFirst> {
  double? _wide;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // another text step or skin: the names measure again
    _wide = null;
  }

  void _measured(double w, double room) {
    if (w == _wide) {
      return;
    }
    _wide = w;
    if (w > room) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {});
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    RehlswTheme.metricsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth;
        if (_wide != null && _wide! > room) {
          return _NaturalWidth(onWidth: (_) {}, child: widget.narrow);
        }
        return _NaturalWidth(onWidth: (w) => _measured(w, room), child: widget.wide);
      },
    );
  }
}

/// Lays [child] out at its natural width (unbounded) and reports it; its own size and paint stay within the given width.
class _NaturalWidth extends SingleChildRenderObjectWidget {
  const _NaturalWidth({required this.onWidth, super.child});

  final void Function(double width) onWidth;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNaturalWidth(onWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderNaturalWidth renderObject) => renderObject.onWidth = onWidth;
}

class _RenderNaturalWidth extends RenderProxyBox {
  _RenderNaturalWidth(this.onWidth);

  void Function(double width) onWidth;

  @override
  void performLayout() {
    final c = child!;
    c.layout(BoxConstraints(maxHeight: constraints.maxHeight), parentUsesSize: true);
    onWidth(c.size.width);
    size = constraints.constrain(c.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushClipRect(needsCompositing, offset, Offset.zero & size, (pc, o) => pc.paintChild(child!, o));
  }
}

/// The kit state of a pointer state (13 S88).
String _state(Pointer s) => switch (s) {
  Pointer.rest => 'Rest',
  Pointer.hover => 'Hover',
  Pointer.pressed => 'Pressed',
};

/// The theme of a dialog or panel put into a window's overlay: the theme of the place that opened it ([from]) as it is
/// now, so an open dialog follows a skin or theme change as its window does (13 S28a). When that place is gone (another
/// skin builds the window anew) the theme above the overlay counts; without one, the theme the dialog had.
/// [listExtra], [smooth]: false leaves the list text step or the smooth windows switch out.
class OpenerTheme extends StatefulWidget {
  const OpenerTheme({super.key, required this.from, required this.child, this.listExtra = true, this.smooth = false});

  final BuildContext from;
  final Widget child;
  final bool listExtra;
  final bool smooth;

  @override
  State<OpenerTheme> createState() => _OpenerThemeState();
}

class _OpenerThemeState extends State<OpenerTheme> {
  RehlswTheme? _used;
  bool _lookAgain = false;

  RehlswTheme? _ofOpener() {
    final from = widget.from;
    if (!from.mounted) {
      return null;
    }
    try {
      return from.getInheritedWidgetOfExactType<RehlswTheme>();
    } on FlutterError {
      // the place leaves the tree in this frame
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // the theme above the overlay: its change builds this again
    final above = RehlswTheme.maybeOf(context);
    final t = _ofOpener() ?? above ?? _used;
    _used = t;
    if (t == null) {
      return widget.child;
    }
    // a theme set between the window and the opener is updated later in this frame than the overlay: look again after it
    if (!_lookAgain) {
      _lookAgain = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _lookAgain = false;
        final now = mounted ? _ofOpener() : null;
        final used = _used;
        if (now != null && used != null && now.updateShouldNotify(used)) {
          setState(() {});
        }
      });
    }
    return RehlswTheme(
      colors: t.colors,
      metrics: t.metrics,
      listExtra: widget.listExtra ? t.listExtra : 0,
      smoothWindows: widget.smooth && t.smoothWindows,
      text: widget.listExtra
          ? t.text
          : RehlswTextStyles(
              t.metrics,
              listExtra: 0,
              fontFamily: t.text.body.fontFamily,
            ),
      child: widget.child,
    );
  }
}

/// A panel put into a window's overlay, inside [OpenerTheme] (13 S28a, S28b): built with the theme as it is now, the
/// theme's text style around it, the keyboard its own while it is open ([ModalKeys]) and Escape for [onEscape].
class ThemedModal extends StatelessWidget {
  const ThemedModal({super.key, required this.onEscape, required this.builder, this.defaults = false});

  final VoidCallback onEscape;
  final Widget Function(BuildContext context, RehlswColors theme, RehlswMetrics metrics) builder;

  /// A dialog (Game Options): Enter presses its default button ([ModalKeys.defaults]); false for a window laid over
  /// another (Games, Server info without a runner).
  final bool defaults;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return DefaultTextStyle(
      style: RehlswTheme.textOf(context).body.copyWith(color: c.text),
      child: ModalKeys(
        defaults: defaults,
        onKey: (k) {
          if (k is KeyDownEvent && k.logicalKey == LogicalKeyboardKey.escape) {
            onEscape();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: builder(context, c, RehlswTheme.metricsOf(context)),
      ),
    );
  }
}

/// The Escape key as a close by the system hands it to a dialog (13 S52m).
const KeyDownEvent _systemEscape = KeyDownEvent(physicalKey: PhysicalKeyboardKey.escape, logicalKey: LogicalKeyboardKey.escape, timeStamp: Duration.zero);

/// 13 S52m: the open dialogs of each view, the newest last: a close of a dialog window by the system (Alt+F4, the
/// taskbar) is the Escape of its newest dialog.
class DialogEscapes {
  DialogEscapes._();

  static final Map<int, List<_ModalKeysState>> _open = <int, List<_ModalKeysState>>{};

  /// The newest dialog of view [view] takes Escape; false: none is open there (or it ignores Escape).
  static bool escape(int view) {
    final l = _open[view];
    if (l == null || l.isEmpty) {
      return false;
    }
    return l.last.widget.onKey(_systemEscape) != KeyEventResult.ignored;
  }

  /// A dialog is open in view [view].
  static bool anyOpen(int view) => _open[view]?.isNotEmpty ?? false;

  /// The dialogs open in view [view] (tests).
  @visibleForTesting
  static int countOf(int view) => _open[view]?.length ?? 0;

  static void _add(int view, _ModalKeysState s) => (_open[view] ??= <_ModalKeysState>[]).add(s);

  static void _remove(int view, _ModalKeysState s) {
    final l = _open[view];
    l?.remove(s);
    if (l != null && l.isEmpty) {
      _open.remove(view);
    }
  }
}

/// A dialog or panel over the window takes the keyboard while it is open: its own focus scope, so its autofocus works
/// whatever had the focus under it (a row of the list), keys never reach the window under it, and the focus goes back
/// when it closes; Tab stays inside it (13 S56a). [onKey] sees every key first (Escape, Enter). It takes a close of its
/// window by the system as Escape (13 S52m) and, with [defaults], Enter for its default button ([DefaultButton],
/// 13 S56e) while the focus is on none of its controls.
class ModalKeys extends StatefulWidget {
  const ModalKeys({super.key, required this.onKey, required this.child, this.scope, this.defaults = true});

  final KeyEventResult Function(KeyEvent e) onKey;
  final Widget child;

  /// The dialog's own focus scope, focused itself when it opens (no focus of its own inside); null: one made here.
  final FocusScopeNode? scope;

  final bool defaults;

  @override
  State<ModalKeys> createState() => _ModalKeysState();
}

class _ModalKeysState extends State<ModalKeys> {
  final FocusNode _own = FocusNode(debugLabel: 'dialog keys');
  final List<_DefaultButtonState> _defaults = <_DefaultButtonState>[];
  int? _view;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = View.maybeOf(context)?.viewId;
    if (v != _view) {
      if (_view != null) {
        DialogEscapes._remove(_view!, this);
      }
      _view = v;
      if (v != null) {
        DialogEscapes._add(v, this);
      }
    }
  }

  @override
  void dispose() {
    if (_view != null) {
      DialogEscapes._remove(_view!, this);
    }
    _own.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    final r = widget.onKey(e);
    if (r != KeyEventResult.ignored || !widget.defaults || e is! KeyDownEvent) {
      return r;
    }
    final k = e.logicalKey;
    if (k != LogicalKeyboardKey.enter && k != LogicalKeyboardKey.numpadEnter) {
      return r;
    }
    // 13 S56e: only while no control of the dialog has the focus (a button, a box or a field does its own)
    final p = FocusManager.instance.primaryFocus;
    if (!identical(p, _own) && !(widget.scope != null && identical(p, widget.scope))) {
      return r;
    }
    final tap = _defaults.isEmpty ? null : _defaults.last.widget.onTap;
    if (tap == null) {
      return r;
    }
    tap();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => _DefaultScope(
    state: this,
    child: widget.scope != null
        ? FocusScope(node: widget.scope, autofocus: true, onKeyEvent: _key, child: widget.child)
        : FocusScope(
            onKeyEvent: _key,
            child: Focus(focusNode: _own, autofocus: true, child: widget.child),
          ),
  );
}

class _DefaultScope extends InheritedWidget {
  const _DefaultScope({required this.state, required super.child});

  final _ModalKeysState state;

  @override
  bool updateShouldNotify(_DefaultScope oldWidget) => !identical(state, oldWidget.state);
}

/// 13 S56e: the default button of the dialog around it ([ModalKeys]): Enter presses it while the focus is on no
/// control. Nothing outside a dialog.
class DefaultButton extends StatefulWidget {
  const DefaultButton({super.key, required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  State<DefaultButton> createState() => _DefaultButtonState();
}

class _DefaultButtonState extends State<DefaultButton> {
  _ModalKeysState? _in;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = context.getInheritedWidgetOfExactType<_DefaultScope>()?.state;
    if (!identical(s, _in)) {
      _in?._defaults.remove(this);
      _in = s;
      s?._defaults.add(this);
    }
  }

  @override
  void dispose() {
    _in?._defaults.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
