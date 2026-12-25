// A settings file that cannot be written tells it in errors.log (13 S13; UX sweep 2026-12-07: the store wrote to stderr,
// a window program has none, so the write threw "writeFrom failed" and the reason was lost).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart';

void main() {
  test('13 S13 a settings write that fails gives one line to the error log, not to stderr', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_settings_line');
    addTearDown(() => tmp.deleteSync(recursive: true));
    // the user folder cannot be made: a file has its parent's name
    File('${tmp.path}/taken').writeAsStringSync('x');
    final lines = <String>[];
    final env = AppEnv.load(
      AppPaths(shipped: '../data', icons: '../assets/icons/games', data: tmp.path, user: '${tmp.path}/taken/user'),
      errorLine: lines.add,
    );
    env.store.saveNow();
    expect(lines, hasLength(1));
    expect(lines.single, startsWith('Settings: '));
  });
}
