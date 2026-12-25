import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A file system that ignores case, as NTFS does: every path is folded before it reaches the memory store.
class _FoldFs implements LibFs {
  _FoldFs(this.inner);
  final MemLibFs inner;
  int moves = 0;
  String _f(String p) => p.toLowerCase();
  @override
  bool exists(String path) => inner.exists(_f(path));
  @override
  bool dirExists(String path) => inner.dirExists(_f(path));
  @override
  int? size(String path) => inner.size(_f(path));
  @override
  Uint8List? read(String path, {required int max}) => inner.read(_f(path), max: max);
  @override
  Uint8List? head(String path, int max) => inner.head(_f(path), max);
  @override
  List<String> files(String dir) => inner.files(_f(dir));
  @override
  List<String> dirs(String dir) => inner.dirs(_f(dir));
  @override
  void writeAtomic(String path, List<int> bytes) => inner.writeAtomic(_f(path), bytes);
  @override
  void mkdirs(String path) => inner.mkdirs(_f(path));
  @override
  void deleteTree(String path) => inner.deleteTree(_f(path));
  @override
  void delete(String path) => inner.delete(_f(path));
  @override
  void move(String from, String to) {
    moves++;
    inner.move(_f(from), _f(to));
  }

  @override
  LibFsWriter openWrite(String path) => inner.openWrite(_f(path));
  @override
  LibFsReader? openRead(String path) => inner.openRead(_f(path));
  @override
  String realPath(String path) => inner.realPath(_f(path));
  @override
  void markDownloaded(String path, {String? hostUrl}) => inner.markDownloaded(_f(path), hostUrl: hostUrl);
}

void main() {
  test('08 G31 entries differing only in case commit to one file on a case-insensitive file system', () {
    final fs = _FoldFs(MemLibFs());
    final s = StagedFiles(fs, '/games/hl')
      ..addFile('cstrike/maps/de.bsp', [1])
      ..addFile('cstrike/Maps/de.bsp', [2]);
    s.commit();
    expect(fs.read('/games/hl/cstrike/maps/de.bsp', max: 10), [2]);
    expect(fs.exists('/games/hl.part'), isFalse);
  });

  test('08 G31 entries differing only in case commit async to one file on a case-insensitive file system', () async {
    final fs = _FoldFs(MemLibFs());
    final s = StagedFiles(fs, '/games/hl')
      ..addFile('cstrike/maps/de.bsp', [1])
      ..addFile('cstrike/Maps/de.bsp', [2])
      ..addFile('cstrike/liblist.gam', [3]);
    await s.commitAsync();
    expect(fs.read('/games/hl/cstrike/maps/de.bsp', max: 10), [2]);
    expect(fs.read('/games/hl/cstrike/liblist.gam', max: 10), [3]);
  });

  test('08 G31 entries differing only in case stay two files on a case-sensitive file system', () async {
    final fs = MemLibFs();
    final s = StagedFiles(fs, '/games/hl')
      ..addFile('cstrike/maps/de.bsp', [1])
      ..addFile('cstrike/Maps/de.bsp', [2]);
    await s.commitAsync();
    expect(fs.read('/games/hl/cstrike/maps/de.bsp', max: 10), [1]);
    expect(fs.read('/games/hl/cstrike/Maps/de.bsp', max: 10), [2]);
  });

  test('16 X53 a cancel after the first move lets the commit finish', () async {
    final fs = _FoldFs(MemLibFs());
    fs.inner.put('/games/q/a.pak', [9]);
    fs.inner.put('/games/q/b.pak', [9]);
    final s = StagedFiles(fs, '/games/q');
    for (var i = 0; i < 50; i++) {
      s.addFile('f$i.txt', [i]);
    }
    s
      ..addFile('a.pak', [1])
      ..addFile('b.pak', [2]);
    await s.commitAsync(cancelled: () => fs.moves > 0);
    expect(fs.read('/games/q/a.pak', max: 10), [1]);
    expect(fs.read('/games/q/b.pak', max: 10), [2]);
    expect(fs.read('/games/q/f49.txt', max: 10), [49]);
    expect(fs.exists('/games/q.part'), isFalse);
  });

  test('16 X53 a cancel before the first move still stops the commit', () async {
    final fs = MemLibFs();
    final s = StagedFiles(fs, '/games/q')..addFile('a.pak', [1]);
    await expectLater(s.commitAsync(cancelled: () => true), throwsA(isA<DownloadRefused>()));
    expect(fs.exists('/games/q/a.pak'), isFalse);
  });
}
