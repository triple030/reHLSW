/// Process tracking of a started game (07-join-launch J12): the Linux tree from /proc, the Windows job object behind an interface, the watch by name.
library;

import '../query/transport.dart';

/// One /proc/PID/stat line.
class ProcStat {
  const ProcStat(this.pid, this.ppid, this.start, this.state, this.name);
  final int pid, ppid, start;
  final String state, name;
  Map<String, Object?> toJson() => {'pid': pid, 'ppid': ppid, 'start': start, 'state': state, 'name': name};
}

const int procMaxLine = 4096, procMaxName = 64, procMaxRead = 65536, procMaxTracked = 512;

/// One stat line; null when it does not parse. The name in brackets may hold blanks and brackets.
ProcStat? parseProcStat(String? line) {
  if (line == null || line.isEmpty || line.length > procMaxLine) return null;
  final open = line.indexOf('('), close = line.lastIndexOf(')');
  if (open < 1 || close < open || close + 2 >= line.length) return null;
  final pid = int.tryParse(line.substring(0, open).trim());
  if (pid == null) return null;
  final name = line.substring(open + 1, close);
  final f = line.substring(close + 2).split(' ');
  if (f.length < 20 || f[0].length != 1) return null;
  final ppid = int.tryParse(f[1]), start = int.tryParse(f[19]);
  if (ppid == null || start == null) return null;
  return ProcStat(pid, ppid, start, f[0], name.length > procMaxName ? name.substring(0, procMaxName) : name);
}

/// A tracked process: its pid and start time (a reused pid has another).
typedef Tracked = (int, int);

/// Drops gone or reused pids, adds children of tracked ones started after the root; at most 512.
void procStep(Map<int, ProcStat> now, Set<Tracked> tracked, int rootStart) {
  tracked.removeWhere((t) => now[t.$1]?.start != t.$2);
  var added = true;
  while (added && tracked.length < procMaxTracked) {
    added = false;
    final pids = {for (final t in tracked) t.$1};
    for (final s in now.values) {
      if (tracked.length >= procMaxTracked) break;
      if (pids.contains(s.ppid) && s.start >= rootStart && tracked.add((s.pid, s.start))) added = true;
    }
  }
}

/// A tracked process still runs: zombies and the Wine server do not count.
bool procAnyRunning(Map<int, ProcStat> now, Set<Tracked> tracked) => tracked.any((t) {
      final s = now[t.$1];
      return s != null && s.start == t.$2 && s.state != 'Z' && s.state != 'X' && s.name != 'wineserver';
    });

/// The processes of the system now (at most 65536), read by the platform.
typedef ProcSnapshot = Map<int, ProcStat> Function();

/// A Windows job object with the game in it (no limits, breakaway allowed, never kills on close).
abstract class JobObject {
  int activeProcesses();
  void close();
}

/// Follows a started game: job, tree or the process alone.
class ProcessTrack {
  ProcessTrack.job(JobObject this._job)
      : mode = 'job',
        _alone = null,
        _snap = null,
        _rootStart = 0;
  ProcessTrack.tree(int pid, int rootStart, ProcSnapshot this._snap)
      : mode = 'tree',
        _job = null,
        _alone = null,
        _rootStart = rootStart {
    _tree.add((pid, rootStart));
  }
  ProcessTrack.process(bool Function() this._alone)
      : mode = 'process',
        _job = null,
        _snap = null,
        _rootStart = 0;

  final String mode;
  final JobObject? _job;
  final ProcSnapshot? _snap;
  final bool Function()? _alone;
  final int _rootStart;
  final Set<Tracked> _tree = {};
  Set<Tracked> get tracked => _tree;

  bool alive() {
    try {
      if (_job != null) return _job.activeProcesses() > 0;
      if (_snap != null) {
        final s = _snap();
        procStep(s, _tree, _rootStart);
        return procAnyRunning(s, _tree);
      }
      return _alone?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  void dispose() => _job?.close();
}

/// Watch times (J12).
abstract final class GameWatchTimes {
  static const int jobPollMs = 2000, namePollMs = 5000, nameLoops = 50000, launcherAppearMs = 180000;
}

/// Program names of a game: file names without extension, no doubles (case blind).
List<String> watchNames(Iterable<String> exeFiles) {
  final seen = <String>{};
  final l = <String>[];
  for (final f in exeFiles) {
    final t = f.trim().replaceAll(r'\', '/');
    var n = t.substring(t.lastIndexOf('/') + 1);
    final i = n.lastIndexOf('.');
    if (i > 0) n = n.substring(0, i);
    if (n.isNotEmpty && seen.add(n.toLowerCase())) l.add(n);
  }
  return l;
}

/// Waits while the track runs (2 s), then while one of its names runs (5 s, about 70 hours at most), then [ended] once.
/// [wait]: the wait between two looks (the caller's, so it can call it off; else the clock's delay).
Future<void> followGame(Clock clock, ProcessTrack track, List<String> names, bool Function(String name) running, void Function() ended,
    {Future<void> Function(int ms)? wait}) async {
  final pause = wait ?? clock.delay;
  try {
    while (track.alive()) {
      await pause(GameWatchTimes.jobPollMs);
    }
    for (var i = 0; i < GameWatchTimes.nameLoops && names.any(running); i++) {
      await pause(GameWatchTimes.namePollMs);
    }
  } catch (_) {
    // the end still clears the playing status
  } finally {
    track.dispose();
  }
  ended();
}

/// A start through Steam or a launcher: ended when the game was seen and is gone, or not seen within 3 minutes. Returns when it ended.
Future<void> watchByName(Clock clock, List<String> names, bool Function(String name) running,
    {bool Function()? cancelled, Future<void> Function(int ms)? wait}) async {
  var seen = false;
  final start = clock.nowMs();
  final pause = wait ?? clock.delay;
  while (!(cancelled?.call() ?? false)) {
    await pause(GameWatchTimes.namePollMs);
    if (names.any(running)) {
      seen = true;
    } else if (seen || clock.nowMs() - start >= GameWatchTimes.launcherAppearMs || names.isEmpty) {
      break;
    }
  }
}
