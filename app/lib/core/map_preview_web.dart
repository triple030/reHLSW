/// Web Lite stub for [MapPreviewLoader]: zero `dart:io`, always returns null unless a test loader is set.
library;

import 'dart:ui' as ui;

Future<ui.Image?> Function(String game, String map)? _testLoader;

void setMapPreviewUserDataDir(String? dir) {}

void setDefaultMapPreviewUserDataDir(String? dir) {}

void setMapPreviewShippedDataDir(String? dir) {}

void setDefaultMapPreviewShippedDataDir(String? dir) {}

bool supportsMapPreviewGame(String game) => _testLoader != null;

bool hasLocalMapPreviewAssets(String game) => false;

ui.Image? cachedMapPreview(String game, String map, {String sky = ''}) => null;

Future<ui.Image?> loadMapPreview(
  String game,
  String map, {
  String sky = '',
  List<String> candidateDirs = const <String>[],
}) async {
  final loader = _testLoader;
  if (loader == null) return null;
  return loader(game, map);
}

void setTestMapPreviewLoader(Future<ui.Image?> Function(String game, String map)? loader) {
  _testLoader = loader;
}

void clearMapPreviewCache() {}
