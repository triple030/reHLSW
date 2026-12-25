import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('16 X5a: a steam.inf line of 60000 digits is read in a moment', () {
    final fs = MemLibFs()
      ..writeAtomic('/g/hl.exe', Uint8List.fromList([1, 2, 3]))
      ..writeAtomic('/g/valve/steam.inf', Uint8List.fromList('PatchVersion=${'1' * 60000}\n'.codeUnits));
    final sw = Stopwatch()..start();
    final v = GameVersions(fs).goldVersionOf('/g/hl.exe');
    sw.stop();
    expect(v, '');
    expect(sw.elapsedMilliseconds, lessThan(1000), reason: 'took ${sw.elapsedMilliseconds} ms');
  });
}
