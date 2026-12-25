import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show maxListFile;

import '../../web/browser.dart';
import '../../web/file_names.dart';

/// List files in a browser: a file the user chose is read, a written one is a download.
class ListFiles {
  const ListFiles(this.folder, {this.steamRoot, this.gameFolders});

  final String folder;
  final String? Function()? steamRoot;
  final List<String> Function()? gameFolders;

  /// A page reads no folder of the computer.
  List<String> halfLifeFavorites() => const <String>[];
  List<String> steamFavorites() => const <String>[];

  /// The path of the file [name] offered first: its name alone.
  String pathIn(String name) => name;

  String resolve(String path) => path.trim();

  /// At most [maxListFile] + 1 bytes (more: the core refuses the file, L21); null when no such file was chosen.
  Uint8List? read(String path) {
    final b = pickedFiles[resolve(path)];
    return b == null || b.length <= maxListFile + 1 ? b : Uint8List.sublistView(b, 0, maxListFile + 1);
  }

  /// The browser itself asks or numbers a download that is there already.
  bool exists(String path) => false;

  String? write(String path, String text) {
    final typed = resolve(path).split(RegExp(r'[\\/]')).last;
    if (typed.isEmpty) {
      return 'Enter a file name.';
    }
    final name = safeFileName(typed);
    try {
      download(name, utf8.encode(text), type: textTypeOf(name));
      return null;
    } on Object {
      return 'The browser refused the download.';
    }
  }
}
