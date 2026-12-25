import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'icon_atlas.dart';

/// The icons of [dir], decoded, by file name without `.png`. PNG files only, at most 4000, each at most 64 KB; empty when
/// the folder cannot be read. The desktop has no atlas.
Future<(Map<String, ui.Image>, IconAtlas?)> loadIcons(String dir) async {
  final out = <String, ui.Image>{};
  final List<File> files;
  try {
    // read off the UI thread (file IO pool): the start goes on while the disk works during cold start
    files = await Directory(dir)
        .list()
        .where((e) => e is File && e.path.toLowerCase().endsWith('.png'))
        .cast<File>()
        .take(4000)
        .toList();
  } on FileSystemException {
    return (out, null);
  }
  Future<void> one(File e) async {
    final name = e.uri.pathSegments.last;
    try {
      if (await e.length() > 64 * 1024) {
        return;
      }
      final codec = await ui.instantiateImageCodec(await e.readAsBytes());
      final frame = await codec.getNextFrame();
      codec.dispose();
      out[name.substring(0, name.length - 4)] = frame.image;
    } on Object {
      // a broken file is no icon
    }
  }

  // read and decoded side by side (the engine decodes off the UI thread)
  await Future.wait(<Future<void>>[for (final e in files) one(e)]);
  return (out, null);
}

bool iconFileExists(String path) => File(path).existsSync();

/// Drops the decoded picture of [path].
void evictIconFile(String path) => unawaited(FileImage(File(path)).evict());

/// The picture file [path] at [size].
Widget iconFile(String path, {required double size, Animation<double>? opacity, required FilterQuality filterQuality}) => Image.file(
  File(path),
  width: size,
  height: size,
  opacity: opacity,
  fit: BoxFit.contain,
  filterQuality: filterQuality,
  isAntiAlias: true,
  gaplessPlayback: true,
);
