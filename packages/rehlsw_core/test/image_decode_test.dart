import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _buildTga({
  required int imageType,
  required int width,
  required int height,
  required int bpp,
  required List<int> payload,
  int descriptor = 0,
  int idLength = 0,
  int colorMapType = 0,
}) {
  final out = Uint8List(18 + idLength + payload.length);
  final bd = ByteData.sublistView(out);
  out[0] = idLength;
  out[1] = colorMapType;
  out[2] = imageType;
  bd.setUint16(12, width, Endian.little);
  bd.setUint16(14, height, Endian.little);
  out[16] = bpp;
  out[17] = descriptor;
  out.setRange(18 + idLength, out.length, payload);
  return out;
}

Uint8List _buildDds({
  required int width,
  required int height,
  required int pfFlags,
  required int fourCc,
  required List<int> payload,
  int bitCount = 0,
  int rMask = 0,
  int gMask = 0,
  int bMask = 0,
  int aMask = 0,
}) {
  final out = Uint8List(128 + payload.length);
  final bd = ByteData.sublistView(out);
  out[0] = 0x44; // D
  out[1] = 0x44; // D
  out[2] = 0x53; // S
  out[3] = 0x20; // space
  bd.setUint32(4, 124, Endian.little);
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little); // ddspf.dwSize
  bd.setUint32(80, pfFlags, Endian.little);
  bd.setUint32(84, fourCc, Endian.little);
  bd.setUint32(88, bitCount, Endian.little);
  bd.setUint32(92, rMask, Endian.little);
  bd.setUint32(96, gMask, Endian.little);
  bd.setUint32(100, bMask, Endian.little);
  bd.setUint32(104, aMask, Endian.little);
  out.setRange(128, out.length, payload);
  return out;
}

Uint8List _buildIwi({
  required int version,
  required int format,
  required int width,
  required int height,
  required List<int> mip0Payload,
  int flags = 0x02,
  int smallerMipBytes = 0,
}) {
  final total = 28 + smallerMipBytes + mip0Payload.length;
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  out[0] = 0x49; // I
  out[1] = 0x57; // W
  out[2] = 0x69; // i
  out[3] = version;
  out[4] = format;
  out[5] = flags;
  bd.setUint16(6, width, Endian.little);
  bd.setUint16(8, height, Endian.little);
  bd.setUint16(10, 1, Endian.little);
  bd.setUint32(12, total, Endian.little);
  bd.setUint32(16, 28 + smallerMipBytes, Endian.little);
  out.setRange(28 + smallerMipBytes, total, mip0Payload);
  return out;
}

Uint8List _minimalPng(int width, int height) {
  final b = BytesBuilder();
  // Signature
  b.add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  // IHDR chunk (length 13)
  final ihdr = Uint8List(25);
  final bd = ByteData.sublistView(ihdr);
  bd.setUint32(0, 13, Endian.big);
  ihdr.setRange(4, 8, 'IHDR'.codeUnits);
  bd.setUint32(8, width, Endian.big);
  bd.setUint32(12, height, Endian.big);
  ihdr[16] = 8; // bit depth
  ihdr[17] = 6; // RGBA
  b.add(ihdr);
  // Empty IDAT chunk
  final idat = Uint8List(12);
  idat.setRange(4, 8, 'IDAT'.codeUnits);
  b.add(idat);
  // IEND chunk
  final iend = Uint8List(12);
  iend.setRange(4, 8, 'IEND'.codeUnits);
  b.add(iend);
  return b.takeBytes();
}

void main() {
  group('TGA decoder', () {
    test('decodes uncompressed 24-bit BGR bottom-up and top-down', () {
      // 2x2 image: row 0 (bottom in bottom-up) = red, green; row 1 (top) = blue, white
      final payload = <int>[
        0, 0, 255, 0, 255, 0, // stored row 0
        255, 0, 0, 255, 255, 255, // stored row 1
      ];
      final bottomUp = decodeTga(_buildTga(imageType: 2, width: 2, height: 2, bpp: 24, payload: payload));
      expect(bottomUp, isNotNull);
      expect(bottomUp!.width, 2);
      expect(bottomUp.height, 2);
      // Top row (y=0) is stored row 1: blue, white
      expect(bottomUp.rgba.sublist(0, 8), [0, 0, 255, 255, 255, 255, 255, 255]);
      // Bottom row (y=1) is stored row 0: red, green
      expect(bottomUp.rgba.sublist(8, 16), [255, 0, 0, 255, 0, 255, 0, 255]);

      final topDown = decodeTga(
        _buildTga(imageType: 2, width: 2, height: 2, bpp: 24, payload: payload, descriptor: 0x20),
      );
      expect(topDown, isNotNull);
      expect(topDown!.rgba.sublist(0, 8), [255, 0, 0, 255, 0, 255, 0, 255]);
      expect(topDown.rgba.sublist(8, 16), [0, 0, 255, 255, 255, 255, 255, 255]);
    });

    test('decodes uncompressed 32-bit BGRA and 8-bit grayscale', () {
      final bgra = decodeTga(
        _buildTga(
          imageType: 2,
          width: 2,
          height: 1,
          bpp: 32,
          descriptor: 0x20,
          payload: <int>[30, 20, 10, 128, 60, 50, 40, 255],
        ),
      );
      expect(bgra, isNotNull);
      expect(bgra!.rgba, [10, 20, 30, 128, 40, 50, 60, 255]);

      final gray = decodeTga(
        _buildTga(imageType: 3, width: 2, height: 1, bpp: 8, descriptor: 0x20, payload: <int>[10, 200]),
      );
      expect(gray, isNotNull);
      expect(gray!.rgba, [10, 10, 10, 255, 200, 200, 200, 255]);
    });

    test('decodes RLE 24-bit and 32-bit TGA with run and raw packets', () {
      // 4x1 top-down: RLE run of 2 red pixels + raw 2 pixels (green, blue)
      final rle24 = <int>[
        0x81, 0, 0, 255, // run of 2: BGR(0,0,255) = red
        0x01, 0, 255, 0, 255, 0, 0, // raw 2: green, blue
      ];
      final dec24 = decodeTga(
        _buildTga(imageType: 10, width: 4, height: 1, bpp: 24, descriptor: 0x20, payload: rle24),
      );
      expect(dec24, isNotNull);
      expect(dec24!.rgba, [
        255, 0, 0, 255,
        255, 0, 0, 255,
        0, 255, 0, 255,
        0, 0, 255, 255,
      ]);

      final rle32 = <int>[
        0x82, 10, 20, 30, 200, // run of 3
        0x00, 40, 50, 60, 100, // raw 1
      ];
      final dec32 = decodeTga(
        _buildTga(imageType: 10, width: 4, height: 1, bpp: 32, descriptor: 0x20, payload: rle32),
      );
      expect(dec32, isNotNull);
      expect(dec32!.rgba.sublist(0, 4), [30, 20, 10, 200]);
      expect(dec32.rgba.sublist(12, 16), [60, 50, 40, 100]);
    });

    test('rejects malformed, oversized, color-mapped, and overflowing RLE TGA inputs', () {
      expect(decodeTga(Uint8List(10)), isNull);
      expect(decodeTga(_buildTga(imageType: 2, width: 2, height: 2, bpp: 24, payload: <int>[1, 2, 3])), isNull);
      expect(
        decodeTga(_buildTga(imageType: 2, width: 2, height: 2, bpp: 24, colorMapType: 1, payload: Uint8List(12))),
        isNull,
      );
      expect(
        decodeTga(_buildTga(imageType: 2, width: 2049, height: 1, bpp: 24, payload: Uint8List(2049 * 3))),
        isNull,
      );
      // RLE run count (5) exceeds total pixels (2)
      expect(
        decodeTga(_buildTga(imageType: 10, width: 2, height: 1, bpp: 24, payload: <int>[0x84, 0, 0, 255])),
        isNull,
      );
    });
  });

  group('DDS decoder', () {
    test('decodes DXT1, DXT3, DXT5, and uncompressed BGRA32 DDS', () {
      final dxt1Block = <int>[0x00, 0xF8, 0x1F, 0x00, 0xE4, 0x00, 0x00, 0x00];
      final dec1 = decodeDds(_buildDds(width: 4, height: 4, pfFlags: 0x04, fourCc: 0x31545844, payload: dxt1Block));
      expect(dec1, isNotNull);
      expect(dec1!.rgba.sublist(0, 8), [255, 0, 0, 255, 0, 0, 255, 255]);

      final dxt3Block = <int>[
        0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0xF8, 0x1F, 0x00, 0xE4, 0x00, 0x00, 0x00,
      ];
      final dec3 = decodeDds(_buildDds(width: 4, height: 4, pfFlags: 0x04, fourCc: 0x33545844, payload: dxt3Block));
      expect(dec3, isNotNull);
      expect(dec3!.rgba.sublist(0, 8), [255, 0, 0, 0, 0, 0, 255, 255]);

      final dxt5Block = <int>[
        200, 100, 0x88, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xE0, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      ];
      final dec5 = decodeDds(_buildDds(width: 4, height: 4, pfFlags: 0x04, fourCc: 0x35545844, payload: dxt5Block));
      expect(dec5, isNotNull);
      expect(dec5!.rgba.sublist(0, 8), [0, 255, 0, 200, 0, 255, 0, 100]);

      final rawBgra = _buildDds(
        width: 2,
        height: 1,
        pfFlags: 0x41,
        fourCc: 0,
        bitCount: 32,
        rMask: 0x00FF0000,
        gMask: 0x0000FF00,
        bMask: 0x000000FF,
        aMask: 0xFF000000,
        payload: <int>[30, 20, 10, 240, 60, 50, 40, 120],
      );
      final decRaw = decodeDds(rawBgra);
      expect(decRaw, isNotNull);
      expect(decRaw!.rgba, [10, 20, 30, 240, 40, 50, 60, 120]);
    });

    test('rejects invalid and truncated DDS inputs', () {
      expect(decodeDds(Uint8List(64)), isNull);
      final bad = _buildDds(width: 4, height: 4, pfFlags: 0x04, fourCc: 0x31545844, payload: Uint8List(4));
      expect(decodeDds(bad), isNull);
    });
  });

  group('IWI decoder (CoD 2 v5 / CoD 4 v6)', () {
    test('decodes v5 DXT1 nomipmaps and v6 DXT5 with mipmap chain', () {
      final dxt1Block = <int>[0x00, 0xF8, 0x1F, 0x00, 0xE4, 0x00, 0x00, 0x00];
      final v5 = decodeIwi(_buildIwi(version: 5, format: 0x0B, width: 4, height: 4, mip0Payload: dxt1Block));
      expect(v5, isNotNull);
      expect(v5!.rgba.sublist(0, 8), [255, 0, 0, 255, 0, 0, 255, 255]);

      final dxt5Block = <int>[
        200, 100, 0x88, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xE0, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      ];
      final v6 = decodeIwi(
        _buildIwi(version: 6, format: 0x0D, width: 4, height: 4, flags: 0x00, smallerMipBytes: 32, mip0Payload: dxt5Block),
      );
      expect(v6, isNotNull);
      expect(v6!.rgba.sublist(0, 8), [0, 255, 0, 200, 0, 255, 0, 100]);
    });

    test('rejects unsupported IWI versions, cubemaps, and truncated buffers', () {
      final dxt1 = Uint8List(8);
      expect(decodeIwi(_buildIwi(version: 8, format: 0x0B, width: 4, height: 4, mip0Payload: dxt1)), isNull);
      expect(decodeIwi(_buildIwi(version: 6, format: 0x0B, width: 4, height: 4, flags: 0x04, mip0Payload: dxt1)), isNull);
      expect(decodeIwi(Uint8List(20)), isNull);
    });
  });

  group('CS2 vtex_c PNG extraction, encoded dimensions, and downsampleRgba', () {
    test('extracts valid embedded PNG from vtex_c and rejects malformed/truncated payloads', () {
      final png = _minimalPng(640, 360);
      final wrapped = BytesBuilder()
        ..add(Uint8List(128)) // fake Source 2 resource header
        ..add(png)
        ..add(const <int>[0xDE, 0xAD, 0xBE, 0xEF]); // trailing bytes after IEND
      final extracted = extractPngFromVtexC(wrapped.takeBytes());
      expect(extracted, isNotNull);
      expect(extracted, png);

      final dims = encodedImageDimensions(extracted!);
      expect(dims, (width: 640, height: 360));

      // Missing IEND -> rejected
      final noIend = Uint8List.sublistView(png, 0, png.length - 12);
      expect(extractPngFromVtexC(noIend), isNull);

      // Corrupt IHDR length -> rejected
      final badIhdr = Uint8List.fromList(png);
      badIhdr[11] = 12;
      expect(extractPngFromVtexC(badIhdr), isNull);
    });

    test('parses JPEG SOF0 dimensions', () {
      final jpeg = Uint8List.fromList(<int>[
        0xFF, 0xD8, // SOI
        0xFF, 0xE0, 0x00, 0x06, 0x4A, 0x46, 0x49, 0x46, // APP0
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x01, 0xE0, 0x02, 0x80, 0x03, 0x01, 0x11, 0x00, // SOF0: 640x480
        0xFF, 0xD9, // EOI
      ]);
      expect(encodedImageDimensions(jpeg), (width: 640, height: 480));
    });

    test('downsampleRgba preserves small images and scales 1024x768 down to 640x480', () {
      final small = DecodedImage(width: 4, height: 2, rgba: Uint8List(4 * 2 * 4));
      expect(identical(downsampleRgba(small, maxEdge: 640), small), isTrue);

      final bigRgba = Uint8List(1024 * 768 * 4);
      for (var i = 0; i < bigRgba.length; i += 4) {
        bigRgba[i] = 40;
        bigRgba[i + 1] = 120;
        bigRgba[i + 2] = 200;
        bigRgba[i + 3] = 255;
      }
      final scaled = downsampleRgba(DecodedImage(width: 1024, height: 768, rgba: bigRgba), maxEdge: 640);
      expect(scaled.width, 640);
      expect(scaled.height, 480);
      expect(scaled.rgba.sublist(0, 4), [40, 120, 200, 255]);
    });

    test('downsampleRgba resamples square textures to targetAspect without upscaling or distorting non-square', () {
      DecodedImage solid(int w, int h) {
        final rgba = Uint8List(w * h * 4);
        for (var i = 0; i < rgba.length; i += 4) {
          rgba[i] = 10;
          rgba[i + 1] = 20;
          rgba[i + 2] = 30;
          rgba[i + 3] = 255;
        }
        return DecodedImage(width: w, height: h, rgba: rgba);
      }

      // 1024x1024 square -> 640x360 at 16/9 and 640x480 at 4/3.
      final cod = downsampleRgba(solid(1024, 1024), maxEdge: 640, targetAspect: 16 / 9);
      expect(cod.width, 640);
      expect(cod.height, 360);
      expect(cod.rgba.sublist(0, 4), [10, 20, 30, 255]);

      final rtcw = downsampleRgba(solid(1024, 1024), maxEdge: 640, targetAspect: 4 / 3);
      expect(rtcw.width, 640);
      expect(rtcw.height, 480);

      // 512x512 square -> 512x288 at 16/9 and 512x384 at 4/3 (no upscale).
      final codSmall = downsampleRgba(solid(512, 512), maxEdge: 640, targetAspect: 16 / 9);
      expect(codSmall.width, 512);
      expect(codSmall.height, 288);

      // 128x128 Q3 stock levelshot -> 128x96 at 4/3 (no upscale).
      final q3 = downsampleRgba(solid(128, 128), maxEdge: 640, targetAspect: 4 / 3);
      expect(q3.width, 128);
      expect(q3.height, 96);

      // Non-square 1024x512 ignores targetAspect and keeps native 2:1 proportion (640x320).
      final nonSquare = downsampleRgba(solid(1024, 512), maxEdge: 640, targetAspect: 4 / 3);
      expect(nonSquare.width, 640);
      expect(nonSquare.height, 320);
    });
  });
}
