import 'dart:io';

import 'log_redact.dart';

export 'log_redact.dart';

/// Errors of this run into `errors.log` of the user folder (at most 1 MB, then started again), secrets hidden.
class ErrorLog {
  String? path;
  void add(String text) {
    final p = path;
    if (p == null) {
      return;
    }
    try {
      final f = File(p);
      if (FileSystemEntity.isLinkSync(f.path) || FileSystemEntity.isLinkSync(f.parent.path)) {
        return;
      }
      if (f.existsSync() && f.lengthSync() > 1 << 20) {
        f.deleteSync();
      }
      f.writeAsStringSync('${DateTime.now().toIso8601String()} ${redactAll(text)}\n', mode: FileMode.append);
    } on FileSystemException {
      // nowhere to write
    }
  }
}
