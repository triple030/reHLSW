/// Running time that only goes forward (05 L32a): how long something lasts (a double click, a typed word, a kept
/// answer) is never measured by the system clock, which can be set back or forward while the program runs.
library;

final Stopwatch _run = Stopwatch()..start();

/// The time since the program started.
Duration monoNow() => _run.elapsed;

/// The same in milliseconds.
int monoMs() => _run.elapsedMilliseconds;
