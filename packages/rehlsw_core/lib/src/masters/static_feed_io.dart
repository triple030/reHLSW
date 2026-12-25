/// The gzip and isolate parts of the static feed with dart:io.
library;

import 'dart:convert';
import 'dart:io' show GZipCodec;
import 'dart:isolate' show Isolate;
import 'dart:typed_data';

export '../common/gzip_io.dart' show gunzipBounded;

/// The transport of dart:io hands over the body as it came: this program asks for gzip and unpacks it itself.
const bool transportUnpacksGzip = false;

Uint8List gzipBytes(List<int> data, int level) => Uint8List.fromList(GZipCodec(level: level).encode(data));

/// Packs what is added and hands the parts to [out].
ByteConversionSink gzipSink(Sink<List<int>> out, int level) => GZipCodec(level: level).encoder.startChunkedConversion(out);

/// Runs [decode] in a background isolate.
Future<T> runFeedDecode<T>(T Function() decode) => Isolate.run(decode);
