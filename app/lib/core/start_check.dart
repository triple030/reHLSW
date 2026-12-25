import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'join.dart';

/// The launcher of every check run (16 X100): each start the program asks for goes into [logFile] as one JSON line.
/// A link is never opened and nothing starts with administrator rights. A program starts only with [startsInside]
/// (`--start-log=FILE`, tools/app/start_check.ps1) and only when it lies in the folder of that file (the recorder
/// that stands in for a game there), so a check run never starts a real game.
class CheckLauncher implements PidLauncher {
  CheckLauncher(this.inner, this.logFile, {this.startsInside = false});

  final PidLauncher inner;

  /// null: nothing is written (and nothing starts).
  final String? logFile;
  final bool startsInside;

  @override
  int? get lastPid => inner.lastPid;

  /// One line of the log.
  static void write(String? logFile, Map<String, Object?> line) {
    if (logFile == null || logFile.isEmpty) {
      return;
    }
    try {
      File(logFile).writeAsStringSync('${jsonEncode(line)}\n', mode: FileMode.append, flush: true);
    } on FileSystemException {
      // a check run without its folder records nothing
    }
  }

  bool _inside(String file) {
    // `..` parts are resolved first: a path that climbs out of the folder is not inside it
    String norm(String p) => p.replaceAll('/', r'\').toLowerCase();
    String clean(String p) => File(p).absolute.uri.normalizePath().toFilePath(windows: Platform.isWindows);
    final root = norm(clean(File(logFile!).absolute.parent.path));
    return norm(clean(file)).startsWith('$root\\');
  }

  @override
  Future<String?> start(LaunchSpec spec) async {
    final real = startsInside && logFile != null && spec.shellLine == null && _inside(spec.file);
    write(logFile, <String, Object?>{
      'kind': 'program',
      'file': spec.file,
      'args': spec.args,
      'workDir': spec.workDir,
      if (spec.shellLine != null) 'shellLine': spec.shellLine,
      'started': real,
    });
    return real ? inner.start(spec) : null;
  }

  @override
  Future<String?> open(String url) async {
    write(logFile, <String, Object?>{'kind': 'link', 'url': url, 'started': false});
    return null;
  }
}
