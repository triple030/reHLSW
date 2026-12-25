import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Every game icon in one decoded picture and where each one lies in it. The picture lives as long as the program: Skwasm
/// uploads it on its first use, a picture disposed before that is drawn black.
class IconAtlas {
  const IconAtlas(this.image, this.places);

  final ui.Image image;

  /// By icon name.
  final Map<String, Rect> places;
}

/// The largest side of one icon in an atlas.
const int _maxTile = 256;

/// Where each icon of the decoded `games_atlas.json` [meta] lies in a picture of [width] x [height]; a place outside the
/// picture is left out. Empty for anything that is no atlas description.
Map<String, Rect> atlasPlaces(Object? meta, int width, int height) {
  if (meta is! Map) {
    return const <String, Rect>{};
  }
  final w = meta['tileWidth'], h = meta['tileHeight'], columns = meta['columns'], icons = meta['icons'];
  if (w is! int || h is! int || columns is! int || w <= 0 || h <= 0 || w > _maxTile || h > _maxTile || columns <= 0 || icons is! Map) {
    return const <String, Rect>{};
  }
  final out = <String, Rect>{};
  for (final e in icons.entries) {
    final name = e.key, i = e.value;
    if (name is! String || i is! int || i < 0) {
      continue;
    }
    final place = Rect.fromLTWH((i % columns * w).toDouble(), (i ~/ columns * h).toDouble(), w.toDouble(), h.toDouble());
    if (place.right <= width && place.bottom <= height) {
      out[name] = place;
    }
  }
  return Map<String, Rect>.unmodifiable(out);
}

/// One icon drawn straight out of its atlas at [size].
class AtlasIcon extends StatelessWidget {
  const AtlasIcon({super.key, required this.atlas, required this.place, required this.size, this.opacity = 1.0});

  final ui.Image atlas;
  final Rect place;
  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: AtlasIconPainter(atlas: atlas, place: place, opacity: opacity));
}

class AtlasIconPainter extends CustomPainter {
  const AtlasIconPainter({required this.atlas, required this.place, required this.opacity});

  final ui.Image atlas;
  final Rect place;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
    atlas,
    place,
    Offset.zero & size,
    Paint()
      ..color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0))
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true,
  );

  @override
  bool shouldRepaint(AtlasIconPainter old) => !identical(old.atlas, atlas) || old.place != place || old.opacity != opacity;
}
