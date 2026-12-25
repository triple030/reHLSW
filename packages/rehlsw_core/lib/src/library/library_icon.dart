/// Icons of the library (08-library G19, G20): the program icon from PE resources (bounded, nothing runs), own icons checked
/// before decoding, scaled to 32 x 32 and stored as PNG.
library;

import 'dart:typed_data';

import 'library_fs.dart';

/// PE files up to this size are read for their icon.
const int maxPeIconFile = 256 * 1024 * 1024;

/// Own icons: file size and pixels, checked before decoding.
const int maxOwnIconFile = 64 * 1024 * 1024;
const int maxOwnIconPixels = 40000000;
const List<String> ownIconExtensions = ['.ico', '.png', '.bmp', '.jpg', '.jpeg', '.gif'];

/// An image as straight RGBA rows.
class RgbaImage {
  RgbaImage(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;
  int pixel(int x, int y) {
    final o = 4 * (y * width + x);
    return (rgba[o] << 24) | (rgba[o + 1] << 16) | (rgba[o + 2] << 8) | rgba[o + 3];
  }
}

/// The icon taken from a program: PNG bytes with its size.
class ProgramIcon {
  const ProgramIcon(this.png, this.width, this.height);
  final Uint8List png;
  final int width, height;
}

class _Pe {
  _Pe(this.d);
  final Uint8List d;
  late final ByteData bd = ByteData.sublistView(d);
  final List<(int, int, int)> secs = [];
  int root = -1;

  int u16(int o) => o >= 0 && o + 2 <= d.length ? bd.getUint16(o, Endian.little) : throw const FormatException('out');
  int u32(int o) => o >= 0 && o + 4 <= d.length ? bd.getUint32(o, Endian.little) : throw const FormatException('out');

  int off(int rva) {
    for (final (va, size, raw) in secs) {
      if (rva >= va && rva < va + size) return rva - va + raw;
    }
    return -1;
  }

  /// Entries of one directory level: (id, offset from the root, is a directory).
  List<(int, int, bool)> entries(int dirOff) {
    final n = u16(dirOff + 12) + u16(dirOff + 14);
    return [
      for (var i = 0; i < n && i < 512; i++) (u32(dirOff + 16 + 8 * i), u32(dirOff + 20 + 8 * i) & 0x7FFFFFFF, u32(dirOff + 20 + 8 * i) & 0x80000000 != 0)
    ];
  }

  /// Directory of a name -> first language -> data.
  Uint8List? data(int entryOff) {
    var cur = root + entryOff;
    final l = entries(cur);
    if (l.isEmpty) return null;
    final lang = l.first;
    if (lang.$3) {
      final leaf = entries(root + lang.$2);
      if (leaf.isEmpty || leaf.first.$3) return null;
      cur = root + leaf.first.$2;
    } else {
      cur = root + lang.$2;
    }
    final rva = u32(cur), size = u32(cur + 4);
    final o = off(rva);
    if (o < 0 || size > d.length || o + size > d.length) return null;
    return Uint8List.sublistView(d, o, o + size);
  }
}

/// Which entry of an icon group is taken (G19, G20): the largest up to 64 px whatever the order, more bits on a tie, else the
/// smallest above 64 px. Entries are (width, bits, id); null when none.
int? chooseIconEntry(List<(int, int, int)> entries) {
  (int, int, int)? small, big;
  for (final e in entries) {
    if (e.$3 == 0) continue;
    if (e.$1 <= 64) {
      if (small == null || e.$1 > small.$1 || e.$1 == small.$1 && e.$2 > small.$2) small = e;
    } else {
      if (big == null || e.$1 < big.$1 || e.$1 == big.$1 && e.$2 > big.$2) big = e;
    }
  }
  return (small ?? big)?.$3;
}

/// The icon of a PE program (PE icon resources only, nothing runs); null when the file is broken, cut or has none.
ProgramIcon? extractPeIcon(Uint8List d) {
  try {
    if (d.length < 0x100 || d.length > maxPeIconFile || d[0] != 0x4D || d[1] != 0x5A) return null;
    final p = _Pe(d);
    final pe = p.u32(0x3C);
    if (pe + 24 > d.length || p.u32(pe) != 0x4550) return null;
    final nsec = p.u16(pe + 6), optSize = p.u16(pe + 20), opt = pe + 24;
    final p64 = p.u16(opt) == 0x20b;
    final dd = opt + (p64 ? 112 : 96);
    if (dd + 24 > opt + optSize) return null;
    final resRva = p.u32(dd + 16);
    if (resRva == 0) return null;
    for (var i = 0; i < nsec && i < 96; i++) {
      final s = opt + optSize + 40 * i;
      final vs = p.u32(s + 8), raw = p.u32(s + 16);
      p.secs.add((p.u32(s + 12), vs > raw ? vs : raw, p.u32(s + 20)));
    }
    p.root = p.off(resRva);
    if (p.root < 0) return null;
    int typeDir(int type) {
      for (final e in p.entries(p.root)) {
        if (e.$1 == type && e.$3) return e.$2;
      }
      return -1;
    }

    final grpDir = typeDir(14), iconDir = typeDir(3);
    if (grpDir < 0 || iconDir < 0) return null;
    final gl = p.entries(p.root + grpDir);
    if (gl.isEmpty || !gl.first.$3) return null;
    final grp = p.data(gl.first.$2);
    if (grp == null || grp.length < 6) return null;
    final gb = ByteData.sublistView(grp);
    final count = gb.getUint16(4, Endian.little);
    final cand = <(int, int, int)>[];
    for (var i = 0; i < count && 6 + 14 * i + 14 <= grp.length; i++) {
      final b = 6 + 14 * i;
      cand.add((grp[b] == 0 ? 256 : grp[b], gb.getUint16(b + 6, Endian.little), gb.getUint16(b + 12, Endian.little)));
    }
    final id = chooseIconEntry(cand);
    if (id == null) return null;
    (int, int, bool)? ie;
    for (final e in p.entries(p.root + iconDir)) {
      if (e.$1 == id) ie = e;
    }
    if (ie == null || !ie.$3) return null;
    final img = p.data(ie.$2);
    if (img == null) return null;
    if (img.length > 24 && img[0] == 0x89 && img[1] == 0x50 && img[2] == 0x4E && img[3] == 0x47) {
      final ib = ByteData.sublistView(img);
      final w = ib.getUint32(16), h = ib.getUint32(20);
      if (w == 0 || h == 0 || w > 1024 || h > 1024) return null;
      return ProgramIcon(Uint8List.fromList(img), w, h);
    }
    final rgba = dibToRgba(img);
    return rgba == null ? null : ProgramIcon(encodePng(rgba), rgba.width, rgba.height);
  } on Object {
    return null;
  }
}

/// An icon DIB (BITMAPINFOHEADER, height doubled, AND mask) as RGBA; 1, 4, 8, 24 and 32 bits.
RgbaImage? dibToRgba(Uint8List a) {
  if (a.length < 40) return null;
  final b = ByteData.sublistView(a);
  final hdr = b.getInt32(0, Endian.little), w = b.getInt32(4, Endian.little), h2 = b.getInt32(8, Endian.little), bpp = b.getUint16(14, Endian.little);
  final used = b.getInt32(32, Endian.little);
  final h = h2 ~/ 2;
  if (w <= 0 || w > 512 || h <= 0 || h > 512 || hdr < 40 || hdr > 1024 || used < 0 || used > 256) return null;
  if (bpp != 1 && bpp != 4 && bpp != 8 && bpp != 24 && bpp != 32) return null;
  final pal = bpp <= 8 ? (used > 0 ? used : 1 << bpp) : 0, palOff = hdr, px = hdr + pal * 4;
  final stride = ((w * bpp + 31) ~/ 32) * 4, maskStride = ((w + 31) ~/ 32) * 4, maskOff = px + stride * h;
  if (px + stride * h > a.length) return null;
  final out = Uint8List(w * h * 4);
  var anyAlpha = false;
  int palAt(int idx, int c) {
    final o = palOff + 4 * idx + c;
    return idx < pal && o < a.length ? a[o] : 0;
  }

  for (var y = 0; y < h; y++) {
    final src = px + stride * (h - 1 - y);
    for (var x = 0; x < w; x++) {
      int bb, g, r, al = 255;
      switch (bpp) {
        case 32:
          bb = a[src + 4 * x];
          g = a[src + 4 * x + 1];
          r = a[src + 4 * x + 2];
          al = a[src + 4 * x + 3];
          if (al != 0) anyAlpha = true;
        case 24:
          bb = a[src + 3 * x];
          g = a[src + 3 * x + 1];
          r = a[src + 3 * x + 2];
        default:
          final int idx;
          if (bpp == 8) {
            idx = a[src + x];
          } else if (bpp == 4) {
            final v = a[src + x ~/ 2];
            idx = x.isEven ? v >> 4 : v & 15;
          } else {
            idx = (a[src + x ~/ 8] >> (7 - x % 8)) & 1;
          }
          bb = palAt(idx, 0);
          g = palAt(idx, 1);
          r = palAt(idx, 2);
      }
      final o = 4 * (y * w + x);
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = bb;
      out[o + 3] = al;
    }
  }
  if (bpp != 32 || !anyAlpha) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final m = maskOff + maskStride * (h - 1 - y) + x ~/ 8;
        final tr = m < a.length && (a[m] >> (7 - x % 8)) & 1 != 0;
        out[4 * (y * w + x) + 3] = tr ? 0 : 255;
      }
    }
  }
  return RgbaImage(w, h, out);
}

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int crc32(List<int> b, [int start = 0, int? end]) {
  var c = 0xFFFFFFFF;
  for (var i = start; i < (end ?? b.length); i++) {
    c = _crcTable[(c ^ b[i]) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

/// RGBA as a PNG (zlib with stored blocks: no compressor needed, icons are small).
Uint8List encodePng(RgbaImage img) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < img.height; y++) {
    raw.addByte(0);
    raw.add(Uint8List.sublistView(img.rgba, 4 * img.width * y, 4 * img.width * (y + 1)));
  }
  final data = raw.takeBytes();
  final z = BytesBuilder(copy: false)..add([0x78, 0x01]);
  var s1 = 1, s2 = 0;
  for (final v in data) {
    s1 = (s1 + v) % 65521;
    s2 = (s2 + s1) % 65521;
  }
  for (var i = 0; i < data.length || i == 0; i += 65535) {
    final n = data.length - i < 65535 ? data.length - i : 65535;
    final last = i + n >= data.length;
    z
      ..addByte(last ? 1 : 0)
      ..add([n & 0xFF, n >> 8, (~n) & 0xFF, ((~n) >> 8) & 0xFF])
      ..add(Uint8List.sublistView(data, i, i + n));
    if (data.isEmpty) break;
  }
  z.add([(s2 >> 8) & 0xFF, s2 & 0xFF, (s1 >> 8) & 0xFF, s1 & 0xFF]);
  final out = BytesBuilder(copy: false)..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> body) {
    final t = type.codeUnits;
    final len = ByteData(4)..setUint32(0, body.length);
    final crcIn = [...t, ...body];
    final crc = ByteData(4)..setUint32(0, crc32(crcIn));
    out
      ..add(len.buffer.asUint8List())
      ..add(crcIn)
      ..add(crc.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, img.width)
    ..setUint32(4, img.height)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  chunk('IHDR', ihdr.buffer.asUint8List());
  chunk('IDAT', z.takeBytes());
  chunk('IEND', const []);
  return out.takeBytes();
}

/// Width and height read from the header of an own icon file (PNG, BMP, GIF, JPEG, ICO); null when not readable.
(int, int)? imageSize(Uint8List b) {
  try {
    final d = ByteData.sublistView(b);
    if (b.length >= 24 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return (d.getUint32(16), d.getUint32(20));
    if (b.length >= 26 && b[0] == 0x42 && b[1] == 0x4D) return (d.getInt32(18, Endian.little).abs(), d.getInt32(22, Endian.little).abs());
    if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return (d.getUint16(6, Endian.little), d.getUint16(8, Endian.little));
    if (b.length >= 22 && b[0] == 0 && b[1] == 0 && b[2] == 1 && b[3] == 0) {
      var w = 0, h = 0;
      final n = d.getUint16(4, Endian.little);
      for (var i = 0; i < n && 6 + 16 * i + 16 <= b.length; i++) {
        final ew = b[6 + 16 * i] == 0 ? 256 : b[6 + 16 * i], eh = b[7 + 16 * i] == 0 ? 256 : b[7 + 16 * i];
        if (ew * eh > w * h) (w, h) = (ew, eh);
      }
      return w > 0 ? (w, h) : null;
    }
    if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xFF) return null;
        final m = b[i + 1];
        final len = d.getUint16(i + 2);
        if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) return (d.getUint16(i + 7), d.getUint16(i + 5));
        if (len < 2) return null;
        i += 2 + len;
      }
    }
  } on Object {
    return null;
  }
  return null;
}

/// The check of an own icon before decoding (G19); null = fine, else the reason.
String? ownIconCheck(String name, int fileSize, Uint8List head) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
  if (!ownIconExtensions.contains(ext)) return 'Choose an .ico, .png, .bmp, .jpg or .gif file.';
  if (fileSize > maxOwnIconFile) return 'The picture is larger than 64 MB.';
  final s = imageSize(head);
  if (s == null || s.$1 <= 0 || s.$2 <= 0) return 'The picture cannot be read.';
  if (s.$1 * s.$2 > maxOwnIconPixels) return 'The picture has too many pixels.';
  return null;
}

/// A decoded picture scaled to 32 x 32 (area average, aspect kept, centred on transparent).
RgbaImage scaleIcon(RgbaImage src, [int size = 32]) {
  final out = Uint8List(size * size * 4);
  final scale = src.width > src.height ? src.width / size : src.height / size;
  final w = (src.width / scale).round().clamp(1, size), h = (src.height / scale).round().clamp(1, size);
  final ox = (size - w) ~/ 2, oy = (size - h) ~/ 2;
  for (var y = 0; y < h; y++) {
    final y0 = (y * src.height / h).floor(), y1 = (((y + 1) * src.height / h).ceil()).clamp(y0 + 1, src.height);
    for (var x = 0; x < w; x++) {
      final x0 = (x * src.width / w).floor(), x1 = (((x + 1) * src.width / w).ceil()).clamp(x0 + 1, src.width);
      var r = 0, g = 0, b = 0, a = 0, n = 0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          final o = 4 * (yy * src.width + xx);
          final al = src.rgba[o + 3];
          r += src.rgba[o] * al;
          g += src.rgba[o + 1] * al;
          b += src.rgba[o + 2] * al;
          a += al;
          n++;
        }
      }
      final o = 4 * ((oy + y) * size + ox + x);
      if (a > 0) {
        out[o] = r ~/ a;
        out[o + 1] = g ~/ a;
        out[o + 2] = b ~/ a;
      }
      out[o + 3] = a ~/ n;
    }
  }
  return RgbaImage(size, size, out);
}

/// The icon of a program file: the size is checked before reading (256 MB, 16 X55), nothing runs.
ProgramIcon? peIconOf(LibFs fs, String exe) {
  final s = fs.size(exe);
  if (s == null || s > maxPeIconFile) return null;
  final b = fs.read(exe, max: maxPeIconFile);
  return b == null ? null : extractPeIcon(b);
}
