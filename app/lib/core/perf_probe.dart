import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui' as dui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'servers_model.dart';

/// Time since `main` started (first frame and event times of [PerfProbe]).
final Stopwatch appClock = Stopwatch()..start();

/// Measurement runs (`--perf=idle|scan|lan|list|hue|resize|options`, tools/perf/measure.ps1): the app drives itself, takes no input and
/// writes one line a second plus events and frame times per phase into `--perf-log=FILE`, then quits after
/// `--perf-quit=N` seconds (or `--perf-after=N` seconds after the scan ended). Never in normal runs.
class PerfProbe {
  PerfProbe._(this._file, this.mode, this.model, this._quit, this._scroll, this._maxFirst, this._game, this._after, this._quitAt);

  final File _file;
  final String mode;
  final ServersModel model;
  final Future<void> Function() _quit;
  final void Function(int first)? _scroll;
  final int Function()? _maxFirst;
  final String _game;
  final int _after, _quitAt;

  /// --perf-open=N: seconds after the start at which --perf=options opens its window.
  int? _openAt;


  /// Phase starts on the clock of the frame timings (timings arrive in batches, so each frame goes by its vsync time).
  final List<(int, String)> _phaseAt = [(0, 'start')];
  final Map<String, List<dui.FrameTiming>> _frames = {};

  /// Lateness of an 8 ms timer per phase (micros): how long input waits behind other work on the UI isolate.
  final Map<String, List<int>> _lag = {};
  final List<String> _actions = [];
  final StringBuffer _buf = StringBuffer();
  Timer? _tick;
  bool _sawScan = false, _ended = false, _quitting = false;
  int _lastRows = -1, _lastAnswered = -1;
  int? _firstRowAt, _lastRowAt, _endAt;

  /// The probe of this run, or null when `--perf=` is not given.
  static PerfProbe? start(
    List<String> args, {
    required ServersModel model,
    required Future<void> Function() quit,
    void Function(int first)? scroll,
    int Function()? maxFirst,
  }) {
    String? arg(String name) => args.where((a) => a.startsWith('--$name=')).map((a) => a.substring(name.length + 3)).firstOrNull;
    final mode = arg('perf');
    final path = arg('perf-log');
    if (mode == null || path == null) {
      return null;
    }
    final p = PerfProbe._(
      File(path),
      mode,
      model,
      quit,
      scroll,
      maxFirst,
      arg('perf-game') ?? 'Quake 3 Arena',
      int.tryParse(arg('perf-after') ?? '') ?? 30,
      (int.tryParse(arg('perf-quit') ?? '') ?? 600).clamp(5, 3600),
    );
    current = p;
    p._openAt = int.tryParse(arg('perf-open') ?? '');
    p._run();
    return p;
  }

  int get _ms => appClock.elapsedMilliseconds;

  /// --perf=resize: the window at step [i] of the drag, 0 to 120 (set by main).
  static void Function(int i)? resizeStep;

  /// --perf=resize with --perf-shot=OUT: the window as drawn mid drag into OUT-TAG.png (set by main).
  static void Function(String tag)? resizeShot;

  /// --perf=hue: one step of the Hue slider (set by main).
  static void Function()? colourStep;

  /// --perf=options: opens Game Options of the --perf-game entry as the Games window does (set by the Servers window).
  static void Function(String title)? openOptions;

  /// --perf=options: then the Games window (a further window that is no dialog).
  static void Function()? openGames;

  /// --perf=options-games: Game Options of the --perf-game entry opened from inside the Games window (set by it).
  static void Function(String title)? openOptionsInGames;

  /// The probe of this run (null in normal runs).
  static PerfProbe? current;

  /// An event of a running probe: a step of opening a window, say (nothing in normal runs).
  static void note(String name) => current?.event(name);

  /// Start steps before the probe runs (ms since main); written as events when a probe starts.
  static final List<(int, String)> _marks = [];

  /// Notes the end of a start step (cheap; at most 32 kept).
  static void mark(String step) {
    if (_marks.length < 32) {
      _marks.add((appClock.elapsedMilliseconds, step));
    }
  }

  void _line(String s) => _buf.writeln('${DateTime.now().millisecondsSinceEpoch}\t$_ms\t$s');

  void _flush() {
    if (_buf.isEmpty) {
      return;
    }
    try {
      _file.writeAsStringSync(_buf.toString(), mode: FileMode.append, flush: true);
    } on FileSystemException {
      // nowhere to write
    }
    _buf.clear();
  }

  void event(String name) {
    _line('E\t$name');
    _flush();
  }

  void phase(String name) {
    _phaseAt.add((Timeline.now, name));
    event('phase $name');
  }

  void _run() {
    try {
      _file.writeAsStringSync('');
    } on FileSystemException {
      return;
    }
    _line('E\tstart $mode');
    for (final (ms, step) in _marks) {
      _buf.writeln('${DateTime.now().millisecondsSinceEpoch}\t$ms\tE\tstep $step');
    }
    SchedulerBinding.instance.addTimingsCallback((l) {
      for (final f in l) {
        final at = f.timestampInMicroseconds(dui.FramePhase.vsyncStart);
        var name = _phaseAt.first.$2;
        for (final (t, n) in _phaseAt) {
          if (t <= at) {
            name = n;
          }
        }
        (_frames[name] ??= []).add(f);
      }
    });
    unawaited(WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) => event('first-frame')));
    final lagSw = Stopwatch()..start();
    var lagAt = 0;
    Timer.periodic(const Duration(milliseconds: 8), (_) {
      final now = lagSw.elapsedMicroseconds;
      final lag = now - lagAt - 8000;
      lagAt = now;
      (_lag[_phaseAt.last.$2] ??= []).add(lag < 0 ? 0 : lag);
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _sample());
    if (mode == 'scan' || mode == 'list') {
      ServersModel.endMicros = <String, int>{};
    }
    Timer(Duration(seconds: _quitAt), () => unawaited(_finish('quit-at')));
    switch (mode) {
      case 'scan' || 'list':
        Timer(const Duration(seconds: 3), () {
          phase('scan');
          model.setTab(ServersTab.internet);
          model.chooseGame(_game);
        });
      case 'hue':
        // the Hue slider dragged: 60 steps a second for 6 s (13 S83), then quit
        Timer(const Duration(seconds: 3), () {
          phase('hue');
          var n = 0;
          Timer.periodic(const Duration(milliseconds: 16), (t) {
            colourStep?.call();
            if (++n >= 360) {
              t.cancel();
              phase('after');
              Timer(const Duration(seconds: 2), () => unawaited(_finish('hue-end')));
            }
          });
        });
      case 'resize':
        // the window dragged at its grip: 60 sizes a second for 4 s (bigger, then smaller), then quit
        Timer(const Duration(seconds: 4), () {
          phase('resize');
          var n = 0;
          Timer.periodic(const Duration(milliseconds: 16), (t) {
            resizeStep?.call(n < 120 ? n : 240 - n);
            // what the user sees while dragging: growing, at the turn, shrinking
            if (n == 60 || n == 119 || n == 180) {
              resizeShot?.call('drag$n');
            }
            if (++n >= 240) {
              t.cancel();
              phase('after');
              Timer(const Duration(milliseconds: 500), () => resizeShot?.call('settled'));
              Timer(const Duration(seconds: 2), () => unawaited(_finish('resize-end')));
            }
          });
        });
      case 'options' || 'options-scan':
        // Game Options opened once as from the Games window: its window, first frame, content, ground (13 S52);
        // options-scan opens it while an Internet scan of Counter-Strike 1.6 runs
        if (mode == 'options-scan') {
          Timer(const Duration(seconds: 2), () {
            model.setTab(ServersTab.internet);
            model.chooseGame('Counter-Strike 1.6');
          });
        }
        Timer(Duration(seconds: _openAt ?? (mode == 'options' ? 4 : 7)), () {
          phase('options');
          event('options-open');
          openOptions?.call(_game);
          Timer(const Duration(seconds: 2), () {
            event('games-open');
            openGames?.call();
          });
          Timer(const Duration(seconds: 4), () {
            phase('after');
            Timer(const Duration(seconds: 2), () => unawaited(_finish('options-end')));
          });
        });
      case 'options-games':
        // the Games window first, then Game Options from inside it (its menu's way), twice: the first and a later open
        Timer(Duration(seconds: _openAt ?? 4), () {
          phase('games');
          event('games-open');
          openGames?.call();
          for (final (i, at) in const [(1, 3), (2, 7)]) {
            Timer(Duration(seconds: at), () {
              phase('options$i');
              event('options-open');
              openOptionsInGames?.call(_game);
            });
          }
          Timer(const Duration(seconds: 11), () {
            phase('after');
            Timer(const Duration(seconds: 2), () => unawaited(_finish('options-end')));
          });
        });
      case 'lan':
        Timer(const Duration(seconds: 3), () {
          phase('scan');
          if (model.tab == ServersTab.lan) {
            unawaited(model.searchLan());
          } else {
            model.setTab(ServersTab.lan);
          }
        });
      default:
        phase('idle');
        // the save at the end of every scan: all kept lists into servers.cache.json
        Timer(const Duration(seconds: 5), () => _timed('saveCache', () => model..saveCache()..flushCache()));
    }
  }

  GameList? get _list => model.tab == ServersTab.lan ? model.lan : model.internetList;

  void _sample() {
    final g = _list;
    final rows = g?.rows.length ?? 0;
    final t = model.net.traffic;
    _line('T\t${ProcessInfo.currentRss}\t$rows\t${model.view.length}\t${g?.scanning ?? false ? 1 : 0}\t${g?.asked ?? 0}\t'
        '${g?.answered ?? 0}\t${g?.listed ?? 0}\t${t?.packetsIn ?? 0}\t${t?.packetsOut ?? 0}\t${t?.bytesIn ?? 0}\t${t?.bytesOut ?? 0}');
    _flush();
    if (mode == 'idle' || _ended) {
      return;
    }
    final answered = g?.answered ?? 0;
    final shown = g?.rows.where((r) => !r.pending).length ?? 0;
    if (shown > 0 && _firstRowAt == null) {
      _firstRowAt = _ms;
      event('first-row');
    }
    if (rows != _lastRows || answered != _lastAnswered) {
      _lastRows = rows;
      _lastAnswered = answered;
      if (shown > 0) {
        _lastRowAt = _ms;
      }
    }
    if (g?.scanning ?? false) {
      _sawScan = true;
    } else if (_sawScan) {
      _ended = true;
      _endAt = _ms;
      event('scan-end rows $rows view ${model.view.length} answered $answered');
      unawaited(_afterScan());
    }
  }

  Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  /// Time of a model step alone (filters and sort, before any frame).
  void _timed(String name, void Function() f) {
    final sw = Stopwatch()..start();
    f();
    final n = model.view.length;
    model.counts;
    _actions.add('$name\t${sw.elapsedMicroseconds}\t$n');
  }

  Future<void> _afterScan() async {
    if (mode == 'list') {
      await _wait(1000);
      phase('sort');
      for (final c in sortColumns) {
        _timed('sort $c', () => model.sortBy(c));
        await _wait(300);
        _timed('sort $c desc', () => model.sortBy(c));
        await _wait(300);
      }
      _timed('sort latency', () => model.sortBy('latency'));
      if (!model.sortAsc) {
        _timed('sort latency asc', () => model.sortBy('latency'));
      }
      await _wait(500);
      phase('filter');
      for (final s in ['S', 'Se', 'Ser', 'Server 1', 'Server 12', 'Server 123', 'Server 12', 'Server 1', '']) {
        _timed('name "$s"', () => model.setFilters(name: s));
        await _wait(200);
      }
      _timed('min players on', () => model.setFilters(minPlayers: 1));
      await _wait(300);
      _timed('min players off', () => model.setFilters(clearMinPlayers: true));
      await _wait(300);
      _timed('map q3dm1', () => model.setFilters(map: 'q3dm1'));
      await _wait(300);
      _timed('map off', () => model.setFilters(map: ''));
      await _wait(500);
      phase('scroll');
      final max = _maxFirst?.call() ?? 0;
      for (var i = 0; i <= 600 && _scroll != null; i++) {
        _scroll(((max * i) / 600).round());
        await SchedulerBinding.instance.endOfFrame;
      }
      for (var i = 600; i >= 0 && _scroll != null; i -= 3) {
        _scroll(((max * i) / 600).round());
        await SchedulerBinding.instance.endOfFrame;
      }
      phase('hold');
      await _wait(_after * 1000);
      await _finish('done');
      return;
    }
    phase('after');
    await _wait(_after * 1000);
    await _finish('done');
  }

  static String _stats(List<int> us) {
    if (us.isEmpty) {
      return '-\t-\t-';
    }
    final s = List.of(us)..sort();
    String at(double q) => (s[((s.length - 1) * q).round()] / 1000).toStringAsFixed(2);
    return '${at(.5)}\t${at(.95)}\t${(s.last / 1000).toStringAsFixed(2)}';
  }

  Future<void> _finish(String why) async {
    if (_quitting) {
      return;
    }
    _quitting = true;
    _tick?.cancel();
    _sample();
    event('finish $why first-row ${_firstRowAt ?? -1} last-row ${_lastRowAt ?? -1} end ${_endAt ?? -1}');
    for (final e in _frames.entries) {
      final f = e.value;
      final slow = f.where((x) => x.totalSpan.inMicroseconds > 16667).length;
      _line('F\t${e.key}\t${f.length}\t$slow\t${_stats([for (final x in f) x.buildDuration.inMicroseconds])}\t'
          '${_stats([for (final x in f) x.rasterDuration.inMicroseconds])}');
    }
    for (final e in _lag.entries) {
      _line('L\t${e.key}\t${e.value.length}\t${_stats(e.value)}');
    }
    for (final a in _actions) {
      _line('A\t$a');
    }
    for (final e in (ServersModel.endMicros ?? const <String, int>{}).entries) {
      _line('A\tscan end ${e.key}\t${e.value}\t0');
    }
    _flush();
    await _quit();
    exit(0);
  }
}
