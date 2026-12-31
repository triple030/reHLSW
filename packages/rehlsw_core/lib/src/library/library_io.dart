/// dart:io parts of the library: the real file system and the download transport (redirects never followed by dart:io itself).
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../common/bytes.dart' show hexOf;
import '../common/http_pin_io.dart' show connectPinned;
import '../common/ip.dart' show isOwnNetwork;
import '../common/proxy_io.dart';
import '../common/sha256.dart';
import 'library_download.dart';
import 'library_fs.dart';
import 'library_win_io.dart' show winMarkDownloaded;

typedef HostLookup = Future<List<InternetAddress>> Function(String host);

bool _isOwnHost(String host) {
  var h = host.toLowerCase();
  while (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  return h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || h == '0.0.0.0' || isOwnNetwork(h);
}

class IoLibFs implements LibFs, OffThreadParallelMergeFs, LinkInspectFs {
  const IoLibFs();

  @override
  bool exists(String path) => FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.file;
  @override
  bool dirExists(String path) => FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.directory;
  @override
  int? size(String path) {
    try {
      return exists(path) ? File(path).lengthSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Uint8List? read(String path, {required int max}) {
    try {
      final f = File(path);
      if (!exists(path) || f.lengthSync() > max) return null;
      final b = f.readAsBytesSync();
      return b.length > max ? null : b;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Uint8List? head(String path, int max) {
    RandomAccessFile? r;
    try {
      if (!exists(path)) return null;
      if (max <= 0) return Uint8List(0);
      r = File(path).openSync();
      final len = r.lengthSync();
      return r.readSync(len < max ? len : max);
    } on FileSystemException {
      return null;
    } finally {
      r?.closeSync();
    }
  }

  static String _nativeBasename(String path) {
    final i = Platform.isWindows ? path.lastIndexOf(RegExp(r'[\\/]')) : path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  List<String> _list(String dir, FileSystemEntityType t) {
    try {
      if (!dirExists(dir)) return const [];
      return [
        for (final e in Directory(dir).listSync(followLinks: false))
          if (FileSystemEntity.typeSync(e.path, followLinks: false) == t) _nativeBasename(e.path)
      ]..sort();
    } on FileSystemException {
      return const [];
    }
  }

  @override
  List<String> files(String dir) => _list(dir, FileSystemEntityType.file);
  @override
  List<String> dirs(String dir) => _list(dir, FileSystemEntityType.directory);

  @override
  bool isLink(String path) {
    try {
      return FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.link;
    } on FileSystemException {
      return true;
    }
  }

  @override
  bool hasLinks(String dir) {
    try {
      if (FileSystemEntity.typeSync(dir, followLinks: false) != FileSystemEntityType.directory) return true;
      for (final e in Directory(dir).listSync(followLinks: false)) {
        final t = FileSystemEntity.typeSync(e.path, followLinks: false);
        if (t != FileSystemEntityType.file && t != FileSystemEntityType.directory) return true;
      }
      return false;
    } on FileSystemException {
      return true;
    }
  }

  @override
  void writeAtomic(String path, List<int> bytes) {
    if (FileSystemEntity.isLinkSync(path)) {
      throw FileSystemException('Refused to follow symbolic link', path);
    }
    final parent = pdir(path);
    if (parent.isNotEmpty && FileSystemEntity.isLinkSync(parent)) {
      throw FileSystemException('Refused to follow symbolic link', parent);
    }
    final tmp = '$path.tmp';
    if (FileSystemEntity.isLinkSync(tmp)) {
      throw FileSystemException('Refused to follow symbolic link', tmp);
    }
    File(tmp).writeAsBytesSync(bytes, flush: true);
    try {
      if (FileSystemEntity.isLinkSync(path)) {
        throw FileSystemException('Refused to follow symbolic link', path);
      }
      File(tmp).renameSync(path);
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
  void mkdirs(String path) {
    final missing = <String>[];
    var cur = path;
    while (cur.isNotEmpty) {
      final t = FileSystemEntity.typeSync(cur, followLinks: false);
      if (t == FileSystemEntityType.link) {
        throw FileSystemException('Refused to follow symbolic link', cur);
      }
      if (t == FileSystemEntityType.directory) {
        break;
      }
      if (t != FileSystemEntityType.notFound) {
        throw FileSystemException('Path is not a directory', cur);
      }
      missing.add(cur);
      final parent = pdir(cur);
      if (parent.isEmpty || parent == cur) {
        break;
      }
      cur = parent;
    }
    for (var i = missing.length - 1; i >= 0; i--) {
      final seg = missing[i];
      final t = FileSystemEntity.typeSync(seg, followLinks: false);
      if (t == FileSystemEntityType.link) {
        throw FileSystemException('Refused to follow symbolic link', seg);
      }
      if (t == FileSystemEntityType.notFound) {
        Directory(seg).createSync();
      } else if (t != FileSystemEntityType.directory) {
        throw FileSystemException('Path is not a directory', seg);
      }
    }
  }

  @override
  void deleteTree(String path) {
    final t = FileSystemEntity.typeSync(path, followLinks: false);
    if (t == FileSystemEntityType.directory) {
      Directory(path).deleteSync(recursive: true);
    } else if (t == FileSystemEntityType.link) {
      Link(path).deleteSync();
    }
  }

  @override
  void delete(String path) {
    if (exists(path)) {
      File(path).deleteSync();
    } else if (FileSystemEntity.isLinkSync(path)) {
      Link(path).deleteSync();
    }
  }

  @override
  LibFsWriter openWrite(String path) {
    if (FileSystemEntity.isLinkSync(path)) {
      throw FileSystemException('Refused to follow symbolic link', path);
    }
    final parent = pdir(path);
    if (parent.isNotEmpty && FileSystemEntity.isLinkSync(parent)) {
      throw FileSystemException('Refused to follow symbolic link', parent);
    }
    return _IoWriter(File(path).openSync(mode: FileMode.write));
  }

  @override
  LibFsReader? openRead(String path) {
    try {
      if (!exists(path)) return null;
      return _IoReader(File(path).openSync());
    } on FileSystemException {
      return null;
    }
  }

  @override
  String realPath(String path) {
    try {
      return FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound ? path : File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }

  @override
  void move(String from, String to) {
    if (FileSystemEntity.isLinkSync(to)) Link(to).deleteSync();
    try {
      File(from).renameSync(to);
    } on FileSystemException {
      if (FileSystemEntity.isLinkSync(to)) Link(to).deleteSync();
      File(from).copySync(to);
      File(from).deleteSync();
    }
  }

  @override
  void markDownloaded(String path, {String? hostUrl}) => winMarkDownloaded(path, hostUrl: hostUrl);

  @override
  Future<(String? check, String digest)> mergeAndVerifyParallelParts({
    required String part0Path,
    required List<String> extraPartPaths,
    required List<int> expectedLengths,
    required String assetName,
    required String wantSha256,
    required String wantMd5,
    Future<void>? cancel,
  }) => _runParallelMergeIsolate(
    part0Path: part0Path,
    extraPartPaths: extraPartPaths,
    expectedLengths: expectedLengths,
    assetName: assetName,
    wantSha256: wantSha256,
    wantMd5: wantMd5,
    cancel: cancel,
  );
}

/// HTTP of dart:io: one GET (or HEAD) per call, no redirect followed, the certificate checked normally.
class IoDownloadTransport implements DownloadTransport {
  IoDownloadTransport({
    this.userAgent = 'reHLSW (read only)',
    this.connectMs = 15000,
    this.headerMs = 30000,
    this.lookup,
  });
  final String userAgent;
  final int connectMs, headerMs;
  final HostLookup? lookup;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final u = Uri.tryParse(url);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
    final proxyFinder = systemProxy().find;
    final direct = proxyFinder(u) == 'DIRECT';
    final checkOwn = !_isOwnHost(u.host) && (direct || lookup != null);
    List<InternetAddress>? pinnedAddrs;
    if (checkOwn) {
      final literal = InternetAddress.tryParse(u.host);
      if (literal != null) {
        if (isOwnNetwork(literal.address)) {
          throw const DownloadRefused('The download resolved into a private network.');
        }
        pinnedAddrs = <InternetAddress>[literal];
      } else {
        final List<InternetAddress> addrs;
        try {
          addrs = await (lookup ?? InternetAddress.lookup)(u.host).timeout(Duration(milliseconds: connectMs));
        } on Object {
          return null;
        }
        if (addrs.isEmpty) return null;
        for (final addr in addrs) {
          if (isOwnNetwork(addr.address)) {
            throw const DownloadRefused('The download resolved into a private network.');
          }
        }
        pinnedAddrs = List<InternetAddress>.unmodifiable(addrs);
      }
    }
    final client = HttpClient()
      ..findProxy = proxyFinder
      ..connectionTimeout = Duration(milliseconds: connectMs)
      ..userAgent = userAgent
      ..autoUncompress = false
      ..connectionFactory = (uri, proxyHost, proxyPort) async {
        if (proxyHost != null && proxyPort != null) {
          return Socket.startConnect(proxyHost, proxyPort);
        }
        if (pinnedAddrs != null) {
          return connectPinned(uri, pinnedAddrs);
        }
        if (_isOwnHost(uri.host)) {
          final isSecure = uri.isScheme('https');
          final port = uri.port != 0 ? uri.port : (isSecure ? HttpClient.defaultHttpsPort : HttpClient.defaultHttpPort);
          return isSecure ? SecureSocket.startConnect(uri.host, port) : Socket.startConnect(uri.host, port);
        }
        // Proxy fell back to DIRECT: resolve and validate before connecting.
        final addrs = await (lookup ?? InternetAddress.lookup)(uri.host).timeout(Duration(milliseconds: connectMs));
        if (addrs.isEmpty) {
          throw SocketException('No address for ${uri.host}');
        }
        for (final addr in addrs) {
          if (isOwnNetwork(addr.address)) {
            throw const DownloadRefused('The download resolved into a private network.');
          }
        }
        return connectPinned(uri, addrs);
      };
    try {
      final rq = await (head ? client.headUrl(u) : client.getUrl(u)).timeout(Duration(milliseconds: headerMs));
      rq.followRedirects = false;
      // dart:io asks for gzip by itself; nothing is unpacked here (sizes stay bounded), so no packed answer is asked for
      rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      headers.forEach(rq.headers.set);
      final rs = await rq.close().timeout(Duration(milliseconds: headerMs));
      final remote = rs.connectionInfo?.remoteAddress.address;
      if (checkOwn && remote != null && isOwnNetwork(remote)) {
        client.close(force: true);
        throw const DownloadRefused('The download resolved into a private network.');
      }
      final h = <String, String>{};
      rs.headers.forEach((k, v) {
        if (v.isNotEmpty && h.length < 64) h[k.toLowerCase()] = v.first.length > 2000 ? v.first.substring(0, 2000) : v.first;
      });
      if (head) {
        client.close(force: true);
        return DownloadResponse(rs.statusCode, h, const Stream<List<int>>.empty(), cancel: () {});
      }
      final ctrl = StreamController<List<int>>();
      StreamSubscription<List<int>>? sub;
      var closed = false;
      void shutdown() {
        if (closed) return;
        closed = true;
        unawaited(sub?.cancel());
        sub = null;
        if (!ctrl.isClosed) unawaited(ctrl.close());
        client.close(force: true);
      }

      ctrl
        ..onListen = () {
          if (closed) return;
          sub = rs.listen(
            ctrl.add,
            onError: (Object e) {
              if (!ctrl.isClosed) ctrl.addError(e);
              shutdown();
            },
            onDone: shutdown,
          );
        }
        ..onPause = () {
          sub?.pause();
        }
        ..onResume = () {
          sub?.resume();
        }
        ..onCancel = shutdown;
      return DownloadResponse(rs.statusCode, h, ctrl.stream, cancel: shutdown);
    } on DownloadRefused {
      client.close(force: true);
      rethrow;
    } on TlsException catch (e) {
      client.close(force: true);
      final raw = (e.osError?.message.isNotEmpty == true ? e.osError!.message : e.message).trim().replaceAll(RegExp(r'\s+'), ' ');
      final clipped = raw.length > 200 ? raw.substring(0, 200) : raw;
      final detail = clipped.isEmpty ? 'certificate check failed' : clipped;
      throw DownloadRefused('TLS error for ${u.host}: $detail');
    } on Object {
      client.close(force: true);
      return null;
    }
  }
}

const int _ioWriteBufferBytes = 256 * 1024;

class _IoWriter implements LibFsWriter {
  _IoWriter(this.f);
  final RandomAccessFile f;
  Uint8List? _buf;
  int _pos = 0;
  int _directWrites = 0;

  @override
  void add(List<int> bytes) {
    final len = bytes.length;
    if (len == 0) return;
    var buf = _buf;
    if (buf == null) {
      if (len >= _ioWriteBufferBytes || _directWrites == 0) {
        f.writeFromSync(bytes);
        _directWrites++;
        return;
      }
      buf = _buf = Uint8List(_ioWriteBufferBytes);
    }
    if (_pos + len > buf.length) {
      if (_pos > 0) {
        f.writeFromSync(buf, 0, _pos);
        _pos = 0;
      }
      if (len >= buf.length) {
        f.writeFromSync(bytes);
        return;
      }
    }
    buf.setRange(_pos, _pos + len, bytes);
    _pos += len;
  }

  @override
  void close() {
    try {
      if (_pos > 0) {
        f.writeFromSync(_buf!, 0, _pos);
        _pos = 0;
      }
    } finally {
      f.closeSync();
    }
  }
}

class _IoReader implements LibFsReader {
  _IoReader(this.f) : length = f.lengthSync();
  final RandomAccessFile f;
  @override
  final int length;
  @override
  Uint8List read(int offset, int n) {
    if (offset < 0 || offset >= length || n <= 0) return Uint8List(0);
    f.setPositionSync(offset);
    return f.readSync(offset + n > length ? length - offset : n);
  }

  @override
  void close() => f.closeSync();
}

class _IoInflater implements ChunkInflater {
  final RawZLibFilter _f = RawZLibFilter.inflateFilter(raw: true);

  bool _drain(bool Function(Uint8List) out, {bool end = false}) {
    List<int>? o;
    while ((o = _f.processed(flush: false, end: end)) != null) {
      if (!out(o is Uint8List ? o : Uint8List.fromList(o!))) return false;
    }
    return true;
  }

  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) {
    // in parts of 16 KB, so one call never makes more than the inflater's own chunks at a time
    for (var at = 0; at < packed.length; at += 16384) {
      final n = packed.length - at < 16384 ? packed.length - at : 16384;
      _f.process(packed, at, at + n);
      if (!_drain(out)) return false;
    }
    return true;
  }

  @override
  bool finish(bool Function(Uint8List part) out) => _drain(out, end: true);
}

/// Raw deflate in parts with dart:io (zip entries of clients).
ChunkInflater ioChunkInflater() => _IoInflater();

const int _workerChunkBytes = 256 * 1024;
const Duration _workerKillGrace = Duration(milliseconds: 300);

/// Verifies a file's SHA-256 digest on disk in a worker isolate off the caller's isolate.
/// Throws [DownloadRefused] with `'Cancelled.'` when [cancel] completes before verification finishes.
Future<bool> verifyFileSha256OffThread(
  String path,
  String wantSha256, {
  int expectedSize = 0,
  Future<void>? cancel,
}) async {
  var cancelled = false;
  final result = await _runCancellableWorker<bool>(
    _sha256VerifyIsolateMain,
    <String, Object?>{
      'path': path,
      'wantSha256': wantSha256.toLowerCase(),
      'expectedSize': expectedSize,
    },
    cancel: cancel,
    onCancel: () => cancelled = true,
  );
  if (cancelled) {
    throw const DownloadRefused('Cancelled.');
  }
  return result;
}

Future<(String?, String)> _runParallelMergeIsolate({
  required String part0Path,
  required List<String> extraPartPaths,
  required List<int> expectedLengths,
  required String assetName,
  required String wantSha256,
  required String wantMd5,
  Future<void>? cancel,
}) async {
  var cancelled = false;
  final res = await _runCancellableWorker<List<Object?>>(
    _parallelMergeIsolateMain,
    <String, Object?>{
      'part0Path': part0Path,
      'extraPartPaths': extraPartPaths,
      'expectedLengths': expectedLengths,
      'assetName': assetName,
      'wantSha256': wantSha256,
      'wantMd5': wantMd5,
    },
    cancel: cancel,
    onCancel: () => cancelled = true,
  );
  if (cancelled) {
    throw const DownloadRefused('Cancelled.');
  }
  return (res[0] as String?, res[1] as String);
}

/// Computes a file's SHA-256 hex digest and byte length in a worker isolate off the caller's isolate.
/// Returns null if the file is missing or cannot be read; throws [DownloadRefused] with `'Cancelled.'` on cancel.
Future<(String, int)?> hashFileSha256AndSizeOffThread(
  String path, {
  Future<void>? cancel,
}) async {
  var cancelled = false;
  final raw = await _runCancellableWorker<List<Object?>?>(
    _sha256AndSizeIsolateMain,
    <String, Object?>{'path': path},
    cancel: cancel,
    onCancel: () => cancelled = true,
  );
  if (cancelled) {
    throw const DownloadRefused('Cancelled.');
  }
  if (raw == null) return null;
  return (raw[0]! as String, raw[1]! as int);
}

/// Moves [from] to [to], using an atomic rename when possible and falling back to a cancellable
/// off-thread copy+delete worker when moving across filesystems (EXDEV / cross-drive).
Future<void> moveFileAsync(
  LibFs fs,
  String from,
  String to, {
  Future<void>? cancel,
}) async {
  if (unwrapLibFs(fs) is! IoLibFs) {
    fs.move(from, to);
    return;
  }
  if (FileSystemEntity.isLinkSync(to)) {
    Link(to).deleteSync();
  }
  try {
    File(from).renameSync(to);
    return;
  } on FileSystemException {
    // Cross-filesystem move: fall back to worker isolate copy + atomic rename + delete.
  }
  await _runCancellableWorker<Object?>(
    _moveFileIsolateMain,
    <String, Object?>{'from': from, 'to': to},
    cancel: cancel,
  );
}

/// Deletes a directory tree asynchronously on real disk so cancelling a large unpack
/// does not stall the UI isolate. Falls back to [LibFs.deleteTree] for non-IO filesystems.
Future<void> deleteTreeAsync(LibFs fs, String path) async {
  if (unwrapLibFs(fs) is! IoLibFs) {
    fs.deleteTree(path);
    return;
  }
  final t = FileSystemEntity.typeSync(path, followLinks: false);
  if (t == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  } else if (t == FileSystemEntityType.link) {
    await Link(path).delete();
  }
}

/// Best-effort async deletion of a reHLSW-owned staging directory. Removes children first
/// and deletes the ownership marker and root only when no leftovers remain.
Future<bool> tryDeleteOwnedStageDirAsync(LibFs fs, String stage) async {
  if (unwrapLibFs(fs) is! IoLibFs) {
    return tryDeleteOwnedStageDir(fs, stage);
  }
  if (!fs.dirExists(stage)) return true;
  if (!isOwnedStageDir(fs, stage)) return false;
  var keptAny = false;
  for (final d in fs.dirs(stage)) {
    if (!isSafeChildName(d)) {
      keptAny = true;
      continue;
    }
    try {
      await deleteTreeAsync(fs, pjoin(stage, d));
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
      final p = pjoin(stage, f);
      final t = FileSystemEntity.typeSync(p, followLinks: false);
      if (t == FileSystemEntityType.file) {
        await File(p).delete();
      } else if (t == FileSystemEntityType.link) {
        await Link(p).delete();
      }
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
    await deleteTreeAsync(fs, stage);
    return !fs.dirExists(stage);
  } on Object {
    return false;
  }
}

/// Runs a worker isolate entrypoint with cooperative cancellation and a hard kill fallback,
/// always awaiting isolate exit on error/cancel so file handles are released before cleanup.
Future<T> _runCancellableWorker<T>(
  void Function(List<Object?> init) entryPoint,
  Map<String, Object?> payload, {
  Future<void>? cancel,
  void Function()? onCancel,
}) async {
  final msgPort = ReceivePort();
  final exitPort = ReceivePort();
  final errPort = ReceivePort();
  final exitDone = Completer<void>();
  final outcome = Completer<T>();
  outcome.future.ignore();

  Isolate? isolate;
  SendPort? controlPort;
  Timer? killTimer;
  var cancelRequested = false;

  void armKillTimer() {
    if (isolate == null || exitDone.isCompleted || killTimer != null) {
      return;
    }
    killTimer = Timer(_workerKillGrace, () {
      killTimer = null;
      if (!exitDone.isCompleted) {
        isolate?.kill(priority: Isolate.immediate);
      }
    });
  }

  void requestStop() {
    if (!cancelRequested) {
      cancelRequested = true;
      onCancel?.call();
    }
    if (isolate == null || exitDone.isCompleted) {
      return;
    }
    controlPort?.send('cancel');
    armKillTimer();
  }

  exitPort.listen((_) {
    killTimer?.cancel();
    killTimer = null;
    if (!exitDone.isCompleted) exitDone.complete();
    if (!outcome.isCompleted) {
      outcome.completeError(cancelRequested ? const DownloadRefused('Cancelled.') : StateError('Worker isolate exited unexpectedly.'));
    }
  });

  errPort.listen((Object? raw) {
    if (!outcome.isCompleted) {
      final msg = raw is List && raw.isNotEmpty ? '${raw.first}' : '$raw';
      outcome.completeError(DownloadRefused(msg));
    }
  });

  msgPort.listen((Object? raw) {
    if (raw is SendPort) {
      controlPort = raw;
      if (cancelRequested) {
        controlPort!.send('cancel');
      }
      return;
    }
    if (raw is List && raw.isNotEmpty) {
      final tag = raw[0];
      if (tag == 'ok') {
        if (!outcome.isCompleted) {
          outcome.complete(raw[1] as T);
        }
      } else if (tag == 'refused') {
        if (!outcome.isCompleted) {
          outcome.completeError(DownloadRefused(raw[1] as String));
        }
      } else if (tag == 'fs_err') {
        if (!outcome.isCompleted) {
          final msg = raw[1] as String;
          final p = raw[2] as String?;
          final osMsg = raw[3] as String?;
          final osCode = raw[4] as int?;
          outcome.completeError(
            FileSystemException(
              msg,
              p,
              osMsg == null ? null : OSError(osMsg, osCode ?? OSError.noErrorCode),
            ),
          );
        }
      } else if (tag == 'err') {
        if (!outcome.isCompleted) {
          outcome.completeError(StateError(raw[1] as String));
        }
      }
    }
  });

  if (cancel != null) {
    unawaited(cancel.then((_) => requestStop()));
    // Drain microtask queue once so an already-completed cancel avoids spawning an isolate.
    await Future<void>.value();
  }

  try {
    if (cancelRequested) {
      throw const DownloadRefused('Cancelled.');
    }
    isolate = await Isolate.spawn(
      entryPoint,
      <Object?>[msgPort.sendPort, payload],
      onExit: exitPort.sendPort,
      onError: errPort.sendPort,
      errorsAreFatal: true,
    );
    if (cancelRequested) {
      requestStop();
      if (!exitDone.isCompleted) {
        await exitDone.future;
      }
      throw const DownloadRefused('Cancelled.');
    }
    final res = await outcome.future;
    await exitDone.future;
    if (cancelRequested) {
      throw const DownloadRefused('Cancelled.');
    }
    return res;
  } on Object {
    if (isolate != null && !exitDone.isCompleted) {
      controlPort?.send('cancel');
      armKillTimer();
      await exitDone.future;
    }
    rethrow;
  } finally {
    killTimer?.cancel();
    msgPort.close();
    exitPort.close();
    errPort.close();
  }
}

Future<void> _sha256AndSizeIsolateMain(List<Object?> init) async {
  final reply = init[0]! as SendPort;
  final args = init[1]! as Map<String, Object?>;
  final ctrl = ReceivePort();
  var cancelled = false;
  ctrl.listen((Object? m) {
    if (m == 'cancel') cancelled = true;
  });
  reply.send(ctrl.sendPort);

  RandomAccessFile? raf;
  try {
    final path = args['path']! as String;
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
      reply.send(<Object?>['ok', null]);
      return;
    }
    raf = File(path).openSync(mode: FileMode.read);
    final total = raf.lengthSync();
    final hasher = Sha256Hasher();
    final sw = Stopwatch()..start();
    var at = 0;
    while (at < total) {
      if (cancelled) {
        reply.send(<Object?>['refused', 'Cancelled.']);
        return;
      }
      if (sw.elapsedMilliseconds >= 16) {
        await Future<void>.delayed(Duration.zero);
        sw.reset();
        if (cancelled) {
          reply.send(<Object?>['refused', 'Cancelled.']);
          return;
        }
      }
      final take = total - at < _workerChunkBytes ? total - at : _workerChunkBytes;
      final chunk = raf.readSync(take);
      if (chunk.length != take) {
        reply.send(<Object?>['ok', null]);
        return;
      }
      hasher.add(chunk);
      at += take;
    }
    reply.send(<Object?>['ok', <Object?>[hexOf(hasher.close()), total]]);
  } on Object {
    reply.send(<Object?>['ok', null]);
  } finally {
    try {
      raf?.closeSync();
    } on Object {
      // ignore close errors during unwind
    }
    ctrl.close();
  }
}

Future<void> _moveFileIsolateMain(List<Object?> init) async {
  final reply = init[0]! as SendPort;
  final args = init[1]! as Map<String, Object?>;
  final ctrl = ReceivePort();
  var cancelled = false;
  ctrl.listen((Object? m) {
    if (m == 'cancel') cancelled = true;
  });
  reply.send(ctrl.sendPort);

  final from = args['from']! as String;
  final to = args['to']! as String;
  final tmp = '$to.mvpart';
  RandomAccessFile? src;
  _IoWriter? dst;
  try {
    if (FileSystemEntity.isLinkSync(to)) {
      Link(to).deleteSync();
    }
    if (FileSystemEntity.isLinkSync(tmp)) {
      Link(tmp).deleteSync();
    }
    src = File(from).openSync(mode: FileMode.read);
    final total = src.lengthSync();
    dst = _IoWriter(File(tmp).openSync(mode: FileMode.write));
    final sw = Stopwatch()..start();
    var at = 0;
    while (at < total) {
      if (cancelled) {
        throw const DownloadRefused('Cancelled.');
      }
      if (sw.elapsedMilliseconds >= 16) {
        await Future<void>.delayed(Duration.zero);
        sw.reset();
        if (cancelled) {
          throw const DownloadRefused('Cancelled.');
        }
      }
      final take = total - at < _workerChunkBytes ? total - at : _workerChunkBytes;
      final chunk = src.readSync(take);
      if (chunk.length != take) {
        throw FileSystemException('Short read while moving file', from);
      }
      dst.add(chunk);
      at += take;
    }
    dst.close();
    dst = null;
    src.closeSync();
    src = null;
    if (FileSystemEntity.isLinkSync(to)) {
      Link(to).deleteSync();
    } else if (FileSystemEntity.typeSync(to, followLinks: false) == FileSystemEntityType.file) {
      File(to).deleteSync();
    }
    File(tmp).renameSync(to);
    File(from).deleteSync();
    reply.send(<Object?>['ok', null]);
  } on DownloadRefused catch (e) {
    reply.send(<Object?>['refused', e.message]);
  } on FileSystemException catch (e) {
    reply.send(<Object?>['fs_err', e.message, e.path, e.osError?.message, e.osError?.errorCode]);
  } on Object catch (e) {
    reply.send(<Object?>['err', '$e']);
  } finally {
    try {
      dst?.close();
    } on Object {
      // ignore
    }
    try {
      src?.closeSync();
    } on Object {
      // ignore
    }
    try {
      if (FileSystemEntity.typeSync(tmp, followLinks: false) == FileSystemEntityType.file) {
        File(tmp).deleteSync();
      }
    } on Object {
      // ignore
    }
    ctrl.close();
  }
}

Future<void> _sha256VerifyIsolateMain(List<Object?> init) async {
  final reply = init[0]! as SendPort;
  final args = init[1]! as Map<String, Object?>;
  final ctrl = ReceivePort();
  var cancelled = false;
  ctrl.listen((Object? m) {
    if (m == 'cancel') cancelled = true;
  });
  reply.send(ctrl.sendPort);

  RandomAccessFile? raf;
  try {
    final path = args['path']! as String;
    final want = args['wantSha256']! as String;
    final expectedSize = args['expectedSize']! as int;
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
      reply.send(<Object?>['ok', false]);
      return;
    }
    final file = File(path);
    final sz = file.lengthSync();
    if (expectedSize > 0 && sz != expectedSize) {
      reply.send(<Object?>['ok', false]);
      return;
    }
    raf = file.openSync(mode: FileMode.read);
    final total = raf.lengthSync();
    if (expectedSize > 0 && total != expectedSize) {
      reply.send(<Object?>['ok', false]);
      return;
    }
    final hasher = Sha256Hasher();
    final sw = Stopwatch()..start();
    var at = 0;
    while (at < total) {
      if (cancelled) {
        reply.send(<Object?>['refused', 'Cancelled.']);
        return;
      }
      if (sw.elapsedMilliseconds >= 16) {
        await Future<void>.delayed(Duration.zero);
        sw.reset();
        if (cancelled) {
          reply.send(<Object?>['refused', 'Cancelled.']);
          return;
        }
      }
      final take = total - at < _workerChunkBytes ? total - at : _workerChunkBytes;
      final chunk = raf.readSync(take);
      if (chunk.length != take) {
        reply.send(<Object?>['ok', false]);
        return;
      }
      hasher.add(chunk);
      at += take;
    }
    reply.send(<Object?>['ok', hexOf(hasher.close()) == want]);
  } on Object {
    reply.send(<Object?>['ok', false]);
  } finally {
    try {
      raf?.closeSync();
    } on Object {
      // ignore close errors during unwind
    }
    ctrl.close();
  }
}

Future<void> _parallelMergeIsolateMain(List<Object?> init) async {
  final reply = init[0]! as SendPort;
  final args = init[1]! as Map<String, Object?>;
  final ctrl = ReceivePort();
  var cancelled = false;
  ctrl.listen((Object? m) {
    if (m == 'cancel') cancelled = true;
  });
  reply.send(ctrl.sendPort);

  RandomAccessFile? part0Read;
  _IoWriter? part0Append;
  RandomAccessFile? srcRaf;
  try {
    final part0Path = args['part0Path']! as String;
    final extraPaths = (args['extraPartPaths']! as List<Object?>).cast<String>();
    final expectedLengths = (args['expectedLengths']! as List<Object?>).cast<int>();
    final assetName = args['assetName']! as String;
    final wantSha256 = args['wantSha256']! as String;

    final h = DownloadHash(sha256: wantSha256.isNotEmpty, md5: false);
    final sw = Stopwatch()..start();

    Future<void> checkYield() async {
      if (cancelled) throw const DownloadRefused('Cancelled.');
      if (sw.elapsedMilliseconds >= 16) {
        await Future<void>.delayed(Duration.zero);
        sw.reset();
        if (cancelled) throw const DownloadRefused('Cancelled.');
      }
    }

    // 1. Hash part 0 from disk (typically hot in OS page cache right after download).
    if (FileSystemEntity.typeSync(part0Path, followLinks: false) != FileSystemEntityType.file) {
      throw DownloadRefused('$assetName incomplete.');
    }
    part0Read = File(part0Path).openSync(mode: FileMode.read);
    final len0 = part0Read.lengthSync();
    if (len0 != expectedLengths[0]) {
      throw DownloadRefused('$assetName incomplete.');
    }
    var at0 = 0;
    while (at0 < len0) {
      await checkYield();
      final take = len0 - at0 < _workerChunkBytes ? len0 - at0 : _workerChunkBytes;
      final buf = part0Read.readSync(take);
      if (buf.length != take) throw DownloadRefused('$assetName incomplete.');
      h.add(buf);
      at0 += take;
    }
    part0Read.closeSync();
    part0Read = null;

    // 2. Append parts 1..N-1 into part 0 while hashing each chunk.
    part0Append = _IoWriter(File(part0Path).openSync(mode: FileMode.append));
    for (var i = 0; i < extraPaths.length; i++) {
      await checkYield();
      final p = extraPaths[i];
      final want = expectedLengths[i + 1];
      if (FileSystemEntity.typeSync(p, followLinks: false) != FileSystemEntityType.file) {
        throw DownloadRefused('$assetName incomplete.');
      }
      srcRaf = File(p).openSync(mode: FileMode.read);
      final srcLen = srcRaf.lengthSync();
      if (srcLen != want) {
        throw DownloadRefused('$assetName incomplete.');
      }
      try {
        var at = 0;
        while (at < srcLen) {
          await checkYield();
          final take = srcLen - at < _workerChunkBytes ? srcLen - at : _workerChunkBytes;
          final buf = srcRaf.readSync(take);
          if (buf.length != take) throw DownloadRefused('$assetName incomplete.');
          part0Append.add(buf);
          h.add(buf);
          at += take;
        }
      } finally {
        srcRaf.closeSync();
        srcRaf = null;
        try {
          if (FileSystemEntity.typeSync(p, followLinks: false) == FileSystemEntityType.file) {
            File(p).deleteSync();
          }
        } on Object {
          // cleaned up by caller on failure
        }
      }
    }

    part0Append.close();
    part0Append = null;
    h.close();
    final asset = ReleaseAsset(url: '', size: 0, sha256: wantSha256, name: assetName);
    final (check, digest) = verifyDigest(h.sha256, '', asset);
    reply.send(<Object?>['ok', <Object?>[check, digest]]);
  } on DownloadRefused catch (e) {
    reply.send(<Object?>['refused', e.message]);
  } on FileSystemException catch (e) {
    reply.send(<Object?>['fs_err', e.message, e.path, e.osError?.message, e.osError?.errorCode]);
  } on Object catch (e) {
    reply.send(<Object?>['err', '$e']);
  } finally {
    try {
      srcRaf?.closeSync();
    } on Object {
      // ignore
    }
    try {
      part0Read?.closeSync();
    } on Object {
      // ignore
    }
    try {
      part0Append?.close();
    } on Object {
      // ignore
    }
    ctrl.close();
  }
}
