/// Uninstall (08-library G3): the game folder file by file with progress, in the background. Only folders with the marker
/// file; Remove from library touches nothing (G2). Nothing outside the folder is touched and no script runs (G3a).
library;

import 'dart:async';

import '../common/plain_failure.dart';
import 'library_entry.dart';
import 'library_fs.dart';

class Uninstaller {
  Uninstaller(this.lib);
  final Library lib;
  LibFs get fs => lib.fs;
  static const int maxFiles = 200000;

  /// Work between two turns of the event loop while the folder is listed, summed and sorted (calls, entries / 64).
  static const int _slice = 64;

  static Future<void> _turn() => Future<void>.delayed(Duration.zero);

  /// Every file below [root], folders in depth first order (the files of a folder, then its folders); a turn of the event loop
  /// after every [_slice] units of work.
  Future<List<String>> _allFiles(String root) async {
    final out = <String>[];
    final todo = <(String, int)>[(root, 0)];
    var work = 0;
    while (todo.isNotEmpty) {
      final (dir, depth) = todo.removeLast();
      if (depth > 64 || out.length >= maxFiles) continue;
      final files = fs.files(dir);
      for (final f in files) {
        if (out.length >= maxFiles) break;
        out.add(pjoin(dir, f));
      }
      final dirs = fs.dirs(dir);
      for (var i = dirs.length - 1; i >= 0; i--) {
        todo.add((pjoin(dir, dirs[i]), depth + 1));
      }
      work += 2 + (files.length >> 6) + (dirs.length >> 6);
      if (work >= _slice) {
        work = 0;
        await _turn();
      }
    }
    return out;
  }

  /// [files] by their lower case path, as `sort` with that comparison gives (equal ones keep their order), in runs of
  /// [_slice] x 64 entries merged pair by pair, with a turn of the event loop between the steps.
  static Future<List<String>> _sorted(List<String> files) async {
    const run = _slice * 64;
    final n = files.length;
    final keys = List<String>.filled(n, '');
    for (var i = 0; i < n; i++) {
      keys[i] = files[i].toLowerCase();
      if ((i + 1) % run == 0) await _turn();
    }
    int cmp(int a, int b) {
      final c = keys[a].compareTo(keys[b]);
      return c != 0 ? c : a.compareTo(b);
    }

    var runs = <List<int>>[];
    for (var s = 0; s < n; s += run) {
      final e = s + run < n ? s + run : n;
      runs.add([for (var i = s; i < e; i++) i]..sort(cmp));
      await _turn();
    }
    while (runs.length > 1) {
      final next = <List<int>>[];
      for (var r = 0; r < runs.length; r += 2) {
        if (r + 1 == runs.length) {
          next.add(runs[r]);
          continue;
        }
        final a = runs[r], b = runs[r + 1];
        final m = List<int>.filled(a.length + b.length, 0);
        var x = 0, y = 0, k = 0;
        while (x < a.length || y < b.length) {
          m[k++] = y >= b.length || (x < a.length && cmp(a[x], b[y]) <= 0) ? a[x++] : b[y++];
          if (k % run == 0) await _turn();
        }
        next.add(m);
        await _turn();
      }
      runs = next;
    }
    return [for (final i in runs.isEmpty ? const <int>[] : runs.first) files[i]];
  }

  /// Uninstall with progress (share 0..1 and a short text) and one log line per removed folder; it yields between files so the
  /// windows stay usable, and stops between files when [cancelled] says so (GD9b). The marker goes last (GD9a): a stop leaves
  /// the entry, marked unfinished (G8), with a folder Uninstall still takes. null = done, else the reason.
  Future<String?> uninstall(String id, {void Function(double, String)? progress, void Function(String)? log, bool Function()? cancelled}) async {
    final g = lib.byId(id);
    if (g == null) return 'Not in the library.';
    final say = log ?? (String _) {};
    String? stop(String why) {
      g.incomplete = true;
      lib.save();
      say(why);
      return why;
    }

    var deletedGameFolder = false;
    try {
      progress?.call(0, 'Preparing...');
      final isManagedGame = !g.manual && lib.folderDeletable(g);
      say('Folder: ${g.path}');
      if (isManagedGame) {
        final targetDir = g.path;
        final marker = pjoin(targetDir, gameMarker);
        final listed = await _allFiles(targetDir)
          ..removeWhere((f) => f == marker);
        final files = await _sorted(listed);
        var total = 0;
        for (var i = 0; i < files.length; i++) {
          total += fs.size(files[i]) ?? 0;
          if ((i + 1) % (_slice * 8) == 0) await _turn();
        }
        var done = 0, n = 0, curN = 0, curBytes = 0;
        String? cur;
        void flush() {
          if (cur != null) say('Removed ${cur == '(main folder)' ? targetDir : pjoin(targetDir, cur)}  ($curN files, ${(curBytes / 1048576).toStringAsFixed(1)} MB)');
          curN = 0;
          curBytes = 0;
        }

        for (final f in files) {
          if (cancelled?.call() ?? false) {
            flush();
            return stop('Cancelled.');
          }
          final len = fs.size(f) ?? 0;
          final rel = f.substring(targetDir.length).replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');
          final parts = rel.split('/');
          final key = parts.length <= 1 ? '(main folder)' : parts.take(parts.length - 1 < 2 ? parts.length - 1 : 2).join('/');
          if (key != cur) {
            flush();
            cur = key;
            progress?.call(total == 0 ? 0 : done / total, 'Removing $key');
          }
          try {
            fs.delete(f);
          } on Object {
            flush();
            return stop('Could not delete $f: it is in use or protected. Close the game and try again.');
          }
          done += len;
          curN++;
          curBytes += len;
          if (++n % 200 == 0) {
            progress?.call(total == 0 ? 0 : done / total, 'Removing $key');
            await Future<void>.delayed(Duration.zero);
          }
        }
        flush();
        if (cancelled?.call() ?? false) return stop('Cancelled.');
        try {
          fs.deleteTree(targetDir);
          deletedGameFolder = true;
        } on Object {
          return stop('Could not delete $targetDir: it is in use or protected. Close the game and try again.');
        }
        _cleanupSiblingUndo(g.path);
        say('Removed the game folder ${g.path}');
      }
      progress?.call(1, 'Done');
    } on Object catch (e) {
      logFailure('Uninstall', e);
      return plainFailure(e);
    }
    _forget(g, deletedFolder: deletedGameFolder);
    return null;
  }

  /// Resolves the sibling `<target>.undo` folder left by a locked-DLL commit, or null if [gamePath] is a root or unsafe.
  static String? _siblingUndoDir(String gamePath) {
    var trimmed = gamePath.trim();
    while (trimmed.length > 1 && (trimmed.endsWith('/') || trimmed.endsWith(r'\'))) {
      if (trimmed.length == 3 && trimmed[1] == ':') return null;
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty || trimmed == '/' || trimmed == r'\' || RegExp(r'^[A-Za-z]:$').hasMatch(trimmed)) {
      return null;
    }
    final parent = pdir(trimmed);
    final name = pname(trimmed);
    if (parent.isEmpty || name.isEmpty || name == '.' || name == '..') return null;
    final undo = pjoin(parent, '$name.undo');
    if (pnorm(pdir(undo)) != pnorm(parent)) return null;
    return undo;
  }

  /// Best-effort removal of a leftover sibling `<target>.undo` directory (never follows symlinks or escapes the parent).
  void _cleanupSiblingUndo(String gamePath) {
    final undo = _siblingUndoDir(gamePath);
    if (undo == null || !fs.dirExists(undo)) return;
    final parent = pdir(undo);
    final parentReal = pnorm(fs.realPath(parent));
    final undoReal = pnorm(fs.realPath(undo));
    final parentPrefix = parentReal.endsWith('/') ? parentReal : '$parentReal/';
    if (parentReal.isEmpty || undoReal == parentReal || !undoReal.startsWith(parentPrefix)) return;
    try {
      fs.deleteTree(undo);
    } on Object {
      // Best effort: a still-locked leftover stays for a later attempt without failing the finished uninstall.
    }
  }

  /// The entry and the entries inside the removed folder (a mod such as Team Arena) leave the list.
  void _forget(LibraryEntry g, {required bool deletedFolder}) {
    final root = '${pnorm(g.path)}/';
    final gone = deletedFolder && !g.manual && g.path.isNotEmpty && !fs.dirExists(g.path);
    final idLow = g.id.toLowerCase();
    lib.entries.removeWhere((x) => x.id.toLowerCase() == idLow || gone && x.path.isNotEmpty && '${pnorm(x.path)}/'.startsWith(root));
    lib.aliases.remove(idLow);
    lib.save();
  }
}
