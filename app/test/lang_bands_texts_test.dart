// 13 S65g: the picker's empty texts and the Preview labels have an entry in every shipped language.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  test('13 S65g: No matching games, No installed games, Mutators and Ranking are translated in every language', () {
    const keys = <String>['No matching games.', 'No installed games.', 'Mutators', 'Ranking', 'The scan stopped. Refresh to try again.'];
    final files = Directory('../data/lang').listSync().whereType<File>().where((f) => f.path.endsWith('.txt') && !f.path.contains('_template')).toList();
    expect(files.length, plat.Languages.builtIn.length);
    expect(plat.Languages.builtIn.length, 28);
    for (final f in files) {
      final entries = plat.Languages.parse(f.readAsLinesSync());
      for (final k in keys) {
        expect(entries[k] ?? '', isNotEmpty, reason: '${f.path}: $k');
      }
    }
    expect(File('../data/lang/_template.txt').readAsStringSync(), contains('No matching games. => '));
  });
}
