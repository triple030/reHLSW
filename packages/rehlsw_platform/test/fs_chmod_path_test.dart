import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('16 X60b chmod starts from a fixed system folder, never by its bare name', () {
    expect(unixChmod(exists: (p) => p == '/bin/chmod'), '/bin/chmod');
    expect(unixChmod(exists: (p) => p == '/usr/bin/chmod'), '/usr/bin/chmod');
    expect(unixChmod(exists: (p) => p == './chmod' || p == 'chmod'), isNull);
    final src = File('lib/src/common/fs_io.dart').readAsStringSync();
    expect(src, contains('Process.runSync(tool'));
    expect(src, contains("padLeft(4, '0'), '--', path"));
    expect(src, isNot(contains("runSync('chmod'")));
  });
}
