import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show winMarkDownloaded;

import 'errors.dart';
import 'fs.dart';

class _IoWriter implements FsWriter {
  _IoWriter(this._f);
  final RandomAccessFile _f;
  @override
  void add(List<int> bytes) {
    try {
      _f.writeFromSync(bytes);
    } on FileSystemException catch (e) {
      throw FsError(e.message);
    }
  }

  @override
  void close() => _f.closeSync();
}

/// The real file system.
class IoFs implements Fs {
  const IoFs();

  static FsError _err(FileSystemException e) {
    final code = e.osError?.errorCode ?? 0;
    // Windows: 5 access denied, 32 sharing violation, 33 lock violation; Unix: EACCES 13, EBUSY 16, ETXTBSY 26, EPERM 1
    final retry = Platform.isWindows ? (code == 5 || code == 32 || code == 33) : (code == 13 || code == 16 || code == 26 || code == 1);
    return FsError(e.message, retry: retry);
  }

  @override
  bool exists(String path) => File(path).existsSync();
  @override
  bool dirExists(String path) => Directory(path).existsSync();
  @override
  int? size(String path) {
    final f = File(path);
    try {
      return f.existsSync() ? f.lengthSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  static int _tmpSeq = 0;

  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    try {
      if (_isLink(path)) return null;
      final up = _parentDir(path);
      if (up.isNotEmpty && _isLink(up)) return null;
      final f = File(path);
      if (!f.existsSync()) return null;
      final len = f.lengthSync();
      if (len > max) return null;
      final raf = f.openSync();
      try {
        final limit = max + 1;
        final b = raf.readSync(math.min(len + 1, limit));
        if (b.length > max) return null;
        if (b.length <= len) return b;
        final out = BytesBuilder(copy: false)..add(b);
        var rem = limit - b.length;
        while (rem > 0) {
          final chunk = raf.readSync(math.min(rem, 65536));
          if (chunk.isEmpty) break;
          out.add(chunk);
          rem -= chunk.length;
        }
        final res = out.takeBytes();
        return res.length > max ? null : res;
      } finally {
        raf.closeSync();
      }
    } on FileSystemException {
      return null;
    }
  }

  static bool _isLink(String path) => FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.link;

  static String _parentDir(String p) {
    final i = p.lastIndexOf(RegExp(r'[\\/]'));
    if (i < 0) return '';
    if (i == 0) return p[0];
    if (i == 2 && p[1] == ':' && RegExp(r'^[A-Za-z]$').hasMatch(p[0])) return p.substring(0, 3);
    return p.substring(0, i);
  }

  static void _refuseLink(String path) {
    if (_isLink(path)) throw FsError('Refused to follow symbolic link: $path');
    final up = _parentDir(path);
    if (up.isNotEmpty && _isLink(up)) throw FsError('Refused to follow symbolic link: $up');
  }

  @override
  void write(String path, List<int> bytes) {
    try {
      _refuseLink(path);
      File(path).writeAsBytesSync(bytes, flush: true);
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void append(String path, List<int> bytes) {
    try {
      _refuseLink(path);
      File(path).writeAsBytesSync(bytes, mode: FileMode.append, flush: true);
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  FsWriter open(String path) {
    try {
      _refuseLink(path);
      return _IoWriter(File(path).openSync(mode: FileMode.write));
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    _refuseLink(path);
    final tmp = '$path.$pid.${++_tmpSeq}.tmp';
    if (_isLink(tmp)) throw FsError('Refused to follow symbolic link: $tmp');
    try {
      if (mode != null && !Platform.isWindows) {
        write(tmp, const []);
        setMode(tmp, mode);
      }
      write(tmp, bytes);
      if (_isLink(path)) throw FsError('Refused to follow symbolic link: $path');
      move(tmp, path, overwrite: true);
    } on Object {
      try {
        if (FileSystemEntity.typeSync(tmp, followLinks: false) == FileSystemEntityType.file) {
          File(tmp).deleteSync();
        }
      } on Object {
        // best-effort temp cleanup
      }
      rethrow;
    }
  }

  @override
  void move(String from, String to, {bool overwrite = false}) {
    try {
      if (_isLink(from)) throw FsError('Refused to follow symbolic link: $from');
      _refuseLink(to);
      if (!overwrite && File(to).existsSync()) throw FsError('$to exists');
      File(from).renameSync(to);
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void copy(String from, String to) {
    try {
      _refuseLink(from);
      _refuseLink(to);
      File(from).copySync(to);
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void delete(String path) {
    try {
      final t = FileSystemEntity.typeSync(path, followLinks: false);
      if (t == FileSystemEntityType.link) {
        Link(path).deleteSync();
      } else if (t == FileSystemEntityType.file) {
        File(path).deleteSync();
      }
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void mkdirs(String path) {
    try {
      final missing = <String>[];
      var cur = path;
      while (cur.isNotEmpty) {
        final t = FileSystemEntity.typeSync(cur, followLinks: false);
        if (t == FileSystemEntityType.link) {
          throw FsError('Refused to follow symbolic link: $cur');
        }
        if (t == FileSystemEntityType.directory) break;
        if (t != FileSystemEntityType.notFound) {
          throw FsError('Path is not a directory: $cur');
        }
        missing.add(cur);
        final up = _parentDir(cur);
        if (up.isEmpty || up == cur) break;
        cur = up;
      }
      for (var i = missing.length - 1; i >= 0; i--) {
        final seg = missing[i];
        final t = FileSystemEntity.typeSync(seg, followLinks: false);
        if (t == FileSystemEntityType.link) {
          throw FsError('Refused to follow symbolic link: $seg');
        }
        if (t == FileSystemEntityType.notFound) {
          Directory(seg).createSync();
        } else if (t != FileSystemEntityType.directory) {
          throw FsError('Path is not a directory: $seg');
        }
      }
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void deleteDir(String path) {
    try {
      final t = FileSystemEntity.typeSync(path, followLinks: false);
      if (t == FileSystemEntityType.link) {
        Link(path).deleteSync();
      } else if (t == FileSystemEntityType.directory) {
        Directory(path).deleteSync(recursive: true);
      }
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  void moveDir(String from, String to) {
    try {
      if (_isLink(from)) throw FsError('Refused to follow symbolic link: $from');
      _refuseLink(to);
      Directory(from).renameSync(to);
    } on FileSystemException catch (e) {
      throw _err(e);
    }
  }

  @override
  List<String> list(String dir) {
    try {
      final d = Directory(dir);
      if (!d.existsSync()) return [];
      return [for (final e in d.listSync(followLinks: false)) baseName(e.path)]..sort();
    } on FileSystemException {
      return [];
    }
  }

  @override
  bool writable(String dir, int pid) {
    final path = joinPath(dir, '.w$pid');
    if (_isLink(dir) || _isLink(path)) return false;
    final existed = File(path).existsSync();
    final f = File(path);
    try {
      f.writeAsStringSync('');
      f.deleteSync();
      return true;
    } on FileSystemException {
      return false;
    } finally {
      if (!existed && FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.file) {
        try {
          f.deleteSync();
        } on FileSystemException {
          // best-effort probe cleanup
        }
      }
    }
  }

  @override
  int? mode(String path) {
    if (Platform.isWindows) return null;
    try {
      return File(path).statSync().mode & 0x1FF;
    } on FileSystemException {
      return null;
    }
  }

  @override
  void setMode(String path, int mode) {
    if (_isLink(path)) throw FsError('Refused to follow symbolic link: $path');
    if (Platform.isWindows) return;
    final tool = unixChmod();
    if (tool == null) throw FsError('chmod not found');
    final r = Process.runSync(tool, [mode.toRadixString(8).padLeft(4, '0'), '--', path]);
    if (r.exitCode != 0) throw FsError('chmod failed');
  }

  @override
  void markDownloaded(String path, {String? hostUrl}) => winMarkDownloaded(path, hostUrl: hostUrl);
}

/// chmod by its full path in a system folder (16 X60b): a bare name follows PATH, where a stranger's file of that
/// name would run. Null = not there.
String? unixChmod({bool Function(String path)? exists}) {
  final has = exists ?? (String p) => File(p).existsSync();
  for (final p in const ['/bin/chmod', '/usr/bin/chmod']) {
    if (has(p)) return p;
  }
  return null;
}
