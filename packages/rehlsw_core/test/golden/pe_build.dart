/// Builds small PE32 programs with icon resources for the tests (as tools/oracle/areas08-12/iconexe did with ApplicationIcon):
/// one .rsrc section at file offset 0x1000 with RT_ICON entries 1..n and one RT_GROUP_ICON made from an .ico file.
library;

import 'dart:typed_data';

class _W {
  final BytesBuilder b = BytesBuilder();
  int get length => b.length;
  void u8(int v) => b.addByte(v & 0xFF);
  void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void bytes(List<int> x) => b.add(x);
  void pad(int to) {
    while (b.length < to) {
      b.addByte(0);
    }
  }
}

/// The images of an .ico file with their directory entries (width, height, colors, planes, bits).
List<(List<int>, Uint8List)> icoImages(Uint8List ico) {
  final d = ByteData.sublistView(ico);
  final n = d.getUint16(4, Endian.little);
  return [
    for (var i = 0; i < n; i++)
      (
        ico.sublist(6 + 16 * i, 6 + 16 * i + 8),
        ico.sublist(d.getUint32(6 + 16 * i + 12, Endian.little), d.getUint32(6 + 16 * i + 12, Endian.little) + d.getUint32(6 + 16 * i + 8, Endian.little)),
      )
  ];
}

/// A PE32 program whose icon group holds the images of [ico] in their order; [versionText] goes into the file as UTF-16.
Uint8List buildPe(Uint8List? ico, {String versionText = ''}) {
  const rawAt = 0x1000, rva = 0x1000;
  final imgs = ico == null ? <(List<int>, Uint8List)>[] : icoImages(ico);
  // resource tree: root (2 types) -> type dirs -> name dirs -> lang dirs -> data entries -> data
  final res = _W();
  final nIcons = imgs.length;
  // sizes of the directory parts
  const dirHead = 16, entry = 8, dataEntry = 16;
  final rootSize = dirHead + entry * (ico == null ? 0 : 2);
  final iconTypeAt = rootSize, iconTypeSize = dirHead + entry * nIcons;
  final grpTypeAt = iconTypeAt + iconTypeSize, grpTypeSize = dirHead + entry;
  final nameDirsAt = grpTypeAt + grpTypeSize; // one lang dir per name: n icons + 1 group
  final langDirSize = dirHead + entry;
  final dataEntriesAt = nameDirsAt + langDirSize * (nIcons + 1);
  final dataAt = dataEntriesAt + dataEntry * (nIcons + 1);
  // the group data
  final grp = _W()
    ..u16(0)
    ..u16(1)
    ..u16(nIcons);
  for (var i = 0; i < nIcons; i++) {
    final h = imgs[i].$1;
    grp
      ..u8(h[0])
      ..u8(h[1])
      ..u8(h[2])
      ..u8(h[3])
      ..u16(h[4] | (h[5] << 8))
      ..u16(h[6] | (h[7] << 8))
      ..u32(imgs[i].$2.length)
      ..u16(i + 1);
  }
  final blobs = [for (final x in imgs) x.$2, grp.b.toBytes()];
  final blobAt = <int>[];
  var at = dataAt;
  for (final b in blobs) {
    blobAt.add(at);
    at += (b.length + 3) & ~3;
  }
  void dir(int n) {
    res
      ..u32(0)
      ..u32(0)
      ..u16(0)
      ..u16(0)
      ..u16(0)
      ..u16(n);
  }

  if (ico != null) {
    dir(2);
    res
      ..u32(3)
      ..u32(0x80000000 | iconTypeAt)
      ..u32(14)
      ..u32(0x80000000 | grpTypeAt);
    dir(nIcons);
    for (var i = 0; i < nIcons; i++) {
      res
        ..u32(i + 1)
        ..u32(0x80000000 | (nameDirsAt + langDirSize * i));
    }
    dir(1);
    res
      ..u32(1)
      ..u32(0x80000000 | (nameDirsAt + langDirSize * nIcons));
    for (var i = 0; i <= nIcons; i++) {
      dir(1);
      res
        ..u32(1033)
        ..u32(dataEntriesAt + dataEntry * i);
    }
    for (var i = 0; i <= nIcons; i++) {
      res
        ..u32(rva + blobAt[i])
        ..u32(blobs[i].length)
        ..u32(0)
        ..u32(0);
    }
    for (var i = 0; i < blobs.length; i++) {
      res
        ..pad(blobAt[i])
        ..bytes(blobs[i]);
    }
  } else {
    dir(0);
  }
  res.pad((res.length + 0x1FF) & ~0x1FF);
  final rsrc = res.b.toBytes();
  final f = _W()
    ..bytes([0x4D, 0x5A])
    ..pad(0x3C)
    ..u32(0x80)
    ..pad(0x80)
    ..bytes([0x50, 0x45, 0, 0])
    ..u16(0x14c)
    ..u16(1)
    ..u32(0)
    ..u32(0)
    ..u32(0)
    ..u16(224)
    ..u16(0x0102);
  final opt = f.length;
  f
    ..u16(0x10b)
    ..pad(opt + 96);
  // data directories: export, import, resource
  f
    ..u32(0)
    ..u32(0)
    ..u32(0)
    ..u32(0)
    ..u32(rva)
    ..u32(rsrc.length)
    ..pad(opt + 224);
  f
    ..bytes('.rsrc\x00\x00\x00'.codeUnits)
    ..u32(rsrc.length)
    ..u32(rva)
    ..u32(rsrc.length)
    ..u32(rawAt)
    ..u32(0)
    ..u32(0)
    ..u16(0)
    ..u16(0)
    ..u32(0x40000040);
  if (versionText.isNotEmpty) {
    f.pad(0x400);
    for (final c in versionText.codeUnits) {
      f.u16(c);
    }
  }
  f
    ..pad(rawAt)
    ..bytes(rsrc);
  return f.b.toBytes();
}
