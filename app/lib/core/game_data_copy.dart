import 'dart:async';
import 'dart:io' show FileSystemEntity, FileSystemEntityType;

import 'package:rehlsw_core/io.dart' show IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install.dart' show JobState, TransferMeter;

/// Summary of a completed game-data copy step.
class GameDataCopyResult {
  const GameDataCopyResult({
    required this.copiedFiles,
    required this.copiedBytes,
    required this.preservedFiles,
    required this.resolvedRoot,
  });

  final int copiedFiles;
  final int copiedBytes;
  final int preservedFiles;
  final String resolvedRoot;
}

const int _maxCopyDepth = 32;
const int _maxCopyFiles = 50000;
const int _copyChunkBytes = 1 << 20;

/// Copies original commercial game assets declared by [spec] from [sourcePath] into [target],
/// honoring [job.cancelled] between files and 1 MB chunks, enforcing bounded safe relative paths,
/// refusing symlinks below the chosen folder and self/nested overlaps, skipping native executables/DLLs/SOs,
/// and never overwriting files already installed by the open-source engine or manifest extras.
///
/// Throws [DownloadRefused] when nothing matches the copy rules, when the folder holds more than
/// [_maxCopyFiles] files to copy or is deeper than [_maxCopyDepth] folders, on Cancel and on a read error.
/// A copy that stops takes back the files and folders it made; files that were there before stay.
Future<GameDataCopyResult> copyGameDataFiles({
  required LibFs fs,
  required GameDataSpec spec,
  required String sourcePath,
  required String target,
  required JobState job,
  double progressStart = 0.0,
  double progressEnd = 1.0,
  int Function()? clockMs,
}) async {
  final check = validateGameDataSource(fs, spec, sourcePath, target: target);
  if (!check.valid) {
    throw DownloadRefused(check.error);
  }
  final intoTrim = spec.into.replaceFirst(RegExp(r'/+$'), '');
  if (intoTrim.isNotEmpty && !safeRelative(intoTrim)) {
    throw const DownloadRefused('Path leaves the install folder.');
  }
  final destBase = intoTrim.isEmpty ? target : pjoin(target, intoTrim);
  final onDisk = unwrapLibFs(fs) is IoLibFs;
  final root = check.resolvedRoot;

  bool isLink(String p) {
    if (!onDisk) {
      return false;
    }
    try {
      return FileSystemEntity.typeSync(p, followLinks: false) == FileSystemEntityType.link;
    } on Object {
      return false;
    }
  }

  // A link below the chosen folder is never followed. The chosen folder itself may be one (a junction to another drive).
  bool linkBelowRoot(String p) {
    if (!onDisk || p.length <= root.length) {
      return false;
    }
    var cur = root;
    for (final seg in p.substring(root.length).split(RegExp(r'[/\\]'))) {
      if (seg.isEmpty) {
        continue;
      }
      cur = pjoin(cur, seg);
      if (isLink(cur)) {
        return true;
      }
    }
    return false;
  }

  var calls = 0;
  Future<void> breathe() async {
    if (job.cancelled) {
      throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
    }
    if (++calls % 256 == 0) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  final queue = <({String src, String rel, int size})>[];
  final seenDest = <String>{};
  var preserved = 0;

  void enqueue(String srcFile, String relDest) {
    final cleanRel = relDest.replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (!safeRelative(cleanRel)) {
      return;
    }
    if (shouldSkipGameDataFile(cleanRel, spec.skip)) {
      return;
    }
    if (!seenDest.add(cleanRel.toLowerCase())) {
      return;
    }
    if (resolveFileCI(fs, destBase, cleanRel) != null) {
      preserved++;
      return;
    }
    // a part of the game is no copy of it: past the limit nothing is copied at all
    if (queue.length >= _maxCopyFiles) {
      throw const DownloadRefused('The game folder has more than $_maxCopyFiles files to copy. Nothing was copied.');
    }
    final sz = fs.size(srcFile) ?? 0;
    queue.add((src: srcFile, rel: cleanRel, size: sz));
  }

  Future<void> walkDir(String curDir, String destPrefix, int depth) async {
    if (depth > _maxCopyDepth) {
      throw const DownloadRefused('The game folder is too deep to copy. Nothing was copied.');
    }
    await breathe();
    for (final f in fs.files(curDir)) {
      await breathe();
      final srcFile = pjoin(curDir, f);
      if (isLink(srcFile)) {
        continue;
      }
      enqueue(srcFile, '$destPrefix$f');
    }
    for (final d in fs.dirs(curDir)) {
      await breathe();
      if (d.toLowerCase().startsWith('.rehlsw')) {
        continue;
      }
      final sub = pjoin(curDir, d);
      if (isLink(sub)) {
        continue;
      }
      await walkDir(sub, '$destPrefix$d/', depth + 1);
    }
  }

  job
    ..say('Scanning game files in $root ...')
    ..step('Copying game files ...', progressStart);

  final mapped = check.mappedPrefix;
  final mappedLower = mapped.toLowerCase();

  for (final rawRule in spec.copy) {
    await breathe();
    final String innerRule;
    final String destPrefix;
    if (mapped.isNotEmpty) {
      if (!rawRule.toLowerCase().startsWith(mappedLower)) {
        continue;
      }
      innerRule = rawRule.substring(mapped.length);
      destPrefix = mapped;
    } else {
      innerRule = rawRule;
      destPrefix = '';
    }

    if (innerRule.isEmpty || innerRule.endsWith('/')) {
      final subRel = innerRule.replaceFirst(RegExp(r'/+$'), '');
      final srcDir = subRel.isEmpty ? root : resolveDirCI(fs, root, subRel);
      if (srcDir == null || linkBelowRoot(srcDir)) {
        continue;
      }
      final canonPrefix = destPrefix.isEmpty ? innerRule : '$destPrefix$innerRule';
      await walkDir(srcDir, canonPrefix, 0);
    } else if (innerRule.contains('*')) {
      final slash = innerRule.lastIndexOf('/');
      final dirPart = slash < 0 ? '' : innerRule.substring(0, slash);
      final globName = slash < 0 ? innerRule : innerRule.substring(slash + 1);
      final srcDir = dirPart.isEmpty ? root : resolveDirCI(fs, root, dirPart);
      if (srcDir == null || linkBelowRoot(srcDir)) {
        continue;
      }
      for (final f in fs.files(srcDir)) {
        await breathe();
        if (!matchesSimpleGlob(f, globName)) {
          continue;
        }
        final srcFile = pjoin(srcDir, f);
        if (isLink(srcFile)) {
          continue;
        }
        final relDest = dirPart.isEmpty ? '$destPrefix$f' : '$destPrefix$dirPart/$f';
        enqueue(srcFile, relDest);
      }
    } else {
      final srcFile = resolveFileCI(fs, root, innerRule);
      if (srcFile == null || linkBelowRoot(srcFile)) {
        continue;
      }
      enqueue(srcFile, '$destPrefix$innerRule');
    }
  }

  if (queue.isEmpty && preserved == 0) {
    throw DownloadRefused('No game files to copy were found in $root.');
  }

  final totalBytes = queue.fold<int>(0, (sum, item) => sum + item.size);
  final span = (progressEnd - progressStart).clamp(0.0, 1.0);
  final meter = TransferMeter(nowMs: clockMs);
  var copiedBytes = 0;
  var copiedFiles = 0;

  // What this copy made, taken back when it stops. A file is only written where none was (see enqueue), so the
  // files of the installed client are never among them.
  final madeFiles = <String>[];
  final madeDirs = <String>[];
  String? part;

  void makeDirs(String dir) {
    for (var cur = dir; cur.isNotEmpty && !fs.dirExists(cur);) {
      madeDirs.add(cur);
      final up = pdir(cur);
      if (up == cur) {
        break;
      }
      cur = up;
    }
    fs.mkdirs(dir);
  }

  Future<void> takeBack() async {
    var n = 0;
    for (final f in <String>[?part, ...madeFiles]) {
      try {
        if (fs.exists(f)) {
          fs.delete(f);
        }
      } on Object {
        // best-effort: never mask the error that stopped the copy
      }
      if (++n % 256 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    // the deepest folder first, and only one that is empty again
    madeDirs.sort((a, b) => b.length.compareTo(a.length));
    for (final d in madeDirs) {
      try {
        if (fs.dirExists(d) && fs.files(d).isEmpty && fs.dirs(d).isEmpty) {
          fs.deleteTree(d);
        }
      } on Object {
        // best-effort: an undeletable empty folder is left
      }
    }
    if (madeFiles.isNotEmpty) {
      job.say('Removed the ${madeFiles.length} game files copied so far.');
    }
  }

  job.say('Copying ${queue.length} game files (${formatSize(totalBytes)}) from $root');

  try {
    for (final item in queue) {
      if (job.cancelled) {
        throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
      }
      final destFull = pjoin(destBase, item.rel);
      final partFull = '$destFull.rehlsw-part';
      makeDirs(pdir(destFull));
      final reader = fs.openRead(item.src);
      if (reader == null) {
        throw DownloadRefused('Could not read ${item.src}.', kind: DownloadFailureKind.localDisk);
      }
      LibFsWriter? writer;
      try {
        part = partFull;
        writer = fs.openWrite(partFull);
        for (var at = 0; at < reader.length; at += _copyChunkBytes) {
          if (job.cancelled) {
            throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
          }
          final n = reader.length - at < _copyChunkBytes ? reader.length - at : _copyChunkBytes;
          writer.add(reader.read(at, n));
          copiedBytes += n;
          final frac = totalBytes > 0 ? progressStart + span * (copiedBytes / totalBytes) : progressEnd;
          final sample = meter.record(copiedBytes, total: totalBytes);
          if (sample != null) {
            job.step('Copying game files ...', frac, detail: sample.detail);
          }
          await Future<void>.delayed(Duration.zero);
        }
      } finally {
        writer?.close();
        reader.close();
      }
      if (job.cancelled) {
        throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
      }
      fs.move(partFull, destFull);
      part = null;
      madeFiles.add(destFull);
      copiedFiles++;
      if (totalBytes == 0) {
        final frac = progressStart + span * (copiedFiles / queue.length);
        job.step('Copying game files ...', frac);
      }
    }
  } on Object {
    await takeBack();
    rethrow;
  }

  job.say('Copied $copiedFiles game files (${formatSize(copiedBytes)}) from $root');
  if (preserved > 0) {
    job.say('Preserved $preserved existing engine files.');
  }

  return GameDataCopyResult(
    copiedFiles: copiedFiles,
    copiedBytes: copiedBytes,
    preservedFiles: preserved,
    resolvedRoot: root,
  );
}
