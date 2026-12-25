/// Raw inflate, bounded while unpacking (dart:io): the zip entries of installs (08 G33).
library;

import 'dart:io';
import 'dart:typed_data';

/// The unpacked bytes, or null when broken or longer than [max].
Uint8List? lanInflate(Uint8List packed, int max) {
  final out = BytesBuilder(copy: false);
  var over = false;
  final sink = _Sink((b) {
    if (over || out.length + b.length > max) {
      over = true;
    } else {
      out.add(b);
    }
  });
  try {
    final conv = ZLibDecoder(raw: true).startChunkedConversion(sink);
    for (var i = 0; i < packed.length && !over; i += 1024) {
      conv.add(Uint8List.sublistView(packed, i, i + 1024 > packed.length ? packed.length : i + 1024));
    }
    if (!over) conv.close();
  } on Object {
    return null;
  }
  return over ? null : out.takeBytes();
}


class _Sink implements Sink<List<int>> {
  _Sink(this.f);
  final void Function(List<int>) f;
  @override
  void add(List<int> b) => f(b);
  @override
  void close() {}
}
