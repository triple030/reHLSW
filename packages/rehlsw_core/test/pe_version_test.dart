// 08 G21b: the version of a big program (Arma 3 38 MB, UZDoom 17 MB) comes from its resource section, found through the PE
// section table by bounded seeks; a broken header gives "" and reads nothing past the file.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A PE32+ program of [total] bytes whose resource section at [rsrcAt] holds a FileVersion of [version].
Uint8List bigPe(int total, int rsrcAt, String version, {bool brokenSig = false}) {
  final b = Uint8List(total);
  final d = ByteData.sublistView(b);
  b[0] = 0x4D;
  b[1] = 0x5A;
  const pe = 0x80;
  d.setUint32(0x3C, pe, Endian.little);
  b.setAll(pe, brokenSig ? [0x50, 0x46, 0, 0] : [0x50, 0x45, 0, 0]);
  d.setUint16(pe + 6, 1, Endian.little); // one section
  d.setUint16(pe + 20, 240, Endian.little); // optional header size
  d.setUint16(pe + 24, 0x20B, Endian.little); // PE32+
  const rva = 0x1000, size = 0x400;
  d.setUint32(pe + 24 + 112 + 16, rva, Endian.little);
  d.setUint32(pe + 24 + 112 + 20, size, Endian.little);
  final sec = pe + 24 + 240;
  b.setAll(sec, '.rsrc'.codeUnits);
  d.setUint32(sec + 12, rva, Endian.little);
  d.setUint32(sec + 16, size, Endian.little);
  d.setUint32(sec + 20, rsrcAt, Endian.little);
  final text = 'FileVersion\u0000\u0000$version\u0000';
  var p = rsrcAt + 64;
  for (final c in text.codeUnits) {
    d.setUint16(p, c, Endian.little);
    p += 2;
  }
  return b;
}

void main() {
  test('a 20 MB program: the version from its resource section past the first 16 MB', () {
    final fs2 = MemLibFs()..writeAtomic('/g/arma3_x64.exe', bigPe(20 << 20, 19 << 20, '2.18.152405.0'));
    expect(GameVersions(fs2).fileVersionOf('/g/arma3_x64.exe'), '2.18.152405.0');
    expect(GameVersions(fs2).detectAny('arma3', '/g/arma3_x64.exe'), '2.18.152405');
  });

  test('a broken PE or a section past the end: no version, no read outside the file', () {
    final fs = MemLibFs()
      ..writeAtomic('/g/a.exe', bigPe(1 << 20, 900 << 10, '1.2.3.4', brokenSig: true))
      ..writeAtomic('/g/b.exe', bigPe(64 << 10, (64 << 10) - 512, '1.2.3.4'));
    expect(GameVersions(fs).fileVersionOf('/g/a.exe'), '1.2.3.4'); // small: the whole-file scan still finds it
    expect(GameVersions(fs).resourceSectionOf('/g/a.exe'), isNull);
    expect(GameVersions(fs).resourceSectionOf('/g/b.exe'), isNull);
  });

  test('two and three part versions (Arma 3 2.22, UZDoom 5.0.3)', () {
    final fs = MemLibFs()
      ..writeAtomic('/g/a.exe', bigPe(20 << 20, 19 << 20, '2.22'))
      ..writeAtomic('/g/u.exe', bigPe(17 << 20, 16 << 20, '5.0.3'));
    expect(GameVersions(fs).fileVersionOf('/g/a.exe'), '2.22');
    expect(GameVersions(fs).detectAny('doom', '/g/u.exe'), '5.0.3');
  });
}
