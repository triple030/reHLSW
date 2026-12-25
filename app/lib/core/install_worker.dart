import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:rehlsw_core/io.dart' show IoLibFs, ioChunkInflater, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'archive_streams.dart';

const Duration _unpackKillGrace = Duration(milliseconds: 300);

/// Result of unpacking one archive/item in a worker isolate, including updated [StagedFiles] state.
class UnpackWorkerResult {
  const UnpackWorkerResult({
    required this.count,
    required this.files,
    required this.executables,
    required this.bytes,
    required this.entries,
  });

  final int count;
  final List<String> files;
  final List<String> executables;
  final int bytes;
  final int entries;
}

/// Unpacks one downloaded archive (zip, tar/tar.gz/tar.bz2/tar.xz, or copied file) into
/// `staged.stage` inside a worker isolate so the UI isolate remains responsive.
Future<UnpackWorkerResult> unpackItemInWorker({
  required String kind,
  required String target,
  required String archivePath,
  required String archiveName,
  required ClientItem item,
  required bool allowPrograms,
  bool allowLibraries = false,
  required StagedFiles staged,
  String keepRel = '',
  String tarKindName = '',
  String innerName = '',
  Future<void>? cancel,
  void Function(int files, int bytes)? onProgress,
}) async {
  final raw = await _runInstallWorker<Map<String, Object?>>(
    _unpackIsolateMain,
    <String, Object?>{
      'op': 'unpack',
      'kind': kind,
      'target': target,
      'archivePath': archivePath,
      'archiveName': archiveName,
      'item': item,
      'allowPrograms': allowPrograms,
      'allowLibraries': allowLibraries,
      'files': staged.files.toList(growable: false),
      'executables': staged.executables.toList(growable: false),
      'bytes': staged.bytes,
      'entries': staged.entryCount,
      'keepRel': keepRel,
      'tarKindName': tarKindName,
      'innerName': innerName,
    },
    cancel: cancel,
    onProgress: onProgress,
  );
  return UnpackWorkerResult(
    count: raw['count']! as int,
    files: (raw['files']! as List<Object?>).cast<String>(),
    executables: (raw['executables']! as List<Object?>).cast<String>(),
    bytes: raw['bytes']! as int,
    entries: raw['entries']! as int,
  );
}

/// Commits all staged files in `staged.stage` to `staged.target` inside a worker isolate,
/// preserving symlink/path validation and atomic staging cleanup. [cancel] stops it only before
/// the first file moves; the worker is never killed mid-commit (old and new files would mix).
Future<void> commitStagedInWorker({
  required String target,
  required StagedFiles staged,
  Future<void>? cancel,
}) async {
  await _runInstallWorker<Object?>(
    _unpackIsolateMain,
    <String, Object?>{
      'op': 'commit',
      'target': target,
      'files': staged.files.toList(growable: false),
      'executables': staged.executables.toList(growable: false),
      'bytes': staged.bytes,
      'entries': staged.entryCount,
    },
    cancel: cancel,
    commit: true,
  );
}

Future<T> _runInstallWorker<T>(
  void Function(List<Object?> init) entryPoint,
  Map<String, Object?> payload, {
  Future<void>? cancel,
  void Function(int files, int bytes)? onProgress,
  bool commit = false,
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
    if (commit || isolate == null || exitDone.isCompleted || killTimer != null) {
      return;
    }
    killTimer = Timer(_unpackKillGrace, () {
      killTimer = null;
      if (!exitDone.isCompleted) {
        isolate?.kill(priority: Isolate.immediate);
      }
    });
  }

  void requestStop() {
    if (!cancelRequested) {
      cancelRequested = true;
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
    if (!exitDone.isCompleted) {
      exitDone.complete();
    }
    if (!outcome.isCompleted) {
      outcome.completeError(
        cancelRequested ? const DownloadRefused('Cancelled.') : StateError('Install worker exited unexpectedly.'),
      );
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
      if (tag == 'progress') {
        if (!cancelRequested) {
          onProgress?.call(raw[1]! as int, raw[2]! as int);
        }
      } else if (tag == 'ok') {
        if (!outcome.isCompleted) {
          outcome.complete(raw[1] as T);
        }
      } else if (tag == 'refused') {
        if (!outcome.isCompleted) {
          outcome.completeError(DownloadRefused(raw[1]! as String));
        }
      } else if (tag == 'fs_err') {
        if (!outcome.isCompleted) {
          final msg = raw[1]! as String;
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
          outcome.completeError(StateError(raw[1]! as String));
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
    if (cancelRequested && !commit) {
      requestStop();
      if (!exitDone.isCompleted) {
        await exitDone.future;
      }
      throw const DownloadRefused('Cancelled.');
    }
    final res = await outcome.future;
    await exitDone.future;
    if (cancelRequested && !commit) {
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

Future<void> _unpackIsolateMain(List<Object?> init) async {
  final reply = init[0]! as SendPort;
  final args = init[1]! as Map<String, Object?>;
  final ctrl = ReceivePort();
  var cancelled = false;
  ctrl.listen((Object? m) {
    if (m == 'cancel') {
      cancelled = true;
    }
  });
  reply.send(ctrl.sendPort);

  const fs = IoLibFs();
  LibFsReader? src;
  try {
    final op = args['op']! as String;
    final target = args['target']! as String;
    final staged = StagedFiles.resume(
      fs,
      target,
      files: (args['files']! as List<Object?>).cast<String>(),
      executables: (args['executables']! as List<Object?>).cast<String>(),
      bytes: args['bytes']! as int,
      entries: args['entries']! as int,
    );

    if (op == 'commit') {
      await staged.commitAsync(cancelled: () => cancelled);
      reply.send(<Object?>['ok', null]);
      return;
    }

    final progressSw = Stopwatch()..start();
    var lastProgressMs = -200;
    void emitProgress(int fileCount, int byteCount) {
      final nowMs = progressSw.elapsedMilliseconds;
      if (nowMs - lastProgressMs >= 120) {
        lastProgressMs = nowMs;
        reply.send(<Object?>['progress', fileCount, byteCount]);
      }
    }

    final kind = args['kind']! as String;
    final archivePath = args['archivePath']! as String;
    final archiveName = args['archiveName']! as String;
    final item = args['item']! as ClientItem;
    final allowPrograms = args['allowPrograms']! as bool;
    final allowLibraries = (args['allowLibraries'] as bool?) ?? false;
    final keepRel = args['keepRel']! as String;
    final tarKindName = args['tarKindName']! as String;
    final innerName = args['innerName']! as String;

    src = fs.openRead(archivePath);
    if (src == null) {
      throw DownloadRefused('$archiveName could not be read.');
    }

    var count = 0;
    if (kind == 'copy') {
      await staged.addFileFromAsync(
        keepRel,
        src,
        allowPrograms: allowPrograms,
        allowLibraries: allowLibraries,
        cancelled: () => cancelled,
        onProgress: emitProgress,
      );
      count = 1;
    } else if (kind == 'tar') {
      final compression = switch (tarKindName) {
        'gz' => TarCompression.gz,
        'bz2' => TarCompression.bz2,
        'xz' => TarCompression.xz,
        _ => TarCompression.none,
      };
      count = await staged.addTarSourceAsync(
        src,
        item,
        compression: compression,
        allowPrograms: allowPrograms,
        allowLibraries: allowLibraries,
        decoders: appTarDecoders,
        cancelled: () => cancelled,
        onProgress: emitProgress,
      );
    } else {
      count = await staged.addZipSourceAsync(
        src,
        item,
        lanInflate,
        allowPrograms: allowPrograms,
        allowLibraries: allowLibraries,
        stream: ioChunkInflater,
        cancelled: () => cancelled,
        onProgress: emitProgress,
      );
      if (innerName.isNotEmpty) {
        count += await staged.unpackInnerAsync(
          innerName,
          item,
          lanInflate,
          allowPrograms: allowPrograms,
          allowLibraries: allowLibraries,
          stream: ioChunkInflater,
          cancelled: () => cancelled,
          onProgress: emitProgress,
        );
      }
    }

    reply.send(<Object?>[
      'ok',
      <String, Object?>{
        'count': count,
        'files': staged.files.toList(growable: false),
        'executables': staged.executables.toList(growable: false),
        'bytes': staged.bytes,
        'entries': staged.entryCount,
      },
    ]);
  } on DownloadRefused catch (e) {
    reply.send(<Object?>['refused', e.message]);
  } on FileSystemException catch (e) {
    reply.send(<Object?>['fs_err', e.message, e.path, e.osError?.message, e.osError?.errorCode]);
  } on Object catch (e) {
    reply.send(<Object?>['err', '$e']);
  } finally {
    try {
      src?.close();
    } on Object {
      // ignore close errors during unwind
    }
    ctrl.close();
  }
}
