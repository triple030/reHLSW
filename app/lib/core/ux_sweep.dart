import 'dart:io';

/// Check runs for automated window timing: `--ux-log=FILE` takes one line for every further window
/// (kind, title, time until it showed, time until the runner made it, slowest frame build and raster) and the memory
/// at the end, `--ux-repeat=N` opens the state of `--show=` N times (every further window closed in between), and
/// `--ux-busy` streams made-up rows into the list meanwhile (nothing on the wire). Never in normal runs.
abstract final class UxSweep {
  /// How often the state of `--show=` opens.
  static int repeat = 1;

  static File? _log;

  static bool get on => _log != null;

  static void start(String path) {
    _log = File(path);
    try {
      _log!.writeAsStringSync('');
    } on FileSystemException {
      _log = null;
    }
  }

  /// One tab separated line.
  static void line(List<Object> cells) {
    try {
      _log?.writeAsStringSync('${cells.join('\t')}\n', mode: FileMode.append, flush: true);
    } on FileSystemException {
      // nowhere to write
    }
  }
}
