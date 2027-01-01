/// Files of the library as an interface (08-library): the real one in io.dart, a memory one in testing.dart.
library;

import 'dart:typed_data';

/// The file system the library reads and writes. Every read is bounded by the caller.
abstract class LibFs {
  bool exists(String path);
  bool dirExists(String path);

  /// Size in bytes; null = no such file.
  int? size(String path);

  /// The bytes, or null when missing or larger than [max] (checked before reading).
  Uint8List? read(String path, {required int max});

  /// The first [max] bytes (or fewer), null when missing.
  Uint8List? head(String path, int max);

  /// Names (not paths) of the files and of the folders in [dir]; empty when it does not exist.
  List<String> files(String dir);
  List<String> dirs(String dir);

  /// Written whole: a temporary file, then moved over the old one.
  void writeAtomic(String path, List<int> bytes);
  void mkdirs(String path);

  /// Deletes a folder with everything in it.
  void deleteTree(String path);
  void delete(String path);

  /// Moves a file over [to] (replacing it).
  void move(String from, String to);

  /// A file written in parts (downloads): created empty, then [LibFsWriter.add] per chunk.
  LibFsWriter openWrite(String path);

  /// A file read at any place (a zip of hundreds of MB is never read whole); null when missing.
  LibFsReader? openRead(String path);

  /// The one spelling of an existing path (Windows short names like COUNTE~2 and the case as on disk); the path itself when unknown.
  String realPath(String path);

  /// Marks a downloaded or extracted file with Windows Mark-of-the-Web (Zone.Identifier ADS).
  /// Best-effort on Windows NTFS; no-op on other platforms, filesystems without ADS, or in-memory FS.
  void markDownloaded(String path, {String? hostUrl});
}

/// A [LibFs] wrapper that delegates file operations to [wrappedFs].
abstract interface class WrappingLibFs implements LibFs {
  LibFs get wrappedFs;
}

/// Optional capability for a [LibFs] that can detect symbolic links or reparse points inside a directory.
abstract interface class LinkInspectFs implements LibFs {
  bool hasLinks(String dir);
  bool isLink(String path);
}

/// Unwraps nested [WrappingLibFs] wrappers to return the underlying [LibFs].
LibFs unwrapLibFs(LibFs fs) {
  var cur = fs;
  for (var depth = 0; depth < 16 && cur is WrappingLibFs; depth++) {
    final next = cur.wrappedFs;
    if (identical(next, cur)) break;
    cur = next;
  }
  return cur;
}

abstract class LibFsWriter {
  void add(List<int> bytes);
  void close();
}

/// Bytes at any place of something (a file, or bytes in memory).
abstract class ByteSource {
  int get length;

  /// [n] bytes at [offset], fewer at the end.
  Uint8List read(int offset, int n);
}

abstract class LibFsReader implements ByteSource {
  void close();
}

/// Bytes in memory as a source.
class BytesSource implements ByteSource {
  BytesSource(this.data);
  final Uint8List data;
  @override
  int get length => data.length;
  @override
  Uint8List read(int offset, int n) {
    if (offset < 0 || offset >= data.length || n <= 0) return Uint8List(0);
    return Uint8List.sublistView(data, offset, offset + n > data.length ? data.length : offset + n);
  }
}

/// The separator a path uses (Windows paths keep their backslashes).
String pathSep(String p) => p.contains(r'\') && !p.contains('/') ? r'\' : '/';

/// [a] and [b] joined with the separator of [a].
String pjoin(String a, String b) {
  if (a.isEmpty) return b;
  final s = pathSep(a);
  final bb = s == r'\' ? b.replaceAll('/', r'\') : b;
  return a.endsWith('/') || a.endsWith(r'\') ? '$a$bb' : '$a$s$bb';
}

/// The folder of a path ("" when none).
String pdir(String p) {
  final i = p.lastIndexOf(RegExp(r'[\\/]'));
  if (i < 0) return '';
  if (i == 0) return p[0];
  if (i == 2 && p[1] == ':' && RegExp(r'^[A-Za-z]$').hasMatch(p[0])) return p.substring(0, 3);
  return p.substring(0, i);
}

/// The file name of a path.
String pname(String p) {
  final i = p.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? p : p.substring(i + 1);
}

/// The file name without its extension.
String pstem(String p) {
  final f = pname(p);
  final i = f.lastIndexOf('.');
  return i > 0 ? f.substring(0, i) : f;
}

/// The extension with its dot, lower case ("" when none).
String pext(String p) {
  final f = pname(p);
  final i = f.lastIndexOf('.');
  return i > 0 ? f.substring(i).toLowerCase() : '';
}

/// A path for comparing: slashes one way, no trailing separator, lower case.
String pnorm(String p) {
  var s = p.replaceAll(r'\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s.toLowerCase();
}

/// A full path: a drive (C:\ or C:/), a UNC path, or a Unix root.
bool isRooted(String p) => RegExp(r'^([A-Za-z]:[\\/]|[\\/]{2}[^\\/]|/)').hasMatch(p);

/// True when the program has a folder named SteamApps above it (G15).
bool inSteamApps(String exe) {
  final parts = exe.split(RegExp(r'[\\/]'));
  for (var i = 0; i < parts.length - 1; i++) {
    if (parts[i].toLowerCase() == 'steamapps') return true;
  }
  return false;
}

/// The program of a client in its install folder (08 G34): at the top, else the shortest path of that name up to 4
/// folders deep, any case (ioquake3/, openarena-0.8.8/ of the archive), or null when none.
String? findProgram(LibFs fs, String dir, String exe) {
  if (exe.isEmpty) {
    return null;
  }
  final want = exe.toLowerCase();
  String? best;
  var seen = 0;
  void walk(String d, int depth) {
    if (depth > 4 || ++seen > 5000) {
      return;
    }
    for (final f in fs.files(d)) {
      final p = pjoin(d, f);
      if (f.toLowerCase() == want && (best == null || p.length < best!.length)) {
        best = p;
      }
    }
    for (final x in fs.dirs(d)) {
      if (!x.endsWith('.part')) {
        walk(pjoin(d, x), depth + 1);
      }
    }
  }

  walk(dir, 0);
  return best;
}

/// Files in memory (tests): paths compared with slashes one way.
class MemLibFs implements LibFs {
  final Map<String, Uint8List> fileData = {};

  /// Other spellings of folders (a short name -> the real one), as Windows keeps them.
  final Map<String, String> aliases = {};
  final Set<String> dirSet = {};
  int writes = 0;

  String _k(String p) {
    var s = p.replaceAll(r'\', '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    for (final a in aliases.entries) {
      final from = a.key.replaceAll(r'\', '/');
      if (s.toLowerCase() == from.toLowerCase() || s.toLowerCase().startsWith('${from.toLowerCase()}/')) {
        s = a.value.replaceAll(r'\', '/') + s.substring(from.length);
      }
    }
    return s;
  }

  void put(String path, List<int> bytes) {
    fileData[_k(path)] = Uint8List.fromList(bytes);
    mkdirs(pdir(_k(path)));
  }

  @override
  bool exists(String path) => fileData.containsKey(_k(path));
  @override
  bool dirExists(String path) => dirSet.contains(_k(path));
  @override
  int? size(String path) => fileData[_k(path)]?.length;
  @override
  Uint8List? read(String path, {required int max}) {
    final b = fileData[_k(path)];
    return b == null || b.length > max ? null : Uint8List.fromList(b);
  }

  @override
  Uint8List? head(String path, int max) {
    final b = fileData[_k(path)];
    return b == null ? null : Uint8List.fromList(b.sublist(0, b.length < max ? b.length : max));
  }

  @override
  List<String> files(String dir) {
    final d = '${_k(dir)}/';
    return [for (final k in fileData.keys) if (k.startsWith(d) && !k.substring(d.length).contains('/')) k.substring(d.length)]..sort();
  }

  @override
  List<String> dirs(String dir) {
    final d = '${_k(dir)}/';
    return [for (final k in dirSet) if (k.startsWith(d) && !k.substring(d.length).contains('/')) k.substring(d.length)]..sort();
  }

  @override
  void writeAtomic(String path, List<int> bytes) {
    writes++;
    put(path, bytes);
  }

  @override
  void mkdirs(String path) {
    var p = _k(path);
    while (p.isNotEmpty && p != '/' && !RegExp(r'^[A-Za-z]:$').hasMatch(p)) {
      dirSet.add(p);
      final i = p.lastIndexOf('/');
      if (i <= 0) break;
      p = p.substring(0, i);
    }
  }

  @override
  void deleteTree(String path) {
    final p = _k(path);
    fileData.removeWhere((k, _) => k == p || k.startsWith('$p/'));
    dirSet.removeWhere((k) => k == p || k.startsWith('$p/'));
  }

  @override
  void delete(String path) => fileData.remove(_k(path));

  @override
  LibFsWriter openWrite(String path) {
    final w = _MemWriter(this, path);
    put(path, const []);
    return w;
  }

  @override
  LibFsReader? openRead(String path) {
    final b = fileData[_k(path)];
    return b == null ? null : _MemReader(b);
  }

  @override
  String realPath(String path) {
    final k = _k(path);
    if (!fileData.containsKey(k) && !dirSet.contains(k)) return path;
    return pathSep(path) == r'\' ? k.replaceAll('/', r'\') : k;
  }

  @override
  void move(String from, String to) {
    final b = fileData.remove(_k(from));
    if (b == null) throw StateError('no file $from');
    put(to, b);
  }

  @override
  void markDownloaded(String path, {String? hostUrl}) {}
}

class _MemWriter implements LibFsWriter {
  _MemWriter(this.fs, this.path);
  final MemLibFs fs;
  final String path;
  final BytesBuilder _b = BytesBuilder(copy: false);
  @override
  void add(List<int> bytes) => _b.add(bytes);
  @override
  void close() => fs.put(path, _b.takeBytes());
}

class _MemReader extends BytesSource implements LibFsReader {
  _MemReader(super.data);
  @override
  void close() {}
}
