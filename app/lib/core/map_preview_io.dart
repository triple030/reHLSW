/// Desktop implementation of [MapPreviewLoader]: locates local game installs via library candidate dirs and
/// [SteamLibrary], indexes VPK/PK3/IWD/loose map assets and decodes textures in a single reusable background worker
/// isolate, and LRU-caches [ui.Image] by resolved asset key.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:rehlsw_core/io.dart' show IoLibFs, WinRegistry;
import 'package:rehlsw_core/rehlsw_core.dart'
    show
        DebugLog,
        DecodedImage,
        NoRegistry,
        SteamLibrary,
        decodeDds,
        decodeIwi,
        decodeTga,
        decodeVtf,
        downsampleRgba,
        encodedImageDimensions,
        extractPngFromVtexC,
        l4d2VtfCandidates;

import 'map_preview_catalog.dart';
import 'pk3_io.dart';
import 'vpk_io.dart';

const int _maxCachedImages = 24;
const int _maxCachedMisses = 128;
const int _maxReqKeyMap = 128;
const int _maxQueuedJobs = 4;
const int _maxPreviewEdge = 640;
const int _maxEncodedDim = 4096;
const int _maxMapshotFileBytes = 8 * 1024 * 1024;
const int _maxWorkerGameIndexes = 12;
const Duration _rootRetryTtl = Duration(seconds: 30);
const Duration _mapshotsDirStatTtl = Duration(seconds: 5);

const int _payloadNone = 0;
const int _payloadRgba = 1;
const int _payloadEncoded = 2;

Future<ui.Image?> Function(String game, String map)? _testLoader;
String _userDataDir = '';
String _shippedDataDir = '';
final Map<String, ({bool exists, int sig, DateTime at})> _userMapshotsDirCache =
    <String, ({bool exists, int sig, DateTime at})>{};
final Map<String, ({bool exists, int sig, DateTime at})> _shippedMapshotsDirCache =
    <String, ({bool exists, int sig, DateTime at})>{};
final Map<String, int> _lastMapshotsMtimeUs = <String, int>{};
final Map<String, int> _gameCacheGen = <String, int>{};
final Map<String, String> _gameRootOverrides = <String, String>{};
final Set<String> _gamesWithAssets = <String>{};
final Map<String, String> _lastCandidateSig = <String, String>{};
int _cacheGen = 0;
int _nextReqId = 1;

bool _isJobFresh(_DecodeJob job) => job.gen == _cacheGen && job.gameGen == (_gameCacheGen[job.gameKey] ?? 0);

final LinkedHashMap<String, ui.Image> _imageCache = LinkedHashMap<String, ui.Image>();
final LinkedHashMap<String, String> _reqToResolved = LinkedHashMap<String, String>();
final LinkedHashSet<String> _missCache = LinkedHashSet<String>();
final Map<String, List<Completer<ui.Image?>>> _waiters = <String, List<Completer<ui.Image?>>>{};
final Queue<_DecodeJob> _queue = Queue<_DecodeJob>();
_DecodeJob? _activeJob;

Isolate? _workerIsolate;
ReceivePort? _workerReplyPort;
ReceivePort? _workerExitPort;
ReceivePort? _workerErrorPort;
SendPort? _workerSendPort;
Future<SendPort?>? _workerSpawnFuture;

final class _DecodeJob {
  _DecodeJob({
    required this.reqId,
    required this.gameKey,
    required this.reqKey,
    required this.map,
    required this.sky,
    required this.candidateDirs,
    required this.rootOverride,
    required this.userDataDir,
    required this.shippedDataDir,
    required this.gen,
    required this.gameGen,
    required this.startMs,
    this.skipCandidates = const <String>[],
  });

  final int reqId;
  final String gameKey;
  final String reqKey;
  final String map;
  final String sky;
  final List<String> candidateDirs;
  final String? rootOverride;
  final String userDataDir;
  final String shippedDataDir;
  final int gen;
  final int gameGen;
  final int startMs;
  final List<String> skipCandidates;
}

void setMapPreviewUserDataDir(String? dir) {
  final next = (dir ?? '').trim();
  if (next == _userDataDir) return;
  _userDataDir = next;
  _userMapshotsDirCache.clear();
  _lastMapshotsMtimeUs.clear();
  clearMapPreviewCache();
}

void setDefaultMapPreviewUserDataDir(String? dir) {
  if (_userDataDir.isNotEmpty) return;
  final next = (dir ?? '').trim();
  if (next.isEmpty) return;
  try {
    if (!Directory(next).existsSync()) return;
  } on Object {
    return;
  }
  _userDataDir = next;
  _userMapshotsDirCache.clear();
  _lastMapshotsMtimeUs.clear();
}

void setMapPreviewShippedDataDir(String? dir) {
  final next = (dir ?? '').trim();
  if (next == _shippedDataDir) return;
  _shippedDataDir = next;
  _shippedMapshotsDirCache.clear();
  clearMapPreviewCache();
}

void setDefaultMapPreviewShippedDataDir(String? dir) {
  if (_shippedDataDir.isNotEmpty) return;
  final next = (dir ?? '').trim();
  if (next.isEmpty) return;
  try {
    if (!Directory(next).existsSync()) return;
  } on Object {
    return;
  }
  _shippedDataDir = next;
  _shippedMapshotsDirCache.clear();
}

bool _isPathInside(String baseCanon, String targetCanon) {
  final sep = Platform.pathSeparator;
  final normBase = Platform.isWindows ? baseCanon.toLowerCase() : baseCanon;
  final normTarget = Platform.isWindows ? targetCanon.toLowerCase() : targetCanon;
  final prefix = normBase.endsWith(sep) ? normBase : '$normBase$sep';
  return normTarget.startsWith(prefix);
}

({bool exists, int sig}) _statMapshotsDir(
  String baseDir,
  Map<String, ({bool exists, int sig, DateTime at})> cache,
  String gameKey, {
  bool useTtl = true,
  bool includeFiles = false,
}) {
  if (baseDir.isEmpty) return const (exists: false, sig: 0);
  final cleanKey = sanitizeMapshotSegment(gameKey);
  if (cleanKey.isEmpty) return const (exists: false, sig: 0);
  final now = DateTime.now();
  if (useTtl) {
    final cached = cache[cleanKey];
    if (cached != null && now.difference(cached.at) < _mapshotsDirStatTtl) {
      return (exists: cached.exists, sig: cached.sig);
    }
  }
  var exists = false;
  var sig = 0;
  try {
    final sep = Platform.pathSeparator;
    final userDir = Directory(baseDir);
    if (userDir.existsSync()) {
      final userCanon = userDir.resolveSymbolicLinksSync();
      final root = Directory('$userCanon${sep}mapshots');
      if (root.existsSync()) {
        final rootCanon = root.resolveSymbolicLinksSync();
        if (_isPathInside(userCanon, rootCanon)) {
          final sub = Directory('$rootCanon$sep$cleanKey');
          if (sub.existsSync()) {
            final subCanon = sub.resolveSymbolicLinksSync();
            if (_isPathInside(rootCanon, subCanon)) {
              exists = true;
              final stat = Directory(subCanon).statSync();
              sig = stat.modified.microsecondsSinceEpoch;
              if (includeFiles) {
                var sum = 0;
                var xor = 0x9E3779B9;
                var count = 0;
                for (final ent in Directory(subCanon).listSync(followLinks: false)) {
                  if (ent is! File) continue;
                  if (++count > 4096) break;
                  final fStat = ent.statSync();
                  final fh = ((ent.path.hashCode * 31 + fStat.size) * 31 + fStat.modified.microsecondsSinceEpoch) &
                      0x3FFFFFFF;
                  sum = (sum + fh) & 0x3FFFFFFF;
                  xor ^= fh;
                }
                final combined = (((sig * 31 + sum) ^ xor) + count) & 0x3FFFFFFF;
                sig = combined == 0 ? 1 : combined;
              }
            }
          }
        }
      }
    }
  } on Object {
    exists = false;
    sig = 0;
  }
  if (cache.length >= 64) {
    cache.clear();
  }
  cache[cleanKey] = (exists: exists, sig: sig, at: now);
  return (exists: exists, sig: sig);
}

bool _hasUserMapshotsDir(String gameKey) =>
    _statMapshotsDir(_userDataDir, _userMapshotsDirCache, gameKey, useTtl: true).exists;

bool _hasShippedMapshotsDir(String gameKey) =>
    _statMapshotsDir(_shippedDataDir, _shippedMapshotsDirCache, gameKey, useTtl: true).exists;

void _syncUserMapshotsDirMtime(String gameKey) {
  if (_userDataDir.isEmpty) return;
  final state = _statMapshotsDir(_userDataDir, _userMapshotsDirCache, gameKey, useTtl: false, includeFiles: true);
  final sig = state.exists ? (state.sig == 0 ? 1 : state.sig) : 0;
  final prev = _lastMapshotsMtimeUs[gameKey];
  if (prev == sig) return;
  _lastMapshotsMtimeUs[gameKey] = sig;
  if (prev == null) return;
  _gameCacheGen[gameKey] = (_gameCacheGen[gameKey] ?? 0) + 1;
  final gamePrefix = '$gameKey:';
  _missCache.removeWhere((k) => k.startsWith(gamePrefix));
  _reqToResolved.removeWhere((k, v) => k.startsWith(gamePrefix));
  final evictKeys = <String>[
    for (final k in _imageCache.keys)
      if (k.startsWith(gamePrefix)) k,
  ];
  for (final k in evictKeys) {
    _imageCache.remove(k)?.dispose();
  }
  _queue.removeWhere((job) {
    if (job.gameKey != gameKey) return false;
    _completeWaiters(job.reqKey, null);
    return true;
  });
}

bool supportsMapPreviewGame(String game) {
  if (_testLoader != null) return true;
  if (normalizeMapPreviewGameKey(game) != null) return true;
  final key = resolveMapshotGameKey(game);
  return key != null && (_hasUserMapshotsDir(key) || _hasShippedMapshotsDir(key));
}

bool hasLocalMapPreviewAssets(String game) {
  final key = resolveMapshotGameKey(game);
  return key != null && (_gamesWithAssets.contains(key) || _hasUserMapshotsDir(key) || _hasShippedMapshotsDir(key));
}

final RegExp _workshopReqKeyRx = RegExp(r'^workshop/\d+/[a-z0-9][a-z0-9_-]{0,63}(?:\.bsp)?$');

String _requestKey(String gameKey, String map, {String sky = ''}) {
  final rawLower = map.trim().toLowerCase();
  if (gameKey == 'wardogs') {
    return '$gameKey:$rawLower|${sky.trim().toLowerCase()}';
  }
  if (rawLower.contains('..') || rawLower.contains(':')) {
    return '$gameKey:$rawLower';
  }
  if (rawLower.contains('/') || rawLower.contains(r'\')) {
    final normSlash = rawLower.replaceAll(r'\', '/');
    if (!_workshopReqKeyRx.hasMatch(normSlash)) {
      return '$gameKey:raw:$normSlash';
    }
  }
  final norm = normalizePreviewMapName(map);
  return '$gameKey:${norm.isNotEmpty ? norm : rawLower}';
}

String _dirsSignature(List<String> dirs) {
  if (dirs.isEmpty) return '';
  final clean = <String>[
    for (final d in dirs)
      if (d.trim().isNotEmpty) d.trim().replaceAll(r'\', '/').toLowerCase(),
  ]..sort();
  return clean.join('|');
}

ui.Image? _lookupCachedClone(String reqKey) {
  final resolved = _reqToResolved[reqKey] ?? reqKey;
  final img = _imageCache.remove(resolved);
  if (img == null) return null;
  _imageCache[resolved] = img;
  return img.clone();
}

ui.Image? cachedMapPreview(String game, String map, {String sky = ''}) {
  if (_testLoader != null) return null;
  final gameKey = resolveMapshotGameKey(game);
  if (gameKey == null || map.trim().isEmpty) return null;
  _syncUserMapshotsDirMtime(gameKey);
  final reqKey = _requestKey(gameKey, map, sky: sky);
  return _lookupCachedClone(reqKey);
}

Future<ui.Image?> loadMapPreview(
  String game,
  String map, {
  String sky = '',
  List<String> candidateDirs = const <String>[],
}) {
  final test = _testLoader;
  if (test != null) {
    return test(game, map);
  }
  final gameKey = resolveMapshotGameKey(game);
  if (gameKey == null || map.trim().isEmpty) {
    return Future<ui.Image?>.value(null);
  }

  _syncUserMapshotsDirMtime(gameKey);

  final dirSig = _dirsSignature(candidateDirs);
  if (dirSig.isNotEmpty && _lastCandidateSig[gameKey] != dirSig) {
    _lastCandidateSig[gameKey] = dirSig;
    final prefix = '$gameKey:';
    _missCache.removeWhere((k) => k.startsWith(prefix));
  }

  final reqKey = _requestKey(gameKey, map, sky: sky);
  final cached = _lookupCachedClone(reqKey);
  if (cached != null) {
    return Future<ui.Image?>.value(cached);
  }
  if (_missCache.contains(reqKey)) {
    return Future<ui.Image?>.value(null);
  }

  final completer = Completer<ui.Image?>();
  final existing = _waiters[reqKey];
  if (existing != null) {
    existing.add(completer);
    return completer.future;
  }

  _waiters[reqKey] = <Completer<ui.Image?>>[completer];
  final job = _DecodeJob(
    reqId: _nextReqId++,
    gameKey: gameKey,
    reqKey: reqKey,
    map: map,
    sky: sky,
    candidateDirs: List<String>.unmodifiable(candidateDirs),
    rootOverride: _gameRootOverrides[gameKey],
    userDataDir: _userDataDir,
    shippedDataDir: _shippedDataDir,
    gen: _cacheGen,
    gameGen: _gameCacheGen[gameKey] ?? 0,
    startMs: DateTime.now().millisecondsSinceEpoch,
  );
  while (_queue.length >= _maxQueuedJobs) {
    final dropped = _queue.removeFirst();
    _completeWaiters(dropped.reqKey, null);
  }
  _queue.addLast(job);
  unawaited(_pumpWorker());
  return completer.future;
}

void _completeWaiters(String reqKey, ui.Image? cacheOwned) {
  final list = _waiters.remove(reqKey);
  if (list == null) return;
  for (final c in list) {
    if (!c.isCompleted) {
      c.complete(cacheOwned?.clone());
    }
  }
}

Future<SendPort?> _ensureWorker() {
  final port = _workerSendPort;
  if (port != null) return Future<SendPort?>.value(port);
  return _workerSpawnFuture ??= _spawnWorker();
}

Future<SendPort?> _spawnWorker() async {
  final gen = _cacheGen;
  final replyPort = ReceivePort();
  final exitPort = ReceivePort();
  final errorPort = ReceivePort();
  final handshake = Completer<SendPort?>();
  Isolate? iso;
  try {
    iso = await Isolate.spawn<SendPort>(
      _previewWorkerMain,
      replyPort.sendPort,
      onExit: exitPort.sendPort,
      onError: errorPort.sendPort,
    );
  } on Object {
    replyPort.close();
    exitPort.close();
    errorPort.close();
    _workerSpawnFuture = null;
    return null;
  }

  if (gen != _cacheGen) {
    iso.kill(priority: Isolate.immediate);
    replyPort.close();
    exitPort.close();
    errorPort.close();
    _workerSpawnFuture = null;
    return null;
  }

  _workerIsolate = iso;
  _workerReplyPort = replyPort;
  _workerExitPort = exitPort;
  _workerErrorPort = errorPort;

  void onWorkerGone() {
    if (!handshake.isCompleted) handshake.complete(null);
    if (!identical(_workerReplyPort, replyPort)) return;
    _disposeWorker();
    final lost = _activeJob;
    if (lost != null) {
      _activeJob = null;
      _completeWaiters(lost.reqKey, null);
    }
    if (_queue.isNotEmpty) {
      unawaited(_pumpWorker());
    }
  }

  exitPort.listen((_) => onWorkerGone(), onDone: onWorkerGone);
  errorPort.listen((_) => onWorkerGone());

  replyPort.listen(
    (Object? msg) {
      if (msg is SendPort) {
        if (!handshake.isCompleted) {
          _workerSendPort = msg;
          handshake.complete(msg);
        }
        return;
      }
      _onWorkerReply(msg);
    },
    onDone: onWorkerGone,
    onError: (Object _) => onWorkerGone(),
  );

  final sendPort = await handshake.future;
  if (sendPort == null || gen != _cacheGen) {
    if (identical(_workerIsolate, iso)) {
      _disposeWorker();
    }
    return null;
  }
  return sendPort;
}

Future<void> _pumpWorker() async {
  if (_activeJob != null || _queue.isEmpty) return;
  final job = _queue.removeFirst();
  if (!_isJobFresh(job)) {
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }
  _activeJob = job;
  final sendPort = await _ensureWorker();
  if (!identical(_activeJob, job)) {
    return;
  }
  if (sendPort == null || !_isJobFresh(job)) {
    _activeJob = null;
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }
  sendPort.send((
    'decode',
    job.reqId,
    job.gameKey,
    job.map,
    job.sky,
    job.candidateDirs,
    job.rootOverride,
    job.userDataDir,
    job.shippedDataDir,
    job.skipCandidates,
  ));
}

void _onWorkerReply(Object? msg) {
  if (msg is! (int, String, bool, String?, int, int, int, TransferableTypedData?, String, String, String, List<String>)) return;
  final (reqId, gameKey, hasAssets, resolvedName, payloadKind, width, height, ttd, sourceKind, entryDesc, reason, dirs) = msg;
  final job = _activeJob;
  if (job == null || job.reqId != reqId) {
    return;
  }
  _activeJob = null;

  if (!_isJobFresh(job)) {
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  if (hasAssets) {
    _gamesWithAssets.add(gameKey);
  } else {
    _gamesWithAssets.remove(gameKey);
  }

  String fmtDirs(List<String> list) {
    if (list.isEmpty) return '';
    return list.take(4).map((d) => DebugLog.safeVal('dir', d, maxLen: 60)).join(',');
  }

  if (resolvedName == null || payloadKind == _payloadNone || ttd == null || width <= 0 || height <= 0) {
    if (hasAssets) {
      _recordMiss(job.reqKey);
    }
    if (DebugLog.enabled) {
      final ms = DateTime.now().millisecondsSinceEpoch - job.startMs;
      DebugLog.logOnce(
        'preview:miss:${job.reqKey}',
        'preview',
        'game=$gameKey map=${job.map} dirs=[${fmtDirs(dirs)}] hit=false source=$sourceKind entry=$entryDesc reason=$reason size=0x0 ms=$ms',
      );
    }
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  final resolvedKey = '$gameKey:$resolvedName';
  final existing = _imageCache.remove(resolvedKey);
  if (existing != null) {
    _imageCache[resolvedKey] = existing;
    _rememberResolved(job.reqKey, resolvedKey);
    _missCache.remove(job.reqKey);
    if (DebugLog.enabled) {
      final ms = DateTime.now().millisecondsSinceEpoch - job.startMs;
      DebugLog.log(
        'preview',
        'game=$gameKey map=${job.map} dirs=[${fmtDirs(dirs)}] hit=true source=$sourceKind entry=$entryDesc reason=resolved_cache size=${existing.width}x${existing.height} ms=$ms',
      );
    }
    _completeWaiters(job.reqKey, existing);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  final bytes = ttd.materialize().asUint8List();
  unawaited(
    _finishImageDecode(job, resolvedKey, payloadKind, width, height, bytes, sourceKind, entryDesc, dirs),
  );
  if (_queue.isNotEmpty) {
    unawaited(_pumpWorker());
  }
}

Future<void> _finishImageDecode(
  _DecodeJob job,
  String resolvedKey,
  int payloadKind,
  int width,
  int height,
  Uint8List bytes,
  String sourceKind,
  String entryDesc,
  List<String> dirs,
) async {
  ui.Image? img;
  try {
    if (payloadKind == _payloadRgba) {
      img = await _rgbaToImage(width, height, bytes);
    } else if (payloadKind == _payloadEncoded) {
      final targetAspect = sourceKind == 'mapshots'
          ? null
          : squareDisplayAspectFor(mapPreviewSpecs[job.gameKey], width, height);
      img = await _encodedToImage(width, height, bytes, targetAspect: targetAspect);
    } else {
      return;
    }
  } on Object catch (e) {
    if (DebugLog.enabled) {
      final ms = DateTime.now().millisecondsSinceEpoch - job.startMs;
      final dirStr = dirs.take(4).map((d) => DebugLog.safeVal('dir', d, maxLen: 60)).join(',');
      final errStr = DebugLog.safeVal('err', '$e', maxLen: 120);
      DebugLog.log(
        'preview',
        'game=${job.gameKey} map=${job.map} dirs=[$dirStr] hit=false source=$sourceKind entry=$entryDesc reason=decode_err size=0x0 ms=$ms err=$errStr',
      );
    }
    if (_isJobFresh(job) && sourceKind == 'mapshots' && job.skipCandidates.length < 16) {
      final mapshotPrefix = '${job.gameKey}:mapshots/';
      if (resolvedKey.startsWith(mapshotPrefix)) {
        final failedCandidate = resolvedKey.substring(mapshotPrefix.length);
        if (failedCandidate.isNotEmpty && !job.skipCandidates.contains(failedCandidate)) {
          final retry = _DecodeJob(
            reqId: _nextReqId++,
            gameKey: job.gameKey,
            reqKey: job.reqKey,
            map: job.map,
            sky: job.sky,
            candidateDirs: job.candidateDirs,
            rootOverride: job.rootOverride,
            userDataDir: job.userDataDir,
            shippedDataDir: job.shippedDataDir,
            gen: job.gen,
            gameGen: job.gameGen,
            startMs: job.startMs,
            skipCandidates: List<String>.unmodifiable(<String>[...job.skipCandidates, failedCandidate]),
          );
          _queue.addFirst(retry);
          unawaited(_pumpWorker());
          return;
        }
      }
    }
    if (_isJobFresh(job)) {
      _completeWaiters(job.reqKey, null);
    }
    return;
  }
  if (!_isJobFresh(job)) {
    img.dispose();
    _completeWaiters(job.reqKey, null);
    return;
  }
  final cached = _putImage(job.reqKey, resolvedKey, img);
  if (DebugLog.enabled) {
    final ms = DateTime.now().millisecondsSinceEpoch - job.startMs;
    final dirStr = dirs.take(4).map((d) => DebugLog.safeVal('dir', d, maxLen: 60)).join(',');
    DebugLog.log(
      'preview',
      'game=${job.gameKey} map=${job.map} dirs=[$dirStr] hit=true source=$sourceKind entry=$entryDesc reason=ok size=${cached.width}x${cached.height} ms=$ms',
    );
  }
  _completeWaiters(job.reqKey, cached);
}

Future<ui.Image> _rgbaToImage(int width, int height, Uint8List rgba) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    c.complete,
  );
  return c.future;
}

Future<ui.Image> _encodedToImage(
  int width,
  int height,
  Uint8List encoded, {
  double? targetAspect,
}) async {
  int? targetW;
  int? targetH;
  if (targetAspect != null && targetAspect.isFinite && targetAspect > 0 && width == height) {
    if (targetAspect >= 1.0) {
      targetW = width > _maxPreviewEdge ? _maxPreviewEdge : width;
      targetH = (targetW / targetAspect).round().clamp(1, _maxPreviewEdge);
    } else {
      targetH = height > _maxPreviewEdge ? _maxPreviewEdge : height;
      targetW = (targetH * targetAspect).round().clamp(1, _maxPreviewEdge);
    }
  } else if (width > _maxPreviewEdge || height > _maxPreviewEdge) {
    if (width >= height) {
      targetW = _maxPreviewEdge;
    } else {
      targetH = _maxPreviewEdge;
    }
  }
  final codec = await ui.instantiateImageCodec(
    encoded,
    targetWidth: targetW,
    targetHeight: targetH,
  );
  try {
    final frame = await codec.getNextFrame();
    return frame.image;
  } finally {
    codec.dispose();
  }
}

void _rememberResolved(String reqKey, String resolvedKey) {
  _reqToResolved.remove(reqKey);
  while (_reqToResolved.length >= _maxReqKeyMap) {
    _reqToResolved.remove(_reqToResolved.keys.first);
  }
  _reqToResolved[reqKey] = resolvedKey;
}

ui.Image _putImage(String reqKey, String resolvedKey, ui.Image img) {
  _missCache.remove(reqKey);
  _rememberResolved(reqKey, resolvedKey);
  final prev = _imageCache.remove(resolvedKey);
  if (prev != null) {
    prev.dispose();
  }
  while (_imageCache.length >= _maxCachedImages) {
    final oldestKey = _imageCache.keys.first;
    final evicted = _imageCache.remove(oldestKey);
    evicted?.dispose();
  }
  _imageCache[resolvedKey] = img;
  return img;
}

void _recordMiss(String reqKey) {
  _missCache.remove(reqKey);
  while (_missCache.length >= _maxCachedMisses) {
    _missCache.remove(_missCache.first);
  }
  _missCache.add(reqKey);
}

void _resetWorkerRefs() {
  _workerIsolate = null;
  _workerReplyPort = null;
  _workerExitPort = null;
  _workerErrorPort = null;
  _workerSendPort = null;
  _workerSpawnFuture = null;
}

void _disposeWorker() {
  final iso = _workerIsolate;
  final port = _workerReplyPort;
  final exitPort = _workerExitPort;
  final errorPort = _workerErrorPort;
  _resetWorkerRefs();
  port?.close();
  exitPort?.close();
  errorPort?.close();
  iso?.kill(priority: Isolate.immediate);
}

void setTestMapPreviewLoader(Future<ui.Image?> Function(String game, String map)? loader) {
  _testLoader = loader;
  clearMapPreviewCache();
}

/// Optional test hook to point the loader for [game] at a custom root directory.
void setGameRootForTest(String game, String? dir) {
  final key = normalizeMapPreviewGameKey(game);
  if (key == null) return;
  if (dir == null) {
    _gameRootOverrides.remove(key);
  } else {
    _gameRootOverrides[key] = dir;
  }
  clearMapPreviewCache();
}

/// Clears all per-game test root overrides.
void clearGameRootsForTest() {
  _gameRootOverrides.clear();
  clearMapPreviewCache();
}

/// Backwards-compatible test hook to point the VPK loader at a custom L4D2 directory.
void setL4d2RootForTest(String? dir) => setGameRootForTest('left4dead2', dir);

void clearMapPreviewCache() {
  _cacheGen++;
  _activeJob = null;
  _queue.clear();
  final pendingKeys = _waiters.keys.toList();
  for (final key in pendingKeys) {
    _completeWaiters(key, null);
  }
  _waiters.clear();
  for (final img in _imageCache.values) {
    img.dispose();
  }
  _imageCache.clear();
  _reqToResolved.clear();
  _missCache.clear();
  _gamesWithAssets.clear();
  _lastCandidateSig.clear();
  _userMapshotsDirCache.clear();
  _shippedMapshotsDirCache.clear();
  _lastMapshotsMtimeUs.clear();
  _gameCacheGen.clear();
  _disposeWorker();
}

// ---------------------------------------------------------------------------
// Background worker isolate: multi-game provider registry and asset decoding
// ---------------------------------------------------------------------------

final class _WorkerPayload {
  const _WorkerPayload({
    required this.resolvedKey,
    required this.kind,
    required this.width,
    required this.height,
    required this.bytes,
    this.sourceKind = 'loose',
    this.entryDesc = '',
  });

  final String resolvedKey;
  final int kind;
  final int width;
  final int height;
  final Uint8List bytes;
  final String sourceKind;
  final String entryDesc;
}

abstract final class _GamePreviewProvider {
  bool get isEmpty;
  _WorkerPayload? decode(String rawMap);
}

final class _GameIndexState {
  String rootSig = '';
  DateTime? lastRootMissAt;
  _GamePreviewProvider? provider;
  bool hasAssets = false;
  List<String> resolvedRoots = const <String>[];
}

/// Entrypoint for the persistent background worker isolate: resolves game roots, caches per-game asset
/// indexes lazily, and decodes requested map previews without copying indexes across isolates.
void _previewWorkerMain(SendPort replyPort) {
  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  final states = <String, _GameIndexState>{};
  SteamLibrary? steam;

  SteamLibrary getSteam() {
    return steam ??= SteamLibrary(
      const IoLibFs(),
      registry: Platform.isWindows ? WinRegistry() : const NoRegistry(),
      windows: Platform.isWindows,
      home: Platform.environment['HOME'] ?? '',
    );
  }

  List<String> resolveRoots(MapPreviewSpec spec, List<String> candidateDirs, String? rootOverride) {
    if (rootOverride != null) {
      return rootOverride.isEmpty ? const <String>[] : <String>[rootOverride];
    }
    final out = <String>[];
    final seen = <String>{};
    void add(String? dir) {
      if (dir == null || dir.trim().isEmpty) return;
      final trimmed = dir.trim();
      final norm = trimmed.replaceAll(r'\', '/').toLowerCase();
      if (seen.add(norm)) out.add(trimmed);
    }

    for (final d in candidateDirs) {
      add(d);
    }
    if (spec.steamAppIds.isNotEmpty) {
      try {
        final s = getSteam();
        for (final appId in spec.steamAppIds) {
          add(s.appInstallDir(appId, verifyDir: true));
        }
      } on Object {
        // ignore steam discovery failure
      }
    }
    return out;
  }

  void sendMiss(int reqId, String gameKey, bool hasAssets, {String reason = 'not_found', List<String> dirs = const <String>[]}) {
    replyPort.send((reqId, gameKey, hasAssets, null, _payloadNone, 0, 0, null, 'miss', 'none', reason, dirs));
  }

  void sendHit(int reqId, String gameKey, bool hasAssets, _WorkerPayload payload, List<String> dirs) {
    final ttd = TransferableTypedData.fromList(<TypedData>[payload.bytes]);
    replyPort.send((
      reqId,
      gameKey,
      hasAssets,
      payload.resolvedKey,
      payload.kind,
      payload.width,
      payload.height,
      ttd,
      payload.sourceKind,
      payload.entryDesc.isEmpty ? payload.resolvedKey : payload.entryDesc,
      'ok',
      dirs,
    ));
  }

  cmdPort.listen((Object? msg) {
    if (msg is! (String, int, String, String, String, List<String>, String?, String, String, List<String>)) return;
    final (op, reqId, gameKey, map, sky, candidateDirs, rootOverride, userDataDir, shippedDataDir, skipCandidates) = msg;
    if (op != 'decode') return;
    try {
      // 1. Check user mapshots (<userDataDir>/mapshots/<gameKey>/<candidate>.{png,jpg,jpeg}) first.
      final userHit = _tryLoadMapshotFromDir(
        userDataDir,
        'user',
        gameKey,
        map,
        sky,
        skipCandidates: skipCandidates,
      );
      if (userHit.payload != null) {
        sendHit(
          reqId,
          gameKey,
          true,
          userHit.payload!,
          userHit.dirPath.isEmpty ? const <String>[] : <String>[userHit.dirPath],
        );
        return;
      }

      // 2. Fall back to bundled read-only shipped mapshots (<shippedDataDir>/mapshots/<gameKey>/).
      final shippedHit = _tryLoadMapshotFromDir(
        shippedDataDir,
        'shipped',
        gameKey,
        map,
        sky,
        skipCandidates: skipCandidates,
      );
      if (shippedHit.payload != null) {
        sendHit(
          reqId,
          gameKey,
          true,
          shippedHit.payload!,
          shippedHit.dirPath.isEmpty ? const <String>[] : <String>[shippedHit.dirPath],
        );
        return;
      }

      final hasMapshotDir = userHit.hasDir || shippedHit.hasDir;
      final mapshotDirs = <String>[
        if (userHit.dirPath.isNotEmpty) userHit.dirPath,
        if (shippedHit.dirPath.isNotEmpty) shippedHit.dirPath,
      ];

    final spec = mapPreviewSpecs[gameKey];
    if (spec == null) {
      sendMiss(
        reqId,
        gameKey,
        hasMapshotDir,
        reason: hasMapshotDir ? 'map_not_in_mapshots' : 'unsupported_game',
        dirs: mapshotDirs,
      );
      return;
    }

    final state = states.remove(gameKey) ?? _GameIndexState();
    while (states.length >= _maxWorkerGameIndexes) {
      states.remove(states.keys.first);
    }
    states[gameKey] = state;

    final reqSig = '${rootOverride ?? ''}\x00${_dirsSignature(candidateDirs)}';
    if (state.rootSig != reqSig) {
      state.rootSig = reqSig;
      state.lastRootMissAt = null;
      state.provider = null;
      state.hasAssets = false;
      state.resolvedRoots = const <String>[];
    }

    if (state.provider == null) {
      final missAt = state.lastRootMissAt;
      if (rootOverride == null && missAt != null && DateTime.now().difference(missAt) < _rootRetryTtl) {
        sendMiss(reqId, gameKey, hasMapshotDir, reason: 'root_retry_ttl', dirs: state.resolvedRoots);
        return;
      }

      final roots = resolveRoots(spec, candidateDirs, rootOverride);
      state.resolvedRoots = roots;
      if (roots.isEmpty) {
        state.lastRootMissAt = DateTime.now();
        state.hasAssets = false;
        sendMiss(reqId, gameKey, hasMapshotDir, reason: 'no_install_dirs', dirs: roots);
        return;
      }

      try {
        final built = _buildProviderForSpec(spec, roots);
        if (built == null || built.isEmpty) {
          state.lastRootMissAt = DateTime.now();
          state.hasAssets = false;
          sendMiss(reqId, gameKey, hasMapshotDir, reason: 'no_assets_indexed', dirs: roots);
          return;
        }
        state.provider = built;
        state.hasAssets = true;
        state.lastRootMissAt = null;
      } on Object {
        state.provider = null;
        state.hasAssets = false;
        state.lastRootMissAt = DateTime.now();
        sendMiss(reqId, gameKey, hasMapshotDir, reason: 'index_error', dirs: roots);
        return;
      }
    }

    final _WorkerPayload? payload;
    try {
      payload = state.provider!.decode(map);
    } on Object {
      sendMiss(reqId, gameKey, state.hasAssets || hasMapshotDir, reason: 'decode_error', dirs: state.resolvedRoots);
      return;
    }
    if (payload == null) {
      sendMiss(reqId, gameKey, state.hasAssets || hasMapshotDir, reason: 'map_not_in_index', dirs: state.resolvedRoots);
      return;
    }
    sendHit(reqId, gameKey, state.hasAssets || hasMapshotDir, payload, state.resolvedRoots);
    } on Object {
      sendMiss(reqId, gameKey, false, reason: 'worker_error');
    }
  });
}

Uint8List? _readBoundedFile(File file, int maxBytes) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final len = raf.lengthSync();
    if (len <= 0 || len > maxBytes) return null;
    final bytes = raf.readSync(len);
    return bytes.length == len ? bytes : null;
  } on Object {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } on Object {
      // ignore close failure
    }
  }
}

({bool hasDir, String dirPath, _WorkerPayload? payload}) _tryLoadMapshotFromDir(
  String baseDir,
  String rootTag,
  String gameKey,
  String rawMap,
  String rawSky, {
  List<String> skipCandidates = const <String>[],
}) {
  if (baseDir.isEmpty) {
    return const (hasDir: false, dirPath: '', payload: null);
  }
  final cleanGame = sanitizeMapshotSegment(gameKey);
  if (cleanGame.isEmpty || cleanGame != gameKey) {
    return const (hasDir: false, dirPath: '', payload: null);
  }
  final sep = Platform.pathSeparator;
  final String gameCanon;
  try {
    final userDir = Directory(baseDir);
    if (!userDir.existsSync()) {
      return const (hasDir: false, dirPath: '', payload: null);
    }
    final userCanon = userDir.resolveSymbolicLinksSync();
    final root = Directory('$userCanon${sep}mapshots');
    if (!root.existsSync()) {
      return const (hasDir: false, dirPath: '', payload: null);
    }
    final rootCanon = root.resolveSymbolicLinksSync();
    if (!_isPathInside(userCanon, rootCanon)) {
      return const (hasDir: false, dirPath: '', payload: null);
    }
    final gameDir = Directory('$rootCanon$sep$cleanGame');
    if (!gameDir.existsSync()) {
      return const (hasDir: false, dirPath: '', payload: null);
    }
    gameCanon = gameDir.resolveSymbolicLinksSync();
    if (!_isPathInside(rootCanon, gameCanon)) {
      return const (hasDir: false, dirPath: '', payload: null);
    }
  } on Object {
    return const (hasDir: false, dirPath: '', payload: null);
  }

  final candidates = userMapshotCandidates(cleanGame, rawMap, rawSky: rawSky);
  if (candidates.isEmpty) {
    return (hasDir: true, dirPath: gameCanon, payload: null);
  }
  const exts = <String>['png', 'jpg', 'jpeg'];
  for (final candidate in candidates) {
    if (sanitizeMapshotSegment(candidate) != candidate) continue;
    for (final ext in exts) {
      final token = '$rootTag/$candidate.$ext';
      if (skipCandidates.contains(token)) continue;
      final file = File('$gameCanon$sep$candidate.$ext');
      if (!file.existsSync()) continue;
      final String fileCanon;
      try {
        fileCanon = file.resolveSymbolicLinksSync();
      } on Object {
        continue;
      }
      if (!_isPathInside(gameCanon, fileCanon)) continue;
      final bytes = _readBoundedFile(File(fileCanon), _maxMapshotFileBytes);
      if (bytes == null || bytes.isEmpty) continue;
      final payload = _encodedPayload(
        'mapshots/$token',
        bytes,
        sourceKind: 'mapshots',
        entryDesc: 'mapshots/$rootTag/$cleanGame/$candidate.$ext',
      );
      if (payload != null) {
        return (hasDir: true, dirPath: gameCanon, payload: payload);
      }
    }
  }
  return (hasDir: true, dirPath: gameCanon, payload: null);
}

_WorkerPayload _rgbaPayload(
  String key,
  DecodedImage img, {
  String sourceKind = 'loose',
  String entryDesc = '',
  double? targetAspect,
}) {
  final scaled = downsampleRgba(img, maxEdge: _maxPreviewEdge, targetAspect: targetAspect);
  return _WorkerPayload(
    resolvedKey: key,
    kind: _payloadRgba,
    width: scaled.width,
    height: scaled.height,
    bytes: scaled.rgba,
    sourceKind: sourceKind,
    entryDesc: entryDesc,
  );
}

_WorkerPayload? _encodedPayload(String key, Uint8List bytes, {String sourceKind = 'loose', String entryDesc = ''}) {
  final dims = encodedImageDimensions(bytes);
  if (dims == null || dims.width > _maxEncodedDim || dims.height > _maxEncodedDim) {
    return null;
  }
  return _WorkerPayload(
    resolvedKey: key,
    kind: _payloadEncoded,
    width: dims.width,
    height: dims.height,
    bytes: bytes,
    sourceKind: sourceKind,
    entryDesc: entryDesc,
  );
}

_GamePreviewProvider? _buildProviderForSpec(MapPreviewSpec spec, List<String> roots) {
  switch (spec.kind) {
    case MapPreviewKind.l4d2:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: l4d2VpkSubdirs,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/vgui/maps', ext: 'vtf'),
        ],
        vpkFiles: const <String>['pak01_dir.vpk'],
        scanAddons: true,
        addonsSubdir: 'left4dead2',
      );
      return _VpkVtfProvider(idx, candidatesOf: l4d2VtfCandidates);

    case MapPreviewKind.l4d1:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/vgui/maps', ext: 'vtf'),
        ],
        vpkFiles: const <String>['pak01_dir.vpk'],
        scanAddons: true,
        addonsSubdir: 'left4dead',
      );
      return _VpkVtfProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          return norm.isEmpty ? const <String>[] : <String>[norm];
        },
      );

    case MapPreviewKind.cs2:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        vpkFiles: const <String>['pak01_dir.vpk'],
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'panorama/images/map_icons/screenshots/360p', ext: 'vtex_c', keyPrefix: '360p/'),
          VpkAssetTarget(dir: 'panorama/images/map_icons/screenshots/360p', ext: 'png', keyPrefix: '360p_png/'),
          VpkAssetTarget(dir: 'panorama/images/map_icons/screenshots/720p', ext: 'vtex_c', keyPrefix: '720p/'),
          VpkAssetTarget(dir: 'panorama/images/map_icons/screenshots/720p', ext: 'png', keyPrefix: '720p_png/'),
          VpkAssetTarget(dir: 'panorama/images/map_icons/screenshots/1080p', ext: 'vtex_c', keyPrefix: '1080p/'),
        ],
      );
      return _Cs2PreviewProvider(idx);

    case MapPreviewKind.csgo:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        vpkFiles: const <String>['pak01_dir.vpk'],
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/panorama/images/map_icons/screenshots/360p', ext: 'png', keyPrefix: '360p/'),
          VpkAssetTarget(dir: 'materials/panorama/images/map_icons/screenshots/720p', ext: 'png', keyPrefix: '720p/'),
          VpkAssetTarget(dir: 'materials/panorama/images/map_icons/screenshots/1080p', ext: 'png', keyPrefix: '1080p/'),
        ],
      );
      return _VpkEncodedProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          if (norm.isEmpty) return const <String>[];
          return <String>['360p/$norm', '720p/$norm', '1080p/$norm'];
        },
      );

    case MapPreviewKind.tf2:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        vpkFiles: const <String>['tf2_textures_dir.vpk', 'tf2_misc_dir.vpk'],
        scanCustom: true,
        scanDownload: true,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/vgui/maps', ext: 'vtf'),
        ],
      );
      return _VpkVtfProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          if (norm.isEmpty) return const <String>[];
          return <String>['menu_photos_$norm', 'menu_thumb_$norm', norm];
        },
      );

    case MapPreviewKind.dods:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        vpkFiles: const <String>['dod_pak_dir.vpk'],
        scanCustom: true,
        scanDownload: true,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/overviews', ext: 'vtf', keyPrefix: 'overviews/'),
          VpkAssetTarget(dir: 'materials/vgui/maps', ext: 'vtf', keyPrefix: 'vgui/'),
        ],
      );
      return _VpkVtfProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          if (norm.isEmpty) return const <String>[];
          return <String>['overviews/$norm', 'vgui/menu_thumb_$norm', 'vgui/$norm'];
        },
      );

    case MapPreviewKind.css:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        vpkFiles: const <String>['cstrike_pak_dir.vpk'],
        scanCustom: true,
        scanDownload: true,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'materials/overviews', ext: 'vtf'),
        ],
      );
      return _VpkVtfProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          return norm.isEmpty ? const <String>[] : <String>[norm];
        },
      );

    case MapPreviewKind.gmod:
      final idx = VpkAssetIndex.build(
        roots,
        subdirs: spec.subdirs,
        targets: const <VpkAssetTarget>[
          VpkAssetTarget(dir: 'maps/thumb', ext: 'png', keyPrefix: 'png/'),
          VpkAssetTarget(dir: 'maps/thumb', ext: 'jpg', keyPrefix: 'jpg/'),
        ],
      );
      return _VpkEncodedProvider(
        idx,
        candidatesOf: (m) {
          final norm = normalizePreviewMapName(m);
          if (norm.isEmpty) return const <String>[];
          return <String>['png/$norm', 'jpg/$norm'];
        },
      );

    case MapPreviewKind.pk3:
    case MapPreviewKind.iwd:
      final idx = Pk3LevelshotIndex.build(
        roots,
        subdirs: spec.subdirs,
        prefixes: spec.pk3Prefixes,
        iwdMode: spec.kind == MapPreviewKind.iwd,
        tryCcSuffix: spec.tryCcSuffix,
      );
      return _Pk3PreviewProvider(idx, spec);

    case MapPreviewKind.bf2:
      final idx = Bf2LevelshotIndex.build(roots, preferredModSubdirs: spec.subdirs);
      return _Bf2PreviewProvider(idx);
  }
}

final class _VpkVtfProvider implements _GamePreviewProvider {
  _VpkVtfProvider(this._index, {required this.candidatesOf});

  final VpkAssetIndex _index;
  final List<String> Function(String rawMap) candidatesOf;

  @override
  bool get isEmpty => _index.isEmpty;

  @override
  _WorkerPayload? decode(String rawMap) {
    for (final candidate in candidatesOf(rawMap)) {
      for (final src in _index.sourcesFor(candidate)) {
        final bytes = src.read();
        if (bytes == null || bytes.isEmpty) continue;
        final vtf = decodeVtf(bytes);
        if (vtf != null) {
          return _rgbaPayload(
            candidate,
            DecodedImage(width: vtf.width, height: vtf.height, rgba: vtf.rgba),
            sourceKind: src.sourceKind,
            entryDesc: '${src.entryDesc}:$candidate',
          );
        }
      }
    }
    return null;
  }
}

final class _VpkEncodedProvider implements _GamePreviewProvider {
  _VpkEncodedProvider(this._index, {required this.candidatesOf});

  final VpkAssetIndex _index;
  final List<String> Function(String rawMap) candidatesOf;

  @override
  bool get isEmpty => _index.isEmpty;

  @override
  _WorkerPayload? decode(String rawMap) {
    for (final candidate in candidatesOf(rawMap)) {
      for (final src in _index.sourcesFor(candidate)) {
        final bytes = src.read();
        if (bytes == null || bytes.isEmpty) continue;
        final payload = _encodedPayload(
          candidate,
          bytes,
          sourceKind: src.sourceKind,
          entryDesc: '${src.entryDesc}:$candidate',
        );
        if (payload != null) return payload;
      }
    }
    return null;
  }
}

final class _Cs2PreviewProvider implements _GamePreviewProvider {
  _Cs2PreviewProvider(this._index);

  final VpkAssetIndex _index;

  @override
  bool get isEmpty => _index.isEmpty;

  @override
  _WorkerPayload? decode(String rawMap) {
    final norm = normalizePreviewMapName(rawMap);
    if (norm.isEmpty) return null;
    final candidates = <String>[
      '360p/${norm}_png',
      '360p_png/$norm',
      '360p/${norm}_1_png',
      '360p/${norm}_0_png',
      '720p/${norm}_png',
      '720p_png/$norm',
      '720p/${norm}_1_png',
      '720p/${norm}_0_png',
      '1080p/${norm}_png',
      '1080p/${norm}_1_png',
    ];
    for (final candidate in candidates) {
      for (final src in _index.sourcesFor(candidate)) {
        final bytes = src.read();
        if (bytes == null || bytes.isEmpty) continue;
        final png = src.ext == 'vtex_c' ? extractPngFromVtexC(bytes, maxDimension: _maxEncodedDim) : bytes;
        if (png == null) continue;
        final payload = _encodedPayload(
          candidate,
          png,
          sourceKind: src.sourceKind,
          entryDesc: '${src.entryDesc}:$candidate',
        );
        if (payload != null) return payload;
      }
    }
    return null;
  }
}

final class _Pk3PreviewProvider implements _GamePreviewProvider {
  _Pk3PreviewProvider(this._index, this._spec);

  final Pk3LevelshotIndex _index;
  final MapPreviewSpec _spec;

  @override
  bool get isEmpty => _index.isEmpty;

  @override
  _WorkerPayload? decode(String rawMap) {
    final norm = normalizePreviewMapName(rawMap);
    if (norm.isEmpty) return null;
    for (final (key, src) in _index.candidatesFor(norm)) {
      final bytes = src.read();
      if (bytes == null || bytes.isEmpty) continue;
      final desc = '${src.entryDesc}:$key';
      switch (src.format) {
        case Pk3AssetFormat.jpg:
        case Pk3AssetFormat.png:
          final payload = _encodedPayload(key, bytes, sourceKind: src.sourceKind, entryDesc: desc);
          if (payload != null) return payload;
        case Pk3AssetFormat.tga:
          final img = decodeTga(bytes);
          if (img != null) {
            return _rgbaPayload(
              key,
              img,
              sourceKind: src.sourceKind,
              entryDesc: desc,
              targetAspect: squareDisplayAspectFor(_spec, img.width, img.height),
            );
          }
        case Pk3AssetFormat.dds:
          final img = decodeDds(bytes);
          if (img != null) {
            return _rgbaPayload(
              key,
              img,
              sourceKind: src.sourceKind,
              entryDesc: desc,
              targetAspect: squareDisplayAspectFor(_spec, img.width, img.height),
            );
          }
        case Pk3AssetFormat.iwi:
          final img = decodeIwi(bytes);
          if (img != null) {
            return _rgbaPayload(
              key,
              img,
              sourceKind: src.sourceKind,
              entryDesc: desc,
              targetAspect: squareDisplayAspectFor(_spec, img.width, img.height),
            );
          }
      }
    }
    return null;
  }
}

final class _Bf2PreviewProvider implements _GamePreviewProvider {
  _Bf2PreviewProvider(this._index);

  final Bf2LevelshotIndex _index;

  @override
  bool get isEmpty => _index.isEmpty;

  @override
  _WorkerPayload? decode(String rawMap) {
    final norm = normalizePreviewMapName(rawMap);
    if (norm.isEmpty) return null;
    final bytes = _index.readPng(norm);
    if (bytes == null || bytes.isEmpty) return null;
    return _encodedPayload('bf2/$norm', bytes, sourceKind: 'loose', entryDesc: 'bf2:$norm');
  }
}
