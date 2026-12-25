import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// Counts the file system calls made without a turn of the event loop between them.
class _TurnFs implements LibFs {
  _TurnFs(this.inner);
  final MemLibFs inner;
  int turns = 0, _seen = -1, _run = 0, longest = 0;

  void _note() {
    if (turns != _seen) {
      _seen = turns;
      _run = 0;
    }
    if (++_run > longest) longest = _run;
  }

  @override
  bool exists(String p) => inner.exists(p);
  @override
  bool dirExists(String p) => inner.dirExists(p);
  @override
  int? size(String p) {
    _note();
    return inner.size(p);
  }

  @override
  Uint8List? read(String p, {required int max}) => inner.read(p, max: max);
  @override
  Uint8List? head(String p, int max) => inner.head(p, max);
  @override
  List<String> files(String d) {
    _note();
    return inner.files(d);
  }

  @override
  List<String> dirs(String d) {
    _note();
    return inner.dirs(d);
  }

  @override
  void writeAtomic(String p, List<int> b) => inner.writeAtomic(p, b);
  @override
  void mkdirs(String p) => inner.mkdirs(p);
  @override
  void deleteTree(String p) => inner.deleteTree(p);
  @override
  void delete(String p) {
    _note();
    inner.delete(p);
  }

  @override
  void move(String a, String b) => inner.move(a, b);
  @override
  LibFsWriter openWrite(String p) => inner.openWrite(p);
  @override
  LibFsReader? openRead(String p) => inner.openRead(p);
  @override
  String realPath(String p) => inner.realPath(p);
  @override
  void markDownloaded(String p, {String? hostUrl}) => inner.markDownloaded(p, hostUrl: hostUrl);
}

void main() {
  test('08 GD9b: Uninstall of a big folder gives the event loop a turn every few hundred calls and never holds it for long', () async {
    final mem = MemLibFs()..put('/games/BigGame/$gameMarker', utf8.encode('quake'));
    for (var d = 0; d < 400; d++) {
      for (var f = 0; f < 150; f++) {
        mem.put('/games/BigGame/dir${d % 40}/sub$d/File$f.bin', f % 5 == 0 ? const <int>[] : <int>[f & 0xff]);
      }
    }
    final fs = _TurnFs(mem);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/BigGame');
    var gap = 0;
    final sw = Stopwatch()..start();
    var last = 0;
    final tick = Timer.periodic(Duration.zero, (_) {
      fs.turns++;
      final now = sw.elapsedMilliseconds;
      if (now - last > gap) gap = now - last;
      last = now;
    });
    final removed = <String>[];
    try {
      expect(await Uninstaller(lib).uninstall('a', log: removed.add), isNull);
    } finally {
      tick.cancel();
    }
    expect(mem.dirExists('/games/BigGame'), isFalse);
    expect(lib.byId('a'), isNull);
    // the folders are still removed one by one in name order: the first log lines name them as before
    expect(removed.where((l) => l.startsWith('Removed ')).first, contains('dir0'));
    // ignore: avoid_print
    print('uninstall of 60000 files: longest stretch ${fs.longest} calls, longest gap $gap ms');
    expect(fs.longest, lessThanOrEqualTo(700), reason: 'a stretch of ${fs.longest} calls without a turn stalls the window');
    expect(gap, lessThan(120), reason: 'the event loop was held for $gap ms');
  });

  test('08 G3a: the files go in lower case path order and the marker last, as before', () async {
    final mem = _Order()..put('/games/OrderGame/$gameMarker', utf8.encode('quake'));
    final names = ['B.txt', 'a.txt', 'A2.txt', 'dirB/x.bin', 'dira/Y.bin', 'dira/z.bin', 'c/d/e/F.bin', 'c/d/E.bin', 'zz.bin'];
    for (var i = 0; i < 9000; i++) {
      names.add('bulk${i % 17}/n$i.dat');
    }
    for (final n in names) {
      mem.put('/games/OrderGame/$n', [1]);
    }
    final lib = Library(mem, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/OrderGame');
    expect(await Uninstaller(lib).uninstall('a'), isNull);
    final want = [for (final n in names) '/games/OrderGame/$n']..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    expect(mem.order, want);
  });
}

class _Order extends MemLibFs {
  final order = <String>[];
  @override
  void delete(String path) {
    if (!path.endsWith(gameMarker)) order.add(path);
    super.delete(path);
  }
}
