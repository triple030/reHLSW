// 08 GD8: a long log line wraps as the old app's log (picture 12-progress), measured with the 2003 faces.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/classic/px_paint.dart' show PxPaint;
import 'package:rehlsw/ui/games/dialog_old.dart';

import 'px2003_test.dart' show loadFaces;

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFaces();
  });

  test('2003: pieces after the first are indented, a path is cut at the width', () {
    // the old picture's box: 352 wide, its text 334 wide (the panel less 16 and the bevel)
    expect(OldLog.wrap('2003', 'Textures: The release snapshot has no file textures-GONE.zip. (skipping)', 334), <String>[
      'Textures: The release snapshot has no file textures-GONE.zip.',
      '  (skipping)',
    ]);
    final w = OldLog.wrap('2003', 'Installed ezquake/configs/samples/very/long/folder/name/that/does/not/fit/the/box  (8 files, 0.9 MB)', 334);
    expect(w.first, 'Installed');
    expect(w[1], startsWith('  ezquake/configs/samples/very/long/folder/name/that/does/not/f'));
    expect(w.last, endsWith('(8 files, 0.9 MB)'));
    expect(OldLog.wrap('2003', 'short', 334), <String>['short']);
  });

  test('a 400 character word (the longest log line) wraps fast, every piece fits, nothing lost', () {
    final s = 'https://example.test/${'a' * 379}';
    for (final look in const <String>['2003', '2005', '2007']) {
      OldLog.wrap(look, s, 334);
      final sw = Stopwatch()..start();
      final w = OldLog.wrap(look, s, 334);
      // one character less per measure took 60 to 85 ms a line, on every progress tick
      expect(sw.elapsedMilliseconds, lessThan(30));
      expect(w.length, greaterThan(1));
      expect(w.every((p) => PxPaint.width(look, p, size: 11) <= 334), isTrue);
      expect(w.map((p) => p.trimLeft()).join(), s);
    }
  });
}
