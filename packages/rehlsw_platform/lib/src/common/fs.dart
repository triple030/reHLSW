import 'dart:typed_data';

import 'errors.dart';

/// The file system as the platform uses it: small, synchronous steps, injectable for tests. Paths use `/` or the system separator.
abstract class Fs {
  bool exists(String path);
  bool dirExists(String path);

  /// Size in bytes, null = no such file.
  int? size(String path);

  /// The bytes, or null when the file is missing or larger than [max] (checked before reading).
  Uint8List? read(String path, {int max = 1 << 30});
  void write(String path, List<int> bytes);
  void append(String path, List<int> bytes);

  /// A file written in parts (downloads): created empty, then [FsWriter.add] per chunk.
  FsWriter open(String path);

  /// Temporary file next to it, then a move over the target: a reader sees the old or the new file, never half of one.
  /// When [mode] is set on Unix, permissions are applied before writing bytes.
  void writeAtomic(String path, List<int> bytes, {int? mode});

  /// Moves a file; throws [FsError] (retry set for in use and access errors).
  void move(String from, String to, {bool overwrite = false});
  void copy(String from, String to);

  /// Deletes a file; nothing when it is missing. Throws [FsError] when it cannot.
  void delete(String path);
  void mkdirs(String path);
  void deleteDir(String path);
  void moveDir(String from, String to);

  /// Names (not paths) in a folder, sorted; empty when it does not exist.
  List<String> list(String dir);

  /// A probe file can be written and deleted (13 S6).
  bool writable(String dir, int pid);

  /// Unix file mode of a file (null on Windows or unknown); set it (no op on Windows).
  int? mode(String path);
  void setMode(String path, int mode);

  /// Marks a downloaded file with Windows Mark-of-the-Web (Zone.Identifier ADS). Best-effort no-op elsewhere.
  void markDownloaded(String path, {String? hostUrl});
}

/// A file being written in parts.
abstract class FsWriter {
  void add(List<int> bytes);
  void close();
}

class _MemWriter implements FsWriter {
  _MemWriter(this._fs, this._path);
  final MemFs _fs;
  final String _path;
  final BytesBuilder _b = BytesBuilder();
  @override
  void add(List<int> bytes) {
    _b.add(bytes);
    _fs.files[MemFs.norm(_path)] = _b.toBytes();
  }

  @override
  void close() {}
}

String joinPath(String a, String b) => a.endsWith('/') || a.endsWith(r'\') ? '$a$b' : '$a/$b';
String parentOf(String p) {
  final i = p.replaceAll(r'\', '/').lastIndexOf('/');
  return i <= 0 ? (i == 0 ? '/' : '.') : p.substring(0, i);
}

String baseName(String p) {
  final s = p.replaceAll(r'\', '/');
  return s.substring(s.lastIndexOf('/') + 1);
}

/// A file system in memory for tests: failures can be planned per step.
class MemFs implements Fs {
  final Map<String, Uint8List> files = {};
  final Set<String> dirs = {};
  final Map<String, int> modes = {};
  final Set<String> readOnlyDirs = {};

  /// Planned failures of moves: source path -> remaining failures (retry kind) ; -1 = fails for good (other error).
  final Map<String, int> failMoves = {};
  int moves = 0;

  static String norm(String p) {
    var s = p.replaceAll(r'\', '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  @override
  bool exists(String path) => files.containsKey(norm(path));
  @override
  bool dirExists(String path) {
    final n = norm(path);
    return dirs.contains(n) || files.keys.any((k) => k.startsWith('$n/'));
  }

  @override
  int? size(String path) => files[norm(path)]?.length;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    final b = files[norm(path)];
    return b == null || b.length > max ? null : Uint8List.fromList(b);
  }

  void _checkDir(String path) {
    final d = parentOf(norm(path));
    if (readOnlyDirs.contains(d)) throw FsError('access denied', retry: false);
  }

  @override
  void write(String path, List<int> bytes) {
    _checkDir(path);
    files[norm(path)] = Uint8List.fromList(bytes);
    dirs.add(parentOf(norm(path)));
  }

  @override
  void append(String path, List<int> bytes) => write(path, [...?files[norm(path)], ...bytes]);

  @override
  FsWriter open(String path) {
    write(path, const []);
    return _MemWriter(this, path);
  }

  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    write('$path.tmp', bytes);
    if (mode != null) setMode('$path.tmp', mode);
    move('$path.tmp', path, overwrite: true);
  }

  @override
  void move(String from, String to, {bool overwrite = false}) {
    moves++;
    final f = norm(from), t = norm(to);
    final plan = failMoves[f];
    if (plan != null) {
      if (plan < 0) throw FsError('move failed');
      if (plan > 0) {
        failMoves[f] = plan - 1;
        throw FsError('in use', retry: true);
      }
    }
    final b = files[f];
    if (b == null) throw FsError('$from not found');
    if (!overwrite && files.containsKey(t)) throw FsError('$to exists');
    _checkDir(to);
    files.remove(f);
    files[t] = b;
    final m = modes.remove(f);
    if (m != null) modes[t] = m;
  }

  @override
  void copy(String from, String to) {
    final b = files[norm(from)];
    if (b == null) throw FsError('$from not found');
    write(to, b);
  }

  @override
  void delete(String path) {
    files.remove(norm(path));
  }

  @override
  void mkdirs(String path) {
    dirs.add(norm(path));
  }

  @override
  void deleteDir(String path) {
    final n = norm(path);
    files.removeWhere((k, _) => k == n || k.startsWith('$n/'));
    dirs.removeWhere((k) => k == n || k.startsWith('$n/'));
  }

  @override
  void moveDir(String from, String to) {
    final f = norm(from), t = norm(to);
    if (!dirExists(f)) throw FsError('$from not found');
    if (dirExists(t)) throw FsError('$to exists');
    for (final k in files.keys.where((k) => k.startsWith('$f/')).toList()) {
      files['$t${k.substring(f.length)}'] = files.remove(k)!;
    }
    for (final k in dirs.where((k) => k == f || k.startsWith('$f/')).toList()) {
      dirs.remove(k);
      dirs.add('$t${k.substring(f.length)}');
    }
  }

  @override
  List<String> list(String dir) {
    final n = norm(dir);
    final out = <String>{};
    for (final k in [...files.keys, ...dirs]) {
      if (k.startsWith('$n/')) out.add(k.substring(n.length + 1).split('/').first);
    }
    return out.toList()..sort();
  }

  @override
  bool writable(String dir, int pid) => !readOnlyDirs.contains(norm(dir));
  @override
  int? mode(String path) => modes[norm(path)];
  @override
  void setMode(String path, int mode) => modes[norm(path)] = mode;
  @override
  void markDownloaded(String path, {String? hostUrl}) {}
}
