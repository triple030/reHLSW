// 01 rule 47: a readable copy of the shipped game files in games/ of the data folder, the usergames/ templates once.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// The shipped files of the repository in a memory file system at /ship.
plat.MemFs shipped() {
  final fs = plat.MemFs();
  for (final dir in ['games', 'usergames', 'usergames/usericons']) {
    for (final f in Directory('../data/$dir').listSync().whereType<File>()) {
      fs.write('/ship/$dir/${f.uri.pathSegments.last}', f.readAsBytesSync());
    }
  }
  return fs;
}

String text(plat.MemFs fs, String p) => utf8.decode(fs.read(p)!);

void main() {
  test('01 rule 47: every shipped game file gets its readable copy with a note; old copies go; templates once', () {
    final fs = shipped()
      ..write('/data/games/renamed_long_ago.yml', utf8.encode('x'))
      ..write('/data/games/notes.txt', utf8.encode('mine'));
    writeCatalogCopies(fs, '/ship', '/data');
    final names = [for (final f in Directory('../data/games').listSync().whereType<File>()) f.uri.pathSegments.last]
        .where((n) => n.endsWith('.yml'));
    final idx = text(fs, '/ship/games/index.yml');
    for (final n in names) {
      if (n == 'index.yml' || idx.contains(n)) {
        expect(text(fs, '/data/games/$n'), endsWith(text(fs, '/ship/games/$n')), reason: n);
        expect(text(fs, '/data/games/$n'), startsWith('# A COPY'), reason: n);
      }
    }
    expect(fs.exists('/data/games/halflife_steam.yml'), isTrue);
    expect(fs.exists('/data/games/renamed_long_ago.yml'), isFalse, reason: 'a copy of a file no longer shipped goes');
    expect(fs.exists('/data/games/notes.txt'), isTrue, reason: 'only .yml copies are touched');
    expect(text(fs, '/data/usergames/index.yml'), text(fs, '/ship/usergames/index.yml'));
    expect(fs.exists('/data/usergames/example_quake.yml'), isTrue);
    expect(fs.exists('/data/usergames/usericons/README.txt'), isTrue);
    // the user's own index is never overwritten
    fs.write('/data/usergames/index.yml', utf8.encode('files:\n  - mine.yml\n'));
    writeCatalogCopies(fs, '/ship', '/data');
    expect(text(fs, '/data/usergames/index.yml'), contains('mine.yml'));
  });
}
