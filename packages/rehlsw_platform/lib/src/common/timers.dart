import 'dart:async';

import 'clock.dart';

/// A planned call; cancel stops it.
abstract class TimerHandle {
  void cancel();
  bool get active;
}

/// Timers for every schedule of the platform, injectable for tests.
abstract class Timers {
  TimerHandle after(Duration d, void Function() f);

  /// First call after [first], then every [period] until cancelled.
  TimerHandle every(Duration first, Duration period, void Function() f) {
    final h = _Repeat();
    void arm(Duration d) {
      h.inner = after(d, () {
        if (h.cancelled) return;
        f();
        if (!h.cancelled) arm(period);
      });
    }

    arm(first);
    return h;
  }
}

class _Repeat implements TimerHandle {
  TimerHandle? inner;
  bool cancelled = false;
  @override
  void cancel() {
    cancelled = true;
    inner?.cancel();
  }

  @override
  bool get active => !cancelled && (inner?.active ?? false);
}

class _RealHandle implements TimerHandle {
  _RealHandle(this.t);
  final Timer t;
  @override
  void cancel() => t.cancel();
  @override
  bool get active => t.isActive;
}

/// dart:async timers.
class RealTimers extends Timers {
  RealTimers();
  @override
  TimerHandle after(Duration d, void Function() f) => _RealHandle(Timer(d, f));
}

class _FakeHandle implements TimerHandle {
  _FakeHandle(this.due, this.f, this.seq);
  final int due, seq;
  final void Function() f;
  bool done = false;
  @override
  void cancel() => done = true;
  @override
  bool get active => !done;
}

/// Timers that fire only when [advance] moves the fake clock past them, in time order.
class FakeTimers extends Timers {
  FakeTimers(this.clock);
  final FakeClock clock;
  final List<_FakeHandle> _q = [];
  int _seq = 0;

  @override
  TimerHandle after(Duration d, void Function() f) {
    final h = _FakeHandle(clock.ticks + d.inMilliseconds, f, _seq++);
    _q.add(h);
    return h;
  }

  int get pending => _q.where((h) => !h.done).length;

  /// Moves the clock by [d], firing every timer that falls due on the way (also ones planned while firing).
  Future<void> advance(Duration d) async {
    final until = clock.ticks + d.inMilliseconds;
    while (true) {
      final due = _q.where((h) => !h.done && h.due <= until).toList()..sort((a, b) => a.due != b.due ? a.due.compareTo(b.due) : a.seq.compareTo(b.seq));
      if (due.isEmpty) break;
      final h = due.first;
      if (h.due > clock.ticks) clock.advance(Duration(milliseconds: h.due - clock.ticks));
      h.done = true;
      h.f();
      await Future<void>.delayed(Duration.zero); // let async work started by the timer run
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (until > clock.ticks) clock.advance(Duration(milliseconds: until - clock.ticks));
    _q.removeWhere((h) => h.done);
  }
}
