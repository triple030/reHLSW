import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  for (final async in [false, true]) {
    test('08 X53: a staged file whose place is a folder refuses the commit before any file moves (${async ? 'async' : 'sync'})', () async {
      final fs = MemLibFs()
        ..writeAtomic('/t/old.txt', Uint8List.fromList([1]))
        ..writeAtomic('/t/b.txt/inner.txt', Uint8List.fromList([2]));
      final st = StagedFiles(fs, '/t')
        ..addFile('a.txt', [9])
        ..addFile('b.txt', [9])
        ..addFile('old.txt', [9]);
      Object? err;
      try {
        if (async) {
          await st.commitAsync();
        } else {
          st.commit();
        }
      } on Object catch (e) {
        err = e;
      }
      expect(err, isA<DownloadRefused>());
      expect(fs.exists('/t/a.txt'), isFalse, reason: 'nothing of the new files moved in');
      expect(fs.read('/t/old.txt', max: 10), [1], reason: 'the old file is as it was');
      expect(fs.exists('/t/b.txt/inner.txt'), isTrue);
    });
  }
}
