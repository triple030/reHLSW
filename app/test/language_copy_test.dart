import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

// 13 S64: at start the shipped language files reach data/lang when missing or older; a newer own file stays.
void main() {
  test('shipped language files are copied, replaced when older, kept when newer', () {
    final fs = plat.MemFs();
    fs.write('/app/shipped/lang/German.txt', utf8.encode('@name = Deutsch\n@version = 15\nClose => Schliessen\n'));
    fs.write('/app/shipped/lang/Russian.txt', utf8.encode('@version = 6\n'));
    fs.write('/app/shipped/lang/_template.txt', utf8.encode('@version = 1\n'));
    fs.write('/data/lang/Russian.txt', utf8.encode('@version = 9\nmine\n'));
    final got = copyLanguages(fs, '/app/shipped', '/data');
    expect(got, <String, String>{'German': 'copied', 'Russian': 'kept', '_template': 'copied'});
    expect(utf8.decode(fs.read('/data/lang/German.txt')!), contains('Schliessen'));
    fs.write('/data/lang/German.txt', utf8.encode('@version = 3\nold\n'));
    expect(copyLanguages(fs, '/app/shipped', '/data')!['German'], 'replaced');
    expect(utf8.decode(fs.read('/data/lang/German.txt.old')!), contains('old'));
    expect(utf8.decode(fs.read('/data/lang/Russian.txt')!), contains('mine'));
  });

  test('a read-only data folder starts all the same', () {
    final fs = plat.MemFs()..write('/app/shipped/lang/German.txt', utf8.encode('@version = 15\n'));
    fs.readOnlyDirs.addAll(<String>['/data', '/data/lang']);
    expect(() => copyLanguages(fs, '/app/shipped', '/data'), returnsNormally);
  });
}
