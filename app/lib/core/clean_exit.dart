import 'dart:async';

/// The one clean end of the program (13 S43b): tray Exit, File > Exit, IPC quit, update restart, window end. Runs once;
/// a second way out at the same time waits for the same end.
class CleanExit {
  CleanExit({
    this.beforeStop,
    required this.stopServices,
    this.flushFiles,
    required this.saveNow,
    required this.releaseLock,
  });

  /// Async teardown run before services stop, files flush, and lock release.
  final Future<void> Function()? beforeStop;
  final void Function() stopServices;

  /// Ends file writes still running in slices (the server cache, 05 L27c).
  final void Function()? flushFiles;
  final void Function() saveNow;
  final void Function() releaseLock;

  Future<void>? _run;
  bool done = false;

  Future<void> run() => _run ??= _steps();

  Future<void> _steps() async {
    final pre = beforeStop;
    if (pre != null) {
      try {
        await pre();
      } on Object {
        // the next steps still run
      }
    }
    // a step that throws never skips the saves or the lock
    void step(void Function() f) {
      try {
        f();
      } on Object {
        // the next steps still run
      }
    }

    step(stopServices);
    final flush = flushFiles;
    if (flush != null) {
      step(flush);
    }
    step(saveNow);
    step(releaseLock);
    done = true;
  }
}
