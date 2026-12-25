import 'dart:convert';
import 'dart:io';

import '../common/env_var.dart';
import '../common/fs.dart';
import 'deep_link.dart';

/// What a line of ipc.cmd asks (16 X81). Any program of the user can write the file: only these forms act.
enum IpcKind { show, open, quit, link, front }

class IpcCommand {
  const IpcCommand(this.kind, {this.window = '', this.link, this.why = ''});
  final IpcKind kind;
  final String window;
  final DeepLink? link;

  /// Why a line only brings the program to the front: chars (not letters and digits), path, link, unknown.
  final String why;

  static const int maxLines = 10;

  /// The window names a second start may open; Main is Servers in every new skin (13 S45).
  static const Map<String, String> windows = {
    'servers': 'Servers', 'main': 'Servers', 'games': 'Games', 'settings': 'Settings',
  };

  static IpcCommand parse(String line) {
    if (line == 'show') return const IpcCommand(IpcKind.show);
    if (line == 'quit') return const IpcCommand(IpcKind.quit);
    if (line.startsWith('link ')) {
      final l = DeepLink.parse(line.substring(5));
      return l == null ? const IpcCommand(IpcKind.front, why: 'link') : IpcCommand(IpcKind.link, link: l);
    }
    if (line.startsWith('open ')) {
      final n = line.substring(5);
      if (n.contains('/') || n.contains(r'\') || n.contains('..')) return const IpcCommand(IpcKind.front, why: 'path');
      if (n.isEmpty || n.length >= 20 || !RegExp(r'^[A-Za-z0-9]+$').hasMatch(n)) {
        return const IpcCommand(IpcKind.front, why: 'chars');
      }
      final w = windows[n.toLowerCase()];
      return w == null ? const IpcCommand(IpcKind.front, why: 'unknown') : IpcCommand(IpcKind.open, window: w);
    }
    return const IpcCommand(IpcKind.front, why: 'unknown');
  }

  /// The lines of a read ipc.cmd: at most 10.
  static List<IpcCommand> read(String text) =>
      [for (final l in const LineSplitter().convert(text).where((l) => l.isNotEmpty).take(maxLines)) parse(l)];
}

/// One program per user (X80): an exclusive lock on instance.lock in the data folder; a second start appends its request to ipc.cmd.
class Instance {
  Instance(this.dataDir);
  final String dataDir;
  RandomAccessFile? _lock;

  String get lockFile => joinPath(dataDir, 'instance.lock');
  String get cmdFile => joinPath(dataDir, 'ipc.cmd');

  /// True = this is the one program. [waitFor]: `--restart` waits up to 10 s for the old one to end.
  Future<bool> acquire({Duration waitFor = Duration.zero}) async {
    if (envVar(Platform.environment, 'MULTI_INSTANCE', 'LB_MULTI') == '1') return true;
    // running time: a clock set back or forward never stretches or ends the wait (05 L32a)
    final waited = Stopwatch()..start();
    if (FileSystemEntity.isLinkSync(dataDir) || FileSystemEntity.isLinkSync(lockFile)) return false;
    try {
      Directory(dataDir).createSync(recursive: true);
    } on FileSystemException {
      return true; // X80a: no folder, no lock: runs alone
    }
    while (true) {
      if (FileSystemEntity.isLinkSync(dataDir) || FileSystemEntity.isLinkSync(lockFile)) return false;
      RandomAccessFile? f;
      try {
        f = File(lockFile).openSync(mode: FileMode.append);
        f.lockSync(FileLock.exclusive);
        _lock = f;
        return true;
      } on FileSystemException {
        try {
          f?.closeSync();
        } on FileSystemException {
          // ignore close failure after lock error
        }
        // X80a: the lock file cannot be opened and the folder takes no file: nobody holds it, run without the lock
        if (f == null && !_folderWritable()) return true;
        if (waited.elapsed > waitFor) return false;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  /// This program holds the lock (false: none, or a folder without write rights, X80a).
  bool get locked => _lock != null;

  bool _folderWritable() {
    final path = joinPath(dataDir, '.w$pid');
    if (FileSystemEntity.isLinkSync(dataDir) || FileSystemEntity.isLinkSync(path)) return false;
    final probe = File(path);
    try {
      probe.writeAsBytesSync(const [0], flush: true);
      probe.deleteSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static int _pollSeq = 0;

  /// A second start: hands its request over (show, open NAME, quit, link CANONICAL); nothing when ipc.cmd cannot be written.
  void hand(String request) {
    try {
      if (FileSystemEntity.isLinkSync(dataDir) || FileSystemEntity.isLinkSync(cmdFile)) return;
      File(cmdFile).writeAsStringSync('$request\n', mode: FileMode.append, flush: true);
    } on FileSystemException {
      // X80a: nobody could read it
    }
  }

  /// The running program, every 600 ms: atomically claims ipc.cmd by rename before reading and deleting it.
  List<IpcCommand> poll() {
    if (FileSystemEntity.isLinkSync(dataDir) || FileSystemEntity.isLinkSync(cmdFile)) return const [];
    if (FileSystemEntity.typeSync(cmdFile, followLinks: false) != FileSystemEntityType.file) return const [];
    final claimPath = joinPath(dataDir, 'ipc.cmd.$pid.${++_pollSeq}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    if (FileSystemEntity.isLinkSync(claimPath)) return const [];
    final claimed = File(claimPath);
    try {
      File(cmdFile).renameSync(claimPath);
    } on FileSystemException {
      return const [];
    }
    String text;
    try {
      if (claimed.lengthSync() > 64 * 1024) {
        return const [IpcCommand(IpcKind.front, why: 'unknown')];
      }
      text = utf8.decode(claimed.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return const [];
    } finally {
      try {
        if (FileSystemEntity.typeSync(claimPath, followLinks: false) == FileSystemEntityType.file) {
          claimed.deleteSync();
        }
      } on FileSystemException {
        // best effort cleanup
      }
    }
    return IpcCommand.read(text);
  }

  void release() {
    try {
      _lock?.unlockSync();
      _lock?.closeSync();
    } on FileSystemException {
      // already gone
    }
    _lock = null;
  }
}
