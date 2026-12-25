/// The gzip and isolate parts of the static feed in a browser: fetch() unpacks by itself, everything else runs in place.
library;

import 'dart:convert';
import 'dart:typed_data';

/// The browser unpacks a `content-encoding: gzip` answer before the program sees it (the header stays), and it
/// forbids the program to set accept-encoding.
const bool transportUnpacksGzip = true;

/// No unpacker on the web: a body that is still packed is refused.
Uint8List? gunzipBounded(Uint8List packed, int maxBytes) => null;

/// Feeds are written by the desktop tools only.
Uint8List gzipBytes(List<int> data, int level) => throw UnsupportedError('No gzip packer on the web.');

/// Feeds are written by the desktop tools only.
ByteConversionSink gzipSink(Sink<List<int>> out, int level) => throw UnsupportedError('No gzip packer on the web.');

/// No isolates on the web: runs in place.
Future<T> runFeedDecode<T>(T Function() decode) async => decode();
