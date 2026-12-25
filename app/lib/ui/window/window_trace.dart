import 'dart:developer' show Timeline;

/// Check runs (the UX sweep, `--ux-log`): every further window's opening and show on the clock of the frame timings,
/// so a held frame can be laid beside them (13 S52d, S52g). Off (null) in normal runs: nothing is noted.
abstract final class WindowTrace {
  /// Where a moment goes: what, and when in microseconds.
  static void Function(String what, int at)? sink;

  /// A moment ([what]: a window opened or shown).
  static void mark(String what) => sink?.call(what, Timeline.now);
}
