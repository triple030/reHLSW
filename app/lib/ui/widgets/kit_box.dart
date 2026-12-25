/// Widgets on the kit of the active skin (13 S89): a part drawn from data behind its content.
library;

import 'package:flutter/widgets.dart';

import '../../theme/kit.dart';
import '../../theme/kit_raster.dart';
import '../../theme/theme.dart';
import 'paint.dart';

export '../../theme/kit.dart';
export '../../theme/kit_raster.dart';

/// The kit of the active skin; null under reHLSW.
SkinKit? kitOf(BuildContext context) => RehlswTheme.of(context).kit;

/// The state of a list row: selected, hovered or at rest.
String listRowState({bool selected = false, bool hover = false}) => selected ? 'Selected' : (hover ? 'Hover' : 'Rest');

/// Text style of a kit label: the part's colour, size (plus the metrics' text pixels), bold and shadows over [base].
TextStyle kitTextStyle(BuildContext context, KitText k, TextStyle base) {
  final c = RehlswTheme.of(context);
  final m = RehlswTheme.metricsOf(context);
  final size = k.size + m.textSize;
  return base.copyWith(
    fontSize: size,
    height: base.height == null || base.fontSize == null ? null : base.height! * base.fontSize! / size,
    color: k.color.of(c),
    fontWeight: k.boldIn(c) ? FontWeight.w700 : FontWeight.w400,
    shadows: k.shadowsOf(c),
  );
}

/// A kit part drawn behind [child] in the box the parent gives (13 S87): [set] and [props] name it, [pick] is it.
/// Layers named in [skip] are left out (a widget draws them itself: the scroll thumb, the knob).
class KitBox extends StatelessWidget {
  const KitBox({
    super.key,
    required this.set,
    required this.pick,
    this.child,
    this.skip = const <String>{},
    this.width,
    this.height,
    this.padding,
    this.alignment,
  });

  final String set;
  final KitPick pick;
  final Widget? child;
  final Set<String> skip;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    Widget? inner = child;
    if (inner != null && padding != null) {
      inner = Padding(padding: padding!, child: inner);
    }
    if (inner != null && alignment != null) {
      inner = Align(alignment: alignment!, widthFactor: width == null ? 1 : null, heightFactor: height == null ? 1 : null, child: inner);
    }
    final c = RehlswTheme.of(context);
    final box = SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: KitPainter(pick, c, skip: skip, dpr: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1),
        child: inner,
      ),
    );
    // Original themes: every part on whole pixels, else its 1 px edges blur (13 S22c)
    return (c.kit?.pixelArt ?? false) ? PixelSnap(loose: false, child: box) : box;
  }
}

/// Paints a kit part into its whole box, from a kept picture per size (13 S89a).
class KitPainter extends CustomPainter {
  KitPainter(this.pick, this.colors, {this.skip = const <String>{}, this.dpr = 1});

  final KitPick pick;
  final RehlswColors colors;
  final Set<String> skip;

  /// Device pixels per logical pixel of the window (the picture is made at this scale).
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) => KitRaster.paint(canvas, pick, size, colors, dpr, skip: skip);

  @override
  bool shouldRepaint(KitPainter old) =>
      !identical(old.pick.variant, pick.variant) ||
      old.pick.dim != pick.dim ||
      !identical(old.colors, colors) ||
      old.dpr != dpr ||
      !_sameSkip(old.skip, skip);

  static bool _sameSkip(Set<String> a, Set<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final s in a) {
      if (!b.contains(s)) return false;
    }
    return true;
  }
}

/// Paints one layer of a part ([node]) into [rect] of the canvas, from a kept picture per size (13 S89a): thumbs, nav tiles, shelf glass.
class KitLayerPainter extends CustomPainter {
  KitLayerPainter(this.node, this.colors, this.rect, {this.dpr = 1, this.stamp});

  final KitNode node;
  final RehlswColors colors;
  final Rect Function(Size size) rect;
  final double dpr;
  final Object? stamp;

  @override
  void paint(Canvas canvas, Size size) => KitRaster.paintNode(canvas, node, rect(size), colors, dpr);

  @override
  bool shouldRepaint(KitLayerPainter old) =>
      !identical(old.node, node) || !identical(old.colors, colors) || old.dpr != dpr || (stamp == null ? true : old.stamp != stamp);
}

final Expando<RehlswColors> _onSelection = Expando<RehlswColors>('on selection');

/// [c] for text on the strong selection of a kit skin (13 S92): every text role white (`on-selection`), the red name
/// part `q3red-sel`.
RehlswColors onStrongSelection(RehlswColors c) => _onSelection[c] ??= () {
  final on = c.role('on-selection') ?? c.onAccent;
  return c.copyWith(text: on, textSecondary: on, textMuted: on, caution: on, link: on, q3red: c.role('q3red-sel') ?? on);
}();

/// The chosen row uses explicit `on-selection` ink (kit skins and TrackerScheme themes, 13 S92).
bool strongSelection(RehlswColors c) => c.kit != null || c.role('on-selection') != null;

/// A list row of a kit skin (13 S92): the ListRow part of the state (striped when [index] is given), [child] built with
/// the colours for its text (white on the strong selection); null under reHLSW (the caller draws its own row).
Widget? kitRow(
  BuildContext context, {
  required bool selected,
  bool hover = false,
  int? index,
  double? height,
  EdgeInsetsGeometry? padding,
  AlignmentGeometry? alignment,
  required Widget Function(RehlswColors c) child,
}) {
  final c = RehlswTheme.of(context);
  final kit = c.kit;
  if (kit == null) {
    return null;
  }
  final state = selected ? 'Selected' : (hover ? 'Hover' : (index != null && index.isOdd ? 'Stripe' : null));
  final pick = state == null ? null : kit.pick('ListRow', <String, String>{'State': state});
  final cc = selected ? onStrongSelection(c) : c;
  Widget body = child(cc);
  if (padding != null) {
    body = Padding(padding: padding, child: body);
  }
  if (alignment != null) {
    body = Align(alignment: alignment, child: body);
  }
  return SizedBox(
    height: height,
    child: pick == null ? body : KitBox(set: 'ListRow', pick: pick, child: body),
  );
}

/// The box of a list inside a page (Settings, dialogs, the Lists tab): a kit skin the Panel part of [kind] (List, Group
/// for a group box) with the content inside its 1 px edge (13 S87), else [decoration] as reHLSW draws it.
class ListWell extends StatelessWidget {
  const ListWell({super.key, required this.decoration, required this.child, this.width, this.height, this.padding, this.kind = 'List'});

  final String kind;

  final BoxDecoration decoration;
  final Widget child;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final pick = c.kit?.pick('Panel', <String, String>{'Kind': kind});
    if (pick == null) {
      final effectiveDeco = c.isBevel3d
          ? BoxDecoration(color: decoration.color, border: c.bevelBorder(raised: false))
          : (c.isWireframe1px ? BoxDecoration(color: decoration.color, border: Border.all(color: c.edge)) : decoration);
      return Container(width: width, height: height, padding: padding, decoration: effectiveDeco, child: child);
    }
    Widget inner = ClipRect(child: child);
    if (padding != null) {
      inner = Padding(padding: padding!, child: inner);
    }
    return KitBox(set: 'Panel', pick: pick, width: width, height: height, padding: const EdgeInsets.all(1), child: inner);
  }
}

/// A column header cell of a kit skin (the ListHeader part of the state, its label and sort arrow, 13 S87); null under
/// reHLSW (the caller draws its own). [filler]: the empty header right of the last column.
Widget? kitHeaderCell(
  BuildContext context, {
  required String label,
  required TextStyle base,
  bool sorted = false,
  bool ascending = true,
  bool hover = false,
  bool pressed = false,
  bool filler = false,
  bool right = false,
  double padLeft = 6,
  double padRight = 6,
}) {
  final c = RehlswTheme.of(context);
  final kit = c.kit;
  if (kit == null) {
    return null;
  }
  final state = filler ? 'Filler' : (sorted ? 'Sorted' : (pressed ? 'Pressed' : (hover ? 'Hover' : 'Rest')));
  final pick = kit.pick('ListHeader', <String, String>{'State': state});
  if (pick == null) {
    return null;
  }
  final text = pick.text(c, 'Label');
  final style = text == null ? base : kitTextStyle(context, text, base);
  final arrow = pick.root.find('Arrow');
  final box = KitBox(
    set: 'ListHeader',
    pick: pick,
    skip: <String>{if (!ascending) 'Arrow'},
    padding: EdgeInsets.only(left: padLeft, right: padRight + (sorted && arrow != null ? pick.root.w - arrow.x : 0)),
    alignment: right ? Alignment.centerRight : Alignment.centerLeft,
    child: filler
        ? const SizedBox()
        : PText(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: style.color ?? c.text),
          ),
  );
  if (!sorted || ascending) {
    return box;
  }
  // a descending sort: the arrow turned
  return Stack(
    children: <Widget>[
      Positioned.fill(child: box),
      Positioned(
        right: 5,
        top: 0,
        bottom: 0,
        child: Center(
          child: SizedBox(
            width: 10,
            height: 10,
            child: FittedBox(child: SkinIcon(RehlswIcon.chevronDown, color: style.color ?? c.text)),
          ),
        ),
      ),
    ],
  );
}

/// A header row of a small table drawn as one piece: a kit skin the ListHeader Rest part behind [child] (13 S87), else
/// [child] as it is.
Widget kitHeaderBand(BuildContext context, Widget child) {
  final pick = RehlswTheme.of(context).kit?.pick('ListHeader', const <String, String>{'State': 'Rest'});
  return pick == null ? child : KitBox(set: 'ListHeader', pick: pick, child: child);
}

/// The box of a multi-line text area: a kit skin the Field part, Focus while [focus] has the keyboard (13 S87, S88), else
/// [decoration] as reHLSW draws it.
class FieldWell extends StatefulWidget {
  const FieldWell({super.key, required this.focus, required this.decoration, required this.child, this.height, this.padding});

  final FocusNode focus;
  final BoxDecoration decoration;
  final Widget child;
  final double? height;
  final EdgeInsetsGeometry? padding;

  @override
  State<FieldWell> createState() => _FieldWellState();
}

class _FieldWellState extends State<FieldWell> {
  void _redraw() => setState(() {});

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_redraw);
  }

  @override
  void didUpdateWidget(FieldWell old) {
    super.didUpdateWidget(old);
    if (old.focus != widget.focus) {
      old.focus.removeListener(_redraw);
      widget.focus.addListener(_redraw);
    }
  }

  @override
  void dispose() {
    widget.focus.removeListener(_redraw);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final pick = c.kit?.pick('Field', <String, String>{'State': widget.focus.hasFocus ? 'Focus' : 'Rest'});
    if (pick == null) {
      final effectiveDeco = c.isBevel3d
          ? BoxDecoration(
              color: widget.decoration.color,
              border: widget.focus.hasFocus ? Border.all(color: c.inputBorderFocus) : c.bevelBorder(raised: false),
            )
          : (c.isWireframe1px
              ? BoxDecoration(
                  color: widget.decoration.color,
                  border: Border.all(color: widget.focus.hasFocus ? c.inputBorderFocus : c.edge),
                )
              : widget.decoration);
      return Container(height: widget.height, padding: widget.padding, decoration: effectiveDeco, child: widget.child);
    }
    return KitBox(set: 'Field', pick: pick, skip: const <String>{'caret'}, height: widget.height, padding: widget.padding, child: widget.child);
  }
}
