import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show maxListFile;

/// Reads and writes list files (import, export); a folder offered first.
class ListFiles {
  const ListFiles(this.folder, {this.steamRoot, this.gameFolders});
  final String folder;

  /// The Steam folder (08 G11) and the folders of the games in the library: where favorites of other programs lie.
  final String? Function()? steamRoot;
  final List<String> Function()? gameFolders;

  /// Half-Life `favsvrs.dat` in the library's game folders (05 L21a), each folder once, 16 at most.
  List<String> halfLifeFavorites() {
    final out = <String>[];
    for (final g in gameFolders?.call() ?? const <String>[]) {
      final f = File('$g${Platform.pathSeparator}favsvrs.dat');
      if (out.length < 16 && !out.any((x) => x.toLowerCase() == f.path.toLowerCase()) && f.existsSync()) {
        out.add(f.path);
      }
    }
    return out;
  }

  /// Steam `userdata/<account>/7/remote/serverbrowser_hist.vdf` per account (05 L21a), 16 at most.
  List<String> steamFavorites() {
    final root = steamRoot?.call();
    final users = root == null ? null : Directory('$root${Platform.pathSeparator}userdata');
    if (users == null || !users.existsSync()) {
      return const <String>[];
    }
    final out = <String>[];
    try {
      for (final d in users.listSync(followLinks: false).whereType<Directory>().take(64)) {
        final f = File([d.path, '7', 'remote', 'serverbrowser_hist.vdf'].join(Platform.pathSeparator));
        if (out.length < 16 && f.existsSync()) {
          out.add(f.path);
        }
      }
    } on FileSystemException {
      // an unreadable folder: what was found
    }
    return out;
  }

  /// The path of the file [name] offered first: in [folder] ('' = the folder alone).
  String pathIn(String name) => '$folder${Platform.pathSeparator}$name';

  /// [path] as typed: a bare name or a relative path lies in [folder].
  String resolve(String path) {
    final p = path.trim();
    return p.isEmpty || File(p).isAbsolute ? p : '$folder${Platform.pathSeparator}$p';
  }

  /// At most [maxListFile] + 1 bytes (more: the core refuses the file, L21); null when it cannot be read.
  Uint8List? read(String path) {
    final f = File(resolve(path));
    RandomAccessFile? r;
    try {
      if (!f.existsSync()) {
        return null;
      }
      r = f.openSync();
      final len = r.lengthSync();
      const limit = maxListFile + 1;
      if (len >= limit) {
        return r.readSync(limit);
      }
      final b = r.readSync(len + 1);
      if (b.length <= len) {
        return b;
      }
      final out = BytesBuilder(copy: false)..add(b);
      var rem = limit - b.length;
      while (rem > 0) {
        final chunk = r.readSync(rem < 65536 ? rem : 65536);
        if (chunk.isEmpty) break;
        out.add(chunk);
        rem -= chunk.length;
      }
      return out.takeBytes();
    } on FileSystemException {
      return null;
    } finally {
      r?.closeSync();
    }
  }

  bool exists(String path) {
    try {
      return FileSystemEntity.typeSync(resolve(path)) != FileSystemEntityType.notFound;
    } on FileSystemException {
      return false;
    }
  }

  String? write(String path, String text) {
    try {
      File(resolve(path)).writeAsStringSync(text);
      return null;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    }
  }
}
