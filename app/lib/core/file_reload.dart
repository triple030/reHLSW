import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';

String _baseName(String path) {
  final sep = Platform.pathSeparator;
  final i = path.lastIndexOf(sep);
  final j = sep == '/' ? i : path.lastIndexOf('/');
  final k = i > j ? i : j;
  return k < 0 ? path : path.substring(k + 1);
}

/// Name, time and size of the files in [dir] that [take] accepts (at most [max], by name): changes when one of them does.
String filesStamp(String dir, bool Function(String name) take, {int max = 500}) {
  final d = Directory(dir);
  if (!d.existsSync()) {
    return '';
  }
  final out = StringBuffer();
  try {
    final files = <(String, File)>[
      for (final e in d.listSync(followLinks: false))
        if (e is File && take(_baseName(e.path))) (e.path, e),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    var first = true;
    for (final (p, f) in files.take(max)) {
      final s = f.statSync();
      if (!first) {
        out.write('|');
      }
      first = false;
      out
        ..write(_baseName(p))
        ..write(':')
        ..write(s.modified.microsecondsSinceEpoch)
        ..write(':')
        ..write(s.size);
    }
  } on FileSystemException {
    return '';
  }
  return out.toString();
}

/// Non-blocking version of [filesStamp] using async directory listing and stat calls.
Future<String> filesStampAsync(String dir, bool Function(String name) take, {int max = 500}) async {
  final d = Directory(dir);
  try {
    if (!await d.exists()) {
      return '';
    }
    final files = <(String, File)>[];
    await for (final e in d.list(followLinks: false)) {
      if (e is File && take(_baseName(e.path))) {
        files.add((e.path, e));
      }
    }
    files.sort((a, b) => a.$1.compareTo(b.$1));
    final out = StringBuffer();
    var first = true;
    for (final (p, f) in files.take(max)) {
      final s = await f.stat();
      if (!first) {
        out.write('|');
      }
      first = false;
      out
        ..write(_baseName(p))
        ..write(':')
        ..write(s.modified.microsecondsSinceEpoch)
        ..write(':')
        ..write(s.size);
    }
    return out.toString();
  } on FileSystemException {
    return '';
  }
}

/// One file's stamp ('' when missing).
String fileStamp(String path) {
  final s = File(path).statSync();
  return s.type == FileSystemEntityType.notFound ? '' : '${s.modified.microsecondsSinceEpoch}:${s.size}';
}

/// Non-blocking version of [fileStamp] using async stat.
Future<String> fileStampAsync(String path) async {
  final s = await File(path).stat();
  return s.type == FileSystemEntityType.notFound ? '' : '${s.modified.microsecondsSinceEpoch}:${s.size}';
}

/// Calls [changed] when [stamp] gives another text than the last time (the game files stamp every 3 s, 01 11c;
/// the language folder after 500 ms, 13 S65). [tick] is driven by a timer of the program, by hand in tests.
class ReloadWatch {
  ReloadWatch(this.stamp, this.changed, {this.asyncStamp})
      : _last = stamp(),
        _initialized = true;

  /// Non-blocking watcher driven by [tickAsync]. If [initial] is omitted, the first [tickAsync] records the baseline.
  ReloadWatch.async(Future<String> Function() stampAsync, this.changed, {String? initial})
      : stamp = (() => initial ?? ''),
        asyncStamp = stampAsync,
        _last = initial ?? '',
        _initialized = initial != null;

  final String Function() stamp;
  final Future<String> Function()? asyncStamp;
  final void Function() changed;
  String _last;
  bool _initialized;
  bool _checking = false;

  /// True while an async stamp check is in flight.
  bool get checking => _checking;

  /// True when something changed (and [changed] ran).
  bool tick() {
    final now = stamp();
    _initialized = true;
    if (now == _last) {
      return false;
    }
    _last = now;
    changed();
    return true;
  }

  /// Non-blocking check: skips overlapping ticks while a previous check is still in flight.
  Future<bool> tickAsync() async {
    if (_checking) {
      return false;
    }
    final fn = asyncStamp;
    if (fn == null) {
      return tick();
    }
    _checking = true;
    try {
      final now = await fn();
      if (!_initialized) {
        _last = now;
        _initialized = true;
        return false;
      }
      if (now == _last) {
        return false;
      }
      _last = now;
      changed();
      return true;
    } finally {
      _checking = false;
    }
  }
}

/// The user's game files read again into [catalog] (01 rule 11c): built on this isolate, taken in one step; [onProblems]
/// gets new problems (the "Game files" window), [onReloaded] lets the windows redraw.
class GameFilesReload {
  GameFilesReload({
    required this.catalog,
    required this.build,
    required this.stamp,
    this.asyncStamp,
    this.onReloaded,
    this.onProblems,
  }) {
    watch = ReloadWatch(stamp, _reload, asyncStamp: asyncStamp);
  }

  final Catalog catalog;
  final Catalog Function() build;
  final String Function() stamp;
  final Future<String> Function()? asyncStamp;
  final void Function()? onReloaded;
  final void Function(List<FileProblem> problems)? onProblems;
  late final ReloadWatch watch;

  static String _key(List<FileProblem> ps) => ps.map((p) => '$p').join('\n');

  void _reload() {
    final before = _key(catalog.problems);
    catalog.reload(build());
    onReloaded?.call();
    final ps = catalog.problems;
    if (ps.isNotEmpty && _key(ps) != before) {
      onProblems?.call(ps);
    }
  }

  /// The stamp of the files the catalog reads from the data folder [data] (`games_user.yml`, `usergames/*.yml`).
  static String userStamp(String data) {
    final sep = Platform.pathSeparator;
    return '${fileStamp('$data${sep}games_user.yml')}|${filesStamp('$data${sep}usergames', (n) => n.toLowerCase().endsWith('.yml'))}';
  }

  /// Non-blocking version of [userStamp] using async file/directory stats.
  static Future<String> userStampAsync(String data) async {
    final sep = Platform.pathSeparator;
    final parts = await Future.wait<String>(<Future<String>>[
      fileStampAsync('$data${sep}games_user.yml'),
      filesStampAsync('$data${sep}usergames', (n) => n.toLowerCase().endsWith('.yml')),
    ]);
    return '${parts[0]}|${parts[1]}';
  }
}
