import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/pure.dart' as plat;

import 'browser.dart';
import 'file_names.dart';

/// The files of the program in a browser: in memory, those below [userDir] also in `localStorage` (`rehlsw:settings.json`,
/// `rehlsw:favorites.json`). They are read from there every time, so the last write of another tab counts. A file the user
/// picked is read from its `picked/` path.
class WebFs extends plat.MemFs {
  WebFs(this.userDir, {this.storage = const BrowserStorage('rehlsw:')}) {
    final kept = storage.readAll();
    blocked = kept == null;
    kept?.forEach((name, text) {
      if (_takes(name, text)) {
        files['$userDir/$name'] = _decode(text);
      }
    });
    _unlisten = storage.onOtherTab(_changedElsewhere);
  }

  final String userDir;
  final BrowserStorage storage;

  /// The browser refuses its storage: everything lives as long as the tab, a write of a file that should stay throws.
  late final bool blocked;

  late final void Function() _unlisten;

  /// Called with the path of a file another tab wrote or removed.
  void Function(String path)? onOtherTab;

  /// The longest entry taken or kept, in characters: browsers give a site about 5 MB in all.
  static const int maxEntry = 5 * 1024 * 1024;

  static bool _takes(String name, String text) => storedNameOk(name) && !_memoryOnly.contains(name) && text.length <= maxEntry;

  /// Ends the watch for other tabs.
  void close() => _unlisten();

  /// Removes every persisted `rehlsw:*` entry from browser storage and clears all user files in memory.
  void clearUserStorage() {
    final prefix = '$userDir/';
    files.removeWhere((path, _) => path == userDir || path.startsWith(prefix));
    if (!blocked) {
      final kept = storage.readAll();
      if (kept != null) {
        for (final name in kept.keys) {
          storage.remove(name);
        }
      }
    }
  }

  void _changedElsewhere(String? name, String? value) {
    if (name == null) {
      final removed = files.keys.where((path) => _nameOf(path) != null).toList();
      files.removeWhere((path, _) => _nameOf(path) != null);
      for (final path in removed) {
        onOtherTab?.call(path);
      }
    } else if (storedNameOk(name) && !_memoryOnly.contains(name)) {
      final path = '$userDir/$name';
      if (value == null || !_takes(name, value)) {
        files.remove(path);
      } else {
        files[path] = _decode(value);
      }
      onOtherTab?.call(path);
    }
  }

  /// Reads a kept file from the storage again: the event for the write of another tab comes later than the write.
  void _refresh(String path) {
    final name = blocked ? null : _nameOf(path);
    if (name == null || !storedNameOk(name)) {
      return;
    }
    final text = storage.read(name);
    if (text == null || !_takes(name, text)) {
      files.remove(plat.MemFs.norm(path));
    } else {
      files[plat.MemFs.norm(path)] = _decode(text);
    }
  }

  /// Too large for `localStorage` (5 MB in all) and fetched anew anyway.
  static const Set<String> _memoryOnly = <String>{'servers.cache.json', 'banlist-remote.tsv', 'banlist-remote.meta'};

  static const String _binary = 'base64:';

  static Uint8List _decode(String text) {
    if (text.startsWith(_binary)) {
      try {
        return base64Decode(text.substring(_binary.length));
      } on FormatException {
        return Uint8List(0);
      }
    }
    return utf8.encode(text);
  }

  static String _encode(Uint8List bytes) {
    try {
      final text = utf8.decode(bytes);
      // a decoder drops a leading byte order mark: such a file is kept byte by byte
      if (!text.startsWith(_binary) && !(bytes.length > 2 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)) {
        return text;
      }
    } on FormatException {
      // no text
    }
    return '$_binary${base64Encode(bytes)}';
  }

  /// The name of [path] in the storage; null for files that stay in memory.
  String? _nameOf(String path) {
    final p = plat.MemFs.norm(path);
    if (!p.startsWith('$userDir/')) {
      return null;
    }
    final name = p.substring(userDir.length + 1);
    return _memoryOnly.contains(name) ? null : name;
  }

  void _persist(String path, Uint8List bytes) {
    final name = _nameOf(path);
    if (name == null) {
      return;
    }
    if (!storedNameOk(name)) {
      throw plat.FsError('"$name" is no file name.');
    }
    if (blocked) {
      throw plat.FsError('The browser refuses its storage.');
    }
    final text = _encode(bytes);
    if (text.length > maxEntry || !storage.write(name, text)) {
      throw plat.FsError('The storage of the browser is full.');
    }
  }

  void _keep(String path) {
    final bytes = files[plat.MemFs.norm(path)];
    if (bytes != null) {
      _persist(path, bytes);
    }
  }

  /// Runs [change] on [paths]. When the storage does not take it, memory and storage are as before. A browser that refuses
  /// its storage altogether ([blocked]) keeps the change for the visit.
  void _whole(Iterable<String> paths, void Function() change) {
    final before = <String, Uint8List?>{for (final p in paths) plat.MemFs.norm(p): files[plat.MemFs.norm(p)]};
    try {
      change();
    } on Object {
      if (!blocked) {
        before.forEach(_restore);
      }
      rethrow;
    }
  }

  void _restore(String path, Uint8List? bytes) {
    final name = _nameOf(path);
    if (bytes == null) {
      files.remove(path);
      if (name != null) {
        storage.remove(name);
      }
      return;
    }
    if (name != null) {
      storage.write(name, _encode(bytes));
    }
    files[path] = bytes;
  }

  void _drop(String path) {
    final name = _nameOf(path);
    if (name != null && !blocked) {
      storage.remove(name);
    }
  }

  @override
  bool exists(String path) {
    if (pickedFiles.containsKey(path)) {
      return true;
    }
    _refresh(path);
    return super.exists(path);
  }

  @override
  int? size(String path) {
    final picked = pickedFiles[path];
    if (picked != null) {
      return picked.length;
    }
    _refresh(path);
    return super.size(path);
  }

  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    final picked = pickedFiles[path];
    if (picked != null) {
      return picked.length > max ? null : picked;
    }
    _refresh(path);
    return super.read(path, max: max);
  }

  @override
  void write(String path, List<int> bytes) {
    final data = Uint8List.fromList(bytes);
    if (blocked) {
      super.write(path, data);
      _persist(path, data);
      return;
    }
    if (readOnlyDirs.contains(plat.parentOf(plat.MemFs.norm(path)))) {
      throw plat.FsError('access denied', retry: false);
    }
    _persist(path, data);
    super.write(path, data);
  }

  /// One step already: a browser never leaves half an entry.
  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) => write(path, bytes);

  @override
  void move(String from, String to, {bool overwrite = false}) => _whole(<String>[from, to], () {
    super.move(from, to, overwrite: overwrite);
    // the old entry first: both together may not fit
    _drop(from);
    _keep(to);
  });

  @override
  void delete(String path) {
    super.delete(path);
    _drop(path);
  }

  @override
  void deleteDir(String path) {
    final n = plat.MemFs.norm(path);
    final gone = files.keys.where((k) => k == n || k.startsWith('$n/')).toList();
    super.deleteDir(path);
    gone.forEach(_drop);
  }

  @override
  void moveDir(String from, String to) {
    final f = plat.MemFs.norm(from), t = plat.MemFs.norm(to);
    final moved = files.keys.where((k) => k.startsWith('$f/')).toList();
    String target(String k) => '$t${k.substring(f.length)}';
    _whole(<String>[...moved, for (final k in moved) target(k)], () {
      super.moveDir(from, to);
      for (final k in moved) {
        _drop(k);
        _keep(target(k));
      }
    });
  }

  @override
  bool writable(String dir, int pid) => !blocked;
}
