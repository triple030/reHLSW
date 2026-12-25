// The game icons of the web version: one picture for all of them, each drawn from its own place.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/icon_atlas.dart';

/// A 32 x 16 picture: red on the left, blue on the right.
Future<ui.Image> _picture() {
  final rec = ui.PictureRecorder();
  Canvas(rec)
    ..drawRect(const Rect.fromLTWH(0, 0, 16, 16), Paint()..color = const Color(0xFFFF0000))
    ..drawRect(const Rect.fromLTWH(16, 0, 16, 16), Paint()..color = const Color(0xFF0000FF));
  return rec.endRecording().toImage(32, 16);
}

void main() {
  test('places follow the columns, bad entries and places outside the picture are left out', () {
    final places = atlasPlaces(<String, Object?>{
      'tileWidth': 16,
      'tileHeight': 16,
      'columns': 2,
      'icons': <String, Object?>{'a': 0, 'b': 1, 'c': 2, 'out': 4, 'minus': -1, 'text': 'x'},
    }, 32, 32);
    expect(places, <String, Rect>{
      'a': const Rect.fromLTWH(0, 0, 16, 16),
      'b': const Rect.fromLTWH(16, 0, 16, 16),
      'c': const Rect.fromLTWH(0, 16, 16, 16),
    });
  });

  test('anything else is no atlas', () {
    for (final meta in <Object?>[
      null,
      'x',
      <String, Object?>{},
      <String, Object?>{'tileWidth': 0, 'tileHeight': 16, 'columns': 2, 'icons': <String, Object?>{'a': 0}},
      <String, Object?>{'tileWidth': 16, 'tileHeight': 16, 'columns': 0, 'icons': <String, Object?>{'a': 0}},
      <String, Object?>{'tileWidth': 16, 'tileHeight': 16, 'columns': 2, 'icons': 3},
    ]) {
      expect(atlasPlaces(meta, 32, 32), isEmpty, reason: '$meta');
    }
  });

  testWidgets('an icon shows its own place of the picture, which stays alive after it is gone', (t) async {
    final image = (await t.runAsync(_picture))!;
    addTearDown(image.dispose);
    const key = ValueKey<String>('icon');
    await t.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: AtlasIcon(atlas: image, place: const Rect.fromLTWH(16, 0, 16, 16), size: 16),
        ),
      ),
    );
    final Uint8List bytes = (await t.runAsync(() async {
      final shot = await t.renderObject<RenderRepaintBoundary>(find.byKey(key)).toImage();
      final data = await shot.toByteData();
      shot.dispose();
      return data!.buffer.asUint8List();
    }))!;
    expect(bytes.length, 16 * 16 * 4);
    for (final at in <int>[0, (8 * 16 + 8) * 4, bytes.length - 4]) {
      expect(bytes.sublist(at, at + 4), <int>[0, 0, 255, 255], reason: 'pixel ${at ~/ 4}');
    }
    await t.pumpWidget(const SizedBox());
    expect(image.debugDisposed, isFalse);
  });
}
