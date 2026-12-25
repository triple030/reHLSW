import 'dart:typed_data';

import 'package:rehlsw_platform/pure.dart' as plat;

/// A browser has no thread for the cache file: the model writes it through its [plat.Fs].
bool writesCacheAway(plat.Fs fs) => false;

/// No isolates in a browser: parsed in place, in a turn of its own.
Future<T> parseCacheAway<T>(Uint8List slice, T Function(Uint8List slice) parse) => Future<T>(() => parse(slice));

Future<String> writeCacheTemp(String userDir, String path, Uint8List bytes, int seq) => throw UnsupportedError('No files in a browser.');

void commitCacheTemp(String tmp, String path) => throw UnsupportedError('No files in a browser.');

void keepBadCache(String path) {}

void dropCacheTemp(String tmp) {}
