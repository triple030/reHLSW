// Add server by address uses the shipped detection tables (02 rules 79, 80): a Medal of Honor server on 12203 is
// detected, its family is not asked after the 4.2 s end.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart';

void main() {
  test('AppEnv loads port-hints.json and gamespy-names.json of the shipped data', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_detect');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final env = AppEnv.load(AppPaths(shipped: '../data', icons: '../assets/icons/games', data: tmp.path, user: tmp.path));
    addTearDown(env.closeNetwork);
    expect(env.portHints['12203'], 'moh');
    expect(env.portHints['5121'], 'nwn');
    expect(env.portHints['28001'], 'tribes');
    expect(env.gameSpyNames, isNotEmpty);
    // closeNetwork is idempotent on exit
    env.closeNetwork();
    env.closeNetwork();
  });

  // an edited copy of a table must not stop the start
  test('a broken or hostile table is left out, the start goes on', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_detect');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final sh = Directory('${tmp.path}/shipped')..createSync();
    for (final (hints, names) in [
      ([0xFF, 0xFE, 0x7B, 0x22, 0xC3], '{"a": "b"'),   // not UTF-8, cut JSON
      ('[[[[["x"]]]]]'.codeUnits, '{"k": {"deep": "v"}, "n": 5, "ok": "Good"}'),
      ('{"27960": "nosuchstep", "x": "${'y' * 200}"}'.codeUnits, '[1, 2, 3]'),
    ]) {
      File('${sh.path}/port-hints.json').writeAsBytesSync(hints);
      File('${sh.path}/gamespy-names.json').writeAsStringSync(names);
      final env = AppEnv.load(AppPaths(shipped: sh.path, icons: sh.path, data: tmp.path, user: tmp.path));
      expect(env.portHints.values.every((v) => v.length <= 100), isTrue);
      expect(env.gameSpyNames.keys, everyElement('ok'));
    }
    // a folder in place of the file
    File('${sh.path}/port-hints.json').deleteSync();
    Directory('${sh.path}/port-hints.json').createSync();
    expect(AppEnv.load(AppPaths(shipped: sh.path, icons: sh.path, data: tmp.path, user: tmp.path)).portHints, isEmpty);
  });
}
