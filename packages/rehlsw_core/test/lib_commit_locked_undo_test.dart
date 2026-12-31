import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A running game's file: it can be renamed but not deleted, wherever it lies (its bytes start with 1).
class _Loaded extends MemLibFs {
  bool _stuck(Uint8List? b) => b != null && b.isNotEmpty && b[0] == 1;
  FileSystemException _deny(String p) => FileSystemException('Cannot delete the file', p, const OSError('The process cannot access the file because it is being used by another process.', 32));

  @override
  void delete(String path) {
    if (_stuck(fileData[path])) throw _deny(path);
    super.delete(path);
  }

  @override
  void deleteTree(String path) {
    for (final e in fileData.entries) {
      if ((e.key == path || e.key.startsWith('$path/')) && _stuck(e.value)) {
        // what can go is removed, then the folder fails as the real one does
        fileData.removeWhere((k, v) => (k == path || k.startsWith('$path/')) && !_stuck(v));
        throw _deny(e.key);
      }
    }
    super.deleteTree(path);
  }
}

Uint8List _b(int v) => Uint8List.fromList([v]);

void main() {
  for (final async in [false, true]) {
    final kind = async ? 'async' : 'sync';
    Future<void> run(StagedFiles st) => async ? st.commitAsync() : Future.sync(st.commit);

    test('08 X53: a loaded file that cannot be deleted does not fail a commit that is done ($kind)', () async {
      final fs = _Loaded()
        ..put('/t/game.dat', _b(1))
        ..put('/t/b.bin', _b(2));
      final st = StagedFiles(fs, '/t')
        ..addFile('game.dat', [11])
        ..addFile('b.bin', [12]);
      await run(st);
      expect(fs.read('/t/game.dat', max: 9), [11]);
      expect(fs.read('/t/b.bin', max: 9), [12]);
      expect(fs.dirExists('/t.part'), isFalse);
    });

    test('08 X53: the leftover of a locked file never blocks or answers the next commit ($kind)', () async {
      final fs = _Loaded()..put('/t/game.dat', _b(1));
      await run(StagedFiles(fs, '/t')..addFile('game.dat', [11]));
      final leftovers = fs.fileData.keys.where((k) => k.startsWith('/t.undo/') && k != '/t.undo/$undoOwnerMarker').toList();
      expect(leftovers, hasLength(1), reason: 'the locked original waits in the undo folder');
      expect(fs.exists('/t.undo/$undoOwnerMarker'), isTrue, reason: 'undo ownership marker stays while locked leftovers remain');
      // the next update replaces the file again: its aside copy must not meet the stale one
      await run(StagedFiles(fs, '/t')..addFile('game.dat', [21]));
      expect(fs.read('/t/game.dat', max: 9), [21]);
      // and a failure after it puts back the file of that run, never the stale one
      fs.fileData['/t/other.bin'] = _b(3);
      final st = StagedFiles(fs, '/t')
        ..addFile('game.dat', [31])
        ..addFile('other.bin', [32]);
      final broken = _Fail(fs)..failFrom.add('/t.part/other.bin');
      final st2 = StagedFiles(broken, '/t')
        ..addFile('game.dat', [31])
        ..addFile('other.bin', [32]);
      st.abort();
      Object? err;
      try {
        await run(st2);
      } on Object catch (e) {
        err = e;
      }
      expect(err, isA<DownloadRefused>());
      expect(fs.read('/t/game.dat', max: 9), [21]);
      expect(fs.read('/t/other.bin', max: 9), [3]);
    });

    test('08 X53: legacy unmarked .undo/c0 locked leftover does not block update after upgrade ($kind)', () async {
      final fs = _Loaded()
        ..put('/t/game.dat', _b(2))
        ..put('/t.undo/c0/game.dat', _b(1));
      expect(fs.exists('/t.undo/$undoOwnerMarker'), isFalse);
      expect(isOwnedUndoDir(fs, '/t.undo'), isTrue);

      await run(StagedFiles(fs, '/t')..addFile('game.dat', [22]));
      expect(fs.read('/t/game.dat', max: 9), [22]);
      expect(fs.exists('/t.undo/$undoOwnerMarker'), isTrue);
      expect(fs.exists('/t.undo/c0/game.dat'), isTrue);
    });

    test('08 X53: a failure with a folder that cannot be removed still gives the plain reason ($kind)', () async {
      final fs = _Loaded()
        ..put('/t/game.dat', _b(1))
        ..put('/t/b.bin', _b(2));
      final broken = _Fail(fs)..failFrom.add('/t.part/b.bin');
      final st = StagedFiles(broken, '/t')
        ..addFile('game.dat', [11])
        ..addFile('b.bin', [12]);
      Object? err;
      try {
        await run(st);
      } on Object catch (e) {
        err = e;
      }
      expect(err, isA<DownloadRefused>().having((e) => e.message, 'message', contains('could not be put in place')));
      expect(fs.read('/t/game.dat', max: 9), [1]);
      expect(fs.read('/t/b.bin', max: 9), [2]);
    });
  }
}

/// Fails chosen moves and forwards everything else to [inner].
class _Fail implements LibFs {
  _Fail(this.inner);
  final _Loaded inner;
  final Set<String> failFrom = {};
  @override
  bool exists(String p) => inner.exists(p);
  @override
  bool dirExists(String p) => inner.dirExists(p);
  @override
  int? size(String p) => inner.size(p);
  @override
  Uint8List? read(String p, {required int max}) => inner.read(p, max: max);
  @override
  Uint8List? head(String p, int max) => inner.head(p, max);
  @override
  List<String> files(String d) => inner.files(d);
  @override
  List<String> dirs(String d) => inner.dirs(d);
  @override
  void writeAtomic(String p, List<int> b) => inner.writeAtomic(p, b);
  @override
  void mkdirs(String p) => inner.mkdirs(p);
  @override
  void deleteTree(String p) => inner.deleteTree(p);
  @override
  void delete(String p) => inner.delete(p);
  @override
  LibFsWriter openWrite(String p) => inner.openWrite(p);
  @override
  LibFsReader? openRead(String p) => inner.openRead(p);
  @override
  String realPath(String p) => inner.realPath(p);
  @override
  void markDownloaded(String p, {String? hostUrl}) => inner.markDownloaded(p, hostUrl: hostUrl);
  @override
  void move(String from, String to) {
    if (failFrom.contains(from)) throw FileSystemException('Cannot rename the file', from);
    inner.move(from, to);
  }
}
