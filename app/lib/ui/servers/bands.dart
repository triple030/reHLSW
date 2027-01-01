import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/paint.dart';

/// Etched divider: 1 px etch-dark, then 1 px etch-light below it (or right of it).
/// Only on five lines: toolbar to list, sidebar edge, list/band and band/band splitters, band area to footer, footer to nav.
class EtchLine extends StatelessWidget {
  const EtchLine({super.key, this.axis = Axis.horizontal});

  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final h = axis == Axis.horizontal;
    final a = ColoredBox(color: c.etchDark, child: h ? const SizedBox(height: 1, width: double.infinity) : const SizedBox(width: 1, height: double.infinity));
    final b = ColoredBox(color: c.etchLight, child: h ? const SizedBox(height: 1, width: double.infinity) : const SizedBox(width: 1, height: double.infinity));
    return IgnorePointer(
      child: h
          ? Column(mainAxisSize: MainAxisSize.min, children: <Widget>[a, b])
          : Row(mainAxisSize: MainAxisSize.min, children: <Widget>[a, b]),
    );
  }
}

/// The splitter on top of a band: the etched line at y 0 and 1, a 32 x 4 grip centred on it, a 7 px drag zone.
class BandSplitter extends StatelessWidget {
  const BandSplitter({super.key, required this.onDrag, this.onEnd});

  /// Drag delta (down is positive).
  final ValueChanged<double> onDrag;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 7,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          // one clean line, no handle mark; the cursor shows the drag
          const Positioned(left: 0, right: 0, top: 0, child: EtchLine()),
          Positioned.fill(child: SplitHandle(axis: Axis.vertical, onDrag: onDrag, onEnd: onEnd)),
        ],
      ),
    );
  }
}

/// The band header toggle (Button/Subtle 20 high, chevron down, band name) at 4, 6: closes the band.
class BandToggle extends StatelessWidget {
  const BandToggle(this.label, {super.key, required this.onTap, this.open = true, this.marked = false, this.suffix});

  final String label;
  final VoidCallback onTap;

  /// The band is open (the chevron points down); false: folded, the chevron points up (13 S100q).
  final bool open;

  /// 13 S100q, 05 L2a: the word in the accent colour (the filters narrow the list).
  final bool marked;

  /// Optional untranslated suffix appended after the translated [label] (for example ` (EU)` or ` (2)`).
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final hasSuffix = suffix != null && suffix!.isNotEmpty;
    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final fg = marked ? c.accent : (s == Pointer.rest ? c.textSecondary : c.text);
        return Container(
          constraints: BoxConstraints(minHeight: m.px(22)),
          padding: EdgeInsets.only(left: m.px(10), right: m.px(12)),
          decoration: BoxDecoration(
            color: switch (s) {
              Pointer.rest => null,
              Pointer.hover => c.hover,
              Pointer.pressed => c.selection,
            },
            borderRadius: BorderRadius.circular(m.radiusButton),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SkinIcon(open ? RehlswIcon.chevronDown : RehlswIcon.chevronUp, color: fg),
              SizedBox(width: m.px(3)),
              Flexible(child: Label(hasSuffix ? '${tr(label)}$suffix' : label, raw: hasSuffix, style: t.body, color: fg, ellipsis: true)),
            ],
          ),
        );
      },
    );
  }
}

/// Column splitter of the Preview band (06 S0): no line, a 2 x 20 grip in the middle of the height (etch-light,
/// rounded); hit zone 7 px over the full height; hover: the grip in the indicator colour and the resize cursor.
class ColumnGrip extends StatefulWidget {
  const ColumnGrip({super.key, required this.onDrag, this.onEnd});

  final ValueChanged<double> onDrag;
  final VoidCallback? onEnd;

  @override
  State<ColumnGrip> createState() => _ColumnGripState();
}

class _ColumnGripState extends State<ColumnGrip> {
  bool _hover = false;
  bool _drag = false;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final hot = _hover || _drag;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _drag = true),
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _drag = false);
          widget.onEnd?.call();
        },
        child: SizedBox(
          width: 7,
          child: Center(
            child: Container(
              key: const ValueKey<String>('column-grip'),
              width: 2,
              height: 20,
              // seen only under the mouse; the wells' gap separates the panels
              decoration: BoxDecoration(color: hot ? c.indicator : const Color(0x00000000), borderRadius: BorderRadius.circular(1)),
            ),
          ),
        ),
      ),
    );
  }
}
