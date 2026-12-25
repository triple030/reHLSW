import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// True when the cache file goes to a real disk: its bytes are then written away from the window's thread.
bool writesCacheAway(plat.Fs fs) => fs is plat.IoFs;

/// Off-thread parse of one cache slice; passes only transferable bytes. [parse] must be a top-level function, so no model
/// or zone context is captured by the Isolate.run closure.
Future<T> parseCacheAway<T>(Uint8List slice, T Function(Uint8List slice) parse) {
  final data = TransferableTypedData.fromList(<Uint8List>[slice]);
  return Isolate.run(() => parse(data.materialize().asUint8List()));
}

/// Off-thread temp file write for servers.cache.json; passes only sendable primitives (never captures model state).
/// The atomic rename into [path] ([commitCacheTemp]) runs on the main isolate after verifying the generation counter.
Future<String> writeCacheTemp(String userDir, String path, Uint8List bytes, int seq) {
  final data = TransferableTypedData.fromList(<Uint8List>[bytes]);
  return Isolate.run(() => _writeCacheTempSync(userDir, path, data, seq));
}

String _writeCacheTempSync(String userDir, String path, TransferableTypedData data, int seq) {
  Directory(userDir).createSync(recursive: true);
  final bytes = data.materialize().asUint8List();
  final tmp = '$path.bg$seq.tmp';
  final f = File(tmp);
  try {
    f.writeAsBytesSync(bytes, flush: true);
    return tmp;
  } on Object {
    dropCacheTemp(tmp);
    rethrow;
  }
}

/// Puts the written temp file in place of the cache file.
void commitCacheTemp(String tmp, String path) => File(tmp).renameSync(path);

/// Moves an unreadable cache file to `.bad`.
void keepBadCache(String path) {
  final existing = File(path);
  if (existing.existsSync()) {
    existing.renameSync('$path.bad');
  }
}

void dropCacheTemp(String tmp) {
  try {
    final f = File(tmp);
    if (f.existsSync()) {
      f.deleteSync();
    }
  } on Object {
    // best-effort temp cleanup
  }
}
