// 08 G19 Change icon: .ico .png .bmp .jpg .gif up to 64 MB, the kind checked by the first bytes,
// the header bounded (at most 4096 x 4096) before decoding, scaled once to 32 and 16 px PNGs in the data folder; the
// 16 px picture also in the server browser rows of the game.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/game_icon_import.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// A PNG of [w] x [h] drawn by the engine.
Future<Uint8List> pngOf(int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(w, h);
  final b = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return b!.buffer.asUint8List();
}

/// An ICO holding one PNG entry.
Uint8List icoOf(Uint8List png, int side) {
  final b = BytesBuilder()..add(<int>[0, 0, 1, 0, 1, 0]);
  final d = ByteData(16)
    ..setUint8(0, side & 0xff)
    ..setUint8(1, side & 0xff)
    ..setUint16(4, 1, Endian.little)
    ..setUint16(6, 32, Endian.little)
    ..setUint32(8, png.length, Endian.little)
    ..setUint32(12, 22, Endian.little);
  b
    ..add(d.buffer.asUint8List())
    ..add(png);
  return b.toBytes();
}

/// A 24 bit BMP of [w] x [h].
Uint8List bmpOf(int w, int h) {
  final row = (w * 3 + 3) & ~3;
  final size = 54 + row * h;
  final d = ByteData(size)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, size, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, w, Endian.little)
    ..setInt32(22, h, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little)
    ..setUint32(34, row * h, Endian.little);
  for (var i = 54; i < size; i++) {
    d.setUint8(i, 0x80);
  }
  return d.buffer.asUint8List();
}

Future<(int, int)> sizeOf(Uint8List png) async {
  final c = await ui.instantiateImageCodec(png);
  final f = await c.getNextFrame();
  final r = (f.image.width, f.image.height);
  f.image.dispose();
  c.dispose();
  return r;
}

void main() {
  final fakePng = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]);
  final pair = (px32: Uint8List.fromList(<int>[1]), px16: Uint8List.fromList(<int>[2]));

  test('checked before decoding: extension, 64 MB read bound, first bytes, header readable, at most 4096 per side', () async {
    final png = await pngOf(8, 8);
    var decoded = 0;
    Future<RgbaImage?> decode(Uint8List b) async {
      decoded++;
      return RgbaImage(1, 1, Uint8List.fromList(<int>[1, 2, 3, 255]));
    }

    Future<Uint8List?> give(String p, int max) async => png;
    var max = 0;
    expect(await importIcon(r'D:\x.exe', read: give, decode: decode), (null, 'Choose an .ico, .png, .bmp, .jpg or .gif file.'));
    expect((await importIcon(r'D:\x.png', read: (p, m) async => null, decode: decode)).$2, 'The picture is larger than 64 MB or cannot be read.');
    expect(await importIcon(r'D:\x.gif', read: give, decode: decode), (null, 'This file is not a .gif picture.'));
    expect(
      (await importIcon(r'D:\x.png', read: (p, m) async => Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0, 0]), decode: decode)).$2,
      'The picture cannot be read.',
    );
    final wide = await pngOf(4097, 1), tall = await pngOf(1, 4097);
    expect((await importIcon(r'D:\x.png', read: (p, m) async => wide, decode: decode)).$2, 'The picture is larger than 4096 x 4096.');
    expect((await importIcon(r'D:\x.png', read: (p, m) async => tall, decode: decode)).$2, 'The picture is larger than 4096 x 4096.');
    expect(decoded, 0);
    final (p, note) = await importIcon(
      r'D:\Pics\My Icon.PNG',
      read: (path, m) async {
        max = m;
        return png;
      },
      decode: decode,
    );
    expect(note, '');
    expect(decoded, 1);
    expect(max, 64 * 1024 * 1024);
    expect(await sizeOf(p!.px32), (32, 32));
    expect(await sizeOf(p.px16), (16, 16));
  });

  test('the engine codec: png, ico and bmp become 32 and 16 px PNGs; broken data is no picture', () async {
    final files = <String, Uint8List>{'a.png': await pngOf(64, 48), 'b.ico': icoOf(await pngOf(48, 48), 48), 'c.bmp': bmpOf(20, 10)};
    for (final f in files.entries) {
      final (p, note) = await importIcon(f.key, read: (path, m) async => f.value);
      expect(note, '', reason: f.key);
      expect(await sizeOf(p!.px32), (32, 32), reason: f.key);
      expect(await sizeOf(p.px16), (16, 16), reason: f.key);
    }
    final cut = (await pngOf(64, 48)).sublist(0, 40);
    expect((await importIcon('d.png', read: (path, m) async => cut)).$2, 'The picture cannot be read.');
    expect(await decodeIcon(await pngOf(4097, 1)), isNull);
  });

  test('saveIcon: ID-32.png and ID-16.png in the icons folder; userIconName names them', () {
    final out = <String, List<int>>{};
    final sep = Platform.pathSeparator;
    final (path, note) = saveIcon(pair, r'C:\data\icons', 'Id-1.x', write: (p, b) => out[p] = b);
    expect(note, '');
    expect(path, '${r'C:\data\icons'}${sep}id-1x-32.png');
    expect(out.keys, <String>['${r'C:\data\icons'}${sep}id-1x-32.png', '${r'C:\data\icons'}${sep}id-1x-16.png']);
    expect(userIconName(path!), 'file:${r'C:\data\icons'}${sep}id-1x');
    expect(userIconName(r'C:\old\game.ico'), '');
    expect(saveIcon(pair, 'x', '...', write: (p, b) => out[p] = b).$1, isNull);
  });

  test('readBounded: null above the bound or when missing', () async {
    final d = Directory.systemTemp.createTempSync('icon');
    addTearDown(() => d.deleteSync(recursive: true));
    final f = File('${d.path}${Platform.pathSeparator}a.png')..writeAsBytesSync(fakePng);
    expect(await readBounded(f.path, 100), fakePng);
    expect(await readBounded(f.path, 4), isNull);
    expect(await readBounded('${d.path}${Platform.pathSeparator}none.png', 100), isNull);
  });

  test('the library: the entry of the mod, else the base entry where the mod shows the game\'s own icon', () {
    final lib = library(
      entries: <LibraryEntry>[
        LibraryEntry(id: 'a')
          ..title = 'Quake III Arena'
          ..exePath = r'C:\Games\Quake3\quake3.exe'
          ..gameKey = 'quake3'
          ..iconFile = r'C:\d\icons\a-32.png',
      ],
    );
    expect(lib.userIcon(q3, ''), r'file:C:\d\icons\a');
    expect(lib.userIcon(q3, 'osp'), r'file:C:\d\icons\a');
    expect(lib.userIcon(q3, 'osp', base: false), '');
    expect(lib.userIcon('Half-Life (Steam)', ''), '');
  });

  testWidgets('the server browser rows of the game show the 16 px picture', (t) async {
    final d = Directory.systemTemp.createTempSync('rowicon');
    addTearDown(() => d.deleteSync(recursive: true));
    final base = '${d.path}${Platform.pathSeparator}a';
    await t.runAsync(() async {
      File('$base-16.png').writeAsBytesSync(await pngOf(16, 16));
      File('$base-32.png').writeAsBytesSync(await pngOf(32, 32));
    });
    final lib = library(
      entries: <LibraryEntry>[
        LibraryEntry(id: 'a')
          ..title = 'Quake III Arena'
          ..exePath = r'C:\Games\Quake3\quake3.exe'
          ..gameKey = 'quake3'
          ..iconFile = '$base-32.png',
      ],
    );
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    t.view.physicalSize = const Size(1200, 744);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RehlswApp(ui: UiSettings(m.settings), model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(m.iconOf(q3), 'file:$base');
    final own = find.byWidgetPredicate((w) => w is GameIcon && w.name == 'file:$base');
    // the sidebar and every server row of the game (q3Net: several servers)
    expect(own.evaluate().length, greaterThan(3));
    expect(find.descendant(of: own, matching: find.byType(Image)), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
