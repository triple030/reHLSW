/// Bounded gzip decompression on dart:io (defeats gzip bombs).
library;

import 'dart:io' show RawZLibFilter;
import 'dart:typed_data';

/// Unpacks gzip data, at most [maxBytes]; null when it is broken, non-gzip, or larger.
Uint8List? gunzipBounded(Uint8List packed, int maxBytes) {
  if (maxBytes <= 0 || packed.length < 18 || packed[0] != 0x1f || packed[1] != 0x8b) return null;
  final filter = RawZLibFilter.inflateFilter(gzip: true);
  final out = BytesBuilder(copy: false);
  bool drain({required bool end}) {
    while (true) {
      final chunk = filter.processed(flush: false, end: end);
      if (chunk == null) return true;
      if (out.length + chunk.length > maxBytes) return false;
      out.add(chunk);
    }
  }

  try {
    const step = 16384;
    for (var off = 0; off < packed.length; off += step) {
      final end = off + step > packed.length ? packed.length : off + step;
      filter.process(packed, off, end);
      if (!drain(end: false)) return null;
    }
    if (!drain(end: true)) return null;
    return out.takeBytes();
  } on Object {
    return null;
  }
}
