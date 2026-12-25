/// A safety bound that cut data says so (16 X90c): budgets are goals, so a bound sits where no plausible real case
/// reaches it, and a hit is worth a line in the program's log.
library;

abstract final class BoundLog {
  /// Where the lines go (the program: errors.log); null: nowhere.
  static void Function(String line)? sink;

  /// Lines of one bound per run: a hostile list cannot fill the log.
  static const int maxLines = 20;

  static final Map<String, int> _said = <String, int>{};

  /// [bound] cut data: [what] says how much. Never throws.
  static void hit(String bound, String what) {
    final n = (_said[bound] ?? 0) + 1;
    _said[bound] = n;
    if (n > maxLines) return;
    try {
      sink?.call('Bound reached: $bound: $what${n == maxLines ? ' (line $maxLines of this bound, no more this run)' : ''}');
    } on Object {
      // a log that cannot be written stops nothing
    }
  }

  /// Tests: the counts start again.
  static void reset() => _said.clear();
}
