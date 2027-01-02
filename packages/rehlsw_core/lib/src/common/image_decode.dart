/// Pure-Dart image decoders and parsers for local map previews:
/// shared DXT1/DXT3/DXT5 block decoders, TGA, DDS, CoD2/4 IWI v5/v6, CS2 vtex_c PNG extraction,
/// encoded PNG/JPEG dimension inspection, and RGBA downsampling.
library;

import 'dart:typed_data';

/// Decoded RGBA8888 bitmap produced by pure-Dart texture decoders.
class DecodedImage {
  const DecodedImage({
    required this.width,
    required this.height,
    required this.rgba,
  });

  final int width;
  final int height;
  final Uint8List rgba;
}

/// Default maximum dimension accepted by TGA, DDS, and IWI decoders.
const int imageDecodeMaxDimension = 2048;

int _u16le(Uint8List b, int off) => b[off] | (b[off + 1] << 8);

int _u16be(Uint8List b, int off) => (b[off] << 8) | b[off + 1];

int _u32le(Uint8List b, int off) =>
    b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

int _u32be(Uint8List b, int off) =>
    (b[off] << 24) | (b[off + 1] << 16) | (b[off + 2] << 8) | b[off + 3];

/// Decodes DXT1 / BC1 blocks from [src] at [offset] into RGBA8888 [dst].
void decodeDxt1Blocks(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);
  final ca = Uint8List(4)
    ..[0] = 255
    ..[1] = 255
    ..[2] = 255;

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final c0 = _u16le(src, p);
      final c1 = _u16le(src, p + 2);
      final bits = _u32le(src, p + 4);
      p += 8;

      final r0 = (c0 >> 11) & 0x1F;
      final g0 = (c0 >> 5) & 0x3F;
      final b0 = c0 & 0x1F;
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = (c1 >> 11) & 0x1F;
      final g1 = (c1 >> 5) & 0x3F;
      final b1 = c1 & 0x1F;
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      if (c0 > c1) {
        cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
        cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
        cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
        cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
        cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
        cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;
        ca[3] = 255;
      } else {
        cr[2] = (cr[0] + cr[1]) >> 1;
        cg[2] = (cg[0] + cg[1]) >> 1;
        cb[2] = (cb[0] + cb[1]) >> 1;
        cr[3] = 0;
        cg[3] = 0;
        cb[3] = 0;
        ca[3] = 0;
      }

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowBits = bits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final idx = (rowBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[idx];
          dst[di + 1] = cg[idx];
          dst[di + 2] = cb[idx];
          dst[di + 3] = ca[idx];
        }
      }
    }
  }
}

/// Decodes DXT3 / BC2 blocks from [src] at [offset] into RGBA8888 [dst].
void decodeDxt3Blocks(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final aBase = p;
      final c0 = _u16le(src, p + 8);
      final c1 = _u16le(src, p + 10);
      final cBits = _u32le(src, p + 12);
      p += 16;

      final r0 = (c0 >> 11) & 0x1F;
      final g0 = (c0 >> 5) & 0x3F;
      final b0 = c0 & 0x1F;
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = (c1 >> 11) & 0x1F;
      final g1 = (c1 >> 5) & 0x3F;
      final b1 = c1 & 0x1F;
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
      cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
      cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
      cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
      cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
      cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowCBits = cBits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final k = py * 4 + px;
          final aByte = src[aBase + (k >> 1)];
          final aNibble = (k & 1) == 0 ? (aByte & 0x0F) : ((aByte >> 4) & 0x0F);
          final cIdx = (rowCBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[cIdx];
          dst[di + 1] = cg[cIdx];
          dst[di + 2] = cb[cIdx];
          dst[di + 3] = (aNibble << 4) | aNibble;
        }
      }
    }
  }
}

/// Decodes DXT5 / BC3 blocks from [src] at [offset] into RGBA8888 [dst].
void decodeDxt5Blocks(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final alphas = Uint8List(8);
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final a0 = src[p];
      final a1 = src[p + 1];
      alphas[0] = a0;
      alphas[1] = a1;
      if (a0 > a1) {
        alphas[2] = (6 * a0 + 1 * a1 + 3) ~/ 7;
        alphas[3] = (5 * a0 + 2 * a1 + 3) ~/ 7;
        alphas[4] = (4 * a0 + 3 * a1 + 3) ~/ 7;
        alphas[5] = (3 * a0 + 4 * a1 + 3) ~/ 7;
        alphas[6] = (2 * a0 + 5 * a1 + 3) ~/ 7;
        alphas[7] = (1 * a0 + 6 * a1 + 3) ~/ 7;
      } else {
        alphas[2] = (4 * a0 + 1 * a1 + 2) ~/ 5;
        alphas[3] = (3 * a0 + 2 * a1 + 2) ~/ 5;
        alphas[4] = (2 * a0 + 3 * a1 + 2) ~/ 5;
        alphas[5] = (1 * a0 + 4 * a1 + 2) ~/ 5;
        alphas[6] = 0;
        alphas[7] = 255;
      }
      // 48-bit alpha index table split into two 24-bit ints (safe on both VM and JS).
      final aBitsLo = src[p + 2] | (src[p + 3] << 8) | (src[p + 4] << 16);
      final aBitsHi = src[p + 5] | (src[p + 6] << 8) | (src[p + 7] << 16);

      final c0 = _u16le(src, p + 8);
      final c1 = _u16le(src, p + 10);
      final cBits = _u32le(src, p + 12);
      p += 16;

      final r0 = (c0 >> 11) & 0x1F;
      final g0 = (c0 >> 5) & 0x3F;
      final b0 = c0 & 0x1F;
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = (c1 >> 11) & 0x1F;
      final g1 = (c1 >> 5) & 0x3F;
      final b1 = c1 & 0x1F;
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
      cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
      cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
      cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
      cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
      cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowCBits = cBits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final bitIdx = (py * 4 + px) * 3;
          final aIdx = bitIdx < 24
              ? (aBitsLo >> bitIdx) & 0x07
              : (aBitsHi >> (bitIdx - 24)) & 0x07;
          final cIdx = (rowCBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[cIdx];
          dst[di + 1] = cg[cIdx];
          dst[di + 2] = cb[cIdx];
          dst[di + 3] = alphas[aIdx];
        }
      }
    }
  }
}

void _copyBgr24ToRgba(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si + 2];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si];
    dst[di + 3] = 255;
    si += 3;
    di += 4;
  }
}

void _copyBgra32ToRgba(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si + 2];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si];
    dst[di + 3] = src[si + 3];
    si += 4;
    di += 4;
  }
}

/// Decodes a Truevision TGA image into RGBA8888.
/// Supports uncompressed (type 2, 3) and RLE (type 10, 11) in 24-bit BGR, 32-bit BGRA, and 8-bit grayscale,
/// with both bottom-up and top-down row origins.
DecodedImage? decodeTga(Uint8List bytes, {int maxDimension = imageDecodeMaxDimension}) {
  if (bytes.length < 18) return null;
  final idLength = bytes[0];
  final colorMapType = bytes[1];
  final imageType = bytes[2];
  if (colorMapType != 0) return null;

  final isTrueColor = imageType == 2 || imageType == 10;
  final isGray = imageType == 3 || imageType == 11;
  if (!isTrueColor && !isGray) return null;
  final isRle = imageType == 10 || imageType == 11;

  final width = _u16le(bytes, 12);
  final height = _u16le(bytes, 14);
  final bpp = bytes[16];
  final descriptor = bytes[17];

  if (width < 1 || width > maxDimension || height < 1 || height > maxDimension) {
    return null;
  }
  final bytesPerPixel = switch (bpp) {
    8 when isGray => 1,
    24 when isTrueColor => 3,
    32 when isTrueColor => 4,
    _ => 0,
  };
  if (bytesPerPixel == 0) return null;

  final dataStart = 18 + idLength;
  if (dataStart > bytes.length) return null;

  final pixelCount = width * height;
  final raw = Uint8List(pixelCount * 4);
  final topDown = (descriptor & 0x20) != 0;
  final rightToLeft = (descriptor & 0x10) != 0;

  void writePixel(int pixelIndex, int r, int g, int b, int a) {
    final row = pixelIndex ~/ width;
    final col = pixelIndex - row * width;
    final dstY = topDown ? row : (height - 1 - row);
    final dstX = rightToLeft ? (width - 1 - col) : col;
    final di = (dstY * width + dstX) << 2;
    raw[di] = r;
    raw[di + 1] = g;
    raw[di + 2] = b;
    raw[di + 3] = a;
  }

  var pos = dataStart;
  if (!isRle) {
    final needed = pixelCount * bytesPerPixel;
    if (pos + needed > bytes.length) return null;
    for (var i = 0; i < pixelCount; i++) {
      if (bytesPerPixel == 1) {
        final v = bytes[pos++];
        writePixel(i, v, v, v, 255);
      } else if (bytesPerPixel == 3) {
        final b = bytes[pos++];
        final g = bytes[pos++];
        final r = bytes[pos++];
        writePixel(i, r, g, b, 255);
      } else {
        final b = bytes[pos++];
        final g = bytes[pos++];
        final r = bytes[pos++];
        final a = bytes[pos++];
        writePixel(i, r, g, b, a);
      }
    }
  } else {
    var written = 0;
    while (written < pixelCount) {
      if (pos >= bytes.length) return null;
      final header = bytes[pos++];
      final count = (header & 0x7F) + 1;
      if (written + count > pixelCount) return null;
      if ((header & 0x80) != 0) {
        if (pos + bytesPerPixel > bytes.length) return null;
        int r, g, b, a;
        if (bytesPerPixel == 1) {
          final v = bytes[pos++];
          r = v;
          g = v;
          b = v;
          a = 255;
        } else if (bytesPerPixel == 3) {
          b = bytes[pos++];
          g = bytes[pos++];
          r = bytes[pos++];
          a = 255;
        } else {
          b = bytes[pos++];
          g = bytes[pos++];
          r = bytes[pos++];
          a = bytes[pos++];
        }
        for (var k = 0; k < count; k++) {
          writePixel(written++, r, g, b, a);
        }
      } else {
        if (pos + count * bytesPerPixel > bytes.length) return null;
        for (var k = 0; k < count; k++) {
          if (bytesPerPixel == 1) {
            final v = bytes[pos++];
            writePixel(written++, v, v, v, 255);
          } else if (bytesPerPixel == 3) {
            final b = bytes[pos++];
            final g = bytes[pos++];
            final r = bytes[pos++];
            writePixel(written++, r, g, b, 255);
          } else {
            final b = bytes[pos++];
            final g = bytes[pos++];
            final r = bytes[pos++];
            final a = bytes[pos++];
            writePixel(written++, r, g, b, a);
          }
        }
      }
    }
  }

  return DecodedImage(width: width, height: height, rgba: raw);
}

const int _ddsFourCcDxt1 = 0x31545844; // "DXT1"
const int _ddsFourCcDxt3 = 0x33545844; // "DXT3"
const int _ddsFourCcDxt5 = 0x35545844; // "DXT5"
const int _ddsPfFourCc = 0x00000004;
const int _ddsPfRgb = 0x00000040;
const int _ddsPfAlphaPixels = 0x00000001;

/// Decodes a DirectDraw Surface (DDS) top mipmap into RGBA8888.
/// Supports DXT1, DXT3, DXT5, and uncompressed 24/32-bit RGB/BGR/RGBA/BGRA.
DecodedImage? decodeDds(Uint8List bytes, {int maxDimension = imageDecodeMaxDimension}) {
  if (bytes.length < 128) return null;
  // Magic: "DDS "
  if (bytes[0] != 0x44 || bytes[1] != 0x44 || bytes[2] != 0x53 || bytes[3] != 0x20) {
    return null;
  }
  if (_u32le(bytes, 4) != 124) return null;
  final height = _u32le(bytes, 12);
  final width = _u32le(bytes, 16);
  if (width < 1 || width > maxDimension || height < 1 || height > maxDimension) {
    return null;
  }

  if (_u32le(bytes, 76) != 32) return null; // ddspf.dwSize
  final pfFlags = _u32le(bytes, 80);
  final fourCc = _u32le(bytes, 84);
  const dataOffset = 128;

  final rgba = Uint8List(width * height * 4);
  if ((pfFlags & _ddsPfFourCc) != 0) {
    final blocks = ((width + 3) >> 2) * ((height + 3) >> 2);
    if (fourCc == _ddsFourCcDxt1) {
      if (dataOffset + blocks * 8 > bytes.length) return null;
      decodeDxt1Blocks(bytes, dataOffset, width, height, rgba);
      return DecodedImage(width: width, height: height, rgba: rgba);
    }
    if (fourCc == _ddsFourCcDxt3) {
      if (dataOffset + blocks * 16 > bytes.length) return null;
      decodeDxt3Blocks(bytes, dataOffset, width, height, rgba);
      return DecodedImage(width: width, height: height, rgba: rgba);
    }
    if (fourCc == _ddsFourCcDxt5) {
      if (dataOffset + blocks * 16 > bytes.length) return null;
      decodeDxt5Blocks(bytes, dataOffset, width, height, rgba);
      return DecodedImage(width: width, height: height, rgba: rgba);
    }
    return null;
  }

  if ((pfFlags & _ddsPfRgb) != 0) {
    final bitCount = _u32le(bytes, 88);
    final rMask = _u32le(bytes, 92);
    final gMask = _u32le(bytes, 96);
    final bMask = _u32le(bytes, 100);
    final hasAlpha = (pfFlags & _ddsPfAlphaPixels) != 0;
    final pixelCount = width * height;
    if (bitCount == 32 && dataOffset + pixelCount * 4 <= bytes.length) {
      final isBgra = rMask == 0x00FF0000 && gMask == 0x0000FF00 && bMask == 0x000000FF;
      final isRgba = rMask == 0x000000FF && gMask == 0x0000FF00 && bMask == 0x00FF0000;
      if (!isBgra && !isRgba) return null;
      var si = dataOffset;
      var di = 0;
      for (var i = 0; i < pixelCount; i++) {
        if (isBgra) {
          rgba[di] = bytes[si + 2];
          rgba[di + 1] = bytes[si + 1];
          rgba[di + 2] = bytes[si];
        } else {
          rgba[di] = bytes[si];
          rgba[di + 1] = bytes[si + 1];
          rgba[di + 2] = bytes[si + 2];
        }
        rgba[di + 3] = hasAlpha ? bytes[si + 3] : 255;
        si += 4;
        di += 4;
      }
      return DecodedImage(width: width, height: height, rgba: rgba);
    }
    if (bitCount == 24 && dataOffset + pixelCount * 3 <= bytes.length) {
      final isBgr = rMask == 0x00FF0000 && gMask == 0x0000FF00 && bMask == 0x000000FF;
      final isRgb = rMask == 0x000000FF && gMask == 0x0000FF00 && bMask == 0x00FF0000;
      if (!isBgr && !isRgb) return null;
      var si = dataOffset;
      var di = 0;
      for (var i = 0; i < pixelCount; i++) {
        if (isBgr) {
          rgba[di] = bytes[si + 2];
          rgba[di + 1] = bytes[si + 1];
          rgba[di + 2] = bytes[si];
        } else {
          rgba[di] = bytes[si];
          rgba[di + 1] = bytes[si + 1];
          rgba[di + 2] = bytes[si + 2];
        }
        rgba[di + 3] = 255;
        si += 3;
        di += 4;
      }
      return DecodedImage(width: width, height: height, rgba: rgba);
    }
  }
  return null;
}

const int _iwiFmtArgb32 = 0x01;
const int _iwiFmtRgb24 = 0x02;
const int _iwiFmtDxt1 = 0x0B;
const int _iwiFmtDxt3 = 0x0C;
const int _iwiFmtDxt5 = 0x0D;
const int _iwiFlagCubemap = 0x04;
const int _iwiFlagVolmap = 0x08;

/// Decodes a Call of Duty 2 (v5) or Call of Duty 4 (v6) Infinity Ward Image (.iwi) top mipmap into RGBA8888.
/// Supports DXT1, DXT3, DXT5, BGRA32, and BGR24.
DecodedImage? decodeIwi(Uint8List bytes, {int maxDimension = imageDecodeMaxDimension}) {
  if (bytes.length < 28) return null;
  // Magic: "IWi"
  if (bytes[0] != 0x49 || bytes[1] != 0x57 || bytes[2] != 0x69) return null;
  final version = bytes[3];
  if (version != 5 && version != 6) return null;

  final format = bytes[4];
  final flags = bytes[5];
  if ((flags & (_iwiFlagCubemap | _iwiFlagVolmap)) != 0) return null;

  final width = _u16le(bytes, 6);
  final height = _u16le(bytes, 8);
  final depth = _u16le(bytes, 10);
  if (width < 1 || width > maxDimension || height < 1 || height > maxDimension) {
    return null;
  }
  if (depth > 1) return null;

  final blocks = ((width + 3) >> 2) * ((height + 3) >> 2);
  final mip0Bytes = switch (format) {
    _iwiFmtArgb32 => width * height * 4,
    _iwiFmtRgb24 => width * height * 3,
    _iwiFmtDxt1 => blocks * 8,
    _iwiFmtDxt3 || _iwiFmtDxt5 => blocks * 16,
    _ => 0,
  };
  if (mip0Bytes <= 0) return null;

  const headerSize = 28;
  final picmip0Size = _u32le(bytes, 12);
  final dataEnd = (picmip0Size >= headerSize + mip0Bytes && picmip0Size <= bytes.length)
      ? picmip0Size
      : bytes.length;
  final mip0Offset = dataEnd - mip0Bytes;
  if (mip0Offset < headerSize || mip0Offset + mip0Bytes > bytes.length) {
    return null;
  }

  final rgba = Uint8List(width * height * 4);
  switch (format) {
    case _iwiFmtArgb32:
      _copyBgra32ToRgba(bytes, mip0Offset, width * height, rgba);
    case _iwiFmtRgb24:
      _copyBgr24ToRgba(bytes, mip0Offset, width * height, rgba);
    case _iwiFmtDxt1:
      decodeDxt1Blocks(bytes, mip0Offset, width, height, rgba);
    case _iwiFmtDxt3:
      decodeDxt3Blocks(bytes, mip0Offset, width, height, rgba);
    case _iwiFmtDxt5:
      decodeDxt5Blocks(bytes, mip0Offset, width, height, rgba);
    default:
      return null;
  }
  return DecodedImage(width: width, height: height, rgba: rgba);
}

const List<int> _pngSig = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// Extracts and validates an embedded standard PNG payload from a Source 2 `.vtex_c` buffer.
/// Verifies the PNG signature, IHDR chunk, chunk bounds, and trailing IEND chunk.
Uint8List? extractPngFromVtexC(Uint8List bytes, {int maxDimension = 4096}) {
  if (bytes.length < 33) return null;
  var sigOff = -1;
  final limit = bytes.length - _pngSig.length;
  for (var i = 0; i <= limit; i++) {
    if (bytes[i] != 0x89) continue;
    var match = true;
    for (var j = 1; j < _pngSig.length; j++) {
      if (bytes[i + j] != _pngSig[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      sigOff = i;
      break;
    }
  }
  if (sigOff < 0) return null;

  var pos = sigOff + 8;
  var sawIhdr = false;
  while (pos + 12 <= bytes.length) {
    final len = _u32be(bytes, pos);
    if (len < 0 || len > bytes.length - pos - 12) return null;
    final t0 = bytes[pos + 4];
    final t1 = bytes[pos + 5];
    final t2 = bytes[pos + 6];
    final t3 = bytes[pos + 7];
    if (!sawIhdr) {
      // First chunk must be IHDR (length 13).
      if (len != 13 || t0 != 0x49 || t1 != 0x48 || t2 != 0x44 || t3 != 0x52) {
        return null;
      }
      final w = _u32be(bytes, pos + 8);
      final h = _u32be(bytes, pos + 12);
      if (w < 1 || w > maxDimension || h < 1 || h > maxDimension) {
        return null;
      }
      sawIhdr = true;
    }
    final nextPos = pos + 12 + len;
    if (t0 == 0x49 && t1 == 0x45 && t2 == 0x4E && t3 == 0x44) {
      // IEND must have zero length.
      if (len != 0) return null;
      return Uint8List.sublistView(bytes, sigOff, nextPos);
    }
    pos = nextPos;
  }
  return null;
}

/// Inspects PNG or JPEG header bytes and returns `(width, height)` without decoding pixels.
({int width, int height})? encodedImageDimensions(Uint8List bytes) {
  if (bytes.length < 16) return null;
  // PNG: 8-byte signature + 4-byte length (13) + "IHDR" + width (u32be) + height (u32be)
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A &&
      bytes[12] == 0x49 &&
      bytes[13] == 0x48 &&
      bytes[14] == 0x44 &&
      bytes[15] == 0x52) {
    final w = _u32be(bytes, 16);
    final h = _u32be(bytes, 20);
    if (w > 0 && h > 0) return (width: w, height: h);
    return null;
  }

  // JPEG: starts with 0xFF 0xD8, scan markers for SOF0..SOF15 (excluding DHT/JPG/DAC).
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var pos = 2;
    while (pos + 4 <= bytes.length) {
      while (pos < bytes.length && bytes[pos] != 0xFF) {
        pos++;
      }
      while (pos < bytes.length && bytes[pos] == 0xFF) {
        pos++;
      }
      if (pos >= bytes.length) break;
      final marker = bytes[pos++];
      if (marker == 0xD9 || marker == 0xDA) break; // EOI or SOS
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue; // standalone markers
      if (pos + 2 > bytes.length) break;
      final segLen = _u16be(bytes, pos);
      if (segLen < 2 || pos + segLen > bytes.length) break;
      final isSof = marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof && segLen >= 7) {
        final h = _u16be(bytes, pos + 3);
        final w = _u16be(bytes, pos + 5);
        if (w > 0 && h > 0) return (width: w, height: h);
        return null;
      }
      pos += segLen;
    }
  }
  return null;
}

/// Downsamples an RGBA8888 [DecodedImage] proportionally when either edge exceeds [maxEdge],
/// or resamples square (`width == height`) textures directly into [targetAspect] (width / height) when set.
/// Returns [src] unchanged when already at the target dimensions.
DecodedImage downsampleRgba(DecodedImage src, {int maxEdge = 640, double? targetAspect}) {
  if (maxEdge < 1 || src.width < 1 || src.height < 1) {
    return src;
  }
  final int dstW;
  final int dstH;
  final useAspect = targetAspect != null && targetAspect.isFinite && targetAspect > 0 && src.width == src.height;
  if (useAspect) {
    if (targetAspect >= 1.0) {
      dstW = src.width > maxEdge ? maxEdge : src.width;
      dstH = (dstW / targetAspect).round().clamp(1, maxEdge);
    } else {
      dstH = src.height > maxEdge ? maxEdge : src.height;
      dstW = (dstH * targetAspect).round().clamp(1, maxEdge);
    }
    if (dstW == src.width && dstH == src.height) {
      return src;
    }
  } else {
    if (src.width <= maxEdge && src.height <= maxEdge) {
      return src;
    }
    if (src.width >= src.height) {
      dstW = maxEdge;
      dstH = ((src.height * maxEdge) / src.width).round().clamp(1, maxEdge);
    } else {
      dstH = maxEdge;
      dstW = ((src.width * maxEdge) / src.height).round().clamp(1, maxEdge);
    }
  }
  final out = Uint8List(dstW * dstH * 4);
  final sw = src.width;
  final sh = src.height;
  final s = src.rgba;
  for (var y = 0; y < dstH; y++) {
    final sy0 = (y * sh) ~/ dstH;
    final sy1Raw = ((y + 1) * sh + dstH - 1) ~/ dstH;
    final sy1 = sy1Raw > sy0 ? (sy1Raw <= sh ? sy1Raw : sh) : sy0 + 1;
    for (var x = 0; x < dstW; x++) {
      final sx0 = (x * sw) ~/ dstW;
      final sx1Raw = ((x + 1) * sw + dstW - 1) ~/ dstW;
      final sx1 = sx1Raw > sx0 ? (sx1Raw <= sw ? sx1Raw : sw) : sx0 + 1;
      var r = 0;
      var g = 0;
      var b = 0;
      var a = 0;
      var count = 0;
      for (var sy = sy0; sy < sy1; sy++) {
        final rowOff = sy * sw;
        for (var sx = sx0; sx < sx1; sx++) {
          final si = (rowOff + sx) << 2;
          r += s[si];
          g += s[si + 1];
          b += s[si + 2];
          a += s[si + 3];
          count++;
        }
      }
      final di = (y * dstW + x) << 2;
      out[di] = r ~/ count;
      out[di + 1] = g ~/ count;
      out[di + 2] = b ~/ count;
      out[di + 3] = a ~/ count;
    }
  }
  return DecodedImage(width: dstW, height: dstH, rgba: out);
}
