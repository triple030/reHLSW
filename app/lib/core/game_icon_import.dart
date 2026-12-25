// Change icon (08 G19): a picture of the user's, checked by the core before decoding (kind, 64 MB, header size), decoded
// once by the engine's codec, scaled by the core to 32 and 16 px and kept as two PNGs in the data folder. Drawn later
// like the catalog icons, never scaled again.
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:rehlsw_core/rehlsw_core.dart' show RgbaImage, encodePng, imageSize, maxOwnIconFile, ownIconCheck, ownIconExtensions, scaleIcon;

import 'desktop.dart';

/// The largest side the header may state; larger pictures are refused before decoding.
const int iconMaxSide = 4096;

/// The two pictures of an import.
typedef IconPngs = ({Uint8List px32, Uint8List px16});

bool _iconBytesOk(String ext, List<int> b) {
  bool starts(List<int> m) => b.length >= m.length && [for (var i = 0; i < m.length; i++) b[i] == m[i]].every((x) => x);
  return switch (ext) {
    '.png' => starts(const [0x89, 0x50, 0x4E, 0x47]),
    '.ico' => starts(const [0, 0, 1, 0]),
    '.bmp' => starts(const [0x42, 0x4D]),
    '.jpg' || '.jpeg' => starts(const [0xFF, 0xD8, 0xFF]),
    '.gif' => starts(const [0x47, 0x49, 0x46, 0x38]),
    _ => false,
  };
}

/// Change icon...: reads [src] (at most 64 MB), checks it before decoding (extension, first bytes, the core's G19
/// check, at most [iconMaxSide] per side), [decode]s it and scales it to 32 and 16 px. The two PNGs, or null and the note.
Future<(IconPngs?, String)> importIcon(
  String src, {
  Future<Uint8List?> Function(String path, int max) read = readBounded,
  Future<RgbaImage?> Function(Uint8List bytes) decode = decodeIcon,
}) async {
  final name = src.replaceAll('/', r'\').split(r'\').last;
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
  if (!ownIconExtensions.contains(ext)) {
    return (null, 'Choose an .ico, .png, .bmp, .jpg or .gif file.');
  }
  final bytes = await read(src, maxOwnIconFile);
  if (bytes == null) {
    return (null, 'The picture is larger than 64 MB or cannot be read.');
  }
  if (!_iconBytesOk(ext, bytes)) {
    return (null, 'This file is not a $ext picture.');
  }
  final why = ownIconCheck(name, bytes.length, bytes);
  if (why != null) {
    return (null, why);
  }
  final s = imageSize(bytes)!;
  if (s.$1 > iconMaxSide || s.$2 > iconMaxSide) {
    return (null, 'The picture is larger than $iconMaxSide x $iconMaxSide.');
  }
  final img = await decode(bytes);
  if (img == null) {
    return (null, 'The picture cannot be read.');
  }
  return (await scaledIcon(img), '');
}

/// The core's area average to 32 and 16 px, off the UI thread.
Future<IconPngs> scaledIcon(RgbaImage img) => Isolate.run(() => (px32: encodePng(scaleIcon(img, 32)), px16: encodePng(scaleIcon(img, 16))));

/// Writes the two PNGs as [dir]/ID-32.png and ID-16.png; the 32 px path (the entry's IconFile), or null and a note.
(String?, String) saveIcon(IconPngs p, String dir, String entryId, {required void Function(String path, List<int> bytes) write}) {
  final id = entryId.replaceAll(RegExp('[^A-Za-z0-9-]'), '').toLowerCase();
  if (id.isEmpty) {
    return (null, 'The picture could not be kept.');
  }
  final base = '$dir${Platform.pathSeparator}$id';
  try {
    write('$base-32.png', p.px32);
    write('$base-16.png', p.px16);
  } on Object {
    return (null, 'The picture could not be kept.');
  }
  return ('$base-32.png', '');
}

/// The GameIcon name of an imported picture ("file:" and the path without "-32.png"); '' for any other IconFile.
String userIconName(String iconFile) => iconFile.toLowerCase().endsWith('-32.png') ? 'file:${iconFile.substring(0, iconFile.length - '-32.png'.length)}' : '';

/// Reads at most [max] bytes of a file; null when it is larger or cannot be read.
Future<Uint8List?> readBounded(String path, int max) async {
  try {
    final f = File(path);
    if (!f.existsSync() || await f.length() > max) {
      return null;
    }
    final b = await f.readAsBytes();
    return b.length > max ? null : b;
  } on Object {
    return null;
  }
}

/// Decodes [bytes] with the engine's codec (the first frame) once the engine's header also states at most
/// [iconMaxSide] per side; straight RGBA, or null when it cannot be read.
Future<RgbaImage?> decodeIcon(Uint8List bytes) async {
  ui.ImmutableBuffer? buf;
  ui.ImageDescriptor? desc;
  ui.Codec? codec;
  ui.Image? img;
  try {
    buf = await ui.ImmutableBuffer.fromUint8List(bytes);
    desc = await ui.ImageDescriptor.encoded(buf);
    if (desc.width < 1 || desc.height < 1 || desc.width > iconMaxSide || desc.height > iconMaxSide) {
      return null;
    }
    codec = await desc.instantiateCodec();
    img = (await codec.getNextFrame()).image;
    final rgba = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    return rgba == null ? null : RgbaImage(img.width, img.height, rgba.buffer.asUint8List());
  } on Object {
    return null;
  } finally {
    img?.dispose();
    codec?.dispose();
    desc?.dispose();
    buf?.dispose();
  }
}

/// The picture file dialog of Change icon... (through DesktopPlatform); null when cancelled or elsewhere.
Future<String?> pickImageFile(String title) => DesktopPlatform.current.pickImage(title);

/// 08 G52, G59: a picture in memory (a program's icon, the PNG beside a game file) decoded once and scaled to 32 and
/// 16 px; null when it cannot be read. The caller checked kind and size before.
Future<IconPngs?> iconPngsOf(Uint8List bytes) async {
  final img = await decodeIcon(bytes);
  return img == null ? null : scaledIcon(img);
}
