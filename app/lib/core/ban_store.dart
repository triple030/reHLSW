import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

/// Local file-backed [TextStore] for [BanList] (`banlist.tsv`, `banlist-manual.txt`, `banlist-allow.txt`, `observer-state.tsv`)
/// stored inside the user's data folder via [plat.Fs] atomic writes.
class FsTextStore implements TextStore {
  FsTextStore(this.fs, this.dir);

  final plat.Fs fs;
  final String dir;

  static const Set<String> _allowedFiles = {
    'banlist.tsv',
    'banlist-manual.txt',
    'banlist-allow.txt',
    observerStateFile,
  };

  String? _path(String name) => _allowedFiles.contains(name) ? plat.joinPath(dir, name) : null;

  @override
  String? read(String name, int max) {
    final p = _path(name);
    if (p == null) return null;
    try {
      final bytes = fs.read(p, max: max);
      if (bytes == null) return null;
      return utf8.decode(bytes, allowMalformed: true);
    } on Object {
      return null;
    }
  }

  @override
  bool write(String name, String text) {
    final p = _path(name);
    if (p == null) return false;
    try {
      fs.mkdirs(dir);
      fs.writeAtomic(p, utf8.encode(text));
      return true;
    } on Object {
      return false;
    }
  }
}

/// Persists discovered Steam Web API farm IPs (`SteamApi.loadFarms` / `saveFarms`) under `<userDir>/steam-farms/`
/// so known farm IPs are excluded immediately on the next app launch instead of spending 5-15 extra API calls.
class SteamFarmStore {
  SteamFarmStore(this.fs, String userDir) : dir = plat.joinPath(userDir, 'steam-farms');

  final plat.Fs fs;
  final String dir;

  static const int maxFileBytes = 64 * 1024;
  static const int maxFiles = 200;

  String _fileFor(String filter) {
    final hash = sha256Hex(utf8.encode(filter)).substring(0, 16);
    return plat.joinPath(dir, '$hash.txt');
  }

  String? load(String filter) {
    if (filter.isEmpty) return null;
    try {
      final bytes = fs.read(_fileFor(filter), max: maxFileBytes);
      if (bytes == null) return null;
      return utf8.decode(bytes, allowMalformed: true);
    } on Object {
      return null;
    }
  }

  void save(String filter, String text) {
    if (filter.isEmpty) return;
    final bytes = utf8.encode(text);
    // the reader takes [maxFileBytes] bytes: never write a file it refuses
    if (bytes.length > maxFileBytes) return;
    try {
      fs.mkdirs(dir);
      final existing = fs.list(dir);
      final target = _fileFor(filter);
      if (!fs.exists(target) && existing.length >= maxFiles) {
        return;
      }
      fs.writeAtomic(target, bytes);
    } on Object {
      // Read-only or locked data folder: fall back to in-memory farms.
    }
  }
}

/// Persisted HTTP cache metadata for `banlist-remote.tsv`.
class RemoteBanMeta {
  const RemoteBanMeta({
    required this.url,
    required this.etag,
    required this.checkedAtUtc,
    this.sha256 = '',
  });

  final String url;
  final String etag;
  final DateTime checkedAtUtc;
  final String sha256;
}

/// Local cache for the shared remote fake-server banlist (`banlist-remote.tsv`), kept separate from `banlist.tsv`.
class RemoteBanStore {
  RemoteBanStore(this.fs, this.userDir);

  final plat.Fs fs;
  final String userDir;

  static const String fileName = 'banlist-remote.tsv';
  static const String metaFileName = 'banlist-remote.meta';
  static const int maxBytes = staticFeedBanListMaxDecompressedBytes;
  static const int maxMetaBytes = 4 * 1024;

  String get path => plat.joinPath(userDir, fileName);
  String get metaPath => plat.joinPath(userDir, metaFileName);

  String? load() {
    try {
      final bytes = fs.read(path, max: maxBytes);
      if (bytes == null) return null;
      return utf8.decode(bytes, allowMalformed: true);
    } on Object {
      return null;
    }
  }

  bool save(String text) {
    final bytes = utf8.encode(text);
    if (bytes.length > maxBytes) return false;
    try {
      fs.mkdirs(userDir);
      fs.writeAtomic(path, bytes);
      return true;
    } on Object {
      // Read-only or locked data folder: keep in memory only.
      return false;
    }
  }

  RemoteBanMeta? loadMeta() {
    try {
      final bytes = fs.read(metaPath, max: maxMetaBytes);
      if (bytes == null) return null;
      final doc = boundedJson(utf8.decode(bytes, allowMalformed: true), maxChars: maxMetaBytes, maxDepth: 4);
      if (doc is! Map) return null;
      final url = doc['url'];
      final etag = doc['etag'];
      final checkedRaw = doc['checkedAt'];
      if (url is! String || etag is! String || checkedRaw is! String) return null;
      final checkedAt = DateTime.tryParse(checkedRaw)?.toUtc();
      if (checkedAt == null) return null;
      final shaRaw = doc['sha256'];
      final sha256 = shaRaw is String ? shaRaw.trim().toLowerCase() : '';
      return RemoteBanMeta(url: url.trim(), etag: etag.trim(), checkedAtUtc: checkedAt, sha256: sha256);
    } on Object {
      return null;
    }
  }

  bool saveMeta(RemoteBanMeta meta) {
    final payload = jsonEncode(<String, Object?>{
      'url': meta.url,
      'etag': meta.etag,
      'checkedAt': meta.checkedAtUtc.toUtc().toIso8601String(),
      if (meta.sha256.isNotEmpty) 'sha256': meta.sha256.toLowerCase(),
    });
    final bytes = utf8.encode(payload);
    if (bytes.length > maxMetaBytes) return false;
    try {
      fs.mkdirs(userDir);
      fs.writeAtomic(metaPath, bytes);
      return true;
    } on Object {
      // Read-only or locked data folder: keep in memory only.
      return false;
    }
  }
}
