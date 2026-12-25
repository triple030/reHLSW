import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Two parts of a bar on one line, [second] [gap] after [first]; where [second] leaves [first] less than [firstMin]
/// (the largest text step, 13 S34) the bar takes a second line: [first] above, [second] under it. [first] is given the
/// room [second] leaves on one line (it cuts its own text), the whole width on two. Each line is [lineHeight] high,
/// its part centred in it.
class TwoLines extends MultiChildRenderObjectWidget {
  TwoLines({super.key, required Widget first, required Widget second, required this.gap, required this.lineHeight, this.lineGap = 4, this.firstMin = 120})
    : super(children: <Widget>[first, second]);

  final double gap, lineHeight, lineGap, firstMin;

  @override
  RenderTwoLines createRenderObject(BuildContext context) => RenderTwoLines(gap: gap, lineHeight: lineHeight, lineGap: lineGap, firstMin: firstMin);

  @override
  void updateRenderObject(BuildContext context, RenderTwoLines renderObject) => renderObject
    ..gap = gap
    ..lineHeight = lineHeight
    ..lineGap = lineGap
    ..firstMin = firstMin;
}

class _TwoLinesData extends ContainerBoxParentData<RenderBox> {}

class RenderTwoLines extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _TwoLinesData>, RenderBoxContainerDefaultsMixin<RenderBox, _TwoLinesData> {
  RenderTwoLines({required this._gap, required this._lineHeight, required this._lineGap, required this._firstMin});

  double _gap, _lineHeight, _lineGap, _firstMin;
  set gap(double v) => _set(_gap != v, () => _gap = v);
  set lineHeight(double v) => _set(_lineHeight != v, () => _lineHeight = v);
  set lineGap(double v) => _set(_lineGap != v, () => _lineGap = v);
  set firstMin(double v) => _set(_firstMin != v, () => _firstMin = v);

  void _set(bool changed, VoidCallback f) {
    if (changed) {
      f();
      markNeedsLayout();
    }
  }

  /// The bar stands on two lines now.
  bool twoLines = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TwoLinesData) {
      child.parentData = _TwoLinesData();
    }
  }

  @override
  void performLayout() {
    final first = firstChild!, second = childAfter(first)!;
    final w = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: w, maxHeight: _lineHeight);
    second.layout(loose, parentUsesSize: true);
    final rest = w - second.size.width - _gap;
    twoLines = rest < _firstMin;
    final a = first.parentData! as _TwoLinesData, b = second.parentData! as _TwoLinesData;
    if (!twoLines) {
      first.layout(BoxConstraints(maxWidth: math.max(0, rest), maxHeight: _lineHeight), parentUsesSize: true);
      a.offset = Offset(0, (_lineHeight - first.size.height) / 2);
      b.offset = Offset(first.size.width + _gap, (_lineHeight - second.size.height) / 2);
      size = constraints.constrain(Size(w, _lineHeight));
    } else {
      first.layout(loose, parentUsesSize: true);
      a.offset = Offset(0, (_lineHeight - first.size.height) / 2);
      b.offset = Offset(0, _lineHeight + _lineGap + (_lineHeight - second.size.height) / 2);
      size = constraints.constrain(Size(w, 2 * _lineHeight + _lineGap));
    }
  }

  @override
  double computeMinIntrinsicHeight(double width) => _lineHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => 2 * _lineHeight + _lineGap;

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// A bar of buttons: [left] at the start, [right] at the end, [middle] (a line of text) in the room between. Where the
/// left and right parts at their natural widths do not fit side by side (the largest text step, 13 S34) the bar takes
/// two lines: [left] on the first (cut at the edge if it is still wider), [middle] and [right] on the second. Never a
/// part over another.
class ButtonRows extends MultiChildRenderObjectWidget {
  ButtonRows({super.key, required Widget left, required Widget middle, required Widget right, required this.gap, required this.lineHeight, this.lineGap = 6})
    : super(children: <Widget>[left, middle, right]);

  final double gap, lineHeight, lineGap;

  @override
  RenderButtonRows createRenderObject(BuildContext context) => RenderButtonRows(gap: gap, lineHeight: lineHeight, lineGap: lineGap);

  @override
  void updateRenderObject(BuildContext context, RenderButtonRows renderObject) => renderObject
    ..gap = gap
    ..lineHeight = lineHeight
    ..lineGap = lineGap;
}

class RenderButtonRows extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _TwoLinesData>, RenderBoxContainerDefaultsMixin<RenderBox, _TwoLinesData> {
  RenderButtonRows({required this._gap, required this._lineHeight, required this._lineGap});

  double _gap, _lineHeight, _lineGap;
  set gap(double v) => _set(_gap != v, () => _gap = v);
  set lineHeight(double v) => _set(_lineHeight != v, () => _lineHeight = v);
  set lineGap(double v) => _set(_lineGap != v, () => _lineGap = v);

  void _set(bool changed, VoidCallback f) {
    if (changed) {
      f();
      markNeedsLayout();
    }
  }

  /// The bar stands on two lines now.
  bool twoLines = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TwoLinesData) {
      child.parentData = _TwoLinesData();
    }
  }

  @override
  void performLayout() {
    final left = firstChild!, middle = childAfter(left)!, right = childAfter(middle)!;
    final w = constraints.maxWidth;
    right.layout(BoxConstraints(maxWidth: w, maxHeight: _lineHeight), parentUsesSize: true);
    // the left part at its natural width first
    left.layout(BoxConstraints(maxHeight: _lineHeight), parentUsesSize: true);
    twoLines = left.size.width + _gap + right.size.width > w;
    double top(RenderBox b, double line) => line + (_lineHeight - b.size.height) / 2;
    final l = left.parentData! as _TwoLinesData, mid = middle.parentData! as _TwoLinesData, r = right.parentData! as _TwoLinesData;
    if (!twoLines) {
      final room = math.max(0.0, w - left.size.width - right.size.width - 2 * _gap);
      middle.layout(BoxConstraints(maxWidth: room, minHeight: _lineHeight, maxHeight: _lineHeight), parentUsesSize: true);
      l.offset = Offset(0, top(left, 0));
      mid.offset = Offset(left.size.width + _gap, top(middle, 0));
      r.offset = Offset(w - right.size.width, top(right, 0));
      size = constraints.constrain(Size(w, _lineHeight));
    } else {
      left.layout(BoxConstraints(maxWidth: w, maxHeight: _lineHeight), parentUsesSize: true);
      final second = _lineHeight + _lineGap;
      final room = math.max(0.0, w - right.size.width - _gap);
      middle.layout(BoxConstraints(maxWidth: room, minHeight: _lineHeight, maxHeight: _lineHeight), parentUsesSize: true);
      l.offset = Offset(0, top(left, 0));
      mid.offset = Offset(0, top(middle, second));
      r.offset = Offset(w - right.size.width, top(right, second));
      size = constraints.constrain(Size(w, 2 * _lineHeight + _lineGap));
    }
  }

  @override
  double computeMinIntrinsicHeight(double width) => _lineHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => 2 * _lineHeight + _lineGap;

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// [children] in one row at their natural widths, [spacing] apart, aligned by [alignment]; where they do not fit they
/// stand under each other at the right (13 S34). An OverflowBar whose parts are measured at their natural widths:
/// a button that fills the width it is given (a box with an alignment) is not taken for a wide one.
class WrapBar extends StatelessWidget {
  const WrapBar({super.key, required this.children, this.spacing = 8, this.runSpacing = 6, this.alignment = MainAxisAlignment.end});

  /// A bar inside another: as wide as its parts (no alignment), so the outer bar measures it by them.
  const WrapBar.inner({super.key, required this.children, this.spacing = 8, this.runSpacing = 6}) : alignment = null;

  final List<Widget> children;
  final double spacing, runSpacing;
  final MainAxisAlignment? alignment;

  @override
  Widget build(BuildContext context) => OverflowBar(
    alignment: alignment,
    spacing: spacing,
    overflowSpacing: runSpacing,
    overflowAlignment: OverflowBarAlignment.end,
    children: <Widget>[for (final c in children) c is WrapBar ? c : UnconstrainedBox(constrainedAxis: Axis.vertical, child: c)],
  );
}
