import 'dart:convert';
import 'dart:io' show Platform;

import '../common/clock.dart';
import '../common/fs.dart';
import '../common/log.dart';
import '../common/versions.dart';
import 'flow.dart';
import 'updater.dart';

enum GuardPhase { pending, trying, notes, back }

enum GuardKind {
  /// Nothing to do.
  normal,

  /// This start is the try: confirm once the windows are up, roll back on a crash.
  trying,

  /// Confirmed before, What's New not shown yet.
  notes,

  /// The old file is back: start it (--restart) and end this process.
  rolledBack,

  /// The old version runs again after a roll back: tell the user once.
  back,
}

class GuardOutcome {
  const GuardOutcome(this.kind, [this.from = '', this.to = '']);
  final GuardKind kind;
  final String from, to;
}

class _State {
  const _State(this.phase, this.from, this.to, this.exe, this.tries);
  final GuardPhase phase;
  final String from, to, exe;
  final int tries;
  _State withPhase(GuardPhase p, {int? tries}) => _State(p, from, to, exe, tries ?? this.tries);
}

/// The start guard after a self update (14 U23 to U32): the new version must confirm its start or the old one comes back.
/// Files in the data folder: update-state.txt, update-list.json, update-bad.txt.
class UpdateGuard {
  UpdateGuard({required this.fs, required this.dataDir, required this.exe, required this.clock, this.log, bool? windows})
      : _windows = windows ?? Platform.isWindows;

  final Fs fs;
  final String dataDir, exe;
  final Clock clock;
  final Log? log;
  final bool _windows;
  bool get isWindows => _windows;

  static const int maxTries = 3, maxStateFile = 4096, maxBadVersions = 10, maxList = 64 * 1024;
  static const Duration confirmAfter = Duration(seconds: 10);
  static const String rolledBackTitle = 'The new version did not start. The old one is back.';
  static const String rolledBackLine = 'It is not offered again automatically.';
  static const String badVersionLine = UpdateFlow.badVersionLine;

  String get stateFile => joinPath(dataDir, 'update-state.txt');
  String get listFile => joinPath(dataDir, 'update-list.json');
  String get badFile => joinPath(dataDir, 'update-bad.txt');
  String get _old => '$exe.old';
  String get _bad => '$exe.bad';

  static bool _rooted(String p) => p.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(p) || p.startsWith(r'\\');
  static bool _control(String s) => s.codeUnits.any((c) => c < 0x20 || (c >= 0x7F && c <= 0x9F));

  /// After a good swap (old version): the new one must confirm its start (U24). [list]: the signed list, may be empty.
  void begin(String from, String to, String list) {
    if (!Version.valid(from) || !Version.valid(to) || exe.isEmpty || _control(exe)) return;
    try {
      fs.mkdirs(dataDir);
      if (list.isNotEmpty && list.length <= maxList) {
        fs.writeAtomic(listFile, utf8.encode(list));
      } else {
        fs.delete(listFile);
      }
    } on Object {
      // the notes are lost, the guard still runs
    }
    _save(_State(GuardPhase.pending, from, to, exe, 0));
  }

  /// Clears pending guard state when launching the update failed before exit.
  void cancel() => _clear();

  /// At start, after the instance lock and before any window (U25).
  Future<GuardOutcome> atStart(String current) async {
    final s = _load();
    if (s == null || !_sameExe(s.exe)) return const GuardOutcome(GuardKind.normal);
    switch (s.phase) {
      case GuardPhase.pending when s.to == current:
        _save(s.withPhase(GuardPhase.trying, tries: s.tries + 1));
        return GuardOutcome(GuardKind.trying, s.from, s.to);
      case GuardPhase.trying when s.to == current:
        return await _rollBack(s) ? GuardOutcome(GuardKind.rolledBack, s.from, s.to) : const GuardOutcome(GuardKind.normal);
      case GuardPhase.notes when s.to == current:
        return GuardOutcome(GuardKind.notes, s.from, s.to);
      case GuardPhase.back when s.from == current:
        _markBad(s.to);
        _clear();
        return GuardOutcome(GuardKind.back, s.from, s.to);
      default:
        _clear(); // another version than the state expects (replaced by hand): forget it
        return const GuardOutcome(GuardKind.normal);
    }
  }

  /// 10 s after the windows are up (U26): trying becomes notes, `.old` goes. True = it was the try.
  bool confirm(String current) {
    final s = _load();
    if (s == null || s.phase != GuardPhase.trying || s.to != current || !_sameExe(s.exe)) return false;
    _save(s.withPhase(GuardPhase.notes));
    _tryDelete(_old);
    return true;
  }

  /// A clean end before the confirmation (U27): the next start tries again, at most 3 tries in all.
  void interrupted(String current) {
    final s = _load();
    if (s != null && s.phase == GuardPhase.trying && s.to == current && _sameExe(s.exe) && s.tries < maxTries) {
      _save(s.withPhase(GuardPhase.pending));
    }
  }

  /// A terminating crash while trying (U28): the old file comes back at once. True = rolled back.
  Future<bool> crashed(String current) async {
    final s = _load();
    return s != null && s.phase == GuardPhase.trying && s.to == current && _sameExe(s.exe) && await _rollBack(s);
  }

  /// What's New (U33): the version updated from and the signed list, once; the state is cleared.
  ({String? from, String? list}) takeNotes(String current) {
    final s = _load();
    if (s == null || s.phase != GuardPhase.notes || s.to != current || !_sameExe(s.exe)) return (from: null, list: null);
    final b = fs.read(listFile, max: maxList);
    _clear();
    return (from: s.from, list: b == null ? null : utf8.decode(b, allowMalformed: true));
  }

  /// The old file stays while the try runs (U32).
  bool get holds {
    final s = _load();
    return s != null && (s.phase == GuardPhase.pending || s.phase == GuardPhase.trying) && _sameExe(s.exe);
  }

  /// A version that did not start is offered only when the user looks himself (U31).
  bool shouldOffer(String version, {required bool manual}) => manual || !isBad(version);
  bool isBad(String version) => _badVersions().contains(version);

  List<String> _badVersions() {
    final size = fs.size(badFile);
    if (size == null || size > maxStateFile) return [];
    final b = fs.read(badFile, max: maxStateFile);
    if (b == null) return [];
    return const LineSplitter().convert(utf8.decode(b, allowMalformed: true)).map((l) => l.trim()).where(Version.valid).take(maxBadVersions).toList();
  }

  void _markBad(String version) {
    if (!Version.valid(version)) return;
    final all = _badVersions()
      ..remove(version)
      ..insert(0, version);
    try {
      fs.writeAtomic(badFile, utf8.encode('${all.take(maxBadVersions).join('\n')}\n'));
    } on Object {
      // the dialog still tells the user
    }
  }

  /// The running (new) file moves to `.bad`, `.old` takes its name (U29); without a non empty `.old` the state is cleared (no loop).
  Future<bool> _rollBack(_State s) async {
    if ((fs.size(_old) ?? 0) == 0) {
      log?.line('Update: no old program file to go back to');
      _clear();
      return false;
    }
    _tryDelete(_bad);
    if (!await Updater.retry(clock, () => fs.move(exe, _bad))) {
      log?.line('Update: the new program file could not move aside');
      _clear();
      return false;
    }
    if (!await Updater.retry(clock, () => fs.move(_old, exe))) {
      await Updater.retry(clock, () => fs.move(_bad, exe));
      log?.line('Update: the old program file could not take its place');
      _clear();
      return false;
    }
    _save(s.withPhase(GuardPhase.back));
    log?.line('Update: ${s.to} did not start, ${s.from} is back');
    return true;
  }

  String _norm(String p) {
    final n = p.replaceAll(r'\', '/');
    return _windows ? n.toLowerCase() : n;
  }

  bool _sameExe(String other) => exe.isNotEmpty && _norm(other) == _norm(exe);

  _State? _load() {
    final size = fs.size(stateFile);
    if (size == null || size > maxStateFile) return null;
    final b = fs.read(stateFile, max: maxStateFile);
    if (b == null) return null;
    final d = <String, String>{};
    for (final l in const LineSplitter().convert(utf8.decode(b, allowMalformed: true))) {
      final e = l.indexOf('=');
      if (e > 0) d[l.substring(0, e).trim()] = l.substring(e + 1).trim();
    }
    final phase = GuardPhase.values.where((p) => p.name == (d['phase'] ?? '').toLowerCase()).firstOrNull;
    final from = d['from'] ?? '', to = d['to'] ?? '', exePath = d['exe'] ?? '';
    if (phase == null || !Version.valid(from) || !Version.valid(to) || exePath.isEmpty || !_rooted(exePath)) return null;
    final tries = int.tryParse(d['tries'] ?? '') ?? 0;
    return _State(phase, from, to, exePath, tries.clamp(0, 99));
  }

  void _save(_State s) {
    try {
      fs.mkdirs(dataDir);
      fs.writeAtomic(stateFile, utf8.encode('phase=${s.phase.name}\nfrom=${s.from}\nto=${s.to}\nexe=${s.exe}\ntries=${s.tries}\n'));
    } on Object catch (e) {
      log?.line('Update state: $e');
    }
  }

  void _clear() {
    _tryDelete(stateFile);
    _tryDelete(listFile);
  }

  void _tryDelete(String f) {
    try {
      fs.delete(f);
    } on Object {
      // left for the next start
    }
  }
}
