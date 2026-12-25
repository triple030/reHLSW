import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

class _CountingFs extends MemFs {
  int bytesRead = 0;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    final b = super.read(path, max: max);
    bytesRead += b?.length ?? 0;
    return b;
  }
}

void main() {
  test('16 X40: a debug line is appended, the file is not read and written whole for each line', () {
    final fs = _CountingFs();
    final log = Log(fs: fs, dir: '/d', clock: FakeClock(DateTime.utc(2026, 12, 1)), debug: true);
    for (var i = 0; i < 200; i++) {
      log.detail('line $i ${'x' * 200}');
    }
    final text = utf8.decode(fs.files['/d/debug.log']!);
    expect(text.split('\n').where((l) => l.isNotEmpty), hasLength(200));
    expect(text, contains('line 199 '));
    expect(fs.bytesRead, 0);
  });
}
