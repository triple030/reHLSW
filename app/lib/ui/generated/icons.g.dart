// GENERATED from design token exports. Do not edit.
import 'dart:ui';

/// 16 px line icons of the reHLSW skin.
enum RehlswIcon {
  sidebar,
  refresh,
  refreshEven,
  refreshAll,
  stop,
  info,
  add,
  search,
  lock,
  star,
  starOutline,
  clock,
  chevronDown,
  chevronUp,
  check,
  list,
  globe,
  games,
  settings,
  server,
  connectOdd,
  connect,
}

/// One drawn part of an icon: stroked (1 px at 16 px) or filled.
class IconPart {
  const IconPart(this.path, {required this.fill});
  final Path path;
  final bool fill;
}

final Map<RehlswIcon, List<IconPart>> _cache = <RehlswIcon, List<IconPart>>{};

/// Parts of an icon on its 16 x 16 grid.
List<IconPart> iconParts(RehlswIcon icon) => _cache.putIfAbsent(
  icon,
  () => switch (icon) {
    RehlswIcon.sidebar => <IconPart>[
      IconPart(
        Path()
          ..moveTo(3.5, 2.5)
          ..lineTo(12.5, 2.5)
          ..arcToPoint(Offset(13.5, 3.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(13.5, 12.5)
          ..arcToPoint(Offset(12.5, 13.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(3.5, 13.5)
          ..arcToPoint(Offset(2.5, 12.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(2.5, 3.5)
          ..arcToPoint(Offset(3.5, 2.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(6.5, 2.5)
          ..lineTo(6.5, 13.5),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(4, 5.5)
          ..lineTo(5, 5.5)
          ..moveTo(4, 7.5)
          ..lineTo(5, 7.5),
        fill: false,
      ),
    ],
    RehlswIcon.refresh => <IconPart>[
      IconPart(
        Path()
          ..moveTo(13.5, 8)
          ..arcToPoint(Offset(12.1, 4.35), radius: Radius.elliptical(5.5, 5.5), rotation: 0, largeArc: true, clockwise: true),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(12.5, 1.5)
          ..lineTo(12.5, 4.5)
          ..lineTo(9.5, 4.5),
        fill: false,
      ),
    ],
    RehlswIcon.refreshEven => <IconPart>[
      IconPart(
        Path()
          ..moveTo(13.5, 8)
          ..arcToPoint(Offset(12.1, 4.35), radius: Radius.elliptical(5.5, 5.5), rotation: 0, largeArc: true, clockwise: true),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(12.5, 2.5)
          ..lineTo(12.5, 4.5)
          ..lineTo(10.5, 4.5),
        fill: false,
      ),
    ],
    RehlswIcon.refreshAll => <IconPart>[
      IconPart(
        Path()
          ..moveTo(13.5, 8)
          ..arcToPoint(Offset(12.1, 4.35), radius: Radius.elliptical(5.5, 5.5), rotation: 0, largeArc: true, clockwise: true),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(12.5, 2.5)
          ..lineTo(12.5, 4.5)
          ..lineTo(10.5, 4.5),
        fill: false,
      ),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 8), radius: 1.25)), fill: true),
    ],
    RehlswIcon.stop => <IconPart>[
      IconPart(
        Path()
          ..moveTo(4.5, 3.5)
          ..lineTo(11.5, 3.5)
          ..arcToPoint(const Offset(12.5, 4.5), radius: const Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(12.5, 11.5)
          ..arcToPoint(const Offset(11.5, 12.5), radius: const Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(4.5, 12.5)
          ..arcToPoint(const Offset(3.5, 11.5), radius: const Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(3.5, 4.5)
          ..arcToPoint(const Offset(4.5, 3.5), radius: const Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
    ],
    RehlswIcon.info => <IconPart>[
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 8), radius: 5.5)), fill: false),
      IconPart(
        Path()
          ..moveTo(8, 7.5)
          ..lineTo(8, 11.25),
        fill: false,
      ),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 5.2), radius: 0.8)), fill: true),
    ],
    RehlswIcon.add => <IconPart>[
      IconPart(
        Path()
          ..moveTo(8, 2.5)
          ..lineTo(8, 13.5)
          ..moveTo(2.5, 8)
          ..lineTo(13.5, 8),
        fill: false,
      ),
    ],
    RehlswIcon.search => <IconPart>[
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(6.5, 6.5), radius: 4.5)), fill: false),
      IconPart(
        Path()
          ..moveTo(9.8, 9.8)
          ..lineTo(13.5, 13.5),
        fill: false,
      ),
    ],
    RehlswIcon.lock => <IconPart>[
      IconPart(
        Path()
          ..moveTo(4.5, 7.5)
          ..lineTo(11.5, 7.5)
          ..arcToPoint(Offset(12.5, 8.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(12.5, 12.5)
          ..arcToPoint(Offset(11.5, 13.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(4.5, 13.5)
          ..arcToPoint(Offset(3.5, 12.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(3.5, 8.5)
          ..arcToPoint(Offset(4.5, 7.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(5.5, 7.5)
          ..lineTo(5.5, 5.5)
          ..arcToPoint(Offset(10.5, 5.5), radius: Radius.elliptical(2.5, 2.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(10.5, 7.5),
        fill: false,
      ),
    ],
    RehlswIcon.star => <IconPart>[
      IconPart(
        Path()
          ..moveTo(8, 1.8)
          ..lineTo(9.85, 5.6)
          ..lineTo(14, 6.2)
          ..lineTo(11, 9.1)
          ..lineTo(11.7, 13.2)
          ..lineTo(8, 11.25)
          ..lineTo(4.3, 13.2)
          ..lineTo(5, 9.1)
          ..lineTo(2, 6.2)
          ..lineTo(6.15, 5.6)
          ..close(),
        fill: true,
      ),
    ],
    RehlswIcon.starOutline => <IconPart>[
      IconPart(
        Path()
          ..moveTo(8, 1.8)
          ..lineTo(9.85, 5.6)
          ..lineTo(14, 6.2)
          ..lineTo(11, 9.1)
          ..lineTo(11.7, 13.2)
          ..lineTo(8, 11.25)
          ..lineTo(4.3, 13.2)
          ..lineTo(5, 9.1)
          ..lineTo(2, 6.2)
          ..lineTo(6.15, 5.6)
          ..close(),
        fill: false,
      ),
    ],
    RehlswIcon.clock => <IconPart>[
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 8), radius: 5.75)), fill: false),
      IconPart(
        Path()
          ..moveTo(8, 4.75)
          ..lineTo(8, 8)
          ..lineTo(10.25, 9.25),
        fill: false,
      ),
    ],
    RehlswIcon.chevronDown => <IconPart>[
      IconPart(
        Path()
          ..moveTo(4.5, 6.25)
          ..lineTo(8, 9.75)
          ..lineTo(11.5, 6.25),
        fill: false,
      ),
    ],
    RehlswIcon.chevronUp => <IconPart>[
      IconPart(
        Path()
          ..moveTo(4.5, 9.75)
          ..lineTo(8, 6.25)
          ..lineTo(11.5, 9.75),
        fill: false,
      ),
    ],
    RehlswIcon.check => <IconPart>[
      IconPart(
        Path()
          ..moveTo(3.5, 8.5)
          ..lineTo(6.5, 11.5)
          ..lineTo(12.5, 4.5),
        fill: false,
      ),
    ],
    RehlswIcon.list => <IconPart>[
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(3.5, 4.5), radius: 0.9)), fill: true),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(3.5, 8), radius: 0.9)), fill: true),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(3.5, 11.5), radius: 0.9)), fill: true),
      IconPart(
        Path()
          ..moveTo(6.5, 4.5)
          ..lineTo(13.5, 4.5)
          ..moveTo(6.5, 8)
          ..lineTo(13.5, 8)
          ..moveTo(6.5, 11.5)
          ..lineTo(13.5, 11.5),
        fill: false,
      ),
    ],
    RehlswIcon.globe => <IconPart>[
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 8), radius: 5.75)), fill: false),
      IconPart(
        Path()
          ..moveTo(8, 2.25)
          ..arcToPoint(Offset(8, 13.75), radius: Radius.elliptical(2.6, 5.75), rotation: 0, largeArc: false, clockwise: true)
          ..arcToPoint(Offset(8, 2.25), radius: Radius.elliptical(2.6, 5.75), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(2.25, 8)
          ..lineTo(13.75, 8),
        fill: false,
      ),
    ],
    RehlswIcon.games => <IconPart>[
      IconPart(
        Path()
          ..moveTo(2.25, 2)
          ..lineTo(5, 2)
          ..arcToPoint(Offset(5.75, 2.75), radius: Radius.elliptical(0.75, 0.75), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(5.75, 13.25)
          ..arcToPoint(Offset(5, 14), radius: Radius.elliptical(0.75, 0.75), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(2.25, 14)
          ..arcToPoint(Offset(1.5, 13.25), radius: Radius.elliptical(0.75, 0.75), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(1.5, 2.75)
          ..arcToPoint(Offset(2.25, 2), radius: Radius.elliptical(0.75, 0.75), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(2.9, 4.4)
          ..lineTo(4.4, 4.4)
          ..moveTo(2.9, 6.2)
          ..lineTo(4.4, 6.2),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(8, 3.25)
          ..lineTo(13, 3.25)
          ..arcToPoint(Offset(14, 4.25), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(14, 9)
          ..arcToPoint(Offset(13, 10), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(8, 10)
          ..arcToPoint(Offset(7, 9), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(7, 4.25)
          ..arcToPoint(Offset(8, 3.25), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(8.9, 4.65)
          ..lineTo(12.1, 4.65)
          ..arcToPoint(Offset(12.6, 5.15), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(12.6, 8.1)
          ..arcToPoint(Offset(12.1, 8.6), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(8.9, 8.6)
          ..arcToPoint(Offset(8.4, 8.1), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(8.4, 5.15)
          ..arcToPoint(Offset(8.9, 4.65), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(14, 4.6)
          ..lineTo(14.75, 5.2)
          ..lineTo(14.75, 8.3)
          ..lineTo(14, 8.9),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(9.5, 10)
          ..lineTo(9.5, 11.5)
          ..lineTo(11.5, 11.5)
          ..moveTo(8.5, 12.6)
          ..lineTo(12.5, 12.6),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(6.75, 14.5)
          ..lineTo(14.5, 14.5),
        fill: false,
      ),
    ],
    RehlswIcon.settings => <IconPart>[
      IconPart(
        Path()
          ..moveTo(5.93, 3.986)
          ..quadraticBezierTo(6.259, 3.796, 6.433, 3.26)
          ..lineTo(6.629, 2.657)
          ..quadraticBezierTo(6.804, 2.12, 7.569, 2.12)
          ..lineTo(8.431, 2.12)
          ..quadraticBezierTo(9.196, 2.12, 9.371, 2.657)
          ..lineTo(9.567, 3.26)
          ..quadraticBezierTo(9.741, 3.796, 10.07, 3.986)
          ..lineTo(10.441, 4.2)
          ..quadraticBezierTo(10.77, 4.39, 11.322, 4.273)
          ..lineTo(11.942, 4.141)
          ..quadraticBezierTo(12.494, 4.024, 12.877, 4.687)
          ..lineTo(13.307, 5.433)
          ..quadraticBezierTo(13.69, 6.096, 13.313, 6.515)
          ..lineTo(12.888, 6.987)
          ..quadraticBezierTo(12.511, 7.406, 12.511, 7.786)
          ..lineTo(12.511, 8.214)
          ..quadraticBezierTo(12.511, 8.594, 12.888, 9.013)
          ..lineTo(13.313, 9.485)
          ..quadraticBezierTo(13.69, 9.904, 13.307, 10.567)
          ..lineTo(12.877, 11.313)
          ..quadraticBezierTo(12.494, 11.976, 11.942, 11.859)
          ..lineTo(11.322, 11.727)
          ..quadraticBezierTo(10.77, 11.61, 10.441, 11.8)
          ..lineTo(10.07, 12.014)
          ..quadraticBezierTo(9.741, 12.204, 9.567, 12.74)
          ..lineTo(9.371, 13.343)
          ..quadraticBezierTo(9.196, 13.88, 8.431, 13.88)
          ..lineTo(7.569, 13.88)
          ..quadraticBezierTo(6.804, 13.88, 6.629, 13.343)
          ..lineTo(6.433, 12.74)
          ..quadraticBezierTo(6.259, 12.204, 5.93, 12.014)
          ..lineTo(5.559, 11.8)
          ..quadraticBezierTo(5.23, 11.61, 4.678, 11.727)
          ..lineTo(4.058, 11.859)
          ..quadraticBezierTo(3.506, 11.976, 3.123, 11.313)
          ..lineTo(2.693, 10.567)
          ..quadraticBezierTo(2.31, 9.904, 2.687, 9.485)
          ..lineTo(3.112, 9.013)
          ..quadraticBezierTo(3.489, 8.594, 3.489, 8.214)
          ..lineTo(3.489, 7.786)
          ..quadraticBezierTo(3.489, 7.406, 3.112, 6.987)
          ..lineTo(2.687, 6.515)
          ..quadraticBezierTo(2.31, 6.096, 2.693, 5.433)
          ..lineTo(3.123, 4.687)
          ..quadraticBezierTo(3.506, 4.024, 4.058, 4.141)
          ..lineTo(4.678, 4.273)
          ..quadraticBezierTo(5.23, 4.39, 5.559, 4.2)
          ..close(),
        fill: false,
      ),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(8, 8), radius: 2.15)), fill: false),
    ],
    RehlswIcon.server => <IconPart>[
      IconPart(
        Path()
          ..moveTo(3.5, 2.5)
          ..lineTo(12.5, 2.5)
          ..arcToPoint(Offset(13.5, 3.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(13.5, 6.5)
          ..lineTo(2.5, 6.5)
          ..lineTo(2.5, 3.5)
          ..arcToPoint(Offset(3.5, 2.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(2.5, 6.5)
          ..lineTo(13.5, 6.5)
          ..lineTo(13.5, 12.5)
          ..arcToPoint(Offset(12.5, 13.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(3.5, 13.5)
          ..arcToPoint(Offset(2.5, 12.5), radius: Radius.elliptical(1, 1), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(5, 4.5), radius: 0.7)), fill: true),
      IconPart(Path()..addOval(Rect.fromCircle(center: Offset(5, 10), radius: 0.7)), fill: true),
    ],
    RehlswIcon.connectOdd => <IconPart>[
      IconPart(
        Path()
          ..moveTo(3.5, 2)
          ..lineTo(12.5, 2)
          ..arcToPoint(Offset(14, 3.5), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(14, 12.5)
          ..arcToPoint(Offset(12.5, 14), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(3.5, 14)
          ..arcToPoint(Offset(2, 12.5), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(2, 3.5)
          ..arcToPoint(Offset(3.5, 2), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(6.5, 5.2)
          ..lineTo(11, 8)
          ..lineTo(6.5, 10.8)
          ..close(),
        fill: true,
      ),
    ],
    RehlswIcon.connect => <IconPart>[
      IconPart(
        Path()
          ..moveTo(4, 2.5)
          ..lineTo(12, 2.5)
          ..arcToPoint(Offset(13.5, 4), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(13.5, 12)
          ..arcToPoint(Offset(12, 13.5), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(4, 13.5)
          ..arcToPoint(Offset(2.5, 12), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..lineTo(2.5, 4)
          ..arcToPoint(Offset(4, 2.5), radius: Radius.elliptical(1.5, 1.5), rotation: 0, largeArc: false, clockwise: true)
          ..close(),
        fill: false,
      ),
      IconPart(
        Path()
          ..moveTo(6.5, 5.2)
          ..lineTo(11, 8)
          ..lineTo(6.5, 10.8)
          ..close(),
        fill: true,
      ),
    ],
  },
);

/// Visible ink of button glyphs in the 16 box: (top, bottom, grid); grid 0: strokes on whole pixels when the box
/// sits on a whole pixel, 0.5: on a half pixel.
const Map<RehlswIcon, (double, double, double)> iconBox = <RehlswIcon, (double, double, double)>{
  RehlswIcon.add: (2.5, 13.5, 0.5),
  RehlswIcon.settings: (1.5, 14.5, 0.5),
  RehlswIcon.connect: (2.0, 14.0, 0.0),
  RehlswIcon.connectOdd: (1.5, 14.5, 0.5),
  RehlswIcon.sidebar: (2.0, 14.0, 0.0),
  RehlswIcon.info: (2.0, 14.0, 0.0),
  RehlswIcon.refresh: (1.0, 14.0, 0.0),
  RehlswIcon.refreshEven: (2.0, 14.0, 0.0),
  RehlswIcon.refreshAll: (2.0, 14.0, 0.0),
  RehlswIcon.stop: (3.0, 13.0, 0.0),
};

/// The glyph and its box top for a button [h] px high: the icon or its -even / -odd twin whose ink sits on whole
/// pixels with equal gaps; null when none fits (centre the box as it is).
(RehlswIcon, double)? buttonGlyph(RehlswIcon icon, double h) {
  final twin = switch (icon) {
    RehlswIcon.refresh => h.round().isEven ? RehlswIcon.refreshEven : null,
    RehlswIcon.connect => h.round().isEven ? null : RehlswIcon.connectOdd,
    _ => null,
  };
  for (final c in <RehlswIcon?>[icon, twin]) {
    final b = c == null ? null : iconBox[c];
    if (b == null) {
      continue;
    }
    final y = (h - (b.$1 + b.$2)) / 2;
    if (((y - b.$3) % 1).abs() < 1e-6) {
      return (c!, y);
    }
  }
  return null;
}

/// Caption button glyphs (10 x 10, 1 px strokes).
enum CaptionGlyph { minimize, maximize, close }

Path captionGlyph(CaptionGlyph g) => switch (g) {
  CaptionGlyph.minimize =>
    Path()
      ..moveTo(0, 0.5)
      ..lineTo(10, 0.5),
  CaptionGlyph.maximize =>
    Path()
      ..moveTo(1, 0.5)
      ..lineTo(9, 0.5)
      ..arcToPoint(Offset(9.5, 1), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
      ..lineTo(9.5, 9)
      ..arcToPoint(Offset(9, 9.5), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
      ..lineTo(1, 9.5)
      ..arcToPoint(Offset(0.5, 9), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
      ..lineTo(0.5, 1)
      ..arcToPoint(Offset(1, 0.5), radius: Radius.elliptical(0.5, 0.5), rotation: 0, largeArc: false, clockwise: true)
      ..close(),
  CaptionGlyph.close =>
    Path()
      ..moveTo(0.5, 0.5)
      ..lineTo(9.5, 9.5)
      ..moveTo(9.5, 0.5)
      ..lineTo(0.5, 9.5),
};

/// Logo parts in drawing order: head (logoHead), nine (logoNine).
List<Path> logoPaths() => <Path>[
  Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(1.324, 0.822)
    ..cubicTo(0.589, 0.822, 0, 1.412, 0, 2.146)
    ..lineTo(0, 10.669)
    ..cubicTo(0, 11.399, 0.589, 11.989, 1.324, 11.989)
    ..lineTo(3.972, 11.989)
    ..lineTo(5.18, 9.599)
    ..lineTo(2.66, 7.88)
    ..cubicTo(1.991, 7.428, 1.877, 6.553, 3.039, 6.527)
    ..lineTo(6.731, 6.527)
    ..lineTo(9.609, 0.822)
    ..lineTo(1.324, 0.822)
    ..lineTo(1.324, 0.822)
    ..close()
    ..moveTo(2.17, 1.808)
    ..cubicTo(2.742, 1.808, 3.202, 2.274, 3.202, 2.846)
    ..cubicTo(3.202, 3.419, 2.742, 3.885, 2.17, 3.885)
    ..cubicTo(1.597, 3.885, 1.132, 3.419, 1.132, 2.846)
    ..cubicTo(1.132, 2.274, 1.597, 1.808, 2.17, 1.808)
    ..lineTo(2.17, 1.808)
    ..close(),
  Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(9.079, 3.978)
    ..lineTo(5.518, 11.189)
    ..lineTo(9.689, 11.189)
    ..lineTo(10.299, 9.919)
    ..lineTo(12.399, 9.919)
    ..lineTo(11.379, 12.559)
    ..lineTo(4.847, 12.559)
    ..lineTo(3.552, 15.179)
    ..lineTo(14.819, 15.179)
    ..cubicTo(15.479, 15.179, 15.999, 14.649, 15.999, 13.989)
    ..lineTo(15.999, 5.162)
    ..cubicTo(15.999, 4.507, 15.479, 3.978, 14.819, 3.978)
    ..lineTo(9.079, 3.978)
    ..lineTo(9.079, 3.978)
    ..close()
    ..moveTo(10.349, 5.442)
    ..lineTo(13.549, 5.442)
    ..lineTo(12.789, 6.97)
    ..lineTo(9.589, 6.97)
    ..lineTo(10.349, 5.442)
    ..lineTo(10.349, 5.442)
    ..close(),
];
