/// Runtimes old games need (08-library G41 to G43, 16 X62): the built in catalog, the read only missing check, the installer flow
/// (exact size and SHA-256, zip member, Authenticode signer, the checked file held until it started). Windows only.
library;

import 'dart:async';
import 'dart:typed_data';

import '../catalog/yaml.dart';
import '../common/bytes.dart' show hexOf;
import '../common/plain_failure.dart';
import '../common/sha256.dart';
import 'library_download.dart';
import 'library_fs.dart';

const List<String> redistHosts = ['download.microsoft.com', 'www.openal.org'];
const int maxRedistBytes = 200 * 1024 * 1024;
final RegExp _keyRx = RegExp(r'^[a-z0-9]{1,16}$'), _hexRx = RegExp(r'^[0-9a-f]{64}$'), _fileRx = RegExp(r'^[A-Za-z0-9_.\-]{1,60}$');

class RedistEntry {
  RedistEntry({
    required this.key,
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
    required this.signer,
    required this.check,
    this.zipFile = '',
    this.zipSha256 = '',
    this.zipSize = 0,
    this.unpack = '',
    this.page = '',
  });
  final String key, name, url, sha256, signer, zipFile, zipSha256, unpack, page;
  final int size, zipSize;
  final List<String> check;
  String get fileName => url.substring(url.lastIndexOf('/') + 1);
}

/// The entries of data/redist/redist.yml (built in only, G41); a broken entry is left out and named in [problems].
Map<String, RedistEntry> readRedistCatalog(String text, {List<String>? problems}) {
  final out = <String, RedistEntry>{};
  final YNode root;
  try {
    root = Yaml.parse(text, 'redist.yml');
  } on YamlError catch (e) {
    problems?.add('$e');
    return out;
  }
  if (root is! YMap) return out;
  for (final it in root.items) {
    final m = it.value;
    if (m is! YMap) continue;
    String s(String k) {
      final v = m.get(k);
      return v is YScalar ? v.value.trim() : '';
    }

    int n(String k) => int.tryParse(s(k)) ?? 0;
    final e = RedistEntry(
      key: it.key,
      name: s('name'),
      url: s('url'),
      sha256: s('sha256').toLowerCase(),
      size: n('size'),
      signer: s('signer'),
      check: s('check').split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).take(8).toList(),
      zipFile: s('zip-file'),
      zipSha256: s('zip-sha256').toLowerCase(),
      zipSize: n('zip-size'),
      unpack: s('unpack'),
      page: s('page'),
    );
    final u = Uri.tryParse(e.url);
    final ok = _keyRx.hasMatch(e.key) &&
        e.name.isNotEmpty &&
        e.name.length <= 60 &&
        e.signer.isNotEmpty &&
        e.signer.length <= 80 &&
        e.check.isNotEmpty &&
        u != null &&
        u.scheme == 'https' &&
        redistHosts.contains(u.host.toLowerCase()) &&
        _hexRx.hasMatch(e.sha256) &&
        e.size > 0 &&
        e.size <= maxRedistBytes &&
        (e.zipFile.isEmpty || _fileRx.hasMatch(e.zipFile) && _hexRx.hasMatch(e.zipSha256) && e.zipSize > 0 && e.zipSize <= maxRedistBytes) &&
        (e.unpack.isEmpty || _fileRx.hasMatch(e.unpack)) &&
        (e.page.isEmpty || e.page.startsWith('https://'));
    if (ok) {
      out[e.key] = e;
    } else {
      problems?.add('entry ${e.key} refused');
    }
  }
  return out;
}

/// The missing check (G42): read only, names only, found once stays found for the run.
class RedistCheck {
  RedistCheck(this.fs, {required this.systemDir, required this.sxsDir, this.windows = true});
  final LibFs fs;
  final String systemDir, sxsDir;
  final bool windows;
  final Set<String> _present = {};

  /// One check item: a dll in the 32 bit system folder or beside the game, or `sxs:PREFIX|DLL`.
  bool found(String item, String gameDir) {
    if (item.toLowerCase().startsWith('sxs:')) {
      final p = item.substring(4).split('|');
      if (p.length != 2 || !_fileRx.hasMatch(p[0]) || !_fileRx.hasMatch(p[1])) return false;
      if (_beside(gameDir, p[1])) return true;
      if (sxsDir.isEmpty || !fs.dirExists(sxsDir)) return false;
      final pre = p[0].toLowerCase();
      return fs.dirs(sxsDir).where((d) => d.toLowerCase().startsWith(pre)).take(64).any((d) => fs.exists(pjoin(pjoin(sxsDir, d), p[1])));
    }
    if (!_fileRx.hasMatch(item)) return false;
    return systemDir.isNotEmpty && fs.exists(pjoin(systemDir, item)) || _beside(gameDir, item);
  }

  bool _beside(String dir, String file) => dir.isNotEmpty && fs.exists(pjoin(dir, file));

  bool installed(RedistEntry e, String gameDir) {
    if (_present.contains(e.key)) return true;
    final all = e.check.every((c) => found(c, gameDir));
    if (all) _present.add(e.key);
    return all;
  }

  /// The runtimes of a game that are missing (Windows only; elsewhere none).
  List<RedistEntry> missing(Map<String, RedistEntry> catalog, Iterable<String>? keys, String gameDir) {
    if (keys == null || !windows) return const [];
    return [for (final k in keys.toSet().take(8)) if (catalog[k] != null && !installed(catalog[k]!, gameDir)) catalog[k]!];
  }

  void recheck(String key) => _present.remove(key);
}

/// A file held open so nobody can write, replace or delete it while held (X62).
abstract class HeldFile {
  /// The canonical path resolved from the held file handle when available, or empty.
  String get canonicalPath => '';
  void release();
}

/// Authenticode and holding, by the platform (Windows: WinVerifyTrust in io.dart).
abstract class InstallerTrust {
  /// null = a valid signature of [signer] (CN); else the reason.
  String? check(String file, String signer);

  /// The CN of the signer, "" when none.
  String signerName(String file);

  /// The file held (no writer, no delete, no rename); null when missing or its SHA-256 (when given) differs.
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes});
}

/// Optional capability for an [InstallerTrust] that verifies SHA-256 off the UI isolate
/// while keeping the file open/locked.
abstract interface class AsyncInstallerTrust implements InstallerTrust {
  Future<HeldFile?> holdAsync(String file, String? sha256, {int maxBytes = maxRedistBytes, Future<void>? cancel});
}

/// Holds [file] via [trust], offloading SHA-256 verification when [trust] supports [AsyncInstallerTrust].
Future<HeldFile?> holdInstallerFile(
  InstallerTrust trust,
  String file,
  String? sha256, {
  int maxBytes = maxRedistBytes,
  Future<void>? cancel,
}) {
  if (trust is AsyncInstallerTrust) {
    return trust.holdAsync(file, sha256, maxBytes: maxBytes, cancel: cancel);
  }
  return Future<HeldFile?>.value(trust.hold(file, sha256, maxBytes: maxBytes));
}

/// No signature checks (not Windows): every check fails.
class NoInstallerTrust implements InstallerTrust {
  const NoInstallerTrust();
  @override
  String? check(String file, String signer) => 'Signature checks need Windows.';
  @override
  String signerName(String file) => '';
  @override
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes}) => null;
}

/// Starts an installer through the shell (it asks for administrator rights itself): null = it ran, else the reason.
typedef ShellStart = Future<String?> Function(String exe, String args, int waitMs);

/// The installer flow after the user said yes (G43).
class RedistInstaller {
  RedistInstaller({required this.fs, required this.downloader, required this.trust, required this.start, required this.dir, required this.inflate, this.windows = true});
  final LibFs fs;
  final Downloader downloader;
  final InstallerTrust trust;
  final ShellStart start;
  final String dir;
  final BoundedInflate inflate;
  final bool windows;

  static final Set<String> _running = {};

  /// null = the installer ran, else the reason. One run per runtime and folder at a time: its files and unpack folder are shared. [cancel] stops the download ("Cancelled.", nothing is started); no data for
  /// [idle] stops it too (G29b). A started installer is the system's own window and ends by itself.
  Future<String?> run(RedistEntry e, {void Function(String, double)? report, Future<void>? cancel, Duration idle = downloadIdle}) async {
    if (!windows) return 'Only on Windows.';
    final slot = pjoin(dir, e.key);
    if (!_running.add(slot)) return 'This runtime is already being installed.';
    try {
      return await _run(e, report, cancel, idle);
    } finally {
      _running.remove(slot);
    }
  }

  Future<String?> _run(RedistEntry e, void Function(String, double)? report, Future<void>? cancel, Duration idle) async {
    var stopped = false;
    unawaited(cancel?.then((_) => stopped = true));
    final file = pjoin(dir, '${e.key}-${e.fileName}');
    String? zipped;
    try {
      fs.mkdirs(dir);
      final have = fs.read(file, max: e.size);
      if (have == null || have.length != e.size || sha256Hex(have) != e.sha256) {
        report?.call('Downloading...', 0);
        final err = await _download(e, file, report, cancel, idle);
        if (err != null) return err;
      }
      if (stopped) return 'Cancelled.';
      var exe = file;
      var sha = e.sha256;
      if (e.zipFile.isNotEmpty) {
        zipped = pjoin(dir, '${e.key}-${e.zipFile}');
        final zerr = _zipOne(file, e, zipped);
        if (zerr != null) return zerr;
        exe = zipped;
        sha = e.zipSha256;
      }
      fs.markDownloaded(exe, hostUrl: e.url);
      report?.call('Checking the signature...', -1);
      final HeldFile? held;
      try {
        held = await holdInstallerFile(trust, exe, sha, cancel: cancel);
      } on DownloadRefused catch (x) {
        return x.message;
      }
      if (held == null) return 'The installer changed after the download. Nothing was started.';
      final heldExe = held.canonicalPath.isNotEmpty ? held.canonicalPath : exe;
      try {
        final terr = trust.check(heldExe, e.signer);
        if (terr != null) return terr;
        if (e.unpack.isNotEmpty) {
          report?.call('Unpacking...', -1);
          final out = pjoin(dir, '${e.key}-files');
          fs.deleteTree(out);
          fs.mkdirs(out);
          final holds = <HeldFile>[];
          try {
            final uerr = await start(heldExe, '/Q /T:"$out"', 10 * 60000);
            if (uerr != null) return uerr;
            final rawFs = unwrapLibFs(fs);
            if (rawFs is LinkInspectFs && rawFs.hasLinks(out)) {
              return 'The unpacked installer contains unexpected links.';
            }
            if (fs.dirs(out).isNotEmpty) {
              return 'The unpacked installer contains unexpected folders.';
            }
            final unpackedFiles = fs.files(out);
            if (unpackedFiles.isEmpty) {
              return 'The setup of the download is missing.';
            }
            if (unpackedFiles.length > 2000) {
              return 'The unpacked installer contains too many files.';
            }
            final outReal = pnorm(fs.realPath(out));
            String? setupPath;
            for (final name in unpackedFiles) {
              final f = pjoin(out, name);
              if (pnorm(pdir(fs.realPath(f))) != outReal) {
                return 'The unpacked installer contains unexpected links.';
              }
              fs.markDownloaded(f, hostUrl: e.url);
              final h = trust.hold(f, null);
              if (h == null) {
                return 'The unpacked installer changed during verification. Nothing was started.';
              }
              holds.add(h);
              final targetPath = h.canonicalPath.isNotEmpty ? h.canonicalPath : f;
              final isSetupFile = name.toLowerCase() == e.unpack.toLowerCase();
              if (isSetupFile) {
                setupPath = targetPath;
              }
              if (isSetupFile || looksLikeProgram(fs.head(f, 4) ?? const <int>[])) {
                final serr = trust.check(targetPath, e.signer);
                if (serr != null) return serr;
              }
            }
            if (setupPath == null) return 'The setup of the download is missing.';
            report?.call('Installing...', -1);
            return await start(setupPath, '', 2 * 3600000);
          } finally {
            for (final h in holds) {
              h.release();
            }
            fs.deleteTree(out);
          }
        }
        report?.call('Installing...', -1);
        return await start(heldExe, '', 2 * 3600000);
      } finally {
        held.release();
      }
    } on Object catch (x) {
      return plainFailure(x);
    } finally {
      if (zipped != null && fs.exists(zipped)) fs.delete(zipped);
    }
  }

  Future<String?> _download(RedistEntry e, String file, void Function(String, double)? report, Future<void>? cancel, Duration idle) async {
    DownloadResponse? r;
    try {
      r = await downloader.open(e.url);
    } on DownloadRefused catch (x) {
      return x.message;
    }
    if (r == null) return 'Download failed: no connection.';
    if (r.status != 200) {
      r.cancel?.call();
      return 'Download failed: HTTP ${r.status}.';
    }
    if (r.length != null && r.length != e.size) {
      r.cancel?.call();
      return 'The download has another size than expected.';
    }
    final h = Sha256Hasher();
    final b = BytesBuilder(copy: false);
    try {
      await for (final c in guardedBody(r, e.fileName, cancel, idle)) {
        if (b.length + c.length > e.size) {
          r.cancel?.call();
          return 'The download is bigger than expected.';
        }
        b.add(c);
        h.add(c);
        report?.call('Downloading...', b.length / e.size);
      }
    } on DownloadRefused catch (x) {
      return x.message;
    }
    if (b.length != e.size) return 'The download is incomplete.';
    if (hexOf(h.close()) != e.sha256) return 'The checksum of the download does not match. Nothing was started.';
    fs.writeAtomic(file, b.takeBytes());
    fs.markDownloaded(file, hostUrl: e.url);
    return null;
  }

  String? _zipOne(String zip, RedistEntry e, String dest) {
    final data = fs.read(zip, max: maxRedistBytes);
    if (data == null) return 'Not a zip file.';
    final dir = zipDirectory(data, maxEntries: 1000);
    if (dir == null) return 'The zip file is damaged.';
    for (final z in dir) {
      if (z.name != e.zipFile) continue;
      if (z.isUnixSymlink || e.zipSize <= 0 || e.zipSize > maxRedistBytes || z.size != e.zipSize) return 'The zip file is damaged.';
      final out = zipRead(data, z, inflate, maxInMemory: maxRedistBytes);
      if (out == null) return 'The zip file is damaged.';
      if (sha256Hex(out) != e.zipSha256) return 'The checksum of the installer does not match. Nothing was started.';
      fs.writeAtomic(dest, out);
      fs.markDownloaded(dest, hostUrl: e.url);
      return null;
    }
    return 'The installer is missing in the download.';
  }
}

/// Used by tests: an in-memory hold that refuses a changed file.
class MemTrust implements InstallerTrust {
  MemTrust(this.fs, {this.signers = const {}});
  final LibFs fs;
  final Map<String, String> signers;
  final Set<String> held = {};
  @override
  String? check(String file, String signer) {
    final s = signers[file];
    if (s == null) return 'The signature is not valid (0x800B0100).';
    return s == signer ? null : 'Signed by $s, not by $signer.';
  }

  @override
  String signerName(String file) => signers[file] ?? '';
  @override
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes}) {
    final b = fs.read(file, max: maxBytes);
    if (b == null || sha256 != null && sha256Hex(b) != sha256) return null;
    held.add(file);
    return _MemHeld(() => held.remove(file), canonicalPath: fs.realPath(file));
  }
}

class _MemHeld implements HeldFile {
  _MemHeld(this._f, {this.canonicalPath = ''});
  final void Function() _f;
  @override
  final String canonicalPath;
  @override
  void release() => _f();
}
