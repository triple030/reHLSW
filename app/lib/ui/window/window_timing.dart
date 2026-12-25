import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'window_trace.dart';

/// 13 S52d: a further window that shows more than [slowMs] after it was asked writes one line (into errors.log, set by
/// main): its kind, the time until it showed, the time until the runner had made it, the slowest frame in between.
/// Local only; nothing of it leaves the computer.
class WindowTiming {
  WindowTiming._();

  /// Where a slow window is told (main: errors.log); null: nowhere.
  static void Function(String line)? log;

  /// Check runs (the UX sweep): every window's times in ms, slow or not; [shown] false: the app never showed it.
  static void Function(String kind, String title, int total, int made, int build, int raster, bool shown)? trace;

  /// The clock in microseconds, the one of the frame timings (tests set their own).
  static int Function() now = () => Timeline.now;

  static const int slowMs = 300;

  /// After a window showed, frames that come this much later still count (frame timings arrive in batches).
  static const Duration settle = Duration(seconds: 1);

  /// A window the app did not show by then is told anyway (the runner shows it by its own limit).
  static const Duration never = Duration(seconds: 2);

  static int? _asked;
  static final Map<int, _Open> _open = <int, _Open>{};
  static final List<(int at, int end, int build, int raster)> _frames = <(int, int, int, int)>[];
  static bool _listening = false;

  /// A window is about to be asked for (the click): kept for the next [opened], unless one was asked under 2 s ago.
  static void asked() {
    final t = now();
    final a = _asked;
    if (a == null || t - a > 2000000) {
      _asked = t;
    }
  }

  /// The runner made view [viewId] of [kind] ([title] its name).
  static void opened(int viewId, String kind, {String title = ''}) {
    _listen();
    final t = now();
    final a = _asked ?? t;
    _asked = null;
    final o = _Open(kind, title, a, t);
    WindowTrace.mark('opened $viewId $kind');
    _open[viewId] = o;
    o.timer = Timer(never, () {
      if (_open.remove(viewId) == o) {
        _tell(o, null);
      }
    });
  }

  /// View [viewId] is shown (uncloaked by the app).
  static void shown(int viewId) {
    WindowTrace.mark('shown $viewId');
    final o = _open.remove(viewId);
    if (o == null) {
      return;
    }
    o.timer?.cancel();
    final at = now();
    final slow = at - o.asked > slowMs * 1000;
    if (!slow && trace == null) {
      return;
    }
    // frame timings come in batches: the line waits for those of the frames up to the show
    Timer(settle, () => _tell(o, at, slow: slow));
  }

  static void _tell(_Open o, int? shownAt, {bool slow = true}) {
    final end = shownAt ?? now();
    var build = 0, raster = 0;
    // every frame that ran while the window opened, also one begun just before it was asked (13 S52d)
    for (final (at, fin, b, r) in _frames) {
      if (fin >= o.asked && at <= end) {
        if (r > raster) {
          raster = r;
        }
        if (b > build) {
          build = b;
        }
      }
    }
    final name = o.title.isEmpty ? o.kind : '${o.title} (${o.kind})';
    final total = (end - o.asked) ~/ 1000, made = (o.made - o.asked) ~/ 1000;
    final frames = raster == 0 && build == 0 ? 'no frame timings' : 'slowest frame build ${build ~/ 1000} ms, raster ${raster ~/ 1000} ms';
    final what = shownAt == null ? 'not shown by the app after $total ms' : 'shown after $total ms';
    trace?.call(o.kind, o.title, total, made, build ~/ 1000, raster ~/ 1000, shownAt != null);
    if (!slow) {
      return;
    }
    log?.call('Slow window: $name $what; made by the runner after $made ms; $frames.');
  }

  static void _listen() {
    if (_listening) {
      return;
    }
    _listening = true;
    SchedulerBinding.instance.addTimingsCallback((List<ui.FrameTiming> l) {
      for (final f in l) {
        _frames.add((
          f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
          f.timestampInMicroseconds(ui.FramePhase.rasterFinish),
          f.buildDuration.inMicroseconds,
          f.rasterDuration.inMicroseconds,
        ));
      }
      if (_frames.length > 240) {
        _frames.removeRange(0, _frames.length - 240);
      }
    });
  }

  /// Forgets everything (tests).
  @visibleForTesting
  static void reset() {
    for (final o in _open.values) {
      o.timer?.cancel();
    }
    _open.clear();
    _frames.clear();
    _asked = null;
  }

  /// A frame of the past (tests): at [at], built in [build], drawn in [raster] (microseconds).
  @visibleForTesting
  static void debugFrame(int at, int build, int raster) => _frames.add((at, at + build + raster, build, raster));
}

class _Open {
  _Open(this.kind, this.title, this.asked, this.made);
  final String kind, title;
  final int asked, made;
  Timer? timer;
}
