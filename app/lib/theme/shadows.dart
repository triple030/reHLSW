/// Shadows as on macOS (design-rules): a 1 px dark outer ring, a soft contact shadow, one wide shadow
/// falling down; dark modes add a light 1 px inner edge. A window's shadow fades out inside its shadow margins.
library;

import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'kit.dart';
import 'tokens.g.dart';

/// A top level window (tight falloff ~13 px side / ~18 px bottom, well inside shadow margins 40 28 40 56).
List<BoxShadow> windowShadows(RehlswColors c) => <BoxShadow>[
  BoxShadow(color: c.isDark ? const Color(0x58000000) : const Color(0x2B000000), offset: const Offset(0, 5), blurRadius: 12),
  BoxShadow(color: c.isDark ? const Color(0x38000000) : const Color(0x1A000000), offset: const Offset(0, 1), blurRadius: 3),
  _ring(c),
];

/// A dialog or card drawn over a window. Classic 2003 uses a flat bevel with no blurred drop shadow.
List<BoxShadow> dialogShadows(RehlswColors c) => c.kit?.classic == '2003'
    ? const <BoxShadow>[]
    : <BoxShadow>[
        BoxShadow(color: c.isDark ? const Color(0x66000000) : const Color(0x33000000), offset: const Offset(0, 6), blurRadius: 16),
        BoxShadow(color: c.isDark ? const Color(0x38000000) : const Color(0x1A000000), offset: const Offset(0, 1), blurRadius: 3),
        _ring(c),
      ];

/// A menu, pop up list or tip.
List<BoxShadow> menuShadows(RehlswColors c) => <BoxShadow>[
  BoxShadow(color: c.isDark ? const Color(0x58000000) : const Color(0x29000000), offset: const Offset(0, 4), blurRadius: 10),
  _ring(c),
];

/// The light inner edge of a dark window; uses explicit dark theme edges (e.g. TrackerScheme wireframes)
/// while keeping stock reHLSW Dark and Retro Dark identical.
Color windowInnerEdge(RehlswColors c) => c.isDark && c.edge == RehlswColors.dark.edge ? const Color(0x24FFFFFF) : c.edge;

BoxShadow _ring(RehlswColors c) => BoxShadow(color: c.isDark ? const Color(0x73000000) : const Color(0x24000000), spreadRadius: 1);

/// A kit skin's window (13 S87): the outer shadows of its Window part, capped to a tight non-banding radius (<= 16).
List<BoxShadow> kitWindowShadows(KitNode w, RehlswColors c) => <BoxShadow>[
  for (final e in w.effects)
    if (!e.inner)
      () {
        final capped = math.min(e.blur, 16.0);
        final col = e.color.of(c);
        final soft = e.blur > 0 && col.a > 0.38 ? col.withValues(alpha: 0.38) : col;
        return BoxShadow(
          color: soft,
          offset: Offset(e.dx, e.blur > 0 ? math.min(e.dy, 5.0) : e.dy),
          blurRadius: capped <= 0 ? 0 : math.max(0, (capped / 2 - 0.5) / 0.57735),
          spreadRadius: e.spread,
        );
      }(),
];

/// The corners of a kit part (design order: top left, top right, bottom right, bottom left).
BorderRadius kitRadius(KitNode n) {
  final r = n.radii;
  if (r.isEmpty) {
    return BorderRadius.zero;
  }
  if (r.length < 4) {
    return BorderRadius.circular(r.first);
  }
  return BorderRadius.only(
    topLeft: Radius.circular(r[0]),
    topRight: Radius.circular(r[1]),
    bottomRight: Radius.circular(r[2]),
    bottomLeft: Radius.circular(r[3]),
  );
}
