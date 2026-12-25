// 01 rule 11c (old GamesCatalog stamp, every 3 s) and 13 S65 (old LanguageLoc watcher, 500 ms): edited game files and
// language files apply while the program runs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/file_reload.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a changed games_user.yml or usergames file is read again in place; new problems show once', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-reload');
    addTearDown(() => dir.deleteSync(recursive: true));
    final user = File('${dir.path}/games_user.yml')..writeAsStringSync('games:\n  mybeta:\n    title: My Beta\n');
    Catalog build() => Catalog.build(DirCatalogFiles('../data', userDir: dir.path));
    final c = build();
    expect(c.byKey('mybeta')?.name, 'My Beta');
    var redraws = 0;
    final shown = <List<FileProblem>>[];
    final r = GameFilesReload(
      catalog: c,
      build: build,
      stamp: () => GameFilesReload.userStamp(dir.path),
      onReloaded: () => redraws++,
      onProblems: shown.add,
    );
    expect(r.watch.tick(), isFalse);
    user.writeAsStringSync('games:\n  mygamma:\n    title: My Gamma\n    quer: 1\n');
    expect(r.watch.tick(), isTrue);
    expect(c.byKey('mybeta'), isNull);
    expect(c.byKey('mygamma')?.name, 'My Gamma');
    expect(redraws, 1);
    expect(shown.single.first.line, 4);
    // a usergames file listed in its index counts too
    Directory('${dir.path}/usergames').createSync();
    File('${dir.path}/usergames/index.yml').writeAsStringSync('files:\n  - delta.yml\n');
    File('${dir.path}/usergames/delta.yml').writeAsStringSync('games:\n  mydelta:\n    title: My Delta\n');
    expect(r.watch.tick(), isTrue);
    expect(c.byKey('mydelta')?.name, 'My Delta');
    // same problems again: no second window
    expect(shown, hasLength(1));
    expect(r.watch.tick(), isFalse);
  });

  test('a changed language file applies to the language in use', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-lang');
    addTearDown(() {
      Lang.use('English', const {});
      dir.deleteSync(recursive: true);
    });
    final files = Lang.files(const plat.IoFs(), '', dir.path);
    Directory('${dir.path}/lang').createSync();
    final f = File('${dir.path}/lang/Mine.txt')..writeAsStringSync('@name = Mine\nServers => Eins\n');
    Lang.load(files, 'Mine');
    expect(tr('Servers'), 'Eins');
    final w = ReloadWatch(() => filesStamp('${dir.path}/lang', (n) => n.toLowerCase().endsWith('.txt'), max: 200), () => Lang.load(files, Lang.key));
    // a different size makes sure the stamp changes even within one clock tick
    f.writeAsStringSync('@name = Mine\nServers => Zweiter\n');
    expect(w.tick(), isTrue);
    expect(tr('Servers'), 'Zweiter');
    expect(w.tick(), isFalse);
  });
}
