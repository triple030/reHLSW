import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

/// Counts the file system calls made without a turn of the event loop between them.
class _TurnFs implements LibFs {
  _TurnFs(this.inner);
  final MemLibFs inner;
  int turns = 0;
  int _seen = -1;
  int _run = 0;
  int longest = 0;

  void _note() {
    if (turns != _seen) {
      _seen = turns;
      _run = 0;
    }
    _run++;
    if (_run > longest) {
      longest = _run;
    }
  }

  @override
  bool exists(String path) {
    _note();
    return inner.exists(path);
  }

  @override
  bool dirExists(String path) {
    _note();
    return inner.dirExists(path);
  }

  @override
  int? size(String path) {
    _note();
    return inner.size(path);
  }

  @override
  Uint8List? read(String path, {required int max}) {
    _note();
    return inner.read(path, max: max);
  }

  @override
  Uint8List? head(String path, int max) {
    _note();
    return inner.head(path, max);
  }

  @override
  List<String> files(String dir) {
    _note();
    return inner.files(dir);
  }

  @override
  List<String> dirs(String dir) {
    _note();
    return inner.dirs(dir);
  }

  @override
  void writeAtomic(String path, List<int> bytes) {
    _note();
    inner.writeAtomic(path, bytes);
  }

  @override
  void mkdirs(String path) {
    _note();
    inner.mkdirs(path);
  }

  @override
  void deleteTree(String path) {
    _note();
    inner.deleteTree(path);
  }

  @override
  void delete(String path) {
    _note();
    inner.delete(path);
  }

  @override
  void move(String from, String to) {
    _note();
    inner.move(from, to);
  }

  @override
  LibFsWriter openWrite(String path) {
    _note();
    return inner.openWrite(path);
  }

  @override
  LibFsReader? openRead(String path) {
    _note();
    return inner.openRead(path);
  }

  @override
  String realPath(String path) => inner.realPath(path);

  @override
  void markDownloaded(String path, {String? hostUrl}) => inner.markDownloaded(path, hostUrl: hostUrl);
}

void main() {
  moveGuards();
  test('08 G5b Move library gives the event loop a turn at least every few hundred file system calls, also while it lists', () async {
    final mem = MemLibFs()..put('/games/Big/$gameMarker', utf8.encode('quake'));
    // 40 folders of 120 files, a few of them empty: 4800 files
    for (var d = 0; d < 40; d++) {
      for (var f = 0; f < 120; f++) {
        mem.put('/games/Big/dir$d/file$f.bin', f % 7 == 0 ? const <int>[] : <int>[f & 0xff]);
      }
    }
    final fs = _TurnFs(mem);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/Big');
    final tick = Timer.periodic(Duration.zero, (_) => fs.turns++);
    try {
      expect(await moveLibraryTo(lib, '/new', JobState()), isNull);
    } finally {
      tick.cancel();
    }
    expect(mem.exists('/new/Big/dir39/file119.bin'), isTrue);
    expect(mem.dirExists('/games/Big'), isFalse);
    expect(lib.byId('a')!.path, '/new/Big');
    expect(fs.longest, lessThanOrEqualTo(700), reason: 'a stretch of ${fs.longest} calls without a turn stalls the window');
  });
}

void moveGuards() {
  test('08 G5 a new folder that is a link into a game folder is refused before anything is copied', () {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/sub/a.bin', [1]);
    fs.aliases['/link'] = '/games/QW/sub';
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..title = 'QuakeWorld'..path = '/games/QW');
    expect(checkMove(lib, '/link'), startsWith('The new folder is inside the game folder'));
    expect(checkMove(lib, '/elsewhere'), isNull);
  });

  test('08 GD8e a folder named with dots and the same folder spelled plainly hold each other', () {
    final lib = Library(MemLibFs(), '/user');
    final plain = [RunningJobs.folder('/games/QW2')];
    final dotted = [RunningJobs.folder('/games/QW/../QW2/./')];
    expect(RunningJobs.take(lib, plain), isTrue);
    expect(RunningJobs.take(lib, dotted), isFalse);
    RunningJobs.release(lib, plain);
    expect(RunningJobs.take(lib, dotted), isTrue);
    expect(RunningJobs.take(lib, [RunningJobs.folder('/games/QW2/mod')]), isFalse);
  });
}
