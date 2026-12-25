import 'dart:io';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

List<Map<String, Object?>> _read(String text, List<FileProblem> problems) {
  final entries = <Map<String, Object?>>[];
  readGameText('usergames/a.yml', text, entries, problems, FileReadState(), {});
  return entries;
}

Object? _lanPorts(List<Map<String, Object?>> entries) {
  for (final e in entries) {
    if (e.containsKey('lanPorts')) return e['lanPorts'];
  }
  return null;
}

void main() {
  group('lan-ports bound', () {
    test('01 rule 18 a usual list keeps every port in its order', () {
      final problems = <FileProblem>[];
      final e = _read('games:\n  mine:\n    title: Mine\n    query:\n      family: q3\n      lan-ports: 27960-27963, 27970\n', problems);
      expect(problems, isEmpty);
      expect(_lanPorts(e), [27960, 27961, 27962, 27963, 27970]);
    });

    test('01 rule 18 repeated ports are kept once', () {
      final problems = <FileProblem>[];
      final e = _read('games:\n  mine:\n    title: Mine\n    query:\n      family: q3\n      lan-ports: 27015-27017, 27016, 27015-27017\n', problems);
      expect(_lanPorts(e), [27015, 27016, 27017]);
    });

    test('01 rule 18 a foreign file with thousands of ranges is refused fast', () {
      final ranges = List.filled(5000, '1-1999').join(', ');
      final problems = <FileProblem>[];
      final sw = Stopwatch()..start();
      final e = _read('games:\n  mine:\n    title: Mine\n    query:\n      family: q3\n      lan-ports: $ranges\n', problems);
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(_lanPorts(e), isNull);
      expect(problems.map((p) => p.detail), contains(contains('"lan-ports"')));
    });

    test('01 rule 18 one full range of 1999 ports still loads', () {
      final problems = <FileProblem>[];
      final e = _read('games:\n  mine:\n    title: Mine\n    query:\n      family: q3\n      lan-ports: 20000-21998\n', problems);
      expect(problems, isEmpty);
      expect((_lanPorts(e)! as List).length, 1999);
    });

    test('01 rule 18 the shipped games load without a problem', () {
      final root = Directory.current.path.endsWith('rehlsw_core') ? '../../data' : 'data';
      final problems = <FileProblem>[];
      for (final f in Directory('$root/games').listSync().whereType<File>().where((f) => f.path.endsWith('.yml'))) {
        final name = 'games/${f.uri.pathSegments.last}';
        if (name.endsWith('index.yml')) continue;
        readGameText(name, f.readAsStringSync(), [], problems, FileReadState(), {});
      }
      expect(problems.where((p) => p.detail.contains('lan-ports')), isEmpty);
    });
  });

  group('names that start a quote after a separator', () {
    const names = [
      "Doom - 'Til Death",
      'Doom - "Til Death',
      "Mod, 'quoted'",
      "Mod,'x",
      "Mod ['x",
      "Rock - 'n' Roll",
      "a: 'b",
      "Quake - ' ",
      "Tom's Game",
      "Plain - name",
    ];
    test('01 rule 45 a written title reads back the same', () {
      for (final n in names) {
        final g = GameDef(key: 'mine', name: n, family: 'q3');
        final r = upsertGameText('games:\n', g);
        expect(r.error, isNull, reason: n);
        final root = Yaml.parse(r.text!) as YMap;
        final game = (root.get('games')! as YMap).get('mine')! as YMap;
        expect((game.get('title')! as YScalar).value, n, reason: n);
      }
    });

    test('01 rule 45 a quoted text reads back the same as a value and as a key', () {
      for (final n in names) {
        final root = Yaml.parse('${yamlQuote(n)}: ${yamlQuote(n)}\n') as YMap;
        expect((root.get(n)! as YScalar).value, n, reason: n);
      }
    });
  });

  group('games_user.yml not in UTF-8', () {
    test('01 rule 22 a file saved as ANSI still loads, bad bytes replaced', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw_ansi_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bytes = [...'games:\n  mine:\n    title: Caf'.codeUnits, 0xE9, ...'\n'.codeUnits];
      File('${dir.path}/games_user.yml').writeAsBytesSync(bytes);
      final text = DirCatalogFiles(dir.path, userDir: dir.path).user('games_user.yml');
      expect(text, isNotNull);
      expect(text, contains('title: Caf\uFFFD'));
    });

    test('DirCatalogFiles bounds user reads and handles non-files without throwing', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw_user_bounds_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = DirCatalogFiles(dir.path, userDir: dir.path);

      // Oversized user file (> 4 MB) returns null via bounded read.
      File('${dir.path}/huge.yml').writeAsBytesSync(List<int>.filled(4 * 1024 * 1024 + 16, 0x61));
      expect(files.user('huge.yml'), isNull);

      // Directory in place of a file returns null for user() and userSize().
      Directory('${dir.path}/as_dir.yml').createSync();
      expect(files.user('as_dir.yml'), isNull);
      expect(files.userSize('as_dir.yml'), isNull);

      // Regular file in place of usergames/ directory returns empty list without throwing.
      File('${dir.path}/usergames').writeAsStringSync('not a dir');
      expect(files.userGameFiles(), isEmpty);

      // Real usergames directory lists only regular .yml files.
      File('${dir.path}/usergames').deleteSync();
      final ug = Directory('${dir.path}/usergames')..createSync();
      File('${ug.path}/mod.yml').writeAsStringSync('games: {}\n');
      File('${ug.path}/readme.txt').writeAsStringSync('ignore');
      expect(files.userGameFiles(), ['mod.yml']);
      expect(files.userSize('usergames/mod.yml'), 10);
    });
  });

  group('duplicate keys', () {
    test('01 rule 21 the second use of a key names the line of the first', () {
      expect(
          () => Yaml.parse('a: 1\nb: 2\nc:\n  x: 1\n  y: 2\n  x: 3\n'),
          throwsA(isA<YamlError>()
              .having((e) => e.detail, 'detail', 'The key "x" is used twice in this block (first in line 4).')
              .having((e) => e.line, 'line', 6)));
      expect(() => Yaml.parse('a: 1\nb: 2\na: 3\n'),
          throwsA(isA<YamlError>().having((e) => e.detail, 'detail', 'The key "a" is used twice in this block (first in line 1).')));
      expect((Yaml.parse('a:\n  x: 1\nb:\n  x: 2\n') as YMap).items.length, 2);
    });

    test('01 rule 22 a block of 45000 keys is read fast', () {
      final sb = StringBuffer();
      for (var i = 0; i < 45000; i++) {
        sb.write('k$i: v\n');
      }
      final sw = Stopwatch()..start();
      final root = Yaml.parse(sb.toString()) as YMap;
      expect(root.items.length, 45000);
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });

  test('01 rule 23 an index of many bad names is read fast with one problem each', () {
    final sb = StringBuffer('files:\n');
    for (var i = 0; i < 20000; i++) {
      sb.write('  - bad$i.txt\n');
    }
    final problems = <FileProblem>[];
    final sw = Stopwatch()..start();
    final names = indexNames(sb.toString(), 'games/index.yml', problems);
    expect(sw.elapsedMilliseconds, lessThan(3000));
    expect(names, isEmpty);
    expect(problems.length, 20000);
    expect(problems.last.line, 20001);
    expect(problems.last.source, '  - bad19999.txt');
  });

  group('mixed-case games_user.yml overrides', () {
    test('Catalog.build matches overrides and hidden flags case-insensitively', () {
      final shipped = <String, String>{
        'games/index.yml': 'files:\n  - q3.yml\n',
        'games/q3.yml': 'games:\n  quake3:\n    title: Quake 3 Arena\n    query:\n      family: q3\n',
      };
      final overridden = Catalog.build(MapCatalogFiles(shipped, {
        'games_user.yml': 'games:\n  Quake3:\n    title: My Quake 3\n',
      }));
      expect(overridden.problems, isEmpty);
      expect(overridden.games, hasLength(1));
      expect(overridden.byKey('quake3')?.name, 'My Quake 3');

      final hidden = Catalog.build(MapCatalogFiles(shipped, {
        'games_user.yml': 'games:\n  QUAKE3:\n    hidden: true\n',
      }));
      expect(hidden.problems, isEmpty);
      expect(hidden.games, isEmpty);
    });
  });
}
