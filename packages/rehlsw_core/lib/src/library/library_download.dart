/// Downloads of free clients (08-library G29, G31 to G34): the transport as an interface, redirects and size checked,
/// exact range parts, checksums, install folder checks, the names and places of zip entries, the zip reader, the install steps.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../common/md5.dart';
import '../common/bytes.dart' show hexOf;
import '../common/ip.dart' show isOwnNetwork;
import '../common/plain_failure.dart';
import '../common/sha256.dart';
import '../join/join_args.dart' show quoteArgs, splitOptions;
import 'library_entry.dart';
import 'library_fs.dart';
import 'library_manifests.dart';

/// Download cap (G29): the unpack limit; budgets are goals, the size is shown before the download.
const int maxDownloadBytes = 2000 * 1024 * 1024;
const int maxRedirects = 5;
const int maxRangeBytes = 4 * 1024 * 1024;
const int maxUnpackedBytes = 2000 * 1024 * 1024;
const int maxUnpackedFiles = 20000;

/// One answer of the transport: status, lower case headers, the body as a stream (read only as far as needed).
class DownloadResponse {
  DownloadResponse(this.status, this.headers, this.body, {this.cancel});
  final int status;
  final Map<String, String> headers;
  final Stream<List<int>> body;
  final void Function()? cancel;
  int? get length => int.tryParse(headers['content-length'] ?? '');
}

/// HTTP GET that never follows redirects by itself; the certificate checked normally. The real one in io.dart.
abstract class DownloadTransport {
  /// null = no connection. [head] asks only the headers.
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false});
}

bool _ownHost(String host) {
  var h = host.toLowerCase();
  while (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  return h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || h == '0.0.0.0' || isOwnNetwork(h);
}

/// Classifies why a download or release lookup failed so callers know whether a fallback URL may be tried.
enum DownloadFailureKind {
  /// Unclassified refusal (do not assume remote unavailability unless matched).
  other,

  /// Remote host or asset is unavailable (HTTP 404/410/5xx, missing release asset, no connection, timeout).
  remoteUnavailable,

  /// User cancelled the operation. Never fall back.
  cancelled,

  /// Downloaded bytes or release digest failed checksum verification. Never fall back.
  checksumMismatch,

  /// Local filesystem error. Never fall back.
  localDisk,
}

/// A download refused by a rule (size, address, checksum).
class DownloadRefused implements Exception {
  const DownloadRefused(this.message, {this.kind = DownloadFailureKind.other});
  final String message;
  final DownloadFailureKind kind;
  @override
  String toString() => message;
}

/// True when an HTTP status code indicates remote unavailability (404, 410, 429, or 5xx).
bool isRemoteUnavailableStatus(int status) => status == 404 || status == 410 || status == 429 || (status >= 500 && status <= 599);

final RegExp _remoteHttpStatusRx = RegExp(r'\b(?:HTTP\s+|answered\s+)(404|410|429|5\d\d)\b');
final RegExp _missingAssetRx = RegExp(r'^The release .+ has no file .+\.$');

/// True when [error] indicates remote unavailability (HTTP 404/410/5xx, missing release asset,
/// DNS/TCP/timeout/no-connection error) and a manifest fallback URL may be tried.
///
/// Always returns false for user cancellation, checksum mismatches, and local disk errors.
bool isRemoteUnavailableError(Object error) {
  if (isFileSystemFailure(error)) return false;
  if (error is DownloadRefused) {
    switch (error.kind) {
      case DownloadFailureKind.cancelled:
      case DownloadFailureKind.checksumMismatch:
      case DownloadFailureKind.localDisk:
        return false;
      case DownloadFailureKind.remoteUnavailable:
        return true;
      case DownloadFailureKind.other:
        final msg = error.message;
        if (msg == 'Cancelled.') return false;
        if (msg.contains('checksum') || msg.contains('differs from the announced one') || msg.contains('differs from the one in the manifest')) {
          return false;
        }
        if (_remoteHttpStatusRx.hasMatch(msg) || _missingAssetRx.hasMatch(msg)) return true;
        if (msg.startsWith('No connection for ') || msg.endsWith(' does not answer.') || msg.contains('no data came for ')) {
          return true;
        }
        return false;
    }
  }
  return isNetworkUnavailableFailure(error);
}

/// Opens downloads: at most 5 redirects (never from https to http), over 600 MB refused from the length header before a byte is read.
class Downloader {
  Downloader(this.transport, {this.maxBytes = maxDownloadBytes, this.resolveHost});
  final DownloadTransport transport;
  final int maxBytes;

  /// Optional DNS resolver used to validate redirect target hosts before following redirects.
  final Future<List<String>> Function(String host)? resolveHost;

  /// The answer after redirects; a 6th redirect is returned as it is. Throws [DownloadRefused] when the file is too big.
  Future<DownloadResponse?> open(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final got = await _openResolved(url, headers: headers, head: head);
    return got?.$1;
  }

  Future<(DownloadResponse, String)?> _openResolved(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    var cur = url;
    for (var hop = 0;; hop++) {
      final r = await transport.get(cur, headers: headers, head: head);
      if (r == null) return null;
      final loc = r.headers['location'];
      if (r.status >= 300 && r.status < 400 && r.status != 304 && loc != null && hop < maxRedirects) {
        r.cancel?.call();
        final Uri? next;
        try {
          next = Uri.tryParse(cur)?.resolve(loc);
        } on FormatException {
          throw const DownloadRefused('The download redirect is not valid.');
        }
        if (next == null || (next.scheme != 'https' && next.scheme != 'http')) return null;
        final curUri = Uri.parse(cur);
        if (curUri.scheme == 'https' && next.scheme != 'https') throw const DownloadRefused('The download left https.');
        // a foreign host never sends the program to this computer or the own network (16 X23)
        // (a host of the own network may send on inside it: a LAN mirror, the test servers)
        if (next.host.isEmpty || (!_ownHost(curUri.host) && _ownHost(next.host))) {
          throw const DownloadRefused('The download was redirected into a private network.');
        }
        if (!_ownHost(curUri.host) && resolveHost != null) {
          final List<String> addrs;
          try {
            addrs = await resolveHost!(next.host);
          } on Object {
            return null;
          }
          if (addrs.isEmpty || addrs.any(isOwnNetwork)) {
            throw const DownloadRefused('The download was redirected into a private network.');
          }
        }
        cur = next.toString();
        continue;
      }
      if (!head && r.status >= 200 && r.status < 300 && (r.length ?? 0) > maxBytes) {
        r.cancel?.call();
        throw const DownloadRefused('The file is bigger than allowed.');
      }
      return (r, cur);
    }
  }

  /// The bytes of an answer, at most [max] (more is refused while reading, a missing length too).
  static Future<Uint8List> readAll(DownloadResponse r, int max, {Duration idle = downloadIdle, Future<void>? cancel}) async {
    final b = BytesBuilder(copy: false);
    await for (final c in guardedBody(r, 'download', cancel, idle)) {
      if (b.length + c.length > max) {
        r.cancel?.call();
        throw const DownloadRefused('The file is bigger than allowed.');
      }
      b.add(c);
    }
    return b.takeBytes();
  }

  /// Bytes from..to of a file (a zip directory): only an exact 206 answer of at most 4 MB; null otherwise.
  Future<Uint8List?> range(String url, int from, int to, {Duration idle = downloadIdle, Future<void>? cancel}) async {
    if (from < 0 || to < from || to - from + 1 > maxRangeBytes) return null;
    final want = to - from + 1;
    DownloadResponse? r;
    try {
      r = await open(url, headers: {'range': 'bytes=$from-$to'});
    } on DownloadRefused {
      return null;
    }
    if (r == null) return null;
    if (r.status != 206) {
      r.cancel?.call();
      return null;
    }
    final b = BytesBuilder(copy: false);
    try {
      await for (final c in guardedBody(r, 'download', cancel, idle)) {
        if (b.length + c.length > want) {
          r.cancel?.call();
          return null;
        }
        b.add(c);
      }
    } on DownloadRefused {
      return null;
    }
    return b.length == want ? b.takeBytes() : null;
  }
}

/// A release file as the resolver names it.
class ReleaseAsset {
  const ReleaseAsset({required this.url, required this.size, this.sha256 = '', this.md5 = '', this.release = '', required this.name, this.published = '', this.page = ''});
  final String url, sha256, md5, release, name, published, page;
  final int size;
  bool get hasHash => sha256.isNotEmpty;
}

/// Checksums of bytes in parts (either or both SHA-256 and MD5).
class DownloadHash {
  DownloadHash({bool sha256 = true, bool md5 = true})
      : _s = sha256 ? Sha256Hasher() : null,
        _m = md5 ? Md5Hasher() : null;
  final Sha256Hasher? _s;
  final Md5Hasher? _m;
  String? _sha, _md5;
  void add(List<int> b) {
    _s?.add(b);
    _m?.add(b);
  }

  void close() {
    final s = _s;
    if (s != null) _sha = hexOf(s.close());
    final m = _m;
    if (m != null) _md5 = hexOf(m.close());
  }

  String get sha256 => _s == null ? '' : _sha!;
  String get md5 => _m == null ? '' : _md5!;
}

/// Verifies the file digest against SHA-256 only (MD5 is never accepted as a trust hash):
/// returns the check name ('SHA-256') or null, and the computed SHA-256 digest.
(String?, String) verifyDigest(String sha256Got, String md5Got, ReleaseAsset a) {
  if (a.sha256.isNotEmpty) return (sha256Got == a.sha256.toLowerCase() ? 'SHA-256' : null, sha256Got);
  return (null, sha256Got);
}

/// Is the chosen install folder usable (G31)? null = yes, else the reason.
String? checkInstallTarget(LibFs fs, String root, String dir, {bool allowExisting = false}) {
  if (root.trim().isEmpty || dir.trim().isEmpty) return 'Choose a folder.';
  if (!isRooted(root)) return 'Give the full path of a folder.';
  if (allowExisting) return null;
  final t = pjoin(root, dir);
  if (fs.dirExists(t) && (fs.files(t).isNotEmpty || fs.dirs(t).isNotEmpty) && !fs.exists(pjoin(t, gameMarker))) {
    return 'The folder $dir already has other files. Choose another folder.';
  }
  return null;
}

/// Program and script types extras never hold (G32).
const List<String> blockedExtensions = [
  '.exe', '.dll', '.bat', '.cmd', '.ps1', '.psm1', '.vbs', '.vbe', '.wsf', '.hta', '.msi', '.msc', '.scr', '.com', '.pif', '.vxd', '.sys', '.drv', '.ocx', '.cpl', //
  '.lnk', '.url', '.reg', '.jar', '.js', '.jse', '.wsh', '.vb', '.chm', '.scf', '.msp', '.mst', '.appref-ms', '.diagcab', '.library-ms', '.search-ms', '.inf', '.py', '.pyw', //
  '.sh', '.so', '.dylib', '.desktop', '.appimage', '.command', '.run',
];

/// Shared library extensions explicitly allowed for trusted shipped library packs (`libs: yes`).
const List<String> sharedLibraryExtensions = ['.dll', '.so'];

/// True when [e] is a safe relative path ending in `.dll` or `.so` (never `.exe`, scripts, or `.rehlsw` markers).
bool isSharedLibraryName(String e) {
  final parts = e.split('/');
  if (parts.any((x) => x.isEmpty || x.endsWith('.') || x.endsWith(' ') || x.contains(':'))) return false;
  final file = parts.last.toLowerCase();
  if (file.startsWith('.rehlsw')) return false;
  final i = file.lastIndexOf('.');
  final ext = i < 0 ? '' : file.substring(i);
  return sharedLibraryExtensions.contains(ext);
}

bool _libAllowed(String rel, bool allowLibraries) => allowLibraries && isSharedLibraryName(rel);

/// A name an extra may use (G32): no trailing dot or blank, no colon, no versioned shared library, no own marker, an extension that is not a program.
bool extraNameOk(String e, {bool allowLibraries = false}) {
  final parts = e.split('/');
  if (parts.any((x) => x.isEmpty || x.endsWith('.') || x.endsWith(' ') || x.contains(':'))) return false;
  final file = parts.last.toLowerCase();
  if (file.startsWith('.rehlsw') || RegExp(r'\.so(\.[0-9]+)+$').hasMatch(file)) return false;
  final i = file.lastIndexOf('.');
  final ext = i < 0 ? '' : file.substring(i);
  if (allowLibraries && sharedLibraryExtensions.contains(ext)) return true;
  return ext.length > 1 && !blockedExtensions.contains(ext);
}

/// The first bytes of a program: MZ, ELF, Mach-O, #!.
bool looksLikeProgram(List<int> h) =>
    h.length >= 2 && (h[0] == 0x4D && h[1] == 0x5A || h[0] == 0x23 && h[1] == 0x21) ||
    h.length >= 4 &&
        (h[0] == 0x7F && h[1] == 0x45 && h[2] == 0x4C && h[3] == 0x46 ||
            h[0] == 0xFE && h[1] == 0xED && h[2] == 0xFA && (h[3] == 0xCE || h[3] == 0xCF) ||
            (h[0] == 0xCE || h[0] == 0xCF) && h[1] == 0xFA && h[2] == 0xED && h[3] == 0xFE ||
            h[0] == 0xCA && h[1] == 0xFE && h[2] == 0xBA && h[3] == 0xBE);

/// A raw deflate unpacker in parts (dart:io RawZLibFilter in io.dart): what [add] and [finish] give is unpacked data.
abstract class ChunkInflater {
  /// Feeds packed bytes; every unpacked part goes to [out] as soon as it is made; [out] returns false to stop (then false here).
  bool add(Uint8List packed, bool Function(Uint8List part) out);

  /// The end of the packed data.
  bool finish(bool Function(Uint8List part) out);
}

typedef ChunkInflaterFactory = ChunkInflater Function();

/// Compression wrapping a tar stream.
enum TarCompression { none, gz, bz2, xz }

/// Ownership marker written inside reHLSW-managed staging directories so pre-existing neighbor folders are never deleted blindly.
const String stageOwnerMarker = '.rehlsw-stage';

/// Ownership marker written inside reHLSW-managed rollback directories so pre-existing neighbor folders are never deleted blindly.
const String undoOwnerMarker = '.rehlsw-undo';

/// Marker written inside an `.undo/cN` directory when rollback left unrestored originals.
const String undoKeepMarker = '.rehlsw-keep';

final RegExp _legacyUndoRunRx = RegExp(r'^c\d+$');

/// True when [name] is a single direct child filename with no path separators or dot segments.
bool isSafeChildName(String name) =>
    name.isNotEmpty && name != '.' && name != '..' && !name.contains('/') && !name.contains(r'\');

bool _isOwnedWorkDir(LibFs fs, String dir, String marker) {
  final rawFs = unwrapLibFs(fs);
  if (rawFs is LinkInspectFs && rawFs.isLink(dir)) return false;
  if (fs.exists(dir)) return false;
  if (!fs.dirExists(dir)) return true;
  if (rawFs is LinkInspectFs && rawFs.hasLinks(dir)) return false;
  return fs.exists(pjoin(dir, marker)) || (fs.files(dir).isEmpty && fs.dirs(dir).isEmpty);
}

/// True when [dir] is an existing, link-free directory carrying reHLSW's staging ownership marker.
bool isMarkedStageDir(LibFs fs, String dir) {
  final rawFs = unwrapLibFs(fs);
  if (rawFs is LinkInspectFs && rawFs.isLink(dir)) return false;
  if (fs.exists(dir) || !fs.dirExists(dir)) return false;
  if (rawFs is LinkInspectFs && rawFs.hasLinks(dir)) return false;
  return fs.exists(pjoin(dir, stageOwnerMarker));
}

/// True when [dir] does not exist, is an empty real directory without links, or carries reHLSW's staging ownership marker.
bool isOwnedStageDir(LibFs fs, String dir) => _isOwnedWorkDir(fs, dir, stageOwnerMarker);

/// True when [dir] does not exist, is an empty real directory without links, carries reHLSW's rollback
/// ownership marker, or matches a legacy unmarked link-free `.undo/cN` layout.
bool isOwnedUndoDir(LibFs fs, String dir) {
  if (_isOwnedWorkDir(fs, dir, undoOwnerMarker)) return true;
  final rawFs = unwrapLibFs(fs);
  if (rawFs is LinkInspectFs && rawFs.isLink(dir)) return false;
  if (fs.exists(dir) || !fs.dirExists(dir)) return false;
  if (rawFs is LinkInspectFs && rawFs.hasLinks(dir)) return false;
  if (fs.files(dir).isNotEmpty) return false;
  final subdirs = fs.dirs(dir);
  if (subdirs.isEmpty) return false;
  for (final d in subdirs) {
    if (!_legacyUndoRunRx.hasMatch(d)) return false;
    if (rawFs is LinkInspectFs && rawFs.hasLinks(pjoin(dir, d))) return false;
  }
  return true;
}

/// Best-effort deletion of a reHLSW-owned staging directory. Removes child folders and files first
/// and deletes the ownership marker and root only when no leftovers remain. Returns true if removed or absent.
bool tryDeleteOwnedStageDir(LibFs fs, String stage) {
  if (!fs.dirExists(stage)) return true;
  if (!isOwnedStageDir(fs, stage)) return false;
  var keptAny = false;
  for (final d in fs.dirs(stage)) {
    if (!isSafeChildName(d)) {
      keptAny = true;
      continue;
    }
    try {
      fs.deleteTree(pjoin(stage, d));
    } on Object {
      // Locked leftover stays for a later attempt.
    }
  }
  for (final f in fs.files(stage)) {
    if (f == stageOwnerMarker) continue;
    if (!isSafeChildName(f)) {
      keptAny = true;
      continue;
    }
    try {
      fs.delete(pjoin(stage, f));
    } on Object {
      // Locked leftover stays for a later attempt.
    }
  }
  if (keptAny) return false;
  final remainingDirs = fs.dirs(stage);
  final remainingFiles = fs.files(stage);
  final onlyMarker =
      remainingDirs.isEmpty && (remainingFiles.isEmpty || (remainingFiles.length == 1 && remainingFiles.first == stageOwnerMarker));
  if (!onlyMarker) return false;
  try {
    fs.deleteTree(stage);
    return !fs.dirExists(stage);
  } on Object {
    return false;
  }
}

/// Best-effort deletion of a reHLSW-owned rollback directory. Removes child folders and files first,
/// preserves any `cN` run marked with [undoKeepMarker], and deletes the ownership marker and root only when empty.
void tryDeleteOwnedUndoDir(LibFs fs, String undo) {
  if (!fs.dirExists(undo) || !isOwnedUndoDir(fs, undo)) return;
  var keptAny = false;
  for (final d in fs.dirs(undo)) {
    if (!isSafeChildName(d)) {
      keptAny = true;
      continue;
    }
    final child = pjoin(undo, d);
    if (fs.exists(pjoin(child, undoKeepMarker))) {
      keptAny = true;
      continue;
    }
    try {
      fs.deleteTree(child);
    } on Object {
      // Locked leftover stays for a later attempt.
    }
  }
  for (final f in fs.files(undo)) {
    if (f == undoOwnerMarker) continue;
    if (!isSafeChildName(f)) {
      keptAny = true;
      continue;
    }
    try {
      fs.delete(pjoin(undo, f));
    } on Object {
      // Locked leftover stays for a later attempt.
    }
  }
  if (keptAny) return;
  final remainingDirs = fs.dirs(undo);
  final remainingFiles = fs.files(undo);
  final onlyMarker =
      remainingDirs.isEmpty && (remainingFiles.isEmpty || (remainingFiles.length == 1 && remainingFiles.first == undoOwnerMarker));
  if (!onlyMarker) return;
  try {
    fs.deleteTree(undo);
  } on Object {
    // Best effort: a still-locked leftover stays for a later attempt.
  }
}

/// Where a zip entry of an item lands (G33), or null when not taken. Absolute paths are refused before strip or flatten.
String? placeEntry(ClientItem it, String entry, {bool allowPrograms = false, bool allowLibraries = false}) {
  if (entry.startsWith('/') || entry.startsWith(r'\')) return null;
  var e = entry.replaceAll(r'\', '/');
  // tar names often start with ./ (neoRTCW): the dot folders go
  if (e.contains('./')) e = [for (final x in e.split('/')) if (x != '.') x].join('/');
  if (e.isEmpty || e.endsWith('/')) return null;
  // the program's own marker names never come from an archive (a client archive could
  // bring its own marker, and old uninstall script names stay refused too)
  if (e.split('/').any((x) => x.toLowerCase().startsWith('.rehlsw'))) return null;
  if (!allowPrograms && !extraNameOk(e, allowLibraries: allowLibraries || it.allowLibraries)) return null;
  if (it.strip > 0) {
    final parts = e.split('/');
    if (parts.length <= it.strip) return null;
    e = parts.skip(it.strip).join('/');
  }
  if (it.into.isNotEmpty) e = '${it.into}$e';
  String flat(String x) => it.flatten ? x.substring(x.lastIndexOf('/') + 1) : x;
  if (it.only.isNotEmpty) {
    for (final o in it.only) {
      if (!o.endsWith('/') && e.toLowerCase() == o.toLowerCase()) return flat(o);
    }
    return it.only.any((o) => o.endsWith('/') && e.toLowerCase().startsWith(o.toLowerCase())) ? flat(e) : null;
  }
  return flat(e);
}

/// A safe relative place: no "..", empty part or colon, and no name Windows cuts or maps elsewhere (NUL, DEL, control
/// character, `<>"|?*`, trailing dot or blank, or a device name like CON or com1.txt).
bool safeRelative(String rel) =>
    rel.isNotEmpty && !rel.startsWith('/') && !rel.split('/').any((x) => x == '..' || x.isEmpty || x.contains(':') || !_winNameOk(x));

/// A backslash is a separator for Windows, so a relative path is written with `/` only.
final RegExp _winBad = RegExp(r'[\x00-\x1F\x7F<>"|?*\\]|[. ]$');

/// Device names as 16 X51 lists them: also the console devices, COM and LPT with a superscript digit, blanks before the dot.
final RegExp _winDevice = RegExp('^(con|prn|aux|nul|conin\\\$|conout\\\$|com[0-9\u00B9\u00B2\u00B3]|lpt[0-9\u00B9\u00B2\u00B3]) *(\\..*)?\$', caseSensitive: false);
bool _winNameOk(String x) => !_winBad.hasMatch(x) && !_winDevice.hasMatch(x.trimRight());

/// One entry of a zip's central directory.
class ZipEntry {
  const ZipEntry(this.name, this.method, this.packedSize, this.size, this.localOffset, {this.externalFileAttributes = 0});
  final String name;
  final int method, packedSize, size, localOffset, externalFileAttributes;

  /// True when the upper 16 bits of [externalFileAttributes] carry POSIX S_IFLNK (0xA000).
  bool get isUnixSymlink => ((externalFileAttributes >> 16) & 0xF000) == 0xA000;
}

/// Zip entries are taken up to this size (large entries stream in 1 MB chunks, smaller ones may read in memory).
const int maxZipEntryBytes = maxDownloadBytes;

/// Maximum packed or unpacked size allowed for a single in-memory [zipReadOf] read.
const int maxInMemoryZipBytes = 16 * 1024 * 1024;
const int _zipStreamThreshold = 1 << 20;
const int _maxCentralDirectory = 16 * 1024 * 1024;

/// The central directory of a zip (no zip64), bounded: at most [maxEntries]; null when broken.
List<ZipEntry>? zipDirectory(Uint8List data, {int maxEntries = maxUnpackedFiles}) => zipDirectoryOf(BytesSource(data), maxEntries: maxEntries);

/// The same from any source: only the tail and the directory are read.
List<ZipEntry>? zipDirectoryOf(ByteSource src, {int maxEntries = maxUnpackedFiles}) {
  final len = src.length;
  if (len < 22) return null;
  final tailLen = len < 22 + 65535 ? len : 22 + 65535;
  final tail = src.read(len - tailLen, tailLen);
  if (tail.length != tailLen) return null;
  final tb = ByteData.sublistView(tail);
  var eocd = -1;
  for (var i = tail.length - 22; i >= 0; i--) {
    if (tb.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) return null;
  final count = tb.getUint16(eocd + 10, Endian.little);
  if (count > maxEntries) return null;
  final cdSize = tb.getUint32(eocd + 12, Endian.little), cdOff = tb.getUint32(eocd + 16, Endian.little);
  if (cdSize > _maxCentralDirectory || cdOff + cdSize > len) return null;
  final data = src.read(cdOff, cdSize);
  if (data.length != cdSize) return null;
  final bd = ByteData.sublistView(data);
  var pos = 0;
  final out = <ZipEntry>[];
  for (var k = 0; k < count; k++) {
    if (pos + 46 > data.length || bd.getUint32(pos, Endian.little) != 0x02014b50) return null;
    final method = bd.getUint16(pos + 10, Endian.little), nl = bd.getUint16(pos + 28, Endian.little);
    final el = bd.getUint16(pos + 30, Endian.little), cl = bd.getUint16(pos + 32, Endian.little);
    final cs = bd.getUint32(pos + 20, Endian.little), us = bd.getUint32(pos + 24, Endian.little), extAttr = bd.getUint32(pos + 38, Endian.little), lo = bd.getUint32(pos + 42, Endian.little);
    if (pos + 46 + nl > data.length || cs == 0xFFFFFFFF || us == 0xFFFFFFFF) return null;
    out.add(ZipEntry(utf8.decode(Uint8List.sublistView(data, pos + 46, pos + 46 + nl), allowMalformed: true), method, cs, us, lo, externalFileAttributes: extAttr));
    pos += 46 + nl + el + cl;
  }
  return out;
}

/// Where the packed bytes of an entry start; null when the local header is broken.
int? zipEntryStart(ByteSource src, ZipEntry e) {
  final h = src.read(e.localOffset, 30);
  if (h.length != 30) return null;
  final hb = ByteData.sublistView(h);
  if (hb.getUint32(0, Endian.little) != 0x04034b50) return null;
  final start = e.localOffset + 30 + hb.getUint16(26, Endian.little) + hb.getUint16(28, Endian.little);
  return start + e.packedSize > src.length ? null : start;
}

/// Raw deflate with a hard output limit; null when not deflate data or longer than [max]. The platform (io.dart) gives it.
typedef BoundedInflate = Uint8List? Function(Uint8List packed, int max);

/// The bytes of one entry (stored or deflate), exactly its size; null when broken.
Uint8List? zipRead(Uint8List data, ZipEntry e, BoundedInflate inflate, {int maxInMemory = maxInMemoryZipBytes}) =>
    zipReadOf(BytesSource(data), e, inflate, maxInMemory: maxInMemory);

Uint8List? zipReadOf(ByteSource src, ZipEntry e, BoundedInflate inflate, {int maxInMemory = maxInMemoryZipBytes}) {
  final cap = maxInMemory < maxZipEntryBytes ? maxInMemory : maxZipEntryBytes;
  if (e.size < 0 || e.packedSize < 0 || e.size > cap || e.packedSize > cap) return null;
  if (e.method == 0 && e.size != e.packedSize) return null;
  final start = zipEntryStart(src, e);
  if (start == null) return null;
  final raw = src.read(start, e.packedSize);
  if (raw.length != e.packedSize) return null;
  final Uint8List? out;
  if (e.method == 0) {
    out = raw;
  } else if (e.method == 8) {
    out = inflate(raw, e.size);
  } else {
    return null;
  }
  return out != null && out.length == e.size ? out : null;
}

/// A stored entry copied into [w] in parts of 1 MB; false when broken.
bool zipCopyStored(ByteSource src, ZipEntry e, LibFsWriter w) {
  if (e.method != 0 || e.size != e.packedSize) return false;
  final start = zipEntryStart(src, e);
  if (start == null) return false;
  for (var at = 0; at < e.size; at += 1 << 20) {
    final n = e.size - at < 1 << 20 ? e.size - at : 1 << 20;
    final part = src.read(start + at, n);
    if (part.length != n) return false;
    w.add(part);
  }
  return true;
}

/// The size an item takes, read from the central directory at the end of the zip by two range parts.
/// Returns null immediately for non-ZIP archives or when the range cannot be read.
Future<int?> diskSizeOf(Downloader d, ClientItem it, ReleaseAsset a, {bool allowPrograms = false, bool allowLibraries = false}) async {
  if (!a.name.toLowerCase().endsWith('.zip')) return null;
  final tailLen = a.size < 70000 ? a.size : 70000;
  if (tailLen < 22) return null;
  final tail = await d.range(a.url, a.size - tailLen, a.size - 1);
  if (tail == null) return null;
  final bd = ByteData.sublistView(tail);
  var p = -1;
  for (var i = tail.length - 22; i >= 0; i--) {
    if (bd.getUint32(i, Endian.little) == 0x06054b50) {
      p = i;
      break;
    }
  }
  if (p < 0) return null;
  final cdSize = bd.getUint32(p + 12, Endian.little), cdOff = bd.getUint32(p + 16, Endian.little);
  if (cdSize == 0xFFFFFFFF || cdOff == 0xFFFFFFFF || cdSize == 0 || cdSize > maxRangeBytes) return null;
  final cd = await d.range(a.url, cdOff, cdOff + cdSize - 1);
  if (cd == null) return null;
  final cb = ByteData.sublistView(cd);
  var sum = 0, pos = 0;
  while (pos + 46 <= cd.length && cb.getUint32(pos, Endian.little) == 0x02014B50) {
    final size = cb.getUint32(pos + 24, Endian.little);
    final nl = cb.getUint16(pos + 28, Endian.little), el = cb.getUint16(pos + 30, Endian.little), cl = cb.getUint16(pos + 32, Endian.little);
    if (size == 0xFFFFFFFF || pos + 46 + nl > cd.length) return null;
    if (placeEntry(it, utf8.decode(Uint8List.sublistView(cd, pos + 46, pos + 46 + nl), allowMalformed: true), allowPrograms: allowPrograms, allowLibraries: allowLibraries) != null) sum += size;
    pos += 46 + nl + el + cl;
  }
  return sum;
}

/// What an install of zips does on disk, staged (G31, G33, X53): every file goes into a staging folder next to the target, then
/// all are moved in; a failure removes the staging folder and touches nothing else.
class StagedFiles {
  StagedFiles(this.fs, this.target, {String? stageDir}) : stage = stageDir ?? '$target.part' {
    if (!isOwnedStageDir(fs, stage)) {
      throw DownloadRefused('Refusing to remove pre-existing folder $stage that was not created by reHLSW.', kind: DownloadFailureKind.localDisk);
    }
    if (fs.dirExists(stage) && !tryDeleteOwnedStageDir(fs, stage)) {
      throw DownloadRefused('Could not clean staging folder $stage.', kind: DownloadFailureKind.localDisk);
    }
  }

  /// Resumes staging into an existing staging directory (used by worker isolates).
  StagedFiles.resume(
    this.fs,
    this.target, {
    String? stageDir,
    Iterable<String> files = const <String>[],
    Iterable<String> executables = const <String>[],
    this.bytes = 0,
    int entries = 0,
  }) : stage = stageDir ?? '$target.part',
       _entries = entries {
    this.files.addAll(files);
    this.executables.addAll(executables);
  }

  final LibFs fs;
  final String target, stage;
  final Set<String> files = {};
  final Set<String> executables = {};
  int bytes = 0;
  int _entries = 0;

  /// Number of entries staged so far (bounded by [maxUnpackedFiles]).
  int get entryCount => _entries;

  /// Replaces tracked state with a worker isolate's updated snapshot.
  void absorb({
    required Iterable<String> files,
    required Iterable<String> executables,
    required int bytes,
    required int entries,
  }) {
    this.files
      ..clear()
      ..addAll(files);
    this.executables
      ..clear()
      ..addAll(executables);
    this.bytes = bytes;
    _entries = entries;
  }

  static Future<void> _maybeYield(Stopwatch sw, bool Function()? cancelled) async {
    if (cancelled?.call() ?? false) {
      throw const DownloadRefused('Cancelled.');
    }
    if (sw.elapsedMilliseconds >= 16) {
      await Future<void>.delayed(Duration.zero);
      sw.reset();
      if (cancelled?.call() ?? false) {
        throw const DownloadRefused('Cancelled.');
      }
    }
  }

  /// Adds the taken entries of a zip; throws [DownloadRefused] on a bound or an unsafe path.
  int addZip(Uint8List zip, ClientItem it, BoundedInflate inflate, {bool allowPrograms = false, bool allowLibraries = false}) =>
      addZipSource(BytesSource(zip), it, inflate, allowPrograms: allowPrograms, allowLibraries: allowLibraries);

  /// The same from a zip on disk ([LibFs.openRead]): stored entries are copied in parts, never the whole zip in memory.
  /// With [stream] deflated entries over 1 MB are unpacked in parts into their file, the size bound kept while unpacking.
  int addZipSource(ByteSource zip, ClientItem it, BoundedInflate inflate, {bool allowPrograms = false, bool allowLibraries = false, ChunkInflaterFactory? stream}) {
    final libs = allowLibraries || it.allowLibraries;
    final dir = zipDirectoryOf(zip);
    if (dir == null) throw DownloadRefused('${it.name}: not a zip file or too many entries.');
    var n = 0;
    for (final e in dir) {
      if (e.isUnixSymlink || e.name.startsWith('/') || e.name.startsWith(r'\')) {
        throw DownloadRefused('Path not safe: ${e.name}');
      }
      final rel = placeEntry(it, e.name, allowPrograms: allowPrograms, allowLibraries: libs);
      if (rel == null) continue;
      if (!safeRelative(rel)) throw DownloadRefused('Path not safe: ${e.name}');
      bytes += e.size;
      if (bytes > maxUnpackedBytes) throw const DownloadRefused('The packages are bigger than allowed.');
      if (files.length >= maxUnpackedFiles || _entries >= maxUnpackedFiles) throw const DownloadRefused('Too many files.');
      _entries++;
      if (e.size > maxZipEntryBytes || e.packedSize > maxZipEntryBytes) throw DownloadRefused('${it.name}: an entry is bigger than allowed.');
      final shouldStream = e.size > _zipStreamThreshold || e.packedSize > _zipStreamThreshold;
      if (e.method == 8 && shouldStream && stream != null) {
        final r = _inflateTo(zip, e, rel, stream(), allowPrograms, allowLibraries: libs);
        if (r == null) continue;
        files.add(rel);
        n++;
        continue;
      }
      if (e.method == 0 && e.size != e.packedSize) {
        throw DownloadRefused('${it.name}: the zip is damaged.');
      }
      if (e.method == 0 && shouldStream) {
        final start = zipEntryStart(zip, e);
        if (start == null) throw DownloadRefused('${it.name}: the zip is damaged.');
        if (!allowPrograms && !_libAllowed(rel, libs) && looksLikeProgram(zip.read(start, 4))) continue;
        _checkReplace(rel, allowPrograms, allowLibraries: libs);
        final p = _prepareStageFile(rel);
        final w = fs.openWrite(p);
        var ok = false;
        try {
          ok = zipCopyStored(zip, e, w);
        } finally {
          w.close();
          if (!ok) fs.delete(p);
        }
        if (!ok) throw DownloadRefused('${it.name}: the zip is damaged.');
        files.add(rel);
        n++;
        continue;
      }
      final data = zipReadOf(zip, e, inflate);
      if (data == null) throw DownloadRefused('${it.name}: the zip is damaged.');
      if (!allowPrograms && !_libAllowed(rel, libs) && looksLikeProgram(data.length < 4 ? data : Uint8List.sublistView(data, 0, 4))) continue;
      addFile(rel, data, allowPrograms: allowPrograms, allowLibraries: libs);
      n++;
    }
    return n;
  }

  /// Unpacks the zip [name] that an item's archive placed at the top of the staging folder (G33e) into the same place, with the
  /// same places, bounds and program rule, and drops it; the files taken. Throws [DownloadRefused] when it is not there.
  int unpackInner(String name, ClientItem it, BoundedInflate inflate, {bool allowPrograms = false, bool allowLibraries = false, ChunkInflaterFactory? stream}) {
    final rel = files.where((f) => f.toLowerCase() == name.toLowerCase()).firstOrNull;
    final src = rel == null ? null : fs.openRead(pjoin(stage, rel));
    if (rel == null || src == null) throw DownloadRefused('${it.name}: $name is not in the archive.');
    files.remove(rel);
    try {
      return addZipSource(src, ClientItem(name: it.name), inflate, allowPrograms: allowPrograms, allowLibraries: allowLibraries || it.allowLibraries, stream: stream);
    } finally {
      src.close();
      fs.delete(pjoin(stage, rel));
    }
  }

  /// Async, cooperatively cancellable counterpart of [addZipSource] for worker isolates.
  Future<int> addZipSourceAsync(
    ByteSource zip,
    ClientItem it,
    BoundedInflate inflate, {
    bool allowPrograms = false,
    bool allowLibraries = false,
    ChunkInflaterFactory? stream,
    bool Function()? cancelled,
    void Function(int files, int bytes)? onProgress,
  }) async {
    if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
    final libs = allowLibraries || it.allowLibraries;
    final dir = zipDirectoryOf(zip);
    if (dir == null) throw DownloadRefused('${it.name}: not a zip file or too many entries.');
    final sw = Stopwatch()..start();
    var n = 0;
    for (final e in dir) {
      await _maybeYield(sw, cancelled);
      if (e.isUnixSymlink || e.name.startsWith('/') || e.name.startsWith(r'\')) {
        throw DownloadRefused('Path not safe: ${e.name}');
      }
      final rel = placeEntry(it, e.name, allowPrograms: allowPrograms, allowLibraries: libs);
      if (rel == null) continue;
      if (!safeRelative(rel)) throw DownloadRefused('Path not safe: ${e.name}');
      bytes += e.size;
      if (bytes > maxUnpackedBytes) throw const DownloadRefused('The packages are bigger than allowed.');
      if (files.length >= maxUnpackedFiles || _entries >= maxUnpackedFiles) throw const DownloadRefused('Too many files.');
      _entries++;
      if (e.size > maxZipEntryBytes || e.packedSize > maxZipEntryBytes) throw DownloadRefused('${it.name}: an entry is bigger than allowed.');
      final shouldStream = e.size > _zipStreamThreshold || e.packedSize > _zipStreamThreshold;
      if (e.method == 8 && shouldStream && stream != null) {
        final r = await _inflateToAsync(zip, e, rel, stream(), allowPrograms, sw, cancelled, onProgress, allowLibraries: libs);
        if (r == null) continue;
        files.add(rel);
        n++;
        onProgress?.call(files.length, bytes);
        continue;
      }
      if (e.method == 0 && e.size != e.packedSize) {
        throw DownloadRefused('${it.name}: the zip is damaged.');
      }
      if (e.method == 0 && shouldStream) {
        final start = zipEntryStart(zip, e);
        if (start == null) throw DownloadRefused('${it.name}: the zip is damaged.');
        if (!allowPrograms && !_libAllowed(rel, libs) && looksLikeProgram(zip.read(start, 4))) continue;
        _checkReplace(rel, allowPrograms, allowLibraries: libs);
        final p = _prepareStageFile(rel);
        final w = fs.openWrite(p);
        var ok = false;
        try {
          ok = await _zipCopyStoredAsync(zip, e, w, sw, cancelled);
        } on Object {
          w.close();
          fs.delete(p);
          rethrow;
        }
        w.close();
        if (!ok) {
          fs.delete(p);
          throw DownloadRefused('${it.name}: the zip is damaged.');
        }
        files.add(rel);
        n++;
        onProgress?.call(files.length, bytes);
        continue;
      }
      final data = zipReadOf(zip, e, inflate);
      if (data == null) throw DownloadRefused('${it.name}: the zip is damaged.');
      if (!allowPrograms && !_libAllowed(rel, libs) && looksLikeProgram(data.length < 4 ? data : Uint8List.sublistView(data, 0, 4))) continue;
      addFile(rel, data, allowPrograms: allowPrograms, allowLibraries: libs);
      n++;
      onProgress?.call(files.length, bytes);
    }
    return n;
  }

  /// Async, cooperatively cancellable counterpart of [unpackInner] for worker isolates.
  Future<int> unpackInnerAsync(
    String name,
    ClientItem it,
    BoundedInflate inflate, {
    bool allowPrograms = false,
    bool allowLibraries = false,
    ChunkInflaterFactory? stream,
    bool Function()? cancelled,
    void Function(int files, int bytes)? onProgress,
  }) async {
    if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
    final rel = files.where((f) => f.toLowerCase() == name.toLowerCase()).firstOrNull;
    final src = rel == null ? null : fs.openRead(pjoin(stage, rel));
    if (rel == null || src == null) throw DownloadRefused('${it.name}: $name is not in the archive.');
    files.remove(rel);
    try {
      return await addZipSourceAsync(
        src,
        ClientItem(name: it.name),
        inflate,
        allowPrograms: allowPrograms,
        allowLibraries: allowLibraries || it.allowLibraries,
        stream: stream,
        cancelled: cancelled,
        onProgress: onProgress,
      );
    } finally {
      src.close();
      fs.delete(pjoin(stage, rel));
    }
  }

  Future<bool> _zipCopyStoredAsync(ByteSource src, ZipEntry e, LibFsWriter w, Stopwatch sw, bool Function()? cancelled) async {
    if (e.method != 0 || e.size != e.packedSize) return false;
    final start = zipEntryStart(src, e);
    if (start == null) return false;
    for (var at = 0; at < e.size; at += 1 << 20) {
      await _maybeYield(sw, cancelled);
      final n = e.size - at < 1 << 20 ? e.size - at : 1 << 20;
      final part = src.read(start + at, n);
      if (part.length != n) return false;
      w.add(part);
    }
    return true;
  }

  Future<String?> _inflateToAsync(
    ByteSource zip,
    ZipEntry e,
    String rel,
    ChunkInflater inf,
    bool allowPrograms,
    Stopwatch sw,
    bool Function()? cancelled,
    void Function(int files, int bytes)? onProgress, {
    bool allowLibraries = false,
  }) async {
    final start = zipEntryStart(zip, e);
    if (start == null) throw DownloadRefused('$rel: the zip is damaged.');
    LibFsWriter? w;
    var p = pjoin(stage, rel);
    var got = 0;
    var headChecked = false;
    var program = false;
    final first = BytesBuilder();
    bool take(Uint8List o) {
      if (o.isEmpty) return true;
      got += o.length;
      if (got > e.size) throw DownloadRefused('$rel unpacks to more than its zip says.');
      if (!headChecked) {
        first.add(o);
        if (first.length < 4 && got < e.size) return true;
        headChecked = true;
        o = first.takeBytes();
        if (!allowPrograms && !_libAllowed(rel, allowLibraries) && looksLikeProgram(o.length < 4 ? o : Uint8List.sublistView(o, 0, 4))) {
          program = true;
          return false;
        }
        _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
        p = _prepareStageFile(rel);
        w = fs.openWrite(p);
      }
      w!.add(o);
      return true;
    }

    try {
      for (var at = 0; at < e.packedSize; at += 1 << 20) {
        await _maybeYield(sw, cancelled);
        final n = e.packedSize - at < 1 << 20 ? e.packedSize - at : 1 << 20;
        final part = zip.read(start + at, n);
        if (part.length != n) throw DownloadRefused('$rel: the zip is damaged.');
        if (!inf.add(part, take)) return program ? null : throw DownloadRefused('$rel: the zip is damaged.');
        onProgress?.call(files.length, bytes);
      }
      await _maybeYield(sw, cancelled);
      if (!inf.finish(take)) return program ? null : throw DownloadRefused('$rel: the zip is damaged.');
    } on DownloadRefused {
      w?.close();
      fs.delete(p);
      rethrow;
    } on Object {
      w?.close();
      fs.delete(p);
      throw DownloadRefused('$rel: the zip is damaged.');
    }
    w?.close();
    if (got != e.size) {
      fs.delete(p);
      throw DownloadRefused('$rel: the zip is damaged.');
    }
    if (!headChecked) {
      _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
      p = _prepareStageFile(rel);
      final emptyWriter = fs.openWrite(p);
      emptyWriter.close();
    }
    return rel;
  }

  /// A deflated entry unpacked in parts into the staging folder; null when it is a program under a data name (skipped). Throws on a
  /// broken entry or one that unpacks to another size than its header says.
  String? _inflateTo(ByteSource zip, ZipEntry e, String rel, ChunkInflater inf, bool allowPrograms, {bool allowLibraries = false}) {
    final start = zipEntryStart(zip, e);
    if (start == null) throw DownloadRefused('$rel: the zip is damaged.');
    LibFsWriter? w;
    var p = pjoin(stage, rel);
    var got = 0;
    var headChecked = false;
    var program = false;
    // the first bytes wait until 4 are there: the inflater may hand out a single byte
    final first = BytesBuilder();
    bool take(Uint8List o) {
      if (o.isEmpty) return true;
      got += o.length;
      if (got > e.size) throw DownloadRefused('$rel unpacks to more than its zip says.');
      if (!headChecked) {
        first.add(o);
        if (first.length < 4 && got < e.size) return true;
        headChecked = true;
        o = first.takeBytes();
        if (!allowPrograms && !_libAllowed(rel, allowLibraries) && looksLikeProgram(o.length < 4 ? o : Uint8List.sublistView(o, 0, 4))) {
          program = true;
          return false;
        }
        _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
        p = _prepareStageFile(rel);
        w = fs.openWrite(p);
      }
      w!.add(o);
      return true;
    }

    try {
      for (var at = 0; at < e.packedSize; at += 1 << 20) {
        final n = e.packedSize - at < 1 << 20 ? e.packedSize - at : 1 << 20;
        final part = zip.read(start + at, n);
        if (part.length != n) throw DownloadRefused('$rel: the zip is damaged.');
        if (!inf.add(part, take)) return program ? null : throw DownloadRefused('$rel: the zip is damaged.');
      }
      if (!inf.finish(take)) return program ? null : throw DownloadRefused('$rel: the zip is damaged.');
    } on DownloadRefused {
      w?.close();
      fs.delete(p);
      rethrow;
    } on Object {
      w?.close();
      fs.delete(p);
      throw DownloadRefused('$rel: the zip is damaged.');
    }
    w?.close();
    if (got != e.size) {
      fs.delete(p);
      throw DownloadRefused('$rel: the zip is damaged.');
    }
    if (!headChecked) {
      _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
      p = _prepareStageFile(rel);
      final emptyWriter = fs.openWrite(p);
      emptyWriter.close();
    }
    return rel;
  }

  /// One file into the staging folder.
  void _checkReplace(String rel, bool allowPrograms, {bool allowLibraries = false}) {
    if (!safeRelative(rel)) throw DownloadRefused('Path not safe: $rel');
    final existing = pjoin(target, rel);
    if (!allowPrograms && !_libAllowed(rel, allowLibraries) && fs.exists(existing) && (blockedExtensions.contains(pext(rel)) || looksLikeProgram(fs.head(existing, 4) ?? Uint8List(0)))) {
      throw DownloadRefused('An extra may not replace a program: $rel');
    }
  }

  /// A kept file copied from disk in parts of 1 MB (a pk3, an AppImage), never whole in memory.
  void addFileFrom(String rel, ByteSource src, {bool allowPrograms = false, bool allowLibraries = false}) {
    _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
    if (!allowPrograms && !_libAllowed(rel, allowLibraries) && looksLikeProgram(src.read(0, 4))) throw DownloadRefused('An extra may not be a program: $rel');
    if (files.length >= maxUnpackedFiles || _entries >= maxUnpackedFiles) throw const DownloadRefused('Too many files.');
    _entries++;
    bytes += src.length;
    if (bytes > maxUnpackedBytes) throw const DownloadRefused('The packages are bigger than allowed.');
    final p = _prepareStageFile(rel);
    final w = fs.openWrite(p);
    try {
      for (var at = 0; at < src.length; at += 1 << 20) {
        w.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20));
      }
    } finally {
      w.close();
    }
    files.add(rel);
  }

  /// Async, cooperatively cancellable counterpart of [addFileFrom] for worker isolates.
  Future<void> addFileFromAsync(
    String rel,
    ByteSource src, {
    bool allowPrograms = false,
    bool allowLibraries = false,
    bool Function()? cancelled,
    void Function(int files, int bytes)? onProgress,
  }) async {
    if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
    _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
    if (!allowPrograms && !_libAllowed(rel, allowLibraries) && looksLikeProgram(src.read(0, 4))) throw DownloadRefused('An extra may not be a program: $rel');
    if (files.length >= maxUnpackedFiles || _entries >= maxUnpackedFiles) throw const DownloadRefused('Too many files.');
    _entries++;
    bytes += src.length;
    if (bytes > maxUnpackedBytes) throw const DownloadRefused('The packages are bigger than allowed.');
    final p = _prepareStageFile(rel);
    final sw = Stopwatch()..start();
    final w = fs.openWrite(p);
    try {
      for (var at = 0; at < src.length; at += 1 << 20) {
        await _maybeYield(sw, cancelled);
        w.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20));
        onProgress?.call(files.length, bytes);
      }
    } on Object {
      w.close();
      fs.delete(p);
      rethrow;
    }
    w.close();
    files.add(rel);
    onProgress?.call(files.length, bytes);
  }

  void addFile(String rel, List<int> data, {bool allowPrograms = false, bool allowLibraries = false}) {
    _checkReplace(rel, allowPrograms, allowLibraries: allowLibraries);
    final p = _prepareStageFile(rel);
    final w = fs.openWrite(p);
    try {
      if (data.isNotEmpty) w.add(data);
    } finally {
      w.close();
    }
    files.add(rel);
  }

  /// Verifies that a work directory ([stage] or [undoDir]) is not a symlink and resolves inside `pdir(target)`.
  String _verifyWorkDir(String dir) {
    if (fs.exists(dir)) throw DownloadRefused('Path is not a folder: $dir');
    final parent = pdir(target);
    if (!fs.dirExists(dir) && parent.isNotEmpty) {
      final preParentReal = pnorm(fs.realPath(parent));
      final prePrefix = preParentReal.endsWith('/') ? preParentReal : '$preParentReal/';
      final rp = pnorm(fs.realPath(dir));
      if (rp != pnorm(dir) && (rp == preParentReal || !rp.startsWith(prePrefix))) {
        throw DownloadRefused('Path leaves the install folder: $dir');
      }
    }
    try {
      fs.mkdirs(dir);
    } on Object {
      throw DownloadRefused('Path leaves the install folder: $dir');
    }
    if (!fs.dirExists(dir)) throw DownloadRefused('Path is not a folder: $dir');
    final dirReal = pnorm(fs.realPath(dir));
    if (parent.isNotEmpty) {
      final parentReal = pnorm(fs.realPath(parent));
      final parentPrefix = parentReal.endsWith('/') ? parentReal : '$parentReal/';
      if (dirReal == parentReal || !dirReal.startsWith(parentPrefix)) {
        throw DownloadRefused('Path leaves the install folder: $dir');
      }
    }
    return dirReal;
  }

  String _prepareDirInside(String root, String rootReal, String rel) {
    final rootPrefix = rootReal.endsWith('/') ? rootReal : '$rootReal/';
    final parts = rel.split('/');
    var cur = root;
    for (var i = 0; i < parts.length - 1; i++) {
      cur = pjoin(cur, parts[i]);
      if (fs.exists(cur)) throw DownloadRefused('Path is not a folder: $rel');
      if (!fs.dirExists(cur)) {
        final rp = pnorm(fs.realPath(cur));
        if (rp != rootReal && !rp.startsWith(rootPrefix) && rp != pnorm(cur)) {
          throw DownloadRefused('Path leaves the install folder: $rel');
        }
        try {
          fs.mkdirs(cur);
        } on Object {
          throw DownloadRefused('Path leaves the install folder: $rel');
        }
      }
      final rp = pnorm(fs.realPath(cur));
      if (rp != rootReal && !rp.startsWith(rootPrefix)) {
        throw DownloadRefused('Path leaves the install folder: $rel');
      }
    }
    final dest = pjoin(root, rel);
    if (fs.dirExists(dest)) throw DownloadRefused('Path is a folder: $rel');
    return dest;
  }

  String _prepareStageFile(String rel) {
    final stageReal = _verifyWorkDir(stage);
    final marker = pjoin(stage, stageOwnerMarker);
    if (!fs.exists(marker)) {
      final mw = fs.openWrite(marker);
      mw.close();
    }
    return _prepareDirInside(stage, stageReal, rel);
  }

  void _verifyCommitPaths() {
    fs.mkdirs(target);
    final rootReal = pnorm(fs.realPath(target));
    final rootPrefix = rootReal.endsWith('/') ? rootReal : '$rootReal/';
    for (final rel in files) {
      if (!safeRelative(rel)) throw DownloadRefused('Path not safe: $rel');
      final parts = rel.split('/');
      var cur = target;
      for (var i = 0; i < parts.length - 1; i++) {
        cur = pjoin(cur, parts[i]);
        if (fs.exists(cur)) throw DownloadRefused('Path is not a folder: $rel');
        if (!fs.dirExists(cur)) {
          final rp = pnorm(fs.realPath(cur));
          if (rp != rootReal && !rp.startsWith(rootPrefix) && rp != pnorm(cur)) {
            throw DownloadRefused('Path leaves the install folder: $rel');
          }
          try {
            fs.mkdirs(cur);
          } on Object {
            throw DownloadRefused('Path leaves the install folder: $rel');
          }
        }
        final rp = pnorm(fs.realPath(cur));
        if (rp != rootReal && !rp.startsWith(rootPrefix)) {
          throw DownloadRefused('Path leaves the install folder: $rel');
        }
      }
      // a file cannot take the place of a folder: refused before the first file moves
      if (fs.dirExists(pjoin(target, rel))) throw DownloadRefused('Path is a folder: $rel');
    }
  }

  /// Where the files a commit replaces wait until it is done: beside the target, on its volume. Each commit has a folder
  /// of its own below it, so a leftover of an earlier one (a loaded file that could not be deleted) is never met again.
  String get undoDir => '$target.undo';
  String? _undoRun;
  String? _undoRunReal;

  void _ensureUndoMarker() {
    final marker = pjoin(undoDir, undoOwnerMarker);
    if (!fs.exists(marker)) {
      final mw = fs.openWrite(marker);
      mw.close();
    }
  }

  void _startUndo() {
    if (!isOwnedUndoDir(fs, undoDir)) {
      throw DownloadRefused('Refusing to remove pre-existing folder $undoDir that was not created by reHLSW.', kind: DownloadFailureKind.localDisk);
    }
    tryDeleteOwnedUndoDir(fs, undoDir);
    _verifyWorkDir(undoDir);
    _ensureUndoMarker();
    _journal.clear();
    var n = 0;
    while (fs.dirExists(pjoin(undoDir, 'c$n'))) {
      if (++n > 1000) throw DownloadRefused('There are too many leftovers in $undoDir. Delete that folder and try again.', kind: DownloadFailureKind.localDisk);
    }
    _undoRun = pjoin(undoDir, 'c$n');
    _undoRunReal = null;
  }

  /// The files moved in so far and the original each one replaced (null = there was none), in order.
  final List<(String rel, String? undo)> _journal = [];

  /// Moves everything in (all files or none, X53): a replaced file is moved aside first, and a move that fails puts every
  /// file back as it was ([DownloadRefused] with the reason). The files the archive does not have are never touched.
  void commit() {
    if (files.isNotEmpty) {
      _verifyCommitPaths();
      _startUndo();
      final moved = <String>{};
      try {
        for (final rel in files) {
          _moveIn(rel, moved);
        }
      } on Object catch (e) {
        throw _commitFailed(e);
      }
      tryDeleteOwnedUndoDir(fs, undoDir);
    }
    tryDeleteOwnedStageDir(fs, stage);
  }

  /// Async counterpart of [commit] for worker isolates: [cancelled] is honoured only before the first file moves,
  /// after that the commit runs to its end or, when a move fails, back to the old state.
  Future<void> commitAsync({bool Function()? cancelled}) async {
    if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
    final sw = Stopwatch()..start();
    if (files.isNotEmpty) {
      _verifyCommitPaths();
      if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
      _startUndo();
      final moved = <String>{};
      try {
        for (final rel in files) {
          await _maybeYield(sw, null);
          _moveIn(rel, moved);
        }
      } on Object catch (e) {
        throw _commitFailed(e);
      }
      tryDeleteOwnedUndoDir(fs, undoDir);
    }
    tryDeleteOwnedStageDir(fs, stage);
  }

  /// On a file system that ignores case, entries differing only in case were staged into one file (the last written
  /// wins): once one spelling is moved the others have no staged file left and are skipped, never deleted at the target.
  void _moveIn(String rel, Set<String> moved) {
    final src = pjoin(stage, rel);
    if (!moved.add(rel.toLowerCase()) && !fs.exists(src)) return;
    final dst = pjoin(target, rel);
    String? undo;
    if (fs.exists(dst)) {
      final runDir = _undoRun!;
      var runReal = _undoRunReal;
      if (runReal == null) {
        final undoReal = _verifyWorkDir(undoDir);
        final undoPrefix = undoReal.endsWith('/') ? undoReal : '$undoReal/';
        try {
          fs.mkdirs(runDir);
        } on Object {
          throw DownloadRefused('Path leaves the install folder: $runDir');
        }
        runReal = pnorm(fs.realPath(runDir));
        if (runReal == undoReal || !runReal.startsWith(undoPrefix)) {
          throw DownloadRefused('Path leaves the install folder: $runDir');
        }
        _undoRunReal = runReal;
      }
      undo = _prepareDirInside(runDir, runReal, rel);
      fs.move(dst, undo);
    }
    try {
      fs.move(src, dst);
    } on Object {
      if (undo != null) {
        try {
          fs.move(undo, dst);
        } on Object {
          _journal.add((rel, undo));
        }
      }
      rethrow;
    }
    _journal.add((rel, undo));
  }

  /// A failed move: every file moved in is taken out again and its original comes back, last first.
  DownloadRefused _commitFailed(Object cause) {
    var failed = 0;
    for (final (rel, undo) in _journal.reversed) {
      final dst = pjoin(target, rel);
      try {
        fs.delete(dst);
        if (undo != null) fs.move(undo, dst);
      } on Object {
        failed++;
      }
    }
    _journal.clear();
    final why = cause is DownloadRefused ? cause.message : plainFailure(cause);
    if (failed == 0) {
      tryDeleteOwnedUndoDir(fs, undoDir);
      return DownloadRefused('The files could not be put in place ($why). The old files are back.', kind: DownloadFailureKind.localDisk);
    }
    final runDir = _undoRun;
    if (runDir != null && fs.dirExists(runDir)) {
      try {
        final mw = fs.openWrite(pjoin(runDir, undoKeepMarker));
        mw.close();
      } on Object {
        // best-effort recovery marker
      }
    }
    return DownloadRefused('The files could not be put in place ($why). $failed old files could not be put back: they are in $_undoRun.', kind: DownloadFailureKind.localDisk);
  }

  void abort() => tryDeleteOwnedStageDir(fs, stage);

  /// Adds the taken entries of a tar, tar.gz, tar.bz2, or tar.xz on disk (G33c): read forward in parts, never whole in memory;
  /// regular files only (links and devices are skipped, never made), the same places, path checks and caps as a zip.
  /// [compression] selects the outer stream codec (falling back to [gzip] when omitted); [decoders] or [stream] supplies
  /// the streaming chunk inflater. Records Unix executable paths from tar headers in [executables] when [allowPrograms] is true.
  /// Returns the files taken; throws [DownloadRefused] on a broken archive, a bound or an unsafe path.
  int addTarSource(
    ByteSource src,
    ClientItem it, {
    bool gzip = false,
    TarCompression? compression,
    ChunkInflaterFactory? stream,
    Map<TarCompression, ChunkInflaterFactory> decoders = const {},
    bool allowPrograms = false,
    bool allowLibraries = false,
    int maxStream = maxTarStreamBytes,
  }) {
    final mode = compression ?? (gzip ? TarCompression.gz : TarCompression.none);
    final tar = _TarReader(this, it, allowPrograms, allowLibraries || it.allowLibraries, maxStream);
    try {
      if (mode == TarCompression.none) {
        for (var at = 0; at < src.length && !tar.done; at += 1 << 20) {
          tar.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20));
        }
      } else {
        final factory = decoders[mode] ?? stream;
        final label = switch (mode) {
          TarCompression.gz => 'gzip',
          TarCompression.bz2 => 'bzip2',
          TarCompression.xz => 'xz',
          TarCompression.none => 'tar',
        };
        if (factory == null) throw DownloadRefused('${it.name}: $label cannot be unpacked here.');
        final int start;
        switch (mode) {
          case TarCompression.gz:
            final s = gzipDataStart(src);
            if (s == null) throw DownloadRefused('${it.name}: not a gzip file.');
            start = s;
          case TarCompression.bz2:
            if (!bzip2HeaderOk(src)) throw DownloadRefused('${it.name}: not a bzip2 file.');
            start = 0;
          case TarCompression.xz:
            if (!xzHeaderOk(src)) throw DownloadRefused('${it.name}: not an xz file.');
            start = 0;
          case TarCompression.none:
            start = 0;
        }
        final inf = factory();
        bool out(Uint8List part) {
          tar.add(part);
          return !tar.done;
        }

        try {
          for (var at = start; at < src.length && !tar.done; at += 1 << 20) {
            if (!inf.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20), out) && !tar.done) {
              throw DownloadRefused('${it.name}: the archive is damaged.');
            }
          }
          if (!tar.done) {
            if (!inf.finish(out) && !tar.done) {
              throw DownloadRefused('${it.name}: the archive is damaged.');
            }
          }
        } on DownloadRefused {
          rethrow;
        } on Object {
          // Trailing bytes after the end of the tar are no error.
          if (!tar.done) throw DownloadRefused('${it.name}: the archive is damaged.');
        }
      }
      tar.end();
    } finally {
      tar.close();
    }
    return tar.n;
  }

  /// Async, cooperatively cancellable counterpart of [addTarSource] for worker isolates.
  Future<int> addTarSourceAsync(
    ByteSource src,
    ClientItem it, {
    bool gzip = false,
    TarCompression? compression,
    ChunkInflaterFactory? stream,
    Map<TarCompression, ChunkInflaterFactory> decoders = const {},
    bool allowPrograms = false,
    bool allowLibraries = false,
    int maxStream = maxTarStreamBytes,
    bool Function()? cancelled,
    void Function(int files, int bytes)? onProgress,
  }) async {
    if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
    final mode = compression ?? (gzip ? TarCompression.gz : TarCompression.none);
    final tar = _TarReader(this, it, allowPrograms, allowLibraries || it.allowLibraries, maxStream);
    final sw = Stopwatch()..start();
    try {
      if (mode == TarCompression.none) {
        for (var at = 0; at < src.length && !tar.done; at += 1 << 20) {
          await _maybeYield(sw, cancelled);
          tar.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20));
          onProgress?.call(files.length, bytes);
        }
      } else {
        final factory = decoders[mode] ?? stream;
        final label = switch (mode) {
          TarCompression.gz => 'gzip',
          TarCompression.bz2 => 'bzip2',
          TarCompression.xz => 'xz',
          TarCompression.none => 'tar',
        };
        if (factory == null) throw DownloadRefused('${it.name}: $label cannot be unpacked here.');
        final int start;
        switch (mode) {
          case TarCompression.gz:
            final s = gzipDataStart(src);
            if (s == null) throw DownloadRefused('${it.name}: not a gzip file.');
            start = s;
          case TarCompression.bz2:
            if (!bzip2HeaderOk(src)) throw DownloadRefused('${it.name}: not a bzip2 file.');
            start = 0;
          case TarCompression.xz:
            if (!xzHeaderOk(src)) throw DownloadRefused('${it.name}: not an xz file.');
            start = 0;
          case TarCompression.none:
            start = 0;
        }
        final inf = factory();
        bool out(Uint8List part) {
          if (cancelled?.call() ?? false) throw const DownloadRefused('Cancelled.');
          tar.add(part);
          return !tar.done;
        }

        try {
          for (var at = start; at < src.length && !tar.done; at += 1 << 20) {
            await _maybeYield(sw, cancelled);
            if (!inf.add(src.read(at, src.length - at < 1 << 20 ? src.length - at : 1 << 20), out) && !tar.done) {
              throw DownloadRefused('${it.name}: the archive is damaged.');
            }
            onProgress?.call(files.length, bytes);
          }
          if (!tar.done) {
            await _maybeYield(sw, cancelled);
            if (!inf.finish(out) && !tar.done) {
              throw DownloadRefused('${it.name}: the archive is damaged.');
            }
          }
        } on DownloadRefused {
          rethrow;
        } on Object {
          if (!tar.done) throw DownloadRefused('${it.name}: the archive is damaged.');
        }
      }
      tar.end();
    } finally {
      tar.close();
    }
    return tar.n;
  }
}

/// Checks the bzip2 magic bytes (`BZh1`..`BZh9`).
bool bzip2HeaderOk(ByteSource src) {
  final h = src.read(0, 4);
  return h.length == 4 && h[0] == 0x42 && h[1] == 0x5A && h[2] == 0x68 && h[3] >= 0x31 && h[3] <= 0x39;
}

/// Checks the xz stream magic bytes (`FD 37 7A 58 5A 00`).
bool xzHeaderOk(ByteSource src) {
  final h = src.read(0, 6);
  return h.length == 6 && h[0] == 0xFD && h[1] == 0x37 && h[2] == 0x7A && h[3] == 0x58 && h[4] == 0x5A && h[5] == 0x00;
}

/// Where the deflate data of a gzip file starts (RFC 1952: extra field, name, comment, header CRC); null when not gzip.
int? gzipDataStart(ByteSource src) {
  final h = src.read(0, 10);
  if (h.length != 10 || h[0] != 0x1F || h[1] != 0x8B || h[2] != 8 || h[3] & 0xE0 != 0) return null;
  var p = 10;
  final flg = h[3];
  if (flg & 4 != 0) {
    final x = src.read(p, 2);
    if (x.length != 2) return null;
    p += 2 + (x[0] | x[1] << 8);
  }
  for (final bit in const [8, 16]) {
    if (flg & bit == 0) continue;
    // a zero ended text of at most 64 KB
    var found = false;
    for (var i = 0; i < 64 && !found; i++) {
      final part = src.read(p, 1024);
      if (part.isEmpty) return null;
      final z = part.indexOf(0);
      if (z >= 0) {
        p += z + 1;
        found = true;
      } else {
        p += part.length;
      }
    }
    if (!found) return null;
  }
  if (flg & 2 != 0) p += 2;
  return p < src.length ? p : null;
}

const int _tarBlock = 512, maxTarNameBytes = 4096, maxPaxBytes = 64 * 1024;

/// All bytes of one tar stream, skipped entries and headers too (a gzip bomb of entries no item takes).
const int maxTarStreamBytes = 2 * maxUnpackedBytes;

/// A tar read forward (ustar, GNU long names, pax path): files go through the [StagedFiles] checks.
class _TarReader {
  _TarReader(this.st, this.it, this.allowPrograms, this.allowLibraries, this.maxStream);
  final StagedFiles st;
  final ClientItem it;
  final bool allowPrograms;
  final bool allowLibraries;
  final int maxStream;
  int n = 0, _seen = 0;
  bool done = false;
  final BytesBuilder _head = BytesBuilder();
  int _zeros = 0;

  // the entry being read: bytes left, padding after it, where its data goes
  int _left = 0, _pad = 0, _size = 0, _got = 0;
  LibFsWriter? _w;
  String _rel = '', _path = '', _metaKind = '', _longName = '', _paxPath = '';
  bool _skip = false, _checked = false, _exec = false;
  BytesBuilder? _meta;
  // the first bytes of an entry, held until 4 are there for the program check
  final BytesBuilder _first = BytesBuilder();

  void add(Uint8List data) {
    _seen += data.length;
    if (_seen > maxStream) throw DownloadRefused('${it.name}: the archive unpacks to more than allowed.');
    var at = 0;
    while (at < data.length && !done) {
      if (_left > 0) {
        final take = data.length - at < _left ? data.length - at : _left;
        _data(Uint8List.sublistView(data, at, at + take));
        _left -= take;
        at += take;
        if (_left == 0) _endEntry();
        continue;
      }
      if (_pad > 0) {
        final take = data.length - at < _pad ? data.length - at : _pad;
        _pad -= take;
        at += take;
        continue;
      }
      final need = _tarBlock - _head.length;
      final take = data.length - at < need ? data.length - at : need;
      _head.add(Uint8List.sublistView(data, at, at + take));
      at += take;
      if (_head.length == _tarBlock) _header(_head.takeBytes());
    }
  }

  void _header(Uint8List h) {
    if (h.every((b) => b == 0)) {
      if (++_zeros == 2) done = true;
      return;
    }
    _zeros = 0;
    var sum = 0;
    for (var i = 0; i < _tarBlock; i++) {
      sum += i >= 148 && i < 156 ? 0x20 : h[i];
    }
    if (_octal(h, 148, 8) != sum) throw DownloadRefused('${it.name}: the archive is damaged.');
    final size = _octal(h, 124, 12);
    if (size < 0 || size > maxZipEntryBytes) throw DownloadRefused('${it.name}: an entry is bigger than allowed.');
    final type = h[156];
    _size = size;
    _got = 0;
    _left = size;
    _pad = (_tarBlock - size % _tarBlock) % _tarBlock;
    _skip = true;
    _checked = false;
    _exec = false;
    _first.clear();
    _w = null;
    // GNU long name (L), pax header (x): their data names the next entry
    if (type == 0x4C || type == 0x78) {
      if (size > (type == 0x4C ? maxTarNameBytes : maxPaxBytes)) throw DownloadRefused('${it.name}: an entry name is too long.');
      _meta = BytesBuilder();
      _metaKind = type == 0x4C ? 'L' : 'x';
      _skip = false;
      if (size == 0) _endEntry();
      return;
    }
    var name = _text(h, 0, 100);
    final ustar = h[257] == 0x75 && h[258] == 0x73 && h[259] == 0x74;
    final prefix = ustar ? _text(h, 345, 155) : '';
    if (prefix.isNotEmpty) name = '$prefix/$name';
    if (_paxPath.isNotEmpty) name = _paxPath;
    if (_longName.isNotEmpty) name = _longName;
    _paxPath = '';
    _longName = '';
    _path = name;
    // regular files only: hard links (1), symbolic links (2), devices, folders and the rest are never made
    if (type != 0x30 && type != 0) {
      if (size == 0) _endEntry();
      return;
    }
    if (name.startsWith('/') || name.startsWith(r'\')) {
      throw DownloadRefused('Path not safe: $name');
    }
    final rel = placeEntry(it, name, allowPrograms: allowPrograms, allowLibraries: allowLibraries);
    if (rel != null) {
      if (!safeRelative(rel)) throw DownloadRefused('Path not safe: $name');
      st.bytes += size;
      if (st.bytes > maxUnpackedBytes) throw const DownloadRefused('The packages are bigger than allowed.');
      if (st.files.length >= maxUnpackedFiles || st._entries >= maxUnpackedFiles) throw const DownloadRefused('Too many files.');
      st._entries++;
      final mode = _octal(h, 100, 8);
      _exec = allowPrograms && mode >= 0 && (mode & 0x49) != 0;
      _rel = rel;
      _skip = false;
    }
    if (size == 0) _endEntry();
  }

  void _data(Uint8List part) {
    if (_skip) return;
    final meta = _meta;
    if (meta != null) {
      meta.add(part);
      return;
    }
    _got += part.length;
    if (!_checked) {
      // a part may hold a single byte (gzip): the check waits for 4 bytes or the end of the entry
      _first.add(part);
      if (_first.length < 4 && _got < _size) return;
      _checked = true;
      final head = _first.takeBytes();
      if (!allowPrograms && !_libAllowed(_rel, allowLibraries) && looksLikeProgram(head.length < 4 ? head : Uint8List.sublistView(head, 0, 4))) {
        _skip = true;
        return;
      }
      st._checkReplace(_rel, allowPrograms, allowLibraries: allowLibraries);
      part = head;
    }
    // a write error (disk full) is named as one, never as a damaged archive
    try {
      if (_w == null) {
        final p = st._prepareStageFile(_rel);
        _w = st.fs.openWrite(p);
      }
      _w!.add(part);
    } on DownloadRefused {
      rethrow;
    } on Object catch (e) {
      throw DownloadRefused('$_rel could not be written: ${plainFailure(e, withPath: false)}');
    }
  }

  void _endEntry() {
    final meta = _meta;
    if (meta != null) {
      final bytes = meta.takeBytes();
      _meta = null;
      if (_metaKind == 'L') {
        final text = utf8.decode(bytes, allowMalformed: true);
        final z = text.indexOf(String.fromCharCode(0));
        _longName = z >= 0 ? text.substring(0, z) : text;
      } else {
        _paxPath = paxPath(bytes) ?? (throw DownloadRefused('${it.name}: the archive is damaged.'));
      }
      return;
    }
    if (_skip) return;
    if (!_checked) {
      // an empty file
      st.addFile(_rel, const <int>[], allowPrograms: allowPrograms, allowLibraries: allowLibraries);
      if (_exec) st.executables.add(_rel);
      n++;
      return;
    }
    _w?.close();
    _w = null;
    if (_got != _size) throw DownloadRefused('$_path: the archive is damaged.');
    st.files.add(_rel);
    if (_exec) st.executables.add(_rel);
    n++;
  }

  /// The path record of pax data (records `LEN key=value` and a line end, read by their length, so a value never holds
  /// another record);
  /// '' when none, null when broken.
  static String? paxPath(Uint8List b) {
    var path = '';
    var at = 0;
    while (at < b.length) {
      var sp = at;
      while (sp < b.length && sp - at < 8 && b[sp] >= 0x30 && b[sp] <= 0x39) {
        sp++;
      }
      if (sp == at || sp >= b.length || b[sp] != 0x20) return null;
      final len = int.parse(latin1.decode(Uint8List.sublistView(b, at, sp)));
      if (len <= sp - at + 1 || at + len > b.length || b[at + len - 1] != 0x0A) return null;
      final rec = utf8.decode(Uint8List.sublistView(b, sp + 1, at + len - 1), allowMalformed: true);
      final eq = rec.indexOf('=');
      if (eq <= 0) return null;
      if (rec.substring(0, eq) == 'path') path = rec.substring(eq + 1);
      at += len;
    }
    return path;
  }

  /// The end of the data: an entry cut short is an error.
  void end() {
    if (_left > 0 || (_head.length > 0 && !done)) throw DownloadRefused('${it.name}: the archive is cut short.');
  }

  void close() => _w?.close();

  static String _text(Uint8List h, int at, int len) {
    var e = at;
    while (e < at + len && h[e] != 0) {
      e++;
    }
    return utf8.decode(Uint8List.sublistView(h, at, e), allowMalformed: true);
  }

  /// An octal number field, or base-256 (high bit set; values up to 2^40); -1 when not a number.
  static int _octal(Uint8List h, int at, int len) {
    if (h[at] & 0x80 != 0) {
      var v = 0;
      for (var i = at + 1; i < at + len; i++) {
        if (v > 0x100000000) return -1;
        v = v * 256 + h[i];
      }
      return v;
    }
    var v = 0, digits = 0;
    for (var i = at; i < at + len; i++) {
      final c = h[i];
      if (c == 0 || c == 0x20) {
        if (digits > 0) break;
        continue;
      }
      if (c < 0x30 || c > 0x37) return -1;
      v = v * 8 + c - 0x30;
      if (++digits > 15) return -1;
    }
    return v;
  }
}

/// The IWAD files of a Doom game by preference (07 J13c).
const Map<String, List<String>> doomIwads = {
  'doom2': ['doom2.wad', 'freedoom2.wad'],
  'doom': ['doom.wad', 'doomu.wad', 'doom1.wad', 'freedoom1.wad'],
};

/// Launch options whose `-iwad` is the data of [gameKey] (07 J13c): an `-iwad` of another Doom game is swapped for the
/// first file of [doomIwads] in [files] (lower case names of the program folder); else unchanged.
String iwadFor(String gameKey, String options, Set<String> files) {
  final want = doomIwads[gameKey];
  final t = splitOptions(options);
  final i = t.indexWhere((x) => x.toLowerCase() == '-iwad');
  if (want == null || i < 0 || i + 1 >= t.length || want.contains(t[i + 1].toLowerCase())) return options;
  final pick = want.where(files.contains).firstOrNull;
  if (pick == null) return options;
  t[i + 1] = pick;
  // written back as a command line: other options in quotes keep them (07 J10i)
  return quoteArgs(t);
}

/// Appends missing flag groups from [manifestOptions] to [current] without duplicating existing flags.
String _mergeManifestOptions(String current, String manifestOptions) {
  final trimmed = current.trim();
  if (trimmed.isEmpty) return manifestOptions;

  const setFlags = <String>{'+set', '+seta', '+setu', '+sets'};
  const repeatableFlags = <String>{'+exec', '-file', '+bind', '-mod'};

  String groupKey(List<String> tokens, int start, int end) {
    final flag = tokens[start].toLowerCase();
    if (setFlags.contains(flag) && start + 1 < end) {
      return '$flag ${tokens[start + 1].toLowerCase()}';
    }
    if (repeatableFlags.contains(flag)) {
      return [for (var j = start; j < end; j++) tokens[j].toLowerCase()].join('\x00');
    }
    return flag;
  }

  final existing = splitOptions(trimmed);
  final existingKeys = <String>{};
  final existingPlain = <String>{};
  for (var i = 0; i < existing.length;) {
    final tok = existing[i];
    if (tok.startsWith('-') || tok.startsWith('+')) {
      var end = i + 1;
      while (end < existing.length && !existing[end].startsWith('-') && !existing[end].startsWith('+')) {
        end++;
      }
      existingKeys.add(groupKey(existing, i, end));
      i = end;
    } else {
      existingPlain.add(tok.toLowerCase());
      i++;
    }
  }

  final incoming = splitOptions(manifestOptions);
  final added = <String>[];
  for (var i = 0; i < incoming.length;) {
    final tok = incoming[i];
    if (tok.startsWith('-') || tok.startsWith('+')) {
      var end = i + 1;
      while (end < incoming.length && !incoming[end].startsWith('-') && !incoming[end].startsWith('+')) {
        end++;
      }
      final key = groupKey(incoming, i, end);
      if (existingKeys.add(key)) {
        added.addAll(incoming.sublist(i, end));
      }
      i = end;
    } else {
      if (existingPlain.add(tok.toLowerCase())) added.add(tok);
      i++;
    }
  }
  return added.isEmpty ? current : '$trimmed ${quoteArgs(added)}';
}

/// The steps after an install (G34): launch options, -iwad, launch of a kept item, the start settings written once, the join arguments.
List<String> afterInstall(LibFs fs, LibraryEntry g, ClientManifest m, {bool keptItemInstalled = false, String newline = '\r\n'}) {
  final log = <String>[];
  if (m.launch.isNotEmpty && keptItemInstalled) {
    g.launchOptions = g.launchOptions.trim().isEmpty ? m.launch : (g.launchOptions.contains(m.launch) ? g.launchOptions : '${g.launchOptions} ${m.launch}');
    log.add('Launch options: ${g.launchOptions}');
  }
  if (m.options.isNotEmpty) {
    final merged = _mergeManifestOptions(g.launchOptions, m.options);
    if (merged != g.launchOptions) {
      g.launchOptions = merged;
      log.add('Launch options: ${g.launchOptions}');
    }
  }
  if (m.iwads.isNotEmpty && !g.launchOptions.toLowerCase().contains('-iwad')) {
    final have = [for (final f in fs.files(g.path)) f.toLowerCase()];
    for (final w in m.iwads) {
      if (have.contains(w.toLowerCase())) {
        final name = '-iwad ${w.toLowerCase()}';
        g.launchOptions = g.launchOptions.trim().isEmpty ? name : '${g.launchOptions} $name';
        g.joinParams = {...?g.joinParams, name}.toList();
        log.add('Base game: $w ($name in the launch options)');
        break;
      }
    }
  }
  if (m.presetFile.isNotEmpty && m.preset.isNotEmpty) {
    final text = [
      '// reHLSW start settings. Written once at the install, change them in the game.',
      for (final kv in m.preset.entries) m.presetPrefix.isNotEmpty ? '${m.presetPrefix} ${kv.key} "${kv.value}"' : '${kv.key} ${kv.value}',
    ].join(newline);
    void write(String rel) {
      if (!safeRelative(rel)) throw const DownloadRefused('Path leaves the install folder.');
      final f = pjoin(g.path, rel);
      fs.mkdirs(pdir(f));
      fs.writeAtomic(f, utf8.encode('$text$newline'));
    }

    try {
      write(m.presetFile);
      if (m.fallbackFile.isNotEmpty && m.fallbackUnless.isNotEmpty && !fs.exists(pjoin(g.path, m.fallbackUnless))) {
        final sz = fs.size(pjoin(g.path, m.fallbackFile));
        if (sz == null || sz < 4096) write(m.fallbackFile);
      }
      log.add('Start settings: ${[for (final kv in m.preset.entries) '${kv.key} ${kv.value}'].join(', ')}');
    } on Object catch (e) {
      log.add('Start settings not written: $e');
    }
  }
  if (m.connect.isNotEmpty) g.connectArgs = m.connect;
  return log;
}

/// Downloads in memory are for small files only (release lists, pages, runtimes up to this size); a client goes to a file.
const int maxMemoryDownload = 64 * 1024 * 1024;

/// How long a download may get no data before it stops (G29b).
const Duration downloadIdle = Duration(seconds: 60);

/// Downloads one small asset to memory with its checks (G29); over 64 MB use [fetchToFile]. Throws [DownloadRefused].
Future<(Uint8List, String)> fetchChecked(Downloader d, ReleaseAsset a, {void Function(int got)? progress, Future<void>? cancel, Duration idle = downloadIdle}) async {
  if (a.size > maxMemoryDownload) throw DownloadRefused('${a.name} is too big for memory: it is saved to a file.');
  final b = BytesBuilder(copy: false);
  final check = await _fetch(d, a, b.add, progress, cancel, idle);
  return (b.takeBytes(), check);
}

/// Minimum asset size for parallel HTTP Range downloads in [fetchToFile].
const int parallelDownloadMinBytes = 8 * 1024 * 1024;

/// Default number of parallel HTTP Range streams for large downloads in [fetchToFile].
const int parallelDownloadStreams = 4;

const int _parallelAppendChunkBytes = 256 * 1024;

/// A part the server will not give as a range (not 206, a wrong Content-Range, a short body): one plain stream may still work.
class _RangeRefused extends DownloadRefused {
  const _RangeRefused(super.message);
}

/// 200 and 4xx other than not found, gone and too many requests are a server that does not do ranges.
bool _rangeStatusRefused(int status) => status == 200 || status == 206 || (status >= 400 && status < 500 && !isRemoteUnavailableStatus(status));

final RegExp _contentRangePattern = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+)$', caseSensitive: false);

bool _contentRangeMatches(String? header, int start, int end, int total) {
  if (header == null) return false;
  final m = _contentRangePattern.firstMatch(header.trim());
  if (m == null) return false;
  return int.tryParse(m.group(1)!) == start && int.tryParse(m.group(2)!) == end && int.tryParse(m.group(3)!) == total;
}

/// Downloads one asset to [path] (G29): written to PATH.part while it comes, the size checked while streaming, the checksum computed in
/// parts, moved to [path] only when size and checksum are right; a failure removes the part. The check name ("SHA-256", "MD5").
/// Large assets (>= 8 MB) use [streams] parallel HTTP Range streams when the server supports 206 Partial Content, falling back to
/// single-stream on the already-open response when the server answers 200 OK.
/// [cancel] stops it while it connects, waits or receives ("Cancelled.", GD8c); no data for [idle] stops it too (G29b).
Future<String> fetchToFile(
  Downloader d,
  ReleaseAsset a,
  LibFs fs,
  String path, {
  void Function(int got)? progress,
  Future<void>? cancel,
  Duration idle = downloadIdle,
  int streams = parallelDownloadStreams,
}) async {
  if (!a.hasHash) throw DownloadRefused('The release lists no checksum for ${a.name}.');
  if (a.size > d.maxBytes) throw const DownloadRefused('The file is bigger than allowed.');
  if (streams > 1 && a.size >= parallelDownloadMinBytes) {
    // the bar never goes back when a refused range makes the download start again with one stream
    var high = 0;
    final steady = progress == null
        ? null
        : (int got) {
            if (got > high) {
              high = got;
              progress(got);
            }
          };
    try {
      return await _fetchToFileParallel(d, a, fs, path, steady, cancel, idle, streams);
    } on _RangeRefused {
      // a server or CDN that answers the first range and refuses the others still serves one plain stream
      return _fetchToFileSingle(d, a, fs, path, steady, cancel, idle);
    }
  }
  return _fetchToFileSingle(d, a, fs, path, progress, cancel, idle);
}

Future<String> _fetchToFileSingle(
  Downloader d,
  ReleaseAsset a,
  LibFs fs,
  String path,
  void Function(int got)? progress,
  Future<void>? cancel,
  Duration idle,
) async {
  final part = '$path.part';
  fs.mkdirs(pdir(part));
  final w = fs.openWrite(part);
  var closed = false;
  try {
    final check = await _fetch(d, a, w.add, progress, cancel, idle);
    w.close();
    closed = true;
    if (fs.exists(path)) fs.delete(path);
    fs.move(part, path);
    return check;
  } on Object {
    if (!closed) w.close();
    fs.delete(part);
    rethrow;
  }
}

Future<String> _fetchToFileFromResponse(
  DownloadResponse r,
  Downloader d,
  ReleaseAsset a,
  LibFs fs,
  String path,
  void Function(int got)? progress,
  Future<void>? cancel,
  Duration idle,
  bool Function() isStopped,
) async {
  final part = '$path.part';
  fs.mkdirs(pdir(part));
  final w = fs.openWrite(part);
  var closed = false;
  try {
    final check = await _consumeResponse(r, d, a, w.add, progress, cancel, idle, isStopped);
    w.close();
    closed = true;
    if (fs.exists(path)) fs.delete(path);
    fs.move(part, path);
    return check;
  } on Object {
    if (!closed) w.close();
    fs.delete(part);
    rethrow;
  }
}

/// Optional capability for a [LibFs] backed by real disk paths that can run parallel
/// part merging and digest verification in a worker isolate off the UI isolate.
abstract interface class OffThreadParallelMergeFs {
  Future<(String? check, String digest)> mergeAndVerifyParallelParts({
    required String part0Path,
    required List<String> extraPartPaths,
    required List<int> expectedLengths,
    required String assetName,
    required String wantSha256,
    required String wantMd5,
    Future<void>? cancel,
  });
}

Future<String> _fetchToFileParallel(
  Downloader d,
  ReleaseAsset a,
  LibFs fs,
  String path,
  void Function(int got)? progress,
  Future<void>? cancel,
  Duration idle,
  int streams,
) async {
  var stopped = false;
  final abortCtrl = Completer<void>();
  unawaited(cancel?.then((_) {
    stopped = true;
    if (!abortCtrl.isCompleted) abortCtrl.complete();
  }));

  final chunk = a.size ~/ streams;
  int startOf(int i) => i * chunk;
  int endOf(int i) => i == streams - 1 ? a.size - 1 : (i + 1) * chunk - 1;
  int wantOf(int i) => endOf(i) - startOf(i) + 1;

  final end0 = endOf(0);
  final opening0 = d._openResolved(a.url, headers: {'range': 'bytes=0-$end0'});
  final opened0 = cancel == null
      ? await opening0
      : await Future.any<(DownloadResponse, String)?>(<Future<(DownloadResponse, String)?>>[
          opening0,
          cancel.then((_) {
            stopped = true;
            return null;
          }),
        ]);
  if (stopped) {
    unawaited(opening0.then((x) => x?.$1.cancel?.call(), onError: (Object _) {}));
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  if (opened0 == null) throw DownloadRefused('No connection for ${a.name}.', kind: DownloadFailureKind.remoteUnavailable);
  final (r0, finalUrl) = opened0;

  if (r0.status == 200) {
    return _fetchToFileFromResponse(r0, d, a, fs, path, progress, cancel, idle, () => stopped);
  }
  if (r0.status != 206) {
    r0.cancel?.call();
    if (_rangeStatusRefused(r0.status)) throw _RangeRefused('HTTP ${r0.status} for ${a.name}');
    throw DownloadRefused(
      'HTTP ${r0.status} for ${a.name}',
      kind: isRemoteUnavailableStatus(r0.status) ? DownloadFailureKind.remoteUnavailable : DownloadFailureKind.other,
    );
  }
  final want0 = wantOf(0);
  if (!_contentRangeMatches(r0.headers['content-range'], 0, end0, a.size) || (r0.length != null && r0.length != want0)) {
    r0.cancel?.call();
    return _fetchToFileSingle(d, a, fs, path, progress, cancel, idle);
  }

  final part = '$path.part';
  String partPath(int i) => i == 0 ? part : '$path.part.$i';
  fs.mkdirs(pdir(part));
  final unwrappedFs = unwrapLibFs(fs);
  final offThread = fs is OffThreadParallelMergeFs
      ? fs as OffThreadParallelMergeFs
      : (unwrappedFs is OffThreadParallelMergeFs ? unwrappedFs as OffThreadParallelMergeFs : null);
  final w0 = fs.openWrite(part);
  var w0Closed = false;
  final h = offThread == null ? DownloadHash(sha256: a.sha256.isNotEmpty, md5: false) : null;
  var totalGot = 0;
  Object? firstError;

  void fail(Object e) {
    firstError ??= e;
    if (!abortCtrl.isCompleted) abortCtrl.complete();
  }

  Future<void> run0() async {
    var got0 = 0;
    final sw = Stopwatch()..start();
    try {
      await for (final c in guardedBody(r0, a.name, abortCtrl.future, idle)) {
        if (got0 + c.length > want0) {
          r0.cancel?.call();
          throw DownloadRefused('${a.name} is bigger than the release says.');
        }
        got0 += c.length;
        w0.add(c);
        h?.add(c);
        totalGot += c.length;
        progress?.call(totalGot);
        if (sw.elapsedMilliseconds >= 12) {
          await Future<void>.delayed(Duration.zero);
          sw.reset();
        }
      }
      if (!abortCtrl.isCompleted && got0 != want0) {
        throw _RangeRefused('${a.name} incomplete: $got0 of $want0 bytes in part 0.');
      }
    } on Object catch (e) {
      r0.cancel?.call();
      fail(e);
    }
  }

  Future<void> runPart(int i) async {
    final from = startOf(i);
    final to = endOf(i);
    final want = wantOf(i);
    DownloadResponse? r;
    LibFsWriter? w;
    try {
      final opening = d.open(finalUrl, headers: {'range': 'bytes=$from-$to'});
      r = await Future.any<DownloadResponse?>(<Future<DownloadResponse?>>[
        opening,
        abortCtrl.future.then((_) => null),
      ]);
      if (abortCtrl.isCompleted) {
        unawaited(opening.then((x) => x?.cancel?.call(), onError: (Object _) {}));
        r?.cancel?.call();
        return;
      }
      if (r == null) throw DownloadRefused('No connection for ${a.name}.', kind: DownloadFailureKind.remoteUnavailable);
      if (r.status != 206 || !_contentRangeMatches(r.headers['content-range'], from, to, a.size) || (r.length != null && r.length != want)) {
        r.cancel?.call();
        if (_rangeStatusRefused(r.status)) throw _RangeRefused('HTTP ${r.status} for ${a.name}');
        throw DownloadRefused(
          'HTTP ${r.status} for ${a.name}',
          kind: isRemoteUnavailableStatus(r.status) ? DownloadFailureKind.remoteUnavailable : DownloadFailureKind.other,
        );
      }
      w = fs.openWrite(partPath(i));
      var got = 0;
      final sw = Stopwatch()..start();
      await for (final c in guardedBody(r, a.name, abortCtrl.future, idle)) {
        if (got + c.length > want) {
          r.cancel?.call();
          throw DownloadRefused('${a.name} is bigger than the release says.');
        }
        got += c.length;
        w.add(c);
        totalGot += c.length;
        progress?.call(totalGot);
        if (sw.elapsedMilliseconds >= 12) {
          await Future<void>.delayed(Duration.zero);
          sw.reset();
        }
      }
      if (!abortCtrl.isCompleted && got != want) {
        throw _RangeRefused('${a.name} incomplete: $got of $want bytes in part $i.');
      }
    } on Object catch (e) {
      r?.cancel?.call();
      fail(e);
    } finally {
      w?.close();
    }
  }

  try {
    await Future.wait<void>(<Future<void>>[
      run0(),
      for (var i = 1; i < streams; i++) runPart(i),
    ]);
    if (stopped) throw const DownloadRefused('Cancelled.');
    if (firstError != null) throw firstError!;

    final String? check;
    final String digest;
    if (offThread != null) {
      w0.close();
      w0Closed = true;
      (check, digest) = await offThread.mergeAndVerifyParallelParts(
        part0Path: part,
        extraPartPaths: <String>[for (var i = 1; i < streams; i++) partPath(i)],
        expectedLengths: <int>[for (var i = 0; i < streams; i++) wantOf(i)],
        assetName: a.name,
        wantSha256: a.sha256,
        wantMd5: '',
        cancel: abortCtrl.future,
      );
      if (stopped) throw const DownloadRefused('Cancelled.');
    } else {
      for (var i = 1; i < streams; i++) {
        if (stopped) throw const DownloadRefused('Cancelled.');
        final p = partPath(i);
        final want = wantOf(i);
        final src = fs.openRead(p);
        if (src == null || src.length != want) {
          src?.close();
          throw DownloadRefused('${a.name} incomplete.');
        }
        try {
          for (var at = 0; at < src.length; at += _parallelAppendChunkBytes) {
            if (stopped) throw const DownloadRefused('Cancelled.');
            final take = src.length - at < _parallelAppendChunkBytes ? src.length - at : _parallelAppendChunkBytes;
            final buf = src.read(at, take);
            if (buf.length != take) throw DownloadRefused('${a.name} incomplete.');
            w0.add(buf);
            h!.add(buf);
          }
        } finally {
          src.close();
          fs.delete(p);
        }
      }
      w0.close();
      w0Closed = true;
      h!.close();
      (check, digest) = verifyDigest(h.sha256, h.md5, a);
    }

    if (check == null) {
      throw DownloadRefused(
        'The checksum of ${a.name} differs from the announced one ($digest). Nothing was unpacked.',
        kind: DownloadFailureKind.checksumMismatch,
      );
    }
    if (fs.exists(path)) fs.delete(path);
    fs.move(part, path);
    return check;
  } on Object {
    if (!abortCtrl.isCompleted) abortCtrl.complete();
    r0.cancel?.call();
    if (!w0Closed) w0.close();
    for (var i = 0; i < streams; i++) {
      fs.delete(partPath(i));
    }
    rethrow;
  }
}

Future<String> _fetch(Downloader d, ReleaseAsset a, void Function(List<int>) sink, void Function(int got)? progress, Future<void>? cancel, Duration idle) async {
  if (!a.hasHash) throw DownloadRefused('The release lists no checksum for ${a.name}.');
  if (a.size > d.maxBytes) throw const DownloadRefused('The file is bigger than allowed.');
  var stopped = false;
  unawaited(cancel?.then((_) => stopped = true));
  final opening = d.open(a.url);
  final r = cancel == null
      ? await opening
      : await Future.any<DownloadResponse?>(<Future<DownloadResponse?>>[
          opening,
          cancel.then((_) {
            stopped = true;
            return null;
          }),
        ]);
  if (stopped) {
    // the answer that comes after a cancel is let go at once
    unawaited(opening.then((x) => x?.cancel?.call(), onError: (Object _) {}));
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  if (r == null) throw DownloadRefused('No connection for ${a.name}.', kind: DownloadFailureKind.remoteUnavailable);
  if (r.status != 200) {
    r.cancel?.call();
    throw DownloadRefused(
      'HTTP ${r.status} for ${a.name}',
      kind: isRemoteUnavailableStatus(r.status) ? DownloadFailureKind.remoteUnavailable : DownloadFailureKind.other,
    );
  }
  return _consumeResponse(r, d, a, sink, progress, cancel, idle, () => stopped);
}

Future<String> _consumeResponse(
  DownloadResponse r,
  Downloader d,
  ReleaseAsset a,
  void Function(List<int>) sink,
  void Function(int got)? progress,
  Future<void>? cancel,
  Duration idle,
  bool Function() isStopped,
) async {
  final h = DownloadHash(sha256: a.sha256.isNotEmpty, md5: false);
  var got = 0;
  final sw = Stopwatch()..start();
  await for (final c in guardedBody(r, a.name, cancel, idle)) {
    if (got + c.length > a.size + 1024 || got + c.length > d.maxBytes) {
      r.cancel?.call();
      throw DownloadRefused('${a.name} is bigger than the release says.');
    }
    got += c.length;
    sink(c);
    h.add(c);
    progress?.call(got);
    if (sw.elapsedMilliseconds >= 12) {
      await Future<void>.delayed(Duration.zero);
      sw.reset();
    }
  }
  if (isStopped()) throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  if (got != a.size) throw DownloadRefused('${a.name} incomplete: $got of ${a.size} bytes.');
  h.close();
  final (check, digest) = verifyDigest(h.sha256, h.md5, a);
  if (check == null) {
    throw DownloadRefused(
      'The checksum of ${a.name} differs from the announced one ($digest). Nothing was unpacked.',
      kind: DownloadFailureKind.checksumMismatch,
    );
  }
  return check;
}

/// The body of [r], ended by [cancel] ("Cancelled.") or by [idle] without data (G29b); either lets the connection go.
Stream<List<int>> guardedBody(DownloadResponse r, String name, Future<void>? cancel, Duration idle) {
  final out = StreamController<List<int>>();
  StreamSubscription<List<int>>? sub;
  void stop(Object e) {
    if (out.isClosed) return;
    unawaited(sub?.cancel());
    r.cancel?.call();
    out
      ..addError(e)
      ..close();
  }

  out
    ..onListen = () {
      sub = r.body.timeout(idle).listen(
        out.add,
        onError: (Object e) => stop(
          e is TimeoutException
              ? DownloadRefused(
                  '$name: no data came for ${idle.inSeconds} s. Check the connection and try again.',
                  kind: DownloadFailureKind.remoteUnavailable,
                )
              : e,
        ),
        onDone: () {
          if (!out.isClosed) unawaited(out.close());
        },
      );
      unawaited(cancel?.then((_) => stop(const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled))));
    }
    ..onPause = (() => sub?.pause())
    ..onResume = (() => sub?.resume())
    ..onCancel = (() => sub?.cancel());
  return out.stream;
}

/// Result of resolving a manifest item with optional automatic fallback.
class ResolvedItemAsset {
  const ResolvedItemAsset(this.asset, {required this.spec, this.usedFallback = false});
  final ReleaseAsset asset;
  final String spec;
  final bool usedFallback;
}

/// Resolves [item.spec], automatically retrying with [item.fallbackSpec] when the primary
/// source fails due to remote unavailability (never on cancel, checksum mismatch, or local disk errors).
Future<ResolvedItemAsset> resolveItemWithFallback(
  ClientItem item,
  Future<ReleaseAsset> Function(String spec) resolve, {
  bool Function()? isCancelled,
  void Function(String primaryReason)? onFallback,
}) async {
  if (isCancelled?.call() ?? false) {
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  try {
    final asset = await resolve(item.spec);
    return ResolvedItemAsset(asset, spec: item.spec);
  } on Object catch (e) {
    if ((isCancelled?.call() ?? false) || !item.hasFallback || !isRemoteUnavailableError(e)) {
      rethrow;
    }
    onFallback?.call(e is DownloadRefused ? e.message : plainFailure(e));
    if (isCancelled?.call() ?? false) {
      throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
    }
    final fb = await resolve(item.fallbackSpec);
    return ResolvedItemAsset(fb, spec: item.fallbackSpec, usedFallback: true);
  }
}

/// Result of downloading an item with optional automatic fallback.
class FetchedItemFile {
  const FetchedItemFile({
    required this.asset,
    required this.spec,
    required this.check,
    this.usedFallback = false,
  });
  final ReleaseAsset asset;
  final String spec;
  final String check;
  final bool usedFallback;
}

/// Resolves and downloads [item] to [path], automatically falling back to [item.fallbackSpec]
/// if the primary resolution or download fails due to remote unavailability.
///
/// Never falls back on user cancellation, checksum mismatch, or local disk errors.
Future<FetchedItemFile> fetchItemToFileWithFallback(
  Downloader d,
  ClientItem item,
  Future<ReleaseAsset> Function(String spec) resolve,
  LibFs fs,
  String path, {
  ReleaseAsset? preResolvedPrimary,
  bool preResolvedUsedFallback = false,
  void Function(ReleaseAsset asset)? validateAsset,
  void Function(String primaryReason, String fallbackSpec)? onFallback,
  void Function(int got)? progress,
  Future<void>? cancel,
  bool Function()? isCancelled,
  Duration idle = downloadIdle,
  int streams = parallelDownloadStreams,
}) async {
  var cancelled = isCancelled?.call() ?? false;
  unawaited(cancel?.then((_) => cancelled = true));
  bool checkCancelled() => cancelled || (isCancelled?.call() ?? false);

  if (checkCancelled()) {
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }

  ReleaseAsset activeAsset;
  var usedFallback = preResolvedUsedFallback;
  var activeSpec = preResolvedUsedFallback ? item.fallbackSpec : item.spec;

  if (preResolvedPrimary != null) {
    activeAsset = preResolvedPrimary;
  } else {
    final resolved = await resolveItemWithFallback(
      item,
      resolve,
      isCancelled: checkCancelled,
      onFallback: (why) => onFallback?.call(why, item.fallbackSpec),
    );
    activeAsset = resolved.asset;
    activeSpec = resolved.spec;
    usedFallback = resolved.usedFallback;
  }

  if (checkCancelled()) {
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  validateAsset?.call(activeAsset);

  try {
    final check = await fetchToFile(
      d,
      activeAsset,
      fs,
      path,
      progress: progress,
      cancel: cancel,
      idle: idle,
      streams: streams,
    );
    return FetchedItemFile(asset: activeAsset, spec: activeSpec, check: check, usedFallback: usedFallback);
  } on Object catch (e) {
    if (checkCancelled() || usedFallback || !item.hasFallback || !isRemoteUnavailableError(e)) {
      rethrow;
    }
    onFallback?.call(e is DownloadRefused ? e.message : plainFailure(e), item.fallbackSpec);
    if (checkCancelled()) {
      throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
    }
    final fbAsset = await resolve(item.fallbackSpec);
    if (checkCancelled()) {
      throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
    }
    validateAsset?.call(fbAsset);
    final check = await fetchToFile(
      d,
      fbAsset,
      fs,
      path,
      progress: progress,
      cancel: cancel,
      idle: idle,
      streams: streams,
    );
    return FetchedItemFile(asset: fbAsset, spec: item.fallbackSpec, check: check, usedFallback: true);
  }
}
