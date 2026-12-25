/// Time for every schedule and timeout, injectable for tests.
abstract class Clock {
  /// Wall time in UTC.
  DateTime now();

  /// Monotonic milliseconds (never goes back).
  int get ticks;

  Future<void> sleep(Duration d);
}

class SystemClock implements Clock {
  SystemClock();
  final Stopwatch _sw = Stopwatch()..start();
  @override
  DateTime now() => DateTime.now().toUtc();
  @override
  int get ticks => _sw.elapsedMilliseconds;
  @override
  Future<void> sleep(Duration d) => Future<void>.delayed(d);
}

/// A clock that moves only when told (or when slept on).
class FakeClock implements Clock {
  FakeClock([DateTime? start]) : _now = (start ?? DateTime.utc(2026, 11, 27, 8)).toUtc();
  DateTime _now;
  int _ticks = 1000000;
  final List<Duration> slept = [];

  @override
  DateTime now() => _now;
  @override
  int get ticks => _ticks;

  void advance(Duration d) {
    _now = _now.add(d);
    _ticks += d.inMilliseconds;
  }

  @override
  Future<void> sleep(Duration d) async {
    slept.add(d);
    advance(d);
  }
}
