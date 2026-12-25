import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../web/web_fetch.dart';
import 'icon_atlas.dart';

/// The icons of the site as one picture, `web_assets/games_atlas.png` with their names in `games_atlas.json`; no atlas when
/// it cannot be had. A browser has no icon files of its own.
Future<(Map<String, ui.Image>, IconAtlas?)> loadIcons(String dir) async {
  const none = (<String, ui.Image>{}, null);
  final (meta, png) = await (fetchAsset('games_atlas.json'), fetchAsset('games_atlas.png')).wait;
  if (meta == null || png == null) {
    return none;
  }
  try {
    final codec = await ui.instantiateImageCodec(png);
    final ui.Image image;
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
    return (const <String, ui.Image>{}, IconAtlas(image, atlasPlaces(jsonDecode(utf8.decode(meta, allowMalformed: true)), image.width, image.height)));
  } on Object {
    return none;
  }
}

/// A browser has no picture files of its own.
bool iconFileExists(String path) => false;

void evictIconFile(String path) {}

Widget iconFile(String path, {required double size, Animation<double>? opacity, required FilterQuality filterQuality}) =>
    SizedBox.square(dimension: size);
