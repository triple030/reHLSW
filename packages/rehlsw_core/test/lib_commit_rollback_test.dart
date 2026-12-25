import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A file system where chosen moves fail, as a file of a running game does on Windows.
class _Locked extends MemLibFs {
  final Set<String> failTo = {}, failFrom = {};
  @override
  void move(String from, String to) {
    if (failTo.contains(to) || failFrom.contains(from)) throw FileSystemException('Cannot rename the file', from, const OSError('The process cannot access the file because it is being used by another process.', 32));
    super.move(from, to);
  }
}

Uint8List _b(int v) => Uint8List.fromList([v]);

void main() {
  for (final async in [false, true]) {
    final kind = async ? 'async' : 'sync';
    Future<Object?> run(StagedFiles st) async {
      try {
        if (async) {
          await st.commitAsync();
        } else {
          st.commit();
        }
      } on Object catch (e) {
        return e;
      }
      return null;
    }

    (_Locked, StagedFiles) setup() {
      final fs = _Locked()
        ..put('/t/a.bin', _b(1))
        ..put('/t/b.bin', _b(2))
        ..put('/t/c.bin', _b(3));
      final st = StagedFiles(fs, '/t')
        ..addFile('a.bin', [11])
        ..addFile('b.bin', [12])
        ..addFile('c.bin', [13])
        ..addFile('d.bin', [14]);
      return (fs, st);
    }

    void expectOld(_Locked fs) {
      expect(fs.read('/t/a.bin', max: 9), [1]);
      expect(fs.read('/t/b.bin', max: 9), [2]);
      expect(fs.read('/t/c.bin', max: 9), [3]);
      expect(fs.exists('/t/d.bin'), isFalse);
    }

    test('08 X53: a file that cannot be moved aside puts every earlier file back ($kind)', () async {
      final (fs, st) = setup();
      fs.failFrom.add('/t/c.bin');
      final e = await run(st);
      expect(e, isA<DownloadRefused>().having((x) => x.message, 'message', allOf(contains('The old files are back'), contains('being used by another process'))));
      expectOld(fs);
      expect(fs.dirExists('/t.undo'), isFalse);
    });

    test('08 X53: a new file that cannot take its place gets its original back and so do the others ($kind)', () async {
      final (fs, st) = setup();
      fs.failFrom.add('/t.part/c.bin');
      final e = await run(st);
      expect(e, isA<DownloadRefused>());
      expectOld(fs);
    });

    test('08 X53: when an original cannot be put back it stays in the undo folder and the reason says so ($kind)', () async {
      final (fs, st) = setup();
      fs.failFrom.add('/t.part/c.bin');
      fs.failFrom.add('/t.undo/c0/a.bin');
      final e = await run(st);
      expect(e, isA<DownloadRefused>().having((x) => x.message, 'message', contains('/t.undo/c0')));
      expect(fs.read('/t.undo/c0/a.bin', max: 9), [1]);
      expect(fs.read('/t/b.bin', max: 9), [2]);
    });

    test('08 X53: a good commit leaves no undo folder and the new files ($kind)', () async {
      final (fs, st) = setup();
      expect(await run(st), isNull);
      expect(fs.read('/t/a.bin', max: 9), [11]);
      expect(fs.read('/t/d.bin', max: 9), [14]);
      expect(fs.dirExists('/t.undo'), isFalse);
      expect(fs.dirExists('/t.part'), isFalse);
    });
  }
}
