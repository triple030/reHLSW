/// The catalog files from folders: the shipped data/ folder and the user's data folder.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'catalog.dart';

class DirCatalogFiles implements CatalogFiles {
  DirCatalogFiles(this.shippedDir, {this.userDir});
  final String shippedDir;
  final String? userDir;

  static const int _maxFile = 4 * 1024 * 1024;
  static const int _chunkSize = 64 * 1024;

  String? _read(String path, {bool user = false}) {
    final f = File(path);
    if (!user) {
      try {
        if (!f.existsSync() || f.lengthSync() > _maxFile) return null;
        // A file saved as ANSI by an old editor still loads: bytes that are no UTF-8 become U+FFFD.
        return utf8.decode(f.readAsBytesSync(), allowMalformed: true);
      } on FileSystemException {
        return null;
      }
    }
    RandomAccessFile? raf;
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
        return null;
      }
      raf = f.openSync();
      final out = BytesBuilder(copy: false);
      var total = 0;
      while (true) {
        final left = (_maxFile + 1) - total;
        final take = left < _chunkSize ? left : _chunkSize;
        final chunk = raf.readSync(take);
        if (chunk.isEmpty) break;
        total += chunk.length;
        if (total > _maxFile) return null;
        out.add(chunk);
      }
      // A file saved as ANSI by an old editor still loads: bytes that are no UTF-8 become U+FFFD.
      return utf8.decode(out.takeBytes(), allowMalformed: true);
    } on FileSystemException {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } on FileSystemException {
        // ignore close errors
      }
    }
  }

  @override
  String? shipped(String rel) => _read('$shippedDir/$rel');
  @override
  String? user(String rel) => userDir == null ? null : _read('$userDir/$rel', user: true);
  @override
  int? userSize(String rel) {
    if (userDir == null) return null;
    final path = '$userDir/$rel';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
        return null;
      }
      return File(path).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  @override
  List<String> userGameFiles() {
    if (userDir == null) return const [];
    final d = Directory('$userDir/usergames');
    try {
      if (FileSystemEntity.typeSync(d.path, followLinks: false) != FileSystemEntityType.directory) {
        return const [];
      }
      return d
          .listSync(followLinks: false)
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.toLowerCase().endsWith('.yml'))
          .take(500)
          .toList();
    } on FileSystemException {
      return const [];
    }
  }
}
